import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdirSync,mkdtempSync,rmSync,writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {summarize} from './trial.mjs'

function trial(t,size) {
  const dir=mkdtempSync(join(tmpdir(),'trial-'))
  t.after(()=>rmSync(dir,{recursive:true,force:true}))
  const save=(id,dimensions=size)=>{
    const frames=[0,1].map(()=>({
      bounds:{左鞋:[0,0,1,100],右鞋:[0,0,1,100]},
      pts:{左足首:[80,90],右足首:[90,90]},support:[70,100,50]
    }))
    const data={id,...dimensions,frame:(dimensions?.height??312)/10,rigScale:1,angle:0,seat:49,seconds:1,frames}
    writeFileSync(join(dir,id+'.json'),JSON.stringify(data))
    mkdirSync(join(dir,id),{recursive:true})
    // The aggregator only counts bytes. No renderer or model is involved.
    for (const i of frames.keys()) writeFileSync(join(dir,id,i+'.png'),'x')
  }
  for (const id of ['idle','start','walk','stop','rightstart','rightwalk','rightstop','sit','perch','rise']) save(id)
  return {dir,save}
}

test('legacy projection and wider camera preserve native stride, not panel speed in pixels',t=>{
  for (const size of [undefined,{width:360,height:400}]) {
    const {dir}=trial(t,size)
    const report=summarize(dir,{coreOnly:true})
    assert.equal(report.width,size?.width??288)
    assert.equal(report.height,size?.height??312)
    assert.ok(Math.abs(report.stepPx-1.9)<1e-9)
    const drift=report.clips.walk.defaultSpeedContacts[0].ankleDriftPx
    assert.ok(Math.abs(drift-50.6*report.width/144/15)<1e-9)
    assert.deepEqual(report.clips.perch.supportDeltaPx,[1,1])
    assert.equal(report.twirl,'not tested')
    assert.throws(()=>summarize(dir),/twirl.json/)
  }
})

test('incomplete dimensions and mixed cameras cannot enter a trial report',t=>{
  const {dir,save}=trial(t,{width:360,height:400})
  save('rise',{width:360})
  assert.throws(()=>summarize(dir,{coreOnly:true}),/Invalid projection rise/)
  save('rise',{width:362,height:400})
  assert.throws(()=>summarize(dir,{coreOnly:true}),/Inconsistent trial rise/)
})
