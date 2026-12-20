@echo off
rem Lance la telecommande de Tux Droid (a placer dans le dossier ScayTux)
cd /d "%~dp0"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0Tux-Commande.ps1"
