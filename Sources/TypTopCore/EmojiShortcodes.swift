import Foundation

/// Emoji by shortcode, for the suggestions that appear after `:` and a letter: GitHub's usual names (`:tada:`, `:+1:`)
/// first, then every emoji by its Unicode name (`:grinning_face:`).
public enum EmojiShortcodes {
    public struct Match: Equatable, Sendable {
        public let name: String
        public let emoji: String
    }

    // shortcut: only the common GitHub names (about 150), not the whole gemoji list; add names here as they are missed.
    private static let common: [(String, String)] = [
        ("smile", "😄"), ("smiley", "😃"), ("grinning", "😀"), ("laughing", "😆"), ("joy", "😂"), ("rofl", "🤣"),
        ("wink", "😉"), ("blush", "😊"), ("heart_eyes", "😍"), ("kissing_heart", "😘"), ("thinking", "🤔"),
        ("neutral_face", "😐"), ("unamused", "😒"), ("sweat_smile", "😅"), ("sob", "😭"), ("cry", "😢"),
        ("angry", "😠"), ("rage", "😡"), ("scream", "😱"), ("sunglasses", "😎"), ("nerd_face", "🤓"),
        ("innocent", "😇"), ("slightly_smiling_face", "🙂"), ("upside_down_face", "🙃"), ("relieved", "😌"),
        ("pensive", "😔"), ("confused", "😕"), ("worried", "😟"), ("sleeping", "😴"), ("mask", "😷"),
        ("wave", "👋"), ("+1", "👍"), ("-1", "👎"), ("thumbsup", "👍"), ("thumbsdown", "👎"), ("ok_hand", "👌"),
        ("clap", "👏"), ("pray", "🙏"), ("raised_hands", "🙌"), ("muscle", "💪"), ("point_up", "☝️"),
        ("point_right", "👉"), ("point_left", "👈"), ("v", "✌️"), ("handshake", "🤝"), ("eyes", "👀"),
        ("heart", "❤️"), ("broken_heart", "💔"), ("sparkling_heart", "💖"), ("blue_heart", "💙"),
        ("green_heart", "💚"), ("yellow_heart", "💛"), ("purple_heart", "💜"), ("fire", "🔥"), ("star", "⭐"),
        ("star2", "🌟"), ("sparkles", "✨"), ("zap", "⚡"), ("boom", "💥"), ("tada", "🎉"), ("confetti_ball", "🎊"),
        ("balloon", "🎈"), ("gift", "🎁"), ("trophy", "🏆"), ("rocket", "🚀"), ("airplane", "✈️"), ("car", "🚗"),
        ("bike", "🚲"), ("house", "🏠"), ("sunny", "☀️"), ("cloud", "☁️"), ("umbrella", "☔"), ("snowflake", "❄️"),
        ("rainbow", "🌈"), ("ocean", "🌊"), ("earth_africa", "🌍"), ("moon", "🌙"), ("evergreen_tree", "🌲"),
        ("seedling", "🌱"), ("rose", "🌹"), ("sunflower", "🌻"), ("apple", "🍎"), ("banana", "🍌"), ("pizza", "🍕"),
        ("hamburger", "🍔"), ("coffee", "☕"), ("beer", "🍺"), ("wine_glass", "🍷"), ("cake", "🍰"), ("cookie", "🍪"),
        ("bread", "🍞"), ("dog", "🐶"), ("cat", "🐱"), ("bug", "🐛"), ("bee", "🐝"), ("butterfly", "🦋"),
        ("unicorn", "🦄"), ("penguin", "🐧"), ("snake", "🐍"), ("white_check_mark", "✅"), ("heavy_check_mark", "✔️"),
        ("x", "❌"), ("warning", "⚠️"), ("no_entry", "⛔"), ("question", "❓"), ("exclamation", "❗"), ("bulb", "💡"),
        ("memo", "📝"), ("book", "📖"), ("books", "📚"), ("bookmark", "🔖"), ("pushpin", "📌"), ("paperclip", "📎"),
        ("link", "🔗"), ("lock", "🔒"), ("unlock", "🔓"), ("key", "🔑"), ("hammer", "🔨"), ("wrench", "🔧"),
        ("gear", "⚙️"), ("computer", "💻"), ("keyboard", "⌨️"), ("iphone", "📱"), ("email", "📧"), ("envelope", "✉️"),
        ("calendar", "📅"), ("alarm_clock", "⏰"), ("hourglass", "⌛"), ("mag", "🔍"), ("chart_with_upwards_trend", "📈"),
        ("bar_chart", "📊"), ("package", "📦"), ("art", "🎨"), ("musical_note", "🎵"), ("microphone", "🎤"),
        ("camera", "📷"), ("movie_camera", "🎥"), ("speech_balloon", "💬"), ("thought_balloon", "💭"), ("zzz", "💤"),
        ("poop", "💩"), ("skull", "💀"), ("ghost", "👻"), ("robot", "🤖"), ("alien", "👽"), ("100", "💯"),
        ("ok", "🆗"), ("new", "🆕"), ("free", "🆓"), ("arrow_right", "➡️"), ("arrow_left", "⬅️"), ("arrow_up", "⬆️"),
        ("arrow_down", "⬇️"), ("recycle", "♻️"), ("red_circle", "🔴"), ("white_circle", "⚪"), ("large_blue_circle", "🔵"),
    ]

    /// Every emoji by its Unicode name, lower case with underscores.
    private static let byUnicodeName: [(String, String)] = {
        var result: [(String, String)] = []
        for range in [0x231A...0x23FF, 0x2600...0x27BF, 0x2B00...0x2BFF, 0x1F300...0x1FAFF] {
            for value in range {
                guard let scalar = Unicode.Scalar(value), scalar.properties.isEmojiPresentation,
                      let name = scalar.properties.name?.lowercased().replacingOccurrences(of: " ", with: "_") else { continue }
                let emoji = String(Character(scalar))
                result.append((name, emoji))
            }
        }
        return result
    }()

    /// The emoji whose name starts with, or has a word starting with, or contains `query` (no colon), best first.
    public static func matches(for query: String, limit: Int = 8) -> [Match] {
        let q = query.lowercased()
        guard !q.isEmpty else { return [] }
        var ranked: [(rank: Int, order: Int, match: Match)] = []
        for (order, entry) in (common + byUnicodeName).enumerated() {
            let name = entry.0
            let rank: Int
            if name == q { rank = 0 }
            else if name.hasPrefix(q) { rank = 1 }
            else if name.contains("_" + q) { rank = 2 }
            else if name.contains(q) { rank = 3 }
            else { continue }
            ranked.append((rank, order, Match(name: name, emoji: entry.1)))
        }
        // (One entry for each emoji: its best name.)
        var seen = Set<String>()
        return ranked.sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }.map(\.match).filter { seen.insert($0.emoji).inserted }.prefix(limit).map { $0 }
    }
}
