import AppKit
import PiKit
@testable import Plaude

@main struct ComposerClipboardChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let board=NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:160,pixelsHigh:96,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        bitmap.setColor(.systemOrange,atX:12,y:8)
        for type in [NSPasteboard.PasteboardType.png,.tiff] {
            board.clearContents()
            board.setData(type == .png ? bitmap.representation(using:.png,properties:[:])!:bitmap.tiffRepresentation!,forType:type)
            let files=try ComposerClipboard.files(from:board,directory:folder)!
            let pasted=NSBitmapImageRep(data:try Data(contentsOf:files[0]))!
            precondition(pasted.pixelsWide == 160 && pasted.pixelsHigh == 96,"Retina screenshot pixels changed")
            let suite="local.plaude.clipboard."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            defer { defaults.removePersistentDomain(forName:suite) }
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("sessions.json"))
            for mode in [WorkspaceMode.chat,.code] {
                store.mode=mode;store.draft="保留我的草稿";store.attachments=[]
                precondition(store.pasteAttachments(from:board))
                precondition(store.draft == "保留我的草稿" && store.attachments.count == 1)
                let attachment=store.attachments[0]
                precondition(attachment.block["type"].string == "image" && attachment.block["mimeType"].string == "image/png")
                precondition(NSBitmapImageRep(data:Data(base64Encoded:attachment.block["data"].string)!)?.pixelsWide == 160)
                try FileManager.default.removeItem(at:attachment.url)
            }
        }
        board.clearContents();board.setString("普通文字与中文输入",forType:.string)
        let plain=try ComposerClipboard.files(from:board,directory:folder)
        precondition(plain == nil)
        let file=folder.appendingPathComponent("text.txt");try Data("hi".utf8).write(to:file)
        board.clearContents();board.writeObjects([file as NSURL])
        let pastedFile=try ComposerClipboard.files(from:board,directory:folder)
        precondition(pastedFile == [file])
        print("PASS: PNG/TIFF screenshots, original pixel size, chat/Code ACP image attachments, preserved draft, text fallback and real file URLs")
    }
}
