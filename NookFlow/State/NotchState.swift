import Foundation
import Observation

/// Les widgets disponibles dans le panneau étendu.
enum WidgetID: String, CaseIterable, Identifiable {
    case files
    case notes
    case timer
    case calendar
    case music

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files: "Fichiers"
        case .notes: "Notes"
        case .timer: "Minuteur"
        case .calendar: "Calendrier"
        case .music: "Musique"
        }
    }

    var symbol: String {
        switch self {
        case .files: "tray.full"
        case .notes: "note.text"
        case .timer: "timer"
        case .calendar: "calendar"
        case .music: "music.note"
        }
    }
}

@MainActor
@Observable
final class NotchState {
    enum Mode {
        case compact
        case expanded
    }

    @ObservationIgnored let preferences: AppPreferences

    init(preferences: AppPreferences) {
        self.preferences = preferences
    }

    /// État logique : sert au contrôleur à dimensionner la fenêtre AppKit.
    var mode: Mode = .compact {
        didSet {
            guard oldValue != mode else { return }
            onModeChange?(mode)
            // En se réduisant, le panneau rend toujours le clavier à l'app active.
            if mode == .compact { setKeyboardAccess?(false) }
        }
    }

    /// État visuel : ce que SwiftUI dessine. Il est piloté par le contrôleur de fenêtre,
    /// qui l'anime une fois la fenêtre redimensionnée (voir NotchPanelController).
    var isContentExpanded = false

    /// Vrai quand un glisser-déposer survole le panneau.
    var isDropTargeted = false

    var selectedWidget: WidgetID = .files

    /// Widgets qui ont besoin du clavier (renseigné depuis le registre par AppContext).
    @ObservationIgnored var keyboardWidgets: Set<WidgetID> = []

    /// Information affichée sur l'encoche quand le panneau est réduit (voir `CompactActivity`).
    private(set) var compactActivity: CompactActivity? {
        didSet {
            if (oldValue == nil) != (compactActivity == nil) { onCompactActivityChange?(compactActivity != nil) }
        }
    }

    var hasCompactActivity: Bool { compactActivity != nil }

    /// Incrémenté à chaque demande de clavier : les vues s'en servent pour reprendre le focus.
    private(set) var keyboardGrantCount = 0

    var geometry: NotchGeometry = .fallback

    /// Appelé par le contrôleur de fenêtre pour redimensionner le panneau AppKit.
    @ObservationIgnored var onModeChange: ((Mode) -> Void)?
    /// Appelé quand une activité compacte apparaît ou disparaît (la fenêtre doit alors changer de largeur).
    @ObservationIgnored var onCompactActivityChange: ((Bool) -> Void)?
    /// Renseigné par le contrôleur : donne ou retire l'accès clavier au panneau.
    @ObservationIgnored var setKeyboardAccess: ((Bool) -> Void)?
    /// Renseigné par le contrôleur : indique si le pointeur est encore dans la fenêtre
    /// ou si le panneau est en cours de saisie.
    @ObservationIgnored var isPointerInsidePanel: (() -> Bool)?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    @ObservationIgnored private var activityProvider: (() -> (activity: CompactActivity?, wake: Date?))?
    @ObservationIgnored private var trackingGeneration = 0
    @ObservationIgnored private var wakeTask: Task<Void, Never>?

    func expand() { mode = .expanded }
    func collapse() { mode = .compact }
    func toggle() { mode = (mode == .compact) ? .expanded : .compact }

    // MARK: - Activité compacte

    /// Démarre le suivi : `provider` calcule l'activité à afficher et le prochain instant où l'heure
    /// pourrait la changer. Il est évalué sous observation, donc dès qu'un modèle lu change
    /// (minuteur, lecture, calendrier, préférences), l'activité est recalculée automatiquement.
    func startTrackingCompactActivity(_ provider: @escaping () -> (activity: CompactActivity?, wake: Date?)) {
        activityProvider = provider
        trackCompactActivity()
    }

    private func trackCompactActivity() {
        guard let provider = activityProvider else { return }
        // Chaque évaluation invalide les observations précédentes : une seule chaîne reste active.
        trackingGeneration &+= 1
        let generation = trackingGeneration

        var result: (activity: CompactActivity?, wake: Date?) = (nil, nil)
        withObservationTracking {
            result = provider()
        } onChange: { [weak self] in
            // onChange est appelé AVANT la modification : on attend qu'elle soit faite.
            Task { @MainActor [weak self] in
                guard let self, self.trackingGeneration == generation else { return }
                self.trackCompactActivity()
            }
        }
        compactActivity = result.activity
        scheduleWake(at: result.wake)
    }

    private func scheduleWake(at date: Date?) {
        wakeTask?.cancel()
        wakeTask = nil
        guard let date else { return }
        let interval = max(0.5, date.timeIntervalSinceNow)
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let self else { return }
            self.trackCompactActivity()
        }
    }

    // MARK: - Widgets et clavier

    /// Ramène la sélection sur un widget activé (un widget a pu être désactivé entre-temps).
    func resolveSelection() {
        let resolved = preferences.resolved(selectedWidget)
        if resolved != selectedWidget { selectedWidget = resolved }
    }

    /// Après la fermeture du panneau : retour au premier widget si l'utilisateur l'a demandé.
    func resetSelectionAfterClose() {
        guard preferences.openOnFirstWidget, let first = preferences.visibleWidgets.first else { return }
        selectedWidget = first
    }

    func select(_ widget: WidgetID) {
        selectedWidget = widget
        if keyboardWidgets.contains(widget) {
            requestKeyboard()
        } else {
            setKeyboardAccess?(false)
        }
    }

    /// Le clavier n'est jamais demandé automatiquement (sinon le simple passage de la souris
    /// volerait le focus) : uniquement après un clic explicite dans un widget qui le demande (Notes).
    func requestKeyboard() {
        guard keyboardWidgets.contains(selectedWidget) else { return }
        keyboardGrantCount &+= 1
        setKeyboardAccess?(true)
    }

    // MARK: - Survol

    /// Ouverture et fermeture au survol, avec les délais des préférences.
    /// - `forceOpen` : pendant un glisser-déposer, le panneau s'ouvre même en mode « clic uniquement ».
    func hoverChanged(_ isInside: Bool, forceOpen: Bool = false) {
        hoverTask?.cancel()

        if isInside, mode == .compact, preferences.openTrigger == .clickOnly, !forceOpen { return }
        if !isInside, !preferences.autoClose { return }

        let delay = isInside ? preferences.hoverOpenDelay : preferences.closeDelay
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }

            if isInside {
                self.mode = .expanded
                return
            }

            // Le pointeur peut encore être dans la fenêtre alors que SwiftUI le croit dehors
            // (coins arrondis, fin d'un glisser-déposer), ou l'utilisateur est en train de saisir
            // une note. On attend que ce soit vraiment fini.
            while self.isPointerInsidePanel?() == true {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
            }
            self.mode = .compact
        }
    }
}
