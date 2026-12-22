import SwiftUI
import UIKit
import CoreText

/// The launcher's typeface (Settings > Look > Font). The game itself is not affected.
enum FontChoice: String, CaseIterable, Identifiable {
    case system, minecraft, pixelify

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .minecraft: return "Minecraft Java"
        case .pixelify: return "Pixelify Sans"
        }
    }

    /// The point size of each text style at the standard Dynamic Type size; custom faces scale from it.
    private static func size(of style: Font.TextStyle) -> CGFloat {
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

    /// The custom face for a weight, or nil for the system font (also when the game's letters cannot be read).
    private func faceName(heavy: Bool) -> String? {
        switch self {
        case .system: return nil
        case .minecraft: return MinecraftFont.load() ? MinecraftFont.name : nil
        case .pixelify: return heavy ? "PixelifySans-Bold" : "PixelifySans-Regular"
        }
    }

    /// The game's letters are wider than the system's, so they are set a little smaller.
    private var scale: CGFloat { self == .minecraft ? 0.9 : 1 }

    private static func isHeavy(_ weight: Font.Weight?) -> Bool {
        weight == .semibold || weight == .bold || weight == .heavy || weight == .black
    }

    func font(_ style: Font.TextStyle, _ weight: Font.Weight? = nil, design: Font.Design = .default) -> Font {
        let heavy = Self.isHeavy(weight) || (weight == nil && style == .headline)
        guard let face = faceName(heavy: heavy) else { return .system(style, design: design, weight: weight) }
        return .custom(face, size: Self.size(of: style) * scale, relativeTo: style)
    }

    func font(size: CGFloat, _ weight: Font.Weight, design: Font.Design = .default) -> Font {
        guard let face = faceName(heavy: Self.isHeavy(weight)) else { return .system(size: size, weight: weight, design: design) }
        return .custom(face, fixedSize: size * scale)
    }

    func uiFont(_ style: UIFont.TextStyle, size: CGFloat, heavy: Bool) -> UIFont? {
        guard let face = faceName(heavy: heavy), let font = UIFont(name: face, size: size * scale) else { return nil }
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }
}

private struct FontChoiceKey: EnvironmentKey { static let defaultValue = FontChoice.system }

extension EnvironmentValues {
    var fontChoice: FontChoice { get { self[FontChoiceKey.self] } set { self[FontChoiceKey.self] = newValue } }
}

private struct AppFontModifier: ViewModifier {
    @Environment(\.fontChoice) private var choice
    let font: (FontChoice) -> Font
    func body(content: Content) -> some View { content.font(font(choice)) }
}

extension View {
    /// A text style in the chosen typeface. Use this instead of `.font(.body)` and the like, or the text stays in the
    /// system font.
    func appFont(_ style: Font.TextStyle, _ weight: Font.Weight? = nil, design: Font.Design = .default) -> some View {
        modifier(AppFontModifier { $0.font(style, weight, design: design) })
    }

    func appFont(size: CGFloat, _ weight: Font.Weight, design: Font.Design = .default) -> some View {
        modifier(AppFontModifier { $0.font(size: size, weight, design: design) })
    }

    /// A title that the Block style sets in its pixel face, unless another typeface was chosen.
    func blockFont(_ pixelSize: CGFloat, _ style: Font.TextStyle, _ weight: Font.Weight, design: Font.Design = .default, block: Bool) -> some View {
        modifier(AppFontModifier { choice in
            block && choice == .system ? Font.pixel(pixelSize, relativeTo: style) : choice.font(style, weight, design: design)
        })
    }
}

/// The parts UIKit draws (navigation titles, tab labels, segmented controls) do not read SwiftUI's font.
enum FontChrome {
    @MainActor static func apply(_ choice: FontChoice) {
        func attributes(_ style: UIFont.TextStyle, _ size: CGFloat, _ heavy: Bool) -> [NSAttributedString.Key: Any]? {
            choice.uiFont(style, size: size, heavy: heavy).map { [.font: $0] }
        }
        let title = attributes(.headline, 17, true)
        let large = attributes(.largeTitle, 34, true)
        let tab = attributes(.caption2, 10, false)
        let segment = attributes(.footnote, 13, false)

        func styleBar(_ bar: UINavigationBar) { bar.titleTextAttributes = title; bar.largeTitleTextAttributes = large }
        func styleItem(_ item: UITabBarItem) { item.setTitleTextAttributes(tab, for: .normal) }
        func styleControl(_ control: UISegmentedControl) { control.setTitleTextAttributes(segment, for: .normal) }

        // New bars take these; the ones already on screen are set one by one.
        styleBar(UINavigationBar.appearance())
        styleItem(UITabBarItem.appearance())
        styleControl(UISegmentedControl.appearance())

        func walk(_ view: UIView) {
            if let bar = view as? UINavigationBar { styleBar(bar) }
            if let bar = view as? UITabBar { for item in bar.items ?? [] { styleItem(item) } }
            if let control = view as? UISegmentedControl { styleControl(control) }
            for child in view.subviews { walk(child) }
        }
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] { walk(window) }
        }
    }
}
