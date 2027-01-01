// For a preprocessed web page Safari can provide only the property list.
// Pass product paths and official selectors, never page content or tracking.
var ExtensionPreprocessingJS = {
    run: function (args) {
        var result = {};
        try {
            var page = new URL(document.location.href);
            if (page.protocol !== "https:" || page.username || page.password || page.port) return;
            var host = page.hostname, path = page.pathname, keys = [];
            if (/^(www|store-kr)\.uniqlo\.com$/.test(host) &&
                /^\/kr\/ko\/products\/E[0-9]{6}(?:-[0-9]{3})?(?:\/[0-9]{2})?\/?$/.test(path)) {
                keys = ["colorDisplayCode", "pldDisplayCode", "sizeDisplayCode"];
            } else if (/^(www|m)\.ssfshop\.com$/.test(host) && /^\/8-seconds\/GM\d{13}\/good\/?$/.test(path)) {
                keys = [];
            } else if (/^(www\.|m\.)?andar\.co\.kr$/.test(host) &&
                       /^\/product\/(?:detail\.html|[^/]+\/\d+(?:\/category\/\d+\/display\/\d+)?\/?)$/.test(path)) {
                keys = ["product_no", "item_code"];
            } else if (/^(topten10|www)\.goodwearmall\.com$/.test(host) && /^\/(?:m\/)?product\/[A-Z0-9]+\/detail\/?$/.test(path)) {
                keys = ["godno", "itmno"];
            } else if (/^(www\.|m\.)?musinsa\.com$/.test(host) && /^\/(?:products|goods)\/\d+\/?$/.test(path)) {
                keys = ["goodsno", "goods_no", "productid", "product_id"];
            } else if (/^(www\.)?zara\.com$/.test(host) && /^\/kr\/ko\/[^/]+-p\d+\.html$/.test(path)) {
                keys = ["v1"];
            } else return;

            var product = new URL(page.origin + path);
            page.searchParams.forEach(function (value, name) {
                if (keys.indexOf(name) >= 0 || keys.indexOf(name.toLowerCase()) >= 0) {
                    product.searchParams.append(name, value);
                }
            });
            if (keys[0] === "colorDisplayCode" && product.search) result.productURL = product.href;
            else result.pageURL = product.href;
        } finally {
            args.completionFunction(result);
        }
    }
};
