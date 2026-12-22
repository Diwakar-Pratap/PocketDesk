import UIKit
import UniformTypeIdentifiers

/// Files the desktop can see: the app's own Documents folder, which also shows up in Apple's Files app.
final class FileStore {
    static let shared = FileStore(root: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])

    enum Failure: LocalizedError {
        case outside, badName, missing, notText, tooBig
        var errorDescription: String? {
            switch self {
            case .outside: return "That location is outside PocketDesk's files."
            case .badName: return "That name can't be used."
            case .missing: return "That file no longer exists."
            case .notText: return "That file isn't plain text."
            case .tooBig: return "That file is too large to edit here."
            }
        }
    }

    let root: URL
    private let fm = FileManager.default

    init(root: URL) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
    }

    /// Resolves a path sent by an app and refuses anything that escapes the root, including through symlinks.
    func resolve(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path).standardizedFileURL
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard url.path == root.path || url.path.hasPrefix(base) else { throw Failure.outside }
        // Links are followed on the nearest folder that exists, so a new file inside a linked folder is refused too.
        var probe = url
        while !fm.fileExists(atPath: probe.path), probe.path.count > root.path.count { probe.deleteLastPathComponent() }
        let real = probe.resolvingSymlinksInPath().standardizedFileURL.path
        guard real == root.path || real.hasPrefix(base) else { throw Failure.outside }
        return url
    }

    func relative(_ url: URL) -> String {
        let p = url.standardizedFileURL.path
        return p.hasPrefix(root.path) ? String(p.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : url.lastPathComponent
    }

    static func cleanName(_ name: String) throws -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != ".", n != "..", !n.contains("/"), !n.contains("\0"), n.utf8.count <= 240 else { throw Failure.badName }
        return n
    }

    func list(_ path: String) throws -> [[String: Any]] {
        let dir = try resolve(path)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let items = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        let base = relative(dir)
        return items.map { u -> [String: Any] in
            let v = try? u.resourceValues(forKeys: keys)
            let name = u.lastPathComponent
            return ["name": name, "path": base.isEmpty ? name : base + "/" + name, "dir": v?.isDirectory ?? false,
                    "size": v?.fileSize ?? 0, "modified": (v?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000,
                    "kind": FileStore.kind(u)]
        }.sorted {
            let (a, b) = ($0["dir"] as? Bool ?? false, $1["dir"] as? Bool ?? false)
            if a != b { return a }
            return ($0["name"] as? String ?? "").localizedStandardCompare($1["name"] as? String ?? "") == .orderedAscending
        }
    }

    static func kind(_ url: URL) -> String {
        guard let t = UTType(filenameExtension: url.pathExtension) else { return "file" }
        if t.conforms(to: .image) { return "image" }
        if t.conforms(to: .movie) { return "video" }
        if t.conforms(to: .audio) { return "audio" }
        if t.conforms(to: .pdf) { return "pdf" }
        if t.conforms(to: .html) { return "web" }
        if t.conforms(to: .text) { return "text" }
        return "file"
    }

    /// A free name in the same folder: "a.txt", "a 2.txt", "a 3.txt".
    func free(_ url: URL) -> URL {
        guard fm.fileExists(atPath: url.path) else { return url }
        let ext = url.pathExtension, stem = url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let name = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            let next = url.deletingLastPathComponent().appendingPathComponent(name)
            if !fm.fileExists(atPath: next.path) { return next }
            n += 1
        }
    }

    func makeFolder(_ name: String, in path: String) throws {
        let dir = try resolve(path).appendingPathComponent(FileStore.cleanName(name))
        try fm.createDirectory(at: free(dir), withIntermediateDirectories: false)
        changed()
    }

    func rename(_ path: String, to name: String) throws {
        let url = try existing(path)
        let dest = url.deletingLastPathComponent().appendingPathComponent(try FileStore.cleanName(name))
        if dest.path != url.path { try fm.moveItem(at: url, to: free(dest)) }
        changed()
    }

    func delete(_ path: String) throws {
        let url = try existing(path)
        guard url.path != root.path else { throw Failure.outside }
        try fm.removeItem(at: url)
        changed()
    }

    func readText(_ path: String) throws -> String {
        let url = try existing(path)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size < 5_000_000 else { throw Failure.tooBig }
        guard let s = String(data: try Data(contentsOf: url), encoding: .utf8) else { throw Failure.notText }
        return s
    }

    /// Saves text and returns the path used. Creating a new file never replaces an existing one.
    func writeText(_ path: String, _ text: String, isNew: Bool) throws -> String {
        var url = try resolve(path)
        _ = try FileStore.cleanName(url.lastPathComponent)
        guard url.path != root.path else { throw Failure.badName }
        if isNew { url = free(url) }
        try Data(text.utf8).write(to: url, options: .atomic)
        changed()
        return relative(url)
    }

    @discardableResult
    func importCopy(of source: URL, into path: String) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let dest = free(try resolve(path).appendingPathComponent(FileStore.cleanName(source.lastPathComponent)))
        try fm.copyItem(at: source, to: dest)
        changed()
        return dest
    }

    func downloadTarget(_ suggested: String) throws -> URL {
        let dir = root.appendingPathComponent("Downloads")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let last = (suggested as NSString).lastPathComponent
        return free(dir.appendingPathComponent((try? FileStore.cleanName(last)) ?? "download"))
    }

    func existing(_ path: String) throws -> URL {
        let url = try resolve(path)
        guard fm.fileExists(atPath: url.path) else { throw Failure.missing }
        return url
    }

    func changed() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .filesChanged, object: nil) }
    }
}
