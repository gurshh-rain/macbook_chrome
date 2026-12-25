// Regenerates the icons from Resources/logo.png (white mark on a dark square).
// Run from the project folder: swift tools/make-icons.swift
import AppKit
import CoreImage

let logo = CIImage(contentsOf: URL(fileURLWithPath: "Resources/logo.png"))!
let ci = CIContext()
let logoCG = ci.createCGImage(logo, from: logo.extent)!

func render(_ px: Int, _ draw: (CGContext, CGFloat) -> Void) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    draw(c, CGFloat(px))
    return c.makeImage()!
}
func save(_ image: CGImage, _ path: String) throws {
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: path))
}

// App icon: the logo on the standard macOS rounded square.
let iconset = NSTemporaryDirectory() + "AppIcon-\(UUID().uuidString).iconset"
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let image = render(size * scale) { c, s in
            let r = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * 100 / 1024, dy: s * 100 / 1024)
            c.addPath(CGPath(roundedRect: r, cornerWidth: r.width * 0.225, cornerHeight: r.width * 0.225, transform: nil))
            c.clip()
            c.draw(logoCG, in: r)
        }
        try save(image, "\(iconset)/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png")
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset, "-o", "Resources/AppIcon.icns"]
try p.run()
p.waitUntilExit()
try FileManager.default.removeItem(atPath: iconset)
guard p.terminationStatus == 0 else { fatalError("iconutil failed") }

// Menu bar icon: just the mark, as a transparent template image so macOS tints it.
// Thickened slightly, because the hairlines vanish at 18 points.
let mark = logo
    .applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": 7])
    .cropped(to: logo.extent.insetBy(dx: logo.extent.width * 0.15, dy: logo.extent.height * 0.15))
let markCG = ci.createCGImage(mark, from: mark.extent)!
for scale in [1, 2] {
    let small = render(18 * scale) { c, s in c.draw(markCG, in: CGRect(x: 0, y: 0, width: s, height: s)) }
    let rep = NSBitmapImageRep(cgImage: small)
    let image = render(18 * scale) { c, _ in
        for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
            let light = rep.colorAt(x: x, y: y)!.redComponent
            c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: min(1, max(0, (light - 0.12) / 0.85))))
            c.fill(CGRect(x: x, y: rep.pixelsHigh - 1 - y, width: 1, height: 1))
        } }
    }
    try save(image, "Resources/MenuIcon\(scale == 2 ? "@2x" : "").png")
}
