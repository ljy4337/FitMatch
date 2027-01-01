import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFile, writeFile } from 'node:fs/promises'
import { buildFitEvidence } from '../../supabase/functions/fitmatch-advice/fit-evidence.mjs'
import { decodeDecision, fitVersion, modelRequest } from '../../supabase/functions/fitmatch-advice/fit-verdict.mjs'

const strata = {
  tee: 10, shirtBlouse: 10, knitCardigan: 10, sweatHood: 10, paddingDown: 10, jacketCoat: 10,
  denimCotton: 10, slacksWide: 10, shortsSkirt: 8, dressJumpsuit: 7, sportsOther: 5,
}
const wearerTypes = {
  A: '정사이즈', B: '오버핏', C: '슬림', D: '한 벌', E: '여러 브랜드', F: '착용평가 혼합', G: '빈 옷장', H: '큰 편차',
}
const ownerID = 'f1000000-0000-4000-a000-000000000001'
const comparisonGroupGarmentTypes = {
  A: 'comparison_group_top', B: 'comparison_group_outerwear', C: 'comparison_group_bottom',
  D: 'comparison_group_skirt', E: 'comparison_group_onepiece', F: 'comparison_group_innerwear', G: 'comparison_group_homewear',
}
const safeID = input => {
  const h = createHash('sha256').update(input).digest('hex')
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-a${h.slice(17, 20)}-${h.slice(20, 32)}`
}
const axis = row => [row.code, row.basis, row.unit, row.representation, row.component].join('|')
const retailKey = product => `${product.source_code}|${product.source_product_key}|${product.source_variant_key}`

const allowedAdults = new Set(['MEN', 'WOMEN'])
const kids = new Set(['KIDS', 'BABY'])
function audiencesMatch(left, right) {
  if (kids.has(left) || kids.has(right)) return left === right
  if (allowedAdults.has(left) && allowedAdults.has(right)) return left === right
  return true
}

function median(values) {
  if (!values.length) return null
  const sorted = [...values].sort((a, b) => a - b)
  const mid = Math.floor(sorted.length / 2)
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
}

function targetAxes(target) {
  const grouped = new Map()
  for (const size of target.sizes) {
    for (const row of size.normalized_measurements) {
      const key = axis(row)
      if (!grouped.has(key)) grouped.set(key, { code: row.code, values: [] })
      grouped.get(key).values.push(row.value)
    }
  }
  return new Map([...grouped].map(([key, entry]) => [key, { code: entry.code, median: median(entry.values) }]))
}

function closetOptions(target, sources) {
  const targetMeasures = targetAxes(target)
  const matches = []
  for (const product of sources) {
    if (product.id === target.id || target.group_code !== product.group_code ||
        !audiencesMatch(target.audience_code, product.audience_code)) continue
    for (const size of product.sizes) {
      const matching = size.normalized_measurements.flatMap(row => {
        const match = targetMeasures.get(axis(row))
        return match && row.value > 0 ? [{ row, delta: row.value - match.median }] : []
      })
      if (!matching.length) continue
      const widths = matching.filter(({ row }) => /^(chest|waist|hip|thigh|under_bust)_[a-z_]+$/.test(row.code))
      const directional = widths.length ? widths : matching
      matches.push({
        product, size, compatibleAxes: matching.length, difference: median(directional.map(m => m.delta)),
        absolute: median(matching.map(m => Math.abs(m.delta))),
      })
    }
  }
  return matches
}

const brandKey = product => typeof product.brand_name === 'string' ? product.brand_name.normalize('NFC').trim().toLowerCase() : ''

function takeDistinct(rows, count, selected = [], distinctBrand = false) {
  const picks = [...selected]
  for (const row of rows) {
    if (picks.length >= count) break
    if (distinctBrand && !brandKey(row.product)) continue
    if (picks.some(p => p.product.id === row.product.id ||
        distinctBrand && brandKey(p.product) === brandKey(row.product))) continue
    picks.push(row)
  }
  return picks
}

function sharedSpread(rows) {
  if (rows.length !== 2) return 0
  const [left, right] = rows
  const rightAxes = new Map(right.size.normalized_measurements.map(row => [axis(row), row.value]))
  return Math.max(0, ...left.size.normalized_measurements.flatMap(row =>
    rightAxes.has(axis(row)) ? [Math.abs(row.value - rightAxes.get(axis(row)))] : []))
}

function closetGarment(row, wearerType, i, target) {
  const { product, size } = row
  const fit = wearerType === 'B' ? 'over' : wearerType === 'C' ? 'slim' : 'regular'
  const comfort = wearerType === 'F' ? ['small', 'good', 'large'][i] : 'good'
  return {
    id: safeID([wearerType, target.variant_id, size.size_id].join('|')),
    name: product.product_name, size: size.size_label, fit, comfort, audience: product.audience_code,
    subtype: product.garment_type_code ?? 'unknown', source: product.source_code, brand: product.brand_name,
    productID: product.id, variantID: product.variant_id, sizeID: size.size_id,
    productKey: product.source_product_key, variantKey: product.source_variant_key,
    sizeKey: size.source_size_key, canonicalURL: product.canonical_url,
    group: product.group_code, body_length_code: product.body_length_code,
    lower_length_code: product.lower_length_code, sleeve_length_code: product.sleeve_length_code,
    original_measurements: size.original_measurements, normalized_measurements: size.normalized_measurements,
    actualCompatibleAxes: row.compatibleAxes, simulation: 'syntheticWearFeedback',
  }
}

function closetTypes(target, candidates) {
  const nearest = [...candidates].sort((a, b) => b.compatibleAxes - a.compatibleAxes || a.absolute - b.absolute)
  const wide = [...candidates].sort((a, b) => b.difference - a.difference || b.compatibleAxes - a.compatibleAxes)
  const narrow = [...candidates].sort((a, b) => a.difference - b.difference || b.compatibleAxes - a.compatibleAxes)
  const mixedFirst = takeDistinct(narrow.filter(r => r.difference < 0), 1)
  const mixedSecond = takeDistinct(nearest, 2, mixedFirst)
  const mixed = takeDistinct(wide.filter(r => r.difference > 0), 3, mixedSecond)
  const spread = takeDistinct(wide, 2, takeDistinct(narrow, 1))
  const brands = takeDistinct(nearest, 3, [], true)
  const rows = {
    A: takeDistinct(nearest, 3), B: takeDistinct(wide.filter(r => r.difference > 0), 3),
    C: takeDistinct(narrow.filter(r => r.difference < 0), 3), D: takeDistinct(nearest, 1),
    E: brands.length >= 2 ? brands : [], F: mixed.length === 3 ? mixed : [], G: [],
    H: sharedSpread(spread) >= 8 ? spread : [],
  }
  return Object.fromEntries(Object.entries(rows).map(([type, list]) => [type,
    list.map((row, index) => closetGarment(row, type, index, target)),
  ]))
}

function snapshot(product, wearerType, garments) {
  return {
    group_code: product.group_code, applicability: 'apparel', owner_id: ownerID,
    request_id: safeID(`request:${product.variant_id}:${wearerType}`),
    product_id: product.id, variant_id: product.variant_id, requested_group: null,
    input_version: createHash('sha256').update(JSON.stringify([product.variant_id, wearerType, garments])).digest('hex'),
    source: product.source_code, product_name: product.product_name, source_url: product.canonical_url,
    classification: {
      garment_type_code: comparisonGroupGarmentTypes[product.group_code],
      detailed_garment_type_code: product.classification_status === 'CONFIRMED' ? product.garment_type_code : null,
      audience_code: product.audience_code,
      sleeve_length_code: product.sleeve_length_code, lower_length_code: product.lower_length_code,
      body_length_code: product.body_length_code, product_structure_code: product.product_structure_code,
    },
    user_preference: ['A','B','C'].includes(wearerType)
      ? { source: 'ownerExplicit', value: { A:'regular', B:'over', C:'slim' }[wearerType] } : null,
    product_attributes: {}, blocked: [], garments,
    sizes: product.sizes.map(size => ({
      id: size.size_id, label: size.size_label, stock: size.stock,
      original_measurements: size.original_measurements, normalized_measurements: size.normalized_measurements,
    })),
  }
}

function mockOutput(evidence, contextKey, verdict) {
  const eligible = evidence.sizes.filter(s => !['soldOut','stopped'].includes(s.stock))
  if (!eligible.length) return null
  const sizeKeys = new Set(eligible.map(s => s.candidateKey))
  const refs = Object.keys(evidence.facts).filter(ref => sizeKeys.has(evidence.facts[ref].candidateKey))
  const firstRef = refs.at(-1)
  const primary = firstRef ? evidence.facts[firstRef].candidateKey : null
  const base = { schemaVersion: fitVersion, contextKey, verdict, primarySizeID: null, alternativeSizeID: null,
    reasonRefs: [], riskRefs: [], conditionCode: null, alternativeBenefitRefs: [], alternativeCostRefs: [],
    uncertaintyCodes: [], holdEvidenceBySize: [], missingEvidenceCodes: [] }
  if (verdict === 'insufficientEvidence') {
    if (!evidence.modelInput.missingEvidenceCodes.length) return null
    base.missingEvidenceCodes = [evidence.modelInput.missingEvidenceCodes[0]]
    return base
  }
  if (verdict === 'hold') {
    for (const size of eligible) {
      const ref = refs.find(ref => evidence.facts[ref].candidateKey === size.candidateKey &&
        evidence.facts[ref].delta !== 0)
      if (!ref) return null
      base.holdEvidenceBySize.push({ sizeID: size.candidateKey, refs: [ref] })
    }
    return base
  }
  if (!firstRef) return null
  base.primarySizeID = primary
  base.reasonRefs = [firstRef]
  if (verdict === 'conditional') {
    // Exercise the direction contract on real, eligible axes without choosing
    // a different size. Other observations carry no width or length claim.
    const fact = evidence.facts[firstRef]
    const [part] = evidence.modelInput.wear.byMetric[firstRef.split('.')[1]]
    const width = ['chest','hip','waist','thigh','armhole','underbust','arm'].includes(part)
    base.conditionCode = fact.delta === 0 ? 'similarFit'
      : width ? (fact.delta > 0 ? 'moreRoom' : 'closerFit')
      : part === 'length' ? (fact.delta > 0 ? 'longerLength' : 'shorterLength') : 'similarFit'
  }
  if (verdict === 'tryOn') {
    const risk = refs.find(ref => ref !== firstRef && evidence.facts[ref].candidateKey === primary)
    if (risk) base.riskRefs = [risk]
    else if (evidence.modelInput.uncertaintyCodes.length) base.uncertaintyCodes = [evidence.modelInput.uncertaintyCodes[0]]
    else return null
  }
  return base
}

function verifyCatalog(products) {
  assert.equal(products.length, 120)
  const primary = products.filter(p => p.cohort === 'primary')
  assert.equal(primary.length, 100)
  assert.equal(products.length - primary.length, 20)
  assert.equal(new Set(products.map(retailKey)).size, products.length)
  assert.equal(new Set(products.map(p => p.id)).size, products.length)
  for (const [type, quota] of Object.entries(strata)) assert.equal(primary.filter(p => p.stratum === type).length, quota)
  const required = primary.find(p => p.source_code === 'uniqlo' && p.source_product_key === 'E492561' && p.source_variant_key === '19')
  assert.ok(required)
  assert.equal(required.sizes.length, 7)
  for (const product of products) {
    assert.ok(product.sizes.length && product.sizes.some(s => s.original_measurements.length))
    assert.ok(/^[A-G]$/.test(product.group_code))
    assert.equal(new Set(product.sizes.map(size => size.size_id)).size, product.sizes.length)
  }
  return primary
}

export function verifyScenarios(products, wardrobeSourceProducts = []) {
  const primary = verifyCatalog(products)
  const productIDs = new Set(products.map(p => p.id))
  assert.ok(wardrobeSourceProducts.every(p => !productIDs.has(p.id) && p.cohort === 'wardrobeSource'))
  const candidatePool = [...primary, ...wardrobeSourceProducts]
  const wardrobes = []
  const summaries = []
  const verdictCoverage = {}
  for (const product of products) {
    const closets = closetTypes(product, closetOptions(product, candidatePool))
    for (const [wearerType, garments] of Object.entries(closets)) {
      assert.equal(new Set(garments.map(g => g.productID)).size, garments.length)
      assert.ok(garments.every(g => g.group === product.group_code &&
        g.productID !== product.id && audiencesMatch(product.audience_code, g.audience)))
      if (wearerType === 'D') assert.ok(garments.length <= 1)
      if (wearerType === 'E') assert.ok(!garments.length ||
        new Set(garments.map(g => g.brand.normalize('NFC').trim().toLowerCase())).size >= 2)
      if (wearerType === 'F') assert.ok(!garments.length ||
        new Set(garments.map(g => g.comfort)).size === 3)
      const sample = snapshot(product, wearerType, garments)
      const e = buildFitEvidence(sample)
      assert.deepEqual(e.sizes.map(s => s.id), product.sizes.map(s => s.size_id))
      const origin = garments.length ? 'realMeasurementsSyntheticWearFeedback' : 'empty'
      wardrobes.push({ productID: product.id, productKey: product.source_product_key, variantID: product.variant_id,
        variantKey: product.source_variant_key, source: product.source_code, wearerType, label: wearerTypes[wearerType], origin, garments })
      const verdicts = []
      if (e.status === 'ready') {
        const key = 'real-catalog-fixture'
        const modelBody = modelRequest(e, key, 'gpt-4.1-mini')
        assert.equal(JSON.parse(modelBody.messages[1].content).userPreference,
          sample.user_preference?.value ?? null)
        assert.ok(modelBody.messages[1].content.includes(fitVersion))
        assert.ok(!modelBody.messages[1].content.includes(product.id))
        for (const v of ['recommend','conditional','tryOn','hold','insufficientEvidence']) {
          const output = mockOutput(e, key, v)
          if (!output) continue
          const saved = decodeDecision(e, output, key).decision
          assert.equal(saved.verdict, v)
          if (v === 'conditional') {
            assert.equal(saved.conditionCode, output.conditionCode)
            const opposite = { moreRoom:'closerFit', closerFit:'moreRoom',
              shorterLength:'longerLength', longerLength:'shorterLength' }
            assert.throws(() => decodeDecision(e, { ...output,
              conditionCode: opposite[output.conditionCode] ?? 'moreRoom' }, key),
              error => ['roomDirection','lengthDirection'].includes(error.issue))
          }
          if (output.primarySizeID) assert.equal(saved.primarySizeID, e.sizes.find(x => x.candidateKey === output.primarySizeID).id)
          if (v === 'recommend') {
            assert.throws(() => decodeDecision(e, { ...output, primarySizeID: 's-foreign' }, key))
            assert.throws(() => decodeDecision(e, { ...output, reasonRefs: ['foreign.measurement.fact'] }, key))
          }
          verdicts.push(v)
          verdictCoverage[v] = (verdictCoverage[v] ?? 0) + 1
        }
      } else {
        assert.equal(mockOutput(e, 'none', 'recommend'), null)
      }
      if (wearerType === 'G') assert.equal(e.status, 'noComparableData')
      summaries.push({ source: product.source_code, productKey: product.source_product_key, variantKey: product.source_variant_key,
        stratum: product.stratum, cohort: product.cohort, wearerType, wardrobeCount: garments.length, sizeCount: e.sizes.length,
        measurementCount: e.sizes.reduce((n,s) => n + s.measurements.length,0), factCount: Object.keys(e.facts).length,
        status: e.status, mockValidated: verdicts })
    }
  }
  return { wardrobes, summaries, verdictCoverage }
}

if (process.argv[1]?.endsWith('/real_fit_catalog.mjs')) {
  const [, , input, wardrobePath, checksPath] = process.argv
  assert.ok(input && wardrobePath && checksPath, 'Usage: node scripts/tests/real_fit_catalog.mjs catalog.json wardrobes.json checks.json')
  const data = JSON.parse(await readFile(input, 'utf8'))
  const { wardrobes, summaries, verdictCoverage } = verifyScenarios(data.products, data.wardrobeSourceProducts)
  await writeFile(wardrobePath, JSON.stringify({ source: 'QA retailer observations, synthetic wear feedback', wardrobes }, null, 2) + '\n')
  const byStatus = Object.groupBy(summaries, item => item.status)
  const counts = Object.fromEntries(Object.entries(byStatus).map(([name, cases]) => [name, cases.length]))
  const definedWardrobeTypes = Object.fromEntries(Object.keys(wearerTypes).map(type => [type, wardrobes.filter(w =>
    w.wearerType === type && (type === 'G' || w.garments.length > 0)).length]))
  const result = { scenarios: summaries.length, statuses: counts, verdictCoverage, definedWardrobeTypes, summaries }
  await writeFile(checksPath, JSON.stringify(result, null, 2) + '\n')
  process.stdout.write(JSON.stringify({ ...result, summaries: undefined }, null, 2) + '\n')
}
