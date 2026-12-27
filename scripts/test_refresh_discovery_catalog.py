import unittest

from refresh_discovery_catalog import (
    SSF, SSF_PRODUCT, UNIQLO, UNIQLO_PRODUCT, candidates, check_eight_seconds_size_chart,
    swift_seed, uniqlo_product,
)


class Fixture:
    def __init__(self, reply):
        self.reply = reply
        self.urls = []

    def json(self, url):
        self.urls.append(url)
        return self.reply.pop(0)

    def get(self, url):
        self.urls.append(url)
        return self.reply, url


class DiscoveryCollectionTests(unittest.TestCase):
    def test_collection_keeps_the_exact_color_and_rejects_ambiguous_paths(self):
        body = """
        <a href="/kr/ko/products/E123456-000/00?colorDisplayCode=09&amp;campaign=foo">one</a>
        <a href="/kr/ko/products/E123456-000/00?colorDisplayCode=33">same style</a>
        <a href="/kr/ko/products/E654321-000/00?colorDisplayCode=01&amp;pldDisplayCode=003">different length</a>
        <a href="/kr/ko/products/E000001-000/00?colorDisplayCode=01&amp;colorDisplayCode=09">ambiguous</a>
        <a href="https://store-kr.uniqlo.com.invalid/kr/ko/products/E999999-000/00?colorDisplayCode=12">foreign</a>
        """
        self.assertEqual(
            candidates(body, UNIQLO, UNIQLO_PRODUCT),
            {"E123456": UNIQLO + "/kr/ko/products/E123456-000/00?colorDisplayCode=09"},
        )

    def test_ssf_list_only_accepts_explicit_8seconds_product_links(self):
        body = """
        <a href="/8-seconds/GM0026092230516/good?list=top">a</a>
        <a href="/BEANPOLE/GM0026092230518/good">b</a>
        <a href="//ssfshop.com.invalid/8-seconds/GM0026092230517/good">c</a>
        """
        self.assertEqual(
            candidates(body, SSF, SSF_PRODUCT),
            {"GM0026092230516": SSF + "/8-seconds/GM0026092230516/good"},
        )

    def test_ssf_size_chart_requires_approved_measurement_labels(self):
        def chart(hips):
            return f"""
            <div class="real-size-area" id="data_ruler_GM0026092230516">
              <span>(단위: cm)</span><table class='tbl_info'>
              <tr><th><span>사이즈</span></th><td>084</td></tr>
              <tr><th><span>허리둘레</span></th><td>80</td></tr>
              <tr><th><span>{hips}</span></th><td>100</td></tr>
              <tr><th><span>옷길이(아웃심)</span></th><td>101</td></tr>
              </table></div>
            """

        item = "GM0026092230516"
        self.assertTrue(check_eight_seconds_size_chart(Fixture(chart("엉덩이둘레")), item, "bottom"))
        self.assertFalse(check_eight_seconds_size_chart(Fixture(chart("엉덩이단면")), item, "bottom"))
        self.assertFalse(check_eight_seconds_size_chart(
            Fixture(chart("엉덩이둘레")), "GM0026092230517", "bottom",
        ))

    def test_uniqlo_offer_uses_selected_size_id_and_currency(self):
        def option(identifier, color, amount, currency="KRW"):
            return {
                "color": {"displayCode": color, "display": {"showFlag": True}, "name": "BLACK"},
                "size": {"display": {"showFlag": True}},
                "pld": {"displayCode": "000"}, "sales": True, "l2Id": identifier,
                "prices": {"base": {"currency": {"code": currency}, "value": amount}},
            }

        styles = {"IN_STOCK": {"statusCode": "IN_STOCK"}, "OUT_OF_STOCK": {"statusCode": "OUT_OF_STOCK"}}

        def run(first, second, first_state, second_state):
            reader = Fixture([
                {"result": {
                    "productId": "E123456-000", "priceGroup": "00",
                    "l2s": [first, second], "name": "테스트 치노",
                    "images": {"main": {"09": {"image": "https://image.uniqlo.com/black.jpg"}}},
                    "breadcrumbs": {"subcategory": {"locale": "치노"}},
                }},
                {"result": {"FIRST": styles[first_state], "SECOND": styles[second_state]}},
            ])
            return uniqlo_product(reader, "E123456",
                                  UNIQLO + "/kr/ko/products/E123456-000/00?colorDisplayCode=09",
                                  "bottom", "chino")

        price = run(option("FIRST", "09", 49_900), option("SECOND", "00", 9_900),
                    "IN_STOCK", "IN_STOCK")
        self.assertEqual(price["listed_price_krw"], 49_900)
        self.assertEqual(price["available_options"], 1)
        self.assertIsNone(run(option("FIRST", "09", 49_900), option("SECOND", "00", 9_900),
                              "OUT_OF_STOCK", "IN_STOCK"))
        self.assertIsNone(run(option("FIRST", "09", 49_900, "JPY"), option("SECOND", "00", 9_900),
                              "IN_STOCK", "IN_STOCK"))
        code = swift_seed(price)
        self.assertIn('kind: "chino", color: "black"', code)
        self.assertNotIn("49900", code)


if __name__ == "__main__":
    unittest.main()
