#requires -version 5.1

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$script:AppVersion = '2.0'
$script:AppName = 'ONEXTOOL'
$script:AppSlogan = 'One Tool. One Windows. Better Performance.'
$script:LogPath = Join-Path $env:LOCALAPPDATA 'OnexTool'
$script:RollbackPath = Join-Path $env:LOCALAPPDATA 'OnexTool\Rollback'
$script:IsElevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$script:RestartRequired = $false
$script:ActionInProgress = $false

Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue

New-Item -ItemType Directory -Force -Path $script:LogPath, $script:RollbackPath | Out-Null
$script:LogFile = Join-Path $script:LogPath ("OnexTool-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

function Write-OnexLog {
    param([string]$Message, [ValidateSet('INFO','SUCCESS','WARNING','ERROR','ACTION')][string]$Level = 'INFO')
    $line = "{0} [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try { Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8 } catch {}
    if ($script:ActivityLog) {
        $script:ActivityLog.BeginInvoke({})
        $script:ActivityLog.AppendText($line + [Environment]::NewLine)
        $script:ActivityLog.SelectionStart = $script:ActivityLog.Text.Length
        $script:ActivityLog.ScrollToCaret()
    }
}

function Set-OnexStatus {
    param([string]$Text, [int]$Percent = -1)
    if ($script:StatusLabel) {
        $script:StatusLabel.Text = $Text
    }
    if ($script:ProgressBar) {
        if ($Percent -ge 0) {
            $script:ProgressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
            $script:ProgressBar.Value = [Math]::Max(0,[Math]::Min(100,$Percent))
        } else {
            $script:ProgressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
        }
    }
    [System.Windows.Forms.Application]::DoEvents()
}

function Confirm-OnexAction {
    param([string]$Title, [string]$Message)
    $result = [System.Windows.Forms.MessageBox]::Show($Message, $Title, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    return $result -eq [System.Windows.Forms.DialogResult]::Yes
}

function Test-CommandAvailable {
    param([string]$Name)
    $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Invoke-Process {
    param([string]$FileName, [string]$Arguments = '', [switch]$UseShellExecute)
    Set-OnexStatus "Exécution: $FileName $Arguments" -1
    Write-OnexLog "Commande: $FileName $Arguments" 'ACTION'
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $FileName
        $psi.Arguments = $Arguments
        $psi.UseShellExecute = [bool]$UseShellExecute
        if (-not $UseShellExecute) {
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
        }
        $process = [System.Diagnostics.Process]::Start($psi)
        if (-not $UseShellExecute) {
            $stdout = $process.StandardOutput.ReadToEnd()
            $stderr = $process.StandardError.ReadToEnd()
            $process.WaitForExit()
            if ($stdout) { Write-OnexLog $stdout.Trim() 'INFO' }
            if ($stderr) { Write-OnexLog $stderr.Trim() $(if ($process.ExitCode -eq 0) {'WARNING'} else {'ERROR'}) }
            if ($process.ExitCode -ne 0) { throw "Code de sortie $($process.ExitCode)" }
        } else {
            $process.WaitForExit()
        }
        return $true
    } catch {
        Write-OnexLog $_.Exception.Message 'ERROR'
        return $false
    } finally {
        Set-OnexStatus 'Prêt' 100
    }
}

function Invoke-OnexAction {
    param([scriptblock]$Action, [string]$Name, [switch]$Sensitive)
    if ($script:ActionInProgress) { return }
    if ($Sensitive -and -not (Confirm-OnexAction "Confirmation requise" "Cette action peut modifier Windows.`n`nContinuer avec : $Name ?")) { return }
    $script:ActionInProgress = $true
    Set-OnexStatus "Exécution: $Name" -1
    Write-OnexLog "Début: $Name" 'ACTION'
    try {
        & $Action
        Write-OnexLog "Terminé: $Name" 'SUCCESS'
    } catch {
        Write-OnexLog "Échec: $Name - $($_.Exception.Message)" 'ERROR'
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'OnexTool - Erreur', 'OK', 'Error') | Out-Null
    } finally {
        $script:ActionInProgress = $false
        Set-OnexStatus $(if ($script:RestartRequired) {'Action terminée - redémarrage recommandé'} else {'Prêt'}) 100
        [System.Windows.Forms.Application]::DoEvents()
    }
}

function Export-RegistryKey {
    param([string]$Path, [string]$Name)
    if (-not $Path) { return }
    $safeName = ($Name -replace '[^a-Za-z0-9_-]','_')
    $file = Join-Path $script:RollbackPath ($safeName + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.reg')
    $result = Invoke-Process 'reg.exe' "export `"$Path`" `"$file`" /y"
    if ($result) { Write-OnexLog "Sauvegarde registre: $file" 'INFO' }
}

function New-OnexRestorePoint {
    param([string]$Description)
    if (-not $script:IsElevated) { throw 'Droits administrateur requis.' }
    if (-not (Test-CommandAvailable 'Checkpoint-Computer')) { throw 'Checkpoint-Computer indisponible sur cette édition de Windows.' }
    try {
        Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS'
        Write-OnexLog "Point de restauration créé: $Description" 'SUCCESS'
        return $true
    } catch {
        Write-OnexLog "Point de restauration non créé: $($_.Exception.Message)" 'WARNING'
        return $false
    }
}

function Set-RegistryValue {
    param([string]$Path,[string]$Name,[object]$Value,[string]$Type='DWord',[switch]$CreateRestore,[string]$ActionName)
    if ($CreateRestore) { Export-RegistryKey $Path $ActionName }
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -PropertyType $Type -Value $Value -Force | Out-Null
    Write-OnexLog "Registre modifié: $Path\$Name=$Value" 'SUCCESS'
}

function Invoke-ClientExecutable {
    param([string]$Name,[string]$Path,[string]$Arguments='')
    if (-not (Test-Path $Path)) { throw "$Name introuvable: $Path" }
    Invoke-Process $Path $Arguments
}

function Get-BiosType {
    try {
        $firmware = Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop
        $secure = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        if ($firmware.SMBIOSPresent) {
            $result = (bcdedit 2>$null | Select-String 'path.*winload\.efi')
            if ($result) { return 'UEFI' }
        }
        return 'Legacy/BIOS'
    } catch { return 'Inconnu' }
}

function Get-SecureBootStatus {
    try {
        $value = Confirm-SecureBoot
        if ($value) { return 'Activé' }
        return 'Désactivé'
    } catch { return 'Indisponible' }
}

function Get-TpmStatus {
    try {
        $tpm = Get-Tpm -ErrorAction Stop
        if ($tpm.TpmReady -and $tpm.TpmEnabled) { return "Activé - $($tpm.TpmPresent)" }
        return "Requis: TpmPresent=$($tpm.TpmPresent), Enabled=$($tpm.TpmEnabled), Ready=$($tpm.TpmReady)"
    } catch { return 'Indisponible' }
}

function Get-WindowsUpdateStatus {
    try {
        $service = Get-Service wuauserv -ErrorAction Stop
        return "$($service.Status) - Windows Update"
    } catch { return 'Indisponible' }
}

function Get-SystemSummary {
    $cs = Get-CimInstance Win32_ComputerSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $gpu = Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name
    $os = Get-CimInstance Win32_OperatingSystem
    $disk = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Select-Object -First 1
    [PSCustomObject]@{
        Windows = "$($os.Caption) $($os.OSArchitecture)"
        Build = $os.BuildNumber
        CPU = $cpu.Name
        RAM = '{0:N1} GB' -f ($cs.TotalPhysicalMemory / 1GB)
        GPU = ($gpu -join ', ')
        Disk = '{0:N1} GB libre / {1:N1} GB' -f ($disk.FreeSpace/1GB,$disk.Size/1GB)
        BIOS = Get-BiosType
        TPM = Get-TpmStatus
        SecureBoot = Get-SecureBootStatus
        WindowsUpdate = Get-WindowsUpdateStatus
    }
}

function Invoke-SfcRepair { Invoke-Process 'sfc.exe' '/scannow' }
function Invoke-DismRestoreHealth { Invoke-Process 'DISM.exe' '/Online /Cleanup-Image /RestoreHealth' }
function Invoke-DismScanHealth { Invoke-Process 'DISM.exe' '/Online /Cleanup-Image /ScanHealth' }
function Invoke-DismCheckHealth { Invoke-Process 'DISM.exe' '/Online /Cleanup-Image /CheckHealth' }

function Invoke-DiskCheck {
    param([string]$Drive = 'C:')
    if (-not (Confirm-OnexAction 'Vérification du disque' "Planifier une vérification hors ligne de $Drive au prochain démarrage ?")) { return }
    Invoke-Process 'chkdsk.exe' "$Drive /scan"
}

function Invoke-WindowsUpdateReset {
    if (-not (Confirm-OnexAction 'Réinitialisation Windows Update' 'Cette opération stoppera les services, videra les caches Windows Update et les redémarrera. Continuer ?')) { return }
    if (-not $script:IsElevated) { throw 'Droits administrateur requis.' }
    foreach ($name in 'wuauserv','bits','cryptsvc','msiserver') {
        Stop-Service $name -Force -ErrorAction SilentlyContinue
    }
    foreach ($path in "$env:WINDIR\SoftwareDistribution","$env:WINDIR\System32\catroot2") {
        if (Test-Path $path) { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue }
    }
    foreach ($name in 'cryptsvc','bits','wuauserv','msiserver') {
        Start-Service $name -ErrorAction SilentlyContinue
    }
    $script:RestartRequired = $true
    Write-OnexLog 'Windows Update a été réinitialisé.' 'SUCCESS'
}

function Invoke-StoreRepair {
    Invoke-Process 'wsreset.exe' '' -UseShellExecute
    Invoke-Process 'DISM.exe' '/Online /Cleanup-Image /RestoreHealth'
    Invoke-Process 'powershell.exe' "-NoProfile -ExecutionPolicy Bypass -Command `"Get-AppxPackage *WindowsStore* | ForEach-Object { Add-AppxPackage -DisableDevelopmentMode -Register (`$_.InstallLocation + '\AppxManifest.xml') -ErrorAction SilentlyContinue }`""
}

function Invoke-NetworkReset {
    Invoke-Process 'netsh.exe' 'winsock reset'
    Invoke-Process 'netsh.exe' 'int ip reset'
    Invoke-Process 'ipconfig.exe' '/flushdns'
    Invoke-Process 'ipconfig.exe' '/release'
    Invoke-Process 'ipconfig.exe' '/renew'
    Invoke-Process 'netsh.exe' 'advfirewall reset'
    $script:RestartRequired = $true
}

function Invoke-DnsFlush { Invoke-Process 'ipconfig.exe' '/flushdns'; Invoke-Process 'ipconfig.exe' '/registerdns' }
function Invoke-WinsockReset { Invoke-Process 'netsh.exe' 'winsock reset'; $script:RestartRequired = $true }

function Invoke-NetworkDiagnostic {
    Invoke-Process 'ipconfig.exe' '/all'
    Invoke-Process 'netsh.exe' 'interface show interface'
    Invoke-Process 'ping.exe' '8.8.8.8 -n 4'
    Invoke-Process 'ping.exe' '-n 4 microsoft.com'
}

function Invoke-TempCleanup {
    $paths = @(
        $env:TEMP,
        "$env:WINDIR\Temp",
        "$env:LOCALAPPDATA\Microsoft\Windows\INetCache",
        "$env:LOCALAPPDATA\CrashDumps"
    )
    foreach ($path in $paths) {
        if ($path -and (Test-Path $path)) {
            Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Invoke-Process 'cleanmgr.exe' '/sagerun:65535' -UseShellExecute
    Write-OnexLog 'Nettoyage des fichiers temporaires terminé.' 'SUCCESS'
}

function Invoke-ShaderCleanup {
    $paths = @(
        "$env:LOCALAPPDATA\D3DSCache",
        "$env:LOCALAPPDATA\NVIDIA\DXCache",
        "$env:LOCALAPPDATA\NVIDIA\GLCache",
        "$env:LOCALAPPDATA\AMD\DxCache"
    )
    foreach ($path in $paths) {
        if (Test-Path $path) { Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Write-OnexLog 'Caches de shaders pris en charge nettoyés.' 'SUCCESS'
}

function Invoke-StartupManager { Invoke-ClientExecutable 'Gestionnaire des applications au démarrage' "$env:WINDIR\System32\taskmgr.exe" '/startup' }
function Invoke-TaskManager { Invoke-ClientExecutable 'Gestionnaire des tâches' "$env:WINDIR\System32\taskmgr.exe" }
function Invoke-DeviceManager { Invoke-ClientExecutable 'Gestionnaire de périphériques' "$env:WINDIR\System32\devmgmt.msc" }
function Invoke-Services { Invoke-ClientExecutable 'Services Windows' "$env:WINDIR\System32\services.msc" }
function Invoke-EventViewer { Invoke-ClientExecutable 'Observateur d''événements' "$env:WINDIR\System32\eventvwr.msc" }
function Invoke-DiskManagement { Invoke-ClientExecutable 'Gestion des disques' "$env:WINDIR\System32\diskmgmt.msc" }
function Invoke-NetworkConnections { Invoke-ClientExecutable 'Connexions réseau' "$env:WINDIR\System32\ncpa.cpl" }
function Invoke-SystemInfo { Invoke-ClientExecutable 'Informations système' "$env:WINDIR\System32\msinfo32.exe" }
function Invoke-DriverManager { Invoke-Process 'devmgmt.msc' '' -UseShellExecute }
function Invoke-CleanDisk { Invoke-ClientExecutable 'Nettoyage disque' "$env:WINDIR\System32\cleanmgr.exe" }

function Invoke-OptionalFeature {
    param([string]$Name,[bool]$Enable)
    if (-not $script:IsElevated) { throw 'Droits administrateur requis.' }
    $action = if ($Enable) {'enable'} else {'disable'}
    Invoke-Process 'dism.exe' "/Online /${action}-Feature /FeatureName:$Name /All /NoRestart"
    $script:RestartRequired = $true
}

function Set-WindowsPrivacy {
    param([bool]$Enhanced)
    Export-RegistryKey 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'Privacy-Telemetry'
    Set-RegistryValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' $(if ($Enhanced){1}else{3}) 'DWord' -ActionName 'Privacy-Telemetry'
    Set-RegistryValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' 'AllowTelemetry' $(if ($Enhanced){1}else{3}) 'DWord'
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' $(if ($Enhanced){0}else{1}) 'DWord'
    Set-RegistryValue 'HKCU:\Software\Microsoft\Input' 'TIPC' $(if ($Enhanced){0}else{1}) 'DWord'
}

function Set-GameMode {
    param([bool]$Enable)
    $value = if ($Enable) {1} else {0}
    Set-RegistryValue 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' $value 'DWord' -CreateRestore -ActionName 'GameMode'
    Set-RegistryValue 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' $value 'DWord'
}

function Set-VisualEffects {
    param([bool]$Performance)
    $value = if ($Performance) {2} else {3}
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' $value 'DWord' -CreateRestore -ActionName 'VisualEffects'
}

function Set-BackgroundApps {
    param([bool]$Allow)
    $value = if ($Allow) {1} else {0}
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' $(if ($Allow){0}else{1}) 'DWord' -CreateRestore -ActionName 'BackgroundApps'
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BackgroundAppGlobalToggle' $value 'DWord'
}

function Set-UltimatePerformance {
    param([bool]$Enable)
    if ($Enable) {
        $plan = powercfg /duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61
        if ($LASTEXITCODE -ne 0 -or -not $plan) { throw 'Plan Ultimate Performance indisponible sur ce matériel/édition.' }
        $guid = (($plan -split '\s+' | Where-Object { $_ -match '^[0-9a-f]{8}-[0-9a-f-]+$' } | Select-Object -First 1).Trim())
        Invoke-Process 'powercfg.exe' "/S $guid"
        Write-OnexLog "Ultimate Performance activé: $guid" 'SUCCESS'
    } else {
        Invoke-Process 'powercfg.exe' '/S SCHEME_BALANCED'
    }
}

function Invoke-EssentialTweaks {
    if (-not (Confirm-OnexAction 'Tweaks essentiels' 'Créer un point de restauration et appliquer les optimisations essentielles réversibles ?')) { return }
    New-OnexRestorePoint 'OnexTool - Essential Tweaks' | Out-Null
    Set-GameMode -Enable $true
    Set-VisualEffects -Performance $true
    Set-RegistryValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA' 1 'DWord' -CreateRestore -ActionName 'EssentialTweaks'
    Invoke-Process 'powercfg.exe' '/S SCHEME_BALANCED'
}

function Invoke-AdvancedTweaks {
    if (-not (Confirm-OnexAction 'Tweaks avancés' 'Ces modifications avancées peuvent affecter les applications. Elles ne désactivent pas Defender ou les services essentiels. Continuer ?')) { return }
    New-OnexRestorePoint 'OnexTool - Advanced Tweaks' | Out-Null
    Set-WindowsPrivacy -Enhanced $true
    Set-BackgroundApps -Allow $false
    Set-RegistryValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' 1 'DWord' -CreateRestore -ActionName 'AdvancedTweaks'
}

function Invoke-RestoreDefaults {
    if (-not (Confirm-OnexAction 'Restaurer les défauts' 'Restaurer les paramètres OnexTool pour Game Mode, effets visuels, confidentialité et applications en arrière-plan ?')) { return }
    Set-GameMode -Enable $true
    Set-VisualEffects -Performance $false
    Set-BackgroundApps -Allow $true
    Set-WindowsPrivacy -Enhanced $false
    Invoke-Process 'powercfg.exe' '/S SCHEME_BALANCED'
}

function Invoke-Debloat {
    $default = @(
        'Microsoft.BingNews','Microsoft.GamingApp','Microsoft.GetHelp','Microsoft.Getstarted',
        'Microsoft.Microsoft3DViewer','Microsoft.MicrosoftOfficeHub','Microsoft.MicrosoftSolitaireCollection',
        'Microsoft.MixedReality.Portal','Microsoft.Office.OneNote','Microsoft.People','Microsoft.PowerAutomateDesktop',
        'Microsoft.Todos','Microsoft.WindowsFeedbackHub','Microsoft.WindowsMaps','Microsoft.Xbox.TCUI',
        'Microsoft.XboxApp','Microsoft.XboxGameOverlay','Microsoft.XboxGamingOverlay','Microsoft.XboxIdentityProvider',
        'Microsoft.XboxSpeechToTextOverlay','Microsoft.ZuneMusic','Microsoft.ZuneVideo'
    )
    if (-not (Confirm-OnexAction 'Suppression des applications préinstallées' "Supprimer les applications préinstallées sans rapport avec Windows Defender ou le système ?`n`nLa liste couvre $($default.Count) applications courantes.")) { return }
    New-OnexRestorePoint 'OnexTool - Debloat' | Out-Null
    foreach ($app in $default) {
        $packages = Get-AppxPackage -Name $app -AllUsers -ErrorAction SilentlyContinue
        foreach ($package in $packages) {
            try {
                Remove-AppxPackage -Package $package.PackageFullName -AllUsers -ErrorAction Stop
                Write-OnexLog "Application supprimée: $app" 'SUCCESS'
            } catch {
                Write-OnexLog "Application non supprimée: $app - $($_.Exception.Message)" 'WARNING'
            }
        }
    }
}

function Invoke-TaskSchedulerOptimization {
    Export-RegistryKey 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule' 'Task-Scheduler'
    Invoke-Process 'schtasks.exe' '/Query /FO CSV /NH'
    Write-OnexLog 'Diagnostic des tâches planifiées terminé. Aucune tâche critique n''a été désactivée.' 'SUCCESS'
}

function Invoke-ServiceAudit {
    $names = 'wuauserv','BITS','wscsvc','WinDefend','vgc','vgk','NlaSvc','Dnscache','Dhcp','LanmanServer'
    foreach ($name in $names) {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($service) { Write-OnexLog "$name : $($service.Status) ($($service.StartType))" 'INFO' }
    }
}

function Invoke-MissingDllDiagnostic {
    $known = @(
        "$env:WINDIR\System32\mfplat.dll",
        "$env:WINDIR\System32\mfreadwrite.dll",
        "$env:WINDIR\System32\d3d11.dll",
        "$env:WINDIR\System32\d3dcompiler_47.dll",
        "$env:WINDIR\System32\xinput1_3.dll"
    )
    foreach ($dll in $known) {
        if (Test-Path $dll) { Write-OnexLog "DLL présente: $dll" 'SUCCESS' } else { Write-OnexLog "DLL absente: $dll" 'WARNING' }
    }
}

function Invoke-MediaFoundationDiagnostic {
    $edition = (Get-CimInstance Win32_OperatingSystem).Caption
    $features = Get-WindowsOptionalFeature -Online -FeatureName 'MediaPlayback','WindowsMediaPlayer','MediaFoundation' -ErrorAction SilentlyContinue
    foreach ($feature in $features) { Write-OnexLog "$($feature.FeatureName): $($feature.State)" 'INFO' }
    foreach ($dll in "$env:WINDIR\System32\mfplat.dll","$env:WINDIR\System32\mfreadwrite.dll") {
        if (Test-Path $dll) { Write-OnexLog "Présent: $dll" 'SUCCESS' } else { Write-OnexLog "Absent: $dll" 'WARNING' }
    }
    if ($edition -match '\bN\b') { Write-OnexLog 'Édition Windows N détectée: Media Feature Pack peut être requis.' 'WARNING' }
}

function Invoke-MediaFeaturePack {
    Start-Process 'ms-settings:appsfeatures-app'
    Write-OnexLog 'Microsoft Store / Paramètres ouverts pour Media Feature Pack. L''installation dépend de l''édition exacte.' 'INFO'
}

function Invoke-DotNetFramework35 { Invoke-OptionalFeature 'NetFx3' $true }
function Invoke-DotNetDiagnostic {
    $dotnet4 = Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
    if ($dotnet4) {
        $release = (Get-ItemProperty $dotnet4.PSPath).Release
        Write-OnexLog ".NET Framework 4.x Release=$release" 'SUCCESS'
    } else { Write-OnexLog '.NET Framework 4.x introuvable.' 'WARNING' }
}

function Invoke-VcRedistInstall {
    if (-not (Test-CommandAvailable 'winget')) { throw 'WinGet n''est pas disponible.' }
    Invoke-Process 'winget.exe' 'install --id Microsoft.VCRedist.2015+.x64 --exact --source winget --accept-package-agreements --accept-source-agreements'
    Invoke-Process 'winget.exe' 'install --id Microsoft.VCRedist.2015+.x86 --exact --source winget --accept-package-agreements --accept-source-agreements'
}

function Invoke-VcRedistDiagnostic {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64',
        'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x86',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x64',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86'
    )
    foreach ($path in $paths) {
        $item = Get-ItemProperty $path -ErrorAction SilentlyContinue
        if ($item) {
            Write-OnexLog "$path : $($item.Version) / Installé=$($item.Installed)" 'SUCCESS'
        } else {
            Write-OnexLog "Runtime Visual C++ absent ou non détecté: $path" 'WARNING'
        }
    }
}

function Invoke-DirectXInstall {
    if (-not (Test-CommandAvailable 'winget')) { throw 'WinGet n''est pas disponible.' }
    Invoke-Process 'winget.exe' 'install --id Microsoft.DirectX --exact --source winget --accept-package-agreements --accept-source-agreements'
}

function Invoke-DirectXDiagnostic {
    Invoke-Process 'dxdiag.exe' '/t' -UseShellExecute
    Invoke-Process 'powershell.exe' '-NoProfile -Command "Get-CimInstance Win32_VideoController | Format-Table Name,DriverVersion,DriverDate,Status -AutoSize"'
}

function Invoke-GraphicsDriverDiagnostic {
    Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object {
        Write-OnexLog "$($_.Name) | $($_.DriverVersion) | $($_.Status)" 'INFO'
    }
    Invoke-Process 'devmgmt.msc' '' -UseShellExecute
}

function Invoke-VanguardDiagnostic {
    $services = Get-Service -Name vgc,vgk -ErrorAction SilentlyContinue
    foreach ($service in $services) { Write-OnexLog "$($service.Name): $($service.Status) / $($service.StartType)" 'INFO' }
    $vgk = Get-CimInstance Win32_SystemDriver | Where-Object { $_.Name -match '^vgk$' }
    if ($vgk) { Write-OnexLog "Pilote vgk détecté: $($vgk.State)" 'SUCCESS' } else { Write-OnexLog 'Pilote vgk non détecté.' 'WARNING' }
    $tpm = Get-TpmStatus
    $secure = Get-SecureBootStatus
    $bios = Get-BiosType
    Write-OnexLog "Vanguard: TPM=$tpm, SecureBoot=$secure, BIOS=$bios" 'INFO'
}

function Invoke-VanguardRepairAssistant {
    if (-not (Confirm-OnexAction 'Assistant Vanguard' 'L''assistant vérifiera les composants Riot/Vanguard et ouvrira uniquement les outils officiels. Il ne contournera aucune protection. Continuer ?')) { return }
    Invoke-VanguardDiagnostic
    $riotPaths = @(
        "$env:ProgramFiles\Riot Vanguard",
        "${env:ProgramFiles(x86)}\Riot Vanguard",
        "$env:LOCALAPPDATA\Riot Games",
        "$env:PUBLIC\Documents\Riot Games"
    )
    foreach ($path in $riotPaths) {
        if ($path -and (Test-Path $path)) { Write-OnexLog "Riot/Vanguard présent: $path" 'SUCCESS' }
    }
    Start-Process 'ms-settings:appsfeatures'
}

function Invoke-Van9001 { Invoke-VanguardDiagnostic; Write-OnexLog 'VAN 9001: vérifier TPM 2.0, Secure Boot et BIOS UEFI.' 'WARNING' }
function Invoke-Van9003 { Invoke-VanguardDiagnostic; Write-OnexLog 'VAN 9003: vérifier les pilotes Vanguard, Secure Boot et l''intégrité du démarrage.' 'WARNING' }
function Invoke-Van1067 { Invoke-VanguardDiagnostic; Write-OnexLog 'VAN 1067: vérifier les services Riot, vgc, vgk et les conflits de virtualisation.' 'WARNING' }
function Invoke-RiotServicesDiagnostic {
    $names = 'vgc','vgk','RiotClientService'
    foreach ($name in $names) {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($service) { Write-OnexLog "$name=$($service.Status)" 'INFO' } else { Write-OnexLog "Service absent: $name" 'WARNING' }
    }
}

function Invoke-GameDependenciesDiagnostic {
    Invoke-MissingDllDiagnostic
    Invoke-DirectXDiagnostic
    Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64','HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x86','HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x64','HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\x86' -ErrorAction SilentlyContinue |
        ForEach-Object { Write-OnexLog "Visual C++ runtime: $($_.PSPath) / $($_.Installed)" 'INFO' }
}

function Invoke-WingetInstall {
    param([string]$Id)
    if (-not (Test-CommandAvailable 'winget')) { throw 'WinGet n''est pas disponible.' }
    Invoke-Process 'winget.exe' "install --id $Id --exact --source winget --accept-package-agreements --accept-source-agreements"
}

function Invoke-WingetInstalled { Invoke-Process 'winget.exe' 'list --source winget' }
function Invoke-WingetUpdates { Invoke-Process 'winget.exe' 'upgrade --include-unknown' }
function Invoke-WingetUpgradeAll { Invoke-Process 'winget.exe' 'upgrade --all --accept-package-agreements --accept-source-agreements --include-unknown' }

function Invoke-WingetUninstall {
    param([string]$Id)
    if (-not $Id) { throw 'Saisissez un identifiant WinGet.' }
    if (-not (Confirm-OnexAction 'Désinstaller une application' "Désinstaller $Id avec WinGet ?")) { return }
    Invoke-Process 'winget.exe' "uninstall --id $Id --exact --source winget --accept-source-agreements"
}

function Invoke-WingetSearch {
    param([string]$Query)
    if (-not $Query) { throw 'Saisissez un terme de recherche.' }
    Invoke-Process 'winget.exe' "search `"$Query`""
}

function Invoke-WindowsUpdateCheck { Invoke-Process 'usoClient.exe' 'StartInteractiveScan' -UseShellExecute }
function Invoke-WindowsUpdateResetDefaults {
    Set-RegistryValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoUpdate' 0 'DWord' -CreateRestore -ActionName 'WindowsUpdateDefaults'
    Set-RegistryValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'AUOptions' 4 'DWord'
    Write-OnexLog 'Windows Update restauré sur les mises à jour automatiques sécurisées.' 'SUCCESS'
}

function Invoke-SystemEventDiagnostic {
    $events = Get-WinEvent -FilterHashtable @{LogName='System';Level=1,2;StartTime=(Get-Date).AddDays(-7)} -MaxEvents 100 -ErrorAction SilentlyContinue
    foreach ($event in $events) { Write-OnexLog "$($event.TimeCreated) [$($event.Id)] $($event.LevelDisplayName) $($event.ProviderName): $($event.Message -replace '\s+',' ')" 'WARNING' }
    if (-not $events) { Write-OnexLog 'Aucune erreur critique système détectée dans les 7 derniers jours.' 'SUCCESS' }
}

function Invoke-WingetUiSearch {
    $form = New-Object System.Windows.Forms.Form
    $form.Text='OnexTool - Recherche WinGet'
    $form.Size=New-Object System.Drawing.Size(500,180)
    $form.StartPosition='CenterScreen'
    $form.BackColor=$script:MainColor
    $form.ForeColor=[Drawing.Color]::White
    $form.FormBorderStyle='FixedDialog'
    $form.MaximizeBox=$false
    $textbox=New-Object System.Windows.Forms.TextBox
    $textbox.Location=New-Object System.Drawing.Point(20,35)
    $textbox.Width=440
    $textbox.Font=$script:FontNormal
    $button=New-Object System.Windows.Forms.Button
    $button.Text='Rechercher'
    $button.Location=New-Object System.Drawing.Point(20,75)
    $button.Size=New-Object System.Drawing.Size(440,40)
    $button.BackColor=$script:AccentColor
    $button.ForeColor=[Drawing.Color]::White
    $button.FlatStyle='Flat'
    $button.Add_Click({ Invoke-OnexAction { Invoke-WingetSearch $textbox.Text } 'Recherche WinGet' })
    $form.Controls.Add($textbox); $form.Controls.Add($button)
    $form.ShowDialog() | Out-Null
}

function Invoke-WingetUiUninstall {
    $form = New-Object System.Windows.Forms.Form
    $form.Text='OnexTool - Désinstaller avec WinGet'
    $form.Size=New-Object System.Drawing.Size(500,180)
    $form.StartPosition='CenterScreen'
    $form.BackColor=$script:MainColor
    $form.ForeColor=[Drawing.Color]::White
    $form.FormBorderStyle='FixedDialog'
    $form.MaximizeBox=$false
    $textbox=New-Object System.Windows.Forms.TextBox
    $textbox.Location=New-Object System.Drawing.Point(20,35)
    $textbox.Width=440
    $textbox.Font=$script:FontNormal
    $textbox.Text='Microsoft.'
    $button=New-Object System.Windows.Forms.Button
    $button.Text='Désinstaller'
    $button.Location=New-Object System.Drawing.Point(20,75)
    $button.Size=New-Object System.Drawing.Size(440,40)
    $button.BackColor=$script:AccentColor
    $button.ForeColor=[Drawing.Color]::White
    $button.FlatStyle='Flat'
    $button.Add_Click({ Invoke-OnexAction { Invoke-WingetUninstall $textbox.Text } 'Désinstallation WinGet' })
    $form.Controls.Add($textbox); $form.Controls.Add($button)
    $form.ShowDialog() | Out-Null
}

$script:AppUrl = 'https://raw.githubusercontent.com/Onnex240/OnexTool/main/win.ps1'
if (-not $script:IsElevated) {
    $choice = [System.Windows.Forms.MessageBox]::Show(
        'OnexTool nécessite les droits administrateur pour les réparations et optimisations. Relancer avec élévation ?',
        'Privilèges administrateur',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    )
    if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) {
        $target = $MyInvocation.PSCommandPath
        if (-not $target) {
            $target = Join-Path $env:TEMP 'OnexTool-win.ps1'
            try {
                Invoke-WebRequest -Uri $script:AppUrl -OutFile $target -UseBasicParsing
            } catch {
                [System.Windows.Forms.MessageBox]::Show('Impossible de télécharger le script pour l''élévation.', 'OnexTool', 'OK', 'Error') | Out-Null
                exit
            }
        }
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$target`""
        exit
    }
}

$script:MainColor = [System.Drawing.Color]::FromArgb(18,24,33)
$script:PanelColor = [System.Drawing.Color]::FromArgb(28,36,48)
$script:CardColor = [System.Drawing.Color]::FromArgb(35,45,60)
$script:AccentColor = [System.Drawing.Color]::FromArgb(0,137,255)
$script:TextColor = [System.Drawing.Color]::FromArgb(238,243,248)
$script:MutedColor = [System.Drawing.Color]::FromArgb(165,177,193)
$script:FontTitle = New-Object System.Drawing.Font('Segoe UI',17,[System.Drawing.FontStyle]::Bold)
$script:FontHeader = New-Object System.Drawing.Font('Segoe UI',12,[System.Drawing.FontStyle]::Bold)
$script:FontNormal = New-Object System.Drawing.Font('Segoe UI',9)

$script:Form = New-Object System.Windows.Forms.Form
$script:Form.Text = 'ONEXTOOL - Windows Utility Toolkit'
$script:Form.Size = New-Object System.Drawing.Size(1180,760)
$script:Form.MinimumSize = New-Object System.Drawing.Size(960,620)
$script:Form.StartPosition = 'CenterScreen'
$script:Form.BackColor = $script:MainColor
$script:Form.ForeColor = $script:TextColor
$script:Form.Font = $script:FontNormal

$sidebar = New-Object System.Windows.Forms.Panel
$sidebar.Dock = 'Left'
$sidebar.Width = 210
$sidebar.BackColor = [System.Drawing.Color]::FromArgb(13,18,26)

$brand = New-Object System.Windows.Forms.Label
$brand.Text = "ONEXTOOL"
$brand.Location = New-Object System.Drawing.Point(18,18)
$brand.Size = New-Object System.Drawing.Size(180,32)
$brand.Font = $script:FontTitle
$brand.ForeColor = [System.Drawing.Color]::FromArgb(80,170,255)

$subtitle = New-Object System.Windows.Forms.Label
$subtitle.Text = "WINDOWS UTILITY TOOLKIT"
$subtitle.Location = New-Object System.Drawing.Point(20,52)
$subtitle.Size = New-Object System.Drawing.Size(180,20)
$subtitle.Font = New-Object System.Drawing.Font('Segoe UI',8,[System.Drawing.FontStyle]::Bold)
$subtitle.ForeColor = $script:MutedColor

$script:Content = New-Object System.Windows.Forms.Panel
$script:Content.Location = New-Object System.Drawing.Point(210,0)
$script:Content.Dock = 'Fill'
$script:Content.BackColor = $script:MainColor
$script:Content.Padding = New-Object System.Windows.Forms.Padding(20)

$script:ActivityLog = New-Object System.Windows.Forms.RichTextBox
$script:ActivityLog.Dock = 'Bottom'
$script:ActivityLog.Height = 150
$script:ActivityLog.BackColor = [System.Drawing.Color]::FromArgb(10,14,20)
$script:ActivityLog.ForeColor = [System.Drawing.Color]::FromArgb(210,220,230)
$script:ActivityLog.Font = New-Object System.Drawing.Font('Consolas',9)
$script:ActivityLog.ReadOnly = $true
$script:ActivityLog.BorderStyle = 'None'

$script:StatusBar = New-Object System.Windows.Forms.Panel
$script:StatusBar.Dock = 'Bottom'
$script:StatusBar.Height = 48
$script:StatusBar.BackColor = [System.Drawing.Color]::FromArgb(22,29,39)

$script:StatusLabel = New-Object System.Windows.Forms.Label
$script:StatusLabel.AutoSize = $false
$script:StatusLabel.Location = New-Object System.Drawing.Point(210,11)
$script:StatusLabel.Size = New-Object System.Drawing.Size(470,24)
$script:StatusLabel.ForeColor = $script:MutedColor
$script:StatusLabel.Text = 'Prêt'

$script:ProgressBar = New-Object System.Windows.Forms.ProgressBar
$script:ProgressBar.Location = New-Object System.Drawing.Point(690,12)
$script:ProgressBar.Size = New-Object System.Drawing.Size(260,20)
$script:ProgressBar.Style = 'Continuous'
$script:ProgressBar.Value = 100

$adminLabel = New-Object System.Windows.Forms.Label
$adminLabel.Location = New-Object System.Drawing.Point(970,11)
$adminLabel.Size = New-Object System.Drawing.Size(190,24)
$adminLabel.TextAlign = 'MiddleRight'
$adminLabel.Text = if ($script:IsElevated) {'ADMINISTRATEUR'} else {'MODE LIMITÉ'}
$adminLabel.ForeColor = if ($script:IsElevated) {[Drawing.Color]::FromArgb(70,210,130)} else {[Drawing.Color]::Orange}

$script:StatusBar.Controls.AddRange(@($script:StatusLabel,$script:ProgressBar,$adminLabel))
$sidebar.Controls.Add($brand)
$sidebar.Controls.Add($subtitle)
$script:Form.Controls.Add($sidebar)
$script:Form.Controls.Add($script:Content)
$script:Form.Controls.Add($script:ActivityLog)
$script:Form.Controls.Add($script:StatusBar)
$script:Content.SendToBack()

function New-OnexButton {
    param([string]$Text,[scriptblock]$Action,[System.Drawing.Point]$Location,[System.Drawing.Size]$Size,[switch]$Primary,[switch]$Sensitive)
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.Location = $Location
    $button.Size = $Size
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderSize = 0
    $button.BackColor = if ($Primary) {$script:AccentColor} else {$script:CardColor}
    $button.ForeColor = $script:TextColor
    $button.Font = $script:FontNormal
    $button.Cursor = [System.Windows.Forms.Cursors]::Hand
    $button.Add_Click({ Invoke-OnexAction $Action $Text -Sensitive:$Sensitive })
    return $button
}

function New-PagePanel {
    param([string]$Title,[string]$Subtitle='')
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Dock = 'Fill'
    $panel.BackColor = $script:MainColor
    $panel.AutoScroll = $true
    $titleLabel = New-Object System.Windows.Forms.Label
    $titleLabel.Text = $Title
    $titleLabel.Location = New-Object System.Drawing.Point(8,8)
    $titleLabel.Size = New-Object System.Drawing.Size(800,38)
    $titleLabel.Font = $script:FontTitle
    $titleLabel.ForeColor = $script:TextColor
    $panel.Controls.Add($titleLabel)
    if ($Subtitle) {
        $subLabel = New-Object System.Windows.Forms.Label
        $subLabel.Text = $Subtitle
        $subLabel.Location = New-Object System.Drawing.Point(10,48)
        $subLabel.Size = New-Object System.Drawing.Size(850,24)
        $subLabel.ForeColor = $script:MutedColor
        $panel.Controls.Add($subLabel)
    }
    return $panel
}

function Add-ActionGrid {
    param([System.Windows.Forms.Panel]$Panel,[array]$Actions,[int]$StartY=80)
    $x=10;$y=$StartY;$w=250;$h=64;$col=0
    foreach ($item in $Actions) {
        $primary = if ($item.ContainsKey('Primary')) { [bool]$item['Primary'] } else { $false }
        $sensitive = if ($item.ContainsKey('Sensitive')) { [bool]$item['Sensitive'] } else { $false }
        $button = New-OnexButton -Text $item.Name -Action $item.Action -Location (New-Object System.Drawing.Point($x,$y)) -Size (New-Object System.Drawing.Size($w,$h)) -Primary:$primary -Sensitive:$sensitive
        $Panel.Controls.Add($button)
        $col++
        if ($col -ge 3) { $col=0;$x=10;$y=$y+$h+10 } else { $x=$x+$w+12 }
    }
}

$script:Pages = @{}

function Show-OnexPage {
    param([string]$Name)
    foreach ($control in @($script:Content.Controls)) { $script:Content.Controls.Remove($control) }
    if ($script:Pages.ContainsKey($Name)) {
        $script:Content.Controls.Add($script:Pages[$Name])
    }
}

$dashboard = New-PagePanel 'Dashboard' 'One Tool. One Windows. Better Performance.'
$script:SummaryCards = @{}
$cardItems = @(
    @('Windows','Windows'),
    @('Build','Build'),
    @('CPU','CPU'),
    @('RAM','RAM'),
    @('GPU','GPU'),
    @('Disk','Disk'),
    @('BIOS','BIOS'),
    @('TPM','TPM'),
    @('Secure Boot','SecureBoot'),
    @('Windows Update','WindowsUpdate')
)
$x=10;$y=80
foreach ($cardItem in $cardItems) {
    $card=New-Object System.Windows.Forms.Panel
    $card.Location=New-Object System.Drawing.Point($x,$y)
    $card.Size=New-Object System.Drawing.Size(180,92)
    $card.BackColor=$script:CardColor
    $labelTitle=New-Object System.Windows.Forms.Label
    $labelTitle.Text=$cardItem[0]
    $labelTitle.Location=New-Object System.Drawing.Point(10,8)
    $labelTitle.Size=New-Object System.Drawing.Size(160,20)
    $labelTitle.ForeColor=$script:MutedColor
    $labelValue=New-Object System.Windows.Forms.Label
    $labelValue.Name='Value'
    $labelValue.Text='Lecture...'
    $labelValue.Location=New-Object System.Drawing.Point(10,34)
    $labelValue.Size=New-Object System.Drawing.Size(160,48)
    $labelValue.ForeColor=$script:TextColor
    $labelValue.Font=New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
    $card.Controls.AddRange(@($labelTitle,$labelValue))
    $dashboard.Controls.Add($card)
    $script:SummaryCards[$cardItem[1]]=$labelValue
    $x=$x+190
    if ($x -gt 780) { $x=10;$y=$y+102 }
}
$dashActions=@(
    @{Name='Réparation système';Action={ Invoke-DismScanHealth; Invoke-SfcRepair };Primary=$true},
    @{Name='Nettoyer le système';Action={ Invoke-TempCleanup };Sensitive=$true},
    @{Name='Diagnostic gaming';Action={ Invoke-DirectXDiagnostic; Invoke-GraphicsDriverDiagnostic }},
    @{Name='Mises à jour';Action={ Invoke-WindowsUpdateCheck }},
    @{Name='Applications';Action={ Invoke-WingetInstalled }},
    @{Name='Ouvrir les journaux';Action={ Invoke-Item $script:LogFile }}
)
Add-ActionGrid $dashboard $dashActions 300
$script:Pages['Dashboard']=$dashboard

$tweaks=New-PagePanel 'Tweaks / Debloat' 'Essential Tweaks sont réversibles; Advanced Tweaks nécessite une confirmation.'
Add-ActionGrid $tweaks @(
    @{Name='Essential Tweaks';Action={ Invoke-EssentialTweaks };Primary=$true;Sensitive=$true},
    @{Name='Advanced Tweaks';Action={ Invoke-AdvancedTweaks };Sensitive=$true},
    @{Name='Restaurer les défauts';Action={ Invoke-RestoreDefaults };Sensitive=$true},
    @{Name='Supprimer les bloatwares';Action={ Invoke-Debloat };Sensitive=$true},
    @{Name='Nettoyer temporaire/cache';Action={ Invoke-TempCleanup };Sensitive=$true},
    @{Name='Game Mode: Activer';Action={ Set-GameMode $true };Sensitive=$true},
    @{Name='Game Mode: Désactiver';Action={ Set-GameMode $false };Sensitive=$true},
    @{Name='Effets: Performance';Action={ Set-VisualEffects $true };Sensitive=$true},
    @{Name='Effets: Par défaut';Action={ Set-VisualEffects $false };Sensitive=$true},
    @{Name='Arrière-plan: Autoriser';Action={ Set-BackgroundApps $true };Sensitive=$true},
    @{Name='Arrière-plan: Bloquer';Action={ Set-BackgroundApps $false };Sensitive=$true},
    @{Name='Confidentialité renforcée';Action={ Set-WindowsPrivacy $true };Sensitive=$true},
    @{Name='Télémétrie limitée';Action={ Set-WindowsPrivacy $true };Sensitive=$true},
    @{Name='Tâches planifiées: Diagnostic';Action={ Invoke-TaskSchedulerOptimization }},
    @{Name='Gérer les services';Action={ Invoke-ServiceAudit }},
    @{Name='Ultimate Performance';Action={ Set-UltimatePerformance $true };Sensitive=$true},
    @{Name='Plan équilibré';Action={ Set-UltimatePerformance $false };Sensitive=$true},
    @{Name='Gestionnaire au démarrage';Action={ Invoke-StartupManager }}
) 80
$script:Pages['Tweaks']=$tweaks

$repair=New-PagePanel 'Windows Repair' 'Réparations Windows officielles et diagnostics système.'
Add-ActionGrid $repair @(
    @{Name='SFC /scannow';Action={ Invoke-SfcRepair };Sensitive=$true},
    @{Name='DISM RestoreHealth';Action={ Invoke-DismRestoreHealth };Sensitive=$true},
    @{Name='DISM ScanHealth';Action={ Invoke-DismScanHealth }},
    @{Name='DISM CheckHealth';Action={ Invoke-DismCheckHealth }},
    @{Name='Vérifier le disque C:';Action={ Invoke-DiskCheck 'C:' };Sensitive=$true},
    @{Name='Réinitialiser Windows Update';Action={ Invoke-WindowsUpdateReset };Sensitive=$true},
    @{Name='Réparer Microsoft Store';Action={ Invoke-StoreRepair };Sensitive=$true},
    @{Name='Réinitialiser le réseau';Action={ Invoke-NetworkReset };Sensitive=$true},
    @{Name='Winsock reset';Action={ Invoke-WinsockReset };Sensitive=$true},
    @{Name='Vider le DNS';Action={ Invoke-DnsFlush }},
    @{Name='Vérifier les services';Action={ Invoke-ServiceAudit }},
    @{Name='Diagnostic erreurs système';Action={ Invoke-SystemEventDiagnostic }},
    @{Name='Diagnostic DLL';Action={ Invoke-MissingDllDiagnostic }},
    @{Name='Installer NetFx 3.5';Action={ Invoke-DotNetFramework35 };Sensitive=$true},
    @{Name='Diagnostiquer .NET 4.x';Action={ Invoke-DotNetDiagnostic }},
    @{Name='Installer VC++ Redistributables';Action={ Invoke-VcRedistInstall };Sensitive=$true},
    @{Name='Installer DirectX Runtime';Action={ Invoke-DirectXInstall };Sensitive=$true},
    @{Name='Diagnostiquer Media Foundation';Action={ Invoke-MediaFoundationDiagnostic }},
    @{Name='Installer Media Feature Pack';Action={ Invoke-MediaFeaturePack };Sensitive=$true},
    @{Name='Réparer composants multimédias';Action={ Invoke-MediaFoundationDiagnostic; Invoke-DismRestoreHealth };Sensitive=$true}
) 80
$script:Pages['Repair']=$repair

$gaming=New-PagePanel 'Gaming Repair' 'Diagnostics DirectX, pilotes, dépendances et caches.'
Add-ActionGrid $gaming @(
    @{Name='Diagnostic DirectX';Action={ Invoke-DirectXDiagnostic }},
    @{Name='Diagnostic Visual C++';Action={ Invoke-VcRedistDiagnostic }},
    @{Name='Diagnostic pilotes GPU';Action={ Invoke-GraphicsDriverDiagnostic }},
    @{Name='Composants multimédias';Action={ Invoke-MediaFoundationDiagnostic }},
    @{Name='Services Windows';Action={ Invoke-ServiceAudit }},
    @{Name='Diagnostic réseau';Action={ Invoke-NetworkDiagnostic }},
    @{Name='Dépendances de jeux';Action={ Invoke-GameDependenciesDiagnostic }},
    @{Name='Nettoyer caches shaders';Action={ Invoke-ShaderCleanup };Sensitive=$true},
    @{Name='Vérifier les DLL';Action={ Invoke-MissingDllDiagnostic }},
    @{Name='VAN 9001';Action={ Invoke-Van9001 }},
    @{Name='VAN 9003';Action={ Invoke-Van9003 }},
    @{Name='VAN 1067';Action={ Invoke-Van1067 }},
    @{Name='Diagnostic Vanguard';Action={ Invoke-VanguardDiagnostic }},
    @{Name='Vérifier vgc';Action={ Get-Service vgc -ErrorAction SilentlyContinue | Format-List *; Invoke-ServiceAudit }},
    @{Name='Vérifier pilote vgk';Action={ Invoke-VanguardDiagnostic }},
    @{Name='TPM 2.0';Action={ Write-OnexLog (Get-TpmStatus) 'INFO' }},
    @{Name='Secure Boot';Action={ Write-OnexLog (Get-SecureBootStatus) 'INFO' }},
    @{Name='Mode BIOS / UEFI';Action={ Write-OnexLog (Get-BiosType) 'INFO' }},
    @{Name='Services Riot';Action={ Invoke-RiotServicesDiagnostic }},
    @{Name='Assistant Vanguard';Action={ Invoke-VanguardRepairAssistant };Sensitive=$true}
) 80
$script:Pages['Gaming']=$gaming

$install=New-PagePanel 'Install' 'WinGet pour les applications officielles. Sélectionnez une application ou effectuez une mise à jour.'
Add-ActionGrid $install @(
    @{Name='Google Chrome';Action={ Invoke-WingetInstall 'Google.Chrome' };Sensitive=$true},
    @{Name='Firefox';Action={ Invoke-WingetInstall 'Mozilla.Firefox' };Sensitive=$true},
    @{Name='Brave';Action={ Invoke-WingetInstall 'Brave.Brave' };Sensitive=$true},
    @{Name='Discord';Action={ Invoke-WingetInstall 'Discord.Discord' };Sensitive=$true},
    @{Name='Steam';Action={ Invoke-WingetInstall 'Valve.Steam' };Sensitive=$true},
    @{Name='Epic Games';Action={ Invoke-WingetInstall 'EpicGames.EpicGamesLauncher' };Sensitive=$true},
    @{Name='Riot Client';Action={ Invoke-WingetInstall 'RiotGames.LeagueOfLegends.EUW' };Sensitive=$true},
    @{Name='7-Zip';Action={ Invoke-WingetInstall '7zip.7zip' };Sensitive=$true},
    @{Name='VLC';Action={ Invoke-WingetInstall 'VideoLAN.VLC' };Sensitive=$true},
    @{Name='OBS Studio';Action={ Invoke-WingetInstall 'OBSProject.OBSStudio' };Sensitive=$true},
    @{Name='Visual Studio Code';Action={ Invoke-WingetInstall 'Microsoft.VisualStudioCode' };Sensitive=$true},
    @{Name='Spotify';Action={ Invoke-WingetInstall 'Spotify.Spotify' };Sensitive=$true},
    @{Name='Rechercher';Action={ Invoke-WingetUiSearch }},
    @{Name='Désinstaller';Action={ Invoke-WingetUiUninstall }},
    @{Name='Applications installées';Action={ Invoke-WingetInstalled }},
    @{Name='Mettre à jour tout';Action={ Invoke-WingetUpgradeAll };Sensitive=$true},
    @{Name='Afficher les mises à jour';Action={ Invoke-WingetUpdates }},
    @{Name='VC++ Redistributables';Action={ Invoke-VcRedistInstall };Sensitive=$true},
    @{Name='DirectX Runtime';Action={ Invoke-DirectXInstall };Sensitive=$true},
    @{Name='.NET Framework 3.5';Action={ Invoke-DotNetFramework35 };Sensitive=$true},
    @{Name='Media Feature Pack';Action={ Invoke-MediaFeaturePack };Sensitive=$true}
) 80
$script:Pages['Install']=$install

$config=New-PagePanel 'Config' 'Activation des composants Windows optionnels.'
Add-ActionGrid $config @(
    @{Name='Hyper-V: Activer';Action={ Invoke-OptionalFeature 'Microsoft-Hyper-V-All' $true };Sensitive=$true},
    @{Name='Hyper-V: Désactiver';Action={ Invoke-OptionalFeature 'Microsoft-Hyper-V-All' $false };Sensitive=$true},
    @{Name='.NET 3.5';Action={ Invoke-DotNetFramework35 };Sensitive=$true},
    @{Name='Windows Sandbox';Action={ Invoke-OptionalFeature 'Containers-DisposableClientVM' $true };Sensitive=$true},
    @{Name='WSL';Action={ Invoke-OptionalFeature 'Microsoft-Windows-Subsystem-Linux' $true };Sensitive=$true},
    @{Name='DirectPlay';Action={ Invoke-OptionalFeature 'DirectPlay' $true };Sensitive=$true},
    @{Name='Windows Media Player';Action={ Invoke-OptionalFeature 'WindowsMediaPlayer' $true };Sensitive=$true},
    @{Name='OpenSSH Server';Action={ Invoke-OptionalFeature 'OpenSSH.Server~~~~0.0.1.0' $true };Sensitive=$true},
    @{Name='Fonctionnalités facultatives';Action={ Invoke-Process 'optionalfeatures.exe' '' -UseShellExecute }},
    @{Name='Legacy / DirectPlay';Action={ Invoke-Process 'optionalfeatures.exe' '' -UseShellExecute }},
    @{Name='Diagnostic .NET';Action={ Invoke-DotNetDiagnostic }},
    @{Name='Media Foundation';Action={ Invoke-MediaFoundationDiagnostic }}
) 80
$script:Pages['Config']=$config

$updates=New-PagePanel 'Updates' 'Gestion de Windows Update et WinGet.'
Add-ActionGrid $updates @(
    @{Name='Ouvrir Windows Update';Action={ Invoke-Process 'ms-settings:windowsupdate' '' -UseShellExecute }},
    @{Name='Vérifier les mises à jour';Action={ Invoke-WindowsUpdateCheck }},
    @{Name='Afficher les mises à jour WinGet';Action={ Invoke-WingetUpdates }},
    @{Name='Tout mettre à jour';Action={ Invoke-WingetUpgradeAll };Sensitive=$true},
    @{Name='Afficher la version';Action={ Get-CimInstance Win32_OperatingSystem | Format-List Caption,Version,BuildNumber | Out-String }},
    @{Name='Réinitialiser Windows Update';Action={ Invoke-WindowsUpdateReset };Sensitive=$true},
    @{Name='Restaurer les valeurs par défaut';Action={ Invoke-WindowsUpdateResetDefaults };Sensitive=$true}
) 80
$script:Pages['Updates']=$updates

$tools=New-PagePanel 'Tools' 'Outils Windows natifs et diagnostics réseau.'
Add-ActionGrid $tools @(
    @{Name='Gestionnaire de périphériques';Action={ Invoke-DeviceManager }},
    @{Name='Gestionnaire des tâches';Action={ Invoke-TaskManager }},
    @{Name='Services Windows';Action={ Invoke-Services }},
    @{Name='Observateur d''événements';Action={ Invoke-EventViewer }},
    @{Name='Gestion des disques';Action={ Invoke-DiskManagement }},
    @{Name='Connexions réseau';Action={ Invoke-NetworkConnections }},
    @{Name='Gestion des pilotes';Action={ Invoke-DriverManager }},
    @{Name='Informations système';Action={ Invoke-SystemInfo }},
    @{Name='Gestionnaire au démarrage';Action={ Invoke-StartupManager }},
    @{Name='Outil DNS';Action={ Invoke-Process 'ms-settings:network-wifi' '' -UseShellExecute }},
    @{Name='Diagnostic réseau';Action={ Invoke-NetworkDiagnostic }},
    @{Name='Nettoyage disque';Action={ Invoke-CleanDisk }},
    @{Name='Afficher le journal';Action={ Invoke-Item $script:LogFile }},
    @{Name='Créer un point de restauration';Action={ New-OnexRestorePoint 'OnexTool - Point manuel' };Sensitive=$true}
) 80
$script:Pages['Tools']=$tools

function New-SideButton {
    param([string]$Text,[string]$Page,[int]$Top)
    $button=New-Object System.Windows.Forms.Button
    $button.Text=$Text
    $button.Location=New-Object System.Drawing.Point(10,$Top)
    $button.Size=New-Object System.Drawing.Size(190,42)
    $button.FlatStyle='Flat'
    $button.FlatAppearance.BorderSize=0
    $button.BackColor=[Drawing.Color]::FromArgb(13,18,26)
    $button.ForeColor=$script:MutedColor
    $button.TextAlign='MiddleLeft'
    $button.Padding=New-Object System.Windows.Forms.Padding(12,0,0,0)
    $button.Font=New-Object System.Drawing.Font('Segoe UI',10,[System.Drawing.FontStyle]::Bold)
    $button.Cursor=[System.Windows.Forms.Cursors]::Hand
    $button.Add_MouseEnter({ $this.BackColor=$script:PanelColor })
    $button.Add_MouseLeave({ $this.BackColor=[Drawing.Color]::FromArgb(13,18,26) })
    $button.Add_Click({ Show-OnexPage $Page })
    $sidebar.Controls.Add($button)
}

New-SideButton 'Dashboard' 'Dashboard' 90
New-SideButton 'Tweaks / Debloat' 'Tweaks' 136
New-SideButton 'Windows Repair' 'Repair' 182
New-SideButton 'Gaming Repair' 'Gaming' 228
New-SideButton 'Install' 'Install' 274
New-SideButton 'Config' 'Config' 320
New-SideButton 'Updates' 'Updates' 366
New-SideButton 'Tools' 'Tools' 412

$script:Form.Add_Shown({
    Show-OnexPage 'Dashboard'
    Write-OnexLog "OnexTool $script:AppVersion démarré." 'SUCCESS'
    try {
        $summary = Get-SystemSummary
        foreach ($key in $script:SummaryCards.Keys) {
            $script:SummaryCards[$key].Text = [string]$summary.$key
        }
    } catch {
        Write-OnexLog "Impossible de charger le dashboard: $($_.Exception.Message)" 'ERROR'
    }
})

$script:Form.Add_FormClosing({
    param($sender,$eventArgs)
    if ($script:ActionInProgress) {
        $eventArgs.Cancel=$true
        [System.Windows.Forms.MessageBox]::Show('Une action est encore en cours. Attendez la fin avant de fermer OnexTool.', 'OnexTool', 'OK', 'Warning') | Out-Null
    }
})

[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)
$script:Form.Add_KeyDown({
    param($sender,$eventArgs)
    if ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Escape) { $sender.Close() }
})
$script:Form.ShowDialog() | Out-Null
