import CryptoKit
import Foundation

public enum ContentDigest {
    static let sampleBytes = 64 * 1024
    static let blockBytes = 1024 * 1024

    public static func sample(of url: URL, length: Int64) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            guard let head = try handle.read(upToCount: sampleBytes) else { return nil }
            hasher.update(data: head)
            if length > Int64(sampleBytes) {
                try handle.seek(toOffset: UInt64(max(0, length - Int64(sampleBytes))))
                if let tail = try handle.read(upToCount: sampleBytes) { hasher.update(data: tail) }
            }
        } catch {
            return nil
        }
        return Data(hasher.finalize())
    }

    public static func full(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var failed = false
        while true {
            // Each block is released before the next is read, or a large file would pile up in memory.
            let finished = autoreleasepool { () -> Bool in
                do {
                    guard let block = try handle.read(upToCount: blockBytes), !block.isEmpty else {
                        return true
                    }
                    hasher.update(data: block)
                    return false
                } catch {
                    // A failed read must not yield a digest of the part that arrived.
                    failed = true
                    return true
                }
            }
            if finished { break }
        }
        return failed ? nil : Data(hasher.finalize())
    }
}
