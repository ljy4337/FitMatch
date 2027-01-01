// Usage on macOS: node scripts/tests/share-roundtrip/run.mjs
// Uses the actual extension JavaScript and Swift code. No Safari UI or network.
import { execFileSync } from 'node:child_process'
import { readFileSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { runInNewContext } from 'node:vm'
import assert from 'node:assert/strict'

const repo = fileURLToPath(new URL('../../../', import.meta.url))
const js = readFileSync(join(repo, 'FitMatchShareExtension/FitMatchProductPage.js'), 'utf8')
const links = {
  uniqlo: [
    'https://www.uniqlo.com/kr/ko/products/E492561-000/00?colorDisplayCode=19',
    'https://www.uniqlo.com/kr/ko/products/E486819-000/00?colorDisplayCode=69'
  ],
  musinsa: ['https://www.musinsa.com/products/7079949', 'https://www.musinsa.com/products/6266461'],
  zara: [
    'https://www.zara.com/kr/ko/코튼-린넨-스트라이프-후드-오버셔츠-p07484355.html?v1=549713376'.normalize('NFD'),
    'https://www.zara.com/kr/ko/니트-미디-스커트-p05755102.html?v1=548730076'.normalize('NFD')
  ],
  eight_seconds: [
    'https://www.ssfshop.com/8-seconds/GM0026081879288/good',
    'https://www.ssfshop.com/8-seconds/GM0026101658943/good'
  ],
  andar: [
    'https://andar.co.kr/product/어센틱-스탠다드핏-롱슬리브/18762/',
    'https://andar.co.kr/product/소프트-플리스-포켓-카라-집업/19343/?item_code=P000BCPZ000A'
  ],
  topten: [
    'https://topten10.goodwearmall.com/product/MSG1JP1006BK/detail',
    'https://topten10.goodwearmall.com/product/MSG4PP1411BK/detail'
  ]
}

const cases = []
for (const [store, urls] of Object.entries(links)) {
  for (const url of urls) {
    const page = new URL(url)
    const expected = page.href
    page.searchParams.set('utm_source', 'qa')
    page.hash = 'reviews'
    const context = { URL, document: { location: { href: page.href } } }
    runInNewContext(js, context)
    const results = []
    context.ExtensionPreprocessingJS.run({ completionFunction: payload => results.push({ ...payload }) })
    assert.deepEqual(results, [store === 'uniqlo' ? { productURL: expected } : { pageURL: expected }])
    cases.push({ store, expected, payload: results[0] })
  }
}
const dir = mkdtempSync(join(tmpdir(), 'fitmatch-share-roundtrip-'))
try {
  writeFileSync(join(dir, 'products.json'), JSON.stringify(cases))
  const output = join(dir, 'verify')
  execFileSync('swiftc', [
    '-swift-version', '5', 'Shared/FitMatchSharedURLHandoff.swift',
    'Shared/FitMatchProductURLRouting.swift', 'Shared/FitMatchShareAttachmentExtractor.swift',
    'scripts/tests/share-roundtrip/Verify.swift', '-o', output
  ], { cwd: repo, stdio: 'inherit' })
  execFileSync(output, [dir], { cwd: dir, stdio: 'inherit' })
} finally {
  rmSync(dir, { recursive: true })
}
