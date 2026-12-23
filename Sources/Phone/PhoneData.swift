import UIKit
import WebKit
import Photos
import Contacts
import EventKit

/// The phone's own photos, contacts and calendar, for the built-in apps. Nothing is copied anywhere unless the person asks for it.
@MainActor final class PhoneData {
    static let shared = PhoneData()
    typealias Reply = (Any?, String?) -> Void
    private let events = EKEventStore()
    private var assets: PHFetchResult<PHAsset>?
    private var shownAlbum = ""

    /// Returns false when the request isn't one of these.
    func handle(_ method: String, _ a: [String: Any], _ reply: @escaping Reply) -> Bool {
        switch method {
        case "photos.albums": withPhotos(reply) { reply(self.albums(), nil) }
        case "photos.list": withPhotos(reply) {
            let album = a["album"] as? String ?? "", from = a["from"] as? Int ?? 0
            // Kept until the list is opened again, so that its pages fit together.
            if from == 0 || self.shownAlbum != album || self.assets == nil { self.assets = self.fetch(album); self.shownAlbum = album }
            reply(self.page(from), nil)
        }
        case "photos.open", "photos.save": withPhotos(reply) { self.export(a["id"] as? String ?? "", save: method == "photos.save", reply) }
        case "contacts.list": contacts(reply)
        case "calendar.list": withCalendar(reply) { reply(self.list(a), nil) }
        case "calendar.add": withCalendar(reply) { self.add(a, reply) }
        case "phone.call", "phone.message", "phone.video", "phone.mail": contact(method, a["to"] as? String ?? "", reply)
        case "phone.settings":
            UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
            reply(NSNull(), nil)
        default: return false
        }
        return true
    }

    private func asking() { DesktopView.shared.toast("iOS is asking for permission on your phone") }
    nonisolated private static func refused(_ what: String) -> String { "PocketDesk may not see your \(what). You can allow it in Settings on your phone, under Apps > PocketDesk." }

    // MARK: Photos

    private func withPhotos(_ reply: @escaping Reply, _ go: @escaping () -> Void) {
        let ok: (PHAuthorizationStatus) -> Bool = { $0 == .authorized || $0 == .limited }
        let now = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if ok(now) { go(); return }
        if now == .notDetermined { asking() }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { s in
            DispatchQueue.main.async { if ok(s) { go() } else { reply(nil, PhoneData.refused("photos")) } }
        }
    }

    private func fetch(_ album: String) -> PHFetchResult<PHAsset> {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if let c = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [album], options: nil).firstObject { return PHAsset.fetchAssets(in: c, options: o) }
        return PHAsset.fetchAssets(with: o)
    }

    private func albums() -> [[String: Any]] {
        var out: [[String: Any]] = []
        func add(_ r: PHFetchResult<PHAssetCollection>) {
            r.enumerateObjects { c, _, _ in
                let n = PHAsset.fetchAssets(in: c, options: nil).count
                if n > 0 { out.append(["id": c.localIdentifier, "name": c.localizedTitle ?? "Album", "count": n]) }
            }
        }
        for t in [PHAssetCollectionSubtype.smartAlbumFavorites, .smartAlbumVideos, .smartAlbumScreenshots, .smartAlbumSelfPortraits] {
            add(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: t, options: nil))
        }
        add(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil))
        return out
    }

    private func page(_ from: Int) -> [String: Any] {
        guard let r = assets else { return ["total": 0, "items": []] }
        let end = min(r.count, from + 200)
        let items = from < end ? (from..<end).map { i -> [String: Any] in
            let p = r.object(at: i)
            return ["id": p.localIdentifier, "video": p.mediaType == .video, "seconds": p.duration, "at": (p.creationDate?.timeIntervalSince1970 ?? 0) * 1000]
        } : []
        return ["total": r.count, "items": items]
    }

    /// Writes the original to a file: into Files to keep it, or to a temporary place to show it.
    private func export(_ id: String, save: Bool, _ reply: @escaping Reply) {
        guard let p = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { reply(nil, "That photo no longer exists."); return }
        let all = PHAssetResource.assetResources(for: p), video = p.mediaType == .video
        let best = all.first { $0.type == (video ? .fullSizeVideo : .fullSizePhoto) } ?? all.first { $0.type == (video ? .video : .photo) } ?? all.first
        guard let best else { reply(nil, "That photo can't be read."); return }
        // An edited photo's file is only called "FullSizeRender"; the original has the name people know.
        let stem = ((all.first { $0.type == .photo || $0.type == .video } ?? best).originalFilename as NSString).deletingPathExtension
        let name = stem + "." + (best.originalFilename as NSString).pathExtension
        do {
            let to = save ? try FileStore.shared.free(FileStore.shared.resolve(name)) : try PhoneData.temporary(name)
            let o = PHAssetResourceRequestOptions()
            o.isNetworkAccessAllowed = true
            PHAssetResourceManager.default().writeData(for: best, toFile: to, options: o) { error in
                DispatchQueue.main.async {
                    if let error { reply(nil, error.localizedDescription); return }
                    if save { FileStore.shared.changed() } else { DesktopView.shared.openFile(to) }
                    reply(to.lastPathComponent, nil)
                }
            }
        } catch { reply(nil, error.localizedDescription) }
    }

    /// A place of its own for a file that is only shown. Those from earlier are cleared away when the app starts.
    nonisolated static func temporary(_ name: String) throws -> URL {
        let d = temporaryFolder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(try FileStore.cleanName(name))
    }
    nonisolated static let temporaryFolder = FileManager.default.temporaryDirectory.appendingPathComponent("shown")

    // MARK: Contacts

    private func contacts(_ reply: @escaping Reply) {
        if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined { asking() }
        CNContactStore().requestAccess(for: .contacts) { ok, _ in
            guard ok else { DispatchQueue.main.async { reply(nil, PhoneData.refused("contacts")) }; return }
            DispatchQueue.global(qos: .userInitiated).async {
                let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactOrganizationNameKey as CNKeyDescriptor,
                            CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
                let r = CNContactFetchRequest(keysToFetch: keys)
                r.sortOrder = .userDefault
                var out: [[String: Any]] = []
                var problem: String?
                do {
                    try CNContactStore().enumerateContacts(with: r) { c, _ in
                        let name = CNContactFormatter.string(from: c, style: .fullName) ?? c.organizationName
                        let label: (String?) -> String = { $0.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) } ?? "" }
                        out.append(["id": c.identifier, "name": name.isEmpty ? "No name" : name, "company": c.organizationName,
                                    "phones": c.phoneNumbers.map { ["label": label($0.label), "value": $0.value.stringValue] },
                                    "emails": c.emailAddresses.map { ["label": label($0.label), "value": $0.value as String] }])
                    }
                } catch { problem = error.localizedDescription }
                DispatchQueue.main.async { reply(problem == nil ? out : nil, problem) }
            }
        }
    }

    private func contact(_ method: String, _ to: String, _ reply: Reply) {
        let clean = method == "phone.mail" ? (to.split(separator: "@").count == 2 ? to.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "" : "")
            : to.filter { "+0123456789".contains($0) }
        let kind = ["phone.call": ("tel:", "Phone"), "phone.message": ("sms:", "Messages"), "phone.video": ("facetime:", "FaceTime"), "phone.mail": ("mailto:", "Mail")][method]!
        guard !clean.isEmpty, let u = URL(string: kind.0 + clean) else { reply(nil, "That address can't be used."); return }
        PhoneApps.open(u, kind.1)
        reply(NSNull(), nil)
    }

    // MARK: Calendar

    private func withCalendar(_ reply: @escaping Reply, _ go: @escaping () -> Void) {
        let now = EKEventStore.authorizationStatus(for: .event)
        if now == .fullAccess { go(); return }
        if now == .notDetermined { asking() }
        events.requestFullAccessToEvents { ok, _ in
            DispatchQueue.main.async { if ok { go() } else { reply(nil, PhoneData.refused("calendar")) } }
        }
    }

    private static func date(_ v: Any?) -> Date? { (v as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } }

    private func list(_ a: [String: Any]) -> [[String: Any]] {
        guard let from = PhoneData.date(a["from"]), let to = PhoneData.date(a["to"]), to > from, to.timeIntervalSince(from) < 400 * 86400 else { return [] }
        return events.events(matching: events.predicateForEvents(withStart: from, end: to, calendars: nil)).sorted { $0.startDate < $1.startDate }.map { e in
            var (r, g, b, x): (CGFloat, CGFloat, CGFloat, CGFloat) = (0.3, 0.5, 1, 1)
            e.calendar.map { _ = UIColor(cgColor: $0.cgColor).getRed(&r, green: &g, blue: &b, alpha: &x) }
            return ["title": e.title ?? "", "from": e.startDate.timeIntervalSince1970 * 1000, "to": e.endDate.timeIntervalSince1970 * 1000, "allDay": e.isAllDay,
                    "place": e.location ?? "", "calendar": e.calendar?.title ?? "", "color": "rgb(\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)))"]
        }
    }

    private func add(_ a: [String: Any], _ reply: Reply) {
        let title = (a["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let from = PhoneData.date(a["from"]), let to = PhoneData.date(a["to"]), to >= from else { reply(nil, "An event needs a title and a time."); return }
        guard let calendar = events.defaultCalendarForNewEvents else { reply(nil, "There is no calendar on this phone to add it to."); return }
        let e = EKEvent(eventStore: events)
        e.title = title
        e.startDate = from
        e.endDate = to
        e.isAllDay = a["allDay"] as? Bool ?? false
        e.calendar = calendar
        do { try events.save(e, span: .thisEvent); reply(calendar.title, nil) } catch { reply(nil, error.localizedDescription) }
    }
}

/// Gives the Photos app its pictures, under addresses like pdphoto://small/<id>. Websites don't have this.
final class PhotoPictures: NSObject, WKURLSchemeHandler {
    static let shared = PhotoPictures()
    static let scheme = "pdphoto"
    private var running: [ObjectIdentifier: PHImageRequestID] = [:]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        guard let u = task.request.url, let id = u.path.dropFirst().removingPercentEncoding,
              [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)),
              let p = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let small = u.host == "small", side: CGFloat = small ? 320 : 2400
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = true
        running[key] = PHInvalidImageRequestID
        let n = PHImageManager.default().requestImage(for: p, targetSize: CGSize(width: side, height: side), contentMode: small ? .aspectFill : .aspectFit, options: o) { img, _ in
            DispatchQueue.global(qos: .userInitiated).async {
                let data = img?.jpegData(compressionQuality: small ? 0.75 : 0.9)
                DispatchQueue.main.async {
                    // Answering a request that was withdrawn would crash.
                    guard self.running.removeValue(forKey: key) != nil else { return }
                    guard let data else { task.didFailWithError(URLError(.cannotDecodeContentData)); return }
                    task.didReceive(URLResponse(url: u, mimeType: "image/jpeg", expectedContentLength: data.count, textEncodingName: nil))
                    task.didReceive(data)
                    task.didFinish()
                }
            }
        }
        if running[key] != nil { running[key] = n }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        if let n = running.removeValue(forKey: ObjectIdentifier(task)) { PHImageManager.default().cancelImageRequest(n) }
    }
}
