#if DEBUG
import Foundation
import XCTest
@testable import Debuggah

final class LibraryTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var library: Library {
        Library(support: root.appending(path: "data"), caches: root.appending(path: "cache"))
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    func testInterruptionAndNormalCompletion() throws {
        let id = UUID()
        let partial = try library.begin(id)
        try Data([5, 10]).write(to: partial)
        XCTAssertTrue(try library.list(except: id).isEmpty)
        XCTAssertTrue(try XCTUnwrap(library.list(except: nil).first).interrupted)
        try library.complete(id)
        let take = try XCTUnwrap(library.list(except: nil).first)
        XCTAssertFalse(take.interrupted)
        XCTAssertEqual(take.id, id)
        XCTAssertEqual(take.bytes, 2)
        XCTAssertTrue(try XCTUnwrap(library.movies.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup))
    }

    func testDeleteRemovesOnlyClipsForOneRecording() throws {
        let first = UUID()
        let second = UUID()
        for id in [first, second] {
            try Data([1]).write(to: library.begin(id))
            try FileManager.default.createDirectory(at: library.clips(id), withIntermediateDirectories: true)
        }
        let take = try XCTUnwrap(library.list(except: second).first)
        try library.delete(take)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.clips(first).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.clips(second).path))
        XCTAssertEqual(try library.list(except: nil).map(\.id), [second])
    }

    func testPruneSkipsRecentClipsAndUnrelatedFiles() throws {
        let folder = library.clips(UUID())
        for name in ["1000.ready", "999000.end", "keep"] {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        library.expireClips(now: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["999000.end", "keep"])
    }

    func testListIgnoresEmptyUnrelatedAndSymbolicLinks() throws {
        let empty = try library.begin(UUID())
        try Data().write(to: empty)
        let foreign = library.movies.appending(path: "test.mp4")
        try Data([3]).write(to: foreign)
        try FileManager.default.createSymbolicLink(at: library.begin(UUID()), withDestinationURL: foreign)
        XCTAssertTrue(try library.list(except: nil).isEmpty)
    }
}
#endif
