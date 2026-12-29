import Foundation

/// A MessagePack value, with only what rekordbox's `.3EX` files hold.
enum MessagePackValue {
    case number(Double)
    case text(String)
    case array([MessagePackValue])
    case map([(key: MessagePackValue, value: MessagePackValue)])
    /// nil, a bool or binary data.
    case other

    subscript(key: String) -> MessagePackValue? {
        guard case let .map(entries) = self else { return nil }
        return entries.first { if case .text(key) = $0.key { true } else { false } }?.value
    }
}

/// Reads one MessagePack value. nil when the data ends early, nests over 16 levels or has a type not listed above.
/// A claimed count is never trusted: items are read until the data ends.
struct MessagePackReader {
    private static let maxDepth = 16

    private let bytes: [UInt8]
    private var offset = 0

    static func value(in data: Data) -> MessagePackValue? {
        var reader = MessagePackReader(bytes: [UInt8](data))
        return reader.next(depth: 0)
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private mutating func next(depth: Int) -> MessagePackValue? {
        guard depth <= Self.maxDepth, let type = self.integer(1) else { return nil }
        switch type {
        case 0x00 ... 0x7F: return .number(Double(type))
        case 0x80 ... 0x8F: return self.map(count: type & 0x0F, depth: depth)
        case 0x90 ... 0x9F: return self.array(count: type & 0x0F, depth: depth)
        case 0xA0 ... 0xBF: return self.text(length: type & 0x1F)
        case 0xC0, 0xC2, 0xC3: return .other
        case 0xC4 ... 0xC6: return self.integer(1 << (type - 0xC4)).flatMap { self.take($0) }.map { _ in .other }
        case 0xCA: return self.integer(4).map { .number(Double(Float(bitPattern: UInt32($0)))) }
        case 0xCB: return self.integer(8).map { .number(Double(bitPattern: $0)) }
        case 0xCC ... 0xCF: return self.integer(1 << (type - 0xCC)).map { .number(Double($0)) }
        case 0xD0: return self.integer(1).map { .number(Double(Int8(truncatingIfNeeded: $0))) }
        case 0xD1: return self.integer(2).map { .number(Double(Int16(truncatingIfNeeded: $0))) }
        case 0xD2: return self.integer(4).map { .number(Double(Int32(truncatingIfNeeded: $0))) }
        case 0xD3: return self.integer(8).map { .number(Double(Int64(bitPattern: $0))) }
        case 0xD9 ... 0xDB: return self.integer(1 << (type - 0xD9)).flatMap { self.text(length: $0) }
        case 0xDC, 0xDD: return self.integer(type == 0xDC ? 2 : 4).flatMap { self.array(count: $0, depth: depth) }
        case 0xDE, 0xDF: return self.integer(type == 0xDE ? 2 : 4).flatMap { self.map(count: $0, depth: depth) }
        case 0xE0 ... 0xFF: return .number(Double(Int8(truncatingIfNeeded: type)))
        default: return nil
        }
    }

    private mutating func array(count: UInt64, depth: Int) -> MessagePackValue? {
        var items: [MessagePackValue] = []
        for _ in 0 ..< count {
            guard let item = self.next(depth: depth + 1) else { return nil }
            items.append(item)
        }
        return .array(items)
    }

    private mutating func map(count: UInt64, depth: Int) -> MessagePackValue? {
        var entries: [(key: MessagePackValue, value: MessagePackValue)] = []
        for _ in 0 ..< count {
            guard let key = self.next(depth: depth + 1), let value = self.next(depth: depth + 1) else { return nil }
            entries.append((key, value))
        }
        return .map(entries)
    }

    private mutating func text(length: UInt64) -> MessagePackValue? {
        self.take(length).flatMap { String(bytes: $0, encoding: .utf8) }.map(MessagePackValue.text)
    }

    /// A big-endian number of `size` bytes.
    private mutating func integer(_ size: UInt64) -> UInt64? {
        self.take(size)?.reduce(0) { $0 << 8 | UInt64($1) }
    }

    private mutating func take(_ count: UInt64) -> ArraySlice<UInt8>? {
        guard count <= self.bytes.count - self.offset else { return nil }
        defer { self.offset += Int(count) }
        return self.bytes[self.offset ..< self.offset + Int(count)]
    }
}
