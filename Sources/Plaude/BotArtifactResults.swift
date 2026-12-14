import PiKit
import SwiftUI
/// Verified local outputs from this colleague's real transcript. Empty state
/// stays small, and opening an artifact uses the existing native preview.
struct BotArtifactResults: View {
    @EnvironmentObject private var store: AppStore
    let bot: BotCoworker
    private var files: [LocalArtifact] { Array(LocalArtifact.discover(in: store.companionTranscript(bot.sessionID), workspace: bot.workspace).suffix(6).reversed()) }
    var body: some View {
        if !files.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("输出内容").font(Theme.sans(11, weight: .medium)).foregroundStyle(Theme.quiet)
                ForEach(files) { file in
                    Button { store.presentAttachment(file) } label: {
                        HStack(spacing: 7) {
                            CDSIcon(symbol: "File", size: 15)
                            Text(file.name).font(Theme.sans(12)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            CDSIcon(symbol: "ArrowUpRight", size: 11)
                        }.padding(.vertical, 5)
                    }.buttonStyle(ReferenceButtonStyle(radius: 6))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

