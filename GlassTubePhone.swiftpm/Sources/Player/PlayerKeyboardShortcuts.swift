import SwiftUI

/// One key of a keyboard (iPad with a keyboard, or an iPhone with one) and what it does.
struct PlayerKeyCommand: Identifiable {
    let title: LocalizedStringKey
    let key: KeyEquivalent
    let action: () -> Void
    var id: Character { key.character }
}

extension View {
    /// Keys that work anywhere in the player, without a modifier. Kept as buttons the user can't
    /// see: SwiftUI turns their shortcuts into key commands, which the iPad also lists when ⌘ is
    /// held.
    func playerKeyCommands(_ commands: [PlayerKeyCommand]) -> some View {
        background {
            ZStack {
                ForEach(commands) { command in
                    Button(command.title, action: command.action)
                        .keyboardShortcut(command.key, modifiers: [])
                }
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
        }
    }
}
