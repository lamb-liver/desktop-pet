import {test} from 'node:test'
import assert from 'node:assert/strict'
import {planCanvas, planHeadroom, padMetadata} from './canvas.mjs'
import {readFileSync} from 'node:fs'
import {planClips} from './export.mjs'

function fixture(w=288,h=312) {
  const clips=['idle','stretch','sit'].map(id=>({id,width:w,height:h,maskWidth:w/2,maskHeight:h/2}))
  const manifest={frameWidth:w,frameHeight:h,maskWidth:w/2,maskHeight:h/2,clips,
    footYFrac:10/h,seatYFrac:101/h,sitXFrac:.42}
  const character={zones:[{name:'head',minX:.3,maxX:.7,standMinY:.78,standMaxY:1,seatMinY:.59,seatMaxY:1}]}
  return {manifest,character}
}
test('enough headroom leaves metadata unchanged',()=>{
  const src=fixture()
  assert.deepEqual(padMetadata(src.manifest,src.character,planHeadroom(288,312,[12,13,8])),src)
})
test('one fixed top extension preserves all bottom anchors, hit zones and native scale',()=>{
  for(const [w,h] of [[288,312],[400,312],[320,406]]) {
    const p=planHeadroom(w,h,[14,10,-25.2,20],10)
    assert.equal(p.added,36)
    const src=fixture(w,h), {manifest:m,character:c}=padMetadata(src.manifest,src.character,p)
    assert.equal(m.sitXFrac,.42)
    assert.equal(m.frameWidth,w)
    for(const clip of m.clips) {
      assert.equal(clip.height,h+36)
      assert.equal(clip.maskHeight*2,clip.height)
      assert.equal(clip.width,w)
    }
    for(const k of ['seatYFrac','footYFrac'])
      assert.ok(Math.abs(m[k]*m.frameHeight-src.manifest[k]*h)<1e-9)
    for(const k of ['standMinY','standMaxY','seatMinY','seatMaxY'])
      assert.ok(Math.abs(c.zones[0][k]*m.frameHeight-src.character.zones[0][k]*h)<1e-9)
    assert.equal(c.zones[0].minX,.3)
    assert.deepEqual(src,fixture(w,h))
  }
})
test('fail closed for incompatible mask, empty or oversized capture',()=>{
  for(const ts of [[],[NaN],[Infinity],[-2000]])assert.throws(()=>planHeadroom(288,312,ts))
  assert.throws(()=>planHeadroom(288,311,[10]))
  const f=fixture()
  f.manifest.clips[1].maskHeight=15
  assert.throws(()=>padMetadata(f.manifest,f.character,planHeadroom(288,312,[0])))
})

test('asymmetric wing span uses a single centred camera across main and Extras',()=>{
  const load = name => JSON.parse(readFileSync(new URL('../../packs/phoenix-fantasy/'+name+'.json',import.meta.url)))
  const main=load('manifest'), extras=load('Extras/manifest'), character=load('character')
  const {frameWidth:w,frameHeight:h}=main
  const plan=planCanvas(w,h,{walk:[[-5,12,w-10,h-10],[10,14,w+13.5,h-9]],stretch:[[12,-3,w-15,h-8]]})
  assert.deepEqual(plan.limits.right,{clip:'walk',frame:1,gap:-13.5})
  assert.equal(plan.side,22)
  assert.equal(plan.added,12)
  const {manifest:m,character:c}=padMetadata(main,character,plan)
  const extra=padMetadata(extras,character,plan).manifest
  assert.equal(planClips(m,extra).jobs.length,planClips(main,extras).jobs.length)
  const near=(a,b)=>assert.ok(Math.abs(a-b)<1e-9)
  near(m.sitXFrac*m.frameWidth,main.sitXFrac*w+22)
  for (const key of ['footYFrac','seatYFrac']) near(m[key]*m.frameHeight,main[key]*h)
  for (const [i,z] of character.zones.entries())
    for (const key of ['minX','maxX']) if (key in z) near(c.zones[i][key]*m.frameWidth,z[key]*w+22)
  assert.deepEqual(main,load('manifest'))
  assert.deepEqual(character,load('character'))
})

test('left edge and invalid or clipped captures',()=>{
  assert.equal(planCanvas(288,312,{sit:[[-9,10,270,310]]}).side,18)
  for (const frames of [[],[[0,1,2]],[[1,1,NaN,5]],[[3,0,2,2]],[[0,0,4,313]],[[-1000,0,2,2]]])
    assert.throws(()=>planCanvas(288,312,{sit:frames}))
  assert.throws(()=>planCanvas(288,312,{}))
})
