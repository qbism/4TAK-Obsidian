// node check_storeys.js path/to/4TAK_01.map path/to/LOGS.txt
// Check the final exported solids, independently of the planner's span list.
const fs = require('node:fs');
const assert = require('node:assert/strict');
const {ents, plane, dot} = require('./parse');
const log = fs.readFileSync(process.argv[3], 'utf8').split('RETRYING MAP').at(-1);
const plans = [...log.matchAll(/4TAK storeys: (.+?) grid=128x128x192 xy=(-?\d+),(-?\d+)\.\.(-?\d+),(-?\d+) floors=(-?\d+)\/(-?\d+) clear=(\d+)\/(\d+) stair=(\d+)(?: tower=(\d+))?/g)];
assert(plans.length, 'No storey generated');
const annexLogs = [...log.matchAll(/4TAK annex: tower=(\d+) level=(\d+) room=(\S+) xy=(-?\d+),(-?\d+)\.\.(-?\d+),(-?\d+) core=(-?\d+),(-?\d+)\.\.(-?\d+),(-?\d+) floor=(-?\d+) roof=(-?\d+) doors=(\d+)/g)];
const annexByKey = new Map();
for (const m of annexLogs) annexByKey.set(`${m[1]}:${m[2]}:${m[12]}`, {
  tower:+m[1], level:+m[2], room:m[3],
  x1:+m[4], y1:+m[5], x2:+m[6], y2:+m[7],
  cx1:+m[8], cy1:+m[9], cx2:+m[10], cy2:+m[11],
  floor:+m[12], roof:+m[13], doors:+m[14]});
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
const annexRooms = [];
for (const [tower, list] of [...byTower.entries()].sort((a,b) => a[0]-b[0])) {
  const first = list.findLastIndex(p => p[1].startsWith('ROOM_'));
  assert(first >= 0, `missing ground stair for tower ${tower}`);
  const stack = list.slice(first);
  if (process.argv.includes('--three')) assert(stack.length>=2,`expected a third floor for tower ${tower}`);
  const count = process.argv.find(v=>v.startsWith('--floors='));
  if (count) assert.equal(stack.length+1,Number(count.split('=')[1]),`wrong floor count for tower ${tower}`);
  const plates = stack.map((plan,i) => {
    const annex = annexByKey.get(`${tower}:${i+1}:${plan[7]}`) || null;
    if (annex) annexRooms.push(annex);
    return {plan, tower, level:i+1, annex};
  });
  const coreOf = p => p.annex ? [p.annex.cx1,p.annex.cy1,p.annex.cx2,p.annex.cy2] : [p.plan[2],p.plan[3],p.plan[4],p.plan[5]].map(Number);
  for (let i=1;i<plates.length;i++) {
    const lower=plates[i-1], upper=plates[i];
    assert.deepEqual(coreOf(upper),coreOf(lower),'misaligned floor plates');
    assert.equal(upper.plan[6],lower.plan[7],'incorrect return flight elevation');
    assert.equal(upper.plan[10],lower.plan[10],'misaligned stair directions');
    assert.equal(upper.plan[1].split(' -> ')[0],lower.plan[1].split(' -> ').at(-1),'wrong departure room');
  }
  towerStacks.push({tower, stack, plates});
}
function checkPlate(plate,index) {
const {plan, annex} = plate;
const [,path,...values] = plan;
const stack = towerStacks.find(t=>t.tower===plate.tower).plates;
const returning = index > 0;
const middle = index+1 < stack.length;
const [x,y,X,Y,base,upper,below,above,dir] = values.map(Number);
const [cx1,cy1,cx2,cy2] = annex ? [annex.cx1,annex.cy1,annex.cx2,annex.cy2] : [x,y,X,Y];
assert.equal(upper-base,192);
assert.equal(below,144);
assert(above>=144);
assert.equal((cx2-cx1)*(cy2-cy1), (path.split(' -> ').length-1)*256*256);
if (annex) {
  assert.equal(annex.floor,upper);
  assert(annex.roof-upper>=144,'annex headroom below 144');
  assert.equal(annex.doors,2,'annex must open into both core rooms');
  assert.equal(x,Math.min(cx1,annex.x1));
  assert.equal(y,Math.min(cy1,annex.y1));
  assert.equal(X,Math.max(cx2,annex.x2));
  assert.equal(Y,Math.max(cy2,annex.y2));
  assert.equal((annex.x2-annex.x1)*(annex.y2-annex.y1),256*512,'unexpected annex size');
  assert.equal((X-x)*(Y-y),(cx2-cx1)*(cy2-cy1)+256*512,'expanded plate mismatch');
  // Floor, headroom and slab across the whole expanded plate.
  for (let i=x+64;i<X;i+=128) for (let j=y+64;j<Y;j+=128) {
    walk(i,j,upper);
    assert(solid([i,j,upper-47]), 'missing slab underside');
  }
  // The previous flight's landing floor only exists on the core.
  for (let i=cx1+64;i<cx2;i+=128) for (let j=cy1+64;j<cy2;j+=128) walk(i,j,base);
} else {
  for (let i=x+64;i<X;i+=128) for (let j=y+64;j<Y;j+=128) {
    walk(i,j,base);
    walk(i,j,upper);
    assert(solid([i,j,upper-47]), 'missing slab underside');
  }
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
const cmx=(cx1+cx2)/2, cmy=(cy1+cy2)/2;
if (cx2-cx1===512 || cy2-cy1===512) {
  for (const off of [-104,104]) {
    assert(solid([cmx+(horizontal?0:off),cmy+(horizontal?off:0),upper+48]),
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
  if (cx2-cx1===512 || cy2-cy1===512) {
    walk(cmx+(horizontal?0:offset),cmy+(horizontal?offset:0),upper);
  }
}
let annexRoute = null;
if (annex) {
  // Two doors connect the gallery to the entry and wing rooms, forming a loop.
  const a=annex;
  let alongX, bx, by, side;
  if (a.x1>=cx2-0.01) { side=6; alongX=false; bx=cx2; by=null; }
  else if (a.x2<=cx1+0.01) { side=4; alongX=false; bx=cx1; by=null; }
  else if (a.y1>=cy2-0.01) { side=8; alongX=true; bx=null; by=cy2; }
  else if (a.y2<=cy1+0.01) { side=2; alongX=true; bx=null; by=cy1; }
  else assert.fail('annex not attached to core');
  const baseU = alongX ? cx1 : cy1;
  const doorA = baseU+128, doorB = baseU+384;
  const lineOffset = (side===8||side===6) ? -8 : 8;
  const line = alongX ? (by+lineOffset) : (bx+lineOffset);
  for (const c of [doorA,doorB]) {
    const p = alongX ? [c,by] : [bx,c];
    walk(p[0],p[1],upper);
    const inn = alongX ? [c,(side===8 ? by-32 : by+32)] : [(side===6 ? bx-32 : bx+32),c];
    const out = alongX ? [c,(side===8 ? by+32 : by-32)] : [(side===6 ? bx+32 : bx-32),c];
    walk(inn[0],inn[1],upper);
    walk(out[0],out[1],upper);
    assert(!solid(alongX?[c,line,upper+48]:[line,c,upper+48]),'annex door blocked');
  }
  // A wall segment remains between the two doorways and at the ends.
  assert(solid(alongX?[baseU+256,line,upper+48]:[line,baseU+256,upper+48]),
    'missing annex boundary jamb');
  // The outer walls of the expanded plate enclose the annex.
  const obx = alongX ? baseU+256 : (side===6 ? X-8 : x+8);
  const oby = alongX ? (side===8 ? Y-8 : y+8) : cy1+256;
  assert(solid([obx,oby,upper+48]),'missing annex outer wall');
  // Interior route from the entry-side door to the wing-side door.
  const inside = (side===8||side===6) ? 48 : -48;
  const deep = (side===8||side===6) ? -32 : 32;
  if (alongX) {
    annexRoute = [
      [doorA,by+deep,upper],[doorA,by,upper],[doorA,by+inside,upper],
      [doorB,by+inside,upper],[doorB,by,upper],[doorB,by+deep,upper]];
  } else {
    annexRoute = [
      [bx+deep,doorA,upper],[bx,doorA,upper],[bx+inside,doorA,upper],
      [bx+inside,doorB,upper],[bx,doorB,upper],[bx+deep,doorB,upper]];
  }
  // For negative side the inside position points into the annex automatically.
  const nav = [...log.matchAll(new RegExp(`NAV: ${a.room} reachable (\\d+)/(\\d+) direct, (\\d+)/(\\d+) final`,'g'))].at(-1);
  assert(nav && Number(nav[4])>0 && nav[3]===nav[4], `unreachable annex ${a.room}`);
}
for (const name of [...path.split(' -> ').slice(1), ...(annex?[annex.room]:[])]) {
  if (annex && name===annex.room) continue;
  const nav = [...log.matchAll(new RegExp(`NAV: ${name} reachable (\\d+)/(\\d+) direct, (\\d+)/(\\d+) final`,'g'))].at(-1);
  assert(nav && Number(nav[4])>0 && nav[3]===nav[4], `unreachable ${name}`);
  console.log(nav[0]);
}
console.log(path);
return {point,center:centers[0],other:(horizontal?x+X:y+Y)-centers[0],upper,base,annexRoute,
  tower:plate.tower,level:plate.level,core:[cx1,cy1,cx2,cy2],
  bounds:[x,y,X,Y],annexRoom:annex&&annex.room,dir,horizontal};
}
const towerRoutes=[];
for (const {tower,stack,plates} of towerStacks) {
  const checks=plates.map((p,i)=>checkPlate(p,i));
  const route=[];
  for (const [i,{point,center,other,upper,base}] of checks.entries()) {
    if (!i) route.push([...point(center,384),base]);
    else {
      route.push([...point(other,240),base+96]);
      route.push([...point(center,240),base+96]);
    }
    route.push([...point(center,-128),upper]);
    if (stack[i][1].split(' -> ').length===3) route.push([...point(other,-128),upper]);
  }
  towerRoutes.push({tower,stack,plates:checks,route});
}
let lastCheckStart = plans.at(-1).index;
const lastLog=log.slice(lastCheckStart);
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
const bridges=[...log.matchAll(/4TAK bridge: bridge=(\d+) kind=tower-tower from=(\S+) to=(\S+) z=(-?\d+) width=(\d+) clear=(\d+) axis=(x|y) x1=(-?\d+) y1=(-?\d+) x2=(-?\d+) y2=(-?\d+)(?: z2=(-?\d+) stair=(\d+))?/g)];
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
  const [id,from,to,zs,ws,cs,axis,x1s,y1s,x2s,y2s,z2s,stairs]=bridge.slice(1);
  const z=Number(zs), z2=z2s===undefined?z:Number(z2s), stair=stairs==='1';
  const x1=Number(x1s), y1=Number(y1s), x2=Number(x2s), y2=Number(y2s);
  assert(/^STOREY_ROOM_/.test(from) && /^STOREY_ROOM_/.test(to),'bridge endpoints must be storey rooms');
  assert.equal(Number(ws),192,'bridge must be 192 wide');
  assert.equal(Number(cs),144,'bridge must have 144 clear');
  assert(new RegExp(`NAV: bridge bridge=${id} links=[1-9]\\d* valid=true`).test(lastLog),
    `bridge ${id} failed nav validation`);
  function landing(name,x,y,levelZ) {
    const group=towerRoutes.find(g=>g.plates.some(p=>{
      const path=g.stack[p.level-1][1];
      const roomOk=path.split(' -> ').slice(1).includes(name) || p.annexRoom===name;
      return roomOk && p.upper===levelZ &&
        p.bounds[0]<=x && x<=p.bounds[2] && p.bounds[1]<=y && y<=p.bounds[3];
    }));
    assert(group,`bridge ${id}: wrong landing for ${name}`);
    return group.tower;
  }
  assert.notEqual(landing(from,x1,y1,z),landing(to,x2,y2,z2),'bridge must connect distinct towers');
  assert.equal(axis==='x'?y1:x1,axis==='x'?y2:x2,'skewed bridge');
  const fullLength=axis==='x'?x2-x1:y2-y1;
  assert(fullLength>=384 && (fullLength%128)===0,'invalid bridge length');
  const worldPoint=(d,u)=>axis==='x'?[d,u]:[u,d];
  if (!stair) {
    for (const offset of [-80,0,80]) {
      for (let d=0;d<=fullLength;d+=16) {
        const x=x1+(axis==='x'?d:offset),y=y1+(axis==='y'?d:offset);
        walk(x,y,z);
        assert(!solid([x,y,z+143]),`bridge ${id}: low ceiling at ${x},${y}`);
      }
    }
    bridgeRoutes.push([[x1,y1,z],[Math.round((x1+x2)/2),Math.round((y1+y2)/2),z],[x2,y2,z]]);
  } else {
    assert.equal((z2-z)%16,0,'stair bridge rise must be a multiple of 16');
    const steps=Math.abs(z2-z)/16, run=steps*24;
    const d1=x1+64, d2=x2-64, gap=d2-d1, slack=gap-run;
    assert(slack>=96,`stair bridge ${id}: insufficient run`);
    const lA=Math.floor(slack/2), lB=slack-lA;
    const zLo=Math.min(z,z2), zHi=Math.max(z,z2);
    const up=z2>z?1:-1, dLow=up>0?d1:d2, D=t=>dLow+up*t;
    const u0=axis==='x'?y1:x1;
    for (const offset of [-80,0,80]) {
      // Low landing, both tower floors at the ends, then each tread.
      for (const [d,zz] of [[d1-48,z],[d1+8,zLo],[d1+lA-16,zLo],[d2-lB+16,zHi],[d2-8,zHi],[d2+48,z2]]) {
        const p=worldPoint(d,u0+offset); walk(p[0],p[1],zz);
        assert(!solid([p[0],p[1],zz+143]),`stair bridge ${id}: low ceiling`);
      }
      for (let i=1;i<=steps;i++) {
        for (const q of [0.15,0.5,0.85]) {
          const p=worldPoint(D(lA+(i-1+q)*24),u0+offset);
          walk(p[0],p[1],zLo+i*16);
          assert(!solid([p[0],p[1],zLo+i*16+143]),`stair bridge ${id}: low ceiling on step`);
        }
      }
      // Side walls and roof span the full stair.
      const mid=worldPoint(D(gap/2),u0+offset);
      assert(solid([...mid,zLo+16-1]),`stair bridge ${id}: missing under-stair mass`);
      if (Math.abs(offset)<=80) {
        const side=worldPoint(D(gap/2),u0+(offset<0?-112:112));
        assert(solid([...side,zLo+16]),`stair bridge ${id}: missing side wall`);
      }
    }
    const roof=worldPoint(D(gap/2),u0);
    assert(solid([roof[0],roof[1],zHi+150]),`stair bridge ${id}: missing roof`);
    // Route from tower A to tower B. The flight is a continuous climb;
    // waypointing every tread fights the player hull stepping onto the next.
    const asc=[];
    let p=worldPoint(D(24),u0); asc.push([p[0],p[1],zLo]);
    p=worldPoint(D(gap-24),u0); asc.push([p[0],p[1],zHi]);
    const route=[[x1,y1,z]];
    if (up>0) route.push(...asc); else route.push(...asc.reverse());
    route.push([x2,y2,z2]);
    bridgeRoutes.push(route);
  }
  console.log(bridge[0]);
}
const output=process.argv.find(v=>v.startsWith('--route='));
if (output) {
  const lines=[];
  const routes=[...towerRoutes.map(t=>t.route),crossingRoute,...bridgeRoutes];
  for (const t of towerRoutes) for (const p of t.plates) if (p.annexRoute) routes.push(p.annexRoute);
  for (const path of routes) {
    if (!path.length) continue;
    const points=path.concat(path.slice(0,-1).reverse());
    lines.push(...points.map((p,i)=>(i?'W ':'S ')+p.join(' ')));
  }
  fs.writeFileSync(output.slice(8),lines.join('\n')+'\n');
}
console.log(`${probes} floor and headroom probes passed`);
