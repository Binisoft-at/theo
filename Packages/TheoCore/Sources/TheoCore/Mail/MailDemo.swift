import Foundation

/// Made-up mail for demo mode and the screenshots: invented people and text, and only the
/// example.com, example.org and example.net domains (and their subdomains). Dates are counted
/// back from `now`, so the page always looks fresh; ids and keys are fixed.
public enum MailDemo {
    public static let gmailAccountID = "demo-gmail"
    public static let gmxAccountID = "demo-gmx"
    public static let ownAccountID = "demo-own"
    public static let modelID = "demo-model"

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    public static func accounts(now: Date) -> [MailAccount] {
        let since = now.addingTimeInterval(-30 * 86400)
        return [
            MailAccount(id: gmailAccountID, label: "Gmail", address: "alex@example.com", provider: .gmail, host: "imap.gmail.com",
                        username: "alex@example.com", colorIndex: 0, updatedAt: since),
            MailAccount(id: gmxAccountID, label: "GMX", address: "alex@example.net", provider: .gmx, host: "imap.gmx.net",
                        username: "alex@example.net", colorIndex: 1, updatedAt: since),
            MailAccount(id: ownAccountID, label: "example.org", address: "hello@example.org", provider: .custom,
                        host: "imap.example.org", username: "hello@example.org", webmailURL: "https://webmail.example.org/",
                        colorIndex: 2, updatedAt: since)
        ]
    }

    /// Two groups of the owner's own addresses: the tutoring alias and the work mailbox.
    public static func groups(now: Date) -> [MailGroup] {
        let since = now.addingTimeInterval(-20 * 86400)
        return [
            MailGroup(id: "demo-group-tutoring", name: "Tutoring", members: ["nachhilfe@example.org"], updatedAt: since),
            MailGroup(id: "demo-group-work", name: "Work", members: ["alex@example.net"], updatedAt: since)
        ]
    }

    public static func settings(now: Date) -> MailSettings {
        MailSettings(accounts: accounts(now: now), groups: groups(now: now),
                     instructions: "Achte besonders auf Rechnungen, Fristen, Mails der Schule und Terminänderungen bei der Nachhilfe. Newsletter und Werbung sind unwichtig.",
                     language: .german, interval: .thirtyMinutes, modelID: modelID,
                     scalarsUpdatedAt: now.addingTimeInterval(-10 * 86400))
    }

    /// Two made-up models for the Claude settings.
    public static func models(now: Date) -> [ClaudeModel] {
        [
            ClaudeModel(id: modelID, displayName: "Demo Model", createdAt: now.addingTimeInterval(-40 * 86400), maxTokens: 64000,
                        structuredOutputs: true, effortLevels: ["low", "medium", "high"]),
            ClaudeModel(id: "demo-model-small", displayName: "Demo Model Small", createdAt: now.addingTimeInterval(-90 * 86400),
                        maxTokens: 32000, structuredOutputs: true, effortLevels: ["low", "medium"])
        ]
    }

    public static func usage(now: Date) -> ClaudeUsage {
        ClaudeUsage(month: ClaudeUsage.month(of: now, calendar: calendar), requests: 23, inputTokens: 184_250, outputTokens: 21_430,
                    cacheReadTokens: 96_800, cacheWriteTokens: 12_400)
    }

    // MARK: - Mails

    /// The key of a demo mail by its short name ("lesson", "invoice"…).
    public static func key(_ name: String) -> String {
        let account = mailAccounts[name] ?? gmailAccountID
        return MailKey.make(accountID: account, messageID: "<" + name + ".demo@mail.example.org>", uidValidity: 1, uid: 0)
    }

    /// The work mails come to the GMX mailbox (the Work group), the tutoring ones to the own
    /// domain's tutoring alias, everything else to Gmail.
    static let mailAccounts: [String: String] = [
        "lesson": ownAccountID, "paid": ownAccountID, "novak": ownAccountID, "courses": ownAccountID,
        "slides": gmxAccountID, "invite": gmxAccountID, "issue": gmxAccountID
    ]

    static let accountAddresses = [gmailAccountID: "alex@example.com", gmxAccountID: "alex@example.net", ownAccountID: "hello@example.org"]

    static func mail(_ name: String, uid: UInt32, minutesAgo: Double, now: Date, from: MailAddress, replyTo: MailAddress? = nil,
                     to: String? = nil, cc: [MailAddress] = [], subject: String, text: String, listID: String? = nil,
                     automated: Bool = false, gmailID: UInt64? = nil) -> MailMessage {
        let account = mailAccounts[name] ?? gmailAccountID
        let own = accountAddresses[account] ?? "alex@example.com"
        let recipient = to ?? own
        return MailMessage(key: key(name), accountID: account, uid: uid, uidValidity: 1, messageID: name + ".demo@mail.example.org",
                           gmailMessageID: gmailID, gmailThreadID: gmailID, date: now.addingTimeInterval(-minutesAgo * 60),
                           from: from, replyTo: replyTo, to: [MailAddress(address: recipient)], cc: cc, receivedAt: recipient,
                           subject: subject, listID: listID, isAutomated: automated, text: text)
    }

    /// A day after `now` as the analyses write it ("2026-12-27") and as a German mail does ("27.12.2026").
    static func day(_ days: Int, now: Date) -> (iso: String, german: String) {
        let date = calendar.date(byAdding: .day, value: days, to: now) ?? now
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let german = MailText.padded(c.day ?? 1, 2) + "." + MailText.padded(c.month ?? 1, 2) + "." + String(c.year ?? 2026)
        return (MailText.day(date, calendar: calendar), german)
    }

    /// Twenty-eight mails of the last six days, German and English, on every topic page: three
    /// important ones, mail of one sender bundled (Zahlfix, Paketblitz, Fruchtwerk, Seitenweise),
    /// one ignored by a rule and two not analysed yet.
    public static func messages(now: Date) -> [MailMessage] {
        let invoiceDue = day(5, now: now).german
        let zahlfix = MailAddress(name: "Zahlfix", address: "service@zahlfix.example.com")
        let paketblitz = MailAddress(name: "Paketblitz", address: "noreply@paketblitz.example.com")
        let fruchtwerk = MailAddress(name: "Fruchtwerk", address: "no_reply@fruchtwerk.example.com")
        let seitenweise = MailAddress(name: "Buchhandlung Seitenweise", address: "newsletter@seitenweise.example.net")
        let seitenweiseList = "newsletter.seitenweise.example.net"
        return [
            mail("weekend", uid: 128, minutesAgo: 8, now: now, from: MailAddress(name: "Tobias Weber", address: "tobias.weber@example.net"),
                 subject: "Kurze Frage zum Wochenende",
                 text: "Hey Alex,\n\nhast du am Samstag Zeit für eine Runde mit dem Rad? Das Wetter soll gut werden. Ich würde um 10 beim Bahnhof starten.\n\nLG Tobias",
                 gmailID: 0x18D3_A1B2_C3D4_E5F1),
            mail("tickets", uid: 127, minutesAgo: 12, now: now, from: MailAddress(name: "Tickets Example", address: "info@tickets.example.com"),
                 subject: "Your e-tickets for the concert on 14 March",
                 text: "Thank you for your order. Your two e-tickets are attached as a PDF. Doors open at 19:00. Please bring the tickets on your phone or printed.",
                 automated: true),
            mail("lesson", uid: 126, minutesAgo: 25, now: now, from: MailAddress(name: "Petra Lang", address: "petra.lang@example.org"),
                 to: "nachhilfe@example.org", subject: "Nachhilfe am Donnerstag – können wir verschieben?",
                 text: "Hallo,\n\nJonas hat am Donnerstag ein Fußballturnier, deshalb schafft er die Mathe-Stunde um 16 Uhr leider nicht. Ginge stattdessen Freitag zur gleichen Zeit? Falls nicht, wäre auch Montag möglich.\n\nDanke und liebe Grüße\nPetra Lang"),
            mail("request", uid: 125, minutesAgo: 50, now: now, from: zahlfix, subject: "Tobias Weber bittet dich um 18,50 €",
                 text: "Hallo Alex,\n\nTobias Weber hat dir eine Zahlungsanforderung über 18,50 € gesendet.\nNachricht: „Pizza vom Freitag“\n\nDu kannst sie in der Zahlfix-App bezahlen oder ablehnen.\n\nDein Zahlfix-Team",
                 automated: true),
            mail("issue", uid: 124, minutesAgo: 120, now: now, from: MailAddress(name: "CodeHub", address: "notifications@codehub.example.com"),
                 subject: "[theo-demo] Crash when opening settings twice (#42)",
                 text: "mira-dev opened an issue:\n\nThe app crashes when I open Settings twice in a row on the simulator. Steps to reproduce are attached.\n\n— Reply to this email directly or view it on CodeHub.",
                 listID: "theo-demo.codehub.example.com", automated: true),
            mail("invoice", uid: 123, minutesAgo: 180, now: now, from: MailAddress(name: "Stadtwerke Beispiel", address: "rechnung@energie.example.net"),
                 subject: "Ihre Stromrechnung Dezember (Rechnungsnr. 2026-1184)",
                 text: "Guten Tag,\n\nanbei erhalten Sie Ihre Stromrechnung für Dezember.\n\nRechnungsbetrag: 84,20 €\nBitte überweisen Sie den Betrag bis \(invoiceDue) auf IBAN AT00 1234 0000 0000 0000, Verwendungszweck 2026-1184.\n\nMit freundlichen Grüßen\nIhre Stadtwerke Beispiel"),
            mail("parcel", uid: 122, minutesAgo: 240, now: now, from: paketblitz, subject: "Dein Paket kommt morgen zwischen 10 und 14 Uhr",
                 text: "Gute Nachricht: Dein Paket 00340 4321 von Bücherwurm Shop kommt morgen zwischen 10 und 14 Uhr. Wenn niemand da ist, geht es in den Paketshop in der Lindengasse.",
                 automated: true, gmailID: 0x18D3_A1B2_C3D4_E5B0),
            mail("deals", uid: 121, minutesAgo: 300, now: now, from: MailAddress(name: "Deals Daily", address: "deals@shop.example.com"),
                 subject: "-50 % auf alles – nur heute!", text: "Nur heute: die Hälfte auf das ganze Sortiment. Jetzt zugreifen!",
                 listID: "angebote.shop.example.com", automated: true, gmailID: 0x18D3_A1B2_C3D4_E5A7),
            mail("school", uid: 120, minutesAgo: 360, now: now, from: MailAddress(name: "Sekretariat Volksschule Am Bach", address: "sekretariat@schule.example.org"),
                 subject: "Elternbrief: Elternabend am Dienstag um 19 Uhr",
                 text: "Liebe Eltern,\n\nwir laden Sie herzlich zum Elternabend der 3b am kommenden Dienstag um 19 Uhr im Turnsaal ein. Themen: Schikurs im Februar, Lesepass und die Ausflüge im Frühling.\n\nMit freundlichen Grüßen\nDas Sekretariat",
                 gmailID: 0x18D3_A1B2_C3D4_E590),
            mail("books", uid: 119, minutesAgo: 540, now: now, from: seitenweise, subject: "Unsere Lesetipps für lange Winterabende",
                 text: "Fünf neue Romane, ein Krimi aus der Gegend und unsere Kinderbuch-Empfehlungen der Woche. Abmelden: Link am Ende dieser Mail.",
                 listID: seitenweiseList, automated: true),
            mail("app", uid: 118, minutesAgo: 700, now: now, from: fruchtwerk, subject: "Dein Beleg von Fruchtwerk",
                 text: "Danke für deinen Kauf.\nApp: Sternkarte Pro\nBetrag: 4,99 €\nBezahlt mit Zahlfix\nBestellnummer MXR4-2210",
                 automated: true),
            mail("slides", uid: 117, minutesAgo: 1440, now: now, from: MailAddress(name: "Lena Hofmann", address: "lena.hofmann@team.example.com"),
                 cc: [MailAddress(name: "Martin Roth", address: "martin.roth@team.example.com")], subject: "Slides for Friday's review",
                 text: "Hi Alex,\n\ncould you send me your three slides on the Q1 numbers by Friday noon? I'd like to put the deck together in the afternoon so Martin can look at it before the review.\n\nThanks!\nLena"),
            mail("delivered", uid: 116, minutesAgo: 1500, now: now, from: paketblitz, subject: "Dein Paket wurde zugestellt",
                 text: "Dein Paket 00340 1188 von Fruchtwerk wurde heute um 11:42 an der Haustür zugestellt.", automated: true),
            mail("bank", uid: 115, minutesAgo: 1620, now: now, from: MailAddress(name: "Beispielbank", address: "service@bank.example.com"),
                 subject: "Ihr Kontoauszug für November ist bereit",
                 text: "Ihr Kontoauszug für November steht im Online-Banking zum Abruf bereit. Bitte antworten Sie nicht auf diese automatisch erstellte Nachricht.",
                 automated: true),
            mail("invite", uid: 114, minutesAgo: 1740, now: now, from: MailAddress(name: "Martin Roth (Calendar)", address: "calendar@team.example.com"),
                 replyTo: MailAddress(name: "Martin Roth", address: "martin.roth@team.example.com"),
                 subject: "Invitation: Team planning, Monday 10:00–11:00",
                 text: "Martin Roth has invited you to Team planning.\nWhen: Monday 10:00–11:00\nWhere: Room 2.14 and the video link in the invite\n\nAccept · Maybe · Decline",
                 automated: true),
            mail("sent", uid: 113, minutesAgo: 2000, now: now, from: zahlfix, subject: "Du hast 24,90 € an Bücherwurm Shop gesendet",
                 text: "Du hast eine Zahlung über 24,90 € an Bücherwurm Shop gesendet. Transaktionscode 7HX-20431. Der Betrag wird von deinem Bankkonto abgebucht.",
                 automated: true),
            mail("order", uid: 112, minutesAgo: 2010, now: now, from: MailAddress(name: "Bücherwurm Shop", address: "bestellung@buecherwurm.example.com"),
                 subject: "Deine Bestellung Nr. 48213 ist eingegangen",
                 text: "Danke für deine Bestellung!\n1 × „Die Sternenkarte“ (Taschenbuch), 24,90 €\nBezahlt mit Zahlfix. Wir schicken das Paket mit Paketblitz, sobald es bereit ist.",
                 automated: true),
            mail("paid", uid: 111, minutesAgo: 2880, now: now, from: MailAddress(name: "Familie Berger", address: "berger.familie@example.org"),
                 to: "nachhilfe@example.org", subject: "Re: Rechnung Nachhilfe Dezember",
                 text: "Hallo,\n\ndanke für die Rechnung – wir haben den Betrag heute überwiesen. Schöne Feiertage!\n\nSabine Berger"),
            mail("courses", uid: 110, minutesAgo: 3120, now: now, from: MailAddress(name: "Lernzentrum Beispiel", address: "info@lernzentrum.example.org"),
                 subject: "Neue Kurse ab Jänner – jetzt anmelden",
                 text: "Ab Jänner starten neue Lernkurse für Mathematik und Englisch. Frühbucher sparen bis 10. Jänner 15 %. Alle Termine finden Sie auf unserer Website.",
                 listID: "kurse.lernzentrum.example.org", automated: true),
            mail("dentist", uid: 109, minutesAgo: 3300, now: now, from: MailAddress(name: "Zahnarztpraxis Dr. Huber", address: "praxis@zahnarzt-huber.example.org"),
                 subject: "Erinnerung: Ihr Termin am Montag um 8:30",
                 text: "Guten Tag,\n\nwir erinnern Sie an Ihren Kontrolltermin am Montag um 8:30 Uhr in der Ordination Hauptstraße 12. Bitte sagen Sie spätestens 24 Stunden vorher ab, falls Sie nicht kommen können.\n\nIhre Zahnarztpraxis Dr. Huber",
                 automated: true),
            mail("shipped", uid: 108, minutesAgo: 3600, now: now,
                 from: MailAddress(name: "Paketblitz Sendungsverfolgung", address: "info@sendung.paketblitz.example.com"),
                 subject: "Deine Sendung von Bücherwurm Shop ist unterwegs",
                 text: "Deine Sendung 00340 4321 von Bücherwurm Shop ist unterwegs. Wir sagen dir am Vortag, wann sie kommt.", automated: true),
            mail("weekly", uid: 107, minutesAgo: 3900, now: now, from: seitenweise, subject: "Seitenweise Wochenpost: Neuerscheinungen im Jänner",
                 text: "Die Neuerscheinungen im Jänner, ein Interview mit einer Krimiautorin aus der Gegend und die nächsten Abende unseres Lesekreises.",
                 listID: seitenweiseList, automated: true),
            mail("social", uid: 106, minutesAgo: 4320, now: now, from: MailAddress(name: "Friendbook", address: "notify@social.example.net"),
                 subject: "Anna hat deinen Beitrag kommentiert",
                 text: "Anna: „Tolle Fotos vom Ausflug!“ – Antworte direkt in der App.", automated: true),
            mail("novak", uid: 105, minutesAgo: 4600, now: now, from: MailAddress(name: "Jana Novak", address: "j.novak@example.org"),
                 to: "nachhilfe@example.org", subject: "Englisch-Nachhilfe für Mia?",
                 text: "Hallo Alex,\n\nunsere Tochter Mia bräuchte ab Jänner Unterstützung in Englisch. Hättest du einmal pro Woche Zeit, am liebsten Dienstag oder Mittwoch am Nachmittag? Es eilt nicht.\n\nViele Grüße\nJana Novak"),
            mail("received", uid: 104, minutesAgo: 5000, now: now, from: zahlfix, subject: "Martin Roth hat dir 15,00 € gesendet",
                 text: "Martin Roth hat dir 15,00 € gesendet.\nNachricht: „Mein Anteil am Geschenk für Lena“\nDas Geld liegt in deinem Zahlfix-Konto.",
                 automated: true),
            mail("storage", uid: 103, minutesAgo: 6200, now: now, from: fruchtwerk, subject: "Dein Beleg von Fruchtwerk",
                 text: "Danke für deinen Kauf.\nFruchtwerk Speicher 50 GB (monatlich)\nBetrag: 0,99 €\nBestellnummer MXR4-1987", automated: true),
            mail("sale", uid: 102, minutesAgo: 7000, now: now, from: seitenweise, subject: "Nur bis Sonntag: 20 % auf alle Hörbücher",
                 text: "Nur bis Sonntag: 20 % auf alle Hörbücher im Shop, mit dem Code HOEREN20. Viel Spaß beim Hören!",
                 listID: seitenweiseList, automated: true),
            mail("signin", uid: 101, minutesAgo: 7800, now: now,
                 from: MailAddress(name: "Fruchtwerk-ID", address: "fruchtwerk-id@id.fruchtwerk.example.com"),
                 subject: "Neue Anmeldung bei deiner Fruchtwerk-ID",
                 text: "Deine Fruchtwerk-ID wurde zur Anmeldung auf einem neuen Gerät verwendet: Laptop, Wien. Warst du das nicht, ändere bitte sofort dein Passwort.",
                 automated: true)
        ]
    }

    /// Analyses for all mails except the two newest (shown as not sorted yet) and the one a
    /// rule ignores, each with its topic and sender; four carry a task suggestion. German, as the
    /// owner's setting is.
    public static func analyses(now: Date) -> [String: MailAnalysis] {
        let soon = day(2, now: now).iso
        let invoice = day(5, now: now)
        let friday = day(3, now: now).iso
        let at = now.addingTimeInterval(-60)
        func sorted(_ name: String, _ category: MailCategory, _ topic: MailTopic, _ sender: String, confidence: Double,
                    summary: String, reason: String, task: TaskSuggestion? = nil) -> MailAnalysis {
            MailAnalysis(key: key(name), category: category, confidence: confidence, summary: summary, reason: reason, task: task,
                         topic: topic, sender: sender, analyzedAt: at)
        }
        let list: [MailAnalysis] = [
            sorted("lesson", .important, .direct, "Petra Lang", confidence: 0.93,
                   summary: "Petra Lang möchte Jonas’ Mathe-Stunde von Donnerstag 16 Uhr auf Freitag zur gleichen Zeit verschieben; Montag ginge auch.",
                   reason: "Terminänderung aus deiner Nachhilfe für diese Woche – Petra wartet auf deine Antwort.",
                   task: TaskSuggestion(title: "Petra wegen Freitag 16 Uhr antworten", notes: "Vorschlag Freitag 16 Uhr, sonst Montag.",
                                        deadline: soon, powerHours: 0.25, why: "Ohne Antwort bleibt die Stunde am Donnerstag offen.")),
            sorted("request", .normal, .finance, "Zahlfix", confidence: 0.72,
                   summary: "Tobias Weber bittet über Zahlfix um 18,50 € für die Pizza vom Freitag.",
                   reason: "Zahlungsanforderung eines Freundes, ohne Frist.",
                   task: TaskSuggestion(title: "Tobias 18,50 € über Zahlfix zahlen", notes: "Pizza vom Freitag", powerHours: 0.25,
                                        why: "Die Anforderung bleibt offen, bis du zahlst.")),
            sorted("issue", .other, .info, "CodeHub", confidence: 0.81,
                   summary: "Neues Issue #42 im Projekt theo-demo: Absturz, wenn man die Einstellungen zweimal öffnet.",
                   reason: "Automatische Benachrichtigung ohne Frage an dich."),
            sorted("invoice", .important, .finance, "Stadtwerke", confidence: 0.96,
                   summary: "Stromrechnung Dezember über 84,20 €, zu überweisen bis \(invoice.german) (Verwendungszweck 2026-1184).",
                   reason: "Rechnung mit Zahlungsfrist – laut deinen Anweisungen immer wichtig.",
                   task: TaskSuggestion(title: "Stromrechnung bezahlen (84,20 €)", notes: "IBAN AT00 1234 0000 0000 0000, Verwendungszweck 2026-1184",
                                        deadline: invoice.iso, powerHours: 0.25, why: "Die Zahlung ist bis \(invoice.german) fällig.")),
            sorted("parcel", .normal, .orders, "Paketblitz", confidence: 0.74,
                   summary: "Dein Paket von Bücherwurm Shop kommt morgen zwischen 10 und 14 Uhr; sonst liegt es im Paketshop Lindengasse.",
                   reason: "Lieferinfo ohne nötige Aktion."),
            sorted("school", .important, .planning, "Volksschule Am Bach", confidence: 0.88,
                   summary: "Elternabend der 3b am Dienstag um 19 Uhr im Turnsaal; Themen sind Schikurs, Lesepass und Ausflüge.",
                   reason: "Termin der Schule – Mails der Schule sind für dich immer wichtig."),
            sorted("books", .other, .info, "Seitenweise", confidence: 0.94,
                   summary: "Lesetipps der Buchhandlung Seitenweise für den Winter.", reason: "Newsletter."),
            sorted("app", .other, .orders, "Fruchtwerk", confidence: 0.9,
                   summary: "Beleg über 4,99 € für die App Sternkarte Pro, bezahlt mit Zahlfix.", reason: "Kaufbeleg ohne Handlungsbedarf."),
            sorted("slides", .normal, .direct, "Lena Hofmann", confidence: 0.64,
                   summary: "Lena braucht bis Freitag Mittag deine drei Folien zu den Q1-Zahlen für das Review.",
                   reason: "Eine Kollegin bittet um Zuarbeit; bis Freitag ist noch Zeit.",
                   task: TaskSuggestion(title: "Q1-Folien für Lena fertigstellen und schicken", notes: "Drei Folien, bis Freitag 12 Uhr.",
                                        deadline: friday, powerHours: 2, why: "Lena baut am Nachmittag das Deck daraus.")),
            sorted("delivered", .normal, .orders, "Paketblitz", confidence: 0.8,
                   summary: "Dein Paket von Fruchtwerk wurde heute um 11:42 an der Haustür zugestellt.", reason: "Zustellbestätigung."),
            sorted("bank", .normal, .finance, "Beispielbank", confidence: 0.7,
                   summary: "Der Kontoauszug für November liegt im Online-Banking bereit.", reason: "Konto-Info ohne Handlungsbedarf."),
            sorted("invite", .normal, .planning, "Martin Roth", confidence: 0.67,
                   summary: "Martin lädt dich zur Teamplanung am Montag von 10 bis 11 Uhr ein (Raum 2.14 oder per Video).",
                   reason: "Kalendereinladung; zusagen geht direkt im Kalender."),
            sorted("sent", .other, .finance, "Zahlfix", confidence: 0.86,
                   summary: "Du hast 24,90 € an Bücherwurm Shop gezahlt; der Betrag wird vom Bankkonto abgebucht.", reason: "Zahlungsbeleg."),
            sorted("order", .normal, .orders, "Bücherwurm", confidence: 0.78,
                   summary: "Bestellung Nr. 48213 („Die Sternenkarte“, 24,90 €) ist eingegangen und kommt mit Paketblitz.",
                   reason: "Bestellbestätigung."),
            sorted("paid", .normal, .direct, "Familie Berger", confidence: 0.83,
                   summary: "Familie Berger hat die Nachhilfe-Rechnung für Dezember heute überwiesen.",
                   reason: "Info aus der Nachhilfe, nichts mehr zu tun."),
            sorted("courses", .other, .promotions, "Lernzentrum", confidence: 0.52,
                   summary: "Das Lernzentrum bewirbt neue Kurse ab Jänner; Frühbucher sparen bis 10. Jänner 15 %.",
                   reason: "Werbung – unsicher, ob sie für deine Nachhilfe zählt."),
            sorted("dentist", .normal, .planning, "Zahnarztpraxis Huber", confidence: 0.76,
                   summary: "Kontrolltermin am Montag um 8:30 Uhr in der Hauptstraße 12; absagen bis 24 Stunden vorher.",
                   reason: "Erinnerung an einen Termin, der schon steht."),
            sorted("shipped", .normal, .orders, "Paketblitz", confidence: 0.75,
                   summary: "Die Sendung von Bücherwurm Shop ist unterwegs; Paketblitz meldet sich am Vortag mit der Zeit.",
                   reason: "Versandinfo."),
            sorted("weekly", .other, .info, "Seitenweise", confidence: 0.92,
                   summary: "Neuerscheinungen im Jänner und ein Interview mit einer Krimiautorin.", reason: "Newsletter."),
            sorted("social", .other, .info, "Friendbook", confidence: 0.91,
                   summary: "Anna hat deinen Beitrag kommentiert.", reason: "Benachrichtigung eines sozialen Netzwerks."),
            sorted("novak", .normal, .direct, "Jana Novak", confidence: 0.61,
                   summary: "Jana Novak fragt, ob du Mia ab Jänner einmal pro Woche (Di oder Mi Nachmittag) in Englisch unterstützen kannst.",
                   reason: "Anfrage für die Nachhilfe; es eilt nicht."),
            sorted("received", .normal, .finance, "Zahlfix", confidence: 0.79,
                   summary: "Martin Roth hat dir 15,00 € als Anteil am Geschenk für Lena gesendet.", reason: "Zahlungseingang."),
            sorted("storage", .other, .orders, "Fruchtwerk", confidence: 0.9,
                   summary: "Beleg über 0,99 € für Fruchtwerk Speicher 50 GB (monatlich).", reason: "Kaufbeleg ohne Handlungsbedarf."),
            sorted("sale", .other, .promotions, "Seitenweise", confidence: 0.95,
                   summary: "Bis Sonntag 20 % auf alle Hörbücher mit dem Code HOEREN20.", reason: "Werbung."),
            sorted("signin", .normal, .info, "Fruchtwerk", confidence: 0.69,
                   summary: "Deine Fruchtwerk-ID wurde auf einem neuen Laptop in Wien angemeldet.",
                   reason: "Sicherheitshinweis; nur wichtig, wenn du es nicht warst.")
        ]
        return Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public static func rules(now: Date) -> [MailRule] {
        [
            MailRule(action: .ignore, matcher: .domain("shop.example.com"), now: now.addingTimeInterval(-12 * 86400)),
            MailRule(action: .important, matcher: .domain("schule.example.org"), now: now.addingTimeInterval(-9 * 86400)),
            MailRule(action: .noTasks, matcher: .sender("notifications@codehub.example.com"), now: now.addingTimeInterval(-6 * 86400))
        ]
    }

    /// One open question, about the learning centre's newsletter.
    public static func questions(now: Date) -> [MailQuestion] {
        let sender = MailMatcher.sender("info@lernzentrum.example.org")
        return [
            MailQuestion(id: "q-demo-courses", text: "Mails vom Lernzentrum (info@lernzentrum.example.org): Wie soll ich sie künftig einordnen?",
                         mailKey: key("courses"),
                         options: [MailQuestionOption(label: "Immer wichtig", effect: .rule(.important, sender)),
                                   MailQuestionOption(label: "Normal", effect: .rule(.normal, sender)),
                                   MailQuestionOption(label: "Ignorieren", effect: .rule(.ignore, sender))],
                         askedAt: now.addingTimeInterval(-3000 * 60))
        ]
    }

    public static func memory(now: Date) -> [MailMemoryItem] {
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
        return [
            MailMemoryItem(id: "demo-memory-1", kind: .correction, date: ago(4), from: "newsletter@seitenweise.example.net",
                           subject: "Adventkalender: Tür 12", aiCategory: .normal, ownerCategory: .other),
            MailMemoryItem(id: "demo-memory-2", kind: .taskDiscarded, date: ago(5), from: "noreply@paketblitz.example.com",
                           subject: "Paket unterwegs", suggested: TaskSuggestion(title: "Paket abholen"), text: "Keine Aktion nötig"),
            MailMemoryItem(id: "demo-memory-3", kind: .note, date: ago(6), from: "sekretariat@schule.example.org",
                           subject: "Schulfest im Juni", text: "Mails der Schule sind immer wichtig."),
            MailMemoryItem(id: "demo-memory-4", kind: .taskEdited, date: ago(7), from: "lena.hofmann@team.example.com",
                           subject: "Budget numbers", suggested: TaskSuggestion(title: "Lena antworten"),
                           final: TaskSuggestion(title: "Budgetzahlen für Lena zusammenstellen", powerHours: 1)),
            MailMemoryItem(id: "demo-memory-5", kind: .answer, date: ago(8),
                           text: "Newsletter der Buchhandlung: immer unter Andere."),
            // Three newsletters moved to Other: enough for the "Theo noticed" card in the shots.
            MailMemoryItem(id: "demo-memory-6", kind: .correction, date: ago(9), from: "newsletter@seitenweise.example.net",
                           subject: "Adventkalender: Tür 5", aiCategory: .normal, ownerCategory: .other),
            MailMemoryItem(id: "demo-memory-7", kind: .correction, date: ago(11), from: "newsletter@seitenweise.example.net",
                           subject: "Neu im Dezember", aiCategory: .normal, ownerCategory: .other),
            // A mail moved to another topic.
            MailMemoryItem(id: "demo-memory-8", kind: .correction, date: ago(10), from: "service@zahlfix.example.com",
                           subject: "Du hast Geld erhalten", aiTopic: .info, ownerTopic: .finance)
        ]
    }
}
