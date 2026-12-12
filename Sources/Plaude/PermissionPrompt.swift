import PiKit

struct PermissionPrompt {
    let title: String
    let detail: String
    let symbol: String
    let command:String
    let path:String
    let context:String
    let options: [PermissionChoice]
    let callAction:String
    init(_ params: JSON) {
        let call = params["toolCall"]
        let kind = call["kind"].string
        callAction=["edit":"修改文件","read":"读取文件","delete":"删除文件","move":"移动文件","search":"搜索","fetch":"访问网页","switch_mode":"切换模式"][kind] ?? "执行本机操作"
        let raw = call["rawInput"]
        let command = raw["command"].string
        let path = [raw["path"].string, raw["file_path"].string, raw["arguments"]["path"].string].first { !$0.isEmpty } ?? ""
        self.command=command;self.path=path
        let heading = call["title"].string
        if kind == "execute" || !command.isEmpty {
            title = "Plaude 想要运行此命令"
            symbol = "CommandLine"
        } else if kind == "edit" || heading.hasPrefix("Approve edit") {
            title = "Plaude 想要编辑此文件"
            symbol = "Edit"
        } else if !heading.isEmpty {
            title = heading
            symbol = "Trust"
        } else {
            title = "Plaude 想要使用此工具"
            symbol = "Trust"
        }
        var lines: [String] = []
        if !command.isEmpty { lines.append(command.hasPrefix("$") ? command : "$ " + command) }
        if !path.isEmpty && !lines.contains(where: { $0.contains(path) }) { lines.append(path) }
        var context:[String]=[]
        for block in call["content"].array {
            let text = [block["text"].string, block["content"]["text"].string].first { !$0.isEmpty } ?? ""
            if !text.isEmpty && !lines.contains(text) { lines.append(text);context.append(text) }
        }
        if lines.isEmpty && !heading.isEmpty { lines.append(heading) }
        detail = lines.joined(separator: "\n")
        self.context=context.isEmpty && command.isEmpty && path.isEmpty ? heading:context.joined(separator:"\n")
        options = params["options"].array.map(PermissionChoice.init)
    }
}
