#!/usr/bin/env python3
"""Collect reviewable FitMatch catalog additions from public Korean storefronts."""
import argparse
from datetime import datetime, timezone
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, urlencode, urljoin, urlsplit, urlunsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

UNIQLO = "https://store-kr.uniqlo.com"
SSF = "https://www.ssfshop.com"
STOREFRONTS = {"store-kr.uniqlo.com", "www.ssfshop.com"}
UNIQLO_LISTS = {
    "men/sweaters-and-knitwear/sweaters-and-knitwear": ("top", "knit"),
    "men/tops/sweatshirts-and-hoodies": ("top", None),
    "men/bottoms/chinos": ("bottom", "chino"),
}
# Exact leaf codes already approved in the 2026-12-27 QA retailer registration.
SSF_LISTS = {
    "SFMA41A03A02": ("Cardigan", "outer", "cardigan"),
    "SFMA42A04A05": ("Chino", "bottom", "pants"),
    "SFMA41A04A08": ("Wide", "bottom", "pants"),
}
UNIQLO_PRODUCT = re.compile(r"/kr/ko/products/(E[0-9]{6})-000/00")
SSF_PRODUCT = re.compile(r"/8-seconds/(GM[0-9]{13})/good")
CATALOG = Path(__file__).resolve().parents[1] / "FitMatch/Services/FitMatchDiscoveryCatalog.swift"
MAX_RESPONSE_BYTES = 6 * 1024 * 1024


def https_host(url, expected):
    parsed = urlsplit(url)
    return (parsed.scheme == "https" and parsed.netloc.lower() == expected
            and not parsed.fragment)


class SameStoreRedirect(HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, message, headers, newurl):
        host = urlsplit(request.full_url).hostname
        if not https_host(newurl, host):
            raise ValueError("unexpected storefront redirect")
        return super().redirect_request(request, fp, code, message, headers, newurl)


class Fetch:
    def __init__(self):
        self.opener = build_opener(SameStoreRedirect())
        self.last_request = {}

    def get(self, url, accept="text/html"):
        host = urlsplit(url).hostname
        if host not in STOREFRONTS or not https_host(url, host):
            raise ValueError("unexpected storefront")
        # A single request in flight and a bounded scan keep collection small.
        time.sleep(max(0, 0.4 - (time.monotonic() - self.last_request.get(host, 0))))
        self.last_request[host] = time.monotonic()
        request = Request(url, headers={
            "Accept": accept,
            "Accept-Language": "ko-KR,ko;q=0.9",
            "User-Agent": "FitMatch/1.0 (catalog verification)",
        })
        with self.opener.open(request, timeout=7) as response:
            if response.status != 200 or not https_host(response.url, host):
                raise ValueError("unverified storefront response")
            data = response.read(MAX_RESPONSE_BYTES + 1)
            if len(data) > MAX_RESPONSE_BYTES:
                raise ValueError("response exceeds collection limit")
            return data.decode("utf-8"), response.url

    def json(self, url):
        body, final = self.get(url, "application/json")
        if urlsplit(url).path != urlsplit(final).path:
            raise ValueError("unexpected API endpoint")
        return json.loads(body)


class StorePage(HTMLParser):
    def __init__(self, html):
        super().__init__(convert_charrefs=True)
        self.links = []
        self.inputs = []
        self.id_attributes = {}
        self.structured = []
        self._script = None
        self.feed(html)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "a" and attrs.get("href"):
            self.links.append(attrs["href"])
        if tag == "input":
            self.inputs.append(attrs)
            if attrs.get("id"):
                self.id_attributes[attrs["id"]] = attrs
        if tag == "script" and attrs.get("type") == "application/ld+json":
            self._script = []

    def handle_data(self, data):
        if self._script is not None:
            self._script.append(data)

    def handle_endtag(self, tag):
        if tag == "script" and self._script is not None:
            try:
                self.structured.append(json.loads("".join(self._script)))
            except ValueError:
                pass
            self._script = None


def candidates(body, source, product_pattern):
    host = urlsplit(source).hostname
    results = {}
    for link in StorePage(body).links:
        absolute = urljoin(source, link)
        parsed = urlsplit(absolute)
        match = product_pattern.fullmatch(parsed.path)
        if not match or not https_host(absolute, host):
            continue
        identifier, = match.groups()
        if product_pattern is UNIQLO_PRODUCT:
            query = parse_qs(parsed.query)
            colors = query.get("colorDisplayCode", [])
            lengths = query.get("pldDisplayCode", ["000"])
            if (len(colors) != 1 or not re.fullmatch(r"[0-9]{2}", colors[0])
                    or lengths != ["000"]):
                continue
            query_string = "colorDisplayCode=" + colors[0]
        else:
            query_string = ""
        canonical = urlunsplit(("https", host, parsed.path, query_string, ""))
        results.setdefault(identifier, canonical)
    return results


def won(quote):
    if not isinstance(quote, dict) or quote.get("currency", {}).get("code") != "KRW":
        return None
    value = quote.get("value")
    return value if type(value) is int and value > 0 else None


def uniqlo_product(fetch, identifier, url, category, kind):
    color = parse_qs(urlsplit(url).query)["colorDisplayCode"][0]
    api = f"{UNIQLO}/kr/api/commerce/v5/ko/products/{identifier}-000/price-groups/00"
    product = fetch.json(api + "?httpFailure=true")["result"]
    if product.get("productId") != identifier + "-000" or product.get("priceGroup") != "00":
        return None
    rows = [row for row in product["l2s"]
            if row.get("color", {}).get("displayCode") == color
            and row.get("color", {}).get("display", {}).get("showFlag") is True
            and row.get("size", {}).get("display", {}).get("showFlag") is True
            and row.get("pld", {}).get("displayCode") == "000"]
    if not rows:
        return None
    inventory = fetch.json(api + "/stock?httpFailure=true")["result"]
    available = [row for row in rows if row.get("sales") is True and row.get("l2Id") is not None
                 and inventory.get(row["l2Id"], {}).get("statusCode") == "IN_STOCK"]
    if not available:
        return None
    prices = [row["prices"] for row in available]
    effective = {won(price["promo"] if price.get("promo") is not None else price.get("base"))
                 for price in prices}
    if len(effective) != 1 or None in effective:
        return None
    image = product["images"]["main"][color]["image"]
    if not https_host(image, "image.uniqlo.com"):
        return None
    subcategory = product["breadcrumbs"].get("subcategory", {}).get("locale")
    public_kind = kind if kind is not None else {"맨투맨": "sweatshirt", "후드": "hoodie",
                                                  "후드티": "hoodie", "스웨트셔츠": "sweatshirt"}.get(subcategory)
    return {
        "shop": "uniqlo", "id": identifier, "name": product["name"], "brand": "유니클로",
        "url": url, "image": image, "category": category, "kind": public_kind,
        "official_category": subcategory, "color": color, "color_name": rows[0]["color"].get("name"), "listed_price_krw": effective.pop(),
        "available_options": len(available),
    }


def check_eight_seconds_size_chart(fetch, identifier, category):
    query = urlencode({"godNo": identifier, "godTpCd": "GNRL_GOD", "partmalSectCd": "MCOM"})
    path = "/public/goods/detail/realSize"
    html, final = fetch.get(SSF + path + "?" + query)
    if urlsplit(final).path != path or parse_qs(urlsplit(final).query) != parse_qs(query):
        return False
    root_ids = re.findall(r'class="real-size-area"\s+id="data_ruler_(GM[0-9]+)"', html)
    tables = re.findall(r"<table[^>]+class=['\"]tbl_info['\"][^>]*>(.*?)</table>", html, re.S)
    if root_ids != [identifier] or len(tables) != 1 or "(단위: cm)" not in html:
        return False
    row_names = set(re.findall(r"<th>\s*<span>([^<]+)</span>\s*</th>", tables[0]))
    expected = {"사이즈", "허리둘레", "엉덩이둘레", "옷길이(아웃심)"} if category == "bottom" else {"사이즈", "가슴둘레"}
    return expected <= row_names


def eight_seconds_product(fetch, identifier, url, category, kind, category_code):
    html, final = fetch.get(url)
    if urlsplit(final).path != urlsplit(url).path:
        return None
    page = StorePage(html)
    documents = [row for row in page.structured if isinstance(row, dict)]
    products = [row for row in documents if row.get("@type") == "Product"]
    if len(products) != 1:
        return None
    product = products[0]
    if (product.get("@id") not in {url, url + "#product"} or product.get("url") != url
            or product.get("brand", {}).get("name") != "8 seconds"):
        return None
    values = {name: page.id_attributes.get(name, {}).get("value") for name in
              ("brndGrpId", "bskGodGodNo", "godTpCd", "storeSapGodNo", "lastSalePrc")}
    if (values["brndGrpId"] != "8SBSS" or values["bskGodGodNo"] != identifier
            or values["godTpCd"] != "GNRL_GOD" or values["storeSapGodNo"] != product.get("sku")):
        return None
    breadcrumbs = next((row["itemListElement"] for row in documents
                        if row.get("@type") == "BreadcrumbList"), [])
    paths = [entry for entry in breadcrumbs if parse_qs(urlsplit(entry["item"]).query).get("dspCtgryNo")]
    if not paths or parse_qs(urlsplit(paths[-1]["item"]).query)["dspCtgryNo"] != [category_code]:
        return None
    offer = product["offers"]
    price = offer.get("price")
    if (offer.get("@type") != "Offer" or offer.get("priceCurrency") != "KRW"
            or type(price) is not int or price <= 0 or values["lastSalePrc"] != str(price)
            or offer.get("availability") != "https://schema.org/InStock" or offer.get("url") != url):
        return None
    available_options = []
    for option in page.inputs:
        value = option.get("value", "")
        if (option.get("name") != "sizeItmNo" or not re.fullmatch(r"IT[0-9]+", value)
                or option.get("id") != "sizeItmNo" + value or option.get("brndgrpid") != "8SBSS"
                or option.get("itmstatcd") != "SALE_PROGRS" or option.get("resvesalegodyn") != "N"):
            continue
        radio = page.id_attributes.get("ra_" + value, {})
        count = option.get("onlineusefulinvqty", "")
        if (radio.get("name") == "singleItm_" + identifier and radio.get("value") == value
                and count.isdecimal() and int(count) > 0):
            available_options.append(value)
    if not available_options or len(set(available_options)) != len(available_options):
        return None
    image = next((link for link in product.get("image", []) if https_host(link, "img.ssfshop.com")
                  and f"/{identifier}_" in urlsplit(link).path), None)
    if not image or not check_eight_seconds_size_chart(fetch, identifier, category):
        return None
    return {
        "shop": "eightSeconds", "id": identifier, "name": product["name"], "brand": "에잇세컨즈",
        "url": url, "image": image, "category": category, "kind": kind,
        "official_category": " > ".join(entry["name"] for entry in paths),
        "category_code": category_code, "color": product.get("color"),
        "listed_price_krw": price, "available_options": len(available_options),
        "official_cm_size_chart": True,
    }


def upstream_refused(failure):
    return isinstance(failure, HTTPError) and failure.code in {401, 403, 429}


def collect(fetch, shop, per_category, exclude, errors):
    if shop == "uniqlo":
        pages = [(f"{UNIQLO}/kr/ko/{path}", UNIQLO_PRODUCT, category, kind, None)
                 for path, (category, kind) in UNIQLO_LISTS.items()]
    else:
        pages = [(f"{SSF}/{slug}/list?dspCtgryNo={code}", SSF_PRODUCT, category, kind, code)
                 for code, (slug, category, kind) in SSF_LISTS.items()]
    style_names = set()
    for source, pattern, category, kind, code in pages:
        try:
            body, _ = fetch.get(source)
            links = candidates(body, source, pattern)
            if not links:
                errors.append({"source": source, "reason": "no exact links"})
        except (URLError, ValueError, TimeoutError) as failure:
            errors.append({"source": source, "reason": str(failure)})
            if upstream_refused(failure):
                return
            continue
        remaining = [(identifier, url) for identifier, url in links.items() if identifier not in exclude]
        accepted = 0
        for identifier, url in remaining[:per_category * 3]:
            try:
                if shop == "uniqlo":
                    row = uniqlo_product(fetch, identifier, url, category, kind)
                else:
                    row = eight_seconds_product(fetch, identifier, url, category, kind, code)
                if not row or not isinstance(row["name"], str) or not row["name"].strip():
                    errors.append({"product": identifier, "reason": "identity, offer or option unverified"})
                    continue
            except (KeyError, TypeError, AttributeError, URLError, ValueError, TimeoutError) as failure:
                errors.append({"product": identifier, "reason": str(failure)})
                if upstream_refused(failure):
                    return
                continue
            style_name = row["name"].split(" - ", 1)[0].strip().casefold()
            if style_name in style_names:
                continue
            style_names.add(style_name)
            exclude.add(identifier)
            accepted += 1
            yield row
            if accepted == per_category:
                break


def swift_seed(row):
    def literal(value):
        return json.dumps(value, ensure_ascii=False)
    features = {}
    if row.get("kind"):
        features["kind"] = row["kind"]
    color = {
        "BLUE": "blue", "NAVY": "navy", "BLACK": "black", "BROWN": "brown", "GRAY": "gray",
        "BEIGE": "beige", "WINE": "red", "RED": "red", "WHITE": "white",
        "회색(앤틱실버)": "gray", "밝은회색(실버)": "gray", "짙은회색": "gray", "베이지": "beige",
        "검정색": "black", "진한갈색": "brown",
    }.get(row.get("color_name", row.get("color")))
    if color:
        features["color"] = color
    fields = ", ".join(f"{key}: {literal(value)}" for key, value in features.items())
    # Existing app parsers still revalidate price, stock and approved facts on use.
    return (
        f'        seed({literal(row["id"])}, shop: .{row["shop"]}, name: {literal(row["name"])}, '
        f'brand: {literal(row["brand"])},\n'
        f'             url: URL(string: {literal(row["url"])})!,\n'
        f'             image: {literal(row["image"])},\n'
        f'             category: .{row["category"]}, features: .init({fields})),'
    )


def main():
    arguments = argparse.ArgumentParser(description=__doc__)
    arguments.add_argument("--shop", choices=["uniqlo", "eightSeconds"], action="append")
    arguments.add_argument("--per-category", type=int, choices=range(1, 5), default=3)
    arguments.add_argument("--include-existing", action="store_true")
    arguments.add_argument("--swift", action="store_true", help="Print Swift seed entries for review")
    options = arguments.parse_args()
    exclude = set() if options.include_existing else set(re.findall(
        r'(?:uniqlo|seed)\("(E[0-9]{6}|GM[0-9]{13})"', CATALOG.read_text(encoding="utf-8")))
    fetch = Fetch()
    rows, errors = [], []
    for shop in options.shop or ["uniqlo", "eightSeconds"]:
        rows.extend(collect(fetch, shop, options.per_category, exclude, errors))
    evidence = {"checked_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
                "products": rows, "unverified": errors}
    if options.swift:
        for row in rows:
            print(swift_seed(row))
        for error in errors:
            print(json.dumps(error, ensure_ascii=False), file=sys.stderr)
    else:
        print(json.dumps(evidence, ensure_ascii=False, indent=2))
    return 0 if rows else 1


if __name__ == "__main__":
    sys.exit(main())
