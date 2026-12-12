import AppKit
import PiKit
@testable import Plaude

@main struct PromptEditingChecks {
 @MainActor static func main() {
  let library=try! PromptLibrary.shared.get(),folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
  defer{try? FileManager.default.removeItem(at:folder)}
  let defaults=UserDefaults(suiteName:"prompt-edit-"+UUID().uuidString)!
  let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
  defer{store.shutdown()}
  store.newConversation(.chat);store.sessionID="prompt-edit-owner";store.draft="My own brief";store.page = .artifacts
  let profile=store.profile,revision=library.catalog.revision,entry=library.catalog.entries[0]
  func request(_ entry:PromptLibrary.Entry,prompt:String?=nil,revision:String?=nil)->String{
   var object:[String:Any]=["id":entry.id,"revision":revision ?? library.catalog.revision,"requestID":UUID().uuidString]
   if let prompt{object["prompt"]=prompt}
   return String(data:try! JSONSerialization.data(withJSONObject:object),encoding:.utf8)!
  }
  for entry in library.catalog.entries {
   precondition(entry.draft==entry.creationDraft(prompt:entry.prompt))
   precondition(!entry.draft.contains("image_prompt_reference") && !entry.draft.contains("产物页选择") && !entry.draft.contains("Pi"))
   precondition(store.useImagePrompt(request(entry),profile:profile,library:library))
   precondition(store.draft==entry.draft+"\nMy own brief")
   store.page = .artifacts
  }
  let edited="竖屏茶饮海报。原创小螃蟹，品牌春日轻茶，价格16元。"
  let context=store.artifactGalleryContext!
  store.editImagePrompt(request(entry,prompt:edited),profile:profile,library:library,context:context)
  precondition(store.imagePromptEdits[revision+":"+entry.id]==edited)
  store.editImagePrompt(request(entry,prompt:"stale",revision:"stale"),profile:profile,library:library,context:context)
  precondition(store.imagePromptEdits[revision+":"+entry.id]==edited)
  let board=NSPasteboard.withUniqueName();defer{board.releaseGlobally()}
  precondition(store.useImagePrompt(request(entry),profile:profile,library:library,copy:true,pasteboard:board))
  precondition(board.string(forType:.string)==edited)
  precondition(!store.useImagePrompt(request(entry,prompt:""),profile:profile,library:library))
  precondition(store.page == .artifacts)
  precondition(store.useImagePrompt(request(entry,prompt:edited+" 完整描述"),profile:profile,library:library))
  precondition(store.draft==entry.creationDraft(prompt:edited+" 完整描述")+"\nMy own brief")
  store.page = .artifacts
  store.editImagePrompt(request(entry,prompt:entry.prompt),profile:profile,library:library,context:store.artifactGalleryContext!)
  precondition(store.imagePromptEdits[revision+":"+entry.id]==nil)
  precondition(store.useImagePrompt(request(entry),profile:profile,library:library))
  precondition(store.draft==entry.draft+"\nMy own brief")
  store.profile="different-profile";precondition(store.imagePromptEdits.isEmpty)
  print("PASS: all \(library.catalog.entries.count) image prompts produce exact editable descriptions without source lookup/XML/tool boilerplate; native editor drafts/copy/use/reset/current-value adoption/empty refusal/stale/profile isolation")
 }
}
