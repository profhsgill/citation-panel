# RefSmith for Windows
# While this window is open, it watches your Downloads folder. When a citation file arrives
# (.nbib, .ris, .bib, .enw, EndNote .xml, PubMed .txt) it asks whether to add it to a citation
# library, then moves the file into a "Citation records" folder next to that library.
# Close the window to stop. Nothing runs in the background after that.
# Uses only what comes with Windows: PowerShell 5.1, Windows Forms and the built-in browser engine
# (to run the Citation Panel's own file reader, parsers.js).

# Sharp text on scaled screens (125%, 150%, 200%...): tell Windows this program draws at the
# screen's scale, so Windows does not stretch (blur) its windows. Must come before any window.
try {
  Add-Type -Namespace RefSmith -Name Dpi -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("shcore.dll")] public static extern int SetProcessDpiAwareness(int value);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
'@
  try { [void][RefSmith.Dpi]::SetProcessDpiAwareness(1) } catch { [void][RefSmith.Dpi]::SetProcessDPIAware() }
} catch { }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# Window layout is written for 100% scaling; Pt and Sz grow it to the screen's scaling.
$Scale = 1.0
try { $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $Scale = $g.DpiX / 96.0; $g.Dispose() } catch { }
function Pt([int]$x, [int]$y) { New-Object System.Drawing.Point([int]($x * $Scale), [int]($y * $Scale)) }
function Sz([int]$w, [int]$h) { New-Object System.Drawing.Size([int]($w * $Scale), [int]($h * $Scale)) }

$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppName = 'RefSmith'
$RecordsFolderName = 'Citation records'
$Extensions = @('.nbib', '.ris', '.bib', '.enw', '.xml', '.txt')

function Show-Error([string]$msg) {
  [void][System.Windows.Forms.MessageBox]::Show($msg, $AppName, 'OK', 'Error')
}

# ---------------------------------------------------------------- one copy only
$createdNew = $false
$Mutex = New-Object System.Threading.Mutex($true, 'Local\RefSmithWindow', [ref]$createdNew)
if (-not $createdNew) {
  [void][System.Windows.Forms.MessageBox]::Show("$AppName is already open. Look for its window on the taskbar.", $AppName)
  return
}

# ---------------------------------------------------------------- settings (recent libraries)
$SettingsDir = Join-Path $env:APPDATA 'RefSmith'
$SettingsFile = Join-Path $SettingsDir 'settings.json'
# keep the recent libraries from before the rename (earlier names: CiteSmith, Citation Jedi)
$OldSettings = @('CiteSmith', 'CitationJedi') | ForEach-Object { Join-Path (Join-Path $env:APPDATA $_) 'settings.json' } |
  Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not (Test-Path -LiteralPath $SettingsFile) -and $OldSettings) {
  try { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null; Copy-Item -LiteralPath $OldSettings -Destination $SettingsFile } catch { }
}
$Settings = [pscustomobject]@{ recent = @(); watch = '' }
try {
  if (Test-Path -LiteralPath $SettingsFile) {
    $s = Get-Content -LiteralPath $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($s.recent) { $Settings.recent = @($s.recent) }
    if ($s.watch) { $Settings.watch = [string]$s.watch }
  }
} catch { }

function Save-Settings {
  try {
    if (-not (Test-Path -LiteralPath $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }
    $json = $Settings | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText($SettingsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}

function Get-RecentLibraries {
  @($Settings.recent | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
}

function Set-RecentLibrary([string]$path) {
  $list = @($path) + @(Get-RecentLibraries | Where-Object { $_ -ne $path })
  $Settings.recent = @($list | Select-Object -First 8)
  Save-Settings
}

# ---------------------------------------------------------------- folder to watch
function Get-DownloadsFolder {
  try {
    $p = (New-Object -ComObject Shell.Application).Namespace('shell:Downloads').Self.Path
    if ($p -and (Test-Path -LiteralPath $p)) { return $p }
  } catch { }
  return (Join-Path $env:USERPROFILE 'Downloads')
}
$WatchFolder = if ($Settings.watch -and (Test-Path -LiteralPath $Settings.watch)) { $Settings.watch } else { Get-DownloadsFolder }

# ---------------------------------------------------------------- file reader (Citation Panel's parsers.js)
# The reader runs in Windows' built-in browser engine. This setting asks for its modern mode
# (IE11) for PowerShell; it affects nothing else.
try {
  $fe = 'HKCU:\Software\Microsoft\Internet Explorer\Main\FeatureControl\FEATURE_BROWSER_EMULATION'
  if (-not (Test-Path $fe)) { New-Item -Path $fe -Force | Out-Null }
  $exe = [IO.Path]::GetFileName([Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
  Set-ItemProperty -Path $fe -Name $exe -Value 11001 -Type DWord
} catch { }

$Script:ReaderReady = $false
$Reader = New-Object System.Windows.Forms.WebBrowser
$Reader.ScriptErrorsSuppressed = $true
$Reader.Size = New-Object System.Drawing.Size(1, 1)        # must exist on screen to start; 1 pixel, out of sight
$Reader.Location = New-Object System.Drawing.Point(-10, -10)
$Reader.TabStop = $false
$Reader.Add_DocumentCompleted({ $Script:ReaderReady = $true })
try {
  $js = [IO.File]::ReadAllText((Join-Path $Here 'parsers.js')) + "`n" + [IO.File]::ReadAllText((Join-Path $Here 'refsmith-core.js'))
} catch {
  Show-Error "Some of RefSmith's files are missing (parsers.js, refsmith-core.js). Unzip the whole folder again."
  return
}
$ReaderPage = "<!DOCTYPE html><html><head><meta http-equiv=""X-UA-Compatible"" content=""IE=edge""><meta charset=""utf-8""><script>" + $js + "</script></head><body></body></html>"

function Invoke-Reader([string]$fn, [object[]]$params) {
  $r = $Reader.Document.InvokeScript($fn, $params)
  if ($null -eq $r) { throw "The file reader did not answer ($fn)." }
  return [string]$r
}

# ---------------------------------------------------------------- small helpers
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Read-TextFile([string]$path) {
  $bytes = [IO.File]::ReadAllBytes($path)
  $text = [Text.Encoding]::UTF8.GetString($bytes)
  if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
  if ($text.Contains([char]0xFFFD)) { $text = [Text.Encoding]::Default.GetString($bytes) }   # older files in Windows encoding
  return $text
}

function Get-LibraryName([string]$path) {
  $n = [IO.Path]::GetFileNameWithoutExtension($path)
  return ($n -replace '\s*-\s*citation library$', '')
}

function Move-ToRecords([string]$file, [string]$libraryPath) {
  $dir = Join-Path (Split-Path -Parent $libraryPath) $RecordsFolderName
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $name = [IO.Path]::GetFileNameWithoutExtension($file); $ext = [IO.Path]::GetExtension($file)
  $target = Join-Path $dir ($name + $ext); $i = 2
  while (Test-Path -LiteralPath $target) { $target = Join-Path $dir ("$name ($i)$ext"); $i++ }
  Move-Item -LiteralPath $file -Destination $target
  return $target
}

function Write-Library([string]$path, [string]$text) {
  $tmp = $path + '.saving'
  [IO.File]::WriteAllText($tmp, $text, $Utf8NoBom)
  if (Test-Path -LiteralPath $path) {
    try { [IO.File]::Replace($tmp, $path, $null) }
    catch { [IO.File]::Copy($tmp, $path, $true); Remove-Item -LiteralPath $tmp -Force }
  } else { [IO.File]::Move($tmp, $path) }
}

# ---------------------------------------------------------------- main window
$Font = New-Object System.Drawing.Font('Segoe UI', 9)
$Form = New-Object System.Windows.Forms.Form
$Form.Text = $AppName
$Form.AutoScaleMode = 'None'     # sizes are already scaled by Pt/Sz
$Form.Font = $Font
$Form.Size = (Sz 520 360)
$Form.MinimumSize = (Sz 420 280)
$Form.StartPosition = 'CenterScreen'
try { $Form.Icon = New-Object System.Drawing.Icon((Join-Path $Here 'refsmith.ico'), (Sz 32 32)) } catch { }
$Form.Controls.Add($Reader)

$lblTop = New-Object System.Windows.Forms.Label
$lblTop.Text = 'Watching for downloaded citation files in:'
$lblTop.Location = (Pt 12 12); $lblTop.AutoSize = $true
$Form.Controls.Add($lblTop)

$lblFolder = New-Object System.Windows.Forms.Label
$lblFolder.Location = (Pt 12 32); $lblFolder.Size = (Sz 400 18)
$lblFolder.Anchor = 'Top, Left, Right'; $lblFolder.AutoEllipsis = $true
$lblFolder.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$lblFolder.Text = $WatchFolder
$Form.Controls.Add($lblFolder)

$lnkFolder = New-Object System.Windows.Forms.LinkLabel
$lnkFolder.Text = 'Change...'; $lnkFolder.AutoSize = $true
$lnkFolder.Location = (Pt 430 32); $lnkFolder.Anchor = 'Top, Right'
$Form.Controls.Add($lnkFolder)

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Text = 'Download citations from PubMed or a publisher as usual. Close this window to stop.'
$lblHint.ForeColor = [System.Drawing.Color]::DimGray
$lblHint.Location = (Pt 12 56); $lblHint.Size = (Sz 480 18)
$lblHint.Anchor = 'Top, Left, Right'
$Form.Controls.Add($lblHint)

$Log = New-Object System.Windows.Forms.ListBox
$Log.Location = (Pt 12 80); $Log.Size = (Sz 480 190)
$Log.Anchor = 'Top, Bottom, Left, Right'; $Log.HorizontalScrollbar = $true; $Log.IntegralHeight = $false
$Form.Controls.Add($Log)

$btnAddFiles = New-Object System.Windows.Forms.Button
$btnAddFiles.Text = 'Add files...'; $btnAddFiles.Size = (Sz 100 28)
$btnAddFiles.Location = (Pt 12 280); $btnAddFiles.Anchor = 'Bottom, Left'
$Form.Controls.Add($btnAddFiles)

$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = 'Close'; $btnClose.Size = (Sz 90 28)
$btnClose.Location = (Pt 402 280); $btnClose.Anchor = 'Bottom, Right'
$btnClose.Add_Click({ $Form.Close() })
$Form.Controls.Add($btnClose)

function Add-Log([string]$msg) {
  $Log.Items.Insert(0, ((Get-Date).ToString('HH:mm') + '  ' + $msg))
  while ($Log.Items.Count -gt 200) { $Log.Items.RemoveAt($Log.Items.Count - 1) }
}

# ---------------------------------------------------------------- the question window
$ChooseOther = 'Choose another library...'
$CreateNew = 'Create a new library...'

# Returns the library path to add to, or $null for "Don't add".
function Ask-Library($fileName, $labels, [int]$count) {
  $d = New-Object System.Windows.Forms.Form
  $d.Text = $AppName; $d.Font = $Font; $d.AutoScaleMode = 'None'
  $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
  $d.StartPosition = 'CenterScreen'; $d.TopMost = $true; $d.ShowInTaskbar = $true
  $d.ClientSize = (Sz 470 272)
  if ($Form.Icon) { $d.Icon = $Form.Icon }

  $q = New-Object System.Windows.Forms.Label
  $q.Text = 'Add this to a citation library?'
  $q.Font = New-Object System.Drawing.Font('Segoe UI', 11)
  $q.Location = (Pt 14 12); $q.AutoSize = $true
  $d.Controls.Add($q)

  $shown = @($labels | Select-Object -First 3)
  $text = ($shown | ForEach-Object { '- ' + $_ }) -join "`r`n"
  if ($count -gt $shown.Count) { $text += "`r`n  and " + ($count - $shown.Count) + ' more' }
  $t = New-Object System.Windows.Forms.TextBox
  $t.Multiline = $true; $t.ReadOnly = $true; $t.TabStop = $false; $t.ScrollBars = 'Vertical'; $t.WordWrap = $true
  $t.Text = $text; $t.BackColor = [System.Drawing.SystemColors]::Window
  $t.Location = (Pt 14 42); $t.Size = (Sz 442 76)
  $d.Controls.Add($t)

  $f = New-Object System.Windows.Forms.Label
  $f.Text = 'File: ' + $fileName; $f.ForeColor = [System.Drawing.Color]::DimGray
  $f.Location = (Pt 14 124); $f.Size = (Sz 442 18); $f.AutoEllipsis = $true
  $d.Controls.Add($f)

  $l = New-Object System.Windows.Forms.Label
  $l.Text = 'Library:'; $l.Location = (Pt 14 157); $l.AutoSize = $true
  $d.Controls.Add($l)

  $c = New-Object System.Windows.Forms.ComboBox
  $c.DropDownStyle = 'DropDownList'
  $c.Location = (Pt 70 153); $c.Size = (Sz 386 24)
  $recent = @(Get-RecentLibraries)
  foreach ($p in $recent) { [void]$c.Items.Add((Get-LibraryName $p)) }
  [void]$c.Items.Add($ChooseOther); [void]$c.Items.Add($CreateNew)
  $d.Controls.Add($c)

  $where = New-Object System.Windows.Forms.Label
  $where.ForeColor = [System.Drawing.Color]::DimGray; $where.AutoEllipsis = $true
  $where.Location = (Pt 70 182); $where.Size = (Sz 386 36)
  $d.Controls.Add($where)
  $c.Add_SelectedIndexChanged({
    $i = $c.SelectedIndex
    $where.Text = if ($i -lt $recent.Count) { 'Folder: ' + (Split-Path -Parent $recent[$i]) }
                  elseif ($c.SelectedItem -eq $ChooseOther) { 'You will pick an existing library file.' }
                  else { 'You will choose a folder and a name for the new library.' }
  })
  $c.SelectedIndex = if ($recent.Count) { 0 } else { $c.Items.Count - 1 }

  $ok = New-Object System.Windows.Forms.Button
  $ok.Text = 'Add'; $ok.Size = (Sz 90 30)
  $ok.Location = (Pt 270 228)
  $d.Controls.Add($ok); $d.AcceptButton = $ok

  $no = New-Object System.Windows.Forms.Button
  $no.Text = "Don't add"; $no.Size = (Sz 90 30)
  $no.Location = (Pt 366 228); $no.DialogResult = 'Cancel'
  $d.Controls.Add($no); $d.CancelButton = $no

  $Script:Chosen = $null
  $ok.Add_Click({
    $i = $c.SelectedIndex
    if ($i -lt $recent.Count) { $Script:Chosen = $recent[$i] }
    elseif ($c.SelectedItem -eq $ChooseOther) {
      $o = New-Object System.Windows.Forms.OpenFileDialog
      $o.Title = 'Choose a citation library'; $o.Filter = 'Citation library (*.json)|*.json'
      if ($o.ShowDialog($d) -ne 'OK') { return }
      $txt = Read-TextFile $o.FileName
      if ([int](Invoke-Reader 'rsCount' @($txt)) -lt 0) {
        [void][System.Windows.Forms.MessageBox]::Show($d, 'That file is not a citation library. Choose a library file, or create a new library.', $AppName)
        return
      }
      $Script:Chosen = $o.FileName
    } else {
      $s = New-Object System.Windows.Forms.SaveFileDialog
      $s.Title = 'Create a new citation library: choose its folder and name'
      $s.Filter = 'Citation library (*.json)|*.json'
      $s.FileName = 'My project - citation library.json'
      $s.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
      $s.OverwritePrompt = $true
      if ($s.ShowDialog($d) -ne 'OK') { return }
      $name = Get-LibraryName $s.FileName
      Write-Library $s.FileName (Invoke-Reader 'rsNewLibrary' @($name))
      Add-Log ('Created library "' + $name + '" in ' + (Split-Path -Parent $s.FileName))
      $Script:Chosen = $s.FileName
    }
    $d.DialogResult = 'OK'; $d.Close()
  })
  $d.Add_Shown({ $d.Activate(); $d.BringToFront(); $t.SelectionStart = 0; $t.SelectionLength = 0; $d.ActiveControl = $ok })
  [System.Media.SystemSounds]::Asterisk.Play()
  [void]$d.ShowDialog($Form)
  $d.Dispose()
  return $Script:Chosen
}

# ---------------------------------------------------------------- handling one file
$Seen = @{}       # files already handled or declined while this window is open
$Script:Busy = $false

function Handle-File([string]$path, [bool]$manual) {
  $name = Split-Path -Leaf $path
  $text = Read-TextFile $path
  $p = Invoke-Reader 'rsParse' @($text) | ConvertFrom-Json
  if ($p.count -lt 1) {
    if ($manual -or $name -match '\.(nbib|ris|bib|enw)$') { Add-Log ("Not a citation file I can read: " + $name) }
    return
  }
  $lib = Ask-Library $name @($p.labels) ([int]$p.count)
  if (-not $lib) { Add-Log ("Not added: " + $name); return }

  $libText = Read-TextFile $lib
  $r = Invoke-Reader 'rsAddParsed' @($libText) | ConvertFrom-Json
  Write-Library $lib (Invoke-Reader 'rsLastLibrary' @())
  Set-RecentLibrary $lib
  $libName = Get-LibraryName $lib
  foreach ($x in @($r.labelsAdded)) { Add-Log ('Added to "' + $libName + '": ' + $x) }
  foreach ($x in @($r.labelsAlready)) { Add-Log ('Already in "' + $libName + '" (details merged): ' + $x) }
  try { [void](Move-ToRecords $path $lib); Add-Log ('Moved ' + $name + ' to ' + $RecordsFolderName) }
  catch { Add-Log ('Added, but could not move ' + $name + ': ' + $_.Exception.Message) }
}

function Safe-Handle([string]$path, [bool]$manual) {
  try { Handle-File $path $manual }
  catch { Add-Log ('Problem with ' + (Split-Path -Leaf $path) + ': ' + $_.Exception.Message) }
}

function Test-Finished([string]$path) {
  try { $fs = [IO.File]::Open($path, 'Open', 'Read', 'None'); $fs.Close(); return $true } catch { return $false }
}

function Get-CandidateFiles {
  if (-not (Test-Path -LiteralPath $WatchFolder)) { return @() }
  @(Get-ChildItem -LiteralPath $WatchFolder -File -ErrorAction SilentlyContinue |
    Where-Object { $Extensions -contains $_.Extension.ToLower() })
}

function Mark-ExistingAsSeen {
  $Seen.Clear()
  foreach ($f in Get-CandidateFiles) { $Seen[$f.FullName] = $true }
}

$Timer = New-Object System.Windows.Forms.Timer
$Timer.Interval = 500
$Script:ReaderChecked = $false
$Script:WaitTicks = 0
$Timer.Add_Tick({
  if (-not $Script:ReaderReady) {
    $Script:WaitTicks++
    if ($Script:WaitTicks -eq 30) { Add-Log 'The file reader has not started yet. If this stays, close and start RefSmith again.' }
    return
  }
  if (-not $Script:ReaderChecked) {
    $Script:ReaderChecked = $true
    $ok = 'failed'; try { $ok = Invoke-Reader 'rsSelfTest' @() } catch { }
    if ($ok -ne 'ok') { Add-Log 'The file reader is not working on this computer. Please tell whoever gave you RefSmith.'; $Timer.Stop(); return }
    Add-Log 'Ready.'
  }
  if ($Script:Busy) { return }
  $Script:Busy = $true
  try {
    foreach ($f in Get-CandidateFiles) {
      $k = $f.FullName
      if ($Seen.ContainsKey($k)) { continue }
      # finished = has content and no other program (the browser) is still writing it
      if ($f.Length -eq 0 -or -not (Test-Finished $k)) { continue }
      $Seen[$k] = $true
      Safe-Handle $k $false
    }
  } catch { Add-Log ('Problem: ' + $_.Exception.Message) }
  finally { $Script:Busy = $false }
})

$btnAddFiles.Add_Click({
  $o = New-Object System.Windows.Forms.OpenFileDialog
  $o.Title = 'Choose citation files to add'; $o.Multiselect = $true
  $o.Filter = 'Citation files|*.nbib;*.ris;*.bib;*.enw;*.xml;*.txt|All files|*.*'
  $o.InitialDirectory = $WatchFolder
  if ($o.ShowDialog($Form) -ne 'OK') { return }
  if (-not $Script:ReaderChecked) { [void][System.Windows.Forms.MessageBox]::Show($Form, 'RefSmith is still starting. Try again in a moment.', $AppName); return }
  $Script:Busy = $true
  try { foreach ($p in $o.FileNames) { $Seen[$p] = $true; Safe-Handle $p $true } } finally { $Script:Busy = $false }
})

$lnkFolder.Add_LinkClicked({
  $b = New-Object System.Windows.Forms.FolderBrowserDialog
  $b.Description = 'Choose the folder your browser saves downloads to'
  $b.SelectedPath = $WatchFolder
  if ($b.ShowDialog($Form) -ne 'OK') { return }
  $Script:WatchFolder = $b.SelectedPath; $lblFolder.Text = $b.SelectedPath
  $Settings.watch = $b.SelectedPath; Save-Settings
  Mark-ExistingAsSeen
  Add-Log ('Now watching ' + $b.SelectedPath)
})

$Form.Add_Load({ $Reader.DocumentText = $ReaderPage })
$Form.Add_Shown({
  Mark-ExistingAsSeen
  $rl = @(Get-RecentLibraries)
  Add-Log ('Started. ' + $(if ($rl.Count) { 'Last library: "' + (Get-LibraryName $rl[0]) + '".' } else { 'You will be asked which library to use.' }))
  $Timer.Start()
})
$Form.Add_FormClosed({ $Timer.Stop(); try { $Mutex.ReleaseMutex() } catch { } })

try { [void]$Form.ShowDialog() }
catch { Show-Error ("RefSmith stopped because of a problem:`r`n" + $_.Exception.Message) }
