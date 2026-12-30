@testable import AmpX
import XCTest

/// Between the Playlist and the Library spec § Same song. Pairs from a real collection.
final class SongIdentityTests: XCTestCase {
    private typealias Song = (artist: String, title: String)

    private func assertSame(_ expected: Bool, _ a: Song, _ b: Song, line: UInt = #line) {
        let first = SongIdentity(title: a.title, artist: a.artist), second = SongIdentity(title: b.title, artist: b.artist)
        XCTAssertEqual(first.isSameSong(as: second), expected, "\(a) and \(b)", line: line)
        XCTAssertEqual(second.isSameSong(as: first), expected, "\(b) and \(a)", line: line)
        XCTAssertEqual(first.isSameSong(title: b.title, artist: b.artist), expected, "\(a) and \(b), quickly", line: line)
        XCTAssertEqual(second.isSameSong(title: a.title, artist: a.artist), expected, "\(b) and \(a), quickly", line: line)
    }

    func testVersionsOfOneSong() {
        self.assertSame(true, ("Astrix", "Techno Widows"), ("Astrix", "Techno Widows (Sonic Species Remix)"))
        self.assertSame(true, ("MALUGI", "Be The Only"), ("Hustler", "Malugi & Interplanetary Criminal - Be The Only"))
        self.assertSame(true, ("DJ Rolando", "Jaguar (Jeff Mills Remix)"), ("Dj Rolando", "Dj Rolando - Jaguar (original mix)"))
        self.assertSame(true, ("Visage", "Fade to grey"), ("Visage", "Fade To Grey - Extended Mix"))
        self.assertSame(true, ("Crusy", "New Life  (feat. Lubó)"), ("CRUSY", "New Life [Extended Mix]"))
        self.assertSame(true, ("Beyoncé", "Déjà Vu"), ("Beyonce", "Deja Vu"))
        self.assertSame(true, ("UR", "hi tech jazz"), ("UR", "Hi-Tech Jazz"))
    }

    func testWithoutAnyArtistTheTitleIsEnough() {
        self.assertSame(true, ("", "nf rvnz edit"), ("Unknown Artist", "nf rvnz edit [DP Master]"))
        self.assertSame(false, ("", "Insomnia"), ("Faithless", "Insomnia"))
    }

    func testDifferentSongs() {
        self.assertSame(false, ("Faithless", "Insomnia"), ("Karretero", "Insomnia"))
        self.assertSame(false, ("", "Nu - Past 1644 Master"), ("", "Nu - Drug 1644 Master"))
        self.assertSame(false, ("Astrix", "Poison"), ("Astrix", "Sapana"))
        self.assertSame(false, ("Astrix", "Sapana - Extended Mix"), ("Astrix", "Poison - Extended Mix"))
    }

    func testATitleThatIsOnlyAVersion() {
        self.assertSame(false, ("Banause", "Radio Edit"), ("Lisandro", "Radio Edit"))
        self.assertSame(false, ("A", "(Intro)"), ("B", "(Intro)"))
        self.assertSame(false, ("", ""), ("", ""))
    }
}
