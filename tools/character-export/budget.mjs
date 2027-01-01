// Offline comparison for the two checked-in reference packs. No decoding.
// Disk counts files once, snapshots count aliases and resolve clip overrides.
import {readFileSync,readdirSync,statSync} from 'node:fs'
import {join} from 'node:path'
import {fileURLToPath,pathToFileURL} from 'node:url'

function disk(dir) {
  let bytes=0
  for(const file of readdirSync(dir,{withFileTypes:true})){
    const path=join(dir,file.name)
    if(file.isDirectory()) bytes+=disk(path)
    if(file.isFile()) bytes+=statSync(path).size
  }
  return bytes
}

export function reference(main,extras,builtin=false){
  const active=new Map(), sections=[]
  for(const dir of [main,extras]){
    const manifest=readFileSync(join(dir,'manifest.json'))
    let bytes=manifest.length, pixels=0
    const {clips}=JSON.parse(manifest)
    for(const c of clips){
      if(!builtin && active.has(c.id)) continue
      const compressed=[...c.frameFiles,c.maskFile].reduce((n,file)=>n+statSync(join(dir,file)).size,0)
      active.set(c.id,{...c,compressed})
      bytes+=compressed
      pixels+=c.width*c.height*c.frames
    }
    sections.push({bytes,pixels})
  }
  return {diskBytes:disk(main)+(builtin?disk(extras):0),sections,clips:[...active.values()]}
}

export function estimate(ref,width,height) {
  if(![width,height].every(n=>Number.isSafeInteger(n)&&n>0&&n<=2048&&n%2===0))
    throw Error('invalid canvas')
  const area=width*height
  const byFrames=ref.clips.map(c=>c.frames).sort((a,b)=>b-a)
  const frames=byFrames.reduce((a,b)=>a+b,0)
  const snapshotBytes=ref.clips.reduce((n,c)=>n+c.compressed,0)
  const scale=area/(ref.clips[0].width*ref.clips[0].height)
  const decoded=slots=>byFrames.slice(0,slots).reduce((a,b)=>a+b,0)*(4*area+area/4)
  return {width,height,frames,clips:byFrames.length,
    diskBytes:Math.round(ref.diskBytes*scale),snapshotBytes:Math.round(snapshotBytes*scale),
    fourClips:decoded(4),sixClips:decoded(6),sevenClips:decoded(7),
    overClipLimit:byFrames[0]*area>192000000 || byFrames[0]*area/4>64000000,
    overSectionLimit:ref.sections.some(s=>s.pixels*scale>1200000000 || s.bytes*scale>384*1024*1024)}
}

if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
  const root=fileURLToPath(new URL('../../',import.meta.url))
  const builtin=reference(join(root,'macos/pack'),join(root,'macos/Extras'),true)
  const external=reference(join(root,'packs/phoenix-fantasy'),join(root,'packs/phoenix-fantasy/Extras'))
  console.log(JSON.stringify({
    builtin:estimate(builtin,288,312),external:estimate(external,288,346),
    scenarios:[[332,360],[360,400],[400,448],[448,448]].map(([w,h])=>estimate(external,w,h))
  },null,2))
}
