import Darwin
import Foundation

final class BulkDirectoryReader {
    struct Entry {
        enum Kind { case directory, file, other }

        var name = ""
        var kind = Kind.other
        var inode: UInt64 = 0
        var linkCount: UInt32 = 1
        var allocatedBytes: Int64 = 0
        /// Nil unless the blocks are shared with another file.
        var cloneID: UInt64?
        var isDataless = false
        var isMountPoint = false
    }

    private static let bufferSize = 256 * 1024
    private static let isDirectory: UInt32 = 2
    private static let isRegularFile: UInt32 = 1
    private static let datalessFlag: UInt32 = 0x4000_0000

    private let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
    private var request: attrlist = {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(bitPattern: ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_FLAGS)
            | attrgroup_t(ATTR_CMN_FILEID) | attrgroup_t(ATTR_CMN_ERROR) | ATTR_CMN_RETURNED_ATTRS_BIT
        list.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        list.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE)
        list.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_CLONE_REFCNT)
        return list
    }()

    deinit { buffer.deallocate() }

    func read(_ path: String, _ take: (Entry) -> Void) -> Int32? {
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return errno }
        defer { close(descriptor) }
        while true {
            let count = getattrlistbulk(
                descriptor, &request, buffer, Self.bufferSize, UInt64(FSOPT_ATTR_CMN_EXTENDED)
            )
            guard count >= 0 else { return errno }
            guard count > 0 else { return nil }
            var record = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = record.loadUnaligned(as: UInt32.self)
                if let entry = Self.entry(at: record + 4) { take(entry) }
                record += Int(length)
            }
        }
    }

    /// The kernel packs only what it could answer, in the order of the bits.
    private static func entry(at start: UnsafeRawPointer) -> Entry? {
        let returned = start.loadUnaligned(as: attribute_set_t.self)
        var cursor = start + MemoryLayout<attribute_set_t>.size
        func next<Value>(_ type: Value.Type) -> Value {
            defer { cursor += MemoryLayout<Value>.size }
            return cursor.loadUnaligned(as: type)
        }

        var entry = Entry()
        if returned.commonattr & attrgroup_t(ATTR_CMN_ERROR) != 0, next(UInt32.self) != 0 { return nil }
        guard returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 else { return nil }
        let nameStart = cursor
        let name = next(attrreference_t.self)
        entry.name = String(cString: (nameStart + Int(name.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
        if returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            switch next(UInt32.self) {
            case isDirectory: entry.kind = .directory
            case isRegularFile: entry.kind = .file
            default: entry.kind = .other
            }
        }
        if returned.commonattr & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
            entry.isDataless = next(UInt32.self) & datalessFlag != 0
        }
        if returned.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0 { entry.inode = next(UInt64.self) }
        if returned.dirattr & attrgroup_t(ATTR_DIR_MOUNTSTATUS) != 0 {
            entry.isMountPoint = next(UInt32.self) & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0
        }
        if returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 { entry.linkCount = next(UInt32.self) }
        if returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 { entry.allocatedBytes = next(Int64.self) }
        let cloneID = returned.forkattr & attrgroup_t(ATTR_CMNEXT_CLONEID) != 0 ? next(UInt64.self) : 0
        let references = returned.forkattr & attrgroup_t(ATTR_CMNEXT_CLONE_REFCNT) != 0 ? next(UInt32.self) : 1
        if references > 1 { entry.cloneID = cloneID }
        return entry
    }
}

private let ATTR_CMN_RETURNED_ATTRS_BIT: attrgroup_t = 0x8000_0000
