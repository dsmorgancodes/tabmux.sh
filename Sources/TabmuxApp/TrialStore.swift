import Foundation
import TabmuxCore

/// Keeps the trial in the settings and in a file, so clearing one does not restart it.
/// This is a reminder to pay, not a lock: a determined person could remove both.
struct TrialStore {
    let store: UserDefaults
    let file: URL
    private static let key = "trial"

    static let standardFile = URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "sh.tabmux.app").appending(path: "trial.json")

    func load() -> Trial? {
        let copies = [store.data(forKey: Self.key), try? Data(contentsOf: file)]
            .compactMap { $0.flatMap { try? JSONDecoder().decode(Trial.self, from: $0) } }
        guard let first = copies.first else { return nil }
        return copies.dropFirst().reduce(first) { $0.combined(with: $1) }
    }

    func save(_ trial: Trial) {
        guard let data = try? JSONEncoder().encode(trial) else { return }
        store.set(data, forKey: Self.key)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
