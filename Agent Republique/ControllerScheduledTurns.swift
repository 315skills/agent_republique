import AppKit
import RepublicCore

extension RepublicController {
    @objc func checkAlarms() {
        guard !busy, editor == nil, !awaitingAlarm, !societies.isEmpty else { return }
        let now = Date()
        for _ in societies.indices {
            let index = scheduledCursor % societies.count
            scheduledCursor = index + 1
            let society = societies[index]
            guard (alarmRetries[society.id] ?? .distantPast) <= now else { continue }
            let due = society.agents.contains { $0.alarms.contains { $0 <= now } }
            guard due else { continue }
            awaitingAlarm = true
            Task {
                defer { awaitingAlarm = false }
                do {
                    if let updated = try await library.wakeDue(in: society.id),
                       societies.contains(where: { $0.id == society.id }) {
                        replaceSociety(updated)
                        if !busy, editor == nil, page == .workspace, current == updated.id {
                            rememberDraft()
                            render()
                        }
                    }
                } catch {
                    alarmRetries[society.id] = Date().addingTimeInterval(300)
                }
            }
            return
        }
    }
}
