@echo off
chcp 65001 > nul
title Installation de Tux Droid
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Installer-Tux.ps1"
echo.
pause
