import Foundation

/// How a rehearsed transition went, stored on its incoming track (Rehearse Transitions spec § Marks).
enum PairMark: String, Codable, Sendable {
    case good
    case practise
}
