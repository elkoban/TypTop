import AppKit

extension Notification.Name {
    /// Posted when an image of a document has finished loading, so the text can be laid out with it.
    static let typtopImageLoaded = Notification.Name("TypTopImageLoaded")
}

/// The pictures of the documents: loaded once (files straight away, web addresses in the background) and kept.
@MainActor
final class EditorImages {
    static let shared = EditorImages()

    private struct Entry { var image: NSImage; var modified: Date? }
    private var cache: [String: Entry] = [:]
    private var loading: Set<String> = []
    private var failed: Set<String> = []

    /// The picture at `url` if it is there to show. Asks for it when it isn't (and says so when it arrives).
    func image(for url: URL) -> (key: String, image: NSImage)? {
        let key = url.absoluteString
        if url.isFileURL {
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
            if let entry = cache[key], entry.modified == modified { return (key, entry.image) }
            guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else { return nil }
            cache[key] = Entry(image: image, modified: modified)
            return (key, image)
        }
        if let entry = cache[key] { return (key, entry.image) }
        guard !loading.contains(key), !failed.contains(key) else { return nil }
        loading.insert(key)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let image = data.flatMap { NSImage(data: $0) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let images = EditorImages.shared
                    images.loading.remove(key)
                    if let image, image.size.width > 0, image.size.height > 0 {
                        images.cache[key] = Entry(image: image, modified: nil)
                        NotificationCenter.default.post(name: .typtopImageLoaded, object: nil)
                    } else {
                        images.failed.insert(key)
                    }
                }
            }
        }.resume()
        return nil
    }

    func image(forKey key: String) -> NSImage? { cache[key]?.image }
}

/// How big a picture is shown.
enum ImageMetrics {
    static let topMargin: CGFloat = 6
    static let bottomMargin: CGFloat = 12
    static let cornerRadius: CGFloat = 8

    /// The picture at its own size, or narrower to fit the page; never stretched.
    static func displaySize(of image: NSImage, width: CGFloat) -> NSSize {
        let natural = image.size
        let w = min(natural.width, max(width, 40))
        return NSSize(width: w, height: (w * natural.height / natural.width).rounded())
    }

    static func blockHeight(of image: NSImage, width: CGFloat) -> CGFloat {
        displaySize(of: image, width: width).height + topMargin + bottomMargin
    }
}
