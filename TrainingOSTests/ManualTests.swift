import XCTest
@testable import TrainingOS

/// Manuel (M3) : contrat de décodage des routes, saisie d'événement, filtres de la ligne du temps.
final class ManualTests: XCTestCase {

    private func decode<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
        try APIService.decoder.decode(T.self, from: Data(json.utf8))
    }

    func testDecodesManualPayloadAsWrittenByServer() throws {
        let p = try decode(ManualFixtures.manual, as: ManualPayload.self)
        XCTAssertEqual(p.subtitle, "Ce que tes données disent de toi. Revérifié chaque semaine — mis à jour le 13 déc.")
        XCTAssertEqual(p.sections.map(\.cls), ["established", "to_confirm", "no_effect", "waiting"])
        XCTAssertEqual(p.sections.map(\.title), ["Établi", "À confirmer", "Sans effet mesurable", "En attente de données"])
        let waiting = try XCTUnwrap(p.sections.last?.items.first)
        XCTAssertEqual(waiting.meta, "7 / 31")
        XCTAssertEqual(try XCTUnwrap(waiting.progress), 0.226, accuracy: 0.001)
        XCTAssertNil(p.sections[2].items.first?.progress)
    }

    func testDecodesDetailAndEvents() throws {
        let d = try decode(ManualFixtures.detail, as: ManualDetail.self)
        XCTAssertEqual(d.classTitle, "À confirmer")
        XCTAssertEqual(d.comparison?.rows.map(\.value), ["111 % de ta médiane", "96 % de ta médiane"])
        XCTAssertEqual(d.statsLine, "94 séances · ρ +0,69 · p 0,000 · q 0,000")
        XCTAssertEqual(d.historyLines.first?.text, "Apparu dans le Manuel")
        let waiting = try decode(ManualFixtures.waitingDetail, as: ManualDetail.self)
        XCTAssertNil(waiting.comparison)
        XCTAssertNil(waiting.statsLine)
        let events = try decode(ManualFixtures.events, as: LifeEventsPayload.self).events
        XCTAssertEqual(events.map(\.isUser), [true, false, false])
        XCTAssertEqual(events.first?.display.excluded, "Ces 4 jours sont exclus des énoncés du Manuel.")
    }

    func testDraftExclusionDefaultsFollowType() {
        var d = LifeEventDraft(start: DateFormatter.isoDate.date(from: "2026-12-02")!)
        XCTAssertTrue(d.exclude, "blessure : cochée d'office")
        d.kind = .travel
        XCTAssertFalse(d.exclude)
        d.kind = .illness
        XCTAssertTrue(d.exclude)
        d.exclude = false                      // décochable à la main
        XCTAssertFalse(d.exclude)
    }

    func testDraftPayloadAndValidation() {
        var d = LifeEventDraft(start: DateFormatter.isoDate.date(from: "2026-12-02")!)
        XCTAssertFalse(d.canSave, "texte vide")
        d.note = "  Rhume  "
        d.kind = .illness
        XCTAssertTrue(d.canSave)
        XCTAssertEqual(d.payload["note"] as? String, "Rhume")
        XCTAssertEqual(d.payload["type"] as? String, "illness")
        XCTAssertEqual(d.payload["start_date"] as? String, "2026-12-02")
        XCTAssertTrue(d.payload["end_date"] is NSNull, "en cours")
        XCTAssertEqual(d.payload["exclude_from_manual"] as? Bool, true)
        d.end = DateFormatter.isoDate.date(from: "2026-12-05")
        XCTAssertEqual(d.payload["end_date"] as? String, "2026-12-05")
        d.end = DateFormatter.isoDate.date(from: "2026-12-01")
        XCTAssertFalse(d.canSave, "fin avant début")
    }

    func testEditDraftPrefillsAndPatchesUserEvent() throws {
        let rhume = try XCTUnwrap(try decode(ManualFixtures.events, as: LifeEventsPayload.self).events.first)
        var d = LifeEventDraft(event: rhume)
        XCTAssertEqual(d.editingId, "u1")
        XCTAssertFalse(d.isDetected)
        XCTAssertEqual(d.note, "Rhume")
        XCTAssertEqual(d.kind, .illness)
        XCTAssertTrue(d.exclude, "exclusion reprise de la ligne, pas du défaut du type")
        XCTAssertEqual(d.patchPayload["start_date"] as? String, "2026-12-02")
        XCTAssertEqual(d.patchPayload["end_date"] as? String, "2026-12-05")
        d.exclude = false
        d.note = "Grippe"
        XCTAssertEqual(d.patchPayload["note"] as? String, "Grippe")
        XCTAssertEqual(d.patchPayload["exclude_from_manual"] as? Bool, false)
        XCTAssertEqual(d.patchPayload["type"] as? String, "illness")
    }

    func testEditDraftOfDetectedEventSendsOnlyReasonAndExclusion() throws {
        let decharge = try XCTUnwrap(try decode(ManualFixtures.events, as: LifeEventsPayload.self).events.last)
        var d = LifeEventDraft(event: decharge)
        XCTAssertTrue(d.isDetected)
        XCTAssertEqual(d.note, "Décharge")
        d.note = "Décharge — voyage au Mexique"
        XCTAssertEqual(Set(d.patchPayload.keys), ["note", "exclude_from_manual"],
                       "type, dates, source et auto_key restent ceux du serveur")
        XCTAssertEqual(d.patchPayload["note"] as? String, "Décharge — voyage au Mexique")
    }

    func testTimelineFiltersAndMonthGroups() throws {
        let events = try decode(ManualFixtures.events, as: LifeEventsPayload.self).events
        XCTAssertEqual(LifeTimelineFilter.all.grouped(events).map(\.month), ["DÉCEMBRE 2026", "NOVEMBRE 2026", "JUILLET 2026"])
        XCTAssertEqual(LifeTimelineFilter.user.grouped(events).flatMap(\.events).map(\.id), ["u1"])
        XCTAssertEqual(LifeTimelineFilter.detected.grouped(events).map(\.month), ["NOVEMBRE 2026", "JUILLET 2026"])
    }
}

/// Fixtures au format exact des routes (api/manual.py), textes du calcul prod du 13 déc. 2026.
enum ManualFixtures {
    static let manual = #"""
{"counts":{"established":0,"no_effect":2,"to_confirm":1,"waiting":2},"retired_count":0,"subtitle":"Ce que tes données disent de toi. Revérifié chaque semaine — mis à jour le 13 déc.","updated_at":"2026-12-14T02:46:20.102493+00:00","sections":[
{"class":"established","count":0,"items":[],"title":"Établi"},
{"class":"to_confirm","count":1,"title":"À confirmer","items":[{"key":"progress_upper","title":"Progression du haut du corps","class":"to_confirm","domain":"entraînement","n":94,"n_required":31,"effect":16.16,"first_seen":"2026-12-13","last_confirmed":"2026-12-13","retired_at":null,"retired_reason":null,"meta":"94 séances · à confirmer","body":"Ton haut du corps semble progresser : +16,2 % sur 6 mois (111 % de ta médiane sur la seconde moitié, contre 96 % de ta médiane sur la première). Pas encore établi : la progression n'est pas stable sur les deux moitiés de la période (ρ 0,03 puis 0,69). À confirmer. Mesuré sur 94 séances (ρ 0,69, q 0,00)."}]},
{"class":"no_effect","count":2,"title":"Sans effet mesurable","items":[{"key":"progress_lower","title":"Progression du bas du corps et du dos","class":"no_effect","domain":"entraînement","n":69,"n_required":31,"effect":3.22,"first_seen":"2026-12-13","last_confirmed":null,"retired_at":null,"retired_reason":null,"meta":"Aucun effet détectable · 69 séances","body":"Tes jambes et ton dos ne progressent pas depuis 6 mois (+3,2 %). Mesuré sur 69 séances."},{"key":"sleep_after_training","title":"Entraînement et sommeil","class":"no_effect","domain":"sommeil","n":162,"n_required":31,"effect":-0.14,"first_seen":"2026-12-13","last_confirmed":null,"retired_at":null,"retired_reason":null,"meta":"Aucun effet détectable · 162 jours","body":"Pas d'effet mesurable. Après un jour d'entraînement, ta nuit suivante : 6,8 h en moyenne, contre 7 h après un jour de repos (écart −0,1 h). Mesuré sur 162 jours."}]},
{"class":"waiting","count":2,"title":"En attente de données","items":[{"key":"calories_readiness_j1","title":"Calories et readiness du lendemain","class":"waiting","domain":"nutrition","n":7,"n_required":31,"first_seen":"2026-12-13","last_confirmed":null,"retired_at":null,"retired_reason":null,"meta":"7 / 31","progress":0.226,"body":"En attente de données : 7 jours sur 31 nécessaires."},{"key":"life_events_hrv","title":"Événements de vie et HRV","class":"waiting","domain":"vie","n":0,"n_required":31,"first_seen":"2026-12-13","last_confirmed":null,"retired_at":null,"retired_reason":null,"meta":"0 / 31","progress":0.0,"body":"En attente de données : 0 jour d'événement sur 31 nécessaires."}]}]}
"""#

    static let detail = #"""
{"key":"progress_upper","title":"Progression du haut du corps","class":"to_confirm","class_title":"À confirmer","domain":"entraînement","n":94,"n_required":31,"effect":16.16,"rho":0.69,"p":0.0,"q":0.0,"first_seen":"2026-12-13","last_confirmed":"2026-12-13","retired_at":null,"retired_reason":null,"computed_at":"2026-12-14T02:46:20+00:00","meta":"94 séances · à confirmer",
"body":"Ton haut du corps semble progresser : +16,2 % sur 6 mois (111 % de ta médiane sur la seconde moitié, contre 96 % de ta médiane sur la première). Pas encore établi : la progression n'est pas stable sur les deux moitiés de la période (ρ 0,03 puis 0,69). À confirmer. Mesuré sur 94 séances (ρ 0,69, q 0,00).",
"method":"Corrélation de Spearman (même jour), groupes coupés à la médiane, correction de Benjamini-Hochberg sur les 10 énoncés du Manuel, stabilité vérifiée sur les deux moitiés de la période ; 180 derniers jours, jours d'événement exclus retirés.",
"comparison":{"title":"Tes charges du haut du corps (e1RM)","rows":[{"label":"Sur la seconde moitié de la période","value":"111 % de ta médiane","fraction":1.0},{"label":"Sur la première","value":"96 % de ta médiane","fraction":0.865}]},
"stats_line":"94 séances · ρ +0,69 · p 0,000 · q 0,000","history_lines":[{"date":"13 déc.","text":"Apparu dans le Manuel"}],"retire_note":"Retiré automatiquement s'il n'est pas reconfirmé pendant 8 semaines.",
"evidence":{},"history":[],"episodes":[],"events":[{"id":"a2","start_date":"2026-11-30","end_date":null,"type":"program","note":"Programme actif : Hiver 2027","source":"auto","exclude_from_manual":false,"display":{"title":"Programme actif : Hiver 2027","dates":"depuis le 30 nov. · Programme","source":"Détecté","excluded":null,"month":"NOVEMBRE 2026"}}],
"events_empty":"Aucun événement noté sur la période. Une maladie ou un voyage pourrait fausser ce résultat."}
"""#

    static let waitingDetail = #"""
{"key":"life_events_hrv","title":"Événements de vie et HRV","class":"waiting","class_title":"En attente de données","n":0,"n_required":31,"meta":"0 / 31","progress":0.0,"body":"En attente de données : 0 jour d'événement sur 31 nécessaires.","method":null,"comparison":null,"stats_line":null,"history_lines":[{"date":"13 déc.","text":"Apparu dans le Manuel"}],"retire_note":"Retiré automatiquement s'il n'est pas reconfirmé pendant 8 semaines.","evidence":{},"history":[],"events":[],"events_empty":"Aucun événement noté sur la période. Une maladie ou un voyage pourrait fausser ce résultat."}
"""#

    static let events = #"""
{"events":[
{"id":"u1","start_date":"2026-12-02","end_date":"2026-12-05","type":"illness","note":"Rhume","source":"user","exclude_from_manual":true,"display":{"title":"Rhume","dates":"2 déc. → 5 déc. · Maladie","source":"Noté par toi","excluded":"Ces 4 jours sont exclus des énoncés du Manuel.","month":"DÉCEMBRE 2026"}},
{"id":"a2","start_date":"2026-11-30","end_date":null,"type":"program","note":"Programme actif : Hiver 2027","source":"auto","exclude_from_manual":false,"display":{"title":"Programme actif : Hiver 2027","dates":"depuis le 30 nov. · Programme","source":"Détecté","excluded":null,"month":"NOVEMBRE 2026"}},
{"id":"a1","start_date":"2026-07-28","end_date":"2026-08-03","type":"deload","note":"Décharge","source":"auto","exclude_from_manual":false,"display":{"title":"Décharge","dates":"28 juil. → 3 août · Décharge","source":"Détecté","excluded":"Ces 7 jours sont exclus des énoncés du Manuel.","month":"JUILLET 2026"}}]}
"""#
}
