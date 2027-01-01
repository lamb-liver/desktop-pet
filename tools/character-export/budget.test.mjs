import test from 'node:test'
import assert from 'node:assert/strict'
import {estimate} from './budget.mjs'

const fixture={diskBytes:1024,sections:[{pixels:1000,bytes:800}],
  clips:[240,90,60,40,30].map(frames=>({frames,width:400,height:400,compressed:200}))}

test('include quarter-resolution masks and separate snapshot bytes from disk',()=>{
  const b=estimate(fixture,400,400)
  assert.equal(b.fourClips,(240+90+60+40)*(4*400*400+200*200))
  assert.equal(b.snapshotBytes,1000)
  assert.equal(b.diskBytes,1024)
  assert.equal(b.overClipLimit,false)
})
test('warn on crossing native per-clip and aggregate section budgets',()=>{
  assert.equal(estimate(fixture,400,500).overClipLimit,false)
  assert.equal(estimate(fixture,400,2002).overClipLimit,true)
  for(const section of [{bytes:385*1024*1024,pixels:10},{bytes:10,pixels:1200000001}])
    assert.equal(estimate({...fixture,sections:[section]},400,400).overSectionLimit,true)
  assert.throws(()=>estimate(fixture,301,400))
})
