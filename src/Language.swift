import Foundation

enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case english = "en", chinese = "zh-Hans"

    static let preferenceKey = "interfaceLanguage"
    var id: String { rawValue }
    var name: String { self == .english ? "English" : "简体中文" }
    var locale: Locale { Locale(identifier: rawValue) }

    static func initial(in defaults: UserDefaults, preferred: [String] = Locale.preferredLanguages) -> Self {
        if let choice = defaults.string(forKey: preferenceKey), let language = Self(rawValue: choice) {
            return language
        }
        return preferred.first?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first == "zh" ? .chinese : .english
    }

    func text(_ en: String, _ zh: String) -> String { self == .english ? en : zh }
    func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: locale))
    }
}

// Keep both versions of transient state. A language switch can redraw an old
// event without running another transfer or interpreting text in a filename.
struct Phrase: Equatable {
    let en: String
    let zh: String

    init(_ en: String, _ zh: String) { self.en = en; self.zh = zh }
    init(verbatim: String) { self.init(verbatim, verbatim) }
    func inLanguage(_ language: InterfaceLanguage) -> String { language.text(en, zh) }

    static func + (lhs: Self, rhs: Self) -> Self { Self(lhs.en + rhs.en, lhs.zh + rhs.zh) }
    static func += (lhs: inout Self, rhs: Self) { lhs = lhs + rhs }
}

// The engine reports codes and data separately. Names are always displayed verbatim.
struct Note: Decodable {
    let code: String
    let text: String
    let reason: String?

    var phrase: Phrase {
        let name = Phrase(verbatim: text + "  ·  ")
        switch code {
        case "SKIP_NAME": return Phrase("Shorten or simplify the filename and try again.", "请简化文件名后重试。")
        case "SKIP_SIZE": return name + Phrase("Choose a nonempty PDF up to 100 MB.", "仅支持非空、最大 100 MB 的 PDF。")
        case "SKIP_INCOMPLETE": return name + Phrase("Check that the download finished.", "请检查下载是否完整。")
        case "SKIP_VERSION": return name + Phrase("Use a new name for the revised PDF.", "旧版本有记录。若要新增版本，请另取文件名。")
        case "SKIP_TITLE": return name + Phrase("A file with this name already exists in My files.", "My files 已有同名条目，不覆盖。")
        case "REVIEW": return name + Phrase("Upload unconfirmed. Check your tablet before retrying.", "上传未确认，请先检查平板再决定是否重发。")
        case "RECHECK": return Phrase("Checking the tablet for an unconfirmed upload…", "上传回执缺失，正在只读核对。")
        case "IMPORTED": return name + Phrase("Added to My files.", "已在 My files 确认。")
        case "PULL_LIMIT": return Phrase("Folder scan limit reached. Move missing files to My files and retry.", "目录层级较多，未找到的文件可移回 My files 后再试。")
        case "PULL_MISSING": return Phrase("Originals not found and skipped · \(text)", "未找到 \(text) 份原文档，已跳过。")
        case "PULL_SAVED": return name + Phrase("Saved to Annotated.", "已保存到 Annotated。")
        case "BOOK_SENT": return name + Phrase("Copied to KOReader.", "已复制到 KOReader。")
        case "BOOK_SAME": return name + Phrase("Identical copy already exists.", "已有相同副本。")
        case "BOOK_CONFLICT": return name + Phrase("Name in use. Rename the file to send it.", "已有不同内容的同名文件，未覆盖。请改名后再发。")
        case "PULL_FAILED", "BOOK_FAILED":
            return name + failure + Phrase(verbatim: reason.map { " · " + $0 } ?? "")
        default:
            if code.hasPrefix("UPLOAD_HTTP_") { return name + Phrase(verbatim: code) }
            return Phrase(verbatim: text.isEmpty ? code : text)
        }
    }

    private var failure: Phrase {
        switch reason ?? "" {
        case "space", "EXPORT_SPACE": return Phrase("File too large or low disk space on this Mac.", "Mac 临时空间不足或文档过大。")
        case "missing": return Phrase("Open the original on the tablet to download it first.", "请先在平板上打开并下载原件。")
        case "archive": return Phrase("Unexpected document archive. For a PDF, try including handwriting.", "原生导出格式异常，PDF 可尝试带上手写批注。")
        case "format", "EXPORT_FORMAT": return Phrase("Unrecognized document format.", "无法识别文档格式。")
        case "incomplete", "EXPORT_INCOMPLETE": return Phrase("The export is incomplete.", "导出不完整。")
        case "INK_MISSING": return Phrase("PDF not found. Refresh the library.", "未找到此 PDF，请刷新书库。")
        case "INK_EXPORT": return Phrase("The tablet could not export this PDF.", "平板未能导出 PDF。")
        case "KO_SPACE": return Phrase("Low disk space on the tablet.", "平板空间不足。")
        case "KO_NAME": return Phrase("Shorten or simplify the filename.", "文件名过长或含特殊字符。")
        case "KO_FILE": return Phrase("Check that the file is complete and readable.", "文件为空、被修改或不可读。")
        case "EXPORT_CONFLICT": return Phrase("Filename conflict.", "文件名冲突。")
        case "EXPORT_IO": return Phrase("Transfer interrupted or save failed.", "传输中断或保存失败。")
        default: return Phrase("Transfer failed. Try again later.", "传输失败，请稍后重试。")
        }
    }
}
