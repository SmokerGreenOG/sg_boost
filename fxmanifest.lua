fx_version 'cerulean'
game 'gta5'

name 'sg_boost'
author 'SmokerGreenOG'
version '1.4.0'
lua54 'yes'



shared_scripts {
  'config.lua',
  'server/coords.lua'
}

client_scripts {
  'client/main.lua',
  'client/police.lua'
}

server_scripts {
  'server/webhook.lua',
  'server/storage.lua',
  'server/main.lua'
}

dependencies {
  'es_extended',
  'ox_inventory'
}
