import SwiftUI

/// Ledger: clean and precise. White cards with hairlines on a light grey ground, one blue accent,
/// amber for warnings, the system font. The colors are in the asset catalog, with dark variants.
enum Theme {
    static let accent = Color("AccentColor")
    static let accentSoft = Color("AccentSoft")
    /// Amber: due soon, pets allowed and other things worth a glance.
    static let coral = Color("Coral")
    static let coralSoft = Color("CoralSoft")
    static let background = Color("Background")
    static let card = Color("Card")
    static let radius: CGFloat = 12
}

extension View {
    /// A white card with a hairline border.
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(.primary.opacity(0.1), lineWidth: 0.5))
    }
}

/// A small label with a soft background: move-in date, pets, an amenity.
struct PillTag: View {
    let text: String
    var coral = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(coral ? Theme.coral : Theme.accent)
            .background(coral ? Theme.coralSoft : Theme.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Full-width buttons: filled for the main action, outlined beside it.
struct PillButtonStyle: ButtonStyle {
    var filled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(filled ? Color.white : Color.primary)
            .background(filled ? Theme.accent : Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .stroke(filled ? .clear : Color.primary.opacity(0.15), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// One fact in a list: the name on the left, the value on the right, a hairline between rows.
struct FactRow: View {
    let name: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 16)
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(.vertical, 10)
    }
}
