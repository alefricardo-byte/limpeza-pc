@echo off
chcp 65001 >nul
title Remover LimpezaPC
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\uninstall.ps1" %*
echo.
pause
