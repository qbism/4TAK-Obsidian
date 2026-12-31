// Compare candidate horizontal WFC cell widths against 4TAK's existing
// planner grid, level sizes, floor pitch and shared-route clearance.
// This is an alignment/cell-count study, not a WFC solver benchmark.
const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..");
const params = fs.readFileSync(path.join(root, "games/4TAK/params.lua"), "utf8");
const defs = fs.readFileSync(path.join(root, "scripts/defs.lua"), "utf8");

const levelBlock = params.match(/TAK4\.LEVEL_SIZES\s*=\s*\{([\s\S]*?)\n\}/);
if (!levelBlock) throw new Error("could not read TAK4.LEVEL_SIZES");

const levelSizes = Object.fromEntries(
  [...levelBlock[1].matchAll(/^\s*(\w+)\s*=\s*(\d+)\s*,?/gm)]
    .map(([, name, value]) => [name, Number(value)])
);
const readNumber = (source, key) => {
  const match = source.match(new RegExp(`\\b${key}\\s*=\\s*(\\d+)`));
  if (!match) throw new Error(`could not read ${key}`);
  return Number(match[1]);
};

const legacySeed = readNumber(defs, "SEED_SIZE");
const floorPitch = readNumber(params, "floor_pitch");
const routeWidth = readNumber(params, "min_passage_width");
const quantum = 64;
const candidates = [64, 128, 192, 256, 384];
const gcd = (a, b) => b ? gcd(b, a % b) : a;
const lcm = (a, b) => a / gcd(a, b) * b;
const ceilDiv = (a, b) => Math.ceil(a / b);

console.log(`4TAK WFC grid study (alignment only)`);
console.log(`legacy seed=${legacySeed}, floor pitch=${floorPitch}, shared route=${routeWidth}, proposed quantum=${quantum}`);
console.log("");
console.log("cell  q64  legacy-boundary  shared-period  route/cell  standard-grid  pad");

for (const cell of candidates) {
  const aligned = cell % quantum === 0;
  const sharedPeriod = lcm(legacySeed, cell);
  const standard = levelSizes.standard;
  const side = ceilDiv(standard, cell);
  const padded = side * cell - standard;
  console.log([
    String(cell).padStart(4),
    aligned ? "yes" : " no",
    (cell % legacySeed === 0 || legacySeed % cell === 0) ? "exact" : "mixed",
    String(sharedPeriod).padStart(13),
    (routeWidth / cell).toFixed(2).padStart(10),
    `${side}x${side}`.padStart(14),
    String(padded).padStart(4),
  ].join("  "));
}

console.log("");
console.log("target-size tiling: cell count per side, then symmetric padding width per edge");
for (const [name, size] of Object.entries(levelSizes)) {
  const row = candidates.map(cell => {
    const side = ceilDiv(size, cell);
    return `${cell}:${side}/${(side * cell - size) / 2}`;
  }).join("  ");
  console.log(`${name.padEnd(8)} ${size.toString().padStart(5)}  ${row}`);
}

if (Object.values(levelSizes).some(size => size % quantum !== 0)) {
  throw new Error("a target level size is not a multiple of the proposed 64-unit quantum");
}
if (floorPitch % quantum !== 0 || legacySeed % quantum !== 0 ||
    routeWidth % quantum !== 0) {
  throw new Error("floor pitch, legacy seed, or route width is not 64-unit aligned");
}
