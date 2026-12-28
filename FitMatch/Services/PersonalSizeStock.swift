import Foundation

/// Ephemeral purchase evidence for one decision. Never becomes a size vote
/// or a live claim on a saved recommendation.
struct PersonalSizeStock {
    typealias Stock = FitMatchDiscovery.Stock
    let requestID: UUID
    let ownerID: UUID
    let sizeID: UUID
    private let productID, variantID: UUID
    let expires: Date
    private let observed: Date
    private let stock: Stock

    private init(_ snapshot: PersonalSizeSnapshot, sizeID: UUID, observed: Date, expires: Date, stock: Stock) {
        productID = snapshot.productId
        variantID = snapshot.variantId
        requestID = snapshot.requestId
        ownerID = snapshot.ownerId
        self.sizeID = sizeID
        self.observed = observed
        self.expires = expires
        self.stock = stock
    }

    func status(for decision: PersonalSizeSnapshot, at date: Date, advice: UUID? = nil) -> Stock {
        guard decision.requestId == requestID, decision.ownerId == ownerID, decision.productId == productID,
              decision.variantId == variantID, (advice ?? decision.selectedSizeId) == sizeID,
              date >= observed, date < expires else { return .unknown }
        return stock
    }

    /// Use only the server-authorized product, variant and size row.
    static func option(for decision: PersonalSizeSnapshot, runtime: VNextProductRuntimeDTO?, advice: UUID? = nil) -> VNextRuntimeSizeDTO? {
        guard let id = advice ?? decision.selection?.id,
              decision.sizes.filter({ $0.id == id }).count == 1,
              let choice = decision.sizes.first(where: { $0.id == id }), let runtime, runtime.found,
              runtime.product?.id == decision.productId else { return nil }
        let variants = runtime.variants.filter { $0.id == decision.variantId }
        guard variants.count == 1, let variant = variants.first else { return nil }
        let rows = variant.sizes.filter { $0.id == choice.id }
        guard rows.count == 1, let row = rows.first, row.sizeLabel == choice.label else { return nil }
        return row
    }

    static func confirmed(for decision: PersonalSizeSnapshot, runtime: VNextProductRuntimeDTO?, advice: UUID? = nil) -> Self? {
        guard let row = option(for: decision, runtime: runtime, advice: advice) else { return nil }
        let value = row.availability
        guard value.evidenceFingerprint?.isEmpty == false, let observed = timestamp(value.observedAt),
              let expires = timestamp(value.validUntil), expires > observed else { return nil }
        let stock: Stock
        switch value.status {
        case "AVAILABLE": stock = .inStock
        case "SOLD_OUT": stock = .soldOut
        default: return nil
        }
        return Self(decision, sizeID: row.id, observed: observed, expires: expires, stock: stock)
    }

    /// Only a verified single-option Musinsa chart can use a separate offer.
    /// A style-level price/availability or another color is never sufficient.
    static func musinsa(for decision: PersonalSizeSnapshot, runtime: VNextProductRuntimeDTO?,
                        advice: UUID? = nil, inventory: (String) async -> [FitMatchDiscovery.SizeAvailability]?) async -> Self? {
        guard let size = option(for: decision, runtime: runtime, advice: advice),
              let product = runtime?.product, product.sourceCode == "musinsa",
              product.sourceProductKey.range(of: #"^[1-9][0-9]*$"#, options: .regularExpression) != nil,
              let variants = runtime?.variants, variants.count == 1, let variant = variants.first,
              variant.sourceVariantKey == "__default__",
              variant.sizes.filter({ $0.sizeLabel == size.sizeLabel }).count == 1,
              size.sourceSizeKey == ParsedProductSizeNormalizer.normalizedSizeKey(for: size.sizeLabel),
              !Task.isCancelled else { return nil }
        let start = Date()
        guard let options = await inventory(product.sourceProductKey), !Task.isCancelled else { return nil }
        let matches = options.filter { $0.label == size.sizeLabel }
        guard matches.count == 1, let match = matches.first, !match.id.isEmpty,
              options.filter({ $0.id == match.id }).count == 1,
              match.stock == .soldOut || match.stock == .inStock else { return nil }
        return Self(decision, sizeID: size.id, observed: start, expires: start.addingTimeInterval(300), stock: match.stock)
    }

    private static func timestamp(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return (try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ??
            (try? Date(raw, strategy: .iso8601))
    }
}

#if FITMATCH_QA
extension PersonalSizeStock {
    /// Compare the sold-out size to a verified in-stock option. Don't promote
    /// another colour, an expired observation or the first available label.
    static func alternative(_ pick: FitMatchSizeAdvice.Pick, in snapshot: PersonalSizeSnapshot,
                            runtime: VNextProductRuntimeDTO?, at now: Date) -> String? {
        guard !pick.axes.isEmpty else { return nil }
        let choices = FitMatchSizeAdvice.tableFor(snapshot, items: pick.items, codes: Set(pick.axes.map(\.code)))
            .filter { candidate in
                guard candidate.id != pick.id,
                      let receipt = confirmed(for: snapshot, runtime: runtime, advice: candidate.id)
                else { return false }
                return receipt.status(for: snapshot, at: now, advice: candidate.id) == .inStock
            }
        let distances = choices.map { row in
            zip(row.axes, pick.axes).reduce(0.0) { $0 + abs($1.0.target - $1.1.target) * $1.0.weight }
        }
        guard let gap = distances.min(), let index = distances.firstIndex(of: gap),
              distances.filter({ abs($0 - gap) < 1e-6 }).count == 1 else { return nil }
        let next = choices[index]
        let pairs = zip(next.axes, pick.axes).filter { $0.code == $1.code && $0.basis == $1.basis }
        guard let (new, old) = pairs.max(by: {
            abs($0.0.target - $0.1.target) / $0.0.step < abs($1.0.target - $1.1.target) / $1.0.step
        }), abs(new.target - old.target) > 1e-6 else { return nil }
        let change = PersonalSizeSnapshot.Metric.differenceSentence(code: new.code, delta: new.target - old.target)
        let warning = next.warning == nil ? "같은 핏을 원하면 재입고를 기다려 보세요." : "내 옷과 차이가 커서 재입고를 권해요."
        return "재고가 있는 \(next.size.label) 사이즈는 \(pick.size.label)보다 \(change) \(warning)"
    }
}
#endif
