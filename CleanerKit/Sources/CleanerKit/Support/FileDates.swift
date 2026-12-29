import Foundation

public enum FileDates {
    public static func creationDate(of url: URL) -> Date? {
        value(of: url, key: .creationDateKey)?.creationDate
    }

    public static func modificationDate(of url: URL) -> Date? {
        value(of: url, key: .contentModificationDateKey)?.contentModificationDate
    }

    private static func value(of url: URL, key: URLResourceKey) -> URLResourceValues? {
        try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [key])
    }
}
