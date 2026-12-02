import SwiftUI

/// Markdown as agents write it. Blocks (fenced code, headings, lists, quotes, rules, tables) come from a
/// line splitter here; the runs inside a block (bold, italic, `code`, links) from `AttributedString(markdown:)`.
/// Nothing is truncated: long answers wrap and grow.
struct MarkdownText: View {
    let text: String
    /// Off inside chat bubbles, whose long press is a context menu instead.
    var selectable = true

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MarkdownText.cachedBlocks(text).enumerated()), id: \.offset) { _, b in block(b) }
        }
        if selectable { content.textSelection(.enabled) } else { content }
    }

    @ViewBuilder func block(_ b: Block) -> some View {
        switch b {
        case .code(let lang, let code):
            CodeBlock(lang: lang, code: code)
        case .table(let lines):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(MarkdownText.alignTable(lines)).font(.caption).monospaced().fixedSize().padding(10)
            }
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
            .noSessionSwipe()
        case .heading(let level, let t):
            MarkdownText.inline(t).font(level == 1 ? .title3.bold() : level == 2 ? .headline : .subheadline.bold())
                .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
        case .list(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(it.marker).foregroundStyle(.secondary).monospacedDigit()
                        MarkdownText.inline(it.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(it.level) * 16)
                }
            }
        case .quote(let t):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.4)).frame(width: 3)
                MarkdownText.inline(t).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .rule:
            Divider().padding(.vertical, 2)
        case .paragraph(let t):
            MarkdownText.inline(t).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One block's runs: bold, italic, strikethrough, `code` (monospaced, on a light fill) and links (tappable).
    static func inline(_ s: String) -> Text {
        let key = s as NSString
        if let hit = inlineCache.object(forKey: key) { return hit.text }
        guard var a = try? AttributedString(markdown: s, options: .init(allowsExtendedAttributes: false, interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)) else { return Text(s) }
        for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
            a[run.range].backgroundColor = Color(.tertiarySystemFill)
        }
        let t = Text(a)
        inlineCache.setObject(TextBox(t), forKey: key)
        return t
    }

    // Parsed once per text: a redraw (a bubble scrolling into view, any change around it) never parses again.
    private final class BlocksBox { let blocks: [Block]; init(_ b: [Block]) { blocks = b } }
    private final class TextBox { let text: Text; init(_ t: Text) { text = t } }
    private static let blockCache: NSCache<NSString, BlocksBox> = { let c = NSCache<NSString, BlocksBox>(); c.countLimit = 400; return c }()
    private static let inlineCache: NSCache<NSString, TextBox> = { let c = NSCache<NSString, TextBox>(); c.countLimit = 2000; return c }()

    static func cachedBlocks(_ text: String) -> [Block] {
        let key = text as NSString
        if let hit = blockCache.object(forKey: key) { return hit.blocks }
        let b = blocks(text)
        blockCache.setObject(BlocksBox(b), forKey: key)
        return b
    }

    // Compiled once (a `range(of:options: .regularExpression)` compiles its pattern at every call).
    private static let reRule = try! NSRegularExpression(pattern: #"^([-*_])(\s*\1){2,}$"#)
    private static let reHeading = try! NSRegularExpression(pattern: #"^#{1,6}\s+"#)
    private static let reBullet = try! NSRegularExpression(pattern: #"^[-*+•]\s+"#)
    private static let reNumber = try! NSRegularExpression(pattern: #"^\d+[.)]\s+"#)
    private static let reTableRule = try! NSRegularExpression(pattern: #"^:?-+:?$"#)
    private static func first(_ re: NSRegularExpression, _ s: String) -> Range<String.Index>? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return Range(m.range, in: s)
    }

    struct Item { let level: Int; let marker: String; let text: String }
    enum Block { case code(String, String), table([String]), heading(Int, String), list([Item]), quote(String), rule, paragraph(String) }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var items: [Item] = []
        var quote: [String] = []
        var table: [String] = []
        var code: [String]? = nil
        var fence = ""
        var lang = ""
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
            if !items.isEmpty { out.append(.list(items)); items = [] }
            if !quote.isEmpty { out.append(.quote(quote.joined(separator: "\n"))); quote = [] }
            if !table.isEmpty { out.append(.table(table)); table = [] }
        }
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if var c = code {
                if line.hasPrefix(fence) && line.drop(while: { String($0) == String(fence.first!) }).trimmingCharacters(in: .whitespaces).isEmpty {
                    out.append(.code(lang, c.joined(separator: "\n"))); code = nil
                } else { c.append(raw); code = c }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                let ch = line.first!
                fence = String(line.prefix { $0 == ch })
                lang = String(line.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                code = []
                continue
            }
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("|") { if table.isEmpty { flush() }; table.append(line); continue }
            if !table.isEmpty { flush() }
            if first(reRule, line) != nil { flush(); out.append(.rule); continue }
            if let r = first(reHeading, line) {
                flush()
                let level = line.prefix { $0 == "#" }.count
                out.append(.heading(level, String(line[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "# ")))); continue
            }
            if line.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)); continue
            }
            if !quote.isEmpty { flush() }
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let level = min(indent / 2, 4)
            if let r = first(reBullet, line) {
                if !para.isEmpty { flush() }
                var t = String(line[r.upperBound...])
                var marker = "•"
                if t.hasPrefix("[ ] ") { marker = "☐"; t.removeFirst(4) } else if t.hasPrefix("[x] ") || t.hasPrefix("[X] ") { marker = "☑"; t.removeFirst(4) }
                items.append(Item(level: level, marker: level > 0 && marker == "•" ? "◦" : marker, text: t)); continue
            }
            if let r = first(reNumber, line) {
                if !para.isEmpty { flush() }
                let marker = line[..<r.upperBound].trimmingCharacters(in: .whitespaces)
                items.append(Item(level: level, marker: marker, text: String(line[r.upperBound...]))); continue
            }
            // A line indented under a list item continues it.
            if !items.isEmpty && indent >= 2, let last = items.popLast() { items.append(Item(level: last.level, marker: last.marker, text: last.text + "\n" + line)); continue }
            if !items.isEmpty { flush() }
            para.append(line)
        }
        if let c = code { out.append(.code(lang, c.joined(separator: "\n"))) }
        flush()
        return out
    }

    /// A pipe table with its columns padded to one width each; the `|---|` line becomes a rule.
    static func alignTable(_ lines: [String]) -> String {
        let rows: [[String]] = lines.map { l in
            var t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") { t.removeFirst() }
            if t.hasSuffix("|") { t.removeLast() }
            return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let isRule = { (r: [String]) in r.allSatisfy { first(reTableRule, $0) != nil } }
        let cols = rows.map(\.count).max() ?? 0
        var width = Array(repeating: 0, count: cols)
        for r in rows where !isRule(r) { for (i, c) in r.enumerated() { width[i] = max(width[i], c.count) } }
        return rows.map { r in
            if isRule(r) { return width.map { String(repeating: "─", count: $0) }.joined(separator: "─┼─") }
            return (0..<cols).map { i in let c = i < r.count ? r[i] : ""; return c + String(repeating: " ", count: width[i] - c.count) }.joined(separator: " │ ")
        }.joined(separator: "\n")
    }
}

/// A fenced code block in the system appearance: monospace text that scrolls sideways, the language and a copy button.
struct CodeBlock: View {
    let lang: String
    let code: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lang.isEmpty ? "code" : lang).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task { try? await Task.sleep(nanoseconds: 1_200_000_000); copied = false }
                } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.caption2).foregroundStyle(.secondary).frame(width: 24, height: 20) }
                .accessibilityLabel(copied ? "Copied" : "Copy code")
            }
            .padding(.leading, 10).padding(.trailing, 4).padding(.top, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(.footnote).monospaced().foregroundStyle(.primary).fixedSize().padding(.horizontal, 10).padding(.bottom, 10).padding(.top, 2)
            }
            .noSessionSwipe()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(.separator), lineWidth: 0.5))
    }
}
