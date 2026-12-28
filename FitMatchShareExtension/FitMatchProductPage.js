// Safari may offer a generic canonical URL instead of the currently selected
// color. Do not read page text, cookies or unrelated query parameters.
var ExtensionPreprocessingJS = {
    run: function (args) {
        var result = {};
        try {
            var page = new URL(document.location.href);
            if ((page.origin === "https://www.uniqlo.com" || page.origin === "https://store-kr.uniqlo.com")
                && !page.username && !page.password
                && /^\/kr\/ko\/products\/E[0-9]{6}(?:-[0-9]{3})?(?:\/[0-9]{2})?\/?$/.test(page.pathname)) {
                var product = new URL(page.pathname, page.origin);
                ["colorDisplayCode", "pldDisplayCode", "sizeDisplayCode"].forEach(function (key) {
                    page.searchParams.getAll(key).forEach(function (value) {
                        product.searchParams.append(key, value);
                    });
                });
                if (product.search) result.productURL = product.href;
            }
        } finally {
            args.completionFunction(result);
        }
    }
};
