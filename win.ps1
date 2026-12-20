#requires -Version 5.1
$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT' -or $PSVersionTable.PSEdition -ne 'Desktop') {
    throw 'OnexTool nécessite Windows PowerShell 5.1 sur Windows 10 ou 11.'
}

$script:Name = 'ONEXTOOL'
$script:Version = '2.0'
$script:DataPath = Join-Path $env:ProgramData 'OnexTool'
$script:LogPath = Join-Path $script:DataPath 'OnexTool.log'
$script:BackupPath = Join-Path $script:DataPath 'RegistryBackups'
$script:Busy = $false
$script:Buttons = @()

try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()
} catch {
    throw "Windows Forms n'est pas disponible : $($_.Exception.Message)"
}

New-Item -ItemType Directory -Path $script:BackupPath -Force | Out-Null

function Write-Log {
    param([string]$Message, [ValidateSet('INFO','OK','WARN','ERROR')][string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try { Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 -ErrorAction Stop }
    catch { Write-Warning "Écriture du journal impossible : $($_.Exception.Message)" }
    if ($script:LogBox -and -not $script:LogBox.IsDisposed) {
        $script:LogBox.AppendText($line + [Environment]::NewLine)
        $script:LogBox.SelectionStart = $script:LogBox.TextLength
        $script:LogBox.ScrollToCaret()
    }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Confirm-Action {
    param([string]$Text)
    return ([System.Windows.Forms.MessageBox]::Show(
        $Text, 'Confirmation - OnexTool',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    ) -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Invoke-Logged {
    param([string]$Name, [scriptblock]$Work, [switch]$Restart)
    if ($script:Busy) { return }
    $script:Busy = $true
    $script:Status.Text = "En cours : $Name"
    $script:Progress.Style = 'Marquee'
    Write-Log "Début : $Name"
    try {
        & $Work
        Write-Log "Terminé : $Name" 'OK'
        $script:Status.Text = if ($Restart) { 'Terminé — redémarrage éventuellement requis' } else { 'Opération terminée' }
    } catch {
        Write-Log "$Name : $($_.Exception.Message)" 'ERROR'
        $script:Status.Text = 'Erreur — consulter le journal'
        [System.Windows.Forms.MessageBox]::Show(
            $_.Exception.Message, 'OnexTool — Erreur',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    } finally {
        $script:Progress.Style = 'Blocks'
        $script:Progress.Value = 0
        $script:Busy = $false
    }
}

function Invoke-Console {
    param([string]$File, [string[]]$Arguments = @())
    $command = Get-Command $File -ErrorAction SilentlyContinue
    if (-not $command) { throw "Commande introuvable : $File" }
    & $command.Source @Arguments 2>&1 | ForEach-Object { Write-Log ([string]$_) }
    $code = $LASTEXITCODE
    if ($null -ne $code -and $code -ne 0) { throw "$File a renvoyé le code $code." }
}

function New-RestorePoint {
    if (-not (Get-Command Checkpoint-Computer -ErrorAction SilentlyContinue)) {
        throw 'La création de points de restauration n’est pas disponible sur ce système.'
    }
    Enable-ComputerRestore -Drive $env:SystemDrive -ErrorAction Stop
    Checkpoint-Computer -Description 'OnexTool — avant modification' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
    Write-Log 'Point de restauration créé.' 'OK'
}

function Get-Winget {
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'WinGet est absent. Installez App Installer depuis le Microsoft Store.' }
    return $cmd.Source
}

function Invoke-Winget {
    param([string[]]$Arguments)
    $winget = Get-Winget
    & $winget @Arguments 2>&1 | ForEach-Object { Write-Log ([string]$_) }
    $code = $LASTEXITCODE
    if ($null -ne $code -and $code -ne 0) { throw "WinGet a renvoyé le code $code." }
}

function Backup-RegistryValue {
    param([string]$Path, [string]$Property)
    $id = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$Path|$Property")).TrimEnd('=').Replace('+','-').Replace('/','_')
    $file = Join-Path $script:BackupPath ($id + '.json')
    if (Test-Path -LiteralPath $file) { return }

    $exists = $false
    $value = $null
    if (Test-Path -LiteralPath $Path) {
        $item = Get-ItemProperty -LiteralPath $Path -ErrorAction Stop
        if ($item.PSObject.Properties.Name -contains $Property) {
            $exists = $true
            $value = [int]$item.$Property
        }
    }
    [pscustomobject]@{ Path = $Path; Property = $Property; Exists = $exists; Value = $value } |
        ConvertTo-Json | Set-Content -LiteralPath $file -Encoding UTF8
}

function Set-Dword {
    param([string]$Path, [string]$Property, [int]$Value)
    Backup-RegistryValue $Path $Property
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Property -PropertyType DWord -Value $Value -Force -ErrorAction Stop | Out-Null
}

function Restore-Tweaks {
    $files = @(Get-ChildItem -LiteralPath $script:BackupPath -Filter '*.json' -File)
    if ($files.Count -eq 0) { throw 'Aucune sauvegarde de registre OnexTool à restaurer.' }
    if (-not (Confirm-Action "Restaurer les $($files.Count) valeur(s) de registre sauvegardée(s) ?")) { return }
    New-RestorePoint
    foreach ($file in $files) {
        $saved = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
        if ($saved.Exists) {
            if (-not (Test-Path -LiteralPath $saved.Path)) { New-Item -Path $saved.Path -Force | Out-Null }
            New-ItemProperty -LiteralPath $saved.Path -Name $saved.Property -PropertyType DWord -Value ([int]$saved.Value) -Force | Out-Null
        } elseif (Test-Path -LiteralPath $saved.Path) {
            Remove-ItemProperty -LiteralPath $saved.Path -Name $saved.Property -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $file.FullName -Force
    }
}

function Show-Prompt {
    param([string]$Title, [string]$Question, [string]$Default = '')
    $form = New-Object Windows.Forms.Form
    $form.Text = $Title
    $form.Size = New-Object Drawing.Size(520,160)
    $form.StartPosition = 'CenterParent'
    $label = New-Object Windows.Forms.Label
    $label.Text = $Question
    $label.Location = New-Object Drawing.Point(12,12)
    $label.Size = New-Object Drawing.Size(480,30)
    $form.Controls.Add($label)
    $input = New-Object Windows.Forms.TextBox
    $input.Text = $Default
    $input.Location = New-Object Drawing.Point(12,48)
    $input.Size = New-Object Drawing.Size(480,24)
    $form.Controls.Add($input)
    $ok = New-Object Windows.Forms.Button
    $ok.Text = 'Continuer'
    $ok.Location = New-Object Drawing.Point(304,85)
    $ok.DialogResult = [Windows.Forms.DialogResult]::OK
    $form.Controls.Add($ok)
    $cancel = New-Object Windows.Forms.Button
    $cancel.Text = 'Annuler'
    $cancel.Location = New-Object Drawing.Point(394,85)
    $cancel.DialogResult = [Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add($cancel)
    $form.AcceptButton = $ok
    $form.CancelButton = $cancel
    if ($form.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { return $input.Text.Trim() }
    return $null
}

function Show-Selection {
    param([string]$Title, [string]$Prompt, [string[]]$Items)
    if (-not $Items -or $Items.Count -eq 0) { return @() }
    $form = New-Object Windows.Forms.Form
    $form.Text = $Title
    $form.Size = New-Object Drawing.Size(600,500)
    $form.StartPosition = 'CenterParent'
    $label = New-Object Windows.Forms.Label
    $label.Text = $Prompt
    $label.Location = New-Object Drawing.Point(12,12)
    $label.Size = New-Object Drawing.Size(560,32)
    $form.Controls.Add($label)
    $list = New-Object Windows.Forms.CheckedListBox
    $list.Location = New-Object Drawing.Point(12,50)
    $list.Size = New-Object Drawing.Size(560,350)
    $list.CheckOnClick = $true
    foreach ($item in $Items) { [void]$list.Items.Add($item) }
    $form.Controls.Add($list)
    $ok = New-Object Windows.Forms.Button
    $ok.Text = 'Sélectionner'
    $ok.Location = New-Object Drawing.Point(382,415)
    $ok.DialogResult = [Windows.Forms.DialogResult]::OK
    $form.Controls.Add($ok)
    $cancel = New-Object Windows.Forms.Button
    $cancel.Text = 'Annuler'
    $cancel.Location = New-Object Drawing.Point(472,415)
    $cancel.DialogResult = [Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add($cancel)
    $form.AcceptButton = $ok
    $form.CancelButton = $cancel
    if ($form.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
        return @($list.CheckedItems | ForEach-Object { [string]$_ })
    }
    return @()
}

function Get-SystemInfo {
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $gpu = (Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name }) -join ', '
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    $bios = Get-CimInstance Win32_BIOS | Select-Object -First 1
    $tpm = 'Indisponible'
    try {
        $data = Get-Tpm
        $tpm = "Présent : $($data.TpmPresent), prêt : $($data.TpmReady), version : $($data.SpecVersion)"
    } catch { $tpm = "Indisponible : $($_.Exception.Message)" }
    $secureBoot = 'Indisponible / démarrage Legacy'
    try { $secureBoot = [string](Confirm-SecureBootUEFI) } catch {}
    $wu = Get-Service wuauserv -ErrorAction SilentlyContinue
    [pscustomobject]@{
        Windows = "$($os.Caption) — $($os.Version), build $($os.BuildNumber)"
        CPU = $cpu.Name
        RAM = ('{0:N1} Go' -f ($os.TotalVisibleMemorySize / 1MB))
        GPU = $gpu
        Disque = ('{0:N1} Go libres / {1:N1} Go' -f ($disk.FreeSpace / 1GB), ($disk.Size / 1GB))
        BIOS = "$($bios.Manufacturer) — $($bios.SMBIOSBIOSVersion)"
        TPM = $tpm
        SecureBoot = $secureBoot
        WindowsUpdate = if ($wu) { "$($wu.Status) — $($wu.StartType)" } else { 'Service absent' }
    }
}

function Get-VCRuntimes {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $found = foreach ($path in $paths) {
        Get-ItemProperty $path -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like 'Microsoft Visual C++*' } |
            Select-Object -ExpandProperty DisplayName
    }
    if ($found) { $found | Sort-Object -Unique | ForEach-Object { Write-Log $_ } }
    else { Write-Log 'Aucun runtime Visual C++ détecté.' 'WARN' }
}

function Get-RiotStatus {
    $vgc = Get-Service vgc -ErrorAction SilentlyContinue
    if ($vgc) { Write-Log "vgc : $($vgc.Status), démarrage $($vgc.StartType)" }
    else { Write-Log 'Service vgc absent.' 'WARN' }
    $vgk = Get-CimInstance Win32_SystemDriver -Filter "Name='vgk'" -ErrorAction SilentlyContinue
    if ($vgk) { Write-Log "vgk : $($vgk.State)" } else { Write-Log 'Pilote vgk absent ou non détecté.' 'WARN' }
    Write-Log "TPM : $(Get-SystemInfo | Select-Object -ExpandProperty TPM)"
    Write-Log "Secure Boot : $(Get-SystemInfo | Select-Object -ExpandProperty SecureBoot)"
    $code = Show-Prompt 'Diagnostic Riot' 'Code VAN à consigner (facultatif, ex. VAN 9001) :' ''
    if ($code) { Write-Log "Code communiqué : $code" }
    Write-Log 'Ne désactivez pas Vanguard et ne contournez pas les exigences Riot.' 'WARN'
}

function Invoke-Action {
    param([string]$Action)
    Invoke-Logged -Name $Action -Work {
        switch ($Action) {
            'restore-point' {
                New-RestorePoint
            }
            'temp' {
                if (Confirm-Action 'Supprimer les fichiers temporaires utilisateur et Windows ? Les fichiers verrouillés seront conservés.') {
                    foreach ($folder in @($env:TEMP, (Join-Path $env:WINDIR 'Temp'))) {
                        if (Test-Path $folder) {
                            Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue |
                                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }
            'apps-remove' {
                $packages = @(Get-AppxPackage | Where-Object {
                    $_.Name -match 'Bing|Xbox|Solitaire|Zune|YourPhone|GetHelp|Getstarted|People|3DViewer|Skype|FeedbackHub'
                } | Sort-Object Name -Unique)
                $map = @{}
                foreach ($pkg in $packages) { $map[$pkg.Name] = $pkg }
                $selected = Show-Selection 'Applications préinstallées' 'Sélectionnez les applications à retirer du compte actuel. Les paquets système ne sont pas proposés.' @($map.Keys | Sort-Object)
                if ($selected.Count -and (Confirm-Action "Retirer $($selected.Count) application(s) du compte actuel ?")) {
                    New-RestorePoint
                    foreach ($name in $selected) {
                        Remove-AppxPackage -Package $map[$name].PackageFullName -ErrorAction Stop
                        Write-Log "Application retirée du compte actuel : $name"
                    }
                }
            }
            'startup' { Start-Process 'ms-settings:startupapps' }
            'background' { Start-Process 'ms-settings:privacy-backgroundapps' }
            'game-on' {
                if (Confirm-Action 'Activer le Game Mode ?') {
                    New-RestorePoint
                    Set-Dword 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
                    Set-Dword 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
                }
            }
            'game-off' {
                if (Confirm-Action 'Désactiver le Game Mode ?') {
                    New-RestorePoint
                    Set-Dword 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 0
                    Set-Dword 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 0
                }
            }
            'visual' {
                if (Confirm-Action 'Privilégier les performances visuelles ?') {
                    New-RestorePoint
                    Set-Dword 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' 2
                }
            }
            'telemetry' {
                if (Confirm-Action 'Régler la télémétrie Windows sur le niveau requis (valeur 1), sans désactiver Defender ni les mises à jour ?') {
                    New-RestorePoint
                    Set-Dword 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 1
                }
            }
            'tweak-restore' { Restore-Tweaks }
            'power-high' {
                if (Confirm-Action 'Activer le plan Ultimate Performance ? La disponibilité dépend de l’édition et du matériel.') {
                    New-RestorePoint
                    $out = & powercfg.exe -duplicatescheme 'e9a42b02-d5df-448d-aa00-03f14749eb61' 2>&1
                    $guid = [regex]::Match(($out -join ' '), '[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}')
                    if (-not $guid.Success) { throw 'Windows n’a pas fourni de GUID de plan valide.' }
                    Invoke-Console 'powercfg.exe' @('/setactive', $guid.Value)
                }
            }
            'power-balanced' { Invoke-Console 'powercfg.exe' @('/setactive', 'SCHEME_BALANCED') }
            'scheduled' {
                Get-ScheduledTask | Where-Object {
                    $_.TaskPath -match 'Application Experience|Customer Experience|CEIP'
                } | ForEach-Object { Write-Log "$($_.TaskPath)$($_.TaskName) — $($_.State)" }
                Write-Log 'Diagnostic uniquement : aucune tâche planifiée n’a été désactivée.'
            }
            'services-diagnose' {
                foreach ($name in @('wuauserv','BITS','CryptSvc','vgc','WSearch','SysMain')) {
                    $service = Get-Service $name -ErrorAction SilentlyContinue
                    if ($service) { Write-Log "$name : $($service.Status), démarrage $($service.StartType)" }
                    else { Write-Log "$name : absent" }
                }
                Write-Log 'Diagnostic uniquement : aucun service n’a été désactivé.'
            }
            'sfc' { Invoke-Console 'sfc.exe' @('/scannow') }
            'dism-check' { Invoke-Console 'dism.exe' @('/Online','/Cleanup-Image','/CheckHealth') }
            'dism-scan' { Invoke-Console 'dism.exe' @('/Online','/Cleanup-Image','/ScanHealth') }
            'dism-repair' {
                if (Confirm-Action 'Lancer DISM RestoreHealth ? Une connexion Windows Update peut être requise.') {
                    Invoke-Console 'dism.exe' @('/Online','/Cleanup-Image','/RestoreHealth')
                }
            }
            'chkdsk' { Invoke-Console 'chkdsk.exe' @($env:SystemDrive, '/scan') }
            'wu-reset' {
                if (Confirm-Action 'Réinitialiser les caches Windows Update ? Les dossiers seront renommés et conservés comme sauvegarde.') {
                    $services = @('wuauserv','BITS','CryptSvc')
                    foreach ($name in $services) {
                        $service = Get-Service $name -ErrorAction SilentlyContinue
                        if ($service -and $service.Status -eq 'Running') { Stop-Service $name -Force -ErrorAction Stop }
                    }
                    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
                    try {
                        $sd = Join-Path $env:WINDIR 'SoftwareDistribution'
                        $cr = Join-Path $env:WINDIR 'System32\catroot2'
                        if (Test-Path $sd) { Rename-Item $sd "SoftwareDistribution.OnexTool.$stamp" -ErrorAction Stop }
                        if (Test-Path $cr) { Rename-Item $cr "catroot2.OnexTool.$stamp" -ErrorAction Stop }
                    } finally {
                        foreach ($name in $services) {
                            $service = Get-Service $name -ErrorAction SilentlyContinue
                            if ($service -and $service.Status -ne 'Running') { Start-Service $name -ErrorAction Stop }
                        }
                    }
                }
            }
            'wu-services' {
                if (Confirm-Action 'Démarrer les services Windows Update requis s’ils sont arrêtés ? Les stratégies d’organisation ne seront pas modifiées.') {
                    foreach ($name in @('wuauserv','BITS','CryptSvc')) {
                        $service = Get-Service $name -ErrorAction SilentlyContinue
                        if ($service -and $service.Status -ne 'Running') { Start-Service $name -ErrorAction Stop }
                        Write-Log "$name : $(if ($service) { 'démarré ou déjà actif' } else { 'absent' })"
                    }
                }
            }
            'store' { Start-Process -FilePath (Join-Path $env:WINDIR 'System32\wsreset.exe') -Wait }
            'dns' { Invoke-Console 'ipconfig.exe' @('/flushdns') }
            'winsock' {
                if (Confirm-Action 'Réinitialiser Winsock ? Le redémarrage de Windows sera nécessaire.') {
                    Invoke-Console 'netsh.exe' @('winsock','reset')
                }
            }
            'network' {
                Invoke-Console 'ipconfig.exe' @('/all')
                Test-NetConnection 1.1.1.1 -Port 443 | Format-List | Out-String | ForEach-Object { Write-Log $_ }
            }
            'system-errors' {
                Get-WinEvent -FilterHashtable @{ LogName='System'; Level=2; StartTime=(Get-Date).AddDays(-7) } -MaxEvents 40 -ErrorAction Stop |
                    ForEach-Object { Write-Log "$($_.TimeCreated) — $($_.ProviderName) — $($_.Id) — $($_.Message)" }
            }
            'media-diagnose' {
                $edition = (Get-WindowsEdition -Online).Edition
                Write-Log "Édition Windows : $edition"
                foreach ($dll in @('mfplat.dll','mfreadwrite.dll')) {
                    foreach ($path in @((Join-Path $env:WINDIR "System32\$dll"), (Join-Path $env:WINDIR "SysWOW64\$dll"))) {
                        Write-Log "$path : $(Test-Path -LiteralPath $path)"
                    }
                }
                if ($edition -match 'N$') {
                    Write-Log 'Windows N détecté. Media Feature Pack se gère dans Paramètres > Fonctionnalités facultatives.'
                    Start-Process 'ms-settings:optionalfeatures'
                } else { Write-Log 'Le Media Feature Pack est réservé aux éditions Windows N.' }
            }
            'dotnet-diagnose' {
                $key = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
                Write-Log (if ($key) { ".NET Framework 4.x Release : $($key.Release)" } else { '.NET Framework 4.x non détecté dans le registre.' })
            }
            'vc-diagnose' { Get-VCRuntimes }
            'dxdiag' { Start-Process dxdiag.exe }
            'drivers' {
                Get-CimInstance Win32_VideoController | ForEach-Object {
                    Write-Log "$($_.Name) — pilote $($_.DriverVersion), date $($_.DriverDate)"
                }
                Start-Process devmgmt.msc
            }
            'riot' { Get-RiotStatus }
            'riot-guide' {
                Write-Log 'Assistant Riot : vérifier TPM 2.0, Secure Boot/UEFI, vgc/vgk et l’installation. Aucun contournement ne sera effectué.' 'WARN'
                Start-Process 'https://support-valorant.riotgames.com/'
                Start-Process 'ms-settings:appsfeatures'
            }
            'vgc-start' {
                $service = Get-Service vgc -ErrorAction Stop
                if (Confirm-Action 'Configurer le service Vanguard vgc en démarrage automatique et le démarrer ?') {
                    Set-Service vgc -StartupType Automatic -ErrorAction Stop
                    Start-Service vgc -ErrorAction Stop
                }
            }
            'winget-search' {
                $query = Show-Prompt 'Recherche WinGet' 'Terme à rechercher :'
                if ($query) { Invoke-Winget @('search', $query, '--accept-source-agreements') }
            }
            'winget-list' { Invoke-Winget @('list', '--accept-source-agreements') }
            'winget-install' {
                $catalog = [ordered]@{
                    Chrome='Google.Chrome'; Firefox='Mozilla.Firefox'; Brave='Brave.Brave'
                    Discord='Discord.Discord'; Steam='Valve.Steam'; Epic='EpicGames.EpicGamesLauncher'
                    Riot='RiotGames.RiotClient'; '7-Zip'='7zip.7zip'; VLC='VideoLAN.VLC'
                    OBS='OBSProject.OBSStudio'; 'VS Code'='Microsoft.VisualStudioCode'; Spotify='Spotify.Spotify'
                    'Visual C++ x64'='Microsoft.VCRedist.2015+.x64'; 'Visual C++ x86'='Microsoft.VCRedist.2015+.x86'
                }
                $selected = Show-Selection 'Catalogue WinGet' 'Cochez les applications à installer.' @($catalog.Keys)
                if ($selected.Count -and (Confirm-Action "Installer $($selected.Count) paquet(s) depuis la source WinGet ?")) {
                    foreach ($name in $selected) {
                        Invoke-Winget @('install','--id',$catalog[$name],'--exact','--source','winget','--accept-package-agreements','--accept-source-agreements')
                    }
                }
            }
            'winget-uninstall' {
                $id = Show-Prompt 'Désinstallation WinGet' 'Identifiant exact du paquet WinGet :'
                if ($id -match '^[\w.+-]+$' -and (Confirm-Action "Désinstaller le paquet $id ?")) {
                    Invoke-Winget @('uninstall','--id',$id,'--exact','--accept-source-agreements')
                } elseif ($id) { throw 'Identifiant WinGet invalide.' }
            }
            'winget-update' {
                $id = Show-Prompt 'Mise à jour WinGet' 'Identifiant exact du paquet à mettre à jour :'
                if ($id -match '^[\w.+-]+$') {
                    Invoke-Winget @('upgrade','--id',$id,'--exact','--accept-package-agreements','--accept-source-agreements')
                } elseif ($id) { throw 'Identifiant WinGet invalide.' }
            }
            'winget-update-all' {
                if (Confirm-Action 'Mettre à jour tous les paquets WinGet ?') {
                    Invoke-Winget @('upgrade','--all','--accept-package-agreements','--accept-source-agreements')
                }
            }
            'directx-download' { Start-Process 'https://www.microsoft.com/en-us/download/details.aspx?id=35' }
            'dotnet35' {
                if (Confirm-Action 'Activer .NET Framework 3.5 ? Windows Update ou un média source peut être requis.') {
                    New-RestorePoint
                    Invoke-Console 'dism.exe' @('/Online','/Enable-Feature','/FeatureName:NetFx3','/All','/NoRestart')
                }
            }
            'feature-hyperv' {
                if ((Get-WindowsEdition -Online).Edition -notmatch 'Professional|Enterprise|Education') {
                    throw 'Hyper-V complet n’est pas pris en charge par cette édition de Windows.'
                }
                if (Confirm-Action 'Activer Hyper-V ? Un redémarrage sera probablement requis.') {
                    New-RestorePoint
                    Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart -ErrorAction Stop | Out-Null
                }
            }
            'feature-sandbox' {
                if (Confirm-Action 'Activer Windows Sandbox ? Windows Pro/Enterprise/Education et la virtualisation matérielle sont requises.') {
                    New-RestorePoint
                    Enable-WindowsOptionalFeature -Online -FeatureName Containers-DisposableClientVM -All -NoRestart -ErrorAction Stop | Out-Null
                }
            }
            'feature-wsl' {
                if (Confirm-Action 'Installer WSL sans distribution Linux ? Un redémarrage peut être requis.') {
                    New-RestorePoint
                    Invoke-Console 'wsl.exe' @('--install','--no-distribution')
                }
            }
            'feature-directplay' {
                if (Confirm-Action 'Activer DirectPlay, fonctionnalité legacy ?') {
                    New-RestorePoint
                    Enable-WindowsOptionalFeature -Online -FeatureName DirectPlay -All -NoRestart -ErrorAction Stop | Out-Null
                }
            }
            'feature-wmp' {
                if (Confirm-Action 'Activer Windows Media Player ?') {
                    New-RestorePoint
                    Enable-WindowsOptionalFeature -Online -FeatureName WindowsMediaPlayer -All -NoRestart -ErrorAction Stop | Out-Null
                }
            }
            'feature-openssh' {
                if (Confirm-Action 'Installer OpenSSH Server ? Le service ne sera pas démarré automatiquement.') {
                    New-RestorePoint
                    Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 -ErrorAction Stop | Out-Null
                }
            }
            'optionalfeatures' { Start-Process optionalfeatures.exe }
            'wu-open' { Start-Process 'ms-settings:windowsupdate' }
            'tools-device' { Start-Process devmgmt.msc }
            'tools-taskmgr' { Start-Process taskmgr.exe }
            'tools-services' { Start-Process services.msc }
            'tools-events' { Start-Process eventvwr.msc }
            'tools-disks' { Start-Process diskmgmt.msc }
            'tools-network' { Start-Process ncpa.cpl }
            'tools-info' { Start-Process msinfo32.exe }
            'tools-cleanmgr' { Start-Process cleanmgr.exe }
            'tools-startup' { Start-Process 'ms-settings:startupapps' }
            'tools-dns' { Start-Process 'ms-settings:network-status' }
            default { throw "Action non prise en charge : $Action" }
        }
    }
}

function New-ActionButton {
    param([string]$Text, [string]$Action)
    $button = New-Object Windows.Forms.Button
    $button.Text = $Text
    $button.Tag = $Action
    $button.Size = New-Object Drawing.Size(250,54)
    $button.Margin = New-Object Windows.Forms.Padding(7)
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(48,65,88)
    $button.BackColor = [Drawing.Color]::FromArgb(28,37,51)
    $button.ForeColor = [Drawing.Color]::Gainsboro
    $button.TextAlign = 'MiddleLeft'
    $button.Padding = New-Object Windows.Forms.Padding(12,0,5,0)
    $button.Add_Click({ Invoke-Action ([string]$this.Tag) })
    return $button
}

function Show-Page {
    param([string]$Page)
    $script:Content.Controls.Clear()
    $script:LogBox = $null

    $title = New-Object Windows.Forms.Label
    $title.Text = $Page
    $title.Location = New-Object Drawing.Point(8,8)
    $title.Size = New-Object Drawing.Size(900,40)
    $title.Font = New-Object Drawing.Font('Segoe UI',20,[Drawing.FontStyle]::Bold)
    $title.ForeColor = [Drawing.Color]::White
    $script:Content.Controls.Add($title)

    $panel = New-Object Windows.Forms.FlowLayoutPanel
    $panel.Location = New-Object Drawing.Point(8,58)
    $panel.Size = New-Object Drawing.Size(920,570)
    $panel.Anchor = 'Top,Left,Right'
    $panel.AutoScroll = $true
    $panel.WrapContents = $true
    $panel.BackColor = [Drawing.Color]::Transparent
    $script:Content.Controls.Add($panel)

    $pages = @{
        Tweaks = @(
            @('Fichiers temporaires','temp'), @('Applications préinstallées sélectionnées','apps-remove'),
            @('Mode Jeu activé','game-on'), @('Mode Jeu désactivé','game-off'),
            @('Effets visuels — performances','visual'), @('Plan Ultimate Performance','power-high'),
            @('Plan Équilibré','power-balanced'), @('Applications au démarrage','startup'),
            @('Applications en arrière-plan — Paramètres','background'),
            @('Télémétrie — niveau requis (avancé)','telemetry'),
            @('Diagnostic tâches planifiées (avancé)','scheduled'),
            @('Diagnostic services (avancé)','services-diagnose'),
            @('Restaurer les tweaks sauvegardés','tweak-restore'), @('Créer un point de restauration','restore-point')
        )
        Repair = @(
            @('SFC /scannow','sfc'), @('DISM CheckHealth','dism-check'),
            @('DISM ScanHealth','dism-scan'), @('DISM RestoreHealth','dism-repair'),
            @('Vérifier le disque','chkdsk'), @('Réinitialiser cache Windows Update','wu-reset'),
            @('Démarrer services Windows Update','wu-services'), @('Réinitialiser Microsoft Store','store'),
            @('Diagnostic réseau','network'), @('Vider cache DNS','dns'),
            @('Réinitialiser Winsock','winsock'), @('Erreurs système des 7 derniers jours','system-errors'),
            @('Diagnostic Media Foundation / Windows N','media-diagnose'),
            @('Diagnostic .NET Framework','dotnet-diagnose'), @('Diagnostic Visual C++','vc-diagnose'),
            @('Ouvrir DirectX Diagnostic Tool','dxdiag')
        )
        Gaming = @(
            @('Diagnostic TPM / Secure Boot','riot'), @('Diagnostic Vanguard / Riot','riot'),
            @('Assistant réparation Riot officiel','riot-guide'), @('Démarrer vgc','vgc-start'),
            @('Pilotes graphiques','drivers'), @('Diagnostic réseau','network'),
            @('SFC /scannow','sfc'), @('DISM RestoreHealth','dism-repair'),
            @('Vider cache DNS','dns'), @('Installer runtimes Visual C++','winget-install'),
            @('Page officielle DirectX End-User Runtime','directx-download')
        )
        Install = @(
            @('Rechercher avec WinGet','winget-search'), @('Installer plusieurs applications du catalogue','winget-install'),
            @('Afficher les applications installées','winget-list'), @('Désinstaller par identifiant WinGet','winget-uninstall'),
            @('Mettre à jour un paquet par identifiant','winget-update'), @('Tout mettre à jour avec WinGet','winget-update-all'),
            @('Installer .NET Framework 3.5','dotnet35'), @('Visual C++ — vérifier/installer','winget-install'),
            @('Télécharger DirectX depuis Microsoft','directx-download')
        )
        Config = @(
            @('Hyper-V','feature-hyperv'), @('Windows Sandbox','feature-sandbox'),
            @('WSL sans distribution','feature-wsl'), @('DirectPlay legacy','feature-directplay'),
            @('Windows Media Player','feature-wmp'), @('OpenSSH Server','feature-openssh'),
            @('Fonctionnalités Windows','optionalfeatures')
        )
        Updates = @(
            @('Ouvrir Windows Update / vérifier manuellement','wu-open'),
            @('Mettre à jour les applications WinGet','winget-update-all'),
            @('Réinitialiser le cache Windows Update','wu-reset'),
            @('Démarrer les services Windows Update','wu-services')
        )
        Tools = @(
            @('Gestionnaire de périphériques','tools-device'), @('Gestionnaire des tâches','tools-taskmgr'),
            @('Services','tools-services'), @('Observateur d’événements','tools-events'),
            @('Gestion des disques','tools-disks'), @('Connexions réseau','tools-network'),
            @('Informations système','tools-info'), @('Nettoyage de disque','tools-cleanmgr'),
            @('Applications de démarrage','tools-startup'), @('Paramètres réseau / DNS','tools-dns'),
            @('Fonctionnalités Windows','optionalfeatures')
        )
    }

    if ($Page -eq 'Dashboard') {
        try {
            foreach ($property in (Get-SystemInfo).PSObject.Properties) {
                $label = New-Object Windows.Forms.Label
                $label.Text = "$($property.Name) : $($property.Value)"
                $label.Size = New-Object Drawing.Size(870,34)
                $label.Margin = New-Object Windows.Forms.Padding(8)
                $label.ForeColor = [Drawing.Color]::Gainsboro
                $label.Font = New-Object Drawing.Font('Segoe UI',10)
                $panel.Controls.Add($label)
            }
            $panel.Controls.Add((New-ActionButton 'Windows Update' 'wu-open'))
            $panel.Controls.Add((New-ActionButton 'Gestionnaire de périphériques' 'tools-device'))
            $panel.Controls.Add((New-ActionButton 'Créer un point de restauration' 'restore-point'))
        } catch { Write-Log "Dashboard : $($_.Exception.Message)" 'ERROR' }
    } elseif ($Page -eq 'Logs') {
        $script:LogBox = New-Object Windows.Forms.TextBox
        $script:LogBox.Multiline = $true
        $script:LogBox.ReadOnly = $true
        $script:LogBox.ScrollBars = 'Both'
        $script:LogBox.WordWrap = $false
        $script:LogBox.Location = New-Object Drawing.Point(8,58)
        $script:LogBox.Size = New-Object Drawing.Size(920,560)
        $script:LogBox.BackColor = [Drawing.Color]::FromArgb(12,17,25)
        $script:LogBox.ForeColor = [Drawing.Color]::Gainsboro
        $script:Content.Controls.Add($script:LogBox)
        if (Test-Path $script:LogPath) { $script:LogBox.Text = (Get-Content $script:LogPath -Tail 500) -join [Environment]::NewLine }
    } elseif ($pages.ContainsKey($Page)) {
        foreach ($item in $pages[$Page]) { $panel.Controls.Add((New-ActionButton $item[0] $item[1])) }
    }
}

if (-not (Test-Admin)) {
    $source = if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
        Get-Content -LiteralPath $PSCommandPath -Raw
    } else {
        $MyInvocation.MyCommand.Definition
    }
    if ([string]::IsNullOrWhiteSpace($source)) { throw 'Impossible de relancer le script en administrateur depuis cette session.' }
    $tempScript = Join-Path $env:TEMP ('OnexTool-{0}.ps1' -f [guid]::NewGuid().ToString('N'))
    [IO.File]::WriteAllText($tempScript, $source, (New-Object Text.UTF8Encoding($false)))
    try {
        Start-Process "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" `
            -Verb RunAs -Wait -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$tempScript`"" -ErrorAction Stop
    } finally {
        Remove-Item -LiteralPath $tempScript -Force -ErrorAction SilentlyContinue
    }
    exit
}

$form = New-Object Windows.Forms.Form
$form.Text = "ONEXTOOL — WINDOWS UTILITY TOOLKIT — $script:Version"
$form.Size = New-Object Drawing.Size(1180,780)
$form.MinimumSize = New-Object Drawing.Size(1000,650)
$form.StartPosition = 'CenterScreen'
$form.BackColor = [Drawing.Color]::FromArgb(15,19,27)
$form.ForeColor = [Drawing.Color]::White

$side = New-Object Windows.Forms.Panel
$side.Dock = 'Left'
$side.Width = 210
$side.BackColor = [Drawing.Color]::FromArgb(10,14,21)
$form.Controls.Add($side)

$brand = New-Object Windows.Forms.Label
$brand.Text = "ONEXTOOL`r`nWINDOWS UTILITY TOOLKIT`r`nOne Tool. One Windows. Better Performance."
$brand.Location = New-Object Drawing.Point(14,18)
$brand.Size = New-Object Drawing.Size(185,75)
$brand.ForeColor = [Drawing.Color]::White
$brand.Font = New-Object Drawing.Font('Segoe UI',9,[Drawing.FontStyle]::Bold)
$side.Controls.Add($brand)

$script:Content = New-Object Windows.Forms.Panel
$script:Content.Dock = 'Fill'
$script:Content.AutoScroll = $true
$form.Controls.Add($script:Content)
$side.BringToFront()

$navPages = @('Dashboard','Tweaks','Repair','Gaming','Install','Config','Updates','Tools','Logs')
for ($i = 0; $i -lt $navPages.Count; $i++) {
    $button = New-Object Windows.Forms.Button
    $button.Text = $navPages[$i]
    $button.Tag = $navPages[$i]
    $button.Location = New-Object Drawing.Point(12,(110 + 48 * $i))
    $button.Size = New-Object Drawing.Size(185,40)
    $button.FlatStyle = 'Flat'
    $button.BackColor = [Drawing.Color]::FromArgb(24,31,43)
    $button.ForeColor = [Drawing.Color]::Gainsboro
    $button.Add_Click({ Show-Page ([string]$this.Tag) })
    $side.Controls.Add($button)
}

$footer = New-Object Windows.Forms.Panel
$footer.Dock = 'Bottom'
$footer.Height = 40
$footer.BackColor = [Drawing.Color]::FromArgb(10,14,21)
$form.Controls.Add($footer)
$script:Status = New-Object Windows.Forms.Label
$script:Status.Text = 'Prêt'
$script:Status.Location = New-Object Drawing.Point(14,10)
$script:Status.Size = New-Object Drawing.Size(700,20)
$footer.Controls.Add($script:Status)
$script:Progress = New-Object Windows.Forms.ProgressBar
$script:Progress.Size = New-Object Drawing.Size(180,14)
$script:Progress.Location = New-Object Drawing.Point(970,12)
$script:Progress.Anchor = 'Top,Right'
$footer.Controls.Add($script:Progress)

Write-Log "OnexTool $script:Version démarré." 'OK'
$form.Add_Shown({ Show-Page 'Dashboard' })
[void]$form.ShowDialog()
