import ActivityKit
import CairnCore
import UIKit

/// Keeps the Lock Screen card in step with the hike being recorded.
@MainActor
final class LiveCard {
    private var card: Activity<HikeCard>?
    private var sent: HikeGlance?
    private var sentAt = Date.distantPast

    /// Clears cards left behind if the app closed in the middle of a hike.
    init() { for a in Activity<HikeCard>.activities { Task { await a.end(nil, dismissalPolicy: .immediate) } } }

    /// False when an update would be too soon, so nothing needs working out.
    func isReady(at now: Date) -> Bool { now.timeIntervalSince(sentAt) >= 1 }

    func show(_ g: HikeGlance, at now: Date) {
        // iOS ends a card after eight hours. Start another when the app is next open. One the walker swiped away stays away.
        if card == nil || card?.activityState == .ended {
            guard ActivityAuthorizationInfo().areActivitiesEnabled, UIApplication.shared.applicationState != .background else { return }
            card = try? Activity.request(attributes: HikeCard(), content: content(g, now), pushType: nil)
        } else if let c = card {
            guard differs(g) || now.timeIntervalSince(sentAt) >= 15 else { return }
            let new = content(g, now)
            Task { await c.update(new) }
        }
        sent = g
        sentAt = now
    }

    func end() {
        if let c = card { Task { await c.end(nil, dismissalPolicy: .immediate) } }
        card = nil
        sent = nil
        sentAt = .distantPast
    }

    /// While recording, the card marks itself out of date if updates stop. A paused hike does not change.
    private func content(_ g: HikeGlance, _ now: Date) -> ActivityContent<HikeGlance> {
        ActivityContent(state: g, staleDate: g.runningSince == nil ? nil : now.addingTimeInterval(45))
    }

    /// Small wobbles of the compass are not worth an update.
    private func differs(_ g: HikeGlance) -> Bool {
        guard var old = sent else { return true }
        if let a = old.summit?.turn, let b = g.summit?.turn, abs(Angle360.turn(from: a, to: b)) < 6 { old.summit?.turn = b }
        return old != g
    }
}