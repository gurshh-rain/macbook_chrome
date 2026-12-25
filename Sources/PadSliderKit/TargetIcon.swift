import SwiftUI

/// The symbol for what a strip controls, in the current foreground color.
struct TargetIcon: View {
    let target: SliderTarget
    let size: Double // point size of a symbol; Spotify's round mark is drawn a little larger

    var body: some View {
        if target == .spotify, let mark = SliderTarget.spotifyMark {
            Image(nsImage: mark).resizable().scaledToFit().frame(width: size * 1.3, height: size * 1.3)
        } else {
            Image(systemName: target.symbol).font(.system(size: size, weight: .semibold))
        }
    }
}

extension SliderTarget {
    /// Drawn in whatever color its surroundings use.
    var menuIcon: NSImage? {
        (self == .spotify ? Self.spotifyMark : nil)
            ?? NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    /// Spotify's round mark without its background, cut out of the installed app's icon.
    /// A template image, so it takes on the color around it.
    static let spotifyMark: NSImage? = {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MediaPlayer.spotify.bundleID),
              let bundle = Bundle(url: app),
              let name = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let file = bundle.url(forResource: name, withExtension: name.hasSuffix(".icns") ? nil : "icns"),
              let icon = NSImage(contentsOf: file) else { return nil }
        let n = 256
        var box = CGRect(x: 0, y: 0, width: n, height: n)
        guard let source = icon.cgImage(forProposedRect: &box, context: nil, hints: nil),
              let context = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: n, height: n))

        // The mark is bright green on near-black, so the green channel is its shape.
        var minX = n, maxX = -1, minY = n, maxY = -1
        for y in 0..<n {
            for x in 0..<n {
                let p = pixels + (y * n + x) * 4
                let alpha = min(1, max(0, (Double(p[1]) / 255 - 0.15) / 0.65))
                (p[0], p[1], p[2], p[3]) = (0, 0, 0, UInt8(alpha * 255))
                if alpha > 0.5 { (minX, maxX, minY, maxY) = (min(minX, x), max(maxX, x), min(minY, y), max(maxY, y)) }
            }
        }
        guard maxX - minX > n / 4, maxY - minY > n / 4,
              let mark = context.makeImage()?.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1,
                                                                  height: maxY - minY + 1)) else { return nil }
        let image = NSImage(cgImage: mark, size: NSSize(width: 15, height: 15))
        image.isTemplate = true
        return image
    }()
}
