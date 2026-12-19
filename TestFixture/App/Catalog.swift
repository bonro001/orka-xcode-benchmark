import Foundation

struct CatalogItem: Equatable {
    let id: String
    let name: String
    let category: String
    let price: Int

    static let seed: [CatalogItem] = [
        .init(id: "atlas", name: "Atlas", category: "Books", price: 12),
        .init(id: "beacon", name: "Beacon", category: "Tools", price: 28),
        .init(id: "cedar", name: "Cedar", category: "Home", price: 16),
        .init(id: "delta", name: "Delta", category: "Tools", price: 9),
        .init(id: "ember", name: "Ember", category: "Home", price: 42),
        .init(id: "field", name: "Field Guide", category: "Books", price: 21),
        .init(id: "grove", name: "Grove", category: "Home", price: 35),
        .init(id: "harbor", name: "Harbor", category: "Books", price: 26),
        .init(id: "indigo", name: "Indigo", category: "Home", price: 14),
        .init(id: "juniper", name: "Juniper", category: "Tools", price: 31),
        .init(id: "kite", name: "Kite", category: "Tools", price: 24),
        .init(id: "linen", name: "Linen", category: "Home", price: 17),
        .init(id: "meridian", name: "Meridian", category: "Books", price: 23),
        .init(id: "north", name: "North", category: "Tools", price: 36),
        .init(id: "orbit", name: "Orbit", category: "Home", price: 43),
        .init(id: "pine", name: "Pine", category: "Tools", price: 11)
    ]
}

struct Catalog {
    enum Page: Int, CaseIterable {
        case catalog, saved, cart
    }

    let items: [CatalogItem]
    private(set) var saved: Set<String> = []
    private(set) var quantities: [String: Int] = [:]

    init(items: [CatalogItem] = CatalogItem.seed) {
        self.items = items
    }

    func visible(_ page: Page, query: String = "", cheapestFirst: Bool = false) -> [CatalogItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = items.filter { item in
            let inPage = page == .catalog || (page == .saved && saved.contains(item.id))
                || (page == .cart && quantities[item.id, default: 0] > 0)
            return inPage && (term.isEmpty || item.name.localizedCaseInsensitiveContains(term)
                || item.category.localizedCaseInsensitiveContains(term))
        }
        return matches.sorted {
            if cheapestFirst && $0.price != $1.price { return $0.price < $1.price }
            return $0.name < $1.name
        }
    }

    mutating func toggleSaved(_ id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        if saved.remove(id) == nil { saved.insert(id) }
    }

    mutating func adjust(_ id: String, by delta: Int) {
        guard items.contains(where: { $0.id == id }) else { return }
        let amount = max(0, quantities[id, default: 0] + delta)
        quantities[id] = amount == 0 ? nil : amount
    }

    var total: Int {
        items.reduce(0) { $0 + $1.price * quantities[$1.id, default: 0] }
    }
}
