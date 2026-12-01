import Observation
import SwiftUI
import XCTest
@testable import NookFlow

@MainActor
@Observable
private final class Flag {
    var on = false
}

@MainActor
private final class ActivityWidget: NookWidget {
    let id: WidgetID
    var activity: CompactActivity?
    var wake: Date?

    init(_ id: WidgetID, activity: CompactActivity? = nil, wake: Date? = nil) {
        self.id = id
        self.activity = activity
        self.wake = wake
    }

    func makeView(state: NotchState) -> AnyView { AnyView(EmptyView()) }
    func compactActivity() -> CompactActivity? { activity }
    func nextCompactEvaluation() -> Date? { wake }
}

private func sample(_ widget: WidgetID, _ priority: CompactActivity.Priority) -> CompactActivity {
    CompactActivity(
        widget: widget, priority: priority, accessibilityText: "test",
        leading: AnyView(EmptyView()), trailing: AnyView(EmptyView())
    )
}

@MainActor
final class CompactActivityTests: XCTestCase {
    // MARK: - Priorités

    func testPriorityOrderMatchesTheProductRules() {
        XCTAssertLessThan(CompactActivity.Priority.calendar, .music)
        XCTAssertLessThan(CompactActivity.Priority.music, .timer)
        XCTAssertLessThan(CompactActivity.Priority.timer, .alert)
    }

    func testRegistryPicksTheHighestPriority() {
        let registry = WidgetRegistry([
            ActivityWidget(.calendar, activity: sample(.calendar, .calendar)),
            ActivityWidget(.music, activity: sample(.music, .music)),
            ActivityWidget(.timer, activity: sample(.timer, .timer))
        ])
        XCTAssertEqual(registry.topCompactActivity(isEnabled: { _ in true })?.widget, .timer)
    }

    func testFinishedTimerBeatsRunningMusic() {
        let registry = WidgetRegistry([
            ActivityWidget(.music, activity: sample(.music, .music)),
            ActivityWidget(.timer, activity: sample(.timer, .alert))
        ])
        XCTAssertEqual(registry.topCompactActivity(isEnabled: { _ in true })?.priority, .alert)
    }

    func testDisabledWidgetNeverShowsOnTheNotch() {
        let registry = WidgetRegistry([
            ActivityWidget(.music, activity: sample(.music, .music)),
            ActivityWidget(.timer, activity: sample(.timer, .timer))
        ])
        XCTAssertEqual(registry.topCompactActivity(isEnabled: { $0 != .timer })?.widget, .music)
        XCTAssertNil(registry.topCompactActivity(isEnabled: { _ in false }))
    }

    func testNextEvaluationIsTheEarliestOfEnabledWidgets() {
        let soon = Date(timeIntervalSince1970: 1_000)
        let later = Date(timeIntervalSince1970: 2_000)
        let registry = WidgetRegistry([
            ActivityWidget(.calendar, wake: later),
            ActivityWidget(.music, wake: soon),
            ActivityWidget(.timer)
        ])
        XCTAssertEqual(registry.nextCompactEvaluation(isEnabled: { _ in true }), soon)
        XCTAssertEqual(registry.nextCompactEvaluation(isEnabled: { $0 != .music }), later)
    }

    // MARK: - Suivi par l'état de l'encoche

    private func makeState() -> NotchState {
        NotchState(preferences: AppPreferences(defaults: makeIsolatedDefaults(self)))
    }

    func testStateReactsWhenAnObservedModelChanges() async throws {
        let state = makeState()
        let flag = Flag()
        var changes: [Bool] = []
        state.onCompactActivityChange = { changes.append($0) }

        state.startTrackingCompactActivity { (flag.on ? sample(.timer, .timer) : nil, nil) }
        XCTAssertFalse(state.hasCompactActivity)

        flag.on = true
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(state.hasCompactActivity)
        XCTAssertEqual(state.compactActivity?.widget, .timer)

        flag.on = false
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(state.hasCompactActivity)
        XCTAssertEqual(changes, [true, false]) // une notification par apparition / disparition
    }

    func testStateReevaluatesAtTheRequestedWakeDate() async throws {
        let state = makeState()
        var calls = 0
        state.startTrackingCompactActivity {
            calls += 1
            // La première évaluation demande à être refaite dans 0,6 s (minimum interne : 0,5 s).
            return (nil, calls == 1 ? Date().addingTimeInterval(0.6) : nil)
        }
        XCTAssertEqual(calls, 1)

        try await Task.sleep(for: .milliseconds(1_100))
        XCTAssertEqual(calls, 2)
    }

    // MARK: - Événement imminent du calendrier

    private func event(_ id: String, start: Date, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(
            id: id, title: id, start: start, end: start.addingTimeInterval(3_600), isAllDay: allDay,
            calendarTitle: "Test", color: .systemBlue, location: nil
        )
    }

    private func makeModel(_ events: [CalendarEvent], clock: TestClock) -> CalendarModel {
        let service = FakeCalendarService(access: .authorized)
        service.stored = events
        return CalendarModel(service: service, now: { clock.date })
    }

    func testImminentEventAppearsOnlyInsideTheFifteenMinuteWindow() {
        let clock = TestClock()
        let model = makeModel([
            event("proche", start: clock.date.addingTimeInterval(10 * 60)),
            event("loin", start: clock.date.addingTimeInterval(30 * 60))
        ], clock: clock)

        XCTAssertEqual(model.imminentEvent()?.id, "proche")

        clock.advance(11 * 60) // « proche » a commencé, « loin » est dans 19 min
        XCTAssertNil(model.imminentEvent())

        clock.advance(5 * 60) // « loin » est dans 14 min
        XCTAssertEqual(model.imminentEvent()?.id, "loin")
    }

    func testAllDayEventsNeverShowOnTheNotch() {
        let clock = TestClock()
        let model = makeModel([event("journée", start: clock.date.addingTimeInterval(5 * 60), allDay: true)], clock: clock)

        XCTAssertNil(model.imminentEvent())
        XCTAssertNil(model.nextImminenceBoundary())
    }

    func testNextBoundaryIsWindowOpeningOrEventStart() {
        let clock = TestClock()
        let model = makeModel([
            event("proche", start: clock.date.addingTimeInterval(10 * 60)),
            event("loin", start: clock.date.addingTimeInterval(30 * 60))
        ], clock: clock)

        // « proche » est déjà dans la fenêtre : la prochaine échéance est son début (+10 min).
        XCTAssertEqual(model.nextImminenceBoundary(), clock.date.addingTimeInterval(10 * 60))

        clock.advance(11 * 60) // reste « loin » : sa fenêtre s'ouvre à +15 min
        XCTAssertEqual(model.nextImminenceBoundary(), TestClock().date.addingTimeInterval(15 * 60))
    }

    func testInactiveCalendarShowsNothing() {
        let clock = TestClock()
        let model = makeModel([event("proche", start: clock.date.addingTimeInterval(10 * 60))], clock: clock)
        model.isActive = false

        XCTAssertNil(model.imminentEvent())
        XCTAssertNil(model.nextImminenceBoundary())
    }
}
