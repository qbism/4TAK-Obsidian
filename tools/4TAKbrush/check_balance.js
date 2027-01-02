// Count actual exported entities, excluding coop-only reinforcements from solo.
// Usage: node tools/4TAKbrush/check_balance.js file.map [--check]
const fs = require('fs');
const assert = require('assert');
const map = fs.readFileSync(process.argv[2], 'utf8');
const skills = [0,0,0], weapons = new Set(), monsters = {};
let coop=0, health=0, guns=0, ammo=0, armor=0;
for (const [block] of map.matchAll(/\{[^{}]*\}/g)) {
  const c = block.match(/"classname"\s+"([^"]+)"/)?.[1] || '';
  if (c.startsWith('weapon_')) { guns++; weapons.add(c.slice(7)); }
  if (c.startsWith('item_health')) health++;
  if (c.startsWith('item_armor')) armor++;
  if (c.startsWith('ammo_')) ammo++;
  if (!c.startsWith('monster_')) continue;
  const flags = Number(block.match(/"spawnflags"\s+"(\d+)"/)?.[1] || 0);
  if (flags & 0x4000) { coop++; continue; }
  monsters[c] = (monsters[c] || 0)+1;
  for (let i=0;i<3;i++) if (!(flags & (256<<i))) skills[i]++;
}
console.log({skills,coop,health,armor,ammo,guns,weapons:[...weapons],monsters});
if (process.argv.includes('--check')) {
  // Normal settings, full-size Deanship regression.
  assert(skills[0]>0 && skills[0]<skills[1] && skills[1]<skills[2]);
  assert(!monsters.monster_beserk && !monsters.monster_flipper);
  assert(weapons.size>=5 && weapons.has('shotgun'));
  assert(health>0 && health<150 && ammo>0);
}
