import AVFoundation
import Combine
import Foundation
import Security
import UIKit

@MainActor
final class ChatStore: ObservableObject {
    private struct ComposerDraft: Codable {
        let text: String
        let attachments: [Attachment]
    }
    private struct Backup: Codable {
        let format: String
        let version: Int
        let chats: [Conversation]
        let drafts: [String: ComposerDraft]
    }

    struct Favorite: Identifiable {
        let chatID: UUID
        let title: String
        let message: Message
        let savedAt: Date
        var id: UUID { message.id }
    }

    struct Generation {
        var reply: Message
        var searching = false
        var teamStatus: String?
    }

    @Published private(set) var chats: [Conversation] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var mode = SessionMode.chat
    @Published var computerEnabled = UserDefaults.standard.bool(forKey: "computerEnabled") {
        didSet { UserDefaults.standard.set(computerEnabled, forKey: "computerEnabled") }
    }
    @Published var computerAddress = UserDefaults.standard.string(forKey: "computerAddress") ?? "" {
        didSet { UserDefaults.standard.set(computerAddress, forKey: "computerAddress") }
    }
    @Published var computerToken = RemoteComputer.loadToken()
    @Published private(set) var activeGeneration: Generation?
    @Published private(set) var working = false
    @Published private(set) var recording = false
    @Published private(set) var readingMessageID: UUID?
    @Published var error: String?
    @Published var key = ""
    @Published var draft = "" { didSet { if draft != oldValue { updateDraft() } } }
    @Published var attachments: [Attachment] = [] { didSet { updateDraft() } }
    @Published var autoplay = UserDefaults.standard.bool(forKey: "autoplay") {
        didSet {
            UserDefaults.standard.set(autoplay, forKey: "autoplay")
            if !autoplay { stopSpeech() }
        }
    }

    private let historyURL = URL.applicationSupportDirectory.appendingPathComponent("DeepSeekAPI/chats.json")
    private let draftsURL = URL.applicationSupportDirectory.appendingPathComponent("DeepSeekAPI/drafts.json")
    private let restoreURL = URL.applicationSupportDirectory.appendingPathComponent("DeepSeekAPI/restore.json")
    private var generations: [UUID: Generation] = [:]
    private var responseTasks: [UUID: Task<Void, Never>] = [:]
    private var generationBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var backgroundDeadline: ContinuousClock.Instant?
    private var backgroundStopTask: Task<Void, Never>?
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var playbackDelegate: PlaybackDelegate?
    private var speechTask: Task<Void, Never>?
    private var speechID: UUID?
    private var mayWriteHistory = true
    private var draftID = UUID()
    private var drafts: [String: ComposerDraft] = [:]
    private var draftSaveTask: Task<Void, Never>?
    private var draftsDirty = false
    private var restoringDraft = false
    private var mayWriteDrafts = true
    private var lastCheckpoint = Date.distantPast
    private var computerTaskOwner: UUID?
    private var draftKey: String { selected?.uuidString ?? (mode == .chat ? "new" : "new-work") }

    var activeChat: Conversation? { chats.first { $0.id == selected } }
    var messages: [Message] { activeChat?.messages ?? [] }
    var favorites: [Favorite] {
        chats.flatMap { chat in
            chat.messages.compactMap { message in
                message.savedAt.map { Favorite(chatID: chat.id, title: chat.title, message: message, savedAt: $0) }
            }
        }.sorted { $0.savedAt > $1.savedAt }
    }

    init() {
        key = Keychain.load()
        do {
            if FileManager.default.fileExists(atPath: restoreURL.path) {
                let restored = try JSONDecoder().decode(Backup.self, from: Data(contentsOf: restoreURL))
                guard restored.format == "xiguang-backup", restored.version == 1 else {
                    throw DeepSeekAPI.Failure(message: "备份恢复记录格式不兼容。")
                }
                try JSONEncoder().encode(restored.chats).write(to: historyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                try JSONEncoder().encode(restored.drafts).write(to: draftsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                try FileManager.default.removeItem(at: restoreURL)
            }
            if FileManager.default.fileExists(atPath: historyURL.path) {
                chats = try JSONDecoder().decode([Conversation].self, from: Data(contentsOf: historyURL))
                for chatIndex in chats.indices {
                    if let last = chats[chatIndex].messages.last, last.isUser {
                        chats[chatIndex].messages.append(Message(isUser: false, text: "", issue: "上次生成已中断。"))
                    }
                }
            }
        } catch {
            mayWriteHistory = false
            if FileManager.default.fileExists(atPath: restoreURL.path) { mayWriteDrafts = false }
            self.error = "无法读取本机对话记录，本次打开期间将暂停写入历史。"
        }
        do {
            if FileManager.default.fileExists(atPath: draftsURL.path) {
                drafts = try JSONDecoder().decode([String: ComposerDraft].self, from: Data(contentsOf: draftsURL))
                restoreDraft()
            }
        } catch {
            mayWriteDrafts = false
            if self.error == nil { self.error = "无法读取本机草稿。" }
        }
    }

    func saveKey(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            error = "API Key 中不能有空格或换行。"
            return false
        }
        guard Keychain.save(trimmed) else {
            error = "无法保存 API Key 到钥匙串。"
            return false
        }
        key = trimmed
        return true
    }

    func open(_ id: UUID?) {
        guard selected != id else { return }
        persistDrafts()
        selected = id
        mode = activeChat?.mode ?? .chat
        activeGeneration = id.flatMap { generations[$0] }
        draftID = UUID()
        restoreDraft()
        stopSpeech()
    }

    func newChat() {
        open(nil)
    }

    func chooseMode(_ mode: SessionMode) {
        guard selected == nil, activeGeneration == nil else { return }
        persistDrafts()
        self.mode = mode
        draftID = UUID()
        restoreDraft()
    }

    func toggleFavorite(_ messageID: UUID, in chatID: UUID) {
        guard let chatIndex = chats.firstIndex(where: { $0.id == chatID }),
              let messageIndex = chats[chatIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
        let saved = chats[chatIndex].messages[messageIndex].savedAt != nil
        chats[chatIndex].messages[messageIndex].savedAt = saved ? nil : Date()
        persist()
    }

    func backupData() throws -> Data {
        let backup = Backup(format: "xiguang-backup", version: 1, chats: historySnapshot(), drafts: drafts)
        return try JSONEncoder().encode(backup)
    }

    func restoreBackup(from url: URL) throws {
        guard generations.isEmpty, !working, !recording, mayWriteHistory, mayWriteDrafts else {
            throw DeepSeekAPI.Failure(message: "请等待所有会话生成和附件处理结束后再导入备份。")
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 100 * 1024 * 1024 else {
            throw DeepSeekAPI.Failure(message: "备份文件超过 100 MiB。")
        }
        let data = try Data(contentsOf: url)
        guard data.count <= 100 * 1024 * 1024 else { throw DeepSeekAPI.Failure(message: "备份文件过大。") }
        let backup = try JSONDecoder().decode(Backup.self, from: data)
        guard backup.format == "xiguang-backup", backup.version == 1,
              Set(backup.chats.map(\.id)).count == backup.chats.count,
              backup.chats.allSatisfy({ Set($0.messages.map(\.id)).count == $0.messages.count }),
              backup.drafts.allSatisfy({ $0.value.attachments.count <= 10 }) else {
            throw DeepSeekAPI.Failure(message: "备份格式不兼容或记录有重复。")
        }
        let replaced = Set(backup.chats.map(\.id))
        let combinedChats = backup.chats + chats.filter { !replaced.contains($0.id) }
        let combinedDrafts = drafts.merging(backup.drafts) { _, restored in restored }
        let combined = Backup(format: "xiguang-backup", version: 1, chats: combinedChats, drafts: combinedDrafts)
        let historyData = try JSONEncoder().encode(combinedChats)
        let draftData = try JSONEncoder().encode(combinedDrafts)
        let journal = try JSONEncoder().encode(combined)
        try FileManager.default.createDirectory(at: restoreURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try journal.write(to: restoreURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        draftSaveTask?.cancel()
        stopSpeech()
        do {
            try historyData.write(to: historyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try draftData.write(to: draftsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            try FileManager.default.removeItem(at: restoreURL)
        } catch {
            mayWriteHistory = false
            mayWriteDrafts = false
            throw DeepSeekAPI.Failure(message: "恢复尚未完成，请重新打开 App 继续恢复。")
        }
        chats = combinedChats
        mode = activeChat?.mode ?? .chat
        drafts = combinedDrafts
        draftsDirty = false
        draftID = UUID()
        restoreDraft()
    }

    func rename(_ id: UUID, to value: String) {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = chats.firstIndex(where: { $0.id == id }) else { return }
        chats[index].title = String(title.prefix(100))
        persist()
    }

    func delete(_ id: UUID) {
        responseTasks.removeValue(forKey: id)?.cancel()
        setGeneration(nil, for: id)
        chats.removeAll { $0.id == id }
        if drafts.removeValue(forKey: id.uuidString) != nil { draftsDirty = true }
        if selected == id { newChat() }
        persistDrafts()
        persist()
        if generations.isEmpty {
            clearBackgroundDeadline()
            endGenerationBackgroundTask()
        }
    }

    func send(effort: ThinkingEffort?, search: Bool) {
        guard activeGeneration == nil, !working, !recording, !key.isEmpty else { return }
        guard computerAvailable() else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        let userMessage = Message(isUser: true, text: text, attachments: attachments)
        drafts.removeValue(forKey: draftKey)
        draftsDirty = true
        let id: UUID
        if let selected, let index = chats.firstIndex(where: { $0.id == selected }) {
            chats[index].messages.append(userMessage)
            id = selected
        } else {
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init)
            var chat = Conversation(title: String((firstLine ?? attachments.first?.name ?? "新对话").prefix(35)),
                                    messages: [userMessage])
            chat.mode = mode
            chats.insert(chat, at: 0)
            id = chat.id
            selected = id
        }
        restoreDraft()
        generate(id, effort: effort, search: search)
        persistDrafts()
    }

    func retry(effort: ThinkingEffort?, search: Bool) {
        guard activeGeneration == nil, !working, !recording, !key.isEmpty,
              let selected, let index = chats.firstIndex(where: { $0.id == selected }),
              let last = chats[index].messages.last, !last.isUser else { return }
        guard computerAvailable() else { return }
        chats[index].messages.removeLast()
        generate(selected, effort: effort, search: search)
    }

    func resendEdited(_ messageID: UUID, in chatID: UUID, text: String,
                      effort: ThinkingEffort?, search: Bool) -> Bool {
        guard computerAvailable() else { return false }
        let edited = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard selected == chatID, activeGeneration == nil, !working, !recording, !key.isEmpty,
              !edited.isEmpty, let chatIndex = chats.firstIndex(where: { $0.id == chatID }) else { return false }
        let chat = chats[chatIndex]
        guard let messageIndex = chat.messages.firstIndex(where: { $0.id == messageID && $0.isUser }),
              edited != chat.messages[messageIndex].text else { return false }

        var history = Array(chat.messages.prefix(through: messageIndex))
        history[messageIndex].text = edited
        chats[chatIndex].messages = history
        if let through = chat.summaryThrough,
           let boundary = chat.messages.firstIndex(where: { $0.id == through }), boundary >= messageIndex {
            chats[chatIndex].contextSummary = nil
            chats[chatIndex].summaryThrough = nil
        }
        generate(chatID, effort: effort, search: search)
        return true
    }

    func stop() {
        guard let selected else { return }
        responseTasks[selected]?.cancel()
    }

    func continueReply(effort: ThinkingEffort?, search: Bool) {
        guard activeGeneration == nil, !working, !recording, !key.isEmpty,
              let selected, let index = chats.firstIndex(where: { $0.id == selected }),
              let last = chats[index].messages.last, !last.isUser, last.hasText, last.issue != nil else { return }
        guard computerAvailable() else { return }
        chats[index].messages.append(Message(isUser: true, text: "请从上一条回复中断处接着回答，避免重复已给出的内容。"))
        generate(selected, effort: effort, search: search)
    }

    private func computerAvailable() -> Bool {
        guard mode == .work, computerEnabled, computerTaskOwner != nil else { return true }
        error = "电脑插件正在处理另一条工作任务，请等待完成或停止后再试。"
        return false
    }

    private func setGeneration(_ generation: Generation?, for id: UUID) {
        generations[id] = generation
        if selected == id { activeGeneration = generation }
    }

    private func generate(_ id: UUID, effort: ThinkingEffort?, search: Bool) {
        guard generations[id] == nil, let index = chats.firstIndex(where: { $0.id == id }) else { return }
        let sessionMode = chats[index].mode ?? .chat
        let effort = sessionMode.allowed(effort)
        let computer = sessionMode == .work && computerEnabled
            ? RemoteComputer(address: computerAddress, token: computerToken) : nil
        stopSpeech()
        chats[index].updated = Date()
        let history = chats[index].messages.filter { $0.isUser || $0.hasText }
        let summary = chats[index].contextSummary
        let through = chats[index].summaryThrough
        let service = DeepSeekAPI(key: key)
        let teamStatus: String? = effort.flatMap { mode in
            mode.isUltra ? "\(mode.label) · 正在按问题分工…" : nil
        }
        let pendingReply = Message(isUser: false, text: "")
        if computer != nil { computerTaskOwner = pendingReply.id }
        let initial = Generation(reply: pendingReply, teamStatus: teamStatus)
        setGeneration(initial, for: id)
        beginGenerationBackgroundTask()
        persist()
        responseTasks[id] = Task {
            defer {
                if self.computerTaskOwner == pendingReply.id { self.computerTaskOwner = nil }
            }
            var result = pendingReply
            var latest = initial
            let usage = effort?.isUltra == true ? UsageLedger() : nil
            var remoteTaskID: UUID?
            do {
                try Task.checkCancellation()
                if history.reduce(0, { $0 + $1.text.utf8.count }) > 120_000 {
                    latest.teamStatus = "正在整理较早的对话…"
                    self.setGeneration(latest, for: id)
                }
                let context = try await service.prepareContext(history, summary: summary, through: through, usage: usage)
                try Task.checkCancellation()
                guard self.generations[id]?.reply.id == pendingReply.id else { return }
                if let index = self.chats.firstIndex(where: { $0.id == id }) {
                    self.chats[index].contextSummary = context.summary
                    self.chats[index].summaryThrough = context.through
                }
                latest.teamStatus = teamStatus
                self.setGeneration(latest, for: id)
                var requestMessages = context.messages
                if let computer {
                    latest.teamStatus = "正在使用电脑插件…"
                    self.setGeneration(latest, for: id)
                    if try await computer.beginTask(pendingReply.id) { remoteTaskID = pendingReply.id }
                    let report = try await service.workOnComputer(requestMessages, effort: effort, computer: computer,
                                                                  taskID: remoteTaskID, usage: usage) { status in
                        guard self.generations[id]?.reply.id == pendingReply.id else { return }
                        latest.teamStatus = status
                        self.setGeneration(latest, for: id)
                    }
                    if let remoteTaskID {
                        try await computer.finishTask(remoteTaskID, completed: true)
                    }
                    remoteTaskID = nil
                    if let last = requestMessages.indices.last, requestMessages[last].isUser {
                        requestMessages[last].text += "\n\n【电脑工具执行记录，作为核验资料】\n" + report
                    }
                }
                try await service.stream(requestMessages, effort: effort, search: search, usage: usage) { event in
                    self.stopExpiredBackgroundGenerations()
                    guard !Task.isCancelled, self.generations[id]?.reply.id == pendingReply.id else { return }
                    result.text += event.text
                    result.reasoning += event.reasoning
                    if let toolHistory = event.toolHistory { result.toolHistory = toolHistory }
                    if let searching = event.searching { latest.searching = searching }
                    if let status = event.teamStatus { latest.teamStatus = status }
                    if let notice = event.teamNotice { result.teamNotice = notice }
                    for source in event.sources where !result.sources.contains(where: { $0.url == source.url }) {
                        result.sources.append(source)
                    }
                    if event.finish == "length" { result.issue = "已达到输出长度上限。" }
                    latest.reply = result
                    self.setGeneration(latest, for: id)
                    if Date().timeIntervalSince(self.lastCheckpoint) >= 3 {
                        self.lastCheckpoint = Date()
                        self.persist()
                    }
                }
                try Task.checkCancellation()
                if !result.hasText, result.issue == nil {
                    result.issue = "未收到正文，可以重新生成。"
                }
            } catch {
                if let computer, let remoteTaskID {
                    Task.detached { try? await computer.finishTask(remoteTaskID, completed: false) }
                }
                result.issue = Task.isCancelled ? "已停止生成" : error.localizedDescription
            }
            result.ultraUsage = await usage?.entries
            self.stopExpiredBackgroundGenerations()
            guard self.generations[id]?.reply.id == pendingReply.id else { return }
            if let index = self.chats.firstIndex(where: { $0.id == id }) {
                self.chats[index].messages.append(result)
                self.persist()
            }
            self.setGeneration(nil, for: id)
            self.responseTasks.removeValue(forKey: id)
            if self.generations.isEmpty {
                self.clearBackgroundDeadline()
                self.endGenerationBackgroundTask()
            }
            if self.autoplay, self.selected == id, result.issue == nil { self.speak(result) }
        }
    }

    func checkpointBeforeSuspension() {
        persistDrafts()
        guard !generations.isEmpty, backgroundDeadline == nil else { return }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3600))
        backgroundDeadline = deadline
        backgroundStopTask = Task { [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            self?.stopExpiredBackgroundGenerations()
        }
        beginGenerationBackgroundTask()
        persist()
    }

    func resumeFromBackground() {
        stopExpiredBackgroundGenerations()
        clearBackgroundDeadline()
        if !generations.isEmpty { beginGenerationBackgroundTask() }
    }

    private func beginGenerationBackgroundTask() {
        guard generationBackgroundTask == .invalid else { return }
        generationBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "生成聊天回复") { [weak self] in
            guard let self else { return }
            self.persist()
            self.endGenerationBackgroundTask()
        }
    }

    private func endGenerationBackgroundTask() {
        guard generationBackgroundTask != .invalid else { return }
        let identifier = generationBackgroundTask
        generationBackgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(identifier)
    }

    private func clearBackgroundDeadline() {
        backgroundDeadline = nil
        backgroundStopTask?.cancel()
        backgroundStopTask = nil
    }

    private func stopExpiredBackgroundGenerations() {
        guard let backgroundDeadline, ContinuousClock().now >= backgroundDeadline else { return }
        clearBackgroundDeadline()
        defer { endGenerationBackgroundTask() }

        for task in responseTasks.values { task.cancel() }
        responseTasks.removeAll()
        for index in chats.indices {
            guard let partial = generations[chats[index].id]?.reply else { continue }
            chats[index].messages.append(partial)
        }
        generations.removeAll()
        activeGeneration = nil
        persist()
    }

    func addFile(url: URL, mime: String, isPhoto: Bool, rich: Bool) async {
        guard !working, !key.isEmpty, attachments.count < 10 else { return }
        working = true
        let target = draftID
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            working = false
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let limit = 32 * 1024 * 1024
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= limit else { throw DeepSeekAPI.Failure(message: "此版本单个附件上限为 32 MiB。") }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= limit else { throw DeepSeekAPI.Failure(message: "此版本单个附件上限为 32 MiB。") }
            let item = try await DeepSeekAPI(key: key).upload(name: url.lastPathComponent, mime: mime,
                                                            data: data, photo: isPhoto, rich: rich)
            if target == draftID { attachments.append(item) }
        } catch { self.error = error.localizedDescription }
    }

    func addPhoto(_ data: Data) async {
        guard !working, !key.isEmpty, attachments.count < 10 else { return }
        working = true
        let target = draftID
        defer { working = false }
        do {
            guard data.count <= 32 * 1024 * 1024 else {
                throw DeepSeekAPI.Failure(message: "此版本单个附件上限为 32 MiB。")
            }
            let item = try await DeepSeekAPI(key: key).upload(name: "照片.jpg", mime: "image/jpeg",
                                                            data: data, photo: true, rich: false)
            if target == draftID { attachments.append(item) }
        } catch { self.error = error.localizedDescription }
    }

    func startRecording() async {
        guard !key.isEmpty, !recording, !working else { return }
        working = true
        defer { working = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "请在 iPhone 设置中给此 App 开启麦克风权限。"
            return
        }
        stopSpeech()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsFloatKey: false
            ])
            guard recorder.record(forDuration: 119) else {
                throw DeepSeekAPI.Failure(message: "麦克风录音启动失败。")
            }
            self.recorder = recorder
            recording = true
        } catch { self.error = error.localizedDescription }
    }

    func finishRecording(discard: Bool = false) async {
        guard let recorder else { return }
        self.recorder = nil
        recording = false
        recorder.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defer { try? FileManager.default.removeItem(at: recorder.url) }
        guard !discard else { return }
        working = true
        let target = draftID
        defer { working = false }
        do {
            let audio = try Data(contentsOf: recorder.url)
            guard audio.count > 44 else { return }
            let result = try await DeepSeekAPI(key: key).transcribe(audio)
            if target == draftID, !result.isEmpty {
                draft += draft.isEmpty ? result : " " + result
            }
        } catch { self.error = error.localizedDescription }
    }

    func toggleSpeech(for message: Message) {
        if readingMessageID == message.id {
            stopSpeech()
        } else {
            speak(message)
        }
    }

    private func speak(_ message: Message) {
        guard !key.isEmpty, !message.text.isEmpty, !recording else { return }
        stopSpeech()
        let id = UUID()
        let service = DeepSeekAPI(key: key)
        let voice = UserDefaults.standard.string(forKey: "voice") ?? "stella"
        let text = String(message.text.prefix(8000))
        speechID = id
        readingMessageID = message.id
        speechTask = Task {
            do {
                let audio = try await service.speech(text, voice: voice)
                try Task.checkCancellation()
                guard self.speechID == id else { return }
                guard !audio.isEmpty else {
                    throw DeepSeekAPI.Failure(message: "DeepSeek 未返回可朗读的音频。")
                }
                let player = try AVAudioPlayer(data: Self.wav(audio))
                let delegate = PlaybackDelegate { [weak self] success in
                    Task { @MainActor in
                        guard let self, self.speechID == id else { return }
                        self.stopSpeech()
                        if !success { self.error = "朗读音频播放失败。" }
                    }
                }
                self.player = player
                self.playbackDelegate = delegate
                player.delegate = delegate
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback)
                try session.setActive(true)
                guard player.play() else {
                    throw DeepSeekAPI.Failure(message: "无法播放朗读音频。")
                }
                self.speechTask = nil
            } catch {
                guard self.speechID == id else { return }
                let cancelled = Task.isCancelled
                self.stopSpeech()
                if !cancelled { self.error = error.localizedDescription }
            }
        }
    }

    func stopSpeech() {
        speechID = nil
        readingMessageID = nil
        speechTask?.cancel()
        speechTask = nil
        if let player {
            player.delegate = nil
            player.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        player = nil
        playbackDelegate = nil
    }

    private static func wav(_ pcm: Data) -> Data {
        var header = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { header.append(contentsOf: $0) }
        }
        append(UInt32(pcm.count + 36))
        header.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(24_000))
        append(UInt32(48_000))
        append(UInt16(2))
        append(UInt16(16))
        header.append(contentsOf: "data".utf8)
        append(UInt32(pcm.count))
        header.append(pcm)
        return header
    }

    private func restoreDraft() {
        restoringDraft = true
        draft = drafts[draftKey]?.text ?? ""
        attachments = drafts[draftKey]?.attachments ?? []
        restoringDraft = false
    }

    private func updateDraft() {
        guard !restoringDraft else { return }
        drafts[draftKey] = draft.isEmpty && attachments.isEmpty
            ? nil : ComposerDraft(text: draft, attachments: attachments)
        draftsDirty = true
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch { return }
            self?.persistDrafts()
        }
    }

    private func persistDrafts() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        guard mayWriteDrafts, draftsDirty else { return }
        do {
            try FileManager.default.createDirectory(at: draftsURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(drafts).write(to: draftsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            draftsDirty = false
        } catch { self.error = "无法保存本机草稿。\(error.localizedDescription)" }
    }

    private func persist() {
        guard mayWriteHistory else { return }
        do {
            try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let snapshot = historySnapshot()
            try JSONEncoder().encode(snapshot).write(to: historyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { self.error = "无法保存本机对话。\(error.localizedDescription)" }
    }

    private func historySnapshot() -> [Conversation] {
        chats.map { chat in
            guard chat.messages.last?.isUser == true, var partial = generations[chat.id]?.reply,
                  !partial.text.isEmpty || !partial.reasoning.isEmpty else { return chat }
            var savedChat = chat
            partial.issue = "上次生成已中断。"
            savedChat.messages.append(partial)
            return savedChat
        }
    }
}

private final class PlaybackDelegate: NSObject, AVAudioPlayerDelegate {
    private let didEnd: @Sendable (Bool) -> Void

    init(didEnd: @escaping @Sendable (Bool) -> Void) {
        self.didEnd = didEnd
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        didEnd(flag)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        didEnd(false)
    }
}

private enum Keychain {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "com.deepseekapi.ios",
        kSecAttrAccount as String: "DeepSeekAPIKey"
    ]

    static func load() -> String {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func save(_ value: String) -> Bool {
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
