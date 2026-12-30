import Foundation

/// The Rekordbox window's texts (follow rekordbox spec § The window). Pure.
struct RekordboxReadout: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        case off, on, warning
    }

    struct Row: Equatable, Sendable {
        let title, bpm, key: String
        static let empty = Row(title: "—", bpm: "", key: "")
    }

    private(set) var input = "NO INPUT"
    private(set) var now = Row.empty
    private(set) var also = Row.empty
    /// Instead of the waveform; empty with one.
    private(set) var message = ""
    private(set) var messageDetail = ""
    private(set) var messageTone = Tone.off
    private(set) var countdownLabel = ""
    /// Seconds to count down; nil shows nothing.
    private(set) var seconds: Int?
    private(set) var line = ""
    private(set) var lineTone = Tone.on
    /// One per bar of the section, up to 32.
    private(set) var cells = 8
    private(set) var filled = 0.0
    private(set) var detail = ""
    private(set) var lamp = Tone.off
    private(set) var lampText = "NO INPUT"
    private(set) var look = "LOOK: NONE"
    private(set) var lookIsLit = false

    init(status: RekordboxFollowStatus, host: Double, lightsOn: Bool) {
        switch (status.phase, status.problem) {
        case (.off, _):
            self.setMessage("FOLLOW IS OFF", "TURN IT ON TO LISTEN TO REKORDBOX")
            self.line = "NOT FOLLOWING"
        case (.closed, _):
            self.setMessage("REKORDBOX ISN’T OPEN", "AMPX STARTS LISTENING WHEN IT OPENS")
            self.line = "WAITING FOR REKORDBOX"
        case (_, .noSound?):
            self.setMessage("NO SOUND FROM REKORDBOX YET", "PLAY A TRACK, OR ALLOW AMPX IN PRIVACY & SECURITY")
            self.line = "WAITING FOR SOUND"
        case let (_, problem?):
            self.setInput(status, host: host)
            self.setProblem(problem)
            self.setLook(.home, lightsOn: lightsOn)
        case (_, nil):
            self.setInput(status, host: host)
            self.setPhase(status, host: host)
            let place = status.now.map { LightsScene(deck: $0, beat: $0.grid?.beat(at: status.time(at: host)) ?? 0).look }
            if let look = status.frozenLook ?? place ?? (status.phase == .paused ? nil : .home) {
                self.setLook(look, lightsOn: lightsOn)
            }
        }
    }

    // MARK: - States

    private mutating func setInput(_ status: RekordboxFollowStatus, host: Double) {
        self.input = "INPUT  REKORDBOX \(status.version ?? "")".trimmingCharacters(in: .whitespaces)
        if let now = status.now {
            let bpm = now.grid?.localBPM(at: status.time(at: host)) ?? now.bpm
            self.now = Row(title: now.title, bpm: bpm.map { Self.bpm($0 * status.rate) } ?? "", key: now.camelot ?? "")
        }
        if let also = status.also {
            self.also = Row(title: also.title, bpm: also.bpm.map(Self.bpm) ?? "", key: also.camelot ?? "")
        }
    }

    private mutating func setProblem(_ problem: RekordboxFollowStatus.Problem) {
        self.line = "NO TRACK DATA"
        self.lineTone = .warning
        self.setLamp(.warning, "NO DATA")
        let noAccess = "AMPX CAN’T READ REKORDBOX’S TRACKS"
        switch problem {
        case .noFolder:
            self.setMessage(noAccess, "LIBRARY ▸ FOLDERS ▸ ALLOW ACCESS TO REKORDBOX ANALYSIS", .warning)
        case .noDatabase:
            self.setMessage(noAccess, "THIS BUILD HAS NO KEY, OR REKORDBOX CHANGED", .warning)
        case .noData, .noSound:
            self.setMessage("THIS TRACK CAN’T BE FOLLOWED", "STREAMED, OVER 30 MINUTES OR NOT ANALYZED", .warning)
            self.detail = "ANALYZE IT, THEN LOAD IT AGAIN"
            if self.now == .empty {
                self.now = Row(title: "Unknown track", bpm: "", key: "")
            }
        }
    }

    private mutating func setPhase(_ status: RekordboxFollowStatus, host: Double) {
        let time = status.time(at: host)
        let place = status.now.flatMap { Place(deck: $0, time: time, rate: status.rate) }
        switch status.phase {
        case .following:
            self.setLamp(.on, "ON THE BEAT")
            if let place, let bpm = status.now?.grid?.localBPM(at: time) {
                self.setPlace(place)
                self.line = "\(place.name) · BAR \(place.bar) OF \(place.bars)"
                self.detail = Self.pitch(bpm, rate: status.rate)
            }
        case .paused:
            self.setLamp(.off, "PAUSED")
            if let place {
                self.setPlace(place)
                self.line = "PAUSED IN \(place.name)"
                self.detail = "THE LIGHTS ARE FROZEN"
            } else {
                self.setMessage("REKORDBOX IS NOT PLAYING", "")
                self.line = "WAITING FOR A TRACK"
            }
        case .holding:
            self.setLamp(.warning, "HOLDING")
            self.line = "HOLDING THE LOOK"
            self.detail = status.also == nil ? "THE MATCH IS WEAK" : "TWO TRACKS ARE PLAYING"
        case .searching, .off, .closed:
            self.setLamp(.warning, "SEARCHING")
            self.line = "SEARCHING"
            self.detail = "USUALLY 2 TO 4 SECONDS"
            if status.now == nil {
                self.now = Row(title: "Finding the track…", bpm: "", key: "")
                self.setMessage("LISTENING TO REKORDBOX", Self.loaded(status.loaded), .on)
            }
        }
    }

    private mutating func setPlace(_ place: Place) {
        self.countdownLabel = place.next.map { "\($0) IN" } ?? "TRACK ENDS IN"
        self.seconds = place.seconds
        self.cells = min(place.bars, 32)
        self.filled = Double(place.bar * self.cells) / Double(place.bars)
    }

    private mutating func setMessage(_ text: String, _ detail: String, _ tone: Tone = .off) {
        (self.message, self.messageDetail, self.messageTone) = (text, detail, tone)
    }

    private mutating func setLamp(_ tone: Tone, _ text: String) {
        (self.lamp, self.lampText) = (tone, text)
    }

    private mutating func setLook(_ look: LightsLook, lightsOn: Bool) {
        let name = switch look {
        case .home: "HOME"
        case .groove: "GROOVE"
        case .build: "BUILD"
        case .drop: "DROP"
        case .dropB: "DROP B"
        case .breakdown: "BREAK"
        }
        self.look = "LOOK: \(name)"
        self.lookIsLit = lightsOn
    }

    // MARK: - Text

    private static func loaded(_ count: Int) -> String {
        switch count {
        case 0: "NO TRACKS ARE LOADED"
        case 1: "1 TRACK IS LOADED"
        default: "\(count) TRACKS ARE LOADED"
        }
    }

    private static func bpm(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private static func pitch(_ bpm: Double, rate: Double) -> String {
        let percent = String(format: "%.1f%%", abs(rate - 1) * 100)
        guard percent != "0.0%" else { return "PITCH \(percent) · \(self.bpm(bpm)) BPM" }
        return "PITCH \(rate > 1 ? "+" : "\u{2212}")\(percent) · \(self.bpm(bpm)) → \(self.bpm(bpm * rate)) BPM"
    }
}

extension RekordboxReadout {
    /// A stretch of a track between two of rekordbox's marks, in beats from the grid's first one.
    struct Section: Equatable, Sendable {
        let kind: RekordboxPhraseKind
        let start: Double
        let end: Double

        /// What the lights make of it.
        var name: String {
            switch LightsLook(self.kind) {
            case .drop, .dropB: "DROP"
            case .build: "BUILD"
            case .breakdown: "BREAK"
            case .groove, .home: "GROOVE"
            }
        }

        /// The whole track is one without rekordbox's marks.
        static func all(of deck: AutomixStatus.Deck) -> [Section] {
            guard let grid = deck.grid else { return [] }
            let phrases = deck.phrases?.phrases ?? []
            let end = deck.phrases.map { Double($0.endBeat - 1) } ?? grid.beat(at: deck.duration)
            var starts = phrases.map { ($0.kind, Double($0.beat - 1)) }
            if (starts.first?.1 ?? 1) > 0 {
                starts.insert((.other, 0), at: 0)
            }
            let ends = starts.dropFirst().map(\.1) + [end]
            return zip(starts, ends).map { Section(kind: $0.0, start: $0.1, end: max($1, $0.1)) }
        }
    }

    /// Where a track is.
    private struct Place {
        let name: String
        let bar, bars: Int
        /// The next section with another name; nil when the track ends first.
        let next: String?
        let seconds: Int

        init?(deck: AutomixStatus.Deck, time: Double, rate: Double) {
            let sections = Section.all(of: deck)
            guard let grid = deck.grid, !sections.isEmpty, rate > 0 else { return nil }
            let beat = grid.beat(at: time) + 1e-6
            let index = sections.lastIndex { $0.start <= beat } ?? 0
            let section = sections[index], name = section.name
            let next = sections[index...].first { $0.name != name }
            let end = next.map { grid.time(ofBeat: $0.start) } ?? deck.duration
            self.name = name
            self.bars = max(1, Int(((section.end - section.start) / 4).rounded(.up)))
            self.bar = min(max(Int((beat - section.start) / 4) + 1, 1), self.bars)
            self.next = next?.name
            self.seconds = max(0, Int(((end - time) / rate - 1e-6).rounded(.up)))
        }
    }
}
