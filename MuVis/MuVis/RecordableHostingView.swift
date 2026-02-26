import SwiftUI
#if os(macOS)
import AppKit

public final class ExposedNSHostingView<Content: View>: NSHostingView<Content> {}

public struct RecordableHostingView<Content: View>: NSViewRepresentable {
    public typealias NSViewType = ExposedNSHostingView<Content>
    let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public func makeNSView(context: Context) -> ExposedNSHostingView<Content> {
        ExposedNSHostingView(rootView: content)
    }

    public func updateNSView(_ nsView: ExposedNSHostingView<Content>, context: Context) {
        nsView.rootView = content
    }
}

extension NSView {
    func snapshotCGImage(scale: CGFloat = 1.0) -> CGImage? {
        let bounds = self.bounds
        guard bounds.width > 0 && bounds.height > 0 else { return nil }

        let rep = bitmapImageRepForCachingDisplay(in: bounds)
            ?? NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(bounds.width * scale),
                pixelsHigh: Int(bounds.height * scale),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )

        if let rep = rep {
            rep.size = bounds.size
            cacheDisplay(in: bounds, to: rep)
            return rep.cgImage
        }

        return nil
    }
}
#else
// iOS: no NSView capture; use same view without recording wrapper
public struct RecordableHostingView<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
    }
}
#endif
