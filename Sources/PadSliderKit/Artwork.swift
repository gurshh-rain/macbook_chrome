import AppKit

/// Loads song covers, remembering the recent ones.
public enum Artwork {
    private static let cache: NSCache<NSURL, NSImage> = {
        let c = NSCache<NSURL, NSImage>()
        c.countLimit = 20
        return c
    }()

    static func cached(_ url: URL?) -> NSImage? { url.flatMap { cache.object(forKey: $0 as NSURL) } }

    /// Calls back on the main thread, and only if the cover loaded.
    public static func load(_ url: URL, then: @escaping (NSImage) -> Void) {
        if let image = cached(url) { return then(image) }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let image = data.flatMap(NSImage.init(data:)) else { return }
            DispatchQueue.main.async {
                cache.setObject(image, forKey: url as NSURL)
                then(image)
            }
        }.resume()
    }
}
