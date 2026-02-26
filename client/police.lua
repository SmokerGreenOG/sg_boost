local ESX = exports['es_extended']:getSharedObject()
local has_lation_ui = (GetResourceState('lation_ui') == 'started')

local tracker_blips = {}
local area_blips = {}
local subscribed = false

local function is_police_job(job)
  local jobs = Config.PoliceJobs or (Config.Police and Config.Police.Jobs) or { (Config.Police and Config.Police.JobName) or 'police' }
  for _, name in ipairs(jobs) do
    if job == name then return true end
  end
  return false
end

local function notify(title, msg, ntype)
  if has_lation_ui and Config.UseLationUI then
    exports.lation_ui:notify({
      title = title,
      message = msg,
      type = ntype or 'inform',
      duration = 6000
    })
    return
  end
  ESX.ShowNotification(('%s: %s'):format(title, msg))
end


local function try_tk_dispatch(coords, title, code, message)
  if not (Config.Dispatch and Config.Dispatch.Enabled and Config.Dispatch.PreferTkDispatch) then return false end
  if GetResourceState('tk_dispatch') ~= 'started' then return false end
  if not exports or not exports['tk_dispatch'] or not exports['tk_dispatch'].addCall then return false end

  exports['tk_dispatch']:addCall({
    title = title or (Config.Dispatch.Title or 'Melding'),
    code = code or (Config.Dispatch.Code or '10-00'),
    priority = Config.Dispatch.Priority or 2,
    coords = coords,
    message = message or '',
    jobs = Config.PoliceJobs or { Config.Police.JobName or 'police' },
    blip = Config.Dispatch.Blip or {
      sprite = 225,
      scale = 1.0,
      colour = 1,
      flashes = true,
      text = 'Boost'
    },
    duration = (Config.Dispatch.DurationSeconds or 60)
  })

  return true
end

local function try_subscribe()
  local data = ESX.GetPlayerData()
  if data and data.job and is_police_job(data.job.name) then
    if not subscribed then
      subscribed = true
      TriggerServerEvent('sg_boost:request:policeSubscribe')
    end
  else
    if subscribed then
      subscribed = false
      TriggerServerEvent('sg_boost:request:policeUnsubscribe')
    end
  end
end

AddEventHandler('esx:playerLoaded', function()
  SetTimeout(1000, try_subscribe)
end)

RegisterNetEvent('esx:setJob', function()
  SetTimeout(250, try_subscribe)
end)

CreateThread(function()
  Wait(2000)
  try_subscribe()
  while true do
    Wait(10000)
    try_subscribe()
  end
end)

local function create_or_update_tracker(net_id, coords, plate)
  local b = tracker_blips[net_id]
  if not b then
    b = AddBlipForCoord(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0)
    SetBlipSprite(b, Config.Police.Blip.Sprite or 225)
    SetBlipScale(b, Config.Police.Blip.Scale or 1.0)
    SetBlipAsShortRange(b, Config.Police.Blip.ShortRange == true)

    BeginTextCommandSetBlipName('STRING')
    AddTextComponentString(('BOOST %s'):format(plate or 'UNKNOWN'))
    EndTextCommandSetBlipName(b)

    tracker_blips[net_id] = b
  else
    SetBlipCoords(b, coords.x + 0.0, coords.y + 0.0, coords.z + 0.0)
  end
end

RegisterNetEvent('sg_boost:sync:policeAlert', function(payload)
  if not subscribed then return end
  if type(payload) ~= 'table' then return end

  local title = payload.title or 'Melding'
  local t = payload.type or 'info'

  do
    local c = payload.coords or payload.center
    if c and type(c) == 'table' and c.x and c.y and c.z then
      local coords = vector3(c.x + 0.0, c.y + 0.0, c.z + 0.0)
      local plate = payload.plate or ''
      local msg = plate ~= '' and ('Kenteken: %s'):format(plate) or ''
      if try_tk_dispatch(coords, title, (Config.Dispatch and Config.Dispatch.Code) or '10-60', msg) then
        return
      end
    end
  end


  if t == 'hunt_area' and payload.center and payload.radius then
    local c = payload.center
    local plate = payload.plate or 'UNKNOWN'

    local old = area_blips[plate]
    if old then
      if old.center_blip then RemoveBlip(old.center_blip) end
      if old.radius_blip then RemoveBlip(old.radius_blip) end
    end

    local center = AddBlipForCoord(c.x + 0.0, c.y + 0.0, c.z + 0.0)
    SetBlipSprite(center, 161)
    SetBlipScale(center, 1.0)
    SetBlipAsShortRange(center, false)

    BeginTextCommandSetBlipName('STRING')
    AddTextComponentString(('Boost zoekgebied %s'):format(plate))
    EndTextCommandSetBlipName(center)

    local radius = AddBlipForRadius(c.x + 0.0, c.y + 0.0, c.z + 0.0, payload.radius + 0.0)
    SetBlipAlpha(radius, 128)

    area_blips[plate] = { center_blip = center, radius_blip = radius }

    local model_label = payload.model or 'MODEL'
    local color1 = '?'
    local color2 = '?'

    if payload.net_id then
      local veh = NetworkGetEntityFromNetworkId(payload.net_id)
      if veh and veh ~= 0 and DoesEntityExist(veh) then
        local mh = GetEntityModel(veh)
        model_label = GetDisplayNameFromVehicleModel(mh)
        local c1, c2 = GetVehicleColours(veh)
        color1 = tostring(c1)
        color2 = tostring(c2)
      end
    end

    notify('Politie', ('%s | %s | %s | kleur %s/%s'):format(title, model_label, plate, color1, color2), 'warning')

    local expires = payload.expires_ms or 300000
    CreateThread(function()
      Wait(expires)
      local cur = area_blips[plate]
      if cur then
        if cur.center_blip then RemoveBlip(cur.center_blip) end
        if cur.radius_blip then RemoveBlip(cur.radius_blip) end
        area_blips[plate] = nil
      end
    end)

    return
  end

  local coords = payload.coords
  if coords and coords.x and coords.y and coords.z then
    local blip = AddBlipForCoord(coords.x + 0.0, coords.y + 0.0, coords.z + 0.0)
    SetBlipSprite(blip, 161)
    SetBlipScale(blip, 1.0)
    SetBlipAsShortRange(blip, false)

    BeginTextCommandSetBlipName('STRING')
    AddTextComponentString(title)
    EndTextCommandSetBlipName(blip)

    local expires = payload.expires_ms or 120000
    CreateThread(function()
      Wait(expires)
      RemoveBlip(blip)
    end)

    notify('Politie', title, (t == 'key_theft' and 'warning') or 'inform')
  else
    notify('Politie', title, 'inform')
  end
end)

RegisterNetEvent('sg_boost:sync:policeTracker', function(payload)
  if not subscribed then return end
  if type(payload) ~= 'table' then return end
  if not payload.net_id or not payload.coords then return end
  create_or_update_tracker(payload.net_id, payload.coords, payload.plate)
end)

RegisterNetEvent('sg_boost:sync:policeClear', function(payload)
  if not subscribed then return end
  if type(payload) ~= 'table' then return end

  if payload.net_id and tracker_blips[payload.net_id] then
    RemoveBlip(tracker_blips[payload.net_id])
    tracker_blips[payload.net_id] = nil
  end

  if payload.plate and area_blips[payload.plate] then
    local a = area_blips[payload.plate]
    if a.center_blip then RemoveBlip(a.center_blip) end
    if a.radius_blip then RemoveBlip(a.radius_blip) end
    area_blips[payload.plate] = nil
  end
end)

AddEventHandler('onResourceStop', function(res)
  if res ~= GetCurrentResourceName() then return end

  for _, b in pairs(tracker_blips) do
    RemoveBlip(b)
  end
  tracker_blips = {}

  for _, a in pairs(area_blips) do
    if a.center_blip then RemoveBlip(a.center_blip) end
    if a.radius_blip then RemoveBlip(a.radius_blip) end
  end
  area_blips = {}
end)