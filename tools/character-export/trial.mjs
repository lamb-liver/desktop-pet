// Aggregate point samples from the local 15 fps renderer.
// Coordinates use the top-left origin; travel is positive in the direction of motion.
import {readFileSync, statSync} from 'node:fs'
import {join} from 'node:path'
import {pathToFileURL} from 'node:url'

const range = values => [Math.min(...values),Math.max(...values)]
const spread = values => Math.max(...values)-Math.min(...values)
const rounded = (_,v) => {
  if (typeof v !== 'number') return v
  if (!Number.isFinite(v)) throw Error('Missing or non-finite measurement')
  return Math.round(v*10000)/10000
}

// Reference travel in units of one 30 Hz step, from shared/physics.hpp.
function travel(clip, i) {
  const frame = 2*i
  if (clip==='start') {
    const t = Math.max(0,frame-14)
    return t<=16 ? t*t/32 : t-8
  }
  if (clip==='stop') {
    const t = Math.min(20,frame)
    return t-t*t/40
  }
  return frame
}

export function contacts(clip, frames, stepPx, floorY, tolerance=1) {
  const sign = clip.startsWith('right') ? 1 : -1
  const phase = clip.replace(/^right/,'')
  const runs=[]
  for (const side of ['左','右']) {
    let x=[]
    for (let i=0;i<=frames.length;i++) {
      const f=frames[i]
      if (f && Math.abs(f.bounds[side+'鞋'][3]-floorY)<=tolerance) {
        x.push(f.pts[side+'足首'][0]+sign*stepPx*travel(phase,i))
      } else if (x.length) {
        runs.push({side,first:i-x.length,last:i-1,ankleDriftPx:spread(x)})
        x=[]
      }
    }
  }
  if (!runs.some(r=>r.last>r.first)) throw Error('No measurable support interval')
  return runs
}

// Older trial files have neither dimension. The orthographic height ("frame")
// must describe the actual capture, including any top extension.
function projection(data) {
  const legacy = data.width === undefined && data.height === undefined
  const width = legacy ? 288 : data.width, height = legacy ? 312 : data.height
  if (![width,height].every(n=>Number.isInteger(n) && n>0 && n<=2048 && n%2===0) ||
      ![data.rigScale,data.frame].every(n=>Number.isFinite(n) && n>0))
    throw Error('Invalid projection '+data.id)
  return {width,height}
}

export function summarize(dir, {coreOnly=false}={}) {
  const load = id => JSON.parse(readFileSync(join(dir,id+'.json'),'utf8'))
  const idle=load('idle')
  const anchor=idle.frames[0]
  const floorY=Math.max(...['左','右'].map(s=>anchor.bounds[s+'鞋'][3]))
  const {width,height}=projection(idle)
  const stepPx=0.19*idle.rigScale*height/idle.frame
  // Compare to 50.6 pt/s at a 144 pt panel width, in native capture pixels.
  const defaultStepPx=50.6*(width/144)/30
  const clips={}
  const ids=['idle','start','walk','stop','rightstart','rightwalk','rightstop','sit','perch','rise']
  if (!coreOnly) ids.push('twirl')
  for (const id of ids) {
    const data=id==='idle' ? idle : load(id)
    const size=projection(data)
    const {frames}=data
    if (data.id!==id || !frames.length || data.frame!==idle.frame || data.rigScale!==idle.rigScale ||
        size.width!==width || size.height!==height)
      throw Error('Inconsistent trial '+id)
    const info=clips[id]={frames:frames.length,yaw:data.angle,seconds:frames.length/15,
      pngBytes:frames.reduce((n,_,i)=>n+statSync(join(dir,id,i+'.png')).size,0),renderSeconds:data.seconds}
    if (/start|walk|stop/.test(id)) {
      info.travelPx=stepPx*travel(id.replace(/^right/,''),frames.length)
      info.contacts=contacts(id,frames,stepPx,floorY)
      info.defaultSpeedContacts=contacts(id,frames,defaultStepPx,floorY)
      info.groundDeltaPx=range(frames.map(f=>Math.max(f.bounds.左鞋[3],f.bounds.右鞋[3])-floorY))
    }
    if (['sit','perch','rise'].includes(id)) {
      info.seatY=data.seat
      info.supportDeltaPx=frames.map(f=>f.support[2]-data.seat)
      if(id==='perch')info.supportFrame0=frames[0].support
    }
    if (id==='twirl') {
      info.crossings=frames.flatMap((f,i)=>f.contact.cross.some(Boolean)?[i]:[])
      const near=frames.slice(15,33).map(f=>f.contact.nearest)
      if(near.length!==18 || !near.every(Number.isFinite))throw Error('Missing finger measurements')
      info.nearestVertexDistanceModelUnits=range(near)
    }
  }
  return {width,height,fps:15,stepPx,floorY,...(coreOnly ? {twirl:'not tested'} : {}),
    ankleCenterX:(anchor.pts.左足首[0]+anchor.pts.右足首[0])/2,clips}
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  const [dir,option,...rest]=process.argv.slice(2)
  if (!dir || rest.length || (option!==undefined && option!=='--core'))
    throw Error('usage: node trial.mjs TRIAL_DIR [--core]')
  console.log(JSON.stringify(summarize(dir,{coreOnly:option==='--core'}),rounded,2))
}
