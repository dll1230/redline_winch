fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'redline_winch'
author 'Redline Dev'
description 'Free winch system (standalone, QBCore, ESX): place a winch anywhere on your car, pull the cable out, hook cars or trees, and reel in with a remote'
version '1.0.0'

shared_script 'config.lua'

client_script 'client/main.lua'
server_scripts {
    'server/bridge.lua',
    'server/main.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
}
