import { wearGuide, areaFeedback } from './fit-wear.mjs'

export const FIT_POLICY_VERSION = 'garment-policy-v2.6'

const width = {
  chest: ['chest_width', 'chest_circumference', 'gathered_body_width'],
  waist: ['waist_width', 'waist_circumference'],
  hip: ['hip_width', 'hip_circumference'],
  thigh: ['thigh_width', 'thigh_circumference'],
  hem: ['hem_width', 'hem_circumference'],
  underbust: ['under_bust_width', 'under_bust_circumference'],
}
const length = ['back_length', 'front_length', 'front_length_shoulder_to_hem', 'total_length', 'back_panel_length']
const armhole = ['armhole_circumference', 'armhole_depth']
const sleeves = ['sleeve_length', 'sleeve_raglan_length', 'sleeve_center_back_length', 'sleeve_width', 'sleeve_circumference']
const insideOrOutside = ['outseam', 'inseam', 'total_length']
const rise = ['front_rise', 'back_rise']
const shoulder = ['shoulder_width', 'back_width']
const neck = ['neck_circumference', 'neck_width', 'collar_height']

function policy(primary, secondary, context, attributes, missing = []) {
  return Object.freeze({ primary, secondary, context, attributes, missing })
}

const policies = {
  top: policy([width.chest, length], [shoulder, sleeves, width.hem, armhole],
    ['Chest room and length serve different fit goals.'], ['fit', 'shoulderStructure']),
  sleeveLess: policy([width.chest, armhole, length], [shoulder, width.hem],
    ['Armhole depth and circumference describe different measurements.'], ['fit', 'stretch']),
  polo: policy([width.chest, length], [neck, shoulder, sleeves],
    ['Neck ease matters with a closed collar.'], ['fit', 'closure']),
  shirt: policy([width.chest, shoulder, length], [neck, sleeves, width.hem],
    ['Evaluate shoulder shape, front closure and room to move.'], ['fit', 'closure', 'shoulderStructure', 'stretch']),
  knit: policy([width.chest, length], [sleeves, neck, width.hem, shoulder],
    ['Known knit stretch can affect room; confirmed width remains useful without it.'], ['fit', 'stretch', 'closure']),
  knitVest: policy([width.chest, length, armhole], [width.hem, neck, shoulder],
    ['Allow for an underlayer only when relevant to the preference.'], ['fit', 'stretch', 'layering']),
  sweatshirt: policy([width.chest, length], [sleeves, shoulder, width.hem, neck],
    ['Dropped shoulder, cuffs and ribbed hems affect different fit risks.'], ['fit', 'shoulderStructure', 'stretch']),
  structuredOuter: policy([shoulder, width.chest], [length, width.hem, sleeves, width.hip],
    ['A structured shoulder and a closed front need room in different directions.'], ['fit', 'closure', 'shoulderStructure', 'layering']),
  outer: policy([width.chest, length], [width.hip, shoulder, sleeves, width.hem, armhole],
    ['Separate front closure, underlayer room and movement. For long garments also consider hip ease.'],
    ['fit', 'closure', 'layering', 'shoulderStructure']),
  puffer: policy([width.chest, length], [shoulder, sleeves, width.hip, width.hem, armhole],
    ['Evaluate layering, closure and length. Treat unknown outer and inner room separately.'],
    ['fit', 'closure', 'layering', 'shoulderStructure', 'insulation']),
  vest: policy([width.chest, length, armhole], [shoulder, width.hip, width.hem],
    ['Arm opening and torso layering need separate consideration.'], ['fit', 'closure', 'layering', 'insulation']),
  pants: policy([width.waist, width.hip, width.thigh], [rise, insideOrOutside, width.hem],
    ['Distinguish hip and thigh mobility from waist retention. Keep inseam and outseam separate.'],
    ['fit', 'stretch', 'waistStructure']),
  shorts: policy([width.waist, width.hip, width.thigh], [rise, insideOrOutside, width.hem],
    ['Check leg opening and room to sit separately from short inseam.'], ['fit', 'stretch', 'waistStructure']),
  joggers: policy([width.waist, width.hip, width.thigh], [rise, insideOrOutside, width.hem],
    ['Compare relaxed waist and stretched maximum only on matching bases. Consider hem opening and width separately.'],
    ['fit', 'stretch', 'waistStructure']),
  skirt: policy([width.waist, width.hip], [width.hem, rise, insideOrOutside],
    ['A-line, straight silhouette, slit and shorts lining have different effects.'], ['fit', 'stretch', 'waistStructure', 'closure']),
  dress: policy([width.chest, width.waist, width.hip], [length, shoulder, armhole, sleeves],
    ['Consider upper and lower body together, including waist placement.'], ['fit', 'stretch', 'closure', 'shoulderStructure']),
  onePiece: policy([width.chest, width.waist, width.hip, ['torso_length'], length],
    [rise, insideOrOutside, shoulder],
    ['Torso length and adjustability are separate from chest, waist and hip room.'], ['fit', 'stretch', 'closure'],
    ['coverage']),
  legging: policy([width.waist, width.hip, width.thigh], [rise, insideOrOutside],
    ['Compression, stretch and waist retention require separate evidence. A body chart is context only.'],
    ['fit', 'stretch', 'waistStructure']),
  baseLayer: policy([width.chest, length], [armhole, sleeves, width.hem, width.underbust],
    ['Stretch, layering and support can affect fit; body charts are separate.'], ['fit', 'stretch', 'layering']),
  bra: policy([width.underbust, width.chest], [armhole, neck],
    ['Check cup and band independently using consistent hook and stretch state. Separate body charts.'],
    ['fit', 'stretch', 'closure'], ['bodyChart']),
  innerBottom: policy([width.waist, width.hip], [rise, width.thigh, width.hem],
    ['Consider the rise, retention and stretch separately. Separate body recommendations from garment measurements.'],
    ['fit', 'stretch', 'waistStructure']),
  homewear: policy([width.chest, width.waist, width.hip, length],
    [armhole, sleeves, insideOrOutside, width.hem],
    ['Evaluate every verified component. Evidence for one component does not establish fit for the set.'],
    ['fit', 'stretch', 'waistStructure'], ['coverage']),
  unclassified: policy([], [width.chest, width.waist, width.hip, shoulder, length, insideOrOutside],
    ['Unclassified garment. Restrict evidence to verified common measurements and explain any limits.'],
    ['fit', 'stretch'], ['coverage']),
}

export const garmentPolicies = Object.freeze({
  cargo_pants: 'pants', casual_pants: 'pants', chino_cotton_pants: 'pants', comparison_group_bottom: 'pants',
  denim_pants: 'pants', other_standard_pants: 'pants', shorts: 'shorts', slacks_trousers: 'pants',
  sweat_jogger_pants: 'joggers', comparison_group_onepiece: 'onePiece', dress: 'dress',
  comparison_group_homewear: 'homewear', homewear_bottom: 'joggers', homewear_top: 'top', leggings: 'legging',
  anorak: 'outer', blazer: 'structuredOuter', blouson: 'outer', coat: 'outer', comparison_group_outerwear: 'outer',
  fleece_jacket: 'outer', jacket: 'outer', ma1: 'outer', mouton: 'structuredOuter', outer_vest: 'vest',
  puffer_jacket: 'puffer', puffer_vest: 'vest', trench_coat: 'outer', windbreaker: 'outer',
  comparison_group_skirt: 'skirt', skirt: 'skirt', base_layer_top: 'baseLayer', bodysuit_top: 'onePiece',
  cardigan: 'knit', comparison_group_top: 'top', hoodie: 'sweatshirt', knit_sweater: 'knit', knit_vest: 'knitVest',
  polo_shirt: 'polo', shirt_blouse: 'shirt', sleeveless_tshirt: 'sleeveLess', sports_top: 'baseLayer',
  sweatshirt: 'sweatshirt', tank_top: 'sleeveLess', tshirt: 'top', zip_hoodie: 'sweatshirt',
  comparison_group_innerwear: 'baseLayer', men_briefs: 'innerBottom', men_trunks: 'innerBottom',
  men_undershirt: 'baseLayer', women_bra: 'bra', women_camisole: 'sleeveLess', women_panty: 'innerBottom', women_slip: 'dress',
})

export const garmentCategoryPolicies = Object.freeze({
  tops: 'top', bottoms: 'pants', dresses: 'onePiece', outerwear: 'outer',
  skirts: 'skirt', underwear: 'baseLayer', leggings: 'legging', homewear: 'homewear',
})
const nonApparel = new Set(['shoes', 'accessories'])
const allowedStock = new Set(['available', 'soldOut', 'stopped', 'unknown'])
const represented = new Set(['FLAT_WIDTH', 'CIRCUMFERENCE', 'LENGTH', 'DEPTH', 'HEIGHT'])
const allowedFit = new Set(['slim', 'regular', 'semi_over', 'over'])
const allowedComfort = new Set(['good', 'small', 'large'])
const safeUnclassifiedAxes = new Set(policies.unclassified.secondary.flat())
const measurementsOnlyBasis = new Set([
  'armhole_method_unspecified', 'source_defined_rise_length', 'source_defined_total_length',
])
const attributeCodes = {
  fit: new Set(['skinny', 'slim', 'regular', 'relaxed', 'oversize', 'wide', 'straight', 'aline']),
  closure: new Set(['button', 'zip', 'open', 'pullover', 'hook', 'drawstring']),
  stretch: new Set(['nonStretch', 'negligible', 'slight', 'standard', 'present']),
  thickness: new Set(['thin', 'somewhatThin', 'standard', 'somewhatThick', 'thick']),
  shoulderStructure: new Set(['setIn', 'raglan', 'dropped', 'structured', 'sleeveless']),
  layering: new Set(['base', 'middle', 'outer']),
  waistStructure: new Set(['fixed', 'elastic', 'adjustable']),
  silhouette: new Set(['straight','tapered','barrel']),
  rise: new Set(['high','mid']),
  lining: new Set(['absent','present']),
  bodyFill: new Set(['downFeather']),
  insulation: new Set(['down', 'synthetic', 'none']),
}
const attributeSource = new Set(['retailer', 'officialChart', 'verifiedCatalog'])
const materialParts = new Set(['shell', 'lining', 'filling'])
const materialCodes = new Set(['acetate','acrylic','cashmere','cotton','cowLeather','hemp','linen',
  'lyocell','modal','nylon','otherFiber','pigLeather','polyester','polyurethane','sheepLeather','viscose','wool'])
const conditions = ['moreRoom', 'closerFit', 'shorterLength', 'longerLength', 'similarFit']
const detailLimit = 5
const compactCode = value => typeof value === 'string' && /^[A-Za-z][A-Za-z0-9_-]{0,95}$/.test(value) ? value : null
const knownOrUnknown = value => compactCode(value) ?? 'unknown'
const array = value => Array.isArray(value) ? value : []
const axisKey = ({ code, basis, representation, component, unit }) =>
  [code, basis, representation, component, unit].join('|')

function normalizeRow(row) {
  if (!row || !['canonical', 'verifiedSource', 'manualCanonical'].includes(row.provenance)) return null
  const { code, basis, component, representation, unit, value, provenance } = row
  if (!compactCode(code) || !compactCode(basis) || measurementsOnlyBasis.has(basis) ||
      !compactCode(component) || !represented.has(representation) || unit !== 'cm' ||
      typeof value !== 'number' || !Number.isFinite(value) || value <= 0) return null
  return { code, basis, component, representation, unit, value, provenance }
}

function distinctRows(rows) {
  const accepted = new Map()
  const rejected = new Set()
  for (const raw of rows) {
    const row = normalizeRow(raw)
    if (!row) continue
    const key = axisKey(row)
    if (accepted.has(key) && accepted.get(key).value !== row.value) rejected.add(key)
    else if (!accepted.has(key)) accepted.set(key, row)
  }
  for (const key of rejected) accepted.delete(key)
  return accepted
}

function fitPolicy(snapshot) {
  const c = snapshot.classification ?? {}
  const category = c.detailed_category_code ?? c.category_code
  const subtype = c.detailed_garment_type_code ?? c.garment_type_code
  const id = Object.hasOwn(garmentPolicies, subtype) ? garmentPolicies[subtype]
    : Object.hasOwn(garmentCategoryPolicies, category) && !subtype ? garmentCategoryPolicies[category] : 'unclassified'
  if (subtype === 'comparison_group_onepiece') {
    const base = policies[id]
    return { id, ...base, primary:base.primary.filter(axis=>!axis.includes('torso_length')),
      secondary:[...base.secondary,['torso_length']], missing:[] }
  }
  return { id, ...policies[id] }
}

function safeProductName(name) {
  if (typeof name !== 'string' || /[\u0000-\u001f\u007f@]|https?:|www\.|\b[0-9]{9,}\b|(?<!\d)(?:\+?\d{1,3}[- .])?\d{2,3}[- .]\d{3,4}[- .]\d{4}(?!\d)/i.test(name)) return null
  return name.slice(0, 160).trim() || null
}

function safeAttributes(snapshot, policy) {
  const relevant = new Set(policy.attributes)
  const verified = Object.entries(attributeCodes).flatMap(([key, codes]) => {
    const attr = snapshot.product_attributes?.[key]
    if (codes.has(attr?.value) && attributeSource.has(attr?.source)) {
      return [[key, { value: attr.value, source: attr.source, scope: 'product' }]]
    }
    return relevant.has(key) ? [[key, { value: 'unknown', source: 'unverified' }]] : []
  })
  return Object.fromEntries(verified)
}

function safeMaterials(snapshot) {
  const accepted = []
  const parts = array(snapshot.product_attributes?.materials)
  const counts = new Map()
  for (const part of parts) counts.set(part?.part, (counts.get(part?.part) ?? 0) + 1)
  for (const part of parts) {
    if (!materialParts.has(part?.part) || !attributeSource.has(part?.source) || counts.get(part.part) !== 1) continue
    const fibers = array(part.fibers)
    if (!fibers.length || new Set(fibers.map(fiber => fiber?.material)).size !== fibers.length ||
        fibers.some(fiber => !materialCodes.has(fiber?.material) || !Number.isFinite(fiber.percent) ||
          fiber.percent <= 0 || fiber.percent > 100) ||
        Math.abs(fibers.reduce((sum, fiber) => sum + fiber.percent, 0) - 100) > 1e-7) continue
    accepted.push({
      part: part.part, source: part.source, scope: 'product',
      fibers: fibers.map(({ material, percent }) => ({ material, percent })),
    })
  }
  return accepted
}

function candidateRows(snapshot, policy) {
  const seen = new Set()
  return array(snapshot.sizes).map((size, index) => {
    if (typeof size.id !== 'string' || !size.id || seen.has(size.id)) throw new Error('invalidSizeIdentity')
    seen.add(size.id)
    const all = distinctRows(array(size.normalized_measurements))
    const rows = policy.id === 'unclassified'
      ? new Map([...all].filter(([, row]) => safeUnclassifiedAxes.has(row.code))) : all
    return {
      id: size.id, label: size.label, stock: allowedStock.has(size.stock) ? size.stock : 'unknown',
      candidateKey: `s${index + 1}`, original_measurements: array(size.original_measurements), rows,
    }
  })
}

// Preserve all source rows. A sleeve on a short-sleeved item or the inseam
// of shorts is not evidence of a fit risk against a confirmed long style.
function comparableLength(code, target, source) {
  const differs=i=>target[i]!=="unknown" && source[i]!=="unknown" && target[i]!==source[i]
  if (["sleeve_length","sleeve_raglan_length","sleeve_center_back_length"].includes(code))return !differs(2)
  if (["inseam","outseam","skirt_length","pants_length"].includes(code))return !differs(1)
  if (["back_length","front_length","front_length_shoulder_to_hem","back_panel_length"].includes(code))return !differs(0)
  return true
}

function closetGroups(snapshot, rows, policy) {
  const targetLengths = [snapshot.classification?.body_length_code, snapshot.classification?.lower_length_code,
    snapshot.classification?.sleeve_length_code].map(knownOrUnknown)
  const identities = new Set()
  const availableAxes = new Set(rows.flatMap(row => [...row.rows.keys()]))
  const groups = new Map()
  for (const item of array(snapshot.garments)) {
    if (!item || typeof item.id !== 'string' || !item.id || identities.has(item.id)) throw new Error('invalidGarmentIdentity')
    identities.add(item.id)
    const fit = allowedFit.has(item.fit) ? item.fit : 'unknown'
    const comfort = allowedComfort.has(item.comfort) ? item.comfort : 'unrated'
    const subtype = knownOrUnknown(item.subtype)
    const audience = knownOrUnknown(item.audience)
    const length = [item.body_length_code, item.lower_length_code, item.sleeve_length_code].map(knownOrUnknown)
    const areas=areaFeedback(item)
    const grouping = [subtype, audience, fit, comfort, ...length, JSON.stringify(areas)].join('|')
    const originals = new Map([...distinctRows(array(item.normalized_measurements))]
      .filter(([axis]) => availableAxes.has(axis)))
    const measurements = new Map([...originals].filter(([,m])=>comparableLength(m.code,targetLengths,length)))
    const group = groups.get(grouping) ?? { subtype, audience, fit, comfort, length, areas, items: [], stats: new Map() }
    group.items.push({ item, measurements, originals })
    for (const [axis, measurement] of measurements) {
      if (!group.stats.has(axis)) group.stats.set(axis, [])
      group.stats.get(axis).push(measurement.value)
    }
    groups.set(grouping, group)
  }
  const target = snapshot.classification?.detailed_garment_type_code ?? snapshot.classification?.garment_type_code
  const rank = group => {
    const axes = new Set([...group.stats.keys()].map(axis => axis.split('|')[0]))
    const measuredCore = policy.primary.filter(choices => choices.some(code => axes.has(code))).length
    const lengthMismatch = group.length.filter((value, i) =>
      value !== 'unknown' && targetLengths[i] !== 'unknown' && value !== targetLengths[i]).length
    return [Number(group.subtype !== target), lengthMismatch, Number(group.comfort !== 'good'),
      -measuredCore, -group.stats.size]
  }
  return [...groups.entries()].sort(([a, left], [b, right]) => {
    const x = rank(left)
    const y = rank(right)
    const difference = x.findIndex((value, i) => value !== y[i])
    return difference < 0 ? (a < b ? -1 : 1) : x[difference] - y[difference]
  }).map(([, group], index) => {
    for (const observations of group.stats.values()) observations.sort((a, b) => a - b)
    return { ...group, key: `g${index + 1}` }
  })
}

function distribution(values) {
  const middle = Math.floor(values.length / 2)
  const center = values.length % 2 === 1 ? values[middle] : (values[middle - 1] + values[middle]) / 2
  return { center, lo: values[0], hi: values[values.length - 1], count: values.length }
}

function detailSample(groups, metricKeys) {
  const candidates = groups.flatMap(group => group.items.map(item => ({ group, ...item })))
    .filter(candidate => candidate.measurements.size > 0)
  const chosen = new Set()
  const classes = new Set()
  // Represent distinct feedback and fit before filling remaining positions.
  for (const candidate of candidates) {
    if (chosen.size === detailLimit) break
    const key = `${candidate.group.comfort}/${candidate.group.fit}`
    if (!classes.has(key)) {
      chosen.add(candidate)
      classes.add(key)
    }
  }
  for (const candidate of candidates) {
    if (chosen.size === detailLimit) break
    chosen.add(candidate)
  }
  return [...chosen].map(({ group, measurements }, index) => ({
    key: `c${index + 1}`, cohort: group.key,
    measurements: [...measurements].map(([axis, row]) => [metricKeys.get(axis), row.value]),
  }))
}

function addEvidence(state, row) {
  const { metricKeys, groups, facts } = state
  const modelMeasurements = []
  const displayMeasurements = []
  let comparable = false
  for (const [axis, m] of row.rows) {
    const metric = metricKeys.get(axis)
    const refs = []
    for (const group of groups) {
      const values = group.stats.get(axis)
      if (!values?.length) continue
      const key = `${row.candidateKey}.${metric}.${group.key}`
      const dist = distribution(values)
      const fact = {
        candidateKey: row.candidateKey, sizeID: row.id, cohortKey: group.key,
        code: m.code, basis: m.basis, component: m.component, representation: m.representation, unit: m.unit,
        target: m.value, ...dist, good: group.comfort === 'good' ? values.length : 0, delta: m.value - dist.center,
        garmentIds: group.items.filter(({ measurements }) => measurements.has(axis)).map(({ item }) => item.id),
      }
      facts[key] = fact
      refs.push([key, group.key, fact.delta])
      comparable = true
    }
    const selected = refs[0] ? facts[refs[0][0]] : null
    modelMeasurements.push([metric, m.value, refs])
    displayMeasurements.push({
      code: m.code, basis: m.basis, unit: m.unit, representation: m.representation, component: m.component,
      target: m.value, center: selected?.center ?? null, delta: selected?.delta ?? null, count: selected?.count ?? 0,
      good: selected?.good ?? 0, lo: selected?.lo ?? null, hi: selected?.hi ?? null, cohortKey: selected?.cohortKey ?? null,
    })
  }
  return { modelMeasurements, displayMeasurements, comparable }
}

export function buildFitEvidence(snapshot) {
  const policy = fitPolicy(snapshot)
  const attributes = safeAttributes(snapshot, policy)
  const rows = candidateRows(snapshot, policy)
  const groups = closetGroups(snapshot, rows, policy)
  const facts = Object.create(null)
  const metricKeys = new Map()
  const metricDefinitions = {}
  for (const row of rows) {
    for (const [axis, m] of row.rows) {
      if (metricKeys.has(axis)) continue
      const id = `m${metricKeys.size + 1}`
      metricKeys.set(axis, id)
      metricDefinitions[id] = [m.code, m.basis, m.unit, m.representation, m.component]
    }
  }
  const state = { metricKeys, groups, facts }
  const observedRows = rows.map(row => addEvidence(state, row))
  const hasComparable = observedRows.some(row => row.comparable)
  const applicable = snapshot.applicability !== 'nonApparel' &&
    !nonApparel.has(snapshot.classification?.detailed_category_code ?? snapshot.classification?.category_code)
  const hasPurchasable = rows.some(row => row.stock === 'available' || row.stock === 'unknown')
  const status = !applicable ? 'nonApparel' : !hasComparable ? 'noComparableData' : !hasPurchasable ? 'noPurchasableOptions' : 'ready'

  const uncertainty = new Set()
  const missing = new Set(policy.missing)
  const matchedGarments = groups.flatMap(group => group.items).filter(item => item.measurements.size > 0).length
  if (matchedGarments === 1) uncertainty.add('singleObservation')
  if (groups.some(group => group.comfort === 'unrated')) uncertainty.add('unrated')
  if (new Set(groups.filter(group => group.stats.size > 0).map(group => group.comfort)).size > 1) uncertainty.add('mixedFeedback')
  if (!groups.some(group => group.comfort === 'good' && group.stats.size > 0)) missing.add('feedback')
  if (!matchedGarments) missing.add('comparableGarment')
  if (rows.some(row => row.stock === 'unknown')) uncertainty.add('unknownStock')
  if (rows.some(row => row.rows.size < metricKeys.size || row.original_measurements.length > row.rows.size) ||
      observedRows.some(row => !row.comparable)) {
    uncertainty.add('partialMeasurements')
    missing.add('measurements')
  }
  // A retailer axis without a matching wardrobe basis is still displayed,
  // but cannot establish fit. Report that gap to the model for every row.
  const uncovered=observedRows.map(({displayMeasurements})=>policy.primary.filter(choices=>
    !displayMeasurements.some(m=>m.count>0 && choices.includes(m.code))))
  if (uncovered.some(axes=>axes.length)) {
    uncertainty.add('limitedEvidence')
    missing.add('coverage')
  }
  if (attributes.fit?.value === 'unknown') {
    uncertainty.add('unknownFit')
    missing.add('fit')
  }
  if (attributes.stretch?.value === 'unknown') {
    uncertainty.add('unknownStretch')
    missing.add('stretch')
  }
  if (attributes.shoulderStructure?.value === 'unknown') uncertainty.add('unknownShoulderStructure')
  if (snapshot.classification?.product_structure_code === 'UNKNOWN' || snapshot.applicability === 'limitedComponents') {
    uncertainty.add('unknownStructure')
    missing.add('structure')
  }
  if (snapshot.applicability === 'limitedComponents') missing.add('coverage')

  const category = snapshot.classification?.detailed_category_code ?? snapshot.classification?.category_code
  const subtype = snapshot.classification?.detailed_garment_type_code ?? snapshot.classification?.garment_type_code
  const outer = ['puffer','outer','structuredOuter','vest'].includes(policy.id)
  const allowedConditionCodes = outer ? [...conditions,'thinInner','layering'] : conditions
  const modelInput = {
    policyVersion: FIT_POLICY_VERSION,
    product: {
      name: safeProductName(snapshot.product_name), brand: safeProductName(snapshot.brand_name),
      attributeVersion: snapshot.attribute_version === 'retailer-fields-1' ? 'retailer-fields-1' : null,
      category: knownOrUnknown(category),
      subtype: knownOrUnknown(subtype), audience: knownOrUnknown(snapshot.classification?.audience_code),
      structure: knownOrUnknown(snapshot.classification?.product_structure_code),
      scope: snapshot.applicability === 'limitedComponents' ? 'partialComponents' : 'garment',
      comparisonGroup: typeof snapshot.group_code === 'string' && /^[A-G]$/.test(snapshot.group_code) ? snapshot.group_code : null,
      lengths: [snapshot.classification?.body_length_code, snapshot.classification?.lower_length_code,
        snapshot.classification?.sleeve_length_code].map(knownOrUnknown),
      provenance: compactCode(snapshot.source) ?? 'unknown', attributes, materials: safeMaterials(snapshot),
    },
    // Explicit intent and historical garment feedback are different inputs.
    userPreference: snapshot.user_preference?.source === 'ownerExplicit' && allowedFit.has(snapshot.user_preference.value)
      ? snapshot.user_preference.value : null,
    preferenceScope: snapshot.user_preference?.source==='ownerExplicit' && allowedFit.has(snapshot.user_preference.value)
      ? snapshot.user_preference.scope === 'garmentType' ? 'garmentType' : 'global' : null,
    wearPurpose: snapshot.wear_purpose?.source==='ownerExplicit' && ['similarFit','thickInner'].includes(snapshot.wear_purpose.value)
      ? snapshot.wear_purpose.value : null,
    policy,
    uncertaintyCodes: [...uncertainty], missingEvidenceCodes: [...missing], allowedConditionCodes,
    metricDefinitions,
    closet: {
      cohortColumns: ['key', 'garmentType', 'audience', 'fit', 'feedback', 'lengths', 'garmentCount', 'observations'],
      cohorts: groups.map(group => [
        group.key, group.subtype, group.audience, group.fit, group.comfort, group.length, group.items.length,
        [...group.stats].map(([axis, values]) => {
          const d = distribution(values)
          return [metricKeys.get(axis), d.center, d.lo, d.hi, d.count]
        }),
      ]),
      distributionColumns: ['metric', 'median', 'observedLow', 'observedHigh', 'count'],
      sample: detailSample(groups, metricKeys),
      ownerClosetComparable: matchedGarments,
    },
    sizes: rows.map((row, index) => ({
      key: row.candidateKey, stock: row.stock, measurements: observedRows[index].modelMeasurements,
      unresolvedCount: Math.max(0, row.original_measurements.length - row.rows.size),
      comparable: observedRows[index].comparable, missingPrimary: uncovered[index],
    })),
    measurementColumns: ['metric', 'target', 'comparisonRefs'],
    comparisonColumns: ['ref', 'cohort', 'targetMinusObservedMedian'],
  }
  modelInput.wear=wearGuide(policy,modelInput.product,metricDefinitions,groups,observedRows)
  if(modelInput.wear.absentFromComparableChart.length || modelInput.wear.noMatchingWardrobeBasis.length){
    if(!modelInput.missingEvidenceCodes.includes('coverage'))modelInput.missingEvidenceCodes.push('coverage')
    if(!modelInput.uncertaintyCodes.includes('limitedEvidence'))modelInput.uncertaintyCodes.push('limitedEvidence')
  }
  const sizes = rows.map((row, index) => ({
    id: row.id, label: row.label, stock: row.stock, candidateKey: row.candidateKey,
    measurements: observedRows[index].displayMeasurements, original_measurements: row.original_measurements,
  }))
  const garments = groups.flatMap(group => group.items)
    .filter(({ measurements }) => measurements.size > 0)
    .map(({ item, originals: measurements }) => ({
      id: item.id, name: item.name, size: item.size,
      comfort: allowedComfort.has(item.comfort) ? item.comfort : null,
      fit: allowedFit.has(item.fit) ? item.fit : null,
      measurements: [...measurements.values()].map(({ code, basis, unit, component, representation, value }) =>
        ({ code, basis, unit, component, representation, value })),
    }))
  return { policyVersion: FIT_POLICY_VERSION, status, modelInput, sizes, facts, garments,
    limits: { detailedClosetItems: detailLimit, candidateCount: rows.length, comparableGarmentCount: matchedGarments } }
}
