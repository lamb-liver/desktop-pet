import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import assert from 'node:assert/strict'
import test from 'node:test'

// Load the renderer's standalone ESM file without requiring a package.json.
const loadPose = async source =>
  (await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'))).pose
const pose = await loadPose(await readFile(new URL('./contact.js', import.meta.url)))

const sides = ['左', '右']
const bones = ['首', '頭', '上半身', ...sides.flatMap(side =>
  ['腕', '目', '足D', 'ひざD', '足首D', 'ひじ', '手首'].map(name => side + name)
), 'Ctr_L_HairE_01_2', 'Ctr_L_HairE_01_3', 'Ctr_R_HairE_01_9',
'Ctr_F_SkirtA_01', 'Ctr_L_SkirtB_03·2', 'Ctr_R_SkirtC_02', 'unrelated']
const morphs = ['笑い', '口角上げ', 'まばたき', 'びっくり', 'お']
const clips = [['stretch', 69], ['swing', 75], ['seatpat', 24],
  ['boot', 30], ['leftboot', 30], ['wind', 240]]

class Euler {
  constructor(...args) { this.args = args }
}
class Vector3 {
  constructor(...args) { this.args = args }
}
// Model-shaped spy records exact ordered source values, including world-space
// stretch composition. The test checks offsets, not Three.js skinning/rendering.
class Quaternion {
  constructor(value = ['identity']) { this.value = value }
  setFromEuler(euler) { this.value = ['euler', ...euler.args]; return this }
  setFromAxisAngle(axis, angle) { this.value = ['axis', ...axis.args, angle]; return this }
  clone() { return new Quaternion(this.value) }
  invert() { this.value = ['invert', this.value]; return this }
  multiply(other) { this.value = ['multiply', this.value, other.value]; return this }
  premultiply(other) { this.value = ['premultiply', this.value, other.value]; return this }
}
const T = { Euler, Vector3, Quaternion }
function fixture({ absent = [], morphless = false, parentless = [], skeletonless = false } = {}) {
  const present = bones.filter(name => !absent.includes(name)).map(name => ({
    name,
    quaternion: new Quaternion(),
    parent: parentless.includes(name) ? undefined : {
      getWorldQuaternion(q) { q.value = ['parent', name]; return q }
    }
  }))
  let lookups = 0, updates = 0
  const mesh = {
    skeleton: skeletonless ? undefined : {
      bones: present,
      getBoneByName(name) { lookups++; return present.find(bone => bone.name === name) }
    },
    updateMatrixWorld(force) { assert.equal(force, true); updates++ }
  }
  if (!morphless) {
    mesh.morphTargetDictionary = Object.fromEntries(morphs.map((name, i) => [name, i]))
    mesh.morphTargetInfluences = new Array(morphs.length).fill(0)
  }
  const output = () => ({
    bones: present.map(bone => [bone.name, bone.quaternion.value]),
    morphs: mesh.morphTargetInfluences,
    updates
  })
  return { mesh, output, lookupCount: () => lookups }
}
function sample(fn) {
  return clips.flatMap(([kind, frames]) => Array.from({length: frames}, (_, i) => {
    const f = fixture()
    fn(T, f.mesh, kind, i, frames)
    assert.equal(f.output().updates, 1, kind)
    return [kind, i, f.output()]
  }))
}
test('existing six authoring clips keep calibrated offsets across all 468 sampled frames', () => {
  // Round only the digest's input to accommodate libm variations across Node/OS
  // versions. For a refactor comparison, optionally set CONTACT_BASE_REF to a
  // local revision; the separate assertion then compares exact numeric values.
  const rounded = JSON.stringify(sample(pose), (_, v) =>
    typeof v === 'number' ? Number(v.toFixed(9)) : v)
  assert.equal(createHash('sha256').update(rounded).digest('hex'), '54de254555e9cf7ba52f8ae83e5e25df9b6fb1dec9aa363f9ee2ba92dfbe431f')
})
if (process.env.CONTACT_BASE_REF) {
  test('every frame exactly matches the specified Git baseline', async () => {
    const source = execFileSync('git', ['show', process.env.CONTACT_BASE_REF + ':macos/rig/contact.js'],
      { cwd: fileURLToPath(new URL('.', import.meta.url)) })
    const baseline = await loadPose(source)
    assert.deepEqual(sample(pose), sample(baseline))
  })
}
test('optional bones, stretch parents and morph data can be absent', () => {
  for (const [kind, frames] of clips) {
    for (const options of [
      { absent: ['左腕', '左ひざD', '頭'], morphless: true, parentless: ['右腕'] },
      { skeletonless: true, morphless: true }
    ]) {
      const f = fixture(options)
      assert.doesNotThrow(() => pose(T, f.mesh, kind, Math.floor(frames / 2), frames), kind)
      assert.equal(f.output().updates, 1, kind)
    }
  }
})
test('absent dictionary or influence array does not throw', () => {
  for (const property of ['morphTargetDictionary', 'morphTargetInfluences']) {
    const f = fixture()
    delete f.mesh[property]
    assert.doesNotThrow(() => pose(T, f.mesh, 'seatpat', 10, 24))
  }
})
test('wind uses bone objects directly, without rescanning named accessories', () => {
  const f = fixture()
  pose(T, f.mesh, 'wind', 100, 240)
  assert.equal(f.lookupCount(), 15) // neck, head, torso, and six limbs per side
})
