#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Global:OnexConfig = [ordered]@{
    Name        = 'ONEXTOOL'
    Subtitle    = 'WINDOWS UTILITY TOOLKIT'
    Slogan      = 'One Tool. One Windows. Better Performance.'
    Version     = '2.0'
    LogDir      = Join-Path $env:ProgramData 'OnexTool\Logs'
    BackupDir   = Join-Path $env:ProgramData 'OnexTool\Backups'
    LogFile     = $null
    RebootFlags = New-Object System.Collections.Generic.List[string]
}

New-Item -Path $Global:OnexConfig.LogDir, $Global:OnexConfig.BackupDir -ItemType Directory -Force | Out-Null
$Global:OnexConfig.LogFile = Join-Path$Global:OnexConfig.LogDir ("OnexTool_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

Add-Type @"
using System;
using System.Runtime.InteropServices;

public class OnexNative {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    [DllImport("gdi32.dll", EntryPoint = "CreateRoundRectRgn")]
    public static extern IntPtr CreateRoundRectRgn(int nLeftRect, int nTopRect, int nRightRect, int nBottomRect, int nWidthEllipse, int nHeightEllipse);
}
"@

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Ensure-AdminElevation {
    if (Test-IsAdmin) { return }
    $scriptPath =$MyInvocation.PSCommandPath
    if (-not [string]::IsNullOrWhiteSpace($scriptPath) -and (Test-Path$scriptPath)) {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$scriptPath`"")
        exit
    }
    [System.Windows.Forms.MessageBox]::Show(
        "OnexTool doit etre execute en tant qu'administrateur.`nEn mode iex, ouvrez un PowerShell Admin puis relancez.",
        'Droits administrateur requis',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    ) | Out-Null
    exit
}

Ensure-AdminElevation

function Write-OnexLog {
    param(
        [string]$Message,
        [ValidateSet('INFO','OK','WARN','ERR')]$Level = 'INFO',
        [switch]$RequiresReboot
    )
    $ts = Get-Date -Format 'HH:mm:ss'
    $line = "[$ts][$Level]$Message"
    try { Add-Content -Path $Global:OnexConfig.LogFile -Value$line -Encoding UTF8 } catch {}
    if ($RequiresReboot -and (-not $Global:OnexConfig.RebootFlags.Contains($Message))) {
        $Global:OnexConfig.RebootFlags.Add($Message)
    }
    if ($Global:UI -and$Global:UI.LogBox -and (-not $Global:UI.LogBox.IsDisposed)) {$action = {
            $box =$Global:UI.LogBox
            $color = switch ($Level) {
                'OK'   { [System.Drawing.Color]::FromArgb(46, 204, 113) }
                'WARN' { [System.Drawing.Color]::FromArgb(241, 196, 15) }
                'ERR'  { [System.Drawing.Color]::FromArgb(231, 76, 60) }
                default{ [System.Drawing.Color]::FromArgb(195, 208, 224) }
            }
            $box.SelectionStart =$box.TextLength
            $box.SelectionLength = 0$box.SelectionColor = $color$box.AppendText($line + [Environment]::NewLine)$box.ScrollToCaret()
            if ($Global:UI.RebootBadge) {
                $Global:UI.RebootBadge.Visible = ($Global:OnexConfig.RebootFlags.Count -gt 0)
            }
        }
        if ($Global:UI.LogBox.InvokeRequired) { [void]$Global:UI.LogBox.BeginInvoke($action) } else { &$action }
    }
}

function Set-OnexProgress {
    param([int]$Value, [string]$Status = '')
    if (-not $Global:UI -or $Global:UI.Form.IsDisposed) { return }$v = [Math]::Max(0, [Math]::Min(100, $Value))$act = {
        $Global:UI.ProgressBar.Value =$v
        if ($Status) { $Global:UI.StatusLabel.Text =$Status }
    }
    if ($Global:UI.Form.InvokeRequired) { [void]$Global:UI.Form.BeginInvoke($act) } else { &$act }
}

function Confirm-OnexAction {
    param([string]$Title, [string]$Message)$res = [System.Windows.Forms.MessageBox]::Show(
        $Message,$Title,
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Warning
    )
    return ($res -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Backup-RegistryKey {
    param([string]$RegPath, [string]$Tag)
    $safe = ($Tag -replace '[^a-zA-Z0-9_-]', '_')
    $outFile = Join-Path$Global:OnexConfig.BackupDir ("{0}_{1}.reg" -f $safe, (Get-Date -Format 'yyyyMMdd_HHmmss'))$nativePath = $RegPath -replace '^HKLM:\\', 'HKEY_LOCAL_MACHINE\' -replace '^HKCU:\\', 'HKEY_CURRENT_USER\'$p = Start-Process -FilePath 'reg.exe' -ArgumentList @('export', "`"$nativePath`"", "`"$outFile`"", '/y') -NoNewWindow -Wait -PassThru
    if ($p.ExitCode -eq 0 -and (Test-Path$outFile)) {
        Write-OnexLog "Sauvegarde registre : $outFile" 'OK'
        return $outFile
    }
    Write-OnexLog "Sauvegarde registre impossible pour $nativePath" 'WARN'
    return $null
}

function New-OnexRestorePoint {
    param([string]$Description = 'OnexTool Restore Point')
    try {
        $rp = Get-ComputerRestorePoint -ErrorAction SilentlyContinue |
            Where-Object { $_.CreationTime -gt (Get-Date).AddHours(-24) } |
            Select-Object -First 1
        if ($rp) {
            Write-OnexLog "Point de restauration recent detecte (Seq $($rp.SequenceNumber))." 'INFO'
            return
        }
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-OnexLog "Point de restauration cree : $Description" 'OK'
    } catch {
        Write-OnexLog "Creation point de restauration echouee : $($_.Exception.Message)" 'WARN'
    }
}

function Invoke-ExternalCommand {
    param(
        [string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$Label = ''
    )
    $name = if ($Label) { $Label } else {$FilePath }
    if (-not (Get-Command $FilePath -ErrorAction SilentlyContinue) -and (-not (Test-Path$FilePath))) {
        Write-OnexLog "Commande indisponible : $FilePath" 'ERR'
        return -1
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath$psi.Arguments = ($Arguments -join ' ')$psi.UseShellExecute = $false$psi.RedirectStandardOutput = $true$psi.RedirectStandardError = $true$psi.CreateNoWindow = $true$proc = New-Object System.Diagnostics.Process
    $proc.StartInfo =$psi
    [void]$proc.Start()$out = $proc.StandardOutput.ReadToEnd()$err = $proc.StandardError.ReadToEnd()$proc.WaitForExit()
    if ($out.Trim()) { Write-OnexLog "[$name] $($out.Trim())" 'INFO' }
    if ($err.Trim()) { Write-OnexLog "[$name] $($err.Trim())" 'WARN' }
    if ($proc.ExitCode -eq 0) {
        Write-OnexLog "$name termine (code 0)." 'OK'
    } else {
        Write-OnexLog "$name termine avec code $($proc.ExitCode)." 'ERR'
    }
    return $proc.ExitCode
}

function Get-OnexDashboardData {
    $os   = Get-CimInstance Win32_OperatingSystem
    $cpu  = Get-CimInstance Win32_Processor \vert{} Select-Object -First 1$gpu  = Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name } \vert{} Select-Object -Unique$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'" | Select-Object -First 1
    $bios = Get-CimInstance Win32_BIOS | Select-Object -First 1

    $tpmStatus = 'Indisponible'
    try {
        $tpm = Get-Tpm -ErrorAction Stop
        $tpmStatus = if ($tpm.TpmPresent -and $tpm.TpmReady) { "Actif (v$($tpm.SpecVersion))" } elseif ($tpm.TpmPresent) { 'Present (non pret)' } else { 'Absent' }
    } catch { $tpmStatus = 'Non accessible' }

    $sbStatus = 'Indisponible'
    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop
        $sbStatus = if ($sb) { 'Active' } else { 'Desactive' }
    } catch { $sbStatus = 'Legacy / Non supporte' }

    $fwMode = try { (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -ErrorAction SilentlyContinue).FirmwareType; (bcdedit /enum '{current}' 2>$null | Select-String 'path.*efi') ? 'UEFI' : 'BIOS/Legacy' } catch { 'Inconnu' }

    $wuPending = 'Inconnu'
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $searcher =$session.CreateUpdateSearcher()
        $res =$searcher.Search("IsInstalled=0 and Type='Software'")
        $wuPending = "$($res.Updates.Count) en attente"
    } catch { $wuPending = 'Verification impossible' }

    $ramGB = [Math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $freeGB = if ($disk) { [Math]::Round($disk.FreeSpace / 1GB, 1) } else { 0 }$sizeGB = if ($disk) { [Math]::Round($disk.Size / 1GB, 1) } else { 0 }

    [ordered]@{
        'Version Windows' = $os.Caption
        'Build Windows'   = "$($os.Version) ($($os.BuildNumber))"
        'Processeur'      = $cpu.Name.Trim()
        'Memoire RAM'     = "$ramGB Go"
        'Carte graphique' = ($gpu -join ' | ')
        'Espace disque'   = "$freeGB Go libres / $sizeGB Go ($($env:SystemDrive))"
        'BIOS / Firmware' = "$($bios.SMBIOSBIOSVersion) /$fwMode"
        'TPM 2.0'         = $tpmStatus
        'Secure Boot'     = $sbStatus
        'Windows Update'  = $wuPending
    }
}

# ---------------- TWEAKS & DEBLOAT ----------------

$Global:BloatApps = @(
    'Microsoft.3DBuilder', 'Microsoft.BingNews', 'Microsoft.BingWeather',
    'Microsoft.GetHelp', 'Microsoft.Getstarted', 'Microsoft.Messaging',
    'Microsoft.MicrosoftOfficeHub', 'Microsoft.MicrosoftSolitaireCollection',
    'Microsoft.People', 'Microsoft.SkypeApp', 'Microsoft.Todos',
    'Microsoft.WindowsFeedbackHub', 'Microsoft.Xbox.TCUI', 'Microsoft.ZuneMusic',
    'Microsoft.ZuneVideo', 'Clipchamp.Clipchamp'
)

function Invoke-DebloatSelected {
    param([string[]]$Packages)
    if (-not $Packages -or$Packages.Count -eq 0) { return }
    if (-not (Confirm-OnexAction 'Debloat' "Supprimer $($Packages.Count) application(s) UWP selectionnee(s) ?")) { return }
    New-OnexRestorePoint 'OnexTool Debloat'
    $i = 0
    foreach ($pkg in $Packages) {$i++
        Set-OnexProgress ([int](($i / $Packages.Count) * 100)) "Suppression $pkg..."
        try {
            Get-AppxPackage -Name $pkg -AllUsers -ErrorAction SilentlyContinue | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
            Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object DisplayName -eq $pkg | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue
            Write-OnexLog "Supprime : $pkg" 'OK'
        } catch {
            Write-OnexLog "Echec suppression $pkg : $($_.Exception.Message)" 'WARN'
        }
    }
    Set-OnexProgress 0 'Pret'
}

function Invoke-CleanTempAndCaches {
    Set-OnexProgress 15 'Nettoyage fichiers temporaires...'
    $paths = @($env:TEMP,
        (Join-Path $env:windir 'Temp'),
        (Join-Path $env:windir 'Prefetch'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\INetCache'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer') )$freed = 0L
    foreach ($p in$paths) {
        if (-not (Test-Path $p)) { continue }
        Get-ChildItem -Path $p -Force -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                if ($_.Name -like 'thumbcache_*.db' -and ($p -like '*Explorer')) { return }$len = if ($_.PSIsContainer) { 0 } else {$_.Length }
                Remove-Item $_.FullName -Recurse -Force -ErrorAction Stop
                $freed +=$len
            } catch {}
        }
    }
    $mb = [Math]::Round($freed / 1MB, 1)
    Write-OnexLog "Nettoyage temporaires/caches termine (~$mb Mo liberes)." 'OK'
    Set-OnexProgress 0 'Pret'
}

function Set-GameModeState {
    param([bool]$Enable)$path = 'HKCU:\Software\Microsoft\GameBar'
    Backup-RegistryKey $path 'GameBar' | Out-Null
    New-Item -Path $path -Force | Out-Null
    $val = if ($Enable) { 1 } else { 0 }
    Set-ItemProperty -Path $path -Name 'AllowAutoGameMode' -Value$val -Type DWord
    Set-ItemProperty -Path $path -Name 'AutoGameModeEnabled' -Value$val -Type DWord
    Write-OnexLog ("Game Mode " + ($(if ($Enable) { 'active' } else { 'desactive' }))) 'OK'
}

function Set-PowerPlanUltimate {
    $ultimateGuid = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
    $list = powercfg /list 2>$null
    if ($list -notmatch$ultimateGuid) {
        $p = Start-Process -FilePath 'powercfg.exe' -ArgumentList @('/duplicatescheme', $ultimateGuid) -NoNewWindow -Wait -PassThru
        if ($p.ExitCode -ne 0) {
            Write-OnexLog "Ultimate Performance non disponible sur ce materiel ; passage en High Performance." 'WARN'
            powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c | Out-Null
            return
        }
    }
    powercfg /setactive $ultimateGuid | Out-Null
    Write-OnexLog 'Plan alimentation Ultimate Performance active.' 'OK'
}

function Invoke-EssentialTweaks {
    if (-not (Confirm-OnexAction 'Essential Tweaks' 'Appliquer les optimisations recommandees (sauvegarde registre incluse) ?')) { return }
    New-OnexRestorePoint 'OnexTool Essential Tweaks'
    Set-OnexProgress 25 'Confidentialite & telemetrie...'
    Backup-RegistryKey 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'Telemetry' | Out-Null
    New-Item -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Force | Out-Null
    Set-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Name 'AllowTelemetry' -Value 1 -Type DWord

    Set-OnexProgress 55 'Applications en arriere-plan...'
    $bgPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'
    Backup-RegistryKey $bgPath 'BgApps' | Out-Null
    New-Item -Path $bgPath -Force | Out-Null
    Set-ItemProperty -Path $bgPath -Name 'GlobalUserDisabled' -Value 1 -Type DWord

    Set-OnexProgress 80 'Game Mode & performance...'
    Set-GameModeState -Enable $true
    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Name 'VisualFXSetting' -Value 2 -Type DWord -ErrorAction SilentlyContinue
    Write-OnexLog 'Essential Tweaks appliques (Windows Defender conserve).' 'OK'
    Set-OnexProgress 0 'Pret'
}

function Invoke-AdvancedTweaks {
    if (-not (Confirm-OnexAction 'AVERTISSEMENT - Advanced Tweaks' 'Modifications avancees (taches planifiees, services non critiques, effets visuels). Continuer ?')) { return }
    New-OnexRestorePoint 'OnexTool Advanced Tweaks'
    Set-OnexProgress 30 'Taches de telemetrie...'
    $tasks = @(
        '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
        '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator'
    )
    foreach ($t in$tasks) {
        Disable-ScheduledTask -TaskName ($t.Split('\')[-1]) -TaskPath ($t.Substring(0, $t.LastIndexOf('\') + 1)) -ErrorAction SilentlyContinue | Out-Null
    }
    Set-OnexProgress 70 'Service DiagTrack...'
    $svc = Get-Service -Name 'DiagTrack' -ErrorAction SilentlyContinue
    if ($svc) {
        Stop-Service -Name 'DiagTrack' -Force -ErrorAction SilentlyContinue
        Set-Service -Name 'DiagTrack' -StartupType Disabled -ErrorAction SilentlyContinue
        Write-OnexLog 'DiagTrack desactive.' 'OK'
    }
    Set-OnexProgress 0 'Pret'
    Write-OnexLog 'Advanced Tweaks termines.' 'OK' -RequiresReboot
}

function Restore-DefaultTweaks {
    if (-not (Confirm-OnexAction 'Restauration' 'Restaurer les parametres par defaut (Balanced, DiagTrack, BackgroundApps) ?')) { return }
    powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Name 'GlobalUserDisabled' -Value 0 -Type DWord -ErrorAction SilentlyContinue
    $svc = Get-Service -Name 'DiagTrack' -ErrorAction SilentlyContinue
    if ($svc) {
        Set-Service -Name 'DiagTrack' -StartupType Automatic -ErrorAction SilentlyContinue
        Start-Service -Name 'DiagTrack' -ErrorAction SilentlyContinue
    }
    Write-OnexLog 'Parametres par defaut restaures.' 'OK'
}

# ---------------- WINDOWS REPAIR ----------------

function Invoke-RepairStep {
    param([string]$Mode)
    switch ($Mode) {
        'SFC'          { Set-OnexProgress 50 'SFC /scannow...'; Invoke-ExternalCommand 'sfc.exe' @('/scannow') 'SFC' }
        'DISM_CHECK'   { Invoke-ExternalCommand 'DISM.exe' @('/Online','/Cleanup-image','/CheckHealth') 'DISM CheckHealth' }
        'DISM_SCAN'    { Invoke-ExternalCommand 'DISM.exe' @('/Online','/Cleanup-image','/ScanHealth') 'DISM ScanHealth' }
        'DISM_RESTORE' { New-OnexRestorePoint 'OnexTool DISM'; Invoke-ExternalCommand 'DISM.exe' @('/Online','/Cleanup-image','/RestoreHealth') 'DISM RestoreHealth' }
        'CHKDSK'       {
            if (Confirm-OnexAction 'CHKDSK' 'Planifier chkdsk /f au prochain redemarrage ?') {
                Invoke-ExternalCommand 'cmd.exe' @('/c','echo Y|chkdsk',"$env:SystemDrive",'/f') 'CHKDSK'
                Write-OnexLog 'CHKDSK planifie au redemarrage.' 'WARN' -RequiresReboot
            }
        }
        'NET_RESET'    {
            Invoke-ExternalCommand 'netsh.exe' @('winsock','reset') 'Winsock Reset'
            Invoke-ExternalCommand 'ipconfig.exe' @('/flushdns') 'Flush DNS'
            Invoke-ExternalCommand 'netsh.exe' @('int','ip','reset') 'IP Reset'
            Write-OnexLog 'Reseau reinitialise.' 'OK' -RequiresReboot
        }
        'WU_RESET'     {
            if (-not (Confirm-OnexAction 'Windows Update Reset' 'Reinitialiser les composants Windows Update ?')) { return }
            foreach ($s in @('wuauserv','bits','cryptSvc','msiserver')) { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
            Remove-Item (Join-Path $env:windir 'SoftwareDistribution\*') -Recurse -Force -ErrorAction SilentlyContinue
            foreach ($s in @('wuauserv','bits','cryptSvc','msiserver')) { Start-Service -Name $s -ErrorAction SilentlyContinue }
            Write-OnexLog 'Windows Update reinitialise.' 'OK'
        }
        'STORE_RESET'  { Invoke-ExternalCommand 'wsreset.exe' @() 'WSReset' }
        'DLL_CHECK'    {
            $dlls = @('mfplat.dll','mfreadwrite.dll','d3d11.dll','dxgi.dll','vcruntime140.dll','msvcp140.dll')
            foreach ($d in$dlls) {
                $p = Join-Path$env:SystemRoot "System32\$d"
                if (Test-Path $p) { Write-OnexLog "OK : $d present" 'OK' } else { Write-OnexLog "MANQUANT : $d" 'ERR' }
            }
        }
        'MF_CHECK'     {
            $sku = (Get-CimInstance Win32_OperatingSystem).OperatingSystemSKU
            $isN = ($sku -in 98,99,100,101,122,123,124,175,179)
            Write-OnexLog ("Edition N detectee : " + ($(if ($isN) { 'OUI' } else { 'NON' }))) 'INFO'$feat = Get-WindowsOptionalFeature -Online -FeatureName 'MediaPlayback' -ErrorAction SilentlyContinue
            if ($feat) { Write-OnexLog "MediaPlayback : $($feat.State)" 'INFO' }
            if ($isN -and (Confirm-OnexAction 'Media Feature Pack' 'Installer Media Feature Pack (DISM Capability) ?')) {
                Invoke-ExternalCommand 'DISM.exe' @('/Online','/Add-Capability','/CapabilityName:Media.MediaFeaturePack~~~~0.0.1.0') 'MediaFeaturePack'
            }
        }
        'DOTNET_CHECK' {
            $f35 = Get-WindowsOptionalFeature -Online -FeatureName 'NetFx3' -ErrorAction SilentlyContinue
            Write-OnexLog ".NET 3.5 (NetFx3) : $($f35.State)" 'INFO'
            $rel = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue).Release
            Write-OnexLog ".NET 4.x Release : $rel" 'INFO'
        }
        'DOTNET_35'    {
            Invoke-ExternalCommand 'DISM.exe' @('/Online','/Enable-Feature','/FeatureName:NetFx3','/All','/LimitAccess') 'Enable .NET 3.5'
        }
    }
    Set-OnexProgress 0 'Pret'
}

# ---------------- GAMING & VANGUARD REPAIR ----------------

function Invoke-GamingDiagnostic {
    param([string]$Mode)
    switch ($Mode) {
        'DX_VC' {
            Invoke-ExternalCommand 'dxdiag.exe' @('/t', (Join-Path $Global:OnexConfig.LogDir 'dxdiag.txt')) 'DxDiag'
            $vc = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64' -ErrorAction SilentlyContinue
            Write-OnexLog ("VC++ x64 : " + ($(if ($vc) { "v$($vc.Version)" } else { 'Non installe' }))) ($(if ($vc) { 'OK' } else { 'WARN' }))
        }
        'GPU' {
            Get-CimInstance Win32_VideoController | ForEach-Object {
                Write-OnexLog "GPU: $($_.Name) | Driver: $($_.DriverVersion) | Date: $($_.DriverDate)" 'INFO'
            }
        }
        'SHADER_CACHE' {
            if (-not (Confirm-OnexAction 'Shader Cache' 'Purger les caches shaders DirectX/NVIDIA/AMD ?')) { return }
            $dirs = @(
                (Join-Path $env:LOCALAPPDATA 'D3DSCache'),
                (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache'),
                (Join-Path $env:LOCALAPPDATA 'NVIDIA\GLCache'),
                (Join-Path $env:LOCALAPPDATA 'AMD\DxCache')
            )
            foreach ($d in $dirs) {
                if (Test-Path $d) {
                    Remove-Item "$d\*" -Recurse -Force -ErrorAction SilentlyContinue
                    Write-OnexLog "Vide : $d" 'OK'
                }
            }
        }
        'VANGUARD_DIAG' {
            $vgc = Get-Service -Name 'vgc' -ErrorAction SilentlyContinue
            $vgk = Get-Service -Name 'vgk' -ErrorAction SilentlyContinue
            Write-OnexLog ("Service vgc : " + ($(if ($vgc) { "$($vgc.Status) / $($vgc.StartType)" } else { 'Absent' }))) 'INFO'
            Write-OnexLog ("Pilote vgk  : " + ($(if ($vgk) { "$($vgk.Status) / $($vgk.StartType)" } else { 'Absent' }))) 'INFO'
            $tpm = try { (Get-Tpm).TpmReady } catch { $false }
            $sb  = try { Confirm-SecureBootUEFI } catch { $false }
            $efi = ($env:firmware_type -eq 'UEFI') -or (Test-Path "$env:SystemDrive\EFI")
            Write-OnexLog "TPM Ready: $tpm | SecureBoot: $sb | UEFI: $efi" 'INFO'
            if ($Mode -eq 'VANGUARD_DIAG') {
                Write-OnexLog 'VAN 9001/9003 -> Verifier TPM 2.0, Secure Boot et mode UEFI.' 'INFO'
                Write-OnexLog 'VAN 1067 -> Verifier service vgc (Automatique) et demarrage propre.' 'INFO'
            }
        }
        'VANGUARD_REPAIR' {
            if (-not (Confirm-OnexAction 'Riot / Vanguard' 'Verifier services Riot/Vanguard et tenter le redemarrage de vgc ?')) { return }
            $riotSvcs = Get-Process -Name 'RiotClientServices','VALORANT*','vgc' -ErrorAction SilentlyContinue
            if ($riotSvcs) { Write-OnexLog "Processus Riot/Vanguard actifs : $($riotSvcs.Name -join ', ')" 'INFO' }
            $vgc = Get-Service -Name 'vgc' -ErrorAction SilentlyContinue
            if ($vgc) {
                Set-Service -Name 'vgc' -StartupType Automatic -ErrorAction SilentlyContinue
                Start-Service -Name 'vgc' -ErrorAction SilentlyContinue
                Write-OnexLog "Etat vgc : $((Get-Service vgc).Status)" 'OK'
            } else {
                Write-OnexLog 'vgc absent : relancez Riot Client pour reinstaller Vanguard officiellement.' 'WARN'
            }
        }
    }
}

# ---------------- WINGET INSTALL & RUNTIMES ----------------

$Global:WingetApps = [ordered]@{
    'Google Chrome'     = 'Google.Chrome'
    'Firefox'           = 'Mozilla.Firefox'
    'Brave'             = 'Brave.Brave'
    'Discord'           = 'Discord.Discord'
    'Steam'             = 'Valve.Steam'
    'Epic Games'        = 'EpicGames.EpicGamesLauncher'
    'Riot Client'       = 'RiotGames.RiotClient.fr-FR'
    '7-Zip'             = '7zip.7zip'
    'VLC'               = 'VideoLAN.VLC'
    'OBS Studio'        = 'OBSProject.OBSStudio'
    'Visual Studio Code'= 'Microsoft.VisualStudioCode'
    'Spotify'           = 'Spotify.Spotify'
    'VC++ Redist x64'   = 'Microsoft.VCRedist.2015+.x64'
    'VC++ Redist x86'   = 'Microsoft.VCRedist.2015+.x86'
    '.NET Desktop 8'    = 'Microsoft.DotNet.DesktopRuntime.8'
}

function Test-WingetAvailable {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Write-OnexLog 'WinGet introuvable. Installez App Installer depuis le Microsoft Store.' 'ERR'
        return $false
    }
    return $true
}

function Invoke-WingetAction {
    param([ValidateSet('install','uninstall','upgrade')]$Action, [string[]]$Ids)
    if (-not (Test-WingetAvailable)) { return }
    if (-not $Ids -or $Ids.Count -eq 0) { return }
    $i = 0
    foreach ($id in $Ids) {
        $i++
        Set-OnexProgress ([int](($i / $Ids.Count) * 100)) "WinGet $Action : $id..."
        $args = @($Action, '--id', $id, '--exact', '--accept-source-agreements', '--accept-package-agreements', '--silent')
        Invoke-ExternalCommand 'winget.exe' $args "WinGet $id" | Out-Null
    }
    Set-OnexProgress 0 'Pret'
}

# ---------------- CONFIG & UPDATES ----------------

function Set-WindowsFeatureState {
    param([string]$FeatureName, [bool]$Enable)
    $action = if ($Enable) { 'Enable-WindowsOptionalFeature' } else { 'Disable-WindowsOptionalFeature' }
    try {
        if ($Enable) {
            Enable-WindowsOptionalFeature -Online -FeatureName $FeatureName -All -NoRestart -ErrorAction Stop | Out-Null
        } else {
            Disable-WindowsOptionalFeature -Online -FeatureName $FeatureName -NoRestart -ErrorAction Stop | Out-Null
        }
        Write-OnexLog "$FeatureName : " + ($(if ($Enable) { 'active' } else { 'desactive' })) 'OK' -RequiresReboot
    } catch {
        Write-OnexLog "Echec $FeatureName : $($_.Exception.Message)" 'ERR'
    }
}

# ---------------- UI (DARK + ELECTRIC BLUE) ----------------

$Global:UI = @{}
$form = New-Object System.Windows.Forms.Form
$form.Text = "$($Global:OnexConfig.Name) v$($Global:OnexConfig.Version) - $($Global:OnexConfig.Subtitle)"
$form.Size = New-Object System.Drawing.Size(1240, 820)
$form.MinimumSize = New-Object System.Drawing.Size(1020, 680)
$form.StartPosition = 'CenterScreen'
$form.BackColor = [System.Drawing.Color]::FromArgb(14, 17, 23)
$form.ForeColor = [System.Drawing.Color]::FromArgb(230, 237, 243)

$darkMode = 1
[void][OnexNative]::DwmSetWindowAttribute($form.Handle, 20, [ref]$darkMode, [System.Runtime.InteropServices.Marshal]::SizeOf([type][int]))

$cBg      = [System.Drawing.Color]::FromArgb(14, 17, 23)
$cPanel   = [System.Drawing.Color]::FromArgb(22, 27, 34)
$cCard    = [System.Drawing.Color]::FromArgb(30, 36, 46)
$cAccent  = [System.Drawing.Color]::FromArgb(0, 140, 255)
$cMuted   = [System.Drawing.Color]::FromArgb(139, 148, 158)

$sidebar = New-Object System.Windows.Forms.Panel
$sidebar.Dock = 'Left'
$sidebar.Width = 230
$sidebar.BackColor = $cPanel

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = $Global:OnexConfig.Name
$lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 18, [System.Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = $cAccent
$lblTitle.Location = New-Object System.Drawing.Point(18, 18)
$lblTitle.Size = New-Object System.Drawing.Size(195, 34)

$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text = "$($Global:OnexConfig.Subtitle)  v$($Global:OnexConfig.Version)"
$lblSub.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblSub.ForeColor = $cMuted
$lblSub.Location = New-Object System.Drawing.Point(18, 52)
$lblSub.Size = New-Object System.Drawing.Size(200, 20)

$sidebar.Controls.AddRange(@($lblTitle, $lblSub))

$rightHost = New-Object System.Windows.Forms.Panel
$rightHost.Dock = 'Fill'
$rightHost.BackColor = $cBg

$bottomBar = New-Object System.Windows.Forms.Panel
$bottomBar.Dock = 'Bottom'
$bottomBar.Height = 235
$bottomBar.BackColor = $cPanel
$bottomBar.Padding = New-Object System.Windows.Forms.Padding(12, 8, 12, 8)

$statusRow = New-Object System.Windows.Forms.Panel
$statusRow.Dock = 'Top'
$statusRow.Height = 32

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = 'Pret'
$lblStatus.Dock = 'Left'
$lblStatus.Width = 420
$lblStatus.TextAlign = 'MiddleLeft'

$lblReboot = New-Object System.Windows.Forms.Label
$lblReboot.Text = 'REDEMARRAGE REQUIS'
$lblReboot.ForeColor = [System.Drawing.Color]::FromArgb(241, 196, 15)
$lblReboot.Dock = 'Right'
$lblReboot.Width = 180
$lblReboot.TextAlign = 'MiddleRight'
$lblReboot.Visible = $false

$prog = New-Object System.Windows.Forms.ProgressBar
$prog.Dock = 'Fill'
$prog.Style = 'Continuous'
$prog.ForeColor = $cAccent

$statusRow.Controls.AddRange(@($prog, $lblStatus, $lblReboot))

$logBox = New-Object System.Windows.Forms.RichTextBox
$logBox.Dock = 'Fill'
$logBox.ReadOnly = $true
$logBox.BackColor = [System.Drawing.Color]::FromArgb(10, 13, 18)
$logBox.ForeColor = [System.Drawing.Color]::FromArgb(195, 208, 224)
$logBox.Font = New-Object System.Drawing.Font('Consolas', 9.5)
$logBox.BorderStyle = 'None'

$bottomBar.Controls.AddRange(@($logBox, $statusRow))

$contentHost = New-Object System.Windows.Forms.Panel
$contentHost.Dock = 'Fill'
$contentHost.Padding = New-Object System.Drawing.Padding(16)

$rightHost.Controls.AddRange(@($contentHost, $bottomBar))
$form.Controls.AddRange(@($rightHost, $sidebar))

$Global:UI.Form = $form
$Global:UI.LogBox = $logBox
$Global:UI.ProgressBar = $prog
$Global:UI.StatusLabel = $lblStatus
$Global:UI.RebootBadge = $lblReboot

function New-OnexButton {
    param([string]$Text, [int]$W = 240, [int]$H = 40, [scriptblock]$OnClick)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Size = New-Object System.Drawing.Size($W, $H)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(55, 65, 81)
    $b.BackColor = $cCard
    $b.ForeColor = [System.Drawing.Color]::FromArgb(230, 237, 243)
    $b.Font = New-Object System.Drawing.Font('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Add_HandleCreated({
        param($s)
        $rgn = [OnexNative]::CreateRoundRectRgn(0, 0, $s.Width, $s.Height, 10, 10)
        $s.Region = [System.Drawing.Region]::FromHrgn($rgn)
    })
    $b.Add_MouseEnter({ param($s) $s.FlatAppearance.BorderColor = $cAccent })
    $b.Add_MouseLeave({ param($s) $s.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(55, 65, 81) })
    $b.Add_Click($OnClick)
    return $b
}

$pages = @{}
function Show-OnexPage {
    param([string]$Name)
    $contentHost.Controls.Clear()
    if ($pages.ContainsKey($Name)) {
        $p = $pages[$Name]
        $p.Dock = 'Fill'
        $contentHost.Controls.Add($p)
    }
}

$navItems = @('Dashboard','Tweaks / Debloat','Windows Repair','Gaming Repair','Install','Config','Updates','Tools')
$navButtons = @{}
$y = 90
foreach ($name in $navItems) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = "  $name"
    $btn.Tag = $name
    $btn.Location = New-Object System.Drawing.Point(10, $y)
    $btn.Size = New-Object System.Drawing.Size(210, 42)
    $btn.FlatStyle = 'Flat'
    $btn.FlatAppearance.BorderSize = 0
    $btn.TextAlign = 'MiddleLeft'
    $btn.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
    $btn.ForeColor = [System.Drawing.Color]::FromArgb(200, 210, 220)
    $btn.BackColor = $cPanel
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btn.Add_Click({
        param($s)
        foreach ($k in $navButtons.Keys) {
            $navButtons[$k].BackColor = $cPanel
            $navButtons[$k].ForeColor = [System.Drawing.Color]::FromArgb(200, 210, 220)
        }
        $s.BackColor = $cAccent
        $s.ForeColor = [System.Drawing.Color]::White
        Show-OnexPage $s.Tag
    })
    $sidebar.Controls.Add($btn)
    $navButtons[$name] = $btn
    $y += 48
}

# ---- PAGE 1: DASHBOARD ----
$pDash = New-Object System.Windows.Forms.Panel
$dashGrid = New-Object System.Windows.Forms.TableLayoutPanel
$dashGrid.Dock = 'Top'
$dashGrid.Height = 320
$dashGrid.ColumnCount = 2
$dashGrid.RowCount = 5
[void]$dashGrid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 50)))
[void]$dashGrid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 50)))

$dashData = Get-OnexDashboardData
$idx = 0
foreach ($kv in $dashData.GetEnumerator()) {
    $card = New-Object System.Windows.Forms.Panel
    $card.Margin = New-Object System.Windows.Forms.Padding(6)
    $card.BackColor = $cCard
    $l1 = New-Object System.Windows.Forms.Label
    $l1.Text = $kv.Key.ToUpper()
    $l1.ForeColor = $cAccent
    $l1.Font = New-Object System.Drawing.Font('Segoe UI', 8, [System.Drawing.FontStyle]::Bold)
    $l1.Location = New-Object System.Drawing.Point(12, 8)
    $l1.Size = New-Object System.Drawing.Size(420, 18)
    $l2 = New-Object System.Windows.Forms.Label
    $l2.Text = $kv.Value
    $l2.ForeColor = [System.Drawing.Color]::White
    $l2.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $l2.Location = New-Object System.Drawing.Point(12, 26)
    $l2.Size = New-Object System.Drawing.Size(440, 24)
    $card.Controls.AddRange(@($l1, $l2))
    $dashGrid.Controls.Add($card, ($idx % 2), [int][Math]::Floor($idx / 2))
    $idx++
}

$dashFlow = New-Object System.Windows.Forms.FlowLayoutPanel
$dashFlow.Dock = 'Top'
$dashFlow.Height = 60
$dashFlow.Padding = New-Object System.Windows.Forms.Padding(4, 12, 4, 4)
$dashFlow.Controls.Add((New-OnexButton 'Essential Tweaks' 200 40 { Invoke-EssentialTweaks }))
$dashFlow.Controls.Add((New-OnexButton 'SFC + DISM Restore' 200 40 { Invoke-RepairStep 'SFC'; Invoke-RepairStep 'DISM_RESTORE' }))
$dashFlow.Controls.Add((New-OnexButton 'Diagnostic Vanguard' 200 40 { Invoke-GamingDiagnostic 'VANGUARD_DIAG' }))
$dashFlow.Controls.Add((New-OnexButton 'Point Restauration' 200 40 { New-OnexRestorePoint 'OnexTool Manual' }))
$pDash.Controls.AddRange(@($dashFlow, $dashGrid))
$pages['Dashboard'] = $pDash

# ---- PAGE 2: TWEAKS / DEBLOAT ----
$pTweaks = New-Object System.Windows.Forms.Panel
$chkBloat = New-Object System.Windows.Forms.CheckedListBox
$chkBloat.Location = New-Object System.Drawing.Point(8, 8)
$chkBloat.Size = New-Object System.Drawing.Size(420, 340)
$chkBloat.BackColor = $cCard
$chkBloat.ForeColor = [System.Drawing.Color]::White
$chkBloat.BorderStyle = 'None'
foreach ($a in $Global:BloatApps) { [void]$chkBloat.Items.Add($a) }

$tFlow = New-Object System.Windows.Forms.FlowLayoutPanel
$tFlow.Location = New-Object System.Drawing.Point(445, 8)
$tFlow.Size = New-Object System.Drawing.Size(500, 380)
$tFlow.Controls.Add((New-OnexButton 'Supprimer selection' 230 38 {
    $sel = @($chkBloat.CheckedItems)
    Invoke-DebloatSelected $sel
}))
$tFlow.Controls.Add((New-OnexButton 'Nettoyer Temp / Caches' 230 38 { Invoke-CleanTempAndCaches }))
$tFlow.Controls.Add((New-OnexButton 'Essential Tweaks' 230 38 { Invoke-EssentialTweaks }))
$tFlow.Controls.Add((New-OnexButton 'Advanced Tweaks' 230 38 { Invoke-AdvancedTweaks }))
$tFlow.Controls.Add((New-OnexButton 'Game Mode ON' 230 38 { Set-GameModeState $true }))
$tFlow.Controls.Add((New-OnexButton 'Game Mode OFF' 230 38 { Set-GameModeState $false }))
$tFlow.Controls.Add((New-OnexButton 'Ultimate Performance' 230 38 { Set-PowerPlanUltimate }))
$tFlow.Controls.Add((New-OnexButton 'Restaurer par defaut' 230 38 { Restore-DefaultTweaks }))
$pTweaks.Controls.AddRange(@($chkBloat, $tFlow))
$pages['Tweaks / Debloat'] = $pTweaks

# ---- PAGE 3: WINDOWS REPAIR ----
$pRepair = New-Object System.Windows.Forms.FlowLayoutPanel
$pRepair.Padding = New-Object System.Drawing.Padding(6)
@(
    @{T='SFC /scannow'; M='SFC'}, @{T='DISM CheckHealth'; M='DISM_CHECK'},
    @{T='DISM ScanHealth'; M='DISM_SCAN'}, @{T='DISM RestoreHealth'; M='DISM_RESTORE'},
    @{T='CHKDSK /f (Reboot)'; M='CHKDSK'}, @{T='Reset Reseau / DNS'; M='NET_RESET'},
    @{T='Reset Windows Update'; M='WU_RESET'}, @{T='Reset Microsoft Store'; M='STORE_RESET'},
    @{T='Verifier DLLs critiques'; M='DLL_CHECK'}, @{T='Media Foundation / N'; M='MF_CHECK'},
    @{T='Verifier .NET 3.5 / 4.x'; M='DOTNET_CHECK'}, @{T='Activer .NET 3.5'; M='DOTNET_35'}
) | ForEach-Object {
    $m = $_.M
    $pRepair.Controls.Add((New-OnexButton $_.T 230 42 ([scriptblock]::Create("Invoke-RepairStep '$m'"))))
}
$pages['Windows Repair'] = $pRepair

# ---- PAGE 4: GAMING REPAIR ----
$pGame = New-Object System.Windows.Forms.FlowLayoutPanel
$pGame.Padding = New-Object System.Drawing.Padding(6)
@(
    @{T='Diagnostic DirectX & VC++'; M='DX_VC'},
    @{T='Diagnostic Pilotes GPU'; M='GPU'},
    @{T='Nettoyer Shader Cache'; M='SHADER_CACHE'},
    @{T='Vanguard VAN 9001/9003/1067'; M='VANGUARD_DIAG'},
    @{T='Reparer Service vgc / Riot'; M='VANGUARD_REPAIR'}
) | ForEach-Object {
    $m = $_.M
    $pGame.Controls.Add((New-OnexButton $_.T 250 44 ([scriptblock]::Create("Invoke-GamingDiagnostic '$m'"))))
}
$pages['Gaming Repair'] = $pGame

# ---- PAGE 5: INSTALL (WINGET) ----
$pInstall = New-Object System.Windows.Forms.Panel
$txtSearch = New-Object System.Windows.Forms.TextBox
$txtSearch.Location = New-Object System.Drawing.Point(8, 8)
$txtSearch.Size = New-Object System.Drawing.Size(300, 28)
$txtSearch.BackColor = $cCard
$txtSearch.ForeColor = [System.Drawing.Color]::White

$chkApps = New-Object System.Windows.Forms.CheckedListBox
$chkApps.Location = New-Object System.Drawing.Point(8, 44)
$chkApps.Size = New-Object System.Drawing.Size(420, 320)
$chkApps.BackColor = $cCard
$chkApps.ForeColor = [System.Drawing.Color]::White
$chkApps.BorderStyle = 'None'
foreach ($k in $Global:WingetApps.Keys) { [void]$chkApps.Items.Add($k) }

$txtSearch.Add_TextChanged({
    $q = $txtSearch.Text.Trim()
    $chkApps.Items.Clear()
    foreach ($k in $Global:WingetApps.Keys) {
        if (-not $q -or $k -like "*$q*") { [void]$chkApps.Items.Add($k) }
    }
})

$iFlow = New-Object System.Windows.Forms.FlowLayoutPanel
$iFlow.Location = New-Object System.Drawing.Point(445, 44)
$iFlow.Size = New-Object System.Drawing.Size(480, 220)
$getIds = { @($chkApps.CheckedItems) | ForEach-Object { $Global:WingetApps[$_] } }
$iFlow.Controls.Add((New-OnexButton 'Installer selection' 220 40 { Invoke-WingetAction 'install' (& $getIds) }))
$iFlow.Controls.Add((New-OnexButton 'Desinstaller selection' 220 40 { Invoke-WingetAction 'uninstall' (& $getIds) }))
$iFlow.Controls.Add((New-OnexButton 'Mettre a jour selection' 220 40 { Invoke-WingetAction 'upgrade' (& $getIds) }))
$iFlow.Controls.Add((New-OnexButton 'Tout mettre a jour (WinGet)' 220 40 {
    if (Test-WingetAvailable) { Invoke-ExternalCommand 'winget.exe' @('upgrade','--all','--silent','--accept-source-agreements','--accept-package-agreements') 'WinGet Upgrade All' }
}))
$pInstall.Controls.AddRange(@($txtSearch, $chkApps, $iFlow))
$pages['Install'] = $pInstall

# ---- PAGE 6: CONFIG ----
$pCfg = New-Object System.Windows.Forms.FlowLayoutPanel
$pCfg.Padding = New-Object System.Drawing.Padding(6)
@(
    @{Name='Microsoft-Hyper-V-All'; Label='Hyper-V'},
    @{Name='Containers-DisposableClientVM'; Label='Windows Sandbox'},
    @{Name='Microsoft-Windows-Subsystem-Linux'; Label='WSL'},
    @{Name='DirectPlay'; Label='DirectPlay'},
    @{Name='WindowsMediaPlayer'; Label='Windows Media Player'},
    @{Name='OpenSSH.Server~~~~0.0.1.0'; Label='OpenSSH Server'}
) | ForEach-Object {
    $fn =$_.Name
    $lbl =$_.Label
    $pCfg.Controls.Add((New-OnexButton "Activer $lbl" 220 40 ([scriptblock]::Create("Set-WindowsFeatureState '$fn' `$true")))) $pCfg.Controls.Add((New-OnexButton "Desactiver $lbl" 220 40 ([scriptblock]::Create("Set-WindowsFeatureState '$fn' `$false"))))
}
$pages['Config'] =$pCfg

# ---- PAGE 7: UPDATES ----
$pUpd = New-Object System.Windows.Forms.FlowLayoutPanel
$pUpd.Padding = New-Object System.Drawing.Padding(6)$pUpd.Controls.Add((New-OnexButton 'Ouvrir Windows Update' 240 40 { Start-Process 'ms-settings:windowsupdate' }))
$pUpd.Controls.Add((New-OnexButton 'Verifier mises a jour' 240 40 {$d = Get-OnexDashboardData
    Write-OnexLog "Windows Update : $($d['Windows Update'])" 'INFO'
}))
$pUpd.Controls.Add((New-OnexButton 'Reinitialiser WU' 240 40 { Invoke-RepairStep 'WU_RESET' }))$pUpd.Controls.Add((New-OnexButton 'WinGet Upgrade All' 240 40 {
    if (Test-WingetAvailable) { Invoke-ExternalCommand 'winget.exe' @('upgrade','--all','--silent') 'WinGet Upgrade All' }
}))
$pages['Updates'] =$pUpd

# ---- PAGE 8: TOOLS ----
$pTools = New-Object System.Windows.Forms.FlowLayoutPanel
$pTools.Padding = New-Object System.Drawing.Padding(6)
@(
    @{T='Gestionnaire peripheriques'; C='devmgmt.msc'},
    @{T='Gestionnaire des taches'; C='taskmgr.exe'},
    @{T='Services Windows'; C='services.msc'},
    @{T='Observateur evenements'; C='eventvwr.msc'},
    @{T='Gestion des disques'; C='diskmgmt.msc'},
    @{T='Connexions reseau'; C='ncpa.cpl'},
    @{T='Informations systeme'; C='msinfo32.exe'},
    @{T='Nettoyage disque'; C='cleanmgr.exe'}
) | ForEach-Object {
    $cmd =$_.C
    $pTools.Controls.Add((New-OnexButton $_.T 230 40 ([scriptblock]::Create("Start-Process '$cmd'"))))
}
$pages['Tools'] =$pTools

$navButtons['Dashboard'].PerformClick()
Write-OnexLog "$($Global:OnexConfig.Name) v$($Global:OnexConfig.Version) initialise. Journal : $($Global:OnexConfig.LogFile)" 'OK'
[void]$form.ShowDialog()
