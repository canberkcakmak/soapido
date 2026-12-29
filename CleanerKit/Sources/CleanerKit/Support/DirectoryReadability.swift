import Darwin
import Foundation

public enum DirectoryReadability {
    public static func denialCode(of url: URL) -> Int32? {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor < 0 else {
            close(descriptor)
            return nil
        }
        return errno
    }
}
