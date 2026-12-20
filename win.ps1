#requires -Version 5.1
# Compatible Windows 10/11 - Windows PowerShell 5.1 uniquement
<#
ONEXTOOL - Windows Utility Toolkit
Version 2.0 | Windows 10 / Windows 11 | Windows PowerShell 5.1
#>
$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT' -or $PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -ne 5) {
    Write-Host 'OnexTool nécessite Windows PowerShell 5.1 (powershell.exe), pas PowerShell 7 ni pwsh.' -ForegroundColor Red
    exit 1
}

$script:ScriptPath = $PSCommandPath
$script:ScriptSource = if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
    Get-Content -LiteralPath $PSCommandPath -Raw
} else {
    $MyInvocation.MyCommand.Definition
}
$script:ElevatedTempPath = $null
$script:AppName = 'ONEXTOOL'
$script:Version = '2.0'
$script:DataRoot = Join-Path $env:LOCALAPPDATA 'OnexTool'
$script:LogPath = Join-Path $script:DataRoot 'Logs\OnexTool.log'
$script:RegistryBackupPath = Join-Path $script:DataRoot 'Backups\Registry'
$script:Busy = $false
$script:LogBox = $null
$script:Status = $null
$script:Progress = $null
$script:Content = $null
$script:ActionPanel = $null
$script:PageAnimationTimer = $null
$script:PageAnimationEntries = @()
$script:NavButtons = @()

# WinForms doit etre charge avant toute creation de controle.
try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    [System.Windows.Forms.Application]::EnableVisualStyles()
} catch {
    Write-Host ('Impossible de charger Windows Forms : ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host 'Lance ce fichier avec Windows PowerShell 5.1 (powershell.exe), pas PowerShell 7.' -ForegroundColor Yellow
    Read-Host 'Entree pour fermer' | Out-Null
    exit 1
}

New-Item -ItemType Directory -Path (Split-Path $script:LogPath) -Force | Out-Null

function Write-Log {
    param([string]$Message, [ValidateSet('INFO','SUCCESS','WARN','ERROR')][string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try { Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 -ErrorAction Stop }
    catch { Write-Warning ("Impossible d'ecrire le journal : {0}" -f $_.Exception.Message) }
    if ($null -ne $script:LogBox -and -not $script:LogBox.IsDisposed) {
        $script:LogBox.AppendText($line + [Environment]::NewLine)
        $script:LogBox.SelectionStart = $script:LogBox.TextLength
        $script:LogBox.ScrollToCaret()
    }
}

function Test-Administrator {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Start-Elevated {
    $launchPath = $script:ScriptPath
    if ([string]::IsNullOrWhiteSpace($launchPath) -or -not (Test-Path -LiteralPath $launchPath)) {
        if ([string]::IsNullOrWhiteSpace($script:ScriptSource)) {
            throw "Impossible de relancer le script : sa source n'est pas disponible."
        }
        $script:ElevatedTempPath = Join-Path $env:TEMP ('OnexTool-{0}.ps1' -f [guid]::NewGuid().ToString('N'))
        [System.IO.File]::WriteAllText($script:ElevatedTempPath, $script:ScriptSource, (New-Object System.Text.UTF8Encoding($true)))
        $launchPath = $script:ElevatedTempPath
    }
    $argsLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $launchPath
    try {
        $process = Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ArgumentList $argsLine -Wait -PassThru -ErrorAction Stop
        if ($process.ExitCode -ne 0) { throw "La session administrateur s'est terminee avec le code $($process.ExitCode)." }
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            ('Impossible de demander les droits administrateur : ' + $_.Exception.Message),
            $script:AppName, 'OK', 'Error'
        ) | Out-Null
    } finally {
        if ($script:ElevatedTempPath -and (Test-Path -LiteralPath $script:ElevatedTempPath)) {
            Remove-Item -LiteralPath $script:ElevatedTempPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Confirm-Action {
    param([string]$Message)
    return ([System.Windows.Forms.MessageBox]::Show(
        $Message, 'Confirmation - OnexTool',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    ) -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Invoke-Logged {
    param([string]$Name, [scriptblock]$Action, [switch]$NeedsRestart)
    if ($script:Busy) { return }
    $script:Busy = $true
    if ($null -ne $script:Progress) { $script:Progress.Style = 'Marquee' }
    if ($null -ne $script:Status) { $script:Status.Text = "Execution : $Name" }
    Write-Log "Debut : $Name"
    try {
        & $Action
        Write-Log "Termine : $Name" 'SUCCESS'
        if ($NeedsRestart) {
            Write-Log 'Un redemarrage peut etre necessaire.' 'WARN'
            if ($null -ne $script:Status) { $script:Status.Text = 'Termine - redemarrage recommande' }
        } elseif ($null -ne $script:Status) {
            $script:Status.Text = 'Operation terminee'
        }
    } catch {
        Write-Log ("Echec : {0} - {1}" -f $Name, $_.Exception.Message) 'ERROR'
        if ($null -ne $script:Status) { $script:Status.Text = 'Erreur - voir le journal' }
        [System.Windows.Forms.MessageBox]::Show(
            $_.Exception.Message, 'OnexTool - Erreur',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    } finally {
        if ($null -ne $script:Progress) {
            $script:Progress.Style = 'Blocks'
            $script:Progress.Value = 0
        }
        $script:Busy = $false
    }
}

function Invoke-External {
    param([string]$File, [string[]]$Arguments = @())
    $command = Get-Command $File -ErrorAction SilentlyContinue
    if (-not $command) { throw "Commande introuvable : $File" }
    & $command.Source @Arguments 2>&1 | ForEach-Object { Write-Log ([string]$_) }
    $code = $LASTEXITCODE
    if ($null -ne $code -and $code -ne 0) { throw "$File a retourne le code $code." }
}

function New-RestorePoint {
    Enable-ComputerRestore -Drive $env:SystemDrive -ErrorAction Stop
    Checkpoint-Computer -Description 'OnexTool - Avant modifications' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
    Write-Log 'Point de restauration cree.' 'SUCCESS'
}

function Get-WingetPath {
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($null -eq $cmd) { throw 'WinGet est introuvable. Installe App Installer depuis le Microsoft Store.' }
    return $cmd.Source
}

function Get-SystemInfo {
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $gpu = (Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name) -join ', '
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    $tpmText = 'Indisponible'
    $secureText = 'Non disponible / mode Legacy'
    try { $t = Get-Tpm; $tpmText = "Present=$($t.TpmPresent), pret=$($t.TpmReady), version=$($t.SpecVersion)" }
    catch { $tpmText = "Indisponible : $($_.Exception.Message)" }
    try { $secureText = [string](Confirm-SecureBootUEFI) } catch {}
    $bios = Get-CimInstance Win32_BIOS | Select-Object -First 1
    $wu = Get-Service wuauserv -ErrorAction SilentlyContinue
    $dotnet = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
    [pscustomobject]@{
        Windows = $os.Caption
        Version = $os.Version
        Build = $os.BuildNumber
        CPU = $cpu.Name
        RAM = ('{0:N1} Go' -f ($os.TotalVisibleMemorySize / 1MB))
        GPU = $gpu
        Disque = ('{0:N1} Go libres / {1:N1} Go' -f ($disk.FreeSpace / 1GB),($disk.Size / 1GB))
        BIOS = "$($bios.Manufacturer) - $($bios.SMBIOSBIOSVersion)"
        TPM = $tpmText
        SecureBoot = $secureText
        WindowsUpdate = if ($wu) { "$($wu.Status) / $($wu.StartType)" } else { 'Service absent' }
        DotNet4 = if ($dotnet) { "Release $($dotnet.Release)" } else { 'Non detecte' }
    }
}

function Set-RegistryDword {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)][string]$Name,[Parameter(Mandatory=$true)][int]$Value)
    Backup-RegistryDword -Path $Path -Name $Name
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType DWord -Value $Value -Force -ErrorAction Stop | Out-Null
}

function Backup-RegistryDword {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)][string]$Name)
    if (-not (Test-Path -LiteralPath $script:RegistryBackupPath)) {
        New-Item -ItemType Directory -Path $script:RegistryBackupPath -Force | Out-Null
    }
    $id = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$Path|$Name")).TrimEnd('=').Replace('+','-').Replace('/','_')
    $file = Join-Path $script:RegistryBackupPath ($id + '.json')
    if (Test-Path -LiteralPath $file) { return }
    $exists = $false
    $value = $null
    if (Test-Path -LiteralPath $Path) {
        $item = Get-ItemProperty -LiteralPath $Path -ErrorAction Stop
        if ($item.PSObject.Properties.Name -contains $Name) {
            $exists = $true
            $value = [int]$item.$Name
        }
    }
    [pscustomobject]@{ Path=$Path; Name=$Name; Exists=$exists; Value=$value } |
        ConvertTo-Json | Set-Content -LiteralPath $file -Encoding UTF8
}

function Restore-RegistryTweaks {
    $files = @(Get-ChildItem -LiteralPath $script:RegistryBackupPath -Filter '*.json' -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { throw 'Aucune sauvegarde de registre OnexTool a restaurer.' }
    if (-not (Confirm-Action "Restaurer les $($files.Count) valeur(s) de registre sauvegardee(s) par OnexTool ?")) { return }
    New-RestorePoint
    foreach ($file in $files) {
        $saved = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
        if ($saved.Exists) {
            if (-not (Test-Path -LiteralPath $saved.Path)) { New-Item -Path $saved.Path -Force | Out-Null }
            New-ItemProperty -LiteralPath $saved.Path -Name $saved.Name -PropertyType DWord -Value ([int]$saved.Value) -Force -ErrorAction Stop | Out-Null
        } elseif (Test-Path -LiteralPath $saved.Path) {
            Remove-ItemProperty -LiteralPath $saved.Path -Name $saved.Name -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
    }
}

function Show-TextPrompt {
    param([string]$Title,[string]$Prompt,[string]$Default='')
    $form = New-Object System.Windows.Forms.Form
    $form.Text = $Title; $form.Size = New-Object System.Drawing.Size(520,165)
    $form.StartPosition = 'CenterParent'; $form.FormBorderStyle = 'FixedDialog'
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Prompt; $label.Location = New-Object System.Drawing.Point(12,12)
    $label.Size = New-Object System.Drawing.Size(480,32); $form.Controls.Add($label)
    $input = New-Object System.Windows.Forms.TextBox
    $input.Text = $Default; $input.Location = New-Object System.Drawing.Point(12,50)
    $input.Size = New-Object System.Drawing.Size(480,24); $form.Controls.Add($input)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'Continuer'; $ok.Location = New-Object System.Drawing.Point(304,88)
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK; $form.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Annuler'; $cancel.Location = New-Object System.Drawing.Point(394,88)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel; $form.Controls.Add($cancel)
    $form.AcceptButton = $ok; $form.CancelButton = $cancel
    if ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $input.Text.Trim() }
    return $null
}

function Show-SelectionDialog {
    param([string]$Title,[string]$Prompt,[string[]]$Items)
    if (-not $Items -or $Items.Count -eq 0) { return @() }
    $form = New-Object System.Windows.Forms.Form
    $form.Text = $Title; $form.Size = New-Object System.Drawing.Size(600,500)
    $form.StartPosition = 'CenterParent'
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Prompt; $label.Location = New-Object System.Drawing.Point(12,12)
    $label.Size = New-Object System.Drawing.Size(560,32); $form.Controls.Add($label)
    $list = New-Object System.Windows.Forms.CheckedListBox
    $list.Location = New-Object System.Drawing.Point(12,50); $list.Size = New-Object System.Drawing.Size(560,350)
    $list.CheckOnClick = $true
    foreach ($item in $Items) { [void]$list.Items.Add($item) }
    $form.Controls.Add($list)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'Selectionner'; $ok.Location = New-Object System.Drawing.Point(382,415)
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK; $form.Controls.Add($ok)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Annuler'; $cancel.Location = New-Object System.Drawing.Point(472,415)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel; $form.Controls.Add($cancel)
    $form.AcceptButton = $ok; $form.CancelButton = $cancel
    if ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        return @($list.CheckedItems | ForEach-Object { [string]$_ })
    }
    return @()
}

function Invoke-Winget {
    param([string[]]$Arguments)
    $winget = Get-WingetPath
    & $winget @Arguments 2>&1 | ForEach-Object { Write-Log ([string]$_) }
    $code = $LASTEXITCODE
    if ($null -ne $code -and $code -ne 0) { throw "WinGet a retourne le code $code." }
}

function Confirm-AdvancedAction {
    param([string]$Message)
    return Confirm-Action "Action avancee : $Message`r`n`r`nCette modification peut affecter Windows. Continuer ?"
}

function Enable-OptionalFeature {
    param([string]$Name,[string]$DisplayName)
    $feature = Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction Stop
    if ($feature.State -eq 'Enabled') { Write-Log "$DisplayName est deja active."; return }
    if (-not (Confirm-AdvancedAction "activer $DisplayName ?")) { return }
    New-RestorePoint
    Enable-WindowsOptionalFeature -Online -FeatureName $Name -All -NoRestart -ErrorAction Stop | Out-Null
    $state = (Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction Stop).State
    if ($state -notin @('Enabled','EnablePending')) { throw "$DisplayName n’est pas confirmé actif : $state" }
    Write-Log "$DisplayName : $state; redemarrage possiblement requis." 'WARN'
}

function Get-VCRuntimeStatus {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $items = @()
    foreach ($path in $paths) {
        $items += @(Get-ItemProperty $path -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like 'Microsoft Visual C++*' } |
            Select-Object -ExpandProperty DisplayName)
    }
    $items = @($items | Sort-Object -Unique)
    if ($items.Count -eq 0) { Write-Log 'Aucun runtime Visual C++ detecte.' 'WARN' }
    else { foreach ($item in $items) { Write-Log $item } }
}

function Get-RiotDiagnostic {
    $vgc = Get-Service vgc -ErrorAction SilentlyContinue
    if ($vgc) { Write-Log "vgc : $($vgc.Status), demarrage $($vgc.StartType)" }
    else { Write-Log 'Service vgc absent.' 'WARN' }
    $vgk = Get-CimInstance Win32_SystemDriver -Filter "Name='vgk'" -ErrorAction SilentlyContinue
    if ($vgk) { Write-Log "vgk : $($vgk.State)" } else { Write-Log 'Pilote vgk absent ou non detecte.' 'WARN' }
    try { $tpm = Get-Tpm; Write-Log "TPM present=$($tpm.TpmPresent), pret=$($tpm.TpmReady), version=$($tpm.SpecVersion)" }
    catch { Write-Log "TPM indisponible : $($_.Exception.Message)" 'WARN' }
    try { Write-Log "Secure Boot : $(Confirm-SecureBootUEFI)" }
    catch { Write-Log 'Secure Boot indisponible ou demarrage Legacy.' 'WARN' }
    $code = Show-TextPrompt 'Diagnostic Riot' 'Code VAN à consigner (facultatif, ex. VAN 9001) :' ''
    if ($code) {
        Write-Log "Code VAN fourni : $code"
        switch -Regex ($code) {
            '9001' { Write-Log 'VAN 9001 : verifier la presence et la preparation du TPM 2.0 dans UEFI; ne pas contourner les exigences.' 'WARN' }
            '9003' { Write-Log 'VAN 9003 : verifier Secure Boot et le mode UEFI dans le firmware; ne pas convertir ni modifier le firmware automatiquement.' 'WARN' }
            '1067' { Write-Log 'VAN 1067 : redemarrer, verifier vgc/vgk et consulter le support Riot pour reparer Vanguard.' 'WARN' }
            default { Write-Log 'Consulter le support Riot pour interpreter le code et suivre sa procedure officielle.' 'WARN' }
        }
    }
    Write-Log 'OnexTool ne contourne pas les exigences de Riot et ne desactive pas Vanguard.' 'WARN'
}

function Export-RegistryKey {
    param([string]$Path,[string]$Destination)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $nativePath = 'HKLM\' + $Path.Substring(6)
    Invoke-External 'reg.exe' @('export',$nativePath,$Destination,'/y')
    return $true
}

function Invoke-ToolAction {
    param([string]$Action)
    Write-Log "Action demandee : $Action"

    if ($Action.StartsWith('install:')) {
        $id = $Action.Substring(8)
        if (Confirm-Action "Installer $id avec WinGet ?") {
            Invoke-Logged "Installation $id" {
                Invoke-Winget @('install','--id',$id,'--exact','--source','winget','--accept-package-agreements','--accept-source-agreements')
                $winget = Get-WingetPath
                $check = & $winget list --id $id --exact --accept-source-agreements 2>&1 | Out-String
                if ($check -notmatch [regex]::Escape($id)) { throw "WinGet n'a pas confirme la presence de $id apres l'installation." }
                Write-Log "Presence confirmee par WinGet : $id" 'SUCCESS'
            }
        }
        return
    }

    switch ($Action) {
        'restore' {
            if (Confirm-Action 'Creer un point de restauration maintenant ?') {
                Invoke-Logged 'Point de restauration' { New-RestorePoint }
            }
        }
        'temp' {
            if (Confirm-Action 'Supprimer les fichiers temporaires utilisateur et Windows ?') {
                Invoke-Logged 'Nettoyage fichiers temporaires' {
                    foreach ($folder in @($env:TEMP,(Join-Path $env:WINDIR 'Temp'))) {
                        if (Test-Path $folder) {
                            $items = @(Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue)
                            foreach ($item in $items) {
                                try { Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop }
                                catch { Write-Log "Fichier conserve (verrouille ou inaccessible) : $($item.FullName)" 'WARN' }
                            }
                        }
                    }
                }
            }
        }
        'apps-remove' {
            $packages = @(Get-AppxPackage | Where-Object {
                $_.Name -match 'Bing|Xbox|Solitaire|Zune|YourPhone|GetHelp|Getstarted|People|3DViewer|Skype|FeedbackHub'
            } | Sort-Object Name -Unique)
            $byName = @{}
            foreach ($package in $packages) { $byName[$package.Name] = $package }
            $selected = Show-SelectionDialog 'Applications preinstallees' 'Selectionnez les applications a retirer du compte actuel; la reininstallation peut necessiter Microsoft Store.' @($byName.Keys | Sort-Object)
            if ($selected.Count -and (Confirm-AdvancedAction "retirer $($selected.Count) application(s) du compte actuel ? La reintegration n’est pas garantie par OnexTool.")) {
                Invoke-Logged 'Desinstallation Appx selectionnee' {
                    New-RestorePoint
                    foreach ($name in $selected) {
                        Remove-AppxPackage -Package $byName[$name].PackageFullName -ErrorAction Stop
                        if (Get-AppxPackage -Name $name -ErrorAction SilentlyContinue) {
                            throw "La suppression de $name n’est pas confirmée."
                        }
                        Write-Log "Retire du compte actuel : $name" 'SUCCESS'
                    }
                }
            }
        }
        'sfc' {
            if (Confirm-Action 'Lancer SFC /scannow ? Cette analyse peut reparer les fichiers Windows.') {
                Invoke-Logged 'SFC /scannow' { New-RestorePoint; Invoke-External 'sfc.exe' @('/scannow') }
            }
        }
        'dism-check' { Invoke-Logged 'DISM CheckHealth' { Invoke-External 'dism.exe' @('/Online','/Cleanup-Image','/CheckHealth') } }
        'dism-scan' { Invoke-Logged 'DISM ScanHealth' { Invoke-External 'dism.exe' @('/Online','/Cleanup-Image','/ScanHealth') } }
        'dism-repair' {
            if (Confirm-Action 'Lancer DISM RestoreHealth ? Une connexion Windows Update peut etre requise.') {
                Invoke-Logged 'DISM RestoreHealth' { New-RestorePoint; Invoke-External 'dism.exe' @('/Online','/Cleanup-Image','/RestoreHealth') }
            }
        }
        'chkdsk' { Invoke-Logged 'Verification disque' { Invoke-External 'chkdsk.exe' @($env:SystemDrive,'/scan') } }
        'dns' { Invoke-Logged 'Vidage DNS' { Invoke-External 'ipconfig.exe' @('/flushdns') } }
        'winsock' {
            if (Confirm-Action 'Reinitialiser Winsock ? Un redemarrage sera necessaire.') {
                Invoke-Logged 'Reset Winsock' { New-RestorePoint; Invoke-External 'netsh.exe' @('winsock','reset') } -NeedsRestart
            }
        }
        'network' {
            Invoke-Logged 'Diagnostic reseau' {
                Write-Log (ipconfig /all | Out-String)
                Write-Log (Test-NetConnection 1.1.1.1 -Port 443 | Format-List | Out-String)
            }
        }
        'wu-reset' {
            if (Confirm-Action 'Reinitialiser les caches Windows Update ? Les dossiers seront renommes.') {
                Invoke-Logged 'Reset Windows Update' {
                    $services = @('wuauserv','bits','cryptsvc')
                    $wasRunning = @()
                    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
                    $sd = Join-Path $env:WINDIR 'SoftwareDistribution'
                    $cr = Join-Path $env:WINDIR 'System32\catroot2'
                    try {
                        foreach ($name in $services) {
                            $service = Get-Service -Name $name -ErrorAction SilentlyContinue
                            if ($service -and $service.Status -eq 'Running') {
                                Stop-Service -Name $name -Force -ErrorAction Stop
                                $wasRunning += $name
                            }
                        }
                        if (Test-Path $sd) { Rename-Item $sd "SoftwareDistribution.OnexTool.$stamp" -ErrorAction Stop }
                        if (Test-Path $cr) { Rename-Item $cr "catroot2.OnexTool.$stamp" -ErrorAction Stop }
                    } finally {
                        foreach ($name in $wasRunning) { Start-Service -Name $name -ErrorAction Stop }
                    }
                } -NeedsRestart
            }
        }
        'wu-services' {
            if (Confirm-Action 'Demarrer les services Windows Update s''ils sont arretes ? Les strategies d''organisation ne seront pas modifiees.') {
                Invoke-Logged 'Services Windows Update' {
                    foreach ($name in @('wuauserv','bits','cryptsvc')) {
                        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
                        if ($null -eq $service) { Write-Log "Service absent : $name" 'WARN'; continue }
                        if ($service.Status -ne 'Running') { Start-Service -Name $name -ErrorAction Stop }
                        Write-Log "$name : $((Get-Service $name).Status)" 'SUCCESS'
                    }
                }
            }
        }
        'wu-defaults' {
            if (Confirm-AdvancedAction 'supprimer les strategies locales Windows Update ? Une strategie de domaine peut les reappliquer; les services seront laisses tels quels.') {
                    Invoke-Logged 'Restaurer politiques Windows Update par defaut' {
                        $policyPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
                        if (Test-Path -LiteralPath $policyPath) {
                            New-RestorePoint
                            $backupDir = Join-Path $script:DataRoot 'Backups\WindowsUpdate'
                            New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                            $backup = Join-Path $backupDir ('WindowsUpdate-{0}.reg' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
                            if (-not (Export-RegistryKey -Path $policyPath -Destination $backup)) {
                                throw 'La sauvegarde du registre Windows Update a echoue; aucune cle n''a ete supprimee.'
                            }
                            Remove-Item -LiteralPath $policyPath -Recurse -Force -ErrorAction Stop
                            Write-Log "Strategies supprimees. Sauvegarde : $backup" 'SUCCESS'
                        } else { Write-Log 'Aucune strategie locale Windows Update a restaurer.' }
                    }
                }
            }
        'wu-policy-restore' {
                $backupDir = Join-Path $script:DataRoot 'Backups\WindowsUpdate'
                $files = @(Get-ChildItem -LiteralPath $backupDir -Filter '*.reg' -File -ErrorAction SilentlyContinue)
                if ($files.Count -eq 0) { throw 'Aucune sauvegarde de strategie Windows Update trouvee.' }
                $map = @{}
                foreach ($file in $files) { $map[$file.Name] = $file.FullName }
                $selected = Show-SelectionDialog 'Sauvegardes Windows Update' 'Selectionnez les sauvegardes a importer.' @($map.Keys | Sort-Object -Descending)
                if ($selected.Count -and (Confirm-Action 'Importer les sauvegardes de registre selectionnees ?')) {
                    Invoke-Logged 'Restauration politiques Windows Update' {
                        New-RestorePoint
                        foreach ($name in $selected) { Invoke-External 'reg.exe' @('import',$map[$name]) }
                    }
                }
            }
        'store' { Invoke-Logged 'Reset Microsoft Store' { Start-Process wsreset.exe -Wait } }
        'power-high' {
            Invoke-Logged 'Ultimate Performance' {
                if (-not (Confirm-AdvancedAction 'activer le plan Ultimate Performance ?')) { return }
                New-RestorePoint
                $planFile = Join-Path $script:DataRoot 'UltimatePerformance.guid'
                $guid = if (Test-Path -LiteralPath $planFile) { (Get-Content -LiteralPath $planFile -Raw).Trim() } else { '' }
                $plans = & powercfg.exe /list 2>&1 | Out-String
                if ($guid -notmatch '^[a-fA-F0-9-]{36}$' -or $plans -notmatch [regex]::Escape($guid)) {
                    $out = & powercfg.exe -duplicatescheme 'e9a42b02-d5df-448d-aa00-03f14749eb61' 2>&1
                    if ($LASTEXITCODE -ne 0) { throw 'Windows n''a pas pu créer le plan Ultimate Performance.' }
                    $guid = ''
                    $outText = $out -join ' '
                    $match = [regex]::Match($outText,'[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}')
                    if ($match.Success) { $guid = $match.Value }
                    if (-not $guid) { throw 'Windows ne retourne pas de GUID valide pour le plan.' }
                    Set-Content -LiteralPath $planFile -Value $guid -Encoding ASCII
                }
                Invoke-External 'powercfg.exe' @('/setactive',$guid)
            }
        }
        'power-balanced' {
            if (Confirm-Action 'Revenir au plan d''alimentation Équilibré ?') {
                Invoke-Logged 'Plan Equilibre' { New-RestorePoint; Invoke-External 'powercfg.exe' @('/setactive','SCHEME_BALANCED') }
            }
        }
        'game-on' {
            if (Confirm-Action 'Activer le Game Mode ?') {
                Invoke-Logged 'Game Mode ON' {
                    New-RestorePoint
                    $key = 'HKCU:\Software\Microsoft\GameBar'
                    Set-RegistryDword -Path $key -Name 'AutoGameModeEnabled' -Value 1
                    Set-RegistryDword -Path $key -Name 'AllowAutoGameMode' -Value 1
                }
            }
        }
        'game-off' {
            if (Confirm-Action 'Desactiver le Game Mode ?') {
                Invoke-Logged 'Game Mode OFF' {
                    New-RestorePoint
                    $key = 'HKCU:\Software\Microsoft\GameBar'
                    Set-RegistryDword -Path $key -Name 'AutoGameModeEnabled' -Value 0
                    Set-RegistryDword -Path $key -Name 'AllowAutoGameMode' -Value 0
                }
            }
        }
        'visual' {
            if (Confirm-Action 'Privilégier les performances visuelles ?') {
                Invoke-Logged 'Effets visuels performance' {
                    New-RestorePoint
                    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'
                    Set-RegistryDword -Path $key -Name 'VisualFXSetting' -Value 2
                }
            }
        }
        'telemetry' {
            if (Confirm-AdvancedAction 'regler les diagnostics Windows au niveau requis (1) ?') {
                Invoke-Logged 'Confidentialite - niveau de diagnostic requis' {
                    New-RestorePoint
                    Set-RegistryDword -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Name 'AllowTelemetry' -Value 1
                    Write-Log 'La collecte requise reste active; Defender et Windows Update ne sont pas modifies.' 'WARN'
                }
            }
        }
        'tweak-restore' { Invoke-Logged 'Restauration des tweaks OnexTool' { Restore-RegistryTweaks } }
        'scheduled' {
            Invoke-Logged 'Diagnostic des taches planifiees' {
                $tasks = @(Get-ScheduledTask | Where-Object {
                    $_.TaskPath -match 'Application Experience|Customer Experience|CEIP'
                })
                if ($tasks.Count -eq 0) { Write-Log 'Aucune tache de telemetrie reconnue detectee.' }
                foreach ($task in $tasks) { Write-Log "$($task.TaskPath)$($task.TaskName) - $($task.State)" }
                Write-Log 'Diagnostic uniquement : aucune tache systeme n''a ete desactivee.'
            }
        }
        'services-diagnose' {
            Invoke-Logged 'Diagnostic des services' {
                foreach ($name in @('wuauserv','BITS','CryptSvc','vgc','WSearch','SysMain','Dhcp','Dnscache')) {
                    $service = Get-Service -Name $name -ErrorAction SilentlyContinue
                    if ($service) { Write-Log "$name : $($service.Status), demarrage $($service.StartType)" }
                    else { Write-Log "$name : absent" }
                }
                Write-Log 'Aucun service n''a ete desactive.'
            }
        }
        'app-background' { Start-Process 'ms-settings:privacy-backgroundapps' }
        'system-errors' {
            Invoke-Logged 'Erreurs systeme recentes' {
                Get-WinEvent -FilterHashtable @{ LogName='System'; Level=2; StartTime=(Get-Date).AddDays(-7) } -MaxEvents 40 -ErrorAction Stop |
                    ForEach-Object { Write-Log "$($_.TimeCreated) - $($_.ProviderName) - $($_.Id) - $($_.Message)" }
            }
        }
        'media-diagnose' {
            Invoke-Logged 'Diagnostic Media Foundation' {
                $edition = (Get-WindowsEdition -Online -ErrorAction Stop).Edition
                Write-Log "Edition Windows : $edition"
                foreach ($dll in @('mfplat.dll','mfreadwrite.dll')) {
                    foreach ($path in @((Join-Path $env:WINDIR "System32\$dll"),(Join-Path $env:WINDIR "SysWOW64\$dll"))) {
                        Write-Log "$path : $(Test-Path -LiteralPath $path)"
                    }
                }
                if ($edition -match 'N$') {
                    $capability = Get-WindowsCapability -Online -Name 'Media.MediaFeaturePack~~~~0.0.1.0' -ErrorAction Stop
                    Write-Log "Media Feature Pack : $($capability.State)"
                    if ($capability.State -ne 'Installed' -and (Confirm-Action 'Installer Media Feature Pack depuis Windows Update ?')) {
                        New-RestorePoint
                        Add-WindowsCapability -Online -Name 'Media.MediaFeaturePack~~~~0.0.1.0' -ErrorAction Stop | Out-Null
                        $verified = Get-WindowsCapability -Online -Name 'Media.MediaFeaturePack~~~~0.0.1.0' -ErrorAction Stop
                        if ($verified.State -notin @('Installed','InstallPending')) { throw "Windows ne confirme pas l’installation du Media Feature Pack : $($verified.State)" }
                        Write-Log "Media Feature Pack : $($verified.State); redemarrage eventuellement requis." 'SUCCESS'
                    }
                } else { Write-Log 'Media Feature Pack concerne les editions Windows N.' }
            } -NeedsRestart
        }
        'dotnet-diagnose' {
            Invoke-Logged 'Diagnostic .NET Framework' {
                $key = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
                if ($key) { Write-Log ".NET Framework 4.x Release : $($key.Release)" }
                else { Write-Log '.NET Framework 4.x non detecte dans le registre.' 'WARN' }
                $net35 = Get-WindowsOptionalFeature -Online -FeatureName NetFx3 -ErrorAction SilentlyContinue
                if ($net35) { Write-Log ".NET Framework 3.5 : $($net35.State)" }
            }
        }
        'vc-diagnose' { Invoke-Logged 'Diagnostic runtimes Visual C++' { Get-VCRuntimeStatus } }
        'directx' { Start-Process dxdiag.exe }
        'directx-download' { Start-Process 'https://www.microsoft.com/en-us/download/details.aspx?id=35' }
        'winget-search' {
            $query = Show-TextPrompt 'Recherche WinGet' 'Saisir un nom ou un identifiant de paquet :'
            if ($query) { Invoke-Logged 'Recherche WinGet' { Invoke-Winget @('search',$query,'--accept-source-agreements') } }
        }
        'winget-list' { Invoke-Logged 'Applications WinGet installees' { Invoke-Winget @('list','--accept-source-agreements') } }
        'winget-uninstall' {
            $id = Show-TextPrompt 'Desinstallation WinGet' 'Identifiant exact du paquet WinGet :'
            if ($id) {
                if ($id -notmatch '^[\w.+-]+$') { throw 'Identifiant WinGet invalide.' }
                if (Confirm-Action "Desinstaller le paquet $id ?") {
                    Invoke-Logged "Desinstallation $id" { Invoke-Winget @('uninstall','--id',$id,'--exact','--accept-source-agreements') }
                }
            }
        }
        'winget-update-one' {
            $id = Show-TextPrompt 'Mise a jour WinGet' 'Identifiant exact du paquet a mettre a jour :'
            if ($id) {
                if ($id -notmatch '^[\w.+-]+$') { throw 'Identifiant WinGet invalide.' }
                Invoke-Logged "Mise a jour $id" { Invoke-Winget @('upgrade','--id',$id,'--exact','--accept-package-agreements','--accept-source-agreements') }
            }
        }
        'winget-install-selected' {
            $catalog = [ordered]@{
                Chrome='Google.Chrome'; Firefox='Mozilla.Firefox'; Brave='Brave.Brave'
                Discord='Discord.Discord'; Steam='Valve.Steam'; Epic='EpicGames.EpicGamesLauncher'
                Riot='RiotGames.RiotClient'; '7-Zip'='7zip.7zip'; VLC='VideoLAN.VLC'
                OBS='OBSProject.OBSStudio'; 'VS Code'='Microsoft.VisualStudioCode'; Spotify='Spotify.Spotify'
                'Visual C++ x64'='Microsoft.VCRedist.2015+.x64'; 'Visual C++ x86'='Microsoft.VCRedist.2015+.x86'
            }
            $selected = Show-SelectionDialog 'Catalogue WinGet' 'Selectionnez les paquets a installer.' @($catalog.Keys)
            if ($selected.Count -and (Confirm-Action "Installer les $($selected.Count) paquets selectionnes depuis WinGet ?")) {
                Invoke-Logged 'Installation catalogue WinGet' {
                    foreach ($name in $selected) {
                        $id = $catalog[$name]
                        Invoke-Winget @('install','--id',$id,'--exact','--source','winget','--accept-package-agreements','--accept-source-agreements')
                        $check = & (Get-WingetPath) list --id $id --exact --accept-source-agreements 2>&1 | Out-String
                        if ($check -notmatch [regex]::Escape($id)) { throw "Presence de $id non confirmee par WinGet." }
                        Write-Log "Presence confirmee : $id" 'SUCCESS'
                    }
                }
            }
        }
        'features-hyperv' {
            if ((Get-WindowsEdition -Online).Edition -notmatch 'Professional|Enterprise|Education') {
                throw 'Hyper-V complet requiert une edition Windows compatible (Pro, Enterprise ou Education).'
            }
            Enable-OptionalFeature 'Microsoft-Hyper-V-All' 'Hyper-V'
        }
        'features-sandbox' { Enable-OptionalFeature 'Containers-DisposableClientVM' 'Windows Sandbox' }
        'features-directplay' { Enable-OptionalFeature 'DirectPlay' 'DirectPlay' }
        'features-wmp' { Enable-OptionalFeature 'WindowsMediaPlayer' 'Windows Media Player' }
        'features-openssh' {
            if (Confirm-AdvancedAction 'installer OpenSSH Server ? Le service ne sera pas demarre automatiquement.') {
                New-RestorePoint
                $result = Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' -ErrorAction Stop
                $check = Get-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' -ErrorAction Stop
                if ($check.State -notin @('Installed','InstallPending')) { throw "Installation OpenSSH non confirmee : $($check.State)" }
                Write-Log "OpenSSH Server : $($check.State); le service n’a pas ete demarre."
            }
        }
        'riot-guide' {
            Invoke-Logged 'Assistant de reparation Riot' {
                Get-RiotDiagnostic
                Write-Log 'Ouverture de la documentation Riot et des applications installees.' 'WARN'
                Start-Process 'https://support-valorant.riotgames.com/'
                Start-Process 'ms-settings:appsfeatures'
            }
        }
        'startup' { Start-Process 'ms-settings:startupapps' }
        'windowsupdate' { Start-Process 'ms-settings:windowsupdate' }
        'device' { Start-Process devmgmt.msc }
        'drivers' {
            Invoke-Logged 'Diagnostic pilotes graphiques' {
                Get-CimInstance Win32_VideoController | ForEach-Object {
                    Write-Log "$($_.Name) - pilote $($_.DriverVersion), date $($_.DriverDate)"
                }
                Start-Process devmgmt.msc
            }
        }
        'taskmgr' { Start-Process taskmgr.exe }
        'services' { Start-Process services.msc }
        'eventviewer' { Start-Process eventvwr.msc }
        'diskmgmt' { Start-Process diskmgmt.msc }
        'sysinfo' { Start-Process msinfo32.exe }
        'features' { Start-Process optionalfeatures.exe }
        'network-connections' { Start-Process ncpa.cpl }
        'cleanmgr' { Start-Process cleanmgr.exe }
        'defender' {
            Invoke-Logged 'Etat Defender' {
                if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
                    Write-Log (Get-MpComputerStatus | Format-List | Out-String)
                } else { throw 'Cmdlets Defender indisponibles.' }
            }
        }
        'tpm' {
            Invoke-Logged 'Diagnostic TPM / Secure Boot' {
                try { Write-Log (Get-Tpm | Format-List | Out-String) } catch { Write-Log $_.Exception.Message 'WARN' }
                try { Write-Log ("Secure Boot : {0}" -f (Confirm-SecureBootUEFI)) } catch { Write-Log 'Secure Boot indisponible ou mode Legacy.' 'WARN' }
                try { Write-Log ("Firmware : {0}" -f (Get-ComputerInfo -Property BiosFirmwareType).BiosFirmwareType) } catch {}
            }
        }
        'riot' {
            Invoke-Logged 'Diagnostic Riot Vanguard' { Get-RiotDiagnostic }
        }
        'riot-guide' {
            Invoke-Logged 'Assistant reparation Riot' {
                Get-RiotDiagnostic
                Write-Log 'Ouverture de la documentation Riot et des applications installees.' 'WARN'
                Start-Process 'https://support-valorant.riotgames.com/'
                Start-Process 'ms-settings:appsfeatures'
            }
        }
        'vgc-start' {
            if (Confirm-AdvancedAction 'configurer vgc en demarrage automatique et le demarrer ?') {
                Invoke-Logged 'Demarrage Vanguard' {
                    New-RestorePoint
                    Get-Service vgc -ErrorAction Stop | Out-Null
                    Set-Service vgc -StartupType Automatic -ErrorAction Stop
                    Start-Service vgc -ErrorAction Stop
                    if ((Get-Service vgc -ErrorAction Stop).Status -ne 'Running') { throw 'Le service vgc ne confirme pas son démarrage.' }
                }
            }
        }
        'shader' {
            if (Confirm-Action 'Nettoyer les caches shaders connus ? Ils seront recrees par Windows et les jeux.') {
                Invoke-Logged 'Nettoyage caches shaders' {
                    $paths = @(
                        (Join-Path $env:LOCALAPPDATA 'D3DSCache'),
                        (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache'),
                        (Join-Path $env:LOCALAPPDATA 'AMD\DxCache'),
                        (Join-Path $env:LOCALAPPDATA 'AMD\GLCache')
                    )
                    foreach ($path in $paths) {
                        if (Test-Path $path) {
                            $items = @(Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue)
                            foreach ($item in $items) {
                                try { Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop }
                                catch { Write-Log "Cache conserve (verrouille ou inaccessible) : $($item.FullName)" 'WARN' }
                            }
                        }
                    }
                }
            }
        }
        'winget-upgrade' {
            Invoke-Logged 'Mise a jour WinGet' {
                if (-not (Confirm-Action 'Mettre a jour toutes les applications WinGet ?')) { return }
                Invoke-Winget @('upgrade','--all','--accept-package-agreements','--accept-source-agreements')
            }
        }
        'dotnet35' {
            if (Confirm-Action 'Activer .NET Framework 3.5 ?') {
                Invoke-Logged '.NET Framework 3.5' {
                    New-RestorePoint
                    Invoke-External 'dism.exe' @('/Online','/Enable-Feature','/FeatureName:NetFx3','/All','/NoRestart')
                    $feature = Get-WindowsOptionalFeature -Online -FeatureName NetFx3 -ErrorAction Stop
                    if ($feature.State -notin @('Enabled','EnablePending')) { throw ".NET Framework 3.5 n'est pas confirme comme actif : $($feature.State)" }
                    Write-Log ".NET Framework 3.5 : $($feature.State)" 'SUCCESS'
                } -NeedsRestart
            }
        }
        'wsl' {
            if (Confirm-Action 'Installer WSL ?') {
                Invoke-Logged 'Installation WSL' {
                    New-RestorePoint
                    Invoke-External 'wsl.exe' @('--install','--no-distribution')
                    $feature = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Windows-Subsystem-Linux -ErrorAction Stop
                    if ($feature.State -notin @('Enabled','EnablePending')) { throw "WSL n’est pas confirmé actif : $($feature.State)" }
                    Write-Log "Fonctionnalite WSL : $($feature.State)" 'SUCCESS'
                } -NeedsRestart
            }
        }
        default { Write-Log "Action inconnue : $Action" 'WARN' }
    }
}

function New-Label {
    param($Parent,[string]$Text,[int]$X,[int]$Y,[int]$W = 700,[int]$H = 28,[int]$Size = 10,[switch]$Bold)
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Text
    $label.Location = New-Object System.Drawing.Point($X,$Y)
    $label.Size = New-Object System.Drawing.Size($W,$H)
    $label.ForeColor = [System.Drawing.Color]::Gainsboro
    $style = [System.Drawing.FontStyle]::Regular
    if ($Bold) { $style = [System.Drawing.FontStyle]::Bold }
    $label.Font = New-Object System.Drawing.Font('Segoe UI',$Size,$style)
    $label.AutoEllipsis = $true
    $Parent.Controls.Add($label)
    return $label
}

function New-ToolButton {
    param([string]$Text,[string]$Action,[int]$X = 0,[int]$Y = 0,[int]$W = 250)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Tag = $Action
    $b.Size = New-Object System.Drawing.Size($W,54)
    $b.Margin = New-Object System.Windows.Forms.Padding(10)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(45,61,83)
    $b.BackColor = [System.Drawing.Color]::FromArgb(25,34,48)
    $b.ForeColor = [System.Drawing.Color]::FromArgb(235,241,250)
    $b.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
    $b.TextAlign = 'MiddleCenter'
    $b.Padding = New-Object System.Windows.Forms.Padding(8,0,8,0)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(37,66,96)
    $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(25,94,163)
    $b.Add_Click([System.EventHandler]{
        param($sender, $eventArgs)
        Invoke-ToolAction -Action ([string]$sender.Tag)
    })
    return $b
}

function Add-ButtonGrid {
    param([array]$Items,[int]$Y = 0)
    foreach ($item in $Items) {
        $script:ActionPanel.Controls.Add((New-ToolButton ([string]$item[0]) ([string]$item[1]) 0 0 260))
    }
}

function New-SectionTitle {
    param([string]$Text,[string]$Sub = '')
    $t = New-Object System.Windows.Forms.Label
    $t.Text = $Text
    $t.AutoSize = $true
    $t.ForeColor = [System.Drawing.Color]::White
    $t.Font = New-Object System.Drawing.Font('Segoe UI',21,[System.Drawing.FontStyle]::Bold)
    $t.Location = New-Object System.Drawing.Point(4,4)
    $script:PageBody.Controls.Add($t)
    if ($Sub) {
        $s = New-Object System.Windows.Forms.Label
        $s.Text = $Sub
        $s.AutoSize = $true
        $s.ForeColor = [System.Drawing.Color]::FromArgb(145,160,181)
        $s.Font = New-Object System.Drawing.Font('Segoe UI',9)
        $s.Location = New-Object System.Drawing.Point(7,43)
        $script:PageBody.Controls.Add($s)
    }
}

function New-InfoCard {
    param([string]$Name,[string]$Value,[int]$Width = 270)
    $card = New-Object System.Windows.Forms.Panel
    $card.Size = New-Object System.Drawing.Size($Width,88)
    $card.Margin = New-Object System.Windows.Forms.Padding(7)
    $card.BackColor = [System.Drawing.Color]::FromArgb(25,33,46)
    $nameLabel = New-Object System.Windows.Forms.Label
    $nameLabel.Text = $Name.ToUpper()
    $nameLabel.Location = New-Object System.Drawing.Point(15,12)
    $nameLabel.Size = New-Object System.Drawing.Size(($Width - 28),20)
    $nameLabel.ForeColor = [System.Drawing.Color]::FromArgb(104,166,235)
    $nameLabel.Font = New-Object System.Drawing.Font('Segoe UI',8,[System.Drawing.FontStyle]::Bold)
    $valueLabel = New-Object System.Windows.Forms.Label
    $valueLabel.Text = $Value
    $valueLabel.Location = New-Object System.Drawing.Point(15,36)
    $valueLabel.Size = New-Object System.Drawing.Size(($Width - 28),42)
    $valueLabel.ForeColor = [System.Drawing.Color]::White
    $valueLabel.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
    $valueLabel.AutoEllipsis = $true
    $card.Controls.Add($nameLabel)
    $card.Controls.Add($valueLabel)
    return $card
}

function Arrange-ActionPanel {
    $panel = $script:ActionPanel
    if ($null -eq $panel -or $panel.IsDisposed) { return }

    $availableWidth = [Math]::Max(1, ($panel.ClientSize.Width - 12))
    $rows = @()
    $row = New-Object System.Collections.ArrayList
    $rowWidth = 0

    foreach ($control in $panel.Controls) {
        $margin = $control.Margin
        $outerWidth = $control.Width + $margin.Left + $margin.Right
        if ($row.Count -gt 0 -and ($rowWidth + $outerWidth) -gt $availableWidth) {
            $rows += ,@($row.ToArray())
            $row.Clear()
            $rowWidth = 0
        }
        [void]$row.Add($control)
        $rowWidth += $outerWidth
    }
    if ($row.Count -gt 0) { $rows += ,@($row.ToArray()) }

    $panel.SuspendLayout()
    try {
        $top = 12
        foreach ($rowControls in $rows) {
            $rowWidth = 0
            $rowHeight = 0
            foreach ($control in $rowControls) {
                $margin = $control.Margin
                $rowWidth += $control.Width + $margin.Left + $margin.Right
                $rowHeight = [Math]::Max($rowHeight, ($control.Height + $margin.Top + $margin.Bottom))
            }

            $left = [Math]::Max(0, [int](($availableWidth - $rowWidth) / 2))
            foreach ($control in $rowControls) {
                $margin = $control.Margin
                $control.Location = New-Object System.Drawing.Point(($left + $margin.Left), ($top + $margin.Top))
                $left += $control.Width + $margin.Left + $margin.Right
            }
            $top += $rowHeight + 10
        }
        $panel.AutoScrollMinSize = New-Object System.Drawing.Size(0, ($top + 8))
    } finally {
        $panel.ResumeLayout($true)
    }
}

function Start-PageAnimation {
    param([switch]$Force)
    if (($env:ONEXTOOL_SELFTEST -eq '1' -and -not $Force) -or $null -eq $script:ActionPanel) { return }
    if ($null -ne $script:PageAnimationTimer) {
        $script:PageAnimationTimer.Stop()
        $script:PageAnimationTimer.Dispose()
        $script:PageAnimationTimer = $null
        $script:PageAnimationEntries = @()
    }

    $entries = New-Object System.Collections.ArrayList
    foreach ($control in $script:ActionPanel.Controls) {
        $targetTop = $control.Top
        $control.Top = $targetTop + 12
        [void]$entries.Add(@{ Control = $control; TargetTop = $targetTop })
    }
    if ($entries.Count -eq 0) { return }

    $script:PageAnimationEntries = $entries.ToArray()
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 15
    $timer.Add_Tick([System.EventHandler]{
        param($sender, $eventArgs)
        $finished = $true
        foreach ($entry in $script:PageAnimationEntries) {
            $control = $entry.Control
            if ($control.IsDisposed) { continue }
            $distance = $control.Top - $entry.TargetTop
            if ($distance -gt 0) {
                $step = [Math]::Max(1, [int][Math]::Ceiling($distance * 0.45))
                $control.Top = [Math]::Max($entry.TargetTop, ($control.Top - $step))
            }
            if ($control.Top -gt $entry.TargetTop) { $finished = $false }
        }
        if ($finished) {
            $sender.Stop()
            $sender.Dispose()
            $script:PageAnimationTimer = $null
            $script:PageAnimationEntries = @()
        }
    })
    $script:PageAnimationTimer = $timer
    $timer.Start()
}

function Show-Page {
    param([string]$Page)
    $script:CurrentPage = $Page
    if ($null -ne $script:PageAnimationTimer) {
        $script:PageAnimationTimer.Stop()
        $script:PageAnimationTimer.Dispose()
        $script:PageAnimationTimer = $null
        $script:PageAnimationEntries = @()
    }
    $script:PageBody.SuspendLayout()
    foreach ($control in @($script:PageBody.Controls)) { $control.Dispose() }
    $script:PageBody.Controls.Clear()
    $script:LogBox = $null
    $script:ActionPanel = New-Object System.Windows.Forms.Panel
    $script:ActionPanel.Location = New-Object System.Drawing.Point(0,92)
    $script:ActionPanel.Size = New-Object System.Drawing.Size(900,520)
    $script:ActionPanel.AutoScroll = $true
    $script:ActionPanel.BackColor = [System.Drawing.Color]::Transparent
    $script:ActionPanel.Add_Resize({ Arrange-ActionPanel })
    $script:PageBody.Controls.Add($script:ActionPanel)

    switch ($Page) {
        'Dashboard' {
            New-SectionTitle 'Bienvenue sur ONEXTOOL' 'WINDOWS UTILITY TOOLKIT • One Tool. One Windows. Better Performance.'
            try {
                $info = Get-SystemInfo
                $script:ActionPanel.Location = New-Object System.Drawing.Point(0,82)
                foreach ($prop in $info.PSObject.Properties) {
                    $script:ActionPanel.Controls.Add((New-InfoCard $prop.Name ([string]$prop.Value) 270))
                }
                $script:ActionPanel.Controls.Add((New-ToolButton 'Creer un point de restauration' 'restore' 0 0 260))
                $script:ActionPanel.Controls.Add((New-ToolButton 'Ouvrir Windows Update' 'windowsupdate' 0 0 260))
                $script:ActionPanel.Controls.Add((New-ToolButton 'Gestionnaire de peripheriques' 'device' 0 0 260))
            } catch { New-Label $script:PageBody $_.Exception.Message 8 90 800 55 10 | Out-Null }
        }
        'Tweaks' {
            New-SectionTitle 'Optimisations Windows' 'Essentiels ci-dessous; les actions avancees demandent confirmation et sauvegardent le registre quand applicable.'
            Add-ButtonGrid @(
                @('[ESSENTIEL] Nettoyage fichiers temporaires','temp'),@('[ESSENTIEL] Activer Game Mode','game-on'),
                @('[ESSENTIEL] Desactiver Game Mode','game-off'),@('[ESSENTIEL] Effets visuels performance','visual'),
                @('[ESSENTIEL] Plan Equilibre','power-balanced'),@('[ESSENTIEL] Applications au demarrage','startup'),
                @('[ESSENTIEL] Parametres apps arriere-plan','app-background'),@('[ESSENTIEL] Point de restauration','restore'),
                @('[AVANCE] Desinstaller apps preinstallees selectionnees','apps-remove'),
                @('[AVANCE] Teleremetrie niveau requis','telemetry'),
                @('[AVANCE] Diagnostic taches planifiees','scheduled'),@('[AVANCE] Diagnostic services','services-diagnose'),
                @('[AVANCE] Restaurer les tweaks sauvegardes','tweak-restore'),
                @('[AVANCE] Ultimate Performance','power-high')
            )
        }
        'Repair' {
            New-SectionTitle 'Réparation système' 'Outils Microsoft intégrés pour analyser et réparer Windows.'
            Add-ButtonGrid @(
                @('SFC /scannow','sfc'),@('DISM CheckHealth','dism-check'),@('DISM ScanHealth','dism-scan'),
                @('DISM RestoreHealth','dism-repair'),@('Verifier disque','chkdsk'),@('Reset Windows Update','wu-reset'),
                @('Reset Microsoft Store','store'),@('Diagnostic reseau','network'),@('Vider cache DNS','dns'),
                @('Reset Winsock','winsock'),@('Point restauration','restore'),@('Erreurs systeme recentes','system-errors'),
                @('Diagnostic Media Foundation / Windows N','media-diagnose'),@('Diagnostic .NET Framework','dotnet-diagnose'),
                @('Diagnostic runtimes Visual C++','vc-diagnose'),@('Ouvrir DirectX Diagnostic Tool','directx')
            )
        }
        'Gaming' {
            New-SectionTitle 'Gaming & Anti-cheat' 'Diagnostics et maintenance sans désactiver les protections.'
            Add-ButtonGrid @(
                @('Diagnostic TPM / Secure Boot','tpm'),@('Diagnostic Riot Vanguard','riot'),@('Demarrer service Vanguard','vgc-start'),
                @('Nettoyer caches shaders','shader'),@('Etat Microsoft Defender','defender'),@('Diagnostic reseau','network'),
                @('SFC /scannow','sfc'),@('DISM RestoreHealth','dism-repair'),@('Pilotes graphiques','drivers'),
                @('Assistant reparation / reinstallation Riot','riot-guide'),@('Installer runtimes Visual C++','install:Microsoft.VCRedist.2015+.x64'),
                @('Page officielle DirectX End-User Runtime','directx-download')
            )
        }
        'Install' {
            New-SectionTitle 'Installation applications' 'WinGet requis pour les paquets; l''interface confirme les retours du gestionnaire.'
            $apps = @(
                @('Google Chrome','Google.Chrome'),@('Firefox','Mozilla.Firefox'),@('Brave','Brave.Brave'),
                @('Discord','Discord.Discord'),@('Steam','Valve.Steam'),@('Epic Games','EpicGames.EpicGamesLauncher'),
                @('Riot Client','RiotGames.RiotClient'),@('7-Zip','7zip.7zip'),@('VLC','VideoLAN.VLC'),
                @('OBS Studio','OBSProject.OBSStudio'),@('VS Code','Microsoft.VisualStudioCode'),@('Spotify','Spotify.Spotify')
            )
            $items = @(); foreach ($app in $apps) { $items += ,@("Installer $($app[0])","install:$($app[1])") }
            Add-ButtonGrid $items
            $script:ActionPanel.Controls.Add((New-ToolButton 'Installer selection multiple du catalogue' 'winget-install-selected' 0 0 260))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Rechercher avec WinGet' 'winget-search' 0 0 260))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Afficher les applications installees' 'winget-list' 0 0 260))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Desinstaller par identifiant WinGet' 'winget-uninstall' 0 0 260))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Mettre a jour un paquet WinGet' 'winget-update-one' 0 0 260))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Mettre a jour toutes les applications' 'winget-upgrade' 0 0 260))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Installer .NET Framework 3.5' 'dotnet35' 0 0 260))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Telecharger DirectX officiel' 'directx-download' 0 0 260))
        }
        'Config' {
            New-SectionTitle 'Configuration Windows' 'Activation via DISM ou les cmdlets Windows; compatibilite selon edition.'
            Add-ButtonGrid @(
                @('Fonctionnalites Windows','features'),@('Activer .NET Framework 3.5','dotnet35'),@('Installer WSL','wsl'),
                @('Activer Hyper-V','features-hyperv'),@('Activer Windows Sandbox','features-sandbox'),
                @('Activer DirectPlay legacy','features-directplay'),@('Activer Windows Media Player','features-wmp'),
                @('Installer OpenSSH Server','features-openssh')
            )
        }
        'Updates' {
            New-SectionTitle 'Mises à jour' 'La recherche Windows Update s''effectue dans Paramètres; aucune désactivation durable des mises à jour.'
            Add-ButtonGrid @(
                @('Ouvrir Windows Update / verifier','windowsupdate'),@('Mettre a jour toutes les apps WinGet','winget-upgrade'),
                @('Afficher les apps installees WinGet','winget-list'),@('Reset cache Windows Update','wu-reset'),
                @('Demarrer services Windows Update','wu-services'),@('Restaurer strategies WU par defaut','wu-defaults'),
                @('Restaurer une sauvegarde de strategie WU','wu-policy-restore'),@('Ouvrir fonctionnalites Windows','features')
            )
        }
        'Tools' {
            New-SectionTitle 'Outils système' 'Accès rapide aux consoles Windows.'
            Add-ButtonGrid @(
                @('Gestionnaire peripheriques','device'),@('Gestionnaire des taches','taskmgr'),@('Services Windows','services'),
                @('Observateur evenements','eventviewer'),@('Gestion des disques','diskmgmt'),@('Informations systeme','sysinfo'),
                @('Applications au demarrage','startup'),@('Connexions reseau','network-connections'),
                @('Nettoyage de disque','cleanmgr'),@('Fonctionnalites Windows','features'),
                @('Diagnostic reseau','network'),@('Diagnostic DNS / vider cache','dns')
            )
        }
        'Logs' {
            New-SectionTitle 'Journal d''activité' 'Historique des actions exécutées par OnexTool.'
            $script:LogBox = New-Object System.Windows.Forms.TextBox
            $script:LogBox.Multiline = $true; $script:LogBox.ReadOnly = $true
            $script:LogBox.ScrollBars = 'Both'; $script:LogBox.WordWrap = $false
            $script:LogBox.Location = New-Object System.Drawing.Point(0,85)
            $script:LogBox.Size = New-Object System.Drawing.Size(900,430)
            $script:LogBox.Anchor = 'Top,Left,Right'
            $script:LogBox.BackColor = [System.Drawing.Color]::FromArgb(12,17,25)
            $script:LogBox.ForeColor = [System.Drawing.Color]::FromArgb(205,218,235)
            $script:LogBox.Font = New-Object System.Drawing.Font('Consolas',9)
            $script:PageBody.Controls.Add($script:LogBox)
            if (Test-Path $script:LogPath) { $script:LogBox.Text = (Get-Content $script:LogPath -Tail 500 -ErrorAction SilentlyContinue) -join [Environment]::NewLine }
        }
    }
    Arrange-ActionPanel
    $script:PageBody.ResumeLayout($true)
    Start-PageAnimation
    foreach ($nav in $script:NavButtons) {
        if ($nav.Tag -eq $Page) { $nav.BackColor = [System.Drawing.Color]::FromArgb(25,91,157); $nav.ForeColor = [System.Drawing.Color]::White }
        else { $nav.BackColor = [System.Drawing.Color]::FromArgb(24,31,43); $nav.ForeColor = [System.Drawing.Color]::FromArgb(180,194,214) }
    }
    if ($null -ne $script:Status) { $script:Status.Text = "OnexTool prêt  •  $Page" }
}

# ---------------------------------------------------------------------------
# Interface principale - responsive, centrée et redimensionnable
# ---------------------------------------------------------------------------

if (-not (Test-Administrator) -and $env:ONEXTOOL_SELFTEST -ne '1') {
    Start-Elevated
    return
}

$script:Form = New-Object System.Windows.Forms.Form
$script:Form.Text = "ONEXTOOL  |  WINDOWS UTILITY TOOLKIT  |  $script:Version"
$script:Form.Size = New-Object System.Drawing.Size(1280,820)
$script:Form.MinimumSize = New-Object System.Drawing.Size(980,680)
$script:Form.StartPosition = 'CenterScreen'
$script:Form.BackColor = [System.Drawing.Color]::FromArgb(15,19,27)
$script:Form.ForeColor = [System.Drawing.Color]::White
$script:Form.Font = New-Object System.Drawing.Font('Segoe UI',9)

$side = New-Object System.Windows.Forms.Panel
$side.Dock = 'Left'; $side.Width = 224
$side.BackColor = [System.Drawing.Color]::FromArgb(10,14,21)
$script:Form.Controls.Add($side)

$brandMark = New-Object System.Windows.Forms.Panel
$brandMark.Location = New-Object System.Drawing.Point(18,23)
$brandMark.Size = New-Object System.Drawing.Size(5,48)
$brandMark.BackColor = [System.Drawing.Color]::FromArgb(48,145,255)
$side.Controls.Add($brandMark)
$brand = New-Object System.Windows.Forms.Label
$brand.Text = "ONEXTOOL`r`nWINDOWS UTILITY TOOLKIT`r`nOne Tool. One Windows. Better Performance."
$brand.Location = New-Object System.Drawing.Point(34,22)
$brand.Size = New-Object System.Drawing.Size(175,52)
$brand.ForeColor = [System.Drawing.Color]::White
$brand.Font = New-Object System.Drawing.Font('Segoe UI',11,[System.Drawing.FontStyle]::Bold)
$side.Controls.Add($brand)
$versionLabel = New-Object System.Windows.Forms.Label
$versionLabel.Text = 'VERSION 2.0  •  WINDOWS 10 / 11'
$versionLabel.Location = New-Object System.Drawing.Point(20,82)
$versionLabel.Size = New-Object System.Drawing.Size(190,20)
$versionLabel.ForeColor = [System.Drawing.Color]::FromArgb(100,135,175)
$versionLabel.Font = New-Object System.Drawing.Font('Segoe UI',7,[System.Drawing.FontStyle]::Bold)
$side.Controls.Add($versionLabel)

$pages = @('Dashboard','Tweaks','Repair','Gaming','Install','Config','Updates','Tools','Logs')
$script:NavButtons = @()
for ($i = 0; $i -lt $pages.Count; $i++) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = '   ' + $pages[$i]
    $b.Tag = $pages[$i]
    $b.Location = New-Object System.Drawing.Point(12,(126 + ($i * 51)))
    $b.Size = New-Object System.Drawing.Size(200,43)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0
    $b.BackColor = [System.Drawing.Color]::FromArgb(24,31,43)
    $b.ForeColor = [System.Drawing.Color]::FromArgb(180,194,214)
    $b.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
    $b.TextAlign = 'MiddleLeft'; $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(34,48,68)
    $b.Add_Click([System.EventHandler]{
        param($sender, $eventArgs)
        Show-Page -Page ([string]$sender.Tag)
    })
    $side.Controls.Add($b); $script:NavButtons += $b
}

$sideFoot = New-Object System.Windows.Forms.Label
$sideFoot.Text = "ONEXREPROG`r`nSYSTEM CONTROL CENTER"
$sideFoot.Location = New-Object System.Drawing.Point(20,($script:Form.ClientSize.Height - 78))
$sideFoot.Size = New-Object System.Drawing.Size(190,42)
$sideFoot.Anchor = 'Left,Bottom'
$sideFoot.ForeColor = [System.Drawing.Color]::FromArgb(75,100,130)
$sideFoot.Font = New-Object System.Drawing.Font('Segoe UI',7,[System.Drawing.FontStyle]::Bold)
$side.Controls.Add($sideFoot)

$main = New-Object System.Windows.Forms.Panel
$main.Dock = 'Fill'; $main.BackColor = [System.Drawing.Color]::FromArgb(15,19,27)
$script:Form.Controls.Add($main)

$topbar = New-Object System.Windows.Forms.Panel
$topbar.Dock = 'Top'; $topbar.Height = 62
$topbar.BackColor = [System.Drawing.Color]::FromArgb(18,24,34)
$main.Controls.Add($topbar)
$topTitle = New-Object System.Windows.Forms.Label
$topTitle.Text = 'WINDOWS PERFORMANCE SUITE'
$topTitle.Location = New-Object System.Drawing.Point(28,21)
$topTitle.Size = New-Object System.Drawing.Size(420,22)
$topTitle.ForeColor = [System.Drawing.Color]::FromArgb(180,198,222)
$topTitle.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
$topbar.Controls.Add($topTitle)
$adminTag = New-Object System.Windows.Forms.Label
$adminTag.Text = '●  ADMINISTRATOR'
$adminTag.AutoSize = $true
$adminTag.ForeColor = [System.Drawing.Color]::FromArgb(80,205,145)
$adminTag.Font = New-Object System.Drawing.Font('Segoe UI',8,[System.Drawing.FontStyle]::Bold)
$adminTag.Anchor = 'Top,Right'
$adminTag.Location = New-Object System.Drawing.Point([Math]::Max(16,($topbar.ClientSize.Width - 170)),23)
$topbar.Controls.Add($adminTag)
$topbar.Add_Resize({ $adminTag.Location = New-Object System.Drawing.Point([Math]::Max(16,($topbar.ClientSize.Width - 170)),23) })

$work = New-Object System.Windows.Forms.Panel
$work.Dock = 'Fill'; $work.AutoScroll = $true
$work.BackColor = [System.Drawing.Color]::FromArgb(15,19,27)
$main.Controls.Add($work)
$script:PageBody = New-Object System.Windows.Forms.Panel
$script:PageBody.Location = New-Object System.Drawing.Point(0,0)
$script:PageBody.Size = New-Object System.Drawing.Size(900,600)
$script:PageBody.BackColor = [System.Drawing.Color]::FromArgb(15,19,27)
$work.Controls.Add($script:PageBody)

$footer = New-Object System.Windows.Forms.Panel
$footer.Dock = 'Bottom'; $footer.Height = 42
$footer.BackColor = [System.Drawing.Color]::FromArgb(10,14,21)
$main.Controls.Add($footer)
$script:Status = New-Object System.Windows.Forms.Label
$script:Status.Text = 'Initialisation...'
$script:Status.Location = New-Object System.Drawing.Point(20,12)
$script:Status.Size = New-Object System.Drawing.Size(650,20)
$script:Status.ForeColor = [System.Drawing.Color]::FromArgb(160,177,199)
$footer.Controls.Add($script:Status)
$script:Progress = New-Object System.Windows.Forms.ProgressBar
$script:Progress.Size = New-Object System.Drawing.Size(190,13)
$script:Progress.Location = New-Object System.Drawing.Point(($footer.ClientSize.Width - 210),14)
$script:Progress.Anchor = 'Top,Right'
$footer.Controls.Add($script:Progress)
# Garantit que les panneaux Dock ne recouvrent pas la navigation latérale.
$side.BringToFront()

$resizePage = {
    if ($null -eq $work -or $null -eq $script:PageBody) { return }
    $available = [Math]::Max(680, ($work.ClientSize.Width - 48))
    $target = [Math]::Min(1160, $available)
    $script:PageBody.Width = $target
    $script:PageBody.Height = [Math]::Max(560, ($work.ClientSize.Height - 16))
    $script:PageBody.Left = [Math]::Max(12, [int](($work.ClientSize.Width - $target) / 2))
    if ($null -ne $script:ActionPanel -and -not $script:ActionPanel.IsDisposed) {
        $script:ActionPanel.Width = [Math]::Max(640, ($target - 8))
        $script:ActionPanel.Height = [Math]::Max(430, ($script:PageBody.ClientSize.Height - 100))
        Arrange-ActionPanel
    }
    if ($null -ne $script:LogBox -and -not $script:LogBox.IsDisposed) {
        $script:LogBox.Width = [Math]::Max(620, ($target - 8))
        $script:LogBox.Height = [Math]::Max(360, ($script:PageBody.ClientSize.Height - 110))
    }
}
$work.Add_Resize($resizePage)
$footer.Add_Resize({ if ($null -ne $script:Progress) { $script:Progress.Left = [Math]::Max(12, ($footer.ClientSize.Width - $script:Progress.Width - 18)) } })
$script:Form.Add_Shown({
    & $resizePage
    Write-Log "OnexTool $script:Version demarre." 'SUCCESS'
    Show-Page 'Dashboard'
    & $resizePage

    # Animation d'ouverture discrete (fondu court, sans boucle permanente).
    $script:Form.Opacity = 0.0
    $fade = New-Object System.Windows.Forms.Timer
    $fade.Interval = 18
    $fade.Tag = $script:Form
    $fade.Add_Tick([System.EventHandler]{
        param($sender, $eventArgs)
        $targetForm = $sender.Tag
        if ($null -eq $targetForm -or $targetForm.IsDisposed) {
            $sender.Stop()
            $sender.Dispose()
            return
        }
        if ($targetForm.Opacity -ge 0.96) {
            $targetForm.Opacity = 1.0
            $sender.Stop()
            $sender.Dispose()
        } else {
            $targetForm.Opacity = [Math]::Min(1.0, ($targetForm.Opacity + 0.08))
        }
    })
    $fade.Start()
})
$script:Form.Add_Resize({ & $resizePage })
$script:Form.Add_FormClosing({ Write-Log 'Fermeture OnexTool.' })

# Test automatique Windows : construit chaque page et vérifie le redimensionnement
# sans afficher de fenêtre ni modifier le système.
if ($env:ONEXTOOL_SELFTEST -eq '1') {
    try {
        if ([string]::IsNullOrWhiteSpace($script:ScriptSource)) {
            throw 'La source du script est vide; la relance UAC depuis irm/iex ne fonctionnera pas.'
        }
        foreach ($pageName in $pages) {
            Show-Page -Page $pageName
            & $resizePage
            [System.Windows.Forms.Application]::DoEvents()
            $originalWidth = $script:ActionPanel.Width
            foreach ($testWidth in @(700,900,1100)) {
                $script:ActionPanel.Width = $testWidth
                Arrange-ActionPanel
                $availableWidth = [Math]::Max(1, ($script:ActionPanel.ClientSize.Width - 12))
                foreach ($rowGroup in @($script:ActionPanel.Controls | Group-Object { $_.Top })) {
                    $rowWidth = 0
                    $rowLeft = [int]::MaxValue
                    foreach ($control in $rowGroup.Group) {
                        $margin = $control.Margin
                        $rowWidth += $control.Width + $margin.Left + $margin.Right
                        $rowLeft = [Math]::Min($rowLeft, ($control.Left - $margin.Left))
                    }
                    $expectedLeft = [Math]::Max(0, [int](($availableWidth - $rowWidth) / 2))
                    if ([Math]::Abs($rowLeft - $expectedLeft) -gt 1) {
                        throw "Les choix de la page $pageName ne sont pas centres a $testWidth pixels."
                    }
                }
            }
            $script:ActionPanel.Width = $originalWidth
            Arrange-ActionPanel
            if ($pageName -eq 'Dashboard') {
                Start-PageAnimation -Force
                for ($tick = 0; $tick -lt 12 -and $null -ne $script:PageAnimationTimer; $tick++) {
                    Start-Sleep -Milliseconds 16
                    [System.Windows.Forms.Application]::DoEvents()
                }
                if ($null -ne $script:PageAnimationTimer) { throw "L'animation de transition ne s'est pas terminee." }
            }
        }
        $script:Form.Opacity = 0.0
        $script:Form.Show()
        [System.Windows.Forms.Application]::DoEvents()
        $script:Form.Close()
        $script:Form.Dispose()
        Write-Output 'ONEXTOOL_SELFTEST_OK'
        exit 0
    } catch {
        Write-Error ('ONEXTOOL_SELFTEST_FAILED: ' + $_.Exception.ToString())
        exit 1
    }
}

[void]$script:Form.ShowDialog()
