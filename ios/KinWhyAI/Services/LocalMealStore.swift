import Foundation

final class LocalMealStore: @unchecked Sendable {
    private let fm = FileManager.default
    private let docsURL: URL
    private let mediaDirURL: URL
    private let indexURL: URL

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init() {
        docsURL = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        mediaDirURL = docsURL.appendingPathComponent("meal_media", isDirectory: true)
        indexURL = docsURL.appendingPathComponent("kinwhy_meals.json")
        if !fm.fileExists(atPath: mediaDirURL.path) {
            try? fm.createDirectory(at: mediaDirURL, withIntermediateDirectories: true)
        }
        excludeFromBackup(mediaDirURL)
        if fm.fileExists(atPath: indexURL.path) {
            excludeFromBackup(indexURL)
        }
    }

    private func excludeFromBackup(_ url: URL) {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    func loadMeals() -> [StoredMeal] {
        guard let data = try? Data(contentsOf: indexURL),
              let meals = try? decoder.decode([StoredMeal].self, from: data) else {
            return []
        }
        return meals.sorted { $0.createdAt > $1.createdAt }
    }

    func saveMeals(_ meals: [StoredMeal]) {
        let sorted = meals.sorted { $0.createdAt > $1.createdAt }
        guard let data = try? encoder.encode(sorted) else { return }
        try? data.write(to: indexURL, options: [.atomic, .completeFileProtectionUnlessOpen])
        excludeFromBackup(indexURL)
    }

    func saveMediaData(_ data: Data, fileName: String) {
        let url = mediaDirURL.appendingPathComponent(fileName)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    func loadMediaData(fileName: String?) -> Data? {
        guard let fileName, !fileName.isEmpty else { return nil }
        let url = mediaDirURL.appendingPathComponent(fileName)
        return try? Data(contentsOf: url)
    }

    func mediaURL(fileName: String?) -> URL? {
        guard let fileName, !fileName.isEmpty else { return nil }
        let url = mediaDirURL.appendingPathComponent(fileName)
        return fm.fileExists(atPath: url.path) ? url : nil
    }

    func deleteMedia(fileName: String?) {
        guard let fileName, !fileName.isEmpty else { return }
        let url = mediaDirURL.appendingPathComponent(fileName)
        try? fm.removeItem(at: url)
    }

    func clearAll() {
        try? fm.removeItem(at: indexURL)
        try? fm.removeItem(at: mediaDirURL)
        try? fm.createDirectory(at: mediaDirURL, withIntermediateDirectories: true)
        excludeFromBackup(mediaDirURL)
    }
}
