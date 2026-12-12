import Foundation

var drafts = SelectionQuoteDrafts()
precondition(drafts.add("    code\n  indentation", source: "助手回复", session: "a"))
precondition(drafts.add("    code\n  indentation", source: "助手回复", session: "a"))
precondition(drafts["a"].count == 1 && drafts["b"].isEmpty)
precondition(SelectionQuote.prompt("What does this mean?", quotes: drafts["a"]) == ">     code\n>   indentation\n\nWhat does this mean?")
precondition(SelectionQuote.prompt("  unchanged\n", quotes: []) == "  unchanged\n")
for index in 1...4 { precondition(drafts.add("quote \(index)", source: "助手回复", session: "a")) }
precondition(!drafts.add("sixth", source: "助手回复", session: "a"))
let queued = drafts["a"]
drafts["a"] = []
precondition(drafts["a"].isEmpty && queued.count == 5)
drafts["a"] = queued
drafts.remove(queued[0].id, session: "a")
precondition(drafts["a"].count == 4)
precondition(drafts.add("another conversation", source: "你的消息", session: "b") && drafts["a"].count == 4)
precondition(drafts.add(String(repeating: "x", count: 20000), source: "选文问答", session: "b"))
precondition(!drafts.add(String(repeating: "x", count: 48001), source: "助手回复", session: "b"))
precondition(!drafts.add(" \n ", source: "助手回复", session: "b"))
print("Selection quote scope, queue, limits and canonical prompt checks passed")
