// node check_portals.js path/to/4TAK_01.map path/to/LOGS.txt
// Check emitted teleporter pads and landings against final exported solids.
const fs = require('node:fs')
const assert = require('node:assert/strict')
const { ents, plane, dot } = require('./parse')

const log = fs.readFileSync(process.argv[3], 'utf8').split('RETRYING MAP').at(-1)
const lines = [...log.matchAll(/^4TAK portal: (\S+) (ROOM_\S+) (-?\d+),(-?\d+),(-?\d+) -> (ROOM_\S+) (-?\d+),(-?\d+),(-?\d+)$/gm)]
assert(lines.length, 'No emitted teleporters in the final attempt')

const world = ents.find(e => e.keys.classname === 'worldspawn')
const solids = world.brushes.map(b => b.map(f => plane(f.pts)).filter(Boolean))
const solid = p => solids.some(b => b.every(f => dot(f.n, p) <= f.d + 0.001))
const origin = e => (e.keys.origin || '').trim().split(/\s+/).map(Number)
const pads = ents.filter(e => e.keys.classname === 'misc_teleporter' && /^tak4_trunk_/.test(e.keys.target || ''))
const dests = ents.filter(e => e.keys.classname === 'misc_teleporter_dest' && /^tak4_trunk_/.test(e.keys.targetname || ''))
assert.equal(pads.length, lines.length, 'pad count differs from final portal log')
assert.equal(dests.length, lines.length, 'destination count differs from final portal log')

function stand(x, y, z, what) {
  assert(solid([x, y, z - 1]), `${what}: missing floor at ${x},${y},${z}`)
  // A player is 32 wide and 56 tall; probe the hull edges and headroom.
  for (const u of [-15, 0, 15]) for (const v of [-15, 0, 15])
    for (const dz of [1, 30, 55])
      assert(!solid([x + u, y + v, z + dz]), `${what}: blocked at ${x + u},${y + v},${z + dz}`)
}

const targets = new Set()
for (const [, tag, r1, ...values] of lines) {
  let [px, py, pz] = values.slice(0, 3).map(Number)
  const r2 = values[3]
  let [dx, dy, dz] = values.slice(4).map(Number)
  assert(!targets.has(tag), `duplicate portal ${tag}`)
  targets.add(tag)
  assert.equal(pads.filter(e => e.keys.target === tag).length, 1, `expected one pad for ${tag}`)
  assert.equal(dests.filter(e => e.keys.targetname === tag).length, 1, `expected one destination for ${tag}`)
  const pad = pads.find(e => e.keys.target === tag)
  const dest = dests.find(e => e.keys.targetname === tag)
  assert.deepEqual(origin(pad), [px, py, pz + 24], `misaligned pad ${tag}`)
  assert.deepEqual(origin(dest), [dx, dy, dz + 24], `misaligned destination ${tag}`)
  stand(px, py, pz, `${tag} pad`)
  stand(dx, dy, dz, `${tag} landing`)
  // Arrival must be outside every 8-high solid pad and its 16-unit trigger.
  for (const other of pads) {
    const o = origin(other)
    const d = Math.hypot(o[0] - dx, o[1] - dy)
    assert(!(Math.abs(o[2] - 24 - dz) < 48 && d < 64),
      `${tag} landing overlaps pad ${other.keys.target} at ${d.toFixed(1)}`)
  }
  console.log(`OK ${tag}: ${r1} ${px},${py},${pz} -> ${r2} ${dx},${dy},${dz}`)
}
console.log(`PASS ${lines.length} teleporters, ${pads.length} pads, ${dests.length} destinations`)
