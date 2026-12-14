@echo off
setlocal
cd /d "%~dp0"
echo Open http://127.0.0.1:8790/ after startup
node --env-file-if-exists=coach/.env demo/server.mjs
if errorlevel 1 pause
