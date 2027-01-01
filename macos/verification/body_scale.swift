// Real rendered packs are supplied externally, without installing them into the user's account.
let paths = ProcessInfo.processInfo.environment["PET_BODY_SCALE_PACKS"]?.components(separatedBy: "|") ?? []
check(!paths.isEmpty && !paths.contains(""), "provide registered rendered-only pack paths")
let packs = [p.pack!] + (try paths.map { try PetPack(rootURL: URL(fileURLWithPath:$0)) })
let knownHeights = ["dereqina": 140.0, "phoenix-fantasy": 156.0, "remielle-shadow-pool": 167.0]
for actor in packs {
    let cm = actor.bodyScale.heightCm
    check(cm > 0, "expected positive stature for \(actor.characterId)")
    if let expected = knownHeights[actor.characterId] {
        check(cm == expected, "expected body stature for \(actor.characterId)")
    }
    p.installPack(actor, persist:false)
    if actor.characterId == "remielle-shadow-pool" {
        check(actor.hasClip("nuzzle") && actor.hasClip("swing"), "Remielle ships authored nuzzle and swing")
        check(PetTouch.head.tapAction(seated:false,hasClip:{actor.hasClip($0)},allowHeadFallback:true)=="nuzzle", "head uses authored nuzzle")
        for n in 0..<100 {
            var life = BehaviorScheduler()
            let action = life.pick(rnd01:Double(n)/100,hour:12,contacts:8,stretch:true,poses:true,idleAway:0,available:{actor.hasClip($0)})
            check(actor.hasClip(action),"autonomous action has an actual clip")
        }
    }
    p.setMode(.stay)
    p.position = CGPoint(x:area.midX-p.panelSize.width*p.soleXFrac,y:p.floorOrigin(in:area))
    p.panel.setFrame(NSRect(origin:p.position,size:p.panelSize),display:true)
    for pt in [108,144,180,216] {
        let xBefore = p.position.x + p.panel.frame.width*p.soleXFrac
        p.requestWidth(pt)
        check(p.widthPt == pt, "actual controller accepted size")
        let frame = p.panel.frame
        check(abs(frame.minX+frame.width*p.soleXFrac-xBefore)<=1.1,"sole x anchor preserved by resize")
        let b = actor.bodyScale, m = actor.manifest
        let target = cm*145/140*Double(pt)/144
        let height = frame.height*(b.soleY-b.crownY)/Double(m.frameHeight)
        if actor.walkSourceSpeedPxPerSecond > 0 {
            check(abs(p.strideSpeed-actor.walkSourceSpeedPxPerSecond*frame.width/Double(m.frameWidth))<0.0001,"source walking cadence")
            if pt == 144 && actor.characterId == "remielle-shadow-pool" { check(abs(p.strideSpeed-94.17)<0.03,"measured Remi planted gait speed") }
        }
        check(abs(height-target)<=0.51, "actual panel stature")
        check(abs(frame.width/Double(m.frameWidth)-frame.height/Double(m.frameHeight))<0.006,"equal scale")
        let foot = frame.minY + frame.height*m.footYFrac
        check(abs(foot-area.minY-9)<=0.51,"same logical sole baseline")
        let idle = actor.clip("idle")
        for (x,y) in [(b.crownX,b.crownY),(b.soleX,b.soleY)] {
            let support = (-1...1).contains { dy in (-1...1).contains { dx in
                idle.opaque(frame:0,normX:x/Double(m.frameWidth)+Double(dx)/Double(m.maskWidth),normYFromBottom:1-y/Double(m.frameHeight)+Double(dy)/Double(m.maskHeight),flippedX:false,threshold:m.alphaThreshold)
            } }
            check(support,"validated body landmark")
        }
        print(String(format:"BODY %@ %dpt panel=%.1fx%.1f stature=%.2f target=%.2f sole=%.2f",actor.characterId,pt,frame.width,frame.height,height,target,foot-area.minY))
    }
    for id in ["idle","sit","perch","rise","wriggle","settle"] + (actor.hasClip("wind") ? ["wind"] : []) {
        let clip=actor.clip(id)
        check(clip.spec.id==id,"real clip loaded: \(id)")
        check(clip.spec.width==actor.manifest.frameWidth && clip.spec.height==actor.manifest.frameHeight,"same canvas for all clips")
    }
}
print("PASS registered character AppKit panel body scale and clip loading")
