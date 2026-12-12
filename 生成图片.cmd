@echo off
chcp 65001 >nul
set "IMAGE_PROMPT=a quiet street at dawn, warm sunlight through trees, cinematic lighting, 35mm photography, detailed"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0generate.ps1" -Prompt "%IMAGE_PROMPT%" -Count 1 -Steps 25
pause
