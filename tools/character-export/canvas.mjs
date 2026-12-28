import {readFileSync} from 'node:fs'
import {pathToFileURL} from 'node:url'

// Coordinates are in native frame pixels, measured downward from the old top.
// Include the pre-clipping extrema of every animation, then use one camera
// for the whole pack. Horizontal scale and the bottom edge stay fixed.
export function planHeadroom(width, height, tops, clearance = 8) {
  if (![width, height].every(n => Number.isSafeInteger(n) && n > 0 && n <= 2048 && n % 2 === 0) ||
      !Number.isSafeInteger(clearance) || clearance < 0 ||
      !Array.isArray(tops) || !tops.length) throw new RangeError('invalid frame or headroom inputs')
  let top = Infinity
  for (const y of tops) {
    if (!Number.isFinite(y)) throw new RangeError('missing or invalid vertical extent')
    top = Math.min(y, top)
  }
  // With the 2:1 coverage mask, padding must align to complete mask rows.
  const added = 2 * Math.ceil(Math.max(0, clearance - top) / 2)
  if (height + added > 2048) throw new RangeError('pack exceeds frame height limit')
  return {width, height: height + added, added, maskWidth: width/2, maskHeight: (height + added)/2}
}

// Pre-clipping full-mesh bounds, including accessories, in the original camera.
// Keep the camera centred and the floor fixed. Report the limiting frames so
// an outlier can be inspected before committing to a wider render.
export function planCanvas(width, height, clips, clearance = 8) {
  const limits = {}
  for (const [clip, frames] of Object.entries(clips)) {
    if (!clip || !Array.isArray(frames) || !frames.length) throw Error('no bounds for '+clip)
    for (const [frame, box] of frames.entries()) {
      if (!Array.isArray(box) || box.length !== 4 || !Array.from(box).every(Number.isFinite) ||
          box[0] >= box[2] || box[1] >= box[3]) throw Error('invalid bounds '+clip+'/'+frame)
      const [left, top, right, bottom] = box
      for (const [edge, gap] of Object.entries({left, top, right:width-right, bottom:height-bottom})) {
        if (!limits[edge] || gap < limits[edge].gap) limits[edge] = {clip,frame,gap}
      }
    }
  }
  if (!limits.top) throw Error('no frame bounds')
  const plan = planHeadroom(width,height,[limits.top.gap],clearance)
  if (limits.bottom.gap < 0)
    throw Error('below fixed floor: '+limits.bottom.clip+'/'+limits.bottom.frame)
  const side = 2*Math.ceil(Math.max(0,clearance-Math.min(limits.left.gap,limits.right.gap))/2)
  const paddedWidth = width + 2*side
  if (paddedWidth > 2048) throw Error('pack exceeds frame width limit')
  return {...plan,width:paddedWidth,maskWidth:paddedWidth/2,side,limits}
}

// Pack anchors and hit zones are measured up from the bottom.
export function padMetadata(manifest, character, plan) {
  const {width, height, added, maskWidth, maskHeight, side=0} = plan
  const {frameWidth:w,frameHeight:h} = manifest
  if (width !== w + 2*side || h + added !== height || added < 0 ||
      !Number.isSafeInteger(side) || side < 0 || side%2 || width > 2048 ||
      maskWidth*2 !== width || maskHeight*2 !== height || manifest.maskHeight*2 !== h ||
      manifest.maskWidth*2 !== w || height > 2048 ||
      ![width,height,w,h,manifest.maskWidth,manifest.maskHeight,maskWidth,maskHeight].every(n=>Number.isSafeInteger(n) && n>0))
    throw new RangeError('incompatible source or plan')
  const fraction = (value,oldSize,newSize,offset=0) => {
    if (!Number.isFinite(value) || value < 0 || value > 1) throw new RangeError('invalid anchor')
    return oldSize===newSize ? value : (value*oldSize+offset)/newSize
  }
  const clips = manifest.clips.map(c => {
    if (c.width!==w || c.height!==h || c.maskWidth!==w/2 || c.maskHeight!==h/2)
      throw new RangeError('inconsistent source dimensions')
    return {...c, width, height, maskWidth, maskHeight}
  })
  const out = {...manifest, frameWidth:width, frameHeight:height, maskWidth, maskHeight, clips,
    seatYFrac:fraction(manifest.seatYFrac,h,height), footYFrac:fraction(manifest.footYFrac,h,height)}
  if (side) out.sitXFrac = fraction(manifest.sitXFrac,w,width,side)
  const info = {...character}
  if (info.zones) info.zones = info.zones.map(zone => {
    const copy = {...zone}
    for (const key of ['standMinY','standMaxY','seatMinY','seatMaxY'])
      if (key in copy) copy[key]=fraction(copy[key],h,height)
    for (const key of ['minX','maxX'])
      if (side && key in copy) copy[key]=fraction(copy[key],w,width,side)
    return copy
  })
  return {manifest:out,character:info}
}

if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  if (process.argv.length!==3) throw Error('usage: node canvas.mjs BOUNDS.json')
  const {width,height,clips,clearance}=JSON.parse(readFileSync(process.argv[2],'utf8'))
  console.log(JSON.stringify(planCanvas(width,height,clips,clearance),null,2))
}
