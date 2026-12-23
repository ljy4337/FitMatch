#!/bin/bash
# Run locally with an authenticated Supabase CLI 2.x. No secrets in argv or files.
set +x
set -euo pipefail
cd "$(dirname "$0")/.."
cli=${SUPABASE_CLI:-supabase}
projects=(hnkplvyegonlhumlejst aqhrupgjpmrtnystottx)
check_key() {
  "$cli" secrets list --project-ref "$1" --output json | python3 -c '
import json,sys
rows={r["name"]:r.get("value") or r.get("digest") for r in json.load(sys.stdin)}
for name in ("FITMATCH_AI_KEY","OPENAI_API_KEY","fitmatch test key"):
    if name in rows:
        print(rows[name] or "")
        break'
}
if [[ ${1:-} == --check ]]; then
  dev=$(check_key "${projects[0]}")
  prod=$(check_key "${projects[1]}")
  [[ $dev =~ ^[a-fA-F0-9]{64}$ && $dev == "$prod" ]] || { echo '키 일치 확인 불가'; exit 1; }
  echo '개발·운영 키 지문 일치'
  exit 0
fi
[[ $# == 0 && -t 0 ]] || exit 2
for project in "${projects[@]}"; do check_key "$project" >/dev/null; done
read -rs -p '개발 및 운영 FITMATCH_AI_KEY에 함께 저장할 키 입력 (숨김) ' value
echo
printf '%s' "$value" | node --input-type=module -e '
import {configuration} from "./supabase/functions/fitmatch-advice/core.mjs"
import {readFileSync} from "node:fs"
try {
  const key=readFileSync(0,"utf8")
  if (!/^[A-Za-z0-9_.=-]+$/.test(key)) process.exit(1)
  configuration(name=>name==="FITMATCH_AI_KEY"?key:undefined)
} catch { process.exit(1) }' || { echo '지원하지 않는 키'; exit 1; }
for project in "${projects[@]}"; do
  printf 'FITMATCH_AI_KEY=%s\n' "$value" | "$cli" secrets set --project-ref "$project" --env-file /dev/stdin >/dev/null 2>&1 || { echo "$project 저장 실패. 일부만 적용됐을 수 있습니다."; exit 1; }
  echo "$project 저장 완료"
done
unset value
exec bash scripts/sync-fitmatch-ai-key.sh --check
