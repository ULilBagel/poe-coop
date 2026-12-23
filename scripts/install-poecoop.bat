@echo off
setlocal DisableDelayedExpansion
set "POECOOP_SCRIPT=%~f0"
set "POECOOP_ROOT=%~dp0"
if not exist "%~dp0bepinex" for %%I in ("%~dp0..") do set "POECOOP_ROOT=%%~fI"
set "POECOOP_GAME=%~1"

if not defined POECOOP_GAME set "POECOOP_GAME=%GAME_DIR%"

where powershell.exe >nul 2>nul
if errorlevel 1 (
    echo Windows PowerShell is required to extract the official BepInEx package.
    pause
    exit /b 1
)

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$lines = Get-Content -LiteralPath $env:POECOOP_SCRIPT; $marker = [Array]::IndexOf($lines, '# POWERSHELL'); if ($marker -lt 0) { throw 'PowerShell payload marker not found.' }; $code = $lines[($marker + 1)..($lines.Length - 1)] -join [Environment]::NewLine; & ([ScriptBlock]::Create($code))"
set "POECOOP_EXIT=%ERRORLEVEL%"
echo.
if "%POECOOP_EXIT%"=="0" (
    echo PoE Co-op is ready. Launch the game normally from Steam or your desktop.
) else (
    echo Installation failed. No existing configuration or saves were removed.
)
pause
exit /b %POECOOP_EXIT%

# POWERSHELL
$ErrorActionPreference = 'Stop'

function Test-Game([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Container -ErrorAction SilentlyContinue)) {
        return $false
    }
    return (Test-Path -LiteralPath (Join-Path $path 'PillarsOfEternity.exe') -PathType Leaf) -and
           (Test-Path -LiteralPath (Join-Path $path 'PillarsOfEternity_Data\Managed\Assembly-CSharp.dll') -PathType Leaf)
}

function Get-CoopPlugins([string]$path) {
    $plugins = Join-Path $path 'BepInEx\plugins'
    if (Test-Path -LiteralPath $plugins -PathType Container) {
        Get-ChildItem -LiteralPath $plugins -File -Recurse -Force | Where-Object { $_.Name -eq 'PoECoop.dll' }
    }
}

function Get-SteamLibraries {
    $roots = @(
        (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
        (Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath
        (Get-ItemProperty 'HKLM:\SOFTWARE\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath
        "$env:ProgramFiles\Steam"
        "${env:ProgramFiles(x86)}\Steam"
    )
    foreach ($steam in ($roots | Sort-Object -Unique)) {
        if (-not $steam -or -not (Test-Path -LiteralPath $steam -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $steam
        foreach ($file in 'steamapps\libraryfolders.vdf', 'config\libraryfolders.vdf') {
            $vdf = Join-Path $steam $file
            if (-not (Test-Path -LiteralPath $vdf -PathType Leaf)) { continue }
            foreach ($line in Get-Content -LiteralPath $vdf -Encoding UTF8) {
                if ($line -match '^\s*"(?:path|\d+)"\s+"([^"]+)"') {
                    $library = $Matches[1].Replace('\\', '\')
                    if ([IO.Path]::IsPathRooted($library)) { $library }
                }
            }
        }
    }
}

function Get-GameCandidates {
    (Get-Location).Path
    $scriptDir = Split-Path -Parent $env:POECOOP_SCRIPT
    $scriptDir
    Split-Path -Parent $scriptDir
    (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 291650' -ErrorAction SilentlyContinue).InstallLocation
    foreach ($library in (Get-SteamLibraries | Sort-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $library -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $common = Join-Path $library 'steamapps\common'
        Join-Path $common 'Pillars of Eternity'
        $manifest = Join-Path $library 'steamapps\appmanifest_291650.acf'
        if (Test-Path -LiteralPath $manifest -PathType Leaf) {
            foreach ($line in Get-Content -LiteralPath $manifest -Encoding UTF8) {
                if ($line -match '^\s*"installdir"\s+"([^"\\/:]+)"' -and $Matches[1] -notin '.', '..') {
                    Join-Path $common $Matches[1]
                    break
                }
            }
        }
    }
}

function Find-Game {
    $games = @(Get-GameCandidates | Where-Object { Test-Game $_ } |
        ForEach-Object { (Get-Item -LiteralPath $_).FullName } | Sort-Object -Unique)
    $installed = @($games | Where-Object { Get-CoopPlugins $_ })
    if ($installed.Count) { $games = $installed }
    if ($games.Count -eq 1) { return $games[0] }
    if ($games.Count -gt 1) {
        Write-Host 'Multiple matching game folders found.'
        for ($i = 0; $i -lt $games.Count; $i++) { Write-Host "  $($i + 1). $($games[$i])" }
        $choice = Read-Host 'Select a folder number'
        if ($choice -notmatch '^\d+$' -or [int]$choice -lt 1 -or [int]$choice -gt $games.Count) {
            throw 'No valid folder selected. Drag the desired game folder onto install-poecoop.bat.'
        }
        return $games[[int]$choice - 1]
    }
    return (Read-Host 'Pillars of Eternity game folder').Trim().Trim('"')
}

$game = $env:POECOOP_GAME
if (-not $game) { $game = Find-Game }
if (-not (Test-Game $game)) { throw "Invalid game folder '$game'. Drag the game folder onto install-poecoop.bat." }
$game = (Get-Item -LiteralPath $game).FullName
$plugins = @(Get-CoopPlugins $game)
if ($plugins.Count -gt 1) {
    throw "Multiple copies of PoECoop.dll found. Keep only one before updating. $($plugins.FullName -join ', ')"
}
$pluginPath = 'BepInEx\plugins\PoECoop\PoECoop.dll'
if ($plugins.Count) {
    if ($plugins[0].Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "PoECoop.dll is a link. Update its target manually. $($plugins[0].FullName)"
    }
    $pluginPath = $plugins[0].FullName.Substring($game.Length).TrimStart('\', '/')
    Write-Host "Updating existing PoE Co-op in $game"
} else {
    Write-Host "Installing PoE Co-op in $game"
}

$root = (Resolve-Path -LiteralPath $env:POECOOP_ROOT).Path
$archive = Join-Path $root 'bepinex\BepInEx_win_x64_5.4.23.6.zip'
if (-not (Test-Path -LiteralPath $archive -PathType Leaf)) {
    $archive = Join-Path $root 'tools\BepInEx_win_x64_5.4.23.6.zip'
}
$plugin = Join-Path $root 'plugin\PoECoop.dll'
if (-not (Test-Path -LiteralPath $plugin -PathType Leaf)) {
    $plugin = Join-Path $root 'src\PoECoop\bin\Release\PoECoop.dll'
}
if (-not (Test-Path -LiteralPath $archive -PathType Leaf)) { throw "Missing official BepInEx archive: $archive" }
if (-not (Test-Path -LiteralPath $plugin -PathType Leaf)) { throw "Missing plugin\PoECoop.dll; build a release package first" }

$temp = Join-Path ([IO.Path]::GetTempPath()) ('PoECoop-' + [Guid]::NewGuid().ToString('N'))
$extract = Join-Path $temp 'bepinex'
$script:backupDir = $null
$script:changed = $false

function Backup-File([string]$relative, [string]$source) {
    if (-not $script:backupDir) {
        $stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $PID
        $script:backupDir = Join-Path $game ('.poecoop-backups\' + $stamp)
        New-Item -ItemType Directory -Path $script:backupDir -Force | Out-Null
    }
    $backup = Join-Path $script:backupDir $relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
    Copy-Item -LiteralPath $source -Destination $backup
}

function Install-File([string]$relative, [string]$source) {
    $destination = Join-Path $game $relative
    if (Test-Path -LiteralPath $destination) {
        $existing = Get-Item -LiteralPath $destination -Force
        if ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Refusing to replace a symbolic link: $destination"
        }
    }
    if ((Test-Path -LiteralPath $destination -PathType Leaf) -and
        ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -eq
         (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash)) {
        return
    }
    if ((Test-Path -LiteralPath $destination) -and
        (-not (Test-Path -LiteralPath $destination -PathType Leaf))) {
        throw "Refusing to replace a non-file: $destination"
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
    if (Test-Path -LiteralPath $destination -PathType Leaf) {
        Backup-File $relative $destination
    }
    Copy-Item -LiteralPath $source -Destination $destination -Force
    $script:changed = $true
    Write-Host "Installed $relative"
}

try {
    New-Item -ItemType Directory -Path $extract -Force | Out-Null
    Expand-Archive -LiteralPath $archive -DestinationPath $extract -Force
    foreach ($file in Get-ChildItem -LiteralPath $extract -Recurse -File) {
        $relative = $file.FullName.Substring($extract.Length).TrimStart('\', '/')
        if ($relative -eq 'changelog.txt') { continue }
        if ($relative -eq 'doorstop_config.ini' -and (Test-Path -LiteralPath (Join-Path $game $relative))) { continue }
        Install-File $relative $file.FullName
    }
    Install-File $pluginPath $plugin

    # The updater lives next to the game, so a later release is one double-click away.
    foreach ($updater in @((Join-Path $root 'update-poecoop.bat'), (Join-Path $root 'scripts\update-poecoop.bat'))) {
        if (Test-Path -LiteralPath $updater -PathType Leaf) {
            Install-File 'update-poecoop.bat' $updater
            break
        }
    }

    $config = Join-Path $game 'BepInEx\config\poecoop.cfg'
    if (-not (Test-Path -LiteralPath $config)) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $config) -Force | Out-Null
        Set-Content -LiteralPath $config -Encoding ASCII -Value @(
            '## PoE Co-op defaults. Existing settings are never replaced by the installer.',
            '[Connection]',
            'PreferredTransport = Steam'
        )
        Write-Host 'Installed Steam default configuration'
        $script:changed = $true
    }
    if (-not $script:changed) { Write-Host "PoE Co-op is already up to date in $game" }
    if ($script:backupDir) { Write-Host "Replaced files were backed up in: $script:backupDir" }
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
