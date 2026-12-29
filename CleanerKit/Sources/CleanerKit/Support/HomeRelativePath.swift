import Foundation

public enum HomeRelativePath {
    public static func abbreviated(_ url: URL, in home: URL) -> String {
        let path = url.path
        guard path.hasPrefix(home.path + "/") else { return path }
        return "~" + path.dropFirst(home.path.count)
    }

    public static func display(of url: URL, in home: URL) -> String {
        isolated(abbreviated(url, in: home))
    }

    public static func isolated(_ text: String) -> String {
        "\u{2068}" + text + "\u{2069}"
    }
}
