@echo off
rem Double-click: window that shows Syncthing conflicts side by side and lets you pick which copy to keep.
rem The copy you don't keep goes to X:\SyncthingConflictBackup\<date>\ on the same drive (nothing is deleted).
start "" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0syncthing-conflicts-gui.ps1" %*
