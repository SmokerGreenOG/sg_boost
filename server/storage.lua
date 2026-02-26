local Storage = {}

local provider = (Config.Storage and Config.Storage.Provider) or 'json'
provider = string.lower(provider)

local function ensure_sql()
  if GetResourceState('oxmysql') == 'started' and MySQL and MySQL.scalar and MySQL.scalar.await then
    return true
  end
  return false
end

function Storage.is_sql()
  return provider == 'sql'
end

function Storage.assert_ready()
  if provider == 'sql' and not ensure_sql() then
    error('[sg_boost] Config.Storage.Provider=sql vereist oxmysql met MySQL.*.await APIs.')
  end
end

function Storage.load_all_json()
  local file = (Config.Storage and Config.Storage.JsonFile) or ((Config.Points and Config.Points.DataFile) or 'data/points.json')
  local raw = LoadResourceFile(GetCurrentResourceName(), file)
  if not raw or raw == '' then
    return {}
  end
  local ok, parsed = pcall(function()
    return json.decode(raw)
  end)
  if ok and type(parsed) == 'table' then
    return parsed
  end
  return {}
end

function Storage.save_all_json(data)
  local file = (Config.Storage and Config.Storage.JsonFile) or ((Config.Points and Config.Points.DataFile) or 'data/points.json')
  SaveResourceFile(GetCurrentResourceName(), file, json.encode(data), -1)
end

function Storage.fetch_sql_row(license)
  local row = MySQL.single.await('SELECT points, paid_tiers FROM sg_boost_points WHERE license = ?', { license })
  if row and type(row) == 'table' then
    return { points = tonumber(row.points) or 0, paid_tiers = tonumber(row.paid_tiers) or 0 }
  end
  return nil
end

function Storage.upsert_sql_row(license, points, paid_tiers)
  MySQL.update.await([[
    INSERT INTO sg_boost_points (license, points, paid_tiers)
    VALUES (?, ?, ?)
    ON DUPLICATE KEY UPDATE points = VALUES(points), paid_tiers = VALUES(paid_tiers)
  ]], { license, points, paid_tiers })
end

return Storage
