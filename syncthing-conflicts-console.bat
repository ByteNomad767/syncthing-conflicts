@echo off
rem Same as Syncthing Conflicts.bat, but as a text menu in this window.
rem   syncthing-conflicts-console.bat -List    just list the conflicts
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0syncthing-conflicts.ps1" %*
pause
