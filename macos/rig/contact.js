// Offsets on top of the user's sampled PMX pose. Skinning, occlusion,
// lighting and alpha are all produced by the same 3-D renderer.
const SIDES = [['左', 1], ['右', -1]]
const HAIR_RE = /^Ctr_([LR])_HairE_01_(\d+)$/
const SKIRT_RE = /^Ctr_([FLR])_Skirt[A-C]?_0(\d)(?:·(\d))?$/
const WIND_PERIOD = 24

const S = t => {
  t = Math.min(1, Math.max(0, t))
  return t*t*(3-2*t)
}
// Keep the historical order of arithmetic so existing sampled rotations do
// not change, even by rounding to a different floating-point value.
const radians = degrees => degrees*Math.PI/180

function applyStretch({T, findBone, wave}) {
  // Open both raised arms in the camera plane. Keep feet, head and camera fixed.
  const q = wave(14,26,43,55)
  for (const [side, d] of SIDES) {
    const arm = findBone(side+'腕')
    if (!arm?.parent) continue
    const parent = arm.parent.getWorldQuaternion(new T.Quaternion())
    const world = new T.Quaternion().setFromAxisAngle(new T.Vector3(0,0,1), radians(-d*(39+6*wave(28,35,39,45))*q))
    arm.quaternion.premultiply(parent.clone().invert().multiply(world).multiply(parent))
  }
}

function applySwingOrPat({i, rot, morph, wave}, kind) {
  const pat = kind === 'seatpat'
  const q = pat?wave(0,6,14,23):wave(0,8,57,74)
  const yaw = pat?-18*q:-43*wave(5,21,32,51)+10*wave(46,57,60,74)
  const v = pat?Math.sin(i/23*Math.PI*2):Math.sin(i/23*Math.PI*2+0.42*Math.sin(i*0.13))
  rot('首',2*q,yaw*0.36,3*q)
  rot('頭',pat?8*q:4*q*v,yaw*0.64,pat?9*q:3*q*v)
  for (const [s, d] of SIDES) {
    rot(s+'目',0,yaw*0.13,0)
    const reach = (d*v+1)*0.5
    rot(s+'ひざD',q*(7-36*reach),0,0)
    rot(s+'足首D',q*(8*d*Math.sin(i*0.27-0.62)-4),0,0)
  }
  if (pat) {
    morph('笑い',q)
    morph('口角上げ',q)
  } else {
    morph('まばたき',Math.max(wave(7,8,9,11),wave(46,47,48,50)))
    morph('口角上げ',0.6*q)
  }
}

function applyBoot({rot, morph, wave}, kind) {
  const q = wave(0,6,15,29), kick = wave(1,7,11,23)
  const d = kind === 'boot'?1:-1, side = d === 1?'右':'左'
  rot('首',7*q,-5*d*q,0)
  rot('頭',11*q,-9*d*q,-7*d*q)
  rot('上半身',4*q,0,-4*d*q)
  rot(side+'足D',-18*kick,0,-5*d*kick)
  rot(side+'ひざD',44*kick,0,0)
  rot(side+'足首D',-20*kick,0,0)
  for (const [s, d] of SIDES) rot(s+'腕',0,0,d*14*q)
  morph('びっくり',0.5*q)
  morph('お',0.4*q)
}

function windVector(groupIndex) {
  // Eight surrounding cells of a 3x3 grid; the neutral center uses wriggle.
  // The final two groups are the vertical extremes.
  if (groupIndex >= 8) return {h: 0, hem: 0, lift: groupIndex === 8?1:-1}
  const grid = groupIndex >= 4?groupIndex+1:groupIndex
  return {h: grid%3-1, hem: Math.floor(grid/3)-1, lift: 0}
}

function applyWind({mesh, i, rot, morph}) {
  const p = 2*Math.PI*(i%WIND_PERIOD)/WIND_PERIOD
  const a = Math.sin(p), b = Math.cos(p)
  rot('首',8,8*a,2*b)
  rot('頭',6,6*a,-6*b)
  rot('上半身',-3,5*a,3*b)
  for (const [s, d] of SIDES) {
    const kick = (1+Math.sin(p*2+d*Math.PI/2))/2
    rot(s+'腕',-6,0,d*(26+10*Math.sin(2*p+d)))
    rot(s+'ひじ',0,-d*(12+6*b),0)
    rot(s+'手首',8*a,0,d*9*b)
    rot(s+'足D',-11-15*kick,0,d*(4+3*b))
    rot(s+'ひざD',18+24*kick,0,0)
    rot(s+'足首D',7+5*b,0,0)
  }
  morph('びっくり',0.45)
  morph('お',0.36+0.14*a)
  const {h, hem, lift} = windVector(Math.floor(i/WIND_PERIOD))
  // Keep the roots attached; the bones are already available without lookup.
  for (const bone of mesh.skeleton?.bones ?? []) {
    const m = HAIR_RE.exec(bone.name)
    if (m && +m[2] >= 3) {
      const side = m[1] === 'L'?1:-1
      rot(bone,-0.36*lift,0,(1.42*h+side*0.76*lift)*(+m[2]/9))
    }
    const sk = SKIRT_RE.exec(bone.name)
    if (sk) {
      const side = sk[1] === 'L'?1:sk[1] === 'R'?-1:0
      const gain = +sk[2] === 1?0.22:1
      rot(bone,0,0,(hem*1.35+lift*side*0.8)*gain)
    }
  }
}

// The renderer passes a total frame count; retain that argument for callers.
export function pose(T, mesh, kind, i, _n) {
  const findBone = name => mesh.skeleton?.getBoneByName(name)
  const rot = (target,x,y,z) => {
    const bone = typeof target === 'string'?findBone(target):target
    if (!bone) return
    bone.quaternion.multiply(new T.Quaternion().setFromEuler(new T.Euler(radians(x),radians(y),radians(z),'YXZ')))
  }
  const morph = (name,w) => {
    const j = mesh.morphTargetDictionary?.[name]
    if (j !== undefined && mesh.morphTargetInfluences) mesh.morphTargetInfluences[j] = w
  }
  const wave = (a,b,c,d) => S((i-a)/(b-a))*(1-S((i-c)/(d-c)))
  const ctx = {T, mesh, i, findBone, rot, morph, wave}
  if (kind === 'stretch') applyStretch(ctx)
  else if (kind === 'swing' || kind === 'seatpat') applySwingOrPat(ctx,kind)
  else if (kind.endsWith('boot')) applyBoot(ctx,kind)
  else if (kind === 'wind') applyWind(ctx)
  mesh.updateMatrixWorld(true)
}
