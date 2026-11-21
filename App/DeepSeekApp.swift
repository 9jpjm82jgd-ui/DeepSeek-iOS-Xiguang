import AVFoundation
import Combine
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import VisionKit

@main
@MainActor
struct DeepSeekApp: App {
    var body: some Scene { WindowGroup { ChatView() } }
}

@MainActor
struct ChatView: View {
    private struct MarkdownExport: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private struct MessageEdit: Identifiable {
        let id: UUID
        let chatID: UUID
        let original: Message
    }

    @StateObject private var store = ChatStore()
    @AppStorage("thinking") private var thinking = true
    @AppStorage("thinkingEffort") private var thinkingEffort = ThinkingEffort.high
    @AppStorage("search") private var webSearch = true
    @AppStorage("richLayout") private var richLayout = true
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var inputFocused: Bool
    @State private var drawer = false
    @State private var query = ""
    @State private var settings = false
    @State private var keyDraft = ""
    @State private var keyError: String?
    @State private var renameTarget: Conversation?
    @State private var nameDraft = ""
    @State private var deleteTarget: Conversation?
    @State private var messageEdit: MessageEdit?
    @State private var showFavorites = false
    @State private var favoriteDestination: UUID?
    @State private var markdownExport: MarkdownExport?
    @State private var backupImport = false
    @State private var queuedBackup: URL?
    @State private var queuedBackupImport = false
    @State private var followOutput = true
    @State private var userScrolling = false
    @State private var submittedEdit: (target: MessageEdit, text: String, attachments: [Attachment])?
    @State private var transcriptRevision = UUID()
    @State private var holding = false
    @State private var uploadingAttachments = false
    @State private var showEffortPicker = false
    @State private var plugins = false
    @State private var pluginStatus: String?
    @State private var checkingPlugin = false
    @State private var pairScanner = false

    private var canSend: Bool {
        !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.attachments.isEmpty
    }

    private var activeEffort: ThinkingEffort? { thinking ? store.mode.allowed(thinkingEffort) : nil }

    var body: some View {
        GeometryReader { geometry in
            let drawerWidth = min(geometry.size.width * 0.825, 410)
            ZStack(alignment: .leading) {
                if drawer { sidebar(width: drawerWidth).transition(.opacity) }
                chatPage
                    .frame(width: geometry.size.width)
                    .background(Palette.page)
                    .clipShape(RoundedRectangle(cornerRadius: drawer ? 36 : 0))
                    .overlay {
                        if drawer {
                            RoundedRectangle(cornerRadius: 36).strokeBorder(Palette.border, lineWidth: 0.5)
                            Color.clear.contentShape(Rectangle()).onTapGesture { showDrawer(false) }
                        }
                    }
                    .shadow(color: .black.opacity(drawer ? 0.09 : 0), radius: 18, x: -5)
                    .scaleEffect(drawer ? 0.95 : 1, anchor: .leading)
                    .offset(x: drawer ? drawerWidth : 0)
                    .accessibilityHidden(drawer)

                if !drawer {
                    Color.clear.contentShape(Rectangle()).frame(width: 18)
                        .gesture(DragGesture(minimumDistance: 20).onEnded {
                            if $0.translation.width > 40 { showDrawer(true) }
                        })
                        .accessibilityHidden(true)
                }
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .tint(Palette.blue)
        .sheet(isPresented: $plugins) {
            NavigationStack {
                Form {
                    Section("本地电脑") {
                        Toggle("启用电脑插件", isOn: $store.computerEnabled)
                        TextField("服务地址，如 http://192.168.1.5:8765", text: $store.computerAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .keyboardType(.URL)
                        SecureField("连接密钥", text: $store.computerToken)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("扫码配对", systemImage: "qrcode.viewfinder") { pairScanner = true }
                        Button("测试连接") {
                            checkingPlugin = true
                            Task {
                                defer { checkingPlugin = false }
                                do {
                                    let result = try await RemoteComputer(address: store.computerAddress,
                                                                          token: store.computerToken).health()
                                    pluginStatus = result
                                } catch { pluginStatus = error.localizedDescription }
                            }
                        }
                        .disabled(checkingPlugin)
                        if checkingPlugin { ProgressView() }
                        if let pluginStatus { Text(pluginStatus).font(.footnote) }
                    }
                    Section {
                        NavigationLink("电脑工作任务") {
                            ComputerTasksPage(computer: RemoteComputer(address: store.computerAddress,
                                                                       token: store.computerToken))
                        }
                    }
                    Section {
                        Text("工作模式启用后，AI 可读取和修改配置的项目文件，并在电脑上执行命令和测试。")
                        Text("请在自己的电脑上运行配套服务，填写地址与连接密钥。电脑和手机需要能互相访问。")
                            .foregroundStyle(.secondary)
                        Text("命令以电脑当前账号权限运行，指定的项目目录不是命令沙箱。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("工作插件")
                .sheet(isPresented: $pairScanner) {
                    PairingScannerPage { value in
                        pairScanner = false
                        guard let pair = ComputerPairing(value) else {
                            pluginStatus = "请扫描汐光配对助手上的二维码。"
                            return
                        }
                        store.computerAddress = pair.address
                        store.computerToken = pair.token
                        store.computerEnabled = true
                        pluginStatus = "已填入配对信息，可以测试连接并保存。"
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            if RemoteComputer.saveToken(store.computerToken) {
                                plugins = false
                            } else {
                                pluginStatus = "无法保存连接密钥。"
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showFavorites) {
            FavoritesPage(store: store) { favorite in
                store.open(favorite.chatID)
                favoriteDestination = favorite.message.id
                showFavorites = false
            }
        }
        .sheet(item: $markdownExport) { item in
            MarkdownShareSheet(url: item.url)
                .onDisappear { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) }
        }
        .sheet(item: $messageEdit, onDismiss: resendSubmittedEdit) { edit in
            EditMessageSheet(original: edit.original, key: store.key, rich: richLayout,
                             onCancel: { messageEdit = nil }) { text, attachments in
                submittedEdit = (target: edit, text: text, attachments: attachments)
                messageEdit = nil
            }
        }
        .sheet(isPresented: $settings, onDismiss: {
            if let url = queuedBackup {
                queuedBackup = nil
                markdownExport = MarkdownExport(url: url)
            } else if queuedBackupImport {
                queuedBackupImport = false
                backupImport = true
            }
        }) {
            SettingsPage(key: $keyDraft, savedKey: store.key, richLayout: $richLayout, autoplay: $store.autoplay,
                         backup: {
                             do {
                                 let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                                 try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                                 let url = folder.appendingPathComponent("汐光回信备份.json")
                                 try store.backupData().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                                 settings = false
                                 queuedBackup = url
                             } catch { store.error = "备份失败。\(error.localizedDescription)" }
                         }, restore: { queuedBackupImport = true; settings = false }) {
                if store.saveKey(keyDraft) {
                    settings = false
                } else {
                    keyError = store.error
                    store.error = nil
                }
            } close: {
                settings = false
            }
            .presentationDragIndicator(.visible)
            .alert("无法保存设置", isPresented: Binding(get: { keyError != nil }, set: { if !$0 { keyError = nil } })) {
                Button("好", role: .cancel) { keyError = nil }
            } message: {
                Text(keyError ?? "")
            }
        }
        .fileImporter(isPresented: $backupImport, allowedContentTypes: [.json]) { result in
            do {
                try store.restoreBackup(from: result.get())
                transcriptRevision = UUID()
            } catch { store.error = "导入失败。\(error.localizedDescription)" }
        }
        .alert("重命名对话", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("对话名称", text: $nameDraft)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("保存") {
                if let target = renameTarget { store.rename(target.id, to: nameDraft) }
                renameTarget = nil
            }
        }
        .alert("删除这条对话？", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                if let target = deleteTarget { store.delete(target.id) }
                deleteTarget = nil
            }
        }
        .alert("提示", isPresented: Binding(get: { store.error != nil && !settings }, set: { if !$0 { store.error = nil } })) {
            Button("好", role: .cancel) { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                store.checkpointBeforeSuspension()
                if store.recording { Task { await store.finishRecording(discard: true) } }
            } else if phase == .active {
                store.resumeFromBackground()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { notification in
            guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  type == AVAudioSession.InterruptionType.began.rawValue else { return }
            store.stopSpeech()
        }
    }

    private var chatPage: some View {
        VStack(spacing: 0) {
            header
            if store.messages.isEmpty {
                GeometryReader { proxy in
                    Picker("会话模式", selection: Binding(get: { store.mode }, set: store.chooseMode)) {
                        ForEach(SessionMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 240)
                    .frame(width: proxy.size.width - 32)
                    .position(x: proxy.size.width / 2, y: proxy.size.height * 0.50)
                }
                .contentShape(Rectangle())
                .onTapGesture { inputFocused = false }
            } else {
                transcript
            }
            composer
        }
        .safeAreaPadding(.bottom, 2)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { showDrawer(true) } label: {
                MenuMark().stroke(style: StrokeStyle(lineWidth: 1.65, lineCap: .square))
                    .frame(width: 18, height: 13)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .modifier(HeaderGlass(shape: Circle()))
            .accessibilityLabel("历史对话")

            Spacer(minLength: 0)
            if let title = store.activeChat?.title {
                VStack(spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(store.mode.title).font(.caption2).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 0)

            HStack(spacing: 0) {
                Button { store.autoplay.toggle() } label: {
                    Image(systemName: store.autoplay ? "speaker.wave.2" : "speaker.slash")
                        .font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(store.autoplay ? "关闭自动朗读" : "开启自动朗读")
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    newChat()
                } label: {
                    NewChatMark()
                        .stroke(style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
                        .frame(width: 20, height: 20).frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("开启新对话")
                if store.mode == .work {
                    Button { pluginStatus = nil; plugins = true } label: {
                        Image(systemName: store.computerEnabled ? "puzzlepiece.extension.fill" : "puzzlepiece.extension")
                            .font(.system(size: 17)).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("工作插件")
                }
            }
            .modifier(HeaderGlass(shape: Capsule()))
        }
        .foregroundStyle(Palette.ink)
        .buttonStyle(.plain)
        .padding(.horizontal, 17)
        .padding(.top, 5)
        .padding(.bottom, 9)
    }

    private func resendSubmittedEdit() {
        guard let edit = submittedEdit else { return }
        submittedEdit = nil
        guard store.resendEdited(edit.target.id, in: edit.target.chatID, text: edit.text, attachments: edit.attachments,
                                 effort: activeEffort, search: webSearch) else {
            store.error = "暂时无法重新发送，请确认这条消息仍在当前对话中。"
            return
        }
        // A shorter history needs a fresh layout and scroll position after the editor closes.
        transcriptRevision = UUID()
    }

    private var transcript: some View {
        let completed = store.messages
        let generation = store.activeGeneration
        let requestedMessage = favoriteDestination
        // Keep the row identity and its disclosure state as a streaming reply becomes a saved message.
        let pendingReply = generation?.reply.id != completed.last?.id ? generation?.reply : nil
        let messages = completed + (pendingReply.map { [$0] } ?? [])
        let horizontalInset: CGFloat = 19
        return GeometryReader { viewport in
            let rowWidth = max(0, viewport.size.width - 2 * horizontalInset)
            ScrollViewReader { scroll in
                ScrollView {
                    // Use measured row heights when editing removes a large suffix of the conversation.
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(messages) { message in
                            let pending = message.id == pendingReply?.id
                            MessageView(message: message, contentWidth: rowWidth, pending: pending,
                                        searching: pending && generation?.searching == true,
                                        teamStatus: pending ? generation?.teamStatus : nil,
                                        isReading: store.readingMessageID == message.id,
                                        onRead: { requireKey { store.toggleSpeech(for: message) } },
                                        onRetry: completed.last?.id == message.id && !message.isUser && generation == nil
                                        ? { requireKey { store.retry(effort: activeEffort, search: webSearch) } } : nil,
                                        onEdit: message.isUser ? {
                                            guard let chatID = store.selected else { return }
                                            if store.activeGeneration != nil || store.working || store.recording || uploadingAttachments {
                                                store.error = "请等待当前操作结束后再编辑。"
                                                return
                                            }
                                            requireKey {
                                                inputFocused = false
                                                messageEdit = MessageEdit(id: message.id, chatID: chatID, original: message)
                                            }
                                        } : nil,
                                        onFavorite: pending ? nil : {
                                            if let chatID = store.selected {
                                                store.toggleFavorite(message.id, in: chatID)
                                            }
                                        },
                                        onExport: pending ? nil : {
                                            exportMarkdown(title: message.isUser ? "用户消息" : "AI 回复", messages: [message])
                                        },
                                        onContinue: completed.last?.id == message.id && !message.isUser
                                            && message.hasText && message.issue != nil && generation == nil ? {
                                            requireKey { store.continueReply(effort: activeEffort, search: webSearch) }
                                        } : nil)
                                .frame(width: rowWidth, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("latest")
                            .onGeometryChange(for: CGFloat.self) { geometry in
                                geometry.frame(in: .named("chatViewport")).maxY
                            } action: { bottom in
                                if userScrolling { followOutput = bottom <= viewport.size.height + 32 }
                            }
                    }
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, 12)
                    .frame(width: viewport.size.width, alignment: .leading)
                }
                .clipped()
                .scrollDismissesKeyboard(.interactively)
                .coordinateSpace(name: "chatViewport")
                .simultaneousGesture(DragGesture(minimumDistance: 3).onChanged { value in
                    userScrolling = true
                    if value.translation.height > 0 { followOutput = false }
                }.onEnded { _ in
                    userScrolling = false
                })
                .transaction { transaction in
                    if #available(iOS 18.0, *) {
                        // Let the reader control the offset while streamed text changes the content height.
                        transaction.scrollContentOffsetAdjustmentBehavior = .disabled
                    }
                }
                .onAppear {
                    if requestedMessage == nil && (pendingReply != nil || completed.count > 2) {
                        scroll.scrollTo("latest", anchor: .bottom)
                    }
                }
                .onChange(of: pendingReply?.id) { _, id in
                    if id != nil { followOutput = true; scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: pendingReply?.text.count) { _, _ in
                    if followOutput && !userScrolling { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: pendingReply?.reasoning.count) { _, _ in
                    if followOutput && !userScrolling { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: generation == nil) { _, finished in
                    if finished && followOutput && !userScrolling { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: requestedMessage, initial: true) { _, id in
                    if let id, completed.contains(where: { $0.id == id }) {
                        followOutput = false
                        scroll.scrollTo(id, anchor: .top)
                        favoriteDestination = nil
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        followOutput = true
                        scroll.scrollTo("latest", anchor: .bottom)
                    } label: {
                        Image(systemName: "arrow.down").font(.system(size: 14, weight: .semibold))
                            .frame(width: 33, height: 33).background(Glass(radius: 17))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("跳到最新回复")
                    .padding(.trailing, 28)
                    .padding(.bottom, 5)
                }
            }
        }
        .id(transcriptRevision)
        .id(store.selected)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 11) {
            attachmentStrip
            ZStack(alignment: .topLeading) {
                TextField("", text: $store.draft,
                          prompt: Text("发消息或按住说话").foregroundStyle(Palette.placeholder),
                          axis: .vertical)
                    .font(.system(size: 16))
                    .lineLimit(2...6)
                    .focused($inputFocused)
                    .accessibilityLabel("消息")
                    .padding(.horizontal, 4)
                    .padding(.top, 3)
                    .opacity(store.recording ? 0 : 1)
                if store.recording {
                    Label(holding ? "录音中 · 松开转写" : "录音中 · 点按结束", systemImage: "waveform")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(Palette.blue)
                        .padding(.vertical, 6)
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 1) {
                    TogglePill(label: activeEffort?.isUltra == true ? thinkingEffort.label : "深度思考",
                               symbol: "atom", isOn: $thinking)
                        .accessibilityValue(activeEffort?.label ?? "关闭")
                    effortMenu
                }
                TogglePill(label: "智能搜索", symbol: "globe", isOn: $webSearch)
                Spacer(minLength: 0)
                attachmentMenu
                composerAction
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 13)
        .padding(.bottom, 10)
        .background(Glass(radius: 27, composer: true))
        .padding(.horizontal, 12)
        .padding(.top, 5)
        .padding(.bottom, 0)
    }

    private var effortMenu: some View {
        Button {
            inputFocused = false
            showEffortPicker = true
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(activeEffort?.isPeakUltra == true ? Color.purple : (thinking ? Palette.blue : Palette.muted))
                .frame(width: 25, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("推理等级")
        .accessibilityValue(activeEffort?.label ?? "关闭")
        .sheet(isPresented: $showEffortPicker) {
            ReasoningPicker(levels: store.mode.efforts, selection: store.mode.allowed(thinkingEffort) ?? .high,
                            enabled: thinking) { effort in
                if thinkingEffort != effort || !thinking {
                    thinkingEffort = effort
                    thinking = true
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var attachmentStrip: some View {
        AttachmentStrip(items: store.attachments) { id in
            store.attachments.removeAll { $0.id == id }
        }
    }

    private var attachmentMenu: some View {
        AttachmentPickerMenu(key: store.key, rich: richLayout, destination: store.draftKey,
                             count: store.attachments.count, uploading: $uploadingAttachments,
                             configureKey: showSettings, onError: { store.error = $0 },
                             onUpload: { id, items in store.appendAttachments(items, to: id) })
            .disabled(store.working || store.recording)
            .foregroundStyle(Palette.ink)
    }

    @ViewBuilder private var composerAction: some View {
        if (store.working || uploadingAttachments) && !holding {
            ProgressView().frame(width: 34, height: 34)
        } else if store.activeGeneration != nil {
            Button { store.stop() } label: { actionImage("stop.fill", blue: true) }
                .buttonStyle(.plain).accessibilityLabel("停止生成")
        } else if canSend && !store.recording {
            Button {
                requireKey {
                    inputFocused = false
                    store.send(effort: activeEffort, search: webSearch)
                }
            } label: { actionImage("arrow.up", blue: true) }
                .buttonStyle(.plain).accessibilityLabel("发送")
        } else {
            Button { toggleRecord() } label: {
                if store.recording {
                    actionImage("stop.fill", blue: true)
                } else {
                    Image(systemName: "waveform.circle").font(.system(size: 25))
                        .foregroundStyle(Palette.ink).frame(width: 34, height: 34)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.recording ? "结束录音" : "语音输入")
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.25).onEnded { _ in
                guard !store.recording else { return }
                holding = true
                if store.key.isEmpty {
                    showSettings()
                } else {
                    inputFocused = false
                    Task {
                        await store.startRecording()
                        if !holding, store.recording { await store.finishRecording() }
                    }
                }
            }.sequenced(before: DragGesture(minimumDistance: 0)).onEnded { _ in
                guard holding else { return }
                holding = false
                if store.recording { Task { await store.finishRecording() } }
            })
        }
    }

    private func actionImage(_ label: String, blue: Bool) -> some View {
        Image(systemName: label).font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white).frame(width: 32, height: 32)
            .background(blue ? Palette.blue : Palette.ink, in: Circle())
            .frame(width: 34, height: 34)
    }

    private func sidebar(width: CGFloat) -> some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let chats = store.chats.sorted { $0.updated > $1.updated }.filter { chat in
            trimmed.isEmpty || chat.title.localizedCaseInsensitiveContains(trimmed)
                || chat.messages.contains { $0.text.localizedCaseInsensitiveContains(trimmed) }
        }
        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").font(.system(size: 18))
                    .foregroundStyle(Palette.placeholder)
                TextField("搜索对话内容...", text: $query)
                    .font(.system(size: 16)).submitLabel(.search)
                    .accessibilityLabel("搜索对话内容")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 15).frame(height: 48).background(Glass(radius: 24))
            .padding(.leading, 17).padding(.trailing, 25).padding(.top, 9)

            Button {
                showDrawer(false)
                showFavorites = true
            } label: {
                Label("消息收藏", systemImage: "bookmark")
                    .font(.system(size: 15, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .buttonStyle(.plain)
            .padding(.leading, 10).padding(.trailing, 24).padding(.top, 8)

            if chats.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Text(trimmed.isEmpty ? "暂无对话" : "没有匹配的对话")
                        .font(.system(size: 17, weight: .semibold))
                    if trimmed.isEmpty {
                        Text("你与汐光回信的对话\n将展示在这里")
                            .font(.system(size: 15)).lineSpacing(6).multilineTextAlignment(.center)
                            .foregroundStyle(Palette.muted)
                        Button { newChat() } label: {
                            Text("开启新对话").font(.system(size: 15, weight: .medium))
                                .padding(.horizontal, 15).frame(height: 43)
                                .foregroundStyle(.white).background(Palette.blue, in: Capsule())
                        }
                        .buttonStyle(.plain).padding(.top, 6)
                    }
                }
                .padding(.trailing, 9)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        Button { newChat() } label: {
                            Label("开启新对话", systemImage: "plus.message")
                                .font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.blue)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        }
                        .buttonStyle(.plain)
                        ForEach(chats) { chat in
                            Button {
                                store.open(chat.id)
                                showDrawer(false)
                            } label: {
                                Text(chat.title).lineLimit(1).font(.system(size: 15))
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                    .background(store.selected == chat.id ? Palette.blue.opacity(0.10) : .clear,
                                                in: RoundedRectangle(cornerRadius: 13))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("重命名", systemImage: "pencil") { nameDraft = chat.title; renameTarget = chat }
                                Button("导出 Markdown", systemImage: "doc.text") {
                                    exportMarkdown(title: chat.title, messages: chat.messages)
                                }
                                Button("删除", systemImage: "trash", role: .destructive) { deleteTarget = chat }
                            }
                        }
                    }
                    .padding(.leading, 10).padding(.trailing, 24).padding(.top, 13)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            Button { showSettings() } label: {
                HStack(spacing: 13) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 31)).foregroundStyle(Palette.placeholder)
                    Text(store.key.isEmpty ? "未配置 API Key" : "DeepSeek API")
                        .font(.system(size: 16)).lineLimit(1)
                    Spacer()
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Palette.placeholder)
                }
                .frame(height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 16).padding(.trailing, 25).padding(.bottom, 14)
            .accessibilityLabel("API 设置")
        }
        .frame(width: width)
        .foregroundStyle(Palette.ink)
        .gesture(DragGesture(minimumDistance: 25).onEnded {
            if $0.translation.width < -45 && abs($0.translation.height) < 35 { showDrawer(false) }
        })
    }

    private func showDrawer(_ visible: Bool) {
        inputFocused = false
        if store.recording { Task { await store.finishRecording(discard: true) } }
        withAnimation(.easeInOut(duration: 0.25)) { drawer = visible }
    }

    private func newChat() {
        store.newChat()
        showDrawer(false)
    }

    private func exportMarkdown(title: String, messages: [Message]) {
        let exchange = messages.map { message in
            var sections = [message.isUser ? "## 用户" : "## AI"]
            if message.hasText { sections.append(message.text) }
            if !message.attachments.isEmpty {
                sections.append("附件\n" + message.attachments.map { "- \($0.name)" }.joined(separator: "\n"))
            }
            if !message.sources.isEmpty {
                sections.append("来源\n" + message.sources.map { "- \($0.title) — \($0.url.absoluteString)" }
                    .joined(separator: "\n"))
            }
            if let issue = message.issue { sections.append("> \(issue)") }
            return sections.joined(separator: "\n\n")
        }
        let heading = title.split(whereSeparator: \.isNewline).joined(separator: " ")
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let safeTitle = heading.components(separatedBy: forbidden).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let filename = safeTitle.isEmpty ? "汐光回信" : String(safeTitle.prefix(45))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(filename).appendingPathExtension("md")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let content = (["# \(heading)"] + exchange).joined(separator: "\n\n---\n\n") + "\n"
            try content.write(to: url, atomically: true, encoding: .utf8)
            markdownExport = MarkdownExport(url: url)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            store.error = "无法导出 Markdown。\(error.localizedDescription)"
        }
    }

    private func showSettings() {
        keyDraft = store.key
        settings = true
    }

    private func requireKey(_ action: () -> Void) {
        if store.key.isEmpty { showSettings() } else { action() }
    }

    private func toggleRecord() {
        if holding { return }
        if store.recording {
            Task { await store.finishRecording() }
        } else {
            requireKey {
                inputFocused = false
                Task { await store.startRecording() }
            }
        }
    }


}

private extension ThinkingEffort {
    var isPeakUltra: Bool { self == .ultraXMax || self == .ultraSmart }
}

private struct ReasoningPicker: View {
    let levels: [ThinkingEffort]
    let selection: ThinkingEffort
    let enabled: Bool
    let select: (ThinkingEffort) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var position: Int {
        levels.firstIndex(of: selection == .ultraSmart ? .ultraXMax : selection) ?? 0
    }

    private var color: Color { selection.isPeakUltra ? .purple : Palette.blue }

    private var reasoningSlider: some View {
        ReasoningSlider(position: position, count: levels.count, tint: color,
                        valueLabel: enabled ? selection.label : "关闭") { index in
            // Selecting the final stop again should preserve an active Ultra Smart mode.
            if index != position || !enabled { select(levels[index]) }
        }
    }

    private var symbol: String {
        switch selection {
        case .low, .high, .max: return "gauge.with.dots.needle.50percent"
        case .ultraX5, .ultraX10: return "bolt.fill"
        case .ultraX20: return "sparkles"
        case .ultraXMax: return "sparkle"
        case .ultraSmart: return "wand.and.stars"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text("推理等级").font(.headline)
                    Spacer()
                    Button("完成") { dismiss() }
                }

                ZStack {
                    if selection.isPeakUltra {
                        Circle()
                            .fill(RadialGradient(colors: [color.opacity(0.30), .clear],
                                                 center: .center, startRadius: 4, endRadius: 44))
                            .frame(width: 88, height: 88)
                        Image(systemName: "sparkle")
                            .font(.system(size: 11))
                            .offset(x: -32, y: -12)
                        Image(systemName: "sparkle")
                            .font(.system(size: 15))
                            .offset(x: 30, y: 16)
                    }
                    Image(systemName: symbol)
                        .font(.system(size: 30, weight: .medium))
                        .symbolEffect(.bounce, value: reduceMotion || !selection.isUltra ? nil : selection)
                }
                .foregroundStyle(color)
                .frame(height: 70)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: selection)
                .accessibilityHidden(true)

                HStack(spacing: 10) {
                    Text(enabled ? selection.label : "深度思考已关闭")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(color)
                        .accessibilityAddTraits(.isHeader)
                    if levels[position] == .ultraXMax {
                        Button {
                            select(enabled && selection == .ultraSmart ? .ultraXMax : .ultraSmart)
                        } label: {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(enabled && selection == .ultraSmart ? Color.white : color)
                                .frame(width: 44, height: 44)
                                .background(enabled && selection == .ultraSmart ? color : color.opacity(0.13), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Ultra Smart")
                        .accessibilityValue(enabled && selection == .ultraSmart ? "开启" : "关闭")
                        .accessibilityHint("双击切换 Ultra Smart 和 Ultra XMax")
                    }
                }
                .frame(minHeight: 44)

                VStack(spacing: 4) {
                    reasoningSlider

                    HStack(spacing: 0) {
                        ForEach(Array(levels.enumerated()), id: \.element) { index, level in
                            Button { select(level) } label: {
                                Text(level.label.replacingOccurrences(of: "Ultra ", with: ""))
                                    .font(.caption.weight(index == position && enabled ? .bold : .medium))
                                    .foregroundStyle(index == position && enabled ? color : Palette.muted)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(level.label)
                            .accessibilityAddTraits(index == position && enabled ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
        }
        .background(Palette.page)
    }
}

private struct ReasoningSlider: View {
    let position: Int
    let count: Int
    let tint: Color
    let valueLabel: String
    let select: (Int) -> Void

    @GestureState private var isTracking = false
    @State private var dragProgress: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    private var lastStop: Int { count - 1 }
    private var stopProgress: CGFloat { CGFloat(position) / CGFloat(lastStop) }
    private var progress: CGFloat { dragProgress ?? stopProgress }
    private var snapAnimation: Animation? { reduceMotion ? nil : .spring(duration: 0.24, bounce: 0) }

    var body: some View {
        GeometryReader { geometry in
            let inset = max(14, geometry.size.width / (2 * CGFloat(count)))
            let width = max(1, geometry.size.width - 2 * inset)
            let centerY = geometry.size.height / 2
            let rtl = layoutDirection == .rightToLeft
            let thumbX = inset + width * (rtl ? 1 - progress : progress)
            let startX = rtl ? inset + width : inset
            let stopX = inset + width * (rtl ? 1 - stopProgress : stopProgress)

            ZStack {
                Capsule()
                    .fill(Palette.muted.opacity(0.22))
                    .frame(width: width, height: 6)
                    .position(x: inset + width / 2, y: centerY)
                Capsule()
                    .fill(tint)
                    .frame(width: width * progress, height: 6)
                    .position(x: (startX + thumbX) / 2, y: centerY)
                Circle()
                    .fill(Color(uiColor: .systemBackground))
                    .overlay { Circle().strokeBorder(tint, lineWidth: 2) }
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                    .frame(width: 27, height: 27)
                    .scaleEffect(isTracking && !reduceMotion ? 1.12 : 1)
                    .position(x: thumbX, y: centerY)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTracking) { _, tracking, _ in tracking = true }
                    .onChanged { drag in
                        var transaction = Transaction(animation: nil)
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            dragProgress = fraction(for: drag, stopX: stopX, inset: inset, width: width, rightToLeft: rtl)
                        }
                    }
                    .onEnded { drag in
                        let released = fraction(for: drag, stopX: stopX, inset: inset, width: width, rightToLeft: rtl)
                        withAnimation(snapAnimation) {
                            select(Int((released * CGFloat(lastStop)).rounded()))
                            dragProgress = nil
                        }
                    }
            )
        }
        .frame(height: 44)
        .onChange(of: isTracking) { _, tracking in
            // An interrupted gesture returns to the last committed stop.
            if !tracking, dragProgress != nil {
                withAnimation(snapAnimation) { dragProgress = nil }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("推理等级")
        .accessibilityValue(valueLabel)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: select(min(lastStop, position + 1))
            case .decrement: select(max(0, position - 1))
            @unknown default: break
            }
        }
    }

    private func fraction(for drag: DragGesture.Value, stopX: CGFloat, inset: CGFloat,
                          width: CGFloat, rightToLeft: Bool) -> CGFloat {
        // Grabbing the thumb off-center should not jump to the finger.
        let grabbedThumb = abs(drag.startLocation.x - stopX) <= 22
        let x = grabbedThumb ? stopX + drag.translation.width : drag.location.x
        let fraction = min(1, max(0, (x - inset) / width))
        return rightToLeft ? 1 - fraction : fraction
    }
}

private struct FavoritesPage: View {
    @ObservedObject var store: ChatStore
    let onOpen: (ChatStore.Favorite) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = store.favorites.filter { item in
            search.isEmpty || item.title.localizedCaseInsensitiveContains(search)
                || item.message.text.localizedCaseInsensitiveContains(search)
                || item.message.attachments.contains { $0.name.localizedCaseInsensitiveContains(search) }
        }
        NavigationStack {
            List(results) { item in
                Button { onOpen(item) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(verbatim: item.message.hasText ? item.message.text : item.message.attachments.map(\.name).joined(separator: "、"))
                            .lineLimit(3)
                    }
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("取消收藏", systemImage: "bookmark.slash", role: .destructive) {
                        store.toggleFavorite(item.id, in: item.chatID)
                    }
                }
            }
            .overlay {
                if results.isEmpty {
                    ContentUnavailableView(search.isEmpty ? "暂无收藏" : "没有匹配的收藏",
                                           systemImage: search.isEmpty ? "bookmark" : "magnifyingglass")
                }
            }
            .searchable(text: $query, prompt: "搜索收藏")
            .navigationTitle("消息收藏")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct MarkdownShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct EditMessageSheet: View {
    let original: Message
    let key: String
    let rich: Bool
    let onCancel: () -> Void
    let onSend: (String, [Attachment]) -> Void
    @State private var text: String
    @State private var attachments: [Attachment]
    @State private var uploading = false
    @State private var uploadError: String?
    @FocusState private var focused: Bool

    init(original: Message, key: String, rich: Bool, onCancel: @escaping () -> Void,
         onSend: @escaping (String, [Attachment]) -> Void) {
        self.original = original
        self.key = key
        self.rich = rich
        self.onCancel = onCancel
        self.onSend = onSend
        _text = State(initialValue: original.text)
        _attachments = State(initialValue: original.attachments)
    }

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSubmit = (!trimmed.isEmpty || !attachments.isEmpty)
            && (trimmed != original.text || !attachments.isEmpty || !original.attachments.isEmpty)
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("重新发送会清除这条消息之后的内容。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                TextEditor(text: $text)
                    .focused($focused)
                    .accessibilityLabel("消息内容")
                AttachmentStrip(items: attachments) { id in
                    attachments.removeAll { $0.id == id }
                }
                HStack(spacing: 10) {
                    AttachmentPickerMenu(key: key, rich: rich, destination: original.id.uuidString,
                                         count: attachments.count, uploading: $uploading,
                                         onError: { uploadError = $0 },
                                         onUpload: { _, items in attachments.append(contentsOf: items) })
                    if uploading { ProgressView("正在添加附件…").font(.footnote) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .navigationTitle("编辑消息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel).disabled(uploading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("重新发送") {
                        focused = false
                        onSend(trimmed, attachments)
                    }
                    .disabled(uploading || !canSubmit)
                }
            }
            .alert("部分附件未添加", isPresented: Binding(
                get: { uploadError != nil }, set: { if !$0 { uploadError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: { Text(uploadError ?? "") }
        }
        .defaultFocus($focused, !original.text.isEmpty)
        .interactiveDismissDisabled(uploading)
    }
}

private struct AttachmentStrip: View {
    let items: [Attachment]
    let remove: (UUID) -> Void

    var body: some View {
        if !items.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(items) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.isPhoto ? "photo" : "doc")
                            Text(item.name).lineLimit(1)
                            Button {
                                remove(item.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .accessibilityLabel("移除\(item.name)")
                        }
                        .font(.system(size: 12))
                        .padding(8)
                        .background(Palette.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

@MainActor
private struct AttachmentPickerMenu: View {
    let key: String
    let rich: Bool
    let destination: String
    let count: Int
    @Binding var uploading: Bool
    var configureKey: (() -> Void)? = nil
    let onError: (String) -> Void
    let onUpload: (String, [Attachment]) -> Void
    @State private var photos: [PhotosPickerItem] = []
    @State private var photoPicker = false
    @State private var filePicker = false
    @State private var camera = false

    private var remaining: Int { max(0, ChatStore.attachmentLimit - count) }

    var body: some View {
        Menu {
            if key.isEmpty {
                if let configureKey { Button("配置 API Key", systemImage: "key", action: configureKey) }
            } else {
                Button("照片", systemImage: "photo") { photoPicker = true }
                Button("拍照", systemImage: "camera") {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { camera = true }
                    else { onError("当前设备无法使用相机。") }
                }
                Button("文件", systemImage: "folder") { filePicker = true }
            }
        } label: {
            Image(systemName: "plus.circle")
                .font(.system(size: 25, weight: .regular))
                .frame(width: 34, height: 34)
        }
        .accessibilityLabel("添加附件")
        .disabled(uploading || remaining == 0 || (key.isEmpty && configureKey == nil))
        .photosPicker(isPresented: $photoPicker, selection: $photos,
                      maxSelectionCount: max(1, remaining), selectionBehavior: .ordered, matching: .images)
        .onChange(of: photos) { _, selection in
            guard !selection.isEmpty else { return }
            photos = []
            let batch = Array(selection.prefix(remaining))
            upload(names: batch.indices.map { "照片 \($0 + 1).jpg" }) { service, index, name in
                guard let data = try await batch[index].loadTransferable(type: Data.self) else {
                    throw DeepSeekAPI.Failure(message: "无法打开所选照片。")
                }
                let jpeg = try autoreleasepool {
                    guard let image = UIImage(data: data) else {
                        throw DeepSeekAPI.Failure(message: "无法打开所选照片。")
                    }
                    return try Self.photoData(image)
                }
                return try await service.upload(name: name, mime: "image/jpeg", data: jpeg,
                                                photo: true, rich: false)
            }
        }
        .fileImporter(isPresented: $filePicker, allowedContentTypes: [.item]) { result in
            switch result {
            case let .success(url):
                upload(names: [url.lastPathComponent]) { service, _, name in
                    let ext = url.pathExtension.lowercased()
                    if ["zip", "rar", "7z", "tar", "gz"].contains(ext) {
                        throw DeepSeekAPI.Failure(message: "请先解压缩，再添加要发送的文件。")
                    }
                    let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
                    let isPhoto = ["jpg", "jpeg", "png", "webp", "gif"].contains(ext)
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let limit = 32 * 1024 * 1024
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= limit else { throw DeepSeekAPI.Failure(message: "单个附件上限为 32 MiB。") }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    guard data.count <= limit else { throw DeepSeekAPI.Failure(message: "单个附件上限为 32 MiB。") }
                    return try await service.upload(name: name, mime: mime, data: data, photo: isPhoto, rich: rich)
                }
            case let .failure(error): onError(error.localizedDescription)
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { image in
                camera = false
                guard let image else { return }
                upload(names: ["照片.jpg"]) { service, _, name in
                    let data = try Self.photoData(image)
                    return try await service.upload(name: name, mime: "image/jpeg", data: data,
                                                    photo: true, rich: false)
                }
            }
            .ignoresSafeArea()
        }
    }

    private func upload(names: [String],
                        transfer: @escaping (DeepSeekAPI, Int, String) async throws -> Attachment) {
        guard !key.isEmpty, !uploading, !names.isEmpty, names.count <= remaining else { return }
        uploading = true
        let service = DeepSeekAPI(key: key)
        Task {
            defer { uploading = false }
            var uploaded: [Attachment] = []
            var failures: [String] = []
            for (index, name) in names.enumerated() {
                do { uploaded.append(try await transfer(service, index, name)) }
                catch { failures.append("\(name) · \(error.localizedDescription)") }
            }
            if !uploaded.isEmpty { onUpload(destination, uploaded) }
            if !failures.isEmpty { onError(failures.joined(separator: "\n")) }
        }
    }

    private static func photoData(_ photo: UIImage) throws -> Data {
        let longest = max(photo.size.width, photo.size.height)
        guard longest > 0 else { throw DeepSeekAPI.Failure(message: "无法打开所选照片。") }
        let factor = min(1, 2400 / longest)
        let size = CGSize(width: max(1, photo.size.width * factor), height: max(1, photo.size.height * factor))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            photo.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = image.jpegData(compressionQuality: 0.90), data.count <= 32 * 1024 * 1024 else {
            throw DeepSeekAPI.Failure(message: "照片转换失败。")
        }
        return data
    }
}

private struct SettingsPage: View {
    @Binding var key: String
    let savedKey: String
    @Binding var richLayout: Bool
    @Binding var autoplay: Bool
    var backup: () -> Void
    var restore: () -> Void
    var save: () -> Void
    var close: () -> Void
    @AppStorage("voice") private var voice = "stella"
    @State private var showKey = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Group {
                            if showKey { TextField("sk-…", text: $key) }
                            else { SecureField("sk-…", text: $key) }
                        }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button { showKey.toggle() } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showKey ? "隐藏密钥" : "显示密钥")
                    }
                    LabeledContent("模型", value: "DeepSeek V4.1 Flash")
                    Link("获取 DeepSeek API Key", destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                } header: {
                    Text("DeepSeek API")
                } footer: {
                    Text("密钥保存在本机钥匙串。对话、录音及附件会发送至 DeepSeek API，按 API 账户计费。")
                }
                BalanceSection(key: savedKey)
                Section("对话") {
                    Toggle("保留文档图表", isOn: $richLayout)
                    Toggle("自动朗读回复", isOn: $autoplay)
                    Picker("朗读音色", selection: $voice) {
                        Text("Stella").tag("stella")
                        Text("Tide").tag("tide")
                    }
                }
                Section {
                    Button("导出完整备份", systemImage: "square.and.arrow.up", action: backup)
                    Button("导入备份", systemImage: "square.and.arrow.down", action: restore)
                } header: {
                    Text("备份与恢复")
                } footer: {
                    Text("备份包含对话、收藏和草稿。导入会合并记录，同一对话以备份为准。附件保存的是远程引用，失效后需要重新上传。")
                }
            }
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭", action: close) }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.semibold) }
            }
        }
    }
}

private struct BalanceSection: View {
    let key: String
    @State private var balance: DeepSeekAPI.AccountBalance?
    @State private var updatedAt: Date?
    @State private var loading = false
    @State private var error: String?
    @State private var refreshID = UUID()

    var body: some View {
        Section("API 余额") {
            if key.isEmpty {
                Text("保存 DeepSeek API Key 后即可查询余额。")
                    .foregroundStyle(.secondary)
            } else {
                if let balance {
                    ForEach(Array(balance.balanceInfos.enumerated()), id: \.offset) { _, amount in
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent("可用余额", value: "\(amount.totalBalance) \(amount.currency)")
                                .fontWeight(.semibold)
                            LabeledContent("充值余额", value: amount.toppedUpBalance)
                            LabeledContent("赠金余额", value: amount.grantedBalance)
                        }
                        .monospacedDigit()
                    }
                    if balance.balanceInfos.isEmpty {
                        Text("DeepSeek 暂未返回余额明细。").foregroundStyle(.secondary)
                    }
                    if !balance.isAvailable {
                        Text("当前账户余额不足以调用 API。").foregroundStyle(.secondary)
                    }
                }
                if let updatedAt {
                    Text("上次查询 \(updatedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    refreshID = UUID()
                } label: {
                    HStack {
                        Label("刷新余额", systemImage: "arrow.clockwise")
                        if loading {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(loading)
            }
        }
        .task(id: refreshID) {
            guard !key.isEmpty else { return }
            loading = true
            error = nil
            defer { if !Task.isCancelled { loading = false } }
            do {
                let result = try await DeepSeekAPI(key: key).balance()
                try Task.checkCancellation()
                balance = result
                updatedAt = Date()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(finish: @escaping (UIImage?) -> Void) { self.finish = finish }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}

private struct ComputerPairing: Decodable {
    let format: String
    let address: String
    let token: String

    init?(_ value: String) {
        guard value.utf8.count < 1024,
              let pair = try? JSONDecoder().decode(Self.self, from: Data(value.utf8)),
              pair.format == "xiguang-pair-v1",
              pair.token.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              let url = URLComponents(string: pair.address), url.scheme == "http",
              let host = url.host, host.range(of: "^([0-9]{1,3}\\.){3}[0-9]{1,3}$", options: .regularExpression) != nil,
              let port = url.port, (1...65535).contains(port),
              url.user == nil, url.password == nil, url.path.isEmpty, url.query == nil, url.fragment == nil
        else { return nil }
        self = pair
    }
}

private struct PairingScannerPage: View {
    let onScan: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var authorized = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if authorized {
                    ComputerQRScanner(onScan: onScan, onError: { error = $0; authorized = false })
                } else if let error {
                    ContentUnavailableView("无法扫码", systemImage: "camera", description: Text(error))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("扫码配对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
        }
        .task {
            guard DataScannerViewController.isSupported else {
                error = "当前设备可使用手动配对。"
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            authorized = allowed && DataScannerViewController.isAvailable
            if !authorized { error = "请在系统设置允许相机访问，或手动输入地址和校验码。" }
        }
    }
}

private struct ComputerQRScanner: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan, onError: onError) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                recognizesMultipleItems: false)
        scanner.delegate = context.coordinator
        let coordinator = context.coordinator
        Task { @MainActor in
            do {
                try scanner.startScanning()
            } catch {
                coordinator.onError("相机暂时不可用，可以手动输入配对信息。")
            }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onScan: (String) -> Void
        let onError: (String) -> Void
        var scanned = false

        init(onScan: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
            self.onScan = onScan
            self.onError = onError
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !scanned else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    scanned = true
                    scanner.stopScanning()
                    onScan(value)
                    break
                }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            onError("相机暂时不可用，可以手动输入配对信息。")
        }
    }
}

private struct ComputerTasksPage: View {
    let computer: RemoteComputer
    @State private var tasks: [ComputerTask] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.secondary) }
            if !loaded, error == nil { ProgressView() }
            if loaded, tasks.isEmpty, error == nil { Text("这个项目暂无工作记录。").foregroundStyle(.secondary) }
            ForEach(tasks) { task in
                NavigationLink {
                    ComputerTaskPage(computer: computer, id: task.id)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.statusLabel)
                        Text(Date(timeIntervalSince1970: task.started), format: .dateTime.month().day().hour().minute().second())
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("电脑工作任务")
        .task {
            while !Task.isCancelled {
                do {
                    tasks = try await computer.tasks()
                    loaded = true
                    error = nil
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct ComputerTaskPage: View {
    let computer: RemoteComputer
    let id: UUID
    @State private var detail: ComputerTaskDetails?
    @State private var error: String?
    @State private var undoTarget: ComputerTaskDetails.Change?
    @State private var undoError: String?
    @State private var undoing = false

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.secondary) }
            if let detail {
                Section("执行步骤") {
                    if detail.steps.isEmpty { Text("暂无电脑操作。").foregroundStyle(.secondary) }
                    ForEach(Array(detail.steps.enumerated()), id: \.offset) { _, step in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(step.label).font(.subheadline.monospaced())
                            let duration = Int(max(0, (step.finished ?? Date().timeIntervalSince1970) - step.started))
                            Text(step.exitCode.map { "\(duration) 秒 · 退出码 \($0)" }
                                 ?? "\(duration) 秒").font(.footnote).foregroundStyle(.secondary)
                            if !step.log.isEmpty {
                                Text(step.log).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                }
                Section("文件改动") {
                    if detail.changes.isEmpty { Text("暂无可预览的改动。").foregroundStyle(.secondary) }
                    ForEach(detail.changes) { change in
                        NavigationLink {
                            ComputerDiffPage(computer: computer, id: id, change: change)
                        } label: {
                            Text(change.path)
                            if change.undone { Text("已撤销").foregroundStyle(.secondary) }
                        }
                        .swipeActions {
                            if !change.undone, ["completed", "interrupted"].contains(detail.status), !undoing {
                                Button("撤销", role: .destructive) { undoTarget = change }
                            }
                        }
                    }
                    if detail.limited {
                        Text("部分体积较大或非文本文件的改动无法记录。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else if error == nil {
                ProgressView()
            }
        }
        .navigationTitle("工作详情")
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .confirmationDialog("撤销文件改动？", isPresented: Binding(
            get: { undoTarget != nil }, set: { if !$0 { undoTarget = nil } }
        ), presenting: undoTarget) { change in
            Button("撤销", role: .destructive) {
                undoing = true
                Task {
                    defer { undoing = false }
                    do {
                        try await computer.undo(id, index: change.index)
                        await refresh()
                    } catch { undoError = error.localizedDescription }
                }
            }
        } message: { change in
            Text("恢复该任务开始修改此文件之前的版本。\n\(change.path)")
        }
        .alert("撤销失败", isPresented: Binding(
            get: { undoError != nil }, set: { if !$0 { undoError = nil } }
        )) { Button("好", role: .cancel) {} } message: { Text(undoError ?? "") }
    }

    private func refresh() async {
        do {
            detail = try await computer.details(id)
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

private struct ComputerDiffPage: View {
    let computer: RemoteComputer
    let id: UUID
    let change: ComputerTaskDetails.Change
    @State private var patch: String?
    @State private var error: String?

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            if let patch {
                Text(patch.isEmpty ? "文件内容一致。" : patch)
                    .font(.footnote.monospaced()).textSelection(.enabled).padding()
            } else if let error {
                Text(error).padding()
            } else {
                ProgressView().padding()
            }
        }
        .navigationTitle("改动预览")
        .task {
            do { patch = try await computer.diff(id, index: change.index) }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
