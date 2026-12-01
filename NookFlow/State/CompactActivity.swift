import SwiftUI

/// Ce que l'encoche affiche quand le panneau est réduit : une icône à gauche, une info courte à droite.
/// Chaque widget peut en proposer une ; seule celle de plus haute priorité est affichée.
struct CompactActivity {
    /// Plus la valeur est grande, plus l'information est prioritaire.
    enum Priority: Int, Comparable {
        case calendar = 1   // prochain événement dans moins de 15 minutes
        case music = 2      // musique en lecture
        case timer = 3      // minuteur en cours ou en pause
        case alert = 4      // minuteur terminé

        static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Widget ouvert quand on clique sur l'encoche.
    let widget: WidgetID
    let priority: Priority
    let accessibilityText: String
    let leading: AnyView
    let trailing: AnyView
}
