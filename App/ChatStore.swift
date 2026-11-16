import AVFoundation
import Combine
import Foundation
import Security

@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var chats: [Conversation] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var generating: UUID?
    @Published private(set) var reply: Message?
    @Published private(set) var working = false
    @Published private(set) var searching = false
    @Published private(set) var recording = false
    @Published var error: String?
    @Published var key = ""
    @Published var draft = ""
    @Published var attachments: [Attachment] = []
    @Published var autoplay = UserDefaults.standard.bool(forKey: "autoplay") {
        didSet {
            UserDefaults.standard.set(autoplay, forKey: "autoplay")
            if !autoplay { stopSpeech() }
        }
    }

    private let historyURL = URL.applicationSupportDirectory.appendingPathComponent("DeepSeekAPI/chats.json")
    private var responseTask: Task<Void, Never>?
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var speechTask: Task<Void, Never>?
    private var speechID: UUID?
    private var mayWriteHistory = true
    private var draftID = UUID()

    var activeChat: Conversation? { chats.first { $0.id == selected } }
    var messages: [Message] { activeChat?.messages ?? [] }

    init() {
        key = Keychain.load()
        do {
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
            self.error = "无法读取本机对话记录，本次打开期间将暂停写入历史。"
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
        selected = id
        draftID = UUID()
        draft = ""
        attachments = []
        stopSpeech()
    }

    func newChat() {
        open(nil)
        draftID = UUID()
        draft = ""
        attachments = []
    }

    func rename(_ id: UUID, to value: String) {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = chats.firstIndex(where: { $0.id == id }) else { return }
        chats[index].title = String(title.prefix(100))
        persist()
    }

    func delete(_ id: UUID) {
        if generating == id { stop() }
        chats.removeAll { $0.id == id }
        if selected == id { newChat() }
        persist()
    }

    func send(thinking: Bool, search: Bool) {
        guard generating == nil, !working, !recording, !key.isEmpty else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        let userMessage = Message(isUser: true, text: text, attachments: attachments)
        let id: UUID
        if let selected, let index = chats.firstIndex(where: { $0.id == selected }) {
            chats[index].messages.append(userMessage)
            id = selected
        } else {
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init)
            let chat = Conversation(title: String((firstLine ?? attachments.first?.name ?? "新对话").prefix(35)),
                                    messages: [userMessage])
            chats.insert(chat, at: 0)
            id = chat.id
            selected = id
        }
        draft = ""
        attachments = []
        generate(id, thinking: thinking, search: search)
    }

    func retry(thinking: Bool, search: Bool) {
        guard generating == nil, !working, !recording, !key.isEmpty,
              let selected, let index = chats.firstIndex(where: { $0.id == selected }),
              let last = chats[index].messages.last, !last.isUser else { return }
        chats[index].messages.removeLast()
        generate(selected, thinking: thinking, search: search)
    }

    func stop() { responseTask?.cancel() }

    private func generate(_ id: UUID, thinking: Bool, search: Bool) {
        guard let index = chats.firstIndex(where: { $0.id == id }) else { return }
        stopSpeech()
        chats[index].updated = Date()
        let history = chats[index].messages.filter { $0.isUser || !$0.text.isEmpty }
        let service = DeepSeekAPI(key: key)
        generating = id
        searching = false
        reply = Message(isUser: false, text: "")
        persist()
        responseTask = Task {
            var result = Message(isUser: false, text: "")
            var lastUpdate = Date.distantPast
            do {
                try Task.checkCancellation()
                try await service.stream(history, thinking: thinking, search: search) { event in
                    result.text += event.text
                    result.reasoning += event.reasoning
                    if let toolHistory = event.toolHistory { result.toolHistory = toolHistory }
                    if let searching = event.searching { self.searching = searching }
                    for source in event.sources where !result.sources.contains(where: { $0.url == source.url }) {
                        result.sources.append(source)
                    }
                    if event.finish == "length" { result.issue = "已达到输出长度上限。" }
                    if Date().timeIntervalSince(lastUpdate) >= 0.04 {
                        self.reply = result
                        lastUpdate = Date()
                    }
                }
            } catch {
                result.issue = Task.isCancelled ? "已停止生成" : error.localizedDescription
            }
            if let index = self.chats.firstIndex(where: { $0.id == id }) {
                self.chats[index].messages.append(result)
                self.persist()
            }
            self.generating = nil
            self.reply = nil
            self.searching = false
            self.responseTask = nil
            if self.autoplay, self.selected == id, result.issue == nil { self.speak(result.text) }
        }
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

    func speak(_ text: String) {
        guard !key.isEmpty, !text.isEmpty, !recording else { return }
        stopSpeech()
        let id = UUID()
        let service = DeepSeekAPI(key: key)
        let voice = UserDefaults.standard.string(forKey: "voice") ?? "stella"
        speechID = id
        speechTask = Task {
            do {
                let audio = try await service.speech(String(text.prefix(8000)), voice: voice)
                try Task.checkCancellation()
                guard self.speechID == id, !audio.isEmpty else { return }
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback)
                try session.setActive(true)
                let player = try AVAudioPlayer(data: Self.wav(audio))
                self.player = player
                player.play()
            } catch {
                if !Task.isCancelled, self.speechID == id { self.error = error.localizedDescription }
            }
        }
    }

    func stopSpeech() {
        speechID = nil
        speechTask?.cancel()
        speechTask = nil
        player?.stop()
        player = nil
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

    private func persist() {
        guard mayWriteHistory else { return }
        do {
            try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(chats).write(to: historyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { self.error = "无法保存本机对话。\(error.localizedDescription)" }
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
