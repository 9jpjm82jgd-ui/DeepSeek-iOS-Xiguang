from pathlib import Path
api=Path("App/DeepSeekAPI.swift").read_text()
models=api.split("struct DeepSeekAPI:",1)[0]
tests=r'''
precondition(SessionMode.chat.efforts == [.low, .high, .max])
precondition(SessionMode.work.efforts == ThinkingEffort.allCases)
for effort in ThinkingEffort.allCases {
    precondition(SessionMode.work.allowed(effort) == effort)
    precondition(SessionMode.chat.allowed(effort) == (effort.isUltra ? .max : effort))
}
precondition(SessionMode.chat.allowed(nil) == nil)
let legacy = """
{"id":"11111111-1111-1111-1111-111111111111","title":"旧对话","updated":1,"messages":[]}
"""
let old=try JSONDecoder().decode(Conversation.self,from:Data(legacy.utf8))
precondition((old.mode ?? .chat) == .chat)
var work=old
work.mode = .work
let restored=try JSONDecoder().decode(Conversation.self,from:JSONEncoder().encode(work))
precondition(restored.mode == .work)
print("Chat effort restrictions, Work efforts, and legacy conversation decoding passed")
'''
Path("/tmp/xiguang-modes.swift").write_text(models+tests)
