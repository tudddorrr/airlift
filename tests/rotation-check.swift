// sources: src/Support.swift

import Foundation

@main
struct RotationCheck {
    static func main() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("airlift-rotation-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        oversizedFileRotatesOnFirstWrite(root: root)
        rotationKeepsContiguousLines(root: root)
        failedRotationKeepsTheLine(root: root)

        print("rotation checks passed")
    }

    static func oversizedFileRotatesOnFirstWrite(root: URL) {
        let directory = root.appendingPathComponent("oversized")
        let url = directory.appendingPathComponent("session.log")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = String(repeating: "x", count: 500)
        FileManager.default.createFile(atPath: url.path, contents: Data(old.utf8))

        let log = SessionLog(url: url, maxBytes: 200, keptFiles: 2)
        log.write("fresh")

        let rotated = url.appendingPathExtension("1")
        expect(wait { FileManager.default.fileExists(atPath: rotated.path) }, "oversized file moves to session.log.1")
        expect((try? String(contentsOf: rotated, encoding: .utf8)) == old, "old content lands in session.log.1")
        expect(wait { texts(at: url).contains("fresh") }, "fresh line lands in the new session.log")
    }

    static func rotationKeepsContiguousLines(root: URL) {
        let directory = root.appendingPathComponent("contiguous")
        let url = directory.appendingPathComponent("session.log")
        let log = SessionLog(url: url, maxBytes: 200, keptFiles: 2)

        for index in 0..<60 {
            log.write("line-\(index)")
        }

        expect(wait { texts(at: url).last == "line-59" }, "last line lands")

        let files = [
            url.appendingPathExtension("2"),
            url.appendingPathExtension("1"),
            url,
        ]
        expect(FileManager.default.fileExists(atPath: files[0].path), "two old files are kept")
        expect(FileManager.default.fileExists(atPath: files[1].path), "newest old file exists")
        expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("3").path), "no file past the kept count")

        let markers = files.flatMap { texts(at: $0) }.compactMap { text -> Int? in
            guard text.hasPrefix("line-") else { return nil }
            return Int(text.dropFirst("line-".count))
        }
        expect(markers.last == 59, "newest line is kept")
        expect((markers.first ?? 0) > 0, "oldest files were dropped")
        expect(markers == Array((markers.first ?? 0)...59), "lines run without gaps across rotated files")
    }

    static func failedRotationKeepsTheLine(root: URL) {
        let directory = root.appendingPathComponent("readonly")
        let url = directory.appendingPathComponent("session.log")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let log = SessionLog(url: url, maxBytes: 50, keptFiles: 2)
        log.write("first")
        expect(wait { texts(at: url).contains("first") }, "first line lands")

        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }

        log.write("still-logged")
        expect(wait {
            let lines = texts(at: url)
            return lines.contains("first") && lines.contains("still-logged")
        }, "both lines stay in session.log when rotation fails")
        expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("1").path), "no rotated file was created")
    }

    static func texts(at url: URL) -> [String] {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return contents.split(separator: "\n").compactMap { line in
            guard let range = line.range(of: "] ") else { return nil }
            return String(line[range.upperBound...])
        }
    }

    static func wait(timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(10_000)
        }
        return condition()
    }
}
