import AppKit

struct TransferProgress: Decodable {
    let stage, name: String
    let index, count: Int
    let done, total: Int64

    var fraction: Double? {
        guard total > 0, ["upload", "download", "extract"].contains(stage) else { return nil }
        return min(1, max(0, Double(done) / Double(total)))
    }

    var amount: String {
        let bytes = ByteCountFormatter.string(fromByteCount: done, countStyle: .file)
        if let fraction { return "\(Int(fraction * 100))%  ·  \(bytes)" }
        return done > 0 && stage == "download" ? bytes : ""
    }

    func label(_ language: InterfaceLanguage) -> String {
        let action: String
        switch stage {
        case "upload": action = language.text("Sending", "发送中")
        case "download": action = language.text("Receiving", "接收中")
        case "extract": action = language.text("Extracting", "解压中")
        case "render": action = language.text("Exporting", "导出中")
        case "verify": action = language.text("Verifying", "正在核对")
        default: action = language.text("Preparing", "准备中")
        }
        return "\(action)  \(index) / \(count)"
    }
}

// A pipe read may contain part of a JSON line, or several complete messages.
struct EngineReader {
    private var partial = Data()
    private(set) var reply: Reply?
    private var invalid = false
    mutating func feed(_ data: Data, progress: (TransferProgress) -> Void) {
        var start = data.startIndex
        while let end = data[start...].firstIndex(of: 10) {
            partial.append(data[start..<end])
            if reply != nil { invalid = true }
            else if let event = try? JSONDecoder().decode(TransferProgress.self, from: partial) {
                progress(event)
            } else if let result = try? JSONDecoder().decode(Reply.self, from: partial) {
                reply = result
            } else { invalid = true }
            partial.removeAll(keepingCapacity: true)
            start = data.index(after: end)
        }
        partial.append(data[start...])
    }
    var result: Reply? { invalid || !partial.isEmpty ? nil : reply }
}

struct FinderBatch: Identifiable {
    let id = UUID()
    let files: [URL]
    var pdfOnly: Bool { files.allSatisfy { $0.pathExtension.lowercased() == "pdf" } }

    static func read(_ board: NSPasteboard) -> [URL] {
        if let urls = board.readObjects(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty { return urls }
        let paths = board.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String]
        return (paths ?? []).map { URL(fileURLWithPath: $0) }
    }

    // Do not read file contents or create queue files until the user confirms.
    var supported: Bool {
        guard (1...100).contains(files.count), Set(files.map(\.lastPathComponent)).count == files.count else { return false }
        return files.allSatisfy { url in
            let name = url.lastPathComponent.precomposedStringWithCanonicalMapping
            return url.isFileURL && ["", "localhost"].contains(url.host ?? "") &&
                bookTypes.contains(url.pathExtension.lowercased()) && name.utf8.count <= 240 &&
                !name.hasPrefix(".") && !name.contains("\\") && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }
    }

    private func acceptable(_ url: URL, native: Bool) -> Bool {
        guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isHiddenKey]),
              v.isRegularFile == true, v.isSymbolicLink == false, v.isHidden != true,
              let size = v.fileSize, size > 0 else { return false }
        return !native || size <= 100_000_000
    }

    // Publish each completed local copy with a no-overwrite move. A name
    // collision only counts as selected when the contents match.
    func stage(in folder: URL, native: Bool) -> (names: [String], skipped: [String]) {
        let rejected = (names: [String](), skipped: files.map(\.lastPathComponent))
        guard supported, !native || pdfOnly,
              ![folder, folder.deletingLastPathComponent()].contains(where: {
                  (try? fm.destinationOfSymbolicLink(atPath: $0.path)) != nil
              }) else { return rejected }
        do { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return rejected }
        var names = [String](), skipped = [String]()
        for url in files {
            let name = url.lastPathComponent
            let dest = folder.appendingPathComponent(name)
            let part = folder.appendingPathComponent(".paperbridge-" + UUID().uuidString)
            guard acceptable(url, native: native) else { skipped.append(name); continue }
            do {
                if fm.fileExists(atPath: dest.path) {
                    guard acceptable(dest, native: native),
                          fm.contentsEqual(atPath: url.path, andPath: dest.path) else {
                        skipped.append(name); continue
                    }
                } else {
                    defer { try? fm.removeItem(at: part) }
                    try fm.copyItem(at: url, to: part)
                    guard acceptableCopy(part) else { skipped.append(name); continue }
                    try fm.moveItem(at: part, to: dest)
                }
                let actual = (try? dest.resourceValues(forKeys: [.nameKey]).name) ?? name
                names.append(actual.precomposedStringWithCanonicalMapping)
            } catch { skipped.append(name) }
        }
        return (names, skipped)
    }

    private func acceptableCopy(_ part: URL) -> Bool {
        let v = try? part.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return v?.isRegularFile == true && v?.isSymbolicLink == false
    }
}
