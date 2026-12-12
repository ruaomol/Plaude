import Foundation
import PiKit

extension ProtocolChecks {
    func testIntelligentUIProtocol() throws {
        let source = "Before\n\n~~~openui-lang\r\nroot = Col([])\r\n~~~\r\n\n```openui\nroot = Card([])"
        let blocks = IntelligentUI.blocks(in: source)
        precondition(blocks.count == 2 && blocks[0].closed && !blocks[1].closed)
        precondition(blocks[0].program == "root = Col([])" && blocks[1].index == 1)
        precondition(blocks[0].programID.count == 64 && blocks[0].programID != blocks[1].programID)
        for inert in ["> ```openui\n> root = Col([])\n> ```", "    ```openui\n    root = Col([])\n    ```", "````text\n```openui\nroot = Col([])\n```\n````"] {
            precondition(IntelligentUI.blocks(in: inert).isEmpty)
        }
        precondition(IntelligentUI.accepts(state: .object(["$n": .number(2), "form": .object(["name": .string("你好")])])))
        precondition(!IntelligentUI.accepts(state: .object(["__proto__": .object([:])])))
        precondition(!IntelligentUI.accepts(state: .object(["$n": .number(.infinity)])))
        precondition(!IntelligentUI.accepts(state: .object(["$text": .string(String(repeating: "x", count: 65537))])))
        var deep: JSON = .null
        for _ in 0..<14 { deep = .object(["next": deep]) }
        precondition(!IntelligentUI.accepts(state: deep))
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/intelligent-ui.json"))) as! [String: Any]
        let rows = fixture["items"] as! [[String: String]], programs = (fixture["intelligentPrograms"] as! [String: [String: [String: Any]]])["ui-answer"]!
        for block in IntelligentUI.blocks(in: rows[1]["text"]!) {
            precondition(block.closed && programs[String(block.index)]?["programID"] as? String == block.programID, "JS and native source identities diverged")
        }
    }
}
