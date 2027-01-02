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
  dofile("scripts/story_context_4TAK.lua")
  dofile("scripts/story_gameplay_4TAK.lua")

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

  -- ---------------------------------------------------------------------
  -- 6. Stage D2: story-local spots, prefab dressing, placement bookkeeping,
  --    secret slots, normal encounter wiring and legacy shortcut removal.
  -- ---------------------------------------------------------------------
  do
    local G = assert(TAK4_STORY_GAMEPLAY, "story gameplay module missing")
    local gui_names = { "spots_begin", "spots_fill_poly", "spots_fill_box",
      "spots_apply_brushes", "spots_get_items", "spots_get_mons",
      "spots_end", "trace_ray", "ticker", "random" }
    local saved_gui_spots = {}
    for _, name in ipairs(gui_names) do
      saved_gui_spots[name] = { v = gui[name] }
      gui[name] = nil
    end
    local saved_fab_pick, saved_fabricate = Fab_pick, Fabricate
    local saved_prefabs, saved_trans = PREFABS, Trans
    local saved_rand = rawget(_G, "rand")
    local saved_mon = {}
    for _, name in ipairs({ "Player_give_room_stuff", "Monster_collect_big_spots",
      "Monster_visibility", "Monster_fill_room", "Item_simulate_battle" }) do
      saved_mon[name] = { v = rawget(_G, name) }
    end
    local saved_empty = table.empty
    if not saved_empty then
      table.empty = function(t) return t == nil or next(t) == nil end
    end
    if not math.clamp then
      function math.clamp(a, x, b) return math.max(a, math.min(x, b)) end
    end
    SEED_SIZE, BASE_X, BASE_Y = 128, 0, 0
    GAME = { format = "4TAK", PICKUPS = {}, MONSTERS = {}, WEAPONS = {},
      PLAYER_MODEL = {} }

    local function make_seed(sx, sy)
      local S = setmetatable({
        sx = sx, sy = sy,
        x1 = (sx - 1) * 128, y1 = (sy - 1) * 128,
        x2 = sx * 128, y2 = sy * 128,
        mid_x = (sx - 1) * 128 + 64, mid_y = (sy - 1) * 128 + 64,
        edge = {}, z_spans = {},
      }, { __index = SEED_CLASS })
      S:set_base_area(nil)
      return S
    end
    local grid = {}
    SEED_W, SEED_H = 5, 5
    for sx = 1, 5 do
      grid[sx] = {}
      for sy = 1, 5 do grid[sx][sy] = make_seed(sx, sy) end
    end

    local host = make_base("ROOM_40", { id = 40 })
    local host_area = {
      mode = "floor", floor_h = 0, ceil_h = 800, room = host,
      is_closed_to_sky = function() return true end,
    }
    host.areas = { host_area }
    host.theme = { name = "theme_d2", walls = { "wallx" } }
    host.zone = { id = 9, name = "ZONE_D2" }
    host.main_tex = "wallx"
    host.floor_mat = "floorx"
    host.ceil_mat = "ceilx"
    host.light_level = "dark"
    local lvl = {
      name = "D2_TEST", rooms = { host }, areas = { host_area },
      conns = {}, quests = {}, ids = {},
      tak4_seeds = grid, tak4_seed_w = 5, tak4_seed_h = 5,
    }
    TAK4_ROOMS.sync_story_collection(lvl)

    local function make_story(name, id, role)
      local R = ROOM_CLASS.new_story_record(lvl, { id = id, name = name })
      R.is_story_room = true
      R.cells = {}
      R.host = host
      R.story_materials = { wall = "wallx", floor = "floorx", ceil = "ceilx" }
      TAK4_ROOMS.set_story_fields(R, {
        story_index = 1, floor_h = 192, ceil_h = 336, ground_datum = 0,
        slab_owner = false, roof_owner = host,
      })
      R.slab_owner = R
      table.insert(lvl.story_rooms, R)
      TAK4_ROOMS.prepare_story_room(lvl, R, { role = role or "entry" })
      return R
    end
    local function add_cell(R, S)
      local cell = {
        sx = S.sx, sy = S.sy, sz = 1, room = R, seed = S,
        area = host_area, floor_h = R.floor_h, ceil_h = R.ceil_h,
        slab_owner = R, roof_owner = host,
      }
      table.insert(R.cells, cell)
      return cell
    end

    local R = make_story("STOREY_ROOM_50", 50, "entry")
    local cells = {}
    for _, sx in ipairs({ 2, 3 }) do
      for _, sy in ipairs({ 2, 3 }) do
        cells[#cells + 1] = add_cell(R, grid[sx][sy])
      end
    end
    -- Shell mouths: stair on the north wall, a door on the east wall.
    R.story_shell = {
      stair_cuts = { { dir = 2, line = 136, u1 = 160, u2 = 352 } },
      doors = { { kind = "door", dir = 6, line = 376, center = 256,
        width = 192, from = R, to = host, floor_h = 192 } },
    }
    R.tak4_budget_used = nil
    TAK4_ROOMS.prepare_story_room(lvl, R, { role = "entry" })

    -- Mouth reservations must be respected by story-local spots.
    local guards = G.guard_rects(lvl, R)
    local saw_stair, saw_door = false, false
    for _, g in ipairs(guards) do
      if g.kind == "stair" then saw_stair = true end
      if g.kind == "door" then saw_door = true end
    end
    assert(saw_stair and saw_door,
      "guard rects missing stair/door reservations")

    -- Prefab dressing through the shared selection/fabrication pipeline.
    local dress_calls = {}
    PREFABS = { Test_Decor = {
      name = "Test_Decor", kind = "decor", where = "point", size = 32,
    } }
    Fab_pick = function(L, reqs, allow_none)
      if reqs.kind == "decor" then return PREFABS.Test_Decor end
      return nil
    end
    Fabricate = function(L, room, def, T, skins)
      assert(room == R, "dressing must be fabricated on the story room")
      assert(T and T.add_z == 192, "dressing must sit at story floor_h")
      assert(skins and skins[1] and skins[1].floor == "floorx"
        and skins[1].ceil == "ceilx" and skins[1].trim == "tak4_base_trim",
        "story prefab skin must carry story materials")
      table.insert(dress_calls, { def = def, T = T })
    end
    Trans = {
      spot_transform = function(x, y, z, dir)
        return { add_x = x, add_y = y, add_z = z, rotate = dir, dir = dir }
      end,
    }
    local story_key_seen
    rand = {
      with_stream = function(key, fn)
        story_key_seen = key
        return fn()
      end,
    }

    local target_dress = R.tak4_budget.dressing
    assert(target_dress == 2, "expected 2-cell unit budget dressing")
    G.determine_spots(lvl, grid)
    assert(story_key_seen and story_key_seen:find("^tak4%-story%-spots:"),
      "story spot/dressing pass must use an isolated deterministic stream")
    assert(#dress_calls == target_dress, "dressing budget not fully executed")
    assert(R.tak4_budget_used.dressing == target_dress)
    assert(R.entities == target_dress)
    assert(#R._tak4_dress_rects == target_dress)
    assert(#R.item_spots >= 1 and #R.mon_spots >= 1,
      "story room must receive story-local item/monster spots")
    assert(#R.entry_spots >= 1 and R.entry_coord,
      "story room must receive story-local entry spots")
    assert(#R.big_spots >= 1 and #R.important_spots >= 1,
      "story room must expose big/important story-local spots")
    local function rect_overlap(a, b)
      return a.x1 < b.x2 and a.x2 > b.x1 and a.y1 < b.y2 and a.y2 > b.y1
    end
    for _, s in ipairs(R.big_spots) do
      assert(s.z1 == R.floor_h and s.kind == "big_item" and
        type(s.score) == "number")
      for _, g in ipairs(G.guard_rects(lvl, R)) do
        assert(not rect_overlap(s, g), "big spot overlaps guard")
      end
    end
    for i = 1, #R._tak4_dress_rects do
      local a = R._tak4_dress_rects[i]
      assert(a.x1 >= 128 and a.x2 <= 384 and a.y1 >= 128 and a.y2 <= 384,
        "dressing prop outside story cells")
      assert(a.x2 - a.x1 == 32 and a.y2 - a.y1 == 32)
      for j = i + 1, #R._tak4_dress_rects do
        local b = R._tak4_dress_rects[j]
        assert(not rect_overlap(a, b), "dressing props overlap")
      end
    end
    -- Spots: story floor Z, inside room bounds, clear of guards/dressing.
    local function check_room_spots(room, bounds)
      local list = {}
      for _, s in ipairs(room.item_spots) do list[#list + 1] = s end
      for _, s in ipairs(room.mon_spots) do list[#list + 1] = s end
      for _, s in ipairs(list) do
        assert(s._story_spot and s.story_room == room,
          "story spot metadata missing")
        assert(s.z1 == room.floor_h and s.z2 > s.z1 and s.z2 <= room.ceil_h,
          "story spot elevation not story-local")
        assert(s.x1 >= bounds.x1 and s.x2 <= bounds.x2 and
          s.y1 >= bounds.y1 and s.y2 <= bounds.y2,
          "story spot outside story cells")
        for _, g in ipairs(G.guard_rects(lvl, room)) do
          assert(not rect_overlap(s, g),
            "story spot overlaps guard " .. tostring(g.kind))
        end
        for _, d in ipairs(room._tak4_dress_rects or {}) do
          assert(not rect_overlap(s, d), "story spot overlaps dressing prop")
        end
      end
      return #list
    end
    check_room_spots(R, { x1 = 128, y1 = 128, x2 = 384, y2 = 384 })
    -- Re-running spot planning is idempotent (replaces only story-local spots).
    local count_items, count_mons = #R.item_spots, #R.mon_spots
    G.plan_spots(lvl, R, grid)
    assert(#R.item_spots == count_items and #R.mon_spots == count_mons,
      "story spot planning must be idempotent")
    -- Reserved spanning structures make the occupied cell unavailable.
    local cell_span = cells[1].seed
    cell_span:add_z_span({ z1 = 200, z2 = 220, kind = "machinery",
      owner = {}, name = "reserved span" })
    local saw_span = false
    for _, g in ipairs(G.guard_rects(lvl, R)) do
      if g.kind == "span" then saw_span = true end
    end
    assert(saw_span, "reserved span guard missing")
    G.plan_spots(lvl, R, grid)
    assert(#R.item_spots >= 1 and #R.mon_spots >= 1)
    local reserved_cell = { x1 = 128, y1 = 128, x2 = 256, y2 = 256 }
    for _, s in ipairs(R.item_spots) do
      assert(not rect_overlap(s, reserved_cell),
        "item spot placed on reserved span cell")
    end
    for _, s in ipairs(R.mon_spots) do
      assert(not rect_overlap(s, reserved_cell),
        "monster spot placed on reserved span cell")
    end
    -- Dressing pass itself is idempotent once the budget is filled.
    assert(G.place_dressing(lvl, R) == 0 and #dress_calls == target_dress,
      "dressing must not double-place")

    -- Engine spot-grid path uses explicit story cell polygons/bounds/floor Z.
    local engine = { begin = 0, floor = nil, polys = 0, boxes = 0, apply = 0 }
    gui.spots_begin = function(x1, y1, x2, y2, z, content)
      engine.begin = engine.begin + 1
      engine.floor = z
      engine.bounds = { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
    end
    gui.spots_fill_poly = function() engine.polys = engine.polys + 1 end
    gui.spots_fill_box = function() engine.boxes = engine.boxes + 1 end
    gui.spots_apply_brushes = function() engine.apply = engine.apply + 1 end
    gui.spots_get_items = function(list)
      list[#list + 1] = { x1 = 200, y1 = 260, x2 = 216, y2 = 276, z1 = 192, z2 = 264 }
    end
    gui.spots_get_mons = function(list)
      list[#list + 1] = { x1 = 200, y1 = 260, x2 = 320, y2 = 340, z1 = 192, z2 = 320 }
    end
    gui.spots_end = function() end
    local R2 = make_story("STOREY_ROOM_51", 51, "wing")
    R2.story_shell = {
      doors = { { kind = "door", dir = 6, line = 376, center = 256,
        width = 192, from = R2, to = host, floor_h = 192 } },
    }
    for _, sx in ipairs({ 2, 3 }) do
      for _, sy in ipairs({ 2, 3 }) do add_cell(R2, grid[sx][sy]) end
    end
    G.plan_spots(lvl, R2, grid)
    assert(engine.begin == 1 and engine.apply == 1 and engine.floor == 192
      and engine.polys == 4 and engine.boxes >= 1,
      "engine spot path must use story cells/floor/guards")
    assert(engine.bounds.x1 <= 128 and engine.bounds.x2 >= 384)
    assert(#R2.item_spots >= 1 and #R2.mon_spots >= 1)
    for _, s in ipairs(R2.item_spots) do
      assert(s._story_spot and s.story_room == R2)
    end
    gui.spots_begin, gui.spots_fill_poly, gui.spots_fill_box = nil, nil, nil
    gui.spots_apply_brushes, gui.spots_get_items, gui.spots_get_mons,
      gui.spots_end = nil, nil, nil, nil
    table.remove(lvl.story_rooms, #lvl.story_rooms) -- drop R2 helper room

    -- Placement bookkeeping updates stats once and never touches the host.
    local host_entities = host.entities
    G.note_placed(R, "item", 1, 220, 300, 192)
    G.note_placed(R, "monster", 1, 240, 300, 192)
    assert(R.tak4_budget_used.items == 1
      and R.tak4_budget_used.monsters == 1
      and R.entities == target_dress + 2)
    assert(host.entities == host_entities and host.tak4_budget_used == nil
      and host.tak4_budget == nil and host.entities == nil,
      "story placement bookkeeping must not mutate the host")

    -- Explicit story secret rooms spend secret slots through normal targets.
    local Rg = make_story("STOREY_ROOM_52", 52, "gallery")
    for i = 1, 8 do add_cell(Rg, grid[2 + (i - 1) % 3][2 + math.floor((i - 1) / 3) % 3]) end
    Rg.tak4_budget_used = nil
    TAK4_ROOMS.prepare_story_room(lvl, Rg, { role = "gallery" })
    assert(Rg.tak4_budget.items == 2 and Rg.tak4_budget.secrets == 2
      and G.item_target(Rg) == 2, "non-secret gallery item target")
    TAK4_ROOMS.set_secret(Rg, true)
    assert(G.item_target(Rg) == 4, "explicit secret room adds secret slots")
    G.note_placed(Rg, "item", 1)
    G.note_placed(Rg, "item", 1)
    G.note_placed(Rg, "secret_item", 1)
    assert(Rg.tak4_budget_used.items == 3 and Rg.tak4_budget_used.secrets == 1)
    G.note_placed(Rg, "secret_item", 1)
    assert(Rg.tak4_budget_used.items == 4 and Rg.tak4_budget_used.secrets == 2)
    assert(host.tak4_budget_used == nil, "secret slot counted on host")

    -- Summary/report fields reflect actual placements and ceilings once.
    G.summarize(lvl)
    local S = assert(lvl.tak4_story_gameplay)
    assert(S.used.items == 1 + 4 and S.used.secrets == 2
      and S.used.monsters == 1 and S.used.dressing == target_dress,
      "story summary used counts mismatch")
    Level_balance_report(lvl)
    local supply = assert(lvl.tak4_supply)
    assert(supply.story_rooms == 2 and supply.story_entities ==
      (R.entities or 0) + (Rg.entities or 0))
    assert(supply.story_placed_items == 5 and supply.story_placed_secrets == 2
      and supply.story_placed_monsters == 1
      and supply.story_placed_dressing == target_dress)

    -- Normal encounter pass calls the shared fill/simulation helpers once
    -- per story room in an isolated stream and never passes a base host.
    local calls = { fill = {}, sim = {}, big = {}, vis = {}, give = {} }
    Player_give_room_stuff = function(level2, room)
      assert(level2 == lvl and room ~= host)
      calls.give[#calls.give + 1] = room
    end
    Monster_collect_big_spots = function(room)
      assert(room ~= host); calls.big[#calls.big + 1] = room
    end
    Monster_visibility = function(room)
      assert(room ~= host); calls.vis[#calls.vis + 1] = room
    end
    Monster_fill_room = function(level2, room, passed_grid)
      assert(level2 == lvl and room ~= host and passed_grid == grid)
      calls.fill[#calls.fill + 1] = room
    end
    Item_simulate_battle = function(level2, room)
      assert(level2 == lvl and room ~= host)
      calls.sim[#calls.sim + 1] = room
    end
    gui.ticker = function() end
    local enc_key
    rand.with_stream = function(key, fn)
      enc_key = key
      return fn()
    end
    G.run_encounters(lvl, grid)
    assert(enc_key and enc_key:find("^tak4%-story%-encounters:"),
      "story encounter pass must use an isolated stream")
    assert(#calls.fill == 2 and #calls.sim == 2 and #calls.give == 2
      and #calls.big == 2 and #calls.vis == 2)
    assert((calls.fill[1] == R and calls.fill[2] == Rg) or
      (calls.fill[1] == Rg and calls.fill[2] == R), "story rooms visited once")

    -- Legacy per-mezzanine shortcut skips storey plates but keeps legacy
    -- non-storey mezzanine behavior.
    dofile("scripts/mezzanine.lua")
    local legacy_entity_calls = 0
    Trans = Trans or {}
    Trans.entity = function() legacy_entity_calls = legacy_entity_calls + 1 end
    gui.trace_ray = function() return false end
    gui.random = function() return 0 end
    local plate = {
      kind = "storey", floor_h = 192, x1 = 0, y1 = 0, x2 = 256, y2 = 256,
      room_at = function() return R end,
    }
    local legacy = {
      kind = "bridge", floor_h = 192, x1 = 0, y1 = 0, x2 = 32, y2 = 32,
      room = host,
    }
    local legacy_level = {
      mezzanines = { plate, legacy }, rooms = { host },
      mon_stats = {}, item_stats = {}, mon_count = 0,
      storeys = { rooms = { R }, links = {}, towers = {} },
      task4_ignore = true,
    }
    local before_mon = legacy_level.mon_count
    Mezzanine_place_gameplay_all(legacy_level)
    assert(plate.occupants == nil,
      "storey plate must be skipped by legacy per-mezzanine gameplay")
    assert(type(legacy.occupants) == "table",
      "legacy non-storey mezzanine must keep its occupants behavior")
    assert(legacy_level.mon_count == before_mon
      and legacy_level.item_stats.hp == nil)
    assert((R.entities or 0) == target_dress + 2,
      "legacy shortcut must not add entities to story rooms")

    -- Restore globals touched by this section.
    for name, entry in pairs(saved_gui_spots) do gui[name] = entry.v end
    Fab_pick, Fabricate = saved_fab_pick, saved_fabricate
    PREFABS, Trans = saved_prefabs, saved_trans
    for name, entry in pairs(saved_mon) do rawset(_G, name, entry.v) end
    if saved_empty == nil then table.empty = nil end
    rawset(_G, "rand", saved_rand)
  end

  -- ---------------------------------------------------------------------
  -- 7. Larger story prop kits: mixed sizes based on available footprint,
  --    height/clearance/footprint guards, surface/dressing footprint
  --    reservation for spot generation, and safe skip when no spot exists.
  -- ---------------------------------------------------------------------
  do
    local G = assert(TAK4_STORY_GAMEPLAY, "story gameplay module missing")
    local C = assert(TAK4_STORY_CONTEXT, "story context module missing")
    local saved_fab_pick = Fab_pick
    local saved_fabricate = Fabricate
    local saved_prefabs = PREFABS
    local saved_trans = Trans
    local saved_rand = rawget(_G, "rand")
    local saved_trace = type(gui) == "table" and gui.trace_ray or nil
    local saved_printf = type(gui) == "table" and gui.printf or nil
    local saved_w, saved_h = SEED_W, SEED_H
    local saved_seed_size, saved_bx, saved_by = SEED_SIZE, BASE_X, BASE_Y

    SEED_SIZE, BASE_X, BASE_Y = 128, 0, 0
    GAME = { format = "4TAK", PICKUPS = {}, MONSTERS = {}, WEAPONS = {},
      PLAYER_MODEL = {} }
    PARAM = PARAM or {}
    OB_CONFIG = OB_CONFIG or {}
    if not table.empty then
      table.empty = function(t) return t == nil or next(t) == nil end
    end

    local function make_seed(sx, sy)
      local S = setmetatable({
        sx = sx, sy = sy,
        x1 = (sx - 1) * 128, y1 = (sy - 1) * 128,
        x2 = sx * 128, y2 = sy * 128,
        mid_x = (sx - 1) * 128 + 64, mid_y = (sy - 1) * 128 + 64,
        edge = {}, z_spans = {},
      }, { __index = SEED_CLASS })
      S:set_base_area(nil)
      return S
    end
    local grid = {}
    SEED_W, SEED_H = 6, 4
    for sx = 1, 6 do
      grid[sx] = {}
      for sy = 1, 4 do grid[sx][sy] = make_seed(sx, sy) end
    end

    local host = make_base("ROOM_60", { id = 60 })
    local host_area = {
      mode = "floor", floor_h = 0, ceil_h = 960, room = host,
      is_closed_to_sky = function() return true end,
    }
    host.areas = { host_area }
    host.theme = { name = "theme_kit", ceil_light_prob = 100 }
    host.zone = { id = 10, name = "ZONE_KIT" }
    host.main_tex = "wallx"
    host.floor_mat = "floorx"
    host.ceil_mat = "ceilx"
    host.light_level = "dark"

    local level = {
      name = "KIT_TEST", rooms = { host }, areas = { host_area },
      conns = {}, quests = {}, ids = {}, tak4_seeds = grid,
      tak4_seed_w = 6, tak4_seed_h = 4,
      storeys = { rooms = {}, links = {}, towers = {} },
    }
    TAK4_ROOMS.sync_story_collection(level)

    local Rbig = ROOM_CLASS.new_story_record(level, {
      id = 60, name = "STOREY_ROOM_60",
    })
    Rbig.is_story_room = true
    Rbig.cells = {}
    Rbig.host = host
    Rbig.story_materials = { wall = "wallx", floor = "floorx", ceil = "ceilx" }
    Rbig.theme = host.theme
    Rbig.zone = host.zone
    TAK4_ROOMS.set_story_fields(Rbig, {
      story_index = 1, floor_h = 192, ceil_h = 336, ground_datum = 0,
      slab_owner = Rbig, roof_owner = host,
    })
    Rbig.slab_owner = Rbig
    Rbig.tak4_budget = { role = "gallery", cells = 8, units = 2,
      items = 2, monsters = 3, secrets = 0, dressing = 5,
      pressure = "medium", eligible = true }
    Rbig.tak4_budget_used = { items = 0, monsters = 0, secrets = 0,
      dressing = 0 }
    for sx = 2, 5 do
      for sy = 2, 3 do
        local S = grid[sx][sy]
        table.insert(Rbig.cells, {
          sx = sx, sy = sy, sz = 1, room = Rbig, seed = S,
          area = host_area, floor_h = 192, ceil_h = 336,
          slab_owner = Rbig, roof_owner = host,
        })
      end
    end
    table.insert(level.story_rooms, Rbig)
    table.insert(level.storeys.rooms, Rbig)
    -- Existing rendered floor content footprint + door/stair mouths.
    Rbig._tak4_surface_rects = {
      { x1 = 156, y1 = 156, x2 = 220, y2 = 188,
        kind = "floor_content" },
    }
    Rbig.story_shell = {
      doors = { { kind = "door", dir = 6, line = 640 - 8,
        center = 256, width = 192, from = Rbig, to = host,
        floor_h = 192 } },
      stair_cuts = { { dir = 2, line = 128 + 8, u1 = 384, u2 = 576 } },
    }

    PREFABS = {
      Kit_Large = {
        name = "Kit_Large", kind = "decor", where = "point", size = 128,
        _tak4_bbox = { x1 = 0, y1 = 0, x2 = 96, y2 = 64, z1 = 0, z2 = 96 },
      },
      Kit_Medium = {
        name = "Kit_Medium", kind = "decor", where = "point", size = 64,
        _tak4_bbox = { x1 = 0, y1 = 0, x2 = 64, y2 = 48, z1 = 0, z2 = 64 },
      },
      Kit_Small = {
        name = "Kit_Small", kind = "decor", where = "point", size = 32,
        _tak4_bbox = { x1 = 0, y1 = 0, x2 = 32, y2 = 32, z1 = 0, z2 = 32 },
      },
      Kit_Tall = {
        name = "Kit_Tall", kind = "decor", where = "point", size = 64,
        _tak4_bbox = { x1 = 0, y1 = 0, x2 = 64, y2 = 64, z1 = 0, z2 = 160 },
      },
    }
    local kit_fabs = {}
    Fab_pick = function(L, reqs, allow_none)
      if reqs.kind ~= "decor" then return nil end
      if reqs.size >= 128 then return PREFABS.Kit_Large end
      if reqs.size >= 64 then return PREFABS.Kit_Medium end
      return PREFABS.Kit_Small
    end
    Fabricate = function(L, room, def, T, skins)
      assert(room == Rbig, "prop kits must be fabricated on the story room")
      assert(T and T.add_z == 192)
      assert(skins and skins[1] and skins[1].floor == "floorx"
        and skins[1].ceil == "ceilx" and skins[1].trim == "tak4_base_trim")
      kit_fabs[#kit_fabs + 1] = { def = def, T = T }
    end
    Trans = {
      spot_transform = function(x, y, z, dir)
        local angles = { [2] = 0, [8] = 180, [4] = 270, [6] = 90 }
        return { add_x = x, add_y = y, add_z = z,
          rotate = angles[dir or 2] or 0, dir = dir or 2 }
      end,
      box_transform = function(x1, y1, x2, y2, z, dir)
        return { x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = z, dir = dir }
      end,
    }
    if type(gui) ~= "table" then gui = {} end
    gui.trace_ray = nil
    gui.printf = gui.printf or function() end
    rand = {
      with_stream = function(key, fn) return fn() end,
      odds = function() return true end,
      key_by_probs = function(tab)
        local keys = {}
        for k in pairs(tab) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        return keys[1]
      end,
    }
    _G.SEEDS, _G.SEED_W, _G.SEED_H = nil, nil, nil

    local tall_spot = C.find_prefab_spot(level, Rbig, PREFABS.Kit_Tall, {
      guards = C.room_guards(level, Rbig), pad = 8,
      ctx = C.for_room(level, Rbig, { grid = grid, grid_w = 6, grid_h = 4 }),
    })
    assert(tall_spot == nil, "tall story prop kit must not fit under ceiling")

    local placed = G.place_dressing(level, Rbig)
    assert(placed >= 3, "mixed larger prop kits should fill available space")
    assert(#Rbig._tak4_dress_rects == placed
      and Rbig.tak4_budget_used.dressing == placed
      and Rbig.entities == placed)
    assert(#kit_fabs == placed)
    local kit_sizes, large_count, small_count = {}, 0, 0
    for _, d in ipairs(Rbig._tak4_dress_rects) do
      kit_sizes[d.kit_size] = true
      if d.kit_size == 128 then large_count = large_count + 1 end
      if d.kit_size <= 64 then small_count = small_count + 1 end
      assert(d.x1 >= 128 + 28 and d.x2 <= 640 - 28 and
        d.y1 >= 128 + 28 and d.y2 <= 384 - 28,
        "prop kit outside story room interior")
      assert(not C.rect_intersects(d, Rbig._tak4_surface_rects[1]),
        "prop kit overlaps rendered floor content footprint")
      for _, cell in ipairs(Rbig.cells) do
        local S = cell.seed
        assert(not (d.x1 <= S.mid_x and d.x2 >= S.mid_x and
          d.y1 <= S.mid_y and d.y2 >= S.mid_y),
          "prop kit must not cover a cell center probe")
      end
      for _, g in ipairs(C.room_guards(level, Rbig)) do
        assert(not C.rect_intersects(d, g),
          "prop kit overlaps door/stair/solid/reserved guard")
      end
    end
    for i = 1, #Rbig._tak4_dress_rects do
      for j = i + 1, #Rbig._tak4_dress_rects do
        assert(not C.rect_intersects(Rbig._tak4_dress_rects[i],
          Rbig._tak4_dress_rects[j]), "prop kits overlap each other")
      end
    end
    assert(large_count >= 1 and small_count >= 1,
      "expected a mix of larger and smaller story prop kit sizes")
    local n_classes = 0
    for _ in pairs(kit_sizes) do n_classes = n_classes + 1 end
    assert(n_classes >= 2, "prop kits should use multiple size classes")
    assert(G.place_dressing(level, Rbig) == 0 and #kit_fabs == placed,
      "prop kit dressing must be idempotent once the budget is filled")

    -- Reserved footprints must shape story-local spot generation.
    G.plan_spots(level, Rbig, grid)
    assert(#Rbig.item_spots >= 1 and #Rbig.mon_spots >= 1)
    local saw_surface_guard, saw_dressing_guard = false, false
    for _, g in ipairs(G.guard_rects(level, Rbig)) do
      if g.kind == "surface" then saw_surface_guard = true end
      if g.kind == "dressing" then saw_dressing_guard = true end
    end
    assert(saw_surface_guard and saw_dressing_guard,
      "spot guards must include surface/dressing footprints")
    for _, list in ipairs({ Rbig.item_spots, Rbig.mon_spots }) do
      for _, s in ipairs(list) do
        assert(s._story_spot and s.story_room == Rbig)
        assert(s.z1 == 192 and s.z2 > s.z1 and s.z2 <= Rbig.ceil_h)
        for _, d in ipairs(Rbig._tak4_dress_rects) do
          assert(not C.rect_intersects(s, d),
            "story gameplay spot overlaps a prop kit footprint")
        end
        for _, d in ipairs(Rbig._tak4_surface_rects) do
          assert(not C.rect_intersects(s, d),
            "story gameplay spot overlaps rendered floor content")
        end
      end
    end

    -- No safe footprint => skip placement rather than overlapping/clipping.
    local Rtiny = ROOM_CLASS.new_story_record(level, {
      id = 61, name = "STOREY_ROOM_61",
    })
    Rtiny.is_story_room = true
    Rtiny.cells = {
      { sx = 2, sy = 2, sz = 1, room = Rtiny, seed = grid[2][2],
        area = host_area, floor_h = 192, ceil_h = 336,
        slab_owner = Rtiny,
        roof_owner = host },
    }
    Rtiny.host = host
    Rtiny.theme = host.theme
    Rtiny.story_materials = { wall = "wallx", floor = "floorx", ceil = "ceilx" }
    TAK4_ROOMS.set_story_fields(Rtiny, {
      story_index = 1, floor_h = 192, ceil_h = 336, ground_datum = 0,
      slab_owner = Rtiny, roof_owner = host,
    })
    Rtiny.tak4_budget = { role = "entry", cells = 1, units = 1,
      items = 1, monsters = 1, secrets = 0, dressing = 1, eligible = true }
    Rtiny.tak4_budget_used = { items = 0, monsters = 0, secrets = 0,
      dressing = 0 }
    local tiny_fabs = 0
    Fabricate = function() tiny_fabs = tiny_fabs + 1 end
    assert(G.place_dressing(level, Rtiny) == 0 and tiny_fabs == 0
      and #(Rtiny._tak4_dress_rects or {}) == 0,
      "prop kits must skip placement when no safe footprint exists")
    assert(Rtiny.entities == nil or Rtiny.entities == 0)

    _G.SEED_W, _G.SEED_H = saved_w, saved_h
    SEED_SIZE, BASE_X, BASE_Y = saved_seed_size, saved_bx, saved_by
    Fab_pick = saved_fab_pick
    Fabricate = saved_fabricate
    PREFABS = saved_prefabs
    Trans = saved_trans
    rawset(_G, "rand", saved_rand)
    if type(gui) == "table" then
      gui.trace_ray = saved_trace
      gui.printf = saved_printf
    end
  end

  _G.SEEDS = saved_seeds
end

print("Story gameplay graph/budget foundation passed")
