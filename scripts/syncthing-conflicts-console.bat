@echo off
rem Text-menu version of Syncthing Conflicts, in this console window.
rem   syncthing-conflicts-console.bat -List    just list the conflicts
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0syncthing-conflicts.ps1" %*
pause
