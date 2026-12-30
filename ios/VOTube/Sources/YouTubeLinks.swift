import Foundation

/// Which YouTube address belongs to which page of the app.
enum YouTubeLinks {
    static let home = URL(string: "https://m.youtube.com/")!

    static func isYouTube(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be"
    }

    /// Google sign-in also passes through regional domains such as google.de and google.co.uk.
    static func isGoogle(_ host: String?) -> Bool {
        host?.range(of: #"^([a-z0-9-]+\.)*google\.(com|co\.[a-z]{2}|com\.[a-z]{2}|[a-z]{2,3})$"#,
                    options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func videoId(_ url: URL?) -> String? {
        guard let url, isYouTube(url.host), url.host != "music.youtube.com" else { return nil }
        if url.host == "youtu.be" { return url.pathComponents.dropFirst().first }
        guard url.path == "/watch" else { return nil }
        let id = item("v", url)
        return id?.isEmpty == false ? id : nil
    }

    /// Link that opens the video on the mobile site, keeping its playlist, at the given second.
    static func watch(_ id: String, like url: URL? = nil, at seconds: Int? = nil) -> URL {
        var parts = URLComponents(string: "https://m.youtube.com/watch")!
        parts.queryItems = [URLQueryItem(name: "v", value: id)]
        if let list = url.flatMap({ item("list", $0) }) { parts.queryItems?.append(URLQueryItem(name: "list", value: list)) }
        let time = seconds.map { $0 > 0 ? "\($0)s" : nil } ?? url.flatMap { item("t", $0) }
        if let time { parts.queryItems?.append(URLQueryItem(name: "t", value: time)) }
        return parts.url!
    }

    private static func item(_ name: String, _ url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }
}
