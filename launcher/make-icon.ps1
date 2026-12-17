# Draws app.ico: two overlapping documents (blue = original, orange = conflict copy)
# with a green check mark. Writes a multi-size .ico with PNG images inside.
Add-Type -AssemblyName System.Drawing

function New-IconImage([int]$s) {
    $bmp = New-Object System.Drawing.Bitmap $s, $s
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = "AntiAlias"; $g.Clear([System.Drawing.Color]::Transparent)
    $u = $s / 32.0   # drawn on a 32x32 grid, scaled

    function Doc($x, $y, $fill, $line) {
        $w = 15 * $u; $h = 19 * $u; $fold = 5 * $u
        $pts = [System.Drawing.PointF[]]@(
            (New-Object System.Drawing.PointF ($x * $u), ($y * $u)),
            (New-Object System.Drawing.PointF ($x * $u + $w - $fold), ($y * $u)),
            (New-Object System.Drawing.PointF ($x * $u + $w), ($y * $u + $fold)),
            (New-Object System.Drawing.PointF ($x * $u + $w), ($y * $u + $h)),
            (New-Object System.Drawing.PointF ($x * $u), ($y * $u + $h)))
        $g.FillPolygon((New-Object System.Drawing.SolidBrush $fill), $pts)
        $pen = New-Object System.Drawing.Pen $line, ([Math]::Max(1, 1.2 * $u))
        $g.DrawPolygon($pen, $pts)
        if ($s -ge 32) {   # text lines on bigger sizes
            $lp = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(200, 255, 255, 255)), ([Math]::Max(1, 1.3 * $u))
            foreach ($ly in 7, 10, 13) { $g.DrawLine($lp, ($x + 3) * $u, ($y + $ly) * $u, ($x + 11) * $u, ($y + $ly) * $u) }
        }
    }
    Doc 3 3 ([System.Drawing.Color]::FromArgb(70, 130, 180)) ([System.Drawing.Color]::FromArgb(40, 90, 140))     # original (back)
    Doc 13 8 ([System.Drawing.Color]::FromArgb(255, 140, 0)) ([System.Drawing.Color]::FromArgb(200, 100, 0))     # conflict copy (front)

    # green check badge
    $r = 8.5 * $u; $cx = 23.5 * $u; $cy = 23.5 * $u
    $g.FillEllipse((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(34, 139, 34))), $cx - $r, $cy - $r, 2 * $r, 2 * $r)
    $g.DrawEllipse((New-Object System.Drawing.Pen ([System.Drawing.Color]::White), ([Math]::Max(1, 1.2 * $u))), $cx - $r, $cy - $r, 2 * $r, 2 * $r)
    $cp = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), ([Math]::Max(1.5, 2.2 * $u))
    $cp.StartCap = "Round"; $cp.EndCap = "Round"; $cp.LineJoin = "Round"
    $g.DrawLines($cp, [System.Drawing.PointF[]]@(
        (New-Object System.Drawing.PointF ($cx - 4 * $u), ($cy + 0.2 * $u)),
        (New-Object System.Drawing.PointF ($cx - 1.2 * $u), ($cy + 3 * $u)),
        (New-Object System.Drawing.PointF ($cx + 4.2 * $u), ($cy - 3 * $u))))
    $g.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    , $ms.ToArray()
}

$sizes = 16, 24, 32, 48, 64, 256
$images = foreach ($s in $sizes) { , (New-IconImage $s) }
$out = New-Object System.IO.MemoryStream
$bw = New-Object System.IO.BinaryWriter $out
$bw.Write([UInt16]0); $bw.Write([UInt16]1); $bw.Write([UInt16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $images[$i].Length
    $bw.Write([byte]($s % 256)); $bw.Write([byte]($s % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([UInt16]1); $bw.Write([UInt16]32); $bw.Write([UInt32]$len); $bw.Write([UInt32]$offset)
    $offset += $len
}
foreach ($img in $images) { $bw.Write($img) }
$bw.Flush()
[System.IO.File]::WriteAllBytes((Join-Path $PSScriptRoot "app.ico"), $out.ToArray())
# preview for checking the design
[System.IO.File]::WriteAllBytes((Join-Path $env:TEMP "syncthing-conflicts-icon-256.png"), $images[-1])
"wrote app.ico"
