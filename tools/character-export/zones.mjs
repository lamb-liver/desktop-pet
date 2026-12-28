// Merge reviewed zone intent with measured bottom-left, normalized coordinates.
// An independent visible point per pose catches first-match priority mistakes.
import {readFileSync} from 'node:fs'
import {join} from 'node:path'
import {pathToFileURL} from 'node:url'

const normalized=x=>Number.isFinite(x) && x>=0 && x<=1
const poses=['stand','seat']

export function measuredZones(plan,measurements,dialogue) {
  if (!Array.isArray(plan) || !plan.length || new Set(plan.map(z=>z.name)).size!==plan.length ||
      Object.keys(measurements).length!==plan.length) throw Error('inconsistent zone list')
  const zones=[]
  for (const {name,action,dialogue:key} of plan) {
    if (!name || !['headPat','click'].includes(action) || !dialogue[key]?.length ||
        !Object.hasOwn(measurements,name)) throw Error('missing zone or dialogue: '+name)
    const zone={name,action,dialogue:key}, data=measurements[name]
    for (const [lo,hi] of [['minX','maxX'],['standMinY','standMaxY'],['seatMinY','seatMaxY']]) {
      if (!normalized(data[lo]) || !normalized(data[hi]) || data[lo]>=data[hi])
        throw Error(name+' invalid '+lo+'/'+hi)
      zone[lo]=data[lo]
      zone[hi]=data[hi]
    }
    zones.push(zone)
    for (const pose of poses) {
      const point=data[pose]
      if (!Array.isArray(point) || point.length!==2 || !Array.from(point).every(normalized))
        throw Error(name+' missing point: '+pose)
      const [x,y]=point
      const hit=zones.find(z=>x+1e-12>=z.minX && x-1e-12<=z.maxX &&
        y+1e-12>=z[pose+'MinY'] && y-1e-12<=z[pose+'MaxY'])
      if (hit!==zone) throw Error(name+' '+pose+' hit '+(hit?.name??'nothing'))
    }
  }
  return zones
}

if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  const [dir,file]=process.argv.slice(2)
  if (!dir || !file) throw Error('usage: node zones.mjs DRAFT_DIR MEASUREMENTS.json')
  const read=f=>JSON.parse(readFileSync(f,'utf8'))
  const zones=measuredZones(read(join(dir,'zones.plan.json')),read(file),read(join(dir,'dialogue.json')))
  console.log(JSON.stringify({...read(join(dir,'character.json')),zones},null,2))
}
