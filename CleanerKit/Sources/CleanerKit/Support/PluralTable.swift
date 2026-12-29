import Foundation

struct PluralTable {
    private static let formatKey = "NSStringLocalizedFormatKey"
    private static let ruleTypeKey = "NSStringFormatSpecTypeKey"
    private static let valueTypeKey = "NSStringFormatValueTypeKey"

    private let formats: [String: String]

    init(bundle: Bundle?) {
        self.init(contentsOf: bundle?.url(forResource: "Localizable", withExtension: "stringsdict"))
    }

    init(contentsOf url: URL?) {
        guard let url, let entries = NSDictionary(contentsOf: url) as? [String: [String: Any]] else {
            formats = [:]
            return
        }
        formats = entries.compactMapValues(Self.expanded)
    }

    func signature(for key: String) -> FormatSignature? {
        formats[key].map(FormatSignature.init)
    }

    static func expanded(_ entry: [String: Any]) -> String? {
        guard let format = entry[Self.formatKey] as? String,
              let references = try? NSRegularExpression(pattern: "%(\\d+\\$)?#@([^@]+)@")
        else { return nil }

        var expanded = ""
        var cursor = format.startIndex
        var variables: [(kind: FormatSignature.Kind, categories: [String])] = []

        for match in references.matches(in: format, range: NSRange(format.startIndex..., in: format)) {
            guard let reference = Range(match.range, in: format),
                  let nameRange = Range(match.range(at: 2), in: format),
                  let variable = entry[String(format[nameRange])] as? [String: Any],
                  let valueType = variable[Self.valueTypeKey] as? String,
                  let declared = FormatSignature("%" + valueType).conversions.first?.kind,
                  declared != .unsupported,
                  let categories = Self.categories(of: variable)
            else { return nil }

            let position = Range(match.range(at: 1), in: format).map { String(format[$0]) } ?? ""
            expanded += String(format[cursor..<reference.lowerBound]) + "%" + position + valueType
            cursor = reference.upperBound
            variables.append((declared, categories))
        }

        expanded += String(format[cursor...])
        guard let kinds = FormatSignature(expanded).kinds else { return nil }
        for variable in variables where !Self.categories(variable.categories, fit: kinds, declaring: variable.kind) {
            return nil
        }
        return expanded
    }

    private static func categories(of variable: [String: Any]) -> [String]? {
        var categories: [String] = []
        for (name, value) in variable where name != Self.ruleTypeKey && name != Self.valueTypeKey {
            guard let category = value as? String else { return nil }
            categories.append(category)
        }
        return categories
    }

    private static func categories(
        _ categories: [String],
        fit kinds: [FormatSignature.Kind],
        declaring declared: FormatSignature.Kind
    ) -> Bool {
        for category in categories {
            let conversions = FormatSignature(category).conversions
            for conversion in conversions {
                guard let position = conversion.position else {
                    // Without a position, a category may omit the marker only when it carries the count
                    // alone.
                    guard conversions.count == 1, conversion.kind == declared else { return false }
                    continue
                }
                // Positions are 1-based; "%0$" would index before the list.
                guard position >= 1, position <= kinds.count,
                      kinds[position - 1] == conversion.kind else { return false }
            }
        }
        return true
    }
}
