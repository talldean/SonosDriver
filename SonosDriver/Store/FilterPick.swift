import Foundation

/// The filter rows pick several at once (Dean, Dec 14). An empty set means All.
/// - Tapping All picks All alone (and does nothing when All is already on).
/// - Tapping another pill turns it on or off; All goes off while anything else is on.
/// - Turning the last one off, or turning every pill in the row on, goes back to All.
/// Within a row a Channel matches any picked pill; across rows it must match every row.
enum FilterPick {
    /// What the row holds after a tap. `item` nil means the All pill; `shown` is every pill in
    /// the row apart from All.
    static func tap<T: Hashable>(_ item: T?, picked: Set<T>, shown: [T]) -> Set<T> {
        guard let item else { return [] }
        var next = picked
        if next.contains(item) { next.remove(item) } else { next.insert(item) }
        if !shown.isEmpty, Set(shown).isSubset(of: next) { return [] }
        return next
    }

    /// What a row keeps when its pills change: picks no longer shown are dropped, and picks that
    /// cover every pill shown mean All (so All lights up, not every pill).
    static func keep<T: Hashable>(picked: Set<T>, shown: [T]) -> Set<T> {
        let kept = picked.intersection(shown)
        if !shown.isEmpty, Set(shown).isSubset(of: kept) { return [] }
        return kept
    }

    /// Stored as names joined with "|" (an older single name, or "All", still reads back).
    static func decode(_ text: String) -> Set<String> {
        Set(text.split(separator: "|").map(String.init).filter { !$0.isEmpty && $0 != "All" })
    }

    static func encode(_ names: Set<String>) -> String { names.sorted().joined(separator: "|") }

    static func sources(_ text: String) -> Set<SourceFilter> { Set(decode(text).compactMap(SourceFilter.init(rawValue:))) }
    static func kinds(_ text: String) -> Set<KindFilter> { Set(decode(text).compactMap(KindFilter.init(rawValue:))) }
}
