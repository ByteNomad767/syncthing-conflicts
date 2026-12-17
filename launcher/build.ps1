# Builds "Syncthing Conflicts.exe" (in the folder above this one) from Launcher.cs,
# using the C# compiler that ships with Windows (.NET Framework 4). Nothing to install.
$ErrorActionPreference = "Stop"
$csc = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe" }
$out = Join-Path (Split-Path $PSScriptRoot -Parent) "Syncthing Conflicts.exe"
& $csc /nologo /target:winexe /optimize+ /platform:anycpu "/win32icon:$PSScriptRoot\app.ico" "/out:$out" `
    /reference:System.Windows.Forms.dll "$PSScriptRoot\Launcher.cs"
if ($LASTEXITCODE -ne 0) { throw "csc failed with exit code $LASTEXITCODE" }
"built $out"
