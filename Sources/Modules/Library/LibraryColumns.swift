import CoreGraphics

/// Track-table columns (Library Module spec § Layout). Display order is `allCases` order.
enum LibraryColumn: String, CaseIterable, Codable, Sendable {
    case number, artist, title, rating, genre, time, bpm, key, camelot, kbps, format
    case label, remixer, composer, grouping, mix

    /// rekordbox text columns, hidden by default.
    static let textColumns: Set<LibraryColumn> = [.label, .remixer, .composer, .grouping, .mix]

    var title: String {
        switch self {
        case .number: "#"
        case .artist: "ARTIST"
        case .title: "TITLE"
        case .rating: "RATING"
        case .genre: "GENRE"
        case .time: "TIME"
        case .bpm: "BPM"
        case .key: "KEY"
        case .camelot: "CAMELOT"
        case .kbps: "KBPS"
        case .format: "FORMAT"
        case .label: "LABEL"
        case .remixer: "REMIXER"
        case .composer: "COMPOSER"
        case .grouping: "GROUPING"
        case .mix: "MIX"
        }
    }

    var minimumWidth: CGFloat {
        switch self {
        case .number: 36
        case .artist: 100
        case .title: 138
        case .rating: 82
        case .genre: 84
        case .time: 52
        case .bpm: 48
        case .key: 46
        case .camelot: 74
        case .kbps: 54
        case .format: 62
        case .label, .remixer, .composer, .grouping, .mix: 82
        }
    }

    /// Share of the width left over after minimums; only text columns grow.
    var weight: CGFloat {
        switch self {
        case .artist: 3
        case .title: 4
        case .genre: 2
        case .label, .remixer, .composer, .grouping, .mix: 1
        default: 0
        }
    }

    /// Columns that make way in a narrow table, the first to go first. ARTIST and TITLE always stay.
    /// CAMELOT goes before the text columns, which only show when turned on by hand.
    static let narrowingOrder: [LibraryColumn] = [
        .format, .kbps, .key, .genre, .time, .camelot, .mix, .grouping, .composer, .remixer, .label, .number, .bpm, .rating,
    ]

    var isRightAligned: Bool {
        switch self {
        case .number, .time, .bpm, .kbps: true
        default: false
        }
    }

    var sortColumn: LibrarySortColumn? {
        switch self {
        case .number, .format: nil
        case .artist: .artist
        case .title: .title
        case .rating: .rating
        case .genre: .genre
        case .time: .duration
        case .bpm: .bpm
        case .key: .musicalKey
        case .camelot: .camelotKey
        case .label: .label
        case .remixer: .remixer
        case .composer: .composer
        case .grouping: .grouping
        case .mix: .mix
        case .kbps: .bitrate
        }
    }

    var isHideable: Bool {
        self != .title
    }

    static func column(for sort: LibrarySortColumn) -> LibraryColumn? {
        self.allCases.first { $0.sortColumn == sort }
    }
}

struct LibraryColumnSet: Codable, Equatable, Sendable {
    private(set) var visible: [LibraryColumn]

    static let `default` = LibraryColumnSet(
        visible: LibraryColumn.allCases.filter { $0 != .number && !LibraryColumn.textColumns.contains($0) }
    )

    /// Shows or hides `column`, keeping display order; TITLE is always visible.
    mutating func toggle(_ column: LibraryColumn) {
        guard column.isHideable else { return }
        var set = Set(self.visible)
        if set.contains(column) {
            set.remove(column)
        } else {
            set.insert(column)
        }
        self.visible = LibraryColumn.allCases.filter(set.contains)
    }

    /// The visible columns that fit `width` at their minimums.
    private func fitting(_ width: CGFloat) -> [LibraryColumn] {
        var columns = self.visible
        for column in LibraryColumn.narrowingOrder where columns.reduce(0, { $0 + $1.minimumWidth }) > width {
            columns.removeAll { $0 == column }
        }
        return columns
    }

    /// Column x-extents (height 0) filling `width`: minimums first, spare width by weight. A narrow table hides
    /// its least important columns; ARTIST and TITLE shrink in proportion when even they do not fit.
    func frames(width: CGFloat) -> [(LibraryColumn, CGRect)] {
        let columns = self.fitting(width)
        let minimums = columns.reduce(0) { $0 + $1.minimumWidth }
        let widths: [CGFloat]
        if width <= minimums {
            let factor = minimums > 0 ? width / minimums : 0
            widths = columns.map { $0.minimumWidth * factor }
        } else {
            let totalWeight = columns.reduce(0) { $0 + $1.weight }
            let spare = width - minimums
            widths = columns.map { column in
                column.minimumWidth + (totalWeight > 0 ? spare * column.weight / totalWeight : 0)
            }
        }
        var x: CGFloat = 0
        return zip(columns, widths).map { column, columnWidth in
            defer { x += columnWidth }
            return (column, CGRect(x: x, y: 0, width: columnWidth, height: 0))
        }
    }
}

extension LibraryColumnSet {
    private enum CodingKeys: String, CodingKey {
        case visible, version
    }

    /// Version 2 (the first with a `version`) added CAMELOT, version 3 RATING. A set saved before a column existed
    /// gains it in display order, once.
    private static let currentVersion = 3

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var visible = try Set(container.decode([LibraryColumn].self, forKey: .visible))
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        if version < 2 {
            visible.insert(.camelot)
        }
        if version < 3 {
            visible.insert(.rating)
        }
        self.init(visible: LibraryColumn.allCases.filter(visible.contains))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.visible, forKey: .visible)
        try container.encode(Self.currentVersion, forKey: .version)
    }
}
