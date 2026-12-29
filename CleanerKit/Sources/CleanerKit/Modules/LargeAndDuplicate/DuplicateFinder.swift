import Foundation

public struct DuplicateMember: Sendable {
    public let file: ScannedFile
    public let clone: CloneIdentity?
    public let attributes: ExtendedAttributeSignature
    public let modifiedAt: Date?
}

public struct DuplicateSet: Sendable {
    public let members: [DuplicateMember]
    public let logicalBytes: Int64

    public var cloneFamily: CloneIdentity? {
        let clones = members.compactMap(\.clone).filter { $0.referenceCount > 1 }
        guard clones.count == members.count, let first = clones.first,
              clones.allSatisfy({ $0.id == first.id }) else { return nil }
        return first
    }

    public var reachedWholeCloneFamily: Bool {
        guard let family = cloneFamily else { return false }
        return members.count >= Int(family.referenceCount)
    }

    public var indicativeBytes: Int64 {
        guard cloneFamily == nil else {
            return reachedWholeCloneFamily ? members[0].file.allocatedBytes : 0
        }
        let families = Dictionary(grouping: members.dropFirst()) { member in
            member.clone.flatMap { $0.referenceCount > 1 ? $0.id : nil }
        }
        return families.reduce(0) { total, family in
            guard family.key != nil, let clone = family.value[0].clone else {
                return total + family.value.reduce(0) { $0 + $1.file.ownBytes }
            }
            let isWhole = family.value.count >= Int(clone.referenceCount)
            return total + (isWhole
                ? family.value[0].file.allocatedBytes
                : family.value.reduce(0) { $0 + ($1.clone?.privateBytes ?? 0) })
        }
    }

    public var hasDifferingAttributes: Bool {
        guard let first = members.first else { return false }
        return members.contains { $0.attributes.digest != first.attributes.digest }
    }

    public var hasResourceFork: Bool { members.contains { $0.attributes.hasResourceFork } }

    public var contentAddressedStore: ContentAddressedStore? {
        members.lazy.compactMap { ContentAddressedStore.owning($0.file.url) }.first
    }
}

public struct DuplicateFinderResult: Sendable {
    public var sets: [DuplicateSet] = []
    public var unreadable: [UnreadablePath] = []
}

public struct DuplicateFinder: Sendable {
    public init() {}

    public func sets(
        in candidates: [ScannedFile],
        reporting: (String, Int) -> Void
    ) -> DuplicateFinderResult {
        var result = DuplicateFinderResult()

        let bySize = Dictionary(grouping: candidates, by: \.logicalBytes)
        for (size, sized) in bySize.sorted(by: { $0.key > $1.key }) where sized.count > 1 {
            for sampled in group(sized, by: { ContentDigest.sample(of: $0.url, length: size) },
                                 unreadable: &result.unreadable, reporting: reporting)
            where sampled.count > 1 {
                for identical in group(sampled, by: { ContentDigest.full(of: $0.url) },
                                       unreadable: &result.unreadable, reporting: reporting)
                where identical.count > 1 {
                    result.sets.append(set(of: identical, logicalBytes: size))
                }
            }
        }

        let priced = result.sets.map { (set: $0, bytes: $0.indicativeBytes) }
        let ranked = priced.sorted { left, right in
            guard left.bytes == right.bytes else { return left.bytes > right.bytes }
            return left.set.members[0].file.url.path < right.set.members[0].file.url.path
        }
        result.sets = ranked.map { $0.set }
        return result
    }

    private func group(
        _ files: [ScannedFile],
        by digest: (ScannedFile) -> Data?,
        unreadable: inout [UnreadablePath],
        reporting: (String, Int) -> Void
    ) -> [[ScannedFile]] {
        var groups: [Data: [ScannedFile]] = [:]
        for file in files {
            reporting(file.url.path, groups.count)
            guard let value = autoreleasepool(invoking: { digest(file) }) else {
                unreadable.append(UnreadablePath(url: file.url, root: nil, errnoValue: nil))
                continue
            }
            groups[value, default: []].append(file)
        }
        return Array(groups.values)
    }

    private func set(of files: [ScannedFile], logicalBytes: Int64) -> DuplicateSet {
        let ordered = files.sorted {
            ($0.url.pathComponents.count, $0.url.path) < ($1.url.pathComponents.count, $1.url.path)
        }
        let members = ordered.map { file in
            DuplicateMember(
                file: file,
                clone: {
                    if case .identified(let clone) = CloneIdentity.read(url: file.url) { return clone }
                    return nil
                }(),
                attributes: ExtendedAttributes.signature(of: file.url),
                modifiedAt: FileDates.modificationDate(of: file.url)
            )
        }
        return DuplicateSet(members: members, logicalBytes: logicalBytes)
    }
}
