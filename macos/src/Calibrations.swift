import Foundation
import CoreFoundation

struct Calibrations {
    struct FlightRoute { let prefix: Int; let phases: [(String, Int)] }
    private(set) var releaseProfile: ReleasePoseProfile?
    private(set) var flightRoutes = [String: FlightRoute]()
    private(set) var measuredSpeed: Double
    private(set) var warnings: [String]

    init(overlay: ExtrasOverlay, profile: CharacterProfile, manifest: PackManifest) {
        warnings = overlay.warnings
        measuredSpeed = profile.measuredSpeed
        validateRelease(overlay.library, releaseRoot: overlay.releaseRoot)
        validateRoutes(overlay)
        validateGait(overlay.library, metadata: profile.gaitMetadata, manifest: manifest)
    }

    private mutating func validateRelease(_ library: ClipLibrary, releaseRoot: URL) {
        let checked = library.snapshots
        let calibrationURL = releaseRoot.appendingPathComponent("release-pose.json")
        if PackReader.present(calibrationURL) {
            if let bytes=try? PackReader(root:releaseRoot.resolvingSymlinksInPath().standardizedFileURL).read("release-pose.json",as:.extras),
               let profile=try? JSONDecoder().decode(ReleasePoseProfile.self,from:bytes), profile.valid {
                var ids = [String]()
                var exact=true
                for (id,count) in [("wriggle",profile.wriggle.count),("wind",profile.wind.count),("settle",9)] {
                    if profile.version==2 && id != "settle" && count==0 {
                        if checked[id] != nil { exact=false;break }
                        continue
                    }
                    guard let clip=checked[id] else {exact=false;break}
                    if profile.version==1 {
                        guard clip.spec.frames==count,clip.spec.fps==15,
                              id != "wind" || clip.spec.windGroupCount == 10 else {exact=false;break}
                    } else if id=="settle" {
                        guard !clip.spec.loop, Double(clip.spec.frames)/clip.spec.fps >= 0.2 else {exact=false;break}
                    } else if clip.spec.frames != count {exact=false;break}
                    ids.append(id)
                }
                if exact && library.digest(ids) == profile.sourceDigest { releaseProfile = profile }
            }
            if releaseProfile == nil { warnings.append("release-pose 未使用：校準不符合實際素材或格式") }
        }
    }

    private mutating func validateRoutes(_ overlay: ExtrasOverlay) {
        let checked = overlay.library.snapshots
        var routes = [String:FlightRoute]()
        var routesValid = overlay.validRoutes && overlay.routes.count <= 2
        if routesValid {
            for d in overlay.routes {
                guard ["wind","wriggle"].contains(d.source), routes[d.source] == nil,
                      let origin=checked[d.source]?.spec, let flight=checked["flight"]?.spec, !flight.loop,
                      (1...12).contains(d.prefixFrames), d.prefixFrames < flight.frames,
                      !d.banks.isEmpty, d.banks.count <= 32, Set(d.banks).count == d.banks.count,
                      overlay.library.digest([d.source,"flight"]+d.banks) == d.sourceDigest else { routesValid=false;break }
                var phases = [(String,Int)]()
                for bank in d.banks {
                    guard bank.hasPrefix("flight-bridge-"), let spec=checked[bank]?.spec, !spec.loop, !spec.seated,
                          spec.fps==flight.fps, spec.width==flight.width, spec.height==flight.height,
                          spec.maskWidth==flight.maskWidth, spec.maskHeight==flight.maskHeight,
                          spec.frames % d.prefixFrames == 0 else { routesValid=false;break }
                    for i in stride(from:0,to:spec.frames,by:d.prefixFrames) { phases.append((bank,i)) }
                }
                guard routesValid, phases.count==origin.frames else { routesValid=false;break }
                routes[d.source]=FlightRoute(prefix:d.prefixFrames,phases:phases)
            }
        }
        if routesValid { flightRoutes=routes } else { warnings.append("flightBridges 未使用：校準不符合實際素材或格式") }
    }

    private mutating func validateGait(_ library: ClipLibrary, metadata gaitMetadata: [String: Any]?,
                                       manifest m: PackManifest) {
        let checked = library.snapshots
        // macOS uses its duration-scaled contact clock. The exact measured speed
        // can come from the same metadata as the shared Windows/Linux engine.
        if let g=gaitMetadata, measuredSpeed==0 {
            let ids=["start","rightstart","walk","rightwalk","stop","rightstop"]
            let validClips=zip(ids,[24,24,18,18,18,18]).allSatisfy { id,count in
                guard let s=checked[id]?.spec else { return false }
                return s.frames==count && s.fps==15 && s.loop == (id=="walk" || id=="rightwalk")
            }
            func number(_ value: Any?) -> Double? {
                guard let n=value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
                return n.doubleValue
            }
            func side(_ key: String, speed:Double) -> Bool {
                guard let s=g[key] as? [String:Any] else {return false}
                for (name,count) in [("stride",9),("stop",11)] {
                    guard let seq=s[name] as? [Any], seq.count==count else {return false}
                    var prev=0.0
                    for (i,value) in seq.enumerated() {
                        guard let n=number(value), n>=prev, n<=speed*0.6, i != 0 || n==0 else {return false}
                        prev=n
                    }
                }
                return true
            }
            if validClips, number(g["version"]) == 1, let speed=number(g["speed"]),
               petValidWalkSpeed(speed,Int32(m.frameWidth)) != 0, side("left",speed:speed), side("right",speed:speed),
               library.digest(ids)==g["sourceDigest"] as? String {
                measuredSpeed=speed
            } else { warnings.append("gaitContact 未使用：校準不符合實際素材或格式") }
        }
    }
}
