import AppKit

struct HelpAnswer {
    let question: String
    let answer: String

    static let problems = [
        HelpAnswer(
            question: "A file doesn’t play",
            answer: "Check that it is an MP3, FLAC, WAV, AIFF, M4A, Opus or Ogg Vorbis file."
        ),
        HelpAnswer(
            question: "A file can’t be opened",
            answer: "macOS asks before an app reads your files. Add the file or its folder again with ADD FILES… or ADD FOLDER…, "
                + "and AmpX gets access."
        ),
        HelpAnswer(
            question: "I can’t find a window",
            answer: "Press EQ, PL, LIB or automix on the Player, or choose Window ▸ Show All Windows."
        ),
        HelpAnswer(
            question: "The keyboard types instead of playing",
            answer: "The Library’s search box has the keyboard. Click the Player or the Playlist first."
        ),
        HelpAnswer(
            question: "Tracks in the Library are marked missing",
            answer: "Their drive or folder can’t be reached. Connect the drive, or choose FOLDERS ▸ your folder ▸ Relocate… "
                + "if you moved it."
        ),
        HelpAnswer(
            question: "Automix still asks for rekordbox data",
            answer: "The export has to list files that are in your Library folders. Add the folder those files are in, "
                + "or export again from rekordbox. If FOLDERS has Sync with rekordbox…, turn it on: it needs no export."
        ),
        HelpAnswer(
            question: "Automix says VOCALS OVERLAP",
            answer: "Both tracks sing during the mix, and there was no better place for it. Try fewer bars or another track."
        ),
        HelpAnswer(
            question: "The Rekordbox window finds no track",
            answer: "Turn on Playback ▸ Follow rekordbox and play a file that rekordbox has analyzed. Streamed tracks and files over "
                + "30 minutes can’t be followed. If AmpX hears nothing, allow it to record system audio in System Settings ▸ "
                + "Privacy & Security. If it can’t read the tracks, choose FOLDERS ▸ Allow Access to rekordbox Analysis… in the Library."
        ),
    ]

    /// Automix's orange messages, by the words they have in common.
    static let automixMessages = [
        HelpAnswer(
            question: "NOT IN THE LIBRARY", answer: "AmpX only knows the beats of tracks in the Library. Add the track’s folder there."
        ),
        HelpAnswer(
            question: "MARKED MISSING", answer: "The file or its folder can’t be reached. Connect the drive, or relocate the folder."
        ),
        HelpAnswer(
            question: "HAS NO BEAT GRID",
            answer: "rekordbox hasn’t analyzed the track, or AmpX hasn’t read it yet. Analyze it, then export again if you use exports."
        ),
        HelpAnswer(question: "CHANGES TEMPO", answer: "Its speed varies too much to match. Nothing to do."),
        HelpAnswer(
            question: "IS A DJ SET", answer: "Its genre is Sets & Mixes, or it lasts over 30 minutes. Correct the genre if it is wrong."
        ),
        HelpAnswer(question: "TEMPO TOO FAR", answer: "The two tracks are more than 6% apart. Put one with a speed in between."),
        HelpAnswer(question: "IS TOO SHORT", answer: "There is no room for a blend. Try fewer bars."),
        HelpAnswer(
            question: "TOO LATE FOR 16 BARS", answer: "You skipped past the point where the mix starts. The next mix will be fine."
        ),
    ]
}

/// Problems: questions that open to their answers.
final class HelpProblemsView: HelpChapterView {
    private static let well = CGRect(x: 0, y: 0, width: 770, height: 586)

    let questions: [HelpQuestionView]
    let scrollView = NSScrollView()
    let scrollbar: AmpXScrollbar
    private let list: HelpAnswerList

    override init(skin: any AmpXSkin) {
        self.questions = HelpAnswer.problems.map { HelpQuestionView($0, skin: skin, color: skin.green) }
            + HelpAnswer.automixMessages.map { HelpQuestionView($0, skin: skin, color: skin.orange) }
        self.scrollbar = AmpXScrollbar(skin: skin)
        self.list = HelpAnswerList(questions: self.questions, skin: skin)
        super.init(skin: skin)
        self.scrollbar.frame = CGRect(x: 748, y: 2, width: 20, height: 582)
        self.scrollbar.fixedThumbLength = AmpXMetrics.playlistScrollbarThumbLength
        self.scrollbar.onScroll = { [weak self] in self?.scroll(to: $0) }
        self.scrollView.frame = CGRect(x: 2, y: 2, width: 744, height: 582)
        self.scrollView.drawsBackground = false
        self.scrollView.verticalScrollElasticity = .none
        self.scrollView.documentView = self.list
        self.scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(self.updateScrollbar), name: NSView.boundsDidChangeNotification, object: self.scrollView.contentView
        )
        for question in self.questions {
            question.onToggle = { [weak self, weak question] in
                self?.list.arrange()
                self?.updateScrollbar()
                question?.showWhole()
            }
        }
        self.addSubview(self.scrollView)
        self.addSubview(self.scrollbar)
        self.updateScrollbar()
    }

    private var viewport: CGFloat {
        self.scrollView.contentView.bounds.height
    }

    private func scroll(to offset: CGFloat) {
        let offset = min(max(offset, 0), max(self.list.frame.height - self.viewport, 0))
        self.scrollView.contentView.scroll(to: CGPoint(x: 0, y: offset))
        self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
        self.updateScrollbar()
    }

    @objc private func updateScrollbar() {
        self.scrollbar.contentLength = self.list.frame.height
        self.scrollbar.viewportLength = self.viewport
        self.scrollbar.offset = self.scrollView.documentVisibleRect.minY
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        let offset = self.scrollView.documentVisibleRect.minY
        switch event.keyCode {
        case 126: self.scroll(to: offset - 40)
        case 125: self.scroll(to: offset + 40)
        case 116: self.scroll(to: offset - self.viewport)
        case 121: self.scroll(to: offset + self.viewport)
        case 115: self.scroll(to: 0)
        case 119: self.scroll(to: self.list.frame.height)
        default: return false
        }
        return true
    }

    override var focusViews: [NSView] {
        self.questions
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        self.skin.displayWell(Self.well, in: context, backingScale: self.window?.backingScaleFactor ?? 2)
    }
}

/// The questions one below the other, each with a line under it.
private final class HelpAnswerList: AmpXDrawingView {
    private let questions: [HelpQuestionView]
    private let messages: HelpText

    init(questions: [HelpQuestionView], skin: any AmpXSkin) {
        self.questions = questions
        self.messages = HelpText(
            "Orange messages in Automix. The mix will be a plain 6-second crossfade, because a track…", skin: skin, weight: .semibold
        )
        super.init(skin: skin)
        self.addSubview(self.messages)
        for question in questions {
            self.addSubview(question)
            self.addSubview(question.text)
        }
        self.arrange()
    }

    func arrange() {
        var y: CGFloat = 4
        for (index, question) in self.questions.enumerated() {
            if index == HelpAnswer.problems.count {
                self.messages.place(x: 14, y: y + 16, width: 716)
                y = self.messages.frame.maxY + 4
            }
            question.frame = CGRect(x: 14, y: y, width: 716, height: 38)
            y = question.frame.maxY
            question.text.place(x: 34, y: y, width: 600)
            if question.isOpen {
                y = question.text.frame.maxY + 11
            }
        }
        self.frame.size = CGSize(width: 744, height: y + 8)
        self.needsDisplay = true
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(self.skin.textDim.withAlphaComponent(0.22).cgColor)
        for question in self.questions {
            let y = question.isOpen ? question.text.frame.maxY + 10 : question.frame.maxY - 1
            context.fill(CGRect(x: 14, y: y, width: 716, height: 1))
        }
    }
}

/// A question to click, with its answer in `text`.
final class HelpQuestionView: AmpXControlView {
    let text: HelpText
    var onToggle: (() -> Void)?
    private let question: String
    private let color: NSColor

    private(set) var isOpen = false {
        didSet {
            self.text.isHidden = !self.isOpen
            self.setAccessibilityValue(self.isOpen)
            self.needsDisplay = true
        }
    }

    init(_ answer: HelpAnswer, skin: any AmpXSkin, color: NSColor) {
        self.question = answer.question
        self.color = color
        self.text = HelpText(answer.answer, skin: skin)
        super.init(skin: skin)
        self.text.isHidden = true
        self.confinesHitTestingToBounds = true
        self.focusRingInset = 2
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.disclosureTriangle)
        self.setAccessibilityLabel(answer.question)
        self.setAccessibilityValue(false)
    }

    private func toggle() {
        self.isOpen.toggle()
        self.onToggle?()
    }

    /// Scrolls the question, with its answer when open, into view.
    func showWhole() {
        self.superview?.scrollToVisible(self.isOpen ? self.frame.union(self.text.frame) : self.frame)
    }

    override func mouseDown(with _: NSEvent) {
        self.toggle()
    }

    override func accessibilityPerformPress() -> Bool {
        self.toggle()
        return true
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            self.showWhole()
        }
        return became
    }

    override func draw(_: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        AmpXLabel(text: self.isOpen ? "−" : "+", color: self.skin.textDim, fontSize: 14)
            .draw(x: 0, baseline: 24, context: context, skin: self.skin)
        AmpXLabel(text: self.question, color: self.isHovered ? self.skin.text : self.color, fontSize: 14)
            .draw(x: 20, baseline: 24, context: context, skin: self.skin)
        self.drawFocusRing(in: context, backingScale: self.window?.backingScaleFactor ?? 2)
    }
}
