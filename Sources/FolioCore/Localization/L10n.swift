import Foundation
import Combine

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case system
    case en
    case fr
}

@MainActor
public final class L10n: ObservableObject {
    public static let shared = L10n()

    @Published public private(set) var activeCode: String = "en"

    private var tables: [String: [String: String]] = [:]
    private var selectedLanguage: AppLanguage = .system
    private let customLocalesDirectory: URL?

    public init(customLocalesDirectory: URL? = nil) {
        self.customLocalesDirectory = customLocalesDirectory
        loadTables()
        setLanguage(.system)
    }

    public var currentLocale: Locale {
        Locale(identifier: activeCode == "fr" ? "fr_FR" : "en_US")
    }

    public func setLanguage(_ language: AppLanguage) {
        selectedLanguage = language
        let resolved: String
        switch language {
        case .en:
            resolved = "en"
        case .fr:
            resolved = "fr"
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            resolved = preferred.hasPrefix("fr") ? "fr" : "en"
        }
        if activeCode != resolved {
            activeCode = resolved
        } else {
            objectWillChange.send()
        }
    }

    public func t(_ key: String, _ params: [String: String] = [:]) -> String {
        let template = tables[activeCode]?[key]
            ?? tables["en"]?[key]
            ?? key
        guard !params.isEmpty else { return template }
        var out = template
        for (k, v) in params {
            out = out.replacingOccurrences(of: "{\(k)}", with: v)
        }
        return out
    }

    public func plural(_ keyPrefix: String, count: Int) -> String {
        let suffix: String
        if count == 0 {
            suffix = "zero"
        } else if count == 1 {
            suffix = "one"
        } else {
            suffix = "other"
        }
        return t("\(keyPrefix).\(suffix)", ["count": "\(count)"])
    }

    public func formatBytesMB(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576.0
        let fmt = NumberFormatter()
        fmt.locale = currentLocale
        fmt.numberStyle = .decimal
        fmt.minimumFractionDigits = mb < 10 ? 1 : 0
        fmt.maximumFractionDigits = mb < 10 ? 1 : 0
        let num = fmt.string(from: NSNumber(value: mb)) ?? "\(Int(mb.rounded()))"
        return "\(num) \(t("unit.mb"))"
    }

    public func formatRelativeDate(_ date: Date, now: Date = Date()) -> String {
        let delta = now.timeIntervalSince(date)
        if delta < 45 {
            return t("app.updated_just_now")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = currentLocale
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }

    public func allKeys(for code: String) -> Set<String> {
        Set(tables[code]?.keys ?? Dictionary<String, String>().keys)
    }

    public func rawValue(for key: String, code: String) -> String? {
        tables[code]?[key]
    }

    private func loadTables() {
        for code in ["en", "fr"] {
            if let data = locateLocaleData(code: code),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                tables[code] = parsed
            }
        }
    }

    private func locateLocaleData(code: String) -> Data? {
        var candidates: [URL] = []

        if let customLocalesDirectory {
            candidates.append(customLocalesDirectory.appendingPathComponent("\(code).json"))
        }
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("locales/\(code).json"))
            candidates.append(resURL.appendingPathComponent("\(code).json"))
        }

        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("locales/\(code).json"))

        let sourceFallback = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Localization
            .deletingLastPathComponent() // FolioCore
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // root
            .appendingPathComponent("locales/\(code).json")
        candidates.append(sourceFallback)

        for url in candidates {
            if let data = try? Data(contentsOf: url) {
                return data
            }
        }
        return nil
    }
}
