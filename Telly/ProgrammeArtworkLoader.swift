// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import UIKit
import ImageIO
import CryptoKit

/// Bounded decoded-image cache. Disk access and image preparation stay off the
/// interface thread, and reused cards share one in-flight artwork request.
actor ProgrammeArtworkLoader {
    static let shared = ProgrammeArtworkLoader()
    private let cache = NSCache<NSURL,UIImage>()
    private var pending: [URL:Task<UIImage,Error>] = [:]
    /// The most the saved pictures may take up on the Apple TV: about a thousand cards.
    static let limit = 100_000_000
    private static var folder: URL { FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("programme-artwork",isDirectory:true) }
    private var savedSinceTrim = 0
    init() { cache.countLimit=80;cache.totalCostLimit=48*1024*1024 }
    nonisolated static func cacheURL(_ url: URL) -> URL {
        let key=SHA256.hash(data:Data(url.absoluteString.utf8)).map { String(format:"%02x",$0) }.joined()
        return folder.appendingPathComponent(key+".jpg")
    }
    private nonisolated static func decode(_ data: Data, _ maxPixels: Int) -> UIImage? {
        guard data.count<=8*1024*1024,let source=CGImageSourceCreateWithData(data as CFData,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:maxPixels,kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else { return nil }
        return UIImage(cgImage:image)
    }
    func image(_ url: URL, maxPixels: Int = 1024) async throws -> UIImage {
        if let image=cache.object(forKey:url as NSURL) { return image }
        if let task=pending[url] { return try await task.value }
        let task=Task.detached(priority:.utility) {
            let file=Self.cacheURL(url)
            if let data=try? Data(contentsOf:file,options:.mappedIfSafe),let image=Self.decode(data,maxPixels) {
                // Its date says when it was last seen, for trimming. Once a day is close enough.
                let seen=(try? file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if Date().timeIntervalSince(seen)>86400 { try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:file.path) }
                return image
            }
            var request=URLRequest(url:url);request.timeoutInterval=12
            let (data,response)=try await URLSession.shared.data(for:request)
            guard (response as? HTTPURLResponse)?.statusCode==200,let image=Self.decode(data,maxPixels) else { throw BBCError.message("Programme artwork is unavailable.") }
            try? FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try? data.write(to:file,options:.atomic)
            return image
        }
        pending[url]=task
        defer { pending[url]=nil }
        let image=try await task.value
        let cost=image.cgImage.map { $0.bytesPerRow*$0.height } ?? 0
        cache.setObject(image,forKey:url as NSURL,cost:cost)
        savedSinceTrim+=1
        if savedSinceTrim>=100 { trim() }
        return image
    }
    private static func files() -> [(url: URL,size: Int,seen: Date)] {
        let keys: Set<URLResourceKey>=[.fileSizeKey,.contentModificationDateKey]
        return ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:Array(keys))) ?? []).map { url in
            let values=try? url.resourceValues(forKeys:keys)
            return (url,values?.fileSize ?? 0,values?.contentModificationDate ?? .distantPast)
        }
    }
    func used() -> Int { Self.files().reduce(0) { $0+$1.size } }
    /// Over the limit, deletes the pictures not seen for longest until a fifth of it is free, so this is seldom needed.
    func trim() {
        savedSinceTrim=0
        let files=Self.files()
        var total=files.reduce(0) { $0+$1.size }
        guard total>Self.limit else { return }
        for file in files.sorted(by:{ $0.seen<$1.seen }) where total>Self.limit/5*4 {
            if (try? FileManager.default.removeItem(at:file.url)) != nil { total-=file.size }
        }
    }
    func clear() {
        cache.removeAllObjects()
        for file in Self.files() { try? FileManager.default.removeItem(at:file.url) }
    }
}
