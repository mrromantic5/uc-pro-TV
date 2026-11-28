@echo off
cd /d "%~dp0"
where npm >nul 2>nul && (start "" http://localhost:5173 & npm run dev) || (echo Node.js / npm is required. Run "npm install" then "npm run dev". & pause)
