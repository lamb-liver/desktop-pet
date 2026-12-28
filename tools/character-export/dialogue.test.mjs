import test from 'node:test'
import assert from 'node:assert/strict'
import {existsSync,readFileSync} from 'node:fs'
import {measuredZones} from './zones.mjs'

const root=new URL('./drafts/remielle-shadow-pool/',import.meta.url)
const read=name=>readFileSync(new URL(name,root),'utf8')
const {_delivery:policy,...draft}=JSON.parse(read('dialogue.json'))
const zones=JSON.parse(read('zones.plan.json'))
const periods=['morning','day','evening','night']

test('synthetic samples exercise both poses and detect a higher-priority zone stealing a click',()=>{
  // Separate stripes exercise routing only. These are not character measurements.
  const fixture=Object.fromEntries(zones.map(({name},i)=>{
    const x=(i+.5)/zones.length
    return [name,{minX:i/zones.length,maxX:(i+1)/zones.length,
      standMinY:.6,standMaxY:.9,seatMinY:.3,seatMaxY:.7,stand:[x,.8],seat:[x,.5]}]
  }))
  const result=measuredZones(zones,fixture,draft)
  assert.deepEqual(result.map(z=>z.dialogue),zones.map(z=>z.dialogue))
  assert.ok(result.every(z=>!('seat' in z) && !('stand' in z)))
  assert.throws(()=>measuredZones(zones,{},draft))
  const altered=patch=>({...fixture,head:{...fixture.head,...patch}})
  assert.throws(()=>measuredZones(zones,altered({seatMinY:undefined}),draft),/seatMinY/)
  assert.throws(()=>measuredZones(zones,altered({minX:0,seat:fixture.face.seat}),draft),/head seat hit face/)
  assert.throws(()=>measuredZones(zones,altered({stand:[.99,.1]}),draft),/head stand hit nothing/)
})

test('draft stays out of the pack catalog and keeps unmeasured zones separate',()=>{
  const character=JSON.parse(read('character.json'))
  assert.equal(character.id,root.pathname.split('/').at(-2))
  assert.match(character.id,/^[a-z0-9_-]{1,64}$/)
  assert.ok(character.name.trim())
  assert.equal(character.zones,undefined)
  assert.equal(existsSync(new URL('manifest.json',root)),false)
  assert.equal(new Set(zones.map(z=>z.name)).size,zones.length)
  for(const zone of zones){
    assert.equal(zone.action,zone.name==='head'?'headPat':'click')
    assert.ok(draft[zone.dialogue],zone.name)
  }
})

test('default lines cover the existing events and planned touch regions across all periods',()=>{
  const baseline=JSON.parse(readFileSync(new URL('../../packs/phoenix-fantasy/dialogue.json',import.meta.url)))
  const expected=new Set([...Object.keys(baseline),...zones.map(z=>z.dialogue)])
  assert.deepEqual(new Set(Object.keys(draft)),expected)
  assert.ok(Buffer.byteLength(read('dialogue.json'))<=65536)
  const seen=new Set()
  for(const [event,lines] of Object.entries(draft)){
    const options=lines.map(line=>typeof line==='string'?{period:'*',text:line}:line)
    for(const {period,text} of options){
      assert.ok(['*',...periods].includes(period))
      assert.ok(text.trim() && text.trim()===text && Buffer.byteLength(text)<=96,text)
      assert.doesNotMatch(text,/[|\p{Cc}\p{Zl}\p{Zp}]/u)
      assert.ok(!seen.has(text),text)
      seen.add(text)
    }
    for(const part of periods){
      // Both runtimes try the shared shoe pool before general.
      const groups=['leftShoe','rightShoe'].includes(event) ? [event,'shoe'] : [event]
      const available=groups.flatMap(key=>draft[key]).filter(o=>
        typeof o==='string'||(!o.special && (o.period==='*'||o.period===part)))
      assert.ok(available.length>=4,event)
      if(event==='return') assert.ok(options.some(o=>o.period===part))
    }
  }
})

test('optional speech only changes listed interaction events',()=>{
  assert.equal(policy.version,1)
  assert.equal(policy.oncePerPhase,true)
  for(const [key,rate] of Object.entries(policy.chance)){
    assert.ok(Object.hasOwn(draft,key))
    assert.ok(Number.isInteger(rate) && rate>=0 && rate<=100)
  }
  assert.ok(policy.specialPercent>0 && policy.specialPercent<50)
  for(const event of ['morning','water','rest','full','zzzBattery'])
    assert.ok(!Object.hasOwn(policy.chance,event))
})

test('v0.11.1 reminders make sense alone and avoid inventing battery status',()=>{
  for (const event of ['water','rest','full','zzzBattery']) {
    for (const line of draft[event]) {
      if (event==='water') assert.match(line,/喝.*水|水.*喝/)
      if (event==='rest') assert.match(line,/歇|休息|起來走/)
      assert.ok([...line].length<=12,line)
      assert.doesNotMatch(line,/已回滿|電量|手動估算|該起來休息|補充水分|240|同步/)
    }
  }
})
