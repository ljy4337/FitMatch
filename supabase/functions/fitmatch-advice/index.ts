import { createClient } from "npm:@supabase/supabase-js@2"
import { advise, configuration, limiter, validate } from "./core.mjs"

const env = (name: string) => Deno.env.get(name)
const allow = limiter()
const error = (code: string, status: number) => Response.json({error:code},{status})

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return error("method",405)
  const authorization = request.headers.get("authorization")
  if (!authorization?.startsWith("Bearer ")) return error("authentication_required",401)
  if (!request.body || Number(request.headers.get("content-length")) > 8192) return error("size",413)
  const client = createClient(env("SUPABASE_URL")!,env("SUPABASE_ANON_KEY")!,{
    auth:{persistSession:false,autoRefreshToken:false}
  })
  const {data, error:authError} = await client.auth.getUser(authorization.slice(7))
  if (authError || !data.user || data.user.is_anonymous) return error("invalid_session",401)
  let input
  try {
    const reader = request.body.getReader()
    const buffer = new Uint8Array(8192)
    let offset = 0
    while (true) {
      const {done,value} = await reader.read()
      if (done) break
      if (offset+value.length>buffer.length) { await reader.cancel(); return error("size",413) }
      buffer.set(value,offset)
      offset += value.length
    }
    input = validate(JSON.parse(new TextDecoder().decode(buffer.subarray(0,offset))))
  } catch { return error("invalid_request",400) }
  if (!allow(data.user.id,Date.now())) return error("slow_down",429)
  let config
  try { config = configuration(env) } catch { return error("not_configured",503) }
  try {
    const result = await advise(input,config)
    return Response.json(result,{headers:{"Cache-Control":"no-store"}})
  } catch (e) {
    if (e instanceof Error && e.message === "provider_limit") return error("provider_limit",429)
    return error("analysis_failed",502)
  }
})
