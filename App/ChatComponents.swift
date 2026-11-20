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
    @State private var selectingReply = false
    @State private var selectedPassage: String?

    var body: some View {
        if message.isUser {
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(message.attachments) { item in
                    Label(item.name, systemImage: item.isPhoto ? "photo" : "doc")
                        .font(.system(size: 13)).lineLimit(1)
                        .padding(10).background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.border.opacity(0.6), lineWidth: 0.5) }
                        .contextMenu { userActions }
                }
                if !message.text.isEmpty {
                    Text(verbatim: message.text).font(.system(size: 16))
                        .padding(.horizontal, 15).padding(.vertical, 11)
                        .background(Palette.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 17))
                        .contextMenu { userActions }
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
                    MarkdownReply(text: message.text, contentWidth: contentWidth, tableColumnWidth: tableColumnWidth,
                                  selectable: !pending, onSelect: { passage in selectedPassage = passage; selectingReply = true })
                        .equatable()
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
                            Button { selectedPassage = nil; selectingReply = true } label: {
                                Image(systemName: "text.viewfinder").frame(width: 19)
                            }
                            .accessibilityLabel("选择回复文字")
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
            .frame(width: contentWidth, alignment: .leading)
            .clipped()
            .sheet(isPresented: $selectingReply) {
                ReplySelectionSheet(text: selectedPassage ?? message.text, preselect: selectedPassage != nil)
            }
        }
    }

    @ViewBuilder private var userActions: some View {
        if message.hasText {
            Button("复制", systemImage: "document.on.document") {
                UIPasteboard.general.string = message.text
            }
        }
        if let onEdit { Button("编辑", systemImage: "pencil", action: onEdit) }
        libraryActions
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
    let selectable: Bool
    let onSelect: (String) -> Void

    static func == (lhs: MarkdownReply, rhs: MarkdownReply) -> Bool {
        lhs.text == rhs.text && lhs.contentWidth == rhs.contentWidth
            && lhs.tableColumnWidth == rhs.tableColumnWidth && lhs.selectable == rhs.selectable
    }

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
            if selectable, SentenceText.supports(block.text) { return [block] }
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
                            Text(language.isEmpty ? "代码" : language).lineLimit(1)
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
                        .defaultScrollAnchor(.leading)
                        .frame(width: contentWidth, alignment: .leading)
                        .clipped()
                    }
                    .frame(width: contentWidth, alignment: .leading)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border.opacity(0.6), lineWidth: 0.5) }
                } else if block.text.contains(where: { !$0.isWhitespace }) {
                    FormattedMarkdownBlock(text: block.text, contentWidth: contentWidth,
                                           tableColumnWidth: tableColumnWidth, selectable: selectable,
                                           onSelect: onSelect)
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
    let selectable: Bool
    let onSelect: (String) -> Void

    static func == (lhs: FormattedMarkdownBlock, rhs: FormattedMarkdownBlock) -> Bool {
        lhs.text == rhs.text && lhs.contentWidth == rhs.contentWidth
            && lhs.tableColumnWidth == rhs.tableColumnWidth && lhs.selectable == rhs.selectable
    }

    var body: some View {
        let markdown = Self.normalizedMathDelimiters(in: text)
        let sections = MarkdownTableSections.split(markdown, viewport: contentWidth, columnWidth: tableColumnWidth)
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                if let width = section.tableWidth {
                    if selectable {
                        selectableTable(section.text)
                    } else {
                        horizontalMarkdown(section.text, layoutWidth: width)
                    }
                } else if SentenceText.supports(section.text) {
                    if selectable {
                        SentenceText(text: section.text)
                            .frame(width: contentWidth, alignment: .leading)
                    } else {
                        Text(SentenceText.inlineMarkdown(section.text) ?? AttributedString(section.text))
                            .font(.body)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: contentWidth, alignment: .leading)
                    }
                } else {
                    if selectable {
                        ForEach(Array(Self.passages(section.text).enumerated()), id: \.offset) { _, passage in
                            horizontalMarkdown(passage, layoutWidth: contentWidth)
                        }
                    } else {
                        horizontalMarkdown(section.text, layoutWidth: contentWidth)
                    }
                }
            }
        }
        .frame(width: contentWidth, alignment: .leading)
        .clipped()
    }

    // Keep display math and multi-line paragraphs together. A list item has its own tap target.
    private static func passages(_ markdown: String) -> [String] {
        var result: [String] = []
        var lines: [String] = []
        var inFormula = false
        func flush() {
            if !lines.isEmpty { result.append(lines.joined(separator: "\n")); lines.removeAll() }
        }
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inFormula {
                if trimmed.isEmpty { flush(); continue }
                if trimmed.hasPrefix("$$") || trimmed.range(of: #"^(?:[-+*]|[0-9]+[.)]|#{1,6})\s"#, options: .regularExpression) != nil { flush() }
            }
            lines.append(line)
            if trimmed.components(separatedBy: "$$").count.isMultiple(of: 2) { inFormula.toggle() }
            if !inFormula, trimmed.contains("$$") { flush() }
        }
        flush()
        return result
    }

    private func selectableTable(_ markdown: String) -> some View {
        let rows = markdown.components(separatedBy: "\n").enumerated().filter { $0.offset != 1 }
        return ScrollView(.horizontal) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(rows, id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(MarkdownTableSections.cells(in: row).enumerated()), id: \.offset) { _, cell in
                            MarkdownView(cell)
                                .padding(8)
                                .frame(width: tableColumnWidth, alignment: .leading)
                                .background(index == 0 ? Palette.raised : Color.clear)
                                .overlay { Rectangle().strokeBorder(Palette.border, lineWidth: 0.5) }
                                .contentShape(Rectangle())
                                .simultaneousGesture(TapGesture(count: 2).onEnded { onSelect(cell) })
                        }
                    }
                }
            }
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    private func horizontalMarkdown(_ markdown: String, layoutWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            MarkdownWidthLayout(width: layoutWidth) {
                MarkdownView(markdown)
                    .markdownFeatures([.links, .footnotes])
                    .textSelection(.enabled)
            }
        }
        .defaultScrollAnchor(.leading)
        .frame(width: contentWidth, alignment: .leading)
        .clipped()
        .simultaneousGesture(TapGesture(count: 2).onEnded { _ in onSelect(markdown) }, including: selectable ? .all : .none)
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

private struct ReplySelectionSheet: View {
    let text: String
    let preselect: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("双击一句话或长按文字，再拖动选区两端。")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                Divider()
                SentenceText(text: text, scrolls: true, preselect: preselect) { value in
                    selection = value
                    copied = false
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                Button {
                    UIPasteboard.general.string = selection
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    copied = true
                } label: {
                    Label(copied ? "已复制" : "复制选中文字",
                          systemImage: copied ? "checkmark" : "document.on.document")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selection.isEmpty)
                .padding(12)
            }
            .navigationTitle("选择回复文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}

private struct SentenceText: UIViewRepresentable {
    let text: String
    var scrolls = false
    var preselect = false
    var onSelectionChanged: ((String) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // Keep specialized block rendering for Markdown structures and formulas.
    private static let specialMarkdown = try? NSRegularExpression(
        pattern: #"(?m)^(?:[ \t]|#{1,6}(?:[ \t]|$)|>|[-+*][ \t]|[0-9]+[.)][ \t]|[-*_~=]{3,}[ \t]*$)|[\n][ \t]*[=-]{2,}[ \t]*(?:\n|$)|[ \t]{2,}\n|[|$<]|!\[|\[\^|\\[()\[\]]"#
    )

    static func supports(_ text: String) -> Bool {
        specialMarkdown?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
    }

    static func inlineMarkdown(_ text: String) -> AttributedString? {
        try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = scrolls
        view.textContainerInset = scrolls ? UIEdgeInsets(top: 12, left: 18, bottom: 12, right: 18) : .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.lineBreakMode = .byWordWrapping
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let coordinator = context.coordinator
        view.delegate = coordinator
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.selectSentence(_:)))
        tap.numberOfTapsRequired = 2
        tap.cancelsTouchesInView = false
        tap.delegate = coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSelectionChanged = onSelectionChanged
        guard coordinator.text != text || coordinator.typeSize != dynamicTypeSize else { return }
        let firstDisplay = coordinator.text == nil
        coordinator.text = text
        coordinator.typeSize = dynamicTypeSize
        let oldRange = view.selectedRange
        let previouslyDisplayed = view.text
        view.attributedText = Self.displayText(text, traits: view.traitCollection)
        if preselect, firstDisplay {
            let range = NSRange(location: 0, length: view.attributedText.length)
            view.selectedRange = range
            coordinator.textViewDidChangeSelection(view)
            DispatchQueue.main.async { [weak view] in
                guard let view, view.window != nil else { return }
                view.becomeFirstResponder()
                view.selectedRange = range
            }
        } else if view.text == previouslyDisplayed, oldRange.location != NSNotFound {
            view.selectedRange = oldRange
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard !scrolls, let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    private static func displayText(_ text: String, traits: UITraitCollection) -> NSAttributedString {
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 3
        let base: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph
        ]
        guard let markdown = inlineMarkdown(text) else {
            return NSAttributedString(string: text, attributes: base)
        }
        let result = NSMutableAttributedString(string: "")
        for run in markdown.runs {
            var attributes = base
            let intent = run.inlinePresentationIntent
            let isCode = intent?.contains(.code) == true
            let baseFont = isCode ? UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular) : font
            var fontTraits = baseFont.fontDescriptor.symbolicTraits
            if intent?.contains(.stronglyEmphasized) == true { fontTraits.insert(.traitBold) }
            if intent?.contains(.emphasized) == true { fontTraits.insert(.traitItalic) }
            attributes[.font] = baseFont.fontDescriptor.withSymbolicTraits(fontTraits)
                .map { UIFont(descriptor: $0, size: baseFont.pointSize) } ?? baseFont
            if intent?.contains(.strikethrough) == true {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = run.link { attributes[.link] = link }
            let piece = String(markdown[run.range].characters)
            result.append(NSAttributedString(string: piece, attributes: attributes))
        }
        return result
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UITextViewDelegate, UIEditMenuInteractionDelegate {
        var text: String?
        var typeSize: DynamicTypeSize?
        var onSelectionChanged: ((String) -> Void)?
        private weak var textView: UITextView?
        private var lastSelection: String?

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard onSelectionChanged != nil else { return }
            let selection = Self.selectedText(in: textView) ?? ""
            guard lastSelection != selection else { return }
            lastSelection = selection
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lastSelection == selection else { return }
                self.onSelectionChanged?(selection)
            }
        }

        @objc func selectSentence(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? UITextView else { return }
            let point = gesture.location(in: view)
            guard let position = view.characterRange(at: point)?.start ?? view.closestPosition(to: point) else { return }
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            let content = view.text ?? ""
            guard let selected = Self.sentence(in: content, at: offset) else { return }
            // Let UIKit finish its own tap handling before expanding the selection to the sentence.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, view.window != nil, view.text == content,
                      view.isFirstResponder || view.becomeFirstResponder() else { return }
                view.selectedRange = selected
                self.textViewDidChangeSelection(view)
                self.textView = view
                let menu: UIEditMenuInteraction
                if let native = view.interactions.compactMap({ $0 as? UIEditMenuInteraction }).first {
                    menu = native
                } else {
                    menu = UIEditMenuInteraction(delegate: self)
                    view.addInteraction(menu)
                }
                menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
            }
        }

        private static func sentence(in text: String, at offset: Int) -> NSRange? {
            let plain = text as NSString
            guard plain.length > 0 else { return nil }
            let hit = min(max(0, offset), plain.length - 1)
            let paragraph = plain.paragraphRange(for: NSRange(location: hit, length: 0))
            let part = plain.substring(with: paragraph)
            let localHit = hit - paragraph.location
            var nearest: NSRange?
            part.enumerateSubstrings(in: part.startIndex..<part.endIndex, options: [.bySentences, .substringNotRequired]) {
                _, range, enclosingRange, stop in
                nearest = NSRange(range, in: part)
                let enclosing = NSRange(enclosingRange, in: part)
                if NSMaxRange(enclosing) > localHit { stop = true }
            }
            if nearest == nil, let trimmed = part.rangeOfCharacter(from: .whitespacesAndNewlines.inverted),
               let last = part.rangeOfCharacter(from: .whitespacesAndNewlines.inverted, options: .backwards) {
                nearest = NSRange(trimmed.lowerBound..<last.upperBound, in: part)
            }
            guard let nearest, nearest.length > 0 else { return nil }
            return NSRange(location: paragraph.location + nearest.location, length: nearest.length)
        }

        private static func selectedText(in view: UITextView) -> String? {
            let plain = (view.text ?? "") as NSString
            let range = view.selectedRange
            guard range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= plain.length else { return nil }
            return plain.substring(with: range)
        }

        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let textView, Self.selectedText(in: textView) != nil else { return nil }
            return UIMenu(children: [UIAction(title: "复制", image: UIImage(systemName: "document.on.document")) {
                [weak textView] _ in
                guard let textView, let selection = Self.selectedText(in: textView) else { return }
                UIPasteboard.general.string = selection
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }])
        }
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
            guard !header.isEmpty, header.count == divider.count,
                  divider.allSatisfy(isDivider) else {
                index += 1
                continue
            }
            appendText(until: index)
            var end = index + 2
            while end < lines.count, !cells(in: lines[end]).isEmpty { end += 1 }
            sections.append(Section(text: lines[index..<end].joined(separator: "\n"), tableWidth: max(width, viewport)))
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

    static func cells(in line: String) -> [String] {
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

// Keep the viewport proposal for wrapping while reporting the true content
// extent to the enclosing horizontal scroll view.
private struct MarkdownWidthLayout: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let measured = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: max(width, measured.width), height: measured.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: width, height: nil))
    }
}
