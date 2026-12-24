@echo off
setlocal
title OpenOL Duo - jogar e atualizar
set "OPENOL_INSTALLER_SELF=%~f0"
set "OPENOL_GAME_ROOT="
set "OPENOL_DUO_PREPARE_ONLY="
set "OPENOL_DUO_NAME="
powershell.exe -NoLogo -NoProfile -Command "$s=[IO.File]::ReadAllText($env:OPENOL_INSTALLER_SELF); $p=([regex]'(?m)^# === OPENOL_POWERSHELL ===\r?$').Split($s,2); if($p.Count -ne 2){throw 'Instalador incompleto'}; & ([scriptblock]::Create($p[1]))"
if errorlevel 1 (
    echo.
    echo Nao foi possivel preparar a partida. Veja a mensagem acima.
    pause
    exit /b 1
)
exit /b 0

# === OPENOL_POWERSHELL ===
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$releaseVersion = '2.2.0'
$releaseUrl = 'https://github.com/ShyKiss/OpenOL/releases/download/2.2.0/OpenOL.zip'
$releaseSha256 = '307B3B3834F6EFBBA940440133D1CF19ED68FF2C32E585A6CE95CC407A5C8DA9'
$expectedFileCount = 194
$duoVersion = '0.5.0-preview'
$duoUrl = 'https://raw.githubusercontent.com/LucasMath5/OpenOL/duo-launcher/duo'
$relaySha256 = '67F59070A6D4065C7AB1BEB265A49995AB6D2D73816BC7794FBD3E832C66EF58'
$voiceSha256 = '2D781EA6A4B9F8861A3E0D19CBB8CFE47E1A340FF172B95ABD29930CB84F7122'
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
    Write-Host 'O Windows precisa autorizar a escrita na pasta do jogo. Aceite o aviso do UAC.'
    $child = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList '-NoLogo', '-NoProfile', '-EncodedCommand', $encoded -Verb RunAs -PassThru -Wait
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
        Write-Host "Baixando $(Split-Path -Leaf $Path)..."
        $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
        if ($curl) {
            & $curl.Source --fail --location --silent --show-error --connect-timeout 15 --max-time 240 --retry 2 $Url --output $pending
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
            version = '0.4.1-preview'
            clientVersion = '2.2.0'
            relayFile = 'OpenOL_Relay-duo-v0.4.1-preview.exe'
            relaySha256 = '162EA5AE43F8F657552D3DCB7581393B0A807F7BCA98AE6A853A015E75352621'
            voiceFile = 'OpenOL_Duo_Voice-v0.4.1-preview.exe'
            voiceSha256 = $voiceSha256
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

function Select-DuoRelease([object]$Latest) {
    $versions = @($Latest) + @($Latest.previous | Where-Object { $_ })
    for ($i = 0; $i -lt $versions.Count; $i++) {
        $label = if ($i -eq 0) { ' (mais recente)' } else { ' (anterior)' }
        Write-Host "$($i + 1) - Duo $($versions[$i].version)$label"
    }
    do {
        $number = 0
        $choice = Read-Host 'Escolha a versao do relay'
    } until ([int]::TryParse($choice, [ref]$number) -and $number -ge 1 -and $number -le $versions.Count)
    return $versions[$number - 1]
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
        Write-Host 'Verificando os arquivos do jogo...'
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

function Get-DuoPlayerName([string]$GameRoot, [bool]$Playing) {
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
    if (-not $Playing) { return 'Player' }
    do { $name = (Read-Host 'Escolha um nome para o jogo e a voz (letras, numeros ou _, ate 32)').Trim() }
    until ($name -match '^[a-zA-Z0-9_]{1,32}$' -and $name -ne 'Player')
    return $name
}

function Start-DuoVoiceApp([object]$Release) {
    $exe = Get-DuoVoiceApp $Release
    $savedName = $env:OPENOL_VOICE_NAME
    try {
        $env:OPENOL_VOICE_NAME = $env:OPENOL_DUO_NAME
        return Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) -WindowStyle Normal -PassThru
    } finally { $env:OPENOL_VOICE_NAME = $savedName }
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
        $started = $process.Start()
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

function Wait-Tunnel([Diagnostics.Process]$Process, [string]$Log, [string]$ErrorLog, [bool]$IsHost) {
    $until = [DateTime]::UtcNow.AddSeconds(75)
    do {
        $Process.Refresh()
        if ($Process.HasExited) { break }
        $events = @(Read-TunnelEvents $Log)
        if ($IsHost) {
            $code = @($events | Where-Object event -eq 'static_code' | Select-Object -Last 1)
            if ($code.Count -and @($events | Where-Object event -eq 'lobby_ready').Count) { return $code[0].code }
        } elseif (Test-PortBound) { return }
        Start-Sleep -Seconds 1
    } while ([DateTime]::UtcNow -lt $until)
    Get-Content -LiteralPath $Log,$ErrorLog -Tail 15 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }
    throw 'Porthole nao conseguiu preparar a conexao. Verifique se a Steam esta online e se o codigo do anfitriao esta correto.'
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

function Invoke-Duo {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Path $cacheRoot -Force | Out-Null
    $gameRoot = if ($env:OPENOL_GAME_ROOT) { $env:OPENOL_GAME_ROOT } else { Find-OutlastDirectory }
    if ($env:OPENOL_DUO_PREPARE_ONLY) { Invoke-PrepareGame $gameRoot; return }
    if (-not (Get-Process -Name steam -ErrorAction SilentlyContinue)) {
        Start-Process 'steam://open/main'
        Write-Host 'Abra a Steam, faca login e aguarde ficar online.'
        [void](Read-Host 'Depois pressione ENTER')
    }
    $latest = Get-DuoRelease
    $release = $latest
    do {
        Write-Host "OpenOL Duo $($release.version) | cliente $releaseVersion" -ForegroundColor Cyan
        Write-Host '1 - Criar partida (anfitriao)'
        Write-Host '2 - Entrar na partida (convidado)'
        Write-Host '3 - Apenas instalar/atualizar o jogo'
        Write-Host '4 - Escolher outra versao do relay (anfitriao)'
        $role = Read-Host 'Escolha 1, 2, 3 ou 4'
        if ($role -eq '4') { $release = Select-DuoRelease $latest }
    } until ($role -in @('1','2','3'))
    if ($role -ne '3') { Stop-AbandonedDuoProcesses; Assert-PortFree }
    $env:OPENOL_DUO_NAME = Get-DuoPlayerName $gameRoot ($role -ne '3')
    Invoke-PrepareGame $gameRoot
    if ($role -eq '3') { Write-Host 'Preparacao concluida.'; return }
    $porthole = Get-Porthole
    $isHost = $role -eq '1'
    $voiceRelease = if ($isHost) { $release } else { $latest }
    $wantVoice = $false
    if ($voiceRelease.voiceFile) {
        do { $answer = (Read-Host 'Voz por proximidade ativa por padrao. ENTER para usar, N para jogar sem voz').Trim() } until ($answer -in @('', 'S', 'N'))
        $wantVoice = $answer -ne 'N'
    }
    $relayProcess = $null
    $panelPrefix = $null
    $panelOpen = $false
    $lastReunion = ''
    $nextPanel = [DateTime]::MinValue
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
                $relayProcess = Start-Process -FilePath $relay -ArgumentList '--ip','127.0.0.1','--port',"$port",'--name','OpenOL-Duo' -WorkingDirectory (Split-Path -Parent $relay) -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $logs 'relay.log') -RedirectStandardError (Join-Path $logs 'relay.err.log')
            } finally {
                $env:OPENOL_DUO_VOICE = $savedVoice
                $env:OPENOL_DUO_PANEL = $savedPanel
            }
            $until = [DateTime]::UtcNow.AddSeconds(15)
            while (-not $relayProcess.HasExited -and -not (Test-PortBound) -and [DateTime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 500 }
            if ($relayProcess.HasExited -or -not (Test-PortBound)) { throw 'O relay Duo nao abriu a porta UDP 7777.' }
            Write-Host 'Relay Duo iniciado.' -ForegroundColor Green
            $command = @('expose', "udp/127.0.0.1:$port", '--visibility', 'private', '--max-peers', '2', '--game-name', 'OpenOL-Duo')
        } else {
            $savedCode = Join-Path $cacheRoot 'host-code.txt'
            $previousCode = if (Test-Path -LiteralPath $savedCode) { [IO.File]::ReadAllText($savedCode).Trim() } else { '' }
            do {
                $prompt = if ($previousCode) { "Codigo do anfitriao (ENTER para reutilizar $previousCode)" } else { 'Digite o codigo que o anfitriao enviou' }
                $code = (Read-Host $prompt).Trim()
                if (-not $code) { $code = $previousCode }
            } until ($code -match '^[A-Za-z0-9-]{4,64}$')
            $command = @('connect', $code, '--auto-approve-ports', "udp/$port")
        }
        $arguments = @('--json', '--lang', 'en', '--config', ('"' + $config + '"')) + $command
        Write-Host 'Preparando conexao pela Steam...'
        $tunnelStreams = Start-DuoTunnel $porthole $arguments $tunnelLog $tunnelErr
        $tunnel = $tunnelStreams.Process
        $hostCode = Wait-Tunnel $tunnel $tunnelLog $tunnelErr $isHost
        if ($isHost) {
            Write-Host "CODIGO PARA SEU AMIGO: $hostCode" -ForegroundColor Green
            Write-Host 'Envie este codigo se ele estiver diferente do que seu amigo tem.'
        } else {
            [IO.File]::WriteAllText($savedCode, $code)
            Write-Host 'Conexao ao anfitriao pronta.' -ForegroundColor Green
        }
        Open-Game
        if ($wantVoice) {
            try {
                $voiceProcess = Start-DuoVoiceApp $voiceRelease
                if ($voiceRelease.version -eq '0.4.0-preview') {
                    Write-Host 'Versao anterior da voz. Use F8 para ativar o microfone.'
                } else {
                    Write-Host 'A voz ativa automaticamente por volume. F8 alterna mudo/ativo. T ajusta o limiar na janela de voz.'
                }
            } catch { Write-Host "Voz indisponivel: $($_.Exception.Message). A partida pode continuar." -ForegroundColor Yellow }
            Write-Host 'V reabre a janela de voz se ela fechar.'
        }
        if ($panelPrefix) {
            Write-Host 'P abre/fecha o painel de conexao. J tenta reunir a dupla no checkpoint.' -ForegroundColor Cyan
        }
        Write-Host 'Deixe esta janela aberta enquanto joga.'
        Write-Host 'Se fechar o jogo, pressione R aqui para abri-lo de novo. Q encerra o Duo.'
        while (-not $tunnel.HasExited -and (-not $isHost -or -not $relayProcess.HasExited)) {
            $reunite = $false
            if ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true).Key
                if ($key -eq 'Q') { return }
                if ($key -eq 'R') { Open-Game }
                if ($panelPrefix -and $key -eq 'P') {
                    $panelOpen = -not $panelOpen
                    $nextPanel = [DateTime]::MinValue
                    if (-not $panelOpen) { Write-Host 'Painel fechado. P abre o painel, J reune a dupla, Q encerra.' }
                }
                if ($panelPrefix -and $key -eq 'J') { $reunite = $true }
                if ($key -eq 'V' -and $wantVoice -and (-not $voiceProcess -or $voiceProcess.HasExited)) {
                    try { $voiceProcess = Start-DuoVoiceApp $voiceRelease }
                    catch { Write-Host "Voz indisponivel: $($_.Exception.Message)" -ForegroundColor Yellow }
                }
            }
            if ($reunite -or ($panelOpen -and [DateTime]::UtcNow -ge $nextPanel)) {
                try {
                    $command = if ($reunite) { 'J' } else { 'P' }
                    $lines = @(Get-DuoPanel $panelPrefix $command)
                    if ($reunite) { $lastReunion = $lines | Where-Object { $_ -like 'Reunir dupla:*' } }
                    if ($panelOpen) {
                        Clear-Host
                        Write-Host "OpenOL Duo $($release.version) | Codigo: $hostCode" -ForegroundColor Green
                        Write-Host 'P fecha o painel | J reunir dupla | R abrir jogo | V reabrir voz | Q sair'
                    }
                    foreach ($line in $lines) { Write-Host $line }
                    if ($panelOpen -and -not $reunite -and $lastReunion) {
                        Write-Host "Ultimo pedido - $lastReunion" -ForegroundColor Cyan
                    }
                    $nextPanel = [DateTime]::UtcNow.AddSeconds(1)
                } catch {
                    $panelOpen = $false
                    Write-Host "Painel indisponivel: $($_.Exception.Message)" -ForegroundColor Yellow
                }
            }
            Start-Sleep -Milliseconds 100
        }
        throw "Um dos servicos do Duo foi encerrado. Consulte $logs e abra o BAT novamente."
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

function Start-DuoSession {
    if ($env:OPENOL_DUO_PREPARE_ONLY) { Invoke-Duo; return }
    $mutex = [Threading.Mutex]::new($false, 'Local\OpenOL-Duo-Session')
    $acquired = $false
    try {
        try { $acquired = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $acquired = $true }
        if (-not $acquired) { throw 'O BAT do OpenOL Duo ja esta aberto. Volte para a janela anterior.' }
        Invoke-Duo
    } finally {
        if ($acquired) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

try { Start-DuoSession; exit 0 } catch {
    Write-Host ('ERRO: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
