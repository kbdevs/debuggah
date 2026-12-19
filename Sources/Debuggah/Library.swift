#if DEBUG
import Foundation

struct Take: Identifiable, Equatable {
    let id: UUID
    let file: URL
    let date: Date
    let bytes: Int64

    var interrupted: Bool { file.lastPathComponent.hasSuffix(".partial.mp4") }
}

/// A completed recording and any temporary clips share the same UUID.
struct Library {
    let movies: URL
    let cache: URL
    private let fm = FileManager.default

    init(support: URL = .applicationSupportDirectory, caches: URL = .cachesDirectory) {
        movies = support.appending(path: "Debuggah", directoryHint: .isDirectory)
        cache = caches.appending(path: "Debuggah", directoryHint: .isDirectory)
    }

    func begin(_ id: UUID) throws -> URL {
        var folder = movies
        try fm.createDirectory(at: folder, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete])
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        return movies.appending(path: id.uuidString + ".partial.mp4")
    }

    func complete(_ id: UUID) throws {
        try fm.moveItem(at: movies.appending(path: id.uuidString + ".partial.mp4"),
                        to: movies.appending(path: id.uuidString + ".mp4"))
    }

    func clips(_ id: UUID) -> URL {
        cache.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    func list(except active: UUID?) throws -> [Take] {
        guard fm.fileExists(atPath: movies.path) else { return [] }
        let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        let files = try fm.contentsOfDirectory(at: movies, includingPropertiesForKeys: Array(keys))
        return try files.compactMap { file -> Take? in
            let name = file.lastPathComponent
            guard let id = UUID(uuidString: String(name.prefix(36))), id != active,
                  name == id.uuidString + ".mp4" || name == id.uuidString + ".partial.mp4"
            else { return nil }
            let info = try file.resourceValues(forKeys: keys)
            guard info.isRegularFile == true, info.isSymbolicLink != true,
                  let created = info.creationDate, let bytes = info.fileSize, bytes > 0 else { return nil }
            return Take(id: id, file: file, date: created, bytes: Int64(bytes))
        }.sorted { $0.date > $1.date }
    }

    func delete(_ take: Take) throws {
        guard take.file.deletingLastPathComponent().standardizedFileURL == movies.standardizedFileURL,
              take.file.lastPathComponent == take.id.uuidString + (take.interrupted ? ".partial.mp4" : ".mp4")
        else { throw CocoaError(.fileWriteNoPermission) }
        let folder = clips(take.id)
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
        try fm.removeItem(at: take.file)
    }

    func expireClips(now: Date = Date()) {
        guard let dirs = try? fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.isSymbolicLinkKey])
        else { return }
        for dir in dirs where UUID(uuidString: dir.lastPathComponent) != nil {
            guard (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for file in files where ["part", "ready", "end"].contains(file.pathExtension) {
                guard let ms = Int64(file.deletingPathExtension().lastPathComponent),
                      now.timeIntervalSince1970 - Double(ms) / 1000 > 900 else { continue }
                try? fm.removeItem(at: file)
            }
            if (try? fm.contentsOfDirectory(atPath: dir.path).isEmpty) == true { try? fm.removeItem(at: dir) }
        }
    }
}
#endif
