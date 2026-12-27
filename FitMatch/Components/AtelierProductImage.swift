import SwiftUI

/// Lets the parent set the crop without giving the image an intrinsic layout width.
struct AtelierProductImage: View {
    let imageURLString: String?
    var category: ClothingCategory?
    var cornerRadius: CGFloat = 16
    var diagnosticContext: String?

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width > 0 && proxy.size.height > 0 {
                ProductThumbnailView(
                    imageURLString: imageURLString,
                    category: category,
                    width: proxy.size.width,
                    height: proxy.size.height,
                    cornerRadius: cornerRadius,
                    diagnosticContext: diagnosticContext
                )
            }
        }
        .accessibilityHidden(true)
    }
}
