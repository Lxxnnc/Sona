import CoreText
import SwiftUI
import UniformTypeIdentifiers

/// The app's one font: the system's in one of its designs, or a font file the person imported.
/// Read once at launch, so a change takes effect after a restart.
enum SonaFont {
    enum Choice: String, CaseIterable, Identifiable {
        case standard, rounded, serif, monospaced, imported
        var id: String { rawValue }
        var title: String {
            switch self {
            case .standard: return "Default"
            case .rounded: return "Rounded"
            case .serif: return "Serif"
            case .monospaced: return "Monospaced"
            case .imported: return "My font"
            }
        }
    }

    private static let choiceKey = "appFontChoice"
    private static let familyKey = "appFontFamily"
    private static let fileKey = "appFontFile"

    /// What was chosen when the app launched. The imported font's files are registered with Core
    /// Text here, the first time anything asks.
    private static let launch: (choice: Choice, family: String?) = {
        let saved = Choice(rawValue: UserDefaults.standard.string(forKey: choiceKey) ?? "") ?? .standard
        if saved == .imported {
            if let family = registerImportedFont() { return (.imported, family) }
            return (.standard, nil)
        }
        return (saved, nil)
    }()

    static var choice: Choice { launch.choice }
    static var family: String? { launch.family }

    /// The system design for the choices that are one; nil for the default and the imported font.
    static var design: Font.Design? {
        switch launch.choice {
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        case .standard, .imported: return nil
        }
    }

    // ---- Text styles --------------------------------------------------------------------

    private static func baseSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        @unknown default: return 17
        }
    }

    /// A text style in the chosen font; it still scales with Dynamic Type.
    static func text(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        if let family = launch.family {
            let font = Font.custom(family, size: baseSize(style), relativeTo: style)
            if let weight { return font.weight(weight) }
            return style == .headline ? font.weight(.semibold) : font
        }
        let font = Font.system(style, design: design ?? .default)
        if let weight { return font.weight(weight) }
        return font
    }

    /// A fixed size in the chosen font.
    static func sized(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        if let family = launch.family { return Font.custom(family, fixedSize: size).weight(weight) }
        return Font.system(size: size, weight: weight, design: design ?? .default)
    }

    // ---- Importing ----------------------------------------------------------------------

    private static var folder: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("AppFont", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Registers the imported file and answers its family name, nil when there is none or Core
    /// Text will not take it.
    private static func registerImportedFont() -> String? {
        guard let name = UserDefaults.standard.string(forKey: fileKey) else { return nil }
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return familyName(of: url)
    }

    private static func familyName(of url: URL) -> String? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first else { return nil }
        return CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String
    }

    /// Copies a picked font file in. Answers its family name, or nil when it is not a font.
    static func importFont(from picked: URL) -> String? {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        guard familyName(of: picked) != nil else { return nil }
        removeImportedFile()
        let destination = folder.appendingPathComponent(picked.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        guard (try? FileManager.default.copyItem(at: picked, to: destination)) != nil else { return nil }
        UserDefaults.standard.set(destination.lastPathComponent, forKey: fileKey)
        let family = familyName(of: destination)
        UserDefaults.standard.set(family, forKey: familyKey)
        UserDefaults.standard.set(Choice.imported.rawValue, forKey: choiceKey)
        return family
    }

    static func select(_ choice: Choice) {
        UserDefaults.standard.set(choice.rawValue, forKey: choiceKey)
    }

    static func removeImported() {
        removeImportedFile()
        UserDefaults.standard.removeObject(forKey: fileKey)
        UserDefaults.standard.removeObject(forKey: familyKey)
        if UserDefaults.standard.string(forKey: choiceKey) == Choice.imported.rawValue {
            UserDefaults.standard.set(Choice.standard.rawValue, forKey: choiceKey)
        }
    }

    private static func removeImportedFile() {
        if let name = UserDefaults.standard.string(forKey: fileKey) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// The saved family of an imported font, for the settings page.
    static var savedFamily: String? { UserDefaults.standard.string(forKey: familyKey) }
    static var savedChoice: Choice {
        Choice(rawValue: UserDefaults.standard.string(forKey: choiceKey) ?? "") ?? .standard
    }
}
