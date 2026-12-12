import Foundation

// This independent read-only file tool has no bearing on window or browser actions.
extension NativeHost {
    func permittedFile(_ action:String,_ args:Row) -> Bool {
        guard PiriToolCatalog.fileActions.contains(action), Set(args.keys).isSubset(of:["action","path","query","limit"]) else {return false}
        if action=="search" {
            guard let term=args["query"] as? String,!term.isEmpty,request.localizedCaseInsensitiveContains(term),
                  !term.hasPrefix("."),!term.contains("/") else {return false}
            if args["path"]==nil {return true}
        }
        guard let path=args["path"] as? String,path.hasPrefix("/") || path.hasPrefix("~/"),
              !path.contains("\0"),!path.split(separator:"/").contains("..") else {return false}
        let url=URL(fileURLWithPath:(path as NSString).expandingTildeInPath).standardizedFileURL
        let resolved=url.resolvingSymlinksInPath()
        guard resolved.path==url.path || (url.path.hasPrefix("/tmp/") && resolved.path=="/private"+url.path) else {return false}
        let blocked=["library","system","applications","etc","var","bin","sbin","usr","dev","keychains","credentials","secrets","passwords"]
        guard !resolved.pathComponents.contains(where:{$0.hasPrefix(".") || blocked.contains($0.lowercased())}) else {return false}
        let leaf=url.lastPathComponent
        let base=url.deletingPathExtension().lastPathComponent
        let named=request.localizedCaseInsensitiveContains(path) || request.localizedCaseInsensitiveContains(leaf) ||
            (base.count>=2 && request.localizedCaseInsensitiveContains(base))
        let common=["Desktop":"桌面","Downloads":"下载","Documents":"文稿","Pictures":"图片"]
        let folderMention=common[leaf].map{request.contains($0)} ?? false
        if ["list","search"].contains(action) {return named || folderMention}
        guard named,let attrs=try? FileManager.default.attributesOfItem(atPath:url.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              ((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o111) & 0o111 == 0,
              (attrs[.referenceCount] as? NSNumber)?.intValue == 1 else {return false}
        let text=["md","txt","csv","tsv","log"]
        let docs=text+["pdf","png","jpg","jpeg","webp","heic","gif","rtf","docx","xlsx","pptx","pages","numbers"]
        guard (action=="read_text" ? text:docs).contains(url.pathExtension.lowercased()) else {return false}
        if action=="open" {return request.range(of:"打开|查看|open|view",options:[.regularExpression,.caseInsensitive]) != nil}
        return true
    }
}

