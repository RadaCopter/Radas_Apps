<#
  Spikemark - Force password reset
  A small window that lists the users in Spikemark's Users.json and sets ForceResetPassword to true
  for the ticked ones. At the next login, type the username, leave the password blank and click Log In:
  Spikemark then asks for a new password.

  Start it with "Spikemark - Force password reset.bat" (same folder), or:
    powershell -NoProfile -ExecutionPolicy Bypass -Sta -File "Spikemark - Force password reset.ps1"
  Optional: -Path "C:\some\folder\Users.json"

  Only the ForceResetPassword values of the ticked users change; the rest of the file stays the same.
  A backup (Users.json.bak-<date>-<time>) is written next to the file first.
#>
param([string]$Path)

$ErrorActionPreference = 'Stop'
# Hide this script's console window (the .bat already starts it hidden; this covers other ways of starting it).
try {
    Add-Type -Namespace SmReset -Name Native -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@
    $hwnd = [SmReset.Native]::GetConsoleWindow()
    if ($hwnd -ne [System.IntPtr]::Zero) { [void][SmReset.Native]::ShowWindow($hwnd, 0) }
} catch { }

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$Title = 'Spikemark - Force password reset'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:file = $null
$script:raw = $null
$script:users = @()
$script:blocks = $null

function Show-Message([string]$text, [string]$icon = 'Information', [string]$buttons = 'OK') {
    return [System.Windows.Forms.MessageBox]::Show($form, $text, $Title,
        [System.Windows.Forms.MessageBoxButtons]$buttons, [System.Windows.Forms.MessageBoxIcon]$icon)
}

function Read-Users([string]$text) {
    $list = @()
    foreach ($u in (ConvertFrom-Json -InputObject $text)) { $list += $u }
    return , $list
}

# Users.json of this Windows user first, then other Windows users' (e.g. SpikemarkAuto; needs admin rights).
function Find-UsersFiles {
    $mine = Join-Path $env:APPDATA 'Spikemark\Users.json'
    if (Test-Path -LiteralPath $mine) { $mine }
    Get-ChildItem -Path "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Join-Path $_.FullName 'AppData\Roaming\Spikemark\Users.json' } |
        Where-Object { ($_ -ne $mine) -and (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) }
}

function Load-File([string]$p) {
    $status.ForeColor = [System.Drawing.SystemColors]::ControlText
    $listView.Items.Clear()
    $script:file = $null
    $btnSet.Enabled = $false
    if (-not $p) { return }
    try {
        $text = [System.IO.File]::ReadAllText($p, $utf8)
        $parsed = Read-Users $text
    } catch {
        [void](Show-Message "Users.json could not be read:`n$p`n`n$($_.Exception.Message)" 'Error')
        return
    }
    # Each user is one flat {...} object; those spans are edited in the raw text so nothing else changes.
    $found = [regex]::Matches($text, '\{[^{}]*\}')
    if ($found.Count -ne $parsed.Count) {
        [void](Show-Message "Unexpected file layout ($($parsed.Count) users, $($found.Count) blocks). Nothing can be changed in this file." 'Error')
        return
    }
    $script:file = $p
    $script:raw = $text
    $script:users = $parsed
    $script:blocks = $found
    for ($i = 0; $i -lt $parsed.Count; $i++) {
        $u = $parsed[$i]
        $item = New-Object System.Windows.Forms.ListViewItem([string]$u.Name)
        [void]$item.SubItems.Add([string]$u.RoleName)
        [void]$item.SubItems.Add($(if ($u.ForceResetPassword) { 'Yes' } else { 'No' }))
        $item.Tag = $i
        [void]$listView.Items.Add($item)
    }
    if ($parsed.Count -eq 0) {
        $status.Text = 'This file has no users. Open Spikemark and it will ask you to create one.'
    } else {
        $status.Text = "$($parsed.Count) user(s). Usernames are case-sensitive. Tick the users to reset, then click Set reset."
        $btnSet.Enabled = $true
    }
}

function Set-Reset {
    if (-not $script:file) { return }
    $checked = @($listView.CheckedItems | ForEach-Object { [int]$_.Tag })
    if ($checked.Count -eq 0) { [void](Show-Message 'Tick at least one user first.' 'Warning'); return }

    # Spikemark reads the file at start and rewrites it on save, so it must be closed.
    while (Get-Process -Name 'SpikeMark' -ErrorAction SilentlyContinue) {
        $r = Show-Message 'Spikemark is running. Close it (or use the Close Spikemark button), then click Retry.' 'Warning' 'RetryCancel'
        if ($r -ne [System.Windows.Forms.DialogResult]::Retry) { return }
    }
    if ([System.IO.File]::ReadAllText($script:file, $utf8) -ne $script:raw) {
        [void](Show-Message 'Users.json changed since it was loaded. The list has been reloaded; tick the users again.' 'Warning')
        Load-File $script:file
        return
    }

    $text = $script:raw
    $changed = @()
    foreach ($n in ($checked | Sort-Object -Descending)) {   # back to front so earlier indexes stay valid
        $b = $script:blocks[$n]
        $new = [regex]::Replace($b.Value, '"ForceResetPassword"\s*:\s*false', '"ForceResetPassword":true')
        if ($new -ne $b.Value) {
            $text = $text.Substring(0, $b.Index) + $new + $text.Substring($b.Index + $b.Length)
            $changed = @($script:users[$n].Name) + $changed
        }
    }
    if ($changed.Count -eq 0) {
        $status.Text = 'The ticked users are already set to reset. Nothing changed.'
        return
    }

    $backup = '{0}.bak-{1}' -f $script:file, (Get-Date -Format 'yyyyMMdd-HHmmss')
    Copy-Item -LiteralPath $script:file -Destination $backup
    $tmp = "$($script:file).tmp"
    [System.IO.File]::WriteAllText($tmp, $text, $utf8)
    Move-Item -LiteralPath $tmp -Destination $script:file -Force

    $ok = $false
    try { $ok = ((Read-Users ([System.IO.File]::ReadAllText($script:file, $utf8))).Count -eq $script:users.Count) } catch { }
    if (-not $ok) {
        Copy-Item -LiteralPath $backup -Destination $script:file -Force
        [void](Show-Message 'Check failed after saving; the original file was put back. Nothing changed.' 'Error')
        Load-File $script:file
        return
    }

    Load-File $script:file
    $status.ForeColor = [System.Drawing.Color]::DarkGreen
    $status.Text = "Done: $($changed -join ', ') will be asked for a new password at next login (backup: $(Split-Path $backup -Leaf)). " +
        'Open Spikemark, type the username, leave the password blank and click Log In.'
}

function Close-Spikemark {
    $procs = @(Get-Process -Name 'SpikeMark' -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { [void](Show-Message 'Spikemark is not running.'); return }
    # Spikemark doesn't close normally while its login screen is up, so this force-closes it (like End task).
    $r = Show-Message ("Force-close Spikemark now (like End task in Task Manager)?`n`n" +
        'Make sure no cues are running. Unsaved changes to the show will be lost.') 'Warning' 'YesNo'
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }

    $btnSm.Enabled = $false
    try {
        $procs | Stop-Process -Force
        foreach ($p in $procs) { [void]$p.WaitForExit(5000) }
    } catch {
        [void](Show-Message ("Spikemark could not be closed: $($_.Exception.Message)`n`n" +
            'Run this tool as administrator (right-click the .bat > Run as administrator), or end SpikeMark.exe in Task Manager.') 'Error')
    }
    Update-SmButton
    if (-not $btnSm.Enabled) { $status.Text = 'Spikemark is closed. ' + $status.Text }
}

function Update-SmButton {
    $btnSm.Enabled = [bool](Get-Process -Name 'SpikeMark' -ErrorAction SilentlyContinue)
}

# --- Window ---------------------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = $Title
$form.Size = New-Object System.Drawing.Size(660, 440)
$form.MinimumSize = New-Object System.Drawing.Size(520, 320)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$form.AutoScaleMode = 'Font'

$layout = New-Object System.Windows.Forms.TableLayoutPanel
$layout.Dock = 'Fill'
$layout.Padding = New-Object System.Windows.Forms.Padding(10)
$layout.ColumnCount = 3
$layout.RowCount = 4
[void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('AutoSize')))
[void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
[void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('AutoSize')))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
$form.Controls.Add($layout)

$lblFile = New-Object System.Windows.Forms.Label
$lblFile.Text = 'Users file:'
$lblFile.AutoSize = $true
$lblFile.Anchor = 'Left'
$layout.Controls.Add($lblFile, 0, 0)

$combo = New-Object System.Windows.Forms.ComboBox
$combo.DropDownStyle = 'DropDownList'
$combo.Dock = 'Fill'
$layout.Controls.Add($combo, 1, 0)

$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = 'Browse...'
$btnBrowse.AutoSize = $true
$layout.Controls.Add($btnBrowse, 2, 0)

$listView = New-Object System.Windows.Forms.ListView
$listView.View = 'Details'
$listView.CheckBoxes = $true
$listView.FullRowSelect = $true
$listView.GridLines = $true
$listView.Dock = 'Fill'
[void]$listView.Columns.Add('Username', 260)
[void]$listView.Columns.Add('Role', 150)
[void]$listView.Columns.Add('Reset at next login', 150)
$layout.Controls.Add($listView, 0, 1)
$layout.SetColumnSpan($listView, 3)

$status = New-Object System.Windows.Forms.Label
$status.AutoSize = $true
$status.MaximumSize = New-Object System.Drawing.Size(620, 0)
$status.Padding = New-Object System.Windows.Forms.Padding(0, 6, 0, 6)
$layout.Controls.Add($status, 0, 2)
$layout.SetColumnSpan($status, 3)

$buttons = New-Object System.Windows.Forms.FlowLayoutPanel
$buttons.FlowDirection = 'RightToLeft'
$buttons.AutoSize = $true
$buttons.Dock = 'Fill'
$layout.Controls.Add($buttons, 0, 3)
$layout.SetColumnSpan($buttons, 3)

$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = 'Close'
$btnClose.AutoSize = $true
$buttons.Controls.Add($btnClose)

$btnSet = New-Object System.Windows.Forms.Button
$btnSet.Text = 'Set reset for ticked users'
$btnSet.AutoSize = $true
$btnSet.Enabled = $false
$buttons.Controls.Add($btnSet)

$btnSm = New-Object System.Windows.Forms.Button
$btnSm.Text = 'Close Spikemark'
$btnSm.AutoSize = $true
$btnSm.Enabled = $false

$btnAll = New-Object System.Windows.Forms.Button
$btnAll.Text = 'Tick all'
$btnAll.AutoSize = $true
$buttons.Controls.Add($btnAll)

$buttons.Controls.Add($btnSm)

$form.CancelButton = $btnClose

# Keeps the Close Spikemark button enabled only while Spikemark is running.
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1500
$timer.Add_Tick({ try { Update-SmButton } catch { } })

# --- Events (errors are shown, never left to crash the window) ------------------------------------
$combo.Add_SelectedIndexChanged({
    try { Load-File ([string]$combo.SelectedItem) } catch { [void](Show-Message $_.Exception.Message 'Error') }
})
$btnBrowse.Add_Click({
    try {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'Find Spikemark''s Users.json'
        $dlg.Filter = 'Users.json|Users.json|JSON files (*.json)|*.json'
        $dlg.InitialDirectory = Join-Path $env:APPDATA 'Spikemark'
        if ($dlg.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
            if (-not $combo.Items.Contains($dlg.FileName)) { [void]$combo.Items.Add($dlg.FileName) }
            $combo.SelectedItem = $dlg.FileName
        }
    } catch { [void](Show-Message $_.Exception.Message 'Error') }
})
$btnSet.Add_Click({
    try { Set-Reset } catch { [void](Show-Message $_.Exception.Message 'Error') }
})
$btnAll.Add_Click({ foreach ($item in $listView.Items) { $item.Checked = $true } })
$btnSm.Add_Click({
    try { Close-Spikemark } catch { [void](Show-Message $_.Exception.Message 'Error') }
})
$btnClose.Add_Click({ $form.Close() })

$form.Add_Shown({
    try {
        Update-SmButton
        $timer.Start()
        $files = @()
        if ($Path) { $files += $Path }
        $files += @(Find-UsersFiles | Where-Object { $_ -ne $Path })
        foreach ($f in $files) { [void]$combo.Items.Add($f) }
        if ($files.Count -gt 0) {
            $combo.SelectedIndex = 0
            if ($files.Count -gt 1) { $status.Text = "Found $($files.Count) users files; pick one above. " + $status.Text }
        } else {
            $status.Text = 'No Users.json found for this Windows user. If Spikemark runs under another Windows user ' +
                '(e.g. SpikemarkAuto), close this and run the .bat as administrator, or click Browse.'
        }
    } catch { [void](Show-Message $_.Exception.Message 'Error') }
})

[void]$form.ShowDialog()
