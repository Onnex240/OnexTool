#requires -Version 5.1
# Compatible Windows 10/11 - Windows PowerShell 5.1 uniquement
<#
ONEXTOOL - Windows Utility Toolkit
Version 4.1 PRO | Windows 10 / Windows 11 | Windows PowerShell 5.1
#>
$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT' -or $PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -ne 5) {
    Write-Host 'OnexTool nécessite Windows PowerShell 5.1 (powershell.exe), pas PowerShell 7 ni pwsh.' -ForegroundColor Red
    exit 1
}

$script:ScriptPath = $PSCommandPath
$script:AppName = 'ONEXTOOL'
$script:Version = '4.1 PRO'
$script:DataRoot = Join-Path $env:ProgramData 'OnexTool'
$script:LogPath = Join-Path $script:DataRoot 'Logs\OnexTool.log'
$script:Busy = $false
$script:LogBox = $null
$script:Status = $null
$script:Progress = $null
$script:Content = $null
$script:ActionPanel = $null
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
    try { Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8 } catch {}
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
    if ([string]::IsNullOrWhiteSpace($script:ScriptPath) -or -not (Test-Path -LiteralPath $script:ScriptPath)) {
        [System.Windows.Forms.MessageBox]::Show(
            "Le script doit être téléchargé puis lancé depuis un fichier local.`r`n`r`nN'utilise pas : irm ... | iex`r`nConsulte la commande de lancement fournie avec OnexTool.",
            $script:AppName, 'OK', 'Warning'
        ) | Out-Null
        exit 1
    }
    $quotedPath = '"{0}"' -f $script:ScriptPath
    $argsLine = '-NoProfile -ExecutionPolicy Bypass -File {0}' -f $quotedPath
    try {
        Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ArgumentList $argsLine -ErrorAction Stop | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            ('Impossible de demander les droits administrateur : ' + $_.Exception.Message),
            $script:AppName, 'OK', 'Error'
        ) | Out-Null
    }
    exit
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
    $p = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru -NoNewWindow
    if ($p.ExitCode -ne 0) { throw "$File a retourne le code $($p.ExitCode)." }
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
    try { $t = Get-Tpm; $tpmText = "Present=$($t.TpmPresent), pret=$($t.TpmReady)" } catch {}
    try { $secureText = [string](Confirm-SecureBootUEFI) } catch {}
    [pscustomobject]@{
        Windows = $os.Caption
        Version = $os.Version
        Build = $os.BuildNumber
        CPU = $cpu.Name
        RAM = ('{0:N1} Go' -f ($os.TotalVisibleMemorySize / 1MB))
        GPU = $gpu
        Disque = ('{0:N1} Go libres / {1:N1} Go' -f ($disk.FreeSpace / 1GB),($disk.Size / 1GB))
        TPM = $tpmText
        SecureBoot = $secureText
    }
}

function Set-RegistryDword {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)][string]$Name,[Parameter(Mandatory=$true)][int]$Value)
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType DWord -Value $Value -Force -ErrorAction Stop | Out-Null
}

function Invoke-ToolAction {
    param([string]$Action)

    if ($Action.StartsWith('install:')) {
        $id = $Action.Substring(8)
        if (Confirm-Action "Installer $id avec WinGet ?") {
            Invoke-Logged "Installation $id" {
                $winget = Get-WingetPath
                Invoke-External $winget @('install','--id',$id,'--exact','--source','winget','--accept-package-agreements','--accept-source-agreements')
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
                            Get-ChildItem $folder -Force -ErrorAction SilentlyContinue |
                                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }
        }
        'sfc' { Invoke-Logged 'SFC /scannow' { Invoke-External 'sfc.exe' @('/scannow') } }
        'dism-check' { Invoke-Logged 'DISM CheckHealth' { Invoke-External 'dism.exe' @('/Online','/Cleanup-Image','/CheckHealth') } }
        'dism-scan' { Invoke-Logged 'DISM ScanHealth' { Invoke-External 'dism.exe' @('/Online','/Cleanup-Image','/ScanHealth') } }
        'dism-repair' { Invoke-Logged 'DISM RestoreHealth' { Invoke-External 'dism.exe' @('/Online','/Cleanup-Image','/RestoreHealth') } }
        'chkdsk' { Invoke-Logged 'Verification disque' { Invoke-External 'chkdsk.exe' @($env:SystemDrive,'/scan') } }
        'dns' { Invoke-Logged 'Vidage DNS' { Invoke-External 'ipconfig.exe' @('/flushdns') } }
        'winsock' {
            if (Confirm-Action 'Reinitialiser Winsock ? Un redemarrage sera necessaire.') {
                Invoke-Logged 'Reset Winsock' { Invoke-External 'netsh.exe' @('winsock','reset') } -NeedsRestart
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
                    Stop-Service wuauserv,bits,cryptsvc -Force -ErrorAction SilentlyContinue
                    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
                    $sd = Join-Path $env:WINDIR 'SoftwareDistribution'
                    $cr = Join-Path $env:WINDIR 'System32\catroot2'
                    if (Test-Path $sd) { Rename-Item $sd "SoftwareDistribution.OnexTool.$stamp" -ErrorAction Stop }
                    if (Test-Path $cr) { Rename-Item $cr "catroot2.OnexTool.$stamp" -ErrorAction Stop }
                    Start-Service cryptsvc,bits,wuauserv -ErrorAction SilentlyContinue
                } -NeedsRestart
            }
        }
        'store' { Invoke-Logged 'Reset Microsoft Store' { Start-Process wsreset.exe -Wait } }
        'power-high' {
            Invoke-Logged 'Ultimate Performance' {
                $out = & powercfg.exe -duplicatescheme 'e9a42b02-d5df-448d-aa00-03f14749eb61' 2>&1
                $rx = '[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}'
                $m = [regex]::Match(($out -join ' '),$rx)
                if (-not $m.Success) { throw 'Windows ne retourne pas de GUID valide pour le plan.' }
                & powercfg.exe /setactive $m.Value
            }
        }
        'power-balanced' { Invoke-Logged 'Plan Equilibre' { & powercfg.exe /setactive SCHEME_BALANCED } }
        'game-on' {
            Invoke-Logged 'Game Mode ON' {
                $key = 'HKCU:\Software\Microsoft\GameBar'
                Set-RegistryDword -Path $key -Name 'AutoGameModeEnabled' -Value 1
                Set-RegistryDword -Path $key -Name 'AllowAutoGameMode' -Value 1
            }
        }
        'game-off' {
            Invoke-Logged 'Game Mode OFF' {
                $key = 'HKCU:\Software\Microsoft\GameBar'
                Set-RegistryDword -Path $key -Name 'AutoGameModeEnabled' -Value 0
                Set-RegistryDword -Path $key -Name 'AllowAutoGameMode' -Value 0
            }
        }
        'visual' {
            Invoke-Logged 'Effets visuels performance' {
                $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'
                Set-RegistryDword -Path $key -Name 'VisualFXSetting' -Value 2
            }
        }
        'startup' { Start-Process 'ms-settings:startupapps' }
        'windowsupdate' { Start-Process 'ms-settings:windowsupdate' }
        'device' { Start-Process devmgmt.msc }
        'taskmgr' { Start-Process taskmgr.exe }
        'services' { Start-Process services.msc }
        'eventviewer' { Start-Process eventvwr.msc }
        'diskmgmt' { Start-Process diskmgmt.msc }
        'sysinfo' { Start-Process msinfo32.exe }
        'features' { Start-Process optionalfeatures.exe }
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
            Invoke-Logged 'Diagnostic Riot Vanguard' {
                $vgc = Get-Service vgc -ErrorAction SilentlyContinue
                if ($null -eq $vgc) { Write-Log 'Service vgc absent.' 'WARN' }
                else { Write-Log ("Service vgc : {0} / Demarrage : {1}" -f $vgc.Status,$vgc.StartType) }
                $vgk = Get-CimInstance Win32_SystemDriver -Filter "Name='vgk'" -ErrorAction SilentlyContinue
                if ($null -eq $vgk) { Write-Log 'Pilote vgk absent ou non detecte.' 'WARN' }
                else { Write-Log ("Pilote vgk : {0}" -f $vgk.State) }
                try { Write-Log ("TPM pret : {0}" -f (Get-Tpm).TpmReady) } catch {}
                try { Write-Log ("Secure Boot : {0}" -f (Confirm-SecureBootUEFI)) } catch { Write-Log 'Secure Boot non disponible / mode Legacy.' 'WARN' }
            }
        }
        'vgc-start' {
            Invoke-Logged 'Demarrage Vanguard' {
                Get-Service vgc -ErrorAction Stop | Out-Null
                Set-Service vgc -StartupType Automatic
                Start-Service vgc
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
                            Get-ChildItem $path -Force -ErrorAction SilentlyContinue |
                                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }
        }
        'winget-upgrade' {
            Invoke-Logged 'Mise a jour WinGet' {
                $winget = Get-WingetPath
                Invoke-External $winget @('upgrade','--all','--include-unknown','--accept-package-agreements','--accept-source-agreements')
            }
        }
        'dotnet35' {
            if (Confirm-Action 'Activer .NET Framework 3.5 ?') {
                Invoke-Logged '.NET Framework 3.5' {
                    Invoke-External 'dism.exe' @('/Online','/Enable-Feature','/FeatureName:NetFx3','/All')
                } -NeedsRestart
            }
        }
        'wsl' {
            if (Confirm-Action 'Installer WSL ?') {
                Invoke-Logged 'Installation WSL' {
                    Invoke-External 'wsl.exe' @('--install','--no-distribution')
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
    $b.Margin = New-Object System.Windows.Forms.Padding(7)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(48,65,88)
    $b.BackColor = [System.Drawing.Color]::FromArgb(28,37,51)
    $b.ForeColor = [System.Drawing.Color]::FromArgb(235,241,250)
    $b.Font = New-Object System.Drawing.Font('Segoe UI',9,[System.Drawing.FontStyle]::Bold)
    $b.TextAlign = 'MiddleLeft'
    $b.Padding = New-Object System.Windows.Forms.Padding(14,0,8,0)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(39,59,84)
    $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(25,92,160)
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

function Show-Page {
    param([string]$Page)
    $script:CurrentPage = $Page
    $script:PageBody.SuspendLayout()
    $script:PageBody.Controls.Clear()
    $script:LogBox = $null
    $script:ActionPanel = New-Object System.Windows.Forms.FlowLayoutPanel
    $script:ActionPanel.Location = New-Object System.Drawing.Point(0,92)
    $script:ActionPanel.Size = New-Object System.Drawing.Size(900,520)
    $script:ActionPanel.Anchor = 'Top,Left,Right'
    $script:ActionPanel.AutoSize = $false
    $script:ActionPanel.WrapContents = $true
    $script:ActionPanel.FlowDirection = 'LeftToRight'
    $script:ActionPanel.BackColor = [System.Drawing.Color]::Transparent
    $script:PageBody.Controls.Add($script:ActionPanel)

    switch ($Page) {
        'Dashboard' {
            New-SectionTitle 'Bienvenue sur OnexTool' 'Centre de controle Windows • Diagnostic, maintenance et optimisation.'
            try {
                $info = Get-SystemInfo
                $script:ActionPanel.Location = New-Object System.Drawing.Point(0,82)
                foreach ($prop in $info.PSObject.Properties) {
                    $script:ActionPanel.Controls.Add((New-InfoCard $prop.Name ([string]$prop.Value) 270))
                }
                $script:ActionPanel.Controls.Add((New-ToolButton 'Creer un point de restauration' 'restore' 0 0 260))
                $script:ActionPanel.Controls.Add((New-ToolButton 'Ouvrir Windows Update' 'windowsupdate' 0 0 260))
            } catch { New-Label $script:PageBody $_.Exception.Message 8 90 800 55 10 | Out-Null }
        }
        'Tweaks' {
            New-SectionTitle 'Optimisations Windows' 'Réglages utiles, réversibles lorsque Windows le permet.'
            Add-ButtonGrid @(
                @('Nettoyage fichiers temporaires','temp'),@('Activer Game Mode','game-on'),@('Desactiver Game Mode','game-off'),
                @('Effets visuels performance','visual'),@('Ultimate Performance','power-high'),@('Plan Equilibre','power-balanced'),
                @('Applications au demarrage','startup'),@('Point de restauration','restore')
            )
        }
        'Repair' {
            New-SectionTitle 'Réparation système' 'Outils Microsoft intégrés pour analyser et réparer Windows.'
            Add-ButtonGrid @(
                @('SFC /scannow','sfc'),@('DISM CheckHealth','dism-check'),@('DISM ScanHealth','dism-scan'),
                @('DISM RestoreHealth','dism-repair'),@('Verifier disque','chkdsk'),@('Reset Windows Update','wu-reset'),
                @('Reset Microsoft Store','store'),@('Diagnostic reseau','network'),@('Vider cache DNS','dns'),
                @('Reset Winsock','winsock'),@('Point restauration','restore')
            )
        }
        'Gaming' {
            New-SectionTitle 'Gaming & Anti-cheat' 'Diagnostics et maintenance sans désactiver les protections.'
            Add-ButtonGrid @(
                @('Diagnostic TPM / Secure Boot','tpm'),@('Diagnostic Riot Vanguard','riot'),@('Demarrer service Vanguard','vgc-start'),
                @('Nettoyer caches shaders','shader'),@('Etat Microsoft Defender','defender'),@('Diagnostic reseau','network'),
                @('SFC /scannow','sfc'),@('DISM RestoreHealth','dism-repair')
            )
        }
        'Install' {
            New-SectionTitle 'Installation applications' 'Installation via WinGet • Les accords éditeur restent affichés par WinGet.'
            $apps = @(
                @('Google Chrome','Google.Chrome'),@('Firefox','Mozilla.Firefox'),@('Brave','Brave.Brave'),
                @('Discord','Discord.Discord'),@('Steam','Valve.Steam'),@('Epic Games','EpicGames.EpicGamesLauncher'),
                @('Riot Client','RiotGames.RiotClient'),@('7-Zip','7zip.7zip'),@('VLC','VideoLAN.VLC'),
                @('OBS Studio','OBSProject.OBSStudio'),@('VS Code','Microsoft.VisualStudioCode'),@('Spotify','Spotify.Spotify')
            )
            $items = @(); foreach ($app in $apps) { $items += ,@("Installer $($app[0])","install:$($app[1])") }
            Add-ButtonGrid $items
            $script:ActionPanel.Controls.Add((New-ToolButton 'Mettre a jour toutes les applications' 'winget-upgrade' 0 0 260))
        }
        'Config' {
            New-SectionTitle 'Configuration Windows' 'Fonctionnalités optionnelles du système.'
            Add-ButtonGrid @(@('Fonctionnalites Windows','features'),@('Activer .NET Framework 3.5','dotnet35'),@('Installer WSL','wsl'))
        }
        'Updates' {
            New-SectionTitle 'Mises à jour' 'Windows Update et applications installées.'
            Add-ButtonGrid @(@('Ouvrir Windows Update','windowsupdate'),@('Mise a jour WinGet','winget-upgrade'),@('Reset Windows Update','wu-reset'))
        }
        'Tools' {
            New-SectionTitle 'Outils système' 'Accès rapide aux consoles Windows.'
            Add-ButtonGrid @(
                @('Gestionnaire peripheriques','device'),@('Gestionnaire des taches','taskmgr'),@('Services Windows','services'),
                @('Observateur evenements','eventviewer'),@('Gestion des disques','diskmgmt'),@('Informations systeme','sysinfo'),
                @('Applications au demarrage','startup'),@('Fonctionnalites Windows','features')
            )
        }
        'Logs' {
            New-SectionTitle 'Journal d’activité' 'Historique des actions exécutées par OnexTool.'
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
    $script:PageBody.ResumeLayout($true)
    foreach ($nav in $script:NavButtons) {
        if ($nav.Tag -eq $Page) { $nav.BackColor = [System.Drawing.Color]::FromArgb(25,91,157); $nav.ForeColor = [System.Drawing.Color]::White }
        else { $nav.BackColor = [System.Drawing.Color]::FromArgb(24,31,43); $nav.ForeColor = [System.Drawing.Color]::FromArgb(180,194,214) }
    }
    if ($null -ne $script:Status) { $script:Status.Text = "OnexTool prêt  •  $Page" }
}

# ---------------------------------------------------------------------------
# Interface principale - responsive, centrée et redimensionnable
# ---------------------------------------------------------------------------

if (-not (Test-Administrator) -and $env:ONEXTOOL_SELFTEST -ne '1') { Start-Elevated }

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
$brand.Text = "ONEXTOOL`r`nPRO WINDOWS TOOLKIT"
$brand.Location = New-Object System.Drawing.Point(34,22)
$brand.Size = New-Object System.Drawing.Size(175,52)
$brand.ForeColor = [System.Drawing.Color]::White
$brand.Font = New-Object System.Drawing.Font('Segoe UI',11,[System.Drawing.FontStyle]::Bold)
$side.Controls.Add($brand)
$versionLabel = New-Object System.Windows.Forms.Label
$versionLabel.Text = 'VERSION 4.1  •  POWER USER'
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
        foreach ($pageName in $pages) {
            Show-Page -Page $pageName
            & $resizePage
            [System.Windows.Forms.Application]::DoEvents()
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
