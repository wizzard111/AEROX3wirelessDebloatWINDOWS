# Aerox Lite installer for Windows (started by "Install Aerox Lite.bat").
# Per-user install, no administrator rights: %LOCALAPPDATA%\Programs\AeroxLite,
# Start menu (and optional desktop) shortcut, entry in Settings > Apps for uninstalling.
# Uses the ready-made program folder next to this script (release download) or builds it from source.
param(
    [switch]$Yes,
    [switch]$NoLaunch,
    [string]$InstallDir = "$env:LOCALAPPDATA\Programs\AeroxLite",
    [string]$StartMenuDir = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs",
    [string]$DesktopDir = [Environment]::GetFolderPath("Desktop"),
    [string]$UninstallKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\AeroxLite",
    [string]$RunKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
)
$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$isRelease = Test-Path (Join-Path $here "AeroxLite\AeroxLite.exe")
$root = if ($isRelease) { (Resolve-Path (Join-Path $here "..")).Path } else { (Resolve-Path (Join-Path $here "..\..")).Path }
$log = Join-Path $root "install.log"
try { Start-Transcript -Path $log -Force | Out-Null } catch { }

function Step([string]$text) { Write-Host ""; Write-Host "==> $text" -ForegroundColor Cyan }
function Ask([string]$question) {
    if ($Yes) { return $true }
    $a = Read-Host "$question [Y/n]"
    return (-not $a) -or ($a -match '^[Yy]')
}
function Fail([string]$text) {
    Write-Host ""; Write-Host "Installation failed: $text" -ForegroundColor Red
    Write-Host "Full log: $log"
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}

Write-Host "================================================"
Write-Host "  Aerox Lite installer"
Write-Host ("  " + (Get-CimInstance Win32_OperatingSystem).Caption + ", " + $env:PROCESSOR_ARCHITECTURE)
Write-Host "================================================"

# ---------------------------------------------------------------- 1. SteelSeries GG
$gg = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like "SteelSeriesGG*" -or $_.ProcessName -like "SteelSeriesEngine*" }
# The installer does not close other programs itself: the user quits GG (closing other processes is
# something antivirus behaviour monitors hold against a script).
if ($gg) {
    Step "SteelSeries GG is running"
    Write-Host "It overwrites the mouse settings and lighting while it runs."
    Write-Host "Quit it: right-click its icon next to the clock > Exit."
    Write-Host "To stop it from starting with Windows: Task Manager > Startup apps > SteelSeries GG > Disable."
    if (-not $Yes) { Read-Host "Press Enter to continue" | Out-Null }
}

# ---------------------------------------------------------------- 2. the program
. (Join-Path $here "build.ps1")
if ($isRelease) {
    $exe = Join-Path $here "AeroxLite\AeroxLite.exe"
    Step "Using the ready-made program from this download"
} else {
    $exe = Join-Path $root "build\dist\AeroxLite\AeroxLite.exe"
    if (Test-AeroxExe $exe) {
        Step "Using the program built earlier ($exe)"
    } else {
        Step "Looking for Python 3.10 - 3.14 with Tcl/Tk"
        $py = Find-Python
        if ($py) {
            Write-Host "Found Python $($py.Version): $($py.Path)"
        } else {
            Write-Host "No suitable Python found. The official installer from python.org (about 30 MB) is needed once."
            if (-not (Ask "Download and install it now (for your user only, no admin rights)?")) { Fail "Python is required." }
            Step "Finding the latest Python 3.14 release"
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $listing = (Invoke-WebRequest -UseBasicParsing "https://www.python.org/ftp/python/").Content
            $versions = [regex]::Matches($listing, 'href="(3\.14\.\d+)/"') | ForEach-Object { [version]$_.Groups[1].Value } | Sort-Object -Descending
            $url = $null
            foreach ($v in $versions) {
                $candidate = "https://www.python.org/ftp/python/$v/python-$v-amd64.exe"
                try { Invoke-WebRequest -UseBasicParsing -Method Head $candidate | Out-Null; $url = $candidate; break } catch { }
            }
            if (-not $url) { Fail "could not find the Python installer. Install Python from https://www.python.org/downloads/windows/ and run this again." }
            $setup = Join-Path $env:TEMP "python-setup-aerox.exe"
            Step "Downloading $url"
            Invoke-WebRequest -UseBasicParsing $url -OutFile $setup
            Step "Installing Python (this takes a minute)"
            $p = Start-Process $setup -ArgumentList "/quiet InstallAllUsers=0 InstallLauncherAllUsers=0 Include_tcltk=1 Include_launcher=1 Include_test=0 PrependPath=0" -Wait -PassThru
            Remove-Item $setup -ErrorAction SilentlyContinue
            if ($p.ExitCode -ne 0) { Fail "the Python installer returned code $($p.ExitCode)" }
            $py = Find-Python
            if (-not $py) { Fail "Python was installed but could not be found. See $log" }
            Write-Host "Python $($py.Version) is ready."
        }
        Step "Building Aerox Lite (takes a few minutes the first time)"
        try { $exe = @(Invoke-AeroxBuild $root $py.Path)[-1] } catch { Fail "$_" }
    }
}
if (-not (Test-AeroxExe $exe)) { Fail "the program failed its self-test" }

# ---------------------------------------------------------------- 3. install for this user
Step "Installing to $InstallDir"
# Close the copy being replaced (only the one running from the install folder, not a portable copy elsewhere).
Get-Process AeroxLite -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -and $_.Path.StartsWith($InstallDir, [StringComparison]::OrdinalIgnoreCase) } |
    Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500
# The program is a folder (AeroxLite.exe + _internal). Replace the previous version completely.
if (Test-Path $InstallDir) {
    Get-ChildItem $InstallDir -Force | Where-Object { $_.Name -ne "uninstall.ps1" } | Remove-Item -Recurse -Force
}
New-Item -ItemType Directory -Force $InstallDir | Out-Null
Copy-Item (Join-Path (Split-Path $exe) "*") $InstallDir -Recurse -Force
$target = Join-Path $InstallDir "AeroxLite.exe"
Copy-Item (Join-Path $here "uninstall.ps1") (Join-Path $InstallDir "uninstall.ps1") -Force
# The updater, started from the Start menu later (no download, so Windows asks nothing).
$updatePs1 = Join-Path $InstallDir "update.ps1"
if (Test-Path (Join-Path $here "update.ps1")) { Copy-Item (Join-Path $here "update.ps1") $updatePs1 -Force }
# The icon as its own file: Windows caches shortcut icons by the file they come from, so after an
# update a shortcut to the same AeroxLite.exe could keep showing the old picture.
$icon = "$target,0"
if (Test-Path (Join-Path $here "AeroxLite.ico")) {
    Copy-Item (Join-Path $here "AeroxLite.ico") (Join-Path $InstallDir "AeroxLite.ico") -Force
    $icon = Join-Path $InstallDir "AeroxLite.ico"
}
# Small launchers in the install folder: shortcuts and Settings > Apps start these instead of
# PowerShell with command-line options (such shortcuts are a classic sign of malware to antivirus programs).
$updateCmd = Join-Path $InstallDir "Update Aerox Lite.cmd"
$uninstallCmd = Join-Path $InstallDir "Uninstall Aerox Lite.cmd"
if (Test-Path (Join-Path $here "Update Aerox Lite.cmd")) { Copy-Item (Join-Path $here "Update Aerox Lite.cmd") $updateCmd -Force }
# One line: cmd has read it all before uninstall.ps1 deletes this file together with the folder.
Set-Content -LiteralPath $uninstallCmd -Encoding ASCII -Value @(
    '@echo off', 'title Aerox Lite uninstaller',
    'copy /y "%~dp0uninstall.ps1" "%TEMP%\aerox-lite-uninstall.ps1" >nul & powershell -NoProfile -ExecutionPolicy Bypass -File "%TEMP%\aerox-lite-uninstall.ps1" %* & del "%TEMP%\aerox-lite-uninstall.ps1" >nul 2>&1 & pause & exit /b')

Step "Creating shortcuts"
$shell = New-Object -ComObject WScript.Shell
function New-Shortcut([string]$path) {
    $s = $shell.CreateShortcut($path)
    $s.TargetPath = $target; $s.WorkingDirectory = $InstallDir; $s.IconLocation = $icon
    $s.Description = "SteelSeries Aerox 3 Wireless settings"
    $s.Save()
}
New-Item -ItemType Directory -Force $StartMenuDir | Out-Null
New-Shortcut (Join-Path $StartMenuDir "Aerox Lite.lnk")
Write-Host "Start menu: Aerox Lite"
if ((Test-Path $updatePs1) -and (Test-Path $updateCmd)) {
    $s = $shell.CreateShortcut((Join-Path $StartMenuDir "Update Aerox Lite.lnk"))
    $s.TargetPath = $updateCmd
    $s.WorkingDirectory = $InstallDir; $s.IconLocation = $icon
    $s.Description = "Installs the newest version of Aerox Lite; the settings are kept"
    $s.Save()
    Write-Host "Start menu: Update Aerox Lite"
}
if (Ask "Also put a shortcut on the desktop?") {
    try {
        New-Item -ItemType Directory -Force $DesktopDir | Out-Null
        New-Shortcut (Join-Path $DesktopDir "Aerox Lite.lnk"); Write-Host "Desktop: Aerox Lite"
    } catch { Write-Host "Could not create the desktop shortcut ($_); the Start menu entry works." }
}
# Let Explorer redraw shortcut icons now instead of using its cached ones.
try { Start-Process "$env:SystemRoot\System32\ie4uinit.exe" -ArgumentList "-show" -WindowStyle Hidden -Wait -ErrorAction Stop } catch { }

Step "Registering in Settings > Apps (for uninstalling)"
$uninstall = '"' + $uninstallCmd + '"'
New-Item -Force $UninstallKey | Out-Null
$props = @{
    DisplayName = "Aerox Lite"; DisplayVersion = "5.3.0"; Publisher = "reflex"
    DisplayIcon = ($icon -replace ',0$', ''); InstallLocation = $InstallDir; UninstallString = $uninstall
    URLInfoAbout = "https://github.com/wizzard111/AEROX3wirelessDebloatWINDOWS"
}
foreach ($k in $props.Keys) { New-ItemProperty -Path $UninstallKey -Name $k -Value $props[$k] -PropertyType String -Force | Out-Null }
foreach ($k in "NoModify", "NoRepair") { New-ItemProperty -Path $UninstallKey -Name $k -Value 1 -PropertyType DWord -Force | Out-Null }
$kb = [int]((Get-ChildItem $InstallDir -Recurse -File | Measure-Object Length -Sum).Sum / 1KB)
New-ItemProperty -Path $UninstallKey -Name EstimatedSize -Value $kb -PropertyType DWord -Force | Out-Null
# Installed earlier with AeroxLite-Setup.exe: its uninstaller went with the old folder, so its entry goes too.
Remove-Item -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{40CDDBA9-6423-495D-8926-DA538D6900B6}_is1" -Recurse -Force -ErrorAction SilentlyContinue

# "Start with Windows" from an older copy (e.g. in Downloads) is moved to the installed one by the
# program itself on its next start; the installer does not write autostart entries.

# ---------------------------------------------------------------- 4. start
if (-not $NoLaunch) {
    Step "Starting Aerox Lite"
    Start-Process $target -WorkingDirectory $InstallDir
}
Write-Host ""
Write-Host "Aerox Lite is installed. Open it from the Start menu: Aerox Lite."
Write-Host "  * Tick 'Start with Windows' in the app to start it automatically."
Write-Host "  * Click 'SAVE TO MOUSE' after changing settings."
Write-Host "  * To update it: Start menu > Update Aerox Lite (your settings are kept)."
Write-Host "  * To remove it: Settings > Apps > Aerox Lite > Uninstall (or 'Uninstall Aerox Lite.bat')."
try { Stop-Transcript | Out-Null } catch { }
