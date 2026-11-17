from pathlib import Path
api = Path("App/DeepSeekAPI.swift").read_text()
store = Path("App/ChatStore.swift").read_text()
components = Path("App/ChatComponents.swift").read_text()
models = api.split("struct DeepSeekAPI:", 1)[0]
draft = "struct ComposerDraft" + store.split("private struct ComposerDraft", 1)[1].split("    struct Favorite:", 1)[0]
draft = draft.replace("private struct Backup", "struct Backup")
blocks = "struct BlockHarness {\n let text: String\n private struct Block" + components.split("private struct Block", 1)[1].split("    var body: some View {", 1)[0]
blocks += "\n var count: Int { blocks.count }\n}\n"
tests = r'''
let legacy = """
{"id":"11111111-1111-1111-1111-111111111111","title":"旧对话","updated":1,"messages":[{"id":"22222222-2222-2222-2222-222222222222","isUser":true,"text":"旧消息","reasoning":"","attachments":[],"sources":[]}]}
"""
let old = try JSONDecoder().decode(Conversation.self, from: Data(legacy.utf8))
precondition(old.contextSummary == nil && old.summaryThrough == nil)
precondition(old.messages[0].savedAt == nil)
var saved = old
saved.messages[0].savedAt = Date()
saved.contextSummary = "约束与结论"
saved.summaryThrough = saved.messages[0].id
let backup = Backup(format: "xiguang-backup", version: 1, chats: [saved], drafts: ["new": ComposerDraft(text: "待发送", attachments: [])])
let encoded = try JSONEncoder().encode(backup)
let restored = try JSONDecoder().decode(Backup.self, from: encoded)
precondition(restored.chats[0].messages[0].savedAt != nil)
precondition(restored.chats[0].summaryThrough == saved.summaryThrough)
precondition(restored.drafts["new"]?.text == "待发送")
precondition(!String(decoding: encoded, as: UTF8.self).contains("APIKey"))
precondition(BlockHarness(text: "第一段。\n\n第二段。").count == 2)
precondition(BlockHarness(text: "- 第一项\n\n- 第二项").count == 1)
precondition(BlockHarness(text: "| A | B |\n| --- | --- |\n| 88 | 99 |").count == 1)
let fence = String(repeating: String(UnicodeScalar(96)!), count: 3)
precondition(BlockHarness(text: fence + "swift\nlet x = 1\n\nlet y = 2\n" + fence).count == 1)
precondition(BlockHarness(text: "公式\n\n$$x^2$$").count == 1)
print("Legacy history, backup round-trip, and incremental Markdown fixtures passed")
'''
Path("/tmp/xiguang-reliability.swift").write_text(models + draft + blocks + tests)
