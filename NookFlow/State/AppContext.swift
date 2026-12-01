import Foundation

/// Regroupe les objets partagés de l'app. Créé une seule fois par l'AppDelegate,
/// puis passé explicitement aux vues (pas de singleton global).
@MainActor
final class AppContext {
    let preferences: AppPreferences
    let state: NotchState
    let shelf: FileShelfStore
    let notes: NotesStore
    let calendar: CalendarModel
    let music: NowPlayingModel
    let timer: TimerModel
    let widgets: WidgetRegistry
    let launchAtLogin = LaunchAtLogin()

    /// Renseigné par l'AppDelegate : ouvre la fenêtre de préférences.
    var openSettings: (() -> Void)?

    init() {
        let preferences = AppPreferences()
        self.preferences = preferences

        let notchState = NotchState(preferences: preferences)
        self.state = notchState

        let shelf = FileShelfStore()
        self.shelf = shelf
        let notes = NotesStore()
        self.notes = notes
        let music = NowPlayingModel(service: SpotifyBridge())
        self.music = music

        // Un calendrier désactivé dans les préférences n'est jamais lu.
        let calendar = CalendarModel(
            service: EventKitCalendarService(),
            isActive: preferences.isEnabled(.calendar)
        )
        self.calendar = calendar

        // Le minuteur garde une référence forte au service de notifications.
        let timer = TimerModel(notifier: NotificationService())
        self.timer = timer

        // Registre des widgets : c'est lui qui relie chaque modèle à sa vue.
        let registry = WidgetRegistry([
            FilesWidget(store: shelf),
            NotesWidget(store: notes),
            TimerWidget(timer: timer),
            CalendarWidget(model: calendar),
            MusicWidget(model: music)
        ])
        assert(registry.missingWidgets.isEmpty, "Un cas de WidgetID n'a pas de widget : \(registry.missingWidgets)")
        self.widgets = registry
        notchState.keyboardWidgets = registry.keyboardWidgets

        // L'encoche affiche l'information la plus prioritaire parmi les widgets activés
        // (minuteur terminé > minuteur > musique > prochain événement), recalculée dès qu'un
        // des modèles concernés change.
        notchState.startTrackingCompactActivity { [weak registry, weak preferences] in
            guard let registry, let preferences else { return (nil, nil) }
            let isEnabled: (WidgetID) -> Bool = { preferences.isEnabled($0) }
            return (registry.topCompactActivity(isEnabled: isEnabled), registry.nextCompactEvaluation(isEnabled: isEnabled))
        }

        preferences.onChange = { [weak notchState, weak registry, weak preferences] in
            notchState?.resolveSelection()
            guard let registry, let preferences else { return }
            registry.syncEnabled(isEnabled: { preferences.isEnabled($0) })
        }
    }
}
