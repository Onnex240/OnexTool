#requires -Version 5.1
# Compatible Windows 10/11 - Windows PowerShell 5.1 uniquement
<#
ONEXTOOL - Windows Utility Toolkit
Version 2.0.10 | Windows 10 / Windows 11 | Windows PowerShell 5.1
#>
$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT' -or $PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -ne 5) {
    Write-Host ("OnexTool n$([char]0x00E9)cessite Windows PowerShell 5.1 (powershell.exe), pas PowerShell 7 ni pwsh.") -ForegroundColor Red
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
$script:Version = '2.0.10'
$script:DataRoot = Join-Path $env:LOCALAPPDATA 'OnexTool'
$script:LogPath = Join-Path $script:DataRoot 'Logs\OnexTool.log'
$script:RegistryBackupPath = Join-Path $script:DataRoot 'Backups\Registry'
$script:SettingsPath = Join-Path $script:DataRoot 'settings.json'
$script:ProfilesPath = Join-Path $script:DataRoot 'Profiles'
$script:ReportsPath = Join-Path $script:DataRoot 'Reports'
$script:CleanerHistoryPath = Join-Path $script:DataRoot 'Logs\Cleaner.jsonl'
$script:CleanerTaskName = 'OnexTool User Temp Cleanup'
$script:Settings = [ordered]@{
    Theme = 'Dark'
    Accent = '#0078D4'
    Animations = $true
    Language = 'fr'
    Compact = $false
}
$script:Busy = $false
$script:LogBox = $null
$script:Status = $null
$script:Progress = $null
$script:ToolTip = $null
$script:ActionTooltipDescriptions = $null
$script:Content = $null
$script:ActionPanel = $null
$script:PageAnimationTimer = $null
$script:PageAnimationEntries = @()
$script:HoverAnimationTimer = $null
$script:HoverAnimationStates = @{}
$script:NavigationGroups = @()
$script:NavGroupLabels = @{}
$script:NavButtonByPage = @{}
$script:NavButtons = @()
$script:IconCache = @{}
$script:SidePanel = $null
$script:SideFoot = $null
$script:BrandMark = $null
$script:TopBar = $null
$script:Footer = $null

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

function Initialize-AppSettings {
    if (-not (Test-Path -LiteralPath $script:SettingsPath)) { return }
    try {
        $saved = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        if ($saved.Theme -in @('Dark','Light')) { $script:Settings.Theme = $saved.Theme }
        if ($saved.Accent -match '^#[0-9A-Fa-f]{6}$') {
            $script:Settings.Accent = if ($saved.Accent -eq '#3091FF') { '#0078D4' } else { $saved.Accent }
        }
        if ($saved.Animations -is [bool]) { $script:Settings.Animations = $saved.Animations }
        if ($saved.Language -in @('fr','en')) { $script:Settings.Language = $saved.Language }
        if ($saved.Compact -is [bool]) { $script:Settings.Compact = $saved.Compact }
    } catch {
        Write-Log ("Parametres invalides; valeurs par defaut chargees : {0}" -f $_.Exception.Message) 'WARN'
    }
}

function Save-AppSettings {
    $backupDir = Join-Path $script:DataRoot 'Backups\Settings'
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    if (Test-Path -LiteralPath $script:SettingsPath) {
        $backup = Join-Path $backupDir ('settings-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
        Copy-Item -LiteralPath $script:SettingsPath -Destination $backup -ErrorAction Stop
    }
    $tempPath = $script:SettingsPath + '.tmp'
    $script:Settings | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $tempPath -Encoding UTF8 -ErrorAction Stop
    Move-Item -LiteralPath $tempPath -Destination $script:SettingsPath -Force -ErrorAction Stop
}

function Get-ThemeColor {
    param([ValidateSet('Background','Surface','Header','Hover','Border','Text','Muted','Accent')][string]$Role)
    if ($Role -eq 'Accent') { return [System.Drawing.ColorTranslator]::FromHtml($script:Settings.Accent) }
    if ($script:Settings.Theme -eq 'Light') {
        switch ($Role) {
            'Background' { return [System.Drawing.Color]::FromArgb(244,244,244) }
            'Surface' { return [System.Drawing.Color]::FromArgb(255,255,255) }
            'Header' { return [System.Drawing.Color]::FromArgb(250,250,250) }
            'Hover' { return [System.Drawing.Color]::FromArgb(239,245,251) }
            'Border' { return [System.Drawing.Color]::FromArgb(225,225,225) }
            'Text' { return [System.Drawing.Color]::FromArgb(32,32,32) }
            'Muted' { return [System.Drawing.Color]::FromArgb(96,96,96) }
        }
    }
    switch ($Role) {
        'Background' { return [System.Drawing.Color]::FromArgb(30,30,30) }
        'Surface' { return [System.Drawing.Color]::FromArgb(40,40,40) }
        'Header' { return [System.Drawing.Color]::FromArgb(36,36,36) }
        'Hover' { return [System.Drawing.Color]::FromArgb(54,54,54) }
        'Border' { return [System.Drawing.Color]::FromArgb(64,64,64) }
        'Text' { return [System.Drawing.Color]::FromArgb(243,243,243) }
        'Muted' { return [System.Drawing.Color]::FromArgb(176,176,176) }
    }
}

function Get-AccentTintColor {
    $accent = Get-ThemeColor 'Accent'
    $surface = Get-ThemeColor 'Surface'
    $weight = 0.16
    $red = [int][Math]::Round($surface.R + (($accent.R - $surface.R) * $weight))
    $green = [int][Math]::Round($surface.G + (($accent.G - $surface.G) * $weight))
    $blue = [int][Math]::Round($surface.B + (($accent.B - $surface.B) * $weight))
    return [System.Drawing.Color]::FromArgb($red,$green,$blue)
}

Initialize-AppSettings

function Test-Administrator {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-OnexToolSource {
    param([string]$Source)
    if ([string]::IsNullOrWhiteSpace($Source)) { return $false }
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source,[ref]$tokens,[ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { return $false }
    $requiredFunctions = @('Invoke-ToolAction','Show-Page')
    $foundFunctions = @($ast.FindAll({
        param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
    },$true) | ForEach-Object { $_.Name })
    foreach ($name in $requiredFunctions) {
        if ($foundFunctions -notcontains $name) { return $false }
    }
    return $true
}

function Start-Elevated {
    $launchPath = $script:ScriptPath
    if ([string]::IsNullOrWhiteSpace($launchPath) -or -not (Test-Path -LiteralPath $launchPath)) {
        $source = $script:ScriptSource
        if (-not (Test-OnexToolSource -Source $source)) {
            $sourceUrl = 'https://raw.githubusercontent.com/Onnex240/OnexTool/main/win.ps1'
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $response = Invoke-WebRequest -Uri $sourceUrl -UseBasicParsing -ErrorAction Stop
            $source = [string]$response.Content
            if (-not (Test-OnexToolSource -Source $source)) {
                throw 'La source distante OnexTool est invalide ou ne passe pas le parseur PowerShell.'
            }
        }
        $script:ElevatedTempPath = Join-Path $env:TEMP ('OnexTool-{0}.ps1' -f [guid]::NewGuid().ToString('N'))
        [System.IO.File]::WriteAllText($script:ElevatedTempPath, $source, (New-Object System.Text.UTF8Encoding($true)))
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
    if ($null -ne $script:Status) { $script:Status.Text = "En cours : $Name" }
    Write-Log "Debut : $Name"
    try {
        & $Action
        Write-Log "Termine : $Name" 'SUCCESS'
        if ($NeedsRestart) {
            Write-Log 'Un redemarrage peut etre necessaire.' 'WARN'
            if ($null -ne $script:Status) { $script:Status.Text = "Termin$([char]0x00E9) - red$([char]0x00E9)marrage recommand$([char]0x00E9)" }
        } elseif ($null -ne $script:Status) {
            $script:Status.Text = "Op$([char]0x00E9)ration termin$([char]0x00E9)e"
        }
    } catch {
        Write-Log ("Echec : {0} - {1}" -f $Name, $_.Exception.Message) 'ERROR'
        if ($null -ne $script:Status) { $script:Status.Text = "Erreur - consultez le journal" }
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

function Get-RegistryDwordValue {
    param([string]$Path,[string]$Name)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $item = Get-ItemProperty -LiteralPath $Path -ErrorAction Stop
    if ($item.PSObject.Properties.Name -contains $Name) { return [int]$item.$Name }
    return $null
}

function Get-WindowsCustomizationTweaks {
    $theme = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $system = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
    $personalization = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization'
    $policySystem = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    $settings = @{
        'custom-theme-dark' = @{
            Title='Windows dark theme'; NeedsRestart=$false; RestorePoint=$false
            Writes=@(
                @{Path=$theme;Name='AppsUseLightTheme';Value=0},
                @{Path=$theme;Name='SystemUsesLightTheme';Value=0}
            )
        }
        'custom-theme-light' = @{
            Title='Windows light theme'; NeedsRestart=$false; RestorePoint=$false
            Writes=@(
                @{Path=$theme;Name='AppsUseLightTheme';Value=1},
                @{Path=$theme;Name='SystemUsesLightTheme';Value=1}
            )
        }
        'custom-transparency-on' = @{
            Title='Enable Windows transparency'; NeedsRestart=$false; RestorePoint=$false
            Writes=@(@{Path=$theme;Name='EnableTransparency';Value=1})
        }
        'custom-transparency-off' = @{
            Title='Disable Windows transparency'; NeedsRestart=$false; RestorePoint=$false
            Writes=@(@{Path=$theme;Name='EnableTransparency';Value=0})
        }
        'custom-taskbar-accent-on' = @{
            Title='Show accent color on Start and taskbar'; NeedsRestart=$true; RestorePoint=$false
            Writes=@(@{Path=$theme;Name='ColorPrevalence';Value=1})
        }
        'custom-taskbar-accent-off' = @{
            Title='Remove accent color from Start and taskbar'; NeedsRestart=$true; RestorePoint=$false
            Writes=@(@{Path=$theme;Name='ColorPrevalence';Value=0})
        }
        'custom-titlebar-accent-on' = @{
            Title='Show accent color on title bars'; NeedsRestart=$true; RestorePoint=$false
            Writes=@(@{Path='HKCU:\Software\Microsoft\Windows\DWM';Name='ColorPrevalence';Value=1})
        }
        'custom-titlebar-accent-off' = @{
            Title='Remove accent color from title bars'; NeedsRestart=$true; RestorePoint=$false
            Writes=@(@{Path='HKCU:\Software\Microsoft\Windows\DWM';Name='ColorPrevalence';Value=0})
        }
        'custom-signin-blur-on' = @{
            Title='Enable sign-in background blur'; NeedsRestart=$false; RestorePoint=$true
            Writes=@(@{Path=$system;Name='DisableAcrylicBackgroundOnLogon';Value=0})
        }
        'custom-signin-blur-off' = @{
            Title='Disable sign-in background blur'; NeedsRestart=$false; RestorePoint=$true
            Writes=@(@{Path=$system;Name='DisableAcrylicBackgroundOnLogon';Value=1})
        }
        'custom-lockscreen-on' = @{
            Title='Show the lock screen before sign-in'; NeedsRestart=$true; RestorePoint=$true
            Writes=@(@{Path=$personalization;Name='NoLockScreen';Value=0})
        }
        'custom-lockscreen-off' = @{
            Title='Hide the lock screen before sign-in'; NeedsRestart=$true; RestorePoint=$true
            Writes=@(@{Path=$personalization;Name='NoLockScreen';Value=1})
        }
        'custom-bsod-details-on' = @{
            Title='Show detailed blue-screen information'; NeedsRestart=$true; RestorePoint=$true
            Writes=@(@{Path='HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl';Name='DisplayParameters';Value=1})
        }
        'custom-bsod-details-off' = @{
            Title='Hide detailed blue-screen information'; NeedsRestart=$true; RestorePoint=$true
            Writes=@(@{Path='HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl';Name='DisplayParameters';Value=0})
        }
        'custom-signin-status-on' = @{
            Title='Show detailed sign-in status messages'; NeedsRestart=$true; RestorePoint=$true
            Writes=@(@{Path=$policySystem;Name='VerboseStatus';Value=1})
        }
        'custom-signin-status-off' = @{
            Title='Hide detailed sign-in status messages'; NeedsRestart=$true; RestorePoint=$true
            Writes=@(@{Path=$policySystem;Name='VerboseStatus';Value=0})
        }
        'custom-recyclebin-on' = @{
            Title='Show Recycle Bin in Explorer navigation'; NeedsRestart=$true; RestorePoint=$false
            Writes=@(@{Path='HKCU:\Software\Classes\CLSID\{645FF040-5081-101B-9F08-00AA002F954E}';Name='System.IsPinnedToNameSpaceTree';Value=1})
        }
        'custom-recyclebin-off' = @{
            Title='Hide Recycle Bin in Explorer navigation'; NeedsRestart=$true; RestorePoint=$false
            Writes=@(@{Path='HKCU:\Software\Classes\CLSID\{645FF040-5081-101B-9F08-00AA002F954E}';Name='System.IsPinnedToNameSpaceTree';Value=0})
        }
    }
    return $settings
}

function Invoke-WindowsCustomizationAction {
    param([string]$Action)
    if ($Action -eq 'custom-status') {
        Invoke-Logged 'Windows customization status' {
            $theme = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
            $apps = Get-RegistryDwordValue -Path $theme -Name 'AppsUseLightTheme'
            $system = Get-RegistryDwordValue -Path $theme -Name 'SystemUsesLightTheme'
            Write-Log ("Theme: apps={0}, system={1} (0=dark, 1=light; absent=Windows default)" -f $apps,$system)
            foreach ($setting in @(
                @{Label='Transparency';Path=$theme;Name='EnableTransparency'},
                @{Label='Taskbar accent';Path=$theme;Name='ColorPrevalence'},
                @{Label='Title-bar accent';Path='HKCU:\Software\Microsoft\Windows\DWM';Name='ColorPrevalence'},
                @{Label='Sign-in blur policy';Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System';Name='DisableAcrylicBackgroundOnLogon'},
                @{Label='Lock-screen policy';Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization';Name='NoLockScreen'},
                @{Label='Blue-screen details';Path='HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl';Name='DisplayParameters'},
                @{Label='Sign-in status';Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';Name='VerboseStatus'},
                @{Label='Explorer Recycle Bin';Path='HKCU:\Software\Classes\CLSID\{645FF040-5081-101B-9F08-00AA002F954E}';Name='System.IsPinnedToNameSpaceTree'}
            )) {
                $value = Get-RegistryDwordValue -Path $setting.Path -Name $setting.Name
                $display = if ($null -eq $value) { 'Windows default (not configured)' } else { [string]$value }
                Write-Log ("{0}: {1}" -f $setting.Label,$display)
            }
        }
        return
    }
    if ($Action -eq 'custom-power-diagnose') {
        Invoke-Logged 'Supported Windows sleep states' { Invoke-External 'powercfg.exe' @('/a') }
        return
    }
    if ($Action -eq 'custom-standby-diagnose') {
        Invoke-Logged 'Sleep and standby power settings' { Invoke-External 'powercfg.exe' @('/qh','SCHEME_CURRENT','SUB_SLEEP') }
        return
    }
    if ($Action -eq 'custom-ntfs-diagnose') {
        Invoke-Logged 'NTFS short-name setting' { Invoke-External 'fsutil.exe' @('8dot3name','query',$env:SystemDrive) }
        return
    }
    if ($Action -eq 'custom-services-diagnose') {
        Invoke-Logged 'Internet sharing and Storage Service status' {
            foreach ($name in @('SharedAccess','StorSvc')) {
                $service = Get-CimInstance -ClassName Win32_Service -Filter ("Name='{0}'" -f $name) -ErrorAction Stop
                if ($service) {
                    Write-Log ("{0}: status={1}, startup={2}" -f $name,$service.State,$service.StartMode)
                } else {
                    Write-Log "$name is not available on this Windows installation." 'WARN'
                }
            }
            Write-Log 'Diagnostic only: service start types and states were not changed.'
        }
        return
    }

    $settings = Get-WindowsCustomizationTweaks
    if (-not $settings.ContainsKey($Action)) { throw "Windows customization action not handled: $Action" }
    $setting = $settings[$Action]
    if (-not (Confirm-AdvancedAction "$($setting.Title)? Existing registry values are backed up for rollback.")) { return }
    $needsRestart = [bool]$setting.NeedsRestart
    Invoke-Logged $setting.Title {
        if ($setting.RestorePoint) { New-RestorePoint }
        foreach ($write in $setting.Writes) {
            Set-RegistryDword -Path $write.Path -Name $write.Name -Value $write.Value
            $actual = Get-RegistryDwordValue -Path $write.Path -Name $write.Name
            if ($actual -ne $write.Value) { throw "Windows did not confirm $($write.Name)=$($write.Value)." }
            Write-Log ("{0}={1} applied and verified." -f $write.Name,$actual) 'SUCCESS'
        }
        if ($setting.NeedsRestart) { Write-Log 'Restart Explorer or sign out/in to see this change.' 'WARN' }
    } -NeedsRestart:$needsRestart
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

function Show-FolderPrompt {
    param([string]$Description,[string]$InitialPath = $env:USERPROFILE)
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = $Description
    $dialog.ShowNewFolderButton = $false
    if (Test-Path -LiteralPath $InitialPath) { $dialog.SelectedPath = $InitialPath }
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $dialog.SelectedPath }
    return $null
}

function Get-DirectorySizeBytes {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [long]0 }
    try {
        $result = Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum
        if ($null -eq $result.Sum) { return [long]0 }
        return [long]$result.Sum
    } catch { return [long]0 }
}

function Export-ObjectReport {
    param([string]$Name,[object]$Data)
    New-Item -ItemType Directory -Path $script:ReportsPath -Force | Out-Null
    $safeName = [regex]::Replace($Name, '[^A-Za-z0-9_-]', '_')
    $path = Join-Path $script:ReportsPath ('{0}-{1}.json' -f $safeName,(Get-Date -Format 'yyyyMMdd-HHmmss'))
    $Data | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
    Write-Log "Rapport exporte : $path" 'SUCCESS'
    return $path
}

function Get-InstalledProgramList {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $items = foreach ($path in $paths) {
        Get-ItemProperty -Path $path -ErrorAction SilentlyContinue |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_.DisplayName) } |
            Select-Object DisplayName,DisplayVersion,Publisher,InstallDate
    }
    return @($items | Sort-Object DisplayName -Unique)
}

function Get-TopProcessList {
    $processes = @(Get-Process -ErrorAction Stop | Sort-Object WorkingSet64 -Descending | Select-Object -First 25)
    foreach ($process in $processes) {
        $priority = 'Indisponible'
        try { $priority = [string]$process.PriorityClass } catch {}
        [pscustomobject]@{
            Process = $process.ProcessName
            PID = $process.Id
            MemoryMB = [Math]::Round($process.WorkingSet64 / 1MB,1)
            CPUSeconds = if ($null -ne $process.CPU) { [Math]::Round($process.CPU,1) } else { 0 }
            Priority = $priority
        }
    }
}

function Get-ProfileRegistryTargets {
    @(
        @{ Path='HKCU:\Software\Microsoft\GameBar'; Name='AutoGameModeEnabled' },
        @{ Path='HKCU:\Software\Microsoft\GameBar'; Name='AllowAutoGameMode' },
        @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'; Name='VisualFXSetting' },
        @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'; Name='ShowRecent' },
        @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'; Name='ShowFrequent' },
        @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name='SystemPaneSuggestionsEnabled' },
        @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name='SubscribedContent-338388Enabled' },
        @{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Name='SubscribedContent-353694Enabled' }
    )
}

function Save-OptimizationProfile {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name) -or $Name.Length -gt 40 -or $Name -notmatch '^[\w -]+$') {
        throw 'Nom de profil invalide : utilisez 1 a 40 lettres, chiffres, espaces, tirets ou underscores.'
    }
    New-Item -ItemType Directory -Path $script:ProfilesPath -Force | Out-Null
    $values = foreach ($target in Get-ProfileRegistryTargets) {
        $exists = $false
        $value = $null
        if (Test-Path -LiteralPath $target.Path) {
            $item = Get-ItemProperty -LiteralPath $target.Path -ErrorAction Stop
            if ($item.PSObject.Properties.Name -contains $target.Name) {
                $exists = $true
                $value = [int]$item.($target.Name)
            }
        }
        [pscustomobject]@{ Path=$target.Path; Name=$target.Name; Exists=$exists; Value=$value }
    }
    $path = Join-Path $script:ProfilesPath ($Name.Trim() + '.json')
    [pscustomobject]@{ Name=$Name.Trim(); Created=(Get-Date).ToString('o'); Values=@($values) } |
        ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
    Write-Log "Profil enregistre : $path" 'SUCCESS'
}

function Select-OptimizationProfile {
    param([switch]$Apply)
    $profiles = @(Get-ChildItem -LiteralPath $script:ProfilesPath -Filter '*.json' -File -ErrorAction SilentlyContinue)
    if ($profiles.Count -eq 0) { Write-Log 'Aucun profil OnexTool disponible.' 'WARN'; return }
    $map = @{}
    foreach ($profile in $profiles) { $map[$profile.BaseName] = $profile.FullName }
    $selected = Show-SelectionDialog 'Profils OnexTool' 'Selectionnez un profil.' @($map.Keys | Sort-Object)
    if ($selected.Count -eq 0) { return }
    $profile = Get-Content -LiteralPath $map[$selected[0]] -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    if (-not $Apply) { return $profile }
    if (-not (Confirm-AdvancedAction "appliquer le profil $($profile.Name) ? Les valeurs precedentes resteront sauvegardees pour restauration.")) { return }
    Invoke-Logged "Application profil $($profile.Name)" {
        New-RestorePoint
        foreach ($value in $profile.Values) {
            Backup-RegistryDword -Path $value.Path -Name $value.Name
            if ($value.Exists) {
                if (-not (Test-Path -LiteralPath $value.Path)) { New-Item -Path $value.Path -Force | Out-Null }
                New-ItemProperty -LiteralPath $value.Path -Name $value.Name -PropertyType DWord -Value ([int]$value.Value) -Force -ErrorAction Stop | Out-Null
            } elseif (Test-Path -LiteralPath $value.Path) {
                Remove-ItemProperty -LiteralPath $value.Path -Name $value.Name -ErrorAction SilentlyContinue
            }
        }
        Write-Log "Profil applique : $($profile.Name)" 'SUCCESS'
    }
}

function Write-CleanerHistory {
    param([string]$Name,[long]$Bytes,[int]$Items)
    $record = [pscustomobject]@{
        Time = (Get-Date).ToString('o')
        Operation = $Name
        Items = $Items
        EstimatedBytes = $Bytes
    }
    $record | ConvertTo-Json -Compress | Add-Content -LiteralPath $script:CleanerHistoryPath -Encoding UTF8 -ErrorAction Stop
}

function Invoke-CleanerRoutine {
    param([string]$Name,[string[]]$Paths,[switch]$ContentsOnly,[switch]$Recycle,[datetime]$OlderThan)
    $candidates = New-Object System.Collections.ArrayList
    foreach ($path in $Paths) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if ($ContentsOnly -and (Test-Path -LiteralPath $path -PathType Container)) {
            $entries = @(Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue)
        } else {
            $entries = @(Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue)
        }
        foreach ($entry in $entries) {
            if ($OlderThan -gt [datetime]::MinValue -and $entry.LastWriteTime -ge $OlderThan) { continue }
            [void]$candidates.Add($entry)
        }
    }
    if ($candidates.Count -eq 0) { Write-Log "$Name : aucun fichier admissible." 'WARN'; return }

    $bytesRemoved = [long]0
    $removed = 0
    foreach ($entry in $candidates) {
        $size = if ($entry.PSIsContainer) { Get-DirectorySizeBytes $entry.FullName } else { [long]$entry.Length }
        try {
            if ($Recycle) {
                Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop
                if ($entry.PSIsContainer) {
                    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory(
                        $entry.FullName,
                        [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
                    )
                } else {
                    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
                        $entry.FullName,
                        [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
                    )
                }
            } elseif ($entry.PSIsContainer) {
                Remove-Item -LiteralPath $entry.FullName -Recurse -Force -ErrorAction Stop
            } else {
                Remove-Item -LiteralPath $entry.FullName -Force -ErrorAction Stop
            }
            $bytesRemoved += $size
            $removed++
        } catch {
            Write-Log "Conserve (verrouille, recycle bin indisponible ou acces refuse) : $($entry.FullName) - $($_.Exception.Message)" 'WARN'
        }
    }
    if ($removed -eq 0) {
        Write-Log "$Name : aucun element n''a pu etre nettoye." 'WARN'
    } elseif ($removed -lt $candidates.Count) {
        Write-Log ("{0} : nettoyage partiel, {1}/{2} element(s), taille estimee {3:N1} Mo." -f $Name,$removed,$candidates.Count,($bytesRemoved / 1MB)) 'WARN'
    } else {
        Write-Log ("{0} : {1} element(s), taille estimee {2:N1} Mo." -f $Name,$removed,($bytesRemoved / 1MB)) 'SUCCESS'
    }
    Write-CleanerHistory -Name $Name -Bytes $bytesRemoved -Items $removed
}

function Get-BrowserCachePaths {
    $paths = New-Object System.Collections.ArrayList
    foreach ($browserRoot in @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'),
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data')
    )) {
        if (Test-Path -LiteralPath $browserRoot) {
            foreach ($profile in Get-ChildItem -LiteralPath $browserRoot -Directory -ErrorAction SilentlyContinue) {
                $cache = Join-Path $profile.FullName 'Cache\Cache_Data'
                if (Test-Path -LiteralPath $cache) { [void]$paths.Add($cache) }
            }
        }
    }
    $firefoxRoot = Join-Path $env:LOCALAPPDATA 'Mozilla\Firefox\Profiles'
    if (Test-Path -LiteralPath $firefoxRoot) {
        foreach ($profile in Get-ChildItem -LiteralPath $firefoxRoot -Directory -ErrorAction SilentlyContinue) {
            $cache = Join-Path $profile.FullName 'cache2\entries'
            if (Test-Path -LiteralPath $cache) { [void]$paths.Add($cache) }
        }
    }
    return @($paths)
}

function Invoke-CleanerAction {
    param([string]$Action)
    switch ($Action) {
        'clean-scan' {
            Invoke-Logged 'Analyse espace recuperable' {
                $targets = @(
                    $env:TEMP,
                    (Join-Path $env:WINDIR 'Temp'),
                    (Join-Path $env:LOCALAPPDATA 'D3DSCache'),
                    (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'),
                    (Join-Path $env:LOCALAPPDATA 'CrashDumps')
                )
                foreach ($path in $targets) {
                    if (Test-Path -LiteralPath $path) {
                        $size = Get-DirectorySizeBytes $path
                        Write-Log ("{0}: {1:N1} Mo (estimation brute, certains fichiers sont utilises)." -f $path,($size / 1MB))
                    }
                }
            }
        }
        { $_ -in @('clean-user-temp','clean-windows-temp') } {
            $path = if ($Action -eq 'clean-user-temp') { $env:TEMP } else { Join-Path $env:WINDIR 'Temp' }
            $name = if ($Action -eq 'clean-user-temp') { 'Temporaires utilisateur' } else { 'Temporaires Windows' }
            if (Confirm-Action "Supprimer le contenu de $path ? Les fichiers verrouilles seront conserves.") {
                Invoke-Logged "Nettoyage $name" { Invoke-CleanerRoutine -Name $name -Paths @($path) -ContentsOnly }
            }
        }
        'clean-thumbnail' {
            $path = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
            $files = @(Get-ChildItem -LiteralPath $path -Filter 'thumbcache_*.db' -File -ErrorAction SilentlyContinue)
            if ($files.Count -eq 0) { Write-Log 'Aucun cache de miniatures accessible.'; return }
            if (Confirm-Action "Supprimer $($files.Count) base(s) de miniatures ? Windows les recreera.") {
                Invoke-Logged 'Nettoyage miniatures' { Invoke-CleanerRoutine -Name 'Miniatures Windows' -Paths @($files.FullName) }
            }
        }
        'clean-browser-cache' {
            $paths = @(Get-BrowserCachePaths)
            if ($paths.Count -eq 0) { Write-Log 'Aucun cache Edge, Chrome ou Firefox detecte.' 'WARN'; return }
            if (Confirm-Action 'Vider uniquement les caches de fichiers Edge, Chrome et Firefox ? Les cookies et mots de passe ne seront pas touches; fermez les navigateurs pour limiter les fichiers verrouilles.') {
                Invoke-Logged 'Nettoyage caches navigateurs' { Invoke-CleanerRoutine -Name 'Caches navigateurs' -Paths $paths -ContentsOnly }
            }
        }
        'clean-logs' {
            if (-not (Test-Path -LiteralPath $script:LogPath)) { Write-Log 'Aucun journal OnexTool a archiver.'; return }
            if (Confirm-Action 'Archiver puis vider uniquement le journal OnexTool ? Les journaux Windows ne seront pas effaces.') {
                Invoke-Logged 'Archivage journal OnexTool' {
                    $archiveDir = Join-Path $script:DataRoot 'Backups\Cleaner'
                    New-Item -ItemType Directory -Path $archiveDir -Force | Out-Null
                    $archive = Join-Path $archiveDir ('OnexTool-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
                    Copy-Item -LiteralPath $script:LogPath -Destination $archive -ErrorAction Stop
                    Set-Content -LiteralPath $script:LogPath -Value '' -Encoding UTF8 -ErrorAction Stop
                    if ($null -ne $script:LogBox -and -not $script:LogBox.IsDisposed) { $script:LogBox.Clear() }
                    Write-CleanerHistory -Name 'Journal OnexTool archive' -Bytes 0 -Items 1
                    Write-Log "Journal archive : $archive" 'SUCCESS'
                }
            }
        }
        'clean-crash' {
            $path = Join-Path $env:LOCALAPPDATA 'CrashDumps'
            if (Confirm-Action 'Supprimer les vidages de plantage de votre profil ? Les vidages Windows globaux ne sont pas touches.') {
                Invoke-Logged 'Nettoyage vidages utilisateur' { Invoke-CleanerRoutine -Name 'Vidages utilisateur' -Paths @($path) -ContentsOnly }
            }
        }
        'clean-prefetch' {
            $path = Join-Path $env:WINDIR 'Prefetch'
            $files = @(Get-ChildItem -LiteralPath $path -Filter '*.pf' -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) })
            if ($files.Count -eq 0) { Write-Log 'Aucun fichier Prefetch de plus de 30 jours.'; return }
            $labels = @{}; foreach ($file in $files) { $labels[("{0} - {1:N1} Mo" -f $file.Name,($file.Length / 1MB))] = $file.FullName }
            $selected = Show-SelectionDialog 'Prefetch ancien' 'Option prudente : selectionnez uniquement les fichiers >30 jours. Une copie est sauvegardee; Windows reconstruira le cache.' @($labels.Keys | Sort-Object)
            if ($selected.Count -and (Confirm-AdvancedAction "archiver puis supprimer $($selected.Count) fichier(s) Prefetch ancien(s) ? Le prochain demarrage peut etre plus lent.")) {
                Invoke-Logged 'Nettoyage Prefetch ancien' {
                    $backupDir = Join-Path $script:DataRoot 'Backups\Cleaner\Prefetch'
                    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                    foreach ($label in $selected) {
                        $source = $labels[$label]
                        $destination = Join-Path $backupDir ([IO.Path]::GetFileName($source))
                        Copy-Item -LiteralPath $source -Destination $destination -Force -ErrorAction Stop
                        Remove-Item -LiteralPath $source -Force -ErrorAction Stop
                    }
                    Write-CleanerHistory -Name 'Prefetch ancien' -Bytes 0 -Items $selected.Count
                    Write-Log "Copies de restauration : $backupDir" 'SUCCESS'
                }
            }
        }
        'clean-recycle-bin' {
            if (Confirm-Action 'Vider la Corbeille de tous les lecteurs ? Cette action est definitive.') {
                Invoke-Logged 'Vider la Corbeille' {
                    Clear-RecycleBin -Force -ErrorAction Stop
                    Write-CleanerHistory -Name 'Corbeille' -Bytes 0 -Items 1
                }
            }
        }
        'clean-large-scan' {
            $folder = Show-FolderPrompt 'Choisissez un dossier a analyser pour les fichiers de plus de 500 Mo.'
            if ($folder) {
                Invoke-Logged 'Recherche de gros fichiers' {
                    $files = @(Get-ChildItem -LiteralPath $folder -File -Recurse -Force -ErrorAction SilentlyContinue |
                        Where-Object { $_.Length -ge 500MB } | Sort-Object Length -Descending | Select-Object -First 100)
                    if ($files.Count -eq 0) { Write-Log 'Aucun fichier de 500 Mo ou plus detecte.' }
                    foreach ($file in $files) { Write-Log ("{0:N1} Mo - {1}" -f ($file.Length / 1MB),$file.FullName) }
                    Write-Log 'Analyse uniquement : aucun gros fichier n''a ete supprime.'
                }
            }
        }
        'disk-analysis' {
            Invoke-Logged 'Analyse espace disque' {
                Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter } |
                    Select-Object DriveLetter,FileSystemLabel,FileSystem,HealthStatus,OperationalStatus,
                        @{Name='SizeGB';Expression={[Math]::Round($_.Size / 1GB,1)}},
                        @{Name='FreeGB';Expression={[Math]::Round($_.SizeRemaining / 1GB,1)}} |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'clean-windows' { Invoke-Logged 'Outil Nettoyage de disque' { Start-Process cleanmgr.exe -ErrorAction Stop } }
        'clean-downloads' {
            $folder = Join-Path $env:USERPROFILE 'Downloads'
            $entries = @(Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue)
            if ($entries.Count -eq 0) { Write-Log 'Le dossier Telechargements est vide ou inaccessible.'; return }
            $labels = @{}
            foreach ($entry in $entries) {
                $size = if ($entry.PSIsContainer) { Get-DirectorySizeBytes $entry.FullName } else { [long]$entry.Length }
                $label = "{0} - {1:N1} Mo - {2}" -f $entry.LastWriteTime,($size / 1MB),$entry.Name
                $labels[$label] = $entry.FullName
            }
            $selected = Show-SelectionDialog 'Telechargements' 'Selectionnez les elements a envoyer dans la Corbeille.' @($labels.Keys | Sort-Object)
            if ($selected.Count -and (Confirm-Action "Envoyer $($selected.Count) element(s) selectionne(s) vers la Corbeille ?")) {
                Invoke-Logged 'Nettoyage Telechargements' {
                    $paths = @($selected | ForEach-Object { $labels[$_] })
                    Invoke-CleanerRoutine -Name 'Telechargements' -Paths $paths -Recycle
                }
            }
        }
        'clean-open-downloads' { Invoke-Logged 'Ouverture Telechargements' { Start-Process explorer.exe -ArgumentList (Join-Path $env:USERPROFILE 'Downloads') -ErrorAction Stop } }
        'clean-open-temp' { Invoke-Logged 'Ouverture fichiers temporaires utilisateur' { Start-Process explorer.exe -ArgumentList $env:TEMP -ErrorAction Stop } }
        'clean-delivery' { Invoke-Logged 'Parametres stockage Windows' { Start-Process 'ms-settings:storagesense' -ErrorAction Stop } }
        'clean-history' {
            if (-not (Test-Path -LiteralPath $script:CleanerHistoryPath)) { Write-Log 'Aucun historique de nettoyage.'; return }
            Get-Content -LiteralPath $script:CleanerHistoryPath -Tail 100 -ErrorAction Stop | ForEach-Object { Write-Log ([string]$_) }
        }
        'clean-auto-enable' {
            if (-not (Confirm-AdvancedAction 'planifier un nettoyage hebdomadaire des seuls fichiers temporaires utilisateur ages de plus de 7 jours ?')) { return }
            Invoke-Logged 'Planification nettoyage temporaire' {
                $taskDir = Join-Path $script:DataRoot 'Tasks'
                New-Item -ItemType Directory -Path $taskDir -Force | Out-Null
                $taskScript = Join-Path $taskDir 'UserTempCleanup.ps1'
                $historyPath = $script:CleanerHistoryPath.Replace("'","''")
                $scriptText = @"
`$ErrorActionPreference = 'SilentlyContinue'
`$cutoff = (Get-Date).AddDays(-7)
`$root = `$env:TEMP
`$removed = 0
`$bytes = 0
`$errors = New-Object System.Collections.ArrayList
foreach (`$item in Get-ChildItem -LiteralPath `$root -Force -ErrorAction SilentlyContinue) {
    if (`$item.LastWriteTime -lt `$cutoff) {
        try {
            if (`$item.PSIsContainer) {
                `$size = (Get-ChildItem -LiteralPath `$item.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                Remove-Item -LiteralPath `$item.FullName -Recurse -Force -ErrorAction Stop
            } else {
                `$size = `$item.Length
                Remove-Item -LiteralPath `$item.FullName -Force -ErrorAction Stop
            }
            `$bytes += [long]`$size
            `$removed++
        } catch {
            [void]`$errors.Add(("{0}: {1}" -f `$item.FullName,`$_.Exception.Message))
        }
    }
}
([pscustomobject]@{Time=(Get-Date).ToString('o');Operation='Nettoyage automatique TEMP';Items=`$removed;EstimatedBytes=`$bytes;Failed=`$errors.Count;Errors=@(`$errors.ToArray())} | ConvertTo-Json -Compress) | Add-Content -LiteralPath '$historyPath' -Encoding UTF8
"@
                [System.IO.File]::WriteAllText($taskScript,$scriptText,(New-Object System.Text.UTF8Encoding($true)))
                $taskCommand = '"{0}" -NoProfile -WindowStyle Hidden -File "{1}"' -f (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'),$taskScript
                Invoke-External 'schtasks.exe' @('/Create','/TN',$script:CleanerTaskName,'/SC','WEEKLY','/D','SUN','/ST','03:00','/TR',$taskCommand,'/F')
                Write-Log "Tache hebdomadaire creee; script : $taskScript" 'SUCCESS'
            }
        }
        'clean-auto-disable' {
            if (Confirm-Action 'Supprimer la tache hebdomadaire OnexTool de nettoyage TEMP ?') {
                Invoke-Logged 'Suppression nettoyage automatique' {
                    Invoke-External 'schtasks.exe' @('/Delete','/TN',$script:CleanerTaskName,'/F')
                }
            }
        }
        'clean-custom' {
            $folder = Show-FolderPrompt 'Choisissez le dossier contenant les fichiers a examiner.'
            if ($folder) {
                $entries = @(Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue)
                $labels = @{}
                foreach ($entry in $entries) {
                    $size = if ($entry.PSIsContainer) { Get-DirectorySizeBytes $entry.FullName } else { [long]$entry.Length }
                    $labels[("{0:N1} Mo - {1}" -f ($size / 1MB),$entry.Name)] = $entry.FullName
                }
                $selected = Show-SelectionDialog 'Nettoyage personnalise' 'Les elements choisis seront envoyes dans la Corbeille.' @($labels.Keys | Sort-Object)
                if ($selected.Count -and (Confirm-Action "Envoyer $($selected.Count) element(s) vers la Corbeille ?")) {
                    Invoke-Logged 'Nettoyage personnalise' {
                        $paths = @($selected | ForEach-Object { $labels[$_] })
                        Invoke-CleanerRoutine -Name 'Nettoyage personnalise' -Paths $paths -Recycle
                    }
                }
            }
        }
        default { throw "Action Cleaner non geree : $Action" }
    }
}

function Get-SelectedNetworkAdapter {
    $adapters = @(Get-NetAdapter -ErrorAction Stop)
    if ($adapters.Count -eq 0) { throw 'Aucune interface reseau detectee.' }
    $map = @{}
    foreach ($adapter in $adapters) {
        $label = "{0} - {1} [{2}]" -f $adapter.Name,$adapter.InterfaceDescription,$adapter.Status
        $map[$label] = $adapter
    }
    $selected = Show-SelectionDialog 'Interface reseau' 'Selectionnez une interface.' @($map.Keys | Sort-Object)
    if ($selected.Count -eq 0) { return $null }
    return $map[$selected[0]]
}

function Save-NetworkDnsBackup {
    param($Adapter)
    $backupDir = Join-Path $script:DataRoot 'Backups\NetworkDns'
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    $dns = @(Get-DnsClientServerAddress -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop |
        Select-Object AddressFamily,ServerAddresses)
    $record = [pscustomobject]@{
        InterfaceIndex = $Adapter.ifIndex
        InterfaceAlias = $Adapter.Name
        Dns = $dns
        Created = (Get-Date).ToString('o')
    }
    $path = Join-Path $backupDir ('dns-{0}-{1}.json' -f $Adapter.ifIndex,(Get-Date -Format 'yyyyMMdd-HHmmss'))
    $record | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
    Write-Log "Sauvegarde DNS : $path" 'SUCCESS'
    return $path
}

function Invoke-NetworkAction {
    param([string]$Action)
    switch ($Action) {
        'net-ping' {
            $hostName = Show-TextPrompt 'Test Ping' 'Nom d''hote ou adresse IP a tester :' '1.1.1.1'
            if ($hostName) {
                Invoke-Logged "Ping $hostName" {
                    $results = @(Test-Connection -ComputerName $hostName -Count 5 -ErrorAction SilentlyContinue)
                    if ($results.Count -eq 0) { Write-Log "Aucune reponse de $hostName." 'WARN'; return }
                    $times = @($results | ForEach-Object { if ($_.ResponseTime) { $_.ResponseTime } else { $_.Latency } } | Where-Object { $null -ne $_ })
                    Write-Log ("{0} reponse(s); latence moyenne {1:N1} ms." -f $results.Count,(($times | Measure-Object -Average).Average))
                    $results | ForEach-Object { Write-Log ($_ | Format-List | Out-String) }
                }
            }
        }
        'net-packetloss' {
            Invoke-Logged 'Mesure perte de paquets' {
                $target = Show-TextPrompt 'Perte de paquets' 'Cible a tester :' '1.1.1.1'
                if (-not $target) { return }
                $results = @(Test-Connection -ComputerName $target -Count 20 -ErrorAction SilentlyContinue)
                $lost = 20 - $results.Count
                $avg = if ($results.Count -gt 0) { ($results | Measure-Object -Property ResponseTime -Average).Average } else { 0 }
                Write-Log ("Cible {0}: {1}/20 reponses, perte {2:N0}%, latence moyenne {3:N1} ms." -f $target,$results.Count,(100 * $lost / 20),$avg)
            }
        }
        'net-dns' {
            $hostName = Show-TextPrompt 'Analyse DNS' 'Nom d''hote a resoudre :' 'www.microsoft.com'
            if ($hostName) {
                Invoke-Logged "Resolution DNS $hostName" {
                    Resolve-DnsName -Name $hostName -ErrorAction Stop |
                        Select-Object Name,Type,IPAddress,NameHost,Server |
                        ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
                }
            }
        }
        'net-dns-change' {
            $adapter = Get-SelectedNetworkAdapter
            if ($null -eq $adapter) { return }
            $mode = Show-SelectionDialog 'DNS' 'Choisissez une configuration.' @('Automatique (DHCP)','Cloudflare IPv4','Google IPv4','Adresses personnalisees')
            if ($mode.Count -eq 0) { return }
            $servers = switch ($mode[0]) {
                'Automatique (DHCP)' { @() }
                'Cloudflare IPv4' { @('1.1.1.1','1.0.0.1') }
                'Google IPv4' { @('8.8.8.8','8.8.4.4') }
                'Adresses personnalisees' {
                    $text = Show-TextPrompt 'DNS personnalise' 'Adresses IP, separees par des virgules :'
                    if (-not $text) { return }
                    $parsed = @()
                    foreach ($address in $text.Split(',')) {
                        $ip = $null
                        if (-not [System.Net.IPAddress]::TryParse($address.Trim(),[ref]$ip)) { throw "Adresse DNS invalide : $address" }
                        if ($ip.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { throw 'Les DNS personnalises de cette action doivent etre des adresses IPv4.' }
                        $parsed += $ip.ToString()
                    }
                    $parsed
                }
            }
            if (-not (Confirm-AdvancedAction "modifier les DNS de $($adapter.Name) ? La configuration actuelle sera sauvegardee.")) { return }
            Invoke-Logged 'Modification DNS' {
                Save-NetworkDnsBackup -Adapter $adapter | Out-Null
                if ($servers.Count -eq 0) {
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop
                } else {
                    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $servers -ErrorAction Stop
                    $actual = @(Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop |
                        Select-Object -ExpandProperty ServerAddresses)
                    if (@(Compare-Object ($servers | Sort-Object) ($actual | Sort-Object)).Count -gt 0) {
                        throw 'Windows n''a pas confirme les serveurs DNS demandes.'
                    }
                }
                $verified = Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ErrorAction Stop
                Write-Log ("DNS apres modification : {0}" -f (($verified | ForEach-Object { $_.ServerAddresses -join ', ' }) -join '; ')) 'SUCCESS'
            }
        }
        'net-dns-restore' {
            $dir = Join-Path $script:DataRoot 'Backups\NetworkDns'
            $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue)
            if ($files.Count -eq 0) { Write-Log 'Aucune sauvegarde DNS disponible.' 'WARN'; return }
            $map = @{}; foreach ($file in $files) { $map[$file.Name] = $file.FullName }
            $selected = Show-SelectionDialog 'Sauvegardes DNS' 'Selectionnez une sauvegarde a restaurer.' @($map.Keys | Sort-Object -Descending)
            if ($selected.Count -and (Confirm-Action 'Restaurer la configuration DNS sauvegardee ?')) {
                Invoke-Logged 'Restauration DNS' {
                    $snapshot = Get-Content -LiteralPath $map[$selected[0]] -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                    $adapter = Get-NetAdapter -InterfaceIndex $snapshot.InterfaceIndex -ErrorAction Stop
                    $dns = @($snapshot.Dns | ForEach-Object { $_.ServerAddresses })
                    if ($dns.Count -eq 0) {
                        Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop
                    } else {
                        Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $dns -ErrorAction Stop
                    }
                    Write-Log "DNS restaure pour $($adapter.Name)." 'SUCCESS'
                }
            }
        }
        'net-interfaces' {
            Invoke-Logged 'Informations interfaces reseau' {
                Get-NetAdapter -ErrorAction Stop | Select-Object Name,InterfaceDescription,Status,LinkSpeed,MacAddress,ifIndex |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'net-active' {
            Invoke-Logged 'Connexions TCP actives' {
                $connections = @(Get-NetTCPConnection -State Established -ErrorAction Stop |
                    Select-Object -First 100 LocalAddress,LocalPort,RemoteAddress,RemotePort,OwningProcess)
                foreach ($connection in $connections) {
                    $process = Get-Process -Id $connection.OwningProcess -ErrorAction SilentlyContinue
                    Write-Log ("{0}:{1} -> {2}:{3} | PID {4} {5}" -f $connection.LocalAddress,$connection.LocalPort,$connection.RemoteAddress,$connection.RemotePort,$connection.OwningProcess,$process.ProcessName)
                }
                Write-Log ("{0} connexion(s) affichee(s), maximum 100." -f $connections.Count)
            }
        }
        'net-ips' {
            Invoke-Logged 'Adresses IP' {
                Get-NetIPAddress -ErrorAction Stop | Where-Object { $_.AddressState -ne 'Invalid' } |
                    Select-Object InterfaceAlias,AddressFamily,IPAddress,PrefixLength,PrefixOrigin,SuffixOrigin |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'net-speed' {
            if (-not (Confirm-Action 'Telecharger 5 Mo depuis speed.cloudflare.com pour mesurer le debit ? Aucune donnee personnelle n''est envoyee.')) { return }
            Invoke-Logged 'Test de debit internet' {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $client = New-Object System.Net.WebClient
                $watch = [Diagnostics.Stopwatch]::StartNew()
                try { $data = $client.DownloadData('https://speed.cloudflare.com/__down?bytes=5000000') }
                finally { $client.Dispose() }
                $watch.Stop()
                if ($data.Length -eq 0 -or $watch.Elapsed.TotalSeconds -le 0) { throw 'Le test de debit n''a retourne aucune donnee exploitable.' }
                $mbps = ($data.Length * 8) / $watch.Elapsed.TotalSeconds / 1000000
                Write-Log ("Debit descendant mesure : {0:N2} Mbit/s sur {1:N1} Mo en {2:N2} s." -f $mbps,($data.Length / 1MB),$watch.Elapsed.TotalSeconds) 'SUCCESS'
            }
        }
        'net-quality' {
            Invoke-Logged 'Qualite reseau multi-cible' {
                foreach ($target in @('1.1.1.1','8.8.8.8')) {
                    $results = @(Test-Connection -ComputerName $target -Count 5 -ErrorAction SilentlyContinue)
                    $loss = 100 * (5 - $results.Count) / 5
                    $avg = if ($results.Count -gt 0) { ($results | Measure-Object -Property ResponseTime -Average).Average } else { 0 }
                    Write-Log ("{0}: perte {1:N0}%, latence moyenne {2:N1} ms." -f $target,$loss,$avg)
                }
            }
        }
        'net-dhcp' {
            Invoke-Logged 'Diagnostic DHCP' {
                Get-NetIPInterface -ErrorAction Stop |
                    Select-Object InterfaceAlias,AddressFamily,Dhcp,ConnectionState,InterfaceMetric |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
                $service = Get-Service Dhcp -ErrorAction SilentlyContinue
                if ($service) { Write-Log "Service DHCP : $($service.Status), demarrage $($service.StartType)" }
            }
        }
        'net-gateway' {
            Invoke-Logged 'Diagnostic passerelle' {
                $routes = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Sort-Object RouteMetric)
                if ($routes.Count -eq 0) { Write-Log 'Aucune passerelle IPv4 par defaut detectee.' 'WARN'; return }
                foreach ($route in $routes) {
                    Write-Log "Interface $($route.InterfaceAlias), passerelle $($route.NextHop), metrique $($route.RouteMetric)"
                    if ($route.NextHop -ne '0.0.0.0') {
                        $reply = Test-Connection -ComputerName $route.NextHop -Count 3 -ErrorAction SilentlyContinue
                        Write-Log ("Reponses passerelle : {0}/3." -f @($reply).Count)
                    }
                }
            }
        }
        'net-tcp-view' {
            Invoke-Logged 'Diagnostic TCP' {
                Invoke-External 'netsh.exe' @('int','tcp','show','global')
                if (Get-Command Get-NetTCPSetting -ErrorAction SilentlyContinue) {
                    Get-NetTCPSetting -ErrorAction Stop | Select-Object SettingName,AutoTuningLevelLocal,ScalingHeuristics |
                        ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
                }
            }
        }
        'net-tcp-normal' {
            if (-not (Confirm-AdvancedAction 'retablir le niveau normal d''auto-ajustement TCP du profil Internet ? La valeur precedemment active sera sauvegardee.')) { return }
            Invoke-Logged 'Auto-ajustement TCP normal' {
                $setting = Get-NetTCPSetting -SettingName Internet -ErrorAction Stop
                $backupDir = Join-Path $script:DataRoot 'Backups\NetworkTcp'
                New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                $backup = Join-Path $backupDir ('tcp-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
                [pscustomobject]@{ SettingName='Internet'; AutoTuningLevelLocal=[string]$setting.AutoTuningLevelLocal } |
                    ConvertTo-Json | Set-Content -LiteralPath $backup -Encoding UTF8
                Set-NetTCPSetting -SettingName Internet -AutoTuningLevelLocal Normal -ErrorAction Stop
                $verified = Get-NetTCPSetting -SettingName Internet -ErrorAction Stop
                if ([string]$verified.AutoTuningLevelLocal -ne 'Normal') { throw 'Le reglage TCP normal n''est pas confirme.' }
                Write-Log "TCP normal confirme; sauvegarde : $backup" 'SUCCESS'
            }
        }
        'net-tcp-restore' {
            $dir = Join-Path $script:DataRoot 'Backups\NetworkTcp'
            $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue)
            if ($files.Count -eq 0) { Write-Log 'Aucune sauvegarde TCP disponible.' 'WARN'; return }
            $map = @{}; foreach ($file in $files) { $map[$file.Name] = $file.FullName }
            $selected = Show-SelectionDialog 'Sauvegardes TCP' 'Selectionnez le profil TCP a restaurer.' @($map.Keys | Sort-Object -Descending)
            if ($selected.Count -and (Confirm-AdvancedAction 'restaurer le niveau TCP sauvegarde ?')) {
                Invoke-Logged 'Restauration TCP' {
                    $saved = Get-Content -LiteralPath $map[$selected[0]] -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                    Set-NetTCPSetting -SettingName $saved.SettingName -AutoTuningLevelLocal $saved.AutoTuningLevelLocal -ErrorAction Stop
                    $check = Get-NetTCPSetting -SettingName $saved.SettingName -ErrorAction Stop
                    if ([string]$check.AutoTuningLevelLocal -ne [string]$saved.AutoTuningLevelLocal) { throw 'La restauration TCP n''est pas confirmee.' }
                }
            }
        }
        'net-ipv6' {
            Invoke-Logged 'Diagnostic IPv4/IPv6' {
                Get-NetAdapterBinding -ComponentID ms_tcpip6 -ErrorAction Stop |
                    Select-Object Name,DisplayName,Enabled |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
                Get-NetIPInterface -ErrorAction Stop |
                    Select-Object InterfaceAlias,AddressFamily,Dhcp,ConnectionState |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
                Write-Log 'IPv6 n''est pas desactive automatiquement.'
            }
        }
        'net-report' {
            Invoke-Logged 'Export rapport reseau' {
                $report = [pscustomobject]@{
                    Created = (Get-Date).ToString('o')
                    Adapters = @(Get-NetAdapter -ErrorAction Stop | Select-Object Name,InterfaceDescription,Status,LinkSpeed,MacAddress,ifIndex)
                    Addresses = @(Get-NetIPAddress -ErrorAction Stop | Select-Object InterfaceAlias,AddressFamily,IPAddress,PrefixLength,PrefixOrigin)
                    Routes = @(Get-NetRoute -ErrorAction Stop | Select-Object InterfaceAlias,DestinationPrefix,NextHop,RouteMetric)
                    Dns = @(Get-DnsClientServerAddress -ErrorAction Stop | Select-Object InterfaceAlias,AddressFamily,ServerAddresses)
                }
                Export-ObjectReport -Name 'Network' -Data $report | Out-Null
            }
        }
        'net-profile' {
            Invoke-Logged 'Profils DNS disponibles' {
                $dir = Join-Path $script:ProfilesPath 'Network'
                $profiles = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue)
                if ($profiles.Count -eq 0) { Write-Log 'Aucun profil DNS personnalise.'; return }
                foreach ($profile in $profiles) {
                    $data = Get-Content -LiteralPath $profile.FullName -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                    Write-Log ("{0} | interface {1} | DNS {2}" -f $data.Name,$data.InterfaceAlias,(@($data.ServerAddresses) -join ', '))
                }
            }
        }
        'net-profile-save' {
            $adapter = Get-SelectedNetworkAdapter
            if ($null -eq $adapter) { return }
            $name = Show-TextPrompt 'Nouveau profil DNS' 'Nom du profil :' 'DNS maison'
            if (-not $name) { return }
            if ($name.Length -gt 40 -or $name -notmatch '^[\w -]+$') { throw 'Nom de profil invalide.' }
            Invoke-Logged 'Sauvegarde profil DNS' {
                $addresses = @(Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses
                $dir = Join-Path $script:ProfilesPath 'Network'
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                $profilePath = Join-Path $dir ($name.Trim() + '.json')
                [pscustomobject]@{ Name=$name.Trim(); InterfaceAlias=$adapter.Name; ServerAddresses=$addresses; Created=(Get-Date).ToString('o') } |
                    ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $profilePath -Encoding UTF8 -ErrorAction Stop
                Write-Log "Profil DNS enregistre : $profilePath" 'SUCCESS'
            }
        }
        'net-profile-apply' {
            $dir = Join-Path $script:ProfilesPath 'Network'
            $profiles = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue)
            if ($profiles.Count -eq 0) { Write-Log 'Aucun profil DNS a appliquer.' 'WARN'; return }
            $map = @{}; foreach ($profile in $profiles) { $map[$profile.BaseName] = $profile.FullName }
            $selected = Show-SelectionDialog 'Profils DNS' 'Selectionnez le profil a appliquer.' @($map.Keys)
            if ($selected.Count -and (Confirm-AdvancedAction "appliquer le profil DNS $($selected[0]) ? La configuration precedente sera sauvegardee.")) {
                Invoke-Logged 'Application profil DNS' {
                    $profile = Get-Content -LiteralPath $map[$selected[0]] -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                    $adapter = Get-NetAdapter -Name $profile.InterfaceAlias -ErrorAction Stop
                    Save-NetworkDnsBackup -Adapter $adapter | Out-Null
                    if (@($profile.ServerAddresses).Count -eq 0) {
                        Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses -ErrorAction Stop
                    } else {
                        Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses @($profile.ServerAddresses) -ErrorAction Stop
                    }
                    Write-Log "Profil DNS applique a $($adapter.Name)." 'SUCCESS'
                }
            }
        }
        { $_ -in @('net-category-public','net-category-private') } {
            $category = if ($Action -eq 'net-category-public') { 'Public' } else { 'Private' }
            $profiles = @(Get-NetConnectionProfile -ErrorAction Stop)
            if ($profiles.Count -eq 0) { Write-Log 'Aucun profil reseau actif.' 'WARN'; return }
            $map = @{}; foreach ($profile in $profiles) { $map["$($profile.Name) - $($profile.InterfaceAlias) [$($profile.NetworkCategory)]"] = $profile }
            $selected = Show-SelectionDialog 'Categorie reseau' 'Changer la categorie de cette connexion modifie sa visibilite sur le reseau.' @($map.Keys)
            if ($selected.Count -and (Confirm-AdvancedAction "definir la connexion comme $category ?")) {
                Invoke-Logged "Categorie reseau $category" {
                    $profile = $map[$selected[0]]
                    $backupDir = Join-Path $script:DataRoot 'Backups\NetworkProfile'
                    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                    [pscustomobject]@{ InterfaceIndex=$profile.InterfaceIndex; InterfaceAlias=$profile.InterfaceAlias; NetworkCategory=[string]$profile.NetworkCategory; Created=(Get-Date).ToString('o') } |
                        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $backupDir ('profile-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))) -Encoding UTF8
                    Set-NetConnectionProfile -InterfaceIndex $profile.InterfaceIndex -NetworkCategory $category -ErrorAction Stop
                    Write-Log "Categorie reseau appliquee : $category" 'SUCCESS'
                }
            }
        }
        'net-profile-restore' {
            $dir = Join-Path $script:DataRoot 'Backups\NetworkProfile'
            $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue)
            if ($files.Count -eq 0) { Write-Log 'Aucune sauvegarde de profil reseau disponible.' 'WARN'; return }
            $map = @{}; foreach ($file in $files) { $map[$file.Name] = $file.FullName }
            $selected = Show-SelectionDialog 'Sauvegardes profil reseau' 'Selectionnez une configuration a restaurer.' @($map.Keys | Sort-Object -Descending)
            if ($selected.Count -and (Confirm-AdvancedAction 'restaurer la categorie reseau sauvegardee ?')) {
                Invoke-Logged 'Restauration categorie reseau' {
                    $saved = Get-Content -LiteralPath $map[$selected[0]] -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                    Set-NetConnectionProfile -InterfaceIndex $saved.InterfaceIndex -NetworkCategory $saved.NetworkCategory -ErrorAction Stop
                    Write-Log "Categorie reseau restauree : $($saved.NetworkCategory)" 'SUCCESS'
                }
            }
        }
        'net-renew' {
            if (Confirm-Action ("Renouveler les baux IPv4 DHCP ? La connexion peut etre interrompue bri$([char]0x00E8)vement.")) {
                Invoke-Logged 'Renouvellement DHCP' { Invoke-External 'ipconfig.exe' @('/renew') }
            }
        }
        'net-release' {
            if (Confirm-AdvancedAction 'liberer le bail IPv4 DHCP ? La connexion peut etre interrompue jusqu''au renouvellement.') {
                Invoke-Logged 'Liberation bail DHCP' { Invoke-External 'ipconfig.exe' @('/release') }
            }
        }
        default { throw "Action reseau non geree : $Action" }
    }
}

function Invoke-SystemAction {
    param([string]$Action)
    switch ($Action) {
        'system-os-info' {
            Invoke-Logged 'Informations Windows' {
                $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
                $computer = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
                Write-Log (("Nom={0}; Edition={1}; Version={2}; Build={3}; Installation={4}; Demarrage={5}" -f
                    $computer.Name,$os.Caption,$os.Version,$os.BuildNumber,$os.InstallDate,$os.LastBootUpTime))
                Write-Log ("Uptime : {0}" -f ((Get-Date) - $os.LastBootUpTime))
                try { Write-Log ("Edition DISM : {0}" -f (Get-WindowsEdition -Online -ErrorAction Stop).Edition) } catch { Write-Log $_.Exception.Message 'WARN' }
            }
        }
        'system-cpu' {
            Invoke-Logged 'Informations processeur' {
                Get-CimInstance Win32_Processor -ErrorAction Stop |
                    Select-Object Name,Manufacturer,NumberOfCores,NumberOfLogicalProcessors,MaxClockSpeed,L2CacheSize,L3CacheSize,VirtualizationFirmwareEnabled |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'system-gpu' {
            Invoke-Logged 'Informations graphiques' {
                Get-CimInstance Win32_VideoController -ErrorAction Stop |
                    Select-Object Name,DriverVersion,DriverDate,AdapterRAM,VideoModeDescription,CurrentRefreshRate |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'system-memory' {
            Invoke-Logged 'Informations memoire' {
                $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
                Write-Log ("RAM visible : {0:N1} Go; libre : {1:N1} Go." -f ($os.TotalVisibleMemorySize / 1MB),($os.FreePhysicalMemory / 1MB))
                Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop |
                    Select-Object DeviceLocator,Manufacturer,Capacity,Speed,ConfiguredClockSpeed,PartNumber |
                    ForEach-Object { $_.Capacity = [Math]::Round($_.Capacity / 1GB,1); Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'system-mainboard' {
            Invoke-Logged 'Informations carte mere' {
                Get-CimInstance Win32_BaseBoard -ErrorAction Stop |
                    Select-Object Manufacturer,Product,Version,SerialNumber |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'system-bios' {
            Invoke-Logged 'Informations BIOS' {
                Get-CimInstance Win32_BIOS -ErrorAction Stop |
                    Select-Object Manufacturer,Name,SMBIOSBIOSVersion,ReleaseDate,SerialNumber |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
                try { Write-Log ("Firmware : {0}" -f (Get-ComputerInfo -Property BiosFirmwareType -ErrorAction Stop).BiosFirmwareType) }
                catch { Write-Log "Type firmware indisponible : $($_.Exception.Message)" 'WARN' }
            }
        }
        'system-storage' {
            Invoke-Logged 'Informations stockage' {
                Get-Disk -ErrorAction Stop |
                    Select-Object Number,FriendlyName,BusType,PartitionStyle,OperationalStatus,HealthStatus,
                        @{Name='SizeGB';Expression={[Math]::Round($_.Size / 1GB,1)}} |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
                Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter } |
                    Select-Object DriveLetter,FileSystem,HealthStatus,
                        @{Name='SizeGB';Expression={[Math]::Round($_.Size / 1GB,1)}},
                        @{Name='FreeGB';Expression={[Math]::Round($_.SizeRemaining / 1GB,1)}} |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'system-smart' {
            Invoke-Logged 'Etat SMART disponible' {
                if (-not (Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue)) { throw 'Les cmdlets de stockage Windows ne sont pas disponibles.' }
                $disks = @(Get-PhysicalDisk -ErrorAction Stop)
                foreach ($disk in $disks) {
                    Write-Log ("{0}: sante {1}, operation {2}, taille {3:N1} Go" -f $disk.FriendlyName,$disk.HealthStatus,($disk.OperationalStatus -join ', '),($disk.Size / 1GB))
                    try {
                        $counter = $disk | Get-StorageReliabilityCounter -ErrorAction Stop
                        Write-Log ("Temperature {0} C; heures {1}; erreurs lecture {2}; erreurs ecriture {3}" -f $counter.Temperature,$counter.PowerOnHours,$counter.ReadErrorsTotal,$counter.WriteErrorsTotal)
                    } catch { Write-Log "Compteurs SMART non exposes par ce disque/controleur : $($_.Exception.Message)" 'WARN' }
                }
            }
        }
        'system-temperature' {
            Invoke-Logged 'Sondes thermiques ACPI' {
                try {
                    $zones = @(Get-CimInstance -Namespace 'root/wmi' -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop)
                    if ($zones.Count -eq 0) { Write-Log 'Aucune sonde ACPI exposee.' 'WARN'; return }
                    foreach ($zone in $zones) {
                        $celsius = ($zone.CurrentTemperature / 10) - 273.15
                        Write-Log ("{0}: {1:N1} C (sonde ACPI; ne represente pas necessairement le CPU/GPU)." -f $zone.InstanceName,$celsius)
                    }
                } catch { Write-Log "Sondes thermiques non disponibles : $($_.Exception.Message)" 'WARN' }
            }
        }
        'system-drivers' {
            Invoke-Logged 'Inventaire pilotes signes' {
                $drivers = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop |
                    Sort-Object DeviceName | Select-Object -First 150 DeviceName,DriverProviderName,DriverVersion,DriverDate,IsSigned)
                foreach ($driver in $drivers) { Write-Log ("{0} | {1} | {2} | {3}" -f $driver.DeviceName,$driver.DriverProviderName,$driver.DriverVersion,$driver.DriverDate) }
                Write-Log ("{0} pilotes affiches (maximum 150)." -f $drivers.Count)
            }
        }
        'system-verify' {
            if (Confirm-Action 'Executer SFC /verifyonly ? Analyse sans reparation, peut durer plusieurs minutes.') {
                Invoke-Logged 'Verification SFC sans reparation' { Invoke-External 'sfc.exe' @('/verifyonly') }
            }
        }
        'system-restore-list' {
            Invoke-Logged 'Points de restauration' {
                $points = @(Get-ComputerRestorePoint -ErrorAction Stop)
                if ($points.Count -eq 0) { Write-Log 'Aucun point de restauration visible.' 'WARN'; return }
                foreach ($point in $points) { Write-Log ("{0} | {1} | {2}" -f $point.SequenceNumber,$point.CreationTime,$point.Description) }
            }
        }
        'system-restore-ui' { Invoke-Logged 'Assistant Restauration du systeme' { Start-Process rstrui.exe -ErrorAction Stop } }
        'system-partitions' {
            Invoke-Logged 'Partitions et volumes' {
                Get-Partition -ErrorAction Stop |
                    Select-Object DiskNumber,PartitionNumber,DriveLetter,Type,IsBoot,IsSystem,
                        @{Name='SizeGB';Expression={[Math]::Round($_.Size / 1GB,2)}} |
                    ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'system-installed' {
            Invoke-Logged 'Inventaire applications installees' {
                $apps = @(Get-InstalledProgramList)
                foreach ($app in ($apps | Select-Object -First 200)) { Write-Log ("{0} | {1} | {2}" -f $app.DisplayName,$app.DisplayVersion,$app.Publisher) }
                Write-Log ("{0} entree(s) detectee(s); maximum 200 affichees." -f $apps.Count)
            }
        }
        'system-processes' {
            Invoke-Logged 'Processus consommateurs' {
                Get-TopProcessList | ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'system-startup' {
            Invoke-Logged 'Commandes de demarrage' {
                $entries = @(Get-CimInstance Win32_StartupCommand -ErrorAction Stop)
                if ($entries.Count -eq 0) { Write-Log 'Aucune entree de demarrage WMI exposee.'; return }
                foreach ($entry in $entries) { Write-Log ("{0} | {1} | {2} | {3}" -f $entry.Name,$entry.Location,$entry.User,$entry.Command) }
            }
        }
        'system-services' {
            Invoke-Logged 'Services Windows sensibles' {
                foreach ($name in @('wuauserv','BITS','WinDefend','Dhcp','Dnscache','vgc','WSearch','SysMain')) {
                    $service = Get-CimInstance Win32_Service -Filter ("Name='{0}'" -f $name) -ErrorAction SilentlyContinue
                    if ($service) { Write-Log ("{0}: {1}, start={2}, compte={3}" -f $service.Name,$service.State,$service.StartMode,$service.StartName) }
                }
                Write-Log 'Diagnostic uniquement; aucun service n''a ete modifie.'
            }
        }
        'system-errors' {
            Invoke-Logged 'Erreurs systeme recentes' {
                Get-WinEvent -FilterHashtable @{ LogName='System'; Level=2; StartTime=(Get-Date).AddDays(-7) } -MaxEvents 40 -ErrorAction Stop |
                    ForEach-Object { Write-Log "$($_.TimeCreated) - $($_.ProviderName) - $($_.Id) - $($_.Message)" }
            }
        }
        'system-report' {
            Invoke-Logged 'Export rapport systeme' {
                $report = [ordered]@{
                    Created = (Get-Date).ToString('o')
                    OperatingSystem = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
                    Computer = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
                    Processor = @(Get-CimInstance Win32_Processor -ErrorAction Stop)
                    Memory = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop)
                    Graphics = @(Get-CimInstance Win32_VideoController -ErrorAction Stop)
                    BaseBoard = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
                    Bios = Get-CimInstance Win32_BIOS -ErrorAction Stop
                    Disks = @(Get-Disk -ErrorAction SilentlyContinue)
                    Volumes = @(Get-Volume -ErrorAction SilentlyContinue)
                    NetworkAdapters = @(Get-NetAdapter -ErrorAction SilentlyContinue)
                }
                Export-ObjectReport -Name 'System' -Data $report | Out-Null
            }
        }
        default { throw "Action Systeme non geree : $Action" }
    }
}

function Invoke-GamingAction {
    param([string]$Action)
    switch ($Action) {
        'gaming-gamebar-status' {
            Invoke-Logged 'Etat Xbox Game Bar' {
                foreach ($entry in @(
                    @{Path='HKCU:\Software\Microsoft\GameBar';Name='ShowStartupPanel'},
                    @{Path='HKCU:\Software\Microsoft\GameBar';Name='UseNexusForGameBarEnabled'},
                    @{Path='HKCU:\System\GameConfigStore';Name='GameDVR_Enabled'},
                    @{Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR';Name='AppCaptureEnabled'}
                )) {
                    $value = Get-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue
                    Write-Log ("{0}: {1}" -f $entry.Name, $(if ($value) { $value.($entry.Name) } else { 'valeur par defaut / absente' }))
                }
                Start-Process 'ms-settings:gaming-gamebar' -ErrorAction Stop
            }
        }
        { $_ -in @('gaming-gamebar-off','gaming-gamebar-on') } {
            $value = if ($Action -eq 'gaming-gamebar-off') { 0 } else { 1 }
            $description = if ($value -eq 0) { 'desactiver les captures en arriere-plan et ouvrir l''interface Xbox Game Bar' } else { 'retablir les captures Xbox Game Bar' }
            if (Confirm-AdvancedAction "$description ? Les valeurs precedentes sont sauvegardees.") {
                Invoke-Logged "Xbox Game Bar valeur $value" {
                    New-RestorePoint
                    Set-RegistryDword -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_Enabled' -Value $value
                    Set-RegistryDword -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' -Name 'AppCaptureEnabled' -Value $value
                    Write-Log 'Les changements peuvent demander une nouvelle ouverture de session.' 'WARN'
                } -NeedsRestart
            }
        }
        'gaming-graphics' { Invoke-Logged 'Parametres graphiques jeu' { Start-Process 'ms-settings:display-advancedgraphics' -ErrorAction Stop } }
        'gaming-hags' {
            Invoke-Logged 'Etat HAGS et parametres graphiques' {
                $path = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
                $value = Get-ItemProperty -LiteralPath $path -Name HwSchMode -ErrorAction SilentlyContinue
                if ($null -eq $value) { Write-Log 'HAGS : valeur non exposee; Windows peut gerer ce choix automatiquement.' }
                else { Write-Log "HwSchMode=$($value.HwSchMode) (valeur brute; l''option peut dependre du pilote)." }
                Start-Process 'ms-settings:display-advancedgraphics' -ErrorAction Stop
            }
        }
        'gaming-overlays' {
            Invoke-Logged 'Diagnostic overlays' {
                $names = @('GameBar','GameBarFTServer','Discord','Steam','EpicGamesLauncher','obs64','RadeonSoftware','NVIDIA Share','NVIDIA Overlay')
                $running = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $names -contains $_.ProcessName })
                if ($running.Count -eq 0) { Write-Log 'Aucun processus overlay connu en cours.' }
                foreach ($process in $running) { Write-Log ("{0} PID {1} RAM {2:N0} Mo" -f $process.ProcessName,$process.Id,($process.WorkingSet64 / 1MB)) }
                Write-Log 'Diagnostic uniquement; les overlays n''ont pas ete arretes.'
            }
        }
        'gaming-performance' {
            Invoke-Logged 'Instantane performances' {
                $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Measure-Object -Property LoadPercentage -Average
                $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
                Write-Log ("CPU moyen : {0:N0}% ; RAM disponible : {1:N1} Go sur {2:N1} Go." -f $cpu.Average,($os.FreePhysicalMemory / 1MB),($os.TotalVisibleMemorySize / 1MB))
                try {
                    $counter = Get-Counter '\GPU Engine(*)\Utilization Percentage' -ErrorAction Stop
                    $gpu = @($counter.CounterSamples | Where-Object { $_.CookedValue -gt 0 } | Sort-Object CookedValue -Descending | Select-Object -First 10)
                    if ($gpu.Count -eq 0) { Write-Log 'Compteur GPU disponible mais aucune activite exposee.' }
                    foreach ($sample in $gpu) { Write-Log ("{0}: {1:N1}%" -f $sample.InstanceName,$sample.CookedValue) }
                } catch { Write-Log 'Compteur GPU indisponible sur cette edition/langue/pilote; aucune estimation artificielle.' 'WARN' }
                Get-TopProcessList | Select-Object -First 10 | ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
            }
        }
        'gaming-latency' { Invoke-NetworkAction -Action 'net-quality' }
        'gaming-resource' { Invoke-Logged 'Moniteur de ressources' { Start-Process resmon.exe -ErrorAction Stop } }
        'gaming-startup' { Invoke-Logged 'Applications au demarrage' { Start-Process 'ms-settings:startupapps' -ErrorAction Stop } }
        'gaming-settings' { Invoke-Logged 'Parametres gaming Windows' { Start-Process 'ms-settings:gaming-gamebar' -ErrorAction Stop } }
        'gaming-profile-fps' {
            if (Confirm-AdvancedAction 'activer Game Mode et desactiver uniquement les captures de jeu en arriere-plan pour reduire la charge ? Les valeurs registre seront sauvegardees.') {
                Invoke-Logged 'Profil gaming FPS prudent' {
                    New-RestorePoint
                    $key = 'HKCU:\Software\Microsoft\GameBar'
                    Set-RegistryDword -Path $key -Name 'AutoGameModeEnabled' -Value 1
                    Set-RegistryDword -Path $key -Name 'AllowAutoGameMode' -Value 1
                    Set-RegistryDword -Path 'HKCU:\System\GameConfigStore' -Name 'GameDVR_Enabled' -Value 0
                    Set-RegistryDword -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' -Name 'AppCaptureEnabled' -Value 0
                    Write-Log 'Profil applique : Game Mode actif, captures en arriere-plan desactivees. Aucun reglage pilote ou Defender modifie.' 'SUCCESS'
                } -NeedsRestart
            }
        }
        'gaming-profile-balanced' {
            if (Confirm-AdvancedAction 'activer Game Mode et le plan Windows Equilibre ? Le plan actuel sera sauvegarde.') {
                Invoke-Logged 'Profil gaming Equilibre' {
                    $active = (& powercfg.exe /getactivescheme 2>&1 | Out-String)
                    $match = [regex]::Match($active,'[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}')
                    if (-not $match.Success) { throw 'Impossible de sauvegarder le plan d''alimentation actif.' }
                    $backupDir = Join-Path $script:DataRoot 'Backups\GamingPower'
                    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                    Set-Content -LiteralPath (Join-Path $backupDir ('power-{0}.guid' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))) -Value $match.Value -Encoding ASCII
                    New-RestorePoint
                    Set-RegistryDword -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -Value 1
                    Set-RegistryDword -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AllowAutoGameMode' -Value 1
                    Invoke-External 'powercfg.exe' @('/setactive','SCHEME_BALANCED')
                    Write-Log 'Game Mode et plan Equilibre appliques; le plan precedent est sauvegarde.' 'SUCCESS'
                }
            }
        }
        'gaming-profile-restore' {
            $dir = Join-Path $script:DataRoot 'Backups\GamingPower'
            $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.guid' -File -ErrorAction SilentlyContinue)
            if ($files.Count -eq 0) { Write-Log 'Aucun plan gaming a restaurer.' 'WARN'; return }
            $map = @{}; foreach ($file in $files) { $map[$file.Name] = $file.FullName }
            $selected = Show-SelectionDialog 'Plans sauvegardes' 'Selectionnez le plan precedent a restaurer.' @($map.Keys | Sort-Object -Descending)
            if ($selected.Count -and (Confirm-Action 'Restaurer le plan d''alimentation sauvegarde ?')) {
                Invoke-Logged 'Restauration plan gaming' {
                    $guid = (Get-Content -LiteralPath $map[$selected[0]] -Raw).Trim()
                    if ($guid -notmatch '^[a-fA-F0-9-]{36}$') { throw 'Sauvegarde du plan invalide.' }
                    Invoke-External 'powercfg.exe' @('/setactive',$guid)
                }
            }
        }
        default { throw "Action Gaming non geree : $Action" }
    }
}

function Set-ControlTheme {
    param($Control)
    if ($Control -is [System.Windows.Forms.Button]) {
        $isNav = [Array]::IndexOf($script:NavButtons,$Control) -ge 0
        if ($isNav) {
            $active = $Control.Tag -eq $script:CurrentPage
            $Control.BackColor = if ($active) { Get-ThemeColor 'Surface' } else { Get-ThemeColor 'Header' }
            $Control.ForeColor = if ($active) { Get-ThemeColor 'Accent' } else { Get-ThemeColor 'Text' }
            $Control.FlatAppearance.BorderColor = Get-ThemeColor 'Border'
            $Control.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::Empty
        } else {
            $Control.BackColor = Get-ThemeColor 'Surface'
            $Control.ForeColor = Get-ThemeColor 'Text'
            $Control.FlatAppearance.BorderColor = Get-ThemeColor 'Border'
            $Control.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::Empty
        }
    } elseif ($Control -is [System.Windows.Forms.Panel]) {
        if ($Control.Tag -eq 'InfoCard') { $Control.BackColor = Get-ThemeColor 'Background' }
        elseif ($Control.Tag -eq 'AccentMark') { $Control.BackColor = Get-ThemeColor 'Accent' }
        elseif ($Control -eq $script:SidePanel -or $Control -eq $script:TopBar -or $Control -eq $script:Footer) { $Control.BackColor = Get-ThemeColor 'Header' }
        elseif ($Control -eq $script:ActionPanel) { $Control.BackColor = [System.Drawing.Color]::Transparent }
        else { $Control.BackColor = Get-ThemeColor 'Background' }
    } elseif ($Control -is [System.Windows.Forms.Label]) {
        switch ($Control.Name) {
            'CardTitle' { $Control.ForeColor = Get-ThemeColor 'Muted' }
            'NavGroup' { $Control.ForeColor = Get-ThemeColor 'Muted' }
            'VersionLabel' { $Control.ForeColor = Get-ThemeColor 'Muted' }
            'SectionSubtitle' { $Control.ForeColor = Get-ThemeColor 'Muted' }
            'TopTitle' { $Control.ForeColor = Get-ThemeColor 'Muted' }
            'SideFooter' { $Control.ForeColor = Get-ThemeColor 'Muted' }
            'StatusLabel' { $Control.ForeColor = Get-ThemeColor 'Muted' }
            'AdminStatus' { $Control.ForeColor = [System.Drawing.Color]::FromArgb(50,175,125) }
            default { $Control.ForeColor = Get-ThemeColor 'Text' }
        }
    } elseif ($Control -is [System.Windows.Forms.TextBox]) {
        $Control.BackColor = Get-ThemeColor 'Surface'
        $Control.ForeColor = Get-ThemeColor 'Text'
    }
    foreach ($child in $Control.Controls) { Set-ControlTheme -Control $child }
}

function Apply-UiTheme {
    if ($null -eq $script:Form -or $script:Form.IsDisposed) { return }
    if ($null -ne $script:HoverAnimationTimer) { Stop-ButtonHoverAnimation }
    $accent = Get-ThemeColor 'Accent'
    $script:Form.BackColor = Get-ThemeColor 'Background'
    $script:Form.ForeColor = Get-ThemeColor 'Text'
    foreach ($control in $script:Form.Controls) { Set-ControlTheme -Control $control }
    if ($null -ne $script:BrandMark) {
        $script:BrandMark.Image = New-OnexIconBitmap -Name 'Brand' -Size 34 -Color $accent
    }
    foreach ($button in $script:NavButtons) {
        $button.Image = New-OnexIconBitmap -Name (Get-PageIconName ([string]$button.Tag)) -Size 18 -Color $accent
    }
    if ($null -ne $script:ActionPanel) {
        foreach ($button in $script:ActionPanel.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] }) {
            $button.Image = New-IconBadgeBitmap -Name (Get-ActionIconName ([string]$button.Tag)) -Color $accent
        }
    }
    if ($null -ne $script:PageBody) {
        $sectionIcon = $script:PageBody.Controls['SectionIcon']
        if ($null -ne $sectionIcon) {
            $sectionIcon.Image = New-IconBadgeBitmap -Name (Get-PageIconName $script:CurrentPage) -Color $accent
            $sectionIcon.BackColor = [System.Drawing.Color]::Transparent
        }
    }
    if ($null -ne $script:ActionPanel) {
        foreach ($card in $script:ActionPanel.Controls | Where-Object { $_.Tag -eq 'InfoCard' }) {
            $cardIcon = $card.Controls['CardIcon']
            if ($null -ne $cardIcon) {
                $cardIcon.Image = New-OnexIconBitmap -Name (Get-InfoCardIconName $card.Name) -Size 16 -Color $accent
            }
        }
    }
}

function Get-PageDisplayName {
    param([string]$Page)
    if ($script:Settings.Language -eq 'en') {
        $english = @{
            Dashboard='Dashboard'; Tweaks='Tweaks'; Customize='Customize'; Repair='Repair'; Gaming='Gaming'
            Install='Install'; Config='Windows Features'; Updates='Updates'; Tools='Tools'
            Logs='Activity Log'; Cleaner='Cleaner'; Network='Network'; System='System'; Settings='Settings'
        }
        if ($english.ContainsKey($Page)) { return $english[$Page] }
    } else {
        $french = @{
            Dashboard='Accueil'; Tweaks='Optimisations'; Customize='Personnaliser'; Repair=("R$([char]0x00E9)paration"); Gaming='Jeux'
            Install='Installation'; Config='Configuration'; Updates=("Mises $([char]0x00E0) jour"); Tools='Outils'
            Logs='Journal'; Cleaner='Nettoyage'; Network=("R$([char]0x00E9)seau"); System=("Syst$([char]0x00E8)me"); Settings=("R$([char]0x00E9)glages")
        }
        if ($french.ContainsKey($Page)) { return $french[$Page] }
    }
    return $Page
}

function Get-PageToolTipText {
    param([string]$Page)
    if ($script:Settings.Language -eq 'en') {
        $descriptions = @{
            Dashboard='Overview of Windows, hardware and security status, with quick links to common system tools.'
            Tweaks='Review Windows settings and optimization actions. Advanced changes request confirmation and use backups where supported.'
            Customize='Change supported Windows appearance and sign-in options. Registry changes are backed up and can be restored.'
            Repair='Run built-in Windows repair and diagnostic tools such as SFC and DISM.'
            Gaming='Check gaming, graphics and anti-cheat requirements, or apply cautious reversible settings. Security checks are not bypassed.'
            Cleaner='Estimate reclaimable space, review cleanup options and confirm before deleting selected files.'
            Network='Test connectivity and inspect or change network settings. Supported changes can be backed up and restored.'
            System='Inspect hardware, drivers, storage and Windows integrity using information exposed by this PC.'
            Install='Install and manage applications through WinGet; package availability depends on the configured sources.'
            Config='Enable optional Windows features using Microsoft tools. Availability depends on edition and may require a restart.'
            Updates='Open Windows Update and manage WinGet packages without disabling Windows security updates.'
            Tools='Open built-in Windows administration, monitoring and troubleshooting utilities.'
            Settings='Adjust OnexTool appearance, language, startup and local profiles.'
            Logs='Review OnexTool actions, results and errors recorded in the activity log.'
        }
    } else {
        $descriptions = @{
            Dashboard='Vue d''ensemble de Windows, du materiel et de la securite, avec acces rapide aux outils systeme.'
            Tweaks='Consultez les reglages et optimisations Windows. Les changements avances demandent confirmation et sont sauvegardes quand c''est possible.'
            Customize='Modifiez les options d''apparence et de session Windows prises en charge. Les changements registre sont sauvegardes et restaurables.'
            Repair='Lancez les outils integres de diagnostic et de reparation Windows, comme SFC et DISM.'
            Gaming='Verifiez le jeu, les pilotes et les exigences anti-triche, ou appliquez des reglages prudents et reversibles. Aucune protection n''est contournee.'
            Cleaner='Estimez l''espace recuperable, examinez les options de nettoyage et confirmez avant toute suppression.'
            Network='Testez la connexion et inspectez ou modifiez le reseau. Les changements pris en charge peuvent etre sauvegardes et restaures.'
            System='Consultez le materiel, les pilotes, le stockage et l''integrite Windows selon les donnees exposees par ce PC.'
            Install='Installez et gerez des applications via WinGet; les paquets disponibles dependent des sources configurees.'
            Config='Activez des fonctionnalites Windows avec les outils Microsoft. La compatibilite depend de l''edition et peut demander un redemarrage.'
            Updates='Ouvrez Windows Update et gerez les paquets WinGet sans desactiver les mises a jour de securite.'
            Tools='Ouvrez les utilitaires Windows d''administration, de surveillance et de depannage.'
            Settings='Reglez l''apparence, la langue, le demarrage et les profils locaux d''OnexTool.'
            Logs='Consultez les actions, resultats et erreurs consignes par OnexTool.'
        }
    }
    if ($descriptions.ContainsKey($Page)) { return $descriptions[$Page] }
    return ''
}

function Get-NavigationGroupToolTipText {
    param([string]$Group)
    if ($script:Settings.Language -eq 'en') {
        $descriptions = @{
            Overview='System overview and shortcuts.'
            Personalize='Windows tweaks, appearance, gaming and cleanup.'
            System='Windows repair, network diagnostics and hardware details.'
            Apps='Install applications, configure Windows features and manage updates.'
            More='Built-in utilities, OnexTool preferences and activity history.'
        }
    } else {
        $descriptions = @{
            Overview='Resume du systeme et raccourcis.'
            Personalize='Optimisations, apparence, gaming et nettoyage Windows.'
            System='Reparation Windows, diagnostics reseau et informations materielles.'
            Apps='Installation d''applications, fonctionnalites Windows et mises a jour.'
            More='Utilitaires integres, preferences OnexTool et historique des actions.'
        }
    }
    if ($descriptions.ContainsKey($Group)) { return $descriptions[$Group] }
    return ''
}

function Get-PageIconName {
    param([string]$Page)
    $icons = @{
        Dashboard='Dashboard'; Tweaks='Sliders'; Customize='Palette'; Repair='Repair'; Gaming='Gaming'
        Cleaner='Cleaner'; Network='Network'; System='System'; Install='Install'
        Config='Settings'; Updates='Updates'; Tools='Tools'; Settings='Settings'; Logs='Logs'
    }
    if ($icons.ContainsKey($Page)) { return $icons[$Page] }
    return 'System'
}

function Get-NavigationGroupName {
    param([string]$Group)
    if ($script:Settings.Language -eq 'en') {
        switch ($Group) {
            'Overview' { return 'OVERVIEW' }
            'Personalize' { return 'PERSONALIZE' }
            'System' { return 'SYSTEM' }
            'Apps' { return 'APPS & FEATURES' }
            'More' { return 'MORE' }
        }
    } else {
        switch ($Group) {
            'Overview' { return 'ACCUEIL' }
            'Personalize' { return 'PERSONNALISER' }
            'System' { return 'SYSTEME' }
            'Apps' { return 'APPLICATIONS' }
            'More' { return 'PLUS' }
        }
    }
    return $Group.ToUpperInvariant()
}

function Get-InfoCardIconName {
    param([string]$Name)
    $icons = @{
        Windows='Windows'; Version='Tag'; Build='Build'; CPU='CPU'; RAM='RAM'; GPU='GPU'
        Disque='Drive'; BIOS='CPU'; TPM='Shield'; SecureBoot='ShieldCheck'
        WindowsUpdate='Updates'; DotNet4='Cube'
    }
    if ($icons.ContainsKey($Name)) { return $icons[$Name] }
    return 'System'
}

function Test-OnexIconBitmap {
    param([System.Drawing.Bitmap]$Bitmap)
    if ($null -eq $Bitmap) { return $false }
    for ($x = 0; $x -lt $Bitmap.Width; $x++) {
        for ($y = 0; $y -lt $Bitmap.Height; $y++) {
            if ($Bitmap.GetPixel($x,$y).A -gt 0) { return $true }
        }
    }
    return $false
}

function New-OnexIconBitmap {
    param(
        [string]$Name,
        [int]$Size = 20,
        [System.Drawing.Color]$Color = [System.Drawing.Color]::Empty
    )
    if ($Color.IsEmpty) { $Color = [System.Drawing.Color]::FromArgb(82,163,255) }
    $key = '{0}|{1}|{2}' -f $Name,$Size,$Color.ToArgb()
    if ($script:IconCache.ContainsKey($key)) { return $script:IconCache[$key] }

    $bitmap = New-Object System.Drawing.Bitmap($Size,$Size)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.Clear([System.Drawing.Color]::Transparent)
    $stroke = [Math]::Max(1,[int]($Size / 12))
    $inset = [Math]::Max(2,[int]($Size * 0.18))
    $middle = [int]($Size / 2)
    $pen = New-Object System.Drawing.Pen($Color,$stroke)
    $brush = New-Object System.Drawing.SolidBrush($Color)
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    try {
        switch ($Name) {
            'Dashboard' {
                $cell = [Math]::Max(3,[int](($Size - 3 * $inset) / 2))
                $graphics.DrawRectangle($pen,$inset,$inset,$cell,$cell)
                $graphics.DrawRectangle($pen,($inset * 2 + $cell),$inset,$cell,$cell)
                $graphics.DrawRectangle($pen,$inset,($inset * 2 + $cell),$cell,$cell)
                $graphics.DrawRectangle($pen,($inset * 2 + $cell),($inset * 2 + $cell),$cell,$cell)
            }
            'Sliders' {
                foreach ($row in 0..2) {
                    $y = $inset + ($row * [int](($Size - 2 * $inset) / 2))
                    $graphics.DrawLine($pen,$inset,$y,($Size - $inset),$y)
                }
                $graphics.FillEllipse($brush,([int]($Size * 0.34) - 2),($inset - 2),5,5)
                $graphics.FillEllipse($brush,([int]($Size * 0.68) - 2),([int]($Size / 2) - 2),5,5)
                $graphics.FillEllipse($brush,([int]($Size * 0.48) - 2),($Size - $inset - 2),5,5)
            }
            'Repair' {
                $graphics.DrawEllipse($pen,$inset,$inset,($Size - 2 * $inset),($Size - 2 * $inset))
                $graphics.DrawLine($pen,$middle,($inset + 3),$middle,($Size - $inset - 3))
                $graphics.DrawLine($pen,($inset + 3),$middle,($Size - $inset - 3),$middle)
            }
            'Gaming' {
                $graphics.DrawRectangle($pen,$inset,([int]($Size * 0.28)),($Size - 2 * $inset),([int]($Size * 0.48)))
                $graphics.DrawLine($pen,([int]($Size * 0.34)),([int]($Size * 0.40)),([int]($Size * 0.34)),([int]($Size * 0.62)))
                $graphics.DrawLine($pen,([int]($Size * 0.23)),([int]($Size * 0.51)),([int]($Size * 0.45)),([int]($Size * 0.51)))
                $graphics.FillEllipse($brush,([int]($Size * 0.62)),([int]($Size * 0.40)),4,4)
                $graphics.FillEllipse($brush,([int]($Size * 0.74)),([int]($Size * 0.56)),4,4)
            }
            'Cleaner' {
                $graphics.DrawLine($pen,($inset + 2),($inset + 1),($Size - $inset - 3),($Size - $inset - 4))
                $graphics.DrawLine($pen,($Size - $inset - 5),($Size - $inset - 7),($Size - 2),($Size - 2))
                $graphics.DrawLine($pen,($Size - $inset - 2),($Size - $inset - 5),($Size - 4),($Size - 2))
                $graphics.DrawLine($pen,($Size - $inset),($Size - $inset - 3),($Size - 6),($Size - 2))
            }
            'Network' {
                $graphics.DrawLine($pen,$middle,$inset,($Size - $inset),([int]($Size * 0.72)))
                $graphics.DrawLine($pen,$middle,$inset,$inset,([int]($Size * 0.72)))
                $graphics.DrawLine($pen,$inset,([int]($Size * 0.72)),($Size - $inset),([int]($Size * 0.72)))
                foreach ($point in @(@($middle,$inset),@($inset,[int]($Size * 0.72)),@(($Size - $inset),[int]($Size * 0.72)))) {
                    $graphics.FillEllipse($brush,($point[0] - 3),($point[1] - 3),6,6)
                }
            }
            'System' {
                $graphics.DrawRectangle($pen,$inset,$inset,($Size - 2 * $inset),([int]($Size * 0.55)))
                $graphics.DrawLine($pen,$middle,([int]($Size * 0.73)),$middle,($Size - $inset))
                $graphics.DrawLine($pen,([int]($Size * 0.30)),($Size - $inset),([int]($Size * 0.70)),($Size - $inset))
            }
            'Install' {
                $graphics.DrawRectangle($pen,$inset,([int]($Size * 0.38)),($Size - 2 * $inset),([int]($Size * 0.42)))
                $graphics.DrawLine($pen,$middle,$inset,$middle,([int]($Size * 0.62)))
                $graphics.DrawLine($pen,([int]($Size * 0.34)),([int]($Size * 0.48)),$middle,([int]($Size * 0.62)))
                $graphics.DrawLine($pen,([int]($Size * 0.66)),([int]($Size * 0.48)),$middle,([int]($Size * 0.62)))
            }
            { $_ -in @('Settings','Config') } {
                $outer = [int]($Size * 0.38)
                $inner = [int]($Size * 0.14)
                $graphics.DrawEllipse($pen,($middle - $outer),($middle - $outer),($outer * 2),($outer * 2))
                $graphics.DrawEllipse($pen,($middle - $inner),($middle - $inner),($inner * 2),($inner * 2))
                foreach ($angle in 0..7) {
                    $radians = $angle * [Math]::PI / 4
                    $x1 = $middle + [int]([Math]::Cos($radians) * ($outer + 1))
                    $y1 = $middle + [int]([Math]::Sin($radians) * ($outer + 1))
                    $x2 = $middle + [int]([Math]::Cos($radians) * ($outer + 4))
                    $y2 = $middle + [int]([Math]::Sin($radians) * ($outer + 4))
                    $graphics.DrawLine($pen,$x1,$y1,$x2,$y2)
                }
            }
            'Updates' {
                $graphics.DrawArc($pen,$inset,$inset,($Size - 2 * $inset),($Size - 2 * $inset),35,135)
                $graphics.DrawArc($pen,$inset,$inset,($Size - 2 * $inset),($Size - 2 * $inset),215,135)
                $graphics.DrawLine($pen,($Size - $inset - 1),($inset + 2),($Size - $inset - 1),($inset + 7))
                $graphics.DrawLine($pen,($inset + 1),($Size - $inset - 2),($inset + 6),($Size - $inset - 2))
            }
            'Tools' {
                $graphics.DrawLine($pen,$inset,$inset,($Size - $inset),($Size - $inset))
                $graphics.DrawLine($pen,($Size - $inset),$inset,$inset,($Size - $inset))
                $graphics.DrawEllipse($pen,($inset - 1),($inset - 1),5,5)
                $graphics.DrawEllipse($pen,($Size - $inset - 4),($Size - $inset - 4),5,5)
            }
            'Logs' {
                $graphics.DrawRectangle($pen,($inset + 2),$inset,($Size - 2 * $inset - 3),($Size - 2 * $inset))
                foreach ($row in 0..2) {
                    $y = $inset + 4 + ($row * [int](($Size - 2 * $inset - 6) / 3))
                    $graphics.DrawLine($pen,($inset + 5),$y,($Size - $inset - 2),$y)
                }
            }
            'Windows' {
                $half = [int](($Size - 3 * $inset) / 2)
                $graphics.DrawRectangle($pen,$inset,$inset,$half,$half)
                $graphics.DrawRectangle($pen,($inset * 2 + $half),$inset,$half,$half)
                $graphics.DrawRectangle($pen,$inset,($inset * 2 + $half),$half,$half)
                $graphics.DrawRectangle($pen,($inset * 2 + $half),($inset * 2 + $half),$half,$half)
            }
            'Tag' {
                $points = [System.Drawing.Point[]]@(
                    (New-Object System.Drawing.Point($inset,$inset)),
                    (New-Object System.Drawing.Point(($Size - $inset),$inset)),
                    (New-Object System.Drawing.Point(($Size - $inset),($Size - $inset))),
                    (New-Object System.Drawing.Point($inset,($Size - $inset)))
                )
                $graphics.DrawPolygon($pen,$points)
                $graphics.FillEllipse($brush,($inset + 3),($inset + 3),3,3)
            }
            'Build' {
                foreach ($row in 0..2) {
                    $y = $inset + ($row * [int](($Size - 2 * $inset) / 3))
                    $graphics.DrawLine($pen,$inset,$y,($Size - $inset),$y)
                }
            }
            { $_ -in @('CPU','RAM','GPU','Drive') } {
                if ($Name -eq 'CPU') {
                    $graphics.DrawRectangle($pen,($inset + 3),($inset + 3),($Size - 2 * $inset - 6),($Size - 2 * $inset - 6))
                    $graphics.DrawRectangle($pen,($inset + 6),($inset + 6),($Size - 2 * $inset - 12),($Size - 2 * $inset - 12))
                    foreach ($edge in 0..2) {
                        $offset = $inset + 4 + ($edge * [int](($Size - 2 * $inset - 8) / 2))
                        $graphics.DrawLine($pen,$offset,1,$offset,$inset + 2)
                        $graphics.DrawLine($pen,$offset,($Size - $inset - 2),$offset,($Size - 2))
                        $graphics.DrawLine($pen,1,$offset,$inset + 2,$offset)
                        $graphics.DrawLine($pen,($Size - $inset - 2),$offset,($Size - 2),$offset)
                    }
                } elseif ($Name -eq 'RAM') {
                    $graphics.DrawRectangle($pen,$inset,([int]($Size * 0.30)),($Size - 2 * $inset),([int]($Size * 0.38)))
                    foreach ($column in 0..3) {
                        $x = $inset + 3 + ($column * [int](($Size - 2 * $inset - 6) / 4))
                        $graphics.DrawLine($pen,$x,([int]($Size * 0.38)),$x,([int]($Size * 0.58)))
                    }
                    $graphics.DrawLine($pen,($inset + 3),([int]($Size * 0.72)),($Size - $inset - 3),([int]($Size * 0.72)))
                } elseif ($Name -eq 'GPU') {
                    $graphics.DrawRectangle($pen,$inset,([int]($Size * 0.28)),($Size - 2 * $inset),([int]($Size * 0.48)))
                    $graphics.DrawEllipse($pen,([int]($Size * 0.32)),([int]($Size * 0.38)),([int]($Size * 0.24)),([int]($Size * 0.24)))
                    $graphics.DrawLine($pen,($Size - $inset),([int]($Size * 0.42)),($Size - 2),([int]($Size * 0.42)))
                    $graphics.DrawLine($pen,($Size - $inset),([int]($Size * 0.57)),($Size - 2),([int]($Size * 0.57)))
                } else {
                    $graphics.DrawRectangle($pen,$inset,([int]($Size * 0.26)),($Size - 2 * $inset),([int]($Size * 0.50)))
                    $graphics.DrawLine($pen,($inset + 3),([int]($Size * 0.51)),($Size - $inset - 3),([int]($Size * 0.51)))
                    $graphics.FillEllipse($brush,($Size - $inset - 5),([int]($Size * 0.61)),2,2)
                }
            }
            { $_ -in @('Shield','ShieldCheck') } {
                $points = [System.Drawing.Point[]]@(
                    (New-Object System.Drawing.Point($middle,$inset)),
                    (New-Object System.Drawing.Point(($Size - $inset),($inset + 3))),
                    (New-Object System.Drawing.Point(($Size - $inset - 2),([int]($Size * 0.60)))),
                    (New-Object System.Drawing.Point($middle,($Size - $inset))),
                    (New-Object System.Drawing.Point(($inset + 2),([int]($Size * 0.60)))),
                    (New-Object System.Drawing.Point($inset,($inset + 3)))
                )
                $graphics.DrawPolygon($pen,$points)
                if ($Name -eq 'ShieldCheck') {
                    $graphics.DrawLine($pen,([int]($Size * 0.30)),([int]($Size * 0.51)),([int]($Size * 0.45)),([int]($Size * 0.66)))
                    $graphics.DrawLine($pen,([int]($Size * 0.45)),([int]($Size * 0.66)),([int]($Size * 0.72)),([int]($Size * 0.37)))
                } else {
                    $graphics.DrawRectangle($pen,([int]($Size * 0.37)),([int]($Size * 0.46)),([int]($Size * 0.26)),([int]($Size * 0.20)))
                    $graphics.DrawArc($pen,([int]($Size * 0.40)),([int]($Size * 0.33)),([int]($Size * 0.20)),([int]($Size * 0.24)),180,180)
                }
            }
            'Palette' {
                $graphics.DrawEllipse($pen,$inset,$inset,($Size - 2 * $inset),($Size - 2 * $inset))
                $graphics.FillEllipse($brush,([int]($Size * 0.30)),([int]($Size * 0.28)),3,3)
                $graphics.FillEllipse($brush,([int]($Size * 0.56)),([int]($Size * 0.22)),3,3)
                $graphics.FillEllipse($brush,([int]($Size * 0.72)),([int]($Size * 0.45)),3,3)
                $graphics.FillEllipse($brush,([int]($Size * 0.48)),([int]($Size * 0.68)),3,3)
            }
            'Cube' {
                $graphics.DrawPolygon($pen,[System.Drawing.Point[]]@(
                    (New-Object System.Drawing.Point($middle,$inset)),
                    (New-Object System.Drawing.Point(($Size - $inset),([int]($Size * 0.33)))),
                    (New-Object System.Drawing.Point(($Size - $inset),([int]($Size * 0.68)))),
                    (New-Object System.Drawing.Point($middle,($Size - $inset))),
                    (New-Object System.Drawing.Point($inset,([int]($Size * 0.68)))),
                    (New-Object System.Drawing.Point($inset,([int]($Size * 0.33))))
                ))
                $graphics.DrawLine($pen,$middle,$inset,$middle,($Size - $inset))
                $graphics.DrawLine($pen,$inset,([int]($Size * 0.33)),$middle,([int]($Size * 0.52)))
                $graphics.DrawLine($pen,($Size - $inset),([int]($Size * 0.33)),$middle,([int]($Size * 0.52)))
            }
            'Brand' {
                $graphics.DrawEllipse($pen,$inset,$inset,($Size - 2 * $inset),($Size - 2 * $inset))
                $graphics.DrawLine($pen,([int]($Size * 0.36)),([int]($Size * 0.36)),([int]($Size * 0.64)),([int]($Size * 0.64)))
                $graphics.DrawLine($pen,([int]($Size * 0.64)),([int]($Size * 0.36)),([int]($Size * 0.36)),([int]($Size * 0.64)))
            }
            default {
                $graphics.DrawEllipse($pen,$inset,$inset,($Size - 2 * $inset),($Size - 2 * $inset))
                $graphics.DrawLine($pen,$middle,$inset,$middle,($Size - $inset))
            }
        }
    } finally {
        $pen.Dispose()
        $brush.Dispose()
        $graphics.Dispose()
    }
    $script:IconCache[$key] = $bitmap
    return $bitmap
}

function Get-LocalizedActionText {
    param([string]$Action,[string]$Fallback)
    if ($script:Settings.Language -ne 'en') { return $Fallback }
    if ($Action.StartsWith('install:')) { return 'Install ' + $Action.Substring(8) }
    $labels = @{
        'temp'='Clean temporary files'; 'game-on'='Enable Game Mode'; 'game-off'='Disable Game Mode'
        'visual'='Prefer visual performance'; 'power-balanced'='Balanced power plan'; 'startup'='Startup apps'
        'app-background'='Background app settings'; 'restore'='Create restore point'; 'apps-remove'='Remove selected preinstalled apps'
        'telemetry'='Set required diagnostic level'; 'scheduled'='Review scheduled diagnostics'; 'services-diagnose'='Inspect Windows services'
        'tweak-restore'='Restore saved registry tweaks'; 'power-high'='Enable Ultimate Performance'; 'services'='Open Services'
        'cpu-info'='CPU diagnostic'; 'memory-info'='RAM diagnostic'; 'gpu-amd'='AMD GPU diagnostic'
        'gpu-nvidia'='NVIDIA GPU diagnostic'; 'graphics-settings'='Windows graphics settings'
        'explorer-hide-recent'='Hide recent Explorer files'; 'explorer-show-recent'='Show recent Explorer files'
        'suggestions-disable'='Disable Windows suggestions'; 'suggestions-enable'='Restore Windows suggestions'
        'processes-top'='Top memory processes'; 'process-priority'='Set temporary process priority'
        'process-priority-restore'='Restore process priority'; 'profile-save'='Save settings profile'
        'profile-apply'='Apply settings profile'; 'profile-delete'='Delete settings profile'
        'net-tcp-view'='Inspect TCP settings'; 'sfc'='Run SFC /scannow'; 'dism-check'='DISM CheckHealth'
        'dism-scan'='DISM ScanHealth'; 'dism-repair'='DISM RestoreHealth'; 'chkdsk'='Scan disk'
        'wu-reset'='Reset Windows Update cache'; 'store'='Reset Microsoft Store'; 'network'='Network diagnostic'
        'dns'='Flush DNS cache'; 'winsock'='Reset Winsock'; 'system-errors'='Recent system errors'
        'media-diagnose'='Media Foundation / Windows N'; 'dotnet-diagnose'='.NET diagnostic'
        'vc-diagnose'='Visual C++ runtime diagnostic'; 'directx'='Open DirectX Diagnostic'
        'directx-download'='Official DirectX download'; 'winget-search'='Search with WinGet'
        'winget-list'='List installed WinGet packages'; 'winget-uninstall'='Uninstall WinGet package'
        'winget-update-one'='Update one WinGet package'; 'winget-install-selected'='Install selected packages'
        'features-hyperv'='Enable Hyper-V'; 'features-sandbox'='Enable Windows Sandbox'
        'features-directplay'='Enable DirectPlay'; 'features-wmp'='Enable Windows Media Player'
        'features-openssh'='Install OpenSSH Server'; 'riot-guide'='Riot repair assistant'; 'winget-upgrade'='Upgrade all WinGet packages'
        'windowsupdate'='Open Windows Update'; 'device'='Device Manager'; 'drivers'='Graphics drivers'
        'taskmgr'='Task Manager'; 'eventviewer'='Event Viewer'; 'diskmgmt'='Disk Management'
        'sysinfo'='System Information'; 'features'='Windows Features'; 'network-connections'='Network Connections'
        'cleanmgr'='Windows Disk Cleanup'; 'defender'='Microsoft Defender status'; 'tpm'='TPM / Secure Boot status'
        'riot'='Riot Vanguard diagnostic'; 'riot-events'='Vanguard event log'; 'vgc-start'='Start Vanguard service'; 'shader'='Clear GPU shader caches'
        'dotnet35'='Install .NET Framework 3.5'; 'wsl'='Install WSL'; 'wu-services'='Start Windows Update services'
        'wu-defaults'='Restore Windows Update defaults'; 'wu-policy-restore'='Restore Windows Update backup'
        'clean-scan'='Estimate reclaimable space'; 'clean-user-temp'='Clean user temporary files'
        'clean-windows-temp'='Clean Windows temporary files'; 'clean-thumbnail'='Clear thumbnail cache'
        'clean-browser-cache'='Clear browser file caches'; 'clean-logs'='Archive and clear OnexTool log'
        'clean-crash'='Clean user crash dumps'; 'clean-prefetch'='Review old Prefetch files'
        'clean-recycle-bin'='Empty Recycle Bin'; 'clean-large-scan'='Find files over 500 MB'
        'disk-analysis'='Analyze volumes and free space'; 'clean-windows'='Open Windows Disk Cleanup'
        'clean-downloads'='Select Downloads for Recycle Bin'; 'clean-open-downloads'='Open Downloads'
        'clean-open-temp'='Open user TEMP folder'; 'clean-delivery'='Storage Sense settings'
        'clean-history'='Cleanup history'; 'clean-auto-enable'='Schedule weekly user TEMP cleanup'
        'clean-auto-disable'='Remove scheduled TEMP cleanup'; 'clean-custom'='Custom cleanup to Recycle Bin'
        'net-ping'='Ping test'; 'net-packetloss'='Packet loss test'; 'net-dns'='Resolve DNS name'
        'net-dns-change'='Change IPv4 DNS with backup'; 'net-dns-restore'='Restore DNS backup'
        'net-interfaces'='Network interface details'; 'net-active'='Active TCP connections'
        'net-ips'='IPv4 / IPv6 addresses'; 'net-speed'='Cloudflare 5 MB speed test'
        'net-quality'='Multi-target network quality'; 'net-dhcp'='DHCP diagnostic'
        'net-gateway'='Default gateway diagnostic'; 'net-tcp-normal'='Set TCP auto-tuning to Normal'
        'net-tcp-restore'='Restore saved TCP setting'; 'net-ipv6'='IPv4 / IPv6 binding diagnostic'
        'net-report'='Export network JSON report'; 'net-profile'='List custom DNS profiles'
        'net-profile-save'='Save DNS profile'; 'net-profile-apply'='Apply DNS profile'
        'net-category-public'='Set network to Public'; 'net-category-private'='Set network to Private'
        'net-profile-restore'='Restore network category'; 'system-os-info'='Windows edition and uptime'
        'system-cpu'='Processor details'; 'system-gpu'='Graphics adapter details'
        'system-memory'='Memory modules and usage'; 'system-mainboard'='Motherboard details'
        'system-bios'='BIOS and firmware'; 'system-storage'='Disks and volumes'
        'system-smart'='Available disk health counters'; 'system-temperature'='Available ACPI temperatures'
        'system-drivers'='Signed driver inventory'; 'system-verify'='SFC verify-only'
        'system-restore-list'='List restore points'; 'system-restore-ui'='System Restore wizard'
        'system-partitions'='Partition details'; 'system-installed'='Installed application inventory'
        'system-processes'='Top resource processes'; 'system-startup'='Startup command inventory'
        'system-services'='Essential service status'; 'system-report'='Export system JSON report'
        'net-renew'='Renew IPv4 DHCP lease'; 'net-release'='Release IPv4 DHCP lease'
        'gaming-gamebar-status'='Xbox Game Bar status'; 'gaming-gamebar-off'='Disable background game capture'
        'gaming-gamebar-on'='Restore Game Bar capture'; 'gaming-graphics'='Per-game graphics preferences'
        'gaming-hags'='HAGS status and graphics settings'; 'gaming-overlays'='Overlay process diagnostic'
        'gaming-performance'='CPU / RAM / GPU snapshot'; 'gaming-latency'='Network latency check'
        'gaming-resource'='Open Resource Monitor'; 'gaming-startup'='Gaming startup apps'
        'gaming-settings'='Windows Game Bar settings'; 'gaming-profile-fps'='Cautious FPS profile'
        'gaming-profile-balanced'='Balanced gaming profile'; 'gaming-profile-restore'='Restore previous gaming power plan'
        'memory-test'='Windows Memory Diagnostic'; 'troubleshoot'='Windows troubleshooters'
        'env-variables'='Environment Variables'; 'task-scheduler'='Task Scheduler'
        'installed-apps'='Installed apps settings'; 'resource-monitor'='Resource Monitor'
        'powershell-console'='Open elevated PowerShell'; 'power-report'='Generate Windows energy report'
        'settings-theme-dark'='Dark theme'; 'settings-theme-light'='Light theme'; 'settings-accent'='Choose accent color'
        'settings-animation-on'='Enable UI animations'; 'settings-animation-off'='Disable UI animations'
        'settings-startup-on'='Start with Windows (UAC)'; 'settings-startup-off'='Remove Windows startup'
        'settings-update-check'='Check latest GitHub revision'; 'settings-open-releases'='Open GitHub releases'
        'settings-open-log'='Open OnexTool log'; 'settings-log-backup'='Copy log to Reports'
        'settings-open-data'='Open OnexTool data folder'; 'settings-open-backups'='Open backups'
        'settings-export'='Export preferences JSON'; 'settings-import'='Import preferences JSON'
        'settings-reset'='Reset UI preferences'; 'settings-profile-save'='Save optimization profile'
        'settings-profile-apply'='Apply optimization profile'; 'settings-profile-delete'='Delete optimization profile'
        'settings-language-fr'='Language: French'; 'settings-language-en'='Language: English'
        'settings-compact-on'='Enable compact layout'; 'settings-compact-off'='Disable compact layout'
        'settings-info'='About OnexTool'; 'settings-open-update'='Open Windows Update'
        'settings-open-privacy'='Open Windows Privacy settings'; 'settings-open-display'='Open Display settings'
        'settings-open-storage'='Open Storage settings'
        'custom-theme-dark'='Set Windows to dark mode'; 'custom-theme-light'='Set Windows to light mode'
        'custom-transparency-on'='Enable Windows transparency'; 'custom-transparency-off'='Disable Windows transparency'
        'custom-taskbar-accent-on'='Show accent on Start and taskbar'; 'custom-taskbar-accent-off'='Hide accent on Start and taskbar'
        'custom-titlebar-accent-on'='Show accent on title bars'; 'custom-titlebar-accent-off'='Hide accent on title bars'
        'custom-signin-blur-on'='Enable sign-in background blur'; 'custom-signin-blur-off'='Disable sign-in background blur'
        'custom-lockscreen-on'='Show lock screen before sign-in'; 'custom-lockscreen-off'='Hide lock screen before sign-in'
        'custom-bsod-details-on'='Show detailed blue-screen information'; 'custom-bsod-details-off'='Hide detailed blue-screen information'
        'custom-signin-status-on'='Show detailed sign-in status'; 'custom-signin-status-off'='Hide detailed sign-in status'
        'custom-recyclebin-on'='Show Recycle Bin in Explorer navigation'; 'custom-recyclebin-off'='Hide Recycle Bin in Explorer navigation'
        'custom-status'='Review current Windows customization settings'; 'custom-power-diagnose'='Check supported sleep states'
        'custom-standby-diagnose'='Inspect standby power settings'; 'custom-ntfs-diagnose'='Check NTFS short-name behavior'
        'custom-services-diagnose'='Inspect sharing and storage services'
    }
    if ($labels.ContainsKey($Action)) { return $labels[$Action] }
    return $Fallback
}

function Get-ActionTooltipText {
    param([string]$Action)
    if ($Action.StartsWith('install:')) {
        $packageId = $Action.Substring(8)
        if ($script:Settings.Language -eq 'en') {
            return "Installs package $packageId from a configured WinGet source and checks the package manager result."
        }
        return "Installe le paquet $packageId depuis une source WinGet configuree et verifie le resultat de l'installation."
    }

    if ($null -eq $script:ActionTooltipDescriptions) {
        $script:ActionTooltipDescriptions = @{
        'app-background'='Ouvre les reglages Windows des applications en arriere-plan; les options disponibles dependent de la version de Windows.'
        'apps-remove'='Affiche les applications preinstallees selectionnables et demande confirmation avant de retirer les paquets choisis.'
        'chkdsk'='Lance une verification du volume systeme et affiche le resultat; la reparation hors ligne peut necessiter un redemarrage.'
        'clean-auto-disable'='Supprime la tache planifiee OnexTool de nettoyage TEMP hebdomadaire, si elle existe.'
        'clean-auto-enable'='Cree une tache hebdomadaire limitee aux fichiers temporaires de votre compte Windows.'
        'clean-browser-cache'='Analyse les caches de fichiers des navigateurs pris en charge puis demande confirmation avant leur nettoyage.'
        'clean-crash'='Recherche les fichiers de vidage de plantage dans les emplacements utilisateur pris en charge avant suppression.'
        'clean-custom'='Vous laisse choisir des fichiers et les deplace vers la Corbeille plutot que de les effacer definitivement.'
        'clean-delivery'='Ouvre les reglages Windows de Storage Sense et de l''optimisation de distribution.'
        'clean-downloads'='Affiche les elements du dossier Telechargements a choisir; les elements retenus sont envoyes vers la Corbeille.'
        'clean-history'='Affiche l''historique des nettoyages effectues par OnexTool.'
        'clean-large-scan'='Recherche les fichiers utilisateur depassant 500 Mo et presente les resultats sans les supprimer.'
        'clean-logs'='Archive le journal OnexTool puis vide son contenu courant.'
        'clean-open-downloads'='Ouvre le dossier Telechargements dans l''Explorateur de fichiers.'
        'clean-open-temp'='Ouvre le dossier TEMP de votre compte pour une inspection manuelle.'
        'clean-prefetch'='Examine les anciens fichiers Prefetch et propose une sauvegarde avant tout nettoyage.'
        'clean-recycle-bin'='Demande confirmation puis vide la Corbeille Windows.'
        'clean-scan'='Estime l''espace recuperable dans les emplacements de nettoyage pris en charge sans supprimer de fichiers.'
        'clean-thumbnail'='Supprime le cache des miniatures Windows; celui-ci sera recree lors de la navigation.'
        'clean-user-temp'='Nettoie les fichiers temporaires de votre compte apres verification et confirmation.'
        'clean-windows'='Ouvre l''utilitaire Nettoyage de disque fourni avec Windows.'
        'clean-windows-temp'='Nettoie les fichiers temporaires Windows accessibles; les fichiers verrouilles sont ignores.'
        'cleanmgr'='Lance Nettoyage de disque, l''utilitaire de maintenance integre a Windows.'
        'cpu-info'='Affiche le modele du processeur et les informations CPU detectees par Windows.'
        'custom-bsod-details-off'='Masque les informations detaillees affichees lors d''un ecran bleu; valeur registre sauvegardee.'
        'custom-bsod-details-on'='Affiche davantage d''informations lors d''un ecran bleu; valeur registre sauvegardee.'
        'custom-lockscreen-off'='Masque l''ecran de verrouillage avant la connexion lorsque Windows autorise ce reglage; sauvegarde creee.'
        'custom-lockscreen-on'='Retablit l''ecran de verrouillage avant la connexion; sauvegarde creee.'
        'custom-ntfs-diagnose'='Examine la configuration des noms courts NTFS sans modifier le disque.'
        'custom-power-diagnose'='Liste les etats de veille que le materiel et le firmware annoncent comme pris en charge.'
        'custom-recyclebin-off'='Retire l''icone Corbeille du volet de navigation de l''Explorateur; sauvegarde registre creee.'
        'custom-recyclebin-on'='Ajoute l''icone Corbeille au volet de navigation de l''Explorateur; sauvegarde registre creee.'
        'custom-services-diagnose'='Affiche l''etat de services de partage et de stockage sans les desactiver.'
        'custom-signin-blur-off'='Desactive l''effet de flou de l''arriere-plan de connexion; sauvegarde registre creee.'
        'custom-signin-blur-on'='Active l''effet de flou de l''arriere-plan de connexion; sauvegarde registre creee.'
        'custom-signin-status-off'='Masque les messages detailles pendant la connexion; sauvegarde registre creee.'
        'custom-signin-status-on'='Affiche les messages detailles pendant la connexion; sauvegarde registre creee.'
        'custom-standby-diagnose'='Inspecte les parametres de veille modernes exposes par Windows, sans les modifier.'
        'custom-status'='Affiche les valeurs actuelles des options de personnalisation Windows prises en charge.'
        'custom-taskbar-accent-off'='Retire la couleur d''accent du menu Demarrer et de la barre des taches; sauvegarde creee.'
        'custom-taskbar-accent-on'='Applique la couleur d''accent au menu Demarrer et a la barre des taches; sauvegarde creee.'
        'custom-theme-dark'='Passe les applications Windows prises en charge en mode sombre; valeur registre sauvegardee.'
        'custom-theme-light'='Passe les applications Windows prises en charge en mode clair; valeur registre sauvegardee.'
        'custom-titlebar-accent-off'='Retire la couleur d''accent des barres de titre Windows; sauvegarde creee.'
        'custom-titlebar-accent-on'='Applique la couleur d''accent aux barres de titre Windows; sauvegarde creee.'
        'custom-transparency-off'='Desactive les effets de transparence Windows; valeur registre sauvegardee.'
        'custom-transparency-on'='Active les effets de transparence Windows; valeur registre sauvegardee.'
        'defender'='Affiche l''etat de Microsoft Defender sans modifier ses protections.'
        'device'='Ouvre le Gestionnaire de peripheriques Windows pour inspecter les pilotes et le materiel.'
        'directx'='Lance l''outil dxdiag de Microsoft pour consulter les composants DirectX et les pilotes graphiques.'
        'directx-download'='Ouvre la page Microsoft officielle de telechargement DirectX dans le navigateur.'
        'disk-analysis'='Affiche les volumes, leur capacite et l''espace libre sans modifier les fichiers.'
        'diskmgmt'='Ouvre Gestion des disques pour consulter les volumes et partitions.'
        'dism-check'='Demande a DISM de verifier si le magasin de composants Windows est signale comme endommage.'
        'dism-repair'='Lance DISM RestoreHealth pour reparer le magasin de composants Windows; Internet peut etre requis.'
        'dism-scan'='Lance une analyse DISM approfondie du magasin de composants sans demander de reparation.'
        'dns'='Vide le cache DNS local afin que Windows recherche a nouveau les noms de domaine.'
        'dotnet35'='Active .NET Framework 3.5 via les fonctionnalites Windows; compatibilite et redemarrage dependent du PC.'
        'dotnet-diagnose'='Verifie les versions .NET Framework detectables dans le registre Windows.'
        'drivers'='Ouvre des ressources officielles pour les pilotes graphiques; OnexTool ne remplace ni ne modifie les pilotes.'
        'env-variables'='Ouvre la fenetre Windows de gestion des variables d''environnement.'
        'eventviewer'='Ouvre l''Observateur d''evenements pour consulter les journaux Windows.'
        'explorer-hide-recent'='Masque les fichiers recemment utilises dans l''Acces rapide de l''Explorateur; sauvegarde registre creee.'
        'explorer-show-recent'='Retablit l''affichage des fichiers recents dans l''Explorateur; sauvegarde registre creee.'
        'features'='Ouvre la boite de dialogue Windows pour activer ou desactiver des fonctionnalites facultatives.'
        'features-directplay'='Active la fonctionnalite legacy DirectPlay via Windows; peut demander un redemarrage.'
        'features-hyperv'='Active Hyper-V si l''edition Windows et le materiel le permettent; un redemarrage peut etre requis.'
        'features-openssh'='Installe le composant OpenSSH Server de Windows; un redemarrage ou une configuration peut etre requis.'
        'features-sandbox'='Active Windows Sandbox si l''edition et la virtualisation materielle sont compatibles.'
        'features-wmp'='Active Windows Media Player si cette fonctionnalite est disponible dans votre edition.'
        'game-off'='Desactive le Mode Jeu Windows pour votre compte.'
        'game-on'='Active le Mode Jeu Windows pour votre compte.'
        'gaming-gamebar-off'='Desactive l''enregistrement de captures en arriere-plan; n''arrete pas les protections de securite.'
        'gaming-gamebar-on'='Retablit le reglage de capture en arriere-plan de Xbox Game Bar.'
        'gaming-gamebar-status'='Affiche les valeurs actuelles de Xbox Game Bar et de l''enregistrement en arriere-plan.'
        'gaming-graphics'='Ouvre les reglages graphiques Windows ou les preferences par application.'
        'gaming-hags'='Lit l''etat HAGS et ouvre les reglages graphiques Windows; ne force pas l''activation du GPU scheduling.'
        'gaming-latency'='Mesure la latence vers plusieurs destinations reseau et affiche les resultats.'
        'gaming-performance'='Affiche un instantane des compteurs CPU, RAM et GPU exposes par Windows.'
        'gaming-profile-balanced'='Sauvegarde le plan d''alimentation courant puis applique le profil gaming Equilibre.'
        'gaming-profile-fps'='Applique un profil FPS prudent; les protections Windows restent actives et les changements pris en charge sont restaurables.'
        'gaming-profile-restore'='Restaure le plan d''alimentation sauvegarde avant le dernier profil gaming.'
        'gaming-resource'='Ouvre le Moniteur de ressources Windows pour suivre CPU, memoire, disque et reseau.'
        'gaming-settings'='Ouvre les reglages Xbox Game Bar de Windows.'
        'gaming-startup'='Affiche les applications de demarrage pour reperer celles qui consomment des ressources.'
        'gpu-amd'='Affiche les informations GPU AMD detectees par Windows; aucun overclocking ni changement pilote.'
        'gpu-nvidia'='Affiche les informations GPU NVIDIA detectees par Windows; aucun overclocking ni changement pilote.'
        'graphics-settings'='Ouvre les parametres graphiques Windows pour choisir les preferences par application.'
        'installed-apps'='Ouvre la page Windows des applications installees pour consulter ou desinstaller des logiciels.'
        'memory-info'='Affiche la memoire physique detectee et les principaux indicateurs d''utilisation.'
        'memory-test'='Ouvre l''outil Diagnostic de memoire Windows; le test s''effectue apres redemarrage.'
        'media-diagnose'='Verifie l''edition Windows, Media Foundation et les DLL multimedia; sur Windows N, propose le Media Feature Pack officiel.'
        'net-active'='Liste les connexions TCP actives et leurs adresses locales et distantes.'
        'net-category-private'='Passe le profil reseau actif en Prive apres confirmation; les regles de partage Windows peuvent changer.'
        'net-category-public'='Passe le profil reseau actif en Public apres confirmation pour limiter la decouverte reseau.'
        'net-dhcp'='Verifie l''interface et les parametres DHCP pour aider au diagnostic d''attribution IP.'
        'net-dns'='Demande un nom de domaine et teste sa resolution DNS.'
        'net-dns-change'='Choisit une interface puis configure ses serveurs DNS IPv4 apres sauvegarde et confirmation.'
        'net-dns-restore'='Restaure la configuration DNS sauvegardee par OnexTool pour l''interface choisie.'
        'net-gateway'='Teste la passerelle par defaut et affiche son adresse et son accessibilite.'
        'net-interfaces'='Liste les interfaces reseau, leur etat, leur adresse et leurs parametres principaux.'
        'net-ips'='Affiche les adresses IPv4 et IPv6 locales et les informations d''interface.'
        'net-ipv6'='Inspecte l''etat des liaisons IPv4 et IPv6 sans desactiver de protocole.'
        'net-packetloss'='Envoie plusieurs requetes de test et estime le taux de perte de paquets.'
        'net-ping'='Teste la connectivite avec plusieurs requetes ping vers une destination choisie.'
        'net-profile'='Liste les profils DNS personnalises enregistres localement.'
        'net-profile-apply'='Applique un profil DNS sauvegarde a l''interface reseau selectionnee.'
        'net-profile-restore'='Restaure la categorie de reseau sauvegardee avant un changement de profil.'
        'net-profile-save'='Enregistre localement un profil DNS a partir d''une interface et de serveurs choisis.'
        'net-quality'='Teste plusieurs destinations reseau pour comparer latence et pertes.'
        'net-release'='Libere le bail DHCP IPv4; la connexion peut etre interrompue jusqu''au renouvellement.'
        'net-renew'='Demande un nouveau bail DHCP IPv4 pour l''interface reseau.'
        'net-report'='Exporte les informations et diagnostics reseau dans un rapport JSON.'
        'net-speed'='Telecharge un petit fichier de test depuis Cloudflare pour estimer le debit; des donnees sont consommees.'
        'net-tcp-normal'='Sauvegarde puis regle l''autotuning TCP Windows sur Normal.'
        'net-tcp-restore'='Restaure le reglage d''autotuning TCP precedemment sauvegarde.'
        'net-tcp-view'='Affiche les reglages TCP actifs sans les modifier.'
        'network'='Examine les interfaces, la passerelle et la connectivite pour produire un diagnostic reseau.'
        'network-connections'='Ouvre la fenetre Windows des connexions reseau.'
        'power-balanced'='Selectionne le plan d''alimentation Equilibre de Windows.'
        'power-high'='Active Ultimate Performance si Windows le prend en charge; le profil peut augmenter la consommation electrique.'
        'power-report'='Genere un rapport energie Windows pour diagnostiquer les capacites et problemes d''alimentation.'
        'powershell-console'='Ouvre une console PowerShell avec elevation administrateur.'
        'process-priority'='Choisit un processus et applique une priorite temporaire, restauree a la fermeture ou via l''action de restauration.'
        'process-priority-restore'='Restaure la priorite enregistree par OnexTool pour le processus choisi.'
        'processes-top'='Trie les processus actifs par consommation memoire; aucune priorite n''est modifiee.'
        'profile-apply'='Choisit et applique un profil d''optimisation OnexTool sauvegarde.'
        'profile-delete'='Choisit puis supprime un profil d''optimisation local.'
        'profile-save'='Enregistre un profil local des reglages pris en charge pour pouvoir le reutiliser.'
        'resource-monitor'='Ouvre le Moniteur de ressources Windows.'
        'restore'='Cree un point de restauration Windows avant des modifications systeme; depend de la protection du systeme.'
        'riot'='Diagnostique Vanguard, TPM 2.0, Secure Boot et services Riot sans contourner les exigences anti-triche.'
        'riot-events'='Affiche les evenements Windows d''avertissement ou d''erreur lies a vgc/vgk/Vanguard sur les 30 derniers jours.'
        'riot-guide'='Ouvre l''assistant de reparation Riot et guide les verifications ou la reinstallation officielle de Vanguard.'
        'scheduled'='Liste des taches planifiees liees au diagnostic; ne les desactive pas automatiquement.'
        'services'='Ouvre la console Services Windows pour inspecter ou administrer les services.'
        'services-diagnose'='Affiche l''etat des services Windows concernes sans desactiver de service.'
        'settings-accent'='Choisit la couleur d''accent de l''interface OnexTool.'
        'settings-animation-off'='Desactive les animations de navigation et de survol d''OnexTool.'
        'settings-animation-on'='Active les transitions de navigation et les animations de survol d''OnexTool.'
        'settings-compact-off'='Restaure la taille standard des tuiles et l''espacement de l''interface.'
        'settings-compact-on'='Reduit la hauteur des tuiles pour afficher plus de choix a l''ecran.'
        'settings-export'='Enregistre les preferences OnexTool dans un fichier JSON a l''emplacement choisi.'
        'settings-import'='Charge un fichier JSON de preferences apres validation de son contenu.'
        'settings-info'='Affiche le nom, la version et les informations principales d''OnexTool.'
        'settings-language-en'='Passe l''interface OnexTool en anglais.'
        'settings-language-fr'='Passe l''interface OnexTool en francais.'
        'settings-log-backup'='Copie le journal courant dans le dossier local des rapports.'
        'settings-open-backups'='Ouvre le dossier local des sauvegardes OnexTool.'
        'settings-open-data'='Ouvre le dossier local des donnees, journaux et rapports OnexTool.'
        'settings-open-display'='Ouvre les parametres Windows de l''affichage.'
        'settings-open-log'='Ouvre le fichier journal OnexTool dans l''application associee.'
        'settings-open-privacy'='Ouvre les parametres de confidentialite Windows.'
        'settings-open-releases'='Ouvre la page officielle des versions OnexTool sur GitHub.'
        'settings-open-storage'='Ouvre les parametres de stockage Windows.'
        'settings-open-update'='Ouvre la page Windows Update des parametres.'
        'settings-profile-apply'='Choisit et applique un profil d''optimisation sauvegarde.'
        'settings-profile-delete'='Choisit puis supprime un profil d''optimisation local.'
        'settings-profile-save'='Enregistre un profil d''optimisation local a partir des reglages pris en charge.'
        'settings-reset'='Retablit les preferences visuelles et de langue par defaut d''OnexTool.'
        'settings-startup-off'='Retire le raccourci de demarrage automatique d''OnexTool pour votre compte.'
        'settings-startup-on'='Ajoute OnexTool au demarrage de votre compte; Windows peut demander une confirmation UAC.'
        'settings-theme-dark'='Applique le theme sombre a l''interface OnexTool.'
        'settings-theme-light'='Applique le theme clair a l''interface OnexTool.'
        'settings-update-check'='Compare la version locale avec la revision publiee sur GitHub.'
        'sfc'='Lance SFC /scannow pour verifier et tenter de reparer les fichiers systeme proteges.'
        'shader'='Supprime les caches de shaders detectes; ils seront reconstruits par Windows ou les jeux au prochain lancement.'
        'startup'='Ouvre les applications de demarrage Windows pour examiner ce qui se lance avec la session.'
        'store'='Reinitialise le cache du Microsoft Store avec l''outil integre wsreset.'
        'suggestions-disable'='Desactive les suggestions grand public Windows pour votre compte; sauvegarde registre creee.'
        'suggestions-enable'='Retablit les suggestions Windows pour votre compte; sauvegarde registre creee.'
        'sysinfo'='Ouvre Informations systeme (msinfo32) pour afficher le resume materiel et logiciel.'
        'system-bios'='Affiche le fabricant, la version et les informations BIOS/firmware detectees.'
        'system-cpu'='Affiche les details du processeur detectes via Windows.'
        'system-drivers'='Genere un inventaire des pilotes signes detectes sans les modifier.'
        'system-errors'='Affiche les erreurs systeme recentes du journal d''evenements.'
        'system-gpu'='Affiche les cartes graphiques et versions de pilote detectees.'
        'system-installed'='Liste les applications installees detectees dans les emplacements de registre pris en charge.'
        'system-mainboard'='Affiche le fabricant et le modele de la carte mere exposes par Windows.'
        'system-memory'='Affiche les barrettes detectees et les indicateurs d''utilisation de la memoire.'
        'system-os-info'='Affiche l''edition, la version, le build et la duree de fonctionnement de Windows.'
        'system-partitions'='Liste les partitions et leurs proprietes sans modifier les volumes.'
        'system-processes'='Affiche les processus les plus consommateurs de ressources.'
        'system-report'='Exporte un rapport JSON avec les informations systeme detectees.'
        'system-restore-list'='Liste les points de restauration Windows disponibles.'
        'system-restore-ui'='Ouvre l''assistant Windows de restauration du systeme.'
        'system-services'='Affiche l''etat de services systeme essentiels en lecture seule.'
        'system-smart'='Affiche les compteurs de sante disque exposes par le materiel et Windows.'
        'system-startup'='Liste les commandes de demarrage detectees via Windows Management Instrumentation.'
        'system-storage'='Affiche disques, volumes, capacites et espace libre.'
        'system-temperature'='Affiche les temperatures ACPI si le firmware et les pilotes les exposent.'
        'system-verify'='Lance SFC en mode verifyonly; analyse les fichiers proteges sans tenter de les reparer.'
        'task-scheduler'='Ouvre le Planificateur de taches Windows.'
        'taskmgr'='Ouvre le Gestionnaire des taches Windows.'
        'telemetry'='Regle le niveau de donnees de diagnostic sur le niveau requis autorise par Windows; sauvegarde et confirmation.'
        'temp'='Analyse puis nettoie les fichiers temporaires utilisateur selectionnes apres confirmation.'
        'tpm'='Affiche l''etat TPM et Secure Boot requis par certains jeux; aucune exigence n''est contournee.'
        'troubleshoot'='Ouvre les utilitaires de resolution des problemes Windows.'
        'tweak-restore'='Restaure les valeurs de registre sauvegardees par OnexTool; un point de restauration est demande si disponible.'
        'vc-diagnose'='Recherche les runtimes Visual C++ detectables et signale les versions absentes.'
        'vgc-start'='Demande confirmation puis demarre le service Riot Vanguard vgc s''il est installe.'
        'visual'='Selectionne les effets visuels Windows orientes performance; l''interface peut paraitre moins animee.'
        'windowsupdate'='Ouvre la page Windows Update sans suspendre ni desactiver les mises a jour.'
        'winget-install-selected'='Ouvre le catalogue WinGet pour choisir plusieurs applications a installer.'
        'winget-list'='Affiche les paquets installes que WinGet peut reconnaitre.'
        'winget-search'='Recherche un nom ou un identifiant dans les sources WinGet configurees.'
        'winget-uninstall'='Demande l''identifiant d''un paquet puis lance sa desinstallation via WinGet.'
        'winget-update-one'='Demande l''identifiant d''un paquet puis recherche et installe sa mise a jour via WinGet.'
        'winget-upgrade'='Demande a WinGet de mettre a jour tous les paquets reconnus; chaque resultat est affiche.'
        'winsock'='Demande confirmation puis reinitialise le catalogue Winsock; un redemarrage peut etre necessaire.'
        'wsl'='Installe le sous-systeme Windows pour Linux sans distribution; la fonctionnalite peut demander un redemarrage.'
        'wu-defaults'='Restaure les strategies Windows Update prises en charge par OnexTool a leurs valeurs par defaut.'
        'wu-policy-restore'='Choisit une sauvegarde OnexTool et restaure les strategies Windows Update sauvegardees.'
        'wu-reset'='Arrete les services requis et renomme le cache Windows Update afin qu''il soit reconstruit.'
        'wu-services'='Demarre les services Windows Update necessaires sans les desactiver durablement.'
        }
    }
    $descriptions = $script:ActionTooltipDescriptions
    if (-not $descriptions.ContainsKey($Action)) { return '' }
    if ($script:Settings.Language -eq 'en') {
        $label = Get-LocalizedActionText -Action $Action -Fallback $Action
        return "Action: $label. Windows may ask for confirmation or a restart for system changes."
    }
    return $descriptions[$Action]
}

function Set-NavigationLayout {
    if ($null -eq $script:SidePanel -or $script:SidePanel.IsDisposed) { return }
    $top = 120
    $bottom = [Math]::Max(($top + ($script:NavButtons.Count * 28)),($script:SidePanel.ClientSize.Height - 52))
    $groupCount = [Math]::Max(1,$script:NavigationGroups.Count)
    $buttonGaps = [Math]::Max(0,($script:NavButtons.Count - $groupCount)) * 3
    $fixedHeight = ($groupCount * 15) + ($groupCount * 5) + $buttonGaps
    $available = [Math]::Max(1,($bottom - $top - $fixedHeight))
    $height = [Math]::Max(25,[Math]::Min(37,[int][Math]::Floor($available / [Math]::Max(1,$script:NavButtons.Count))))
    foreach ($group in $script:NavigationGroups) {
        $label = $script:NavGroupLabels[$group.Id]
        if ($null -ne $label) {
            $label.Text = Get-NavigationGroupName $group.Id
            if ($null -ne $script:ToolTip) {
                $script:ToolTip.SetToolTip($label,(Get-NavigationGroupToolTipText $group.Id))
            }
            $label.Location = New-Object System.Drawing.Point(20,$top)
            $label.Size = New-Object System.Drawing.Size(($script:SidePanel.ClientSize.Width - 38),12)
        }
        $top += 15
        foreach ($page in $group.Pages) {
            $button = $script:NavButtonByPage[$page]
            if ($null -eq $button) { continue }
            $button.Text = Get-PageDisplayName $page
            if ($null -ne $script:ToolTip) {
                $script:ToolTip.SetToolTip($button,(Get-PageToolTipText $page))
            }
            $button.Location = New-Object System.Drawing.Point(12,$top)
            $button.Size = New-Object System.Drawing.Size(($script:SidePanel.ClientSize.Width - 24),$height)
            $top += ($height + 3)
        }
        $top += 2
    }
    $script:SidePanel.AutoScrollMinSize = New-Object System.Drawing.Size(0,($top + 8))
    if ($null -ne $script:SideFoot) {
        $script:SideFoot.Location = New-Object System.Drawing.Point(20,($script:SidePanel.ClientSize.Height - 48))
    }
}

function Set-StartupShortcut {
    param([bool]$Enable)
    $startupDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
    $shortcutPath = Join-Path $startupDir 'OnexTool.lnk'
    if (-not $Enable) {
        if (Test-Path -LiteralPath $shortcutPath) { Remove-Item -LiteralPath $shortcutPath -Force -ErrorAction Stop }
        Write-Log 'Demarrage automatique OnexTool retire pour cet utilisateur.' 'SUCCESS'
        return
    }
    $launchPath = $script:ScriptPath
    if ([string]::IsNullOrWhiteSpace($launchPath) -or -not (Test-Path -LiteralPath $launchPath)) {
        if ([string]::IsNullOrWhiteSpace($script:ScriptSource)) { throw 'La source du script n''est pas disponible pour le demarrage automatique.' }
        $launchPath = Join-Path $script:DataRoot 'OnexTool.ps1'
        [System.IO.File]::WriteAllText($launchPath,$script:ScriptSource,(New-Object System.Text.UTF8Encoding($true)))
    }
    New-Item -ItemType Directory -Path $startupDir -Force | Out-Null
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $launchPath + '"'
    $shortcut.WorkingDirectory = Split-Path -Parent $launchPath
    $shortcut.Description = 'OnexTool - Windows Utility Toolkit'
    $shortcut.Save()
    Write-Log "Demarrage automatique configure pour l''utilisateur courant : $shortcutPath" 'SUCCESS'
}

function Export-AppSettingsFile {
    $dialog = New-Object System.Windows.Forms.SaveFileDialog
    $dialog.Filter = 'Fichier JSON (*.json)|*.json'
    $dialog.FileName = 'OnexTool-settings.json'
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        Save-AppSettings
        Copy-Item -LiteralPath $script:SettingsPath -Destination $dialog.FileName -Force -ErrorAction Stop
        Write-Log "Parametres exportes : $($dialog.FileName)" 'SUCCESS'
    }
}

function Import-AppSettingsFile {
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Filter = 'Fichier JSON (*.json)|*.json'
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $candidate = Get-Content -LiteralPath $dialog.FileName -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    if ($candidate.Theme -notin @('Dark','Light') -or $candidate.Accent -notmatch '^#[0-9A-Fa-f]{6}$' -or
        $candidate.Language -notin @('fr','en') -or $candidate.Animations -isnot [bool] -or $candidate.Compact -isnot [bool]) {
        throw 'Fichier de parametres incomplet ou invalide; aucun changement applique.'
    }
    if (-not (Confirm-Action 'Remplacer les preferences OnexTool actuelles par ce fichier ? Une copie de securite sera creee.')) { return }
    Save-AppSettings
    $script:Settings.Theme = $candidate.Theme
    $script:Settings.Accent = $candidate.Accent
    $script:Settings.Language = $candidate.Language
    $script:Settings.Animations = $candidate.Animations
    $script:Settings.Compact = $candidate.Compact
    Save-AppSettings
    Apply-UiTheme
    Show-Page -Page $script:CurrentPage
    Write-Log 'Preferences restaurees depuis un fichier JSON.' 'SUCCESS'
}

function Invoke-SettingsAction {
    param([string]$Action)
    switch ($Action) {
        'settings-theme-dark' {
            $script:Settings.Theme = 'Dark'
            Save-AppSettings; Apply-UiTheme; Write-Log 'Theme sombre applique et sauvegarde.' 'SUCCESS'
        }
        'settings-theme-light' {
            $script:Settings.Theme = 'Light'
            Save-AppSettings; Apply-UiTheme; Write-Log 'Theme clair applique et sauvegarde.' 'SUCCESS'
        }
        'settings-accent' {
            $dialog = New-Object System.Windows.Forms.ColorDialog
            $dialog.Color = Get-ThemeColor 'Accent'
            if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $script:Settings.Accent = '#{0:X2}{1:X2}{2:X2}' -f $dialog.Color.R,$dialog.Color.G,$dialog.Color.B
                Save-AppSettings; Apply-UiTheme
                Write-Log "Couleur d''accent appliquee : $($script:Settings.Accent)" 'SUCCESS'
            }
        }
        { $_ -in @('settings-animation-on','settings-animation-off') } {
            $script:Settings.Animations = $Action -eq 'settings-animation-on'
            Save-AppSettings
            Write-Log ("Animations interface : {0}" -f $script:Settings.Animations) 'SUCCESS'
        }
        'settings-startup-on' {
            if (Confirm-AdvancedAction 'lancer OnexTool a chaque ouverture de session ? Windows demandera l''elevation UAC si necessaire.') {
                Invoke-Logged 'Demarrage Windows OnexTool' { Set-StartupShortcut -Enable $true }
            }
        }
        'settings-startup-off' {
            if (Confirm-Action 'Retirer OnexTool du dossier de demarrage de cet utilisateur ?') {
                Invoke-Logged 'Retrait du demarrage Windows' { Set-StartupShortcut -Enable $false }
            }
        }
        'settings-update-check' {
            Invoke-Logged 'Verification des mises a jour OnexTool' {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $remote = Invoke-RestMethod -Uri 'https://api.github.com/repos/Onnex240/OnexTool/commits/main' -Headers @{ 'User-Agent'='OnexTool' } -ErrorAction Stop
                Write-Log ("Dernier commit GitHub : {0} ({1})" -f $remote.sha,$remote.commit.committer.date) 'SUCCESS'
                Write-Log 'Le script ne se met pas a jour automatiquement; comparez le depot avant toute execution.'
            }
        }
        'settings-open-releases' { Invoke-Logged 'Ouverture versions OnexTool' { Start-Process 'https://github.com/Onnex240/OnexTool/releases' -ErrorAction Stop } }
        'settings-open-log' { Invoke-Logged 'Ouverture journal OnexTool' { if (-not (Test-Path $script:LogPath)) { New-Item -ItemType File -Path $script:LogPath -Force | Out-Null }; Start-Process notepad.exe -ArgumentList $script:LogPath -ErrorAction Stop } }
        'settings-log-backup' {
            Invoke-Logged 'Copie du journal OnexTool' {
                if (-not (Test-Path -LiteralPath $script:LogPath)) { throw 'Journal OnexTool introuvable.' }
                $target = Join-Path $script:ReportsPath ('OnexTool-log-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
                New-Item -ItemType Directory -Path $script:ReportsPath -Force | Out-Null
                Copy-Item -LiteralPath $script:LogPath -Destination $target -ErrorAction Stop
                Write-Log "Copie du journal : $target" 'SUCCESS'
            }
        }
        'settings-open-data' { Invoke-Logged 'Dossier des donnees OnexTool' { Start-Process explorer.exe -ArgumentList $script:DataRoot -ErrorAction Stop } }
        'settings-open-backups' {
            Invoke-Logged 'Dossier des sauvegardes OnexTool' {
                $path = Join-Path $script:DataRoot 'Backups'
                New-Item -ItemType Directory -Path $path -Force | Out-Null
                Start-Process explorer.exe -ArgumentList $path -ErrorAction Stop
            }
        }
        'settings-export' { Export-AppSettingsFile }
        'settings-import' { Import-AppSettingsFile }
        'settings-reset' {
            if (Confirm-Action 'Restaurer les preferences OnexTool par defaut ? Les sauvegardes et profils existants seront conserves.') {
                $script:Settings.Theme = 'Dark'
                $script:Settings.Accent = '#0078D4'
                $script:Settings.Animations = $true
                $script:Settings.Language = 'fr'
                $script:Settings.Compact = $false
                Save-AppSettings; Apply-UiTheme
                Show-Page -Page $script:CurrentPage
                Write-Log 'Preferences par defaut restaurees.' 'SUCCESS'
            }
        }
        'settings-profile-save' {
            $name = Show-TextPrompt 'Profil OnexTool' 'Nom du profil a enregistrer :'
            if ($name) { Invoke-Logged 'Enregistrement profil' { Save-OptimizationProfile -Name $name } }
        }
        'settings-profile-apply' { Select-OptimizationProfile -Apply }
        'settings-profile-delete' { Invoke-ToolAction -Action 'profile-delete' }
        { $_ -in @('settings-language-fr','settings-language-en') } {
            $script:Settings.Language = if ($Action -eq 'settings-language-en') { 'en' } else { 'fr' }
            Save-AppSettings
            Show-Page -Page $script:CurrentPage
            Write-Log ("Langue de l''interface : {0}" -f $script:Settings.Language) 'SUCCESS'
        }
        { $_ -in @('settings-compact-on','settings-compact-off') } {
            $script:Settings.Compact = $Action -eq 'settings-compact-on'
            Save-AppSettings
            Show-Page -Page $script:CurrentPage
            Write-Log ("Densite compacte : {0}" -f $script:Settings.Compact) 'SUCCESS'
        }
        'settings-info' {
            [System.Windows.Forms.MessageBox]::Show(
                ("ONEXTOOL {0}`r`nWINDOWS UTILITY TOOLKIT`r`nPowerShell {1}`r`nDonnees : {2}`r`nOne Tool. One Windows. Better Performance." -f $script:Version,$PSVersionTable.PSVersion,$script:DataRoot),
                'A propos d''OnexTool',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
        }
        'settings-open-update' { Invoke-Logged 'Windows Update' { Start-Process 'ms-settings:windowsupdate' -ErrorAction Stop } }
        'settings-open-privacy' { Invoke-Logged 'Confidentialite Windows' { Start-Process 'ms-settings:privacy' -ErrorAction Stop } }
        'settings-open-display' { Invoke-Logged 'Affichage Windows' { Start-Process 'ms-settings:display' -ErrorAction Stop } }
        'settings-open-storage' { Invoke-Logged 'Stockage Windows' { Start-Process 'ms-settings:storagesense' -ErrorAction Stop } }
        default { throw "Action Parametres non geree : $Action" }
    }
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
    if ($state -notin @('Enabled','EnablePending')) { throw "$DisplayName n$([char]0x2019)est pas confirm$([char]0x00E9) actif : $state" }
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
    $code = Show-TextPrompt 'Diagnostic Riot' ("Code VAN $([char]0x00E0) consigner (facultatif, ex. VAN 9001) :") ''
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

function Get-VanguardEvents {
    $since = (Get-Date).AddDays(-30)
    $found = @()
    $readableLogs = 0
    foreach ($logName in @('System','Application')) {
        try {
            $events = @(Get-WinEvent -FilterHashtable @{ LogName = $logName; StartTime = $since } -MaxEvents 3000 -ErrorAction Stop)
            $readableLogs++
        } catch {
            if ($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound') {
                Write-Log ("Lecture du journal {0} impossible : {1}" -f $logName,$_.Exception.Message) 'WARN'
            }
            continue
        }
        $found += @($events | Where-Object {
            $_.Level -in @(1,2,3) -and ([string]$_.Message -match '(?i)\bvgc\b|\bvgk\b|Vanguard')
        })
    }

    if ($found.Count -eq 0) {
        if ($readableLogs -eq 0) { return }
        Write-Log 'Aucun evenement Vanguard (vgc/vgk) de niveau avertissement ou erreur sur 30 jours.' 'INFO'
        return
    }
    Write-Log "$($found.Count) evenement(s) Vanguard de niveau avertissement ou erreur sur 30 jours :" 'WARN'
    foreach ($event in ($found | Sort-Object TimeCreated -Descending | Select-Object -First 12)) {
        $message = ([string]$event.Message -split "`n")[0]
        $message = $message.Substring(0,[Math]::Min(110,$message.Length))
        Write-Log ("{0:yyyy-MM-dd HH:mm} ID {1} {2} : {3}" -f $event.TimeCreated,$event.Id,$event.ProviderName,$message) 'WARN'
    }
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

    if ($Action.StartsWith('clean-') -or $Action -eq 'disk-analysis') {
        Invoke-CleanerAction -Action $Action
        return
    }
    if ($Action.StartsWith('net-')) {
        Invoke-NetworkAction -Action $Action
        return
    }
    if ($Action.StartsWith('system-')) {
        Invoke-SystemAction -Action $Action
        return
    }
    if ($Action.StartsWith('gaming-')) {
        Invoke-GamingAction -Action $Action
        return
    }
    if ($Action.StartsWith('settings-')) {
        Invoke-SettingsAction -Action $Action
        return
    }
    if ($Action.StartsWith('custom-')) {
        Invoke-WindowsCustomizationAction -Action $Action
        return
    }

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
            if ($selected.Count -and (Confirm-AdvancedAction "retirer $($selected.Count) application(s) du compte actuel ? La reintegration n$([char]0x2019)est pas garantie par OnexTool.")) {
                Invoke-Logged 'Desinstallation Appx selectionnee' {
                    New-RestorePoint
                    foreach ($name in $selected) {
                        Remove-AppxPackage -Package $byName[$name].PackageFullName -ErrorAction Stop
                        if (Get-AppxPackage -Name $name -ErrorAction SilentlyContinue) {
                            throw "La suppression de $name n$([char]0x2019)est pas confirm$([char]0x00E9)e."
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
                    if ($LASTEXITCODE -ne 0) { throw ("Windows n'a pas pu cr$([char]0x00E9)er le plan Ultimate Performance.") }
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
            if (Confirm-Action ("Revenir au plan d'alimentation $([char]0x00C9)quilibr$([char]0x00E9) ?")) {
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
            if (Confirm-Action ("Privil$([char]0x00E9)gier les performances visuelles ?")) {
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
        'cpu-info' {
                    Invoke-Logged 'Diagnostic processeur' {
                        Get-CimInstance Win32_Processor -ErrorAction Stop |
                            Select-Object Name,NumberOfCores,NumberOfLogicalProcessors,MaxClockSpeed,LoadPercentage |
                            ForEach-Object { Write-Log (($_ | Format-List | Out-String).Trim()) }
                    }
                }
                'memory-info' { Invoke-SystemAction -Action 'system-memory' }
                'gpu-amd' {
                    Invoke-Logged 'Diagnostic GPU AMD' {
                        $cards = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { $_.Name -match 'AMD|ATI|Radeon' })
                        if ($cards.Count -eq 0) { Write-Log 'Aucun GPU AMD/ATI detecte.' 'WARN'; return }
                        foreach ($card in $cards) { Write-Log ("{0} | pilote {1} | date {2}" -f $card.Name,$card.DriverVersion,$card.DriverDate) }
                        Start-Process 'ms-settings:display-advancedgraphics' -ErrorAction Stop
                    }
                }
                'gpu-nvidia' {
                    Invoke-Logged 'Diagnostic GPU NVIDIA' {
                        $cards = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { $_.Name -match 'NVIDIA|GeForce|Quadro' })
                        if ($cards.Count -eq 0) { Write-Log 'Aucun GPU NVIDIA detecte.' 'WARN'; return }
                        foreach ($card in $cards) { Write-Log ("{0} | pilote {1} | date {2}" -f $card.Name,$card.DriverVersion,$card.DriverDate) }
                        $controlPanel = Get-Command nvcplui.exe -ErrorAction SilentlyContinue
                        if ($controlPanel) { Start-Process $controlPanel.Source -ErrorAction Stop }
                        else { Write-Log 'Panneau NVIDIA non installe; ouverture des parametres graphiques Windows.' 'WARN'; Start-Process 'ms-settings:display-advancedgraphics' -ErrorAction Stop }
                    }
                }
                'graphics-settings' { Invoke-Logged 'Parametres graphiques Windows' { Start-Process 'ms-settings:display-advancedgraphics' -ErrorAction Stop } }
                { $_ -in @('explorer-hide-recent','explorer-show-recent') } {
                    $hide = $Action -eq 'explorer-hide-recent'
                    $value = if ($hide) { 0 } else { 1 }
                    $label = if ($hide) { 'Masquer les fichiers recents' } else { 'Afficher les fichiers recents' }
                    if (Confirm-AdvancedAction "$label dans Acces rapide ? Les valeurs precedentes sont sauvegardees.") {
                        Invoke-Logged $label {
                            New-RestorePoint
                            $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
                            Set-RegistryDword -Path $key -Name 'ShowRecent' -Value $value
                            Set-RegistryDword -Path $key -Name 'ShowFrequent' -Value $value
                            Write-Log 'Les changements peuvent demander une nouvelle ouverture de session.' 'WARN'
                        } -NeedsRestart
                    }
                }
                { $_ -in @('suggestions-disable','suggestions-enable') } {
                    $value = if ($Action -eq 'suggestions-disable') { 0 } else { 1 }
                    $label = if ($value -eq 0) { 'Desactiver les suggestions de contenu' } else { 'Retablir les suggestions de contenu' }
                    if (Confirm-AdvancedAction "$label ? Les valeurs de registre seront sauvegardees.") {
                        Invoke-Logged $label {
                            New-RestorePoint
                            $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
                            foreach ($name in @('SystemPaneSuggestionsEnabled','SubscribedContent-338388Enabled','SubscribedContent-353694Enabled')) {
                                Set-RegistryDword -Path $key -Name $name -Value $value
                            }
                        }
                    }
                }
                { $_ -in @('profile-save','profile-apply','profile-delete') } {
                    if ($Action -eq 'profile-save') {
                        $name = Show-TextPrompt 'Profil OnexTool' 'Nom du profil a enregistrer :'
                        if ($name) { Invoke-Logged 'Enregistrement profil' { Save-OptimizationProfile -Name $name } }
                    } elseif ($Action -eq 'profile-apply') {
                        Select-OptimizationProfile -Apply
                    } else {
                        $dir = $script:ProfilesPath
                        $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue)
                        $map = @{}; foreach ($file in $files) { $map[$file.BaseName] = $file.FullName }
                        $selected = Show-SelectionDialog 'Profils OnexTool' 'Choisissez les profils a supprimer.' @($map.Keys)
                        if ($selected.Count -and (Confirm-Action "Supprimer $($selected.Count) profil(s) OnexTool ?")) {
                            Invoke-Logged 'Suppression profils' { foreach ($name in $selected) { Remove-Item -LiteralPath $map[$name] -Force -ErrorAction Stop } }
                        }
                    }
                }
                'processes-top' { Invoke-SystemAction -Action 'system-processes' }
                'process-priority' {
                    $processes = @(Get-Process -ErrorAction Stop | Sort-Object WorkingSet64 -Descending | Select-Object -First 40)
                    $map = @{}
                    foreach ($process in $processes) { $map[("{0} | PID {1} | {2:N0} MB" -f $process.ProcessName,$process.Id,($process.WorkingSet64 / 1MB))] = $process.Id }
                    $selected = Show-SelectionDialog 'Priorite processus' 'Selectionnez un processus. Evitez High pour les applications systeme.' @($map.Keys)
                    if ($selected.Count -eq 0) { return }
                    $priority = Show-SelectionDialog 'Nouvelle priorite' 'Les priorites sont temporaires et peuvent etre retablies a Normal.' @('BelowNormal','Normal','AboveNormal','High')
                    if ($priority.Count -and (Confirm-AdvancedAction "definir la priorite du processus sur $($priority[0]) ?")) {
                        Invoke-Logged 'Modification temporaire priorite processus' {
                            $pid = $map[$selected[0]]
                            $process = Get-Process -Id $pid -ErrorAction Stop
                            $old = [string]$process.PriorityClass
                            $backupDir = Join-Path $script:DataRoot 'Backups\ProcessPriority'
                            New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
                            [pscustomobject]@{ Process=$process.ProcessName; PID=$pid; Original=$old; Created=(Get-Date).ToString('o') } |
                                ConvertTo-Json | Set-Content -LiteralPath (Join-Path $backupDir ('priority-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))) -Encoding UTF8
                            $process.PriorityClass = [System.Enum]::Parse([System.Diagnostics.ProcessPriorityClass],[string]$priority[0])
                            $check = Get-Process -Id $pid -ErrorAction Stop
                            if ([string]$check.PriorityClass -ne $priority[0]) { throw 'La priorite demandee n''a pas ete confirmee.' }
                            Write-Log ("{0} PID {1}: {2} -> {3}" -f $process.ProcessName,$pid,$old,$priority[0]) 'SUCCESS'
                        }
                    }
                }
                'process-priority-restore' {
                    $dir = Join-Path $script:DataRoot 'Backups\ProcessPriority'
                    $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue)
                    if ($files.Count -eq 0) { Write-Log 'Aucune sauvegarde de priorite trouvee.' 'WARN'; return }
                    $map = @{}; foreach ($file in $files) { $map[$file.Name] = $file.FullName }
                    $selected = Show-SelectionDialog 'Priorites sauvegardees' 'Selectionnez une priorite a restaurer.' @($map.Keys | Sort-Object -Descending)
                    if ($selected.Count -and (Confirm-Action 'Restaurer la priorite du processus si ce PID existe encore ?')) {
                        Invoke-Logged 'Restauration priorite processus' {
                            $saved = Get-Content -LiteralPath $map[$selected[0]] -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                            $process = Get-Process -Id $saved.PID -ErrorAction Stop
                            $process.PriorityClass = [System.Enum]::Parse([System.Diagnostics.ProcessPriorityClass],[string]$saved.Original)
                            Write-Log "Priorite restauree : $($saved.Process) PID $($saved.PID) -> $($saved.Original)" 'SUCCESS'
                        }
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
                        if ($verified.State -notin @('Installed','InstallPending')) { throw "Windows ne confirme pas l$([char]0x2019)installation du Media Feature Pack : $($verified.State)" }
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
                Write-Log "OpenSSH Server : $($check.State); le service n$([char]0x2019)a pas ete demarre."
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
        'memory-test' {
            if (Confirm-Action 'Ouvrir le Diagnostic de memoire Windows ? Le programme peut demander un redemarrage pour effectuer le test.') {
                Invoke-Logged 'Diagnostic memoire Windows' { Start-Process mdsched.exe -ErrorAction Stop }
            }
        }
        'troubleshoot' { Invoke-Logged 'Depanneurs Windows' { Start-Process 'ms-settings:troubleshoot' -ErrorAction Stop } }
        'env-variables' { Invoke-Logged 'Proprietes systeme avancees' { Start-Process SystemPropertiesAdvanced.exe -ErrorAction Stop } }
        'task-scheduler' { Invoke-Logged 'Planificateur de taches' { Start-Process taskschd.msc -ErrorAction Stop } }
        'installed-apps' { Invoke-Logged 'Applications installees Windows' { Start-Process 'ms-settings:appsfeatures' -ErrorAction Stop } }
        'resource-monitor' { Invoke-Logged 'Moniteur de ressources' { Start-Process resmon.exe -ErrorAction Stop } }
        'powershell-console' {
            Invoke-Logged 'Console PowerShell admin' {
                Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ErrorAction Stop
            }
        }
        'power-report' {
            Invoke-Logged 'Rapport energie Windows' {
                New-Item -ItemType Directory -Path $script:ReportsPath -Force | Out-Null
                $report = Join-Path $script:ReportsPath ('energy-{0}.html' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
                Invoke-External 'powercfg.exe' @('/energy','/duration','15','/output',$report)
                if (-not (Test-Path -LiteralPath $report)) { throw 'powercfg.exe did not generate the expected report.' }
                Write-Log "Rapport energie : $report" 'SUCCESS'
                Start-Process $report -ErrorAction Stop
            }
        }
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
        'riot-events' {
            Invoke-Logged 'Evenements Windows Riot Vanguard' { Get-VanguardEvents }
        }
        'vgc-start' {
            if (Confirm-AdvancedAction 'configurer vgc en demarrage automatique et le demarrer ?') {
                Invoke-Logged 'Demarrage Vanguard' {
                    New-RestorePoint
                    Get-Service vgc -ErrorAction Stop | Out-Null
                    Set-Service vgc -StartupType Automatic -ErrorAction Stop
                    Start-Service vgc -ErrorAction Stop
                    if ((Get-Service vgc -ErrorAction Stop).Status -ne 'Running') { throw ("Le service vgc ne confirme pas son d$([char]0x00E9)marrage.") }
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
                    if ($feature.State -notin @('Enabled','EnablePending')) { throw "WSL n$([char]0x2019)est pas confirm$([char]0x00E9) actif : $($feature.State)" }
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
    $label.ForeColor = Get-ThemeColor 'Text'
    $style = [System.Drawing.FontStyle]::Regular
    if ($Bold) { $style = [System.Drawing.FontStyle]::Bold }
    $label.Font = New-Object System.Drawing.Font('Segoe UI',$Size,$style)
    $label.AutoEllipsis = $true
    $Parent.Controls.Add($label)
    return $label
}

function Get-ActionIconName {
    param([string]$Action)
    if ($Action -match '^(clean-|temp$|shader$|disk-analysis$)') { return 'Cleaner' }
    if ($Action -match '^(net-|dns$|winsock$|network)') { return 'Network' }
    if ($Action -match '^(gaming-|game-|gpu-|riot-)') { return 'Gaming' }
    if ($Action -match '^custom-') { return 'Palette' }
    if ($Action -match '^(settings-|profile-)') { return 'Settings' }
    if ($Action -match '^(winget-|install:|dotnet|directx-download)') { return 'Install' }
    if ($Action -match '^(windowsupdate|wu-|sfc$|dism-|chkdsk$|restore$|features)') { return 'Repair' }
    if ($Action -match '^(system-|device$|sysinfo$|memory-test$)') { return 'System' }
    if ($Action -match '^(tweak|visual|power-|startup$|app-background|telemetry|services-)') { return 'Sliders' }
    return 'Tools'
}

function New-IconBadgeBitmap {
    param([string]$Name,[System.Drawing.Color]$Color = [System.Drawing.Color]::Empty)
    if ($Color.IsEmpty) { $Color = Get-ThemeColor 'Accent' }
    $size = 38
    $tint = Get-AccentTintColor
    $key = 'Badge|{0}|{1}|{2}|{3}' -f $Name,$size,$Color.ToArgb(),$tint.ToArgb()
    if ($script:IconCache.ContainsKey($key)) { return $script:IconCache[$key] }

    $bitmap = New-Object System.Drawing.Bitmap($size,$size)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $graphics.Clear([System.Drawing.Color]::Transparent)
    $tintBrush = New-Object System.Drawing.SolidBrush($tint)
    $glyph = New-OnexIconBitmap -Name $Name -Size 20 -Color $Color
    try {
        $graphics.FillEllipse($tintBrush,1,1,36,36)
        $graphics.DrawImage($glyph,9,9,20,20)
    } finally {
        $tintBrush.Dispose()
        $graphics.Dispose()
    }
    $script:IconCache[$key] = $bitmap
    return $bitmap
}

function New-ToolButton {
    param([string]$Text,[string]$Action,[int]$X = 0,[int]$Y = 0,[int]$W = 280)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = Get-LocalizedActionText -Action $Action -Fallback $Text
    $b.Tag = $Action
    $actionTooltip = Get-ActionTooltipText -Action $Action
    if ([string]::IsNullOrWhiteSpace($actionTooltip)) {
        throw "Aucune description d'infobulle n'est definie pour l'action '$Action'."
    }
    $script:ToolTip.SetToolTip($b,$actionTooltip)
    $height = if ($script:Settings.Compact) { 62 } else { 72 }
    $margin = if ($script:Settings.Compact) { 6 } else { 8 }
    $b.Size = New-Object System.Drawing.Size($W,$height)
    $b.Margin = New-Object System.Windows.Forms.Padding($margin)
    $b.Image = New-IconBadgeBitmap -Name (Get-ActionIconName $Action) -Color (Get-ThemeColor 'Accent')
    $b.ImageAlign = 'MiddleLeft'
    $b.TextImageRelation = 'ImageBeforeText'
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = Get-ThemeColor 'Border'
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::Empty
    $b.BackColor = Get-ThemeColor 'Surface'
    $b.ForeColor = Get-ThemeColor 'Text'
    $b.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
    $b.TextAlign = 'MiddleLeft'
    $b.AutoEllipsis = $true
    $b.Padding = New-Object System.Windows.Forms.Padding(12,0,28,0)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.FlatAppearance.MouseDownBackColor = Get-ThemeColor 'Accent'
    $b.Add_Paint([System.Windows.Forms.PaintEventHandler]{
        param($sender, $eventArgs)
        $hovered = $sender.ClientRectangle.Contains($sender.PointToClient([System.Windows.Forms.Control]::MousePosition))
        $color = if ($hovered) { Get-ThemeColor 'Accent' } else { Get-ThemeColor 'Muted' }
        $pen = New-Object System.Drawing.Pen($color,1.5)
        try {
            $x = $sender.Width - 16
            $y = [int]($sender.Height / 2)
            $eventArgs.Graphics.DrawLine($pen,($x - 3),($y - 4),$x,$y)
            $eventArgs.Graphics.DrawLine($pen,$x,$y,($x - 3),($y + 4))
        } finally { $pen.Dispose() }
    })
    $b.Add_MouseEnter([System.EventHandler]{
        param($sender, $eventArgs)
        Set-ButtonHoverAnimation -Button $sender -Hover $true
        $sender.Invalidate()
    })
    $b.Add_MouseLeave([System.EventHandler]{
        param($sender, $eventArgs)
        Set-ButtonHoverAnimation -Button $sender -Hover $false
        $sender.Invalidate()
    })
    $b.Add_Click([System.EventHandler]{
        param($sender, $eventArgs)
        try {
            Invoke-ToolAction -Action ([string]$sender.Tag)
        } catch {
            Write-Log ("Echec de l''action {0} : {1}" -f $sender.Tag,$_.Exception.Message) 'ERROR'
            [System.Windows.Forms.MessageBox]::Show(
                $_.Exception.Message, 'OnexTool - Erreur',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
        }
    })
    return $b
}

function Add-ButtonGrid {
    param([array]$Items,[int]$Y = 0)
    foreach ($item in $Items) {
        $script:ActionPanel.Controls.Add((New-ToolButton ([string]$item[0]) ([string]$item[1]) 0 0 280))
    }
}

function New-SectionTitle {
    param([string]$Text,[string]$Sub = '')
    if ($script:Settings.Language -eq 'en') {
        switch ($script:CurrentPage) {
            'Dashboard' { $Text='Welcome to ONEXTOOL'; $Sub=("WINDOWS UTILITY TOOLKIT $([char]0x2022) One Tool. One Windows. Better Performance.") }
            'Tweaks' { $Text='Make Windows work your way'; $Sub='Choose a safe essential tweak or review advanced changes with backups.' }
            'Repair' { $Text='Repair Windows with confidence'; $Sub='Use built-in Microsoft tools to inspect and restore system health.' }
            'Gaming' { $Text='Ready for game time'; $Sub='Practical diagnostics and careful tuning, without disabling protections.' }
            'Cleaner' { $Text='Make room for what matters'; $Sub='Review cleanup estimates first and confirm before deleting files.' }
            'Network' { $Text='Get your connection back on track'; $Sub='Run quick checks; backed-up settings make supported changes reversible.' }
            'System' { $Text='Your PC, at a glance'; $Sub='Hardware, integrity, drivers and reports from data Windows can provide.' }
            'Install' { $Text='Get your apps set up'; $Sub='Browse the WinGet catalog and verify installation results.' }
            'Config' { $Text='Set up Windows features'; $Sub='Availability depends on your Windows edition and may require a restart.' }
            'Updates' { $Text='Stay up to date'; $Sub='Open Windows Update; OnexTool never disables security updates.' }
            'Tools' { $Text='Handy Windows tools'; $Sub='Quick access to built-in utilities and diagnostics.' }
            'Settings' { $Text='Make OnexTool yours'; $Sub='Personalize the look, language, profiles and local backups.' }
            'Customize' { $Text='Personalize Windows'; $Sub='Appearance and sign-in options with registry backups and clear diagnostics.' }
            'Logs' { $Text='Your activity, clearly logged'; $Sub='Review operations, results and errors in one place.' }
        }
    } else {
        switch ($script:CurrentPage) {
            'Dashboard' { $Text='Bienvenue dans ONEXTOOL'; $Sub=("WINDOWS UTILITY TOOLKIT $([char]0x2022) One Tool. One Windows. Better Performance.") }
            'Tweaks' { $Text=("Optimisez Windows $([char]0x00E0) votre fa$([char]0x00E7)on"); $Sub=("Actions essentielles et avanc$([char]0x00E9)es, avec confirmations et sauvegardes.") }
            'Repair' { $Text=("R$([char]0x00E9)parez Windows en confiance"); $Sub=("Outils Microsoft int$([char]0x00E9)gr$([char]0x00E9)s pour analyser et restaurer le syst$([char]0x00E8)me.") }
            'Gaming' { $Text=("Pr$([char]0x00EA)t pour vos jeux"); $Sub=("Diagnostics et r$([char]0x00E9)glages prudents, sans d$([char]0x00E9)sactiver les protections.") }
            'Cleaner' { $Text='Gagnez de la place, sans mauvaise surprise'; $Sub='Commencez par analyser, puis confirmez toute suppression.' }
            'Network' { $Text=("Diagnostiquez votre r$([char]0x00E9)seau"); $Sub=("Tests rapides et r$([char]0x00E9)glages sauvegard$([char]0x00E9)s avant application.") }
            'System' { $Text=("Votre syst$([char]0x00E8)me, en un regard"); $Sub=("Mat$([char]0x00E9)riel, int$([char]0x00E9)grit$([char]0x00E9), pilotes et rapports, selon les donn$([char]0x00E9)es disponibles.") }
            'Install' { $Text='Installez vos applications'; $Sub=("Catalogue WinGet : chaque installation est v$([char]0x00E9)rifi$([char]0x00E9)e.") }
            'Config' { $Text='Configurez Windows'; $Sub=("Fonctionnalit$([char]0x00E9)s facultatives selon votre $([char]0x00E9)dition de Windows.") }
            'Updates' { $Text=("Gardez Windows $([char]0x00E0) jour"); $Sub=("Ouvrez Windows Update; la s$([char]0x00E9)curit$([char]0x00E9) Windows reste activ$([char]0x00E9)e.") }
            'Tools' { $Text='Vos outils Windows'; $Sub=("Acc$([char]0x00E8)s direct aux utilitaires int$([char]0x00E9)gr$([char]0x00E9)s et aux diagnostics.") }
            'Settings' { $Text='Personnalisez OnexTool'; $Sub=("Th$([char]0x00E8)me, langue, profils et sauvegardes : vos pr$([char]0x00E9)f$([char]0x00E9)rences restent locales.") }
            'Customize' { $Text='Personnalisez Windows'; $Sub='Theme, affichage, connexion et options avancees avec sauvegardes.' }
            'Logs' { $Text=("Historique des op$([char]0x00E9)rations"); $Sub=("Retrouvez les actions, r$([char]0x00E9)sultats et erreurs dans le journal.") }
        }
    }
    $icon = New-Object System.Windows.Forms.PictureBox
    $icon.Name = 'SectionIcon'
    $icon.Location = New-Object System.Drawing.Point(2,2)
    $icon.Size = New-Object System.Drawing.Size(40,40)
    $icon.SizeMode = 'Zoom'
    $icon.BackColor = [System.Drawing.Color]::Transparent
    $icon.Image = New-IconBadgeBitmap -Name (Get-PageIconName $script:CurrentPage) -Color (Get-ThemeColor 'Accent')
    $script:PageBody.Controls.Add($icon)
    $t = New-Object System.Windows.Forms.Label
    $t.Text = $Text
    $t.Name = 'SectionTitle'
    $t.AutoSize = $false
    $t.AutoEllipsis = $true
    $t.Size = New-Object System.Drawing.Size([Math]::Max(200,($script:PageBody.ClientSize.Width - 64)),34)
    $t.ForeColor = Get-ThemeColor 'Text'
    $t.Font = New-Object System.Drawing.Font('Segoe UI',20,[System.Drawing.FontStyle]::Bold)
    $t.Location = New-Object System.Drawing.Point(52,2)
    $script:PageBody.Controls.Add($t)
    if ($Sub) {
        $s = New-Object System.Windows.Forms.Label
        $s.Text = $Sub
        $s.Name = 'SectionSubtitle'
        $s.AutoSize = $false
        $s.ForeColor = Get-ThemeColor 'Muted'
        $s.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Regular)
        $s.AutoEllipsis = $true
        $s.Size = New-Object System.Drawing.Size([Math]::Max(200,($script:PageBody.ClientSize.Width - 64)),24)
        $s.Location = New-Object System.Drawing.Point(52,39)
        $script:PageBody.Controls.Add($s)
    }
}

function New-InfoCard {
    param([string]$Name,[string]$Value,[int]$Width = 320)
    $card = New-Object System.Windows.Forms.Panel
    $card.Size = New-Object System.Drawing.Size($Width,108)
    $card.Margin = New-Object System.Windows.Forms.Padding(8)
    $card.Tag = 'InfoCard'
    $card.Name = $Name
    $card.BackColor = Get-ThemeColor 'Background'
    $card.Add_Paint([System.Windows.Forms.PaintEventHandler]{
        param($sender, $eventArgs)
        $graphics = $eventArgs.Graphics
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $radius = 12
        $path = New-Object System.Drawing.Drawing2D.GraphicsPath
        $surfaceBrush = New-Object System.Drawing.SolidBrush((Get-ThemeColor 'Surface'))
        $tintBrush = New-Object System.Drawing.SolidBrush((Get-AccentTintColor))
        $border = New-Object System.Drawing.Pen((Get-ThemeColor 'Border'))
        try {
            $path.AddArc(1,1,$radius,$radius,180,90)
            $path.AddArc(($sender.Width - $radius - 2),1,$radius,$radius,270,90)
            $path.AddArc(($sender.Width - $radius - 2),($sender.Height - $radius - 2),$radius,$radius,0,90)
            $path.AddArc(1,($sender.Height - $radius - 2),$radius,$radius,90,90)
            $path.CloseFigure()
            $graphics.FillPath($surfaceBrush,$path)
            $graphics.DrawPath($border,$path)
            $graphics.FillEllipse($tintBrush,14,13,34,34)
            $graphics.DrawLine($border,14,54,($sender.Width - 14),54)
        } finally {
            $path.Dispose()
            $surfaceBrush.Dispose()
            $tintBrush.Dispose()
            $border.Dispose()
        }
    })
    $icon = New-Object System.Windows.Forms.PictureBox
    $icon.Name = 'CardIcon'
    $icon.Location = New-Object System.Drawing.Point(21,20)
    $icon.Size = New-Object System.Drawing.Size(20,20)
    $icon.SizeMode = 'Zoom'
    $icon.BackColor = [System.Drawing.Color]::Transparent
    $icon.Image = New-OnexIconBitmap -Name (Get-InfoCardIconName $Name) -Size 18 -Color (Get-ThemeColor 'Accent')
    $card.Controls.Add($icon)
    $nameLabel = New-Object System.Windows.Forms.Label
    $nameLabel.Text = switch ($Name) {
        'WindowsUpdate' { 'Windows Update' }
        'SecureBoot' { 'Secure Boot' }
        'DotNet4' { '.NET Framework' }
        default { $Name }
    }
    $nameLabel.Name = 'CardTitle'
    $nameLabel.Text = $nameLabel.Text.ToUpperInvariant()
    $nameLabel.Location = New-Object System.Drawing.Point(58,14)
    $nameLabel.Size = New-Object System.Drawing.Size(($Width - 72),22)
    $nameLabel.ForeColor = Get-ThemeColor 'Muted'
    $nameLabel.Font = New-Object System.Drawing.Font('Segoe UI',8.5,[System.Drawing.FontStyle]::Bold)
    $valueLabel = New-Object System.Windows.Forms.Label
    $valueLabel.Text = $Value
    $valueLabel.Name = 'CardValue'
    $valueLabel.Location = New-Object System.Drawing.Point(14,61)
    $valueLabel.Size = New-Object System.Drawing.Size(($Width - 28),38)
    $valueLabel.ForeColor = Get-ThemeColor 'Text'
    $valueLabel.Font = New-Object System.Drawing.Font('Segoe UI',10,[System.Drawing.FontStyle]::Bold)
    $valueLabel.AutoEllipsis = $true
    $card.Controls.Add($nameLabel)
    $card.Controls.Add($valueLabel)
    if ($null -ne $script:ToolTip) {
        $cardTooltip = "$($nameLabel.Text): $Value"
        $script:ToolTip.SetToolTip($card,$cardTooltip)
        $script:ToolTip.SetToolTip($nameLabel,$cardTooltip)
        $script:ToolTip.SetToolTip($valueLabel,$cardTooltip)
    }
    return $card
}

function Arrange-ActionPanel {
    $panel = $script:ActionPanel
    if ($null -eq $panel -or $panel.IsDisposed) { return }
    if ($null -ne $script:PageAnimationTimer) { Stop-PageAnimation }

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

function Set-ButtonHoverAnimation {
    param([System.Windows.Forms.Button]$Button,[bool]$Hover,[switch]$Force)
    if ($null -eq $Button -or $Button.IsDisposed) { return }
    $isNav = [Array]::IndexOf($script:NavButtons,$Button) -ge 0
    $base = if (-not $isNav) { Get-ThemeColor 'Surface' } elseif ($Button.Tag -eq $script:CurrentPage) { Get-ThemeColor 'Surface' } else { Get-ThemeColor 'Header' }
    $target = if ($Hover) { Get-ThemeColor 'Hover' } else { $base }
    if (-not $isNav) {
        $Button.FlatAppearance.BorderColor = if ($Hover) { Get-ThemeColor 'Accent' } else { Get-ThemeColor 'Border' }
    }
    if ((-not $script:Settings.Animations -or $env:ONEXTOOL_SELFTEST -eq '1') -and -not $Force) {
        $Button.BackColor = $target
        return
    }

    $script:HoverAnimationStates[$Button] = @{
        From = $Button.BackColor
        To = $target
        Step = 0
    }
    if ($null -ne $script:HoverAnimationTimer) { return }

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 15
    $timer.Add_Tick([System.EventHandler]{
        param($sender, $eventArgs)
        foreach ($control in @($script:HoverAnimationStates.Keys)) {
            if ($control.IsDisposed) {
                [void]$script:HoverAnimationStates.Remove($control)
                continue
            }
            $state = $script:HoverAnimationStates[$control]
            $state.Step++
            $progress = [Math]::Min(1.0,($state.Step / 8.0))
            $ease = 1.0 - [Math]::Pow((1.0 - $progress),3)
            $red = [int][Math]::Round($state.From.R + (($state.To.R - $state.From.R) * $ease))
            $green = [int][Math]::Round($state.From.G + (($state.To.G - $state.From.G) * $ease))
            $blue = [int][Math]::Round($state.From.B + (($state.To.B - $state.From.B) * $ease))
            $control.BackColor = [System.Drawing.Color]::FromArgb($red,$green,$blue)
            if ($progress -ge 1.0) {
                $control.BackColor = $state.To
                [void]$script:HoverAnimationStates.Remove($control)
            }
        }
        if ($script:HoverAnimationStates.Count -eq 0) {
            $sender.Stop()
            $sender.Dispose()
            $script:HoverAnimationTimer = $null
        }
    })
    $script:HoverAnimationTimer = $timer
    $timer.Start()
}

function Stop-ButtonHoverAnimation {
    if ($null -ne $script:HoverAnimationTimer) {
        $script:HoverAnimationTimer.Stop()
        $script:HoverAnimationTimer.Dispose()
        $script:HoverAnimationTimer = $null
    }
    $script:HoverAnimationStates = @{}
}

function Start-PageAnimation {
    param([switch]$Force)
    if (($env:ONEXTOOL_SELFTEST -eq '1' -and -not $Force) -or
        (-not $script:Settings.Animations -and -not $Force) -or $null -eq $script:ActionPanel) { return }
    if ($null -ne $script:PageAnimationTimer) { Stop-PageAnimation }

    $entries = New-Object System.Collections.ArrayList
    $index = 0
    foreach ($control in $script:ActionPanel.Controls) {
        $targetLeft = $control.Left
        $targetTop = $control.Top
        $control.Left = $targetLeft + 16
        $control.Top = $targetTop + 12
        [void]$entries.Add(@{
            Control = $control
            TargetLeft = $targetLeft
            TargetTop = $targetTop
            DelayTicks = [int][Math]::Floor($index / 3)
        })
        $index++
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
            if ($entry.DelayTicks -gt 0) {
                $entry.DelayTicks--
                $finished = $false
                continue
            }
            $leftDistance = $control.Left - $entry.TargetLeft
            $topDistance = $control.Top - $entry.TargetTop
            if ($leftDistance -gt 0) {
                $step = [Math]::Max(1,[int][Math]::Ceiling($leftDistance * 0.4))
                $control.Left = [Math]::Max($entry.TargetLeft,($control.Left - $step))
            }
            if ($topDistance -gt 0) {
                $step = [Math]::Max(1,[int][Math]::Ceiling($topDistance * 0.4))
                $control.Top = [Math]::Max($entry.TargetTop,($control.Top - $step))
            }
            if ($control.Left -gt $entry.TargetLeft -or $control.Top -gt $entry.TargetTop) { $finished = $false }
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

function Stop-PageAnimation {
    foreach ($entry in $script:PageAnimationEntries) {
        $control = $entry.Control
        if ($null -ne $control -and -not $control.IsDisposed) {
            $control.Left = $entry.TargetLeft
            $control.Top = $entry.TargetTop
        }
    }
    if ($null -ne $script:PageAnimationTimer) {
        $script:PageAnimationTimer.Stop()
        $script:PageAnimationTimer.Dispose()
        $script:PageAnimationTimer = $null
    }
    $script:PageAnimationEntries = @()
}

function Show-Page {
    param([string]$Page)
    $script:CurrentPage = $Page
    Stop-PageAnimation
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
            New-SectionTitle 'Bienvenue sur ONEXTOOL' ("WINDOWS UTILITY TOOLKIT $([char]0x2022) One Tool. One Windows. Better Performance.")
            try {
                $info = Get-SystemInfo
                $script:ActionPanel.Location = New-Object System.Drawing.Point(0,82)
                foreach ($prop in $info.PSObject.Properties) {
                    $script:ActionPanel.Controls.Add((New-InfoCard $prop.Name ([string]$prop.Value) 320))
                }
                $script:ActionPanel.Controls.Add((New-ToolButton 'Creer un point de restauration' 'restore' 0 0 280))
                $script:ActionPanel.Controls.Add((New-ToolButton 'Ouvrir Windows Update' 'windowsupdate' 0 0 280))
                $script:ActionPanel.Controls.Add((New-ToolButton 'Gestionnaire de peripheriques' 'device' 0 0 280))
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
                @('[AVANCE] Ultimate Performance','power-high'),@('Ouvrir gestionnaire des services','services'),
                @('Diagnostic CPU','cpu-info'),@('Diagnostic memoire RAM','memory-info'),
                @('Diagnostic GPU AMD','gpu-amd'),@('Diagnostic GPU NVIDIA','gpu-nvidia'),
                @('Parametres graphiques Windows','graphics-settings'),@('Masquer fichiers recents Explorer','explorer-hide-recent'),
                @('Restaurer fichiers recents Explorer','explorer-show-recent'),@('Desactiver suggestions Windows','suggestions-disable'),
                @('Restaurer suggestions Windows','suggestions-enable'),@('Processus consommateurs RAM','processes-top'),
                @('Priorite temporaire d''un processus','process-priority'),@('Restaurer priorite processus','process-priority-restore'),
                @('Enregistrer un profil de reglages','profile-save'),@('Appliquer un profil de reglages','profile-apply'),
                @('Supprimer un profil de reglages','profile-delete'),@('Diagnostic parametres TCP','net-tcp-view'),
                @('Parametres de confidentialite','settings-open-privacy')
            )
        }
        'Customize' {
            New-SectionTitle 'Personnaliser Windows' 'Theme et options de session inspirés des reglages modernes Windows; chaque modification est sauvegardee et reversible.'
            Add-ButtonGrid @(
                @('Theme sombre Windows','custom-theme-dark'),@('Theme clair Windows','custom-theme-light'),
                @('Activer transparence Windows','custom-transparency-on'),@('Desactiver transparence Windows','custom-transparency-off'),
                @('Accent sur demarrer et barre des taches','custom-taskbar-accent-on'),@('Retirer accent demarrer et barre des taches','custom-taskbar-accent-off'),
                @('Accent sur les barres de titre','custom-titlebar-accent-on'),@('Retirer accent des barres de titre','custom-titlebar-accent-off'),
                @('Activer flou de connexion','custom-signin-blur-on'),@('Desactiver flou de connexion','custom-signin-blur-off'),
                @('Afficher ecran de verrouillage','custom-lockscreen-on'),@('Masquer ecran de verrouillage','custom-lockscreen-off'),
                @('Afficher details ecran bleu','custom-bsod-details-on'),@('Masquer details ecran bleu','custom-bsod-details-off'),
                @('Afficher messages de connexion detailles','custom-signin-status-on'),@('Masquer messages de connexion detailles','custom-signin-status-off'),
                @('Afficher Corbeille dans le volet Explorateur','custom-recyclebin-on'),@('Masquer Corbeille du volet Explorateur','custom-recyclebin-off'),
                @('Etat actuel des reglages Windows','custom-status'),@('Etats de veille pris en charge','custom-power-diagnose'),
                @('Diagnostic veille et mise en attente','custom-standby-diagnose'),@('Diagnostic noms courts NTFS','custom-ntfs-diagnose'),
                @('Diagnostic partage Internet et stockage','custom-services-diagnose'),@('Restaurer les reglages registre sauvegardes','tweak-restore')
            )
        }
        'Repair' {
            New-SectionTitle ("R$([char]0x00E9)paration syst$([char]0x00E8)me") ("Outils Microsoft int$([char]0x00E9)gr$([char]0x00E9)s pour analyser et r$([char]0x00E9)parer Windows.")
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
            New-SectionTitle 'Gaming & Anti-cheat' ("Diagnostics et maintenance sans d$([char]0x00E9)sactiver les protections.")
            Add-ButtonGrid @(
                @('Diagnostic TPM / Secure Boot','tpm'),@('Diagnostic Riot Vanguard','riot'),@('Evenements Windows Vanguard (30 jours)','riot-events'),@('Demarrer service Vanguard','vgc-start'),
                @('Nettoyer caches shaders','shader'),@('Etat Microsoft Defender','defender'),@('Diagnostic reseau','network'),
                @('SFC /scannow','sfc'),@('DISM RestoreHealth','dism-repair'),@('Pilotes graphiques','drivers'),
                @('Assistant reparation / reinstallation Riot','riot-guide'),@('Installer runtimes Visual C++','install:Microsoft.VCRedist.2015+.x64'),
                @('Page officielle DirectX End-User Runtime','directx-download'),
                @('Etat et parametres Xbox Game Bar','gaming-gamebar-status'),@('Desactiver capture en arriere-plan','gaming-gamebar-off'),
                @('Retablir capture Game Bar','gaming-gamebar-on'),@('Preferences graphiques par jeu','gaming-graphics'),
                @('Etat HAGS et options graphiques','gaming-hags'),@('Diagnostic GPU AMD','gpu-amd'),
                @('Diagnostic GPU NVIDIA','gpu-nvidia'),@('Instantane CPU/RAM/GPU','gaming-performance'),
                @('Mesure latence reseau','gaming-latency'),@('Moniteur de ressources','gaming-resource'),
                @('Applications au demarrage','gaming-startup'),@('Parametres Game Bar','gaming-settings'),
                @('Profil FPS prudent (capture OFF)','gaming-profile-fps'),@('Profil gaming Equilibre','gaming-profile-balanced'),
                @('Restaurer le plan gaming precedent','gaming-profile-restore'),@('Top processus actifs/RAM','processes-top'),
                @('Enregistrer profil gaming personnel','profile-save'),@('Appliquer profil gaming personnel','profile-apply'),
                @('Restaurer reglages registre sauvegardes','tweak-restore')
            )
        }
        'Cleaner' {
            New-SectionTitle 'Nettoyage et stockage' 'Analyse avant action; les suppressions sensibles demandent confirmation et les fichiers choisis peuvent aller dans la Corbeille.'
            Add-ButtonGrid @(
                @('Analyser espace recuperable','clean-scan'),@('Nettoyer temporaires utilisateur','clean-user-temp'),
                @('Nettoyer temporaires Windows','clean-windows-temp'),@('Nettoyage Windows Update (renommer cache)','wu-reset'),
                @('Nettoyer miniatures Windows','clean-thumbnail'),@('Nettoyer caches DirectX/GPU','shader'),
                @('Nettoyer caches navigateurs','clean-browser-cache'),@('Archiver/vider journal OnexTool','clean-logs'),
                @('Nettoyer vidages de plantage utilisateur','clean-crash'),@('Prefetch ancien avec sauvegarde','clean-prefetch'),
                @('Vider la Corbeille','clean-recycle-bin'),@('Analyser gros fichiers >500 Mo','clean-large-scan'),
                @('Analyser volumes et espace disque','disk-analysis'),@('Ouvrir Nettoyage de disque Windows','clean-windows'),
                @('Choisir telechargements a supprimer','clean-downloads'),@('Ouvrir Telechargements','clean-open-downloads'),
                @('Parametres Storage Sense / Delivery Optimization','clean-delivery'),@('Historique des nettoyages','clean-history'),
                @('Activer nettoyage TEMP hebdomadaire','clean-auto-enable'),@('Desactiver nettoyage TEMP planifie','clean-auto-disable'),
                @('Nettoyage personnalise vers Corbeille','clean-custom'),@('Ouvrir dossier TEMP utilisateur','clean-open-temp')
            )
        }
        'Network' {
            New-SectionTitle 'Diagnostic et configuration reseau' 'Mesures locales; les changements DNS, TCP et profil demandent confirmation et sauvegarde.'
            Add-ButtonGrid @(
                @('Test ping (5 paquets)','net-ping'),@('Mesure perte paquets (20 essais)','net-packetloss'),
                @('Analyse DNS d''un nom','net-dns'),@('Changer DNS IPv4 avec sauvegarde','net-dns-change'),
                @('Vider cache DNS','dns'),@('Restaurer sauvegarde DNS','net-dns-restore'),
                @('Renouveler bail DHCP IPv4','net-renew'),@('Liberer bail DHCP IPv4','net-release'),
                @('Reinitialiser Winsock','winsock'),@('Qualite reseau multi-cible','net-quality'),
                @('Informations interfaces','net-interfaces'),@('Connexions TCP actives','net-active'),
                @('Adresses IPv4/IPv6','net-ips'),@('Test debit Cloudflare 5 Mo','net-speed'),
                @('Diagnostic DHCP','net-dhcp'),@('Diagnostic passerelle','net-gateway'),
                @('Reglages TCP actifs','net-tcp-view'),@('TCP autotuning normal avec sauvegarde','net-tcp-normal'),
                @('Restaurer reglage TCP sauvegarde','net-tcp-restore'),@('Diagnostic IPv4/IPv6','net-ipv6'),
                @('Exporter rapport reseau JSON','net-report'),@('Lister profils DNS personnels','net-profile'),
                @('Enregistrer profil DNS','net-profile-save'),@('Appliquer profil DNS','net-profile-apply'),
                @('Profil connexion Public','net-category-public'),@('Profil connexion Prive','net-category-private'),
                @('Restaurer categorie reseau','net-profile-restore'),@('Connexions reseau Windows','network-connections')
            )
        }
        'System' {
            New-SectionTitle 'Vue systeme et integrite' 'Les informations materielles dependent des pilotes et capteurs exposes par la machine.'
            Add-ButtonGrid @(
                @('Windows, edition et uptime','system-os-info'),@('Informations CPU','system-cpu'),
                @('Informations GPU et pilote','system-gpu'),@('Informations RAM et barrettes','system-memory'),
                @('Carte mere','system-mainboard'),@('BIOS et firmware','system-bios'),
                @('Disques et volumes','system-storage'),@('Sante SMART disponible','system-smart'),
                @('Temperatures ACPI disponibles','system-temperature'),@('Inventaire pilotes signes','system-drivers'),
                @('Gestionnaire de peripheriques','device'),@('SFC /scannow avec confirmation','sfc'),
                @('DISM CheckHealth','dism-check'),@('DISM ScanHealth','dism-scan'),
                @('DISM RestoreHealth','dism-repair'),@('SFC verifyonly sans reparation','system-verify'),
                @('Creer un point de restauration','restore'),@('Lister points restauration','system-restore-list'),
                @('Assistant Restauration du systeme','system-restore-ui'),@('Partitions detaillees','system-partitions'),
                @('Applications installees (registre)','system-installed'),@('Processus consommateurs','system-processes'),
                @('Exporter rapport systeme JSON','system-report'),@('Programmes de demarrage WMI','system-startup'),
                @('Etat services essentiels (lecture seule)','system-services'),@('Erreurs systeme 7 jours','system-errors')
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
            $script:ActionPanel.Controls.Add((New-ToolButton 'Installer selection multiple du catalogue' 'winget-install-selected' 0 0 280))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Rechercher avec WinGet' 'winget-search' 0 0 280))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Afficher les applications installees' 'winget-list' 0 0 280))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Desinstaller par identifiant WinGet' 'winget-uninstall' 0 0 280))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Mettre a jour un paquet WinGet' 'winget-update-one' 0 0 280))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Mettre a jour toutes les applications' 'winget-upgrade' 0 0 280))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Installer .NET Framework 3.5' 'dotnet35' 0 0 280))
            $script:ActionPanel.Controls.Add((New-ToolButton 'Telecharger DirectX officiel' 'directx-download' 0 0 280))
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
            New-SectionTitle ("Mises $([char]0x00E0) jour") ("La recherche Windows Update s'effectue dans Param$([char]0x00E8)tres; aucune d$([char]0x00E9)sactivation durable des mises $([char]0x00E0) jour.")
            Add-ButtonGrid @(
                @('Ouvrir Windows Update / verifier','windowsupdate'),@('Mettre a jour toutes les apps WinGet','winget-upgrade'),
                @('Afficher les apps installees WinGet','winget-list'),@('Reset cache Windows Update','wu-reset'),
                @('Demarrer services Windows Update','wu-services'),@('Restaurer strategies WU par defaut','wu-defaults'),
                @('Restaurer une sauvegarde de strategie WU','wu-policy-restore'),@('Ouvrir fonctionnalites Windows','features')
            )
        }
        'Tools' {
            New-SectionTitle ("Outils syst$([char]0x00E8)me") ("Acc$([char]0x00E8)s rapide aux consoles Windows.")
            Add-ButtonGrid @(
                @('Gestionnaire peripheriques','device'),@('Gestionnaire des taches','taskmgr'),@('Services Windows','services'),
                @('Observateur evenements','eventviewer'),@('Gestion des disques','diskmgmt'),@('Informations systeme','sysinfo'),
                @('Applications au demarrage','startup'),@('Connexions reseau','network-connections'),
                @('Nettoyage de disque','cleanmgr'),@('Fonctionnalites Windows','features'),
                @('Diagnostic reseau','network'),@('Diagnostic DNS / vider cache','dns'),
                @('Top processus memoire','processes-top'),@('Priorite processus temporaire','process-priority'),
                @('Restaurer priorite processus','process-priority-restore'),@('Inventaire pilotes','system-drivers'),
                @('Verification SFC sans reparation','system-verify'),@('Outil DirectX Diagnostic','directx'),
                @('Informations BIOS','system-bios'),@('Diagnostic memoire Windows','memory-test'),
                @('Analyse disque en ligne','chkdsk'),@('Generer rapport systeme','system-report'),
                @('Assistant restauration systeme','system-restore-ui'),@('Depannage Windows','troubleshoot'),
                @('Variables d''environnement','env-variables'),@('Planificateur de taches','task-scheduler'),
                @('Applications installees','installed-apps'),@('Moniteur de ressources','resource-monitor'),
                @('Console PowerShell admin','powershell-console'),@('Rapport energie Windows','power-report'),
                @('Programmes de demarrage','system-startup'),@('Diagnostic services Windows','system-services'),
                @('Dossier rapports OnexTool','settings-open-data')
            )
        }
        'Settings' {
            New-SectionTitle 'Preferences OnexTool' 'Personnalisation locale, sauvegardes JSON et profils; aucun reglage de securite Windows n''est modifie.'
            Add-ButtonGrid @(
                @('Theme sombre','settings-theme-dark'),@('Theme clair','settings-theme-light'),
                @('Choisir couleur accent','settings-accent'),@('Activer animations UI','settings-animation-on'),
                @('Desactiver animations UI','settings-animation-off'),@('Demarrer avec Windows (UAC)','settings-startup-on'),
                @('Retirer du demarrage Windows','settings-startup-off'),@('Verifier derniere revision GitHub','settings-update-check'),
                @('Ouvrir page versions GitHub','settings-open-releases'),@('Ouvrir journal OnexTool','settings-open-log'),
                @('Copier journal vers Rapports','settings-log-backup'),@('Ouvrir dossier donnees','settings-open-data'),
                @('Ouvrir sauvegardes','settings-open-backups'),@('Exporter preferences JSON','settings-export'),
                @('Importer preferences JSON','settings-import'),@('Reinitialiser preferences UI','settings-reset'),
                @('Enregistrer profil optimisations','settings-profile-save'),@('Appliquer profil optimisations','settings-profile-apply'),
                @('Supprimer profil optimisations','settings-profile-delete'),@('Langue Francais','settings-language-fr'),
                @('Language English','settings-language-en'),@('Activer affichage compact','settings-compact-on'),
                @('Desactiver affichage compact','settings-compact-off'),@('A propos d''OnexTool','settings-info'),
                @('Ouvrir Windows Update','settings-open-update'),@('Ouvrir Confidentialite Windows','settings-open-privacy'),
                @('Ouvrir parametres Affichage','settings-open-display'),@('Ouvrir parametres Stockage','settings-open-storage'),
                @('Restaurer tweaks sauvegardes','tweak-restore')
            )
        }
        'Logs' {
            New-SectionTitle ("Journal d'activit$([char]0x00E9)") ("Historique des actions ex$([char]0x00E9)cut$([char]0x00E9)es par OnexTool.")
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
    Set-NavigationLayout
    Apply-UiTheme
    if ($null -ne $script:Status) { $script:Status.Text = "OnexTool pr$([char]0x00EA)t - $(Get-PageDisplayName $Page)" }
}

# ---------------------------------------------------------------------------
# Interface principale - responsive, centree et redimensionnable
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
$script:Form.BackColor = Get-ThemeColor 'Background'
$script:Form.ForeColor = Get-ThemeColor 'Text'
$script:Form.Font = New-Object System.Drawing.Font('Segoe UI',9)
$script:ToolTip = New-Object System.Windows.Forms.ToolTip
$script:ToolTip.InitialDelay = 500
$script:ToolTip.ReshowDelay = 120
$script:ToolTip.AutoPopDelay = 12000
$script:ToolTip.ShowAlways = $true

$side = New-Object System.Windows.Forms.Panel
$side.Dock = 'Left'; $side.Width = 224; $side.AutoScroll = $true
$side.BackColor = Get-ThemeColor 'Header'
$script:SidePanel = $side
$script:Form.Controls.Add($side)

$brandMark = New-Object System.Windows.Forms.PictureBox
$brandMark.Name = 'OnexLogo'
$brandMark.Location = New-Object System.Drawing.Point(18,28)
$brandMark.Size = New-Object System.Drawing.Size(36,36)
$brandMark.SizeMode = 'Zoom'
$brandMark.BackColor = [System.Drawing.Color]::Transparent
$brandMark.Image = New-OnexIconBitmap -Name 'Brand' -Size 34 -Color (Get-ThemeColor 'Accent')
$script:BrandMark = $brandMark
$side.Controls.Add($brandMark)
$brand = New-Object System.Windows.Forms.Label
$brand.Name = 'BrandTitle'
$brand.Text = 'ONEXTOOL'
$brand.Location = New-Object System.Drawing.Point(62,28)
$brand.Size = New-Object System.Drawing.Size(148,24)
$brand.ForeColor = Get-ThemeColor 'Text'
$brand.Font = New-Object System.Drawing.Font('Segoe UI',12,[System.Drawing.FontStyle]::Bold)
$side.Controls.Add($brand)
$versionLabel = New-Object System.Windows.Forms.Label
$versionLabel.Name = 'VersionLabel'
$versionLabel.Text = "WINDOWS UTILITY TOOLKIT $([char]0x2022) VERSION $($script:Version)"
$versionLabel.Location = New-Object System.Drawing.Point(20,72)
$versionLabel.Size = New-Object System.Drawing.Size(190,16)
$versionLabel.ForeColor = Get-ThemeColor 'Muted'
$versionLabel.Font = New-Object System.Drawing.Font('Segoe UI',7,[System.Drawing.FontStyle]::Regular)
$side.Controls.Add($versionLabel)

$script:NavButtons = @()
$script:NavButtonByPage = @{}
$script:NavGroupLabels = @{}
$script:NavigationGroups = @(
    [pscustomobject]@{ Id='Overview'; Pages=@('Dashboard') },
    [pscustomobject]@{ Id='Personalize'; Pages=@('Tweaks','Customize','Gaming','Cleaner') },
    [pscustomobject]@{ Id='System'; Pages=@('Repair','Network','System') },
    [pscustomobject]@{ Id='Apps'; Pages=@('Install','Config','Updates') },
    [pscustomobject]@{ Id='More'; Pages=@('Tools','Settings','Logs') }
)
foreach ($group in $script:NavigationGroups) {
    $label = New-Object System.Windows.Forms.Label
    $label.Name = 'NavGroup'
    $label.Tag = $group.Id
    $label.Text = Get-NavigationGroupName $group.Id
    $label.AutoEllipsis = $true
    $label.Font = New-Object System.Drawing.Font('Segoe UI',7,[System.Drawing.FontStyle]::Bold)
    $script:ToolTip.SetToolTip($label,(Get-NavigationGroupToolTipText $group.Id))
    $side.Controls.Add($label)
    $script:NavGroupLabels[$group.Id] = $label
}
$pages = @($script:NavigationGroups | ForEach-Object { $_.Pages })
$side.Add_Resize({ Set-NavigationLayout })
for ($i = 0; $i -lt $pages.Count; $i++) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = Get-PageDisplayName $pages[$i]
    $b.Tag = $pages[$i]
    $script:ToolTip.SetToolTip($b,(Get-PageToolTipText ([string]$pages[$i])))
    $b.Image = New-OnexIconBitmap -Name (Get-PageIconName $pages[$i]) -Size 18 -Color (Get-ThemeColor 'Accent')
    $b.ImageAlign = 'MiddleLeft'
    $b.TextImageRelation = 'ImageBeforeText'
    $b.Padding = New-Object System.Windows.Forms.Padding(12,0,6,0)
    $b.Location = New-Object System.Drawing.Point(12,120)
    $b.Size = New-Object System.Drawing.Size(200,36)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0
    $b.BackColor = Get-ThemeColor 'Header'
    $b.ForeColor = Get-ThemeColor 'Text'
    $b.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
    $b.TextAlign = 'MiddleLeft'; $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::Empty
    $b.Add_MouseEnter([System.EventHandler]{
        param($sender, $eventArgs)
        Set-ButtonHoverAnimation -Button $sender -Hover $true
    })
    $b.Add_MouseLeave([System.EventHandler]{
        param($sender, $eventArgs)
        Set-ButtonHoverAnimation -Button $sender -Hover $false
    })
    $b.Add_Paint([System.Windows.Forms.PaintEventHandler]{
        param($sender, $eventArgs)
        if ($sender.Tag -eq $script:CurrentPage -and $sender.Height -gt 12) {
            $brush = New-Object System.Drawing.SolidBrush((Get-ThemeColor 'Accent'))
            try { $eventArgs.Graphics.FillRectangle($brush,0,6,3,($sender.Height - 12)) }
            finally { $brush.Dispose() }
        }
    })
    $b.Add_Click([System.EventHandler]{
        param($sender, $eventArgs)
        Show-Page -Page ([string]$sender.Tag)
    })
    $side.Controls.Add($b); $script:NavButtons += $b
    $script:NavButtonByPage[$pages[$i]] = $b
}

$sideFoot = New-Object System.Windows.Forms.Label
$sideFoot.Name = 'SideFooter'
$sideFoot.Text = "ONEXTOOL`r`nSYSTEM CONTROL CENTER"
$script:SideFoot = $sideFoot
$sideFoot.Location = New-Object System.Drawing.Point(20,($script:Form.ClientSize.Height - 78))
$sideFoot.Size = New-Object System.Drawing.Size(190,42)
$sideFoot.Anchor = 'Left,Bottom'
$sideFoot.ForeColor = Get-ThemeColor 'Muted'
$sideFoot.Font = New-Object System.Drawing.Font('Segoe UI',7,[System.Drawing.FontStyle]::Bold)
$side.Controls.Add($sideFoot)
Set-NavigationLayout

$main = New-Object System.Windows.Forms.Panel
$main.Dock = 'Fill'; $main.BackColor = Get-ThemeColor 'Background'
$script:Form.Controls.Add($main)

$topbar = New-Object System.Windows.Forms.Panel
$topbar.Dock = 'Top'; $topbar.Height = 62
$topbar.BackColor = Get-ThemeColor 'Header'
$script:TopBar = $topbar
$main.Controls.Add($topbar)
$topTitle = New-Object System.Windows.Forms.Label
$topTitle.Name = 'TopTitle'
$topTitle.Text = 'ONEXTOOL  /  WINDOWS UTILITY TOOLKIT'
$topTitle.Location = New-Object System.Drawing.Point(28,21)
$topTitle.Size = New-Object System.Drawing.Size(420,22)
$topTitle.ForeColor = Get-ThemeColor 'Muted'
$topTitle.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
$topbar.Controls.Add($topTitle)
$adminTag = New-Object System.Windows.Forms.Label
$adminTag.Name = 'AdminStatus'
$adminTag.Text = ("$([char]0x25CF)  ADMINISTRATOR")
$adminTag.AutoSize = $true
$adminTag.ForeColor = [System.Drawing.Color]::FromArgb(80,205,145)
$adminTag.Font = New-Object System.Drawing.Font('Segoe UI',8,[System.Drawing.FontStyle]::Bold)
$adminTag.Anchor = 'Top,Right'
$adminTag.Location = New-Object System.Drawing.Point([Math]::Max(16,($topbar.ClientSize.Width - 170)),23)
$topbar.Controls.Add($adminTag)
$topbar.Add_Resize({ $adminTag.Location = New-Object System.Drawing.Point([Math]::Max(16,($topbar.ClientSize.Width - 170)),23) })

$work = New-Object System.Windows.Forms.Panel
$work.Dock = 'Fill'; $work.AutoScroll = $true
$work.BackColor = Get-ThemeColor 'Background'
$main.Controls.Add($work)
$script:PageBody = New-Object System.Windows.Forms.Panel
$script:PageBody.Location = New-Object System.Drawing.Point(0,0)
$script:PageBody.Size = New-Object System.Drawing.Size(900,600)
$script:PageBody.BackColor = Get-ThemeColor 'Background'
$work.Controls.Add($script:PageBody)

$footer = New-Object System.Windows.Forms.Panel
$footer.Dock = 'Bottom'; $footer.Height = 42
$footer.BackColor = Get-ThemeColor 'Header'
$script:Footer = $footer
$main.Controls.Add($footer)
$script:Status = New-Object System.Windows.Forms.Label
$script:Status.Name = 'StatusLabel'
$script:Status.Text = 'Initialisation...'
$script:Status.Location = New-Object System.Drawing.Point(20,12)
$script:Status.Size = New-Object System.Drawing.Size(650,20)
$script:Status.ForeColor = Get-ThemeColor 'Muted'
$footer.Controls.Add($script:Status)
$script:Progress = New-Object System.Windows.Forms.ProgressBar
$script:Progress.Size = New-Object System.Drawing.Size(190,13)
$script:Progress.Location = New-Object System.Drawing.Point(($footer.ClientSize.Width - 210),14)
$script:Progress.Anchor = 'Top,Right'
$footer.Controls.Add($script:Progress)
# Garantit que les panneaux Dock ne recouvrent pas la navigation laterale.
$side.BringToFront()

$resizePage = {
    if ($null -eq $work -or $null -eq $script:PageBody) { return }
    $available = [Math]::Max(680, ($work.ClientSize.Width - 48))
    $target = [Math]::Min(1160, $available)
    $script:PageBody.Width = $target
    $script:PageBody.Height = [Math]::Max(560, ($work.ClientSize.Height - 16))
    $script:PageBody.Left = [Math]::Max(12, [int](($work.ClientSize.Width - $target) / 2))
    foreach ($headerName in @('SectionTitle','SectionSubtitle')) {
        $header = $script:PageBody.Controls[$headerName]
        if ($null -ne $header) {
            $header.Width = [Math]::Max(200,($script:PageBody.ClientSize.Width - 64))
        }
    }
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
    if (-not $script:Settings.Animations) {
        $script:Form.Opacity = 1.0
        return
    }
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
$script:Form.Add_FormClosing({
    Stop-PageAnimation
    Stop-ButtonHoverAnimation
    if ($null -ne $script:ToolTip) {
        $script:ToolTip.Dispose()
        $script:ToolTip = $null
    }
    Write-Log 'Fermeture OnexTool.'
})

# Test automatique Windows : verifie pages, actions, traductions et redimensionnement
# sans executer les actions de maintenance ou modifier les reglages Windows.
if ($env:ONEXTOOL_SELFTEST -eq '1') {
    try {
        $actionDispatchers = @('Invoke-ToolAction','Invoke-CleanerAction','Invoke-NetworkAction','Invoke-SystemAction','Invoke-GamingAction','Invoke-SettingsAction','Invoke-WindowsCustomizationAction','Get-WindowsCustomizationTweaks','Set-ButtonHoverAnimation','Stop-ButtonHoverAnimation','Stop-PageAnimation')
        $implementedActions = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $dispatcherCount = 0
        foreach ($functionName in $actionDispatchers) {
            $dispatcher = Get-Command -Name $functionName -CommandType Function -ErrorAction SilentlyContinue
            if ($null -eq $dispatcher) { throw "Dispatcher absent : $functionName" }
            $dispatcherCount++
            $functionText = "function $functionName {`r`n$($dispatcher.Definition)`r`n}"
            $functionTokens = $null
            $functionErrors = $null
            $functionAst = [System.Management.Automation.Language.Parser]::ParseInput($functionText,[ref]$functionTokens,[ref]$functionErrors)
            if ($functionErrors.Count -gt 0) { throw "Le dispatcher $functionName ne passe pas le parseur." }
            foreach ($literal in $functionAst.FindAll({
                param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst]
            },$true)) {
                if ($literal.Value -match '^[a-z][a-z0-9-]+$') {
                    [void]$implementedActions.Add($literal.Value)
                }
            }
        }
        if ($dispatcherCount -ne $actionDispatchers.Count) { throw 'Un ou plusieurs dispatchers d''actions sont absents.' }
        $customizationSettings = Get-WindowsCustomizationTweaks
        if ($customizationSettings.Count -ne 18) { throw 'Les actions de personnalisation registre sont incompletes.' }
        foreach ($customization in $customizationSettings.GetEnumerator()) {
            if ($customization.Value.Writes.Count -lt 1) { throw "Aucune ecriture configuree pour $($customization.Key)." }
            foreach ($write in $customization.Value.Writes) {
                if (-not $write.Path -or -not $write.Name -or $write.Value -notin @(0,1)) {
                    throw "Ecriture registre invalide pour $($customization.Key)."
                }
            }
        }
        if ($script:NavButtons.Count -ne $pages.Count) { throw 'Les icones de navigation sont incompletes.' }
        if ($script:NavGroupLabels.Count -ne $script:NavigationGroups.Count) { throw 'Les groupes de navigation sont incomplets.' }
        $navItems = @($script:NavGroupLabels.Values) + @($script:NavButtons)
        $navItems = @($navItems | Sort-Object Top)
        for ($navIndex = 1; $navIndex -lt $navItems.Count; $navIndex++) {
            if ($navItems[$navIndex].Top -lt $navItems[$navIndex - 1].Bottom) {
                throw 'Les groupes et boutons du menu lateral se chevauchent.'
            }
        }
        foreach ($button in $script:NavButtons) {
            if (-not (Test-OnexIconBitmap -Bitmap $button.Image)) { throw "Icone manquante pour la page $($button.Tag)." }
            if ([string]::IsNullOrWhiteSpace($script:ToolTip.GetToolTip($button)) -or
                [string]::IsNullOrWhiteSpace((Get-PageToolTipText ([string]$button.Tag)))) {
                throw "Infobulle manquante pour le menu $($button.Tag)."
            }
        }
        foreach ($groupLabel in $script:NavGroupLabels.Values) {
            if ([string]::IsNullOrWhiteSpace($script:ToolTip.GetToolTip($groupLabel))) {
                throw "Infobulle manquante pour le groupe de navigation $($groupLabel.Tag)."
            }
        }
        $savedLanguage = $script:Settings.Language
        try {
            $script:Settings.Language = 'fr'
            $networkLabel = Get-PageDisplayName 'Network'
            if (-not $networkLabel.Contains([string][char]0x00E9) -or $networkLabel -match '[\uD800-\uDBFF]') {
                throw 'Le nom localise du reseau est invalide.'
            }
            foreach ($pageName in $pages) {
                if ([string]::IsNullOrWhiteSpace((Get-PageToolTipText $pageName))) {
                    throw "Infobulle francaise manquante pour la page $pageName."
                }
            }
            foreach ($groupId in @('Overview','Personalize','System','Apps','More')) {
                if ([string]::IsNullOrWhiteSpace((Get-NavigationGroupToolTipText $groupId))) {
                    throw "Infobulle francaise manquante pour le groupe $groupId."
                }
            }
            $script:Settings.Language = 'en'
            foreach ($pageName in $pages) {
                if ([string]::IsNullOrWhiteSpace((Get-PageToolTipText $pageName))) {
                    throw "English tooltip missing for page $pageName."
                }
            }
            foreach ($groupId in @('Overview','Personalize','System','Apps','More')) {
                if ([string]::IsNullOrWhiteSpace((Get-NavigationGroupToolTipText $groupId))) {
                    throw "English tooltip missing for group $groupId."
                }
            }
        } finally { $script:Settings.Language = $savedLanguage }
        foreach ($pageName in $pages) {
            Show-Page -Page $pageName
            & $resizePage
            [System.Windows.Forms.Application]::DoEvents()
            $sectionIcon = @($script:PageBody.Controls | Where-Object { $_.Name -eq 'SectionIcon' })
            if ($sectionIcon.Count -ne 1 -or -not (Test-OnexIconBitmap -Bitmap $sectionIcon[0].Image)) {
                throw "Pictogramme vectoriel absent sur la page $pageName."
            }
            if ($pageName -eq 'Dashboard') {
                $cards = @($script:ActionPanel.Controls | Where-Object { $_.Tag -eq 'InfoCard' })
                if ($cards.Count -eq 0) { throw 'Aucune carte systeme disponible pour verifier les pictogrammes.' }
                foreach ($card in $cards) {
                    $cardIcon = $card.Controls['CardIcon']
                    if ($null -eq $cardIcon -or -not (Test-OnexIconBitmap -Bitmap $cardIcon.Image)) {
                        throw 'Une carte systeme ne contient pas de pictogramme.'
                    }
                    if ([string]::IsNullOrWhiteSpace($script:ToolTip.GetToolTip($card))) {
                        throw 'Une carte systeme ne contient pas son detail complet au survol.'
                    }
                    if ($card.Width -lt 300 -or $card.Height -lt 100 -or
                        $card.Controls['CardValue'].Top -le $card.Controls['CardTitle'].Bottom) {
                        throw 'Une carte systeme ne respecte pas la nouvelle hierarchie visuelle.'
                    }
                }
            }
            $visibleActions = @($script:ActionPanel.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] } | ForEach-Object { [string]$_.Tag } | Sort-Object -Unique)
            foreach ($actionButton in $script:ActionPanel.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] }) {
                if (-not (Test-OnexIconBitmap -Bitmap $actionButton.Image)) {
                    throw "Pictogramme d''action absent pour '$($actionButton.Tag)' sur la page $pageName."
                }
                if ($actionButton.Image.Width -ne 38 -or $actionButton.Image.Height -ne 38) {
                    throw "Badge d''action invalide pour '$($actionButton.Tag)' sur la page $pageName."
                }
                if ([string]::IsNullOrWhiteSpace((Get-ActionTooltipText -Action ([string]$actionButton.Tag))) -or
                    [string]::IsNullOrWhiteSpace($script:ToolTip.GetToolTip($actionButton))) {
                    throw "Infobulle descriptive manquante pour '$($actionButton.Tag)' sur la page $pageName."
                }
            }
            if ($pageName -in @('Tweaks','Cleaner','Gaming','Network','System','Tools','Settings') -and $visibleActions.Count -lt 20) {
                throw "La page $pageName ne contient que $($visibleActions.Count) actions distinctes."
            }
            foreach ($actionId in $visibleActions) {
                $hasDispatcher = $implementedActions.Contains($actionId) -or $actionId.StartsWith('install:')
                if (-not $hasDispatcher) { throw "Aucun dispatcher PowerShell pour le bouton '$actionId' sur la page $pageName." }
            }
            $savedLanguage = $script:Settings.Language
            try {
                $script:Settings.Language = 'en'
                foreach ($actionId in $visibleActions) {
                    if ((Get-LocalizedActionText -Action $actionId -Fallback '__MISSING_TRANSLATION__') -eq '__MISSING_TRANSLATION__') {
                        throw "Traduction anglaise manquante pour le bouton '$actionId' sur la page $pageName."
                    }
                    if ([string]::IsNullOrWhiteSpace((Get-ActionTooltipText -Action $actionId))) {
                        throw "Infobulle anglaise manquante pour le bouton '$actionId' sur la page $pageName."
                    }
                }
            } finally { $script:Settings.Language = $savedLanguage }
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
            if ($pageName -eq 'Customize') {
                $hoverButton = @($script:ActionPanel.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] } | Select-Object -First 1)[0]
                if ($null -eq $hoverButton) { throw 'Aucun bouton disponible pour verifier l''animation de survol.' }
                Set-ButtonHoverAnimation -Button $hoverButton -Hover $true -Force
                for ($tick = 0; $tick -lt 12 -and $null -ne $script:HoverAnimationTimer; $tick++) {
                    Start-Sleep -Milliseconds 16
                    [System.Windows.Forms.Application]::DoEvents()
                }
                if ($hoverButton.BackColor.ToArgb() -ne (Get-ThemeColor 'Hover').ToArgb()) {
                    throw 'L''animation de survol ne termine pas sur la couleur active.'
                }
                Set-ButtonHoverAnimation -Button $hoverButton -Hover $false -Force
                for ($tick = 0; $tick -lt 12 -and $null -ne $script:HoverAnimationTimer; $tick++) {
                    Start-Sleep -Milliseconds 16
                    [System.Windows.Forms.Application]::DoEvents()
                }
                if ($hoverButton.BackColor.ToArgb() -ne (Get-ThemeColor 'Surface').ToArgb()) {
                    throw 'L''animation de retour du survol ne restaure pas la couleur du bouton.'
                }
            }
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
