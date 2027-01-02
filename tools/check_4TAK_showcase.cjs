#!/usr/bin/env node
// Structural checks for games/4TAK/showcase generated from the current map,
// catalog.csv and checks.json. Run after gen_4TAK_showcase.cjs.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..");
const showcase = path.join(root, "games", "4TAK", "showcase");
const mapText = fs.readFileSync(path.join(showcase, "4TAK_prefab_gallery.map"), "utf8");
const checks = JSON.parse(fs.readFileSync(path.join(showcase, "checks.json"), "utf8"));

function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = "";
  let quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted) {
      if (c === '"' && text[i + 1] === '"') { field += '"'; i++; }
      else if (c === '"') quoted = false;
      else field += c;
    } else if (c === '"') quoted = true;
    else if (c === ",") { row.push(field); field = ""; }
    else if (c === "\n") { row.push(field); rows.push(row); row = []; field = ""; }
    else if (c !== "\r") field += c;
  }
  if (field.length || row.length) { row.push(field); rows.push(row); }
  return rows.filter((r) => r.length > 1 || r[0] !== "");
}

function parseEntities(text) {
  const entities = [];
  let pos = 0;
  while (true) {
    const start = text.indexOf("{", pos);
    if (start < 0) break;
    let depth = 0;
    let end = start;
    for (; end < text.length; end++) {
      if (text[end] === "{") depth++;
      else if (text[end] === "}" && --depth === 0) break;
    }
    if (depth !== 0) throw new Error("unclosed entity block");
    const body = text.slice(start + 1, end);
    const keys = {};
    let brushes = 0;
    let nested = 0;
    for (const line of body.split(/\r?\n/)) {
      if (line.startsWith("{")) { nested++; if (nested === 1) brushes++; continue; }
      if (line.startsWith("}")) { nested--; continue; }
      if (nested !== 0) continue;
      const match = /^"([^"]+)" "(.*)"$/.exec(line);
      if (match) keys[match[1]] = match[2];
    }
    entities.push({ keys, brushes });
    pos = end + 1;
  }
  return entities;
}

const csv = parseCsv(fs.readFileSync(path.join(showcase, "catalog.csv"), "utf8"));
const header = csv[0];
const rows = csv.slice(1).map((values) => Object.fromEntries(header.map((key, i) => [key, values[i] ?? ""])));
const entities = parseEntities(mapText);
const byClass = (cls) => entities.filter((entity) => entity.keys.classname === cls);
const hasKeys = (entity, expected) => Object.entries(expected).every(([key, value]) => entity.keys[key] === value);
const origin = (entity) => (entity.keys.origin || "").split(/\s+/).map(Number);
const samePoint = (a, b) => a.length === 3 && b.length === 3 && a.every((v, i) => Math.abs(v - b[i]) < 0.01);

function count(entitiesList, cls, expected) {
  return entitiesList.filter((entity) => entity.keys.classname === cls && hasKeys(entity, expected || {})).length;
}

assert.equal(rows.length, checks.summary.catalogRows, "catalog row count mismatch");
assert.equal(rows.filter((row) => /^\d{3}$/.test(row.id)).length, checks.summary.numberedBays, "numbered bay count mismatch");
assert.equal(rows[rows.length - 1].id, "TELE", "last catalog row should be TELE");
assert.equal(rows[rows.length - 2].id, "CELL", "test cell catalog row should precede TELE");
for (let i = 0; i < checks.summary.numberedBays; i++) {
  assert.equal(rows[i].id, String(i + 1).padStart(3, "0"), `catalog id gap at row ${i + 1}`);
}
console.log(`PASS catalog rows: ${rows.length} (${checks.summary.numberedBays} numbered + CELL + TELE)`);

const messages = new Set(entities.map((entity) => entity.keys.message).filter(Boolean));
for (const row of rows.slice(0, checks.summary.numberedBays)) {
  if (row.category === "keyed-door") {
    assert([...messages].some((message) => message.startsWith(`Keyed door: ${row.prefab}`)),
      `missing keyed-door label for ${row.prefab}`);
  } else if (row.category === "pickup") {
    assert(messages.has(row.prefab), `missing pickup-group label for ${row.prefab}`);
  } else {
    assert(messages.has(`${row.id}  ${row.prefab}`), `missing prefab label for ${row.id} ${row.prefab}`);
  }
}
console.log(`PASS on-screen labels: ${checks.summary.numberedBays} numbered bays`);

for (const door of checks.keyedDoors) {
  const gateDoor = entities.filter((entity) => entity.keys.classname === "func_door" && hasKeys(entity, {
    targetname: door.gate,
    wait: "-1",
  }));
  assert.equal(gateDoor.length, 1, `${door.color}: expected one gated func_door`);
  assert.equal(count(entities, "trigger_multiple", { target: door.check }), 1, `${door.color}: missing touch trigger`);
  assert.equal(count(entities, "trigger_key", { target: door.gate, targetname: door.check, item: door.keyClass }), 1,
    `${door.color}: incomplete trigger_key chain`);
  assert.equal(count(entities, door.keyClass), 1, `${door.color}: expected exactly one ${door.keyClass} pickup`);
}
for (const key of checks.keyedDoors.map((door) => door.keyClass)) assert.equal(count(entities, key), 1, `${key} pickup count`);
console.log(`PASS keyed doors: ${checks.keyedDoors.map((door) => door.color).join(", ")}`);

for (const [cls, expected] of Object.entries(checks.pickups)) {
  assert.equal(count(entities, cls), expected, `${cls}: expected ${expected} pickup(s), found ${count(entities, cls)}`);
}
console.log(`PASS pickup classes: ${Object.keys(checks.pickups).length}`);

const elevator = checks.tower.elevator;
assert.equal(count(entities, "trigger_elevator", { targetname: elevator.control, target: elevator.targetname }), 1,
  "missing tower elevator controller");
assert.equal(count(entities, "func_train", { targetname: elevator.targetname, target: elevator.stops[0] }), 1,
  "missing tower elevator car");
for (const stop of elevator.stops) {
  assert.equal(count(entities, "path_corner", { targetname: stop }), 1, `missing elevator stop ${stop}`);
  assert.equal(count(entities, "func_button", { target: elevator.control, pathtarget: stop }), 1,
    `missing fixed call for ${stop}`);
  assert.equal(count(entities, "func_trainbutton", { target: elevator.control, pathtarget: stop, movewith: elevator.targetname }), 1,
    `missing riding selector for ${stop}`);
}
console.log(`PASS tower elevator: ${elevator.stops.length} stops, calls and riding selectors`);

const trains = new Set(byClass("func_train").map((entity) => entity.keys.targetname));
const movingButtons = entities.filter((entity) =>
  (entity.keys.classname === "func_button" || entity.keys.classname === "func_trainbutton") &&
  entity.keys.movewith);
assert(movingButtons.length >= elevator.stops.length + 3,
  `expected tower selectors plus freight cab selectors, found ${movingButtons.length} movewith buttons`);
for (const button of movingButtons) {
  assert.equal(button.keys.classname, "func_trainbutton",
    `movewith button for ${button.keys.pathtarget} must use func_trainbutton, not ${button.keys.classname}`);
  assert(trains.has(button.keys.movewith), `movewith button refers to missing train ${button.keys.movewith}`);
}
console.log(`PASS moving cab buttons: ${movingButtons.length} func_trainbutton entities locked to trains`);

const platformHeight = String(checks.tower.platform.height);
const platforms = byClass("func_plat").filter((entity) => entity.keys.height === platformHeight &&
  entity.keys.speed === "200" && entity.keys.wait === "3" && entity.keys.lip === "0" && entity.brushes > 0);
assert.equal(platforms.length, 1, "expected one two-floor test platform");
console.log(`PASS tower platform: height ${platformHeight}`);

for (const station of ["a", "b"]) {
  const data = checks.teleporter[station];
  const pad = entities.filter((entity) => entity.keys.classname === "misc_teleporter" &&
    hasKeys(entity, { target: data.target }) && samePoint(origin(entity), data.pad));
  const dest = entities.filter((entity) => entity.keys.classname === "misc_teleporter_dest" &&
    hasKeys(entity, { targetname: data.arrivalTarget }) && samePoint(origin(entity), data.arrival));
  assert.equal(pad.length, 1, `teleporter ${station}: missing pad`);
  assert.equal(dest.length, 1, `teleporter ${station}: missing arrival destination`);
  assert(Math.hypot(data.pad[0] - data.arrival[0], data.pad[1] - data.arrival[1]) >= 64,
    `teleporter ${station}: arrival too close to its own pad`);
  for (const other of ["a", "b"]) {
    const otherPad = checks.teleporter[other].pad;
    const distance = Math.hypot(data.arrival[0] - otherPad[0], data.arrival[1] - otherPad[1]);
    assert(distance >= 64, `teleporter ${station}: arrival overlaps pad ${other}`);
  }
}
console.log("PASS paired teleporters: 2 pads, 2 arrivals, separated targets");

const portals = byClass("func_areaportal");
assert.equal(portals.length, 1, "expected one func_areaportal in the test cell");
assert(portals[0].brushes > 0, "areaportal has no brush");
assert.equal(count(entities, "func_door", { target: portals[0].keys.targetname }), 1,
  "areaportal door target is missing");
console.log(`PASS areaportal cell: ${portals[0].keys.targetname}`);

assert.equal(checks.tower.stairRoutes.length, 5, "expected five stair routes");
for (const route of checks.tower.stairRoutes) {
  assert(route.waypoints.length >= 3, `${route.name}: too few route waypoints`);
  assert(checks.tower.floors.includes(route.waypoints[0][2]), `${route.name}: start is not on a tower floor`);
  assert(checks.tower.floors.includes(route.waypoints.at(-1)[2]), `${route.name}: end is not on a tower floor`);
  assert.notEqual(route.waypoints[0][2], route.waypoints.at(-1)[2], `${route.name}: does not change floor`);
}
console.log(`PASS stair routes metadata: ${checks.tower.stairRoutes.map((route) => route.name).join(", ")}`);
console.log(`PASS showcase structural checks (${entities.length} entities)`);
