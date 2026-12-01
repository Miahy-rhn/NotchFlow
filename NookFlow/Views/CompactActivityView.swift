import SwiftUI
import AppKit

/// Dispose l'activité compacte autour de l'encoche : icône à gauche, info à droite.
/// Sur un écran sans encoche, les deux sont côte à côte dans la pilule.
struct CompactActivityView: View {
    let activity: CompactActivity
    let geometry: NotchGeometry

    var body: some View {
        Group {
            if geometry.hasNotch {
                // Largeur visible de chaque côté de l'encoche.
                let side = (geometry.compactSize(withBadge: true).width - geometry.notchWidth) / 2
                HStack(spacing: 0) {
                    activity.leading.frame(width: side)
                    Spacer(minLength: geometry.notchWidth)
                    activity.trailing.frame(width: side)
                }
            } else {
                HStack(spacing: 6) {
                    activity.leading
                    activity.trailing
                }
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.accessibilityText)
    }
}

// MARK: - Éléments compacts de chaque widget

private func compactLabel(_ text: String, color: Color) -> some View {
    Text(text)
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
}

/// Icône du minuteur : suit elle-même l'état du minuteur.
struct TimerCompactIcon: View {
    let timer: TimerModel

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
    }

    private var symbol: String {
        switch timer.phase {
        case .paused: "pause.fill"
        case .finished: "bell.fill"
        default: "timer"
        }
    }

    private var color: Color {
        switch timer.phase {
        case .paused: .white.opacity(0.6)
        case .finished: .orange
        default: .white
        }
    }
}

/// Temps du minuteur. Ne se rafraîchit (2 fois par seconde) que pendant que le minuteur compte.
struct TimerCompactTime: View {
    let timer: TimerModel

    var body: some View {
        switch timer.phase {
        case .running:
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                compactLabel(TimerModel.format(timer.remaining(at: context.date)), color: .white)
            }
        case .paused(let remaining):
            compactLabel(TimerModel.format(remaining), color: .white.opacity(0.6))
        case .finished:
            compactLabel("Fin", color: .orange)
        case .idle:
            EmptyView()
        }
    }
}

/// Pochette miniature (ou note de musique à défaut).
struct MusicCompactIcon: View {
    let model: NowPlayingModel

    var body: some View {
        Group {
            if let image = model.artwork {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: 20, height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

/// Temps restant avant l'événement, remis à jour chaque minute.
struct CalendarCompactTime: View {
    let start: Date

    var body: some View {
        TimelineView(.everyMinute) { context in
            let minutes = max(1, Int((start.timeIntervalSince(context.date) / 60).rounded(.up)))
            compactLabel("\(minutes) min", color: .white)
        }
    }
}
