import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { runInNewContext } from 'node:vm'

const script = readFileSync(new URL('../../FitMatchShareExtension/FitMatchProductPage.js', import.meta.url), 'utf8')

function preprocess(href) {
  const context = { URL, document: { location: { href } } }
  runInNewContext(script, context)
  const results = []
  context.ExtensionPreprocessingJS.run({ completionFunction: value => results.push({ ...value }) })
  assert.equal(results.length, 1)
  return results[0]
}

const base = 'https://www.uniqlo.com/kr/ko/products/E492561-000/00'
for (const url of [
  base,
  'https://m.ssfshop.com/8-seconds/GM0026081879288/good',
  'https://www.ssfshop.com/8-seconds/GM0026081879288/good',
  'https://www.musinsa.com/products/4096130?goodsNo=4096130',
  'https://www.zara.com/kr/ko/example-p06224446.html?v1=545410220',
  'https://topten10.goodwearmall.com/product/MSG1JP1006BK/detail',
  'https://andar.co.kr/product/detail.html?product_no=9500&item_code=P0000OBK00PV',
]) {
  test('Safari property list preserves only the product path and selectors for ' + new URL(url).host, () => {
    const input = url + (url.includes('?') ? '&' : '?') + 'utm_source=sample#reviews'
    assert.deepEqual(preprocess(input), { pageURL: url })
  })
}

test('a selected color uses the established identity check, including duplicate values', () => {
  for (const query of ['?colorDisplayCode=19', '?colorDisplayCode=19&colorDisplayCode=09',
    '?colorDisplayCode=19&pldDisplayCode=001&sizeDisplayCode=006']) {
    assert.deepEqual(preprocess(base + query + '&utm_source=example'), { productURL: base + query })
  }
})

test('unrelated pages and deceptive hosts produce no product', () => {
  for (const url of ['https://www.ssfshop.com/other/GM0026081879288/good',
    'https://m.ssfshop.com.example.org/8-seconds/GM0026081879288/good',
    'https://www.musinsa.com/orders/4096130', 'https://andar.co.kr/member/profile',
    base.replace('https', 'http'), base.replace('www.', 'www.uniqlo.com@www.'),
    base.replace('.com/', '.com:8080/'), 'https://www.cos.com/kr/ko/']) {
    assert.deepEqual(preprocess(url), {})
  }
})
