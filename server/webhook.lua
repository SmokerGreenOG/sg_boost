local M = {}

M.Config = {
  Enabled = false,
  URL = '',
  Username = 'SG Boost Logs',
  FallbackConsole = false
}

local function send(url, username, embeds)
  if not url or url == '' then return end
  PerformHttpRequest(url, function() end, 'POST', json.encode({
    username = username or 'SG Logs',
    embeds = embeds or {}
  }), { ['Content-Type'] = 'application/json' })
end

function M.log(action, src, reason, extra)
  if not M.Config.Enabled then
    if M.Config.FallbackConsole then
      -- console output only when explicitly enabled
      print(('[sg_boost] %s src=%s reason=%s'):format(tostring(action), tostring(src), tostring(reason)))
    end
    return
  end

  local name = GetPlayerName(src) or 'unknown'
  local ids = {}
  for i = 0, GetNumPlayerIdentifiers(src) - 1 do
    ids[#ids + 1] = GetPlayerIdentifier(src, i)
  end

  local fields = {
    { name = 'Player', value = ('%s (%s)'):format(name, src), inline = false },
    { name = 'Reason', value = tostring(reason or '-'), inline = false }
  }

  if extra and type(extra) == 'table' then
    for k, v in pairs(extra) do
      fields[#fields + 1] = { name = tostring(k), value = tostring(v), inline = true }
    end
  end

  fields[#fields + 1] = { name = 'Identifiers', value = table.concat(ids, '\n'), inline = false }

  send(M.Config.URL, M.Config.Username, {
    {
      title = ('SG Boost: %s'):format(tostring(action)),
      description = '',
      color = 16753920,
      fields = fields,
      timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ')
    }
  })
end

return M
