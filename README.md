# Syncthing Conflicts

A small Windows tool to find [Syncthing](https://syncthing.net/) sync conflicts and choose which copy to keep, side by side, like the conflict view older Syncthing versions had.

![Screenshot: a conflict shown side by side](docs/screenshot.png)

When two devices change the same file before they sync, Syncthing keeps one version under the normal name and saves the other next to it as

```
name.sync-conflict-YYYYMMDD-HHMMSS-DEVICEID.ext
```

These files pile up quietly. This tool finds them in every folder Syncthing shares and shows both copies next to each other, so you can decide.

## Features

- **Finds every conflict** in all the folders listed in your Syncthing config, grouped by folder, with the size of each conflict copy and the total space they take. A centered "Scanning…" box shows progress while it looks.
- **Side-by-side comparison** for each conflict:
  - size and modified time, with the newer and bigger copy marked;
  - **which device made each edit**: for the original, the device that last changed it (asked from Syncthing); for the conflict copy, the device whose edit lost (from the file name);
  - when the conflict happened, and which devices have the file;
  - text files shown side by side, with lines found in only one copy highlighted;
  - pictures shown as pictures;
  - whether the two copies are byte-for-byte **identical** (files up to 256 MB).
- **Three choices**:
  - **Keep original**: the conflict copy goes to the Recycle Bin.
  - **Keep conflict copy**: it replaces the original, and the old original goes to the Recycle Bin.
  - **Keep both**: the conflict copy gets a normal name, e.g. `report (conflict 2026-12-01 0930 from Laptop).docx`.
- **Several at once**: select many with Ctrl+click or Shift+click (or filter first, e.g. `Tor Browser`) and resolve them together.
- **Frees the space.** The copy you don't keep goes to the **Recycle Bin**, so you can still restore it until you empty the bin. The status bar shows how much space you've freed. If a file is too big for the Recycle Bin (or its drive has none), Windows asks before deleting it permanently; say No and nothing changes. Every action is logged in `%LOCALAPPDATA%\SyncthingConflicts\actions.log`.
  Prefer a safety copy instead? Start it with `-BackupRoot D:\somewhere`, and unwanted copies are moved to a dated folder there.
- **Doesn't touch Syncthing's settings.** It reads your config, and after each change asks Syncthing to rescan just that folder so the change syncs right away.

## Requirements

- Windows 10 or 11 (uses the built-in Windows PowerShell 5.1; nothing to install).
- Syncthing running on the same PC. It reads `%LOCALAPPDATA%\Syncthing\config.xml`, the default location on Windows, including Syncthing started by SyncTrayzor or Syncthing Tray if they use that folder. If Syncthing isn't running, the tool still finds and resolves conflicts; it just can't show who last edited the original.

## Install and run

1. Go to [**Releases**](../../releases/latest) and download **`SyncthingConflicts-vX.Y.Z.zip`**.
2. Unzip it anywhere (for example `C:\Tools\SyncthingConflicts`).
3. Double-click **`Syncthing Conflicts.exe`**.

The first time, Windows may show **"Windows protected your PC"**. That's SmartScreen, which warns about any new program that isn't code-signed. Click **More info → Run anyway**. The EXE is only a small launcher: it starts `scripts\syncthing-conflicts-gui.ps1` with Windows' own PowerShell, and its source is in [`launcher/Launcher.cs`](launcher/Launcher.cs). Keep it next to the `scripts` folder.

### What's in the folder

```
Syncthing Conflicts.exe       the program (a launcher for the scripts)
scripts\                      the actual tool, plain PowerShell you can read
  syncthing-conflicts-gui.ps1     the window
  syncthing-conflicts.ps1         scanning/resolving, plus a text menu
  syncthing-conflicts-console.bat starts the text menu
launcher\                     source for the EXE and its icon (build.ps1 rebuilds it)
```

### Text version

`scripts\syncthing-conflicts-console.bat` gives the same features as a menu in a console window. From PowerShell:

```powershell
.\scripts\syncthing-conflicts.ps1 -List                                  # just list conflicts
.\scripts\syncthing-conflicts.ps1 -Path "<conflict file>" -Keep Original  # or Conflict / Both
```

### Options

These work with the EXE and with both scripts:

| Option | What it does |
| --- | --- |
| `-ConfigPath X:\path\config.xml` | Syncthing config in a non-default place (portable installs). |
| `-BackupRoot D:\somewhere` | Move the copies you don't keep to a dated folder there instead of the Recycle Bin. |
| `-ScanPath D:\some\folder` | Look in one folder instead of your Syncthing folders (handy for trying it out). |

To always use an option, make a shortcut to `Syncthing Conflicts.exe` and add the option after the path in the shortcut's **Target**, e.g. `"C:\Tools\SyncthingConflicts\Syncthing Conflicts.exe" -ConfigPath "D:\Syncthing\config.xml"`.

## Try it safely first

Make a test folder with a fake conflict and point the tool at it:

```powershell
mkdir C:\conflict-test
"old" | Set-Content C:\conflict-test\note.txt
"new" | Set-Content C:\conflict-test\note.sync-conflict-20260101-120000-ABCDEFG.txt
& ".\Syncthing Conflicts.exe" -ScanPath C:\conflict-test
```

## Building the EXE yourself

The launcher is built with the C# compiler that comes with Windows, so nothing needs installing:

```powershell
.\launcher\build.ps1        # writes "Syncthing Conflicts.exe"
.\launcher\make-icon.ps1    # (optional) redraws launcher\app.ico
```
## Notes

- Receive-encrypted ("untrusted") folders are skipped: they only hold encrypted data.
- `.stversions` folders (Syncthing's file versioning) are skipped.
- Executable files (`.exe`, `.dll`, `.bat`, …) can't be opened from the tool, so nothing runs by accident; use **Show in Explorer** instead.

Not affiliated with or endorsed by the Syncthing project.

## License

[MIT](LICENSE)
