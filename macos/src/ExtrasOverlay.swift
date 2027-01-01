import Foundation
import CryptoKit

struct ExtrasOverlay {
    let library: ClipLibrary
    let stock: Bool
    let releaseRoot: URL
    let routes: [FlightBridgeRoute]
    let validRoutes: Bool
    let warnings: [String]

    init(base: [String: ClipSnapshot], manifest m: PackManifest, data: Data,
         rootURL: URL, resources: URL?) throws {
        var checked = base
        let stock = resources?.appendingPathComponent("pack").resolvingSymlinksInPath().standardizedFileURL.path ==
            rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let extraRoot = (stock ? (resources ?? rootURL) : rootURL).appendingPathComponent("Extras")
        var assetNotes = [String]()
        func warn(_ value: String) { assetNotes.append(value) }
        var releaseRoot = rootURL
        var routeDeclarations = [FlightBridgeRoute]()
        var routeFormatValid = true
        func readRoutes(_ data: Data) {
            guard let object=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
                  let raw=object["flightBridges"] else { return }
            guard let bytes=try? JSONSerialization.data(withJSONObject:raw,options:[.fragmentsAllowed]),
                  let list=try? JSONDecoder().decode([FlightBridgeRoute].self,from:bytes) else { routeFormatValid=false;return }
            routeDeclarations += list
        }
        readRoutes(data)
        if stock || PackReader.present(extraRoot) {
            let values = try? extraRoot.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { throw PackIssue("Extras 必須是實體資料夾") }
            let extraReader = PackReader(root:extraRoot.resolvingSymlinksInPath().standardizedFileURL)
            let extraData = try extraReader.read("manifest.json", as:.extras)
            guard let extra = try? JSONDecoder().decode(PackManifest.self,from:extraData),
                  extra.schema == m.schema, extra.clips.count <= 64,
                  extra.frameWidth == m.frameWidth, extra.frameHeight == m.frameHeight,
                  extra.maskWidth == m.maskWidth, extra.maskHeight == m.maskHeight else {
                throw PackIssue("Extras · manifest.json 格式、版本、畫布或片段數有誤")
            }
            // An explicitly paired old stock bundle can retain its original four overrides.
            // A copied/custom base with the same hash never borrows bundled Extras.
            let oldStock = stock && SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() == "1a90fe627dd028e0fa062be83a3400f8ae04bcd5c8799b110595fa13c58dd16b"
            let legacyOverrides: Set<String> = ["start","stop","stretch","greeting"]
            var seen = Set<String>(), selected = [PackClipSpec]()
            for spec in extra.clips {
                guard !spec.id.isEmpty, seen.insert(spec.id).inserted else { throw PackIssue("Extras · 片段名稱重複或空白") }
                if checked[spec.id] != nil && !(oldStock && legacyOverrides.contains(spec.id)) {
                    if stock { throw PackIssue("內建素材出現重複片段 · " + spec.id) }
                    warn("Extras 同名片段未使用（基礎優先）：" + spec.id)
                    continue
                }
                if ClipTraits(spec.id).contains(.transition) && spec.loop { throw PackIssue("Extras · 過渡片段不可循環 · " + spec.id) }
                selected.append(spec)
            }
            readRoutes(extraData)
            let poses = try extraReader.validateAll(selected,manifest:m)
            checked.merge(poses) { _, pose in pose }
            if PackReader.present(extraRoot.appendingPathComponent("release-pose.json")) {
                if PackReader.present(rootURL.appendingPathComponent("release-pose.json")) { warn("基礎 release-pose 未使用（有效 Extras 校準優先）") }
                releaseRoot = extraRoot
            }
        }
        library = ClipLibrary(snapshots: checked)
        self.stock = stock
        self.releaseRoot = releaseRoot
        routes = routeDeclarations
        validRoutes = routeFormatValid
        warnings = assetNotes
    }
}
