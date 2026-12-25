extension HomebrewManagerViewModel {
    /// List state of one tab.
    struct TabState {
        private var selections: [Tab: Set<String>] = [:]

        subscript(tab: Tab) -> Set<String> {
            get { selections[tab] ?? [] }
            set { selections[tab] = newValue }
        }

        func isSelected(_ id: String, in tab: Tab) -> Bool {
            self[tab].contains(id)
        }

        func count(in tab: Tab) -> Int {
            self[tab].count
        }

        mutating func toggle(_ id: String, in tab: Tab) {
            if self[tab].contains(id) {
                self[tab].remove(id)
            } else {
                self[tab].insert(id)
            }
        }

        mutating func union<S: Sequence>(_ ids: S, in tab: Tab) where S.Element == String {
            self[tab].formUnion(ids)
        }

        mutating func clear(_ tab: Tab) {
            selections[tab] = []
        }

        mutating func clearAll() {
            selections = [:]
        }
    }
}
