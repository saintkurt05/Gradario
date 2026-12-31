import SwiftUI

/// The official grade screenshot, full screen on black, with pinch and double-tap to zoom.
struct GradesReceiptViewer: View {
    /// Plain values, so the viewer survives a restore or a deleted term.
    struct Item: Identifiable {
        let id = UUID()
        var image: Data
        var caption: String
        var termCode: String
    }

    var item: Item
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var isUnreadable = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).contentShape(.rect)
                }
                .tint(.primary)
                .accessibilityLabel("Close")
                Spacer()
            }
            .padding(.horizontal, 8)
            Group {
                if let image {
                    ZoomableImage(image: image, label: "Official grade screenshot, \(item.termCode)")
                } else if isUnreadable {
                    ContentUnavailableView("Couldn't open this screenshot", systemImage: "photo",
                                           description: Text("Close this, then replace it with another one."))
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(item.caption)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                // Leaves room for the screenshot. Holding the caption shows it larger.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .accessibilityShowsLargeContentViewer()
                .padding(16)
        }
        // Always black, like Photos, so the text and controls use their dark mode colors.
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .accessibilityAction(.escape) { dismiss() }
        .task {
            let data = item.image
            image = await Task.detached { UIImage(data: data)?.preparingForDisplay() }.value
            isUnreadable = image == nil
        }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    var image: UIImage
    var label: String

    func makeUIView(context: Context) -> ZoomView { ZoomView(image: image, label: label) }
    func updateUIView(_ view: ZoomView, context: Context) {}

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        private let imageView: UIImageView
        private var fittedBounds = CGSize.zero

        init(image: UIImage, label: String) {
            imageView = UIImageView(image: image)
            super.init(frame: .zero)
            imageView.isAccessibilityElement = true
            imageView.accessibilityTraits = .image
            imageView.accessibilityLabel = label
            addSubview(imageView)
            delegate = self
            contentInsetAdjustmentBehavior = .never
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != fittedBounds, bounds.width > 0, bounds.height > 0 { fit() }
        }

        /// Shows the whole image. Runs first and after each rotation.
        private func fit() {
            guard let size = imageView.image?.size, size.width > 0, size.height > 0 else { return }
            fittedBounds = bounds.size
            minimumZoomScale = 1
            zoomScale = 1
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            let fitted = CGSize(width: size.width * scale, height: size.height * scale)
            // A long screenshot fits as a thin strip, so it may zoom well past the screen width.
            maximumZoomScale = max(4, bounds.width / fitted.width * 3)
            imageView.frame = CGRect(origin: .zero, size: fitted)
            contentSize = fitted
            center()
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }

        private func center() {
            let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
            contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

        @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
            let animated = !UIAccessibility.isReduceMotionEnabled
            guard zoomScale <= 1.01 else { return setZoomScale(1, animated: animated) }
            let target = min(maximumZoomScale, max(2.5, bounds.width / imageView.frame.width))
            let point = tap.location(in: imageView)
            let size = CGSize(width: bounds.width / target, height: bounds.height / target)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
                 animated: animated)
        }
    }
}
