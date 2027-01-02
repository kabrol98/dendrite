import DendriteCore
import Foundation

/// Her places in the unfinished ones of an exercise, saved as one list. An entry this version can't read stays in it as it is.
struct SavedPlaces<Place: Codable & Identifiable> where Place.ID == String {
    struct Unread { let id: String?, json: Data }
    /// The latest first.
    var places: [Place] = []
    var unread: [Unread] = []
    /// It isn't a list at all. It gets a place of its own before anything is saved over it, as with the notebook.
    var damaged: Data?

    /// Nothing saved is an empty list. `nil` only if it couldn't be read.
    init?(_ store: any StudyStore, _ key: String) {
        let saved: Data?
        do { saved = try store.setting(key) } catch { return nil }
        guard let saved else { return }
        guard let list = try? JSONSerialization.jsonObject(with: saved) as? [Any] else { damaged = saved; return }
        for entry in list {
            guard let json = try? JSONSerialization.data(withJSONObject: entry, options: .fragmentsAllowed) else { continue }
            if let place = try? JSONDecoder().decode(Place.self, from: json) { places.append(place) } else { unread.append(Unread(id: (entry as? [String: Any])?["id"] as? String, json: json)) }
        }
    }

    mutating func put(_ place: Place) { places = [place] + places.filter { $0.id != place.id } }

    mutating func remove(_ isGone: (String) -> Bool) {
        places.removeAll { isGone($0.id) }
        unread.removeAll { $0.id.map(isGone) ?? false }
    }

    private func data() throws -> Data? {
        let entries = try places.map { try JSONEncoder().encode($0) } + unread.map(\.json)
        return entries.isEmpty ? nil : Data("[".utf8) + entries.joined(separator: Data(",".utf8)) + Data("]".utf8)
    }

    /// What to save, all in one step. Once it is, nothing is `damaged` any more.
    @MainActor func changes(in store: any StudyStore, _ key: String) throws -> [SettingChange] {
        guard let damaged else { return [(key, try data())] }
        guard let free = try (1...9).map({ NotebookModel.keptKey($0, key) }).first(where: { try store.setting($0) == nil }) else { throw CocoaError(.fileWriteUnknown) }
        return [(free, damaged), (key, try data())]
    }
}
