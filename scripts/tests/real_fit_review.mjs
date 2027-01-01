#!/usr/bin/env node
/**
 * Independent, local read-back of saved QA inputs, responses and receipts.
 * Usage: node scripts/tests/real_fit_review.mjs PRIVATE_DIRECTORY CASE [CASE...]
 * Inputs are CASE.in, CASE.out, CASE.check and optionally CASE.model.
 * Results contain only fixed audit codes, case ordinals, and counts.
 */
import { readFileSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { isDeepStrictEqual } from 'node:util'

const SCHEMA = 'fit_decision_v2'
const UUID = /^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i
const WORD = /^[A-Za-z][\w-]{0,95}$/
const STOCK = new Set(['available', 'unknown', 'soldOut', 'stopped'])
const COMFORT = new Set(['good', 'small', 'large'])
const FIT = new Set(['slim', 'regular', 'semi_over', 'over'])
const PROVENANCE = new Set(['canonical', 'verifiedSource', 'manualCanonical'])
const REPRESENTATION = new Set(['FLAT_WIDTH', 'CIRCUMFERENCE', 'LENGTH', 'DEPTH', 'HEIGHT'])
const INCOMPATIBLE_BASIS = new Set(['armhole_method_unspecified', 'source_defined_rise_length', 'source_defined_total_length'])
const PICK = new Set(['recommend', 'conditional', 'tryOn'])
const CONDITIONS = new Set(['moreRoom', 'closerFit', 'layering', 'shorterLength', 'longerLength', 'checkFit', 'thinInner', 'similarFit'])
const FAILURE = new Set(['consentRequired', 'noComparableData', 'disabled', 'quota', 'timeout',
  'provider', 'invalidResponse', 'stale', 'unavailable', 'tooLarge', 'duplicate', 'soldOut', 'nonApparel'])
const identified = value => typeof value === 'string' && WORD.test(value)
const axis = record => JSON.stringify([record.code, record.basis, record.unit, record.component, record.representation])
const equal = isDeepStrictEqual
const near = (a, b) => typeof a === 'number' && typeof b === 'number' && Number.isFinite(a) &&
  Number.isFinite(b) && Math.abs(a - b) <= 1e-7
const unique = values => new Set(values).size === values.length
const nullable = value => value ?? null
const solidNumber = value => typeof value === 'number' && Number.isFinite(value) && value > 0
const ordered = values => [...values].sort()
const stock = value => STOCK.has(value) ? value : 'unknown'
const tuple = (rows, project) => ordered(rows.map(row => JSON.stringify(project(row))))
const originalIdentity = row => [row.key, nullable(row.label), nullable(row.value), nullable(row.unit), nullable(row.parser)]
const originalContext = (row, reason) => [...originalIdentity(row), nullable(row.source), nullable(reason)]
const normalizedIdentity = row => [axis(row), row.value, row.provenance]

function read(dir, stem, extension, optional = false) {
  try {
    const path = join(dir, stem + extension)
    const info = statSync(path)
    if (!info.isFile() || info.size > 25 * 1024 * 1024) return { error: true }
    return { value: JSON.parse(readFileSync(path, 'utf8')) }
  } catch (error) {
    return optional && error?.code === 'ENOENT' ? { missing: true } : { error: true }
  }
}

function object(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}

function index(rows, select) {
  const result = new Map()
  for (const row of rows) {
    const key = select(row)
    if (key === null || key === undefined || result.has(key)) return null
    result.set(key, row)
  }
  return result
}

function checkedAxes(rows) {
  const options = new Map()
  for (const row of rows) {
    if (!PROVENANCE.has(row.provenance) || !REPRESENTATION.has(row.representation) ||
        !identified(row.code) || !identified(row.basis) || !identified(row.component) ||
        INCOMPATIBLE_BASIS.has(row.basis) || row.unit !== 'cm' || !solidNumber(row.value)) continue
    const key = axis(row)
    if (!options.has(key)) options.set(key, new Set())
    options.get(key).add(row.value)
  }
  return new Map([...options].filter(([, values]) => values.size === 1)
    .map(([key, values]) => [key, values.values().next().value]))
}

function cohort(item) {
  const defined = value => identified(value) ? value : null
  return JSON.stringify([defined(item.subtype), defined(item.audience), FIT.has(item.fit) ? item.fit : null,
    COMFORT.has(item.comfort) ? item.comfort : null,
    defined(item.body_length_code), defined(item.lower_length_code), defined(item.sleeve_length_code),
    Object.entries(item.area_feedback ?? {}).filter(([part,state])=>
      ['chest','waist','hip','shoulder','thigh','length','sleeve','torso','armhole'].includes(part) && COMFORT.has(state)).sort()])
}

function statistics(rows) {
  const values = rows.map(row => row.value).sort((a, b) => a - b)
  const midpoint = Math.floor(values.length / 2)
  return {
    center: (values[midpoint] + values[Math.floor((values.length - 1) / 2)]) / 2,
    lo: values[0], hi: values[values.length - 1], count: values.length,
    good: rows.filter(row => row.comfort === 'good').length,
  }
}

function verdictSelection(decision, model, candidates, facts, check) {
  const resolve = candidate => candidate === null ? null : candidates.get(candidate)
  const keys = [...new Set([...facts.values()].filter(fact => fact.comparisonSizeId == null)
    .map(fact => fact.ref.slice(fact.ref.indexOf('.') + 1)))]
  function selections(roles, candidate, allowed) {
    if (!object(roles) || !equal(ordered(Object.keys(roles)), ordered(keys)) ||
        keys.some(key => roles[key] !== 'skip' && (!allowed.includes(roles[key]) || !candidates.has(candidate)))) {
      return null
    }
    return allowed.map(role => keys.filter(key => roles[key] === role).map(key => candidate + '.' + key))
  }
  let reason = model.reasonRefs, risk = model.riskRefs
  let benefit = model.alternativeBenefitRefs, cost = model.alternativeCostRefs
  if (model.primaryRoles !== undefined || model.alternativeRoles !== undefined) {
    const primary = selections(model.primaryRoles, model.primarySizeID, ['reason', 'risk'])
    const alternative = selections(model.alternativeRoles, model.alternativeSizeID, ['benefit', 'cost'])
    if (!primary || !alternative) {
      check(false, 'MODEL_SELECTION_CHANGED')
      return
    }
    ;[reason, risk] = primary
    ;[benefit, cost] = alternative
  }
  const holds = Array.isArray(model.holdEvidenceBySize)
    ? model.holdEvidenceBySize.map(row => ({ sizeID: resolve(row.sizeID), refs: row.refs }))
    : null
  const trade = list => Array.isArray(list) ? list.map(key => 'trade.' + key) : null
  check(model.schemaVersion === SCHEMA && model.verdict === decision.verdict &&
    resolve(model.primarySizeID) === decision.primarySizeID && resolve(model.alternativeSizeID) === decision.alternativeSizeID &&
    model.conditionCode === decision.conditionCode && equal(reason, decision.reasonRefs) &&
    equal(risk, decision.riskRefs) && equal(model.uncertaintyCodes, decision.uncertaintyCodes) &&
    equal(model.missingEvidenceCodes, decision.missingEvidenceCodes) &&
    equal(holds, decision.holdEvidenceBySize) && equal(trade(benefit), decision.alternativeBenefitRefs) &&
    equal(trade(cost), decision.alternativeCostRefs), 'MODEL_SELECTION_CHANGED')
}

function audit(input, snapshot, receipt, model) {
  const failures = new Set()
  const check = (condition, code) => { if (!condition) failures.add(code) }
  let modelSelection = 'NOT_APPLICABLE'
  const totals = { sizes: 0, sourceRows: 0, normalizedRows: 0, sourceAxesExcluded: 0,
    closetRows: 0, facts: 0, comparisonSizeFacts: 0, negative: 0, zero: 0, positive: 0 }
  const p = input?.p, raw = input?.raw
  if (!object(p) || !object(raw) || !object(snapshot)) return { status: 'FAIL', issues: ['CONTRACT_INPUT_INVALID'] }

  const request = object(input.body) ? input.body : null
  check(snapshot.schemaVersion === SCHEMA && raw.schema_version === 'fit_evidence_v2', 'SCHEMA_MISMATCH')
  check([raw.owner_id, raw.request_id, raw.product_id, raw.variant_id].every(id => typeof id === 'string' && UUID.test(id)) &&
    raw.owner_id === snapshot.ownerId && raw.request_id === snapshot.requestId && raw.product_id === snapshot.productId &&
    raw.variant_id === snapshot.variantId && raw.product_id === p.id && raw.variant_id === p.variant_id &&
    raw.input_version === snapshot.inputVersion && /^[a-f0-9]{64}$/.test(raw.input_version) &&
    raw.group_code === snapshot.groupCode && raw.requested_group === snapshot.requestedGroup,
  'SNAPSHOT_IDENTITY_MISMATCH')
  check(raw.product_name === p.product_name && raw.product_name === snapshot.productName &&
    raw.source === p.source_code && raw.product_key === p.source_product_key && raw.variant_key === p.source_variant_key &&
    nullable(raw.source_url) === nullable(p.canonical_url) && nullable(raw.source_url) === nullable(snapshot.sourceURL) &&
    nullable(raw.color) === nullable(snapshot.color) && nullable(raw.color) === nullable(p.color_code) &&
    (snapshot.sourceVariantKey === undefined || snapshot.sourceVariantKey === raw.variant_key), 'PRODUCT_FACTS_CHANGED')
  if (request) {
    check(request.action === 'size_decision_v2' && request.requestId === raw.request_id &&
      request.productId === raw.product_id && request.variantId === raw.variant_id &&
      nullable(request.requestedGroup) === nullable(raw.requested_group), 'REQUEST_IDENTITY_MISMATCH')
  }
  if (![p.sizes, raw.sizes, snapshot.sizes, raw.garments, snapshot.garments, snapshot.facts].every(Array.isArray)) {
    return { status: 'FAIL', issues: ['RESULT_ARRAYS_MISSING'] }
  }

  const candidateList = raw.sizes.map(row => row.id)
  const productSizes = index(p.sizes, row => row.size_id)
  const wireSizes = index(snapshot.sizes, row => row.id)
  const rawCloset = index(raw.garments, row => row.id)
  const wireCloset = index(snapshot.garments, row => row.id)
  const facts = index(snapshot.facts, row => row.ref)
  if (![productSizes, wireSizes, rawCloset, wireCloset, facts].every(Boolean)) {
    return { status: 'FAIL', issues: ['DUPLICATE_OR_MISSING_IDENTITY'] }
  }
  totals.sizes = candidateList.length
  check(candidateList.every(id => typeof id === 'string' && UUID.test(id)) && unique(candidateList) &&
    equal(candidateList, snapshot.sizes.map(row => row.id)) &&
    equal(ordered(candidateList), ordered(productSizes.keys())) &&
    (!Number.isInteger(p.size_count) || p.size_count === candidateList.length), 'SIZE_SET_OR_ORDER_CHANGED')
  if (request) {
    check(Array.isArray(request.sizeIds) && unique(request.sizeIds) &&
      equal(ordered(request.sizeIds), ordered(candidateList)), 'REQUEST_SIZE_SET_CHANGED')
  }
  const candidates = new Map(candidateList.map((id, offset) => ['s' + (offset + 1), id]))
  const targets = new Map()
  const allAxes = new Set()
  const displayed = new Map()
  const metrics = new Map()
  for (const rawSize of raw.sizes) {
    const row = wireSizes.get(rawSize.id)
    const db = productSizes.get(rawSize.id)
    if (!row || !db) continue
    check(db.size_label === rawSize.label && rawSize.label === row.label &&
      stock(db.stock) === stock(rawSize.stock) && stock(rawSize.stock) === row.stock &&
      STOCK.has(rawSize.stock) && STOCK.has(row.stock), 'SIZE_LABEL_OR_STOCK_CHANGED')
    if (![db.original_measurements, rawSize.original_measurements, row.originalMeasurements,
      db.normalized_measurements, rawSize.normalized_measurements, row.measurements].every(Array.isArray)) {
      check(false, 'MEASUREMENT_ARRAY_MISSING')
      continue
    }
    totals.sourceRows += rawSize.original_measurements.length
    check(equal(tuple(db.original_measurements, originalIdentity),
      tuple(rawSize.original_measurements, originalIdentity)), 'DATABASE_ORIGINAL_MEASUREMENTS_CHANGED')
    check(equal(tuple(rawSize.original_measurements, raw => originalContext(raw, raw.uncomparable_reason)),
      tuple(row.originalMeasurements, value => originalContext(value, value.uncomparableReason))),
    'SAVED_ORIGINAL_MEASUREMENTS_CHANGED')

    const database = new Set(db.normalized_measurements.map(metric => JSON.stringify(normalizedIdentity(metric))))
    check(rawSize.normalized_measurements.every(metric => database.has(JSON.stringify(normalizedIdentity(metric)))),
      'DATABASE_NORMALIZED_MEASUREMENT_UNVERIFIED')
    const approved = checkedAxes(rawSize.normalized_measurements)
    const shown = index(row.measurements, axis)
    if (!shown) {
      check(false, 'DISPLAYED_MEASUREMENT_DUPLICATED')
      continue
    }
    totals.normalizedRows += shown.size
    check(equal([...shown.keys()], [...approved.keys()].filter(key => shown.has(key))), 'MEASUREMENT_ORDER_CHANGED')
    for (const [key, metric] of shown) {
      if (!metrics.has(key)) metrics.set(key, 'm' + (metrics.size + 1))
      allAxes.add(key)
      check(approved.has(key) && near(metric.target, approved.get(key)), 'DISPLAYED_MEASUREMENT_UNVERIFIED')
    }
    for (const key of approved.keys()) if (!shown.has(key)) totals.sourceAxesExcluded += 1
    targets.set(rawSize.id, approved)
    displayed.set(rawSize.id, shown)
  }

  // Rebuild eligible axes independently. Sources stay in the receipt even
  // when different confirmed garment lengths preclude a meaningful delta.
  const lengthField = new Map([
    ...['sleeve_length', 'sleeve_raglan_length', 'sleeve_center_back_length'].map(k => [k, 'sleeve_length_code']),
    ...['outseam', 'inseam', 'pants_length', 'skirt_length'].map(k => [k, 'lower_length_code']),
    ...['back_length', 'front_length', 'front_length_shoulder_to_hem', 'back_panel_length'].map(k => [k, 'body_length_code']),
  ])
  const groupsByAxis = new Map()
  for (const [id, garment] of rawCloset) {
    check(typeof id === 'string' && UUID.test(id), 'CLOSET_ID_INVALID')
    if (!Array.isArray(garment.normalized_measurements)) {
      check(false, 'CLOSET_MEASUREMENTS_MISSING')
      continue
    }
    const basedOn = [...checkedAxes(garment.normalized_measurements)].filter(([key]) => allAxes.has(key))
    const comparable = basedOn.filter(([key]) => {
      if (!/^garment-policy-v2\.[3-6]$/.test(snapshot.policyVersion)) return true
      const field = lengthField.get(JSON.parse(key)[0])
      const target = raw.classification?.[field]
      const source = garment[field]
      return !field || !target || !source || target === 'unknown' || source === 'unknown' || target === source
    })
    const saved = wireCloset.get(id)
    const comfort = COMFORT.has(garment.comfort) ? garment.comfort : null
    const fit = FIT.has(garment.fit) ? garment.fit : null
    check((comparable.length > 0) === Boolean(saved), 'CLOSET_ITEM_COVERAGE_MISMATCH')
    if (saved) {
      const measurements = Array.isArray(saved.measurements) ? index(saved.measurements, axis) : null
      totals.closetRows += saved.measurements?.length ?? 0
      check(saved.name === garment.name && saved.size === garment.size && saved.comfort === comfort &&
        saved.fit === fit && measurements?.size === basedOn.length &&
        basedOn.every(([key, value]) => near(measurements?.get(key)?.value, value)), 'CLOSET_SNAPSHOT_CHANGED')
    }
    for (const [key, value] of comparable) {
      const grouping = cohort(garment)
      const cohorts = groupsByAxis.get(key) ?? new Map()
      const members = cohorts.get(grouping) ?? []
      members.push({ id, value, comfort })
      cohorts.set(grouping, members)
      groupsByAxis.set(key, cohorts)
    }
  }
  check([...wireCloset.keys()].every(id => rawCloset.has(id)), 'UNKNOWN_CLOSET_IDENTITY')

  const exactGroups = new Map()
  const cohortKeyByIdentity = new Map()
  const identityByCohortKey = new Map()
  for (const fact of facts.values()) {
    const key = axis(fact)
    totals.facts += 1
    totals.negative += Number(fact.delta < -1e-7)
    totals.zero += Number(near(fact.delta, 0))
    totals.positive += Number(fact.delta > 1e-7)
    check(wireSizes.has(fact.sizeId) && displayed.get(fact.sizeId)?.has(key) &&
      near(targets.get(fact.sizeId)?.get(key), fact.target) &&
      near(fact.delta, fact.target - fact.center), 'FACT_TARGET_OR_DELTA_CHANGED')
    const expectedCandidate = 's' + (candidateList.indexOf(fact.sizeId) + 1)
    const match = /^(trade\.)?(s[1-9]\d*)\.(m[1-9]\d*)\.(g[1-9]\d*)$/.exec(fact.ref)
    check(match?.[2] === expectedCandidate && match?.[3] === metrics.get(key), 'FACT_OPTION_OR_METRIC_ALIAS_CHANGED')
    if (fact.comparisonSizeId != null) {
      totals.comparisonSizeFacts += 1
      const original = facts.get(fact.ref.slice('trade.'.length))
      check(Boolean(match?.[1]) && fact.comparisonSizeId !== fact.sizeId &&
        wireSizes.has(fact.comparisonSizeId) && displayed.get(fact.comparisonSizeId)?.has(key) &&
        near(targets.get(fact.comparisonSizeId)?.get(key), fact.center) && fact.count === 0 && fact.good === 0 &&
        original?.sizeId === fact.sizeId && axis(original ?? {}) === key &&
        !near(fact.target, fact.center), 'TRADEOFF_COMPARE_BASIS_MISMATCH')
      continue
    }
    const ids = fact.garmentIds
    if (!Array.isArray(ids) || !ids.length || !unique(ids) || ids.some(id => !rawCloset.has(id))) {
      check(false, 'FACT_CLOSET_IDENTITIES_INVALID')
      continue
    }
    const identity = cohort(rawCloset.get(ids[0]))
    const approved = groupsByAxis.get(key)?.get(identity)
    if (!approved) {
      check(false, 'MEASUREMENT_METHOD_INCOMPATIBLE')
      continue
    }
    const proof = statistics(approved)
    check(equal(ordered(ids), ordered(approved.map(row => row.id))) &&
      fact.cohortKey === match?.[4] && !match?.[1] &&
      near(fact.center, proof.center) && fact.count === proof.count && fact.good === proof.good,
    'COHORT_MEMBERS_OR_STATISTICS_CHANGED')
    const priorKey = cohortKeyByIdentity.get(identity)
    const priorIdentity = identityByCohortKey.get(fact.cohortKey)
    check((priorKey === undefined || priorKey === fact.cohortKey) &&
      (priorIdentity === undefined || priorIdentity === identity), 'COHORTS_COMBINED_OR_SPLIT')
    cohortKeyByIdentity.set(identity, fact.cohortKey)
    identityByCohortKey.set(fact.cohortKey, identity)
    const factKey = JSON.stringify([fact.sizeId, key, fact.cohortKey])
    check(!exactGroups.has(factKey), 'COHORT_MEASUREMENT_DUPLICATED')
    exactGroups.set(factKey, { ...proof, delta: fact.delta, target: fact.target })
  }
  for (const [size, rows] of displayed) {
    for (const [key, row] of rows) {
      const cohorts = groupsByAxis.get(key) ?? new Map()
      for (const identity of cohorts.keys()) {
        check(exactGroups.has(JSON.stringify([size, key, cohortKeyByIdentity.get(identity)])), 'COMPATIBLE_COHORT_DROPPED')
      }
      const selected = exactGroups.get(JSON.stringify([size, key, row.cohortKey]))
      if (!cohorts.size) {
        check(row.center == null && row.delta == null && row.count === 0 && row.good === 0 &&
          row.lo == null && row.hi == null && row.cohortKey == null, 'MISSING_MEASUREMENT_WAS_FILLED')
      } else {
        check(selected && near(row.center, selected.center) && near(row.delta, selected.delta) &&
          row.count === selected.count && row.good === selected.good && near(row.lo, selected.lo) &&
          near(row.hi, selected.hi), 'DISPLAYED_COMPARISON_CHANGED')
      }
    }
  }

  const decision = snapshot.decision
  if (snapshot.origin === 'ai') {
    modelSelection = model.missing ? 'NOT_RUN' : 'FAIL'
    check(snapshot.state === 'ready' && snapshot.failureCode == null && object(decision), 'AI_ORIGIN_OR_STATE_MISMATCH')
    if (object(decision)) {
      const choose = PICK.has(decision.verdict)
      const owner = decision.primarySizeID
      const alternate = decision.alternativeSizeID
      const possible = new Set(snapshot.sizes.filter(row => ['available', 'unknown'].includes(row.stock)).map(row => row.id))
      const refsFor = (refs, size, compare = null) => Array.isArray(refs) && unique(refs) && refs.every(ref => {
        const fact = facts.get(ref)
        return fact?.sizeId === size && nullable(fact?.comparisonSizeId) === compare
      })
      check(decision.schemaVersion === SCHEMA && (choose || ['hold', 'insufficientEvidence'].includes(decision.verdict)) &&
        (choose ? possible.has(owner) && decision.reasonRefs?.length > 0 :
          owner === null && alternate === null && decision.reasonRefs?.length === 0 && decision.riskRefs?.length === 0) &&
        refsFor(decision.reasonRefs, owner) && refsFor(decision.riskRefs, owner), 'VERDICT_OR_PRIMARY_INVALID')
      check(alternate === null ? decision.alternativeBenefitRefs?.length === 0 && decision.alternativeCostRefs?.length === 0 :
        choose && alternate !== owner && possible.has(alternate) && decision.alternativeBenefitRefs?.length > 0 &&
        refsFor(decision.alternativeBenefitRefs, alternate, owner) && refsFor(decision.alternativeCostRefs, alternate, owner),
      'ALTERNATIVE_OR_STOCK_INVALID')
      const holds = decision.holdEvidenceBySize
      check(Array.isArray(holds) && (decision.verdict === 'hold' ?
        equal(ordered(possible), ordered(holds.map(row => row.sizeID))) &&
        holds.every(row => row.refs?.length > 0 && refsFor(row.refs, row.sizeID)) : holds.length === 0),
      'HOLD_EVIDENCE_MISMATCH')
      check((decision.verdict === 'conditional' ? CONDITIONS.has(decision.conditionCode) : decision.conditionCode === null) &&
        Array.isArray(decision.uncertaintyCodes) && Array.isArray(decision.missingEvidenceCodes) &&
        (decision.verdict === 'insufficientEvidence') === (decision.missingEvidenceCodes?.length > 0) &&
        (decision.verdict !== 'tryOn' || (decision.riskRefs?.length ?? 0) + (decision.uncertaintyCodes?.length ?? 0) > 0),
      'CONDITION_OR_EVIDENCE_MISMATCH')
      const tradeRefs = (Array.isArray(decision.alternativeBenefitRefs) ? decision.alternativeBenefitRefs : [])
        .concat(Array.isArray(decision.alternativeCostRefs) ? decision.alternativeCostRefs : [])
      check(unique(tradeRefs) && equal(ordered(tradeRefs),
        ordered(snapshot.facts.filter(fact => fact.comparisonSizeId != null).map(fact => fact.ref))),
      'UNSELECTED_TRADEOFF_FACT_PRESENT')
      if (model.value) {
        verdictSelection(decision, model.value, candidates, facts, check)
        modelSelection = failures.has('MODEL_SELECTION_CHANGED') ? 'FAIL' : 'PASS'
      }
    }
  } else {
    const reason = snapshot.failureCode
    const state = reason === 'consentRequired' ? 'consentRequired'
      : ['noComparableData', 'nonApparel'].includes(reason) ? 'noComparableData' : 'unavailable'
    check(snapshot.origin === 'measurementsOnly' && decision === null && snapshot.cacheHit === false &&
      FAILURE.has(reason) && snapshot.state === state && totals.comparisonSizeFacts === 0,
    'FAILED_RESPONSE_CONTAINS_PURCHASE_DECISION')
  }

  const shouldSave = snapshot.origin === 'ai'
  const mayStoreMeasurements = request?.checkOnly !== true && snapshot.state !== 'noComparableData'
  const saved = receipt.value
  const stored = Array.isArray(saved) && saved.length === 3 && saved[0] === true &&
    saved[1] === 1 && Number.isInteger(saved[2]) && saved[2] >= 1
  if (!receipt.missing) {
    const noSave = Array.isArray(saved) && saved.length === 3 && saved[0] === false &&
      saved[1] === 0 && Number.isInteger(saved[2]) && saved[2] >= 0
    check(shouldSave ? stored : mayStoreMeasurements ? stored || noSave : noSave, 'PERSISTENCE_RECEIPT_INVALID')
  }
  const state = failures.size ? 'FAIL' : shouldSave && receipt.missing ? 'BLOCKED' : 'PASS'
  return {
    status: state, evidence: totals, normalizedCoverage: totals.sourceAxesExcluded ? 'PARTIAL' : 'COMPLETE',
    ai: snapshot.origin === 'ai' ? 'AI' : 'MEASUREMENTS_ONLY',
    modelSelection,
    storage: stored ? 'CONFIRMED' : receipt.missing ? (shouldSave ? 'BLOCKED' : 'NOT_CHECKED') : 'UNSAVED',
    issues: [...failures].sort(),
  }
}

function run(directory, stem) {
  const input = read(directory, stem, '.in')
  const snapshot = read(directory, stem, '.out')
  const receipt = read(directory, stem, '.check', true)
  const model = read(directory, stem, '.model', true)
  if (input.error || snapshot.error) return { status: 'BLOCKED', issues: ['INPUT_OR_SNAPSHOT_UNREADABLE'] }
  if (receipt.error || model.error) return { status: 'FAIL', issues: ['RECEIPT_OR_MODEL_FILE_INVALID'] }
  if (!model.missing && !object(model.value)) return { status: 'FAIL', issues: ['MODEL_JSON_NOT_AN_OBJECT'] }
  try { return audit(input.value, snapshot.value, receipt, model) }
  catch { return { status: 'FAIL', issues: ['CONTRACT_STRUCTURE_INVALID'] } }
}

const [directory, ...cases] = process.argv.slice(2)
if (!directory || !cases.length || cases.some(name => !/^[A-Za-z][\w-]{0,63}$/.test(name))) {
  process.stderr.write('Usage: node scripts/tests/real_fit_review.mjs PRIVATE_DIRECTORY CASE [CASE...]\n')
  process.exitCode = 64
} else {
  const results = cases.map((stem, ordinal) => ({ case: ordinal + 1, ...run(directory, stem) }))
  process.stdout.write(JSON.stringify({ results }, null, 2) + '\n')
  if (results.some(result => result.status === 'FAIL')) process.exitCode = 1
  else if (results.some(result => result.status === 'BLOCKED')) process.exitCode = 2
}
