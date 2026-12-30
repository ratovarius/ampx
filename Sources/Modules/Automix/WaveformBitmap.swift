import AppKit

/// Pixel columns drawn as one image. As shapes, the Automix window's thousands of columns a frame cost several times more.
struct WaveformBitmap {
    let frame: CGRect
    let scale: CGFloat
    private let columns: Int
    private let rows: Int
    /// Each column is contiguous, so filling part of one is a single memory fill.
    private var pixels: Data

    init(frame: CGRect, scale: CGFloat) {
        self.frame = frame
        self.scale = scale
        self.columns = Int(frame.width * scale)
        self.rows = Int(frame.height * scale)
        self.pixels = Data(count: self.columns * self.rows * 4)
    }

    static func pixel(_ color: NSColor) -> UInt32 {
        guard let color = color.usingColorSpace(.sRGB) else { return 0 }
        func byte(_ value: CGFloat) -> UInt32 {
            UInt32((min(max(value, 0), 1) * 255).rounded())
        }
        let alpha = color.alphaComponent
        return byte(alpha) << 24 | byte(color.redComponent * alpha) << 16 | byte(color.greenComponent * alpha) << 8
            | byte(color.blueComponent * alpha)
    }

    /// Columns count from the left and rows from the top. What is outside is left out.
    mutating func fill(column: Int, rows: Range<Int>, with pixel: UInt32) {
        let rows = rows.clamped(to: 0 ..< self.rows)
        guard (0 ..< self.columns).contains(column), !rows.isEmpty else { return }
        // The image's last line is drawn at the lowest x.
        let start = (self.columns - 1 - column) * self.rows + rows.lowerBound
        self.pixels.withUnsafeMutableBytes { bytes in
            bytes.bindMemory(to: UInt32.self)[start ..< start + rows.count].update(repeating: pixel)
        }
    }

    func draw(in context: CGContext) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = CGDataProvider(data: self.pixels as CFData),
              let image = CGImage(
                  width: self.rows, height: self.columns, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: self.rows * 4, space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little),
                  provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { return }
        context.saveGState()
        // Swaps x and y.
        context.concatenate(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0))
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: self.frame.minY, y: self.frame.minX, width: self.frame.height, height: self.frame.width))
        context.restoreGState()
    }
}
