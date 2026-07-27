import SwiftUI
import ImageIO

#if canImport(UIKit)
import UIKit

struct GIFView: UIViewRepresentable {
    let source: PetAssetSource

    init(name: String) {
        self.source = .bundled(name: name)
    }

    init(source: PetAssetSource) {
        self.source = source
    }

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imageView.image = GIFImageLoader.animatedImage(source: source)
        imageView.startAnimating()
        return imageView
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        uiView.image = GIFImageLoader.animatedImage(source: source)
        uiView.startAnimating()
    }
}

enum GIFImageLoader {
    static func animatedImage(source: PetAssetSource) -> UIImage? {
        guard let imageSource = imageSource(source: source) else { return nil }
        return animatedImage(from: imageSource, fallbackSource: source)
    }

    static func animatedImage(named name: String) -> UIImage? {
        animatedImage(source: .bundled(name: name))
    }

    private static func animatedImage(from source: CGImageSource, fallbackSource: PetAssetSource) -> UIImage? {
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 1 else {
            return firstFrame(source: fallbackSource)
        }

        var images: [UIImage] = []
        var totalDuration: TimeInterval = 0

        for index in 0..<frameCount {
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                continue
            }
            images.append(UIImage(cgImage: cgImage))
            totalDuration += frameDuration(at: index, source: source)
        }

        guard !images.isEmpty else { return nil }
        return UIImage.animatedImage(with: images, duration: max(totalDuration, 0.1))
    }

    static func firstFrame(named name: String) -> UIImage? {
        firstFrame(source: .bundled(name: name))
    }

    static func firstFrame(source: PetAssetSource) -> UIImage? {
        guard
            let imageSource = imageSource(source: source),
            let cgImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil)
        else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    private static func imageSource(source: PetAssetSource) -> CGImageSource? {
        guard let url = PetAssetFileStore().absoluteURL(for: source) else { return nil }
        return CGImageSourceCreateWithURL(url as CFURL, nil)
    }

    private static func frameDuration(at index: Int, source: CGImageSource) -> TimeInterval {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
            let gifProperties = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        else {
            return 0.1
        }

        let unclampedDelay = gifProperties[kCGImagePropertyGIFUnclampedDelayTime] as? TimeInterval
        let delay = unclampedDelay ?? gifProperties[kCGImagePropertyGIFDelayTime] as? TimeInterval ?? 0.1
        return delay < 0.02 ? 0.1 : delay
    }
}
#else
struct GIFView: View {
    let source: PetAssetSource

    init(name: String) {
        source = .bundled(name: name)
    }

    init(source: PetAssetSource) {
        self.source = source
    }

    var body: some View {
        Text("Pet animation")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
#endif
