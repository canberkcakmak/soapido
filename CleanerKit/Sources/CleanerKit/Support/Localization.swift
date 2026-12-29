import Foundation

public func L(_ key: String, _ arguments: CVarArg...) -> String {
    format(key: key, arguments: arguments)
}

func format(key: String, arguments: [CVarArg]) -> String {
    let translated = localizationBundle.localizedString(forKey: key, value: key, table: nil)
    guard !arguments.isEmpty else { return translated }

    if signature(for: key, format: translated, in: pluralTable).accepts(arguments) {
        return String(format: translated, locale: .current, arguments: arguments)
    }

    CleanerLog.app.error(
        "localised format for \(key, privacy: .public) does not match its arguments; falling back"
    )

    let base = baseLocalizationBundle?.localizedString(forKey: key, value: key, table: nil) ?? key
    guard base != key, signature(for: key, format: base, in: basePluralTable).accepts(arguments) else {
        return key
    }
    return String(format: base, locale: .current, arguments: arguments)
}

private func signature(for key: String, format: String, in plurals: PluralTable) -> FormatSignature {
    plurals.signature(for: key) ?? FormatSignature(format)
}

let localizationBundle: Bundle = ResourceBundleLocator.locate(
    "CleanerKit_CleanerKit",
    anchoredTo: Bundle(for: LibraryBundleAnchor.self)
) ?? .main

/// `Bundle(for:)` needs a class to name the binary this code was loaded from.
private final class LibraryBundleAnchor {}

let baseLocalizationBundle: Bundle? = {
    guard let path = localizationBundle.path(forResource: "tr", ofType: "lproj") else { return nil }
    return Bundle(path: path)
}()

private let pluralTable = PluralTable(bundle: localizationBundle)
private let basePluralTable = PluralTable(bundle: baseLocalizationBundle)

/// The conversion specifiers of a format string, checked against the arguments before use.
struct FormatSignature {
    enum Kind: Equatable {
        case object
        case integer
        case floatingPoint
        case unsupported
    }

    struct Conversion: Equatable {
        let position: Int?
        let kind: Kind
    }

    let conversions: [Conversion]

    let kinds: [Kind]?

    init(_ format: String) {
        conversions = Self.conversions(in: format)

        var positional: [Int: Kind] = [:]
        var sequential: [Kind] = []
        for conversion in conversions {
            if let position = conversion.position {
                // One argument read as two types would be misread by one of them.
                if let earlier = positional[position], earlier != conversion.kind {
                    kinds = nil
                    return
                }
                positional[position] = conversion.kind
            } else {
                sequential.append(conversion.kind)
            }
        }

        if !positional.isEmpty && !sequential.isEmpty {
            kinds = nil
            return
        }
        if positional.isEmpty {
            kinds = sequential
            return
        }
        // Positions must be contiguous: `String(format:)` reads past the list over a gap.
        let highest = positional.keys.max() ?? 0
        guard highest == positional.count else { kinds = nil; return }
        kinds = (1...highest).compactMap { positional[$0] }
    }

    private static func conversions(in format: String) -> [Conversion] {
        var conversions: [Conversion] = []
        let characters = Array(format)
        var index = 0

        while index < characters.count {
            guard characters[index] == "%" else { index += 1; continue }
            index += 1
            guard index < characters.count else { break }
            if characters[index] == "%" { index += 1; continue }

            var position: Int?
            var digits = ""
            var lookahead = index
            while lookahead < characters.count, characters[lookahead].isNumber {
                digits.append(characters[lookahead]); lookahead += 1
            }
            if !digits.isEmpty, lookahead < characters.count, characters[lookahead] == "$" {
                guard let declared = Int(digits) else {
                    conversions.append(Conversion(position: nil, kind: .unsupported))
                    break
                }
                position = declared
                index = lookahead + 1
            }

            // A string that ends after a position marker ("%1$") never says what it reads.
            guard index < characters.count else {
                conversions.append(Conversion(position: nil, kind: .unsupported))
                break
            }

            let kind: Kind
            if characters[index] == "#", index + 1 < characters.count, characters[index + 1] == "@" {
                index += 2
                while index < characters.count, characters[index] != "@" { index += 1 }
                guard index < characters.count else { break }
                index += 1
                kind = .unsupported
            } else {
                while index < characters.count, "0123456789.+- #'hlLqjzt".contains(characters[index]) {
                    index += 1
                }
                guard index < characters.count else { break }
                kind = Self.kind(of: characters[index])
                index += 1
            }

            conversions.append(Conversion(position: position, kind: kind))
        }
        return conversions
    }

    func accepts(_ arguments: [CVarArg]) -> Bool {
        guard let kinds else { return false }
        guard kinds.count == arguments.count else { return false }
        return zip(kinds, arguments).allSatisfy { kind, argument in
            kind != .unsupported && kind == Self.kind(of: argument)
        }
    }

    private static func kind(of conversion: Character) -> Kind {
        switch conversion {
        case "@": return .object
        case "d", "i", "u", "x", "X", "o", "c", "D", "U", "O": return .integer
        case "f", "F", "e", "E", "g", "G", "a", "A": return .floatingPoint
        default: return .unsupported
        }
    }

    private static func kind(of argument: CVarArg) -> Kind {
        switch argument {
        case is Int, is Int8, is Int16, is Int32, is Int64,
             is UInt, is UInt8, is UInt16, is UInt32, is UInt64: return .integer
        case is Double, is Float, is CGFloat: return .floatingPoint
        case is String, is NSString, is NSNumber, is NSObject: return .object
        default: return .unsupported
        }
    }
}
