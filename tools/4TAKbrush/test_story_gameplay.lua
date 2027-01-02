-- From the repository root: lua tools/4TAKbrush/test_story_gameplay.lua
-- Stage D1 story-room gameplay/quest graph foundation:
--   * unified base+story room iteration (no duplicates / no host double count)
--   * ordinary story room metadata, role flags, secret support and budgets
--   * normal link semantics (R1/R2, other_room, kinds, locked/unlocked)
--   * base room graph unchanged; pre-storey quest helpers stay base-only
--   * story rooms/links participate in quest reachability/layout/reports
do
  local saved_seeds = rawget(_G, "SEEDS")
  _G.SEEDS = nil

  dofile("scripts/seed.lua")
  dofile("scripts/vertical_4TAK.lua")

  if not math.clamp then
    function math.clamp(a, x, b) return math.max(a, math.min(x, b)) end
  end
  if not table.size then
    function table.size(t)
      local n = 0
      for _ in pairs(t or {}) do n = n + 1 end
      return n
    end
  end
  EXTREME_H = EXTREME_H or 32000
  PARAM = PARAM or {}
  OB_CONFIG = OB_CONFIG or {}
  MEZZANINE = MEZZANINE or { slab = 48 }
  local printed = {}
  gui = gui or {}
  gui.printf = function(fmt, ...)
    local line = string.format(fmt, ...)
    printed[#printed + 1] = line
  end
  gui.debugf = function() end
  gui.property = function(k, v) printed[#printed + 1] = k .. "=" .. tostring(v) end
  if not ob_param_or then
    function ob_param_or(_, default) return default end
  end
  if not table.set_class then
    table.set_class = function(child, parent)
      child.__parent = parent
      setmetatable(child, {
        __index = function(t, k)
          if t.__parent then return t.__parent[k] end
        end,
        __tostring = function(t) return t.name or tostring(t) end,
      })
    end
  end
  local alloc_counts = {}
  function alloc_id(LEVEL, kind)
    alloc_counts[kind] = (alloc_counts[kind] or 0) + 1
    return alloc_counts[kind]
  end

  dofile("scripts/room.lua")
  dofile("scripts/storeys_4TAK.lua")
  dofile("scripts/arc_4TAK.lua")
  dofile("scripts/quest.lua")
  dofile("scripts/level.lua")

  local function make_base(name, opts)
    opts = opts or {}
    local R = ROOM_CLASS.new_record()
    R.id = opts.id or 1
    R.name = name
    table.set_class(R, ROOM_CLASS)
    return R
  end

  local function add_cells(R, n, area)
    for i = 1, n do
      table.insert(R.cells, {
        room = R, area = area, sx = i, sy = 1,
        floor_h = R.floor_h, ceil_h = R.ceil_h,
      })
    end
    return R
  end

  -- ---------------------------------------------------------------------
  -- 1. Pre-storey iteration/links match the base-only views exactly.
  -- ---------------------------------------------------------------------
  do
    local b1 = make_base("ROOM_1", { id = 1 })
    local b2 = make_base("ROOM_2", { id = 2 })
    local base_only = { rooms = { b1, b2 }, areas = {}, conns = {} }
    TAK4_ROOMS.prepare_level(base_only)
    local p = TAK4_ROOMS.playable_rooms(base_only)
    assert(#p == 2 and p[1] == b1 and p[2] == b2,
      "pre-storey playable view is base-only")
    local kinds = {}
    TAK4_ROOMS.each_playable(base_only, function(R, kind)
      kinds[#kinds + 1] = kind .. ":" .. R.name
    end)
    assert(#kinds == 2 and kinds[1] == "base:ROOM_1"
      and kinds[2] == "base:ROOM_2")
    assert(#TAK4_ROOMS.story_links(base_only) == 0)
    assert(#TAK4_ROOMS.all_links(base_only) == 0)
    assert(#TAK4_ROOMS.room_links(base_only, b1) == 0)
    assert(#TAK4_ROOMS.upper_story_rooms(base_only) == 0)
  end

  -- ---------------------------------------------------------------------
  -- 2. Unified base+story iteration, metadata, roles and budgets.
  -- ---------------------------------------------------------------------
  local host, host2, host_area
  local level, graph, tower
  local entry, wing, gallery, remote
  local base_conn, stair, door_div, door_g1, door_g2, bridge, crossing
  do
    host = make_base("ROOM_1", { id = 1 })
    host2 = make_base("ROOM_2", { id = 2 })
    host_area = {
      mode = "floor", floor_h = 0, ceil_h = 800, room = host,
      is_closed_to_sky = function() return true end,
    }
    host.areas = { host_area }
    host.theme = { name = "theme_host" }
    host.zone = { id = 7, name = "ZONE_1" }
    host.quest = { id = 1, name = "QUEST_1", goals = {}, rooms = {} }
    host.main_tex = "hostwall"
    host.floor_mat = "hostfloor"
    host.ceil_mat = "hostceil"
    host.light_level = "dark"
    host.pressure = "medium"
    host.tak4_arc_role = "ambush"
    host.tak4_arc_phase = 0.5
    host.tak4_role = "storage"
    host.tak4_flow = { hub = 1, loop = 4, balcony = 3, bridge = 5, upper_room = 2, gallery = 3 }
    host.cleared = true

    host2.areas = { { mode = "floor", floor_h = 0, ceil_h = 800, room = host2,
      is_closed_to_sky = function() return true end } }
    host2.theme = { name = "theme_host2" }
    host2.zone = { id = 8, name = "ZONE_2" }
    host2.main_tex = "host2wall"
    host2.pressure = "low"
    host2.tak4_arc_role = "build"
    host2.tak4_role = "security"
    host2.tak4_flow = { hub = 0, loop = 2 }

    base_conn = {
      kind = "edge", R1 = host, R2 = host2,
      other_room = function(self, R)
        if R == self.R1 then return self.R2 end
        if R == self.R2 then return self.R1 end
        error("wrong room")
      end,
    }
    host.conns = { base_conn }
    host2.conns = { base_conn }

    level = {
      name = "D1_TEST", rooms = { host, host2 }, areas = { host_area },
      ids = {}, conns = { base_conn }, quests = {},
    }
    graph = { rooms = {}, links = {}, towers = {} }
    tower = { id = 1, base = 0, rooms = {}, links = {} }
    level.storeys = graph
    TAK4_ROOMS.sync_story_collection(level)

    local function story(role, opts)
      opts = opts or {}
      local R = TAK4_STOREYS.new_story_room(level, graph, tower, {
        level = 1, floor_h = 192, ceil_h = 384, ground_datum = 0,
        host = opts.host or host, role = role, annex = opts.annex,
      })
      add_cells(R, opts.cells or 4, (opts.host or host).areas[1])
      return R
    end
    entry = story("entry", { cells = 4 })
    wing = story("wing", { cells = 4 })
    gallery = story("gallery", { cells = 8, annex = true })
    remote = story("entry", { host = host2, cells = 4 })

    -- Preview/apply metadata before and after sync; must stay idempotent.
    TAK4_ROOMS.prepare_level(level)
    TAK4_ROOMS.prepare_level(level)

    local list = level.story_rooms
    assert(#list == 6, "canonical collection holds 2 base + 4 story rooms")
    local counts = {}
    for _,R in ipairs(list) do counts[R] = (counts[R] or 0) + 1 end
    for _,R in ipairs({ host, host2, entry, wing, gallery, remote }) do
      assert(counts[R] == 1, "story collection has no duplicates")
    end

    local playable = TAK4_ROOMS.playable_rooms(level)
    assert(#playable == 6, "playable iteration includes base + story once")
    local pcount = {}
    local pkind = {}
    TAK4_ROOMS.each_playable(level, function(R, kind)
      pcount[R] = (pcount[R] or 0) + 1
      pkind[R] = kind
    end)
    for _,R in ipairs({ host, host2, entry, wing, gallery, remote }) do
      assert(pcount[R] == 1, "host/story room visited exactly once")
    end
    assert(pkind[host] == "base" and pkind[host2] == "base"
      and pkind[entry] == "storey" and pkind[wing] == "storey"
      and pkind[gallery] == "storey" and pkind[remote] == "storey")
    assert(#TAK4_ROOMS.upper_story_rooms(level) == 4)
    local base_n = 0
    TAK4_ROOMS.each_base(level, function() base_n = base_n + 1 end)
    assert(base_n == 2, "explicit base-only view is preserved")
    local base1_story_count = 0
    for _,R in ipairs(TAK4_ROOMS.upper_story_rooms(level)) do
      if R.host == host then base1_story_count = base1_story_count + 1 end
    end
    assert(base1_story_count == 3, "three distinct upper rooms over host 1")

    -- Host base rooms are never rewritten or given story/budget fields.
    assert(host.conns[1] == base_conn and #host.conns == 1)
    assert(host2.conns[1] == base_conn and #host2.conns == 1)
    assert(host.areas[1] == host_area and #host.areas == 1)
    assert(host.story_role == nil and host.tak4_budget == nil
      and host.cells == nil and host.cell_count == nil
      and host.is_story_room == nil)
    assert(host.tak4_flow.loop == 4, "host flow table untouched")

    -- Role flags and inherited metadata.
    assert(entry.is_entry and not entry.is_wing and not entry.is_annex
      and not entry.is_gallery and entry.story_role == "entry")
    assert(wing.is_wing and not wing.is_entry and not wing.is_annex
      and wing.story_role == "wing")
    assert(gallery.is_annex and gallery.is_gallery and gallery.annex
      and gallery.story_role == "gallery")
    assert(remote.is_entry and remote.host == host2)

    assert(entry.cell_count == 4 and entry.svolume == 4)
    assert(gallery.cell_count == 8 and gallery.svolume == 8)
    assert(entry.theme == host.theme and entry.zone == host.zone
      and entry.quest == host.quest)
    assert(entry.main_tex == "hostwall" and entry.floor_mat == "hostfloor"
      and entry.ceil_mat == "hostceil" and entry.light_level == "dark")
    assert(remote.theme == host2.theme and remote.main_tex == "host2wall")
    assert(entry.pressure == "high",
      "story room inherits host arc role pressure")
    assert(entry.tak4_arc_role == "ambush" and entry.tak4_arc_on_path == false)
    assert(entry.tak4_role == "storage")
    assert(type(entry.tak4_flow) == "table"
      and entry.tak4_flow ~= host.tak4_flow
      and entry.tak4_flow.loop == host.tak4_flow.loop,
      "flow metadata copied, not shared with host")

    -- Normal budgets derived from own extent/role (not host budget/pickup).
    local eb, wb, gb = entry.tak4_budget, wing.tak4_budget, gallery.tak4_budget
    assert(eb and wb and gb and eb.eligible and wb.eligible and gb.eligible)
    assert(eb.role == "entry" and eb.cells == 4 and eb.units == 1
      and eb.items == 1 and eb.monsters == 1 and eb.secrets == 0
      and eb.dressing == 2)
    assert(wb.role == "wing" and wb.cells == 4 and wb.units == 1
      and wb.items == 1 and wb.monsters == 1 and wb.secrets == 0)
    assert(gb.role == "gallery" and gb.cells == 8 and gb.units == 3
      and gb.items == 2 and gb.monsters == 3 and gb.secrets == 2
      and gb.dressing == 6,
      "gallery budget scales from its larger own extent and role")
    assert(eb.arc_role == "ambush" and eb.pressure == "high")

    -- Secret room support on story rooms (host untouched).
    assert(entry.is_secret == false and entry.secret == false)
    TAK4_ROOMS.set_secret(gallery, true)
    assert(gallery.is_secret == true and gallery.secret == true
      and gallery.tak4_budget.secret_room == true)
    assert(host.is_secret == nil)
    TAK4_ROOMS.prepare_story_room(level, gallery)
    assert(gallery.is_secret == true
      and gallery.tak4_budget.secret_room == true,
      "secret flag survives metadata refresh")
  end

  -- ---------------------------------------------------------------------
  -- 3. Normal story links, unified link view and locked/unlocked reach.
  -- ---------------------------------------------------------------------
  do
    stair = TAK4_ROOMS.register_link(level, {
      kind = "stair", from = host, to = entry,
    })
    table.insert(level.storeys.links, stair)
    -- Register the remaining links directly (builders normally do this).
    door_div = TAK4_ROOMS.register_link(level, {
      kind = "door", from = entry, to = wing,
    })
    table.insert(level.storeys.links, door_div)
    door_g1 = TAK4_ROOMS.register_link(level, {
      kind = "door", from = entry, to = gallery,
    })
    table.insert(level.storeys.links, door_g1)
    door_g2 = TAK4_ROOMS.register_link(level, {
      kind = "door", from = wing, to = gallery,
    })
    table.insert(level.storeys.links, door_g2)
    bridge = TAK4_ROOMS.register_link(level, {
      kind = "bridge", from = wing, to = remote,
      locked = true, is_locked = true, lock = { goals = {} },
    })
    table.insert(level.storeys.links, bridge)
    crossing = TAK4_ROOMS.register_link(level, {
      kind = "crossing", from = host, to = host2,
    })
    level.tak4_crossings = { crossing }

    -- Normal connection record semantics and kind preservation.
    assert(stair.R1 == host and stair.R2 == entry
      and stair.from == host and stair.to == entry)
    assert(stair:other_room(entry) == host
      and stair:other_room(host) == entry
      and TAK4_ROOMS.other_room(stair, host) == entry)
    assert(door_div:other_room(entry) == wing
      and door_g1:other_room(gallery) == entry
      and door_g2:other_room(gallery) == wing
      and bridge:other_room(remote) == wing
      and crossing:other_room(host2) == host)
    assert(stair.kind == "stair" and door_div.kind == "door"
      and door_g1.kind == "door" and door_g2.kind == "door"
      and bridge.kind == "bridge" and crossing.kind == "crossing")

    -- Story room conns populated; base host conns/arrays stay untouched.
    local function has_link(R, L)
      for _,C in ipairs(R.conns or {}) do if C == L then return true end end
      return false
    end
    assert(has_link(entry, stair) and has_link(entry, door_div)
      and has_link(entry, door_g1))
    assert(has_link(wing, door_div) and has_link(wing, door_g2)
      and has_link(wing, bridge))
    assert(has_link(gallery, door_g1) and has_link(gallery, door_g2))
    assert(has_link(remote, bridge))
    assert(not has_link(host, stair) and #host.conns == 1
      and host.conns[1] == base_conn,
      "base host conns are not rewritten by story links")
    assert(not has_link(host2, crossing) and #host2.conns == 1
      and host2.conns[1] == base_conn)
    assert(#level.conns == 1 and level.conns[1] == base_conn,
      "base LEVEL.conns graph unchanged")

    -- Idempotent registration never duplicates conns entries.
    TAK4_ROOMS.register_link(level, stair)
    TAK4_ROOMS.prepare_level(level)
    local stair_entries = 0
    for _,C in ipairs(entry.conns) do if C == stair then stair_entries = stair_entries + 1 end end
    assert(stair_entries == 1, "register_link is idempotent")

    -- Unified room-link view includes base conns, stairs, doors, bridges,
    -- crossings without mutating base arrays.
    local all = TAK4_ROOMS.all_links(level)
    assert(#all == 7, "1 base conn + 6 story links")
    local link_sources = {}
    TAK4_ROOMS.each_link(level, function(L, src)
      link_sources[#link_sources + 1] = src .. ":" .. (L.kind or "?")
    end)
    assert(link_sources[1] == "base:edge")
    local story_kinds = {}
    for i = 2, #link_sources do
      local k = link_sources[i]:match("storey:(.*)$")
      story_kinds[k] = (story_kinds[k] or 0) + 1
    end
    assert(story_kinds.stair == 1 and story_kinds.door == 3
      and story_kinds.bridge == 1 and story_kinds.crossing == 1)
    assert(#TAK4_ROOMS.story_links(level) == 6)
    assert(TAK4_ROOMS.links(level) == level.storeys.links)

    local host_links = TAK4_ROOMS.room_links(level, host)
    local host_has = {}
    for _,L in ipairs(host_links) do
      local a, b = L.R1 or L.from, L.R2 or L.to
      host_has[L.kind .. ":" .. tostring(a and a.name) .. "->" ..
        tostring(b and b.name)] = true
    end
    assert(#host_links == 3, "host sees base conn + stair + crossing")
    assert(host_has["edge:ROOM_1->ROOM_2"]
      and host_has["stair:ROOM_1->" .. entry.name]
      and host_has["crossing:ROOM_1->ROOM_2"])
    assert(#host.conns == 1, "room_links is a non-destructive view")
    assert(#TAK4_ROOMS.room_links(level, entry) == 3,
      "entry sees stair + divider + annex door")

    -- Locked vs unlocked fixed-point reachability.
    assert(TAK4_ROOMS.link_locked(bridge) == true)
    assert(TAK4_ROOMS.link_locked(door_div) == false)
    assert(TAK4_ROOMS.link_open(stair) == true)
    assert(TAK4_ROOMS.link_open(bridge) == false)
    assert(TAK4_ROOMS.link_open(bridge, { allow_locked = true }) == true)

    local reach = { [host] = true }
    local changed = {}
    TAK4_ROOMS.queue_links(level, reach, changed)
    assert(changed.changed == true)
    assert(reach[entry] and reach[wing] and reach[gallery] and reach[host2],
      "unlocked links connect stair/doors/crossing")
    assert(not reach[remote], "locked bridge is excluded from unlocked reach")

    local reach2 = { [host] = true }
    TAK4_ROOMS.queue_links(level, reach2, nil,
      { allow_locked = true })
    assert(reach2[remote], "allow_locked includes locked bridge")

    local reach3 = { [host] = true }
    local allow = false
    TAK4_ROOMS.queue_links(level, reach3, nil, {
      lock_ok = function(L) return L == bridge and allow end,
    })
    assert(not reach3[remote], "lock_ok false blocks locked link")
    local reach4 = { [host] = true }
    TAK4_ROOMS.queue_links(level, reach4, nil, {
      lock_ok = function(L) return L == bridge end,
    })
    assert(reach4[remote], "lock_ok true opens locked link")

    -- A link marked disabled is never traversed.
    stair.enabled = false
    local reach5 = { [host] = true }
    TAK4_ROOMS.queue_links(level, reach5, nil, { allow_locked = true })
    assert(reach5[host2] and not reach5[entry] and not reach5[wing]
      and not reach5[gallery] and not reach5[remote],
      "disabled stair link is excluded")
    stair.enabled = true
  end

  -- ---------------------------------------------------------------------
  -- 4. Pre-storey quest helpers stay base-only; story rooms/links join
  --    post-build validation and layout metrics.
  -- ---------------------------------------------------------------------
  do
    local start_room = make_base("QUEST_START", { id = 11 })
    local exit_room = make_base("QUEST_EXIT", { id = 12 })
    local qlevel = {
      name = "QUEST_D1", rooms = { start_room, exit_room }, areas = {},
      conns = {}, quests = { { goals = {} } }, ids = {},
      start_room = start_room, exit_room = exit_room,
      storeys = { rooms = {}, links = {}, towers = {} },
    }
    TAK4_ROOMS.prepare_level(qlevel)
    assert(Quest_validate_reachability(qlevel) == false,
      "pre-storey reachability uses base graph only")
    local pre = Quest_layout_metrics(qlevel)
    assert(pre.reachable == false and pre.ok == false,
      "pre-storey layout metrics use base graph only")

    local qgraph = qlevel.storeys
    local qstory = TAK4_STOREYS.new_story_room(qlevel, qgraph, {
      id = 2, base = 0, rooms = {}, links = {},
    }, {
      level = 1, floor_h = 192, ceil_h = 384, ground_datum = 0,
      host = start_room, role = "entry",
    })
    add_cells(qstory, 4, {})
    local qstair = TAK4_ROOMS.register_link(qlevel, {
      kind = "stair", from = start_room, to = qstory,
    })
    table.insert(qgraph.links, qstair)
    local qdoor = TAK4_ROOMS.register_link(qlevel, {
      kind = "bridge", from = qstory, to = exit_room,
    })
    table.insert(qgraph.links, qdoor)
    TAK4_ROOMS.prepare_level(qlevel)

    assert(#qlevel.conns == 0 and #start_room.conns == 0
      and #exit_room.conns == 0,
      "base quest conns/rooms remain unchanged for story links")
    assert(Quest_validate_reachability(qlevel) == true,
      "post-build reachability traverses story room links")
    local post = Quest_layout_metrics(qlevel)
    assert(post.reachable == true and post.ok == true
      and post.bypass == 0, "post-build layout metrics include story links")
    assert(post.pathlen == 3, "start -> story -> exit path length")

    qstair.locked = true
    qstair.is_locked = true
    qstair.enabled = true
    local locked = Quest_layout_metrics(qlevel)
    assert(locked.reachable == false,
      "locked story link blocks layered reachability")
    assert(Quest_validate_reachability(qlevel) == false)
    qstair.locked = false
    qstair.is_locked = false
    assert(Quest_validate_reachability(qlevel) == true)
  end

  -- ---------------------------------------------------------------------
  -- 5. Arc/report integration counts story rooms distinctly and without
  --    double-counting the host base room.
  -- ---------------------------------------------------------------------
  do
    GAME = { format = "4TAK" }
    ArcTAK4_sync_story_rooms(level)
    assert(entry.tak4_arc_role == "ambush" and entry.tak4_arc_on_path == false)
    assert(remote.tak4_arc_role == "build")
    assert(entry.tak4_budget.arc_role == "ambush"
      and entry.tak4_budget.pressure == entry.pressure)

    Level_interest_report(level)
    local I = assert(level.interest)
    assert(I.story_rooms == 4, "interest report counts 4 distinct story rooms")
    assert(I.story_links == 6, "interest report counts 6 story links")
    assert(I.story_secrets == 1, "secret story room counted once")
    assert(I.story_link_kinds.stair == 1 and I.story_link_kinds.door == 3
      and I.story_link_kinds.bridge == 1 and I.story_link_kinds.crossing == 1)
    assert(#TAK4_ROOMS.playable_rooms(level) == 6,
      "2 base hosts + 4 story rooms, host not double-counted")
    local found_story_line = false
    for _,line in ipairs(printed) do
      if line:find("story rooms    4 distinct", 1, true) then
        found_story_line = true
      end
    end
    assert(found_story_line, "interest report prints distinct story summary")

    -- Quality weighting runs on the unified playable view without error.
    level.tak4_supply = { hp = 100, ammo = 100, health = 20, weapons = 2,
      story_rooms = I.story_rooms }
    local quality_ok, err = pcall(ArcTAK4_quality, level, {
      rooms = 0.8, nodes = 0.8, goals = 0.5,
      repairs = 0, issues = 0, complete = true,
    })
    assert(quality_ok, "quality report failed: " .. tostring(err))

    -- Balance report adds distinct story budget/supply fields.
    Level_balance_report(level)
    assert(level.tak4_supply.story_rooms == 4)
    assert(level.tak4_supply.story_budget_items == 5,
      "entry1 + wing1 + gallery2 + remote1 item budget")
    assert(level.tak4_supply.story_budget_monsters == 6)
    assert(level.tak4_supply.story_budget_dressing == 12)
    assert(level.tak4_supply.story_budget_secrets == 2)

    -- Report with no storeys keeps base-only counts and unchanged fields.
    local b1 = make_base("ROOM_1", { id = 21 })
    local plain = {
      name = "PLAIN", rooms = { b1 }, areas = {}, conns = {}, quests = {},
      ids = {},
    }
    TAK4_ROOMS.prepare_level(plain)
    Level_interest_report(plain)
    assert(plain.interest.story_rooms == 0 and plain.interest.story_links == 0
      and plain.interest.story_secrets == 0)
    Level_balance_report(plain)
    assert(plain.tak4_supply.story_rooms == 0)
  end

  _G.SEEDS = saved_seeds
end

print("Story gameplay graph/budget foundation passed")
