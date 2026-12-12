import Foundation
import CryptoKit
import PiKit

/// Public registry artwork only. No cookies, credentials or arbitrary URLs from
/// the Web view enter this cache; every redirect must remain on GitHub hosts.
private final class IntegrationImageRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void) {
        completionHandler(request.url.flatMap { IntegrationImageCache.allowed($0) ? request : nil })
    }
}
actor IntegrationImageCache {
    struct Asset: Sendable { let bytes:Data; let mime:String }
    static let shared = IntegrationImageCache()
    nonisolated static func allowed(_ url:URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil &&
        ["github.com","raw.githubusercontent.com","avatars.githubusercontent.com","user-images.githubusercontent.com","media.githubusercontent.com","images.githubusercontent.com"].contains(url.host?.lowercased() ?? "")
    }
    nonisolated static func project(_ entry:JSON,scope:String,icons:inout[String:String]) -> JSON {
        guard case .object(var row) = entry, !entry["id"].string.isEmpty else { return entry }
        // MCP Registry uses iconURL, older catalogue feeds use imageURL.
        // Only the registry may supply a raw GitHub icon in the former field.
        let legacy = entry["imageURL"].string
        let registryIcon = entry["source"].string == "MCP Registry" && !entry["registry"].string.isEmpty
            ? entry["iconURL"].string : ""
        let source = legacy.isEmpty ? registryIcon : legacy
        guard let url = URL(string: source), allowed(url),
              !legacy.isEmpty || (url.host == "raw.githubusercontent.com" && url.query == nil && url.fragment == nil),
              url.pathExtension.lowercased() != "svg" else { return entry }
        let key=SHA256.hash(data:Data((scope+":"+entry["id"].string+":"+url.absoluteString).utf8)).map {String(format:"%02x",$0)}.joined()
        icons[key]=url.absoluteString;row["iconURL"] = .string("plaude-chat://integration-icon/"+key)
        return .object(row)
    }
    private var cached:[URL:Asset] = [:]
    private var failed:[URL:Date] = [:]
    func asset(_ url:URL) async throws -> Asset {
        guard Self.allowed(url) else {throw URLError(.unsupportedURL)}
        if let asset=cached[url] {return asset}
        if let date=failed[url],Date().timeIntervalSince(date)<60 {throw URLError(.resourceUnavailable)}
        let config=URLSessionConfiguration.ephemeral
        config.httpCookieStorage=nil;config.urlCredentialStorage=nil;config.httpShouldSetCookies=false
        config.timeoutIntervalForRequest=7;config.timeoutIntervalForResource=10;config.urlCache=nil
        let session=URLSession(configuration:config,delegate:IntegrationImageRedirects(),delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        do {
            var request=URLRequest(url:url);request.setValue("image/*",forHTTPHeaderField:"Accept")
            let (stream,response)=try await session.bytes(for:request)
            guard let response=response as? HTTPURLResponse,(200..<300).contains(response.statusCode),
                  let target=response.url,Self.allowed(target),response.expectedContentLength<=1_048_576 else {throw URLError(.badServerResponse)}
            var bytes=Data()
            for try await byte in stream {
                try Task.checkCancellation();bytes.append(byte)
                guard bytes.count<=1_048_576 else {throw URLError(.dataLengthExceedsMaximum)}
            }
            let mime:String
            if bytes.starts(with:[137,80,78,71,13,10,26,10]) {mime="image/png"}
            else if bytes.starts(with:[255,216,255]) {mime="image/jpeg"}
            else if bytes.starts(with:Data("GIF8".utf8)) {mime="image/gif"}
            else if bytes.starts(with:Data("RIFF".utf8)),bytes.count>=12,String(data:bytes[8..<12],encoding:.ascii)=="WEBP" {mime="image/webp"}
            // Remote SVG is not a trusted bundled drawing. Prefer the local
            // catalogue illustration rather than passing active markup to WebKit.
            else {throw URLError(.cannotDecodeContentData)}
            let result=Asset(bytes:bytes,mime:mime)
            if cached.count>=24 {cached.removeAll(keepingCapacity:true)}
            cached[url]=result;failed[url]=nil;return result
        } catch {if !(error is CancellationError) {failed[url] = .now};throw error}
    }
}
