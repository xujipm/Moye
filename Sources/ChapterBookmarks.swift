import CryptoKit
import Foundation

/// Only an explicit bookmark press writes to local preferences. As with
/// reading positions, never persist file paths, heading text or excerpts.
@MainActor struct ChapterBookmarks {
    static let storage = "chapterBookmarks.v1"
    private var document: String?
    private var saved = Set<String>()
    private var cache = [Int: String]()

    mutating func load(_ key: String?, carrying: Bool = false) {
        document = key
        cache.removeAll()
        if !carrying { saved.removeAll() }
        guard let key else { return }
        if let values = Prefs.defaults.dictionary(forKey: Self.storage)?[key] as? [String] {
            saved.formUnion(values)
        }
        if carrying && !saved.isEmpty { store() }
    }

    mutating func headingsChanged() { cache.removeAll() }

    private mutating func id(at index: Int, in w: Workspace) -> String {
        if let key = cache[index] { return key }
        let item = w.headings[index]
        let token = "\(item.level)/\(w.outline.occurrence(at: index))/\(item.title)"
        let key = Data(SHA256.hash(data: Data(token.utf8))).base64EncodedString()
        cache[index] = key
        return key
    }

    mutating func contains(_ index: Int, in w: Workspace) -> Bool {
        guard !saved.isEmpty, w.headings.indices.contains(index) else { return false }
        let key = id(at: index, in: w)
        return saved.contains(key)
    }

    mutating func toggle(_ index: Int, in w: Workspace) {
        guard w.headings.indices.contains(index) else { return }
        let key = id(at: index, in: w)
        if !saved.insert(key).inserted { saved.remove(key) }
        store()
    }

    private func store() {
        guard let document else { return }
        var marks = Prefs.defaults.dictionary(forKey: Self.storage) ?? [:]
        marks[document] = saved.isEmpty ? nil : Array(saved).sorted()
        if marks.isEmpty {
            Prefs.defaults.removeObject(forKey: Self.storage)
        } else {
            Prefs.defaults.set(marks, forKey: Self.storage)
        }
    }
}
