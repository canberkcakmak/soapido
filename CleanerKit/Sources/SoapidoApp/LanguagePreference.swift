import CleanerKit
import Foundation

enum LanguagePreference: String, CaseIterable, Identifiable {
    case system
    case german
    case english
    case spanish
    case french
    case italian
    case portuguese
    case turkish
    case russian
    case arabic
    case japanese
    case chinese
    case korean

    var id: String { rawValue }

    var localeIdentifier: String? {
        switch self {
        case .system: return nil
        case .german: return "de"
        case .english: return "en"
        case .spanish: return "es"
        case .french: return "fr"
        case .italian: return "it"
        case .portuguese: return "pt-PT"
        case .turkish: return "tr"
        case .russian: return "ru"
        case .arabic: return "ar"
        case .japanese: return "ja"
        case .chinese: return "zh-Hans"
        case .korean: return "ko"
        }
    }

    var label: String {
        switch self {
        case .system: return L("settings.language.system")
        case .german: return L("settings.language.german")
        case .english: return L("settings.language.english")
        case .spanish: return L("settings.language.spanish")
        case .french: return L("settings.language.french")
        case .italian: return L("settings.language.italian")
        case .portuguese: return L("settings.language.portuguese")
        case .turkish: return L("settings.language.turkish")
        case .russian: return L("settings.language.russian")
        case .arabic: return L("settings.language.arabic")
        case .japanese: return L("settings.language.japanese")
        case .chinese: return L("settings.language.chinese")
        case .korean: return L("settings.language.korean")
        }
    }

    static var translations: [LanguagePreference] {
        allCases.filter { $0 != .system }
    }
}
