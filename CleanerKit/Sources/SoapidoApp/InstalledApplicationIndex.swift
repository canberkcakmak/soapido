import CleanerKit
import Foundation

@MainActor
@Observable
final class InstalledApplicationIndex {
    private(set) var applications: [ApplicationBundle] = []
    private(set) var hasRead = false
    private(set) var sizes: [String: Int64] = [:]
    private(set) var isMeasuringSizes = false
    private(set) var installedDates: [String: Date] = [:]

    private let directories: [URL]
    private let scan: @Sendable ([URL]) -> [ApplicationBundle]
    private var readStamp: [String: Date] = [:]
    private var isReading = false

    init(
        directories: [URL] = SecurityCatalogue.applicationDirectories(),
        scan: @escaping @Sendable ([URL]) -> [ApplicationBundle] = {
            InstalledApplications.scan(directories: $0, readsSignatures: false).applications
        }
    ) {
        self.directories = directories
        self.scan = scan
    }

    func refreshIfChanged() async {
        let stamp = Self.stamp(of: directories)
        guard !isReading, !hasRead || stamp != readStamp else { return }
        isReading = true
        defer { isReading = false }

        let directories = directories
        let scan = scan
        let found = await Task.detached(priority: .userInitiated) {
            scan(directories)
        }.value
        let ownBundlePath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        applications = found
            .filter { $0.url.resolvingSymlinksInPath().path != ownBundlePath }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        installedDates = Self.installedDates(of: applications)
        readStamp = stamp
        hasRead = true
        if !sizes.isEmpty { await measureSizes() }
    }

    func measureSizes() async {
        let missing = applications.map(\.url).filter { sizes[$0.path] == nil }
        guard !isMeasuringSizes, !missing.isEmpty else { return }
        isMeasuringSizes = true
        defer { isMeasuringSizes = false }
        let measured = await Task.detached(priority: .utility) {
            missing.map { url -> (String, Int64) in
                var sizer = DeduplicatingSizer()
                sizer.addRecursively(url: url)
                return (url.path, sizer.totalAllocatedBytes)
            }
        }.value
        for (path, bytes) in measured { sizes[path] = bytes }
    }

    private static func installedDates(of applications: [ApplicationBundle]) -> [String: Date] {
        var dates: [String: Date] = [:]
        for application in applications {
            let values = try? application.url.resourceValues(
                forKeys: [.addedToDirectoryDateKey, .creationDateKey]
            )
            dates[application.url.path] = values?.addedToDirectoryDate ?? values?.creationDate
        }
        return dates
    }

    static func stamp(of directories: [URL]) -> [String: Date] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey, .isPackageKey]
        var stamp: [String: Date] = [:]
        for directory in directories {
            guard let modified = try? directory.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
            else { continue }
            stamp[directory.path] = modified
            let children = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )) ?? []
            for child in children {
                guard let values = try? child.resourceValues(forKeys: Set(keys)),
                      values.isDirectory == true, values.isPackage != true,
                      let childModified = values.contentModificationDate
                else { continue }
                stamp[child.path] = childModified
            }
        }
        return stamp
    }
}
