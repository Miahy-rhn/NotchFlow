import SwiftUI

// Les cinq widgets de NookFlow. Chacun relie un modèle de données à sa vue.

@MainActor
final class FilesWidget: NookWidget {
    let id = WidgetID.files
    private let store: FileShelfStore
    init(store: FileShelfStore) { self.store = store }

    // Les fichiers ont pu être déplacés ou supprimés depuis la dernière ouverture.
    func panelWillExpand() { store.refresh() }

    func makeView(state: NotchState) -> AnyView {
        AnyView(FilesWidgetView(store: store, isDropTargeted: state.isDropTargeted))
    }
}

@MainActor
final class NotesWidget: NookWidget {
    let id = WidgetID.notes
    let wantsKeyboard = true
    private let store: NotesStore
    init(store: NotesStore) { self.store = store }

    func makeView(state: NotchState) -> AnyView {
        AnyView(NotesWidgetView(store: store, state: state))
    }
}

@MainActor
final class TimerWidget: NookWidget {
    let id = WidgetID.timer
    private let timer: TimerModel
    init(timer: TimerModel) { self.timer = timer }

    func makeView(state: NotchState) -> AnyView {
        AnyView(TimerWidgetView(timer: timer))
    }

    /// Le minuteur s'affiche tant qu'il n'est pas à l'arrêt ; terminé, il devient prioritaire.
    func compactActivity() -> CompactActivity? {
        let timer = self.timer
        let text: String
        switch timer.phase {
        case .idle: return nil
        case .running: text = "Minuteur en cours"
        case .paused(let remaining): text = "Minuteur en pause, \(TimerModel.format(remaining)) restant"
        case .finished: text = "Minuteur terminé"
        }
        return CompactActivity(
            widget: .timer,
            priority: timer.phase == .finished ? .alert : .timer,
            accessibilityText: text,
            leading: AnyView(TimerCompactIcon(timer: timer)),
            trailing: AnyView(TimerCompactTime(timer: timer))
        )
    }
}

@MainActor
final class CalendarWidget: NookWidget {
    let id = WidgetID.calendar
    private let model: CalendarModel
    init(model: CalendarModel) { self.model = model }

    // Un widget désactivé n'accède plus à ses données (le modèle ignore refresh() s'il est inactif).
    func panelWillExpand() { model.refresh() }

    func enabledChanged(_ enabled: Bool) {
        let wasActive = model.isActive
        model.isActive = enabled
        if enabled && !wasActive { model.refresh() }
    }

    func makeView(state: NotchState) -> AnyView {
        AnyView(CalendarWidgetView(model: model))
    }

    /// Prochain événement qui commence dans moins de 15 minutes.
    func compactActivity() -> CompactActivity? {
        guard let event = model.imminentEvent() else { return nil }
        return CompactActivity(
            widget: .calendar,
            priority: .calendar,
            accessibilityText: "\(event.title) bientôt",
            leading: AnyView(
                Image(systemName: "calendar")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(nsColor: event.color))
            ),
            trailing: AnyView(CalendarCompactTime(start: event.start))
        )
    }

    func nextCompactEvaluation() -> Date? { model.nextImminenceBoundary() }
}

@MainActor
final class MusicWidget: NookWidget {
    let id = WidgetID.music
    private let model: NowPlayingModel
    init(model: NowPlayingModel) { self.model = model }

    func makeView(state: NotchState) -> AnyView {
        AnyView(MusicWidgetView(model: model))
    }

    /// Musique en lecture : pochette miniature à gauche, icône d'onde à droite (statique : aucune
    /// animation en continu pour ne rien consommer au repos).
    func compactActivity() -> CompactActivity? {
        guard model.playerState == .playing, let track = model.track else { return nil }
        let model = self.model
        return CompactActivity(
            widget: .music,
            priority: .music,
            accessibilityText: "Lecture : \(track.title)",
            leading: AnyView(MusicCompactIcon(model: model)),
            trailing: AnyView(
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            )
        )
    }

    /// Pochette floutée quand Spotify en fournit une.
    func backdrop(notchHeight: CGFloat) -> AnyView? {
        guard model.playerState != .stopped, let artwork = model.artwork else { return nil }
        return AnyView(MusicBackdrop(image: artwork, notchHeight: notchHeight))
    }
}
