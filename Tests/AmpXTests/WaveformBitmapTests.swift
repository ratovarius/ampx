@testable import AmpX
import AppKit
import XCTest

@MainActor
final class WaveformBitmapTests: XCTestCase {
    private final class BitmapView: AmpXDrawingView {
        var bitmap: WaveformBitmap?

        override func draw(_: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            self.bitmap?.draw(in: context)
        }
    }

    /// Columns count from the left and rows from the top, in pixels of the bitmap's own rectangle.
    func testColumnsLandInPlace() throws {
        var bitmap = WaveformBitmap(frame: CGRect(x: 4, y: 6, width: 20, height: 10), scale: 2)
        bitmap.fill(column: 8, rows: 2 ..< 6, with: WaveformBitmap.pixel(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)))
        bitmap.fill(column: 30, rows: -5 ..< 400, with: WaveformBitmap.pixel(NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 0.5)))
        bitmap.fill(column: 40, rows: 0 ..< 20, with: 0xFFFF_FFFF)
        bitmap.fill(column: -1, rows: 0 ..< 20, with: 0xFFFF_FFFF)

        let view = BitmapView(skin: ClassicModernSkin())
        view.bitmap = bitmap
        view.frame = CGRect(x: 0, y: 0, width: 40, height: 30)
        let image = try XCTUnwrap(NSBitmapImageRep(data: AmpXCompactCaptureSupport.capture(view, scale: 2)))
        var painted: [String: Int] = [:]
        for x in 0 ..< image.pixelsWide {
            for y in 0 ..< image.pixelsHigh {
                guard let color = image.colorAt(x: x, y: y), color.alphaComponent > 0.01 else { continue }
                if color.redComponent > 0.8 {
                    XCTAssertEqual(x, 16)
                    XCTAssertTrue((14 ..< 18).contains(y), "\(y)")
                    XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.02)
                    painted["red", default: 0] += 1
                } else {
                    XCTAssertEqual(x, 38)
                    XCTAssertTrue((12 ..< 32).contains(y), "\(y)")
                    XCTAssertEqual(color.alphaComponent, 0.5, accuracy: 0.02)
                    painted["blue", default: 0] += 1
                }
            }
        }
        XCTAssertEqual(painted, ["red": 4, "blue": 20])
    }
}
