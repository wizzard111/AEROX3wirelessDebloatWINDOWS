# Aerox Lite updater for Windows (started by "Update Aerox Lite.bat").
# 1. asks GitHub for the latest release and compares it with the installed version;
# 2. backs up the settings (%APPDATA%\AeroxLite);
# 3. downloads the release (AeroxLite-Setup.exe, or the zip of older releases), checks its SHA-256 and installs it
#    (it replaces the old program folder completely, so nothing of the old version is left);
# 4. makes sure every setting is still there (restores from the backup otherwise),
#    deletes the download and starts the app again if it was running.
# No administrator rights needed.
# Options: -Check   only report whether an update exists (exit code 2 = update available)
#          -Force   reinstall even when the installed version is the latest
#          -Yes     no questions
#          -Package <file>      install an already downloaded AeroxLite-Setup.exe or release zip (no internet needed)
#          -NoLaunch            do not start the app afterwards
#          -Pause               wait for Enter at the end (the Start menu shortcut uses it)
param(
    [switch]$Check,
    [switch]$Force,
    [switch]$Yes,
    [switch]$NoLaunch,
    [switch]$Pause,
    [string]$Package = "",
    [string]$InstallDir = "$env:LOCALAPPDATA\Programs\AeroxLite",
    [string]$SettingsDir = "$env:APPDATA\AeroxLite",
    [string]$BackupRoot = "$env:LOCALAPPDATA\AeroxLite-updater\backups",
    [string]$StartMenuDir = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs",
    [string]$DesktopDir = [Environment]::GetFolderPath("Desktop"),
    [string]$UninstallKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\AeroxLite",
    [string]$RunKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
    [string]$Api = "https://api.github.com/repos/wizzard111/AEROX3wirelessDebloatWINDOWS/releases/latest"
)

# ---------------------------------------------------------------- what differs between the apps
$AppName = "Aerox Lite"
$SetupAsset = "AeroxLite-Setup.exe"   # Inno Setup installer (preferred)
$Asset = "AeroxLite-windows.zip"      # older releases: zip with app\install.ps1
# Settings > Apps entry written by AeroxLite-Setup.exe (Inno Setup AppId)
$InnoKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{40CDDBA9-6423-495D-8926-DA538D6900B6}_is1"
$ExeName = "AeroxLite.exe"
$DesktopLnk = Join-Path $DesktopDir "Aerox Lite.lnk"
$KeepBackups = 3
$SkipInBackup = @("log.txt*", "*.log", "*.lock", "logs")       # logs are not settings
# Arguments for the release's install.ps1 (it asks nothing with -Yes).
function Get-InstallerArgs {
    @("-Yes", "-NoLaunch", "-InstallDir", $InstallDir, "-StartMenuDir", $StartMenuDir,
      "-DesktopDir", $DesktopDir, "-UninstallKey", $UninstallKey, "-RunKey", $RunKey)
}
function Test-Installed { Test-Path -LiteralPath (Join-Path $InstallDir $ExeName) }
function Test-Running {
    @(Get-Process ([IO.Path]::GetFileNameWithoutExtension($ExeName)) -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($InstallDir, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
}
function Start-App {
    $exe = Join-Path $InstallDir $ExeName
    if (Test-Path -LiteralPath $exe) { Start-Process $exe -WorkingDirectory $InstallDir }
}

# ---------------------------------------------------------------- common part (same in every app)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # Windows PowerShell draws progress very slowly
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Step([string]$text) { Write-Host ""; Write-Host "==> $text" -ForegroundColor Cyan }
function Info([string]$text) { Write-Host "    $text" }
function Fail([string]$text) {
    Write-Host ""; Write-Host "Update failed: $text" -ForegroundColor Red
    if ($script:backup) { Write-Host "Your settings are backed up in $script:backup" }
    exit 1
}
function Ask([string]$question) {
    if ($Yes) { return $true }
    $a = Read-Host "$question [Y/n]"
    return (-not $a) -or ($a -match '^[Yy]')
}
# "v5.1.0" / "5.1" -> [version]; $null when it is not a version number.
function ConvertTo-Version([string]$text) {
    $m = [regex]::Match("$text", '\d+(\.\d+){0,3}')
    if (-not $m.Success) { return $null }
    $v = $m.Value; while (($v.Split('.')).Count -lt 2) { $v += ".0" }
    return [version]$v
}
# Relative paths of the files that count as settings (logs and locks left out).
function Get-SettingFiles([string]$dir) {
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    $dir = (Resolve-Path -LiteralPath $dir).Path.TrimEnd('\')
    @(Get-ChildItem -LiteralPath $dir -Recurse -Force -File | ForEach-Object {
        $rel = $_.FullName.Substring($dir.Length + 1)
        $skip = $false
        foreach ($part in $rel.Split('\')) { foreach ($p in $SkipInBackup) { if ($part -like $p) { $skip = $true } } }
        if (-not $skip) { $rel }
    })
}
function Copy-Files([string]$from, [string]$to, [string[]]$files) {
    foreach ($rel in $files) {
        $dst = Join-Path $to $rel
        $parent = Split-Path $dst
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force $parent | Out-Null }
        Copy-Item -LiteralPath (Join-Path $from $rel) $dst -Force
    }
}
function Save-Download([string]$url, [string]$file) {
    $curl = Join-Path $env:SystemRoot "System32\curl.exe"   # Windows 10 1803+: fast, shows progress
    if (Test-Path $curl) {
        & $curl -fL --retry 3 --retry-delay 2 --progress-bar -A "$AppName-updater" -o $file $url
        if ($LASTEXITCODE -ne 0) { throw "download failed (curl exit code $LASTEXITCODE)" }
    } else {
        Invoke-WebRequest -UseBasicParsing -UserAgent "$AppName-updater" $url -OutFile $file
    }
}

Write-Host "================================================"
Write-Host "  $AppName updater"
Write-Host "================================================"

$work = $null; $owned = $false
try {
    # One updater at a time.
    $mutex = New-Object Threading.Mutex($false, "Local\$($AppName -replace '\W', '')-updater")
    try { $owned = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
    if (-not $owned) { Fail "another update of $AppName is already running" }

    # ------------------------------------------------------------ 1. versions
    $installedText = (Get-ItemProperty -Path $InnoKey -ErrorAction SilentlyContinue).DisplayVersion
    if (-not $installedText) { $installedText = (Get-ItemProperty -Path $UninstallKey -ErrorAction SilentlyContinue).DisplayVersion }
    $isInstalled = Test-Installed
    $installed = if ($isInstalled) { ConvertTo-Version $installedText } else { $null }
    Info ("Installed: " + $(if (-not $isInstalled) { "not installed" } elseif ($installedText) { "v$installedText" } else { "unknown version" }))

    $download = $null; $digest = $null; $latestText = $null; $fallback = $null; $fileName = $Asset
    if ($Package) {
        if (-not (Test-Path -LiteralPath $Package)) { Fail "file not found: $Package" }
        $Package = (Resolve-Path -LiteralPath $Package).Path
        Info "Package:   $Package"
    } else {
        $release = $null
        try { $release = Invoke-RestMethod -UseBasicParsing -Uri $Api -Headers @{ "User-Agent" = "$AppName-updater"; "Accept" = "application/vnd.github+json" } -TimeoutSec 30 }
        catch { }
        if ($release -and $release.tag_name) {
            $latestText = "$($release.tag_name)".TrimStart('v', 'V')
            $a = @($release.assets | Where-Object { $_.name -eq $SetupAsset })[0]
            if (-not $a) { $a = @($release.assets | Where-Object { $_.name -eq $Asset })[0] }
            if (-not $a) { Fail "release $($release.tag_name) has neither $SetupAsset nor $Asset" }
            $download = $a.browser_download_url; $fileName = $a.name
            if ("$($a.digest)" -match '^sha256:([0-9a-fA-F]{64})$') { $digest = $Matches[1].ToUpperInvariant() }
            Info "Latest:    v$latestText ($([math]::Round($a.size / 1MB, 1)) MB)"
        } else {
            # The GitHub API answers 60 questions an hour per address; the release page names the latest version too.
            $repo = [regex]::Match($Api, 'repos/([^/]+/[^/]+)/').Groups[1].Value
            $page = ""
            try {
                $req = [Net.HttpWebRequest]::Create("https://github.com/$repo/releases/latest")
                $req.Method = "HEAD"; $req.UserAgent = "$AppName-updater"; $req.Timeout = 30000
                $resp = $req.GetResponse(); $page = $resp.ResponseUri.AbsoluteUri; $resp.Close()
            } catch { Fail "could not ask GitHub for the latest version ($($_.Exception.Message)). Check the internet connection." }
            if ($page -notmatch '/releases/tag/([^/?#]+)') { Fail "GitHub did not say which version is the latest" }
            $tag = $Matches[1]
            $latestText = $tag.TrimStart('v', 'V')
            # Without the API the asset list is unknown: the installer first, the zip when the release has none.
            $download = "https://github.com/$repo/releases/download/$tag/$SetupAsset"; $fileName = $SetupAsset
            $fallback = "https://github.com/$repo/releases/download/$tag/$Asset"
            Info "Latest:    v$latestText"
        }

        $latest = ConvertTo-Version $latestText
        $upToDate = $installed -and $latest -and ($installed -ge $latest)
        if ($Check) {
            if ($upToDate) { Write-Host "$AppName is up to date."; exit 0 }
            Write-Host "An update is available: v$latestText"; exit 2
        }
        if ($upToDate -and -not $Force) {
            Write-Host ""; Write-Host "$AppName is up to date. (-Force reinstalls it.)" -ForegroundColor Green
            exit 0
        }
    }
    if ($Check) { Fail "-Check needs the internet (it cannot be used with -Package)" }
    $what = if ($latestText) { "v$latestText" } else { "the package" }
    if (-not (Ask "Install $what now? Your settings are kept.")) { Write-Host "Nothing changed."; exit 0 }

    $work = Join-Path $env:TEMP ("$($AppName -replace '\W', '')-update-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Force $work | Out-Null

    # ------------------------------------------------------------ 2. download (before closing the app)
    if (-not $Package) {
        Step "Downloading $fileName"
        $Package = Join-Path $work $fileName
        try { Save-Download $download $Package }
        catch {
            if (-not $fallback) { Fail "$_" }
            Info "This release has no $SetupAsset; downloading $Asset instead."
            $Package = Join-Path $work $Asset
            try { Save-Download $fallback $Package } catch { Fail "$_" }
        }
        if ($digest) {
            $hash = (Get-FileHash -LiteralPath $Package -Algorithm SHA256).Hash
            if ($hash -ne $digest) { Fail "the download is damaged (SHA-256 does not match). Try again." }
            Info "SHA-256 checked"
        }
    }
    $setup = $Package -like "*.exe"
    if ($setup) {
        if (-not $latestText) { $latestText = (Get-Item -LiteralPath $Package).VersionInfo.ProductVersion }
    } else {
        Step "Unpacking"
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $unpacked = Join-Path $work "release"
        try { [IO.Compression.ZipFile]::ExtractToDirectory($Package, $unpacked) } catch { Fail "cannot unpack $Package ($($_.Exception.Message))" }
        $installer = Get-ChildItem -LiteralPath $unpacked -Recurse -Filter "install.ps1" |
            Where-Object { $_.Directory.Name -eq "app" } | Select-Object -First 1
        if (-not $installer) { Fail "this is not a $AppName release (app\install.ps1 is missing)" }
        if (-not $latestText) {   # -Package: the version comes from the release itself, when it says
            $vf = Join-Path $installer.DirectoryName "VERSION"
            if (Test-Path $vf) { $latestText = (Get-Content $vf -Raw).Trim() }
        }
    }

    # ------------------------------------------------------------ 3. settings backup
    $settingFiles = Get-SettingFiles $SettingsDir
    if ($settingFiles.Count) {
        Step "Backing up the settings"
        $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $script:backup = Join-Path $BackupRoot ("$stamp" + $(if ($installedText) { "-v$installedText" }))
        Copy-Files $SettingsDir $script:backup $settingFiles
        Info "$($settingFiles.Count) files -> $script:backup"
        # Only the newest backups are kept.
        Get-ChildItem -LiteralPath $BackupRoot -Directory | Sort-Object Name -Descending |
            Select-Object -Skip $KeepBackups | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    } else {
        Info "No settings yet: nothing to back up."
    }

    # ------------------------------------------------------------ 4. install
    $wasRunning = Test-Running
    $hadDesktopLnk = Test-Path -LiteralPath $DesktopLnk
    Step "Installing $AppName $(if ($latestText) { "v$latestText" })"
    if ($wasRunning) { Info "$AppName is running: it is closed for the update and started again afterwards." }
    if ($setup) {
        # Silent Inno Setup: closes the running app itself, keeps the desktop shortcut choice.
        $log = Join-Path $work "setup.log"
        $tasks = if ($hadDesktopLnk) { "desktopicon" } else { "!desktopicon" }
        $p = Start-Process -FilePath $Package -Wait -PassThru -ArgumentList @(
            "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/NOCANCEL", "/MERGETASKS=`"$tasks`"", "/LOG=`"$log`"")
        if ($p.ExitCode -ne 0) {
            if (Test-Path $log) { Get-Content $log -Tail 15 | ForEach-Object { Info $_ } }
            Fail "the installer stopped with code $($p.ExitCode)"
        }
    } else {
        & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $installer.FullName @(Get-InstallerArgs)
        if ($LASTEXITCODE -ne 0) { Fail "the installer stopped with code $LASTEXITCODE (see the messages above)" }
        # The installer answers "yes" to the desktop shortcut question; keep the user's earlier choice.
        if (-not $hadDesktopLnk -and (Test-Path -LiteralPath $DesktopLnk)) { Remove-Item -LiteralPath $DesktopLnk -Force }
        if ($latestText -and (Test-Path $UninstallKey)) {
            Set-ItemProperty -Path $UninstallKey -Name DisplayVersion -Value $latestText
        }
    }

    # ------------------------------------------------------------ 5. settings check
    if ($settingFiles.Count) {
        Step "Checking the settings"
        $missing = @($settingFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $SettingsDir $_)) })
        if ($missing.Count) {
            Copy-Files $script:backup $SettingsDir $missing
            Info "Restored from the backup: $($missing -join ', ')"
        } else {
            Info "All $($settingFiles.Count) files are in place."
        }
    }

    if ($wasRunning -and -not $NoLaunch) { Step "Starting $AppName"; Start-App }
    Write-Host ""
    Write-Host "$AppName is updated$(if ($latestText) { " to v$latestText" }). Settings kept." -ForegroundColor Green
    exit 0
} finally {
    if ($work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    if ($owned) { $mutex.ReleaseMutex() }
    if ($Pause) { Write-Host ""; Read-Host "Press Enter to close this window" | Out-Null }
}
