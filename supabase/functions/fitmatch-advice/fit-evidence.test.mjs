import test from 'node:test'
import assert from 'node:assert/strict'
import { buildFitEvidence, FIT_POLICY_VERSION, garmentPolicies } from './fit-evidence.mjs'
import { fixtureID, fixtureMeasurement, fixtureGarment, seamlessDownSnapshot } from './fit-evidence.fixture.mjs'

const model = snapshot => buildFitEvidence(snapshot)

test('all seven sizes remain eligible evidence, including the extreme difference', () => {
  const result = model(seamlessDownSnapshot())
  assert.equal(result.status, 'ready')
  assert.equal(result.modelInput.sizes.length, 7)
  assert.equal(result.policyVersion, FIT_POLICY_VERSION)
  assert.deepEqual(result.sizes.slice(3, 6).map(row => row.measurements.map(m => m.delta)), [
    [-5, 7, -4.5], [-1, 9, -3.5], [3, 11, -2.5],
  ])
  assert.ok(Object.values(result.facts).some(f => f.candidateKey === 's5' && f.code === 'shoulder_width' && f.delta === 9))
  assert.ok(result.modelInput.uncertaintyCodes.includes('singleObservation'))
  assert.ok(result.modelInput.uncertaintyCodes.includes('unknownShoulderStructure'))
})

test('only the model-safe projection has no owner, item, request, size, or URL identities', () => {
  const input = seamlessDownSnapshot()
  input.garments[0].name = 'local-secret-item PHI'
  input.product_name = 'Catalog jacket'
  input.garments[0].notes = 'private-note'
  const safe = JSON.stringify(model(input).modelInput)
  for (const v of [input.owner_id, input.request_id, input.product_id, input.variant_id, input.sizes[0].id,
    input.garments[0].id, 'local-secret-item', 'private-note', 'example.test']) assert.ok(!safe.includes(v))
  assert.ok(safe.includes('Catalog jacket'))
})

test('partial rows, one size, 13 candidates, and 9 axes are preserved', () => {
  const specimen = seamlessDownSnapshot()
  const axes = ['chest', 'shoulder', 'back', 'waist', 'hip', 'front', 'sleeve', 'raglan', 'inseam', 'outseam']
  const normalized = axes.map((axis, i) => fixtureMeasurement(axis, 50 + i))
  specimen.garments[0].normalized_measurements = normalized
  specimen.sizes = Array.from({ length: 13 }, (_, i) => ({
    id: fixtureID(i + 10), label: String(i + 1), stock: 'unknown',
    normalized_measurements: i === 12 ? normalized.slice(0, 1) : normalized,
  }))
  const all = model(specimen)
  assert.equal(all.modelInput.sizes.length, 13)
  assert.equal(all.sizes[0].measurements.length, 10)
  assert.equal(all.sizes[12].measurements.length, 1)
  assert.ok(all.modelInput.uncertaintyCodes.includes('partialMeasurements'))
  assert.equal(model({ ...specimen, sizes: specimen.sizes.slice(0, 1) }).status, 'ready')
})

test('measurement method, representation, component, named basis, and units are required to match', () => {
  const specimen = seamlessDownSnapshot()
  const base = fixtureMeasurement('waist', 34, { basis: 'waist_relaxed' })
  specimen.garments[0].normalized_measurements = [
    base, fixtureMeasurement('front', 48), fixtureMeasurement('sleeve', 60),
    fixtureMeasurement('hip', 48), fixtureMeasurement('back', 70, { component: 'lining' }),
  ]
  specimen.sizes = [{
    ...specimen.sizes[0],
    normalized_measurements: [
      fixtureMeasurement('waist', 37, { basis: 'waist_max_stretch' }), fixtureMeasurement('back', 62),
      fixtureMeasurement('raglan', 65), fixtureMeasurement('hip', 110, { representation: 'CIRCUMFERENCE' }),
      fixtureMeasurement('front', 51, { unit: 'in' }),
      fixtureMeasurement('chest', 50, { provenance: 'bodyRecommendation' }),
    ],
  }]
  const result = model(specimen)
  assert.equal(result.status, 'noComparableData')
  assert.equal(Object.keys(result.facts).length, 0)
  assert.equal(result.sizes[0].measurements.filter(m => m.delta !== null).length, 0)
})

test('mixed fit and feedback remain in separate cohorts with summaries and no padding to a count', () => {
  const specimen = seamlessDownSnapshot()
  const cohortInputs = [
    ['regular', 'good', 73], ['regular', 'good', 77], ['regular', 'small', 72],
    ['over', 'good', 82], ['over', 'large', 87], ['slim', null, 70], ['slim', null, 68],
  ]
  specimen.garments = cohortInputs.map(([fit, comfort, chest], i) =>
    fixtureGarment(101 + i, [fixtureMeasurement('chest', chest)], { fit, comfort }))
  const result = model(specimen)
  const facts = Object.values(result.facts).filter(f => f.candidateKey === 's5' && f.code === 'chest_width')
  assert.equal(facts.length, 5)
  assert.deepEqual(facts.map(f => f.center).sort((a, b) => a - b), [69, 72, 75, 82, 87])
  assert.equal(facts.find(f => f.center === 75).count, 2)
  assert.equal(facts.find(f => f.center === 69).good, 0)
  assert.equal(result.modelInput.closet.sample.length, 5)
  assert.ok(result.modelInput.uncertaintyCodes.includes('mixedFeedback'))
})

test('no evidence, unverified category, and non-apparel have explicit outcomes', () => {
  const empty = seamlessDownSnapshot()
  empty.garments = []
  assert.equal(model(empty).status, 'noComparableData')
  const unknown = seamlessDownSnapshot()
  unknown.classification = { category_code: 'unverified', garment_type_code: 'unknown-new-garment' }
  assert.equal(model(unknown).modelInput.policy.id, 'unclassified')
  assert.equal(model({ ...empty, applicability: 'nonApparel' }).status, 'nonApparel')
  assert.equal(model({ ...empty, sizes: [] }).status, 'noComparableData')
})

test('registry gives materially different review criteria to the relevant garment types', () => {
  const shapes = [['tshirt','shirt_blouse'], ['puffer_jacket','blazer'], ['slacks_trousers','sweat_jogger_pants'],
    ['dress','bodysuit_top'], ['women_bra','women_panty']]
  for (const [left, right] of shapes) assert.notEqual(garmentPolicies[left], garmentPolicies[right])
})

test('all 54 live active apparel codes and 821 mapped retailer categories reach a registered policy', async () => {
  const { readFile } = await import('node:fs/promises')
  const inventory = JSON.parse(await readFile(
    new URL('../../../Docs/QA/FitMatch_FitEvidenceInventory.json', import.meta.url), 'utf8'))
  const map = (await readFile(new URL('../../../Docs/QA/FitMatch_FitEvidenceRetailerCategories.tsv', import.meta.url),
    'utf8')).trimEnd().split('\n').slice(1).map(line => line.split('\t'))
  const active = inventory.activeCategories.flatMap(({ category, codes }) => codes.map(({ id }) => [category, id]))
  assert.equal(active.length, 54)
  for (const [category, subtype] of active) {
    const snapshot = seamlessDownSnapshot()
    snapshot.classification = { category_code: category, garment_type_code: subtype }
    const result = model(snapshot)
    assert.equal(result.status, 'ready', subtype)
    assert.equal(result.modelInput.policy.id, garmentPolicies[subtype], subtype)
    assert.ok(result.modelInput.policy.primary.length, subtype)
  }
  const groupToCode = { A: 'comparison_group_top', B: 'comparison_group_outerwear', C: 'comparison_group_bottom',
    D: 'comparison_group_skirt', E: 'comparison_group_onepiece', F: 'comparison_group_innerwear', G: 'comparison_group_homewear' }
  const comparable = map.filter(([, , , disposition]) => disposition === 'COMPARABLE')
  assert.equal(map.length, 914)
  assert.equal(comparable.length, 821)
  for (const [, key, , , group] of comparable) {
    assert.ok(garmentPolicies[groupToCode[group]], key)
  }
})

test('verified retailer properties are context and stay separate from Closet feedback and unsupported preference', () => {
  const snapshot = seamlessDownSnapshot()
  snapshot.user_preference = 'regular'
  snapshot.product_attributes = {
    fit: { value: 'slim', source: 'retailer', description: 'raw private string' },
    stretch: { value: 'present', source: 'retailer' },
    thickness: { value: 'somewhatThick', source: 'retailer' },
    shoulderStructure: { value: 'structured', source: 'discoveryGuess' },
    insulation: { value: 'down', source: 'nameHeuristic' },
    materials: [
      { part: 'shell', source: 'retailer', fibers: [{ material: 'cotton', percent: 97 }, { material: 'polyurethane', percent: 3 }] },
      { part: 'lining', source: 'retailer', fibers: [{ material: 'polyester', percent: 50 }] },
      { part: 'filling', source: 'unknown', fibers: [{ material: 'polyester', percent: 100 }] },
    ],
  }
  const result = model(snapshot)
  const product = result.modelInput.product
  assert.deepEqual(product.attributes.fit, { value: 'slim', source: 'retailer', scope: 'product' })
  assert.equal(product.attributes.stretch.value, 'present')
  assert.equal(product.attributes.thickness.value, 'somewhatThick')
  assert.equal(product.attributes.shoulderStructure.value, 'unknown')
  assert.equal(product.attributes.insulation.value, 'unknown')
  assert.deepEqual(product.materials, [{
    part: 'shell', source: 'retailer', scope: 'product',
    fibers: [{ material: 'cotton', percent: 97 }, { material: 'polyurethane', percent: 3 }],
  }])
  assert.equal(result.modelInput.userPreference, null)
  assert.equal(result.modelInput.closet.cohorts[0][3], 'regular')
  assert.equal(result.modelInput.closet.cohorts[0][4], 'good')
  assert.ok(!result.modelInput.uncertaintyCodes.includes('unknownFit'))
  assert.ok(!JSON.stringify(result.modelInput).includes('raw private string'))
  snapshot.product_attributes.materials.push({
    part: 'shell', source: 'retailer', fibers: [{ material: 'polyester', percent: 100 }],
  })
  assert.deepEqual(model(snapshot).modelInput.product.materials, [])
})

test('known different sleeve lengths preserve original facts without converting design into a fit delta',()=>{
  const raw=seamlessDownSnapshot()
  raw.classification.sleeve_length_code='short_sleeve'
  raw.garments[0].sleeve_length_code='long_sleeve'
  raw.garments[0].normalized_measurements.push(fixtureMeasurement('sleeve',63))
  for (const size of raw.sizes)size.normalized_measurements.push(fixtureMeasurement('sleeve',23))
  const e=model(raw)
  assert.equal(e.status,'ready')
  assert.equal(e.garments[0].measurements.find(m=>m.code==='sleeve_length').value,63)
  assert.equal(e.sizes[0].measurements.find(m=>m.code==='sleeve_length').target,23)
  assert(!Object.values(e.facts).some(f=>f.code==='sleeve_length'))
  raw.garments[0].sleeve_length_code='short_sleeve'
  assert(Object.values(model(raw).facts).some(f=>f.code==='sleeve_length' && f.delta===-40))
})

test('coverage is measured against the compatible wardrobe, not just the retailer columns',()=>{
  const raw=seamlessDownSnapshot()
  raw.garments[0].normalized_measurements=[fixtureMeasurement('shoulder',53)]
  const e=model(raw)
  assert.equal(e.status,'ready')
  assert(e.modelInput.missingEvidenceCodes.includes('coverage'))
  assert(e.modelInput.sizes.every(size=>size.missingPrimary.some(axes=>axes.includes('chest_width'))))
})
