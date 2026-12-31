export const sizeDecisionAction = "size_decision_v1"

// These are the measurement codes understood by the app's sizing table.
const measurementCodes = new Set([
  "chest_width", "chest_circumference", "shoulder_width", "back_length",
  "front_length_shoulder_to_hem", "total_length", "source_total_length",
  "sleeve_length", "sleeve_center_back_length", "waist_width",
  "waist_circumference", "hip_width", "hip_circumference", "inseam", "outseam",
  "hem_width", "hem_circumference", "thigh_width", "thigh_circumference",
  "front_rise", "source_rise_length", "back_width", "upper_arm_width",
])

function exactKeys(value, keys) {
  return value !== null && typeof value === "object" && !Array.isArray(value) &&
    Object.keys(value).length === keys.length && keys.every(key => Object.hasOwn(value, key))
}

function boundedInteger(value, lower, upper) {
  return Number.isInteger(value) && value >= lower && value <= upper
}

function validDelta(value) {
  return Number.isFinite(value) && Math.abs(value) <= 300 && Number(value.toFixed(2)) === value
}

export function validateSizeDecision(body) {
  const guidance = body?.guidance === true
  const keys = ["action", "consent", "group", "options"]
  if (guidance) keys.push("guidance")
  if (!exactKeys(body, keys) ||
      body.action !== sizeDecisionAction || body.consent !== true ||
      typeof body.group !== "string" || body.group.length !== 1 || !/^[A-G]$/.test(body.group) ||
      !Array.isArray(body.options) || !boundedInteger(body.options.length, 1, 12)) throw Error("input")

  let codes
  const options = body.options.map(option => {
    if (!exactKeys(option, ["count", "good", "axes"]) || !boundedInteger(option.count, 1, 1000) ||
        !boundedInteger(option.good, 0, option.count) || !Array.isArray(option.axes) ||
        !boundedInteger(option.axes.length, 1, 8)) throw Error("input")
    const axes = option.axes.map(axis => {
      if (!exactKeys(axis, ["code", "delta", "step", "weight", "near"]) ||
          !measurementCodes.has(axis.code) || !validDelta(axis.delta) ||
          !Number.isFinite(axis.step) || axis.step <= 0 || axis.step > 100 ||
          !Number.isFinite(axis.weight) || axis.weight <= 0 || axis.weight > 20 ||
          !boundedInteger(axis.near, 0, option.count)) throw Error("input")
      return {code:axis.code, delta:axis.delta, step:axis.step, weight:axis.weight, near:axis.near}
    })
    const axisCodes = axes.map(axis => axis.code)
    if (new Set(axisCodes).size !== axisCodes.length ||
        (codes && (codes.length !== axes.length ||
          !axisCodes.every((code, index) => code === codes[index])))) throw Error("input")
    codes = axisCodes
    return {count:option.count, good:option.good, axes}
  })
  return guidance ? {group:body.group, options, guidance:true} : {group:body.group, options}
}

const measurementInstructions =
  'Choose the best supported clothing size option or advise holding the purchase. ' +
  'The group is A tops, B outerwear, C pants, D skirts, E dresses, F underwear, G homewear. ' +
  'Options are in the order given. Axes have the same order in every option. ' +
  'Delta is the product measurement minus the median of the compared owned garments in centimeters. ' +
  'Step is the typical change per size for that axis. Weight is the relative importance in the fit scoring policy. ' +
  'Near is the number of garments within one step. Count is the size of that sample. ' +
  'Good is the number of garments independently marked as fitting well. Missing ratings are unknown. ' +
  'Prefer small differences in important axes, few restrictive differences, and agreement across garments. ' +
  'Use both delta versus step and near versus count. Base the answer only on these measurements. ' +
  'Do not infer a preferred fit, body measurements, product qualities, stock, or a probability of fit. '

export const sizeDecisionInstructions = measurementInstructions +
  'If every option has an important fit risk or evidence does not support picking one, set hold to true. ' +
  'Even if holding, identify the option and observation most useful to inspect. ' +
  'Observation means the measurement axis that best explains the decision or warning for that option. ' +
  'Withhold any explanation text. Return only this JSON object with valid 1-based indices into the input: ' +
  '{"option":1,"observation":1,"hold":false}.'

// FitMatch's operator can disable a verdict or revise its criteria here.
// Keep defer available so the model can always abstain.
export const purchaseGuidancePolicy = {
  recommend: {
    enabled: true,
    instruction: 'Recommend only when the important fit dimensions support ordering.',
  },
  tryOn: {
    enabled: true,
    instruction: 'For an important trade-off with a plausible size, advise trying it on before buying. ' +
      'For example, more shoulder room can come with a looser chest. ' +
      'Choose that size and point to the axis that improves compared with another candidate.',
  },
}
export const purchaseGuidanceInstructions = measurementInstructions +
  'Choose one action under the FitMatch purchase policy. ' +
  (purchaseGuidancePolicy.recommend.enabled
    ? purchaseGuidancePolicy.recommend.instruction + ' Encode as hold=false, try_on=false. '
    : '') +
  (purchaseGuidancePolicy.tryOn.enabled
    ? purchaseGuidancePolicy.tryOn.instruction + ' Encode as hold=true, try_on=true. '
    : '') +
  'When the evidence does not justify an available action, defer the purchase. ' +
  'Choose an example size and axis to illustrate the reason. Encode as hold=true, try_on=false. ' +
  'Use 1-based indices. Return only {"option":1,"observation":1,"hold":true,"try_on":false}.'

export function validateSizeDecisionOutput(input, result) {
  const keys = input.guidance ? ["option", "observation", "hold", "try_on"] : ["option", "observation", "hold"]
  if (!exactKeys(result, keys) || typeof result.hold !== "boolean" ||
      (input.guidance && (typeof result.try_on !== "boolean" || (result.try_on && !result.hold))) ||
      !boundedInteger(result.option, 1, input.options.length) ||
      !boundedInteger(result.observation, 1, input.options[result.option - 1].axes.length))
    throw Error("output")
  const {option, observation, hold} = result
  if (input.guidance && ((!hold && !purchaseGuidancePolicy.recommend.enabled) ||
      (result.try_on && !purchaseGuidancePolicy.tryOn.enabled))) throw Error("output")
  return input.guidance ? {option, observation, hold, try_on:result.try_on} : {option, observation, hold}
}
