#requires -Version 5.1
<#
ONEXTOOL - Windows Utility Toolkit
Version 2.1 PRO | Windows 10 / Windows 11 | PowerShell 5.1
#>
$ErrorActionPreference = 'Stop'

$script:AppName = 'ONEXTOOL'
$script:Version = '2.1 PRO'
$script:DataRoot = Join-Path $env:ProgramData 'OnexTool'
$script:LogPath = Join-Path $script:DataRoot 'Logs\OnexTool.log'
$script:Busy = $false
$script:LogBox = $null
$script:Status = $null
$script:Progress = $null
$script:Content = $null

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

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
    if ([string]::IsNullOrWhiteSpace($PSCommandPath) -or -not (Test-Path -LiteralPath $PSCommandPath)) {
        [System.Windows.Forms.MessageBox]::Show(
            'Lance le fichier win.ps1 depuis ton PC pour demander les droits administrateur.',
            $script:AppName, 'OK', 'Warning'
        ) | Out-Null
        exit 1
    }
    $argsLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argsLine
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
    Checkpoint-Computer -Description 'OnexTool - Before changes' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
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
                (ipconfig /all | Out-String) | Write-Log
                (Test-NetConnection 1.1.1.1 -Port 443 | Format-List | Out-String) | Write-Log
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
                New-Item $key -Force | Out-Null
                Set-ItemProperty $key AutoGameModeEnabled -Type DWord -Value 1
                Set-ItemProperty $key AllowAutoGameMode -Type DWord -Value 1
            }
        }
        'game-off' {
            Invoke-Logged 'Game Mode OFF' {
                $key = 'HKCU:\Software\Microsoft\GameBar'
                New-Item $key -Force | Out-Null
                Set-ItemProperty $key AutoGameModeEnabled -Type DWord -Value 0
                Set-ItemProperty $key AllowAutoGameMode -Type DWord -Value 0
            }
        }
        'visual' {
            Invoke-Logged 'Effets visuels performance' {
                $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'
                New-Item $key -Force | Out-Null
                Set-ItemProperty $key VisualFXSetting -Type DWord -Value 2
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
                    (Get-MpComputerStatus | Format-List | Out-String) | Write-Log
                } else { throw 'Cmdlets Defender indisponibles.' }
            }
        }
        'tpm' {
            Invoke-Logged 'Diagnostic TPM / Secure Boot' {
                try { (Get-Tpm | Format-List | Out-String) | Write-Log } catch { Write-Log $_.Exception.Message 'WARN' }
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
    $fontStyle = [System.Drawing.FontStyle]::Regular
    if ($Bold) { $fontStyle = [System.Drawing.FontStyle]::Bold }
    $label.Font = New-Object System.Drawing.Font('Segoe UI',$Size,$fontStyle)
    $Parent.Controls.Add($label)
    return $label
}

function New-ToolButton {
    param([string]$Text,[string]$Action,[int]$X,[int]$Y,[int]$W = 210)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Tag = $Action
    $b.Location = New-Object System.Drawing.Point($X,$Y)
    $b.Size = New-Object System.Drawing.Size($W,38)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(50,125,215)
    $b.BackColor = [System.Drawing.Color]::FromArgb(31,40,55)
    $b.ForeColor = [System.Drawing.Color]::White
    $b.Font = New-Object System.Drawing.Font('Segoe UI',9)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Add_Click({ Invoke-ToolAction -Action ([string]$this.Tag) }.GetNewClosure())
    return $b
}

function Add-ButtonGrid {
    param([array]$Items,[int]$Y = 80)
    $i = 0
    foreach ($item in $Items) {
        $x = 26 + (($i % 3) * 225)
        $row = [math]::Floor($i / 3)
        $top = $Y + ($row * 50)
        $script:Content.Controls.Add((New-ToolButton $item[0] $item[1] $x $top 210))
        $i++
    }
}

function Show-Page {
    param([string]$Page)
    $script:Content.Controls.Clear()
    $script:LogBox = $null
    New-Label $script:Content $Page 26 18 700 38 20 -Bold | Out-Null

    switch ($Page) {
        'Dashboard' {
            New-Label $script:Content 'One Tool. One Windows. Better Performance.' 28 56 760 28 10 | Out-Null
            try {
                $info = Get-SystemInfo
                $y = 100
                foreach ($p in $info.PSObject.Properties) {
                    New-Label $script:Content $p.Name.ToUpper() 30 $y 145 24 9 -Bold | Out-Null
                    New-Label $script:Content ([string]$p.Value) 185 $y 700 28 9 | Out-Null
                    $y += 34
                }
                $script:Content.Controls.Add((New-ToolButton 'Creer point de restauration' 'restore' 28 ($y+10) 245))
                $script:Content.Controls.Add((New-ToolButton 'Ouvrir Windows Update' 'windowsupdate' 285 ($y+10) 220))
            } catch {
                New-Label $script:Content $_.Exception.Message 28 100 760 55 9 | Out-Null
            }
        }
        'Tweaks' {
            Add-ButtonGrid @(
                @('Nettoyage fichiers temporaires','temp'),
                @('Activer Game Mode','game-on'),
                @('Desactiver Game Mode','game-off'),
                @('Effets visuels performance','visual'),
                @('Ultimate Performance','power-high'),
                @('Plan Equilibre','power-balanced'),
                @('Applications au demarrage','startup'),
                @('Point de restauration','restore')
            ) 82
            New-Label $script:Content 'Aucun service de securite Windows n est desactive par OnexTool.' 28 235 760 35 9 | Out-Null
        }
        'Repair' {
            Add-ButtonGrid @(
                @('SFC /scannow','sfc'),
                @('DISM CheckHealth','dism-check'),
                @('DISM ScanHealth','dism-scan'),
                @('DISM RestoreHealth','dism-repair'),
                @('Verifier disque','chkdsk'),
                @('Reset Windows Update','wu-reset'),
                @('Reset Microsoft Store','store'),
                @('Diagnostic reseau','network'),
                @('Vider cache DNS','dns'),
                @('Reset Winsock','winsock'),
                @('Point restauration','restore')
            ) 82
        }
        'Gaming' {
            Add-ButtonGrid @(
                @('Diagnostic TPM / Secure Boot','tpm'),
                @('Diagnostic Riot Vanguard','riot'),
                @('Demarrer service Vanguard','vgc-start'),
                @('Nettoyer caches shaders','shader'),
                @('Etat Microsoft Defender','defender'),
                @('Diagnostic reseau','network'),
                @('SFC /scannow','sfc'),
                @('DISM RestoreHealth','dism-repair')
            ) 82
            New-Label $script:Content 'Vanguard : diagnostic des services, du TPM et de Secure Boot. Aucun contournement anti-triche.' 28 235 760 45 9 | Out-Null
        }
        'Install' {
            $apps = @(
                @('Google Chrome','Google.Chrome'),@('Firefox','Mozilla.Firefox'),@('Brave','Brave.Brave'),
                @('Discord','Discord.Discord'),@('Steam','Valve.Steam'),@('Epic Games','EpicGames.EpicGamesLauncher'),
                @('Riot Client','RiotGames.RiotClient'),@('7-Zip','7zip.7zip'),@('VLC','VideoLAN.VLC'),
                @('OBS Studio','OBSProject.OBSStudio'),@('VS Code','Microsoft.VisualStudioCode'),@('Spotify','Spotify.Spotify')
            )
            $items = @()
            foreach ($app in $apps) { $items += ,@("Installer $($app[0])","install:$($app[1])") }
            Add-ButtonGrid $items 78
            $script:Content.Controls.Add((New-ToolButton 'Mettre a jour toutes les applications' 'winget-upgrade' 26 295 270))
        }
        'Config' {
            Add-ButtonGrid @(
                @('Fonctionnalites Windows','features'),
                @('Activer .NET Framework 3.5','dotnet35'),
                @('Installer WSL','wsl')
            ) 82
            New-Label $script:Content 'Les options disponibles dependent de l edition de Windows et du materiel.' 28 150 760 35 9 | Out-Null
        }
        'Updates' {
            Add-ButtonGrid @(
                @('Ouvrir Windows Update','windowsupdate'),
                @('Mise a jour WinGet','winget-upgrade'),
                @('Reset Windows Update','wu-reset')
            ) 82
        }
        'Tools' {
            Add-ButtonGrid @(
                @('Gestionnaire peripheriques','device'),
                @('Gestionnaire des taches','taskmgr'),
                @('Services Windows','services'),
                @('Observateur evenements','eventviewer'),
                @('Gestion des disques','diskmgmt'),
                @('Informations systeme','sysinfo'),
                @('Applications au demarrage','startup'),
                @('Fonctionnalites Windows','features')
            ) 82
        }
        'Logs' {
            New-Label $script:Content $script:LogPath 28 62 780 24 9 | Out-Null
            $script:LogBox = New-Object System.Windows.Forms.TextBox
            $script:LogBox.Multiline = $true
            $script:LogBox.ReadOnly = $true
            $script:LogBox.ScrollBars = 'Vertical'
            $script:LogBox.WordWrap = $false
            $script:LogBox.Location = New-Object System.Drawing.Point(28,92)
            $script:LogBox.Size = New-Object System.Drawing.Size(780,390)
            $script:LogBox.BackColor = [System.Drawing.Color]::FromArgb(13,17,24)
            $script:LogBox.ForeColor = [System.Drawing.Color]::Gainsboro
            $script:LogBox.Font = New-Object System.Drawing.Font('Consolas',8)
            $script:Content.Controls.Add($script:LogBox)
            if (Test-Path $script:LogPath) {
                $script:LogBox.Text = (Get-Content $script:LogPath -Tail 500 -ErrorAction SilentlyContinue) -join [Environment]::NewLine
            }
        }
    }
}

# ---------------------------------------------------------------------------
# Launch
# ---------------------------------------------------------------------------

if (-not (Test-Administrator)) { Start-Elevated }

$script:Form = New-Object System.Windows.Forms.Form
$script:Form.Text = "ONEXTOOL - WINDOWS UTILITY TOOLKIT - $script:Version"
$script:Form.Size = New-Object System.Drawing.Size(1120,760)
$script:Form.MinimumSize = New-Object System.Drawing.Size(960,650)
$script:Form.StartPosition = 'CenterScreen'
$script:Form.BackColor = [System.Drawing.Color]::FromArgb(17,21,29)
$script:Form.ForeColor = [System.Drawing.Color]::White
$script:Form.Font = New-Object System.Drawing.Font('Segoe UI',9)

$side = New-Object System.Windows.Forms.Panel
$side.Dock = 'Left'
$side.Width = 210
$side.BackColor = [System.Drawing.Color]::FromArgb(11,15,22)
$script:Form.Controls.Add($side)

$brand = New-Object System.Windows.Forms.Label
$brand.Text = "ONEXTOOL`r`nWINDOWS UTILITY TOOLKIT`r`nVERSION 2.1 PRO"
$brand.Location = New-Object System.Drawing.Point(16,22)
$brand.Size = New-Object System.Drawing.Size(185,78)
$brand.ForeColor = [System.Drawing.Color]::FromArgb(65,155,255)
$brand.Font = New-Object System.Drawing.Font('Segoe UI',10,[System.Drawing.FontStyle]::Bold)
$side.Controls.Add($brand)

$pages = @('Dashboard','Tweaks','Repair','Gaming','Install','Config','Updates','Tools','Logs')
for ($i = 0; $i -lt $pages.Count; $i++) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $pages[$i]
    $b.Tag = $pages[$i]
    $b.Location = New-Object System.Drawing.Point(12,(112 + ($i * 48)))
    $b.Size = New-Object System.Drawing.Size(186,40)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 0
    $b.BackColor = [System.Drawing.Color]::FromArgb(27,35,48)
    $b.ForeColor = [System.Drawing.Color]::White
    $b.TextAlign = 'MiddleLeft'
    $b.Padding = New-Object System.Windows.Forms.Padding(12,0,0,0)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Add_Click({ Show-Page ([string]$this.Tag) }.GetNewClosure())
    $side.Controls.Add($b)
}

$footer = New-Object System.Windows.Forms.Panel
$footer.Dock = 'Bottom'
$footer.Height = 40
$footer.BackColor = [System.Drawing.Color]::FromArgb(11,15,22)
$script:Form.Controls.Add($footer)

$script:Status = New-Object System.Windows.Forms.Label
$script:Status.Text = 'Pret'
$script:Status.Location = New-Object System.Drawing.Point(14,11)
$script:Status.Size = New-Object System.Drawing.Size(620,20)
$script:Status.ForeColor = [System.Drawing.Color]::Gainsboro
$footer.Controls.Add($script:Status)

$script:Progress = New-Object System.Windows.Forms.ProgressBar
$script:Progress.Location = New-Object System.Drawing.Point(790,10)
$script:Progress.Size = New-Object System.Drawing.Size(285,20)
$script:Progress.Style = 'Blocks'
$footer.Controls.Add($script:Progress)

$script:Content = New-Object System.Windows.Forms.Panel
$script:Content.Dock = 'Fill'
$script:Content.AutoScroll = $true
$script:Content.BackColor = [System.Drawing.Color]::FromArgb(17,21,29)
$script:Form.Controls.Add($script:Content)

$script:Form.Add_Shown({
    Write-Log "OnexTool $script:Version demarre." 'SUCCESS'
    Show-Page 'Dashboard'
})
$script:Form.Add_FormClosing({ Write-Log 'Fermeture OnexTool.' })
[void]$script:Form.ShowDialog()
