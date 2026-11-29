@echo off
rem Started by the Start menu shortcut "Update Aerox Lite": installs the newest version, settings kept.
title Aerox Lite updater
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update.ps1" -Pause %*
