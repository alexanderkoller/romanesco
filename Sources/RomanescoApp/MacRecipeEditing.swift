#if os(macOS)
import SwiftUI
import RomanescoKit

/// The parts of the Mac recipe page that are edited in place, one at a time.
enum MacRecipeSection: Hashable {
    case title, photos, facts, description, ingredients, directions, notes, nutrition
}

/// The section being edited: a working copy of the recipe and the revision it started
/// from, so saving it uses the normal expected-revision conflict check.
struct MacRecipeEdit {
    let section: MacRecipeSection
    var draft: Recipe
    let original: Recipe
}

/// Hands a freshly created recipe from the library to the recipe page, which opens its
/// title for typing.
@MainActor
final class MacRecipeEditRequest {
    static let shared = MacRecipeEditRequest()
    var renameRecipeID: UUID?
}

/// The small "Bearbeiten" pill a section shows while the pointer is over it.
struct MacSectionEditButton: View {
    let visible: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Bearbeiten", systemImage: "pencil")
                .font(.callout.weight(.medium))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        // VoiceOver reaches editing through the section's own action instead.
        .accessibilityHidden(true)
        .help("Bearbeiten")
    }
}

/// A recipe section that reads normally and turns into its editor in place.
/// While reading, pointing at it reveals an edit pill; while editing, Esc cancels and
/// ⌘↩ finishes.
struct MacEditableSection<Display: View, Editor: View>: View {
    let name: String
    let isEditing: Bool
    /// The display places the edit pill itself (for sections whose top-right corner is
    /// already used); otherwise it floats at the top right.
    var placesButtonItself = false
    let onEdit: () -> Void
    let onCancel: () -> Void
    let onDone: () -> Void
    @ViewBuilder let display: (MacSectionEditButton) -> Display
    @ViewBuilder let editor: () -> Editor
    @State private var hovering = false

    var body: some View {
        if isEditing {
            VStack(alignment: .leading, spacing: 12) {
                editor()
                HStack(spacing: 10) {
                    Spacer()
                    Button("Abbrechen", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    Button("Fertig", action: onDone)
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .tint(RomanescoTheme.accent)
                        .help("Fertig (⌘↩)")
                }
                .font(.body)
                .controlSize(.regular)
            }
            .transition(.opacity)
        } else {
            let button = MacSectionEditButton(visible: hovering, action: onEdit)
            display(button)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topTrailing) {
                    if !placesButtonItself { button }
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .accessibilityAction(named: Text(RomanescoLocalization.format(
                    "recipe.section.edit", table: "Generated", name
                )), onEdit)
        }
    }
}

/// A multi-line text editor that looks like the page's own text on a raised field, sized
/// to its content, and takes keyboard focus when it opens.
struct MacSectionTextEditor: View {
    @Binding var text: String
    let placeholder: String
    var minLines = 3
    @FocusState private var focused: Bool

    var body: some View {
        let lines = max(minLines, text.components(separatedBy: "\n").count + 1)
        TextEditor(text: $text)
            .scrollContentBackground(.hidden)
            .lineSpacing(3)
            .focused($focused)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(height: min(640, CGFloat(lines) * 26 + 20))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(RomanescoTheme.secondaryInk)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .background(RomanescoTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(RomanescoTheme.accent, lineWidth: 1.5)
            }
            .onAppear { focused = true }
    }
}

/// Five stars on the photo: the filled ones show the rating; while the pointer is over the
/// title area the empty ones appear too, and clicking a star sets the rating (clicking the
/// current rating clears it).
struct MacRatingStars: View {
    let rating: Int
    let showsEmpty: Bool
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { value in
                Button { onSelect(value == rating ? 0 : value) } label: {
                    Image(systemName: value <= rating ? "star.fill" : "star")
                        .opacity(value <= rating || showsEmpty ? 1 : 0)
                }
                .buttonStyle(.plain)
                .help(RomanescoLocalization.format("recipe.rating.stars", table: "Generated", value))
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bewertung")
        .accessibilityValue(RomanescoLocalization.format("recipe.rating.stars", table: "Generated", rating))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSelect(min(5, rating + 1))
            case .decrement: onSelect(max(0, rating - 1))
            @unknown default: break
            }
        }
    }
}
#endif

#if os(macOS)
/// Gives a text field keyboard focus as soon as it appears.
struct MacFocusOnAppear: ViewModifier {
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.focused($focused).onAppear { focused = true }
    }
}
#endif
