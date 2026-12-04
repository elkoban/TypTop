import AppKit
import TypTopCore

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
    private var announcementPending = false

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
                        images.announceLoaded()
                    } else {
                        images.failed.insert(key)
                    }
                }
            }
        }.resume()
        return nil
    }

    func image(forKey key: String) -> NSImage? { cache[key]?.image }

    /// The picture of SVG source pasted into a document (macOS reads SVG itself), or `nil` if it can't be read as one.
    func svgKey(for source: String) -> String? {
        let key = "svg:\(source.hashValue):\(source.utf8.count)"
        if cache[key] != nil { return key }
        guard failed.contains(key) == false, let data = source.data(using: .utf8), let image = NSImage(data: data),
              image.size.width > 0, image.size.height > 0 else { failed.insert(key); return nil }
        cache[key] = Entry(image: image, modified: nil)
        return key
    }

    /// Tells the editors that pictures arrived, once for all those that arrive close together: each announcement
    /// restyles and lays out the open document, and a README's pictures tend to arrive within moments of each other.
    private func announceLoaded() {
        guard !announcementPending else { return }
        announcementPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            MainActor.assumeIsolated {
                EditorImages.shared.announcementPending = false
                NotificationCenter.default.post(name: .typtopImageLoaded, object: nil)
            }
        }
    }
}

/// How big a picture is shown.
enum ImageMetrics {
    static let topMargin: CGFloat = 6
    static let bottomMargin: CGFloat = 12
    static let cornerRadius: CGFloat = 8

    /// The picture at its own size, or narrower to fit the page; never stretched. HTML can ask for a width or height
    /// (the other follows the picture's proportions); that is kept too, as long as it fits.
    static func displaySize(of image: NSImage, width: CGFloat, layout: ImageLayout? = nil) -> NSSize {
        let natural = image.size
        guard natural.width > 0, natural.height > 0 else { return .zero }
        let ratio = natural.height / natural.width
        var w = natural.width, h = natural.height
        if let wanted = layout?.width {
            w = CGFloat(wanted)
            h = layout?.height.map { CGFloat($0) } ?? w * ratio
        } else if let wanted = layout?.height {
            h = CGFloat(wanted)
            w = h / ratio
        }
        let available = max(width, 40)
        if w > available { h = h * available / w; w = available }
        return NSSize(width: w.rounded(), height: h.rounded())
    }

    /// Space left and right of a picture inside a line of text.
    static let inlineGap: CGFloat = 2

    /// A picture inside a line of text (a badge): at most as tall as the line, never enlarged.
    static func inlineSize(of image: NSImage, lineHeight: CGFloat) -> NSSize {
        let natural = image.size
        guard natural.width > 0, natural.height > 0 else { return .zero }
        let h = min(natural.height, lineHeight)
        return NSSize(width: (h * natural.width / natural.height).rounded(), height: h.rounded())
    }

    static func blockHeight(of image: NSImage, width: CGFloat, layout: ImageLayout? = nil) -> CGFloat {
        displaySize(of: image, width: width, layout: layout).height + topMargin + bottomMargin
    }
}

/// The size and alignment an HTML picture asks for (`<img width="128">` in `<p align="center">`).
final class ImageLayout: NSObject {
    let width: Double?
    let height: Double?
    let alignment: HTMLBlockLayout.Alignment

    init(width: Double?, height: Double?, alignment: HTMLBlockLayout.Alignment) {
        self.width = width
        self.height = height
        self.alignment = alignment
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ImageLayout else { return false }
        return width == other.width && height == other.height && alignment == other.alignment
    }
    override var hash: Int { var h = Hasher(); h.combine(width); h.combine(height); h.combine(alignment); return h.finalize() }
}
