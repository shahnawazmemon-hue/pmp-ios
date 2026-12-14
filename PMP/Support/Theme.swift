import SwiftUI

/// Nestly: ocean teal for actions, coral for highlights, soft cards on a pale mint ground, rounded type.
/// The colors are in the asset catalog, with dark variants.
enum Theme {
    static let accent = Color("AccentColor")
    static let accentSoft = Color("AccentSoft")
    static let coral = Color("Coral")
    static let coralSoft = Color("CoralSoft")
    static let background = Color("Background")
    static let card = Color("Card")
    static let radius: CGFloat = 20
}

extension View {
    /// A rounded white card with a hairline and a soft shadow.
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(.primary.opacity(0.06)))
            .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
    }
}

/// A small filled pill: amenities, pets, dates.
struct Tag: View {
    let text: String
    var coral = false

    var body: some View {
        Text(text)
            .font(.caption.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(coral ? Theme.coral : Theme.accent)
            .background(coral ? Theme.coralSoft : Theme.accentSoft, in: Capsule())
    }
}

/// Big pill buttons, filled or outlined.
struct PillButtonStyle: ButtonStyle {
    var filled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(filled ? Color.white : Color.primary)
            .background(filled ? Theme.accent : Theme.card, in: Capsule())
            .overlay(Capsule().stroke(filled ? .clear : Color.primary.opacity(0.15), lineWidth: 1.5))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
