import CleanerKit
import Foundation

extension String {
    var abbreviatingHomeDirectory: String {
        guard hasPrefix(NSHomeDirectory()) else { return self }
        return "~" + dropFirst(NSHomeDirectory().count)
    }

    var displayedFilePath: String {
        HomeRelativePath.isolated(abbreviatingHomeDirectory)
    }
}
