import Foundation

enum PooledWalk {
    enum Step {
        case onward, skipContents, stop
    }

    static func visit(
        _ root: URL,
        keys: [URLResourceKey],
        options: FileManager.DirectoryEnumerationOptions = [],
        _ look: (URL) -> Step
    ) {
        guard let walker = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: options
        ) else { return }
        var isOver = false
        while !isOver {
            isOver = autoreleasepool {
                guard let entry = walker.nextObject() as? URL else { return true }
                switch look(entry) {
                case .onward: return false
                case .skipContents:
                    walker.skipDescendants()
                    return false
                case .stop: return true
                }
            }
        }
    }
}
