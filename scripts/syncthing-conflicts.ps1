<#
  Find Syncthing sync conflicts and choose which copy to keep.

  Syncthing keeps both copies when two
  devices change the same file: the original name, plus
      name.sync-conflict-YYYYMMDD-HHMMSS-DEVICEID.ext
  This script lists those, shows both copies side by side (size, modified
  time, the device that made the conflict copy, whether the contents are the
  same) and lets you pick:
      [O] keep the Original    - the conflict copy goes to the Recycle Bin
      [C] keep the Conflict    - the original goes to the Recycle Bin and the
                                 conflict copy takes the original's name
      [B] keep Both            - the conflict copy is renamed to a normal name,
                                 e.g. "report (conflict 2026-12-01 0930 from Laptop).docx"

  The copy you don't keep goes to the Recycle Bin, so you get the space back
  when you empty it (and can restore from it until then). If a file is too big
  for the Recycle Bin, Windows asks before deleting it permanently; say No
  and nothing changes. Every action is logged in
      %LOCALAPPDATA%\SyncthingConflicts\actions.log
  With -BackupRoot the copies are moved to a dated folder there instead.

  Syncthing itself is not restarted or reconfigured. After a change the script
  only asks Syncthing to rescan that one file so the change syncs right away.

  Double-click "Syncthing Conflicts.exe" for the window, or scripts\syncthing-conflicts-console.bat for this text menu.

  Usage:
    .\syncthing-conflicts.ps1                 interactive menu
    .\syncthing-conflicts.ps1 -List           just list the conflicts
    .\syncthing-conflicts.ps1 -Path X -Keep Original|Conflict|Both
                                              resolve one conflict file X
    .\syncthing-conflicts.ps1 -ScanPath D:\x  look in D:\x instead of the
                                              Syncthing folders (for testing)
    -BackupRoot D:\somewhere                  move unwanted copies to a dated folder
                                              there instead of the Recycle Bin
    -ConfigPath X:\path\config.xml            Syncthing config somewhere other than
                                              %LOCALAPPDATA%\Syncthing\config.xml
#>
param(
    [switch]$List,
    [string]$Path,
    [ValidateSet("Original", "Conflict", "Both")]
    [string]$Keep,
    [string]$ScanPath,
    [string]$BackupRoot,
    [string]$ConfigPath = (Join-Path $env:LOCALAPPDATA "Syncthing\config.xml"),
    [switch]$LoadOnly     # used by syncthing-conflicts-gui.ps1: load the functions, run nothing
)

$ErrorActionPreference = "Stop"
$ConflictPattern = '^(?<base>.*)\.sync-conflict-(?<date>\d{8})-(?<time>\d{6})-(?<dev>[A-Z0-9]{7})(?<ext>.*)$'
$HashLimit = 256MB    # only compare contents of files up to this size
$Today = Get-Date -Format "yyyy-MM-dd"
$LogFile = if ($BackupRoot) { Join-Path $BackupRoot "actions.log" } else { Join-Path $env:LOCALAPPDATA "SyncthingConflicts\actions.log" }
Add-Type -AssemblyName Microsoft.VisualBasic

# ---------------------------------------------------------------- Syncthing info

$Folders = @()      # objects: Id, Label, Path
$Devices = @{}      # short device id (7 chars) -> name
$Api = $null        # @{ Url; Key } for the local REST API, if reachable
$MyShortId = $null

if (Test-Path -LiteralPath $ConfigPath) {
    [xml]$cfg = Get-Content -LiteralPath $ConfigPath -Raw
    foreach ($d in $cfg.configuration.device) {
        $Devices[$d.id.Substring(0, 7).ToUpper()] = $d.name
    }
    foreach ($f in $cfg.configuration.folder) {
        $Folders += [pscustomobject]@{ Id = $f.id; Label = $f.label; Path = $f.path.TrimEnd('\'); Type = $f.type }
    }
    $gui = $cfg.configuration.gui
    if ($gui.apikey) {
        $scheme = if ($gui.tls -eq "true") { "https" } else { "http" }
        $Api = @{ Url = "${scheme}://$($gui.address)"; Key = $gui.apikey }
        try {
            $status = Invoke-RestMethod -Uri "$($Api.Url)/rest/system/status" -Headers @{ "X-API-Key" = $Api.Key } -TimeoutSec 5
            $MyShortId = $status.myID.Substring(0, 7).ToUpper()
        } catch { $Api = $null }   # Syncthing not running: everything still works, just no rescan
    }
} elseif (-not $ScanPath) {
    Write-Host "Syncthing config not found at $ConfigPath" -ForegroundColor Red
    exit 1
}

function Get-DeviceName([string]$shortId) {
    $name = $Devices[$shortId]
    if (-not $name) { $name = "unknown device" }
    if ($shortId -eq $MyShortId) { $name += " (this PC)" }
    "$name [$shortId]"
}

function Get-FolderFor([string]$file) {
    foreach ($f in $Folders) {
        if ($file.StartsWith($f.Path + "\", [StringComparison]::OrdinalIgnoreCase)) { return $f }
    }
    $null
}

# ---------------------------------------------------------------- finding conflicts

function Get-ScanRoots {
    $roots = if ($ScanPath) {
        @([pscustomobject]@{ Id = $null; Label = "test"; Path = (Resolve-Path -LiteralPath $ScanPath).Path.TrimEnd('\'); Type = "sendreceive" })
    } else { $Folders }
    # Encrypted (untrusted) folders only hold encrypted blobs; nothing to compare there.
    $roots | Where-Object { $_.Type -ne "receiveencrypted" -and (Test-Path -LiteralPath $_.Path) }
}

# Walks the folder one directory at a time (skipping .stversions and junctions/symlinks).
# $OnProgress, if given, is called every 25 directories with (directories checked, conflicts found)
# so a window can update a progress bar and stay responsive.
function Find-ConflictsIn($root, [scriptblock]$OnProgress) {
    $stack = New-Object System.Collections.Stack
    $stack.Push($root.Path)
    $dirs = 0; $found = 0
    while ($stack.Count) {
        $dir = $stack.Pop()
        $dirs++
        if ($OnProgress -and ($dirs % 25) -eq 0) { & $OnProgress $dirs $found }
        try {
            foreach ($file in [System.IO.Directory]::EnumerateFiles($dir, "*.sync-conflict-*")) {
                if ([System.IO.Path]::GetFileName($file) -match $ConflictPattern) {
                    $c = $null
                    try { $c = New-ConflictInfo $file $root } catch { }
                    if ($c) { $found++; $c }
                }
            }
            foreach ($sub in [System.IO.Directory]::EnumerateDirectories($dir)) {
                $name = [System.IO.Path]::GetFileName($sub)
                if ($name -eq ".stversions") { continue }
                $attr = [System.IO.File]::GetAttributes($sub)
                if ($attr -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                $stack.Push($sub)
            }
        } catch {
            # No access, path too long, or it vanished mid-scan: skip that directory.
        }
    }
    if ($OnProgress) { & $OnProgress $dirs $found }
}

function Find-Conflicts {
    foreach ($root in Get-ScanRoots) {
        Write-Host "  scanning $($root.Label)  ($($root.Path))" -ForegroundColor DarkGray
        Find-ConflictsIn $root
    }
}

# What Syncthing knows about a file: who last changed it, when, and which devices have it.
# Returns $null if Syncthing isn't reachable or doesn't know the file.
function Get-SyncthingFileInfo($folder, [string]$fullPath) {
    if (-not $Api -or -not $folder.Id) { return $null }
    $rel = $fullPath.Substring($folder.Path.Length).TrimStart('\').Replace('\', '/')
    try {
        $r = Invoke-RestMethod -Uri ("$($Api.Url)/rest/db/file?folder=" + [uri]::EscapeDataString($folder.Id) + "&file=" + [uri]::EscapeDataString($rel)) -Headers @{ "X-API-Key" = $Api.Key } -TimeoutSec 5
    } catch { return $null }
    [pscustomobject]@{
        ModifiedBy = if ($r.global.modifiedBy) { Get-DeviceName $r.global.modifiedBy } else { "" }
        Modified   = if ($r.global.modified) { [datetime]$r.global.modified } else { $null }
        HaveIt     = @(@($r.availability) | Where-Object { $_ -and $_.id } | ForEach-Object { $n = $Devices[$_.id.Substring(0, 7).ToUpper()]; if ($n) { $n } else { $_.id.Substring(0, 7) } })
    }
}

function New-ConflictInfo([string]$conflictPath, $root) {
    $item = Get-Item -LiteralPath $conflictPath -Force
    if ($item.Name -notmatch $ConflictPattern) { throw "Not a Syncthing conflict file: $conflictPath" }
    $m = $Matches
    if (-not $root) { $root = Get-FolderFor $conflictPath }
    if (-not $root) { $root = [pscustomobject]@{ Id = $null; Label = "other"; Path = $item.DirectoryName } }

    $origPath = Join-Path $item.DirectoryName ($m.base + $m.ext)
    $when = [datetime]::ParseExact($m.date + $m.time, "yyyyMMddHHmmss", $null)
    [pscustomobject]@{
        Folder       = $root
        ConflictPath = $item.FullName
        OriginalPath = $origPath
        Relative     = $origPath.Substring($root.Path.Length).TrimStart('\')
        DeviceId     = $m.dev
        Device       = Get-DeviceName $m.dev
        ConflictTime = $when
        Base         = $m.base
        Ext          = $m.ext
        Size         = $item.Length
    }
}

# ---------------------------------------------------------------- showing one

function Format-Size([long]$b) {
    if ($b -ge 1GB) { "{0:n2} GB" -f ($b / 1GB) } elseif ($b -ge 1MB) { "{0:n1} MB" -f ($b / 1MB) }
    elseif ($b -ge 1KB) { "{0:n1} KB" -f ($b / 1KB) } else { "$b bytes" }
}

function Show-Conflict($c) {
    $orig = if (Test-Path -LiteralPath $c.OriginalPath) { Get-Item -LiteralPath $c.OriginalPath -Force } else { $null }
    $conf = Get-Item -LiteralPath $c.ConflictPath -Force

    Write-Host ""
    Write-Host ("Folder : {0}  ({1})" -f $c.Folder.Label, $c.Folder.Path) -ForegroundColor Cyan
    Write-Host ("File   : {0}" -f $c.Relative) -ForegroundColor Cyan
    Write-Host ""
    $w = 34
    Write-Host ("{0,-12}{1,-$w}{2}" -f "", "ORIGINAL", "CONFLICT COPY") -ForegroundColor Yellow
    if ($orig) {
        $ot = $orig.LastWriteTime.ToString("s"); $ct = $conf.LastWriteTime.ToString("s")
        $newer = if ($ot -gt $ct) { "orig" } elseif ($ct -gt $ot) { "conf" } else { "" }
        $bigger = if ($orig.Length -gt $conf.Length) { "orig" } elseif ($conf.Length -gt $orig.Length) { "conf" } else { "" }
        Write-Host ("{0,-12}{1,-$w}{2}" -f "Size", ((Format-Size $orig.Length) + $(if ($bigger -eq "orig") { "  (bigger)" })), ((Format-Size $conf.Length) + $(if ($bigger -eq "conf") { "  (bigger)" })))
        Write-Host ("{0,-12}{1,-$w}{2}" -f "Modified", ($orig.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") + $(if ($newer -eq "orig") { "  (newer)" })), ($conf.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") + $(if ($newer -eq "conf") { "  (newer)" })))
        Write-Host ("{0,-12}{1,-$w}{2}" -f "From", "the version that won the sync", $c.Device)
        Write-Host ("{0,-12}{1,-$w}{2}" -f "Conflict at", "", $c.ConflictTime.ToString("yyyy-MM-dd HH:mm:ss"))
        if ($orig.Length -eq $conf.Length -and $orig.Length -le $HashLimit) {
            $same = (Get-FileHash -LiteralPath $orig.FullName).Hash -eq (Get-FileHash -LiteralPath $conf.FullName).Hash
            if ($same) { Write-Host "Contents   : IDENTICAL - keeping the original loses nothing." -ForegroundColor Green }
            else { Write-Host "Contents   : different (same size)" -ForegroundColor Magenta }
        } elseif ($orig.Length -ne $conf.Length) {
            Write-Host "Contents   : different" -ForegroundColor Magenta
        } else {
            Write-Host "Contents   : not compared (file is over $(Format-Size $HashLimit))" -ForegroundColor DarkGray
        }
    } else {
        Write-Host ("{0,-12}{1,-$w}{2}" -f "Size", "(missing)", (Format-Size $conf.Length))
        Write-Host ("{0,-12}{1,-$w}{2}" -f "Modified", "", $conf.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss"))
        Write-Host ("{0,-12}{1,-$w}{2}" -f "From", "", $c.Device)
        Write-Host "The original no longer exists. [C] puts the conflict copy back under the original name." -ForegroundColor DarkYellow
    }
    Write-Host ""
}

# ---------------------------------------------------------------- resolving

# Gets rid of the copy you didn't keep: Recycle Bin, or with -BackupRoot a dated folder there.
# Returns a short description of where it went.
function Remove-LosingCopy([string]$file, $c) {
    if ($BackupRoot) {
        $rel = $file.Substring($c.Folder.Path.Length).TrimStart('\')
        $dest = Join-Path (Join-Path (Join-Path $BackupRoot $Today) $c.Folder.Label) $rel
        if (Test-Path -LiteralPath $dest) {
            $dest = Join-Path ([IO.Path]::GetDirectoryName($dest)) ("{0}.{1}{2}" -f [IO.Path]::GetFileNameWithoutExtension($dest), (Get-Date -Format "HHmmss"), [IO.Path]::GetExtension($dest))
        }
        New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($dest)) | Out-Null
        Move-Item -LiteralPath $file -Destination $dest
        Write-Log "moved to backup: $file -> $dest"
        return "moved to $dest"
    }
    $size = Format-Size (Get-Item -LiteralPath $file -Force).Length
    try {
        # AllDialogs: if the file is too big for the Recycle Bin (or the drive has none),
        # Windows itself asks before deleting it permanently. Cancelling there throws and nothing changes.
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($file, [Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs,
            [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin, [Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException)
    } catch [System.OperationCanceledException] {
        throw "Cancelled - nothing was changed for $file"
    }
    if (Test-Path -LiteralPath $file) { throw "Windows didn't remove $file" }
    Write-Log "recycled ($size): $file"
    "sent to the Recycle Bin"
}

function Write-Log([string]$text) {
    New-Item -ItemType Directory -Force -Path ([IO.Path]::GetDirectoryName($LogFile)) | Out-Null
    Add-Content -LiteralPath $LogFile -Value ("{0}  {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $text) -Encoding UTF8
}
function Request-Rescan($c) {
    if (-not $Api -or -not $c.Folder.Id) { return }
    $sub = [IO.Path]::GetDirectoryName($c.Relative)
    $q = "folder=" + [uri]::EscapeDataString($c.Folder.Id)
    if ($sub) { $q += "&sub=" + [uri]::EscapeDataString($sub.Replace('\', '/')) }
    try { Invoke-RestMethod -Method Post -Uri "$($Api.Url)/rest/db/scan?$q" -Headers @{ "X-API-Key" = $Api.Key } -TimeoutSec 10 | Out-Null } catch { }
}

function Resolve-Conflict($c, [string]$choice) {
    switch ($choice) {
        "Original" {
            $where = Remove-LosingCopy $c.ConflictPath $c
            Write-Host "Kept the original. Conflict copy $where" -ForegroundColor Green
        }
        "Conflict" {
            if (Test-Path -LiteralPath $c.OriginalPath) {
                $where = Remove-LosingCopy $c.OriginalPath $c
                Write-Host "Old original $where" -ForegroundColor Green
            }
            Move-Item -LiteralPath $c.ConflictPath -Destination $c.OriginalPath
            Write-Log "kept conflict copy: $($c.ConflictPath) -> $($c.OriginalPath)"
            Write-Host "The conflict copy is now $($c.OriginalPath)" -ForegroundColor Green
        }
        "Both" {
            $devName = $Devices[$c.DeviceId]; if (-not $devName) { $devName = $c.DeviceId }
            $devName = ($devName -replace '[\\/:*?"<>|]', '-')
            $label = "conflict {0} from {1}" -f $c.ConflictTime.ToString("yyyy-MM-dd HHmm"), $devName
            $dir = [IO.Path]::GetDirectoryName($c.ConflictPath)
            $new = Join-Path $dir ("{0} ({1}){2}" -f $c.Base, $label, $c.Ext)
            $n = 2
            while (Test-Path -LiteralPath $new) { $new = Join-Path $dir ("{0} ({1} {2}){3}" -f $c.Base, $label, $n, $c.Ext); $n++ }
            Move-Item -LiteralPath $c.ConflictPath -Destination $new
            Write-Log "kept both: $($c.ConflictPath) -> $new"
            Write-Host "Kept both. The conflict copy is now:`n  $new" -ForegroundColor Green
        }
    }
    Request-Rescan $c
}

if ($LoadOnly) { return }

# ---------------------------------------------------------------- non-interactive modes

if ($Path) {
    if (-not $Keep) { Write-Host "Use -Keep Original, Conflict or Both with -Path." -ForegroundColor Red; exit 1 }
    $root = $null
    if ($ScanPath) { $root = [pscustomobject]@{ Id = $null; Label = "test"; Path = (Resolve-Path -LiteralPath $ScanPath).Path.TrimEnd('\') } }
    $c = New-ConflictInfo (Resolve-Path -LiteralPath $Path).Path $root
    Show-Conflict $c
    Resolve-Conflict $c $Keep
    exit 0
}

Write-Host "Looking for Syncthing conflicts..." -ForegroundColor Cyan
$all = @(Find-Conflicts | Sort-Object { $_.Folder.Label }, Relative, ConflictTime)

if ($List) {
    if (-not $all) { Write-Host "No conflicts found." -ForegroundColor Green; exit 0 }
    $all | Group-Object { $_.Folder.Label } | ForEach-Object {
        Write-Host ""
        Write-Host ("{0}: {1} conflict(s)" -f $_.Name, $_.Count) -ForegroundColor Yellow
        $_.Group | ForEach-Object { Write-Host ("  {0}   {1:yyyy-MM-dd HH:mm}  {2}" -f $_.Relative, $_.ConflictTime, $_.Device) }
    }
    Write-Host ""
    Write-Host "$($all.Count) conflict(s) in total."
    exit 0
}

# ---------------------------------------------------------------- interactive menu

$filter = ""
while ($true) {
    $all = @($all | Where-Object { Test-Path -LiteralPath $_.ConflictPath })
    $shown = @(if ($filter) { $all | Where-Object { $_.ConflictPath -like "*$filter*" } } else { $all })

    Write-Host ""
    Write-Host "==================== Syncthing conflicts ====================" -ForegroundColor Cyan
    if (-not $all) { Write-Host "No conflicts left. Nice." -ForegroundColor Green; break }
    if ($filter) { Write-Host "Filter: *$filter*   ($($shown.Count) of $($all.Count))" -ForegroundColor DarkYellow }
    $i = 0
    $lastFolder = $null
    foreach ($c in $shown) {
        $i++
        if ($c.Folder.Label -ne $lastFolder) { Write-Host ""; Write-Host "  $($c.Folder.Label)  ($($c.Folder.Path))" -ForegroundColor Yellow; $lastFolder = $c.Folder.Label }
        Write-Host ("  {0,4}. {1}   {2:yyyy-MM-dd}  {3}" -f $i, $c.Relative, $c.ConflictTime, $c.Device)
    }
    Write-Host ""
    Write-Host "Type a number to look at it, or:  F = filter   A = same choice for all listed   R = rescan   Q = quit"
    $in = (Read-Host "Choice").Trim()

    if ($in -match '^\d+$') {
        $n = [int]$in
        if ($n -lt 1 -or $n -gt $shown.Count) { Write-Host "No such number." -ForegroundColor Red; continue }
        $c = $shown[$n - 1]
        Show-Conflict $c
        $k = (Read-Host "[O] keep original   [C] keep conflict copy   [B] keep both   [Enter] back").Trim().ToUpper()
        $choice = @{ O = "Original"; C = "Conflict"; B = "Both" }[$k]
        if ($choice) {
            try { Resolve-Conflict $c $choice } catch { Write-Host "Failed: $($_.Exception.Message)" -ForegroundColor Red }
        }
    } elseif ($in -ieq "F") {
        $filter = (Read-Host "Show only paths containing (Enter = show all)").Trim()
    } elseif ($in -ieq "A") {
        $k = (Read-Host "For all $($shown.Count) listed: [O] keep originals  [C] keep conflict copies  [B] keep both  [Enter] cancel").Trim().ToUpper()
        $choice = @{ O = "Original"; C = "Conflict"; B = "Both" }[$k]
        if (-not $choice) { continue }
        if ((Read-Host "Type YES to apply '$choice' to $($shown.Count) conflict(s)") -cne "YES") { Write-Host "Cancelled."; continue }
        foreach ($c in $shown) {
            Write-Host ""; Write-Host $c.ConflictPath -ForegroundColor DarkGray
            try { Resolve-Conflict $c $choice } catch { Write-Host "Failed: $($_.Exception.Message)" -ForegroundColor Red }
        }
        $filter = ""
    } elseif ($in -ieq "R") {
        Write-Host "Looking for Syncthing conflicts..." -ForegroundColor Cyan
        $all = @(Find-Conflicts | Sort-Object { $_.Folder.Label }, Relative, ConflictTime)
    } elseif ($in -ieq "Q" -or $in -eq "") {
        break
    }
}
