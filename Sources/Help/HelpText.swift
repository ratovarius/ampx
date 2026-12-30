import AppKit

/// Wrapping text in the skin's font.
final class HelpText: NSTextField {
    private let skin: any AmpXSkin
    private let size: CGFloat
    private let weight: NSFont.Weight

    var color: NSColor {
        didSet { self.show(self.stringValue) }
    }

    init(_ text: String = "", skin: any AmpXSkin, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor? = nil) {
        self.skin = skin
        self.size = size
        self.weight = weight
        self.color = color ?? skin.text
        super.init(frame: .zero)
        self.isEditable = false
        self.isSelectable = false
        self.isBordered = false
        self.drawsBackground = false
        self.maximumNumberOfLines = 0
        self.lineBreakMode = .byWordWrapping
        self.show(text)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(_ text: String) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = (self.size * 1.45).rounded()
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
        self.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: self.skin.font(size: self.size, weight: self.weight),
            .foregroundColor: self.color,
            .paragraphStyle: paragraph,
        ])
    }

    func height(width: CGFloat) -> CGFloat {
        ceil(self.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 0)
    }

    /// Places the text's top left corner and grows down as far as the text needs.
    func place(x: CGFloat, y: CGFloat, width: CGFloat) {
        self.frame = CGRect(x: x, y: y, width: width, height: self.height(width: width))
    }
}
