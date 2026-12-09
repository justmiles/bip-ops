#!/bin/bash

cd /game

# One-time migration from the old /backups/current location
if [ -d /backups/current/Saves ] && [ ! -d /game/bipops/Saves ]; then
  mkdir -p /game/bipops
  cp -a /backups/current/Saves /game/bipops/Saves
fi

echo "1326470" > steam_appid.txt

export SteamAppId=1326470
export SteamGameId=1326470

wine /game/SonsOfTheForestDS.exe -userdatapath /game/bipops/

