import AVFoundation
import Combine
import SwiftUI
import UserNotifications

enum NotificationService {

    // MARK: - Preference helpers

    /// Returns true if a notification is enabled (defaults to true when never explicitly set).
    static func isEnabled(_ key: String) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return true }
        return UserDefaults.standard.bool(forKey: key)
    }

    private static var globalDisabled: Bool {
        UserDefaults.standard.bool(forKey: "notif_all_disabled")
    }

    /// Schedules (or reschedules) all recurring app notifications.
    /// Safe to call multiple times — removes previous copies first.
    /// Uses BehaviorTracker to adapt times to the user's learned patterns.
    static func scheduleAll() {
        guard !globalDisabled else { return }
        let tracker = BehaviorTracker.shared
        if isEnabled("notif_on_seance_friday")  { scheduleFridayReminder(tracker: tracker) }
        if isEnabled("notif_on_selfcare")       { scheduleSelfCareReminder(tracker: tracker) }
        if isEnabled("notif_on_pss")            { schedulePSSWeeklyReminder(tracker: tracker) }
        if isEnabled("notif_on_nutrition")      { scheduleNutritionReminder(tracker: tracker) }
        if isEnabled("notif_on_recap")          { scheduleWeeklyRecapNotification(tracker: tracker) }
        let morningHour  = UserDefaults.standard.integer(forKey: "ritual_morning_hour")
        let eveningHour  = UserDefaults.standard.integer(forKey: "ritual_evening_hour")
        let eveningMin   = UserDefaults.standard.integer(forKey: "ritual_evening_minute")
        if isEnabled("notif_on_ritual_morning") {
            scheduleRitualMorningReminder(hour: morningHour > 0 ? morningHour : 7)
        }
        if isEnabled("notif_on_ritual_evening") {
            scheduleRitualEveningReminder(hour: eveningHour > 0 ? eveningHour : 20,
                                          minute: eveningMin > 0 ? eveningMin : 30)
        }
        let hrvHour   = UserDefaults.standard.integer(forKey: "hrv_morning_hour")
        let hrvMinute = UserDefaults.standard.integer(forKey: "hrv_morning_minute")
        if isEnabled("notif_on_hrv_morning") {
            scheduleHRVMorningReminder(hour: hrvHour > 0 ? hrvHour : 7, minute: hrvMinute)
        } else {
            UNUserNotificationCenter.current()
                .removePendingNotificationRequests(withIdentifiers: ["hrv.morning.reminder"])
        }
    }

    /// Call after data loads, passing the sorted session dates and the
    /// authoritative streak payload (backend décide week_at_risk).
    static func scheduleContextual(sessionDates: [String], streak: StreakResponse?) {
        guard !globalDisabled else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            if isEnabled("notif_on_inactivity") { scheduleInactivityReminder(sessionDates: sessionDates) }
            if let s = streak {
                if isEnabled("notif_on_streak_milestone") { scheduleWeeklyStreakMilestone(streak: s.weeklyStreakCurrent) }
                if s.weekAtRisk { scheduleWeekAtRiskReminder(streak: s) }
            }
        }
    }

    // MARK: - Friday Training Reminder (adaptive — defaults to 09:00)

    private static func scheduleFridayReminder(tracker: BehaviorTracker) {
        let center = UNUserNotificationCenter.current()
        let id = "weekly.friday.fullbody"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        let content = UNMutableNotificationContent()
        content.title = "Entraînement aujourd'hui 💪"
        content.body  = "Ton rappel du vendredi est prêt. À toi de jouer."
        content.sound = .default

        // Adapt to learned session-end time, clamped to a reasonable training window (6–14h)
        let rawHour = tracker.preferredHour(for: .sessionEnd) ?? 9
        let hour = min(max(rawHour, 6), 14)

        var dc = DateComponents()
        dc.weekday = 6
        dc.hour    = hour
        dc.minute  = 0

        let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: - Self-Care Daily Reminder (adaptive — defaults to 21:00)

    private static func scheduleSelfCareReminder(tracker: BehaviorTracker) {
        let center = UNUserNotificationCenter.current()
        let id = "selfcare.daily.reminder"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        let content = UNMutableNotificationContent()
        content.title = "Habitudes du soir 🌙"
        content.body  = "Tes habitudes de self-care t'attendent — coche tes actions du jour."
        content.sound = .default

        // Use learned self-care time if available, else fall back to app-open evening hour
        let rawHour = tracker.preferredHour(for: .selfCareCheck)
                   ?? tracker.preferredHour(for: .appOpen)
                   ?? 21
        // Clamp to evening window (19–23)
        let hour = min(max(rawHour, 19), 23)

        var dc = DateComponents()
        dc.hour   = hour
        dc.minute = 0

        let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: - PSS Weekly Reminder (adaptive Monday — defaults to 10:00)

    private static func schedulePSSWeeklyReminder(tracker: BehaviorTracker) {
        let center = UNUserNotificationCenter.current()
        let id = "pss.weekly.test"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        let content = UNMutableNotificationContent()
        content.title = "Test PSS hebdo 🧠"
        content.body  = "Comment ton stress évolue cette semaine ? 2 minutes pour le mesurer."
        content.sound = .default

        // Use morning app-open hour (when user checks their score), clamped to 7–12
        let rawHour = tracker.preferredHour(for: .appOpen) ?? 10
        let hour = min(max(rawHour, 7), 12)

        var dc = DateComponents()
        dc.weekday = 2   // Monday
        dc.hour    = hour
        dc.minute  = 0

        let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: - Nutrition Daily Reminder (adaptive — new, defaults to 12:30)

    private static func scheduleNutritionReminder(tracker: BehaviorTracker) {
        let center = UNUserNotificationCenter.current()
        let id = "nutrition.daily.reminder"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        // Only schedule once we have enough nutrition-logging data
        guard let rawHour = tracker.preferredHour(for: .nutritionLog) else { return }
        let hour = min(max(rawHour, 7), 20)

        // Don't remind if a meal was already logged today
        let today = DateFormatter.isoDate.string(from: Date())
        guard UserDefaults.standard.string(forKey: "nutrition.last.log.date") != today else { return }

        let content = UNMutableNotificationContent()
        content.title = "Repas du jour 🥗"
        content.body  = "Tu n'as pas encore loggé tes repas — garde le cap sur tes objectifs."
        content.sound = .default

        var dc = DateComponents()
        dc.hour   = hour
        dc.minute = 0

        let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: - Post-action cancellation

    static func cancelNutritionReminder() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["nutrition.daily.reminder"])
    }

    static func cancelMorningRitualReminders() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["ritual.morning.reminder", "ritual.streak.risk"])
    }

    static func cancelEveningRitualReminder() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["ritual.evening.reminder"])
    }

    static func cancelSessionReminders() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["weekly.friday.fullbody", "inactivity.reminder"])
    }

    static func cancelPSSReminder() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["pss.weekly.test"])
    }

    /// Annule immédiatement les notifs culpabilisantes pendant un deload.
    /// Appeler dès l'activation du deload, sans attendre le prochain lancement.
    static func cancelDeloadNotifications() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["inactivity.reminder", "streak.danger.daily"])
    }

    // MARK: - Deload lifecycle (activation + end reminder)

    /// Confirmation immédiate suite à l'activation manuelle du deload.
    /// Sceau du "passage en récupération" — validation, pas reproche.
    static func notifyDeloadActivated(durationDays: Int) {
        guard !globalDisabled else { return }
        let center = UNUserNotificationCenter.current()
        let id = "deload.activated"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = "Deload activé"
            content.body  = "\(durationDays) jour\(durationDays > 1 ? "s" : "") de récupération. Tu reviens plus fort."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    /// Programme la notif de fin du deload (jour J à 08:00).
    /// Appeler à l'activation, après cancelDeloadEndReminder() pour éviter les doublons.
    static func scheduleDeloadEndReminder(durationDays: Int) {
        guard !globalDisabled else { return }
        let center = UNUserNotificationCenter.current()
        let id = "deload.ending"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        // Calendar.current VOLONTAIRE — notif "à 8h locale" suit le device, pas MTL.
        // Ne pas migrer vers Calendar.mtl (l'alarme doit sonner à 8h là où l'user est).
        guard let endDate = Calendar.current.date(byAdding: .day, value: durationDays, to: Date()) else { return }
        var dc = Calendar.current.dateComponents([.year, .month, .day], from: endDate)
        dc.hour = 8; dc.minute = 0
        guard let fireDate = Calendar.current.date(from: dc), fireDate > Date() else { return }

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = "Ton deload se termine 🌅"
            content.body  = "Tu as récupéré — prêt à reprendre ?"
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    /// Annule les notifs du cycle de vie deload (activation + fin).
    /// Séparée de cancelDeloadNotifications() qui garde sa sémantique anti-culpabilisation.
    static func cancelDeloadEndReminder() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["deload.ending", "deload.activated"])
    }

    static func cancelHRVReminder() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["hrv.morning.reminder"])
    }

    // MARK: - Inactivity Reminder (adaptive fire time — defaults to 19:00)

    private static func scheduleInactivityReminder(sessionDates: [String]) {
        let center = UNUserNotificationCenter.current()
        let id = "inactivity.reminder"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        guard let lastDateStr = sessionDates.sorted().last,
              let lastDate = DateFormatter.isoDate.date(from: lastDateStr) else { return }

        let daysSince = Int(round((Date().timeIntervalSince1970 - lastDate.timeIntervalSince1970) / 86400.0))
        guard daysSince >= 3 else { return }
        guard !UserDefaults.standard.bool(forKey: "deload_active") else { return }

        // Guard: schedule at most once per calendar day (prevents re-fire on repeated StatsView loads)
        let today = DateFormatter.isoDate.string(from: Date())
        let guardKey = "notif_inactivity_date"
        guard UserDefaults.standard.string(forKey: guardKey) != today else { return }
        UserDefaults.standard.set(today, forKey: guardKey)

        let content = UNMutableNotificationContent()
        content.title = "Retour en salle ? 💪"
        content.body  = "\(daysSince + 1) jours sans séance — ton corps est prêt."
        content.sound = .default

        // Fire at the user's usual session time (or 19h by default)
        let rawHour = BehaviorTracker.shared.preferredHour(for: .sessionEnd) ?? 19
        let hour = min(max(rawHour, 10), 21)
        let secondsUntil = nextOccurrence(hour: hour, minute: 0, fromNow: true)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(secondsUntil, 60), repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: - Weekly Streak Milestones (4, 8, 12, 24, 52 weeks)

    private static func scheduleWeeklyStreakMilestone(streak: Int) {
        let center = UNUserNotificationCenter.current()
        let id = "streak.milestone"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        let milestones = [4:  "🔥 1 mois consécutif !",
                          8:  "🔥🔥 8 semaines de suite !",
                          12: "🏆 3 mois — niveau pro !",
                          24: "⚡ 6 mois de feu !",
                          52: "💎 1 an complet — légende !"]
        guard let message = milestones[streak] else { return }

        let guardKey = "notif_weekly_milestone_last"
        guard UserDefaults.standard.integer(forKey: guardKey) != streak else { return }
        UserDefaults.standard.set(streak, forKey: guardKey)

        let content = UNMutableNotificationContent()
        content.title = message
        content.body  = "Continue comme ça — TrainingOS est fier de toi."
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: - Week at risk — relance uniquement quand backend l'autorise

    private static func scheduleWeekAtRiskReminder(streak: StreakResponse) {
        let center = UNUserNotificationCenter.current()
        let id = "week.at.risk"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        // Guard : au plus une fois par jour civil (backend garantit déjà qu'on
        // n'arrive ici que si week_at_risk == true).
        let today = DateFormatter.isoDate.string(from: Date())
        let guardKey = "notif_week_at_risk_date"
        guard UserDefaults.standard.string(forKey: guardKey) != today else { return }
        UserDefaults.standard.set(today, forKey: guardKey)

        let needed = max(0, streak.weeklyTarget - streak.currentWeek.daysActive)
        guard needed > 0 else { return }
        let streakPart = streak.weeklyStreakCurrent > 0
            ? "ton streak de \(streak.weeklyStreakCurrent == 1 ? "1 semaine" : "\(streak.weeklyStreakCurrent) semaines")"
            : "ta semaine"
        let needLabel = needed == 1 ? "Il te reste 1 jour, il t'en faut 1"
                                    : "Il te reste \(needed) jours, il t'en faut \(needed)"

        let content = UNMutableNotificationContent()
        content.title = "Streak hebdo en jeu 🔥"
        content.body  = "\(needLabel) pour garder \(streakPart)."
        content.sound = .default

        let rawHour = BehaviorTracker.shared.preferredHour(for: .sessionEnd) ?? 18
        let hour = min(max(rawHour, 10), 21)
        let secondsUntil = nextOccurrence(hour: hour, minute: 0, fromNow: true)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(secondsUntil, 60), repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    // MARK: - Proactive Alert (D3/D10 — at most once per dimension per day)

    static func scheduleProactiveAlert(title: String, body: String, identifier: String) {
        guard !globalDisabled else { return }
        let today = DateFormatter.isoDate.string(from: Date())
        let guardKey = "proactive_alert_shown_\(identifier)_\(today)"
        guard !UserDefaults.standard.bool(forKey: guardKey) else { return }
        UserDefaults.standard.set(true, forKey: guardKey)

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            let content = UNMutableNotificationContent()
            content.title = title
            content.body  = body
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }
    }

    // MARK: - D13: Streak danger (17:30 daily, only if streak >= 3 and no session today)

    static func scheduleStreakDanger(streak: Int, hasSessionToday: Bool) {
        guard !globalDisabled else { return }
        let center = UNUserNotificationCenter.current()
        let id = "streak.danger.daily"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard !UserDefaults.standard.bool(forKey: "deload_active") else { return }
        guard streak >= 3, !hasSessionToday else { return }

        let today = DateFormatter.isoDate.string(from: Date())
        let guardKey = "notif_streak_danger_date"
        guard UserDefaults.standard.string(forKey: guardKey) != today else { return }
        UserDefaults.standard.set(today, forKey: guardKey)

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = "Streak de \(streak) jours 🔥"
            content.body  = "Pas encore de séance aujourd'hui — protège ton streak."
            content.sound = .default
            var dc = DateComponents()
            dc.hour = 17; dc.minute = 30
            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    // MARK: - Weekly Recap (Sunday — adaptive hour, defaults to 10:00)

    private static func scheduleWeeklyRecapNotification(tracker: BehaviorTracker) {
        let center = UNUserNotificationCenter.current()
        let id = "weekly.recap.sunday"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }

            let rawHour = tracker.preferredHour(for: .appOpen) ?? 10
            let hour = min(max(rawHour, 8), 12)

            let content = UNMutableNotificationContent()
            content.title = "Ton rapport de la semaine"
            content.body  = "Résultats, patterns, tendances — 30 secondes pour voir où tu en es."
            content.sound = .default

            var dc = DateComponents()
            dc.weekday = 1  // Sunday
            dc.hour    = hour
            dc.minute  = 0

            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    // MARK: - War Room daily check-in (22:00 fixed — after self-care reminder)

    /// Call with isEnabled = true when War Room is active; false removes the notification.
    static func scheduleWarRoomDailyCheckin(isEnabled: Bool) {
        let center = UNUserNotificationCenter.current()
        let id = "war_room.daily.checkin"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard !globalDisabled, isEnabled else { return }

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard !globalDisabled, settings.authorizationStatus == .authorized else { return }

            let content = UNMutableNotificationContent()
            content.title = "War Room — journée terminée ?"
            content.body  = "Log ta victoire ou ta défaite. La guerre ne se gagne pas en silence."
            content.sound = .default

            var dc = DateComponents()
            dc.hour   = 22
            dc.minute = 0

            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    // MARK: - War Room coup de main (« Tu as tenu ? » 10 min après le déploiement d'une arme)

    enum WarRoomHold {
        static let category      = "WAR_ROOM_HOLD"
        static let heldAction    = "WAR_ROOM_HELD"
        static let yieldedAction = "WAR_ROOM_YIELDED"
        static let delay: TimeInterval = 600
        static var defaults: UserDefaults = .standard
        private static let pendingKey = "war_room_hold_pending"

        /// Question en attente : une seule (un nouveau déploiement remplace la précédente).
        struct Pending: Codable, Equatable {
            let weaponLabel: String
            let deployedAt: Date
            let notificationId: String
        }

        static var pending: Pending? {
            get { defaults.data(forKey: pendingKey).flatMap { try? JSONDecoder().decode(Pending.self, from: $0) } }
            set {
                if let newValue, let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: pendingKey) }
                else { defaults.removeObject(forKey: pendingKey) }
            }
        }

        /// Catégorie à actions (J'ai tenu / J'ai cédé). Enregistrée au lancement (TrainingOSApp.init).
        static func registerCategory() {
            let held    = UNNotificationAction(identifier: heldAction, title: "J’ai tenu", options: [])
            let yielded = UNNotificationAction(identifier: yieldedAction, title: "J’ai cédé", options: [])
            UNUserNotificationCenter.current().setNotificationCategories([
                UNNotificationCategory(identifier: category, actions: [held, yielded], intentIdentifiers: [])
            ])
        }

        /// Déploiement d'une arme : question en attente + notification à +10 min.
        @discardableResult
        static func deployed(weaponLabel: String, now: Date = Date()) -> Pending {
            let center = UNUserNotificationCenter.current()
            if let old = pending { center.removePendingNotificationRequests(withIdentifiers: [old.notificationId]) }
            let next = Pending(weaponLabel: weaponLabel, deployedAt: now,
                               notificationId: "war_room.hold.\(UUID().uuidString)")
            pending = next
            guard !globalDisabled else { return next }
            let content = UNMutableNotificationContent()
            content.title = "Tu as tenu ?"
            content.body  = "Arme déployée : \(weaponLabel)"
            content.sound = .default
            content.categoryIdentifier = category
            content.userInfo = ["weapon_label": weaponLabel]
            center.add(UNNotificationRequest(identifier: next.notificationId, content: content,
                                             trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)))
            return next
        }

        /// Réponse (notification ou app) : tentation liée à l'arme, déclencheur facultatif (.custom sinon).
        /// Hors ligne : mise en file (SyncManager) = réponse prise en compte.
        static func answer(held: Bool, context: TriggerContext = .custom, weaponLabel: String,
                           log: (TriggerContext, Bool, String) async throws -> Void = { context, yielded, label in
                               _ = try await APIService.shared.logTrigger(context: context, intensity: 3,
                                                                          yielded: yielded, heldWith: [label])
                           }) async throws {
            do {
                try await log(context, !held, weaponLabel)
            } catch APIError.queuedOffline {
                // file hors ligne : rejouée plus tard, la question est close
            }
            if let p = pending, p.weaponLabel == weaponLabel {
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [p.notificationId])
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [p.notificationId])
                pending = nil
            }
        }
    }

    // MARK: - Ritual Morning Reminder (B1 — adaptive, defaults to 07:00)

    static func scheduleRitualMorningReminder(hour: Int = 7, minute: Int = 0) {
        let center = UNUserNotificationCenter.current()
        let id = "ritual.morning.reminder"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }

            let content = UNMutableNotificationContent()
            content.title = "Déclare ta guerre"
            content.body  = "Commence la journée avec une intention. L'ancienne version de toi ne t'attend pas."
            content.sound = .default

            var dc = DateComponents()
            dc.hour   = max(5, min(hour, 12))
            dc.minute = minute

            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    // MARK: - Ritual Evening Reminder (B2 — adaptive, defaults to 20:30)

    static func scheduleRitualEveningReminder(hour: Int = 20, minute: Int = 30) {
        let center = UNUserNotificationCenter.current()
        let id = "ritual.evening.reminder"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }

            let content = UNMutableNotificationContent()
            content.title = "Crée tes engagements pour demain"
            content.body  = "🌙 Inscris ce que tu veux tenir demain."
            content.sound = .default

            var dc = DateComponents()
            dc.hour   = max(18, min(hour, 23))
            dc.minute = minute

            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    // MARK: - HRV Morning Reminder (configurable hour — defaults to 07:00)

    static func scheduleHRVMorningReminder(hour: Int = 7, minute: Int = 0) {
        let center = UNUserNotificationCenter.current()
        let id = "hrv.morning.reminder"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }

            let content = UNMutableNotificationContent()
            content.title = "Mesure HRV du matin"
            content.body  = "Reste allongé et ouvre l'app — ta mesure du jour est prête."
            content.sound = .default

            var dc = DateComponents()
            dc.hour   = max(4, min(hour, 10))
            dc.minute = minute

            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    // MARK: - Event: Phoenix state change

    /// Fires once when the user's Phoenix state changes (e.g. Braises → Flamme).
    /// De-duplicated via UserDefaults — won't fire again for the same state.
    static func notifyPhoenixStateChange(newState: String, newLabel: String) {
        let key = "notif.phoenix.state"
        let last = UserDefaults.standard.string(forKey: key) ?? ""
        guard last != newState else { return }
        UserDefaults.standard.set(newState, forKey: key)
        guard !globalDisabled, isEnabled("notif_on_phoenix") else { return }

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let center = UNUserNotificationCenter.current()
            let id = "event.phoenix.state"
            center.removePendingNotificationRequests(withIdentifiers: [id])

            let content = UNMutableNotificationContent()
            content.title = "Phoenix : \(newLabel)"
            let bodies: [String: String] = [
                "supernova":      "Tu as atteint le sommet — SUPERNOVA.",
                "envol":          "Ton Phoenix prend son envol. Garde l'altitude.",
                "flamme":         "La flamme est allumée. Tu construis sur du solide.",
                "braises_chaudes":"Le feu couve. Maintiens la pression.",
                "braises":        "Les braises rougeoient. Quelques jours de plus.",
                "cendres":        "Retour aux cendres. La reconstruction commence maintenant.",
                "foundation":     "Fondation posée. Tout commence ici.",
            ]
            content.body  = bodies[newState] ?? "Ton score Phoenix a changé."
            content.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: reasonableHourTrigger()))
        }
    }

    // MARK: - Event: Season milestones (D30, D60, D75)

    /// Schedules calendar-exact notifications for season milestones if not yet passed.
    static func scheduleSeasonMilestones(seasonStartISO: String, seasonNumber: Int) {
        guard !globalDisabled else { return }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        guard let start = f.date(from: String(seasonStartISO.prefix(10))) else { return }
        let center = UNUserNotificationCenter.current()

        // (day, id, title, body)
        let milestones: [(Int, String, String, String)] = [
            (30, "event.season.d30.\(seasonNumber)", "Saison \(seasonNumber) — Jour 30",
             "Le premier tiers est fait. Ton Oath t'attend — relis-le."),
            (45, "event.season.d45.\(seasonNumber)", "Saison \(seasonNumber) — Mi-parcours",
             "45 jours. La saison se gagne ou se perd dans les 45 prochains."),
            (60, "event.season.d60.\(seasonNumber)", "Saison \(seasonNumber) — Jour 60",
             "Deux tiers. Relis ton intention de départ — es-tu encore dans la même guerre ?"),
            (75, "event.season.d75.\(seasonNumber)", "Saison \(seasonNumber) — Dernière ligne droite",
             "15 jours. Ne relâche pas. Cette saison se joue maintenant."),
            (89, "event.season.d89.\(seasonNumber)", "Saison \(seasonNumber) — Demain c'est fini",
             "Dernière journée demain. Tu mérites un Oath relu avant la clôture."),
        ]

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard !globalDisabled, settings.authorizationStatus == .authorized else { return }
            for (day, id, title, body) in milestones {
                let fireDate = Calendar.current.safeDateByAdding(.day, value: day - 1, to: start)
                guard fireDate > Date() else { continue }
                center.removePendingNotificationRequests(withIdentifiers: [id])
                let content = UNMutableNotificationContent()
                content.title = title
                content.body  = body
                content.sound = .default
                var dc = Calendar.current.dateComponents([.year, .month, .day], from: fireDate)
                dc.hour = 9; dc.minute = 0
                let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: false)
                center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
        }
    }

    // MARK: - Event: DNA archetype change

    /// Fires once when the user's archetype changes — de-duplicated by archetype key.
    static func notifyDNAArchetypeChange(newKey: String, newLabel: String) {
        let storageKey = "notif.dna.archetype"
        let last = UserDefaults.standard.string(forKey: storageKey) ?? ""
        guard !last.isEmpty, last != newKey else {
            UserDefaults.standard.set(newKey, forKey: storageKey)
            return
        }
        UserDefaults.standard.set(newKey, forKey: storageKey)
        guard !globalDisabled, isEnabled("notif_on_dna") else { return }

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let center = UNUserNotificationCenter.current()
            let id = "event.dna.archetype"
            center.removePendingNotificationRequests(withIdentifiers: [id])
            let content = UNMutableNotificationContent()
            content.title = "Ton ADN a évolué"
            content.body  = "Tu es maintenant un \(newLabel). Ton profil d'entraînement a changé."
            content.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: reasonableHourTrigger()))
        }
    }

    // MARK: - Weekly recap with real data

    /// Reschedule Sunday recap with actual session/PR counts from the latest report.
    static func scheduleWeeklyRecapWithData(report: WeeklyReport, tracker: BehaviorTracker) {
        guard !globalDisabled, isEnabled("notif_on_recap") else { return }
        let center = UNUserNotificationCenter.current()
        let id = "weekly.recap.sunday"
        center.removePendingNotificationRequests(withIdentifiers: [id])

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }

            let rawHour = tracker.preferredHour(for: .appOpen) ?? 10
            let hour = min(max(rawHour, 8), 12)

            let content = UNMutableNotificationContent()
            content.title = "Ton rapport de la semaine"
            var bodyParts: [String] = []
            bodyParts.append("\(report.sessionCount) séance\(report.sessionCount == 1 ? "" : "s")")
            if report.prCount > 0 { bodyParts.append("\(report.prCount) PR") }
            if let avg = report.avgSleepHours { bodyParts.append(String(format: "%.1fh de sommeil en moyenne", avg)) }
            content.body = bodyParts.isEmpty
                ? "Résultats, patterns, tendances — 30 secondes."
                : bodyParts.joined(separator: " · ")
            content.sound = .default

            var dc = DateComponents()
            dc.weekday = 1
            dc.hour    = hour
            dc.minute  = 0

            let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    // MARK: - Helper: reasonable-hour trigger (9h–21h, else next 9am)

    /// Returns a trigger that fires now (1s) if current hour is 9–20, else fires at next 9:00.
    private static func reasonableHourTrigger() -> UNNotificationTrigger {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour >= 9 && hour < 21 {
            return UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        }
        // Outside window — schedule for next 9:00
        var dc = DateComponents(); dc.hour = 9; dc.minute = 0
        return UNCalendarNotificationTrigger(dateMatching: dc, repeats: false)
    }

    // MARK: - Helper

    private static func nextOccurrence(hour: Int, minute: Int, fromNow: Bool) -> TimeInterval {
        var dc = DateComponents()
        dc.hour = hour; dc.minute = minute; dc.second = 0
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone.current
        guard let next = cal.nextDate(after: Date(), matching: dc, matchingPolicy: .nextTime) else {
            return 86400
        }
        return next.timeIntervalSince(Date())
    }
}

// MARK: - Rest Timer Manager

@MainActor
final class RestTimerManager: ObservableObject {
    static let shared   = RestTimerManager()
    static let presetKey = "restTimerPreset"
    private let defaults: UserDefaults
    private let now: () -> Date
    private let automaticallyTicks: Bool
    private let effects: ((Effect) -> Void)?

    // Isolated clock/preferences/effects for focused tests; the singleton keeps live effects.
    enum Effect: Equatable {
        case schedule(Int), cancel, countdown, finished
    }

    private init() {
        defaults = .standard
        now = Date.init
        automaticallyTicks = true
        effects = nil
    }

    init(defaults: UserDefaults, now: @escaping () -> Date,
         automaticallyTicks: Bool = false, effects: @escaping (Effect) -> Void) {
        self.defaults = defaults
        self.now = now
        self.automaticallyTicks = automaticallyTicks
        self.effects = effects
    }

    @Published var totalSeconds  = 120
    @Published var isRunning     = false
    @Published var isVisible     = false
    @Published var exerciseName: String? = nil

    /// Non-published — views compute remaining via TimelineView using startDate
    private(set) var remaining: Int = 120
    /// Published so adjust() triggers immediate UI update even when totalSeconds is unchanged.
    @Published private(set) var startDate: Date?

    private var timerTask: Task<Void, Never>?
    private var beepPlayer: AVAudioPlayer?
    private(set) var runID: UUID?
    private var lastSoundedRem = 0

    /// Start (or restart) the timer. Always replaces any running timer, always auto-starts.
    func start(seconds: Int, exerciseName: String? = nil) {
        timerTask?.cancel(); timerTask = nil
        cancelNotification()
        let secs        = max(10, seconds)
        totalSeconds    = secs
        setRemaining(secs)
        startDate       = now()
        isRunning       = true
        isVisible       = true
        if let name = exerciseName { self.exerciseName = name }
        defaults.set(secs, forKey: Self.presetKey)
        scheduleNotification(seconds: secs)
        beginLoop()
    }

    /// Resume a paused timer without changing duration.
    func resume() {
        guard !isRunning, remaining > 0 else { return }
        startDate = now().addingTimeInterval(-Double(totalSeconds - remaining))
        isRunning = true
        scheduleNotification(seconds: remaining)
        beginLoop()
    }

    func stop() {
        runID = nil
        isRunning = false
        startDate = nil
        timerTask?.cancel(); timerTask = nil
        cancelNotification()
    }

    func reset() { stop(); setRemaining(totalSeconds) }

    func dismiss() { stop(); isVisible = false; exerciseName = nil }

    /// Secondes restantes affichées à `date` (en cours : depuis startDate ; en pause : figées).
    func remaining(at date: Date) -> Int {
        let elapsed = isRunning ? max(0, date.timeIntervalSince(startDate ?? date)) : Double(totalSeconds - remaining)
        return max(0, totalSeconds - Int(elapsed))
    }

    /// Repos arrivé à 0 et pas encore fermé : tick() garde startDate, alors que stop()/reset() le remettent à nil.
    var isFinished: Bool { !isRunning && startDate != nil }

    func adjust(by delta: Int) {
        setRemaining(max(1, remaining + delta))
        if isRunning {
            totalSeconds = max(totalSeconds, remaining)
            startDate = now().addingTimeInterval(-Double(totalSeconds - remaining))
            cancelNotification()
            scheduleNotification(seconds: remaining)
        } else {
            totalSeconds = remaining
        }
    }

    private func scheduleNotification(seconds: Int) {
        cancelNotification()
        if let effects { effects(.schedule(seconds)); return }
        let content = UNMutableNotificationContent()
        content.title = "Repos terminé ✅"; content.body = "C'est reparti !"; content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "restTimer", content: content, trigger: trigger))
    }

    private func cancelNotification() {
        if let effects { effects(.cancel); return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["restTimer"])
    }

    private func setRemaining(_ value: Int) {
        // Keep the existing non-published contract: TimelineView owns display ticks.
        if remaining != value { remaining = value }
    }

    private func beginLoop() {
        let id = UUID()
        runID = id
        lastSoundedRem = totalSeconds + 1
        if automaticallyTicks {
            timerTask = Task { [weak self] in await self?.runLoop(id: id) }
        }
    }

    /// A single deadline-based tick, also driven synchronously by isolated tests.
    @discardableResult
    func tick(id: UUID) -> Bool {
        guard runID == id, isRunning, let sd = startDate else { return false }
        // Relit startDate à CHAQUE tick : adjust() déplace cette origine.
        let rem = max(0, totalSeconds - Int(now().timeIntervalSince(sd)))
        setRemaining(rem)
        // Equality filtering must never skip completion or legitimate effects.
        if rem <= 3 && rem > 0 && rem < lastSoundedRem {
            lastSoundedRem = rem
            if let effects { effects(.countdown) } else {
                playBeep(hz: 880); triggerImpact(style: .rigid)
            }
        }
        if rem == 0 {
            isRunning = false
            cancelNotification()
            if let effects { effects(.finished) } else {
                playBeep(hz: 1200); triggerNotificationFeedback(.success)
            }
            return false
        }
        return true
    }

    private func runLoop(id: UUID) async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 500_000_000)   // tick 0.5s
            guard !Task.isCancelled else { break }
            guard tick(id: id) else { break }
        }
        // A cancelled loop must not clear the replacement task's handle.
        if runID == id { timerTask = nil }
    }

    /// Règle du bip de repos : écouteurs → .playback (audible malgré le mode silencieux),
    /// 3-2-1 mixés à la musique, bip final avec la musique baissée ; haut-parleur → .ambient
    /// (iOS applique le mode silencieux). Fonction pure : testée sans matériel audio.
    nonisolated static func beepSession(outputs: [AVAudioSession.Port], isFinal: Bool)
        -> (category: AVAudioSession.Category, options: AVAudioSession.CategoryOptions) {
        let headphones: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE,
                                                    .bluetoothHFP, .usbAudio]
        guard outputs.contains(where: headphones.contains) else { return (.ambient, []) }
        return (.playback, isFinal ? .duckOthers : .mixWithOthers)
    }

    private func playBeep(hz: Double) {
        let isFinal = hz > 1000
        let duration = isFinal ? 0.35 : 0.12
        let session = AVAudioSession.sharedInstance()
        // Route relue à chaque bip, sans cache : écouteurs branchés/retirés en pleine séance.
        let config = Self.beepSession(outputs: session.currentRoute.outputs.map(\.portType), isFinal: isFinal)
        try? session.setCategory(config.category, options: config.options)
        try? session.setActive(true)
        beepPlayer = makeBeep(hz: hz, duration: duration, configuresSession: false)
        beepPlayer?.play()
        // Rendre la main à la musique (fin du duck) une fois le bip joué.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration + 0.2))
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
