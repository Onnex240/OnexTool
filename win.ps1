$adminTag.Location = New-Object System.Drawing.Point(($main.ClientSize.Width - 170),23)
$topbar.Controls.Add($adminTag)
$topbar.Add_Resize({ $adminTag.Location = New-Object System.Drawing.Point(($topbar.ClientSize.Width - 170),23) })

$work = New-Object System.Windows.Forms.Panel
$work.Dock = 'Fill'; $work.AutoScroll = $true
$work.BackColor = [System.Drawing.Color]::FromArgb(15,19,27)
$main.Controls.Add($work)
$script:PageBody = New-Object System.Windows.Forms.Panel
$script:PageBody.Location = New-Object System.Drawing.Point(0,0)
$script:PageBody.Size = New-Object System.Drawing.Size(960,600)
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
$script:Progress.Location = New-Object System.Drawing.Point(($main.ClientSize.Width - 215),14)
$script:Progress.Anchor = 'Top,Right'
$footer.Controls.Add($script:Progress)

$resizePage = {
    $available = [Math]::Max(700,($work.ClientSize.Width - 60))
    $target = [Math]::Min(1120,$available)
    $script:PageBody.Width = $target
    $script:PageBody.Height = [Math]::Max(560,($work.ClientSize.Height - 25))
    $script:PageBody.Left = [Math]::Max(18,[int](($work.ClientSize.Width - $target) / 2))
    if ($null -ne $script:ActionPanel) { $script:ActionPanel.Width = $target - 10 }
    if ($null -ne $script:LogBox) { $script:LogBox.Width = $target - 10 }
}
$work.Add_Resize($resizePage)
$script:Form.Add_Shown({
    & $resizePage
    Write-Log "OnexTool $script:Version demarre." 'SUCCESS'
    Show-Page 'Dashboard'
    & $resizePage
})
$script:Form.Add_Resize({ & $resizePage })
$script:Form.Add_FormClosing({ Write-Log 'Fermeture OnexTool.' })
[void]$script:Form.ShowDialog()
