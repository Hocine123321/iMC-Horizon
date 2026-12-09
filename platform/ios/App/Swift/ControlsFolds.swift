import SwiftUI

/// Which sections of the Controls tab are folded. Kept in launcher.txt (`controls.collapsed`, comma separated, "none" when
/// every section is open). Until the player folds or opens one, the long rarely-used sections start folded.
@MainActor
final class ControlsFolds: ObservableObject {
    static let key = "controls.collapsed"
    static let defaults: Set<String> = ["controller", "calibration"]
    /// The sections in page order: the Jump to menu lists these.
    static let sections: [(String, String)] = [
        ("buttons", "Buttons"), ("looking", "Looking and moving"), ("menus", "Menus and inventory"),
        ("controller", "Controller"), ("performance", "Performance"), ("calibration", "Calibration"),
    ]

    @Published private(set) var collapsed: Set<String>

    init() {
        if let s = LauncherFile.get(Self.key) {
            collapsed = s == "none" ? [] : Set(s.split(separator: ",").map(String.init))
        } else {
            collapsed = Self.defaults
        }
    }

    func isCollapsed(_ id: String) -> Bool { collapsed.contains(id) }

    func toggle(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
        save()
    }

    func expand(_ id: String) {
        guard collapsed.remove(id) != nil else { return }
        save()
    }

    private func save() { LauncherFile.set(Self.key, collapsed.isEmpty ? "none" : collapsed.sorted().joined(separator: ",")) }
}

/// A section of settings under a tappable heading: the heading shows a chevron and folds the group away.
struct FoldSection<Content: View>: View {
    @ObservedObject private var folds: ControlsFolds
    let id: String
    let title: String
    let content: Content

    init(_ folds: ControlsFolds, _ id: String, _ title: String, @ViewBuilder content: () -> Content) {
        _folds = ObservedObject(wrappedValue: folds)
        self.id = id; self.title = title; self.content = content()
    }

    var body: some View {
        let closed = folds.isCollapsed(id)
        VStack(spacing: 10) {
            Button { Haptics.select(); withAnimation(Motion.quick) { folds.toggle(id) } } label: {
                HStack {
                    Text(title.uppercased()).font(.footnote.weight(.semibold)).tracking(1.1).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(closed ? -90 : 0))
                }
                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(closed ? "Folded" : "Open")
            .accessibilityHint("Double tap to \(closed ? "open" : "fold")")
            if !closed { content }
        }
        .id("fold-" + id)
    }
}
