local ESX = exports['es_extended']:getSharedObject()

local function require_local(rel)
  local res = GetCurrentResourceName()
  local chunk = LoadResourceFile(res, rel)
  if not chunk then
    error(('sg_boost: missing module %s'):format(rel))
  end
  local fn, err = load(chunk, ('@@%s/%s'):format(res, rel))
  if not fn then error(err) end
  return fn()
end

local Webhook = require_local('server/webhook.lua')
local Storage = require_local('server/storage.lua')

local player_state = {}
local rate_limit = {}
local police_sources = {}

local points_db = {}
local points_dirty = false
local points_save_scheduled = false

local function can_trigger(src, key, window_seconds)
  local now = os.time()
  local k = ('%s:%s'):format(src, key)
  local last = rate_limit[k]
  if last and (now - last) < (window_seconds or 2) then
    return false
  end
  rate_limit[k] = now
  return true
end

local function within_distance(src, target_vec3, max_dist)
  local ped = GetPlayerPed(src)
  if not ped or ped == 0 then return false end
  local p = GetEntityCoords(ped)
  local dx = p.x - target_vec3.x
  local dy = p.y - target_vec3.y
  local dz = p.z - target_vec3.z
  return (dx * dx + dy * dy + dz * dz) <= (max_dist * max_dist)
end

local function get_license(src)
  for i = 0, GetNumPlayerIdentifiers(src) - 1 do
    local id = GetPlayerIdentifier(src, i)
    if id and id:sub(1, 8) == 'license:' then
      return id
    end
  end
  return nil
end

local function compute_rank(points)
  if type(points) ~= 'number' then points = 0 end
  local best = nil
  if Config.Ranks and type(Config.Ranks) == 'table' then
    for i = 1, #Config.Ranks do
      local r = Config.Ranks[i]
      if type(r) == 'table' and type(r.min) == 'number' and type(r.max) == 'number' and points >= r.min and points <= r.max then
        best = r
      end
    end
  end
  if not best then
    return { id = 0, bonus_pct = 0 }
  end
  return { id = tonumber(best.id) or 0, bonus_pct = tonumber(best.bonus_pct) or 0 }
end

local function ensure_points_entry(license)
  if not license then return { points = 0, paid_tiers = 0 } end

  if not points_db[license] then
    if Storage.is_sql() then
      local row = Storage.fetch_sql_row(license)
      points_db[license] = row or { points = 0, paid_tiers = 0 }
    else
      points_db[license] = { points = 0, paid_tiers = 0 }
      points_dirty = true
    end
  end

  if type(points_db[license].points) ~= 'number' then points_db[license].points = 0 end
  if type(points_db[license].paid_tiers) ~= 'number' then points_db[license].paid_tiers = 0 end
  return points_db[license]
end

local function save_points_now()
  if Storage.is_sql() then return end
  if not points_dirty then return end
  Storage.save_all_json(points_db)
  points_dirty = false
end

local function queue_points_save()
  if Storage.is_sql() then return end
  points_dirty = true
  if points_save_scheduled then return end
  points_save_scheduled = true

  local debounce = (Config.Storage and Config.Storage.SaveDebounceMs) or 15000
  SetTimeout(debounce, function()
    points_save_scheduled = false
    save_points_now()
  end)
end

local function load_points_json()
  if Storage.is_sql() then return end
  points_db = Storage.load_all_json()
  if type(points_db) ~= 'table' then points_db = {} end
end

local function ensure_state(src)
  if not player_state[src] then
    local license = get_license(src)
    local entry = ensure_points_entry(license)
    player_state[src] = {
      license = license,
      mission = nil,
      points_cache = entry.points or 0,
      cooldown_until = 0
    }
  end
  return player_state[src]
end

local function new_token()
  local a = math.random(100000, 999999)
  local b = math.random(100000, 999999)
  return ('%d-%d-%d'):format(os.time(), a, b)
end

local function token_ok(mission, token)
  return mission and type(token) == 'string' and token ~= '' and mission.token == token and os.time() <= (mission.token_exp or 0)
end

local function random_int(min, max)
  if min >= max then return min end
  return math.random(min, max)
end

local function pick_contract()
  local idx = math.random(1, #Config.Contracts)
  local c = Config.Contracts[idx]
  local model = c.models[math.random(1, #c.models)]
  local drive_seconds = tonumber(c.drive_seconds) or ((Config.DrivePhase and Config.DrivePhase.DefaultSeconds) or 180)
  return idx, c.label, model, drive_seconds
end

local function pick_from(list)
  if not list or #list < 1 then return nil end
  return list[math.random(1, #list)]
end

local function pick_drop_index(list)
  if not list or #list < 1 then return nil end
  return math.random(1, #list)
end

local function gen_plate()
  local digits = Config.Plate.Digits or 3
  local maxn = (10 ^ digits) - 1
  local n = math.random(0, maxn)
  return ('%s%0' .. digits .. 'd'):format(Config.Plate.Prefix or 'BOOST', n)
end

local function police_clear(net_id, plate)
  if not Config.Police.Enabled then return end
  for src, _ in pairs(police_sources) do
    TriggerClientEvent('sg_boost:sync:policeClear', src, { net_id = net_id, plate = plate })
  end
end

local function send_police(event_name, payload)
  if not Config.Police.Enabled then return end

  -- Do not notify police/KMar about key-theft events. The community requires
  -- that 'key' related alerts are not forwarded to police dispatch or clients.
  if payload and payload.type == 'key_theft' then
    return
  end

  -- Optional dispatch integration
  if Config.Dispatch and Config.Dispatch.Enabled then
    if GetResourceState('tk_dispatch') == 'started' and exports and exports.tk_dispatch and exports.tk_dispatch.addCall then
      local title = payload and payload.title or 'Melding'
      local coords = (payload and payload.coords) or (payload and payload.center)
      if coords then
        local code = '10-60'
        local message = ''

        if payload.type == 'key_theft' then
          code = '10-60'
          message = 'Mogelijke sleutel-diefstal'
        elseif payload.type == 'hunt_area' then
          code = '10-60'
          message = ('%s | %s'):format(payload.model or 'Onbekend', payload.plate or '')
        elseif payload.type == 'vehicle_unlocked' then
          code = '10-60'
          message = ('Voertuig gelockpicked | %s | %s'):format(payload.model or 'Onbekend', payload.plate or '')
        elseif payload.type == 'tracker_off' then
          code = '10-60'
          message = ('Tracker offline (laatste locatie) | %s | %s'):format(payload.model or 'Onbekend', payload.plate or '')
        else
          message = tostring(payload.type or '')
        end

        exports.tk_dispatch:addCall({
          title = title,
          code = code,
          priority = 'Priority 2',
          coords = vector3(coords.x, coords.y, coords.z),
          message = message,
          jobs = Config.Police.Jobs or { 'police' },

          removeTime = 10000,
          showTime = 10000,

          blip = {
            sprite = 225,
            scale = 1.0,
            color = 1,
            flash = true,
            shortRange = false,
          },
          playSound = true,
        })
      end
    end
  end

  for src, _ in pairs(police_sources) do
    TriggerClientEvent(event_name, src, payload)
  end
end

local function tracker_off_last_known(mission)
  if not mission or not mission.veh_net_id then return end
  local veh = NetworkGetEntityFromNetworkId(mission.veh_net_id)
  if not veh or veh == 0 or not DoesEntityExist(veh) then return end
  local c = GetEntityCoords(veh)

  police_clear(mission.veh_net_id, mission.plate)
  send_police('sg_boost:sync:policeAlert', {
    type = 'tracker_off',
    title = 'Boost tracker offline (laatste locatie)',
    plate = mission.plate,
    model = mission.model,
    coords = { x = c.x + 0.0, y = c.y + 0.0, z = c.z + 0.0 },
    expires_ms = (Config.Police.LastKnownSeconds or 300) * 1000
  })
end

local function start_tracker_tick(src)
  local st = player_state[src]
  if not st or not st.mission then return end
  local m = st.mission
  if m.tracker_tick then return end
  m.tracker_tick = true
  local seq = m.drive_seq or 0

  local function tick()
    local st2 = player_state[src]
    if not st2 or not st2.mission then return end
    local m2 = st2.mission
    if (m2.drive_seq or 0) ~= seq or m2.phase ~= 'drive' then
      m2.tracker_tick = nil
      return
    end

    if m2.veh_net_id then
      local veh = NetworkGetEntityFromNetworkId(m2.veh_net_id)
      if veh and veh ~= 0 and DoesEntityExist(veh) then
        local c = GetEntityCoords(veh)
        send_police('sg_boost:sync:policeTracker', {
          net_id = m2.veh_net_id,
          plate = m2.plate,
          coords = { x = c.x + 0.0, y = c.y + 0.0, z = c.z + 0.0 }
        })
      end
    end

    SetTimeout((Config.Police.TrackerUpdateSeconds or 15) * 1000, tick)
  end

  SetTimeout((Config.Police.TrackerUpdateSeconds or 15) * 1000, tick)
end

local function is_player_driving_vehicle(src, veh)
  if not veh or veh == 0 or not DoesEntityExist(veh) then return false end

  local ped = GetPlayerPed(src)
  if not ped or ped == 0 then return false end

  if not IsPedInAnyVehicle(ped, false) then return false end
  if GetVehiclePedIsIn(ped, false) ~= veh then return false end
  if GetPedInVehicleSeat(veh, -1) ~= ped then return false end

  local speed = GetEntitySpeed(veh) * 3.6
  return speed >= ((Config.Drive and Config.Drive.MinKmh) or 5.0)
end

local function start_drive_tick(src)
  local st = player_state[src]
  if not st or not st.mission then return end
  local m = st.mission
  if m.drive_tick then return end

  m.drive_tick = true
  local seq = m.drive_seq or 0

  local function tick()
    local st2 = player_state[src]
    if not st2 or not st2.mission then return end
    local m2 = st2.mission
    if (m2.drive_seq or 0) ~= seq or m2.phase ~= 'drive' then
      m2.drive_tick = nil
      return
    end

    local veh = (m2.veh_net_id and NetworkGetEntityFromNetworkId(m2.veh_net_id)) or 0
    local required = tonumber(m2.drive_required) or 180

    if is_player_driving_vehicle(src, veh) then
      m2.drive_progress = (tonumber(m2.drive_progress) or 0) + 1
    else
      m2.drive_progress = 0
    end

    local remaining = math.max(0, required - (tonumber(m2.drive_progress) or 0))
    TriggerClientEvent('sg_boost:sync:driveRemaining', src, remaining, required)

    if remaining <= 0 then
      tracker_off_last_known(m2)
      m2.phase = 'deliver'
      m2.drive_tick = nil
      TriggerClientEvent('sg_boost:result:getDrop', src, true, { drop_coords = m2.drop_coords })
      return
    end

    SetTimeout(1000, tick)
  end

  SetTimeout(1000, tick)
end

local function end_mission(src, reason)
  local st = player_state[src]
  if not st or not st.mission then return end
  local m = st.mission

  if m.veh_net_id then
    police_clear(m.veh_net_id, m.plate)
    local veh = NetworkGetEntityFromNetworkId(m.veh_net_id)
    if veh and veh ~= 0 and DoesEntityExist(veh) then
      DeleteEntity(veh)
    end
  end

  st.cooldown_until = os.time() + ((Config.Cooldowns and Config.Cooldowns.AfterFinishSeconds) or 600)
  st.mission = nil
  TriggerClientEvent('sg_boost:result:abort', src, true, reason or 'Contract beëindigd.')
end

local function persist_points_if_sql(license, entry)
  if not Storage.is_sql() then return end
  Storage.upsert_sql_row(license, entry.points or 0, entry.paid_tiers or 0)
end

local function add_points_and_milestones(src, points_add)
  local st = ensure_state(src)
  local license = st.license
  if not license then return 0, 0, 0 end

  local entry = ensure_points_entry(license)
  entry.points = (entry.points or 0) + points_add
  st.points_cache = entry.points

  local milestone_points = (Config.Points and Config.Points.Milestone and Config.Points.Milestone.Points) or 1000
  local milestone_reward = (Config.Points and Config.Points.Milestone and Config.Points.Milestone.BlackMoney) or 100000

  local tiers_now = math.floor(entry.points / milestone_points)
  local tiers_paid = entry.paid_tiers or 0
  local new_tiers = tiers_now - tiers_paid

  local payout = 0
  if new_tiers > 0 then
    payout = new_tiers * milestone_reward
    entry.paid_tiers = tiers_now
    local item = (Config.Reward and Config.Reward.BlackMoneyItem) or 'black_money'
    local ok = exports.ox_inventory:AddItem(src, item, payout)
    if not ok then
      payout = 0
      new_tiers = 0
    end
  end

  if Storage.is_sql() then
    persist_points_if_sql(license, entry)
  else
    queue_points_save()
  end

  return entry.points, payout, new_tiers
end

AddEventHandler('playerDropped', function()
  local src = source
  if player_state[src] and player_state[src].mission then
    end_mission(src, 'Speler disconnected.')
  end
  player_state[src] = nil
  police_sources[src] = nil
end)

AddEventHandler('onResourceStop', function(res)
  if res ~= GetCurrentResourceName() then return end
  save_points_now()
end)

CreateThread(function()
  Storage.assert_ready()
  if not Storage.is_sql() then
    load_points_json()
  end
end)

RegisterNetEvent('sg_boost:request:policeSubscribe', function()
  local src = source
  if not can_trigger(src, 'police_sub', 5) then return end

  local xPlayer = ESX.GetPlayerFromId(src)
  local jobs = (Config.PoliceJobs or (Config.Police and Config.Police.Jobs) or { (Config.Police and Config.Police.JobName) or 'police' })
  local ok = false
  for _, j in ipairs(jobs) do
    if xPlayer and xPlayer.job and xPlayer.job.name == j then ok = true break end
  end
  if not ok then
    police_sources[src] = nil
    return
  end

  police_sources[src] = true
end)

RegisterNetEvent('sg_boost:request:policeUnsubscribe', function()
  police_sources[source] = nil
end)

RegisterNetEvent('sg_boost:request:getPoints', function()
  local src = source
  if not can_trigger(src, 'getPoints', (Config.Security and Config.Security.EventRateLimitSeconds) or 2) then
    return
  end

  local st = ensure_state(src)
  local points = st.points_cache or 0
  local rank = compute_rank(points)

  TriggerClientEvent('sg_boost:result:getPoints', src, { points = points, rank = rank.id, bonus_pct = rank.bonus_pct })
end)

RegisterNetEvent('sg_boost:request:start', function()
  local src = source
  if not can_trigger(src, 'start', Config.Security.EventRateLimitSeconds) then return end

  local st = ensure_state(src)
  if st.mission then
    TriggerClientEvent('sg_boost:result:start', src, false, 'Je hebt al een actief contract.')
    return
  end

  local now = os.time()
  local cd_until = st.cooldown_until or 0
  if cd_until > now then
    local remaining = cd_until - now
    TriggerClientEvent('sg_boost:result:start', src, false, ('Je moet nog %d seconden wachten voordat je opnieuw kunt starten.'):format(remaining))
    return
  end

  if not within_distance(src, Config.StartPed.Coords, Config.Security.StartMaxDistance) then
    TriggerClientEvent('sg_boost:result:start', src, false, 'Je bent te ver weg.')
    return
  end

  local contract_id, contract_label, model, drive_seconds = pick_contract()
  local key_loc = pick_from(SG_BOOST_COORDS and SG_BOOST_COORDS.KeyLocations or nil)
  local spawn = pick_from(SG_BOOST_COORDS and SG_BOOST_COORDS.VehicleSpawns or nil)
  local drop_id = pick_drop_index(SG_BOOST_COORDS and SG_BOOST_COORDS.Dropoffs or nil)

  if not key_loc or not spawn or not drop_id then
    TriggerClientEvent('sg_boost:result:start', src, false, 'Server config fout (coords).')
    return
  end

  local drop = SG_BOOST_COORDS.Dropoffs[drop_id]
  if not drop then
    TriggerClientEvent('sg_boost:result:start', src, false, 'Server config fout (dropoff).')
    return
  end

  local token = new_token()
  local plate = gen_plate()

  st.mission = {
    token = token,
    token_exp = os.time() + (Config.Security.TokenExpirySeconds or 900),

    started_at = os.time(),
    phase = 'key',

    contract_id = contract_id,
    contract_label = contract_label,
    model = model,
    drive_seconds = drive_seconds,

    key_loc = key_loc,
    spawn = spawn,
    drop_id = drop_id,
    drop_coords = { x = drop.x + 0.0, y = drop.y + 0.0, z = drop.z + 0.0 },

    plate = plate,

    veh_net_id = nil,
    unlocked = false,

    key_action = nil,
    key_begin_at = nil,

    key_granted = false,
    hunt_sent = false,
    drive_seq = 0
  }
  TriggerClientEvent('sg_boost:result:start', src, true, {
    token = token,
    phase = 'key',
    model = model,
    plate = plate,
    contract = contract_label,
    key_coords = { x = key_loc.x, y = key_loc.y, z = key_loc.z }
  })

  Webhook.log('start', src, 'Contract gestart', { plate = plate, model = model, contract = contract_label })
end)

RegisterNetEvent('sg_boost:request:cancel', function(token)
  local src = source
  if not can_trigger(src, 'cancel', Config.Security.EventRateLimitSeconds) then return end

  local st = ensure_state(src)
  if not st.mission then
    TriggerClientEvent('sg_boost:result:abort', src, false, 'Geen actief contract.')
    return
  end

  if type(token) ~= 'string' or token == '' or token ~= st.mission.token then
    return
  end

  Webhook.log('cancel', src, 'Contract geannuleerd', { plate = st.mission.plate })
  end_mission(src, 'Contract geannuleerd.')
end)

RegisterNetEvent('sg_boost:request:takeKeyBegin', function(token)
  local src = source
  if not can_trigger(src, 'take_key_begin', Config.Security.EventRateLimitSeconds) then return end

  local st = ensure_state(src)
  if not st.mission then
    TriggerClientEvent('sg_boost:result:takeKeyBegin', src, false, 'Geen actief contract.')
    return
  end

  local m = st.mission
  if m.phase ~= 'key' then
    TriggerClientEvent('sg_boost:result:takeKeyBegin', src, false, 'Verkeerde stap.')
    return
  end

  if not token_ok(m, token) then
    TriggerClientEvent('sg_boost:result:takeKeyBegin', src, false, 'Ongeldige sessie.')
    return
  end

  if not within_distance(src, m.key_loc, Config.Security.KeyMaxDistance) then
    TriggerClientEvent('sg_boost:result:takeKeyBegin', src, false, 'Je bent te ver weg.')
    return
  end

  if m.key_action then
    TriggerClientEvent('sg_boost:result:takeKeyBegin', src, false, 'Actie is al bezig.')
    return
  end

  m.key_action = new_token()
  m.key_begin_at = os.time()

  TriggerClientEvent('sg_boost:result:takeKeyBegin', src, true, { action = m.key_action })
end)

RegisterNetEvent('sg_boost:request:takeKeyFinish', function(token, action)
  local src = source
  if not can_trigger(src, 'take_key_finish', Config.Security.EventRateLimitSeconds) then return end

  local st = ensure_state(src)
  if not st.mission then
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Geen actief contract.')
    return
  end

  local m = st.mission
  if m.phase ~= 'key' then
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Verkeerde stap.')
    return
  end

  if not token_ok(m, token) then
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Ongeldige sessie.')
    return
  end

  if type(action) ~= 'string' or action ~= m.key_action then
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Ongeldige actie.')
    return
  end

  if not within_distance(src, m.key_loc, Config.Security.KeyMaxDistance) then
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Je bent te ver weg.')
    return
  end

  local begin_at = m.key_begin_at or os.time()
  local required = (Config.Durations and Config.Durations.KeyStealSeconds) or 15
  if (os.time() - begin_at) < (required - 1) then
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Te snel.')
    return
  end

  m.key_action = nil
  m.key_begin_at = nil

  if m.veh_net_id and m.veh_net_id ~= 0 then
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Voertuig is al toegewezen.')
    return
  end

  -- Spawn is done client-side; the client returns the net id.
  m.spawn_action = new_token()
  m.spawn_begin_at = os.time()

  TriggerClientEvent('sg_boost:request:spawnVehicle', src, {
    token = m.token,
    action = m.spawn_action,
    model = m.model,
    plate = m.plate,
    spawn = { x = m.spawn.x, y = m.spawn.y, z = m.spawn.z, w = m.spawn.w }
  })
end)

RegisterNetEvent('sg_boost:result:spawnVehicle', function(token, action, ok, net_id)
  local src = source
  if not can_trigger(src, 'spawn_vehicle_result', Config.Security.EventRateLimitSeconds) then return end

  local st = ensure_state(src)
  if not st.mission then return end

  local m = st.mission
  if m.phase ~= 'key' then return end

  if type(token) ~= 'string' or token ~= m.token then return end
  if type(action) ~= 'string' or action ~= m.spawn_action then return end

  m.spawn_action = nil
  m.spawn_begin_at = nil

  if ok ~= true or type(net_id) ~= 'number' or net_id == 0 then
    st.mission = nil
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Kon voertuig niet spawnen.')
    Webhook.log('spawn_fail', src, 'Spawn mislukt (client)', { model = m.model })
    return
  end

  -- Give networking a moment to propagate
  local veh = 0
  for _ = 1, 20 do
    veh = NetworkGetEntityFromNetworkId(net_id)
    if veh and veh ~= 0 and DoesEntityExist(veh) then break end
    Wait(50)
  end
  if not veh or veh == 0 or not DoesEntityExist(veh) then
    st.mission = nil
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Kon voertuig niet spawnen.')
    Webhook.log('spawn_fail', src, 'Spawn net id ongeldig', { model = m.model, net_id = net_id })
    return
  end

  -- Anti-abuse validation
  if GetEntityModel(veh) ~= GetHashKey(m.model) then
    DeleteEntity(veh)
    st.mission = nil
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Kon voertuig niet spawnen.')
    Webhook.log('suspicious', src, 'Spawn model mismatch', { expected = m.model })
    return
  end

  local plate = GetVehicleNumberPlateText(veh) or ''
  if plate ~= m.plate then
    DeleteEntity(veh)
    st.mission = nil
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Kon voertuig niet spawnen.')
    Webhook.log('suspicious', src, 'Spawn plate mismatch', { expected = m.plate, got = plate })
    return
  end

  local c = GetEntityCoords(veh)
  local dx = c.x - m.spawn.x
  local dy = c.y - m.spawn.y
  local dz = c.z - m.spawn.z
  if (dx * dx + dy * dy + dz * dz) > (35.0 * 35.0) then
    DeleteEntity(veh)
    st.mission = nil
    TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Kon voertuig niet spawnen.')
    Webhook.log('suspicious', src, 'Spawn te ver van locatie', { dist = math.sqrt(dx * dx + dy * dy + dz * dz) })
    return
  end

  SetVehicleDoorsLocked(veh, 2)
  if SetEntityAsMissionEntity then SetEntityAsMissionEntity(veh, true, true) end

  m.veh_net_id = net_id

  if Config.Keys and Config.Keys.RequireInventoryItem then
    local item = Config.Keys.ItemName
    local ok_add = exports.ox_inventory:AddItem(src, item, 1)
    if not ok_add then
      if veh and veh ~= 0 and DoesEntityExist(veh) then DeleteEntity(veh) end
      st.mission = nil
      TriggerClientEvent('sg_boost:result:takeKeyFinish', src, false, 'Kon sleutel niet geven (inventory fout).')
      Webhook.log('key_add_fail', src, 'Sleutel addItem faalde', { item = item, model = m.model, plate = m.plate })
      return
    end
    m.key_granted = true
  end

  m.phase = 'hunt'
  m.unlocked = false

  local player_radius = (Config.Hunt and Config.Hunt.PlayerRadius) or 250.0
  local police_radius = (Config.Hunt and Config.Hunt.PoliceRadius) or 350.0

  if not m.hunt_sent then
    m.hunt_sent = true
    send_police('sg_boost:sync:policeAlert', {
      type = 'hunt_area',
      title = 'Boost voertuig locatie (ongeveer)',
      plate = m.plate,
      model = m.model,
      net_id = net_id,
      center = { x = m.spawn.x, y = m.spawn.y, z = m.spawn.z },
      radius = police_radius,
      expires_ms = 300000
    })
  end

  TriggerClientEvent('sg_boost:result:huntBegin', src, true, {
    phase = 'hunt',
    plate = m.plate,
    model = m.model,
    contract = m.contract_label,
    hunt = { center = { x = m.spawn.x, y = m.spawn.y, z = m.spawn.z }, radius = player_radius }
  })
end)

RegisterNetEvent('sg_boost:request:unlock', function(token, net_id)
  local src = source
  if not can_trigger(src, 'unlock', Config.Security.EventRateLimitSeconds) then return end

  local st = ensure_state(src)
  if not st.mission then
    TriggerClientEvent('sg_boost:result:unlock', src, false, 'Geen actief contract.')
    return
  end

  local m = st.mission
  if m.phase ~= 'hunt' then
    TriggerClientEvent('sg_boost:result:unlock', src, false, 'Verkeerde stap.')
    return
  end

  if not token_ok(m, token) then
    TriggerClientEvent('sg_boost:result:unlock', src, false, 'Ongeldige sessie.')
    return
  end

  if type(net_id) ~= 'number' or net_id == 0 or net_id ~= m.veh_net_id then
    TriggerClientEvent('sg_boost:result:unlock', src, false, 'Verkeerd voertuig.')
    return
  end

  local veh = NetworkGetEntityFromNetworkId(net_id)
  if not veh or veh == 0 or not DoesEntityExist(veh) then
    TriggerClientEvent('sg_boost:result:unlock', src, false, 'Voertuig niet gevonden.')
    return
  end

  local c = GetEntityCoords(veh)
  if not within_distance(src, vec3(c.x, c.y, c.z), Config.Security.UnlockMaxDistance) then
    TriggerClientEvent('sg_boost:result:unlock', src, false, 'Je bent te ver weg.')
    return
  end

  if GetEntityModel(veh) ~= GetHashKey(m.model) then
    end_mission(src, 'Verdachte unlock (model mismatch).')
    Webhook.log('suspicious', src, 'Model mismatch', { expected = m.model })
    return
  end

  local plate = GetVehicleNumberPlateText(veh) or ''
  if plate ~= m.plate then
    end_mission(src, 'Verdachte unlock (plate mismatch).')
    Webhook.log('suspicious', src, 'Plate mismatch', { expected = m.plate, got = plate })
    return
  end

  if Config.Keys and Config.Keys.RequireInventoryItem then
    local count = exports.ox_inventory:Search(src, 'count', Config.Keys.ItemName)
    if (count or 0) < 1 then
      TriggerClientEvent('sg_boost:result:unlock', src, false, 'Je hebt de sleutel niet.')
      return
    end
    if Config.Keys.RemoveOnUnlock then
      exports.ox_inventory:RemoveItem(src, Config.Keys.ItemName, 1)
    end
  end

  SetVehicleDoorsLocked(veh, 1)
  m.unlocked = true
  m.phase = 'drive'
  m.drive_seq = (m.drive_seq or 0) + 1

  local seconds = tonumber(m.drive_seconds) or 180
  m.drive_required = seconds
  m.drive_progress = 0

  send_police('sg_boost:sync:policeAlert', {
    type = 'vehicle_unlocked',
    title = 'Boost voertuig gelockpicked',
    plate = m.plate,
    model = m.model,
    net_id = m.veh_net_id,
    coords = { x = c.x + 0.0, y = c.y + 0.0, z = c.z + 0.0 },
    expires_ms = 120000
  })

  start_drive_tick(src)
  start_tracker_tick(src)

  TriggerClientEvent('sg_boost:result:unlock', src, true, { phase = 'drive', drive_seconds = seconds })
end)

RegisterNetEvent('sg_boost:request:getDrop', function(token)
  local src = source
  if not can_trigger(src, 'get_drop', 2) then return end

  local st = player_state[src]
  if not st or not st.mission then
    TriggerClientEvent('sg_boost:result:getDrop', src, false, 'Geen actieve missie.')
    return
  end

  local m = st.mission
  if not token_ok(m, token) then
    TriggerClientEvent('sg_boost:result:getDrop', src, false, 'Ongeldige token.')
    return
  end

  if m.phase ~= 'drive' and m.phase ~= 'deliver' then
    TriggerClientEvent('sg_boost:result:getDrop', src, false, 'Niet in drive/deliver fase.')
    return
  end

  local required = tonumber(m.drive_required) or tonumber(m.drive_seconds) or 180
  local progress = tonumber(m.drive_progress) or 0
  if progress < required then
    TriggerClientEvent('sg_boost:result:getDrop', src, false, 'Rijd door om de drop-off vrij te spelen.')
    return
  end

  m.phase = 'deliver'
  TriggerClientEvent('sg_boost:result:getDrop', src, true, { drop_coords = m.drop_coords })
end)

RegisterNetEvent('sg_boost:request:deliver', function(token)
  local src = source
  if not can_trigger(src, 'deliver', Config.Security.EventRateLimitSeconds) then return end

  local st = ensure_state(src)
  if not st.mission then
    TriggerClientEvent('sg_boost:result:deliver', src, false, 'Geen actief contract.')
    return
  end

  local m = st.mission
  if m.phase ~= 'deliver' then
    TriggerClientEvent('sg_boost:result:deliver', src, false, 'Verkeerde stap.')
    return
  end

  if not token_ok(m, token) then
    TriggerClientEvent('sg_boost:result:deliver', src, false, 'Ongeldige sessie.')
    return
  end

  local drop = m.drop_coords
  if not drop then
    end_mission(src, 'Server config fout (dropoff).')
    return
  end

  if not within_distance(src, drop, Config.Security.DeliverMaxDistance) then
    TriggerClientEvent('sg_boost:result:deliver', src, false, 'Je bent te ver weg.')
    return
  end

  local ped = GetPlayerPed(src)
  local veh = GetVehiclePedIsIn(ped, false)
  if not veh or veh == 0 then
    TriggerClientEvent('sg_boost:result:deliver', src, false, 'Je zit niet in het voertuig.')
    return
  end

  local net_id = NetworkGetNetworkIdFromEntity(veh)
  if net_id ~= m.veh_net_id then
    TriggerClientEvent('sg_boost:result:deliver', src, false, 'Verkeerd voertuig.')
    return
  end

  if GetEntityModel(veh) ~= GetHashKey(m.model) then
    end_mission(src, 'Verdachte deliver (model mismatch).')
    Webhook.log('suspicious', src, 'Deliver model mismatch', { expected = m.model })
    return
  end

  local plate = GetVehicleNumberPlateText(veh) or ''
  if plate ~= m.plate then
    end_mission(src, 'Verdachte deliver (plate mismatch).')
    Webhook.log('suspicious', src, 'Deliver plate mismatch', { expected = m.plate, got = plate })
    return
  end

  local points_add = random_int(Config.Points.RewardPerContract.min, Config.Points.RewardPerContract.max)
  local points_total, milestone_payout, milestone_tiers = add_points_and_milestones(src, points_add)

  local base = random_int(Config.Reward.ContractBlackMoney.min, Config.Reward.ContractBlackMoney.max)
  local rank = compute_rank(points_total)
  local bonus = math.floor(base * (rank.bonus_pct / 100))
  local black_money_add = base + bonus

  local item = (Config.Reward and Config.Reward.BlackMoneyItem) or 'black_money'
  local ok = exports.ox_inventory:AddItem(src, item, black_money_add)
  if not ok then
    black_money_add = 0
    bonus = 0
  end

  if Config.Keys and Config.Keys.RequireInventoryItem and Config.Keys.RemoveOnDeliver then
    exports.ox_inventory:RemoveItem(src, Config.Keys.ItemName, 1)
  end

  police_clear(m.veh_net_id, m.plate)
  DeleteEntity(veh)

  st.cooldown_until = os.time() + ((Config.Cooldowns and Config.Cooldowns.AfterFinishSeconds) or 600)
  st.mission = nil

  TriggerClientEvent('sg_boost:result:deliver', src, true, {
    points_add = points_add,
    points_total = points_total,
    rank = rank.id,
    bonus_pct = rank.bonus_pct,
    black_money_base = base,
    black_money_bonus = bonus,
    black_money_add = black_money_add,
    milestone_payout = milestone_payout,
    milestone_tiers = milestone_tiers
  })

  Webhook.log('deliver', src, 'Contract afgeleverd', { plate = plate, points_add = points_add, black_money = black_money_add, rank = rank.id })
end)

CreateThread(function()
  while true do
    Wait(60000)

    local timeout = Config.Security.MissionTimeoutSeconds or 1800
    if timeout <= 0 then goto continue end

    local now = os.time()
    for src, st in pairs(player_state) do
      if st and st.mission and st.mission.started_at and (now - st.mission.started_at) > timeout then
        end_mission(src, 'Contract verlopen.')
      end
    end

    ::continue::
  end
end)
