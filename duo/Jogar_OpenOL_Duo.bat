@echo off
setlocal
title OpenOL Duo - jogar e atualizar
set "OPENOL_INSTALLER_SELF=%~f0"
set "OPENOL_GAME_ROOT="
set "OPENOL_DUO_PREPARE_ONLY="
set "OPENOL_DUO_NAME="
powershell.exe -NoLogo -NoProfile -Sta -WindowStyle Hidden -Command "$s=[IO.File]::ReadAllText($env:OPENOL_INSTALLER_SELF); $p=([regex]'(?m)^# === OPENOL_POWERSHELL ===\r?$').Split($s,2); if($p.Count -ne 2){throw 'Instalador incompleto'}; & ([scriptblock]::Create($p[1]))"
exit /b %errorlevel%

# === OPENOL_POWERSHELL ===
param($duo)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$releaseVersion = '2.2.0'
$releaseUrl = 'https://github.com/ShyKiss/OpenOL/releases/download/2.2.0/OpenOL.zip'
$releaseSha256 = '307B3B3834F6EFBBA940440133D1CF19ED68FF2C32E585A6CE95CC407A5C8DA9'
$expectedFileCount = 194
$duoVersion = '0.7.0-preview'
$duoUrl = 'https://raw.githubusercontent.com/LucasMath5/OpenOL/duo-launcher/duo'
$relaySha256 = '439D0F273CA8122801675DA96A130AEBA0D6291547128F8AE1169DF189695919'
$voiceSha256 = 'F40CF1F9018C5D236CC235C98CCCADB901AD79409C28C125788D72E092676367'
$portholeVersion = '4.0.0'
$portholeUrl = 'https://github.com/SeStudio/porthole/releases/download/v4.0.0/porthole-4.0.0-windows-x86_64.zip'
$portholeSha256 = 'FA50EED325F46EBBC5DF94A96609153A6EF94A29CE2E1E2FE1D48F033F4C49DA'
$portholeExeSha256 = '7F4D3B9524AAAEAF946380B58DD268BD1CDCAB1F354726924CE841C4E6AC4FFE'
$cacheRoot = Join-Path $env:LOCALAPPDATA 'OpenOL-Duo'
$port = 7777
$room = 'PUBLIC'
$modDirectories = @('Binaries\Win64\OpenOL', 'OLGame\CookedPCConsole\OpenOL', 'OLGame\CookedPCConsole\Mods')
$runtimeConfigs = @(
    'OLGame\Config\OLEnemy.ini',
    'OLGame\Config\OLEngine.ini',
    'OLGame\Config\OLGame.ini',
    'OLGame\Config\OLInput.ini',
    'OLGame\Config\OLLightmass.ini',
    'OLGame\Config\OLMultiplayer.ini',
    'OLGame\Config\OLSystemSettings.ini',
    'OLGame\Config\OLUI.ini',
    'Binaries\Win64\imgui.ini'
)

function Test-OutlastDirectory([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    return ((Test-Path -LiteralPath (Join-Path $Path 'Binaries\Win64\OLGame.exe') -PathType Leaf) -and
            (Test-Path -LiteralPath (Join-Path $Path 'OLGame\CookedPCConsole') -PathType Container) -and
            (Test-Path -LiteralPath (Join-Path $Path 'OLGame\Config') -PathType Container))
}

function Get-UniqueWindowsPaths([string[]]$Paths) {
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in $Paths) {
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        try { $fullPath = [IO.Path]::GetFullPath($path.Replace('/', '\')) }
        catch { continue }
        if ($fullPath.Length -gt [IO.Path]::GetPathRoot($fullPath).Length) {
            $fullPath = $fullPath.TrimEnd('\')
        }
        if ($seen.Add($fullPath)) { $fullPath }
    }
}

function Find-OutlastDirectory {
    $steamRoots = @()
    foreach ($registryKey in @(
        'HKCU:\Software\Valve\Steam',
        'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam',
        'HKLM:\SOFTWARE\Valve\Steam'
    )) {
        $entry = Get-ItemProperty -LiteralPath $registryKey -ErrorAction SilentlyContinue
        if ($entry) { $steamRoots += @($entry.SteamPath, $entry.InstallPath) }
    }
    foreach ($programFolder in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if ($programFolder) { $steamRoots += (Join-Path $programFolder 'Steam') }
    }
    foreach ($steamProcess in @(Get-Process -Name steam -ErrorAction SilentlyContinue)) {
        if ($steamProcess.Path) { $steamRoots += (Split-Path -Parent $steamProcess.Path) }
    }

    $libraries = @()
    foreach ($steamRoot in @(Get-UniqueWindowsPaths $steamRoots)) {
        $libraries += $steamRoot
        $libraryFile = Join-Path $steamRoot 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $libraryFile -PathType Leaf) {
            $vdf = Get-Content -LiteralPath $libraryFile -Raw
            $pattern = '(?im)^\s*"(?:path|\d+)"\s*"([A-Za-z]:[^"\r\n]+)"'
            foreach ($match in [regex]::Matches($vdf, $pattern)) {
                $libraries += $match.Groups[1].Value.Replace('\\', '\').Replace('/', '\')
            }
        }
    }

    $installed = @()
    foreach ($library in @(Get-UniqueWindowsPaths $libraries)) {
        $appManifest = Join-Path $library 'steamapps\appmanifest_238320.acf'
        $installName = 'Outlast'
        if (Test-Path -LiteralPath $appManifest -PathType Leaf) {
            $manifest = Get-Content -LiteralPath $appManifest -Raw
            $match = [regex]::Match($manifest, '(?im)^\s*"installdir"\s*"([^"\r\n]+)"')
            if ($match.Success) { $installName = $match.Groups[1].Value }
        }
        $candidate = Join-Path (Join-Path $library 'steamapps\common') $installName
        if (Test-OutlastDirectory $candidate) {
            $installed += [pscustomobject]@{
                Path = (Resolve-Path -LiteralPath $candidate).ProviderPath
                HasManifest = (Test-Path -LiteralPath $appManifest -PathType Leaf)
            }
        }
    }

    $preferred = @(Get-UniqueWindowsPaths @($installed | Where-Object HasManifest | Select-Object -ExpandProperty Path))
    if ($preferred.Count -eq 0) {
        $preferred = @(Get-UniqueWindowsPaths @($installed | Select-Object -ExpandProperty Path))
    }
    if ($preferred.Count -eq 1) { return $preferred[0] }
    if ($preferred.Count -gt 1) {
        throw ('Mais de uma instalacao do Outlast encontrada: ' + ($preferred -join ' | '))
    }
    throw 'Outlast nao encontrado nas bibliotecas da Steam. Instale o jogo pela Steam e execute este BAT novamente.'
}

function Test-GameWritable([string]$GameRoot) {
    foreach ($relative in @('', 'Binaries\Win64', 'OLGame\Config', 'OLGame\CookedPCConsole', 'OLGame\Localization') + $modDirectories) {
        $directory = if ($relative) { Join-Path $GameRoot $relative } else { $GameRoot }
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) { continue }
        $probe = Join-Path $directory ('.openol-test-' + [guid]::NewGuid().ToString('N') + '.tmp')
        try {
            [IO.File]::WriteAllBytes($probe, [byte[]]@())
            [IO.File]::Delete($probe)
        } catch {
            return $false
        }
    }
    return $true
}

function Get-DuoLaunchError([string]$File, [System.Management.Automation.ErrorRecord]$Failure) {
    $cause = $Failure.Exception.GetBaseException()
    $name = [IO.Path]::GetFileName($File)
    $message = $Failure.Exception.Message
    $code = if ($cause -is [ComponentModel.Win32Exception]) { $cause.NativeErrorCode } else { 0 }
    if ($code -notin @(1260, 4551) -and $message -notmatch 'Controle de Aplicativo|Application Control|blocked by (group )?policy') {
        return "Falha ao abrir $name. $message"
    }

    # Only report a recent block of this executable. Do not expose unrelated events.
    $since = (Get-Date).AddSeconds(-15)
    $channels = @{
        'Microsoft-Windows-CodeIntegrity/Operational' = 3077
        'Microsoft-Windows-AppLocker/EXE and DLL' = 8004
    }
    foreach ($channel in $channels.Keys) {
        try {
            $filter = @{LogName=$channel; Id=$channels[$channel]; StartTime=$since}
            $events = Get-WinEvent -FilterHashtable $filter -MaxEvents 12 -ErrorAction Stop
            foreach ($event in $events) {
                $data = ([xml]$event.ToXml()).Event.EventData.Data
                foreach ($field in $data) {
                    if ($field.Name -notin @('File Name','FileName','FilePath')) { continue }
                    if ([IO.Path]::GetFileName($field.InnerText) -eq $name) {
                        return "O Windows bloqueou $name. Evento $($event.Id) às $($event.TimeCreated.ToString('HH:mm:ss')). Envie este aviso ao administrador do PC."
                    }
                }
            }
        } catch {
            # The log may be empty or inaccessible to the current account.
        }
    }
    return "O Controle de Aplicativos bloqueou a abertura de $name. Envie este aviso ao administrador do PC."
}

function Invoke-ElevatedInstaller([string]$GameRoot) {
    $selfPath = $env:OPENOL_INSTALLER_SELF.Replace("'", "''")
    $gamePath = $GameRoot.Replace("'", "''")
    $command = @"
`$env:OPENOL_INSTALLER_SELF = '$selfPath'
`$env:OPENOL_GAME_ROOT = '$gamePath'
`$env:OPENOL_DUO_PREPARE_ONLY = '1'
`$env:OPENOL_DUO_NAME = '$env:OPENOL_DUO_NAME'
`$env:LOCALAPPDATA = '$($env:LOCALAPPDATA.Replace("'", "''"))'
`$s = [IO.File]::ReadAllText(`$env:OPENOL_INSTALLER_SELF)
`$p = ([regex]'(?m)^# === OPENOL_POWERSHELL ===\r?$').Split(`$s, 2)
& ([scriptblock]::Create(`$p[1]))
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    if ($duo) { $duo.Status = 'Autorize a alteração da pasta do jogo no aviso do Windows.' }
    try {
        $child = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList '-NoLogo', '-NoProfile', '-EncodedCommand', $encoded -Verb RunAs -PassThru -Wait
    } catch { throw (Get-DuoLaunchError (Join-Path $PSHOME 'powershell.exe') $_) }
    return $child.ExitCode
}

function Close-Outlast([string]$GameRoot) {
    $prefix = $GameRoot.TrimEnd('\') + '\'
    foreach ($gameProcess in @(Get-Process -Name OLGame, OLGame_R, OutlastLauncher -ErrorAction SilentlyContinue)) {
        if (-not $gameProcess.Path) { throw 'Feche o Outlast antes de executar o instalador novamente.' }
        if (-not $gameProcess.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
        Write-Host 'Fechando o Outlast para substituir os arquivos...'
        if (-not $gameProcess.CloseMainWindow() -or -not $gameProcess.WaitForExit(20000)) {
            throw 'O Outlast ainda esta aberto. Feche o jogo e execute o BAT novamente.'
        }
    }
}

function Test-ModDirectoryPath([string]$RelativePath) {
    foreach ($directory in $modDirectories) {
        if ($RelativePath.StartsWith($directory + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Move-RelativePath([string]$SourceRoot, [string]$DestinationRoot, [string]$RelativePath) {
    $source = Join-Path $SourceRoot $RelativePath
    $destination = Join-Path $DestinationRoot $RelativePath
    if (-not (Test-Path -LiteralPath $source)) { return $false }
    if (Test-Path -LiteralPath $destination) { throw "Destino de backup ja existe: $destination" }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
    Move-Item -LiteralPath $source -Destination $destination
    return $true
}

function Install-OpenOL([string]$GameRoot, [string]$SourceRoot) {
    if (-not (Test-OutlastDirectory $GameRoot)) { throw 'Pasta do jogo invalida.' }
    $GameRoot = (Resolve-Path -LiteralPath $GameRoot).ProviderPath.TrimEnd('\')
    $SourceRoot = (Resolve-Path -LiteralPath $SourceRoot).ProviderPath.TrimEnd('\')
    $packageFiles = @(Get-ChildItem -LiteralPath $SourceRoot -Recurse -File)
    if ($packageFiles.Count -ne $expectedFileCount -or
        -not (Test-Path -LiteralPath (Join-Path $SourceRoot 'Binaries\Win64\OLGame.exe') -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $SourceRoot 'OLGame\CookedPCConsole\OpenOL\Multiplayer.u') -PathType Leaf)) {
        throw 'O pacote oficial esta incompleto.'
    }

    $backupName = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
    $backupRoot = Join-Path (Join-Path $GameRoot 'OpenOL_Backups') $backupName
    $originalRoot = Join-Path $backupRoot 'Original'
    $snapshotRoot = Join-Path $backupRoot 'Snapshot'
    $failedRoot = Join-Path $backupRoot 'FailedInstall'
    New-Item -ItemType Directory -Path $originalRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $snapshotRoot | Out-Null

    # Keep every old config and save, including files outside the release package.
    foreach ($folder in @('Config', 'SaveData', 'Cloud')) {
        $original = Join-Path $GameRoot (Join-Path 'OLGame' $folder)
        if (Test-Path -LiteralPath $original -PathType Container) {
            Copy-Item -LiteralPath $original -Destination (Join-Path $snapshotRoot $folder) -Recurse
        }
    }

    # Mod-owned directories are moved whole, including custom maps and obsolete files.
    # Outside those directories only the official release paths and generated config are replaced.
    $managedPaths = @($modDirectories) + @($runtimeConfigs)
    foreach ($source in $packageFiles) {
        $relative = $source.FullName.Substring($SourceRoot.Length + 1)
        if (-not (Test-ModDirectoryPath $relative)) { $managedPaths += $relative }
    }
    $managedPaths = @($managedPaths | Select-Object -Unique)
    $moved = [System.Collections.Generic.List[string]]::new()
    $written = [System.Collections.Generic.List[string]]::new()
    $copyStarted = $false

    Write-Host "Backup da instalacao anterior: $backupRoot"
    try {
        foreach ($relative in $managedPaths) {
            if (Move-RelativePath $GameRoot $originalRoot $relative) { $moved.Add($relative) }
        }

        $copyStarted = $true
        foreach ($source in $packageFiles) {
            $relative = $source.FullName.Substring($SourceRoot.Length + 1)
            $target = Join-Path $GameRoot $relative
            New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
            $written.Add($relative)
            Copy-Item -LiteralPath $source.FullName -Destination $target -Force
        }

        foreach ($source in $packageFiles) {
            $relative = $source.FullName.Substring($SourceRoot.Length + 1)
            $target = Join-Path $GameRoot $relative
            if ((Get-FileHash -LiteralPath $source.FullName -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash) {
                throw "Arquivo instalado incorretamente: $relative"
            }
        }
    } catch {
        $installError = $_.Exception.Message
        $rollbackErrors = @()
        Write-Host 'Falha na instalacao. Restaurando a versao anterior...' -ForegroundColor Yellow
        if ($copyStarted) {
            foreach ($relative in $modDirectories) {
                try { [void](Move-RelativePath $GameRoot $failedRoot $relative) }
                catch { $rollbackErrors += $_.Exception.Message }
            }
            foreach ($relative in $written) {
                if (Test-ModDirectoryPath $relative) { continue }
                try { [void](Move-RelativePath $GameRoot $failedRoot $relative) }
                catch { $rollbackErrors += $_.Exception.Message }
            }
        }
        foreach ($relative in $moved) {
            try { [void](Move-RelativePath $originalRoot $GameRoot $relative) }
            catch { $rollbackErrors += $_.Exception.Message }
        }
        if ($rollbackErrors.Count -gt 0) {
            throw ("Falha: $installError. Restauracao parcial. Backup: $backupRoot. Erros: " + ($rollbackErrors -join ' | '))
        }
        throw "Falha: $installError. A instalacao anterior foi restaurada. Backup: $backupRoot"
    }

    Write-Host "OK: $($packageFiles.Count) arquivos oficiais verificados por SHA-256." -ForegroundColor Green
    return $backupRoot
}

function Test-FileHash([string]$Path, [string]$Sha256) {
    return (Test-Path -LiteralPath $Path -PathType Leaf) -and ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Sha256)
}

function Get-VerifiedFile([string]$Url, [string]$Path, [string]$Sha256) {
    if (Test-FileHash $Path $Sha256) { return }
    New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
    $pending = "$Path.$([guid]::NewGuid().ToString('N')).download"
    try {
        if ($duo) { $duo.Status = "Baixando $(Split-Path -Leaf $Path)…" }
        $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
        if ($curl) {
            try {
                & $curl.Source --fail --location --silent --show-error --connect-timeout 15 --max-time 240 --retry 2 $Url --output $pending
            } catch { throw (Get-DuoLaunchError $curl.Source $_) }
            if ($LASTEXITCODE -ne 0) { throw "Download falhou: $Url" }
        } else {
            Invoke-WebRequest -Uri $Url -OutFile $pending -UseBasicParsing -TimeoutSec 240
        }
        if (-not (Test-FileHash $pending $Sha256)) { throw 'O SHA-256 do download nao corresponde ao pacote publicado.' }
        Move-Item -LiteralPath $pending -Destination $Path -Force
    } finally {
        if (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending -Force }
    }
}

function Get-DuoRelease {
    $manifest = [pscustomobject]@{
        version = $duoVersion
        clientVersion = $releaseVersion
        relayFile = "OpenOL_Relay-duo-v$duoVersion.exe"
        relaySha256 = $relaySha256
        voiceFile = "OpenOL_Duo_Voice-v$duoVersion.exe"
        voiceSha256 = $voiceSha256
        previous = @([pscustomobject]@{
            version = '0.6.1-preview'
            clientVersion = '2.2.0'
            relayFile = 'OpenOL_Relay-duo-v0.6.1-preview.exe'
            relaySha256 = 'DA2098578FFD19C3C972F611267F3F96AAD507C28A3772B942F7C7C95E92A8C3'
            voiceFile = 'OpenOL_Duo_Voice-v0.6.1-preview.exe'
            voiceSha256 = 'FE37F87902C2B55F2C7669BEAC4368A5F137725BD03FEFDE22AAA242737CED49'
        }, [pscustomobject]@{
            version = '0.6.0-preview'
            clientVersion = '2.2.0'
            relayFile = 'OpenOL_Relay-duo-v0.6.0-preview.exe'
            relaySha256 = '8A934484C95E013849F336B37DF7CC4E8EFD9B7CA691C650F745E615E4A04C71'
            voiceFile = 'OpenOL_Duo_Voice-v0.6.0-preview.exe'
            voiceSha256 = 'FE37F87902C2B55F2C7669BEAC4368A5F137725BD03FEFDE22AAA242737CED49'
        }, [pscustomobject]@{
            version = '0.5.0-preview'
            clientVersion = '2.2.0'
            relayFile = 'OpenOL_Relay-duo-v0.5.0-preview.exe'
            relaySha256 = '67F59070A6D4065C7AB1BEB265A49995AB6D2D73816BC7794FBD3E832C66EF58'
            voiceFile = 'OpenOL_Duo_Voice-v0.5.0-preview.exe'
            voiceSha256 = '2D781EA6A4B9F8861A3E0D19CBB8CFE47E1A340FF172B95ABD29930CB84F7122'
        }, [pscustomobject]@{
            version = '0.4.1-preview'
            clientVersion = '2.2.0'
            relayFile = 'OpenOL_Relay-duo-v0.4.1-preview.exe'
            relaySha256 = '162EA5AE43F8F657552D3DCB7581393B0A807F7BCA98AE6A853A015E75352621'
            voiceFile = 'OpenOL_Duo_Voice-v0.4.1-preview.exe'
            voiceSha256 = '2D781EA6A4B9F8861A3E0D19CBB8CFE47E1A340FF172B95ABD29930CB84F7122'
        }, [pscustomobject]@{
            version = '0.4.0-preview'
            clientVersion = '2.2.0'
            relayFile = 'OpenOL_Relay-duo-v0.4.0-preview.exe'
            relaySha256 = '162EA5AE43F8F657552D3DCB7581393B0A807F7BCA98AE6A853A015E75352621'
            voiceFile = 'OpenOL_Duo_Voice-v0.4.0-preview.exe'
            voiceSha256 = 'D1D2D8DD670D3F183CD516300BF55D67DEA7BFA57B9C8B519A4D90BC4E94D737'
        }, [pscustomobject]@{
            version = '0.3.0-preview'
            clientVersion = '2.2.0'
            relayFile = 'OpenOL_Relay-duo-v0.3.0-preview.exe'
            relaySha256 = 'A033C95251CA65EFE3448DEFDD6131E82E67003DD4CDA518868FB6F7CAB14F5A'
        }, [pscustomobject]@{
            version = '0.2.0-preview'
            clientVersion = '2.2.0'
            relayFile = 'OpenOL_Relay-duo-v0.2.0-preview.exe'
            relaySha256 = 'C70FEAB31A104E0B71C745C669D53E061B27EFDEF469653055631EB3C4B1F8EC'
        })
    }
    $manifestUrl = "$duoUrl/release.json?v=$duoVersion"
    try {
        $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
        if ($curl) {
            $json = & $curl.Source --fail --location --silent --show-error --connect-timeout 8 --max-time 15 $manifestUrl
            if ($LASTEXITCODE -ne 0) { throw 'Consulta de atualizacao falhou.' }
            $remote = ($json -join "`n") | ConvertFrom-Json
        } else {
            $remote = Invoke-RestMethod -Uri $manifestUrl -TimeoutSec 15
        }
    } catch {
        Write-Host "Consulta de atualizacao indisponivel. Usando Duo $duoVersion." -ForegroundColor Yellow
        return $manifest
    }
    if ($remote.clientVersion -ne $releaseVersion) {
        throw 'Nova versao com outro cliente OpenOL. Baixe o BAT atualizado da pagina do GitHub.'
    }
    # A cached older manifest must not hide features shipped with this BAT.
    if ($remote.version -match '^\d+\.\d+\.\d+(?:-preview)?$' -and
        [version]($remote.version -replace '-preview$', '') -lt [version]($duoVersion -replace '-preview$', '')) {
        return $manifest
    }
    $entries = @($remote) + @($remote.previous | Where-Object { $_ })
    foreach ($entry in $entries) {
        if ($entry.clientVersion -ne $releaseVersion -or
            $entry.version -notmatch '^\d+\.\d+\.\d+(?:-preview)?$' -or
            $entry.relayFile -cne "OpenOL_Relay-duo-v$($entry.version).exe" -or
            $entry.relaySha256 -notmatch '^[a-fA-F0-9]{64}$') {
            throw 'Manifesto de atualizacao do Duo invalido.'
        }
        if (($entry.voiceFile -or $entry.voiceSha256) -and
            ($entry.voiceFile -cne "OpenOL_Duo_Voice-v$($entry.version).exe" -or $entry.voiceSha256 -notmatch '^[a-fA-F0-9]{64}$')) {
            throw 'Manifesto de voz do Duo invalido.'
        }
    }
    return $remote
}

function Test-InstalledPackage([string]$GameRoot, [string]$SourceRoot) {
    $files = @(Get-ChildItem -LiteralPath $SourceRoot -Recurse -File)
    if ($files.Count -ne $expectedFileCount) { throw 'O pacote oficial esta incompleto.' }
    foreach ($file in $files) {
        $relative = $file.FullName.Substring($SourceRoot.Length + 1)
        $target = Join-Path $GameRoot $relative
        if (-not (Test-FileHash $target (Get-FileHash -LiteralPath $file.FullName).Hash)) { return $false }
    }
    foreach ($relative in $modDirectories) {
        $folder = Join-Path $GameRoot $relative
        if (-not (Test-Path -LiteralPath $folder)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $folder -Recurse -File)) {
            $relativeFile = $file.FullName.Substring($GameRoot.Length + 1)
            if (-not (Test-Path -LiteralPath (Join-Path $SourceRoot $relativeFile) -PathType Leaf)) { return $false }
        }
    }
    return $true
}

function Set-DuoGameConfig([string]$GameRoot) {
    $path = Join-Path $GameRoot 'OLGame\Config\OLMultiplayer.ini'
    $default = Join-Path $GameRoot 'OLGame\Config\DefaultMultiplayer.ini'
    $config = if (Test-Path -LiteralPath $path) { [IO.File]::ReadAllText($path) } else { [IO.File]::ReadAllText($default) }
    $pattern = '(?ms)^\[OLGame\.OLNetworkConfig\][^\r\n]*\r?\n.*?(?=^\[|\z)'
    $currentSection = [regex]::Match($config, $pattern).Value
    $username = $env:OPENOL_DUO_NAME
    if ($username -notmatch '^[a-zA-Z0-9_]{1,32}$') { throw 'Nome do jogador invalido.' }
    $expected = @{
        UserName = $username
        IP = '127.0.0.1'; UdpPort = "$port"; RoomCode = $room; Password = ''
        SyncInteractable = 'True'; SyncEnemies = 'True'; SyncMatinees = 'True'; SyncPickups = 'True'
        SpeedrunMode = 'False'; HostSteamID = ''
    }
    if (Test-Path -LiteralPath $path) {
        $settingsMatch = $true
        foreach ($key in $expected.Keys) {
            $match = [regex]::Match($currentSection, ('(?im)^' + $key + '=([^\r\n]*)'))
            if (-not $match.Success -or $match.Groups[1].Value -ne $expected[$key]) { $settingsMatch = $false; break }
        }
        if ($settingsMatch) { return }
    }
    $section = @"
[OLGame.OLNetworkConfig]
IP=127.0.0.1
UdpPort=$port
UserName=$username
RoomCode=$room
Password=
SyncInteractable=True
SyncEnemies=True
SyncMatinees=True
SyncPickups=True
SpeedrunMode=False
HostSteamID=

"@ + "`r`n"
    Close-Outlast $GameRoot
    if (Test-Path -LiteralPath $path) { $config = [IO.File]::ReadAllText($path) }
    $updated = if ([regex]::IsMatch($config, $pattern)) { [regex]::Replace($config, $pattern, $section) } else { $section + $config }
    if ((Test-Path -LiteralPath $path) -and $updated -ceq $config) { return }
    if (Test-Path -LiteralPath $path) {
        $backup = "$path.duo-backup-$([guid]::NewGuid().ToString('N').Substring(0,8))"
        Copy-Item -LiteralPath $path -Destination $backup
    }
    [IO.File]::WriteAllText($path, $updated, [Text.UTF8Encoding]::new($false))
}

function Invoke-PrepareGame([string]$GameRoot) {
    $GameRoot = (Resolve-Path -LiteralPath $GameRoot).ProviderPath.TrimEnd('\')
    if (-not (Test-OutlastDirectory $GameRoot)) { throw 'Pasta do Outlast invalida.' }
    Write-Host "Outlast: $GameRoot"
    if (-not (Test-GameWritable $GameRoot)) {
        if ($env:OPENOL_DUO_PREPARE_ONLY) { throw 'Sem permissao para escrever na pasta do Outlast.' }
        $exitCode = Invoke-ElevatedInstaller $GameRoot
        if ($exitCode -ne 0) { throw 'A preparacao da pasta do jogo falhou.' }
        return
    }
    $archive = Join-Path $cacheRoot "OpenOL-$releaseVersion.zip"
    Get-VerifiedFile $releaseUrl $archive $releaseSha256
    $tempDir = Join-Path ([IO.Path]::GetTempPath()) ('OpenOL-Setup-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir | Out-Null
    try {
        if ($duo) { $duo.Status = 'Verificando os arquivos do Outlast…' }
        Expand-Archive -LiteralPath $archive -DestinationPath $tempDir
        if (Test-InstalledPackage $GameRoot $tempDir) {
            Write-Host 'Cliente oficial 2.2.0 ja esta limpo.' -ForegroundColor Green
        } else {
            Close-Outlast $GameRoot
            $backup = Install-OpenOL $GameRoot $tempDir
            Write-Host "Backup salvo em: $backup"
        }
        Set-DuoGameConfig $GameRoot
        Write-Host 'Jogo configurado. DLC e saves preservados.' -ForegroundColor Green
    } finally {
        if (Test-Path -LiteralPath $tempDir -PathType Container) {
            $resolvedTemp = (Resolve-Path -LiteralPath $tempDir).ProviderPath.TrimEnd('\')
            $expectedParent = (Resolve-Path -LiteralPath ([IO.Path]::GetTempPath())).ProviderPath.TrimEnd('\')
            if ((Split-Path -Parent $resolvedTemp) -eq $expectedParent -and (Split-Path -Leaf $resolvedTemp) -like 'OpenOL-Setup-*') {
                Remove-Item -LiteralPath $resolvedTemp -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

function Get-Porthole {
    $archive = Join-Path $cacheRoot "Porthole-$portholeVersion.zip"
    Get-VerifiedFile $portholeUrl $archive $portholeSha256
    $folder = Join-Path $cacheRoot "Porthole-$portholeVersion"
    $exe = Join-Path $folder 'porthole.exe'
    $marker = Join-Path $folder '.duo-ready'
    if (-not (Test-FileHash $exe $portholeExeSha256) -or -not (Test-Path -LiteralPath $marker)) {
        Write-Host 'Preparando Porthole...'
        Expand-Archive -LiteralPath $archive -DestinationPath $folder -Force
        if (-not (Test-FileHash $exe $portholeExeSha256)) { throw 'Porthole.exe invalido no pacote.' }
        [IO.File]::WriteAllText($marker, $portholeSha256)
    }
    return $exe
}

function Get-Relay([object]$Release) {
    $folder = Join-Path $cacheRoot 'Relay'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $versionFile = Join-Path $folder $Release.relayFile
    Get-VerifiedFile "$duoUrl/$($Release.relayFile)" $versionFile $Release.relaySha256
    $exe = Join-Path $folder 'OpenOL_Relay.exe'
    if (-not (Test-FileHash $exe $Release.relaySha256)) {
        Copy-Item -LiteralPath $versionFile -Destination $exe -Force
    }
    return $exe
}

function Get-DuoVoiceApp([object]$Release) {
    if (-not $Release.voiceFile) { throw 'Esta versao do relay ainda nao inclui voz.' }
    $folder = Join-Path $cacheRoot 'Voice'
    $exe = Join-Path $folder $Release.voiceFile
    Get-VerifiedFile "$duoUrl/$($Release.voiceFile)" $exe $Release.voiceSha256
    return $exe
}

function Get-SteamPersona {
    $steam = Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    if (-not $steam -or -not $steam.SteamPath) { return '' }
    $file = Join-Path $steam.SteamPath 'config\loginusers.vdf'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return '' }
    $vdf = Get-Content -LiteralPath $file -Raw -ErrorAction SilentlyContinue
    if (-not $vdf) { return '' }
    $entries = [regex]::Matches($vdf, '(?ms)^\s*"\d{17}"\s*\{(.*?)^\s*\}')
    foreach ($entry in $entries) {
        $body = $entry.Groups[1].Value
        if ($entries.Count -eq 1 -or $body -match '"MostRecent"\s*"1"') {
            $name = [regex]::Match($body, '"PersonaName"\s*"([^"\r\n]*)"')
            if ($name.Success) { return $name.Groups[1].Value }
        }
    }
    return ''
}

function Get-DuoPlayerName([string]$GameRoot) {
    foreach ($profile in @('voice-profile-v2.txt','voice-profile.txt')) {
        $path = Join-Path (Join-Path $cacheRoot 'Voice') $profile
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $lines = @(Get-Content -LiteralPath $path -TotalCount 3)
        if ($lines.Count -eq 3 -and $lines[0] -match '^OpenOLVoice [12]$' -and
            $lines[2] -match '^[a-zA-Z0-9_]{1,32}$' -and $lines[2] -ne 'Player') { return $lines[2] }
    }
    $ini = Join-Path $GameRoot 'OLGame\Config\OLMultiplayer.ini'
    if (Test-Path -LiteralPath $ini) {
        $current = [regex]::Match([IO.File]::ReadAllText($ini), '(?im)^UserName=([a-zA-Z0-9_]{1,32})\r?$')
        if ($current.Success -and $current.Groups[1].Value -ne 'Player') { return $current.Groups[1].Value }
    }
    $name = (Get-SteamPersona) -replace '[^a-zA-Z0-9_]', ''
    if ($name.Length -gt 32) { $name = $name.Substring(0,32) }
    if ($name -and $name -ne 'Player') { return $name }
    return 'Player'
}

function Start-DuoVoiceApp([object]$Release) {
    $exe = Get-DuoVoiceApp $Release
    $savedName = $env:OPENOL_VOICE_NAME
    try {
        $env:OPENOL_VOICE_NAME = $env:OPENOL_DUO_NAME
        try {
            return Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) -WindowStyle Normal -PassThru
        } catch { throw (Get-DuoLaunchError $exe $_) }
    } finally { $env:OPENOL_VOICE_NAME = $savedName }
}

function Invoke-DuoFollow([object]$Release) {
    $exe = Get-DuoVoiceApp $Release
    try {
        $process = Start-Process -FilePath $exe -ArgumentList '--follow' -WorkingDirectory (Split-Path -Parent $exe) -WindowStyle Hidden -PassThru -Wait
    } catch { throw (Get-DuoLaunchError $exe $_) }
    try {
        switch ($process.ExitCode) {
            1 { return 'Pedido enviado. Aguarde o carregamento no Outlast.' }
            2 { return 'O jogo já recebeu o pedido. Aguarde o carregamento.' }
            3 { return 'Os dois informaram o mesmo checkpoint. O jogo pode ignorar uma nova carga.' }
            4 { return 'Entre pelo Multiplayer com o mesmo nome que aparece no Duo.' }
            5 { return 'Aguardando os dois jogadores na mesma sala do Multiplayer.' }
            6 { return 'Seu parceiro ainda não está em um mundo ativo. Aguarde a entrada dele.' }
            7 { return 'O parceiro entrou no mundo, mas ainda não informou um checkpoint.' }
            8 { return 'A conexão está ocupada. Tente novamente em alguns segundos.' }
            default { return 'O relay não respondeu. Confirme que o anfitrião está usando o Duo 0.7.0 ou mais recente.' }
        }
    } finally { $process.Dispose() }
}

function Test-PortBound {
    $socket = [Net.Sockets.UdpClient]::new()
    try {
        $socket.ExclusiveAddressUse = $true
        $endpoint = [Net.IPEndPoint]::new([Net.IPAddress]::Loopback, $port)
        $socket.Client.Bind($endpoint)
        return $false
    } catch [Net.Sockets.SocketException] {
        return $true
    } finally { $socket.Dispose() }
}

function Assert-PortFree {
    if (Test-PortBound) { throw "A porta UDP $port ja esta em uso. Feche a outra sessao do Duo ou servidor do jogo antes de iniciar este BAT." }
}

function Stop-AbandonedDuoProcesses {
    $managed = @((Join-Path $cacheRoot 'Relay\OpenOL_Relay.exe'), (Join-Path $cacheRoot "Porthole-$portholeVersion\porthole.exe"))
    $voiceDir = Join-Path $cacheRoot 'Voice'
    foreach ($app in @(Get-Process -Name OpenOL_Relay,porthole,OpenOL_Duo_Voice* -ErrorAction SilentlyContinue)) {
        if ($app.Path -and ($app.Path -in $managed -or
            ((Split-Path -Parent $app.Path) -eq $voiceDir -and (Split-Path -Leaf $app.Path) -like 'OpenOL_Duo_Voice-v*.exe'))) {
            Write-Host 'Encerrando um servico de uma sessao anterior do BAT...'
            if (-not $app.HasExited) { $app.Kill(); $app.WaitForExit() }
        }
    }
}

function Start-DuoTunnel([string]$Exe, [string[]]$Arguments, [string]$Log, [string]$ErrorLog) {
    # A hidden window alone can leave Porthole reading the BAT's console.
    # Give it a separate input pipe and keep the pipe open for the whole session.
    $process = [Diagnostics.Process]::new()
    $start = $process.StartInfo
    $start.FileName = $Exe
    $start.WorkingDirectory = Split-Path -Parent $Exe
    $start.Arguments = $Arguments -join ' '
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $stdout = $null
    $stderr = $null
    $started = $false
    try {
        $stdout = [IO.FileStream]::new($Log, 'Create', 'Write', 'ReadWrite', 1, $true)
        $stderr = [IO.FileStream]::new($ErrorLog, 'Create', 'Write', 'ReadWrite', 1, $true)
        try {
            $started = $process.Start()
        } catch { throw (Get-DuoLaunchError $Exe $_) }
        if (-not $started) { throw 'Falha ao iniciar o Porthole.' }
        return [pscustomobject]@{
            Process = $process
            Logs = @($stdout, $stderr)
            Copies = @(
                $process.StandardOutput.BaseStream.CopyToAsync($stdout)
                $process.StandardError.BaseStream.CopyToAsync($stderr)
            )
        }
    } catch {
        if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        if ($stdout) { $stdout.Dispose() }
        if ($stderr) { $stderr.Dispose() }
        $process.Dispose()
        throw
    }
}

function Read-TunnelEvents([string]$Log) {
    if (-not (Test-Path -LiteralPath $Log)) { return }
    foreach ($line in @(Get-Content -LiteralPath $Log -ErrorAction SilentlyContinue)) {
        if ($line.StartsWith('{')) {
            try { $line | ConvertFrom-Json } catch { }
        }
    }
}

function Wait-Tunnel([object]$Tunnel, [string]$Log, [string]$ErrorLog, [bool]$IsHost) {
    $Process = $Tunnel.Process
    $until = [DateTime]::UtcNow.AddSeconds(75)
    do {
        $Process.Refresh()
        # The peer can reject our request and exit before the next poll.
        if ($Process.HasExited) { [void]$Tunnel.Copies[0].Wait(1000) }
        $events = @(Read-TunnelEvents $Log)
        $denial = $events | Where-Object event -eq 'denied' | Select-Object -Last 1
        if ($denial.reason -eq 'invite_only') {
            throw 'A sala aceita apenas convidados. Peça ao anfitrião para criar outra partida com o BAT atualizado. Vocês precisam ser amigos na Steam.'
        }
        if ($denial) { throw "O anfitrião recusou a conexão. Motivo informado pelo Porthole: $($denial.reason)." }
        if ($Process.HasExited) { break }
        if ($IsHost) {
            $code = @($events | Where-Object event -eq 'static_code' | Select-Object -Last 1)
            if ($code.Count -and @($events | Where-Object event -eq 'lobby_ready').Count) { return $code[0].code }
        } elseif (Test-PortBound) { return }
        Start-Sleep -Seconds 1
    } while ([DateTime]::UtcNow -lt $until)
    Get-Content -LiteralPath $Log,$ErrorLog -Tail 15 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }
    throw 'O Porthole não conseguiu preparar a conexão. Verifique se a Steam está online e se o código do anfitrião está correto.'
}

function Open-Game {
    if (Get-Process -Name OLGame,OLGame_R,OutlastLauncher -ErrorAction SilentlyContinue) {
        Write-Host 'O Outlast ja esta aberto.'
    } else {
        Start-Process 'steam://rungameid/238320'
    }
    Write-Host "No Outlast, Multiplayer > Connect (nome $env:OPENOL_DUO_NAME, 127.0.0.1:7777, sala PUBLIC)." -ForegroundColor Cyan
}

function Get-DuoPanel([string]$Prefix, [string]$Command) {
    $request = "$Prefix.request"
    $reply = "$Prefix.reply"
    if ([IO.File]::Exists($request)) { throw 'O relay ainda esta processando o pedido anterior.' }
    [IO.File]::Delete($reply)
    [IO.File]::WriteAllText("$Prefix.input", $Command, [Text.Encoding]::ASCII)
    [IO.File]::Move("$Prefix.input", $request)
    $limit = [DateTime]::UtcNow.AddSeconds(2)
    while (-not [IO.File]::Exists($reply)) {
        if ([DateTime]::UtcNow -ge $limit) { throw 'O relay nao respondeu ao painel.' }
        Start-Sleep -Milliseconds 40
    }
    $lines = [IO.File]::ReadAllLines($reply, [Text.Encoding]::ASCII)
    [IO.File]::Delete($reply)
    return $lines
}

function Get-PanelView([string[]]$Lines) {
    $epoch = 0
    $saved = [Collections.Generic.List[object]]::new()
    $players = @()
    $roomMap = '-'
    $checkpoint = '-'
    $message = ''
    $notice = ''
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if ($line -match '^Mapa da sala: (.*) \| Checkpoint compartilhado: (.*)$') {
            $roomMap = $Matches[1]
            $checkpoint = $Matches[2]
        } elseif ($line -match '^Epoca: (\d+)$') {
            $epoch = [int]$Matches[1]
        } elseif ($line -match '^Salvo: (\d+) \| ([A-Za-z0-9_-]+) \| ([A-Za-z0-9_-]+)$') {
            $saved.Add([pscustomobject]@{Id=[int]$Matches[1]; Map=$Matches[2]; Name=$Matches[3]})
        } elseif ($line -match '^(?:Reunir dupla|Carregar): (.+)$') {
            $message = $Matches[1]
        } elseif ($line -match '^(.*) \(#(\d+)\) \| (.+) \| Voz: (.+)$') {
            $player = [pscustomobject]@{
                Name = $Matches[1]; Id = $Matches[2]; State = $Matches[3]; Voice = $Matches[4]
                Map = '-'; Checkpoint = '-'; Activity = ''
            }
            if ($Lines[$i+1] -match '^  Ultimo mapa: (.*) \| Checkpoint: (.*?)(?: \| Informado ha .*)?$') {
                $player.Map = $Matches[1]
                $player.Checkpoint = $Matches[2]
            }
            if ($Lines[$i+2] -match '^  Ultimo pacote: (.*) \| Personagem: (.*)$') {
                $player.Activity = "Conexão há $($Matches[1])  ·  Personagem $($Matches[2])"
            }
            $players += $player
            $i += 2
        } elseif ($line -match '^(Sala PUBLIC indisponivel|A reuniao exige|Aguardando conexao)') {
            $notice = $line
        }
    }
    return [pscustomobject]@{Epoch=$epoch; Saved=$saved.ToArray(); Players=$players; Map=$roomMap; Checkpoint=$checkpoint; Message=$message; Notice=$notice}
}

function Update-DuoPanel([string]$Prefix, [string]$Command) {
    $view = Get-PanelView @(Get-DuoPanel $Prefix $Command)
    $duo.Panel = $view
    if ($Command -like 'L *') {
        $duo.Result = $view.Message
        $duo.LoadingCheckpoint = $null
        if ($view.Message -like 'Carregando checkpoint*') {
            $duo.LoadingCheckpoint = [pscustomobject]@{
                Ids = @($view.Players.Id); Map = $view.Map; Name = $view.Checkpoint; Epoch = $view.Epoch
            }
            $duo.Result = "Carregando $($view.Checkpoint)…"
        }
    } elseif ($duo.LoadingCheckpoint) {
        $load = $duo.LoadingCheckpoint
        $confirmed = @($view.Players | Where-Object {
            $_.Id -in $load.Ids -and $_.State -eq 'no checkpoint da sala' -and
            $_.Checkpoint -eq $load.Name -and $_.Map -eq $load.Map
        })
        if ($view.Epoch -ne $load.Epoch) { $duo.Result = 'A sala mudou de mapa durante o carregamento.' }
        elseif (@($view.Players | Where-Object Id -in $load.Ids).Count -lt $load.Ids.Count) {
            $duo.Result = 'Um jogador saiu durante o carregamento.'
        } elseif ($confirmed.Count -eq $load.Ids.Count) {
            $duo.Result = "Checkpoint confirmado por $($confirmed.Name -join ' e ')."
        } elseif ($view.Players.State -contains 'sem confirmacao') {
            $duo.Result = 'O jogo não confirmou o carregamento. Confira o mapa dos jogadores.'
        } else { return }
        $duo.LoadingCheckpoint = $null
    } elseif ($Command -eq 'J') {
        $duo.Result = $view.Message
        $duo.Target = $null
        if ($view.Message -like 'Pedido enviado*' -or $view.Message -like 'Ja existe*') {
            $target = $view.Players | Where-Object State -eq 'aguardando confirmacao' | Select-Object -First 1
            if ($target) {
                $duo.Target = $target.Id
                $duo.Result = "Aguardando a confirmação de $($target.Name)…"
            }
        }
    } elseif ($duo.Target) {
        $player = $view.Players | Where-Object Id -eq $duo.Target | Select-Object -First 1
        if (-not $player) { $duo.Result = 'O jogador saiu da sala.' }
        elseif ($player.State -eq 'no checkpoint da sala') {
            $duo.Result = "$($player.Name) confirmou o checkpoint da sala."
        } elseif ($player.State -eq 'sem confirmacao') {
            $duo.Result = 'O jogo não confirmou a chegada. Você pode tentar de novo.'
        } else { return }
        $duo.Target = $null
    }
}

function Invoke-Duo([object]$Action) {
    $gameRoot = $duo.GameRoot
    $role = $Action.Role
    $isHost = $role -eq '1'
    $release = $Action.Release
    $voiceRelease = if ($isHost) { $release } else { $duo.Latest }
    $wantVoice = $Action.Voice -and $voiceRelease.voiceFile
    $env:OPENOL_DUO_NAME = $Action.Name
    if ($role -ne '3') {
        if (-not (Get-Process -Name steam -ErrorAction SilentlyContinue)) {
            Start-Process 'steam://open/main'
            throw 'Entre na Steam e tente novamente.'
        }
        Stop-AbandonedDuoProcesses
        Assert-PortFree
    }
    $duo.Status = 'Verificando os arquivos do Outlast…'
    Invoke-PrepareGame $gameRoot
    if ($role -eq '3') {
        $duo.Status = 'Atualizando os componentes do Duo…'
        $null = Get-Porthole
        $null = Get-Relay $duo.Latest
        if ($duo.Latest.voiceFile) { $null = Get-DuoVoiceApp $duo.Latest }
        $duo.Status = 'Atualização concluída. O Outlast e o Duo estão prontos.'
        return
    }
    $duo.Status = 'Preparando o Porthole…'
    $porthole = Get-Porthole
    $relayProcess = $null
    $panelPrefix = $null
    $nextPanel = [DateTime]::MinValue
    $duo.Panel = $null
    $duo.Result = ''
    $duo.Target = $null
    $duo.LoadingCheckpoint = $null
    $duo.CanFollow = [version]($voiceRelease.version -replace '-preview$', '') -ge [version]'0.7.0'
    $duo.FollowBusy = $false
    $duo.HasMixer = $wantVoice -and [version]($voiceRelease.version -replace '-preview$', '') -ge [version]'0.6.0'
    $duo.VoiceState = if ($wantVoice) { 'Iniciando…' } else { 'Desligada' }
    $tunnel = $null
    $tunnelStreams = $null
    $voiceProcess = $null
    $logs = Join-Path $cacheRoot 'Logs'
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    $tunnelLog = Join-Path $logs 'porthole.jsonl'
    $tunnelErr = Join-Path $logs 'porthole.err.log'
    $config = Join-Path $cacheRoot 'porthole-duo.toml'
    try {
        if ($isHost) {
            $duo.Status = 'Iniciando o relay…'
            $relay = Get-Relay $release
            $savedVoice = $env:OPENOL_DUO_VOICE
            $savedPanel = $env:OPENOL_DUO_PANEL
            try {
                $env:OPENOL_DUO_VOICE = if ($wantVoice) { '1' } else { '0' }
                $env:OPENOL_DUO_PANEL = $null
                if ([version]($release.version -replace '-preview$', '') -ge [version]'0.5.0') {
                    $env:OPENOL_DUO_PANEL = [guid]::NewGuid().ToString('N')
                    $panelPrefix = Join-Path (Split-Path -Parent $relay) "duo-$env:OPENOL_DUO_PANEL"
                }
                try {
                    $relayProcess = Start-Process -FilePath $relay -ArgumentList '--ip','127.0.0.1','--port',"$port",'--name','OpenOL-Duo' -WorkingDirectory (Split-Path -Parent $relay) -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $logs 'relay.log') -RedirectStandardError (Join-Path $logs 'relay.err.log')
                } catch { throw (Get-DuoLaunchError $relay $_) }
            } finally {
                $env:OPENOL_DUO_VOICE = $savedVoice
                $env:OPENOL_DUO_PANEL = $savedPanel
            }
            $until = [DateTime]::UtcNow.AddSeconds(15)
            while (-not $relayProcess.HasExited -and -not (Test-PortBound) -and [DateTime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 500 }
            if ($relayProcess.HasExited -or -not (Test-PortBound)) { throw 'O relay Duo nao abriu a porta UDP 7777.' }
            Write-Host 'Relay Duo iniciado.' -ForegroundColor Green
            $command = @('expose', "udp/127.0.0.1:$port", '--visibility', 'friends', '--max-peers', '2', '--game-name', 'OpenOL-Duo')
        } else {
            $savedCode = Join-Path $cacheRoot 'host-code.txt'
            $code = $Action.Code
            $command = @('connect', $code, '--auto-approve-ports', "udp/$port")
        }
        $arguments = @('--json', '--lang', 'en', '--config', ('"' + $config + '"')) + $command
        $duo.Status = 'Preparando a conexão pela Steam…'
        $tunnelStreams = Start-DuoTunnel $porthole $arguments $tunnelLog $tunnelErr
        $tunnel = $tunnelStreams.Process
        $hostCode = Wait-Tunnel $tunnelStreams $tunnelLog $tunnelErr $isHost
        if (-not $isHost) { [IO.File]::WriteAllText($savedCode, $code) }
        $duo.HostCode = if ($isHost) { $hostCode } else { $code }
        $duo.HasPanel = [bool]$panelPrefix
        $duo.Phase = 'Playing'
        $duo.Status = 'No Outlast, abra Multiplayer e clique em Connect.'
        Open-Game
        if ($wantVoice) {
            try {
                $voiceProcess = Start-DuoVoiceApp $voiceRelease
                $duo.VoiceState = 'Janela de voz aberta'
            } catch { $duo.VoiceState = $_.Exception.Message }
        }
        while (-not $duo.Stop -and -not $duo.Closing) {
            if ($tunnel.HasExited -or ($isHost -and $relayProcess.HasExited)) {
                throw 'A conexão foi encerrada. Abra uma nova partida.'
            }
            $command = ''
            [void]$duo.Commands.TryDequeue([ref]$command)
            if ($command -eq 'Game') { Open-Game }
            if ($command -eq 'Follow' -and $duo.CanFollow) {
                try { $duo.Status = Invoke-DuoFollow $voiceRelease }
                catch { $duo.Status = $_.Exception.Message; $duo.Failed = $true }
                finally { $duo.FollowBusy = $false }
            }
            if ($wantVoice -and $voiceProcess -and $voiceProcess.HasExited) {
                $duo.VoiceState = 'Janela de voz fechada'
            }
            if ($command -eq 'Voice' -and $wantVoice -and (-not $voiceProcess -or $voiceProcess.HasExited)) {
                try {
                    $voiceProcess = Start-DuoVoiceApp $voiceRelease
                    $duo.VoiceState = 'Janela de voz aberta'
                } catch { $duo.VoiceState = $_.Exception.Message }
            }
            $panelCommand = $command -eq 'J' -or $command -like 'L *'
            if ($panelPrefix -and ($panelCommand -or [DateTime]::UtcNow -ge $nextPanel)) {
                try {
                    $request = if ($panelCommand) { $command } else { 'P' }
                    Update-DuoPanel $panelPrefix $request
                    $duo.PanelError = ''
                } catch {
                    $duo.Panel = $null
                    $duo.PanelError = 'Sem resposta do relay. Tentando novamente…'
                }
                $nextPanel = [DateTime]::UtcNow.AddSeconds(1)
            }
            Start-Sleep -Milliseconds 100
        }
        $duo.Status = 'Partida encerrada.'
    } finally {
        foreach ($process in @($voiceProcess, $tunnel, $relayProcess)) {
            if ($process -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        }
        if ($tunnelStreams) {
            foreach ($copy in $tunnelStreams.Copies) { [void]$copy.Wait(1000) }
            foreach ($stream in $tunnelStreams.Logs) { $stream.Dispose() }
            $tunnel.Dispose()
        }
        if ($panelPrefix) {
            foreach ($suffix in @('input','request','tmp','reply')) {
                Remove-Item -LiteralPath "$panelPrefix.$suffix" -ErrorAction SilentlyContinue
            }
        }
    }
}

function Start-DuoWorker {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Path $cacheRoot -Force | Out-Null
    $duo.GameRoot = Find-OutlastDirectory
    $duo.Name = Get-DuoPlayerName $duo.GameRoot
    $savedCode = Join-Path $cacheRoot 'host-code.txt'
    if (Test-Path -LiteralPath $savedCode) {
        $duo.Code = [IO.File]::ReadAllText($savedCode).Trim()
    }
    $duo.Latest = Get-DuoRelease
    $duo.Status = ''
    $duo.Phase = 'Ready'
    while (-not $duo.Closing) {
        $action = $duo.Action
        if (-not $action) { Start-Sleep -Milliseconds 80; continue }
        $duo.Action = $null
        $duo.Stop = $false
        $duo.PanelError = ''
        $duo.Failed = $false
        $duo.Commands = [Collections.Concurrent.ConcurrentQueue[string]]::new()
        try {
            Invoke-Duo $action
        } catch {
            $duo.Failed = $true
            $duo.Status = $_.Exception.Message
        } finally {
            $duo.Phase = 'Ready'
        }
    }
}

if ($env:OPENOL_DUO_PREPARE_ONLY) {
    try { Invoke-PrepareGame $env:OPENOL_GAME_ROOT; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }
}
if ($duo) {
    try { Start-DuoWorker } catch {
        $duo.Status = $_.Exception.Message
        $duo.Failed = $true
        $duo.Phase = 'Error'
    }
    return
}

function Set-Mode {
    if ($state.Phase -eq 'Ready') {
        $state.Failed = $false
        $state.Status = ''
    }
    $hostMode = $ui.HostMode.IsChecked
    $guestMode = $ui.GuestMode.IsChecked
    $updating = $ui.UpdateMode.IsChecked
    $ui.Fields.Visibility = if ($updating) { 'Collapsed' } else { 'Visible' }
    $ui.CodeField.Visibility = if ($guestMode) { 'Visible' } else { 'Collapsed' }
    $ui.VersionField.Visibility = if ($hostMode) { 'Visible' } else { 'Collapsed' }
    $ui.VoiceEnabled.Visibility = $ui.Fields.Visibility
    $ui.VoiceHint.Visibility = $ui.Fields.Visibility
    $ui.VoiceEnabled.IsEnabled = -not $hostMode -or [bool]$state.Versions[$ui.Versions.SelectedIndex].voiceFile
    $ui.VoiceHint.Text = if ($ui.VoiceEnabled.IsEnabled) {
        'A voz abre em outra janela. Use F8 para silenciar o microfone.'
    } else { 'Esta versão do relay não oferece voz.' }
    if ($hostMode) {
        $ui.Heading.Text = 'Jogue como anfitrião'
        $ui.Description.Text = 'Crie uma sala para amigos da Steam e envie o código ao seu parceiro.'
        $ui.StartButton.Content = 'Criar partida'
    } elseif ($guestMode) {
        $ui.Heading.Text = 'Entre na partida do seu amigo'
        $ui.Description.Text = 'Cole o código recebido. O Duo guarda o último código usado.'
        $ui.StartButton.Content = 'Entrar na partida'
    } else {
        $ui.Heading.Text = 'Atualizar o OpenOL Duo'
        $ui.Description.Text = 'O Duo verifica os arquivos do Outlast, atualiza o relay e prepara a voz. Feche o jogo antes de começar.'
        $ui.StartButton.Content = 'Verificar e atualizar'
    }
}

function Start-Action {
    if ($state.Phase -ne 'Ready') { return }
    $role = if ($ui.HostMode.IsChecked) { '1' } elseif ($ui.GuestMode.IsChecked) { '2' } else { '3' }
    $name = $ui.PlayerName.Text.Trim()
    $code = $ui.JoinCode.Text.Trim()
    if ($role -eq '3') { $name = $state.Name }
    if ($role -ne '3' -and ($name -notmatch '^[a-zA-Z0-9_]{1,32}$' -or $name -eq 'Player')) {
        $state.Failed = $true
        $state.Status = 'Use um nome próprio com até 32 letras, números ou _.'
        [void]$ui.PlayerName.Focus()
        return
    }
    if ($role -eq '2' -and $code -notmatch '^[A-Za-z0-9-]{4,64}$') {
        $state.Failed = $true
        $state.Status = 'Insira o código enviado pelo anfitrião.'
        [void]$ui.JoinCode.Focus()
        return
    }
    $release = if ($role -eq '1') { $state.Versions[$ui.Versions.SelectedIndex] } else { $state.Latest }
    $state.Failed = $false
    $state.Status = 'Preparando o Outlast…'
    $state.Phase = 'Preparing'
    $state.Action = [pscustomobject]@{
        Role = $role; Name = $name; Code = $code; Release = $release
        Voice = $ui.VoiceEnabled.IsChecked -and $ui.VoiceEnabled.IsEnabled
    }
    $ui.Home.Visibility = 'Collapsed'
    $ui.Busy.Visibility = 'Visible'
    $ui.Status.Text = $state.Status
}

function Show-Player([string]$Slot, [object]$Player) {
    $ui[$Slot+'Name'].Text = if ($Player) { $Player.Name } else { 'Aguardando jogador' }
    $ui[$Slot+'State'].Text = if (-not $Player) { 'Sem conexão' }
        elseif ($Player.State -eq 'no checkpoint da sala' -and $state.Panel.Checkpoint -eq '-') { 'Conectado' }
        else { $Player.State -replace 'confirmacao','confirmação' }
    $ui[$Slot+'State'].Foreground = if ($Player.State -eq 'no checkpoint da sala') { '#91DABA' } else { '#FFBD8D' }
    $ui[$Slot+'Map'].Text = if ($Player -and $Player.Map -ne '-') { $Player.Map } else { 'Mapa pendente' }
    $ui[$Slot+'Checkpoint'].Text = if ($Player -and $Player.Checkpoint -ne '-') { $Player.Checkpoint } else { 'Sem checkpoint informado' }
    $ui[$Slot+'Voice'].Text = if ($Player) { "Voz · $($Player.Voice)" } else { '' }
    $ui[$Slot+'Activity'].Text = if ($Player) { $Player.Activity -replace ' atras',' atrás' } else { '' }
}

function Show-DuoSession {
    $hostMode = $ui.HostMode.IsChecked
    $ui.RoomCode.Text = $state.HostCode
    $ui.CodeLabel.Text = if ($hostMode) { 'Código para seu amigo' } else { 'Código do anfitrião' }
    $ui.CopyCode.Visibility = if ($hostMode) { 'Visible' } else { 'Collapsed' }
    $ui.HostPanel.Visibility = if ($state.HasPanel) { 'Visible' } else { 'Collapsed' }
    $ui.Mixer.Visibility = if ($state.HasMixer) { 'Visible' } else { 'Collapsed' }
    $ui.VoiceButton.Visibility = if ($state.VoiceState -eq 'Desligada') { 'Collapsed' } else { 'Visible' }
    $ui.VoiceButton.IsEnabled = $state.VoiceState -notin @('Janela de voz aberta','Iniciando…')
    $connection = if ($hostMode) { 'Sala PUBLIC' } else { 'Conectado ao anfitrião' }
    $ui.LocalState.Text = "$connection   ·   $($ui.PlayerName.Text.Trim())   ·   $($state.VoiceState)"
    if ($state.Stop) { $ui.Status.Text = 'Encerrando a partida…' }
    $ui.StopButton.IsEnabled = -not $state.Stop
    $ui.FollowButton.Visibility = if ($state.CanFollow) { 'Visible' } else { 'Collapsed' }
    $ui.FollowButton.IsEnabled = -not $state.FollowBusy -and -not $state.Stop -and -not $state.LoadingCheckpoint
    if (-not $state.HasPanel) { return }
    $panel = $state.Panel
    $players = @($panel.Players | Where-Object { $_ })
    $ui.Shared.Text = if ($panel.Checkpoint -and $panel.Checkpoint -ne '-') {
        "Checkpoint compartilhado · $($panel.Checkpoint)"
    } else { 'Aguardando o primeiro checkpoint compartilhado' }
    Show-Player 'First' $players[0]
    Show-Player 'Second' $players[1]
    $canTravel = -not $state.Stop -and -not $state.Target -and -not $state.LoadingCheckpoint
    $ui.Reunite.IsEnabled = $players.Count -eq 2 -and $panel.Checkpoint -ne '-' -and $canTravel
    $ui.Checkpoints.Visibility = if ($panel.Epoch) { 'Visible' } else { 'Collapsed' }
    $ui.CheckpointList.Visibility = if ($panel.Saved.Count) { 'Visible' } else { 'Collapsed' }
    $ui.NoCheckpoints.Visibility = if ($panel.Saved.Count) { 'Collapsed' } else { 'Visible' }
    if ($panel -and $ui.CheckpointList.Items.Count -ne $panel.Saved.Count) {
        $selected = $ui.CheckpointList.SelectedIndex
        $ui.CheckpointList.Items.Clear()
        foreach ($entry in $panel.Saved) {
            [void]$ui.CheckpointList.Items.Add("$($entry.Name)  ·  $($entry.Map)")
        }
        if ($panel.Saved.Count) {
            $ui.CheckpointList.SelectedIndex = if ($selected -ge 0 -and $selected -lt $panel.Saved.Count) {
                $selected
            } else { $panel.Saved.Count - 1 }
        }
    }
    $ready = $players.Count -gt 0 -and -not ($players.State -match '^(aguardando|sem confirmacao)')
    $ui.LoadCheckpoint.IsEnabled = $canTravel -and $ready -and $ui.CheckpointList.SelectedIndex -ge 0
    $ui.ReunionStatus.Text = if ($state.PanelError) { $state.PanelError }
        elseif ($state.Result) { $state.Result -replace 'Ja existe','Já existe' -replace 'nao','não' -replace 'confirmacao','confirmação' -replace 'ja e','já é' -replace 'para tras','para trás' -replace 'Conexao','Conexão' }
        elseif ($players.Count -lt 2) { 'Aguardando os dois jogadores no Multiplayer.' }
        else { 'O Duo pede ao jogador atrasado que carregue o checkpoint compartilhado.' }
}

function Initialize-VoiceMix {
    $state.MixPath = Join-Path $cacheRoot 'Voice\voice-mix.txt'
    $values = '100 100'
    if ([IO.File]::Exists($state.MixPath)) {
        try { $values = [IO.File]::ReadAllText($state.MixPath).Trim() } catch {}
    }
    if ($values -match '^(\d{1,3}) (\d{1,3})$' -and [int]$Matches[1] -le 200 -and [int]$Matches[2] -le 200) {
        $ui.InputGain.Value = [int]$Matches[1]
        $ui.OutputGain.Value = [int]$Matches[2]
    }
    $state.LastMix = "$([int]$ui.InputGain.Value) $([int]$ui.OutputGain.Value)"
}

function Set-VoiceMix {
    $mic = [int]$ui.InputGain.Value
    $speakers = [int]$ui.OutputGain.Value
    $ui.InputLabel.Text = "Microfone · $mic%"
    $ui.OutputLabel.Text = "Voz do parceiro · $speakers%"
    $value = "$mic $speakers"
    if ($value -eq $state.LastMix) { return }
    try {
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $state.MixPath))
        [IO.File]::WriteAllText($state.MixPath, $value, [Text.Encoding]::ASCII)
        $state.LastMix = $value
        $ui.MixWarning.Text = ''
    } catch {
        $ui.MixWarning.Text = 'Aguardando acesso às configurações de volume…'
    }
}

function Show-DuoWindow {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $layout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="OpenOL Duo" Width="860" Height="842" MinWidth="650" MinHeight="500"
        WindowStartupLocation="CenterScreen" Background="#101416" Foreground="#F0F3F2"
        FontFamily="Segoe UI" FontSize="15" UseLayoutRounding="True">
  <Window.Resources>
    <Style TargetType="TextBlock">
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Hint" TargetType="TextBlock" BasedOn="{StaticResource {x:Type TextBlock}}">
      <Setter Property="Foreground" Value="#A6B4B7"/>
      <Setter Property="FontSize" Value="14"/>
    </Style>
    <Style x:Key="Title" TargetType="TextBlock" BasedOn="{StaticResource {x:Type TextBlock}}">
      <Setter Property="FontSize" Value="24"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#1B2225"/>
      <Setter Property="CornerRadius" Value="10"/>
      <Setter Property="Padding" Value="20"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="BorderBrush" Value="#313C40"/>
    </Style>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#F5F7F7"/>
      <Setter Property="Background" Value="#303A3E"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="17,10"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="MinHeight" Value="42"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="surface" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="surface" Property="Opacity" Value=".8"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="surface" Property="Opacity" Value=".65"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="surface" Property="Opacity" Value=".4"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="surface" Property="BorderBrush" Value="White"/>
                <Setter TargetName="surface" Property="BorderThickness" Value="1"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Main" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#FFAD78"/>
      <Setter Property="Foreground" Value="#201610"/>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#101619"/>
      <Setter Property="BorderBrush" Value="#47575C"/>
      <Setter Property="Foreground" Value="#F5F7F7"/>
      <Setter Property="CaretBrush" Value="White"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="Height" Value="42"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="#F5F7F7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Focusable="False" ClickMode="Press"
                            IsChecked="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border Background="#101619" BorderBrush="#47575C" BorderThickness="1">
                      <TextBlock Text="⌄" FontSize="18" Foreground="#CAD6D9" HorizontalAlignment="Right" Margin="0,0,12,4"/>
                    </Border>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" IsHitTestVisible="False"
                                Margin="11,0,35,0" VerticalAlignment="Center"/>
              <Popup x:Name="PART_Popup" IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True">
                <Border Background="#182024" BorderThickness="1" BorderBrush="#47575C" MinWidth="{TemplateBinding ActualWidth}">
                  <ScrollViewer MaxHeight="220" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#F5F7F7"/>
      <Setter Property="Padding" Value="10,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
              <ContentPresenter/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="IsSelected" Value="True"><Setter Property="Foreground" Value="#FFAD78"/></Trigger>
        <Trigger Property="IsHighlighted" Value="True"><Setter Property="Background" Value="#334348"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="#C1CED1"/>
      <Setter Property="Background" Value="#1B2225"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="tab" Background="{TemplateBinding Background}" BorderThickness="0,0,0,3" BorderBrush="Transparent" Padding="4,14">
              <ContentPresenter HorizontalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="tab" Property="Background" Value="#253034"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter Property="Foreground" Value="#FFB584"/>
                <Setter TargetName="tab" Property="BorderBrush" Value="#FFAD78"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="tab" Property="Background" Value="#303A3E"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
    <StackPanel Margin="34,22,34,26">
      <DockPanel Margin="0,0,0,24">
        <TextBlock x:Name="VersionLabel" DockPanel.Dock="Right" Style="{StaticResource Hint}" TextAlignment="Right"/>
        <TextBlock FontSize="27" FontWeight="Bold">OpenOL <Run Foreground="#FFAD78">Duo</Run></TextBlock>
      </DockPanel>
      <StackPanel x:Name="Home" Visibility="Collapsed">
        <UniformGrid Columns="3" Margin="0,0,0,18">
          <RadioButton x:Name="HostMode" Content="Criar partida" GroupName="Mode" IsChecked="True"/>
          <RadioButton x:Name="GuestMode" Content="Entrar com código" GroupName="Mode"/>
          <RadioButton x:Name="UpdateMode" Content="Atualizar" GroupName="Mode"/>
        </UniformGrid>
        <Border Style="{StaticResource Card}" Padding="26">
          <StackPanel>
            <TextBlock x:Name="Heading" Style="{StaticResource Title}"/>
            <TextBlock x:Name="Description" Style="{StaticResource Hint}" Margin="0,6,0,22"/>
            <Grid x:Name="Fields">
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="22"/><ColumnDefinition/></Grid.ColumnDefinitions>
              <StackPanel>
                <Label Target="{Binding ElementName=PlayerName}" Foreground="#DAE3E5" Padding="0,0,0,8" Content="Nome no Outlast"/>
                <TextBox x:Name="PlayerName" MaxLength="32"/>
              </StackPanel>
              <StackPanel x:Name="CodeField" Grid.Column="2">
                <Label Target="{Binding ElementName=JoinCode}" Foreground="#DAE3E5" Padding="0,0,0,8" Content="Código do anfitrião"/>
                <TextBox x:Name="JoinCode" MaxLength="64"/>
              </StackPanel>
              <StackPanel x:Name="VersionField" Grid.Column="2">
                <Label Target="{Binding ElementName=Versions}" Foreground="#DAE3E5" Padding="0,0,0,8" Content="Versão do relay"/>
                <ComboBox x:Name="Versions" Height="42" VerticalContentAlignment="Center" Padding="10,5"/>
              </StackPanel>
            </Grid>
            <CheckBox x:Name="VoiceEnabled" IsChecked="True" FontSize="15" Margin="0,24,0,0" Foreground="#F1F5F5" Content="Ativar voz por proximidade" VerticalContentAlignment="Center"/>
            <TextBlock x:Name="VoiceHint" Style="{StaticResource Hint}" Margin="21,5,0,0" Text="A voz abre em outra janela. Use F8 para silenciar o microfone."/>
            <Button x:Name="StartButton" Style="{StaticResource Main}" IsDefault="True" Margin="0,28,0,0" Height="49"/>
          </StackPanel>
        </Border>
        <TextBlock x:Name="InstallPath" Style="{StaticResource Hint}" Margin="0,18,0,0"/>
      </StackPanel>
      <StackPanel x:Name="Busy" Margin="0,64,0,0">
        <TextBlock Style="{StaticResource Title}" x:Name="BusyTitle" Text="Preparando o Duo"/>
        <ProgressBar IsIndeterminate="True" Height="4" Foreground="#FFAD78" Background="#253034" BorderThickness="0" Margin="0,20,0,12"/>
      </StackPanel>
      <StackPanel x:Name="Session" Visibility="Collapsed">
        <Border Style="{StaticResource Card}" Background="#212A2D" Padding="18,14">
          <DockPanel>
            <Button x:Name="CopyCode" DockPanel.Dock="Right" Content="Copiar código" Margin="16,0,0,0"/>
            <StackPanel>
              <TextBlock x:Name="CodeLabel" Style="{StaticResource Hint}"/>
              <TextBlock x:Name="RoomCode" FontFamily="Consolas" Foreground="#FFB584" FontSize="25" FontWeight="Bold" Margin="0,4,0,0"/>
            </StackPanel>
          </DockPanel>
        </Border>
        <StackPanel x:Name="HostPanel">
          <TextBlock x:Name="Shared" Margin="0,18,0,12" FontWeight="SemiBold"/>
          <UniformGrid Columns="2">
            <Border Style="{StaticResource Card}" Margin="0,0,7,0">
              <StackPanel>
                <TextBlock x:Name="FirstName" Style="{StaticResource Title}"/>
                <TextBlock x:Name="FirstState" Margin="0,4,0,12"/>
                <TextBlock x:Name="FirstMap" Style="{StaticResource Hint}"/>
                <TextBlock x:Name="FirstCheckpoint" Margin="0,6,0,10"/>
                <TextBlock x:Name="FirstVoice"/>
                <TextBlock x:Name="FirstActivity" Style="{StaticResource Hint}" Margin="0,6,0,0"/>
              </StackPanel>
            </Border>
            <Border Style="{StaticResource Card}" Margin="7,0,0,0">
              <StackPanel>
                <TextBlock x:Name="SecondName" Style="{StaticResource Title}"/>
                <TextBlock x:Name="SecondState" Margin="0,4,0,12"/>
                <TextBlock x:Name="SecondMap" Style="{StaticResource Hint}"/>
                <TextBlock x:Name="SecondCheckpoint" Margin="0,6,0,10"/>
                <TextBlock x:Name="SecondVoice"/>
                <TextBlock x:Name="SecondActivity" Style="{StaticResource Hint}" Margin="0,6,0,0"/>
              </StackPanel>
            </Border>
          </UniformGrid>
          <DockPanel x:Name="Checkpoints" Margin="0,16,0,0" Visibility="Collapsed">
            <Button x:Name="LoadCheckpoint" DockPanel.Dock="Right" Content="Carregar checkpoint" Margin="12,0,0,0"/>
            <Grid>
              <TextBlock x:Name="NoCheckpoints" Style="{StaticResource Hint}" Text="Os checkpoints aparecem aqui quando a dupla os alcança."/>
              <ComboBox x:Name="CheckpointList" Height="42" ToolTip="Checkpoints alcançados neste PC"/>
            </Grid>
          </DockPanel>
          <DockPanel Margin="0,16,0,0">
            <Button x:Name="Reunite" DockPanel.Dock="Right" Content="Reunir dupla" Style="{StaticResource Main}" Margin="12,0,0,0"/>
            <TextBlock x:Name="ReunionStatus" Style="{StaticResource Hint}"/>
          </DockPanel>
        </StackPanel>
        <StackPanel x:Name="Mixer" Visibility="Collapsed" Margin="0,16,0,0">
          <UniformGrid Columns="2">
            <StackPanel Margin="0,0,14,0">
              <TextBlock x:Name="InputLabel" FontWeight="SemiBold"/>
              <Slider x:Name="InputGain" Minimum="0" Maximum="200" Value="100" TickFrequency="5" IsSnapToTickEnabled="True"
                      Margin="0,8,0,0" ToolTip="Ganho do microfone enviado ao parceiro. 0% silencia a entrada."/>
            </StackPanel>
            <StackPanel Margin="14,0,0,0">
              <TextBlock x:Name="OutputLabel" FontWeight="SemiBold"/>
              <Slider x:Name="OutputGain" Minimum="0" Maximum="200" Value="100" TickFrequency="5" IsSnapToTickEnabled="True"
                      Margin="0,8,0,0" ToolTip="Volume da voz recebida. 0% silencia a saída."/>
            </StackPanel>
          </UniformGrid>
          <TextBlock x:Name="MixWarning" Foreground="#FFAC98"/>
        </StackPanel>
        <DockPanel Margin="0,18,0,0">
          <Button x:Name="FollowButton" DockPanel.Dock="Right" Content="Entrar no mundo do parceiro" Style="{StaticResource Main}" Margin="12,0,0,0" Visibility="Collapsed"/>
          <TextBlock x:Name="LocalState" Style="{StaticResource Hint}"/>
        </DockPanel>
        <DockPanel Margin="0,18,0,0">
          <Button x:Name="StopButton" DockPanel.Dock="Right" Content="Encerrar partida"/>
          <Button x:Name="OpenGameButton" DockPanel.Dock="Left" Content="Abrir Outlast"/>
          <Button x:Name="VoiceButton" DockPanel.Dock="Left" Content="Abrir voz" Margin="10,0,0,0"/>
          <TextBlock/>
        </DockPanel>
      </StackPanel>
      <DockPanel Margin="0,16,0,0">
        <Button x:Name="CopyError" DockPanel.Dock="Right" Content="Copiar erro" Visibility="Collapsed" Margin="12,0,0,0"/>
        <TextBlock x:Name="Status" Text="Procurando o Outlast na Steam…" Foreground="#A5D8BF" FontSize="15"/>
      </DockPanel>
    </StackPanel>
  </ScrollViewer>
</Window>
'@
    $window = [Windows.Markup.XamlReader]::Parse($layout)
    $ui = @{}
    foreach ($match in [regex]::Matches($layout, 'x:Name="(\w+)"')) {
        $key = $match.Groups[1].Value
        $ui[$key] = $window.FindName($key)
    }
    $state = [hashtable]::Synchronized(@{
        Phase='Loading'; Closing=$false; Stop=$false; Failed=$false
        Status='Procurando o Outlast na Steam…'; Action=$null; Commands=$null
    })
    $window.Height = [Math]::Min($window.Height, [Windows.SystemParameters]::WorkArea.Height - 24)
    Initialize-VoiceMix
    $worker = [PowerShell]::Create()
    $scriptText = [IO.File]::ReadAllText($env:OPENOL_INSTALLER_SELF)
    $source = ([regex]'(?m)^# === OPENOL_POWERSHELL ===\r?$').Split($scriptText,2)[1]
    [void]$worker.AddScript($source).AddArgument($state)
    $job = $worker.BeginInvoke()
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(180)
    $ui.StartButton.Add_Click({ Start-Action })
    foreach ($tab in @($ui.HostMode,$ui.GuestMode,$ui.UpdateMode)) { $tab.Add_Checked({ Set-Mode }) }
    $ui.Versions.Add_SelectionChanged({ if ($ui.Versions.SelectedIndex -ge 0) { Set-Mode } })
    $ui.CopyError.Add_Click({
        try { [Windows.Clipboard]::SetText($state.Status); $ui.CopyError.Content = 'Copiado!' }
        catch { $ui.CopyError.Content = 'Tentar copiar' }
    })
    $ui.CopyCode.Add_Click({
        try { [Windows.Clipboard]::SetText($state.HostCode); $ui.CopyCode.Content = 'Copiado!' }
        catch { $ui.CopyCode.Content = 'Tentar copiar' }
    })
    $ui.LoadCheckpoint.Add_Click({
        $panel = $state.Panel
        $selection = $ui.CheckpointList.SelectedIndex
        if (-not $panel -or $selection -lt 0 -or $selection -ge $panel.Saved.Count) { return }
        $entry = $panel.Saved[$selection]
        $question = "Carregar $($entry.Name) para todos os jogadores conectados? O progresso após esse ponto pode ser perdido."
        $answer = [Windows.MessageBox]::Show($window, $question, 'Carregar checkpoint', 'YesNo', 'Question', 'No')
        if ($answer -eq 'Yes') {
            $state.Result = 'Enviando o pedido de carregamento…'
            $state.Commands.Enqueue("L $($panel.Epoch) $($entry.Id)")
        }
    })
    $ui.Reunite.Add_Click({
        $state.Result = 'Enviando o pedido ao relay…'
        $state.Commands.Enqueue('J')
    })
    $ui.FollowButton.Add_Click({
        if ($state.Phase -ne 'Playing' -or $state.FollowBusy) { return }
        $state.Failed = $false
        $state.FollowBusy = $true
        $state.Status = 'Consultando o mundo do parceiro…'
        $state.Commands.Enqueue('Follow')
    })
    $ui.OpenGameButton.Add_Click({ $state.Commands.Enqueue('Game') })
    $ui.VoiceButton.Add_Click({ $state.Commands.Enqueue('Voice') })
    $ui.StopButton.Add_Click({ $state.Stop = $true })
    $window.Add_Closing({
        param($sender,$eventArgs)
        if ($state.Phase -eq 'Preparing') {
            $eventArgs.Cancel = $true
            $state.Status = 'Aguarde a conclusão da preparação antes de fechar.'
        } elseif ($state.Phase -eq 'Playing' -and -not $state.Stop) {
            $answer = [Windows.MessageBox]::Show($window,'Fechar esta janela encerra a conexão da partida. Deseja sair?', 'OpenOL Duo','YesNo','Question')
            if ($answer -ne 'Yes') { $eventArgs.Cancel = $true }
        }
        if (-not $eventArgs.Cancel) { $state.Closing = $true }
    })
    $timer.Add_Tick({
        if ($job.IsCompleted -and $state.Phase -ne 'Error') {
            $state.Phase = 'Error'
            $state.Status = 'O Duo foi interrompido. Feche a janela e tente novamente.'
            if ($worker.Streams.Error.Count) { $state.Status = $worker.Streams.Error[0].Exception.Message }
            $state.Failed = $true
        }
        if ($state.Latest -and $ui.Versions.Items.Count -eq 0) {
            $state.Versions = @($state.Latest) + @($state.Latest.previous | Where-Object { $_ })
            $ui.PlayerName.Text = if ($state.Name -eq 'Player') { '' } else { $state.Name }
            $ui.JoinCode.Text = $state.Code
            $ui.InstallPath.Text = $state.GameRoot
            $ui.VersionLabel.Text = "Duo $($state.Latest.version)   ·   OpenOL $releaseVersion"
            foreach ($entry in $state.Versions) { [void]$ui.Versions.Items.Add($entry.version) }
            $ui.Versions.SelectedIndex = 0
        }
        $ui.Home.Visibility = if ($state.Phase -eq 'Ready') { 'Visible' } else { 'Collapsed' }
        $ui.Busy.Visibility = if ($state.Phase -in @('Loading','Preparing')) { 'Visible' } else { 'Collapsed' }
        $ui.Session.Visibility = if ($state.Phase -eq 'Playing') { 'Visible' } else { 'Collapsed' }
        $ui.Status.Text = $state.Status
        $ui.CopyError.Visibility = if ($state.Failed) { 'Visible' } else { 'Collapsed' }
        if (-not $state.Failed) { $ui.CopyError.Content = 'Copiar erro' }
        $ui.Status.Foreground = if ($state.Failed) { '#FFAC98' } else { '#A5D8BF' }
        if ($state.Phase -eq 'Playing') {
            if ($state.HasMixer) { Set-VoiceMix }
            Show-DuoSession
        }
        else {
            $ui.CopyCode.Content = 'Copiar código'
            if ($ui.CheckpointList.Items.Count) { $ui.CheckpointList.Items.Clear() }
        }
    })
    try {
        $timer.Start()
        [void]$window.ShowDialog()
    } finally {
        $timer.Stop()
        $state.Closing = $true
        [void]$worker.EndInvoke($job)
        $worker.Dispose()
    }
}

$mutex = [Threading.Mutex]::new($false, 'Local\OpenOL-Duo-Session')
$acquired = $false
try {
    try { $acquired = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $acquired = $true }
    if (-not $acquired) { throw 'O OpenOL Duo já está aberto. Volte à janela anterior.' }
    Show-DuoWindow
} catch {
    Add-Type -AssemblyName PresentationFramework
    [void][Windows.MessageBox]::Show($_.Exception.Message, 'OpenOL Duo')
    exit 1
} finally {
    if ($acquired) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
