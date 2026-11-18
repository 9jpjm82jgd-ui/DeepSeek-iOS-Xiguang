import Foundation
import MarkdownExtendedView
import SwiftUI
import UIKit

enum Palette {
    static let blue = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.45, green: 0.55, blue: 1, alpha: 1)
        : UIColor(red: 0.29, green: 0.40, blue: 0.96, alpha: 1)
    })
    static let page = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.07, alpha: 1) : UIColor(white: 0.997, alpha: 1)
    })
    static let raised = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.12, alpha: 1) : UIColor(white: 0.987, alpha: 1)
    })
    static let ink = Color(uiColor: .label)
    static let muted = Color(uiColor: .secondaryLabel)
    static let placeholder = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.64, alpha: 1) : UIColor(white: 0.62, alpha: 1)
    })
    static let border = Color(uiColor: .separator)
}

struct Glass: View {
    let radius: CGFloat
    var composer = false

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(Palette.raised)
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(
                        LinearGradient(colors: [Palette.border.opacity(0.50), Palette.border, Palette.border.opacity(0.65)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.55
                    )
            }
            .shadow(color: .black.opacity(composer ? 0.105 : 0.026),
                    radius: composer ? 13 : 7, y: composer ? 7 : 4)
    }
}

struct HeaderGlass<Outline: Shape>: ViewModifier {
    let shape: Outline

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(Glass(radius: 22))
        }
    }
}

struct TogglePill: View {
    let label: String
    let symbol: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                Text(label).font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .foregroundStyle(isOn ? Palette.blue : Palette.muted)
            .background(isOn ? Palette.blue.opacity(0.085) : Palette.raised, in: Capsule())
            .overlay { Capsule().strokeBorder(isOn ? Palette.blue.opacity(0.17) : Palette.border.opacity(0.55), lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

struct MenuMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 1, y: 2))
        path.addLine(to: CGPoint(x: rect.width - 1, y: 2))
        path.move(to: CGPoint(x: 1, y: rect.height - 2))
        path.addLine(to: CGPoint(x: rect.width * 0.53, y: rect.height - 2))
        return path
    }
}

struct NewChatMark: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.width * x, y: rect.height * y)
        }
        var path = Path()
        path.move(to: point(0.11, 0.73))
        path.addCurve(to: point(0.50, 0.08), control1: point(-0.03, 0.44), control2: point(0.14, 0.08))
        path.addCurve(to: point(0.91, 0.72), control1: point(0.86, 0.08), control2: point(1.05, 0.41))
        path.addQuadCurve(to: point(0.29, 0.87), control: point(0.72, 1.05))
        path.addLine(to: point(0.12, 0.92))
        path.move(to: point(0.50, 0.31))
        path.addLine(to: point(0.50, 0.67))
        path.move(to: point(0.32, 0.49))
        path.addLine(to: point(0.68, 0.49))
        return path
    }
}

struct MessageView: View {
    let message: Message
    let contentWidth: CGFloat
    var pending = false
    var searching = false
    var teamStatus: String?
    var isReading = false
    var onRead: (() -> Void)?
    var onRetry: (() -> Void)?
    var onEdit: (() -> Void)?
    var onFavorite: (() -> Void)?
    var onExport: (() -> Void)?
    var onContinue: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var tableColumnWidth: CGFloat = 104
    @State private var reasoningOpen = true

    var body: some View {
        if message.isUser {
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(message.attachments) { item in
                    Label(item.name, systemImage: item.isPhoto ? "photo" : "doc")
                        .font(.system(size: 13)).lineLimit(1)
                        .padding(10).background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.border.opacity(0.6), lineWidth: 0.5) }
                }
                if !message.text.isEmpty {
                    Text(verbatim: message.text).font(.system(size: 16))
                        .padding(.horizontal, 15).padding(.vertical, 11)
                        .background(Palette.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 17))
                        .contextMenu {
                            Button("复制", systemImage: "document.on.document") {
                                UIPasteboard.general.string = message.text
                            }
                            if let onEdit {
                                Button("编辑", systemImage: "pencil", action: onEdit)
                            }
                            libraryActions
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 37)
        } else {
            let reasoning = message.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
            VStack(alignment: .leading, spacing: 12) {
                if !reasoning.isEmpty {
                    DisclosureGroup(isExpanded: $reasoningOpen) {
                        Text(verbatim: reasoning)
                            .font(.system(size: 14)).foregroundStyle(Palette.muted)
                            .textSelection(.enabled)
                            .padding(.vertical, 9)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Palette.border.opacity(0.65)).frame(width: 2)
                                    .padding(.vertical, 7)
                            }
                    } label: {
                        Label(pending && !message.hasText ? "深度思考中" : "深度思考", systemImage: "atom")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted)
                    }
                }
                if pending && (searching || (!message.hasText && reasoning.isEmpty)) {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text(searching ? "正在搜索…" : (teamStatus ?? "正在生成…"))
                    }
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                if message.hasText {
                    MarkdownReply(text: message.text, contentWidth: contentWidth, tableColumnWidth: tableColumnWidth)
                        .equatable()
                        .contextMenu { libraryActions }
                }
                if !message.sources.isEmpty {
                    DisclosureGroup("来源 · \(message.sources.count)") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(message.sources, id: \.self) { source in
                                Link(destination: source.url) {
                                    Label(source.title, systemImage: "link").lineLimit(2)
                                }
                            }
                        }
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 13))
                }
                if let issue = message.issue {
                    Text(issue).font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                if !pending, let notice = message.teamNotice {
                    Text(notice).font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                if !pending, let usage = message.ultraUsage, !usage.isEmpty {
                    DisclosureGroup("Ultra 用量") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(UsageStage.allCases, id: \.self) { stage in
                                if let row = usage[stage] {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(stage.rawValue).fontWeight(.semibold)
                                        Text("输入 \(row.input.formatted()) · 输出 \(row.output.formatted()) Token")
                                        if row.retries > 0 { Text("重试 \(row.retries) 次") }
                                        if row.unreported > 0 { Text("\(row.unreported) 个请求未返回用量") }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                    }
                    .font(.footnote)
                }
                if !pending && (message.hasText || onRetry != nil) {
                    HStack(spacing: 17) {
                        if message.hasText {
                            CopyButton(text: message.text)
                            if let onRead {
                                Button(action: onRead) {
                                    Image(systemName: isReading ? "speaker.wave.3" : "speaker.wave.2")
                                        .symbolEffect(.variableColor.iterative, options: .repeating,
                                                      isActive: isReading && !reduceMotion)
                                        .foregroundStyle(isReading ? Palette.blue : Palette.muted)
                                        .frame(width: 23)
                                }
                                .accessibilityLabel(isReading ? "停止朗读" : "朗读回复")
                            }
                            ShareLink(item: message.text) { Image(systemName: "square.and.arrow.up") }
                                .accessibilityLabel("分享回复")
                            Menu {
                                libraryActions
                            } label: {
                                Image(systemName: message.savedAt == nil ? "ellipsis.circle" : "bookmark.fill")
                            }
                            .accessibilityLabel("回复操作")
                        }
                        if let onRetry {
                            Button(action: onRetry) { Image(systemName: "arrow.clockwise") }
                                .accessibilityLabel("重新生成")
                        }
                        if let onContinue {
                            Button("接着回答", systemImage: "arrow.turn.down.right", action: onContinue)
                        }
                    }
                    .font(.system(size: 15))
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var libraryActions: some View {
        if let onFavorite {
            Button(message.savedAt == nil ? "收藏" : "取消收藏",
                   systemImage: message.savedAt == nil ? "bookmark" : "bookmark.slash", action: onFavorite)
        }
        if let onExport {
            Button("导出 Markdown", systemImage: "doc.text", action: onExport)
        }
    }
}

private struct CopyButton: View {
    let text: String
    var showsLabel = false
    @State private var copyToken: UUID?

    var body: some View {
        let copied = copyToken != nil
        let symbol = copied ? "checkmark" : "document.on.document"
        Button {
            UIPasteboard.general.string = text
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            copyToken = UUID()
        } label: {
            if showsLabel {
                Label(copied ? "已复制" : "复制", systemImage: symbol)
            } else {
                Image(systemName: symbol).frame(width: 19)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsLabel ? "复制代码" : "复制回复")
        .accessibilityValue(copied ? "已复制" : "")
        .task(id: copyToken) {
            guard let token = copyToken else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled, copyToken == token { copyToken = nil }
        }
    }
}

private struct MarkdownReply: View, Equatable {
    let text: String
    let contentWidth: CGFloat
    let tableColumnWidth: CGFloat

    private struct Block {
        var language: String?
        var text: String
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var language: String?
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if !lines.isEmpty || language != nil {
                    result.append(Block(language: language, text: lines.joined(separator: "\n")))
                }
                lines.removeAll(keepingCapacity: true)
                language = language == nil ? String(line.trimmingCharacters(in: .whitespaces).dropFirst(3)) : nil
            } else {
                lines.append(line)
            }
        }
        if !lines.isEmpty || language != nil {
            result.append(Block(language: language, text: lines.joined(separator: "\n")))
        }
        return result.flatMap { block -> [Block] in
            guard block.language == nil, !block.text.contains("|"),
                  !block.text.contains("[^"), !block.text.contains("$$"),
                  !block.text.contains("~~~"), !block.text.contains("\\[") else { return [block] }
            let paragraphs = block.text.components(separatedBy: "\n\n")
            // Lists and indented continuations need their complete Markdown scope.
            let hasNestedBlocks = block.text.components(separatedBy: "\n").contains { line in
                line.hasPrefix(" ") || line.hasPrefix("\t") || line.hasPrefix(">")
                    || line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ")
                    || line.first?.isNumber == true || line.contains("]:")
            }
            guard !hasNestedBlocks else { return [block] }
            return paragraphs.filter { $0.contains { !$0.isWhitespace } }
                .map { Block(language: nil, text: $0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                if let language = block.language {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(language.isEmpty ? "代码" : language)
                            Spacer()
                            CopyButton(text: block.text, showsLabel: true)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .padding(10)
                        Divider()
                        ScrollView(.horizontal) {
                            Text(block.text).font(.system(size: 13, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(11)
                        }
                    }
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border.opacity(0.6), lineWidth: 0.5) }
                } else if block.text.contains(where: { !$0.isWhitespace }) {
                    FormattedMarkdownBlock(text: block.text, contentWidth: contentWidth,
                                           tableColumnWidth: tableColumnWidth)
                        .equatable()
                }
            }
        }
    }
}

private struct FormattedMarkdownBlock: View, Equatable {
    let text: String
    let contentWidth: CGFloat
    let tableColumnWidth: CGFloat

    var body: some View {
        let markdown = Self.normalizedMathDelimiters(in: text)
        let sections = MarkdownTableSections.split(markdown, viewport: contentWidth, columnWidth: tableColumnWidth)
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                if let width = section.tableWidth {
                    ScrollView(.horizontal) {
                        measuredMarkdown(section.text, width: width)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        measuredMarkdown(section.text, width: contentWidth)
                        ScrollView(.horizontal) {
                            measuredMarkdown(section.text, width: contentWidth)
                        }
                    }
                }
            }
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    private func measuredMarkdown(_ markdown: String, width: CGFloat) -> some View {
        MarkdownWidthLayout(width: width) {
            MarkdownView(markdown)
                .markdownFeatures([.links, .footnotes])
                .textSelection(.enabled)
        }
    }

    // Match inline code first so examples containing formula delimiters stay literal.
    private static let mathDelimiters = try? NSRegularExpression(
        pattern: #"(?<!`)(`+)(?!`)[\s\S]*?(?<!`)\1(?!`)|(?<!\\)\\\(([^\r\n]*?)(?<!\\)\\\)|(?<!\\)\\\[([\s\S]*?)(?<!\\)\\\]"#
    )

    private static func normalizedMathDelimiters(in text: String) -> String {
        guard let mathDelimiters else { return text }
        let result = NSMutableString(string: text)
        let source = text as NSString
        let matches = mathDelimiters.matches(in: text, range: NSRange(location: 0, length: source.length))
        for match in matches.reversed() {
            let display = match.range(at: 3)
            let inline = match.range(at: 2)
            if display.location != NSNotFound {
                let formula = source.substring(with: display).trimmingCharacters(in: .whitespacesAndNewlines)
                if !formula.isEmpty { result.replaceCharacters(in: match.range, with: "\n\n$$\(formula)$$\n\n") }
            } else if inline.location != NSNotFound {
                let formula = source.substring(with: inline).trimmingCharacters(in: .whitespacesAndNewlines)
                if !formula.isEmpty { result.replaceCharacters(in: match.range, with: "$\(formula)$") }
            }
        }
        return result as String
    }
}

private enum MarkdownTableSections {
    struct Section {
        let text: String
        var tableWidth: CGFloat? = nil
    }

    static func split(_ text: String, viewport: CGFloat, columnWidth: CGFloat) -> [Section] {
        guard text.contains("|"), text.contains("-") else { return [Section(text: text)] }
        let lines = text.components(separatedBy: "\n")
        var sections: [Section] = []
        var start = 0
        var index = 0
        var tildeFenceLength = 0

        func appendText(until end: Int) {
            let body = lines[start..<end].joined(separator: "\n")
            if body.contains(where: { !$0.isWhitespace }) { sections.append(Section(text: body)) }
        }

        while index + 1 < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            let tildes = line.prefix(while: { $0 == "~" }).count
            if tildeFenceLength == 0, tildes >= 3 {
                tildeFenceLength = tildes
                index += 1
                continue
            }
            if tildeFenceLength > 0 {
                if tildes >= tildeFenceLength, line.dropFirst(tildes).allSatisfy(\.isWhitespace) {
                    tildeFenceLength = 0
                }
                index += 1
                continue
            }
            let header = cells(in: lines[index])
            let divider = cells(in: lines[index + 1])
            let width = CGFloat(header.count) * columnWidth
            guard width > viewport, !header.isEmpty, header.count == divider.count,
                  divider.allSatisfy(isDivider) else {
                index += 1
                continue
            }
            appendText(until: index)
            var end = index + 2
            while end < lines.count, !cells(in: lines[end]).isEmpty { end += 1 }
            sections.append(Section(text: lines[index..<end].joined(separator: "\n"), tableWidth: width))
            start = end
            index = end
        }
        guard !sections.isEmpty else { return [Section(text: text)] }
        appendText(until: lines.count)
        return sections
    }

    private static func isDivider(_ cell: String) -> Bool {
        var marks = cell[...]
        if marks.first == ":" { marks = marks.dropFirst() }
        if marks.last == ":" { marks = marks.dropLast() }
        return !marks.isEmpty && marks.allSatisfy { $0 == "-" }
    }

    private static func cells(in line: String) -> [String] {
        guard line.contains("|"), !line.hasPrefix("    "), !line.hasPrefix("\t") else { return [] }
        let row = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = row.first, first != ">", first != "#", first != "`", first != "~" else { return [] }
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for character in row {
            if character == "|", !escaped {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(character)
            }
            escaped = character == "\\" && !escaped
        }
        guard !cells.isEmpty else { return [] }
        if first == "|" { cells.removeFirst() }
        if !cell.isEmpty { cells.append(cell.trimmingCharacters(in: .whitespaces)) }
        return cells
    }
}

// Measure Markdown after proposing the visible width. The renderer may still report
// a wider size for a table or an inline link/LaTeX segment that cannot wrap.
private struct MarkdownWidthLayout: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: width, height: nil))
    }
}
