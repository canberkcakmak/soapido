import Foundation

struct AndroidDevice: Equatable, Sendable {
    let name: String
    let title: String
    let folder: URL
    let entry: URL
    let lastUsedAt: Date?
}

struct AndroidDeviceInventory: Sendable {
    let homeDirectory: URL

    static func folder(inHome home: URL) -> URL { home.appendingPathComponent(".android/avd") }

    func devices() -> [AndroidDevice] {
        let root = Self.folder(inHome: homeDirectory)
        let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return entries
            .filter { $0.pathExtension == "ini" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { entry in
                let name = entry.deletingPathExtension().lastPathComponent
                let folder = Self.value(of: "path", in: entry).map(URL.init(fileURLWithPath:))
                    ?? root.appendingPathComponent("\(name).avd")
                guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
                let title = Self.value(of: "avd.ini.displayname", in: folder.appendingPathComponent("config.ini"))
                return AndroidDevice(
                    name: name,
                    title: title ?? AndroidEmulator.title(ofDeviceNamed: name),
                    folder: folder,
                    entry: entry,
                    lastUsedAt: Self.lastUse(of: folder)
                )
            }
    }

    private static func lastUse(of folder: URL) -> Date? {
        ["hardware-qemu.ini", "userdata-qemu.img.qcow2"]
            .compactMap { FileDates.modificationDate(of: folder.appendingPathComponent($0)) }
            .max()
    }

    private static func value(of key: String, in file: URL) -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == key, !parts[1].isEmpty { return parts[1] }
        }
        return nil
    }
}
