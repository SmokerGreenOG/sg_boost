local ESX = exports['es_extended']:getSharedObject()

local has_ox_target = (GetResourceState('ox_target') == 'started')
local has_lation_ui = (GetResourceState('lation_ui') == 'started')
local has_ox_lib = (GetResourceState('ox_lib') == 'started')

local ui_open = false
local mission = nil

local start_ped = nil

local key_zone_id = nil
local drop_zone_id = nil
local unlock_added = false

local hunt_radius_blip = nil
local drop_blip = nil

local fallback = {
  key = nil,
  drop = nil
}

local cached_points = 0
local request_points

local function notify(title, msg, ntype)
  if Config.UseLationUI and has_lation_ui then
    exports.lation_ui:notify({
      title = title,
      message = msg,
      type = ntype or 'inform',
      duration = 4500
    })
    return
  end

  if has_ox_lib then
    lib.notify({
      title = title,
      description = msg,
      type = ntype or 'inform',
      duration = 4500
    })
    return
  end

  ESX.ShowNotification(('%s: %s'):format(title, msg))
end

local huidigeTekst = nil
local function setText(tekst)
  if not Config.UseLationUI or not has_lation_ui then return end
  if tekst == huidigeTekst then return end
  huidigeTekst = tekst
  if tekst and tekst ~= '' then
    exports.lation_ui:showText({ description = tekst, position = 'right-center' })
  else
    exports.lation_ui:hideText()
  end
end

local function update_status(tekst)
  setText(tekst)
end

local hide_seq = 0
local function scheduleHideText(ms)
  if not Config.UseLationUI or not has_lation_ui then return end
  hide_seq = hide_seq + 1
  local seq = hide_seq
  SetTimeout(ms or 6500, function()
    if seq ~= hide_seq then return end
    if mission ~= nil then return end
    setText(nil)
  end)
end

local function progress_action(seconds, animDict, animClip, label)
  local duration = math.floor((tonumber(seconds) or 0) * 1000)
  if duration <= 0 then return true end

  local dict = animDict or 'anim@amb@clubhouse@tutorial@bkr_tut_ig3@'
  local clip = animClip or 'machinic_loop_mechandplayer'
  local text = label or 'Bezig...'

  if Config.UseLationUI and has_lation_ui then
    local ok = exports.lation_ui:progressBar({
      duration = duration,
      label = text,
      useWhileDead = false,
      canCancel = true,
      disable = { car = true, move = true, combat = true },
      anim = { dict = dict, clip = clip }
    })
    return ok == true
  end

  if has_ox_lib and lib.progressBar then
    local ok = lib.progressBar({
      duration = duration,
      label = text,
      useWhileDead = false,
      canCancel = true,
      disable = { car = true, move = true, combat = true },
      anim = { dict = dict, clip = clip }
    })
    return ok == true
  end

  -- Fallback (non-cancel): play anim + wait
  local ped = PlayerPedId()
  if ped ~= 0 then
    RequestAnimDict(dict)
    local waited = 0
    while not HasAnimDictLoaded(dict) and waited < 1500 do
      Wait(50)
      waited = waited + 50
    end
    if HasAnimDictLoaded(dict) then
      TaskPlayAnim(ped, dict, clip, 1.0, 1.0, duration, 49, 0.0, false, false, false)
    end
  end
  Wait(duration)
  if ped ~= 0 then
    ClearPedTasks(ped)
  end
  return true
end

local function openMenu()
  if not (Config.UseLationUI and has_lation_ui) then
    TriggerServerEvent('sg_boost:request:start')
    return
  end

  local options = {}

  options[#options + 1] = {
    title = 'Start boost',
    description = cached_points > 0 and ('Huidige punten: %d'):format(cached_points) or nil,
    icon = 'fas fa-car',
    onSelect = function()
      TriggerServerEvent('sg_boost:request:start')
    end
  }

  if mission and mission.token then
    options[#options + 1] = {
      title = 'Annuleer boost',
      icon = 'fas fa-ban',
      onSelect = function()
        TriggerServerEvent('sg_boost:request:cancel', mission.token)
      end
    }
  end

  options[#options + 1] = {
    title = 'Mijn boost punten',
    description = 'Bekijk je huidige punten en rank',
    icon = 'fas fa-star',
    onSelect = function()
      request_points(false, nil)
    end
  }

  exports.lation_ui:registerMenu({
    id = 'sg_boost_menu',
    title = 'Boost',
    options = options
  })
  exports.lation_ui:showMenu('sg_boost_menu')
end

local pending_points_cb = nil
local pending_points_silent = true

request_points = function(silent, cb)
  if pending_points_cb then return end
  pending_points_silent = silent == true
  pending_points_cb = cb
  TriggerServerEvent('sg_boost:request:getPoints')

  SetTimeout(2500, function()
    if pending_points_cb then
      pending_points_cb = nil
      if not pending_points_silent then
        notify('Boost', 'Kon punten niet ophalen.', 'error')
      end
    end
  end)
end

RegisterNetEvent('sg_boost:result:getPoints', function(data)
  if type(data) ~= 'table' then return end
  cached_points = tonumber(data.points) or 0
  local rank = data.rank

  if not pending_points_silent then
    local msg = ('Je hebt %d boost punten.'):format(cached_points)
    if rank and rank ~= '' then
      msg = msg .. (' Rank: %s.'):format(rank)
    end
    notify('Boost', msg, 'inform')
  end

  local cb = pending_points_cb
  pending_points_cb = nil
  if cb then cb(cached_points, rank) end
end)

local function ensure_points(cb)
  request_points(true, cb)
end

local function clear_zone(id)
  if id and has_ox_target then
    exports.ox_target:removeZone(id)
  end
end

local function clear_drop_blip()
  if drop_blip then
    RemoveBlip(drop_blip)
    drop_blip = nil
  end
end

local function clear_hunt_blips()
  clear_drop_blip()
  if hunt_radius_blip then
    RemoveBlip(hunt_radius_blip)
    hunt_radius_blip = nil
  end
end

local function set_drop_blip(coords)
  clear_drop_blip()
  if not coords then return end
  drop_blip = AddBlipForCoord(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0)
  SetBlipSprite(drop_blip, 1)
  SetBlipScale(drop_blip, 0.9)
  SetBlipColour(drop_blip, 5)
  SetBlipRoute(drop_blip, true)
  SetBlipRouteColour(drop_blip, 5)
  SetBlipAsShortRange(drop_blip, false)
  BeginTextCommandSetBlipName('STRING')
  AddTextComponentString('Drop-off')
  EndTextCommandSetBlipName(drop_blip)
end

local function clear_unlock_target()
  if unlock_added and has_ox_target then
    exports.ox_target:removeGlobalVehicle('sg_boost_unlock')
    unlock_added = false
  end
end

local function clear_all_mission_zones()
  clear_zone(key_zone_id)
  clear_zone(drop_zone_id)
  clear_unlock_target()
  clear_hunt_blips()

  key_zone_id = nil
  drop_zone_id = nil

  fallback.key = nil
  fallback.drop = nil
end

local function set_hunt_area(hunt)
  clear_hunt_blips()
  if not hunt or type(hunt) ~= 'table' then return end
  if not hunt.center or not hunt.radius then return end

  local c = hunt.center
  local r = tonumber(hunt.radius) or 0.0
  if r <= 0.0 then return end

  hunt_radius_blip = AddBlipForRadius(c.x + 0.0, c.y + 0.0, c.z + 0.0, r + 0.0)
  SetBlipAlpha(hunt_radius_blip, 120)
  SetBlipHighDetail(hunt_radius_blip, true)
end

local function spawn_ped()
  local model = joaat(Config.StartPed.Model)
  RequestModel(model)
  local waited = 0
  while not HasModelLoaded(model) and waited < 2000 do
    Wait(50)
    waited = waited + 50
  end
  if not HasModelLoaded(model) then
    notify('Boost', 'Kon NPC model niet laden.', 'error')
    return
  end

  local c = Config.StartPed.Coords
  start_ped = CreatePed(0, model, c.x, c.y, c.z - 1.0, Config.StartPed.Heading, false, true)
  if not start_ped or start_ped == 0 then return end

  FreezeEntityPosition(start_ped, true)
  SetEntityInvincible(start_ped, true)
  SetBlockingOfNonTemporaryEvents(start_ped, true)
end

local function add_start_target()
  if not start_ped or start_ped == 0 then return end
  if Config.Target.PreferOxTarget and has_ox_target then
    exports.ox_target:addLocalEntity(start_ped, {
      {
        name = 'sg_boost_start',
        icon = 'fa-solid fa-car',
        label = 'Boost contract',
        onSelect = function()
          ensure_points(function() openMenu() end)
        end
      }
    })
  end
end

local function add_key_zone(key_coords)
  clear_zone(key_zone_id)
  key_zone_id = nil

  if Config.Target.PreferOxTarget and has_ox_target then
    key_zone_id = exports.ox_target:addSphereZone({
      coords = vec3(key_coords.x, key_coords.y, key_coords.z + 0.15),
      radius = 3.5,
      debug = false,
      options = {
        {
          name = 'sg_boost_key',
          icon = 'fa-solid fa-key',
          label = 'Steel sleutel',
          distance = 2.0,
          canInteract = function()
            return mission ~= nil and mission.phase == 'key' and not mission.busy
          end,
          onSelect = function()
            if not mission or mission.phase ~= 'key' then return end
            if mission.busy then return end
            mission.busy = true
            TriggerServerEvent('sg_boost:request:takeKeyBegin', mission.token)
            SetTimeout(1200, function()
              if mission then mission.busy = false end
            end)
          end
        }
      }
    })
    return
  end

  fallback.key = vec3(key_coords.x, key_coords.y, key_coords.z)
end

local function add_unlock_target()
  if not (Config.Target.PreferOxTarget and has_ox_target) then return end
  clear_unlock_target()

  exports.ox_target:addGlobalVehicle({
    {
      name = 'sg_boost_unlock',
      icon = 'fa-solid fa-screwdriver-wrench',
      label = 'Lockpick (unlock)',
      distance = 2.5,
      canInteract = function(entity)
        if not mission then return false end
        if mission.phase ~= 'hunt' then return false end
        if mission.unlocked then return false end
        local plate = GetVehicleNumberPlateText(entity) or ''
        return plate == (mission.plate or '')
      end,
      onSelect = function(data)
        if not mission or mission.phase ~= 'hunt' then return end
        if mission.unlocked then return end
        local entity = data and data.entity or nil
        if not entity or entity == 0 then return end

        local veh_net_id = NetworkGetNetworkIdFromEntity(entity)

        local lockpick_s = (Config.Durations and Config.Durations.LockpickSeconds) or 8
        local done = progress_action(lockpick_s, 'anim@amb@clubhouse@tutorial@bkr_tut_ig3@', 'machinic_loop_mechandplayer', 'Lockpicken...')
        if not done then
          notify('Boost', 'Geannuleerd.', 'warning')
          return
        end

        TriggerServerEvent('sg_boost:request:unlock', mission.token, veh_net_id)
      end
    }
  })

  unlock_added = true
end

local function add_drop_zone(drop_coords)
  clear_zone(drop_zone_id)
  drop_zone_id = nil

  if Config.Target.PreferOxTarget and has_ox_target then
    drop_zone_id = exports.ox_target:addSphereZone({
      coords = vec3(drop_coords.x, drop_coords.y, drop_coords.z),
      radius = 5.0,
      debug = false,
      options = {
        {
          name = 'sg_boost_deliver',
          icon = 'fa-solid fa-flag-checkered',
          label = 'Lever voertuig af',
          canInteract = function()
            return mission and mission.phase == 'deliver'
          end,
          onSelect = function()
            if not mission then return end
            TriggerServerEvent('sg_boost:request:deliver', mission.token, mission._net_id_unused)
          end
        }
      }
    })
    return
  end

  fallback.drop = vec3(drop_coords.x, drop_coords.y, drop_coords.z)
end

-- FIX: fallback phase switch als unlock event niet aankomt maar speler zit wél in het juiste voertuig
local function force_drive_if_in_target_vehicle()
  if not mission then return end
  if mission.phase ~= 'hunt' then return end
  if mission.unlocked then return end

  local ped = PlayerPedId()
  if ped == 0 then return end
  if not IsPedInAnyVehicle(ped, false) then return end

  local veh = GetVehiclePedIsIn(ped, false)
  if not veh or veh == 0 then return end

  local plate = GetVehicleNumberPlateText(veh) or ''
  if plate ~= (mission.plate or '') then return end

  -- force lokale state zodat UI + vervolgevents (drop) niet blijven blokkeren
  mission.unlocked = true
  mission.phase = 'drive'
  clear_unlock_target()
  clear_hunt_blips()

  local seconds = (mission.drive_required) or (Config.Durations and Config.Durations.DriveSeconds) or 180
  mission.drive_required = seconds
  mission.drive_remaining = mission.drive_remaining or seconds

  update_status(('Unlocked! Rijd %ds rond voordat je de drop-off krijgt. (Blijf rijden)'):format(mission.drive_remaining))
end

-- RESULTS

RegisterNetEvent('sg_boost:result:start', function(ok, data_or_msg)
  ensure_points()

  if not ok then
    update_status(tostring(data_or_msg or 'Fout'))
    scheduleHideText(6500)
    notify('Boost', tostring(data_or_msg or 'Fout'), 'error')
    return
  end

  clear_all_mission_zones()

  mission = {
    token = data_or_msg.token,
    phase = data_or_msg.phase,
    model = data_or_msg.model,
    plate = data_or_msg.plate,
    key_coords = data_or_msg.key_coords,
    unlocked = false,
    drop_coords = nil,
    busy = false
  }

  update_status(('Stap 1/3: steel de sleutel. (kenteken %s)'):format(mission.plate))
  notify('Boost', 'Ga naar de sleutel-locatie.', 'inform')

  if mission.key_coords then
    SetNewWaypoint(mission.key_coords.x + 0.0, mission.key_coords.y + 0.0)
    add_key_zone(mission.key_coords)
  end
end)

RegisterNetEvent('sg_boost:result:takeKeyBegin', function(ok, data_or_msg)
  ensure_points()

  if not ok then
    update_status(tostring(data_or_msg or 'Fout'))
    notify('Boost', tostring(data_or_msg or 'Fout'), 'error')
    return
  end

  if not mission or mission.phase ~= 'key' then return end

  local seconds = (data_or_msg.seconds or 15)
  local action = data_or_msg.action

  local done = progress_action(seconds, 'anim@heists@keycard@', 'exit', ('Sleutel pakken... (%ds)'):format(seconds))
  if not done then
    notify('Boost', 'Geannuleerd.', 'warning')
    return
  end

  TriggerServerEvent('sg_boost:request:takeKeyFinish', mission.token, action)
end)


RegisterNetEvent('sg_boost:result:takeKeyFinish', function(ok, data_or_msg)
  ensure_points()

  if ok then return end -- success path uses huntBegin

  -- Server-side error after key steal (e.g. spawn failed). Client previously had no handler and would appear stuck.
  update_status(tostring(data_or_msg or 'Fout'))
  notify('Boost', tostring(data_or_msg or 'Fout'), 'error')

  -- Clear local mission state to match server abort.
  mission = nil
  clear_all_mission_zones()
  scheduleHideText(6500)
end)

RegisterNetEvent('sg_boost:result:huntBegin', function(ok, data_or_msg)
  if not ok then
    ensure_points()
    update_status(tostring(data_or_msg or 'Fout'))
    notify('Boost', tostring(data_or_msg or 'Fout'), 'error')
    return
  end

  if not mission then return end

  -- we are done with the key step
  clear_zone(key_zone_id)
  key_zone_id = nil
  fallback.key = nil

  mission.phase = 'hunt'
  mission.plate = data_or_msg.plate
  mission.model = data_or_msg.model
  mission.contract = data_or_msg.contract
  mission.unlocked = false

  set_hunt_area(data_or_msg.hunt)
  add_unlock_target()

  update_status('Zoek het voertuig in het zoekgebied.')
  notify('Boost', ('Voertuig: %s (%s)'):format(tostring(mission.model), tostring(mission.plate)), 'inform')
end)

RegisterNetEvent('sg_boost:result:unlock', function(ok, data_or_msg)
  if not ok then
    ensure_points()
    update_status(tostring(data_or_msg or 'Fout'))
    notify('Boost', tostring(data_or_msg or 'Fout'), 'error')
    return
  end

  if not mission then return end

  mission.unlocked = true
  mission.phase = 'drive'
  clear_unlock_target()

  local seconds = tonumber(data_or_msg and data_or_msg.drive_seconds) or 180
  mission.drive_required = seconds
  mission.drive_remaining = seconds

  ensure_points()
  update_status(('Unlocked! Rijd %ds rond voordat je de drop-off krijgt. (Blijf rijden)'):format(seconds))
  notify('Boost', ('Unlocked! Rijd %ds rond (als je stopt reset de timer).'):format(seconds), 'success')
end)

RegisterNetEvent('sg_boost:sync:driveRemaining', function(remaining, required)
  if not mission then return end

  -- FIX: als client nog in 'hunt' hangt maar server stuurt driveRemaining, switch lokaal door
  if mission.phase ~= 'drive' then
    force_drive_if_in_target_vehicle()
    if mission.phase ~= 'drive' then return end
  end

  local r = tonumber(remaining)
  local req = tonumber(required) or mission.drive_required or 0
  if not r or r < 0 then return end

  mission.drive_required = req
  mission.drive_remaining = r

  update_status(('Unlocked! Rijd nog %ds rond voordat je de drop-off krijgt. (Blijf rijden)'):format(r))
end)

RegisterNetEvent('sg_boost:result:getDrop', function(ok, data_or_msg)
  if not ok then
    if type(data_or_msg) == 'string' and data_or_msg ~= '' then
      update_status(tostring(data_or_msg))
      notify('Boost', tostring(data_or_msg), 'inform')
    end
    return
  end

  if not mission then return end

  -- FIX: accepteer drop ook als client nog in 'hunt' hangt (maar speler zit al in juiste auto)
  if mission.phase ~= 'drive' then
    force_drive_if_in_target_vehicle()
  end

  mission.phase = 'deliver'
  mission.drop_coords = data_or_msg.drop_coords

  ensure_points()
  update_status('Stap 3/3: lever af bij drop-off.')
  notify('Boost', 'Drop-off ontvangen. Rij naar de drop-off.', 'inform')

  if mission.drop_coords then
    SetNewWaypoint(mission.drop_coords.x + 0.0, mission.drop_coords.y + 0.0)
    set_drop_blip(mission.drop_coords)
    add_drop_zone(mission.drop_coords)
  end
end)

RegisterNetEvent('sg_boost:result:dropoff', function(ok, data_or_msg)
  if not ok then
    ensure_points()
    update_status(tostring(data_or_msg or 'Fout'))
    notify('Boost', tostring(data_or_msg or 'Fout'), 'error')
    return
  end

  if not mission then return end
  mission.phase = 'deliver'
  clear_hunt_blips()
  set_drop_blip(data_or_msg.drop)
  add_drop_zone(data_or_msg.drop)
  update_status('Breng het voertuig naar de eindlocatie.')
end)

RegisterNetEvent('sg_boost:result:deliver', function(ok, data_or_msg)
  if not ok then
    ensure_points()
    update_status(tostring(data_or_msg or 'Fout'))
    notify('Boost', tostring(data_or_msg or 'Fout'), 'error')
    return
  end

  local points_add = data_or_msg.points_add or 0
  local points_total = data_or_msg.points_total or 0
  local payout = data_or_msg.milestone_payout or 0
  local black_money_add = data_or_msg.black_money_add or 0

  mission = nil
  clear_all_mission_zones()

  ensure_points()
  cached_points = tonumber(points_total) or cached_points

  local total_black = (tonumber(black_money_add) or 0) + (tonumber(payout) or 0)

  if total_black > 0 then
    update_status(('Afgeleverd! +%d punten. +%d zwart geld.'):format(points_add, total_black))
    scheduleHideText(6500)
    notify('Boost', ('Afgeleverd! +%d punten en +%d zwart geld.'):format(points_add, total_black), 'success')
  else
    update_status(('Afgeleverd! +%d punten.'):format(points_add))
    scheduleHideText(6500)
    notify('Boost', ('Afgeleverd! +%d punten.'):format(points_add), 'success')
  end
end)



RegisterNetEvent('sg_boost:request:spawnVehicle', function(data)
  -- Client-side spawn (server may not support CreateVehicle without OneSync).
  if type(data) ~= 'table' then return end
  if not mission or type(mission.token) ~= 'string' or data.token ~= mission.token then
    return
  end

  local model = tostring(data.model or '')
  local plate = tostring(data.plate or '')
  local sp = data.spawn

  if model == '' or plate == '' or type(sp) ~= 'table' then
    TriggerServerEvent('sg_boost:result:spawnVehicle', data.token, data.action, false, 0)
    return
  end

  local hash = joaat(model)
  if not IsModelInCdimage(hash) or not IsModelAVehicle(hash) then
    TriggerServerEvent('sg_boost:result:spawnVehicle', data.token, data.action, false, 0)
    return
  end

  RequestModel(hash)
  local started = GetGameTimer()
  while not HasModelLoaded(hash) do
    Wait(25)
    if (GetGameTimer() - started) > 5000 then
      TriggerServerEvent('sg_boost:result:spawnVehicle', data.token, data.action, false, 0)
      return
    end
  end

  local x = tonumber(sp.x) or 0.0
  local y = tonumber(sp.y) or 0.0
  local z = tonumber(sp.z) or 0.0
  local w = tonumber(sp.w) or 0.0

  -- Create as a networked mission entity so the server can resolve the net id.
  local veh = CreateVehicle(hash, x, y, z, w, true, true)
  if not veh or veh == 0 or not DoesEntityExist(veh) then
    SetModelAsNoLongerNeeded(hash)
    TriggerServerEvent('sg_boost:result:spawnVehicle', data.token, data.action, false, 0)
    return
  end

  SetVehicleNumberPlateText(veh, plate)
  SetVehicleDoorsLocked(veh, 2)
  SetEntityAsMissionEntity(veh, true, true)
  SetVehicleHasBeenOwnedByPlayer(veh, true)
  SetVehicleOnGroundProperly(veh)
  SetModelAsNoLongerNeeded(hash)

  -- Ensure it is registered as networked and the net id is available.
  NetworkRegisterEntityAsNetworked(veh)
  local netId = 0
  local t0 = GetGameTimer()
  while netId == 0 and (GetGameTimer() - t0) < 1500 do
    netId = NetworkGetNetworkIdFromEntity(veh)
    if netId == 0 then Wait(25) end
  end
  if not netId or netId == 0 then
    DeleteEntity(veh)
    TriggerServerEvent('sg_boost:result:spawnVehicle', data.token, data.action, false, 0)
    return
  end

  SetNetworkIdExistsOnAllMachines(netId, true)
  SetNetworkIdCanMigrate(netId, true)

  TriggerServerEvent('sg_boost:result:spawnVehicle', data.token, data.action, true, netId)
end)


RegisterNetEvent('sg_boost:result:abort', function(_, reason)
  mission = nil
  clear_all_mission_zones()
  ensure_points()
  update_status(tostring(reason or 'Contract beëindigd.'))
  scheduleHideText(6500)
  notify('Boost', tostring(reason or 'Contract beëindigd.'), 'error')
end)



-- drop-off marker (visual)
CreateThread(function()
  local markerType = (Config.Dropoff and Config.Dropoff.MarkerType) or 1
  local scale = (Config.Dropoff and Config.Dropoff.MarkerScale) or 1.2
  while true do
    local sleep = 1000
    if mission and mission.phase == 'deliver' and mission.drop_coords then
      local p = PlayerPedId()
      local pc = GetEntityCoords(p)
      local dc = vector3(mission.drop_coords.x + 0.0, mission.drop_coords.y + 0.0, mission.drop_coords.z + 0.0)
      local dist = #(pc - dc)
      if dist < 80.0 then
        sleep = 0
        -- marker
        DrawMarker(markerType,
          dc.x, dc.y, dc.z - 1.0,
          0.0, 0.0, 0.0,
          0.0, 0.0, 0.0,
          scale, scale, scale,
          255, 0, 255, 170,
          false, false, 2, false, nil, nil, false
        )
      else
        sleep = 500
      end
    end
    Wait(sleep)
  end
end)

-- FIX: lichte watchdog (500ms) om vastzitten in hunt na unlock te voorkomen
CreateThread(function()
  while true do
    local sleep = 1000
    if mission and mission.phase == 'hunt' and not mission.unlocked then
      sleep = 500
      force_drive_if_in_target_vehicle()
    end
    Wait(sleep)
  end
end)

AddEventHandler('onResourceStop', function(res)
  if res ~= GetCurrentResourceName() then return end
  clear_all_mission_zones()
  setText(nil)
  if start_ped and start_ped ~= 0 then
    DeleteEntity(start_ped)
  end
end)

CreateThread(function()
  spawn_ped()
  add_start_target()
end)

-- Fallback interaction loop (no ox_target)
CreateThread(function()
  if GetResourceState('ox_target') == 'started' then return end

  while true do
    Wait(500)

    local ped = PlayerPedId()
    if ped == 0 then goto continue end

    local p = GetEntityCoords(ped)

    if not mission then
      local c = Config.StartPed.Coords
      local dx = p.x - c.x
      local dy = p.y - c.y
      local dz = p.z - c.z
      if (dx*dx + dy*dy + dz*dz) <= 4.0 then
        ESX.ShowHelpNotification('Druk op ~INPUT_CONTEXT~ voor een boost contract')
        if IsControlJustPressed(0, 38) then
          TriggerServerEvent('sg_boost:request:start')
        end
      end
      goto continue
    end

    if mission.phase == 'key' and fallback.key then
      local c = fallback.key
      local dx = p.x - c.x
      local dy = p.y - c.y
      local dz = p.z - c.z
      if (dx*dx + dy*dy + dz*dz) <= 9.0 then
        ESX.ShowHelpNotification('Druk op ~INPUT_CONTEXT~ om de sleutel te stelen')
        if IsControlJustPressed(0, 38) then
          TriggerServerEvent('sg_boost:request:takeKeyBegin', mission.token)
        end
      end
      goto continue
    end

    if mission.phase == 'deliver' and fallback.drop then
      local c = fallback.drop
      local dx = p.x - c.x
      local dy = p.y - c.y
      local dz = p.z - c.z
      if (dx*dx + dy*dy + dz*dz) <= 25.0 then
        ESX.ShowHelpNotification('Druk op ~INPUT_CONTEXT~ om af te leveren')
        if IsControlJustPressed(0, 38) then
          TriggerServerEvent('sg_boost:request:deliver', mission.token, mission._net_id_unused)
        end
      end
    end

    ::continue::
  end
end)