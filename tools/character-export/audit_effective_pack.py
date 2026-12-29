#!/usr/bin/env python3
"""Audit actual runtime sources, not just paths mentioned by a manifest.

Registered public packs must have one source per clip. A deliberate alias may
share exact frame/mask references (reported), but unreferenced art, shadowed
IDs and stale release-pose digests fail. Does not read source models.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[2]
GEOMETRY = ("schema", "fps", "frameWidth", "frameHeight", "maskWidth", "maskHeight",
            "alphaThreshold", "footYFrac", "seatYFrac", "sitXFrac")


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def file_refs(clip):
    frames = clip["frameFiles"]
    if len(frames) != clip["frames"] or not frames:
        raise ValueError(f"invalid frame count: {clip['id']}")
    return [*frames, clip["maskFile"]]


def checked_path(root, rel):
    p=PurePosixPath(rel)
    if p.is_absolute() or any(x in ("", ".", "..") for x in rel.split("/")) or "\\" in rel:
        raise ValueError(f"unsafe clip path: {rel}")
    target=root.joinpath(*p.parts)
    if not target.is_file() or target.is_symlink() or not target.resolve().is_relative_to(root.resolve()):
        raise ValueError(f"missing or escaped clip asset: {root.name}/{rel}")
    return target


def clip_hash(root, clip):
    h=hashlib.sha256()
    for rel in file_refs(clip): h.update(checked_path(root,rel).read_bytes())
    return h.hexdigest()


def audit(role, base, extras):
    m=read(base/"manifest.json")
    meta=read(base/"character.json")
    if meta.get("id")!=role: raise ValueError(f"ID mismatch: {role}")
    if "walkSourceSpeedPxPerSecond" in meta:
        speed=meta["walkSourceSpeedPxPerSecond"]
        if type(speed) not in (int,float) or not math.isfinite(speed) or not 0<speed<=4*m["frameWidth"]:
            raise ValueError(f"invalid measured stride: {role}")
    effective={}; aliases={}; counts={}; referenced={}
    roots=[("base",base,m)]
    if extras.is_dir():
        e=read(extras/"manifest.json")
        if any(e.get(k)!=m.get(k) for k in GEOMETRY): raise ValueError(f"stale duplicate geometry metadata: {role}/Extras")
        roots.append(("Extras",extras,e))
    for label,root,manifest in roots:
        refs=set(); keys={}
        for c in manifest["clips"]:
            id=c["id"]
            if id in effective: raise ValueError(f"shadowed animation ID: {role}/{id}")
            if (c["width"],c["height"],c["maskWidth"],c["maskHeight"])!=(m["frameWidth"],m["frameHeight"],m["maskWidth"],m["maskHeight"]):
                raise ValueError(f"invalid canvas: {role}/{id}")
            paths=file_refs(c); refs.update(paths)
            key=tuple(paths)
            if key in keys: aliases[id]=keys[key]
            else: keys[key]=id
            effective[id] = {"source":label,"frames":c["frames"],"sha256":clip_hash(root,c)}
            referenced[id]=(root,c)
        all_files = {p.relative_to(root).as_posix() for d in ("frames","masks") for p in (root/d).rglob("*") if p.is_file() and not p.name.startswith(".")}
        if refs != all_files: raise ValueError(f"{role}/{label} unreferenced={sorted(all_files-refs)[:12]} missing={sorted(refs-all_files)[:12]}")
        counts[label]=len(refs)
    candidates=[root/"release-pose.json" for _,root,_ in roots if (root/"release-pose.json").exists()]
    if len(candidates)>1: raise ValueError(f"multiple release calibration files: {role}")
    release=None
    if candidates:
        release=read(candidates[0]);digest=hashlib.sha256()
        version=release.get("version")
        if version not in (1,2):raise ValueError(f"unknown release calibration: {role}")
        widths=[("wriggle",24),("wind",240)] if version==1 else [(id,len(release[id])) for id in ("wriggle","wind")]
        if version==2 and (not any(n for _,n in widths) or any(n>600 for _,n in widths)):raise ValueError(f"invalid phase count: {role}")
        for id,n in widths+[("settle",9)]:
            if version==2 and id!="settle" and n==0:
                if id in referenced:raise ValueError(f"missing calibrated phase: {role}/{id}")
                continue
            root,c=referenced[id]
            if version==1 and (c["frames"]!=n or c["fps"]!=15) or version==2 and ((id=="settle" and (c["loop"] or c["frames"]/c["fps"]<.2)) or (id!="settle" and c["frames"]!=n)):
                raise ValueError(f"unexpected calibrated clip: {role}/{id}")
            for rel in file_refs(c): digest.update(checked_path(root,rel).read_bytes())
        if release.get("sourceDigest")!=digest.hexdigest(): raise ValueError(f"stale or incompatible release calibration: {role}")
        for id,n in widths:
            if len(release[id])!=n or any(row is not None and (len(row)!=8 or any(type(v) not in (int,float) or not math.isfinite(v) or abs(v)>(.084 if k%2==0 else .06) for k,v in enumerate(row))) for row in release[id]): raise ValueError(f"invalid release offsets: {role}/{id}")
    def source_digest(ids):
        h=hashlib.sha256()
        for id in ids:
            root,spec=referenced[id]
            for rel in file_refs(spec):h.update(checked_path(root,rel).read_bytes())
        return h.hexdigest()
    gait=meta.get("gaitContact")
    if gait is not None:
        ids=["start","rightstart","walk","rightwalk","stop","rightstop"]
        if gait.get("version")!=1 or gait.get("sourceDigest")!=source_digest(ids):
            raise ValueError(f"stale contact profile: {role}")
    routes=[d for _,_,man in roots for d in man.get("flightBridges",[])]
    seen=set()
    for route in routes:
        src=route["source"];n=route["prefixFrames"];banks=route["banks"]
        if src not in ("wind","wriggle") or src in seen or type(n)!=int or not 1<=n<=12 or n>=referenced["flight"][1]["frames"] or not banks or len(set(banks))!=len(banks):
            raise ValueError(f"invalid flight route: {role}")
        seen.add(src)
        count=0
        for bank in banks:
            spec=referenced[bank][1]
            if not bank.startswith("flight-bridge-") or spec["frames"]%n or spec["loop"] or spec["seated"]:
                raise ValueError(f"bad flight bank: {role}/{bank}")
            count+=spec["frames"]//n
        if count!=referenced[src][1]["frames"] or route["sourceDigest"]!=source_digest([src,"flight",*banks]):
            raise ValueError(f"stale flight route: {role}/{src}")
    return {"role":role,"clips":effective,"deliberateAliases":aliases,"referenceCounts":counts,
            "releaseDigest":release["sourceDigest"] if release else None,
            "releaseOffsets":sum(row is not None for key in ("wriggle","wind") for row in release[key]) if release else 0}


def main():
    parser=argparse.ArgumentParser();parser.add_argument("--root",type=Path,default=ROOT);parser.add_argument("--out",type=Path);args=parser.parse_args();root=args.root
    roles=[("dereqina",root/"macos/pack",root/"macos/Extras")]+[(e["id"],root/"packs"/e["id"],root/"packs"/e["id"]/"Extras") for e in read(root/".github/releases/characters.json")]
    result={role:audit(role,base,extras) for role,base,extras in roles}
    for id,entry in result.items(): print(id,len(entry["clips"]),"effective clips",sum(c["frames"] for c in entry["clips"].values()),"frames",entry["deliberateAliases"],"release offsets",entry["releaseOffsets"])
    if args.out: args.out.write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
    print("PASS effective asset graph, no shadowed or unreferenced files, exact calibration inputs")

if __name__=="__main__":main()
