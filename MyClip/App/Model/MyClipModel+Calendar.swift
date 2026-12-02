import Foundation
import MyClipCore

extension MyClipModel {
    /// Calendar reads are page-scoped and throttled. Only explicit calendar writes (the digest's calendar_add
    /// or a person's manual event) reach this table; Memory time annotations stay in the search index.
    func refreshCalendar(force: Bool = false) async {
        do {
            let versions = try await store.refreshVersions()
            let due = force || !calendarLoaded || calendarLoadError != nil
            guard due || lastCalendarVersion != versions.calendar else { return }
            let next = try await store.calendarEvents()
            if calendarEvents != next { calendarEvents = next }
            if calendarLoadError != nil { calendarLoadError = nil }
            calendarLoaded = true
            lastCalendarVersion = try await store.refreshVersions().calendar
        } catch {
            if calendarLoadError != error.localizedDescription { calendarLoadError = error.localizedDescription }
        }
    }

    func saveCalendarEvent(id: UUID?, draft: CalendarEventDraft) async throws -> UUID {
        let saved: UUID
        if let id {
            try await store.updateCalendarEvent(id, draft)
            saved = id
        } else {
            saved = try await store.createCalendarEvent(draft)
        }
        await refreshCalendar(force: true)
        return saved
    }

    func dismissCalendarEvent(_ id: UUID) {
        Task {
            do {
                try await store.dismissCalendarEvent(id)
                await refreshCalendar(force: true)
            } catch { notice = error.localizedDescription }
        }
    }
}
