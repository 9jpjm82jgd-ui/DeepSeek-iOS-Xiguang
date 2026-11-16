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

struct WhaleMark: View {
    var body: some View {
        Canvas { ctx, size in
            let sx = size.width / 44
            let sy = size.height / 36
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }

            var whale = Path()
            whale.move(to: pt(3, 12))
            whale.addQuadCurve(to: pt(22, 9), control: pt(8, 2))
            whale.addQuadCurve(to: pt(31, 15), control: pt(27, 10))
            whale.addQuadCurve(to: pt(34, 10), control: pt(33, 14))
            whale.addQuadCurve(to: pt(31, 0), control: pt(28, 5))
            whale.addQuadCurve(to: pt(36, 7), control: pt(33, 4))
            whale.addQuadCurve(to: pt(44, 3), control: pt(40, 7))
            whale.addQuadCurve(to: pt(37, 13), control: pt(44, 11))
            whale.addQuadCurve(to: pt(31, 29), control: pt(37, 24))
            whale.addQuadCurve(to: pt(35, 33), control: pt(35, 31))
            whale.addQuadCurve(to: pt(25, 32), control: pt(29, 34))
            whale.addQuadCurve(to: pt(3, 12), control: pt(5, 43))
            whale.closeSubpath()
            ctx.fill(whale, with: .color(Palette.blue))

            var belly = Path()
            belly.move(to: pt(5, 15))
            belly.addQuadCurve(to: pt(20, 22), control: pt(12, 13))
            belly.addQuadCurve(to: pt(27, 31), control: pt(25, 29))
            belly.addQuadCurve(to: pt(17, 28), control: pt(22, 30))
            belly.addQuadCurve(to: pt(15, 30), control: pt(14, 26))
            belly.addQuadCurve(to: pt(5, 15), control: pt(8, 29))
            belly.closeSubpath()
            ctx.fill(belly, with: .color(Palette.page))
            ctx.fill(Path(ellipseIn: CGRect(x: 25 * sx, y: 17 * sy, width: 2.7 * sx, height: 2.7 * sy)),
                     with: .color(Palette.page))
        }
    }
}

struct MessageView: View {
    let message: Message
    var pending = false
    var searching = false
    var teamStatus: String?
    var isReading = false
    var onRead: (() -> Void)?
    var onRetry: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                    Text(message.text).font(.system(size: 16)).textSelection(.enabled)
                        .padding(.horizontal, 15).padding(.vertical, 11)
                        .background(Palette.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 17))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 37)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if !message.reasoning.isEmpty {
                    DisclosureGroup(isExpanded: $reasoningOpen) {
                        Text(message.reasoning)
                            .font(.system(size: 14)).foregroundStyle(Palette.muted)
                            .textSelection(.enabled)
                            .padding(.vertical, 9)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Palette.border.opacity(0.65)).frame(width: 2)
                                    .padding(.vertical, 7)
                            }
                    } label: {
                        Label(pending && message.text.isEmpty ? "深度思考中" : "深度思考", systemImage: "atom")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted)
                    }
                }
                if pending && (searching || (message.text.isEmpty && message.reasoning.isEmpty)) {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text(searching ? "正在搜索…" : (teamStatus ?? "正在生成…"))
                    }
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                if !message.text.isEmpty { MarkdownReply(text: message.text) }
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
                if !pending {
                    HStack(spacing: 17) {
                        if !message.text.isEmpty {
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
                        }
                        if let onRetry {
                            Button(action: onRetry) { Image(systemName: "arrow.clockwise") }
                                .accessibilityLabel("重新生成")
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

private struct MarkdownReply: View {
    let text: String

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
        return result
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
                } else {
                    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                    Text((try? AttributedString(markdown: block.text, options: options)) ?? AttributedString(block.text))
                        .font(.system(size: 16)).lineSpacing(4).textSelection(.enabled)
                }
            }
        }
    }
}
