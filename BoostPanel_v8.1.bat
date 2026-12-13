@echo off
title Boost Panel v8.1 - H/A Team
powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0BoostPanel_v8.1.ps1"
if errorlevel 1 (
  echo.
  echo Boost Panel error. Logs: %APPDATA%\BoostPanel\logs
  pause
)
