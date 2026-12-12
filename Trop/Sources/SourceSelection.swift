import Foundation

/// The catalogue order shared by Home, Search and playback. Never empty.
struct SourceSelection: Equatable {
    private(set) var enabled: Set<SourceID>
    private(set) var base: SourceID
    private(set) var only: SourceID
    var onlyOne: Bool

    init(enabled: Set<SourceID>, base: SourceID, only: SourceID, onlyOne: Bool) {
        self.enabled = enabled
        self.base = base
        self.only = only
        self.onlyOne = onlyOne
        if self.enabled.isEmpty { self.enabled = [base != .youtube ? base : .soundcloud] }
        repair()
    }

    var active: [SourceID] {
        onlyOne ? [only] : [base] + SourceID.allCases.filter { $0 != base && enabled.contains($0) }
    }

    mutating func setEnabled(_ id: SourceID, _ isOn: Bool) {
        if isOn { enabled.insert(id) }
        else if enabled.count > 1 { enabled.remove(id) }
        repair()
    }

    mutating func setBase(_ id: SourceID) {
        enabled.insert(id)
        base = id
    }

    mutating func setOnly(_ id: SourceID) {
        enabled.insert(id)
        only = id
    }

    private mutating func repair() {
        if !enabled.contains(base), let first = SourceID.allCases.first(where: enabled.contains) { base = first }
        if !enabled.contains(only) { only = base }
    }
}
