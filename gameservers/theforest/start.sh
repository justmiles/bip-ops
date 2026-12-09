#!/bin/bash

cd /game

# One-time migration from the old /backups/current location
if [ -d /backups/current/Multiplayer ] && [ ! -d /game/bipops/Multiplayer ]; then
  mkdir -p /game/bipops
  cp -a /backups/current/Multiplayer /game/bipops/Multiplayer
fi

wine /game/TheForestDedicatedServer.exe -batchmode -dedicated -savefolderpath /game/bipops/ -configfilepath /game/bipops/server.cfg
