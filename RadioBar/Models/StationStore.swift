import Foundation
import Observation

/// Station list persisted as JSON in Application Support. `defaults` seed the first launch only,
/// so they can be removed like any other station.
@Observable
final class StationStore {
    private(set) var stations: [Station]

    @ObservationIgnored private let fileManager: FileManager
    @ObservationIgnored private let fileURL: URL

    // MARK: - Init

    /// - Parameters:
    ///   - directory: Folder holding `stations.json`; defaults to `<Application Support>/RadioBar`.
    ///   - defaults: Stations used when nothing has been saved yet.
    init(fileManager: FileManager = .default, directory: URL? = nil, defaults: [Station]) {
        self.fileManager = fileManager
        let base = directory ?? fileManager
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RadioBar", isDirectory: true)
        fileURL = base.appendingPathComponent("stations.json")
        if let data = fileManager.contents(atPath: fileURL.path),
           let saved = try? JSONDecoder().decode([Station].self, from: data) {
            stations = saved
        } else {
            stations = defaults
        }
    }

    // MARK: - Editing

    func add(_ station: Station) {
        stations.append(station)
        save()
    }

    func update(_ station: Station) {
        guard let index = stations.firstIndex(where: { $0.id == station.id }) else { return }
        stations[index] = station
        save()
    }

    func remove(_ station: Station) {
        stations.removeAll { $0.id == station.id }
        save()
    }

    // MARK: - Persistence

    private func save() {
        do {
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(stations).write(to: fileURL, options: .atomic)
        } catch {
            print("Failed to save stations: \(error)")
        }
    }
}
