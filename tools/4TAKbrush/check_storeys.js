// node check_storeys.js path/to/4TAK_01.map path/to/LOGS.txt
// Check the final exported solids, independently of the planner's span list.
const fs = require('node:fs');
const assert = require('node:assert/strict');
const {ents, plane, dot} = require('./parse');
const log = fs.readFileSync(process.argv[3], 'utf8').split('RETRYING MAP').at(-1);
const plans = [...log.matchAll(/4TAK storeys: (.+?) grid=128x128x192 xy=(-?\d+),(-?\d+)\.\.(-?\d+),(-?\d+) floors=(-?\d+)\/(-?\d+) clear=(\d+)\/(\d+) stair=(\d+)(?: tower=(\d+))?/g)];
assert(plans.length, 'No storey generated');
const byTower = new Map();
for (const plan of plans) {
  const tower = Number(plan[11] || 1);
  if (!byTower.has(tower)) byTower.set(tower, []);
  byTower.get(tower).push(plan);
}
const world = ents.find(e => e.keys.classname === 'worldspawn');
const solids = world.brushes.map(b => b.map(f => plane(f.pts)).filter(Boolean));
const solid = p => solids.some(b => b.every(f => dot(f.n,p) <= f.d + 0.001));
let probes = 0;
function walk(x,y,z) {
  assert(solid([x,y,z-1]), `missing floor at ${x},${y},${z}`);
  for (const h of [1,48,96,127])
    assert(!solid([x,y,z+h]), `blocked at ${x},${y},${z+h}`);
  probes++;
}
// A reroll may leave older stacks in the log. Group each tower by its
// tower id, then retain the last ground connection and flights above it.
const towerStacks = [];
for (const [tower, list] of [...byTower.entries()].sort((a,b) => a[0]-b[0])) {
  const first = list.findLastIndex(p => p[1].startsWith('ROOM_'));
  assert(first >= 0, `missing ground stair for tower ${tower}`);
  const stack = list.slice(first);
  if (process.argv.includes('--three')) assert(stack.length>=2,`expected a third floor for tower ${tower}`);
  const count = process.argv.find(v=>v.startsWith('--floors='));
  if (count) assert.equal(stack.length+1,Number(count.split('=')[1]),`wrong floor count for tower ${tower}`);
  for (let i=1;i<stack.length;i++) {
    const lower=stack[i-1],upper=stack[i];
    assert.deepEqual(upper.slice(2,6),lower.slice(2,6),'misaligned floor plates');
    assert.equal(upper[6],lower[7],'incorrect return flight elevation');
    assert.equal(upper[10],lower[10],'misaligned stair directions');
    assert.equal(upper[1].split(' -> ')[0],lower[1].split(' -> ').at(-1),'wrong departure room');
  }
  towerStacks.push({tower, stack});
}
function checkPlate([,path,...values],index,stack) {
const returning = index > 0;
const middle = index+1 < stack.length;
const [x,y,X,Y,base,upper,below,above,dir] = values.map(Number);
assert.equal(upper-base,192);
assert.equal(below,144);
assert(above>=144);
assert.equal((X-x)*(Y-y), (path.split(' -> ').length-1)*256*256);
for (let i=x+64;i<X;i+=128) for (let j=y+64;j<Y;j+=128) {
  walk(i,j,base);
  walk(i,j,upper);
  assert(solid([i,j,upper-47]), 'missing slab underside');
}
const horizontal = dir===2 || dir===8;
const edge = ({2:y,4:x,6:X,8:Y})[dir];
const sign = dir===2 || dir===4 ? -1 : 1;
const point = (u,d) => horizontal ? [u,edge+sign*d] : [edge+sign*d,u];
const centers = [];
for (let u=(horizontal?x:y)+128;u<(horizontal?X:Y);u+=256)
  if (!solid([...point(u,-8),upper+48])) centers.push(u);
assert.equal(centers.length,middle ? 2 : 1,'unexpected stair openings');
if (middle) {
  // Only the lower flight has a tread at the middle floor height.
  const arrival = centers.find(u => !solid([...point(u,12),upper+8]));
  assert(arrival !== undefined,'missing lower flight');
  centers[0] = arrival;
}
if (X-x===512 || Y-y===512) {
  for (const off of [-104,104]) {
    const cx=(x+X)/2, cy=(y+Y)/2;
    assert(solid([cx+(horizontal?0:off),cy+(horizontal?off:0),upper+48]),
      'missing divider jamb');
  }
}
for (const offset of [-95,0,95]) {
  const u = centers[0]+offset;
  walk(...point(u,-8),upper);
  if (returning) {
    const departure = (horizontal?x+X:y+Y)-centers[0];
    walk(...point(departure+offset,-8),base);
    for (let i=0;i<6;i++) {
      walk(...point(departure+offset,12+i*24),base+16*(i+1));
      walk(...point(u,12+i*24),upper-i*16);
    }
    for (const d of [145,240,335]) {
      walk(...point(u,d),base+96);
      walk(...point(departure+offset,d),base+96);
      walk(...point((departure+centers[0])/2,d),base+96);
    }
  } else {
    for (let i=0;i<12;i++) walk(...point(u,12+i*24),upper-i*16);
    walk(...point(u,384),base);
  }
  if (X-x===512 || Y-y===512) {
    const cx=(x+X)/2, cy=(y+Y)/2;
    walk(cx+(horizontal?0:offset),cy+(horizontal?offset:0),upper);
  }
}
for (const name of path.split(' -> ').slice(1)) {
  const nav = [...log.matchAll(new RegExp(`NAV: ${name} reachable (\\d+)/(\\d+) direct, (\\d+)/(\\d+) final`,'g'))].at(-1);
  assert(nav && Number(nav[4])>0 && nav[3]===nav[4], `unreachable ${name}`);
  console.log(nav[0]);
}
console.log(path);
return {point,center:centers[0],other:(horizontal?x+X:y+Y)-centers[0],upper,base};
}
const towerRoutes=[];
for (const {tower,stack} of towerStacks) {
  const plates=stack.map((plan,index)=>checkPlate(plan,index,stack));
  const route=[];
  for (const [i,{point,center,other,upper,base}] of plates.entries()) {
    if (!i) route.push([...point(center,384),base]);
    else {
      route.push([...point(other,240),base+96]);
      route.push([...point(center,240),base+96]);
    }
    route.push([...point(center,-128),upper]);
    if (stack[i][1].split(' -> ').length===3) route.push([...point(other,-128),upper]);
  }
  towerRoutes.push({tower,stack,plates,route});
}
const lastLog=log.slice(plans.at(-1).index);
const keys=[...lastLog.matchAll(/4TAK upstairs key: (\S+) (\S+) xyz=(-?\d+),(-?\d+),(-?\d+)/g)];
for (const key of keys) {
  const matches=ents.filter(e=>e.keys.classname===key[1]);
  assert.equal(matches.length,1,'duplicate or missing upstairs key');
  assert.deepEqual(matches[0].keys.origin.split(' ').map(Number),key.slice(3).map(Number));
  const z=Number(key[5])-16;
  const target=[Number(key[3]),Number(key[4]),z];
  let placed=false;
  for (const group of towerRoutes) {
    const plate=group.plates.findIndex(p=>p.upper===z);
    if (plate<0) continue;
    const rooms=group.stack[plate][1].split(' -> ').slice(1);
    const room=rooms.indexOf(key[2]);
    if (room<0) continue;
    const index=group.route.findIndex(p=>p[2]===z)+room;
    assert.equal(group.route[index][2],z);
    walk(...target);
    // Detour from the room centre and rejoin the same walking line.
    group.route.splice(index+1,0,target,group.route[index]);
    placed=true;
    break;
  }
  assert(placed,`key ${key[2]} is not on a matching upper floor`);
  console.log(key[0]);
}
if (process.argv.includes('--key')) assert(keys.length,'expected an upstairs key');
const crossing=log.match(/4TAK crossing: (\S+) -> (\S+) xy=(-?\d+),(-?\d+) dir=(\d+) floors=(-?\d+)\/(-?\d+)\/(-?\d+)/);
if (process.argv.includes('--crossing')) assert(crossing,'expected a cross-room route');
const crossingRoute=[];
if (crossing) {
  const [x,y,dir,a,top,b]=crossing.slice(3).map(Number);
  assert.notEqual(crossing[1],crossing[2]);
  assert(/NAV: elevated crossing links=\d+ valid=true/.test(log));
  const point=(d,u)=>dir===6?[x+d,y+u]:[x+u,y+d];
  for (const sign of [-1,1]) {
    const base=sign===1?b:a, steps=(top-base)/16;
    const foot=sign*(96+steps*24+32);
    for (const offset of [-95,0,95]) {
      walk(...point(foot,offset),base);
      walk(...point(sign*48,offset),top);
      for(let i=0;i<steps;i++) walk(...point(sign*(108+24*i),offset),top-i*16);
    }
    crossingRoute.push([...point(foot,0),base]);
  }
  crossingRoute.splice(1,0,[x,y,top]);
  console.log(crossing[0]);
}
const bridges=[...log.matchAll(/4TAK bridge: bridge=(\d+) kind=tower-tower from=(\S+) to=(\S+) z=(-?\d+) width=(\d+) clear=(\d+) axis=(x|y) x1=(-?\d+) y1=(-?\d+) x2=(-?\d+) y2=(-?\d+)/g)];
if (process.argv.includes('--bridge')) {
  assert(bridges.length,'expected a tower-to-tower bridge');
  const summary=lastLog.match(/4TAK CHECK: \S+: exit reachable, .*?lock keys \[([^\]]*)\]/);
  assert(summary,'missing reachable exit summary');
  const locks=summary[1].split(/,\s*/).filter(Boolean);
  assert(locks.length,'bridge progression fixture needs a locked exit route');
  for (const key of locks) {
    assert(lastLog.includes(`NAV: tower bridge withheld=${key} exit_reachable=false`),
      `bridge must not bypass ${key}`);
  }
  const nav=lastLog.match(/NAV: (\d+) nodes, ([\d.]+) links on/);
  assert(nav && +nav[1]<32768 && +nav[2]*2<32768,'NAV3 signed index budget exceeded');
}
const bridgeRoutes=[];
for (const bridge of bridges) {
  const [id,from,to,zs,ws,cs,axis,x1s,y1s,x2s,y2s]=bridge.slice(1);
  const z=Number(zs), x1=Number(x1s), y1=Number(y1s), x2=Number(x2s), y2=Number(y2s);
  assert(/^STOREY_ROOM_/.test(from) && /^STOREY_ROOM_/.test(to),'bridge endpoints must be storey rooms');
  assert.equal(Number(ws),192,'bridge must be 192 wide');
  assert.equal(Number(cs),144,'bridge must have 144 clear');
  assert(new RegExp(`NAV: bridge bridge=${id} links=[1-9]\\d* valid=true`).test(lastLog),
    `bridge ${id} failed nav validation`);
  function landing(name,x,y) {
    const group=towerRoutes.find(g=>g.stack.some(p=>p[1].split(' -> ').slice(1).includes(name) &&
      +p[7]===z && +p[2]<x && x<+p[4] && +p[3]<y && y<+p[5]));
    assert(group,`bridge ${id}: wrong landing for ${name}`);
    return group.tower;
  }
  assert.notEqual(landing(from,x1,y1),landing(to,x2,y2),'bridge must connect distinct towers');
  assert.equal(axis==='x'?y1:x1,axis==='x'?y2:x2,'skewed bridge');
  const length=axis==='x'?x2-x1:y2-y1;
  assert(length>=256 && length%128===0,'invalid bridge length');
  for (const offset of [-80,0,80]) {
    for (let d=0;d<=length;d+=16) {
      const x=x1+(axis==='x'?d:offset),y=y1+(axis==='y'?d:offset);
      walk(x,y,z);
      assert(!solid([x,y,z+143]),`bridge ${id}: low ceiling at ${x},${y}`);
    }
  }
  console.log(bridge[0]);
  bridgeRoutes.push([[x1,y1,z],[Math.round((x1+x2)/2),Math.round((y1+y2)/2),z],[x2,y2,z]]);
}
const output=process.argv.find(v=>v.startsWith('--route='));
if (output) {
  const lines=[];
  for (const path of [...towerRoutes.map(t=>t.route),crossingRoute,...bridgeRoutes]) {
    if (!path.length) continue;
    const points=path.concat(path.slice(0,-1).reverse());
    lines.push(...points.map((p,i)=>(i?'W ':'S ')+p.join(' ')));
  }
  fs.writeFileSync(output.slice(8),lines.join('\n')+'\n');
}
console.log(`${probes} floor and headroom probes passed`);
