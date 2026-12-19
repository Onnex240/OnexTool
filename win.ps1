#requires -Version 5.1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$script:AppName = 'ONEXTOOL'
$script:Version = '2.0'
$script:LogPath = Join-Path $env:ProgramData 'OnexTool\Logs\OnexTool.log'
$script:BackupPath = Join-Path $env:ProgramData 'OnexTool\Backups'
$script:CurrentPage = 'Dashboard'
$script:Busy = $false

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-Log {
    param([string]$Message, [ValidateSet('INFO','WARN','ERROR','SUCCESS')] [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try {
        $dir = Split-Path $script:LogPath
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8
    } catch {}
    if ($script:LogBox -and -not $script:LogBox.IsDisposed) {
        $script:LogBox.AppendText($line + [Environment]::NewLine)
        $script:LogBox.SelectionStart = $script:LogBox.TextLength
        $script:LogBox.ScrollToCaret()
    }
}

function Invoke-Logged {
    param([string]$Name, [scriptblock]$Action, [switch]$NeedsRestart)
    if ($script:Busy) { return }
    $script:Busy = $true
    $script:Progress.Style = 'Marquee'
    $script:StatusLabel.Text = "En cours : $Name"
    Write-Log "DÃ©but : $Name"
    try {
        & $Action
        Write-Log "TerminÃ© : $Name" 'SUCCESS'
        if ($NeedsRestart) { Write-Log 'Un redÃ©marrage est nÃ©cessaire pour finaliser cette opÃ©ration.' 'WARN' }
        $script:StatusLabel.Text = if ($NeedsRestart) { 'TerminÃ© â€” redÃ©marrage requis' } else { 'OpÃ©ration terminÃ©e' }
    } catch {
        Write-Log ("Ã‰chec : {0} â€” {1}" -f $Name, $_.Exception.Message) 'ERROR'
        $script:StatusLabel.Text = 'Erreur â€” consulter le journal'
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'OnexTool', 'OK', 'Error') | Out-Null
    } finally {
        $script:Progress.Style = 'Blocks'
        $script:Progress.Value = 0
        $script:Busy = $false
    }
}

function Confirm-Action {
    param([string]$Text)
    return ([System.Windows.Forms.MessageBox]::Show($Text, 'Confirmation', 'YesNo', 'Warning') -eq [System.Windows.Forms.DialogResult]::Yes)
}

function New-RestorePoint {
    try {
        Enable-ComputerRestore -Drive $env:SystemDrive -ErrorAction Stop
        Checkpoint-Computer -Description 'OnexTool - Avant modifications' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Write-Log 'Point de restauration crÃ©Ã©.' 'SUCCESS'
    } catch {
        Write-Log "Point de restauration non crÃ©Ã© : $($_.Exception.Message)" 'WARN'
    }
}

function Get-SystemSummary {
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $gpu = (Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name) -join ', '
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    $bios = Get-CimInstance Win32_ComputerSystem
    $tpm = try { Get-Tpm } catch { $null }
    $secure = try { Confirm-SecureBootUEFI } catch { $null }
    $wu = try { (Get-Service wuauserv).Status } catch { 'Inconnu' }
    [pscustomobject]@{
        Windows = $os.Caption
        Build = $os.BuildNumber
        CPU = $cpu.Name
        RAM = ('{0:N1} Go' -f ($os.TotalVisibleMemorySize / 1MB))
        GPU = $gpu
        Disk = ('{0:N1} Go libres / {1:N1} Go' -f ($disk.FreeSpace / 1GB), ($disk.Size / 1GB))
        BIOS = $bios.BootupState
        TPM = if ($tpm) { "PrÃ©sent : $($tpm.TpmPresent), prÃªt : $($tpm.TpmReady)" } else { 'Indisponible' }
        SecureBoot = if ($null -eq $secure) { 'Non disponible / Legacy' } else { [string]$secure }
        WindowsUpdate = [string]$wu
    }
}

function Invoke-ExternalCommand {
    param([string]$File, [string[]]$Arguments)
    $p = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru -NoNewWindow
    if ($p.ExitCode -ne 0) { throw "$File a retournÃ© le code $($p.ExitCode)." }
}

function Get-InstalledWinget {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { throw 'WinGet est introuvable. Installez ou mettez Ã  jour App Installer depuis Microsoft Store.' }
}

function Invoke-WingetInstall {
    param([string]$Id)
    Get-InstalledWinget
    Invoke-ExternalCommand 'winget.exe' @('install','--id',$Id,'--exact','--source','winget','--accept-package-agreements','--accept-source-agreements')
}

function Invoke-WingetUninstall {
    param([string]$Id)
    Get-InstalledWinget
    Invoke-ExternalCommand 'winget.exe' @('uninstall','--id',$Id,'--exact','--source','winget','--silent')
}

function Invoke-WingetUpgrade {
    Get-InstalledWinget
    Invoke-ExternalCommand 'winget.exe' @('upgrade','--all','--include-unknown','--accept-package-agreements','--accept-source-agreements')
}

function Get-RiotStatus {
    $vgc = Get-Service -Name vgc -ErrorAction SilentlyContinue
    $vgk = Get-CimInstance Win32_SystemDriver -Filter "Name='vgk'" -ErrorAction SilentlyContinue
    $tpm = try { Get-Tpm } catch { $null }
    $secure = try { Confirm-SecureBootUEFI } catch { $null }
    [pscustomobject]@{
        VGC = if ($vgc) { "$($vgc.Status) â€” dÃ©marrage $($vgc.StartType)" } else { 'Service absent' }
        VGK = if ($vgk) { [string]$vgk.State } else { 'Pilote absent ou non dÃ©tectÃ©' }
        TPM = if ($tpm) { "PrÃ©sent=$($tpm.TpmPresent), prÃªt=$($tpm.TpmReady), activÃ©=$($tpm.TpmEnabled)" } else { 'Indisponible' }
        SecureBoot = if ($null -eq $secure) { 'Non disponible / Legacy' } else { [string]$secure }
        Firmware = (Get-ComputerInfo -Property BiosFirmwareType).BiosFirmwareType
    }
}

function Invoke-PageAction {
    param([string]$Action)
    if ($Action.StartsWith('install:')) {
        $packageId = $Action.Substring(8)
        if (Confirm-Action "Installer le package WinGet $packageId ?") { Invoke-Logged "Installation $packageId" { Invoke-WingetInstall $packageId } }
        return
    }
    switch ($Action) {
        'sfc' { Invoke-Logged 'SFC /scannow' { Invoke-ExternalCommand 'sfc.exe' @('/scannow') } }
        'dismrestore' { Invoke-Logged 'DISM RestoreHealth' { Invoke-ExternalCommand 'dism.exe' @('/Online','/Cleanup-Image','/RestoreHealth') } }
        'dismscan' { Invoke-Logged 'DISM ScanHealth' { Invoke-ExternalCommand 'dism.exe' @('/Online','/Cleanup-Image','/ScanHealth') } }
        'dismcheck' { Invoke-Logged 'DISM CheckHealth' { Invoke-ExternalCommand 'dism.exe' @('/Online','/Cleanup-Image','/CheckHealth') } }
        'chkdsk' { Invoke-Logged 'VÃ©rification disque' { Invoke-ExternalCommand 'chkdsk.exe' @($env:SystemDrive,'/scan') } }
        'temp' { Invoke-Logged 'Nettoyage fichiers temporaires' { $paths = @($env:TEMP,(Join-Path $env:WINDIR 'Temp')); foreach ($p in $paths) { if (Test-Path $p) { Get-ChildItem $p -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue } } } }
        'dns' { Invoke-Logged 'Vidage DNS' { Invoke-ExternalCommand 'ipconfig.exe' @('/flushdns') } }
        'winsock' { if (Confirm-Action 'RÃ©initialiser Winsock ? Un redÃ©marrage sera gÃ©nÃ©ralement nÃ©cessaire.') { Invoke-Logged 'RÃ©initialisation Winsock' { Invoke-ExternalCommand 'netsh.exe' @('winsock','reset') } -NeedsRestart } }
        'network' { Invoke-Logged 'Diagnostic rÃ©seau' { ipconfig /all | Out-String | ForEach-Object { Write-Log $_ }; Test-NetConnection -ComputerName 1.1.1.1 -Port 443 | Format-List | Out-String | ForEach-Object { Write-Log $_ } } }
        'wu' { if (Confirm-Action 'ArrÃªter les services Windows Update et renommer les caches SoftwareDistribution et catroot2 ?') { Invoke-Logged 'RÃ©initialisation Windows Update' { Stop-Service wuauserv,bits,cryptsvc -Force -ErrorAction SilentlyContinue; $stamp = Get-Date -Format yyyyMMddHHmmss; Rename-Item "$env:WINDIR\SoftwareDistribution" "SoftwareDistribution.OnexTool.$stamp" -ErrorAction SilentlyContinue; Rename-Item "$env:WINDIR\System32\catroot2" "catroot2.OnexTool.$stamp" -ErrorAction SilentlyContinue; Start-Service cryptsvc,bits,wuauserv -ErrorAction SilentlyContinue } -NeedsRestart } }
        'store' { Invoke-Logged 'RÃ©initialisation Microsoft Store' { Invoke-ExternalCommand 'wsreset.exe' @() } }
        'restore' { Invoke-Logged 'Point de restauration' { New-RestorePoint } }
        'power' { Invoke-Logged 'Activation Ultimate Performance' { $out = powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61; $guid = [regex]::Match(($out -join ' '),'[a-fA-F0-9-]{36}').Value; if ($guid) { powercfg -setactive $guid } else { throw 'Impossible de crÃ©er le plan Ultimate Performance.' } } }
        'balanced' { Invoke-Logged 'Plan Ã©quilibrÃ©' { powercfg -setactive SCHEME_BALANCED } }
        'gamemodeon' { Invoke-Logged 'Game Mode activÃ©' { New-Item 'HKCU:\Software\Microsoft\GameBar' -Force | Out-Null; Set-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -Name AutoGameModeEnabled -Type DWord -Value 1; Set-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -Name AllowAutoGameMode -Type DWord -Value 1 } }
        'gamemodeoff' { Invoke-Logged 'Game Mode dÃ©sactivÃ©' { New-Item 'HKCU:\Software\Microsoft\GameBar' -Force | Out-Null; Set-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -Name AutoGameModeEnabled -Type DWord -Value 0; Set-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -Name AllowAutoGameMode -Type DWord -Value 0 } }
        'visual' { Invoke-Logged 'Effets visuels performance' { New-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Force | Out-Null; Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Name VisualFXSetting -Type DWord -Value 2 } }
        'startup' { Invoke-Logged 'Ouverture du gestionnaire de dÃ©marrage' { Start-Process 'ms-settings:startupapps' } }
        'services' { Invoke-Logged 'Ouverture des services' { Start-Process services.msc } }
        'device' { Invoke-Logged 'Gestionnaire de pÃ©riphÃ©riques' { Start-Process devmgmt.msc } }
        'taskmgr' { Invoke-Logged 'Gestionnaire des tÃ¢ches' { Start-Process taskmgr.exe } }
        'event' { Invoke-Logged 'Observateur Ã©vÃ©nements' { Start-Process eventvwr.msc } }
        'disk' { Invoke-Logged 'Gestion des disques' { Start-Process diskmgmt.msc } }
        'sysinfo' { Invoke-Logged 'Informations systÃ¨me' { Start-Process msinfo32.exe } }
        'windowsupdate' { Invoke-Logged 'Windows Update' { Start-Process 'ms-settings:windowsupdate' } }
        'updates' { Invoke-Logged 'Mise Ã  jour WinGet' { Invoke-WingetUpgrade } }
        'riot' { Invoke-Logged 'Diagnostic Riot Vanguard' { $r = Get-RiotStatus; $r | Format-List | Out-String | ForEach-Object { Write-Log $_ }; [System.Windows.Forms.MessageBox]::Show(($r | Format-List | Out-String),'Diagnostic Riot','OK','Information') | Out-Null } }
        'vgcstart' { Invoke-Logged 'DÃ©marrage service vgc' { $s = Get-Service vgc -ErrorAction Stop; Set-Service vgc -StartupType Automatic; Start-Service vgc } }
        'shader' { if (Confirm-Action 'Supprimer les caches shaders connus ? Ils seront recrÃ©Ã©s par Windows et les jeux. Fermez vos jeux avant de continuer.') { Invoke-Logged 'Nettoyage caches shaders' { $paths = @((Join-Path $env:LOCALAPPDATA 'D3DSCache'),(Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache'),(Join-Path $env:LOCALAPPDATA 'AMD\DxCache'),(Join-Path $env:LOCALAPPDATA 'AMD\GLCache')); foreach ($p in $paths) { if (Test-Path $p) { Get-ChildItem $p -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue } } } } }
        'tpm' { Invoke-Logged 'Diagnostic sÃ©curitÃ© Windows' { $r = Get-RiotStatus; $r | Format-List | Out-String | ForEach-Object { Write-Log $_ }; [System.Windows.Forms.MessageBox]::Show(($r | Format-List | Out-String),'TPM / Secure Boot','OK','Information') | Out-Null } }
        'features' { Invoke-Logged 'FonctionnalitÃ©s Windows' { Start-Process optionalfeatures.exe } }
        'dotnet35' { if (Confirm-Action 'Activer .NET Framework 3.5 via Windows Update ?') { Invoke-Logged '.NET Framework 3.5' { Invoke-ExternalCommand 'dism.exe' @('/Online','/Enable-Feature','/FeatureName:NetFx3','/All') } -NeedsRestart } }
        'hyperv' { if (Confirm-Action 'Activer Hyper-V ? Cette fonction dÃ©pend de lâ€™Ã©dition Windows et du matÃ©riel.') { Invoke-Logged 'Activation Hyper-V' { Invoke-ExternalCommand 'dism.exe' @('/Online','/Enable-Feature','/FeatureName:Microsoft-Hyper-V','/All') } -NeedsRestart } }
        'wsl' { Invoke-Logged 'Installation WSL' { Invoke-ExternalCommand 'wsl.exe' @('--install','--no-distribution') } -NeedsRestart }
        'defender' { Invoke-Logged 'Ã‰tat Microsoft Defender' { Get-MpComputerStatus | Format-List | Out-String | ForEach-Object { Write-Log $_ } } }
    }
}

function New-ActionButton {
    param([string]$Text,[string]$Action,[int]$X,[int]$Y,[int]$Width=205)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Location = New-Object Drawing.Point($X,$Y); $b.Size = New-Object Drawing.Size($Width,38)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 1; $b.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(55,105,180)
    $b.BackColor = [Drawing.Color]::FromArgb(35,42,55); $b.ForeColor = [Drawing.Color]::White; $b.Font = New-Object Drawing.Font('Segoe UI',9)
    $b.Add_Click({ Invoke-PageAction $this.Tag }.GetNewClosure()); $b.Tag = $Action
    return $b
}

function Add-Label {
    param($Parent,[string]$Text,[int]$X,[int]$Y,[int]$W=650,[int]$H=28,[int]$Size=10,[bool]$Bold=$false)
    $l = New-Object System.Windows.Forms.Label; $l.Text=$Text; $l.Location=New-Object Drawing.Point($X,$Y); $l.Size=New-Object Drawing.Size($W,$H); $l.ForeColor=[Drawing.Color]::Gainsboro
    $style = if ($Bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }; $l.Font=New-Object Drawing.Font('Segoe UI',$Size,$style); $Parent.Controls.Add($l); return $l
}

function Show-Page {
    param([string]$Page)
    $script:CurrentPage = $Page; $script:Content.Controls.Clear()
    Add-Label $script:Content $Page 24 18 700 40 20 $true | Out-Null
    switch ($Page) {
        'Dashboard' {
            $summary = Get-SystemSummary; $y=75
            foreach ($prop in $summary.PSObject.Properties) { Add-Label $script:Content ($prop.Name.ToUpper()) 28 $y 145 24 9 $true | Out-Null; Add-Label $script:Content ([string]$prop.Value) 180 $y 650 30 10 $false | Out-Null; $y += 38 }
            $script:Content.Controls.Add((New-ActionButton 'CrÃ©er un point de restauration' 'restore' 28 ($y+8) 240))
            $script:Content.Controls.Add((New-ActionButton 'Ouvrir Windows Update' 'windowsupdate' 285 ($y+8) 220))
        }
        'Tweaks' {
            Add-Label $script:Content 'Essential Tweaks' 28 70 500 28 13 $true | Out-Null
            $items=@(@('Nettoyer fichiers temporaires','temp'),@('Game Mode activÃ©','gamemodeon'),@('Game Mode dÃ©sactivÃ©','gamemodeoff'),@('Effets visuels performance','visual'),@('Plan Ultimate Performance','power'),@('Plan Ã©quilibrÃ©','balanced'),@('GÃ©rer les applications au dÃ©marrage','startup'),@('CrÃ©er point de restauration','restore'))
            $i=0; foreach($it in $items){$x=28+(($i%3)*225);$y=110+([math]::Floor($i/3)*52);$script:Content.Controls.Add((New-ActionButton $it[0] $it[1] $x $y 210));$i++}
            Add-Label $script:Content 'Advanced' 28 270 500 28 13 $true | Out-Null
            Add-Label $script:Content 'Les modifications avancÃ©es sont volontairement limitÃ©es aux actions rÃ©versibles et documentÃ©es. Aucun service de sÃ©curitÃ© nâ€™est dÃ©sactivÃ©.' 28 305 760 55 9 $false | Out-Null
        }
        'Repair' {
            $items=@(@('SFC /scannow','sfc'),@('DISM CheckHealth','dismcheck'),@('DISM ScanHealth','dismscan'),@('DISM RestoreHealth','dismrestore'),@('VÃ©rifier le disque','chkdsk'),@('RÃ©initialiser Windows Update','wu'),@('RÃ©initialiser Microsoft Store','store'),@('Diagnostic rÃ©seau','network'),@('Vider le cache DNS','dns'),@('RÃ©initialiser Winsock','winsock'),@('Point de restauration','restore'))
            $i=0;foreach($it in $items){$x=28+(($i%3)*225);$y=78+([math]::Floor($i/3)*52);$script:Content.Controls.Add((New-ActionButton $it[0] $it[1] $x $y 210));$i++}
            Add-Label $script:Content 'Media Foundation, Media Feature Pack et DLL multimÃ©dias : diagnostic Windows N Ã  ajouter selon lâ€™Ã©dition et la version dÃ©tectÃ©es. Aucune DLL ne sera tÃ©lÃ©chargÃ©e depuis une source tierce.' 28 285 760 60 9 $false | Out-Null
        }
        'Gaming' {
            $items=@(@('Diagnostic TPM / Secure Boot','tpm'),@('Diagnostic Riot Vanguard','riot'),@('DÃ©marrer le service vgc','vgcstart'),@('Nettoyer caches shaders','shader'),@('Ã‰tat Microsoft Defender','defender'),@('Diagnostic rÃ©seau','network'),@('SFC /scannow','sfc'),@('DISM RestoreHealth','dismrestore'))
            $i=0;foreach($it in $items){$x=28+(($i%3)*225);$y=78+([math]::Floor($i/3)*52);$script:Content.Controls.Add((New-ActionButton $it[0] $it[1] $x $y 210));$i++}
            Add-Label $script:Content 'VAN 9001 / 9003 : contrÃ´les TPM, Secure Boot et firmware UEFI. VAN 1067 : consulter le service vgc, le pilote vgk et les journaux systÃ¨me. OnexTool ne contourne aucune exigence Vanguard.' 28 245 760 60 9 $false | Out-Null
        }
        'Install' {
            Add-Label $script:Content 'Catalogue WinGet' 28 70 500 28 13 $true | Out-Null
            $apps=@(@('Google Chrome','Google.Chrome'),@('Mozilla Firefox','Mozilla.Firefox'),@('Brave','Brave.Brave'),@('Discord','Discord.Discord'),@('Steam','Valve.Steam'),@('Epic Games','EpicGames.EpicGamesLauncher'),@('Riot Client','RiotGames.RiotClient'),@('7-Zip','7zip.7zip'),@('VLC','VideoLAN.VLC'),@('OBS Studio','OBSProject.OBSStudio'),@('Visual Studio Code','Microsoft.VisualStudioCode'),@('Spotify','Spotify.Spotify'))
            $i=0;foreach($it in $apps){$x=28+(($i%3)*225);$y=108+([math]::Floor($i/3)*50);$script:Content.Controls.Add((New-ActionButton ("Installer "+$it[0]) ('install:'+ $it[1]) $x $y 210));$i++}
            $script:Content.Controls.Add((New-ActionButton 'Mettre Ã  jour toutes les applications' 'updates' 28 330 270))
            $search = New-Object Windows.Forms.TextBox; $search.Location=New-Object Drawing.Point(28,385);$search.Size=New-Object Drawing.Size(430,28);$search.BackColor=[Drawing.Color]::FromArgb(30,35,45);$search.ForeColor=[Drawing.Color]::White;$search.Text='Rechercher un package WinGet';$script:Content.Controls.Add($search)
            $find=New-Object Windows.Forms.Button;$find.Text='Rechercher';$find.Location=New-Object Drawing.Point(470,382);$find.Size=New-Object Drawing.Size(120,32);$script:Content.Controls.Add($find)
            $find.Add_Click({$q=$search.Text;if($q -and $q -ne 'Rechercher un package WinGet'){Invoke-Logged 'Recherche WinGet' { Get-InstalledWinget; winget search $q | Out-String | ForEach-Object {Write-Log $_} }}})
        }
        'Config' {
            $items=@(@('FonctionnalitÃ©s Windows','features'),@('Activer .NET Framework 3.5','dotnet35'),@('Activer Hyper-V','hyperv'),@('Installer WSL','wsl'))
            $i=0;foreach($it in $items){$script:Content.Controls.Add((New-ActionButton $it[0] $it[1] 28 (78+$i*52) 260));$i++}
            Add-Label $script:Content 'Windows Media Feature Pack, OpenSSH, Sandbox et DirectPlay peuvent Ãªtre gÃ©rÃ©s depuis FonctionnalitÃ©s Windows. Leur disponibilitÃ© dÃ©pend de lâ€™Ã©dition Windows.' 28 310 760 50 9 $false | Out-Null
        }
        'Updates' {
            $script:Content.Controls.Add((New-ActionButton 'Ouvrir Windows Update' 'windowsupdate' 28 80 230))
            $script:Content.Controls.Add((New-ActionButton 'Mettre Ã  jour via WinGet' 'updates' 28 132 230))
            $script:Content.Controls.Add((New-ActionButton 'RÃ©initialiser Windows Update' 'wu' 28 184 230))
        }
        'Tools' {
            $items=@(@('Gestionnaire de pÃ©riphÃ©riques','device'),@('Gestionnaire des tÃ¢ches','taskmgr'),@('Services Windows','services'),@('Observateur Ã©vÃ©nements','event'),@('Gestion des disques','disk'),@('Informations systÃ¨me','sysinfo'),@('Applications au dÃ©marrage','startup'))
            $i=0;foreach($it in $items){$x=28+(($i%3)*225);$y=78+([math]::Floor($i/3)*52);$script:Content.Controls.Add((New-ActionButton $it[0] $it[1] $x $y 210));$i++}
        }
        'Logs' {
            Add-Label $script:Content "Journal : $script:LogPath" 28 65 760 25 9 $false | Out-Null
            $script:LogBox = New-Object Windows.Forms.TextBox; $script:LogBox.Multiline=$true;$script:LogBox.ReadOnly=$true;$script:LogBox.ScrollBars='Vertical';$script:LogBox.Location=New-Object Drawing.Point(28,98);$script:LogBox.Size=New-Object Drawing.Size(760,350);$script:LogBox.BackColor=[Drawing.Color]::FromArgb(15,18,24);$script:LogBox.ForeColor=[Drawing.Color]::Gainsboro;$script:LogBox.Font=New-Object Drawing.Font('Consolas',8);$script:Content.Controls.Add($script:LogBox)
            if(Test-Path $script:LogPath){$script:LogBox.Text = ((Get-Content $script:LogPath -Tail 500 -ErrorAction SilentlyContinue) -join [Environment]::NewLine)}
        }
    }
}

if (-not (Test-Administrator)) {
    $argsLine = @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $PSCommandPath)) -join ' '
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argsLine
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$script:Form = New-Object Windows.Forms.Form
$script:Form.Text = "ONEXTOOL â€” WINDOWS UTILITY TOOLKIT v$script:Version"
$script:Form.Size = New-Object Drawing.Size(1080,720);$script:Form.MinimumSize=New-Object Drawing.Size(900,620);$script:Form.StartPosition='CenterScreen';$script:Form.BackColor=[Drawing.Color]::FromArgb(18,21,28);$script:Form.ForeColor=[Drawing.Color]::White
$side=New-Object Windows.Forms.Panel;$side.Dock='Left';$side.Width=205;$side.BackColor=[Drawing.Color]::FromArgb(12,15,21);$script:Form.Controls.Add($side)
$head=New-Object Windows.Forms.Label;$head.Text="ONEXTOOL`nWINDOWS UTILITY TOOLKIT`nVERSION 2.0";$head.Location=New-Object Drawing.Point(18,22);$head.Size=New-Object Drawing.Size(175,78);$head.ForeColor=[Drawing.Color]::FromArgb(45,140,255);$head.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold);$side.Controls.Add($head)
$pages=@('Dashboard','Tweaks','Repair','Gaming','Install','Config','Updates','Tools','Logs')
for($i=0;$i -lt $pages.Count;$i++){$b=New-Object Windows.Forms.Button;$b.Text=$pages[$i];$b.Tag=$pages[$i];$b.Location=New-Object Drawing.Point(12,(120+$i*48));$b.Size=New-Object Drawing.Size(180,40);$b.FlatStyle='Flat';$b.FlatAppearance.BorderSize=0;$b.BackColor=[Drawing.Color]::FromArgb(27,33,44);$b.ForeColor=[Drawing.Color]::White;$b.Font=New-Object Drawing.Font('Segoe UI',10);$b.Add_Click({Show-Page $this.Tag});$side.Controls.Add($b)}
$script:Content=New-Object Windows.Forms.Panel;$script:Content.Dock='Fill';$script:Content.AutoScroll=$true;$script:Content.BackColor=[Drawing.Color]::FromArgb(18,21,28);$script:Form.Controls.Add($script:Content)
$footer=New-Object Windows.Forms.Panel;$footer.Dock='Bottom';$footer.Height=38;$footer.BackColor=[Drawing.Color]::FromArgb(12,15,21);$script:Form.Controls.Add($footer)
$script:StatusLabel=New-Object Windows.Forms.Label;$script:StatusLabel.Text='PrÃªt';$script:StatusLabel.Location=New-Object Drawing.Point(12,10);$script:StatusLabel.Size=New-Object Drawing.Size(500,20);$script:StatusLabel.ForeColor=[Drawing.Color]::Gainsboro;$footer.Controls.Add($script:StatusLabel)
$script:Progress=New-Object Windows.Forms.ProgressBar;$script:Progress.Location=New-Object Drawing.Point(760,9);$script:Progress.Size=New-Object Drawing.Size(280,18);$footer.Controls.Add($script:Progress)
$script:LogBox=$null
Write-Log 'OnexTool dÃ©marrÃ©.' 'SUCCESS'
Show-Page 'Dashboard'
$script:Form.Add_FormClosing({Write-Log 'Fermeture OnexTool.'})
[void]$script:Form.ShowDialog()
