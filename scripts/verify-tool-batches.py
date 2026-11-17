from pathlib import Path
source=Path("App/DeepSeekAPI.swift").read_text()
models=source.split("struct DeepSeekAPI:",1)[0]
failure=source.split("    struct Failure: LocalizedError {",1)[1].split("    struct Update:",1)[0]
parser=source.split("extension DeepSeekAPI {",1)[1].split("    func workOnComputer(",1)[0]
tests=r'''
func call(_ id: String, _ name: String = "computer", _ arguments: Any = "{\"operation\":\"list_files\"}") -> [String: Any] {
    ["id": id, "type": "function", "function": ["name": name, "arguments": arguments]]
}
let assistant: [String: Any] = ["role":"assistant", "reasoning_content":"first list files, then check Python",
    "tool_calls":[call("one"), call("two","computer",["operation":"run","argv":["python","--version"]])]]
let batch = try DeepSeekAPI.computerCalls(in: assistant)
precondition(batch.calls.map(\.id) == ["one","two"])
precondition(batch.calls.allSatisfy { $0.validationError == nil })
precondition(batch.message["reasoning_content"] as? String == assistant["reasoning_content"] as? String)
let normalized = batch.message["tool_calls"] as! [[String:Any]]
precondition((normalized[1]["function"] as! [String:Any])["arguments"] is String)
let unknown = try DeepSeekAPI.computerCalls(in:["tool_calls":[call("x","invented")]])
precondition(unknown.calls[0].validationError != nil)
let invalid = try DeepSeekAPI.computerCalls(in:["tool_calls":[call("x","computer","broken JSON")]])
precondition(invalid.calls[0].validationError != nil)
let empty = try DeepSeekAPI.computerCalls(in:["content":"done"])
precondition(empty.calls.isEmpty)
do {
    _ = try DeepSeekAPI.computerCalls(in:["tool_calls":[call("same"),call("same")]])
    fatalError("duplicate tool identifiers accepted")
} catch {}
do {
    _ = try DeepSeekAPI.computerCalls(in:["tool_calls":[["type":"function","function":["name":"computer"]]]])
    fatalError("missing tool identifier accepted")
} catch {}
print("Multiple tool calls, object arguments, reasoning preservation, invalid tools and duplicate identifiers passed")
'''
Path("/tmp/xiguang-tool-batches.swift").write_text(models + "\nstruct DeepSeekAPI {\n struct Failure: LocalizedError {" + failure + "\n" + parser + "\n}\n" + tests)
