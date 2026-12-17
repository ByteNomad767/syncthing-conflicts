<#
  Window for Syncthing sync conflicts: pick a conflict on the left, see both
  copies side by side on the right, then keep the original, the conflict copy,
  or both.

  For each copy it shows the size, modified time, which Syncthing device made
  the edit, when the conflict happened, and which devices have the file. Text
  files are shown side by side with the lines that are only in one copy
  highlighted; pictures are shown as pictures.

  Uses the same scan/resolve code as syncthing-conflicts.ps1, so the same
  rules apply: the copy you don't keep goes to the Recycle Bin (Windows asks
  first if a file is too big for it), and every action is logged in
  %LOCALAPPDATA%\SyncthingConflicts\actions.log.

  Start it with "Syncthing Conflicts.exe" (or run this script directly).
    -ScanPath D:\x    look in D:\x instead of the Syncthing folders (testing)
    -BackupRoot D:\y  move unwanted copies to a dated folder there, not the Recycle Bin
    -ConfigPath X:\path\config.xml   Syncthing config in a non-default place
#>
param(
    [string]$ScanPath,
    [string]$BackupRoot,
    [string]$ConfigPath
)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
# Any error inside a button/list handler: show it in a normal message box instead of the .NET crash window.
[System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)
[System.Windows.Forms.Application]::add_ThreadException({ param($s, $e) [System.Windows.Forms.MessageBox]::Show("Something went wrong:`n`n$($e.Exception.Message)", "Syncthing conflicts", "OK", "Error") | Out-Null })

function Show-Message([string]$text, [string]$icon = "Error") {
    [System.Windows.Forms.MessageBox]::Show($text, "Syncthing conflicts", "OK", $icon) | Out-Null
}

$cfgToCheck = if ($ConfigPath) { $ConfigPath } else { Join-Path $env:LOCALAPPDATA "Syncthing\config.xml" }
if (-not $ScanPath -and -not (Test-Path -LiteralPath $cfgToCheck)) {
    Show-Message "Couldn't find the Syncthing config at:`n$cfgToCheck`n`nIf Syncthing keeps its config somewhere else, start this with`n  -ConfigPath ""X:\path\to\config.xml""`n(for example from a shortcut to ""Syncthing Conflicts.exe"" with -ConfigPath ""..."" added after it)."
    exit 1
}

try {
    $load = @{ LoadOnly = $true }
    if ($ScanPath) { $load.ScanPath = $ScanPath }
    if ($BackupRoot) { $load.BackupRoot = $BackupRoot }
    if ($ConfigPath) { $load.ConfigPath = $ConfigPath }
    . (Join-Path $PSScriptRoot "syncthing-conflicts.ps1") @load
} catch {
    Show-Message "Could not load syncthing-conflicts.ps1:`n`n$($_.Exception.Message)"
    exit 1
}

$TextLimit = 2MB       # preview text files up to this size
$LineLimit = 20000     # ...and up to this many lines
$ImageLimit = 50MB
$ImageExt = @(".png", ".jpg", ".jpeg", ".gif", ".bmp", ".ico", ".tif", ".tiff")
# Never "open" these with a double-click equivalent: they would run.
$RunnableExt = @(".exe", ".dll", ".bat", ".cmd", ".ps1", ".vbs", ".js", ".jse", ".wsf", ".msi", ".lnk",
                 ".scr", ".com", ".jar", ".reg", ".hta", ".cpl", ".sys", ".msc", ".pif")

$script:All = @()
$script:Selected = @()
$script:FreedTotal = 0

# ================================================================ layout

$UiFont   = New-Object System.Drawing.Font("Segoe UI", 9)
$BoldFont = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$HeadFont = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$OrigColor = [System.Drawing.Color]::SteelBlue
$ConfColor = [System.Drawing.Color]::DarkOrange
$GoodColor = [System.Drawing.Color]::ForestGreen

$form = New-Object System.Windows.Forms.Form
$form.Text = "Syncthing conflicts"
$form.Size = New-Object System.Drawing.Size(1500, 920)
$form.StartPosition = "CenterScreen"
$form.Font = $UiFont

# --- top bar
$top = New-Object System.Windows.Forms.FlowLayoutPanel
$top.Dock = "Top"; $top.Height = 38; $top.Padding = New-Object System.Windows.Forms.Padding(6, 6, 6, 0)
$lblFilter = New-Object System.Windows.Forms.Label -Property @{ Text = "Filter:"; AutoSize = $true; Margin = (New-Object System.Windows.Forms.Padding(0, 6, 4, 0)) }
$txtFilter = New-Object System.Windows.Forms.TextBox -Property @{ Width = 300 }
$btnRescan = New-Object System.Windows.Forms.Button -Property @{ Text = "Rescan"; AutoSize = $true }
$lblCount  = New-Object System.Windows.Forms.Label -Property @{ AutoSize = $true; Font = $BoldFont; Margin = (New-Object System.Windows.Forms.Padding(14, 6, 0, 0)) }
$lblHelp   = New-Object System.Windows.Forms.Label -Property @{ AutoSize = $true; ForeColor = [System.Drawing.Color]::DimGray; Margin = (New-Object System.Windows.Forms.Padding(14, 6, 0, 0))
    Text = $(if ($BackupRoot) { "Ctrl+click or Shift+click to pick several. The copy you don't keep is moved to $BackupRoot\$Today" } else { "Ctrl+click or Shift+click to pick several. The copy you don't keep goes to the Recycle Bin." }) }
$top.Controls.AddRange(@($lblFilter, $txtFilter, $btnRescan, $lblCount, $lblHelp))

# --- status bar
$statusStrip = New-Object System.Windows.Forms.StatusStrip
$status = New-Object System.Windows.Forms.ToolStripStatusLabel -Property @{ Spring = $true; TextAlign = "MiddleLeft" }
[void]$statusStrip.Items.Add($status)

# --- left: list of conflicts, grouped by Syncthing folder
$split = New-Object System.Windows.Forms.SplitContainer
$split.Dock = "Fill"
$lv = New-Object System.Windows.Forms.ListView
$lv.Dock = "Fill"; $lv.View = "Details"; $lv.FullRowSelect = $true; $lv.HideSelection = $false
$lv.MultiSelect = $true; $lv.ShowGroups = $true
[void]$lv.Columns.Add("File", 330)
[void]$lv.Columns.Add("Conflict at", 115)
[void]$lv.Columns.Add("Losing edit by", 150)
[void]$lv.Columns.Add("Size", 75)
$split.Panel1.Controls.Add($lv)

# --- right: both copies side by side
$tbl = New-Object System.Windows.Forms.TableLayoutPanel
$tbl.Dock = "Fill"; $tbl.ColumnCount = 2; $tbl.RowCount = 6; $tbl.Padding = New-Object System.Windows.Forms.Padding(6)
[void]$tbl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 50)))
[void]$tbl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 50)))
foreach ($i in 0..5) {
    $style = if ($i -eq 3) { New-Object System.Windows.Forms.RowStyle("Percent", 100) } else { New-Object System.Windows.Forms.RowStyle("AutoSize") }
    [void]$tbl.RowStyles.Add($style)
}
$split.Panel2.Controls.Add($tbl)

$lblFile = New-Object System.Windows.Forms.Label -Property @{ AutoSize = $true; Font = $BoldFont; Margin = (New-Object System.Windows.Forms.Padding(3, 3, 3, 8)) }
$tbl.Controls.Add($lblFile, 0, 0); $tbl.SetColumnSpan($lblFile, 2)

function New-Side([string]$title, [System.Drawing.Color]$color, [string[]]$keys, [int]$col) {
    $head = New-Object System.Windows.Forms.Label -Property @{ Text = $title; Font = $HeadFont; ForeColor = $color; AutoSize = $true }
    $grid = New-Object System.Windows.Forms.TableLayoutPanel -Property @{ ColumnCount = 2; RowCount = $keys.Count; Dock = "Fill"; AutoSize = $true }
    [void]$grid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Absolute", 125)))
    [void]$grid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
    $vals = @{}
    for ($r = 0; $r -lt $keys.Count; $r++) {
        [void]$grid.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Absolute", 22)))
        $k = New-Object System.Windows.Forms.Label -Property @{ Text = $keys[$r]; ForeColor = [System.Drawing.Color]::DimGray; Dock = "Fill"; TextAlign = "MiddleLeft" }
        $v = New-Object System.Windows.Forms.Label -Property @{ Dock = "Fill"; TextAlign = "MiddleLeft"; AutoEllipsis = $true }
        $grid.Controls.Add($k, 0, $r); $grid.Controls.Add($v, 1, $r)
        $vals[$r] = $v
    }
    $preview = New-Object System.Windows.Forms.Panel -Property @{ Dock = "Fill"; BorderStyle = "FixedSingle"; Margin = (New-Object System.Windows.Forms.Padding(3, 6, 3, 3)) }
    $tbl.Controls.Add($head, $col, 1); $tbl.Controls.Add($grid, $col, 2); $tbl.Controls.Add($preview, $col, 3)
    @{ Head = $head; Vals = $vals; Preview = $preview }
}
# Rows: 0 file, 1 size, 2 modified, 3 who edited, 4 when, 5 devices, 6 status
$OrigSide = New-Side "ORIGINAL  (current file)" $OrigColor @("File", "Size", "Modified", "Last edited by", "Edited at", "Devices with it", "Status") 0
$ConfSide = New-Side "CONFLICT COPY" $ConfColor @("File", "Size", "Modified", "Edit made by", "Conflict found", "Devices with it", "Status") 1

$lblVerdict = New-Object System.Windows.Forms.Label -Property @{ AutoSize = $true; Font = $BoldFont; Margin = (New-Object System.Windows.Forms.Padding(3, 8, 3, 4)) }
$tbl.Controls.Add($lblVerdict, 0, 4); $tbl.SetColumnSpan($lblVerdict, 2)

$buttons = New-Object System.Windows.Forms.FlowLayoutPanel -Property @{ AutoSize = $true; Dock = "Fill" }
function New-Button([string]$text, [bool]$bold = $false) {
    $b = New-Object System.Windows.Forms.Button -Property @{ Text = $text; AutoSize = $true; Padding = (New-Object System.Windows.Forms.Padding(8, 3, 8, 3)) }
    if ($bold) { $b.Font = $BoldFont }
    $buttons.Controls.Add($b); $b
}
$btnKeepOrig = New-Button "Keep original" $true
$btnKeepConf = New-Button "Keep conflict copy" $true
$btnKeepBoth = New-Button "Keep both" $true
$spacer = New-Object System.Windows.Forms.Label -Property @{ Width = 30 }; $buttons.Controls.Add($spacer)
$btnOpenOrig = New-Button "Open original"
$btnOpenConf = New-Button "Open conflict copy"
$btnExplorer = New-Button "Show in Explorer"
$btnBackups  = New-Button $(if ($BackupRoot) { "Open backup folder" } else { "Open Recycle Bin" })
$tbl.Controls.Add($buttons, 0, 5); $tbl.SetColumnSpan($buttons, 2)

# --- "Scanning..." box shown in the middle of the window while looking for conflicts
$scanBox = New-Object System.Windows.Forms.Panel -Property @{ Size = (New-Object System.Drawing.Size(520, 130)); BorderStyle = "FixedSingle"; BackColor = [System.Drawing.Color]::White; Visible = $false }
$scanTitle = New-Object System.Windows.Forms.Label -Property @{ Text = "Scanning for Syncthing conflicts..."; Font = $HeadFont; AutoSize = $false; TextAlign = "MiddleCenter"; Location = (New-Object System.Drawing.Point(10, 12)); Size = (New-Object System.Drawing.Size(498, 28)) }
$scanBar = New-Object System.Windows.Forms.ProgressBar -Property @{ Location = (New-Object System.Drawing.Point(20, 50)); Size = (New-Object System.Drawing.Size(478, 22)); Style = "Marquee"; MarqueeAnimationSpeed = 25 }
$scanText = New-Object System.Windows.Forms.Label -Property @{ AutoSize = $false; TextAlign = "MiddleCenter"; ForeColor = [System.Drawing.Color]::DimGray; Location = (New-Object System.Drawing.Point(10, 80)); Size = (New-Object System.Drawing.Size(498, 40)) }
$scanBox.Controls.AddRange(@($scanTitle, $scanBar, $scanText))
function Move-ScanBox { $scanBox.Left = [Math]::Max(0, ($form.ClientSize.Width - $scanBox.Width) / 2); $scanBox.Top = [Math]::Max(0, ($form.ClientSize.Height - $scanBox.Height) / 2) }
$form.add_Resize({ Move-ScanBox })
$script:Closing = $false
$form.add_FormClosing({ $script:Closing = $true })
$form.Controls.Add($scanBox)
$form.Controls.Add($split)
$form.Controls.Add($top)
$form.Controls.Add($statusStrip)

# ================================================================ helpers

function Test-IsText([string]$p) {
    $len = (Get-Item -LiteralPath $p -Force).Length
    if ($len -gt $TextLimit) { return $false }
    if ($len -eq 0) { return $true }
    $fs = [System.IO.File]::OpenRead($p)
    try { $buf = New-Object byte[] ([Math]::Min(8000, $len)); $n = $fs.Read($buf, 0, $buf.Length) } finally { $fs.Dispose() }
    if ($n -ge 2 -and (($buf[0] -eq 0xFF -and $buf[1] -eq 0xFE) -or ($buf[0] -eq 0xFE -and $buf[1] -eq 0xFF))) { return $true }   # UTF-16
    [Array]::IndexOf($buf, [byte]0, 0, $n) -lt 0
}

$RtfEscape = [System.Text.RegularExpressions.MatchEvaluator] {
    param($m)
    $v = [int][char]$m.Value; if ($v -gt 32767) { $v -= 65536 }
    '\u' + $v + '?'
}

# Text as RTF; lines that aren't anywhere in the other copy get a coloured background.
function ConvertTo-Rtf([string[]]$lines, $otherSet) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('{\rtf1\ansi\deff0{\fonttbl{\f0 Consolas;}}{\colortbl;\red255\green226\blue140;}\f0\fs18 ')
    $n = 0
    foreach ($l in $lines) {
        if (++$n -gt $LineLimit) { [void]$sb.Append('\i (more lines not shown)\i0\par '); break }
        $e = $l.Replace('\', '\\').Replace('{', '\{').Replace('}', '\}').Replace("`t", '\tab ')
        $e = [regex]::Replace($e, '[^\x00-\x7F]', $RtfEscape)
        if ($otherSet -and -not $otherSet.Contains($l)) { [void]$sb.Append("\highlight1 $e\highlight0\par`n") }
        else { [void]$sb.Append("$e\par`n") }
    }
    [void]$sb.Append('}')
    $sb.ToString()
}

function Clear-Preview($side) {
    foreach ($ctl in @($side.Preview.Controls)) {
        if ($ctl -is [System.Windows.Forms.PictureBox] -and $ctl.Image) { $ctl.Image.Dispose() }
        $ctl.Dispose()
    }
}

function Set-PreviewText($side, [string]$text, [string]$rtf) {
    $rtb = New-Object System.Windows.Forms.RichTextBox -Property @{ Dock = "Fill"; ReadOnly = $true; WordWrap = $false; BorderStyle = "None"; BackColor = [System.Drawing.Color]::White; DetectUrls = $false }
    if ($rtf) { $rtb.Rtf = $rtf } else { $rtb.Text = $text; $rtb.ForeColor = [System.Drawing.Color]::DimGray }
    $side.Preview.Controls.Add($rtb)
}

function Set-PreviewImage($side, [string]$path) {
    $ms = New-Object System.IO.MemoryStream(, [System.IO.File]::ReadAllBytes($path))   # read into memory so the file isn't locked
    $img = [System.Drawing.Image]::FromStream($ms)
    $pb = New-Object System.Windows.Forms.PictureBox -Property @{ Dock = "Fill"; SizeMode = "Zoom"; Image = $img }
    $side.Preview.Controls.Add($pb)
    "$($img.Width) x $($img.Height)"
}

function Set-Value($side, [int]$row, [string]$text, [bool]$highlight = $false) {
    $v = $side.Vals[$row]
    $v.Text = $text
    $v.Font = if ($highlight) { $BoldFont } else { $UiFont }
    $v.ForeColor = if ($highlight) { $GoodColor } else { [System.Drawing.SystemColors]::ControlText }
}

function Clear-Details {
    foreach ($side in @($OrigSide, $ConfSide)) { Clear-Preview $side; foreach ($r in $side.Vals.Keys) { Set-Value $side $r "" } }
    $lblFile.Text = ""; $lblVerdict.Text = ""
}

function Set-Buttons {
    $n = $script:Selected.Count
    $suffix = if ($n -gt 1) { "  ($n files)" } else { "" }
    $btnKeepOrig.Text = "Keep original$suffix"; $btnKeepConf.Text = "Keep conflict copy$suffix"; $btnKeepBoth.Text = "Keep both$suffix"
    foreach ($b in @($btnKeepOrig, $btnKeepConf, $btnKeepBoth)) { $b.Enabled = $n -gt 0 }
    $one = $n -eq 1
    $c = if ($one) { $script:Selected[0] } else { $null }
    $btnExplorer.Enabled = $one
    $btnOpenOrig.Enabled = $one -and ($RunnableExt -notcontains $c.Ext.ToLower()) -and (Test-Path -LiteralPath $c.OriginalPath)
    $btnOpenConf.Enabled = $one -and ($RunnableExt -notcontains $c.Ext.ToLower())
}

# ================================================================ showing one conflict

function Show-Selection {
    $script:Selected = @($lv.SelectedItems | ForEach-Object { $_.Tag })
    Set-Buttons
    Clear-Details
    $n = $script:Selected.Count
    if ($n -eq 0) { $lblFile.Text = "Pick a conflict on the left."; return }
    if ($n -gt 1) { $lblFile.Text = "$n conflicts selected. The buttons below apply to all of them."; return }

    $c = $script:Selected[0]
    $lblFile.Text = "$($c.Folder.Label):  $($c.Relative)"
    $conf = Get-Item -LiteralPath $c.ConflictPath -Force
    $orig = if (Test-Path -LiteralPath $c.OriginalPath) { Get-Item -LiteralPath $c.OriginalPath -Force } else { $null }
    $stOrig = if ($orig) { Get-SyncthingFileInfo $c.Folder $orig.FullName } else { $null }
    $stConf = Get-SyncthingFileInfo $c.Folder $conf.FullName
    $noSt = if ($Api) { "(Syncthing doesn't know this file yet)" } else { "(Syncthing not reachable)" }

    # --- conflict copy
    $newer = if ($orig) { $o = $orig.LastWriteTime.ToString("s"); $k = $conf.LastWriteTime.ToString("s"); if ($o -gt $k) { "orig" } elseif ($k -gt $o) { "conf" } else { "" } } else { "" }
    $bigger = if ($orig) { if ($orig.Length -gt $conf.Length) { "orig" } elseif ($conf.Length -gt $orig.Length) { "conf" } else { "" } } else { "" }

    Set-Value $ConfSide 0 $conf.Name
    Set-Value $ConfSide 1 ((Format-Size $conf.Length) + $(if ($bigger -eq "conf") { "   (bigger)" })) ($bigger -eq "conf")
    Set-Value $ConfSide 2 ($conf.LastWriteTime.ToString("yyyy-MM-dd  HH:mm:ss") + $(if ($newer -eq "conf") { "   (newer)" })) ($newer -eq "conf")
    Set-Value $ConfSide 3 $c.Device
    $found = $c.ConflictTime.ToString("yyyy-MM-dd  HH:mm:ss")
    if ($stConf -and $stConf.ModifiedBy) { $found += "   (copy saved by $($stConf.ModifiedBy -replace ' \[.*$', ''))" }
    Set-Value $ConfSide 4 $found
    Set-Value $ConfSide 5 $(if ($stConf) { ($stConf.HaveIt -join ", ") + $(if ($stConf.HaveIt) { ", " }) + "this PC" } else { $noSt })
    Set-Value $ConfSide 6 "Lost the conflict, saved under a new name"

    # --- original
    if ($orig) {
        Set-Value $OrigSide 0 $orig.Name
        Set-Value $OrigSide 1 ((Format-Size $orig.Length) + $(if ($bigger -eq "orig") { "   (bigger)" })) ($bigger -eq "orig")
        Set-Value $OrigSide 2 ($orig.LastWriteTime.ToString("yyyy-MM-dd  HH:mm:ss") + $(if ($newer -eq "orig") { "   (newer)" })) ($newer -eq "orig")
        if ($stOrig) {
            Set-Value $OrigSide 3 $stOrig.ModifiedBy
            Set-Value $OrigSide 4 $(if ($stOrig.Modified) { $stOrig.Modified.ToString("yyyy-MM-dd  HH:mm:ss") } else { "" })
            Set-Value $OrigSide 5 (($stOrig.HaveIt -join ", ") + $(if ($stOrig.HaveIt) { ", " }) + "this PC")
        } else {
            Set-Value $OrigSide 3 $noSt; Set-Value $OrigSide 5 $noSt
        }
        Set-Value $OrigSide 6 "The version Syncthing kept"
    } else {
        Set-Value $OrigSide 0 "(missing - the original was deleted or renamed)"
        Set-Value $OrigSide 6 "'Keep conflict copy' puts the conflict copy back under this name"
    }

    # --- contents
    $verdict = ""
    $color = [System.Drawing.SystemColors]::ControlText
    try {
        if ($orig -and $orig.Length -eq $conf.Length -and $orig.Length -le $HashLimit -and
            (Get-FileHash -LiteralPath $orig.FullName).Hash -eq (Get-FileHash -LiteralPath $conf.FullName).Hash) {
            $verdict = "Contents are IDENTICAL - keeping the original loses nothing."; $color = $GoodColor
        } elseif ($orig -and $orig.Length -eq $conf.Length -and $orig.Length -gt $HashLimit) {
            $verdict = "Same size; contents not compared (over $(Format-Size $HashLimit))."
        } elseif ($orig) {
            $verdict = "Contents are different."; $color = [System.Drawing.Color]::Firebrick
        }

        if ($ImageExt -contains $c.Ext.ToLower() -and $conf.Length -le $ImageLimit -and (-not $orig -or $orig.Length -le $ImageLimit)) {
            $dims = Set-PreviewImage $ConfSide $conf.FullName
            if ($orig) { $odims = Set-PreviewImage $OrigSide $orig.FullName; $verdict += "   Picture size: original $odims, conflict copy $dims." }
        } elseif ((Test-IsText $conf.FullName) -and (-not $orig -or (Test-IsText $orig.FullName))) {
            $confLines = [System.IO.File]::ReadAllLines($conf.FullName)
            if ($orig) {
                $origLines = [System.IO.File]::ReadAllLines($orig.FullName)
                $origSet = New-Object 'System.Collections.Generic.HashSet[string]' (, [string[]]$origLines)
                $confSet = New-Object 'System.Collections.Generic.HashSet[string]' (, [string[]]$confLines)
                Set-PreviewText $OrigSide "" (ConvertTo-Rtf $origLines $confSet)
                Set-PreviewText $ConfSide "" (ConvertTo-Rtf $confLines $origSet)
                $onlyO = @($origLines | Where-Object { -not $confSet.Contains($_) }).Count
                $onlyC = @($confLines | Where-Object { -not $origSet.Contains($_) }).Count
                if ($onlyO -or $onlyC) { $verdict += "   Highlighted: $onlyO line(s) only in the original, $onlyC only in the conflict copy." }
                elseif ($color -ne $GoodColor) { $verdict += "   Same lines, different order or line endings." }
            } else {
                Set-PreviewText $ConfSide "" (ConvertTo-Rtf $confLines $null)
            }
        } else {
            $msg = "No preview: binary file or bigger than $(Format-Size $TextLimit)."
            Set-PreviewText $ConfSide $msg $null
            if ($orig) { Set-PreviewText $OrigSide $msg $null }
        }
    } catch {
        $verdict += "   (Preview failed: $($_.Exception.Message))"
    }
    $lblVerdict.Text = $verdict.Trim()
    $lblVerdict.ForeColor = $color
}

# ================================================================ list

function Show-ConflictList([int]$selectIndex = -1) {
    $script:All = @($script:All | Where-Object { Test-Path -LiteralPath $_.ConflictPath })
    $f = $txtFilter.Text.Trim()
    $shown = @(if ($f) { $script:All | Where-Object { $_.ConflictPath -like "*$f*" } } else { $script:All })

    $lv.BeginUpdate()
    $lv.Items.Clear(); $lv.Groups.Clear()
    $groups = @{}
    foreach ($c in $shown) {
        $g = $groups[$c.Folder.Label]
        if (-not $g) {
            $count = @($shown | Where-Object { $_.Folder.Label -eq $c.Folder.Label }).Count
            $g = New-Object System.Windows.Forms.ListViewGroup("$($c.Folder.Label)  -  $($c.Folder.Path)   ($count)")
            [void]$lv.Groups.Add($g); $groups[$c.Folder.Label] = $g
        }
        $it = New-Object System.Windows.Forms.ListViewItem($c.Relative)
        [void]$it.SubItems.Add($c.ConflictTime.ToString("yyyy-MM-dd HH:mm"))
        [void]$it.SubItems.Add(($c.Device -replace ' \[.*$', ''))
        [void]$it.SubItems.Add((Format-Size $c.Size))
        $it.Group = $g; $it.Tag = $c; $it.ToolTipText = $c.ConflictPath
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
    $lv.ShowItemToolTips = $true

    $bytes = ($shown | Measure-Object -Property Size -Sum).Sum; if (-not $bytes) { $bytes = 0 }
    $lblCount.Text = $(if ($f) { "$($shown.Count) of $($script:All.Count) conflicts" } else { "$($script:All.Count) conflicts" }) + "  ($(Format-Size $bytes) in conflict copies)"
    if ($selectIndex -ge 0 -and $lv.Items.Count -gt 0) {
        $i = [Math]::Min($selectIndex, $lv.Items.Count - 1)
        $lv.Items[$i].Selected = $true; $lv.Items[$i].EnsureVisible(); $lv.Focus() | Out-Null
    } else { Show-Selection }
}

function Start-Scan {
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $btnRescan.Enabled = $false; $split.Enabled = $false; $txtFilter.Enabled = $false
    $found = New-Object System.Collections.ArrayList
    Move-ScanBox; $scanBox.Visible = $true; $scanBox.BringToFront()
    try {
        $roots = @(Get-ScanRoots)
        $i = 0
        foreach ($root in $roots) {
            $i++
            $script:scanLabel = "Folder $i of $($roots.Count):  $($root.Label)"
            $script:scanBefore = $found.Count
            $scanText.Text = "$($script:scanLabel)`n$($found.Count) conflicts found so far"
            $status.Text = "Scanning $($root.Label)  ($($root.Path))..."
            [System.Windows.Forms.Application]::DoEvents()
            $progress = {
                param($dirs, $inFolder)
                if ($script:Closing) { throw "window closed" }
                $scanText.Text = "$($script:scanLabel)  -  {0:n0} folders checked`n{1} conflicts found so far" -f $dirs, ($script:scanBefore + $inFolder)
                [System.Windows.Forms.Application]::DoEvents()
            }
            foreach ($c in @(Find-ConflictsIn $root $progress)) { [void]$found.Add($c) }
        }
        $status.Text = "Scan finished at $(Get-Date -Format 'HH:mm:ss')." + $(if (-not $Api) { "  Syncthing isn't reachable, so 'who edited it' and rescans are unavailable." } else { "" })
    } catch {
        $status.Text = "Scan failed: $($_.Exception.Message)"
    }
    $script:All = @($found | Sort-Object { $_.Folder.Label }, Relative, ConflictTime)
    if ($script:Closing) { return }
    $scanBox.Visible = $false
    $split.Enabled = $true; $txtFilter.Enabled = $true
    Show-ConflictList 0
    $btnRescan.Enabled = $true
    $form.Cursor = [System.Windows.Forms.Cursors]::Default
}

# ================================================================ actions

function Invoke-Keep([string]$choice) {
    $sel = @($script:Selected)
    if (-not $sel) { return }
    $words = @{ Original = "keep the ORIGINAL"; Conflict = "keep the CONFLICT COPY"; Both = "keep BOTH copies" }[$choice]

    if ($sel.Count -gt 1) {
        $answer = [System.Windows.Forms.MessageBox]::Show("$($sel.Count) conflicts: $words for every one?`n`n$(if ($BackupRoot) { "Copies you don't keep are moved to $BackupRoot\$Today." } else { "Copies you don't keep go to the Recycle Bin." })", "Syncthing conflicts", "YesNo", "Question")
        if ($answer -ne "Yes") { return }
    } elseif ($choice -eq "Original" -and -not (Test-Path -LiteralPath $sel[0].OriginalPath)) {
        $answer = [System.Windows.Forms.MessageBox]::Show("The original is missing, so keeping it means this file will no longer be in the folder (the conflict copy goes to the Recycle Bin).`n`nContinue?", "Syncthing conflicts", "YesNo", "Warning")
        if ($answer -ne "Yes") { return }
    }

    $index = if ($lv.SelectedIndices.Count) { $lv.SelectedIndices[0] } else { 0 }
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    Clear-Details   # let go of any previewed picture before moving files
    $ok = 0; $errors = @(); $freed = 0
    foreach ($c in $sel) {
        # Space this frees: the copy that goes away.
        $gone = 0
        if ($choice -eq "Original") { $gone = $c.Size }
        elseif ($choice -eq "Conflict" -and (Test-Path -LiteralPath $c.OriginalPath)) { $gone = (Get-Item -LiteralPath $c.OriginalPath -Force).Length }
        try { Resolve-Conflict $c $choice *> $null; $ok++; $freed += $gone }
        catch { $errors += "$($c.ConflictPath)`n    $($_.Exception.Message)" }
    }
    $form.Cursor = [System.Windows.Forms.Cursors]::Default
    $script:FreedTotal += $freed
    $where = if ($choice -eq "Both") { "Conflict copies were renamed to normal names." }
             elseif ($BackupRoot) { "The other copies were moved to $BackupRoot\$Today." }
             else { "The other copies are in the Recycle Bin. Empty it to get the space back." }
    $status.Text = "Done: $words for $ok file(s), $(Format-Size $freed). $where   (This session: $(Format-Size $script:FreedTotal))"
    if ($errors) { Show-Message ("Some files could not be changed:`n`n" + ($errors -join "`n`n")) }
    Show-ConflictList $index
}

$btnKeepOrig.add_Click({ Invoke-Keep "Original" })
$btnKeepConf.add_Click({ Invoke-Keep "Conflict" })
$btnKeepBoth.add_Click({ Invoke-Keep "Both" })
$btnOpenOrig.add_Click({ try { Invoke-Item -LiteralPath $script:Selected[0].OriginalPath } catch { Show-Message $_.Exception.Message } })
$btnOpenConf.add_Click({ try { Invoke-Item -LiteralPath $script:Selected[0].ConflictPath } catch { Show-Message $_.Exception.Message } })
$btnExplorer.add_Click({ Start-Process explorer.exe -ArgumentList "/select,`"$($script:Selected[0].ConflictPath)`"" })
$btnBackups.add_Click({
    try {
        if ($BackupRoot) {
            if (Test-Path -LiteralPath $BackupRoot) { Invoke-Item -LiteralPath $BackupRoot } else { Show-Message "Nothing moved there yet: $BackupRoot" "Information" }
        } else { Start-Process explorer.exe -ArgumentList "shell:RecycleBinFolder" }
    } catch { Show-Message $_.Exception.Message }
})
$btnRescan.add_Click({ Start-Scan })
$txtFilter.add_TextChanged({ Show-ConflictList })
$lv.add_SelectedIndexChanged({ Show-Selection })
# Put the divider at 640px once the window is big enough (it isn't while minimized).
$script:SplitSet = $false
function Set-Splitter {
    if ($script:SplitSet -or $form.WindowState -eq "Minimized") { return }
    $want = [Math]::Min(640, $split.Width - $split.Panel2MinSize - $split.SplitterWidth)
    if ($want -gt $split.Panel1MinSize) { $split.SplitterDistance = $want; $script:SplitSet = $true }
}
$form.add_Resize({ Set-Splitter })
$form.add_Shown({ Set-Splitter; Set-Buttons; Start-Scan })

[void]$form.ShowDialog()
