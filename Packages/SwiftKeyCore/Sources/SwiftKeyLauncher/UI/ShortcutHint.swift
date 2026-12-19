import SwiftUI

public struct ShortcutHint: Hashable, Identifiable {
    public let keys: String
    public let action: String
    public var id: Self { self }
    public init(_ keys: String, _ action: String) { self.keys = keys; self.action = action }
}
