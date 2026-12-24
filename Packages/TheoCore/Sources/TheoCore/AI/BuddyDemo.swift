import Foundation

/// A made-up "Theo's take" for demo mode and the screenshots. It points at the refs it is
/// given (the demo tasks, whatever they are), so every chip opens a real task; the words stay
/// general enough to fit any of them.
public enum BuddyDemo {
    public static func report(now: Date, refs: [String]) -> BuddyReport {
        let pick = Picker(refs)
        return BuddyReport(
            headline: "Viel offen, aber gut machbar: drei Dinge haben diese Woche eine Frist, der Rest kann warten. Der Plan für heute ist etwas voll.",
            startHere: [
                BuddyItem(id: "start-1", title: "Mit der kleinen Frist anfangen",
                          detail: "Sie ist in ein paar Minuten erledigt und danach vom Tisch – ein guter Einstieg.", refs: pick(0)),
                BuddyItem(id: "start-2", title: "Danach die größte Aufgabe mit Frist",
                          detail: "Am besten am Vormittag in einem Block, solange du frisch bist.", refs: pick(1)),
                BuddyItem(id: "start-3", title: "Eine Antwort, auf die jemand wartet",
                          detail: "Kurz erledigt und es blockiert sonst andere.", refs: pick(2))
            ],
            watchOut: [
                BuddyItem(id: "watch-1", title: "Zwei Aufgaben sind überfällig",
                          detail: "Entweder heute einplanen oder bewusst ein neues Datum setzen.", refs: pick(3, 4)),
                BuddyItem(id: "watch-2", title: "Heute ist mehr geplant als an einem üblichen Tag",
                          detail: "Schieb eine Sache ohne Frist auf morgen, dann bleibt Luft.", refs: pick(5))
            ],
            themes: [
                BuddyTheme(id: "theme-1", name: "Arbeit", count: 8,
                           summary: "Vor allem Vorbereitung für das Review am Freitag.", refs: pick(1, 6)),
                BuddyTheme(id: "theme-2", name: "Nachhilfe", count: 5,
                           summary: "Termine und Abrechnung, nichts davon dringend.", refs: pick(2, 7)),
                BuddyTheme(id: "theme-3", name: "Haushalt & Rechnungen", count: 4,
                           summary: "Kleine Dinge, gut für eine halbe Stunde am Abend.", refs: pick(0, 8))
            ],
            tidyUp: [
                BuddyItem(id: "tidy-1", title: "Mögliches Doppel",
                          detail: "Diese beiden klingen nach derselben Sache – vielleicht zusammenlegen.", refs: pick(6, 7)),
                BuddyItem(id: "tidy-2", title: "Titel schärfen",
                          detail: "Ein konkreter erster Schritt im Titel macht den Anfang leichter.", refs: pick(8)),
                BuddyItem(id: "tidy-3", title: "In Schritte teilen",
                          detail: "Groß und schon länger offen: zwei, drei Schritte machen sie greifbar.", refs: pick(9))
            ],
            createdAt: now, taskCount: refs.count)
    }

    public static func answer(now: Date, refs: [String]) -> BuddyAnswer {
        BuddyAnswer(question: "Was soll ich heute zuerst machen?",
                    answer: "Fang mit der Aufgabe mit der nächsten Frist an – sie ist klein und danach erledigt. Nimm dir dann die größte offene Arbeit vor, solange du frisch bist, und lass den Rest für den Nachmittag.",
                    refs: Picker(refs)(0, 1), createdAt: now)
    }

    /// The refs at some places of the list (wrapping around), each once; none for no refs.
    struct Picker {
        let refs: [String]

        init(_ refs: [String]) { self.refs = refs }

        func callAsFunction(_ places: Int...) -> [String] {
            guard !refs.isEmpty else { return [] }
            var result: [String] = []
            for place in places {
                let ref = refs[place % refs.count]
                if !result.contains(ref) { result.append(ref) }
            }
            return result
        }
    }
}
