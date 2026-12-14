@echo off
setlocal
cd /d "%~dp0"
node --env-file-if-exists=coach/.env coach/server.mjs
if errorlevel 1 pause
