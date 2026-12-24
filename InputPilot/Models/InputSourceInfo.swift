import Foundation

struct InputSourceInfo: Identifiable, Equatable {
    let id: String
    let name: String
    let isSelectable: Bool

    /// An empty ID means "none", like nil.
    static func normalizedId(_ id: String?) -> String? {
        id?.isEmpty == false ? id : nil
    }
}
