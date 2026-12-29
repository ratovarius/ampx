@testable import AmpX
import JavaScriptCore
import XCTest

final class EntheaBridgeJSTests: XCTestCase {
    func testSetTimelineNullResetsAudioSourceToWinamp() throws {
        let ctx = try Self.makeBridgeContext()
        ctx.evaluateScript("winampAudio.setTimeline({dur:120,drops:[8],sections:[{t:0,energy:1}]})")
        XCTAssertEqual(Self.string(ctx, "S.audio.source"), "file")

        ctx.evaluateScript("winampAudio.setTimeline(null)")
        XCTAssertEqual(
            Self.string(ctx, "S.audio.source"),
            "winamp",
            "clearing the timeline must restore the host analyser path"
        )
        XCTAssertEqual(Self.string(ctx, "String(S.timeline)"), "null")
    }

    func testPushRevertsAudioSourceToWinampWhenTimelineIsGone() throws {
        let ctx = try Self.makeBridgeContext()
        let blob = EntheaAudioPayloadCodec.encode(bins: [], left: [], right: [])
        ctx.evaluateScript("winampAudio.push('\(blob)',44100,true)")
        XCTAssertEqual(Self.string(ctx, "S.audio.source"), "winamp")
        XCTAssertEqual(Self.string(ctx, "String(!!AUDIO._winampShim)"), "true")

        ctx.evaluateScript("winampAudio.setTimeline({dur:120,drops:[8],sections:[]})")
        XCTAssertEqual(Self.string(ctx, "S.audio.source"), "file")

        // Leave source on "file" while dropping the map — the state a host
        // audio push must repair even if setTimeline(null) forgot to.
        ctx.evaluateScript("S.timeline = null")
        ctx.evaluateScript("winampAudio.push('\(blob)',44100,true)")
        XCTAssertEqual(
            Self.string(ctx, "S.audio.source"),
            "winamp",
            "push must revert to winamp when no native timeline is loaded"
        )
    }

    func testSetRenderPausedRestoresAudioOnWhenResuming() throws {
        let ctx = try Self.makeBridgeContext()
        let blob = EntheaAudioPayloadCodec.encode(bins: [], left: [], right: [])
        ctx.evaluateScript("winampAudio.push('\(blob)',44100,true)")
        XCTAssertEqual(Self.string(ctx, "String(!!S.audio.on)"), "true")

        ctx.evaluateScript("winampEnthea.setRenderPaused(true)")
        XCTAssertEqual(
            Self.string(ctx, "String(!!S.audio.on)"),
            "false",
            "pause must disable ENTHEA audio analysis"
        )

        ctx.evaluateScript("winampEnthea.setRenderPaused(false)")
        XCTAssertEqual(
            Self.string(ctx, "String(!!S.audio.on)"),
            "true",
            "resume must restore audio.on before the next push so updateAudio does not early-return"
        )
    }

    // MARK: - Drops and jumps

    func testNormalPlaybackFiresEveryDrop() throws {
        let page = try Self.makePage()
        for step in 0 ... 1700 {
            page.evaluateScript("play(\(Double(step) / 8))")
        }
        XCTAssertEqual(Self.string(page, "fired.join()"), "50,120,210")
        XCTAssertEqual(Self.string(page, "entered.join()"), "50,90,120,150,210")
    }

    func testAJumpAheadSkipsTheDropsInBetween() throws {
        let page = try Self.makePage()
        page.evaluateScript("play(10); play(200)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "")
        XCTAssertEqual(Self.string(page, "entered.join()"), "150", "only the section it is in")
        page.evaluateScript("for (let t = 200; t < 215; t += 0.125) play(t)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "210")
    }

    func testAJumpBackKeepsTheLaterDrops() throws {
        let page = try Self.makePage()
        page.evaluateScript("play(200); play(100)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "")
        page.evaluateScript("for (let t = 100; t < 215; t += 0.125) play(t)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "120,210")
    }

    func testAJumpOntoADropFiresIt() throws {
        let page = try Self.makePage()
        page.evaluateScript("play(10); play(120.1)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "120")
    }

    /// Paused, the page draws nothing and only hears the positions.
    func testDraggingSlowlyWhilePausedSkipsToo() throws {
        let page = try Self.makePage()
        page.evaluateScript("play(130); for (let t = 130; t > 100; t -= 0.2) winampAudio.setPosition(t, true)")
        page.evaluateScript("play(100)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "")
        page.evaluateScript("for (let t = 100; t < 200; t += 0.8) winampAudio.setPosition(t, true)")
        page.evaluateScript("play(200)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "")
    }

    func testATimelineThatArrivesLateSkipsWhatIsOver() throws {
        let page = try Self.makePage()
        page.evaluateScript("winampAudio.setTimeline(null); play(199.9); load(); play(200)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "")
        XCTAssertEqual(Self.string(page, "entered.join()"), "150")
    }

    func testTheNextTrackKeepsAllItsDrops() throws {
        let page = try Self.makePage()
        page.evaluateScript("play(300); fired = []; load(); for (let t = 0; t < 215; t += 0.125) play(t)")
        XCTAssertEqual(Self.string(page, "fired.join()"), "50,120,210")
    }

    /// The bridge with the page's own scheduler. `play` is a position and the frame after it.
    private static func makePage() throws -> JSContext {
        let context = try self.makeBridgeContext()
        let index = try self.bridgeURL().deletingLastPathComponent().appendingPathComponent("index.html")
        let page = try String(contentsOf: index, encoding: .utf8)
        let start = try XCTUnwrap(page.range(of: "function updateTimeline(a){")).lowerBound
        let end = try XCTUnwrap(page.range(of: "\n}", range: start ..< page.endIndex)).upperBound
        context.evaluateScript(String(page[start ..< end]))
        context.evaluateScript("""
        S.drop = true; S.journey = true;
        var fired = [], entered = [];
        function fireDrop() { fired.push(S.timeline.drops[S.timeline._di]); }
        function guidedSection(section) { entered.push(section.t); }
        function flashHint() {}
        function load() {
          winampAudio.setTimeline({ dur: 300, drops: [50, 120, 210], sections: [
            { t: 0, energy: 0 }, { t: 50, energy: 1 }, { t: 90, energy: 0 },
            { t: 120, energy: 1 }, { t: 150, energy: 0 }, { t: 210, energy: 1 } ] });
        }
        function play(t) { winampAudio.setPosition(t, false); updateTimeline({}); }
        load();
        """)
        XCTAssertNil(context.exception.map { "\($0)" })
        return context
    }

    private static func string(_ ctx: JSContext, _ expr: String) -> String {
        ctx.evaluateScript(expr)?.toString() ?? ""
    }

    private static func makeBridgeContext() throws -> JSContext {
        let ctx = JSContext()!
        ctx.evaluateScript(
            """
            var window = this;
            window.addEventListener = function () {};
            var document = {
              body: { classList: { add: function () {} } },
              getElementById: function () { return null; }
            };
            var AUDIO = {};
            var S = { audio: { on: false, source: "mic" }, flicker: false, timeline: null };
            """
        )
        if ctx.objectForKeyedSubscript("atob")?.isUndefined != false {
            let atob: @convention(block) (String) -> String = { b64 in
                guard let data = Data(base64Encoded: b64) else { return "" }
                return String(data: data, encoding: .isoLatin1) ?? ""
            }
            ctx.setObject(atob, forKeyedSubscript: "atob" as NSString)
        }

        let source = try String(contentsOf: Self.bridgeURL(), encoding: .utf8)
        ctx.evaluateScript(source)
        if let exception = ctx.exception {
            throw BridgeLoadError("bridge.js threw: \(exception)")
        }
        return ctx
    }

    private static func bridgeURL() throws -> URL {
        if let bundled = EntheaBundleLoader.directoryURL(in: .main)?
            .appendingPathComponent("bridge.js"),
           FileManager.default.fileExists(atPath: bundled.path)
        {
            return bundled
        }
        let fromSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Enthea/bridge.js")
        guard FileManager.default.fileExists(atPath: fromSource.path) else {
            throw BridgeLoadError("bridge.js not found")
        }
        return fromSource
    }
}

private struct BridgeLoadError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) {
        self.description = description
    }
}
