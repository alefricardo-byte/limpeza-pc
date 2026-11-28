@echo off
chcp 65001 >nul
title Instalar LimpezaPC
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\install.ps1" %*
echo.
pause
