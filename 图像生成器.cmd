@echo off
chcp 65001 >nul
start "" powershell -STA -NoProfile -ExecutionPolicy Bypass -File "%~dp0ImageGen.ps1"
