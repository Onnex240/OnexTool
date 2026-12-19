
# ==========================================
#              ONEXTOOL
#       Windows Utility Toolkit
# ==========================================

#Requires -Version 5.1

$ErrorActionPreference = "Continue"

# Vérification administrateur
$principal = New-Object Security.Principal.WindowsPrincipal(
    [Security.Principal.WindowsIdentity]::GetCurrent()
)

if (-not $principal.IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Thème
$bg = [Drawing.Color]::FromArgb(20, 20, 25)
$panel = [Drawing.Color]::FromArgb(30, 30, 38)
$accent = [Drawing.Color]::FromArgb(80, 120, 255)
$white = [Drawing.Color]::White

# Fenêtre principale
$form = New-Object Windows.Forms.Form
$form.Text = "OnexTool - Windows Utility Toolkit"
$form.Size = New-Object Drawing.Size(1050, 720)
$form.StartPosition = "CenterScreen"
$form.BackColor = $bg
$form.ForeColor = $white
$form.MinimumSize = New-Object Drawing.Size(900, 600)

# Titre
$title = New-Object Windows.Forms.Label
$title.Text = "ONEXTOOL"
$title.Font = New-Object Drawing.Font("Segoe UI", 24, [Drawing.FontStyle]::Bold)
$title.Location = New-Object Drawing.Point(25, 15)
$title.AutoSize = $true
$form.Controls.Add($title)

$subtitle = New-Object Windows.Forms.Label
$subtitle.Text = "Windows Utility Toolkit"
$subtitle.Location = New-Object Drawing.Point(30, 58)
$subtitle.AutoSize = $true
$subtitle.ForeColor = [Drawing.Color]::Silver
$form.Controls.Add($subtitle)

# Onglets
$tabs = New-Object Windows.Forms.TabControl
$tabs.Location = New-Object Drawing.Point(20, 100)
$tabs.Size = New-Object Drawing.Size(990, 550)
$tabs.Font = New-Object Drawing.Font("Segoe UI", 10)
$form.Controls.Add($tabs)

# Journal
$log = New-Object Windows.Forms.TextBox
$log.Multiline = $true
$log.ScrollBars = "Vertical"
$log.ReadOnly = $true
$log.BackColor = [Drawing.Color]::FromArgb(12, 12, 16)
$log.ForeColor = [Drawing.Color]::LightGreen
$log.Dock = "Bottom"
$log.Height = 90
$form.Controls.Add($log)

function Write-Log {
    param([string]$Message)
    $log.AppendText("[$(Get-Date -Format 'HH:mm:ss')] $Message`r`n")
}

# Création des onglets
$tabNames = @(
    "Install",
    "Tweaks",
    "Windows Repair",
    "Config",
    "Updates",
    "Gaming Repair"
)

$pages = @{}

foreach ($name in $tabNames) {
    $page = New-Object Windows.Forms.TabPage
    $page.Text = $name
    $page.BackColor = $panel
    $page.ForeColor = $white
    $tabs.TabPages.Add($page)
    $pages[$name] = $page
}

# Fonction bouton
function Add-ToolButton {
    param(
        [string]$Tab,
        [string]$Text,
        [int]$X,
        [int]$Y,
        [scriptblock]$Action
    )

    $button = New-Object Windows.Forms.Button
    $button.Text = $Text
    $button.Location = New-Object Drawing.Point($X, $Y)
    $button.Size = New-Object Drawing.Size(280, 42)
    $button.BackColor = $accent
    $button.ForeColor = $white
    $button.FlatStyle = "Flat"
    $button.Cursor = "Hand"

    $button.Add_Click({
        try {
            & $Action
        }
        catch {
            Write-Log "Erreur : $_"
        }
    }.GetNewClosure())

    $pages[$Tab].Controls.Add($button)
}

# ==========================================
# WINDOWS REPAIR
# ==========================================

Add-ToolButton "Windows Repair" "SFC / Scannow" 25 25 {
    Write-Log "Lancement SFC..."
    Start-Process sfc.exe -ArgumentList "/scannow" -Wait -NoNewWindow
    Write-Log "SFC terminé."
}

Add-ToolButton "Windows Repair" "DISM RestoreHealth" 325 25 {
    Write-Log "Réparation DISM..."
    Start-Process dism.exe -ArgumentList "/Online /Cleanup-Image /RestoreHealth" -Wait -NoNewWindow
    Write-Log "DISM terminé."
}

Add-ToolButton "Windows Repair" "Reset Windows Update" 25 80 {
    Write-Log "Réinitialisation Windows Update..."
    Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
    Stop-Service bits -Force -ErrorAction SilentlyContinue

    Rename-Item "$env:windir\SoftwareDistribution" "SoftwareDistribution.old" -ErrorAction SilentlyContinue

    Start-Service bits -ErrorAction SilentlyContinue
    Start-Service wuauserv -ErrorAction SilentlyContinue

    Write-Log "Windows Update réinitialisé."
}

Add-ToolButton "Windows Repair" "Repair Network" 325 80 {
    Write-Log "Réparation réseau..."
    Start-Process netsh.exe -ArgumentList "winsock reset" -Wait -NoNewWindow
    Start-Process ipconfig.exe -ArgumentList "/flushdns" -Wait -NoNewWindow
    Write-Log "Réseau réparé. Redémarrage recommandé."
}

Add-ToolButton "Windows Repair" "Install Media Feature Pack" 25 135 {
    Write-Log "Installation Media Feature Pack..."
    $edition = (Get-ComputerInfo).WindowsEditionId

    if ($edition -match "N") {
        Start-Process dism.exe -ArgumentList "/Online /Add-Capability /CapabilityName:Media.MediaFeaturePack~~~~0.0.1.0" -Wait -NoNewWindow
        Write-Log "Installation terminée. Redémarrage recommandé."
    }
    else {
        Write-Log "Windows ne semble pas être une édition N."
    }
}

Add-ToolButton "Windows Repair" "Check Media DLLs" 325 135 {
    foreach ($dll in @("mfplat.dll", "mfreadwrite.dll")) {
        $path = "$env:windir\System32\$dll"

        if (Test-Path $path) {
            Write-Log "$dll : PRESENT"
        }
        else {
            Write-Log "$dll : MISSING"
        }
    }
}

# ==========================================
# GAMING REPAIR
# ==========================================

Add-ToolButton "Gaming Repair" "Check TPM 2.0" 25 25 {
    try {
        $tpm = Get-Tpm
        Write-Log "TPM Present : $($tpm.TpmPresent)"
        Write-Log "TPM Ready : $($tpm.TpmReady)"
    }
    catch {
        Write-Log "Impossible de vérifier le TPM."
    }
}

Add-ToolButton "Gaming Repair" "Check Secure Boot" 325 25 {
    try {
        $secureBoot = Confirm-SecureBootUEFI
        Write-Log "Secure Boot : $secureBoot"
    }
    catch {
        Write-Log "Secure Boot indisponible ou mode BIOS Legacy."
    }
}

Add-ToolButton "Gaming Repair" "Check Vanguard Service" 25 80 {
    $service = Get-Service -Name vgc -ErrorAction SilentlyContinue

    if ($service) {
        Write-Log "Vanguard : $($service.Status)"
    }
    else {
        Write-Log "Service Vanguard introuvable."
    }
}

Add-ToolButton "Gaming Repair" "Check Riot Client" 325 80 {
    $riot = Test-Path "${env:ProgramFiles}\Riot Games"

    if ($riot) {
        Write-Log "Riot Games détecté."
    }
    else {
        Write-Log "Riot Games introuvable."
    }
}

# ==========================================
# TWEAKS
# ==========================================

Add-ToolButton "Tweaks" "Create Restore Point" 25 25 {
    Enable-ComputerRestore -Drive "$env:SystemDrive\"
    Checkpoint-Computer -Description "OnexTool Restore Point" -RestorePointType MODIFY_SETTINGS
    Write-Log "Point de restauration créé."
}

Add-ToolButton "Tweaks" "Clean Temporary Files" 325 25 {
    Write-Log "Nettoyage fichiers temporaires..."
    Get-ChildItem "$env:TEMP" -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log "Nettoyage terminé."
}

# ==========================================
# CONFIG
# ==========================================

Add-ToolButton "Config" "Enable .NET 3.5" 25 25 {
    Start-Process dism.exe -ArgumentList "/Online /Enable-Feature /FeatureName:NetFx3 /All" -Wait -NoNewWindow
    Write-Log ".NET 3.5 traité."
}

Add-ToolButton "Config" "Enable Hyper-V" 325 25 {
    Start-Process dism.exe -ArgumentList "/Online /Enable-Feature /FeatureName:Microsoft-Hyper-V-All /All" -Wait -NoNewWindow
    Write-Log "Hyper-V traité."
}

# ==========================================
# UPDATES
# ==========================================

Add-ToolButton "Updates" "Open Windows Update" 25 25 {
    Start-Process "ms-settings:windowsupdate"
    Write-Log "Windows Update ouvert."
}

Add-ToolButton "Updates" "Check Windows Version" 325 25 {
    $os = Get-CimInstance Win32_OperatingSystem
    Write-Log "$($os.Caption) - Build $($os.BuildNumber)"
}

# ==========================================
# INSTALL
# ==========================================

Add-ToolButton "Install" "Open Microsoft Store" 25 25 {
    Start-Process "ms-windows-store:"
    Write-Log "Microsoft Store ouvert."
}

Add-ToolButton "Install" "Open Winget" 325 25 {
    Start-Process powershell.exe -ArgumentList "-NoExit -Command winget --version"
    Write-Log "Winget ouvert."
}

Write-Log "OnexTool initialisé."
Write-Log "Certaines réparations nécessitent un redémarrage."

[void]$form.ShowDialog()
