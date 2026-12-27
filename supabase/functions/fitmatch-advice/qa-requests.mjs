// Accept the finite provider contract. Free-form messages and headers are never returned.
const openAILimits = new Map([
  ["rate_limit_exceeded", "rate_limit"],
  ["rate_limit_error", "rate_limit"],
  ["slow_down", "rate_limit"],
  ["insufficient_quota", "quota"],
  ["organization_usage_limit_exceeded", "quota"],
  ["credit_balance_exhausted", "credit_balance"],
  ["organization_spend_limit_exceeded", "organization_budget"],
  ["project_spend_limit_exceeded", "project_budget"],
  ["api_key_spend_limit_exceeded", "key_budget"],
])
const timedLimits = new Set(["rate_limit", "unknown_429"])
const limitKinds = new Set([...openAILimits.values(), "unknown_429"])
const maxErrorBytes = 4096
const maxWireDelay = 366 * 24 * 3600
const defaultDelay = 60

async function readError(response, signal) {
  const reader = response.body?.getReader()
  if (!reader) return null
  const cancel = () => { void reader.cancel().catch(() => {}) }
  if (signal?.aborted) { cancel(); return null }
  signal?.addEventListener("abort", cancel, { once: true })
  try {
    const bytes = new Uint8Array(maxErrorBytes)
    let offset = 0
    while (true) {
      const { done, value } = await reader.read()
      if (done) break
      if (offset + value.length > bytes.length) { cancel(); return null }
      bytes.set(value, offset)
      offset += value.length
    }
    if (signal?.aborted) return null
    return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes.subarray(0, offset)))?.error
  } catch {
    return null
  } finally {
    signal?.removeEventListener("abort", cancel)
  }
}

function toLimitKind(provider, error) {
  if (provider === "openai") {
    return openAILimits.get(error?.code) ?? openAILimits.get(error?.type) ?? "unknown_429"
  }
  if (provider === "anthropic") {
    return error?.type === "rate_limit_error" ? "rate_limit" : "unknown_429"
  }
  // Gemini's RESOURCE_EXHAUSTED alone does not distinguish speed and quota.
  return "unknown_429"
}

function readRetryAfter(header, now) {
  if (!header) return defaultDelay
  let seconds
  if (/^\d+$/.test(header)) {
    seconds = Number(header)
  } else if (/^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun), \d{2} [A-Z][a-z]{2} \d{4} \d{2}:\d{2}:\d{2} GMT$/.test(header)) {
    seconds = Math.ceil((Date.parse(header) - now) / 1000)
  } else {
    return defaultDelay
  }
  if (Number.isNaN(seconds)) return defaultDelay
  // Very large provider delays become a server hold. Never advertise an earlier deadline.
  return seconds > maxWireDelay ? null : Math.max(0, seconds)
}

export async function providerLimit(provider, response, signal, clock = Date.now) {
  // Use receipt time so reading a slow body cannot shorten the wait.
  const receivedAt = clock()
  const kind = toLimitKind(provider, await readError(response, signal))
  return {
    kind,
    delay: timedLimits.has(kind) ? readRetryAfter(response.headers.get("Retry-After"), receivedAt) : null,
  }
}

export function validBlockedLimit(kind, delay) {
  return limitKinds.has(kind) &&
    (delay === null || timedLimits.has(kind) && Number.isInteger(delay) && delay >= 0 && delay <= maxWireDelay)
}

// Used internally to partition cache/leases by credential and avoid storing raw input.
// Each project has a separate database. No digest is exposed in replies or logs.
export async function requestDigest(value) {
  const bytes = new TextEncoder().encode(JSON.stringify(value))
  const digest = await crypto.subtle.digest("SHA-256", bytes)
  return Array.from(new Uint8Array(digest), x => x.toString(16).padStart(2, "0")).join("")
}

export const qaAdvicePolicy = "qa22-advice-v1"
