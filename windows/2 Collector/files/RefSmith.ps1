# RefSmith for Windows
# While this window is open, it watches your Downloads folder. When a citation file arrives
# (.nbib, .ris, .bib, .enw, EndNote .xml, PubMed .txt) it asks which citation library to add it to
# (or adds it to the current library without asking, if you turn that on), and keeps a copy in a
# "CitationFiles" folder next to that library. PDFs of papers are recognised too (step 4): their
# reference is found from the DOI or title inside, and a copy is kept in a "Papers" folder.
# Close the window to stop. Nothing runs in the background after that.
# Uses only what comes with Windows: PowerShell 5.1, Windows Forms and the built-in browser engine
# (to run the Citation Panel's own file reader, parsers.js + refsmith-core.js).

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
try {
  Add-Type -Namespace RefSmith -Name Native -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern System.IntPtr LoadCursor(System.IntPtr hInstance, int name);
[System.Runtime.InteropServices.DllImport("shell32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appID);
'@
} catch { }
# A scrolling list that stays where it was scrolled when its window is clicked again
# (a normal one jumps to the control that has the focus, usually at the top).
try {
  Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
namespace RefSmith {
  public class StayList : System.Windows.Forms.FlowLayoutPanel {
    public bool AllowJump = false;
    protected override System.Drawing.Point ScrollToControl(System.Windows.Forms.Control c) {
      if (AllowJump) return base.ScrollToControl(c);
      return this.DisplayRectangle.Location;
    }
  }
}
'@
} catch { }
# The references list (Show / edit references): Windows draws the sort arrow in the sorted column's heading;
# the headings show a hand cursor and a tip, so it is clear they can be clicked to sort.
$SortListError = ''
try {
  Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
namespace RefSmith {
  // A list whose column headings show the sort arrow (drawn by Windows), a hand cursor and a tip.
  public class SortList : System.Windows.Forms.ListView {
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct HDITEM { public int mask; public int cxy; public System.IntPtr pszText; public System.IntPtr hbm; public int cchTextMax; public int fmt; public System.IntPtr lParam; public int iImage; public int iOrder; public uint type; public System.IntPtr pvFilter; public uint state; }
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern System.IntPtr SendMessage(System.IntPtr h, int msg, System.IntPtr w, System.IntPtr l);
    [System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint = "SendMessage")] static extern System.IntPtr SendItem(System.IntPtr h, int msg, System.IntPtr w, ref HDITEM l);
    const int LVM_GETHEADER = 0x101F, HDM_GETITEM = 0x120B, HDM_SETITEM = 0x120C, HDI_FORMAT = 4, HDF_SORTUP = 0x400, HDF_SORTDOWN = 0x200;
    public System.Windows.Forms.Cursor HeaderCursor;
    public string HeaderTip = "";
    System.Windows.Forms.ToolTip tip = new System.Windows.Forms.ToolTip();
    bool tipShown = false;
    Head head;
    class Head : System.Windows.Forms.NativeWindow {
      SortList owner;
      public Head(SortList o) { owner = o; }
      protected override void WndProc(ref System.Windows.Forms.Message m) {
        if (m.Msg == 0x20 && owner.HeaderCursor != null) { System.Windows.Forms.Cursor.Current = owner.HeaderCursor; m.Result = (System.IntPtr)1; return; }
        if (m.Msg == 0x200) owner.HeaderHover();
        if (m.Msg == 0x2A3) owner.HideTip();
        base.WndProc(ref m);
      }
    }
    System.IntPtr HeaderHandle() { return IsHandleCreated ? SendMessage(Handle, LVM_GETHEADER, System.IntPtr.Zero, System.IntPtr.Zero) : System.IntPtr.Zero; }
    protected override void OnHandleCreated(System.EventArgs e) {
      base.OnHandleCreated(e);
      System.IntPtr h = HeaderHandle();
      if (h != System.IntPtr.Zero) { head = new Head(this); head.AssignHandle(h); }
    }
    protected override void OnHandleDestroyed(System.EventArgs e) {
      if (head != null) { head.ReleaseHandle(); head = null; }
      base.OnHandleDestroyed(e);
    }
    void HeaderHover() {
      if (tipShown || HeaderTip == "") return;
      System.Drawing.Point p = PointToClient(System.Windows.Forms.Cursor.Position);
      tip.Show(HeaderTip, this, p.X + 12, p.Y + 22, 4000); tipShown = true;
    }
    public void HideTip() { if (tipShown) { tip.Hide(this); tipShown = false; } }
    protected override void OnMouseMove(System.Windows.Forms.MouseEventArgs e) { HideTip(); base.OnMouseMove(e); }
    protected override void OnMouseLeave(System.EventArgs e) { HideTip(); base.OnMouseLeave(e); }
    // column: the sorted column (-1: none); down: true for Z to A
    public void SetSortArrow(int column, bool down) {
      System.IntPtr h = HeaderHandle(); if (h == System.IntPtr.Zero) return;
      for (int i = 0; i < Columns.Count; i++) {
        HDITEM it = new HDITEM(); it.mask = HDI_FORMAT;
        SendItem(h, HDM_GETITEM, (System.IntPtr)i, ref it);
        it.fmt &= ~(HDF_SORTUP | HDF_SORTDOWN);
        if (i == column) it.fmt |= (down ? HDF_SORTDOWN : HDF_SORTUP);
        SendItem(h, HDM_SETITEM, (System.IntPtr)i, ref it);
      }
    }
  }
}
'@
} catch { $SortListError = $_.Exception.Message }
# Its own app name, so the taskbar shows RefSmith's icon rather than PowerShell's. Must come before any window.
try { [void][RefSmith.Native]::SetCurrentProcessExplicitAppUserModelID('RefSmith.Collector') } catch { }
$HandCursor = [System.Windows.Forms.Cursors]::Default
try { $h = [RefSmith.Native]::LoadCursor([IntPtr]::Zero, 32649); if ($h -ne [IntPtr]::Zero) { $HandCursor = New-Object System.Windows.Forms.Cursor($h) } } catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()

# Window layout is written for 100% scaling; Pt and Sz grow it to the screen's scaling.
$Scale = 1.0
try { $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $Scale = $g.DpiX / 96.0; $g.Dispose() } catch { }
# One pixel in the Word panel's CSS is this many screen pixels (edges and lines use it).
$Px = [Math]::Max(1, [int][Math]::Round($Scale))
function Pt([int]$x, [int]$y) { New-Object System.Drawing.Point([int]($x * $Scale), [int]($y * $Scale)) }
function Sz([int]$w, [int]$h) { New-Object System.Drawing.Size([int]($w * $Scale), [int]($h * $Scale)) }

$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppName = 'RefSmith'
$RecordsFolderName = 'CitationFiles'
$PapersFolderName = 'Papers'
$ProgressPreference = 'SilentlyContinue'   # web requests without a progress bar
$Extensions = @('.nbib', '.ris', '.bib', '.enw', '.xml', '.txt')
$Navy = [System.Drawing.Color]::FromArgb(18, 32, 56)
$Muted = [System.Drawing.Color]::FromArgb(91, 104, 125)

# A problem: in RefSmith's own message window once its look is loaded; before that (while starting) in Windows' box.
function Show-Error([string]$msg) {
  if (Get-Command Show-Message -ErrorAction SilentlyContinue) { [void](Show-Message @($msg, $AppName, 'OK', 'Error')) }
  else { [void][System.Windows.Forms.MessageBox]::Show($msg, $AppName, 'OK', 'Error') }
}

# ---------------------------------------------------------------- one copy only
$createdNew = $false
$Mutex = New-Object System.Threading.Mutex($true, 'Local\RefSmithWindow', [ref]$createdNew)
if (-not $createdNew) {
  [void][System.Windows.Forms.MessageBox]::Show("$AppName is already open. Look for its window on the taskbar, or its icon next to the clock.", $AppName)
  return
}

# ---------------------------------------------------------------- settings
$SettingsDir = Join-Path $env:APPDATA 'RefSmith'
$SettingsFile = Join-Path $SettingsDir 'settings.json'
$LogFile = Join-Path $SettingsDir 'activity.log'
# keep the recent libraries from before the rename (earlier names: CiteSmith, Citation Jedi)
$OldSettings = @('CiteSmith', 'CitationJedi') | ForEach-Object { Join-Path (Join-Path $env:APPDATA $_) 'settings.json' } |
  Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not (Test-Path -LiteralPath $SettingsFile) -and $OldSettings) {
  try { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null; Copy-Item -LiteralPath $OldSettings -Destination $SettingsFile } catch { }
}
# keepPdf: PDFs you add; keepDlPdf: downloaded PDFs ($null until set: then it follows keepPdf)
# dlCiteMode / dlPdfMode / addMode: 'auto' (Add without asking) or 'review' (Review before adding), for downloaded
# citation files, downloaded PDFs, and what you add; '' until set (then they follow the old "auto" choice)
$Settings = [pscustomobject]@{ recent = @(); watch = ''; auto = $false; pdfWatch = $true; keepPdf = $true; keepDlPdf = $null
  dlCiteMode = ''; dlPdfMode = ''; addMode = ''; activityHidden = $false }
try {
  if (Test-Path -LiteralPath $SettingsFile) {
    $s = Get-Content -LiteralPath $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($s.recent) { $Settings.recent = @($s.recent) }
    if ($s.watch) { $Settings.watch = [string]$s.watch }
    if ($s.auto) { $Settings.auto = [bool]$s.auto }
    if ($null -ne $s.pdfWatch) { $Settings.pdfWatch = [bool]$s.pdfWatch }
    if ($null -ne $s.keepPdf) { $Settings.keepPdf = [bool]$s.keepPdf }
    if ($null -ne $s.keepDlPdf) { $Settings.keepDlPdf = [bool]$s.keepDlPdf }
    if ($s.activityHidden) { $Settings.activityHidden = $true }
    foreach ($k in 'dlCiteMode', 'dlPdfMode', 'addMode') { if (@('auto', 'review') -contains [string]$s.$k) { $Settings.$k = [string]$s.$k } }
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

# Reading a long PDF runs more script than Internet Explorer's "a script is running slowly" limit allows: the limit
# (MaxScriptStatements, for this Windows user) is raised while RefSmith runs and put back when it closes.
$Script:StylesKey = 'HKCU:\Software\Microsoft\Internet Explorer\Styles'
$Script:OldMax = $null; $Script:HadMax = $false
try {
  if (-not (Test-Path $Script:StylesKey)) { New-Item -Path $Script:StylesKey -Force | Out-Null }
  $p = Get-ItemProperty -Path $Script:StylesKey -Name MaxScriptStatements -ErrorAction SilentlyContinue
  if ($p) { $Script:HadMax = $true; $Script:OldMax = $p.MaxScriptStatements }
  Set-ItemProperty -Path $Script:StylesKey -Name MaxScriptStatements -Value ([int]-1) -Type DWord
} catch { }
function Restore-ScriptLimit {
  try {
    if ($Script:HadMax) { Set-ItemProperty -Path $Script:StylesKey -Name MaxScriptStatements -Value $Script:OldMax -Type DWord }
    else { Remove-ItemProperty -Path $Script:StylesKey -Name MaxScriptStatements -ErrorAction SilentlyContinue }
  } catch { }
}

$Script:ReaderReady = $false
$Reader = New-Object System.Windows.Forms.WebBrowser
$Reader.ScriptErrorsSuppressed = $true
$Reader.Size = New-Object System.Drawing.Size(1, 1)        # must exist on screen to start; 1 pixel, out of sight
$Reader.Location = New-Object System.Drawing.Point(-10, -10)
$Reader.TabStop = $false
$Reader.Add_DocumentCompleted({ $Script:ReaderReady = $true })
try {
  $js = [IO.File]::ReadAllText((Join-Path $Here 'parsers.js')) + "`n;`n" + [IO.File]::ReadAllText((Join-Path $Here 'refsmith-core.js')) +
    "`n;`n" + [IO.File]::ReadAllText((Join-Path $Here 'refsmith-pdf.js'))
} catch {
  Show-Error "Some of RefSmith's files are missing (parsers.js, refsmith-core.js, refsmith-pdf.js). Unzip the whole folder again."
  return
}
$ReaderPage = "<!DOCTYPE html><html><head><meta http-equiv=""X-UA-Compatible"" content=""IE=edge""><meta charset=""utf-8""><script>" + $js + "</script></head><body></body></html>"

function Invoke-Reader([string]$fn, [object[]]$params) {
  $r = $Reader.Document.InvokeScript($fn, $params)
  if ($null -eq $r) { throw "The file reader did not answer ($fn)." }
  if (([string]$r).StartsWith('RSPDF-ERROR: ')) { throw ([string]$r).Substring(13) }   # the PDF reader's own error, as text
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

# Copies a file into a folder next to the library (CitationFiles or Papers), under a free name.
function Copy-NextToLibrary([string]$file, [string]$libraryPath, [string]$folderName, [string]$newName) {
  $dir = Join-Path (Split-Path -Parent $libraryPath) $folderName
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  if (-not $newName) { $newName = Split-Path -Leaf $file }
  $name = [IO.Path]::GetFileNameWithoutExtension($newName); $ext = [IO.Path]::GetExtension($newName)
  $target = Join-Path $dir ($name + $ext); $i = 2
  while (Test-Path -LiteralPath $target) { $target = Join-Path $dir ("$name ($i)$ext"); $i++ }
  Copy-Item -LiteralPath $file -Destination $target
  return $target
}

# A kept file's name from its reference: "Meyer 2001 - Targeting a genetically engineered" (first author, or for a
# book with editors only its first editor; then the year and the title up to its first : . or ?)
function Get-NameBase($info) {
  $who = (@($info.author, $info.year) | Where-Object { $_ }) -join ' '
  $short = ([string]$info.title -split '[:.?]')[0]
  return (Get-SafeFileName ($(if ($who) { $who + ' - ' } else { '' }) + $short))
}
# A citation file kept with the library, in CitationFiles: named after its reference when it holds one, else under
# its own name. -> its place ("CitationFiles/...")
function Save-CitationFile([string]$path, [string]$lib, $items) {
  $items = @($items | Where-Object { $_ })
  $newName = ''
  if ($items.Count -eq 1) { $newName = (Get-NameBase (ConvertFrom-Json (Invoke-Reader 'rsNameParts' @([string]$items[0])))) + [IO.Path]::GetExtension($path) }
  $target = Copy-NextToLibrary $path $lib $RecordsFolderName $newName
  return ($RecordsFolderName + '/' + (Split-Path -Leaf $target))
}

function Write-Library([string]$path, [string]$text) {
  $tmp = $path + '.saving'
  [IO.File]::WriteAllText($tmp, $text, $Utf8NoBom)
  if (Test-Path -LiteralPath $path) {
    try { [IO.File]::Replace($tmp, $path, $null) }
    catch { [IO.File]::Copy($tmp, $path, $true); Remove-Item -LiteralPath $tmp -Force }
  } else { [IO.File]::Move($tmp, $path) }
}

# ---------------------------------------------------------------- reading a PDF (no extra software)
# Windows has nothing built in that reads a PDF's text, so this looks inside the file itself:
# its details (title, author, subject), its XMP block, the Crossmark link and every DOI it holds,
# also inside the compressed parts, plus whatever plain text the first pages give up.
$Latin1 = [Text.Encoding]::GetEncoding(28591)

# Characters 128-158 differ from Latin-1: PDF details use PDFDocEncoding, page text usually Windows-1252.
$PdfDocChars = [string][char]0x2022 + [char]0x2020 + [char]0x2021 + [char]0x2026 + [char]0x2014 + [char]0x2013 + [char]0x0192 + [char]0x2044 +
  [char]0x2039 + [char]0x203A + [char]0x2212 + [char]0x2030 + [char]0x201E + [char]0x201C + [char]0x201D + [char]0x2018 + [char]0x2019 +
  [char]0x201A + [char]0x2122 + [char]0xFB01 + [char]0xFB02 + [char]0x0141 + [char]0x0152 + [char]0x0160 + [char]0x0178 + [char]0x017D +
  [char]0x0131 + [char]0x0142 + [char]0x0153 + [char]0x0161 + [char]0x017E
$Cp1252 = [Text.Encoding]::GetEncoding(1252)
function ConvertFrom-PdfString([string]$raw, [bool]$hex, [bool]$pageText = $false) {
  if ($hex) {
    $h = ($raw -replace '[^0-9A-Fa-f]', ''); if ($h.Length % 2) { $h += '0' }
    $b = New-Object byte[] ($h.Length / 2)
    for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($h.Substring(2 * $i, 2), 16) }
  } else {
    $out = New-Object System.Collections.Generic.List[byte]
    for ($i = 0; $i -lt $raw.Length; $i++) {
      $c = $raw[$i]
      if ($c -eq '\' -and $i + 1 -lt $raw.Length) {
        $i++; $n = $raw[$i]
        switch -CaseSensitive ($n) {
          'n' { $out.Add(10) } 'r' { $out.Add(13) } 't' { $out.Add(9) } 'b' { $out.Add(8) } 'f' { $out.Add(12) }
          default {
            if ($n -match '[0-7]') {
              $oct = [string]$n
              while ($oct.Length -lt 3 -and $i + 1 -lt $raw.Length -and $raw[$i + 1] -match '[0-7]') { $i++; $oct += $raw[$i] }
              $out.Add([byte]([Convert]::ToInt32($oct, 8) -band 255))
            } elseif ($n -eq "`r" -or $n -eq "`n") { } else { $out.Add([byte][char]$n) }
          }
        }
      } else { $out.Add([byte]([int][char]$c -band 255)) }
    }
    $b = $out.ToArray()
  }
  if ($b.Length -ge 2 -and $b[0] -eq 0xFE -and $b[1] -eq 0xFF) { return [Text.Encoding]::BigEndianUnicode.GetString($b, 2, $b.Length - 2) }
  if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { return [Text.Encoding]::UTF8.GetString($b, 3, $b.Length - 3) }
  if ($pageText) { return $Cp1252.GetString($b) }
  $t = $Latin1.GetString($b)
  if ($t -match '[\u0080-\u009E]') {
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $t.ToCharArray()) { $code = [int]$ch; if ($code -ge 0x80 -and $code -le 0x9E) { [void]$sb.Append($PdfDocChars[$code - 0x80]) } else { [void]$sb.Append($ch) } }
    $t = $sb.ToString()
  }
  return $t
}

function Get-PdfInfoValue([string]$all, [string]$key) {
  $m = [regex]::Match($all, '/' + $key + '\s*\(((?:\\.|[^\\)])*)\)', 'Singleline')
  if ($m.Success) { return (ConvertFrom-PdfString $m.Groups[1].Value $false) }
  $m = [regex]::Match($all, '/' + $key + '\s*<([0-9A-Fa-f\s]+)>')
  if ($m.Success) { return (ConvertFrom-PdfString $m.Groups[1].Value $true) }
  return ''
}

function ConvertFrom-Ascii85([byte[]]$data) {
  $out = New-Object System.Collections.Generic.List[byte]
  $group = New-Object int[] 5; $n = 0
  foreach ($c in $data) {
    if ($c -eq 126) { break }                                # ~> ends the data
    if ($c -le 32) { continue }
    if ($c -eq 122 -and $n -eq 0) { 0..3 | ForEach-Object { $out.Add(0) }; continue }   # z = four zero bytes
    $group[$n++] = $c - 33
    if ($n -eq 5) {
      [long]$v = 0; foreach ($g in $group) { $v = $v * 85 + $g }
      $out.Add([byte](($v -shr 24) -band 255)); $out.Add([byte](($v -shr 16) -band 255)); $out.Add([byte](($v -shr 8) -band 255)); $out.Add([byte]($v -band 255))
      $n = 0
    }
  }
  if ($n -gt 1) {
    for ($k = $n; $k -lt 5; $k++) { $group[$k] = 84 }
    [long]$v = 0; foreach ($g in $group) { $v = $v * 85 + $g }
    for ($k = 0; $k -lt $n - 1; $k++) { $out.Add([byte](($v -shr (24 - 8 * $k)) -band 255)) }
  }
  return ,$out.ToArray()
}

function Expand-PdfStreams([byte[]]$bytes, [string]$all) {
  # FlateDecode streams (page text, compressed object lists, XMP) inflated, as Latin-1 text
  $parts = New-Object System.Collections.Generic.List[string]
  $total = 0; $count = 0
  foreach ($m in [regex]::Matches($all, '>>\s*stream\r?\n')) {
    if ($count -ge 400 -or $total -gt 6MB) { break }
    # the stream's description: from the start of its object up to "stream"
    $objAt = $all.LastIndexOf(' obj', $m.Index)
    if ($objAt -lt 0 -or $m.Index - $objAt -gt 4000) { $objAt = [Math]::Max(0, $m.Index - 1500) }
    $dict = $all.Substring($objAt, $m.Index - $objAt)
    if ($dict -notmatch '/FlateDecode') { continue }
    if ($dict -match '/Subtype\s*/Image|/FontFile|/Length1\s|/Length2\s') { continue }
    $start = $m.Index + $m.Length
    $end = $all.IndexOf('endstream', $start)
    if ($end -lt 0) { continue }
    $len = $end - $start
    if ($len -lt 3 -or $len -gt 4MB) { continue }
    try {
      $data = New-Object byte[] ($len)
      [Array]::Copy($bytes, $start, $data, 0, $len)
      if ($dict -match '/ASCII85Decode') { $data = ConvertFrom-Ascii85 $data }
      $ms = New-Object System.IO.MemoryStream(@(,$data))
      [void]$ms.ReadByte(); [void]$ms.ReadByte()                # the 2-byte zlib header
      $ds = New-Object System.IO.Compression.DeflateStream($ms, [System.IO.Compression.CompressionMode]::Decompress)
      $outMs = New-Object System.IO.MemoryStream
      $buf = New-Object byte[] 65536
      while (($n = $ds.Read($buf, 0, $buf.Length)) -gt 0) { $outMs.Write($buf, 0, $n); if ($outMs.Length -gt 4MB) { break } }
      $ds.Dispose()
      $t = $Latin1.GetString($outMs.ToArray()); $parts.Add($t); $total += $t.Length; $count++
      if ($Script:PumpUi -and ($count % 20) -eq 0) { & $Script:PumpUi }
    } catch { }
  }
  return ,$parts
}

function Get-PdfPageText([string]$content) {
  # the readable strings of a page's drawing commands. Spaces and line breaks come from where each piece
  # is placed: a move along the same line is a space, a move to another line is a line break.
  # (a page's text can run on into the next piece of its content, without a new BT: those pieces count too)
  if ($content -notmatch '[)\]>]\s*T[Jj]\b') { return '' }
  $sb = New-Object System.Text.StringBuilder
  $lastY = $null
  $pattern = '\(((?:\\.|[^\\)])*)\)|<([0-9A-Fa-f\s]+)>|(-?\d*\.?\d+)\s+(-?\d*\.?\d+)\s+(Td|TD)\b|(-?\d*\.?\d+)\s+(-?\d*\.?\d+)\s+Tm\b|(T\*|'')|(-?\d{3,}(?:\.\d+)?)\s'
  foreach ($m in [regex]::Matches($content, $pattern, 'Singleline')) {
    if ($m.Groups[1].Success) {
      $raw = $m.Groups[1].Value
      if ($raw.IndexOf('\') -lt 0) { [void]$sb.Append($raw) } else { [void]$sb.Append((ConvertFrom-PdfString $raw $false $true)) }
    }
    elseif ($m.Groups[5].Success) {
      if ([Math]::Abs([double]$m.Groups[4].Value) -lt 0.5) { [void]$sb.Append(' ') } else { [void]$sb.Append("`n"); $lastY = $null }
    }
    elseif ($m.Groups[7].Success) {
      $y = [double]$m.Groups[7].Value
      if ($null -ne $lastY -and [Math]::Abs($y - $lastY) -lt 0.5) { [void]$sb.Append(' ') } else { [void]$sb.Append("`n") }
      $lastY = $y
    }
    elseif ($m.Groups[8].Success) { [void]$sb.Append("`n"); $lastY = $null }
    elseif ($m.Groups[9].Success) { if ([double]$m.Groups[9].Value -lt -180) { [void]$sb.Append(' ') } }
    if ($sb.Length -gt 60000) { break }
  }
  return ($sb.ToString() -replace ' {2,}', ' ')
}

# -> @{ meta = (JSON for rsPdfClues); text = ... }
function Read-PdfInside([string]$path) {
  $fi = Get-Item -LiteralPath $path
  if ($fi.Length -gt 60MB) {
    $fs = [IO.File]::OpenRead($path); $bytes = New-Object byte[] (12MB)
    [void]$fs.Read($bytes, 0, $bytes.Length); $fs.Close()
  } else { $bytes = [IO.File]::ReadAllBytes($path) }
  $all = $Latin1.GetString($bytes)
  $inflated = Expand-PdfStreams $bytes $all
  $everything = $all + "`n" + ($inflated -join "`n")

  $meta = [ordered]@{
    title = Get-PdfInfoValue $everything 'Title'; author = Get-PdfInfoValue $everything 'Author'
    subject = Get-PdfInfoValue $everything 'Subject'; keywords = Get-PdfInfoValue $everything 'Keywords'
    doi = ''; markDoi = ''; dois = @(); file = (Split-Path -Leaf $path)
  }
  $d = Get-PdfInfoValue $everything 'doi'; if (-not $d) { $d = Get-PdfInfoValue $everything 'DOI' }
  # XMP: prism:doi, pdfx:doi, dc:identifier, dc:title
  foreach ($pat in '<prism:doi>\s*([^<]+)<', '<pdfx:doi>\s*([^<]+)<', 'prism:doi="([^"]+)"', 'pdfx:doi="([^"]+)"', '<dc:identifier>\s*(?:<rdf:\w+>\s*<rdf:li[^>]*>)?\s*(?:doi:)?\s*(10\.[^<\s]+)') {
    if ($d) { break }
    $m = [regex]::Match($everything, $pat, 'Singleline'); if ($m.Success) { $d = $m.Groups[1].Value.Trim() }
  }
  $meta.doi = $d
  if (-not $meta.title) {
    $m = [regex]::Match($everything, '<dc:title>\s*<rdf:Alt>\s*<rdf:li[^>]*>([^<]+)</rdf:li>', 'Singleline')
    if ($m.Success) { $meta.title = [System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value.Trim()) }
  }
  $m = [regex]::Match($everything, 'crossmark[^\s)>"]*?doi=(10\.[^&\s)>"]+)', 'IgnoreCase')
  if ($m.Success) { $meta.markDoi = [Uri]::UnescapeDataString($m.Groups[1].Value) }
  # (brackets inside a DOI are kept: in the PDF's inside they are written \( \) )
  $meta.dois = @([regex]::Matches(($everything -replace '%2F', '/'), '\b10\.\d{4,9}/(?:[^\s"<>\[\]{}()\\]|\\[()])+') | Select-Object -First 300 | ForEach-Object { $_.Value })

  $text = ''
  $reliable = ($meta.doi -match '10\.\d{4,9}/\S{4,}') -or ($meta.markDoi -match '10\.\d{4,9}/\S{4,}') -or (([string]$meta.subject + ' ' + [string]$meta.keywords) -match '10\.\d{4,9}/\S{4,}')
  if (-not $reliable) {
    # no DOI in the details: the page text has the title, and often the DOI. The first page is usually stored
    # at the start or at the end of the file, so the text is read from both ends inwards.
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($part in $inflated) { if ($part.IndexOf('BT') -ge 0 -or $part -match '[)\]>]\s*T[Jj]\b') { $parts.Add($part) } }
    $lo = 0; $hi = $parts.Count - 1; $fromStart = $true
    while ($lo -le $hi -and $text.Length -lt 60000) {
      if ($fromStart) { $part = $parts[$lo]; $lo++ } else { $part = $parts[$hi]; $hi-- }
      $fromStart = -not $fromStart
      $t = Get-PdfPageText $part; if ($t) { $text += $t + "`n" }
      if ($Script:PumpUi) { & $Script:PumpUi }
    }
  }
  return @{ meta = (ConvertTo-Json -InputObject $meta -Compress -Depth 3); text = $text }
}

# ---------------------------------------------------------------- the internet (PubMed, Crossref)
# Free services limit how quickly one computer may ask (Crossref answers 429 "too many requests"):
# requests are spaced out, and a refused or failed one is asked again after a pause.
$Script:NextWebAt = [DateTime]::MinValue
function Wait-Briefly([int]$ms) {
  $until = (Get-Date).AddMilliseconds($ms)
  while ((Get-Date) -lt $until) { Start-Sleep -Milliseconds 50; if ($Script:PumpUi) { & $Script:PumpUi } }
}
$Script:WebCache = @{}; $Script:WebGap = 350
function Get-WebText([string]$url) {
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
  # the same address asked again (the same DOI in two PDFs): the answer is remembered, a "not found" too
  if ($Script:WebCache.ContainsKey($url)) { $hit = $Script:WebCache[$url]; if ($null -eq $hit) { throw "not found: $url" }; return $hit }
  if ($Script:WebCache.Count -gt 500) { $Script:WebCache.Clear() }
  for ($try = 0; ; $try++) {
    $gap = ($Script:NextWebAt - (Get-Date)).TotalMilliseconds
    if ($gap -gt 0) { Wait-Briefly ([int]$gap) }
    try {
      $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 25 -UserAgent 'RefSmith citation collector'
      $Script:NextWebAt = (Get-Date).AddMilliseconds($Script:WebGap)
      $body = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())    # as UTF-8, whatever the server says
      $Script:WebCache[$url] = $body
      return $body
    } catch {
      $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch { }
      if ($code -eq 429) { $Script:WebGap = [Math]::Min(1200, $Script:WebGap + 250) }   # asked too fast: slower from now on
      $Script:NextWebAt = (Get-Date).AddMilliseconds($Script:WebGap)
      if ($code -eq 404 -or $code -eq 400) { $Script:WebCache[$url] = $null; throw }   # not there: no point asking again
      if ($try -ge 3) { throw }
      Wait-Briefly $(if ($code -eq 429) { 1100 * ($try + 1) } else { 2000 * ($try + 1) })   # wait, then again
    }
  }
}
function ConvertTo-UrlDoi([string]$doi) { return ([Uri]::EscapeDataString($doi) -replace '%2F', '/') }

function New-Label([string]$text, $pt, $size) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.Location = $pt
  if ($size) { $l.Size = $size; $l.AutoEllipsis = $true } else { $l.AutoSize = $true }
  return $l
}

function New-Button([string]$text, $pt, [int]$w) { New-Btn $text $pt $w 'normal' }

# ---------------------------------------------------------------- choosing or making a library
# Both return the library's path, or $null if cancelled.
function Choose-ExistingLibrary($owner) {
  $o = New-Object System.Windows.Forms.OpenFileDialog
  $o.Title = 'Choose a citation library'; $o.Filter = 'Citation library (*.json)|*.json'
  if ($o.ShowDialog($owner) -ne 'OK') { return $null }
  $txt = Read-TextFile $o.FileName
  if ([int](Invoke-Reader 'rsCount' @($txt)) -lt 0) {
    [void](Show-Message @($owner, 'That file is not a citation library. Choose a library file, or create a new library.', $AppName))
    return $null
  }
  Add-Log ('Library: "' + (Get-LibraryName $o.FileName) + '"')
  return $o.FileName
}

# New library: RefSmith's own window (name and folder); the file is "<name> - citation library.json" in that folder.
function Create-NewLibrary($owner) {
  $d = New-Object System.Windows.Forms.Form
  $d.Text = 'RefSmith - new library'; $d.Font = $Font; $d.AutoScaleMode = 'None'; $d.BackColor = [System.Drawing.Color]::White
  $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
  $d.StartPosition = 'CenterParent'; $d.ShowInTaskbar = $false; $d.ClientSize = (Sz 460 248)
  if ($Form.Icon) { $d.Icon = $Form.Icon }
  $band = New-HeadBand $d 'New library' '' ''
  $y = $band.height + 14
  $l1 = New-Label 'Name' (Pt 16 $y) $null; $l1.ForeColor = $Muted; $d.Controls.Add($l1)
  $tName = New-Object System.Windows.Forms.TextBox; $tName.Location = (Pt 16 ($y + 18)); $tName.Size = (Sz 428 24); $tName.Text = 'My project'
  $d.Controls.Add($tName)
  $l2 = New-Label 'Folder' (Pt 16 ($y + 52)) $null; $l2.ForeColor = $Muted; $d.Controls.Add($l2)
  $tDir = New-Object System.Windows.Forms.TextBox; $tDir.Location = (Pt 16 ($y + 70)); $tDir.Size = (Sz 336 24)
  $tDir.Text = [Environment]::GetFolderPath('MyDocuments'); $d.Controls.Add($tDir)
  $bDir = New-Btn 'Choose...' (Pt 360 ($y + 67)) 84 'normal'; $d.Controls.Add($bDir)
  $note = New-Label '' (Pt 16 ($y + 104)) (Sz 428 34); $note.ForeColor = $Muted; $note.AutoEllipsis = $false; $d.Controls.Add($note)
  $setNote = { $note.Text = 'Creates "' + $tName.Text.Trim() + ' - citation library.json" in that folder. Papers and CitationFiles are made next to it when needed.' }
  & $setNote; $tName.Add_TextChanged($setNote)
  $bDir.Add_Click({
    $fb = New-Object System.Windows.Forms.FolderBrowserDialog
    $fb.Description = 'Choose the folder for the new library'; $fb.SelectedPath = $tDir.Text
    if ($fb.ShowDialog($d) -eq 'OK') { $tDir.Text = $fb.SelectedPath }
  })
  $foot = New-Object System.Windows.Forms.Panel
  $foot.BackColor = Rgb 244 244 244; $foot.Location = New-Object System.Drawing.Point(0, ($d.ClientSize.Height - [int](50 * $Scale))); $foot.Size = (Sz 460 50)
  $foot.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
  $d.Controls.Add($foot)
  $no = New-Btn 'Cancel' (Pt 264 10) 84 'normal'; $no.DialogResult = 'Cancel'; $foot.Controls.Add($no); $d.CancelButton = $no
  $ok = New-Btn 'Create' (Pt 360 10) 84 'gold'; $foot.Controls.Add($ok); $d.AcceptButton = $ok
  $Script:NewLibPath = $null
  $ok.Add_Click({
    $name = $tName.Text.Trim(); $dir = $tDir.Text.Trim()
    if (-not $name) { [void](Show-Message @($d, 'Type a name for the library.', $AppName)); return }
    if ($name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { [void](Show-Message @($d, 'A name cannot contain any of these: \ / : * ? " < > |', $AppName)); return }
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) { [void](Show-Message @($d, 'That folder does not exist. Choose a folder.', $AppName)); return }
    $file = Join-Path $dir ($name + ' - citation library.json')
    if (Test-Path -LiteralPath $file) {
      $a = Show-Message @($d, ('A library named "' + $name + '" is already in that folder. Replace it with a new, empty one?'), $AppName, 'YesNo', 'Warning', 'Button2')
      if ($a -ne 'Yes') { return }
    }
    $Script:NewLibPath = $file; $d.DialogResult = 'OK'; $d.Close()
  })
  $d.Add_Shown({ $tName.SelectAll(); $tName.Focus() })
  $r = $d.ShowDialog($owner); $d.Dispose()
  if ($r -ne 'OK' -or -not $Script:NewLibPath) { return $null }
  $path = $Script:NewLibPath; $name = Get-LibraryName $path
  Write-Library $path (Invoke-Reader 'rsNewLibrary' @($name))
  Add-Log ('Created library "' + $name + '" in ' + (Split-Path -Parent $path))
  return $path
}

$ChooseOther = 'Choose another library...'
$CreateNew = 'Create a new library...'

# ---------------------------------------------------------------- main window
# Colours and look of the RefSmith panel in Word: navy header with a gold line, white cards.
function Rgb([int]$r, [int]$g, [int]$b) { [System.Drawing.Color]::FromArgb($r, $g, $b) }
$Gold = Rgb 229 190 89; $Page = Rgb 244 246 250; $Line = Rgb 215 223 236; $Ink = Rgb 15 23 42
# Sizes from panel.css (px x 0.75 = points): text 12.5px, small text 11px, buttons 11.5px semibold, title 15px bold
$Font = New-Object System.Drawing.Font('Segoe UI', 9.4)
$Bold = New-Object System.Drawing.Font('Segoe UI', 9.4, [System.Drawing.FontStyle]::Bold)
$Small = New-Object System.Drawing.Font('Segoe UI', 8.25)
$Form = New-Object System.Windows.Forms.Form
$Form.Text = $AppName
$Form.AutoScaleMode = 'None'     # sizes are already scaled by Pt/Sz
$Form.Font = $Font; $Form.BackColor = $Page; $Form.ForeColor = $Ink
$Form.ClientSize = (Sz 640 640)
$Form.MinimumSize = (Sz 640 620)
$Form.StartPosition = 'CenterScreen'
$IconPath = Join-Path $Here 'refsmith.ico'
try { $Form.Icon = New-Object System.Drawing.Icon($IconPath, (Sz 32 32)) } catch { }
$Form.Controls.Add($Reader)

# ONE THEME for every RefSmith window (the same in the Word panel): buttons, bar items and tabs are rounded;
# hover = light grey with a 3 px gold line along the bottom; click = a darker grey; an open tab = pale gold + gold line.
# Kinds: normal (white, edge), primary (navy, gold text), gold (gold, navy text), danger (pale red),
#        cmd (a bar item: no edge, the bar's colour at rest), cmdDanger (a red bar item), tab (a bar item that can be open).
$BtnFont = New-Object System.Drawing.Font('Segoe UI Semibold', 8.6)
$TabOpenFont = New-Object System.Drawing.Font('Segoe UI', 8.6, [System.Drawing.FontStyle]::Bold)
$HoverGrey = Rgb 241 241 241; $DownGrey = Rgb 228 228 228; $OpenGold = Rgb 254 243 199; $Red = Rgb 185 28 28
# Bar icons: Windows' own icon font (Windows 10 and 11); without it the items show their words only.
$IconFont = New-Object System.Drawing.Font('Segoe MDL2 Assets', 10)
if ($IconFont.Name -ne 'Segoe MDL2 Assets') { $IconFont = $null }
$Icons = @{ edit = [char]0xE70F; attach = [char]0xE723; doc = [char]0xE8A5; add = [char]0xE710; page = [char]0xE7C3; delete = [char]0xE74D
  find = [char]0xE721; copy = [char]0xE8C8; library = [char]0xE8F1; monitor = [char]0xE890; refs = [char]0xE8FD; about = [char]0xE946 }
$BtnColors = @{
  normal  = @{ bg = [System.Drawing.Color]::White; hover = $HoverGrey; down = $DownGrey; fg = $Ink; line = $Line }
  cmd       = @{ bg = $null; hover = $HoverGrey; down = $DownGrey; fg = $Navy; line = $null }
  cmdDanger = @{ bg = $null; hover = $HoverGrey; down = $DownGrey; fg = $Red; line = $null }
  tab       = @{ bg = $null; hover = $HoverGrey; down = $DownGrey; fg = $Navy; line = $null }
  primary = @{ bg = $Navy; hover = (Rgb 29 50 87); down = (Rgb 29 50 87); fg = $Gold; line = $Navy }
  gold    = @{ bg = $Gold; hover = (Rgb 236 201 111); down = (Rgb 217 173 69); fg = $Navy; line = $Gold }
  slate   = @{ bg = (Rgb 230 236 245); hover = (Rgb 218 226 238); down = (Rgb 205 215 231); fg = (Rgb 29 50 87); line = (Rgb 230 236 245) }
  danger  = @{ bg = (Rgb 254 242 242); hover = (Rgb 241 230 230); down = (Rgb 230 236 245); fg = (Rgb 185 28 28); line = (Rgb 254 202 202) }
}
function Blend($c, $toward, [double]$t) {
  [System.Drawing.Color]::FromArgb([int]($c.R + ($toward.R - $c.R) * $t), [int]($c.G + ($toward.G - $c.G) * $t), [int]($c.B + ($toward.B - $c.B) * $t))
}
$PaintBtn = {
  param($s, $e)
  $st = $s.Tag; $pal = $BtnColors[$st.kind]; $g = $e.Graphics
  $g.Clear($s.Parent.BackColor)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $flat = ($null -eq $pal.line)                       # a bar item: no edge
  $rest = if ($null -ne $pal.bg) { $pal.bg } elseif ($st.open) { $OpenGold } else { $s.Parent.BackColor }
  $bg = if (-not $s.Enabled) { $rest } elseif ($st.down) { $pal.down } elseif ($st.open) { $OpenGold } elseif ($st.hover) { $pal.hover } else { $rest }
  $fg = $pal.fg; $ln = $pal.line
  if (-not $s.Enabled) { $bg = Blend $bg $s.Parent.BackColor 0.55; $fg = Blend $fg $s.Parent.BackColor 0.55; if (-not $flat) { $ln = Blend $ln $s.Parent.BackColor 0.55 } }
  $w = $s.Width; $h = $s.Height
  $path = Get-RoundPath $w $h (6 * $Scale) ($Px / 2.0)
  $br = New-Object System.Drawing.SolidBrush($bg); $g.FillPath($br, $path); $br.Dispose()
  if ($s.Enabled -and ($st.open -or ($st.hover -and -not $st.down)) -and $st.kind -ne 'primary' -and $st.kind -ne 'gold') {
    # the gold line as the Word panel draws it (inset 0 -3px 0 gold): the rounded shape minus the same shape moved up
    # 3 px, so the line bends up around the bottom corners
    $up = Get-RoundPath $w $h (6 * $Scale) ($Px / 2.0)
    $mx = New-Object System.Drawing.Drawing2D.Matrix; $mx.Translate(0, [single](-3 * $Scale)); $up.Transform($mx); $mx.Dispose()
    $rg = New-Object System.Drawing.Region($path); $rg.Exclude($up)
    $gb = New-Object System.Drawing.SolidBrush($Gold); $g.FillRegion($gb, $rg); $gb.Dispose(); $rg.Dispose(); $up.Dispose()
  }
  if (-not $flat) {
    $edge = if ($s.Focused -and $s.Enabled -and $st.kind -eq 'normal') { $Gold } else { $ln }
    $pen = New-Object System.Drawing.Pen($edge, [single]$Px); $g.DrawPath($pen, $path); $pen.Dispose()
  }
  $path.Dispose()
  if ($st.icon) {
    # a bar item: its icon, then its words, from the left
    $font = if ($st.open) { $TabOpenFont } else { $BtnFont }; $x = [int](10 * $Scale)
    if ($IconFont) {
      $ir = New-Object System.Drawing.Rectangle($x, 0, [int](18 * $Scale), $h)
      [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$st.icon, $IconFont, $ir, $fg, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, NoPadding')
      $x += [int](24 * $Scale)
    }
    [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $font, (New-Object System.Drawing.Rectangle($x, 0, ($w - $x), $h)), $fg, [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine')
    return
  }
  if ($st.sub) {
    # a tile: its name, and under it what it takes ("type or paste")
    $half = [int]($h / 2); $mut = if ($s.Enabled) { $Muted } else { Blend $Muted $s.Parent.BackColor 0.55 }
    $top = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, Bottom, EndEllipsis, SingleLine'
    $low = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, Top, EndEllipsis, SingleLine'
    [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $BtnFont, (New-Object System.Drawing.Rectangle(0, 0, $w, ($half + [int](1 * $Scale)))), $Navy, $top)
    [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$st.sub, $Small, (New-Object System.Drawing.Rectangle(0, ($half + [int](2 * $Scale)), $w, $half)), $mut, $low)
    return
  }
  if ($s.Text.Contains("`n")) {
    # two lines ("Delete`nselected"): measured, then centred
    $ml = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, WordBreak'
    $sz = [System.Windows.Forms.TextRenderer]::MeasureText($g, $s.Text, $BtnFont, (New-Object System.Drawing.Size($w, $h)), $ml)
    [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $BtnFont, (New-Object System.Drawing.Rectangle(0, [int](($h - $sz.Height) / 2), $w, $sz.Height)), $fg, $ml)
    return
  }
  $flags = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, EndEllipsis, SingleLine'
  [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $BtnFont, (New-Object System.Drawing.Rectangle(0, 0, $s.Width, $s.Height)), $fg, $flags)
}
function New-Tile([string]$title, [string]$sub, $pt, [int]$w) {
  $b = New-Btn $title $pt $w 'normal'; $b.Size = (Sz $w 46); $b.Tag.sub = $sub
  return $b
}
function New-Btn([string]$text, $pt, [int]$w, [string]$kind) {
  if (-not $kind) { $kind = 'normal' }
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.Location = $pt; $b.Size = (Sz $w 30); $b.Cursor = $HandCursor
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.UseVisualStyleBackColor = $false
  $b.Tag = @{ kind = $kind; hover = $false; down = $false }
  $b.Add_Paint($PaintBtn)
  $b.Add_MouseEnter({ $this.Tag.hover = $true; $this.Invalidate() })
  $b.Add_MouseLeave({ $this.Tag.hover = $false; $this.Tag.down = $false; $this.Invalidate() })
  $b.Add_MouseDown({ $this.Tag.down = $true; $this.Invalidate() })
  $b.Add_MouseUp({ $this.Tag.down = $false; $this.Invalidate() })
  $b.Add_EnabledChanged({ $this.Invalidate() })
  $b.Add_GotFocus({ $this.Invalidate() }); $b.Add_LostFocus({ $this.Invalidate() })
  return $b
}
# A bar item (command or tab): icon (a key of $Icons) and words; as wide as its words.
function New-BarItem([string]$text, [string]$icon, [string]$kind = 'cmd') {
  $b = New-Btn $text (Pt 0 0) 60 $kind
  $b.Tag.icon = $(if ($icon) { [string]$Icons[$icon] } else { ' ' }); $b.Tag.open = $false
  $font = if ($kind -eq 'tab') { $TabOpenFont } else { $BtnFont }
  $w = [System.Windows.Forms.TextRenderer]::MeasureText($text, $font).Width + [int](22 * $Scale) + $(if ($IconFont -and $icon) { [int](24 * $Scale) } else { 0 })
  $b.Size = New-Object System.Drawing.Size($w, [int](30 * $Scale))
  return $b
}
# A white bar across a window (commands, or tabs), with a line under it. Items go in with Add-BarItem.
function New-Bar($parent, [int]$y) {
  $p = New-Object System.Windows.Forms.Panel
  # the same space above and below each item (4 units); the line under the bar comes after that space
  $p.Location = (Pt 0 $y); $p.Size = New-Object System.Drawing.Size($parent.ClientSize.Width, (2 * [int](4 * $Scale) + [int](30 * $Scale) + $Px))
  $p.BackColor = [System.Drawing.Color]::White; $p.Anchor = 'Top, Left, Right'
  $p.Tag = @{ x = [int](8 * $Scale); rx = $p.Width - [int](8 * $Scale) }
  $p.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawLine($pen, 0, $s.Height - $Px, $s.Width, $s.Height - $Px); $pen.Dispose() })
  $parent.Controls.Add($p)
  return $p
}
function Add-BarItem($bar, $item, [switch]$Right) {
  $y = [int](4 * $Scale)
  if ($Right) { $bar.Tag.rx -= $item.Width; $item.Location = New-Object System.Drawing.Point($bar.Tag.rx, $y); $item.Anchor = 'Top, Right'; $bar.Tag.rx -= [int](4 * $Scale) }
  else { $item.Location = New-Object System.Drawing.Point($bar.Tag.x, $y); $bar.Tag.x += $item.Width + [int](4 * $Scale) }
  $bar.Controls.Add($item)
}
# The navy band at the top of a window, with the gold line under it: title, a lighter note after it, a note on the right.
# -> @{ height (in 100% units); note; right } (labels, to change their text)
function New-HeadBand($parent, [string]$title, [string]$note, [string]$right) {
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = (Pt 0 0); $p.Size = New-Object System.Drawing.Size($parent.ClientSize.Width, [int](40 * $Scale)); $p.Anchor = 'Top, Left, Right'
  $p.Add_Paint({ param($s, $e)
    if ($s.Width -lt 2 -or $s.Height -lt 2) { return }
    $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($s.ClientRectangle, $Navy, $Navy2, [single]45, $true)
    $e.Graphics.FillRectangle($gb, $s.ClientRectangle); $gb.Dispose()
  })
  $p.Add_Resize({ $this.Invalidate() })
  $t = New-Label $title (Pt 12 10) $null
  $t.Font = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold); $t.ForeColor = [System.Drawing.Color]::White; $t.BackColor = [System.Drawing.Color]::Transparent
  $p.Controls.Add($t)
  $tw = [System.Windows.Forms.TextRenderer]::MeasureText($title, $t.Font).Width
  $n = New-Label $note (New-Object System.Drawing.Point(($t.Left + $tw + [int](2 * $Scale)), [int](13 * $Scale))) $null
  $n.ForeColor = Rgb 219 234 254; $n.BackColor = [System.Drawing.Color]::Transparent
  $p.Controls.Add($n)
  $r = New-Label $right (Pt 0 13) (Sz 300 18)
  $r.Location = New-Object System.Drawing.Point(($p.Width - $r.Width - [int](12 * $Scale)), [int](12 * $Scale))
  $r.TextAlign = 'TopRight'; $r.Anchor = 'Top, Right'; $r.ForeColor = Rgb 219 234 254; $r.BackColor = [System.Drawing.Color]::Transparent
  $p.Controls.Add($r)
  $parent.Controls.Add($p)
  $gl = New-Object System.Windows.Forms.Panel
  $gl.Location = (Pt 0 40); $gl.Size = New-Object System.Drawing.Size($parent.ClientSize.Width, [int](2 * $Scale)); $gl.BackColor = $Gold; $gl.Anchor = 'Top, Left, Right'
  $parent.Controls.Add($gl)
  return @{ height = 42; note = $n; right = $r }
}
# Menus in the theme (as the Word panel's): white, no picture margin; hover = light grey with a 3 px gold bar on the left.
# Each item is painted over after Windows draws it, so the look is the same however Windows would draw a menu.
$PaintMenuItem = {
  param($s, $e)
  $g = $e.Graphics; $w = $s.Width; $h = $s.Height
  $bg = if ($s.Selected -and $s.Enabled) { Rgb 244 244 244 } else { [System.Drawing.Color]::White }
  $br = New-Object System.Drawing.SolidBrush($bg); $g.FillRectangle($br, 0, 0, $w, $h); $br.Dispose()
  if ($s.Selected -and $s.Enabled) { $gb = New-Object System.Drawing.SolidBrush($Gold); $g.FillRectangle($gb, 0, 0, [int](3 * $Scale), $h); $gb.Dispose() }
  $fg = if ($s.Enabled) { $Ink } else { $Muted }
  $text = $s.Text; if ($s.DropDownItems.Count) { $text += '  ' + [char]0x25B8 }
  [System.Windows.Forms.TextRenderer]::DrawText($g, $text, $s.Font, (New-Object System.Drawing.Rectangle([int](12 * $Scale), 0, ($w - [int](16 * $Scale)), $h)), $fg, [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, EndEllipsis')
}
function Set-MenuTheme($m) {
  $m.ShowImageMargin = $false; $m.ShowCheckMargin = $false
  $m.BackColor = [System.Drawing.Color]::White; $m.Font = $Font
  foreach ($it in $m.Items) {
    if ($it -is [System.Windows.Forms.ToolStripMenuItem]) {
      $it.Padding = New-Object System.Windows.Forms.Padding([int](8 * $Scale), [int](4 * $Scale), [int](8 * $Scale), [int](4 * $Scale))
      $it.Add_Paint($PaintMenuItem)
    }
  }
}
# RefSmith's message window, in place of Windows' message box (same words, same answers):
# Show-Message @([owner,] text, title, buttons 'OK' or 'YesNo', icon, 'Button2' when No is the default)
# -> 'OK', 'Yes' or 'No'. Yes is red when the icon is 'Warning' (an action that can't be undone).
function Show-Message([object[]]$a) {
  $owner = $null
  # (by position, not through a pipeline: a pipeline would drop an owner that is $null and lose the text)
  if (-not ($a[0] -is [string])) { $owner = $a[0]; $a = $(if ($a.Count -gt 1) { @($a[1..($a.Count - 1)]) } else { @('') }) }
  $text = [string]$a[0]; $title = $(if ($a.Count -gt 1 -and $a[1]) { [string]$a[1] } else { $AppName })
  $buttons = $(if ($a.Count -gt 2 -and $a[2]) { [string]$a[2] } else { 'OK' }); $icon = $(if ($a.Count -gt 3) { [string]$a[3] } else { '' })
  $noFirst = ($a.Count -gt 4 -and [string]$a[4] -eq 'Button2')
  $d = New-Object System.Windows.Forms.Form
  $d.Text = $title; $d.Font = $Font; $d.AutoScaleMode = 'None'; $d.BackColor = [System.Drawing.Color]::White
  $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
  $d.StartPosition = $(if ($owner) { 'CenterParent' } else { 'CenterScreen' }); $d.ShowInTaskbar = -not $owner; $d.TopMost = -not $owner
  if ($Form -and $Form.Icon) { $d.Icon = $Form.Icon }
  $w = 460; $d.ClientSize = (Sz $w 200)
  $band = New-HeadBand $d $title '' ''
  $tw = [int](($w - 32) * $Scale)
  $th = [System.Windows.Forms.TextRenderer]::MeasureText($text, $Font, (New-Object System.Drawing.Size($tw, 0)), [System.Windows.Forms.TextFormatFlags]'WordBreak').Height
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.UseMnemonic = $false; $l.Location = (Pt 16 ($band.height + 16)); $l.Size = New-Object System.Drawing.Size($tw, $th)
  $d.Controls.Add($l)
  $foot = New-Object System.Windows.Forms.Panel
  $foot.BackColor = Rgb 244 244 244; $foot.Size = (Sz $w 50)
  $foot.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
  $d.Controls.Add($foot)
  $d.ClientSize = New-Object System.Drawing.Size([int]($w * $Scale), ($l.Bottom + [int](18 * $Scale) + $foot.Height))
  $foot.Location = New-Object System.Drawing.Point(0, ($d.ClientSize.Height - $foot.Height))
  $mk = { param($t, $kind, $res, [int]$x) $b = New-Btn $t (Pt $x 10) 84 $kind; $b.DialogResult = $res; $foot.Controls.Add($b); $b }
  if ($buttons -eq 'YesNo') {
    $no = & $mk 'No' 'normal' 'No' ($w - 196)
    $yes = & $mk 'Yes' $(if ($icon -eq 'Warning') { 'danger' } else { 'gold' }) 'Yes' ($w - 100)
    $d.CancelButton = $no; $d.AcceptButton = $(if ($noFirst) { $no } else { $yes })
    $first = $(if ($noFirst) { $no } else { $yes })
  } else {
    $ok = & $mk 'OK' 'gold' 'OK' ($w - 100); $d.AcceptButton = $ok; $d.CancelButton = $ok; $first = $ok
  }
  $d.Add_Shown({ $first.Focus() })
  $r = if ($owner) { $d.ShowDialog($owner) } else { $d.ShowDialog() }
  $d.Dispose()
  if ($buttons -eq 'YesNo') { if ($r -eq 'Yes') { return 'Yes' } else { return 'No' } }
  return 'OK'
}
function Get-RoundPath([double]$w, [double]$h, [double]$r, [double]$inset) {
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath; $d = [single](2 * $r)
  $x0 = [single]$inset; $y0 = [single]$inset; $x1 = [single]($w - $inset); $y1 = [single]($h - $inset)
  $p.AddArc($x0, $y0, $d, $d, 180, 90); $p.AddArc($x1 - $d, $y0, $d, $d, 270, 90)
  $p.AddArc($x1 - $d, $y1 - $d, $d, $d, 0, 90); $p.AddArc($x0, $y1 - $d, $d, $d, 90, 90); $p.CloseFigure()
  return ,$p
}
function New-Card([int]$y, [int]$h, [int]$x = 12, [int]$w = 616, [string]$anchor = 'Top, Left, Right') {
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = (Pt $x $y); $p.Size = (Sz $w $h); $p.BackColor = [System.Drawing.Color]::White
  $p.Anchor = $anchor
  $p.Add_Paint({ param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $edge = Get-RoundPath $s.Width $s.Height (8 * $Scale) ($Px / 2.0)
    if ($s.Tag -eq 'accent') { $g.SetClip($edge); $br = New-Object System.Drawing.SolidBrush($Gold); $g.FillRectangle($br, 0, 0, [int](3 * $Scale), $s.Height); $br.Dispose(); $g.ResetClip() }
    $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $g.DrawPath($pen, $edge); $pen.Dispose(); $edge.Dispose()
  })
  $p.Add_Resize({ $this.Region = New-Object System.Drawing.Region((Get-RoundPath $this.Width $this.Height (8 * $Scale) 0)); $this.Invalidate() })
  $p.Region = New-Object System.Drawing.Region((Get-RoundPath $p.Width $p.Height (8 * $Scale) 0))
  $Form.Controls.Add($p)
  return $p
}
function New-Step([string]$text, $card, [int]$h) {
  $l = New-Label $text (Pt 10 8) (Sz ([int]($card.Width / $Scale) - 20) $h)
  $l.Font = $Small; $l.ForeColor = $Muted; $l.AutoEllipsis = $false
  $card.Controls.Add($l)
  return $l
}

# -- header
$Head = New-Object System.Windows.Forms.Panel
$Head.Location = (Pt 0 0); $Head.Size = (Sz 640 56); $Head.BackColor = $Navy; $Head.Anchor = 'Top, Left, Right'
$Navy2 = Rgb 29 50 87
$Head.Add_Paint({ param($s, $e)
  if ($s.Width -lt 2 -or $s.Height -lt 2) { return }
  $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($s.ClientRectangle, $Navy, $Navy2, [single]45, $true)
  $e.Graphics.FillRectangle($gb, $s.ClientRectangle); $gb.Dispose()
})
$Head.Add_Resize({ $this.Invalidate() })
$Form.Controls.Add($Head)
$GoldLine = New-Object System.Windows.Forms.Panel
$GoldLine.Location = (Pt 0 56); $GoldLine.Size = (Sz 640 2); $GoldLine.BackColor = $Gold; $GoldLine.Anchor = 'Top, Left, Right'
$Form.Controls.Add($GoldLine)
$Logo = New-Object System.Windows.Forms.PictureBox
$Logo.Location = (Pt 12 12); $Logo.Size = (Sz 32 32); $Logo.SizeMode = 'Zoom'; $Logo.BackColor = $Navy
$Logo.Region = New-Object System.Drawing.Region((Get-RoundPath $Logo.Width $Logo.Height (7 * $Scale) 0))
$Logo.Add_Paint({ param($s, $e)
  $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $edge = Get-RoundPath $s.Width $s.Height (7 * $Scale) ($Px / 2.0)
  $pen = New-Object System.Drawing.Pen($Gold, [single]$Px); $e.Graphics.DrawPath($pen, $edge); $pen.Dispose(); $edge.Dispose()
})
try { $Logo.Image = [System.Drawing.Image]::FromStream((New-Object System.IO.MemoryStream(,[IO.File]::ReadAllBytes((Join-Path $Here 'refsmith.png'))))) } catch { }
$Head.Controls.Add($Logo)
$lblTitle = New-Label 'RefSmith' (Pt 53 9) $null
$lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 11.25, [System.Drawing.FontStyle]::Bold); $lblTitle.ForeColor = [System.Drawing.Color]::White; $lblTitle.BackColor = [System.Drawing.Color]::Transparent
$Head.Controls.Add($lblTitle)
$lblSub = New-Label 'Citation collector' (Pt 54 31) $null
$lblSub.Font = $Small; $lblSub.ForeColor = Rgb 219 234 254; $lblSub.BackColor = [System.Drawing.Color]::Transparent
$Head.Controls.Add($lblSub)
$lblHeadInfo = New-Label '' (Pt 190 12) (Sz 330 34)
$lblHeadInfo.Font = $Small; $lblHeadInfo.ForeColor = Rgb 219 234 254; $lblHeadInfo.BackColor = [System.Drawing.Color]::Transparent
$lblHeadInfo.Anchor = 'Top, Left, Right'; $lblHeadInfo.AutoEllipsis = $true
$Head.Controls.Add($lblHeadInfo)
$Pill = New-Label 'Monitoring' (Pt 534 18) (Sz 90 20)
$Pill.TextAlign = 'MiddleCenter'; $Pill.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 8); $Pill.Anchor = 'Top, Right'; $Pill.AutoEllipsis = $false
$Head.Controls.Add($Pill)
function Set-Pill([bool]$isPaused) {
  if ($isPaused) { $Pill.Text = 'Paused'; $Pill.BackColor = Rgb 255 251 235; $Pill.ForeColor = Rgb 180 83 9 }
  else { $Pill.Text = 'Monitoring'; $Pill.BackColor = Rgb 204 251 241; $Pill.ForeColor = Rgb 15 118 110 }
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $w = $Pill.Width; $h = $Pill.Height; $d = $h
  $path.AddArc(0, 0, $d, $d, 90, 180); $path.AddArc($w - $d - 1, 0, $d, $d, 270, 180); $path.CloseFigure()
  $Pill.Region = New-Object System.Drawing.Region($path)
}

# Tabs (the theme's bar): Library, Monitor, References, About; under the open page, the activity log.
# Opens on Library while no library is chosen, otherwise on References.
$TabBar = New-Bar $Form 58
$TabTop = [int]($TabBar.Bottom / $Scale)
$PageH = 322
$Pages = [ordered]@{}; $Tabs = @{}
foreach ($t in @(@('library', 'Library'), @('monitor', 'Monitor'), @('refs', 'References'), @('about', 'About'))) {
  $b = New-BarItem $t[1] $t[0] 'tab'; $b.Tag.page = $t[0]; Add-BarItem $TabBar $b; $Tabs[$t[0]] = $b
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = (Pt 0 $TabTop); $p.Size = (Sz 640 $PageH); $p.Anchor = 'Top, Left, Right'; $p.BackColor = $Page; $p.Visible = $false
  $Form.Controls.Add($p); $Pages[$t[0]] = $p
  $b.Add_Click({ Show-Tab ([string]$this.Tag.page) })
}
function Show-Tab([string]$name) {
  foreach ($k in @($Pages.Keys)) { $on = ($k -eq $name); $Pages[$k].Visible = $on; $Tabs[$k].Tag.open = $on; $Tabs[$k].Invalidate() }
}
function Add-ToPage([string]$name, $card) { $Pages[$name].Controls.Add($card); return $card }

# -- Library tab
$Card2 = Add-ToPage 'library' (New-Card 10 112 12 616 'Top, Left, Right')
[void](New-Step 'Library' $Card2 16)
$lblLibName = New-Label '' (Pt 10 26) (Sz 596 18)
$lblLibName.Font = $Bold
$lblLibInfo = New-Label '' (Pt 10 44) (Sz 596 18)
$lblLibInfo.ForeColor = $Muted
$lblNoLib = New-Label 'No library yet. Make one for your project, or open one you already have.' (Pt 10 26) (Sz 596 40)
$lblNoLib.ForeColor = $Muted; $lblNoLib.AutoEllipsis = $false
$btnNewLib = New-Btn 'New library...' (Pt 10 72) 106 'gold'
$btnOpenLib = New-Btn 'Open library...' (Pt 120 72) 106 'normal'
$btnOpen2 = New-Btn 'Open...' (Pt 10 72) 62 'normal'
$btnSwitch = New-Btn ('Switch ' + [char]0x25BE) (Pt 77 72) 76 'normal'
$btnNewLib2 = New-Btn 'New...' (Pt 158 72) 62 'normal'
foreach ($c in $lblLibName, $lblLibInfo, $lblNoLib, $btnNewLib, $btnOpenLib, $btnOpen2, $btnSwitch, $btnNewLib2) { $Card2.Controls.Add($c) }

# -- Monitor tab: the folder monitored for downloads (a grid: citation files and PDFs side by side)
$Card1 = Add-ToPage 'monitor' (New-Card 10 224 12 616 'Top, Left, Right')
[void](New-Step 'Folder to monitor for downloads' $Card1 16)
$lblFolder = New-Label $WatchFolder (Pt 10 26) (Sz 596 18)
$lblFolder.Font = $Bold
$btnFolder = New-Btn 'Select...' (Pt 10 48) 80 'normal'
foreach ($c in $lblFolder, $btnFolder) { $Card1.Controls.Add($c) }
$gridTop = 86
foreach ($hdr in @(@('Citation', 'files', 140), @('PDFs', '', 188))) {
  $hl = New-Label ($hdr[0] + $(if ($hdr[1]) { "`r`n" + $hdr[1] } else { '' })) (Pt $hdr[2] $gridTop) (Sz 46 28)
  $hl.TextAlign = 'BottomCenter'; $hl.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 8); $hl.ForeColor = $Navy; $hl.AutoEllipsis = $false
  $Card1.Controls.Add($hl)
}
$gridRows = @('Monitor', 'Add without asking', 'Review before adding', 'Store file in library')
for ($i = 0; $i -lt $gridRows.Count; $i++) { $Card1.Controls.Add((New-Label $gridRows[$i] (Pt 10 ($gridTop + 32 + $i * 22)) (Sz 132 18))) }
# each column in its own panel, so its two choices are a pair of their own
function New-GridColumn([int]$x) { $p = New-Object System.Windows.Forms.Panel; $p.Location = (Pt $x ($gridTop + 30)); $p.Size = (Sz 46 90); $p.BackColor = [System.Drawing.Color]::White; $Card1.Controls.Add($p); return $p }
function New-GridBox($panel, [int]$row, [bool]$radio) {
  $c = if ($radio) { New-Object System.Windows.Forms.RadioButton } else { New-Object System.Windows.Forms.CheckBox }
  $c.Location = (Pt 16 (2 + $row * 22)); $c.Size = (Sz 16 18); $c.Text = ''; $panel.Controls.Add($c); return $c
}
$colCite = New-GridColumn 140; $colPdf = New-GridColumn 188
# citation files: always monitored and always stored (greyed); only the choice can change
$chkCiteWatch = New-GridBox $colCite 0 $false; $chkCiteWatch.Checked = $true; $chkCiteWatch.Enabled = $false
$rbCiteAuto = New-GridBox $colCite 1 $true; $rbCiteReview = New-GridBox $colCite 2 $true
$chkCiteKeep = New-GridBox $colCite 3 $false; $chkCiteKeep.Checked = $true; $chkCiteKeep.Enabled = $false
$chkPdfWatch = New-GridBox $colPdf 0 $false; $chkPdfWatch.Checked = [bool]$Settings.pdfWatch
$rbPdfAuto = New-GridBox $colPdf 1 $true; $rbPdfReview = New-GridBox $colPdf 2 $true
$chkKeepDl = New-GridBox $colPdf 3 $false
$chkKeepDl.Checked = $(if ($null -ne $Settings.keepDlPdf) { [bool]$Settings.keepDlPdf } else { [bool]$Settings.keepPdf })
$lblGrey = New-Label 'greyed out: always on' (Pt 10 ($gridTop + 120)) (Sz 216 16); $lblGrey.Font = $Small; $lblGrey.ForeColor = $Muted; $Card1.Controls.Add($lblGrey)
$oldMode = $(if ($Settings.auto) { 'auto' } else { 'review' })
if (-not $Settings.dlCiteMode) { $Settings.dlCiteMode = $oldMode }
if (-not $Settings.dlPdfMode) { $Settings.dlPdfMode = $oldMode }
if (-not $Settings.addMode) { $Settings.addMode = 'review' }
if ($Settings.dlCiteMode -eq 'auto') { $rbCiteAuto.Checked = $true } else { $rbCiteReview.Checked = $true }
if ($Settings.dlPdfMode -eq 'auto') { $rbPdfAuto.Checked = $true } else { $rbPdfReview.Checked = $true }

# -- References tab: what needs your attention; add references (drop area, four buttons); show / edit references
$WaitBox = New-Object System.Windows.Forms.Panel
$WaitBox.Location = (Pt 12 10); $WaitBox.Size = (Sz 616 34); $WaitBox.Anchor = 'Top, Left, Right'; $WaitBox.Tag = $Line
$WaitBox.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($s.Tag, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
$WaitBox.Add_Resize({ $this.Invalidate() })
$lblWait = New-Label '' (Pt 10 8) (Sz 480 18); $lblWait.Font = $Bold
$btnCheck = New-Btn 'Check now...' (Pt 506 5) 104 'gold'; $btnCheck.Height = [int](24 * $Scale); $btnCheck.Anchor = 'Top, Right'
$WaitBox.Controls.Add($lblWait); $WaitBox.Controls.Add($btnCheck); $Pages['refs'].Controls.Add($WaitBox)
$Card4 = Add-ToPage 'refs' (New-Card 52 226 12 616 'Top, Left, Right')
[void](New-Step 'Add references' $Card4 16)
$Drop = New-Object System.Windows.Forms.Label
$Drop.Text = "Drop PDFs, folders or citation files here`r`nRefSmith works out which is which"; $Drop.TextAlign = 'MiddleCenter'
$Drop.Location = (Pt 10 26); $Drop.Size = (Sz 596 88); $Drop.ForeColor = Rgb 29 50 87; $Drop.BackColor = Rgb 248 250 252
$Drop.Anchor = 'Top, Left, Right'
$Drop.Add_Paint({ param($s, $e)
  $pen = New-Object System.Drawing.Pen((Rgb 29 50 87), [single]$Px); $pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
  $e.Graphics.DrawRectangle($pen, [int]($Px / 2), [int]($Px / 2), $s.Width - $Px, $s.Height - $Px); $pen.Dispose()
})
$Drop.Add_Resize({ $this.Invalidate() })
$btnById = New-Tile 'PMID / DOI' 'type or paste' (Pt 10 122) 146
$btnAddCite = New-Tile 'Citation file' 'open or drag' (Pt 160 122) 146
$btnAddPdf = New-Tile ('PDF ' + [char]0x25BE) 'files or folder' (Pt 310 122) 146
$btnHand = New-Tile ('By hand ' + [char]0x25BE) 'type it in' (Pt 460 122) 146
$rbAddAuto = New-Object System.Windows.Forms.RadioButton
$rbAddAuto.Text = 'Add without asking'; $rbAddAuto.Location = (Pt 10 178); $rbAddAuto.AutoSize = $true
$rbAddReview = New-Object System.Windows.Forms.RadioButton
$rbAddReview.Text = 'Review before adding'; $rbAddReview.Location = (Pt 164 178); $rbAddReview.AutoSize = $true
if ($Settings.addMode -eq 'auto') { $rbAddAuto.Checked = $true } else { $rbAddReview.Checked = $true }
$chkKeepPdf = New-Object System.Windows.Forms.CheckBox
$chkKeepPdf.Text = 'Store PDF in library'; $chkKeepPdf.Location = (Pt 10 200); $chkKeepPdf.AutoSize = $true
$chkKeepPdf.Checked = [bool]$Settings.keepPdf
foreach ($c in $btnById, $btnAddCite, $btnAddPdf, $btnHand, $Drop, $rbAddAuto, $rbAddReview, $chkKeepPdf) { $Card4.Controls.Add($c) }
$btnList = New-Btn 'Show / edit references...' (Pt 12 286) 616 'gold'; $btnList.Anchor = 'Top, Left, Right'
$Pages['refs'].Controls.Add($btnList)

# -- About tab
$Card6 = Add-ToPage 'about' (New-Card 10 150 12 616 'Top, Left, Right')
$abTitle = New-Label 'RefSmith - citation collector' (Pt 12 12) $null; $abTitle.Font = $Bold; $Card6.Controls.Add($abTitle)
$abText = New-Label ('RefSmith gathers references into a citation library for each project: it monitors your downloads for citation files and PDFs of papers, ' +
  'and adds references you type in, paste (PMID or DOI) or drop. The RefSmith panel in Word cites them and makes the bibliography.') (Pt 12 36) (Sz 590 54)
$abText.AutoEllipsis = $false; $Card6.Controls.Add($abText)
$abVer = ''; try { $abVer = ([IO.File]::ReadAllText((Join-Path $Here 'version.txt'))).Trim() } catch { }
$abVersion = New-Label ('Version ' + $(if ($abVer) { $abVer } else { '(unknown: version.txt is missing)' })) (Pt 12 100) $null; $abVersion.ForeColor = $Muted
$Card6.Controls.Add($abVersion)

# -- activity (Show / Hide; Full log)
$Card5 = New-Card ($TabTop + $PageH + 6) (569 - 8 - ($TabTop + $PageH + 6))
$Card5.Anchor = 'Top, Bottom, Left, Right'
[void](New-Step 'Activity' $Card5 16)
$lnkLog = New-Object System.Windows.Forms.Label
$lnkLog.Text = 'Full log'; $lnkLog.AutoSize = $true; $lnkLog.Font = New-Object System.Drawing.Font('Segoe UI', 8.25, [System.Drawing.FontStyle]::Underline)
$lnkLog.Location = (Pt 560 8); $lnkLog.Anchor = 'Top, Right'; $lnkLog.ForeColor = Rgb 29 50 87; $lnkLog.Cursor = $HandCursor
$Card5.Controls.Add($lnkLog); $lnkLog.BringToFront()
$lnkAct = New-Object System.Windows.Forms.Label
$lnkAct.Text = 'Hide'; $lnkAct.AutoSize = $true; $lnkAct.Font = $lnkLog.Font
$lnkAct.Location = (Pt 520 8); $lnkAct.Anchor = 'Top, Right'; $lnkAct.ForeColor = Rgb 29 50 87; $lnkAct.Cursor = $HandCursor
$Card5.Controls.Add($lnkAct); $lnkAct.BringToFront()
$Log = New-Object System.Windows.Forms.ListBox
$Log.Location = (Pt 10 26); $Log.Size = (Sz 596 ([int]($Card5.Height / $Scale) - 34)); $Log.BorderStyle = 'None'
$Log.Anchor = 'Top, Bottom, Left, Right'; $Log.HorizontalScrollbar = $true; $Log.IntegralHeight = $false
$Card5.Controls.Add($Log)
# Hide: the activity box keeps only its heading, and the window gets shorter by the rest (Show gives it back)
$Script:ActHidden = $false; $Script:ActDelta = 0
function Set-ActivityShown([bool]$show) {
  if ($show -eq -not $Script:ActHidden) { return }
  if ($show) {
    $Form.MinimumSize = New-Object System.Drawing.Size($Form.MinimumSize.Width, ($Form.MinimumSize.Height + $Script:ActDelta))
    $Form.Height += $Script:ActDelta
    $Card5.Height += $Script:ActDelta; $Card5.Anchor = 'Top, Bottom, Left, Right'; $Log.Visible = $true; $lnkAct.Text = 'Hide'
  } else {
    $Script:ActDelta = $Card5.Height - [int](28 * $Scale)
    $Log.Visible = $false; $Card5.Anchor = 'Top, Left, Right'; $Card5.Height = [int](28 * $Scale)
    $Form.MinimumSize = New-Object System.Drawing.Size($Form.MinimumSize.Width, ($Form.MinimumSize.Height - $Script:ActDelta))
    $Form.Height -= $Script:ActDelta; $lnkAct.Text = 'Show'
  }
  $Script:ActHidden = -not $show
  $Settings.activityHidden = $Script:ActHidden; Save-Settings
}
$lnkAct.Add_Click({ Set-ActivityShown $Script:ActHidden })

# -- bottom bar and status line
$Foot = New-Object System.Windows.Forms.Panel
$Foot.Dock = 'Bottom'; $Foot.Height = [int](46 * $Scale); $Foot.BackColor = [System.Drawing.Color]::White
$Foot.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
$Status = New-Object System.Windows.Forms.Label
$Status.Dock = 'Bottom'; $Status.Height = [int](24 * $Scale); $Status.BackColor = $Navy; $Status.ForeColor = Rgb 248 250 252
$Status.Font = $Small; $Status.TextAlign = 'MiddleLeft'; $Status.Padding = New-Object System.Windows.Forms.Padding([int](12 * $Scale), 0, 0, 0)
$StatusLine = New-Object System.Windows.Forms.Panel
$StatusLine.Dock = 'Bottom'; $StatusLine.Height = $Px; $StatusLine.BackColor = $Gold
$Form.Controls.Add($Foot); $Form.Controls.Add($StatusLine); $Form.Controls.Add($Status)
$btnPause = New-Btn 'Pause' (Pt 12 8) 80 'slate'
$btnClose = New-Btn 'Close' (Pt 538 8) 90 'normal'
$btnClose.Anchor = 'Top, Right'
$btnClose.Add_Click({ $Form.Close() })
foreach ($b in $btnPause, $btnClose) { $Foot.Controls.Add($b) }
$tip = New-Object System.Windows.Forms.ToolTip
$tip.SetToolTip($btnAddCite, 'Add citation files (.ris, .nbib, .bib, .enw, EndNote .xml) that are already on your computer')
$tip.SetToolTip($btnHand, 'Type in a journal article, book, book chapter, conference paper, thesis, report, web page or other reference')
$tip.SetToolTip($btnById, 'Fetch references from PubMed (PMID) or Crossref (DOI)')
$tip.SetToolTip($btnAddPdf, 'Find the reference for PDFs from the DOI or title inside them')
$tip.SetToolTip($btnCheck, 'References and PDFs that were not certain, or lack must fields: check them now or later')
$tip.SetToolTip($chkKeepPdf, 'PDFs you add: keep a copy of each in a folder named Papers, next to the library')
$tip.SetToolTip($chkKeepDl, 'Downloaded PDFs: keep a copy of each in a folder named Papers, next to the library')
$tip.SetToolTip($chkCiteWatch, 'Downloaded citation files are always monitored')
$tip.SetToolTip($chkCiteKeep, 'A copy of each citation file always goes into the library''s citation files folder')
$tip.SetToolTip($chkPdfWatch, 'When a PDF of a paper is downloaded, find its reference too (other PDFs are left alone)')
foreach ($c in $rbCiteAuto, $rbPdfAuto, $rbAddAuto) { $tip.SetToolTip($c, 'Add without asking: what is complete goes in; what needs you opens the review') }
foreach ($c in $rbCiteReview, $rbPdfReview, $rbAddReview) { $tip.SetToolTip($c, 'Review before adding: everything is shown first; nothing goes in until you add it') }
$tip.SetToolTip($lblFolder, $WatchFolder)
$tip.SetToolTip($Drop, 'PDFs (and folders of PDFs) are read, then shown for review; citation files are added')
$tip.SetToolTip($btnPause, 'Stop noticing new downloads for now')
$tip.SetToolTip($btnClose, 'Stop monitoring and close RefSmith')
$tip.SetToolTip($btnSwitch, 'Collect into another library')

# -- icon next to the clock: shows notices, and brings the window back
$Tray = New-Object System.Windows.Forms.NotifyIcon
$Tray.Icon = [System.Drawing.SystemIcons]::Application
try {
  $src = [System.Drawing.Image]::FromStream((New-Object System.IO.MemoryStream(,[IO.File]::ReadAllBytes((Join-Path $Here 'refsmith.png')))))
  $n = [Math]::Max(16, [int](16 * $Scale))
  $bmp = New-Object System.Drawing.Bitmap($n, $n)
  $gx = [System.Drawing.Graphics]::FromImage($bmp)
  $gx.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $gx.DrawImage($src, 0, 0, $n, $n); $gx.Dispose(); $src.Dispose()
  $Tray.Icon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
} catch { }
$Tray.Text = 'RefSmith - monitoring for citation files'
$TrayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miShow = $TrayMenu.Items.Add('Show RefSmith')
$miPause = $TrayMenu.Items.Add('Pause')
[void]$TrayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miClose = $TrayMenu.Items.Add('Close RefSmith')
Set-MenuTheme $TrayMenu
$Tray.ContextMenuStrip = $TrayMenu

function Show-Main {
  if ($Form.WindowState -eq 'Minimized') { $Form.WindowState = 'Normal' }
  $Form.Activate(); $Form.BringToFront()
}
$Tray.Add_MouseDoubleClick({ Show-Main })
$Script:BalloonAction = $null
$Tray.Add_BalloonTipClicked({ Show-Main; if ($Script:BalloonAction -eq 'check') { $Script:BalloonAction = $null; if (-not $Script:Busy) { Show-Waiting } } })
$miShow.Add_Click({ Show-Main })
$miClose.Add_Click({ $Form.Close() })

function Show-Notice([string]$title, [string]$msg) {
  $Script:BalloonAction = $null
  try { $Tray.ShowBalloonTip(5000, $title, $msg, [System.Windows.Forms.ToolTipIcon]::Info) } catch { }
}

# ---------------------------------------------------------------- activity log (window + file)
function Add-Log([string]$msg) {
  $Log.Items.Insert(0, ((Get-Date).ToString('HH:mm') + '  ' + $msg))
  while ($Log.Items.Count -gt 300) { $Log.Items.RemoveAt($Log.Items.Count - 1) }
  try {
    if (-not (Test-Path -LiteralPath $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }
    if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 1MB) {
      Move-Item -LiteralPath $LogFile -Destination ($LogFile -replace '\.log$', '.old.log') -Force
    }
    [IO.File]::AppendAllText($LogFile, (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $msg + "`r`n", $Utf8NoBom)
  } catch { }
}
# An unexpected error in a button's code: written into the log in full (with the line it came from) and shown in a
# readable RefSmith message; RefSmith keeps running. (Without this, .NET shows its own box, not drawn for scaling.)
[System.Windows.Forms.Application]::add_ThreadException({
  param($sender, $e)
  $ex = $e.Exception; $where = ''
  try { $rec = $ex.ErrorRecord; if ($rec -and $rec.InvocationInfo) { $where = ($rec.InvocationInfo.PositionMessage -replace '\s+', ' ').Trim() } } catch { }
  $msg = [string]$ex.Message
  try { Add-Log ('Unexpected error: ' + $msg + $(if ($where) { ' | ' + $where } else { '' })) } catch { }
  try {
    $owner = [System.Windows.Forms.Form]::ActiveForm
    $text = "Something went wrong:`r`n`r`n" + $msg + "`r`n`r`nRefSmith keeps running. The details are in the log (Full log)."
    if ($owner) { [void](Show-Message @($owner, $text, $AppName, 'OK', 'Warning')) }
    else { [void](Show-Message @($text, $AppName, 'OK', 'Warning')) }
  } catch { }
})
# Full log: RefSmith's own window with the log file (newest first); Find, Copy all, and Open log file (Notepad).
function Show-FullLog {
  if (-not (Test-Path -LiteralPath $LogFile)) { [void](Show-Message @($Form, 'Nothing has been logged yet.', $AppName)); return }
  $lines = @([IO.File]::ReadAllLines($LogFile, $Utf8NoBom)); [array]::Reverse($lines)
  $d = New-Object System.Windows.Forms.Form
  $d.Text = 'RefSmith - activity log'; $d.Font = $Font; $d.AutoScaleMode = 'None'; $d.BackColor = [System.Drawing.Color]::White
  $d.StartPosition = 'CenterParent'; $d.ShowInTaskbar = $false; $d.MinimizeBox = $false; $d.ClientSize = (Sz 760 500); $d.MinimumSize = (Sz 480 300)
  if ($Form.Icon) { $d.Icon = $Form.Icon }
  $band = New-HeadBand $d 'Activity log' '' ("$($lines.Count) lines, newest first")
  $bar = New-Bar $d $band.height
  $find = New-BarItem 'Find' 'find'; Add-BarItem $bar $find
  $copy = New-BarItem 'Copy all' 'copy'; Add-BarItem $bar $copy
  $open = New-BarItem 'Open log file' 'page'; Add-BarItem $bar $open
  $q = New-Object System.Windows.Forms.TextBox
  $q.Location = New-Object System.Drawing.Point($bar.Tag.x, [int](8 * $Scale)); $q.Size = (Sz 220 24); $q.Visible = $false
  $bar.Controls.Add($q)
  $top = [int]($bar.Bottom / $Scale)
  $box = New-Object System.Windows.Forms.ListBox
  $box.Location = (Pt 0 $top); $box.Size = (Sz 760 (500 - $top - 50)); $box.Anchor = 'Top, Bottom, Left, Right'
  $box.BorderStyle = 'None'; $box.HorizontalScrollbar = $true; $box.IntegralHeight = $false; $box.SelectionMode = 'MultiExtended'
  $d.Controls.Add($box)
  $fill = {
    $needle = $q.Text.Trim().ToLower()
    $box.BeginUpdate(); $box.Items.Clear()
    foreach ($l in $lines) { if (-not $needle -or $l.ToLower().Contains($needle)) { [void]$box.Items.Add($l) } }
    $box.EndUpdate()
  }
  & $fill
  $find.Add_Click({ $q.Visible = $true; $q.Focus() })
  $q.Add_TextChanged($fill)
  $copy.Add_Click({ try { [System.Windows.Forms.Clipboard]::SetText(($lines -join "`r`n")) } catch { [void](Show-Message @($d, ('Could not copy: ' + $_.Exception.Message), $AppName)) } })
  $open.Add_Click({ Start-Process notepad.exe -ArgumentList ('"' + $LogFile + '"') })
  $foot = New-Object System.Windows.Forms.Panel
  $foot.BackColor = Rgb 244 244 244; $foot.Location = (Pt 0 450); $foot.Size = (Sz 760 50); $foot.Anchor = 'Bottom, Left, Right'
  $foot.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
  $d.Controls.Add($foot)
  $cl = New-Btn 'Close' (Pt 664 10) 84 'normal'; $cl.Anchor = 'Top, Right'; $cl.DialogResult = 'Cancel'; $foot.Controls.Add($cl); $d.CancelButton = $cl
  [void]$d.ShowDialog($Form); $d.Dispose()
}
$lnkLog.Add_Click({ Show-FullLog })

# ---------------------------------------------------------------- what the window shows
$Script:Paused = $false
function Update-Status {
  $folder = Split-Path -Leaf $WatchFolder
  $recent = @(Get-RecentLibraries)
  $Status.Text = if ($Script:Paused) { 'Paused  -  new downloads are left alone' }
    elseif (-not $recent.Count) { "Monitoring $folder  -  choose a library to start collecting" }
    else { "Monitoring $folder  -  into " + (Get-LibraryName $recent[0]) + $(if ($rbCiteAuto.Checked) { '' } else { '  -  citation files reviewed first' }) }
  $Tray.Text = if ($Script:Paused) { 'RefSmith - paused' } else { 'RefSmith - monitoring for citation files' }
  $lblHeadInfo.Text = 'Folder monitored: ' + $folder + "`r`n" + $(if ($recent.Count) { 'Library: ' + (Get-LibraryName $recent[0]) + $(if ($null -ne $Script:LibCount) { '  ' + [char]0x00B7 + '  ' + (Get-Plural $Script:LibCount 'reference') } else { '' }) } else { 'Library: none chosen yet' })
  if ($Script:WaitingCount) {
    $more = [string]$Script:WaitingCount + ' need your attention'
    $Status.Text += '  -  ' + $more
    $Tray.Text = ('RefSmith - ' + $(if ($Script:Paused) { 'paused' } else { 'monitoring' }) + ' - ' + $more)
  }
}

function Fill-LibraryBox {
  $recent = @(Get-RecentLibraries)
  $has = $recent.Count -gt 0
  foreach ($c in $lblLibName, $lblLibInfo, $btnOpen2, $btnSwitch, $btnNewLib2) { $c.Visible = $has }
  foreach ($c in $lblNoLib, $btnNewLib, $btnOpenLib) { $c.Visible = -not $has }
  $Card2.Tag = if ($has) { '' } else { 'accent' }; $Card2.Invalidate()
  if ($has) {
    $lblLibName.Text = Get-LibraryName $recent[0]
    $info = @()
    try {
      $rows = ConvertFrom-Json (Invoke-Reader 'rsList' @((Read-TextFile $recent[0])))
      $n = @($rows).Count; if (-not $rows) { $n = 0 }; $Script:LibCount = $n
      $pdfs = @($rows | Where-Object { $_.pdf }).Count
      $info += "$n reference" + $(if ($n -eq 1) { '' } else { 's' })
      if ($pdfs) { $info += "$pdfs PDF" + $(if ($pdfs -eq 1) { '' } else { 's' }) }
    } catch { }
    $info += 'in ' + (Split-Path -Leaf (Split-Path -Parent $recent[0]))
    $lblLibInfo.Text = $info -join '  -  '
    $tip.SetToolTip($lblLibInfo, $recent[0])
  }
  Update-Waiting
  Update-Status
}

function Use-Library($path) { if ($path) { Set-RecentLibrary $path }; Fill-LibraryBox }
$btnNewLib.Add_Click({ Use-Library (Create-NewLibrary $Form) })
$btnNewLib2.Add_Click({ Use-Library (Create-NewLibrary $Form) })
$btnOpenLib.Add_Click({ Use-Library (Choose-ExistingLibrary $Form) })
$btnOpen2.Add_Click({ Use-Library (Choose-ExistingLibrary $Form) })
$chkPdfWatch.Add_CheckedChanged({
  $Settings.pdfWatch = $chkPdfWatch.Checked; Save-Settings
  Add-Log $(if ($chkPdfWatch.Checked) { 'Downloaded PDFs of papers will be looked up too.' } else { 'Downloaded PDFs are left alone.' })
})
$chkKeepPdf.Add_CheckedChanged({ $Settings.keepPdf = $chkKeepPdf.Checked; Save-Settings })
$chkKeepDl.Add_CheckedChanged({ $Settings.keepDlPdf = $chkKeepDl.Checked; Save-Settings })
$btnSwitch.Add_Click({
  $m = New-Object System.Windows.Forms.ContextMenuStrip
  $recent = @(Get-RecentLibraries)
  for ($i = 0; $i -lt $recent.Count; $i++) {
    $mi = $m.Items.Add((Get-LibraryName $recent[$i]))
    $mi.Tag = $recent[$i]; $mi.ToolTipText = Split-Path -Parent $recent[$i]
    if ($i -eq 0) { $mi.Font = $Bold; $mi.Text += '  (in use)' }   # bold, not a tick: the tick is drawn tiny on scaled screens
    $mi.Add_Click({ param($s, $e) if ($s.Tag -ne @(Get-RecentLibraries)[0]) { Add-Log ('Library: "' + (Get-LibraryName $s.Tag) + '"') }; Use-Library ([string]$s.Tag) })
  }
  [void]$m.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
  $mo = $m.Items.Add('Open another library...')
  $mo.Add_Click({ Use-Library (Choose-ExistingLibrary $Form) })
  Set-MenuTheme $m
  $m.Show($btnSwitch, (New-Object System.Drawing.Point(0, $btnSwitch.Height)))
})

# The three places' choices: 'auto' (Add without asking) or 'review' (Review before adding)
function Get-Mode([string]$where) {
  switch ($where) {
    'dlCite' { if ($rbCiteAuto.Checked) { 'auto' } else { 'review' } }
    'dlPdf'  { if ($rbPdfAuto.Checked) { 'auto' } else { 'review' } }
    default  { if ($rbAddAuto.Checked) { 'auto' } else { 'review' } }
  }
}
foreach ($pair in @(@($rbCiteAuto, 'dlCiteMode', 'Downloaded citation files'), @($rbPdfAuto, 'dlPdfMode', 'Downloaded PDFs'), @($rbAddAuto, 'addMode', 'What you add'))) {
  $pair[0].Tag = @{ key = $pair[1]; what = $pair[2] }
  $pair[0].Add_CheckedChanged({
    $Settings.($this.Tag.key) = $(if ($this.Checked) { 'auto' } else { 'review' }); Save-Settings
    Add-Log ($this.Tag.what + ': ' + $(if ($this.Checked) { 'added without asking' } else { 'reviewed before adding' }))
    Update-Status
  })
}

function Set-Paused([bool]$p) {
  $Script:Paused = $p
  $btnPause.Text = if ($p) { 'Resume' } else { 'Pause' }
  $miPause.Text = $btnPause.Text
  Set-Pill $p
  if ($p) { Add-Log 'Paused. New downloads are left alone.' }
  else { Mark-ExistingAsSeen; Add-Log 'Monitoring again (files downloaded while paused are left alone).' }
  Update-Status
}
$btnPause.Add_Click({ Set-Paused (-not $Script:Paused) })
$miPause.Add_Click({ Set-Paused (-not $Script:Paused) })
Set-Pill $false

# ---------------------------------------------------------------- the library's references (search, delete)
function Show-LibraryList {
  $recent = @(Get-RecentLibraries)
  if (-not $recent.Count) { return }
  $path = $recent[0]
  $d = New-Object System.Windows.Forms.Form
  $d.Text = 'RefSmith - ' + (Get-LibraryName $path); $d.Font = $Font; $d.AutoScaleMode = 'None'
  $d.StartPosition = 'CenterParent'; $d.ClientSize = (Sz 920 540); $d.MinimumSize = (Sz 700 380)
  $d.ShowInTaskbar = $false; $d.MinimizeBox = $false; $d.BackColor = $Page
  if ($Form.Icon) { $d.Icon = $Form.Icon }

  # navy band, then the commands, then the search, then the list with the Preview on its right
  $band = New-HeadBand $d (Get-LibraryName $path) ([string][char]0x00B7 + ' references') ''
  $cnt = $band.right
  $bar = New-Bar $d $band.height
  $edit = New-BarItem 'Edit' 'edit'; Add-BarItem $bar $edit
  $attach = New-BarItem 'Attach PDF' 'attach'; Add-BarItem $bar $attach
  $openPdf = New-BarItem 'Open PDF' 'doc'; Add-BarItem $bar $openPdf
  $attachRec = New-BarItem 'Attach citation file' 'add'; Add-BarItem $bar $attachRec
  $openRec = New-BarItem 'Open citation file' 'page'; Add-BarItem $bar $openRec
  $del = New-BarItem 'Delete' 'delete' 'cmdDanger'; Add-BarItem $bar $del -Right
  foreach ($b in $del, $edit, $attach, $openPdf, $attachRec, $openRec) { $b.Enabled = $false }

  $top = [int]($bar.Bottom / $Scale) + 10
  $d.Controls.Add((New-Label 'Search:' (Pt 12 ($top + 4)) $null))
  $q = New-Object System.Windows.Forms.TextBox
  $q.Location = (Pt 64 $top); $q.Size = (Sz 420 24)
  $d.Controls.Add($q)

  $sp = New-Object System.Windows.Forms.SplitContainer
  $sp.Location = (Pt 12 ($top + 32)); $sp.Size = (Sz 896 (540 - $top - 32 - 50)); $sp.Anchor = 'Top, Bottom, Left, Right'
  $sp.FixedPanel = 'Panel2'; $sp.SplitterWidth = [int](6 * $Scale); $sp.BackColor = $Page
  $d.Controls.Add($sp)
  $sp.Panel2MinSize = [int](200 * $Scale); $sp.SplitterDistance = $sp.Width - [int](280 * $Scale)

  if ($SortListError) { Add-Log ('Column sort arrows are not available: ' + $SortListError) }
  $lv = if ($SortListError) { New-Object System.Windows.Forms.ListView } else { New-Object RefSmith.SortList }
  if (-not $SortListError) { $lv.HeaderCursor = $HandCursor; $lv.HeaderTip = 'Click to sort; click again to reverse' }
  $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.MultiSelect = $true; $lv.HideSelection = $false; $lv.Dock = 'Fill'
  [void]$lv.Columns.Add('Year', [int](52 * $Scale))
  [void]$lv.Columns.Add('First author', [int](120 * $Scale))
  [void]$lv.Columns.Add('Title', [int](250 * $Scale))
  [void]$lv.Columns.Add('Journal', [int](110 * $Scale))
  [void]$lv.Columns.Add('PDF', [int](44 * $Scale))
  [void]$lv.Columns.Add('Cite', [int](40 * $Scale))
  [void]$lv.Columns.Add('Topics', [int](90 * $Scale))
  [void]$lv.Columns.Add('Added', [int](80 * $Scale))
  $sp.Panel1.Controls.Add($lv)

  # the Preview: the clicked reference, laid out by rsPreview (refsmith-core.js), the same for every type.
  # Title, authors and journal line in one text box (bold title, italic journal); links, topics and files under it as
  # labels styled as links, with RefSmith's hand cursor (a text box's own links show Windows Forms' tiny hand).
  $pv = New-Object System.Windows.Forms.FlowLayoutPanel
  $pv.Dock = 'Fill'; $pv.FlowDirection = 'TopDown'; $pv.WrapContents = $false; $pv.AutoScroll = $true
  $pv.BackColor = [System.Drawing.Color]::White; $pv.Padding = New-Object System.Windows.Forms.Padding([int](10 * $Scale))
  $pv.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
  $sp.Panel2.Controls.Add($pv)
  $pvHead = New-Object System.Drawing.Font('Segoe UI Semibold', 7.5)
  $pvTitle = New-Object System.Drawing.Font('Segoe UI', 9.4, [System.Drawing.FontStyle]::Bold)
  $pvItalic = New-Object System.Drawing.Font('Segoe UI', 9.4, [System.Drawing.FontStyle]::Italic)
  $pvLink = New-Object System.Drawing.Font('Segoe UI', 9.4, [System.Drawing.FontStyle]::Underline)
  $pvWidth = { [Math]::Max([int](80 * $Scale), $pv.ClientSize.Width - $pv.Padding.Horizontal - [int](20 * $Scale)) }
  # a line of the Preview: plain text, a small heading, or a link (url, or a script block to run)
  $pvLine = { param([string]$text, $font, $color, $click, [int]$gapAfter = 0)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Font = $font; $l.ForeColor = $color; $l.AutoSize = $true; $l.UseMnemonic = $false
    $l.MaximumSize = New-Object System.Drawing.Size((& $pvWidth), 0)
    $l.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, [int]($gapAfter * $Scale))
    if ($click) {
      $l.Cursor = $HandCursor; $l.Tag = $click
      $l.Add_Click({ $c = $this.Tag; if ($c -is [scriptblock]) { & $c } else { try { Start-Process -FilePath ([string]$c) } catch { } } })
    }
    $pv.Controls.Add($l)
  }
  $linkBlue = Rgb 29 78 216
  $preview = {
    $pv.SuspendLayout()
    foreach ($c in @($pv.Controls)) { $pv.Controls.Remove($c); $c.Dispose() }
    try {
      & $pvLine 'PREVIEW' $pvHead $Muted $null 12            # a gap after the heading, so it stands out
      $n = $lv.SelectedItems.Count
      if ($n -ne 1) { & $pvLine $(if ($n) { "$n references selected" } else { 'Click a reference to see it here.' }) $Font $Muted $null; return }
      $p = ConvertFrom-Json (Invoke-Reader 'rsPreview' @([string]$Script:ListText, [string]$lv.SelectedItems[0].Tag))
      if ($p.error) { & $pvLine ('Could not show it: ' + [string]$p.error) $Font $Muted $null; return }
      # title, authors, journal line: one text box, as tall as its text
      $rt = New-Object System.Windows.Forms.RichTextBox
      $rt.ReadOnly = $true; $rt.BorderStyle = 'None'; $rt.BackColor = [System.Drawing.Color]::White; $rt.ScrollBars = 'None'
      $rt.DetectUrls = $false; $rt.TabStop = $false; $rt.WordWrap = $true; $rt.Cursor = [System.Windows.Forms.Cursors]::Arrow
      $rt.Width = & $pvWidth; $rt.Height = [int](20 * $Scale); $rt.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, [int](8 * $Scale))
      $rt.Add_ContentsResized({ param($s, $e) $s.Height = $e.NewRectangle.Height + [int](4 * $Scale) })
      $put = { param([string]$text, $font) $at = $rt.TextLength; $rt.AppendText($text); $rt.Select($at, $text.Length); $rt.SelectionFont = $font; $rt.SelectionColor = $Ink }
      & $put ([string]$p.title) $pvTitle
      if ($p.who) { & $put ("`n`n" + [string]$p.who) $Font }
      if ($p.container -or $p.rest) {
        & $put "`n`n" $Font
        if ($p.container) { & $put ([string]$p.container) $pvItalic; if ($p.rest) { & $put ' ' $Font } }
        & $put ([string]$p.rest) $Font
      }
      $rt.Select(0, 0)
      $pv.Controls.Add($rt)
      $links = @($p.links | Where-Object { $_ })
      for ($i = 0; $i -lt $links.Count; $i++) {
        $l = $links[$i]; $last = ($i -eq $links.Count - 1)
        if ($l.url -and [string]$l.url -ne [string]$l.label) {
          & $pvLine ([string]$l.label) $Font $Ink $null 0
          & $pvLine ([string]$l.url) $pvLink $linkBlue ([string]$l.url) $(if ($last) { 10 } else { 4 })
        } elseif ($l.url) { & $pvLine ([string]$l.label) $pvLink $linkBlue ([string]$l.url) $(if ($last) { 10 } else { 4 }) }
        else { & $pvLine ([string]$l.label) $Font $Ink $null $(if ($last) { 10 } else { 4 }) }
      }
      $tops = @($p.topics | Where-Object { $_ })
      if ($tops.Count) { & $pvLine 'TOPICS' $pvHead $Muted $null 2; & $pvLine ($tops -join ', ') $Font $Ink $null 10 }
      if ($p.pdf -or $p.rec) {
        & $pvLine 'FILES' $pvHead $Muted $null 2
        if ($p.pdf) { & $pvLine 'Open PDF' $pvLink $linkBlue $doOpen 2 }
        if ($p.rec) { & $pvLine 'Open citation file' $pvLink $linkBlue $doOpenRec 2 }
      }
    } finally { $pv.ResumeLayout() }
  }
  $pv.Add_SizeChanged({ & $preview })

  $close = New-Btn 'Close' (Pt 824 (540 - 40)) 84 'normal'; $close.Anchor = 'Bottom, Right'
  $close.DialogResult = 'Cancel'; $d.CancelButton = $close; $d.Controls.Add($close)

  # sorting: click a heading to sort by it, click it again to reverse; opens newest added first
  $Script:ListRows = @(); $Script:ListText = ''; $Script:ListSortBy = 7; $Script:ListSortDesc = $true
  $sortKeys = @('year', 'author', 'title', 'journal', 'pdf', 'rec', 'folders', 'added')
  $load = {
    $Script:ListRows = @(); $Script:ListText = [string](Read-TextFile $path)
    try { $rows = ConvertFrom-Json (Invoke-Reader 'rsList' @($Script:ListText)); if ($rows) { $Script:ListRows = @($rows) } } catch { }   # not piped: piping keeps the whole list as one item
  }
  $show = {
    $needle = $q.Text.Trim().ToLower()
    $lv.BeginUpdate(); $lv.Items.Clear()
    $shown = 0
    $rows = $Script:ListRows
    if ($Script:ListSortBy -ge 0) {
      $key = $sortKeys[$Script:ListSortBy]
      $full = @($rows | Where-Object { [string]$_.$key })            # empty ones last, either way
      $empty = @($rows | Where-Object { -not [string]$_.$key })
      $rows = @($full | Sort-Object -Property @{ Expression = { [string]$_.$key } } -Descending:$Script:ListSortDesc) + $empty
    }
    foreach ($r in $rows) {
      if ($needle -and -not (($r.title + ' ' + $r.author + ' ' + $r.journal + ' ' + $r.year + ' ' + $r.folders).ToLower().Contains($needle))) { continue }
      $it = New-Object System.Windows.Forms.ListViewItem([string]$r.year)
      [void]$it.SubItems.Add([string]$r.author); [void]$it.SubItems.Add([string]$r.title); [void]$it.SubItems.Add([string]$r.journal)
      [void]$it.SubItems.Add($(if ($r.pdf) { 'PDF' } elseif ([int]$r.supp) { [string][char]0x2014 } else { '' }) + $(if ([int]$r.supp) { ' +' + $r.supp } else { '' }))
      [void]$it.SubItems.Add($(if ($r.rec) { 'cite' } else { '' }))
      [void]$it.SubItems.Add([string]$r.folders)
      $ad = [string]$r.added; [void]$it.SubItems.Add($(if ($ad.Length -ge 10) { $ad.Substring(0, 10) } else { $ad }))
      $it.Tag = [string]$r.id; $it.ToolTipText = (@([string]$r.pdf, [string]$r.rec) | Where-Object { $_ }) -join '   '
      [void]$lv.Items.Add($it); $shown++
    }
    $lv.EndUpdate()
    if (-not $SortListError) { $lv.SetSortArrow($Script:ListSortBy, $Script:ListSortDesc) }
    $total = $Script:ListRows.Count
    $cnt.Text = if ($needle) { "$shown of $total shown" } else { "$total reference" + $(if ($total -eq 1) { '' } else { 's' }) }
    foreach ($b in $del, $edit, $attach, $openPdf, $attachRec, $openRec) { $b.Enabled = $false }
    & $preview
  }
  & $load; & $show
  $q.Add_TextChanged({ & $show })
  $lv.Add_ColumnClick({ param($sender, $e)
    if ($Script:ListSortBy -eq $e.Column) { $Script:ListSortDesc = -not $Script:ListSortDesc } else { $Script:ListSortBy = $e.Column; $Script:ListSortDesc = $false }
    & $show
  })
  $lv.Add_SelectedIndexChanged({
    $n = $lv.SelectedItems.Count
    $del.Enabled = $n -gt 0
    $attach.Enabled = $n -eq 1; $edit.Enabled = $n -eq 1; $attachRec.Enabled = $n -eq 1
    $openPdf.Enabled = $n -eq 1 -and $lv.SelectedItems[0].SubItems[4].Text
    $openRec.Enabled = $n -eq 1 -and $lv.SelectedItems[0].SubItems[5].Text
    & $preview
  })
  $pdfOf = { param($id) $row = @($Script:ListRows | Where-Object { $_.id -eq $id })[0]; if ($row -and $row.pdf) { Join-Path (Split-Path -Parent $path) ([string]$row.pdf -replace '/', '\') } else { $null } }
  $doOpen = {
    if ($lv.SelectedItems.Count -ne 1) { return }
    $file = & $pdfOf ([string]$lv.SelectedItems[0].Tag)
    if (-not $file) { return }
    if (Test-Path -LiteralPath $file) { Start-Process -FilePath $file }
    else { [void](Show-Message @($d, ("The PDF is not where the library expects it:`r`n$file`r`n`r`nIf the library was moved, move its Papers folder with it."), $AppName)) }
  }
  $openPdf.Add_Click($doOpen)
  # the reference's citation file: opened with the program Windows uses for it, else with Notepad
  $doOpenRec = {
    if ($lv.SelectedItems.Count -ne 1) { return }
    $row = @($Script:ListRows | Where-Object { $_.id -eq [string]$lv.SelectedItems[0].Tag })[0]
    if (-not $row -or -not $row.rec) { return }
    $file = Join-Path (Split-Path -Parent $path) ([string]$row.rec -replace '/', '\')
    if (-not (Test-Path -LiteralPath $file)) { [void](Show-Message @($d, ("The citation file is not where the library expects it:`r`n$file`r`n`r`nIf the library was moved, move its $RecordsFolderName folder with it."), $AppName)); return }
    try { Start-Process -FilePath $file } catch { Start-Process notepad.exe -ArgumentList ('"' + $file + '"') }
  }
  $openRec.Add_Click($doOpenRec)
  # a citation file for the reference, chosen by hand: kept in CitationFiles under the reference's name, and recorded
  $attachRec.Add_Click({
    if ($lv.SelectedItems.Count -ne 1) { return }
    $id = [string]$lv.SelectedItems[0].Tag
    if ($lv.SelectedItems[0].SubItems[5].Text) {
      $a = (Show-Message @($d, 'This reference already has a citation file. Replace it with another one?', $AppName, 'YesNo', 'Question', 'Button2'))
      if ($a -ne 'Yes') { return }
    }
    $o = New-Object System.Windows.Forms.OpenFileDialog
    $o.Title = 'Choose the citation file for: ' + $lv.SelectedItems[0].SubItems[2].Text
    $o.Filter = 'Citation files|*.nbib;*.ris;*.bib;*.enw;*.xml;*.txt|All files|*.*'; $o.InitialDirectory = $WatchFolder
    if ($o.ShowDialog($d) -ne 'OK') { return }
    try {
      $info = ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @((Read-TextFile $path), $id))
      $target = Copy-NextToLibrary $o.FileName $path $RecordsFolderName ((Get-NameBase $info) + [IO.Path]::GetExtension($o.FileName))
      $rel = $RecordsFolderName + '/' + (Split-Path -Leaf $target)
      Write-Library $path (Invoke-Reader 'rsSetRecord' @((Read-TextFile $path), $id, $rel))
      Add-Log ('Citation file kept: ' + $rel + '  (' + [string]$info.label + ')')
      & $load; & $show
      foreach ($it in $lv.Items) { if ([string]$it.Tag -eq $id) { $it.Selected = $true; $it.EnsureVisible() } }
    } catch { [void](Show-Message @($d, ('Could not attach the citation file: ' + $_.Exception.Message), $AppName)) }
  })
  # Edit: the reference in the Add by hand form, filled in; Save changes it in the library
  $doEdit = {
    if ($lv.SelectedItems.Count -ne 1) { return }
    $id = [string]$lv.SelectedItems[0].Tag
    $saved = Show-HandForm '' $null $d -EditId $id
    if ($saved) {
      & $load; & $show
      foreach ($it in $lv.Items) { if ([string]$it.Tag -eq $id) { $it.Selected = $true; $it.EnsureVisible() } }
    }
  }
  $edit.Add_Click($doEdit)
  $lv.Add_DoubleClick($doEdit)
  $attach.Add_Click({
    if ($lv.SelectedItems.Count -ne 1) { return }
    $id = [string]$lv.SelectedItems[0].Tag
    if ($lv.SelectedItems[0].SubItems[4].Text) {
      $a = (Show-Message @($d, 'This reference already has a PDF. Replace it with another one?', $AppName, 'YesNo', 'Question', 'Button2'))
      if ($a -ne 'Yes') { return }
    }
    $o = New-Object System.Windows.Forms.OpenFileDialog
    $o.Title = 'Choose the PDF for: ' + $lv.SelectedItems[0].SubItems[2].Text; $o.Filter = 'PDF files (*.pdf)|*.pdf'
    if ($o.ShowDialog($d) -ne 'OK') { return }
    try {
      $f = [pscustomobject]@{ path = $o.FileName; name = (Split-Path -Leaf $o.FileName); hash = (Get-FileHash -LiteralPath $o.FileName -Algorithm SHA256).Hash.ToLower(); action = 'attach'; id = $id; label = $lv.SelectedItems[0].SubItems[2].Text }
      Complete-PdfFinding $f $path $true
      & $load; & $show
    } catch { [void](Show-Message @($d, ('Could not attach the PDF: ' + $_.Exception.Message), $AppName)) }
  })
  $doDelete = {
    $ids = @($lv.SelectedItems | ForEach-Object { [string]$_.Tag })
    if (-not $ids.Count) { return }
    $what = if ($ids.Count -eq 1) { '"' + $lv.SelectedItems[0].SubItems[2].Text + '"' } else { "these $($ids.Count) references" }
    $a = (Show-Message @($d, ("Delete $what from the library `"$(Get-LibraryName $path)`"?`r`n`r`nThis can't be undone. Documents that already cite them keep their copy."), $AppName, 'YesNo', 'Warning', 'Button2'))
    if ($a -ne 'Yes') { return }
    try {
      $r = ConvertFrom-Json (Invoke-Reader 'rsDelete' @((Read-TextFile $path), ($ids -join "`n")))
      if ($r.error) { throw [string]$r.error }
      Write-Library $path ([string]$r.library)
      Add-Log ("Deleted $($r.removed) reference" + $(if ($r.removed -eq 1) { '' } else { 's' }) + ' from "' + (Get-LibraryName $path) + '"')
      & $load; & $show
    } catch { [void](Show-Message @($d, ('Could not delete: ' + $_.Exception.Message), $AppName)) }
  }
  $del.Add_Click($doDelete)
  $lv.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Delete') { & $doDelete } })
  $d.Add_Shown({ $q.Focus(); if (-not $SortListError) { $lv.SetSortArrow($Script:ListSortBy, $Script:ListSortDesc) } })
  [void]$d.ShowDialog($Form)
  $d.Dispose()
  Fill-LibraryBox
}
$btnList.Add_Click({ Show-LibraryList })

# ---------------------------------------------------------------- the library in use
function Get-CurrentLibrary { $r = @(Get-RecentLibraries); if ($r.Count) { return $r[0] }; return $null }
function Need-Library($owner) {
  $lib = Get-CurrentLibrary
  if (-not $lib) { [void](Show-Message @($owner, 'First choose a library on the Library tab (New..., or Open...).', $AppName)) }
  return $lib
}
# Adds references (a JSON list) to the library; returns the reader's answer (added, already, ids).
function Add-ToLibrary([string]$lib, [string]$itemsJson) {
  $r = ConvertFrom-Json (Invoke-Reader 'rsAdd' @((Read-TextFile $lib), $itemsJson))
  Write-Library $lib ([string]$r.library)
  $libName = Get-LibraryName $lib
  foreach ($x in @($r.labelsAdded)) { if ($x) { Add-Log ('Added to "' + $libName + '": ' + $x) } }
  foreach ($x in @($r.labelsAlready)) { if ($x) { Add-Log ('Already in "' + $libName + '", not added again: ' + $x) } }
  # each reference's own record from a citation file: kept now that the reference is in (unless it has one already)
  foreach ($x in @(ConvertFrom-Json (Invoke-Reader 'rsRecordTexts' @($itemsJson)))) {
    if ($null -eq $x -or $null -eq $x.i) { continue }
    try { Keep-CitationRecord $lib ([string]@($r.ids)[[int]$x.i]) ([string]$x.text) ([string]$x.ext) }
    catch { Add-Log ('Could not keep a citation record: ' + $_.Exception.Message) }
  }
  return $r
}
# One reference's citation record, kept in CitationFiles under the reference's name and recorded on it.
# A reference that already has a citation file keeps it: the new record is not kept (as for PDFs).
function Keep-CitationRecord([string]$lib, [string]$id, [string]$text, [string]$ext) {
  if (-not $id) { return }
  $info = ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @((Read-TextFile $lib), $id))
  if ($info.rec) { Add-Log ('Citation file not kept (its reference already has one): ' + [string]$info.label); return }
  $dir = Join-Path (Split-Path -Parent $lib) $RecordsFolderName
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $base = Get-NameBase $info; if (-not $ext) { $ext = '.txt' }
  $target = Join-Path $dir ($base + $ext); $n = 2
  while (Test-Path -LiteralPath $target) { $target = Join-Path $dir ("$base ($n)$ext"); $n++ }
  [IO.File]::WriteAllText($target, $text, $Utf8NoBom)
  $rel = $RecordsFolderName + '/' + (Split-Path -Leaf $target)
  Write-Library $lib (Invoke-Reader 'rsSetRecord' @((Read-TextFile $lib), $id, $rel))
  Add-Log ('Citation file kept: ' + $rel)
}
# A citation file's references, each carrying its own record (cut at the record boundaries, copied as it is).
# -> @{ items; whole } ; whole = $true when it cannot be cut cleanly (then the file is kept whole, as one)
function Get-CitationItems([string]$path, [string]$text) {
  $s = ConvertFrom-Json (Invoke-Reader 'rsSplitRecords' @($text))
  if ($s.ok) {
    $ext = [IO.Path]::GetExtension($path)
    return @{ whole = $false; items = @(@($s.pieces) | ForEach-Object { [string](Invoke-Reader 'rsAttachRecordText' @([string]$_.itemJson, [string]$_.text, $ext)) }) }
  }
  return @{ whole = $true; items = @(@(ConvertFrom-Json (Invoke-Reader 'rsParsedCandidates' @())) | Where-Object { $_.itemJson } | ForEach-Object { [string]$_.itemJson }) }
}
function New-Dialog([string]$title, [int]$w, [int]$h) {
  $d = New-Object System.Windows.Forms.Form
  $d.Text = $title; $d.Font = $Font; $d.AutoScaleMode = 'None'; $d.BackColor = $Page
  $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
  $d.StartPosition = 'CenterParent'; $d.ShowInTaskbar = $false; $d.ClientSize = (Sz $w $h)
  if ($Form.Icon) { $d.Icon = $Form.Icon }
  return $d
}
function Get-Plural([int]$n, [string]$word) { return "$n $word" + $(if ($n -eq 1) { '' } else { 's' }) }

# ---------------------------------------------------------------- add by hand (same types as the Word panel)
$HandTypes = [ordered]@{ 'article-journal' = 'Journal article'; 'book' = 'Book'; 'chapter' = 'Book chapter'; 'paper-conference' = 'Conference paper'
  'thesis' = 'Thesis'; 'report' = 'Report'; 'webpage' = 'Web page'; 'document' = 'Other' }
$HandFields = @{
  'article-journal'  = @('title', 'authors', 'year', 'container-title|Journal', 'volume', 'issue', 'page', 'DOI', 'PMID')
  'book'             = @('title', 'authors', 'editors', 'year', 'publisher', 'publisher-place', 'edition', 'collection-title', 'ISBN', 'DOI')
  'chapter'          = @('title|Chapter title', 'authors', 'editors', 'container-title|Book title', 'collection-title', 'year', 'publisher', 'publisher-place', 'page', 'edition', 'DOI')
  'paper-conference' = @('title', 'authors', 'container-title|Conference or proceedings', 'year', 'page', 'publisher-place', 'publisher', 'DOI')
  'thesis'           = @('title', 'authors|Author', 'year', 'genre', 'publisher|University', 'publisher-place', 'URL', 'DOI')
  'webpage'          = @('title|Page title', 'authors|Authors or organisation', 'container-title|Website', 'year|Date published', 'URL', 'accessed')
  'report'           = @('title', 'authors|Authors or organisation', 'year', 'publisher|Institution', 'number', 'publisher-place', 'URL', 'DOI')
  'document'         = @('title', 'authors', 'year', 'container-title|Published in', 'publisher', 'URL', 'DOI')
}
$FieldLabels = @{ 'title' = 'Title'; 'authors' = 'Authors'; 'editors' = 'Editors'; 'year' = 'Year'; 'container-title' = 'Journal'; 'volume' = 'Volume';
  'issue' = 'Issue'; 'page' = 'Pages'; 'publisher' = 'Publisher'; 'publisher-place' = 'Place'; 'edition' = 'Edition'; 'ISBN' = 'ISBN';
  'collection-title' = 'Series'; 'genre' = 'Thesis type'; 'number' = 'Report number';
  'DOI' = 'DOI'; 'PMID' = 'PMID'; 'URL' = 'Web address'; 'accessed' = 'Accessed'; 'topics' = 'Topics' }
# a short hint shown inside a field's box while it is empty
$FieldHints = @{ 'authors' = 'One per line: Family, Given'; 'editors' = 'One per line: Family, Given'; 'topics' = 'One per line'; 'genre' = 'e.g. Ph.D. Thesis' }

# A hint inside an empty box (grey; gone as soon as something is typed). A label on the box: no C# needed.
function Add-BoxHint($t, [string]$text) {
  $h = New-Object System.Windows.Forms.Label
  $h.Text = $text; $h.ForeColor = Rgb 148 163 184; $h.BackColor = [System.Drawing.Color]::White; $h.AutoSize = $true
  $h.Location = New-Object System.Drawing.Point([int](1 * $Scale), [int](1 * $Scale)); $h.Cursor = [System.Windows.Forms.Cursors]::IBeam
  $h.Tag = $t; $h.Add_Click({ $this.Tag.Focus() })
  $t.Controls.Add($h)
  $sync = { $h.Visible = -not $t.Text }.GetNewClosure()
  $t.Add_TextChanged($sync); & $sync
}
# Shows the form for one type; adds the reference. Returns its id, or $null if cancelled.
# Editing (0.9.40): with -EditId the form opens filled with that reference of the library and Save changes it there
# (returns $true); with -EditItemJson it opens filled with a possible paper for a PDF and Save gives back the edited
# paper ({itemJson, label}) without touching the library. Only the fields whose text is changed are changed.
# -ReviewItemJson: "Review before adding" for one reference: the form shows it (edit it, choose the library);
# Add sends it in (an empty must field asks first), Don't add leaves it out. -SourceText says where it came from.
function Show-HandForm([string]$type, $prefill, $owner, [string]$EditId = '', [string]$EditItemJson = '', [string]$ReviewItemJson = '', [string]$SourceText = '') {
  if (-not $owner) { $owner = $Form }
  $lib = Need-Library $owner; if (-not $lib) { return $null }
  if (-not $prefill) { $prefill = @{} }
  $reviewing = [bool]$ReviewItemJson
  if ($reviewing) { $EditItemJson = $ReviewItemJson }
  $editing = [bool]($EditId -or $EditItemJson)
  $Script:HandId = $null; $Script:HandEdit = $null
  if ($editing) {
    $fj = if ($EditId) { Invoke-Reader 'rsItemFields' @([string](Read-TextFile $lib), [string]$EditId) } else { Invoke-Reader 'rsFieldsOfItem' @([string]$EditItemJson) }
    $fo = ConvertFrom-Json $fj
    if ($fo.error) { [void](Show-Message @($owner, ('Could not open the reference: ' + $fo.error), $AppName)); return $null }
    $prefill = @{}; foreach ($p in $fo.PSObject.Properties) { $prefill[$p.Name] = [string]$p.Value }
    $type = [string]$prefill['type']
  }
  # the reference's own type is kept; a type the form has no fields for uses the fields of "Other"
  $keepType = $type
  while ($true) {
    $formType = if ($HandFields.Contains($type)) { $type } else { 'document' }
    $specs = @($HandFields[$formType]); $boxes = [ordered]@{}
    if ($EditId) { $specs += 'topics' }   # a reference of the library: its topics too (one per line)
    $multi = @('authors', 'editors', 'topics')
    # the must fields of this type: a * by the label, and an amber edge round an empty must box
    $musts = @(ConvertFrom-Json (Invoke-Reader 'rsMustFields' @([string]$formType)))
    $mustKeys = @{}; foreach ($m in $musts) { foreach ($k in @($m.keys)) { $mustKeys[[string]$k] = $true } }
    $edges = @{}
    # Grouped: What, Who, Where published, Identifiers (then Topics, and Library when reviewing). Hints show inside the
    # boxes while they are empty. The footer says which must fields are empty; its button then reads "Add anyway".
    $groupOrder = @('What', 'Who', 'Where published', 'Identifiers', 'Topics')
    $groupOf = { param($k) switch ($k) { 'title' { 'What' } { $_ -in 'authors', 'editors' } { 'Who' } { $_ -in 'DOI', 'PMID', 'ISBN', 'URL', 'accessed' } { 'Identifiers' } 'topics' { 'Topics' } default { 'Where published' } } }
    $title = if ($reviewing) { 'RefSmith - add this to a citation library?' } elseif ($editing) { 'RefSmith - edit reference' } else { 'RefSmith - add ' + $HandTypes[$type].ToLower() }
    $bandTitle = if ($reviewing) { 'Add this to a citation library?' } elseif ($editing) { 'Edit reference' } else { 'Add ' + $HandTypes[$type].ToLower() }
    $d = New-Dialog $title 560 400
    $d.BackColor = [System.Drawing.Color]::White
    $band = New-HeadBand $d $bandTitle '' $(if ($formType -ne $type -and $editing) { 'type: ' + $type } else { '' })
    $y = $band.height + 10
    $addGroup = { param([string]$name)
      $g = New-Label $name.ToUpper() (Pt 14 ($y + 6)) $null; $g.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 7.5); $g.ForeColor = $Muted; $d.Controls.Add($g)
      $script:formY = $y + 26
    }
    $typeBox = $null
    foreach ($grp in $groupOrder) {
      $inGroup = @($specs | Where-Object { (& $groupOf $_.Split('|')[0]) -eq $grp })
      if (-not $inGroup.Count -and -not ($grp -eq 'What' -and $editing)) { continue }
      & $addGroup $grp; $y = $script:formY
      if ($grp -eq 'What' -and $editing) {
        $d.Controls.Add((New-Label 'Type' (Pt 14 ($y + 3)) $null))
        $typeBox = New-Object System.Windows.Forms.ComboBox; $typeBox.DropDownStyle = 'DropDownList'; $typeBox.Location = (Pt 150 $y); $typeBox.Width = [int](200 * $Scale)
        $keys = @($HandTypes.Keys)
        foreach ($k in $keys) { [void]$typeBox.Items.Add($HandTypes[$k]) }
        if ($HandFields.Contains($type)) { $typeBox.SelectedIndex = [array]::IndexOf($keys, $type) }
        else { [void]$typeBox.Items.Add($type); $typeBox.SelectedIndex = $typeBox.Items.Count - 1 }   # its own type, shown as it is
        $d.Controls.Add($typeBox)
        $y += 32
      }
      foreach ($sp in $inGroup) {
        $key = $sp.Split('|')[0]; $lab = if ($sp.Contains('|')) { $sp.Split('|')[1] } else { $FieldLabels[$key] }
        $l = New-Label $lab (Pt 14 ($y + 3)) $null; $d.Controls.Add($l)
        if ($mustKeys.ContainsKey($key)) {
          $star = New-Label '*' (New-Object System.Drawing.Point(($l.Left + $l.PreferredWidth), $l.Top)) $null; $star.ForeColor = $WarnText; $star.Font = $SemiBold; $d.Controls.Add($star)
        }
        $t = New-Object System.Windows.Forms.TextBox
        $t.Location = (Pt 150 $y); $t.Width = [int](394 * $Scale)
        if ($multi -contains $key) { $t.Multiline = $true; $t.Height = [int](46 * $Scale); $t.ScrollBars = 'Vertical' }
        if ($key -eq 'accessed' -and -not $editing) { $t.Text = (Get-Date).ToString('yyyy-MM-dd') }
        if ($prefill.ContainsKey($key) -and $prefill[$key]) { $t.Text = [string]$prefill[$key] }
        if ($FieldHints.ContainsKey($key)) { Add-BoxHint $t $FieldHints[$key] }
        $d.Controls.Add($t); $boxes[$key] = $t
        if ($mustKeys.ContainsKey($key)) {
          # the edge: an amber panel just behind the box (added after it, so it sits under it)
          $edge = New-Object System.Windows.Forms.Panel; $edge.BackColor = $WarnText; $edge.Visible = $false
          $edge.Location = New-Object System.Drawing.Point(($t.Left - [int](2 * $Scale)), ($t.Top - [int](2 * $Scale)))
          $edge.Size = New-Object System.Drawing.Size(($t.Width + [int](4 * $Scale)), ($t.Height + [int](4 * $Scale)))
          $d.Controls.Add($edge); $edges[$key] = $edge
        }
        $y += $(if ($multi -contains $key) { 54 } else { 30 })
      }
    }
    $libBox = $null
    if ($reviewing) {
      # where it came from, and which library it goes into
      & $addGroup 'Library'; $y = $script:formY
      $d.Controls.Add((New-Label 'Library' (Pt 14 ($y + 3)) $null))
      $libBox = New-Object System.Windows.Forms.ComboBox; $libBox.DropDownStyle = 'DropDownList'; $libBox.Location = (Pt 150 $y); $libBox.Width = [int](394 * $Scale)
      $libs = @(Get-RecentLibraries); foreach ($lp in $libs) { [void]$libBox.Items.Add((Get-LibraryName $lp)) }
      if ($libs.Count) { $libBox.SelectedIndex = 0 }
      $libBox.Tag = $libs
      $libWhere = New-Label ('Folder: ' + (Split-Path -Parent $lib)) (Pt 150 ($y + 28)) (Sz 394 18); $libWhere.ForeColor = $Muted
      $libBox.Add_SelectedIndexChanged({ if ($libBox.SelectedIndex -ge 0) { $libWhere.Text = 'Folder: ' + (Split-Path -Parent @($libBox.Tag)[$libBox.SelectedIndex]) } }.GetNewClosure())
      $src = New-Label ('From: ' + $SourceText) (Pt 150 ($y + 46)) (Sz 394 18); $src.ForeColor = $Muted
      $d.Controls.Add($libBox); $d.Controls.Add($libWhere); $d.Controls.Add($src)
      $y += 68
    }
    # footer: which must fields are empty (amber), or that they are filled; the buttons
    $y += 8
    $foot = New-Object System.Windows.Forms.Panel
    $foot.BackColor = Rgb 244 244 244; $foot.Location = (Pt 0 $y); $foot.Size = (Sz 560 50)
    $foot.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
    $d.Controls.Add($foot)
    $d.ClientSize = (Sz 560 ($y + 50))
    $mustNote = New-Label '' (Pt 14 8) (Sz 320 34); $mustNote.AutoEllipsis = $false; $mustNote.Font = $Small; $foot.Controls.Add($mustNote)
    $adding = -not $editing -or $reviewing
    $okText = if ($reviewing) { 'Add' } elseif ($editing) { 'Save' } else { 'Add' }
    $ok = New-Btn $okText (Pt 346 10) 110 'gold'
    $no = New-Btn $(if ($reviewing) { "Don't add" } else { 'Cancel' }) (Pt 462 10) 84 'normal'; $no.DialogResult = 'Cancel'
    $foot.Controls.Add($ok); $foot.Controls.Add($no); $d.CancelButton = $no
    # an empty must box gets its edge (for "Authors or Editors": both, until one is filled); the footer says which
    $showEdges = {
      $empty = @()
      foreach ($m in $musts) {
        $ks = @(@($m.keys) | ForEach-Object { [string]$_ } | Where-Object { $boxes.Contains($_) })
        $isEmpty = $ks.Count -and -not @($ks | Where-Object { $boxes[$_].Text.Trim() }).Count
        foreach ($k in $ks) { if ($edges.ContainsKey($k)) { $edges[$k].Visible = $isEmpty } }
        if ($isEmpty) { $empty += [string]$m.label }
      }
      if ($empty.Count) {
        $mustNote.Text = $(if ($empty.Count -eq 1) { '1 must field empty: ' } else { "$($empty.Count) must fields empty: " }) + ($empty -join ', ')
        $mustNote.ForeColor = $WarnText
      } else { $mustNote.Text = 'All must fields (*) are filled.'; $mustNote.ForeColor = $Muted }
      if ($adding) { $ok.Text = $(if ($empty.Count) { 'Add anyway' } else { 'Add' }); $ok.Invalidate() }
    }.GetNewClosure()
    foreach ($k in @($boxes.Keys)) { $boxes[$k].Add_TextChanged($showEdges) }
    & $showEdges
    $Script:HandRetype = $null
    if ($typeBox) {
      # another type: the form is shown again with that type's fields; what was typed is kept
      $typeBox.Add_SelectionChangeCommitted({
        $keys = @($HandTypes.Keys); $i = $typeBox.SelectedIndex
        if ($i -ge 0 -and $i -lt $keys.Count -and $keys[$i] -ne $type) {
          foreach ($k in $boxes.Keys) { $prefill[$k] = $boxes[$k].Text }
          $Script:HandRetype = $keys[$i]; $d.DialogResult = 'Retry'; $d.Close()
        }
      })
    }
    $ok.Add_Click({
      if (-not $boxes['title'].Text.Trim()) { [void](Show-Message @($d, 'A title is needed.', $AppName)); return }
      $fields = [ordered]@{ type = $(if ($editing -and -not $HandFields.Contains($type)) { $keepType } else { $type }) }
      foreach ($k in $boxes.Keys) { $fields[$k] = $boxes[$k].Text }
      $fieldsJson = [string](ConvertTo-Json -InputObject $fields -Compress)
      try {
        if ($EditId) {
          $r = ConvertFrom-Json (Invoke-Reader 'rsUpdateItem' @([string](Read-TextFile $lib), [string]$EditId, $fieldsJson))
          if ($r.error) { throw [string]$r.error }
          Write-Library $lib ([string]$r.library)
          Add-Log ('Edited in "' + (Get-LibraryName $lib) + '": ' + [string]$r.label)
          $Script:HandEdit = $true
        } elseif ($reviewing) {
          # the reference as corrected here; an empty must field asks first; then it goes in, to the library chosen
          $r = ConvertFrom-Json (Invoke-Reader 'rsEditItem' @([string]$ReviewItemJson, $fieldsJson))
          if ($r.error) { throw [string]$r.error }
          # "Add" with must fields the reader finds empty: the footer says which and the button becomes "Add anyway"
          $miss = [string](Invoke-Reader 'rsMissing' @([string]$r.itemJson))
          if ($miss -and $ok.Text -ne 'Add anyway') { $mustNote.Text = 'Must fields empty: ' + $miss; $mustNote.ForeColor = $WarnText; $ok.Text = 'Add anyway'; $ok.Invalidate(); return }
          $to = $(if ($libBox -and $libBox.SelectedIndex -ge 0) { @($libBox.Tag)[$libBox.SelectedIndex] } else { $lib })
          if ($to -ne $lib) { Set-RecentLibrary $to; Add-Log ('Library: "' + (Get-LibraryName $to) + '"') }
          [void](Submit-References @([string]$r.itemJson) $to $SourceText $true)
          $Script:HandEdit = 'added'
        } elseif ($EditItemJson) {
          $r = ConvertFrom-Json (Invoke-Reader 'rsEditItem' @([string]$EditItemJson, $fieldsJson))
          if ($r.error) { throw [string]$r.error }
          $Script:HandEdit = [pscustomobject]@{ itemJson = [string]$r.itemJson; label = [string]$r.label }
        } else {
          $arr = [string](Invoke-Reader 'rsMakeItem' @($fieldsJson)); $one = $arr.Substring(1, $arr.Length - 2)   # "[item]" -> item
          $miss = [string](Invoke-Reader 'rsMissing' @($one))
          if ($miss -and $ok.Text -ne 'Add anyway') { $mustNote.Text = 'Must fields empty: ' + $miss; $mustNote.ForeColor = $WarnText; $ok.Text = 'Add anyway'; $ok.Invalidate(); return }
          # the one way in, with "Add anyway" already said
          $res = Submit-References @($one) $lib 'Typed in' $true
          $Script:HandId = [string]@($res.ids)[0]
        }
        $d.DialogResult = 'OK'; $d.Close()
      } catch { [void](Show-Message @($d, ($(if ($editing) { 'Could not save it: ' } else { 'Could not add it: ' }) + $_.Exception.Message), $AppName)) }
    })
    $d.Add_Shown({ $boxes['title'].Focus() })
    if ($owner -ne $Form) { $d.TopMost = $true }
    $answer = $d.ShowDialog($owner); $d.Dispose()
    if ($answer -eq 'Retry' -and $Script:HandRetype) { $type = $Script:HandRetype; $keepType = $type; continue }
    break
  }
  Fill-LibraryBox
  if ($reviewing -and -not $Script:HandEdit) { Add-Log ('Not added (Don''t add): ' + [string](Invoke-Reader 'rsLabel' @([string]$ReviewItemJson))) }
  if ($editing) { return $Script:HandEdit }
  return $Script:HandId
}

# ---------------------------------------------------------------- the one way in
# Every source hands its references here (PDFs come through Process-Pdfs, then the same Finish-Pdfs).
# Already in the library -> merged into it (it only gains empty fields), not added again. The rest go through the
# gate (PubMed fills empty must fields; the verdict is kept with each), then follow the source's own choice:
#   'auto'   (Add without asking): ok ones go in; ones that need you open the review (only those)
#   'review' (Review before adding): one reference opens in its form (edit it, choose the library); several open the review
# $accept: the person has already said yes ("Add anyway" in a form): added as they are.
# $mode: 'manual' (you added it) or 'watch' (downloaded). -> @{ ids; added; already; waiting }
function Submit-References($items, [string]$lib, [string]$source, [bool]$accept = $false, [string]$how = 'auto', [string]$mode = 'manual') {
  $items = @($items | Where-Object { $_ })
  $out = @{ ids = @(); added = 0; already = 0; waiting = 0 }
  if (-not $items.Count) { return $out }
  $libName = Get-LibraryName $lib
  $exist = @(ConvertFrom-Json (Invoke-Reader 'rsExisting' @([string](Read-TextFile $lib), ('[' + ($items -join ',') + ']'))))
  $merge = @(); $new = @()
  for ($i = 0; $i -lt $items.Count; $i++) {
    $j = [string]$items[$i]
    if ($exist[$i]) { $merge += $j; continue }
    $p = Complete-FromPubMed $j
    if ($p) { if ($p.itemJson) { $j = [string]$p.itemJson }; Add-Log ([string](Invoke-Reader 'rsLabel' @($j)) + ': ' + [string]$p.note) }
    $new += $j
  }
  if ($accept) { $take = @($merge + $new); foreach ($j in $new) { $m = [string](Invoke-Reader 'rsMissing' @($j)); if ($m) { Add-Log ('Added although ' + $m + ' ' + $(if ($m -match ',') { 'are' } else { 'is' }) + ' missing (you chose Add anyway)') } } }
  else { $take = @($merge) }
  if ($take.Count) {
    $r = Add-ToLibrary $lib ('[' + ($take -join ',') + ']')
    $out.ids = @($r.ids); $out.added = [int]$r.added; $out.already = [int]$r.already
    if (-not $new.Count -or $accept) {
      $msg = if ($out.added) { (Get-Plural $out.added 'reference') + ' added to "' + $libName + '"' + $(if ($out.already) { ', ' + $out.already + ' already there' } else { '' }) }
        else { 'Already in "' + $libName + '": ' + (Get-Plural $out.already 'reference') + ', not added again' }
      Show-Notice 'RefSmith' $msg
    } elseif ($out.already) { Add-Log ('Already in "' + $libName + '": ' + (Get-Plural $out.already 'reference') + ' (only empty fields filled)') }
  }
  Fill-LibraryBox
  if ($accept -or -not $new.Count) { return $out }
  $found = @($new | ForEach-Object { New-RefFinding $_ $source })
  # Review before adding, one reference: its form (edit it, choose the library, Add / Don't add)
  if ($how -eq 'review' -and $found.Count -eq 1 -and -not $Script:Review) {
    $owner = if ($Script:Review) { $Script:Review.dialog } else { $Form }
    [void](Show-HandForm '' $null $owner -ReviewItemJson ([string]$found[0].itemJson) -SourceText $source)
    return $out
  }
  Finish-Pdfs $found $mode $lib $how
  $out.waiting = @(Get-ToCheck $lib).Count
  return $out
}
$Script:WantReview = $false
function Open-PendingReview {
  if ($Script:WantReview -and -not $Script:Busy -and -not $Script:Review) { $Script:WantReview = $false; Show-Waiting }
}
# A reference with no PDF, as a finding (so it can wait in To check and show in the review)
function New-RefFinding([string]$itemJson, [string]$source) {
  $f = [pscustomobject]@{ path = $null; name = $source; hash = 'ref:' + [guid]::NewGuid().ToString('N'); action = 'add'; id = ''
    itemJson = $itemJson; label = [string](Invoke-Reader 'rsLabel' @($itemJson)); candidates = @(); clues = $null; cluesJson = '{}'
    note = ''; folders = @(); waiting = ''; supp = $false; paperPdf = $true; tried = @() }
  Set-Verdict $f
  return $f
}

# ---------------------------------------------------------------- add by PMID or DOI
function Show-AddById {
  $lib = Need-Library $Form; if (-not $lib) { return }
  $d = New-Dialog 'RefSmith - add by PMID or DOI' 470 222
  $d.BackColor = [System.Drawing.Color]::White
  $band = New-HeadBand $d 'Add by PMID or DOI' '' ''
  $y = $band.height + 12
  $d.Controls.Add((New-Label 'PubMed IDs (PMID) or DOIs, separated by spaces or new lines:' (Pt 14 $y) $null))
  $t = New-Object System.Windows.Forms.TextBox
  $t.Multiline = $true; $t.Location = (Pt 14 ($y + 22)); $t.Size = (Sz 442 86); $t.ScrollBars = 'Vertical'
  $d.Controls.Add($t)
  $foot = New-Object System.Windows.Forms.Panel
  $foot.BackColor = Rgb 244 244 244; $foot.Location = (Pt 0 172); $foot.Size = (Sz 470 50)
  $foot.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
  $d.Controls.Add($foot)
  $no = New-Btn 'Cancel' (Pt 248 10) 82 'normal'; $no.DialogResult = 'Cancel'
  $ok = New-Btn 'Fetch and add' (Pt 336 10) 120 'gold'; $ok.DialogResult = 'OK'
  $foot.Controls.Add($no); $foot.Controls.Add($ok); $d.CancelButton = $no
  $answer = $d.ShowDialog($Form); $raw = $t.Text; $d.Dispose()
  if ($answer -ne 'OK' -or -not $raw.Trim()) { return }
  $pmids = @(); $dois = @(); $bad = @()
  foreach ($tok in ($raw -split '[\s,;]+' | Where-Object { $_ })) {
    if ($tok -match '^(pmid:?)?(\d{4,9})$') { $pmids += $Matches[2] }
    elseif ($tok -match '(10\.\d{4,9}/\S+)') { $dois += ($Matches[1] -replace '[.,;)\]]+$', '') }
    else { $bad += $tok }
  }
  $old = $Form.Cursor; $Form.Cursor = 'WaitCursor'; $Status.Text = 'Fetching from PubMed and Crossref...'; [System.Windows.Forms.Application]::DoEvents()
  $items = @(); $failed = @() + $bad
  try {
    if ($pmids.Count) {
      try {
        $txt = Get-WebText ('https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=pubmed&rettype=medline&retmode=text&tool=refsmith&id=' + ($pmids -join ','))
        $p = ConvertFrom-Json (Invoke-Reader 'rsParse' @($txt))
        if ([int]$p.count -ge 1) {
          foreach ($c in @(ConvertFrom-Json (Invoke-Reader 'rsParsedCandidates' @()))) { if ($c.itemJson) { $items += [string]$c.itemJson } }
          if ([int]$p.count -lt $pmids.Count) { $failed += ('' + ($pmids.Count - [int]$p.count) + ' of the PMIDs') }
        } else { $failed += $pmids }
      } catch { $failed += $pmids; Add-Log ('PubMed could not be reached: ' + $_.Exception.Message) }
    }
    foreach ($doi in $dois) {
      try {
        $j = Get-WebText ('https://api.crossref.org/works/' + (ConvertTo-UrlDoi $doi))
        $items += [string](ConvertFrom-Json (Invoke-Reader 'rsFromCrossrefChecked' @($j, '{}'))).itemJson
      } catch { $failed += $doi }
    }
  } finally { $Form.Cursor = $old; Update-Status }
  # the one way in: added (with the notice), or waiting for your attention (the review opens)
  $res = Submit-References $items $lib 'PMID / DOI' $false (Get-Mode 'add') 'manual'
  if ($failed.Count) {
    $msg = (Get-Plural $res.added 'reference') + ' added'
    if ($res.already) { $msg += ', ' + $res.already + ' already in the library' }
    if ($res.waiting) { $msg += ', ' + $res.waiting + ' need your attention' }
    [void](Show-Message @($Form, ($msg + ".`r`n`r`nNot found: " + ($failed -join ', ') + '.'), $AppName))
  }
}

# ---------------------------------------------------------------- PDFs: find the paper, keep the PDF
function Get-SafeFileName([string]$s) {
  $t = (($s -replace '[\\/:*?"<>|\r\n\t]', ' ') -replace '\s+', ' ').Trim(' ', '.')
  if ($t.Length -gt 80) {                                   # cut at a whole word
    $cut = $t.Substring(0, 80); $sp = $cut.LastIndexOf(' ')
    $t = $(if ($sp -gt 40) { $cut.Substring(0, $sp) } else { $cut }).Trim(' ', '.', ',', '-')
  }
  if (-not $t) { $t = 'Paper' }
  return $t
}
# The folders a PDF sat in, below the folder that was chosen or dropped (Asthma\Mouse models -> Asthma, Mouse models).
# Its copy goes into the same folders inside Papers, and the folder names are kept on its reference.
$Script:PdfSubfolders = @{}
function Get-PdfPaths($items) {
  $out = New-Object System.Collections.Generic.List[string]
  foreach ($p in @($items)) {
    if (-not $p) { continue }
    if (Test-Path -LiteralPath $p -PathType Container) {
      $root = (Get-Item -LiteralPath $p).FullName.TrimEnd('\', '/')
      foreach ($f in Get-ChildItem -LiteralPath $p -Recurse -File -Filter '*.pdf' -ErrorAction SilentlyContinue) {
        $out.Add($f.FullName)
        $sub = $f.DirectoryName.Substring([Math]::Min($root.Length, $f.DirectoryName.Length)).Trim('\', '/')
        $Script:PdfSubfolders[$f.FullName] = @($sub -split '[\\/]' | Where-Object { $_ })
      }
    } elseif ($p -match '\.pdf$') { $out.Add([string]$p) }
  }
  return ,$out.ToArray()
}
function Get-PdfFolders([string]$path) { if ($Script:PdfSubfolders.ContainsKey($path)) { return @($Script:PdfSubfolders[$path]) } else { return @() } }

# ---------------------------------------------------------------- PDFs: reading and deciding (as PdfTest-11 / PdfTest-JS-11)
# The PDF is read by refsmith-pdf.js (the DOI, title, authors, ISBN, PII); Crossref is asked about the DOIs found
# (then the PII, the ISBN, the title) and a record counts as this paper only if its title and authors are printed in it.
function Read-PdfJs([string]$path) {
  $bytes = [IO.File]::ReadAllBytes($path)
  return (ConvertFrom-Json (Invoke-Reader 'rsPdfOpen' @([string][Convert]::ToBase64String($bytes), [string]$path)))
}
# Crossref, as PdfTest-11 asks it: the record; $null when Crossref does not know it (404); 'FAILED' when it could not
# be reached after 5 tries. The waits use Wait-Briefly so the window stays responsive.
$Script:CrWeb = @{}; $Script:CrNextAt = [DateTime]::MinValue; $Script:WebDown = $false
function Get-Crossref([string]$url) {
  if ($Script:CrWeb.ContainsKey($url)) { return $Script:CrWeb[$url] }
  if ($Script:CrWeb.Count -gt 500) { $Script:CrWeb.Clear() }
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
  $wait = 1
  for ($try = 0; $try -lt 5; $try++) {
    $gap = ($Script:CrNextAt - (Get-Date)).TotalMilliseconds; if ($gap -gt 0) { Wait-Briefly ([int]$gap) }
    $Script:CrNextAt = (Get-Date).AddMilliseconds(250)
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Headers.Add('User-Agent', 'RefSmith citation collector')
    try {
      $j = ConvertFrom-Json ($wc.DownloadString($url))
      $Script:CrWeb[$url] = $j.message; return $j.message
    } catch [System.Net.WebException] {
      $code = 0; if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
      if ($code -eq 404) { $Script:CrWeb[$url] = $null; return $null }
      if ($code -eq 0 -and $try -ge 2) { $Script:WebDown = $true; $Script:FileFailed = $true; return 'FAILED' }
      Wait-Briefly (1000 * $wait); $wait *= 2
    } catch { Wait-Briefly (1000 * $wait); $wait *= 2 }
  }
  $Script:FileFailed = $true
  return 'FAILED'
}
function Get-WorkYear($w) {
  foreach ($k in 'published-print', 'published-online', 'issued', 'created') { $p = $w.$k; if ($p -and $p.'date-parts' -and $p.'date-parts'[0][0]) { return [string]$p.'date-parts'[0][0] } }
  return ''
}
function Get-WorkFamily($w) {
  $a = @($w.author | Where-Object { $_ })
  if ($a.Count) { if ($a[0].family) { return [string]$a[0].family }; if ($a[0].name) { return [string]$a[0].name } }
  $e = @($w.editor | Where-Object { $_ }); if ($e.Count -and $e[0].family) { return [string]$e[0].family }
  return ''
}
# Crossref titles can hold formatting codes (<i>, <sub>, <scp>, <b>) and &amp;: take them out before comparing
function Get-PlainText([string]$t) { $t = [regex]::Replace($t, '<[^>]+>', ''); $t = [System.Net.WebUtility]::HtmlDecode($t); return ([regex]::Replace($t, '\s+', ' ')).Trim() }
function Get-WorkTitle($w) { $t = Get-PlainText ([string](@($w.title) | Select-Object -First 1)); $s = Get-PlainText ([string](@($w.subtitle) | Select-Object -First 1)); if ($s -and $t -notmatch [regex]::Escape($s)) { $t = $t + ': ' + $s }; return $t }
# A supplement's own Crossref record (10.1021/acs.orglett.6b00518.s002) has no authors: use its paper's record
function Get-ParentWork($w) {
  $m = [regex]::Match([string]$w.DOI, '^(10\..+)\.s\d{3}$')
  if (-not $m.Success) { return $w }
  $p = Get-Crossref ('https://api.crossref.org/works/' + (ConvertTo-UrlDoi $m.Groups[1].Value))
  if ($p -and -not ($p -is [string])) { return $p }
  return $w
}
# How well a Crossref record fits what the PDF says: its title, its authors and its DOI are each looked for
# in what was found (title, names) and in the text of the pages read
function Test-Work($w, $r) {
  $title = Get-WorkTitle $w; $fam = Get-WorkFamily $w
  $titleOnPage = ((Invoke-Reader 'rsPdfOnPages' @([int]$r.Id, [string](Get-PlainText ([string](@($w.title) | Select-Object -First 1))))) -eq '1')
  $like = [double](Invoke-Reader 'rsPdfLikeness' @([string]$r.Title, [string]$title))
  $titleOk = $titleOnPage -or $like -ge 0.8
  $fams = @(@($w.author | Where-Object { $_ -and $_.family } | ForEach-Object { [string]$_.family }) | Select-Object -First 40)
  if (-not $fams.Count) { $fams = @(@($w.editor | Where-Object { $_ -and $_.family } | ForEach-Object { [string]$_.family }) | Select-Object -First 40) }
  $inNames = 0; $inText = 0
  if ($fams.Count) { $ai = (Invoke-Reader 'rsPdfAuthorsInText' @([int]$r.Id, [string]($fams -join "`n"))) -split '\|'; $inText = [int]$ai[0]; $inNames = [int]$ai[1] }
  $firstOk = $fam -and ((Invoke-Reader 'rsPdfNameOnPages' @([int]$r.Id, [string]$fam)) -eq '1' -or (Invoke-Reader 'rsPdfNameInText' @([int]$r.Id, [string]$fam)) -eq '1')
  $authorOk = $firstOk -or ($fams.Count -and $inText -ge [Math]::Ceiling($fams.Count / 2))
  if (-not $fams.Count -and $titleOk) { $authorOk = $true }   # Crossref lists no author: the title decides
  $doiOnPage = ((Invoke-Reader 'rsPdfDoiOnPages' @([int]$r.Id, [string]$w.DOI)) -eq '1')
  $verdict = if ($titleOk -and $authorOk) { 'confirmed' } elseif ($titleOk) { 'probable (title matches, authors not seen)' } elseif ($authorOk) { 'probable (authors match, title not seen)' } else { 'disagrees' }
  $check = 'title ' + $(if ($titleOnPage) { 'on page' } elseif ($like -ge 0.8) { 'matches title found' } else { 'not seen' }) +
    '; authors ' + $(if ($fams.Count) { [string]$inText + ' of ' + $fams.Count + ' on page' + $(if ($inNames) { ' (' + $inNames + ' in names found)' } else { '' }) } else { 'none in Crossref' }) +
    '; DOI ' + $(if ($doiOnPage) { 'on page' } elseif (@($r.Dois).Count) { 'NOT on page' } else { 'none on page' })
  $people = @($w.author | Where-Object { $_ }); if (-not $people.Count) { $people = @($w.editor | Where-Object { $_ }) }
  $names = @($people | ForEach-Object { (([string]$_.given + ' ' + [string]$_.family).Trim()) } | Where-Object { $_ })
  return [pscustomobject]@{ doi = [string]$w.DOI; title = $title; family = $fam; year = (Get-WorkYear $w); type = [string]$w.type; names = $names; fams = $fams
    titleOnPage = $titleOnPage; like = [Math]::Round($like, 2); verdict = $verdict; check = $check; doiOnPage = $doiOnPage; work = $w }
}
# Which paper the PDF is: the DOI (and, if it disagrees, the next ones in reading order), the PII; else the ISBN;
# else the title. -> best (Test-Work's answer), how, verdict, tried (one line per step, for the log)
function Find-PdfPaper($r) {
  $tried = New-Object System.Collections.Generic.List[string]
  $Script:FileFailed = $false
  $best = $null; $how = ''
  if (@('article', 'book', 'supplement') -contains $r.Kind -or $r.Doi) {
    $dois = @($r.Dois | ForEach-Object { $_ })
    $list = @(); foreach ($d in ($dois | Select-Object -First 3)) { $list += , @(@($d.Doi) + @($d.Shorter)) }
    if ($r.DetailsDoi -and -not @($dois | Where-Object { $_.Doi -eq $r.DetailsDoi }).Count) { $list += , @($r.DetailsDoi) }
    foreach ($pii in @($r.Piis)) { $list += , @('10.1016/' + $pii) }
    foreach ($spellings in $list) {
      $w = $null
      $failed = $false
      foreach ($sp in $spellings) { $w = Get-Crossref ('https://api.crossref.org/works/' + (ConvertTo-UrlDoi $sp)); if ($w -is [string]) { $failed = $true; $w = $null; continue }; if ($w) { break } }
      if (-not $w) { $tried.Add($spellings[0] + $(if ($failed) { ': Crossref could not be reached' } else { ': Crossref does not know it' })); continue }
      $w = Get-ParentWork $w
      $t = Test-Work $w $r
      $tried.Add($spellings[0] + ': ' + $t.verdict + ' (' + $t.family + ' ' + $t.year + ', "' + $t.title + '") [' + $t.check + ']')
      if (-not $best -or ($best.verdict -eq 'disagrees' -and $t.verdict -ne 'disagrees')) { $best = $t; $how = 'DOI' }
      if ($t.verdict -ne 'disagrees') { break }
    }
    if ((-not $best -or $best.verdict -eq 'disagrees') -and @($r.Isbns).Count) {
      foreach ($isbn in (@($r.Isbns) | Select-Object -First 2)) {
        $m = Get-Crossref ('https://api.crossref.org/works?rows=20&select=DOI,title,subtitle,author,editor,issued,published-print,published-online,created,type&filter=isbn:' + $isbn); if ($m -is [string]) { $m = $null }
        $items = @($m.items | Where-Object { $_ })
        $items = @($items | Sort-Object { if (@('book', 'edited-book', 'monograph', 'reference-book') -contains $_.type) { 0 } else { 1 } })
        foreach ($w in $items) {
          $t = Test-Work $w $r
          $tried.Add('ISBN ' + $isbn + ': ' + $t.verdict + ' (' + $t.type + ', ' + $t.family + ' ' + $t.year + ', "' + $t.title + '")')
          if ($t.verdict -ne 'disagrees') { $best = $t; $how = 'ISBN'; break }
        }
        if ($best -and $how -eq 'ISBN') { break }
      }
    }
    if ((-not $best -or $best.verdict -eq 'disagrees') -and $r.Title) {
      $q = $r.Title; if ($r.FirstFamily) { $q += ' ' + $r.FirstFamily }
      $m = Get-Crossref ('https://api.crossref.org/works?rows=5&select=DOI,title,subtitle,author,editor,issued,published-print,published-online,created,type&query.bibliographic=' + [Uri]::EscapeDataString($q)); if ($m -is [string]) { $m = $null; $tried.Add('title search: Crossref could not be reached') }
      $cands = @(@($m.items | Where-Object { $_ }) | ForEach-Object { Test-Work (Get-ParentWork $_) $r })
      $hit = @($cands | Where-Object { $_.verdict -eq 'confirmed' -and ($_.like -ge 0.85 -or $_.titleOnPage) -and ($_.doiOnPage -or -not @($r.Dois).Count) } | Select-Object -First 1)
      if ($hit.Count) { $best = $hit[0]; $how = 'title search'; $tried.Add('title search: confirmed ' + $best.doi + ' (' + $best.family + ' ' + $best.year + ', "' + $best.title + '") [' + $best.check + ']') }
      elseif ($cands.Count) { $c = @($cands | Sort-Object like -Descending)[0]; $tried.Add('title search: best was ' + $c.doi + ' (' + $c.like + ' alike, ' + $c.verdict + ', ' + $c.family + ' ' + $c.year + ', "' + $c.title + '")'); if (-not $best -and $c.like -ge 0.6 -and $c.verdict -ne 'disagrees') { $best = $c; $how = 'title search (not sure)' } }
      elseif ($m) { $tried.Add('title search: nothing') }
    }
  }
  # a search gives a short record (title, names, dates): the reference is made from the paper's full record, by its DOI
  if ($best -and $how -ne 'DOI' -and $best.doi) {
    $full = Get-Crossref ('https://api.crossref.org/works/' + (ConvertTo-UrlDoi $best.doi))
    if ($full -and -not ($full -is [string])) { $best.work = $full; $tried.Add('full record: fetched by DOI ' + $best.doi) }
    else { $tried.Add('full record: ' + $best.doi + $(if ($full -is [string]) { ': Crossref could not be reached' } else { ': Crossref does not know it' }) + ' (the short record from the search is used)') }
  }
  if ($best -and @('article', 'book', 'supplement') -notcontains $r.Kind) { $best.verdict = 'found by DOI only (no text to compare)' }
  if ($best -and $r.Kind -eq 'supplement') { $best.verdict = 'supplement of: ' + $best.family + ' ' + $best.year + $(if ($how -ne 'DOI') { ' (by ' + $how + ')' } else { '' }); $how = 'DOI' }
  $verdict = if (-not $best -and @('article', 'book', 'supplement') -notcontains $r.Kind) { 'cannot read' } elseif (-not $best) { if ($Script:FileFailed) { 'Crossref not reached (try again)' } else { 'nothing found' } } else { $best.verdict + $(if ($how -ne 'DOI') { ' - by ' + $how } else { '' }) }
  if ($how -eq 'title search (not sure)') { $verdict = 'not sure - title search' }
  return [pscustomobject]@{ best = $best; how = $how; verdict = $verdict; tried = @($tried) }
}
# A Crossref record (Test-Work's .work) as the library's reference: {itemJson, label}
function ConvertTo-LibraryItem($t) {
  $c = ConvertFrom-Json (Invoke-Reader 'rsFromCrossrefChecked' @([string](ConvertTo-Json -InputObject $t.work -Depth 30 -Compress), '{}'))
  # must fields Crossref does not have: PubMed may (pages, often); .pubmed says what happened, for the log
  $p = Complete-FromPubMed ([string]$c.itemJson)
  if ($p) {
    if ($p.itemJson) { $c.itemJson = [string]$p.itemJson; $c.label = [string]$p.label }
    $c | Add-Member -NotePropertyName pubmed -NotePropertyValue ([string]$p.note) -Force
  }
  return $c
}
# A reference that lacks must fields: PubMed is asked by its DOI, and fills only its empty fields.
# -> $null (nothing missing), or {itemJson (filled; '' when nothing changed), label, note}
function Complete-FromPubMed([string]$itemJson) {
  $miss = [string](Invoke-Reader 'rsMissing' @([string]$itemJson))
  if (-not $miss) { return $null }
  $doi = [string](ConvertFrom-Json $itemJson).DOI
  $none = { param($n) [pscustomobject]@{ itemJson = ''; label = ''; note = 'PubMed: ' + $n } }
  if (-not $doi) { return (& $none ('not asked (no DOI); missing ' + $miss)) }
  try { $s = ConvertFrom-Json (Get-WebText ('https://eutils.ncbi.nlm.nih.gov/entrez/eutils/esearch.fcgi?db=pubmed&retmode=json&tool=refsmith&term=' + [Uri]::EscapeDataString($doi + '[doi]'))) }
  catch { return (& $none ('could not be reached; missing ' + $miss)) }
  $ids = @($s.esearchresult.idlist | Where-Object { $_ })
  if ($ids.Count -ne 1) { return (& $none ($(if ($ids.Count) { 'more than one paper' } else { 'does not have it' }) + ' (DOI ' + $doi + '); missing ' + $miss)) }
  try { $txt = Get-WebText ('https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=pubmed&rettype=medline&retmode=text&tool=refsmith&id=' + [string]$ids[0]) }
  catch { return (& $none ('could not be reached; missing ' + $miss)) }
  $r = ConvertFrom-Json (Invoke-Reader 'rsFillFromPubMed' @([string]$itemJson, [string]$txt))
  if ($r.error) { return (& $none ([string]$r.error + '; missing ' + $miss)) }
  if (-not $r.filled) { return (& $none ('PMID ' + $ids[0] + ' has nothing more; missing ' + $miss)) }
  return [pscustomobject]@{ itemJson = [string]$r.itemJson; label = [string]$r.label; note = 'PubMed (PMID ' + $ids[0] + ') filled: ' + [string]$r.filled }
}

# What one PDF is: action = attach (to a reference already in the library), add (a new reference),
# choose (not sure: possible papers to choose from), dupe / haspdf (nothing to do), none (nothing found).
function Get-PdfFinding([string]$path, [string]$libText, $hashesSeen) {
  $f = [pscustomobject]@{ path = $path; name = (Split-Path -Leaf $path); hash = ''; action = 'none'; id = ''; itemJson = ''; label = ''
    candidates = @(); clues = $null; cluesJson = '{}'; note = ''; folders = @(Get-PdfFolders $path); supp = $false; paperPdf = $true; verdict = ''; tried = @() }
  try { $f.hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower() } catch { $f.note = 'it could not be read'; return $f }
  if ($hashesSeen.ContainsKey($f.hash)) { $f.action = 'dupe'; $f.note = 'same file as ' + $hashesSeen[$f.hash]; return $f }
  $hashesSeen[$f.hash] = $f.name
  $known = ConvertFrom-Json (Invoke-Reader 'rsFindPdf' @([string]$libText, [string]$f.hash))
  if ($known.id) { $f.action = 'dupe'; $f.id = [string]$known.id; $f.label = [string]$known.label; $f.note = 'this PDF is already kept'; return $f }
  try { $r = Read-PdfJs $path } catch { $f.note = 'it could not be read as a PDF (' + $_.Exception.Message + ')'; return $f }
  try {
    $f.cluesJson = Invoke-Reader 'rsPdfWatcherClues' @([int]$r.Id, [string]$f.name, '')
    $f.clues = ConvertFrom-Json $f.cluesJson
    # already in the library (the same DOI, or a very close title)? Not for a supplement: its DOI is its paper's
    if ($r.Kind -ne 'supplement') {
      $m = ConvertFrom-Json (Invoke-Reader 'rsFindMatch' @([string]$libText, [string]$f.cluesJson))
      if ($m.id) {
        $info = ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @([string]$libText, [string]$m.id))
        $f.id = [string]$m.id; $f.label = [string]$info.label
        if ($info.pdf) { $f.action = 'haspdf'; $f.note = 'its reference already has a PDF' } else { $f.action = 'attach' }
        return $f
      }
    }
    $d = Find-PdfPaper $r
    $f.verdict = $d.verdict; $f.tried = $d.tried
    $best = $d.best
    if ($best) {
      # the year from Crossref goes into the clues (the fix panel and "add by hand" use it)
      $f.cluesJson = Invoke-Reader 'rsPdfWatcherClues' @([int]$r.Id, [string]$f.name, [string]$best.year)
      $f.clues = ConvertFrom-Json $f.cluesJson
    }
    # a supplement: kept with its paper's reference (made from the DOI if the library lacks it)
    if ($best -and $r.Kind -eq 'supplement') {
      $f.supp = $true
      $c = ConvertTo-LibraryItem $best
      if ($c.pubmed) { $f.tried = @($f.tried) + @([string]$c.pubmed) }
      $f.action = 'add'; $f.itemJson = [string]$c.itemJson; $f.label = [string]$c.label
      $have = ConvertFrom-Json (Invoke-Reader 'rsItemByDoi' @([string]$libText, [string](ConvertFrom-Json $f.itemJson).DOI))
      $f.paperPdf = [bool]$have.pdf
      return $f
    }
    if ($r.Kind -eq 'supplement') { $f.supp = $true; $f.note = 'supplementary file: which paper is it for? (' + $d.verdict + ')'; return $f }
    # confirmed: added; but if the confirmed DOI is already in the library, the PDF goes to that reference
    if ($best -and $d.verdict -like 'confirmed*') {
      $m = ConvertFrom-Json (Invoke-Reader 'rsFindMatch' @([string]$libText, [string](ConvertTo-Json -Compress -InputObject @{ doi = [string]$best.doi })))
      if ($m.id) {
        $info = ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @([string]$libText, [string]$m.id))
        $f.id = [string]$m.id; $f.label = [string]$info.label
        if ($info.pdf) { $f.action = 'haspdf'; $f.note = 'its reference already has a PDF' } else { $f.action = 'attach' }
        return $f
      }
      $c = ConvertTo-LibraryItem $best
      if ($c.pubmed) { $f.tried = @($f.tried) + @([string]$c.pubmed) }
      $f.action = 'add'; $f.itemJson = [string]$c.itemJson; $f.label = [string]$c.label
      return $f
    }
    # probable / not sure / found by DOI only: to check, with the paper found offered
    if ($best -and $best.verdict -ne 'disagrees') {
      $c = ConvertTo-LibraryItem $best
      if ($c.pubmed) { $f.tried = @($f.tried) + @([string]$c.pubmed) }
      $f.candidates = @([pscustomobject]@{ label = [string]$c.label; itemJson = [string]$c.itemJson; score = [double]$best.like })
      $f.action = 'choose'; $f.note = $d.verdict
      return $f
    }
    # nothing found, Crossref not reached, cannot read, or Crossref's record disagrees with the PDF: to check
    $f.note = $d.verdict + $(if ($best) { ' (Crossref: ' + $best.doi + ')' } else { '' })
    return $f
  }
  finally { try { [void](Invoke-Reader 'rsPdfFree' @([int]$r.Id)) } catch { } }
}

# OLD: What one PDF is: action = attach (to a reference already in the library), add (a new reference),
# haspdf (its reference already has a PDF), dupe (the same file is already kept), choose (not sure), none.
# OLD (0.9.38), kept unused until 0.9.39 is tested; then deleted.
function Get-PdfFindingOld([string]$path, [string]$libText, $hashesSeen) {
  $f = [pscustomobject]@{ path = $path; name = (Split-Path -Leaf $path); hash = ''; action = 'none'; id = ''; itemJson = ''; label = ''
    candidates = @(); clues = $null; cluesJson = '{}'; note = ''; folders = @(Get-PdfFolders $path); supp = $false; paperPdf = $true }
  try { $f.hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower() } catch { $f.note = 'it could not be read'; return $f }
  if ($hashesSeen.ContainsKey($f.hash)) { $f.action = 'dupe'; $f.note = 'same file as ' + $hashesSeen[$f.hash]; return $f }
  $hashesSeen[$f.hash] = $f.name
  $known = ConvertFrom-Json (Invoke-Reader 'rsFindPdf' @($libText, $f.hash))
  if ($known.id) { $f.action = 'dupe'; $f.id = [string]$known.id; $f.label = [string]$known.label; $f.note = 'this PDF is already kept'; return $f }
  try { $inside = Read-PdfInside $path } catch { $f.note = 'it could not be read as a PDF'; return $f }
  $f.cluesJson = Invoke-Reader 'rsPdfClues' @([string]$inside.text, [string]$inside.meta)
  $f.clues = ConvertFrom-Json $f.cluesJson
  # A supplement to a paper: it is kept with its paper's reference (made from the DOI if the library lacks it)
  if ($f.clues.supplement) {
    $f.supp = $true
    foreach ($cd in @($f.clues.doiCandidates | Select-Object -First 3)) {
      try { $j = Get-WebText ('https://api.crossref.org/works/' + (ConvertTo-UrlDoi ([string]$cd.doi))) } catch { continue }
      $c = ConvertFrom-Json (Invoke-Reader 'rsFromCrossrefChecked' @($j, '{}'))
      $f.action = 'add'; $f.itemJson = [string]$c.itemJson; $f.label = [string]$c.label
      $have = ConvertFrom-Json (Invoke-Reader 'rsItemByDoi' @($libText, [string](ConvertFrom-Json $f.itemJson).DOI))
      $f.paperPdf = [bool]$have.pdf
      return $f
    }
    $f.note = 'supplementary file: which paper is it for?'
    return $f
  }
  $m = ConvertFrom-Json (Invoke-Reader 'rsFindMatch' @($libText, $f.cluesJson))
  if ($m.id) {
    $info = ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @($libText, [string]$m.id))
    $f.id = [string]$m.id; $f.label = [string]$info.label
    if ($info.pdf) { $f.action = 'haspdf'; $f.note = 'its reference already has a PDF' } else { $f.action = 'attach' }
    return $f
  }
  # DOIs: the likely ones are looked up in turn; the first whose title is printed in the PDF with its author
  # after it is taken. A DOI from the PDF's own details or Crossmark link is taken as it is.
  $reliable = @('details', 'crossmark') -contains [string]$f.clues.doiSource
  $tries = @()
  if ($reliable) { $tries = @([string]$f.clues.doi) }
  else {
    foreach ($cd in @($f.clues.doiCandidates)) {
      $d = [string]$cd.doi
      if ([string]$cd.from -eq 'text') { $tries += @((ConvertFrom-Json (Invoke-Reader 'rsDoiVariants' @($d))) | ForEach-Object { [string]$_ } | Select-Object -First 2) } else { $tries += $d }
    }
  }
  $fetched = @(); $looked = 0; $seenDoi = @{}
  $fromName = @{}; foreach ($cd in @($f.clues.doiCandidates)) { if ([string]$cd.from -eq 'name') { $fromName[([string]$cd.doi).ToLower()] = $true } }
  foreach ($v in $tries) {
    if (-not $v -or $seenDoi.ContainsKey($v.ToLower())) { continue }
    $seenDoi[$v.ToLower()] = $true
    if ($looked -ge 6) { break }
    $looked++
    try { $j = Get-WebText ('https://api.crossref.org/works/' + (ConvertTo-UrlDoi $v)) } catch { continue }
    $c = ConvertFrom-Json (Invoke-Reader 'rsFromCrossrefChecked' @($j, $f.cluesJson))
    if ($reliable -or $c.verified) { $f.action = 'add'; $f.itemJson = [string]$c.itemJson; $f.label = [string]$c.label; return $f }
    # a DOI made from a journal's code in the file name, whose author is printed in the PDF
    # (or one whose first author and year are both in the file name)
    if (($fromName.ContainsKey($v.ToLower()) -and $c.authorSeen) -or $c.nameMatch) { $f.action = 'add'; $f.itemJson = [string]$c.itemJson; $f.label = [string]$c.label; return $f }
    $fetched += $c
  }
  # none confirmed: the first one found is taken if it is printed as the paper's own DOI on several pages
  # (labelled, as journals do in running heads), or if neither the PDF's title nor its file name disagrees with it
  $strong = @($f.clues.doiCandidates).Count -and [int]@($f.clues.doiCandidates)[0].labelled -ge 3
  if ($fetched.Count -and ($strong -or [double]$fetched[0].score -ge 0.5)) {
    $top = $fetched[0]; $f.action = 'add'; $f.itemJson = [string]$top.itemJson; $f.label = [string]$top.label; return $f
  }
  if ($f.clues.doi -and -not $fetched.Count) { $f.note = 'Crossref does not know DOI ' + $f.clues.doi + ' (or could not be reached)' }
  # titles: the PDF's own, then one made from the file name; a match confirmed in the PDF is taken
  $queries = @(@([string]$f.clues.title, [string]$f.clues.nameTitle) | Where-Object { $_ } | Select-Object -Unique)
  $cands = @(); $firstSure = $null
  foreach ($q in $queries) {
    try {
      $qq = (@($q, $(if ($q -eq [string]$f.clues.title) { $f.clues.year } else { '' })) | Where-Object { $_ }) -join ' '
      $j = Get-WebText ('https://api.crossref.org/works?rows=5&query.bibliographic=' + [Uri]::EscapeDataString($qq))
      $c = ConvertFrom-Json (Invoke-Reader 'rsCrossrefCandidates' @($j, $f.cluesJson))
      $list = @($c.candidates | Where-Object { $_ })
      if ($list.Count -and $list[0].verified) { $top = $list[0]; $f.action = 'add'; $f.itemJson = [string]$top.itemJson; $f.label = [string]$top.label; return $f }
      if ($c.sure -and -not $firstSure -and $q -eq [string]$f.clues.title) { $firstSure = $list[0] }
      $cands += $list
    } catch { if (-not $f.note) { $f.note = 'Crossref could not be reached' } }
  }
  if ($firstSure) { $f.action = 'add'; $f.itemJson = [string]$firstSure.itemJson; $f.label = [string]$firstSure.label; return $f }
  # not sure: what was found is offered as possible papers, best first
  $f.candidates = @(@($fetched) + @($cands | Sort-Object -Property @{ Expression = { [double]$_.score }; Descending = $true }) | Where-Object { $_ } | Select-Object -First 6)
  if ($f.candidates.Count -and [double]@($f.candidates | Sort-Object -Property @{ Expression = { [double]$_.score }; Descending = $true })[0].score -ge 0.6) { $f.action = 'choose'; $f.note = 'not sure which paper this is'; return $f }
  if ($f.candidates.Count -and -not $f.note) { $f.note = 'no confident match' }
  if (-not $f.note) { $f.note = 'no DOI or title found inside' }
  return $f
}

# Carries out one finding: adds the reference if new, keeps the PDF in Papers (if chosen) and links it.
function Complete-PdfFinding($f, [string]$lib, [bool]$keep, $folders) {
  $id = $f.id
  if ($f.action -eq 'add') { $r = Add-ToLibrary $lib ('[' + $f.itemJson + ']'); $id = [string]@($r.ids)[0] }
  if (-not $id) { return }
  # the topics (folder names) must be saved before the PDF is filed: if they cannot be, this PDF stops here (it stays in To check)
  try { Add-FoldersToReference $lib $id $folders } catch { throw ('its topics (folder names) could not be saved (' + $_.Exception.Message + ')') }
  if (-not $f.path) { return }   # a reference with no PDF (PMID / DOI, citation file, typed in): nothing to file
  if (-not $keep) { if ($f.action -ne 'add' -or $f.supp) { Add-Log ($(if ($f.supp) { 'Supplement' } else { 'PDF' }) + ' not kept ("Keep PDF in library" is off): ' + $f.label) }; return }
  $info = ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @((Read-TextFile $lib), [string]$id))
  if ($f.supp) {
    # next to the paper's PDF, named after it: "... - Supplement.pdf", "... - Supplement 2.pdf"
    if ($info.pdf) {
      $relDir = ([string]$info.pdf -replace '/[^/]*$', ''); $base = [IO.Path]::GetFileNameWithoutExtension(([string]$info.pdf -replace '/', '\'))
    } else {
      $base = Get-NameBase $info
      $relDir = (@($PapersFolderName) + @($f.folders | ForEach-Object { Get-SafeFileName ([string]$_) })) -join '/'
    }
    $n = [int]$info.supp + 1
    $target = Copy-NextToLibrary $f.path $lib ($relDir -replace '/', [IO.Path]::DirectorySeparatorChar) ($base + ' - Supplement' + $(if ($n -gt 1) { " $n" } else { '' }) + '.pdf')
    $rel = $relDir + '/' + (Split-Path -Leaf $target)
    Write-Library $lib (Invoke-Reader 'rsAddSupp' @((Read-TextFile $lib), [string]$id, $rel, [string]$f.hash))
    Add-Log ('Supplement kept: ' + $rel + '  (' + $info.label + ')')
    return
  }
  $fileName = (Get-NameBase $info) + '.pdf'
  $sub = @($f.folders | ForEach-Object { Get-SafeFileName ([string]$_) })
  $target = Copy-NextToLibrary $f.path $lib ((@($PapersFolderName) + $sub) -join [IO.Path]::DirectorySeparatorChar) $fileName
  $rel = ((@($PapersFolderName) + $sub) -join '/') + '/' + (Split-Path -Leaf $target)
  Write-Library $lib (Invoke-Reader 'rsSetPdf' @((Read-TextFile $lib), [string]$id, $rel, [string]$f.hash))
  Add-Log ('PDF kept: ' + $rel + '  (' + $info.label + ')')
}

function Add-FoldersToReference([string]$lib, [string]$id, $folders) {
  $folders = @($folders | Where-Object { $_ })
  if (-not $id -or -not $folders.Count) { return }
  # one name per line (Windows PowerShell writes JSON lists differently from newer versions)
  $lines = (@($folders | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }) -join "`n")
  Write-Library $lib (Invoke-Reader 'rsAddFolders' @((Read-TextFile $lib), [string]$id, $lines))
}

# ---- PDFs waiting to be checked ("To check")
# Kept next to the library: "<library> - PDFs to check.json", with a copy of each PDF in Papers\To check
# (so it still works if the original is deleted from Downloads). What was read is kept, so nothing is read again.
$ToCheckFolderName = 'To check'
function Get-ToCheckPath([string]$lib) { Join-Path (Split-Path -Parent $lib) ((Get-LibraryName $lib) + ' - PDFs to check.json') }
function Get-ToCheck([string]$lib) {
  $out = @()
  if (-not $lib) { return }
  $p = Get-ToCheckPath $lib
  if (-not (Test-Path -LiteralPath $p)) { return }
  try { $a = ConvertFrom-Json (Read-TextFile $p); foreach ($e in $a) { if ($e -and $e.hash) { $out += $e } } } catch { Add-Log ('Could not read the list of PDFs to check: ' + $_.Exception.Message) }
  return $out
}
function Save-ToCheckList([string]$lib, $entries) {
  $p = Get-ToCheckPath $lib
  $entries = @($entries | Where-Object { $_ })
  if (-not $entries.Count) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }; return }
  [IO.File]::WriteAllText($p, (ConvertTo-Json -InputObject $entries -Depth 8), $Utf8NoBom)
}
# A finding from a saved entry (the PDF is the copy in Papers\To check).
function ConvertFrom-ToCheckEntry($e, [string]$lib) {
  $noPdf = ([string]$e.file).StartsWith('ref:')
  $path = if ($noPdf) { $null } else { Join-Path (Split-Path -Parent $lib) (([string]$e.file) -replace '/', [IO.Path]::DirectorySeparatorChar) }
  $cands = @(); foreach ($c in @($e.candidates)) { if ($c -and $c.itemJson) { $cands += [pscustomobject]@{ label = [string]$c.label; itemJson = [string]$c.itemJson; score = [double]$c.score } } }
  $f = [pscustomobject]@{ path = $path; name = [string]$e.name; hash = [string]$e.hash; action = [string]$e.action; id = [string]$e.id; itemJson = [string]$e.itemJson
    label = [string]$e.label; candidates = $cands; clues = $null; cluesJson = $(if ($e.cluesJson) { [string]$e.cluesJson } else { '{}' }); note = [string]$e.note
    folders = @(@($e.folders) | Where-Object { $_ } | ForEach-Object { [string]$_ }); waiting = [string]$e.file
    supp = [bool]$e.supp; paperPdf = $(if ($null -ne $e.paperPdf) { [bool]$e.paperPdf } else { $true }) }
  try { $f.clues = ConvertFrom-Json $f.cluesJson } catch { }
  if (@('add', 'attach', 'choose') -notcontains $f.action) { $f.action = 'none' }
  if (-not $noPdf -and -not (Test-Path -LiteralPath $path)) { $f.action = 'gone'; $f.note = 'its copy in ' + $PapersFolderName + '\' + $ToCheckFolderName + ' is missing' }
  # the verdict saved with it; an entry saved before 0.9.47 (none) gets it from the gate now, once
  if ($e.status -and $f.action -ne 'gone') {
    $f | Add-Member -NotePropertyName status -NotePropertyValue ([string]$e.status) -Force
    $f | Add-Member -NotePropertyName missing -NotePropertyValue ([string]$e.missing) -Force
  } else { Set-Verdict $f }
  return $f
}
# Puts findings on the list (copying their PDF into Papers\To check), and takes finished ones off.
function Update-ToCheck([string]$lib, $later, $finished) {
  $later = @($later | Where-Object { $_ }); $finished = @($finished | Where-Object { $_ })
  # a reference already waiting (same DOI, PMID, or title and year) is not listed twice: the new copy takes its place
  $refsNew = @($later | Where-Object { -not $_.path -and -not $_.waiting -and $_.itemJson })
  if ($refsNew.Count) {
    $waitingNow = @(Get-ToCheck $lib | Where-Object { $_.itemJson -and ([string]$_.file).StartsWith('ref:') })
    if ($waitingNow.Count) {
      $waitText = '{"items":{' + ((@($waitingNow | ForEach-Object { (ConvertTo-Json -InputObject ([string]$_.file) -Compress) + ':' + [string]$_.itemJson })) -join ',') + '}}'
      $same = @(ConvertFrom-Json (Invoke-Reader 'rsExisting' @($waitText, ('[' + ((@($refsNew | ForEach-Object { [string]$_.itemJson })) -join ',') + ']'))))
      for ($i = 0; $i -lt $refsNew.Count; $i++) { if ($same[$i]) { $refsNew[$i].waiting = [string]$same[$i]; $refsNew[$i].hash = [string]$same[$i] } }
    }
  }
  # an entry is replaced when the same PDF (by its fingerprint, or by its copy in To check) comes back
  $off = @{}; $offFile = @{}
  foreach ($f in $finished + $later) { if ($f.hash) { $off[$f.hash] = $true }; if ($f.waiting) { $offFile[[string]$f.waiting] = $true } }
  $entries = @(Get-ToCheck $lib | Where-Object { -not $off.ContainsKey([string]$_.hash) -and -not $offFile.ContainsKey([string]$_.file) })
  $kept = 0
  foreach ($f in $later) {
    $file = [string]$f.waiting
    if (-not $file -and -not $f.path) { $file = [string]$f.hash }   # no PDF: the entry is its reference alone ("ref:...")
    if (-not $file) {
      try {
        $target = Copy-NextToLibrary $f.path $lib ($PapersFolderName + [IO.Path]::DirectorySeparatorChar + $ToCheckFolderName) ''
        $file = $PapersFolderName + '/' + $ToCheckFolderName + '/' + (Split-Path -Leaf $target)
      } catch { Add-Log ('Could not keep ' + $f.name + ' to check later: ' + $_.Exception.Message); continue }
    }
    if (-not $f.waiting) { $kept++ }
    $entries += [pscustomobject]@{ file = $file; name = $f.name; hash = $f.hash; action = $f.action; id = $f.id; itemJson = $f.itemJson; label = $f.label
      note = $f.note; cluesJson = $f.cluesJson; folders = @($f.folders); saved = (Get-Date).ToString('yyyy-MM-dd HH:mm')
      supp = [bool]$f.supp; paperPdf = $(if ($null -ne $f.paperPdf) { [bool]$f.paperPdf } else { $true })
      status = [string]$f.status; missing = [string]$f.missing
      candidates = @(@($f.candidates) | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ label = [string]$_.label; itemJson = [string]$_.itemJson; score = [double]$_.score } }) }
  }
  Save-ToCheckList $lib $entries
  # the copies of finished ones are no longer needed (a kept PDF was copied into Papers)
  # (the copy is found from its place in the list, never from the PDF that was added: that is the person's own file)
  foreach ($f in $finished) {
    if (-not $f.waiting -or ([string]$f.waiting).StartsWith('ref:')) { continue }
    $copy = Join-Path (Split-Path -Parent $lib) (([string]$f.waiting) -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (Test-Path -LiteralPath $copy) { try { Remove-Item -LiteralPath $copy -Force } catch { } }
  }
  return $kept   # new entries really kept (one that could not be copied is not counted)
}

# ---- the review window
# Groups: Ready (found with confidence), Needs you (not sure, or nothing found), Skipped (nothing to do).
# A row opens to fix it: possible papers, a search box (DOI, PMID, link, title or words), a citation file
# (dropped, chosen, or downloaded while the row is open), typing it in, or removing it from the list.
# Returns @{ add = findings to add now; later = findings to keep in "To check"; done = waiting ones to take off the list }.
$WarnBg = Rgb 255 251 235; $WarnLine = Rgb 253 230 138; $WarnText = Rgb 180 83 9; $WarnDark = Rgb 120 53 15
# the open fix panel under a row: light gray, so the row's links stay what catches the eye
$FixBg = Rgb 243 244 246; $FixLine = Rgb 209 213 219; $FixLabel = Rgb 55 65 81
$OkBg = Rgb 204 251 241; $OkText = Rgb 15 118 110; $Slate = Rgb 226 232 240; $SuppBg = Rgb 237 233 254; $SuppFg = Rgb 76 29 149
$SemiBold = New-Object System.Drawing.Font('Segoe UI Semibold', 9.4)
$LinkFont = New-Object System.Drawing.Font('Segoe UI Semibold', 8.25, [System.Drawing.FontStyle]::Underline)
$Script:FixTarget = $null
$Script:Tips = New-Object System.Windows.Forms.ToolTip

# A row's small action as an icon (Windows' icon font), with its name as a tip; its words if the font is missing.
function New-IconLink([string]$glyph, [string]$name) {
  $l = New-Object System.Windows.Forms.Label
  $l.AutoSize = $true; $l.Cursor = $HandCursor; $l.ForeColor = $Navy2
  if ($IconFont) { $l.Text = [string]$glyph; $l.Font = $IconFont } else { $l.Text = $name; $l.Font = $LinkFont }
  $l.Margin = New-Object System.Windows.Forms.Padding([int](10 * $Scale), 0, 0, 0)
  $Script:Tips.SetToolTip($l, $name)
  return $l
}
# The row's open / close icon: chevron down (Fix, or Change on a found one), chevron up (Close)
function Set-Toggle($rs, [string]$state) {
  if (-not $rs.toggle) { return }
  if ($IconFont) { $rs.toggle.Text = $(if ($state -eq 'Close') { [string][char]0xE70E } else { [string][char]0xE70D }) } else { $rs.toggle.Text = $state }
  $Script:Tips.SetToolTip($rs.toggle, $state)
}
function New-Link([string]$text) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.AutoSize = $true; $l.Font = $LinkFont; $l.ForeColor = $Navy2; $l.Cursor = $HandCursor
  $l.Margin = New-Object System.Windows.Forms.Padding([int](8 * $Scale), 0, 0, 0)
  return $l
}
function Set-Chip($label, [string]$text, $bg, $fg) {
  $label.Text = $text; $label.BackColor = $bg; $label.ForeColor = $fg; $label.Visible = [bool]$text
}
function Get-ScholarQuery($f) {
  if ($f.clues -and $f.clues.title) { return [string]$f.clues.title }
  return ([IO.Path]::GetFileNameWithoutExtension($f.name) -replace '[_\-]+', ' ')
}

function Show-PdfReview($findings, [string]$heading, [string]$subheading, $keepPdf = $null) {
  if ($null -eq $keepPdf) { $keepPdf = [bool]$chkKeepPdf.Checked }
  $d = New-Dialog 'RefSmith - review' 700 600
  $d.FormBorderStyle = 'Sizable'; $d.MaximizeBox = $true; $d.MinimumSize = (Sz 560 360); $d.ShowInTaskbar = $true; $d.MinimizeBox = $true
  # in front when it opens, but not kept in front: an opened PDF must be able to sit beside or over it
  $d.TopMost = $true; $d.Add_Shown({ $this.Activate(); $this.TopMost = $false })
  $R = @{ rows = @(); groups = @{}; result = $null; dialog = $d; syncing = $false
    lib = (Get-CurrentLibrary); keep = [bool]$keepPdf; found = @($findings) }
  $Script:Review = $R

  # header, footer, and the scrolling list
  $hd = New-Object System.Windows.Forms.Panel; $hd.Dock = 'Top'; $hd.Size = New-Object System.Drawing.Size($d.ClientSize.Width, [int](40 * $Scale)); $hd.BackColor = $Navy
  $hd.Add_Paint({ param($s, $e)   # the theme's navy band (as New-HeadBand)
    if ($s.Width -lt 2 -or $s.Height -lt 2) { return }
    $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($s.ClientRectangle, $Navy, $Navy2, [single]45, $true)
    $e.Graphics.FillRectangle($gb, $s.ClientRectangle); $gb.Dispose() })
  $hd.Add_Resize({ $this.Invalidate() })
  $ht = New-Label $heading (Pt 14 10) $null; $ht.AutoSize = $true; $ht.Font = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold); $ht.ForeColor = [System.Drawing.Color]::White
  $ht.BackColor = [System.Drawing.Color]::Transparent; $hd.Controls.Add($ht)
  $hs = New-Label $subheading (Pt 0 14) $null; $hs.AutoSize = $true; $hs.Font = $Small; $hs.ForeColor = Rgb 219 234 254; $hs.BackColor = [System.Drawing.Color]::Transparent
  $hd.Controls.Add($hs); $hs.Left = $ht.Left + $ht.PreferredWidth + [int](8 * $Scale)
  # the library it goes into: another can be chosen here (it becomes the library in use)
  $libs = @(Get-RecentLibraries); $R.libs = $libs   # (the list as shown: choosing one reorders the recent list)
  if ($libs.Count -gt 1) {
    $hs.Text = 'Library:'
    $lb = New-Object System.Windows.Forms.ComboBox; $lb.DropDownStyle = 'DropDownList'; $lb.Width = [int](200 * $Scale); $lb.Font = $Small
    foreach ($lp in $libs) { [void]$lb.Items.Add((Get-LibraryName $lp)) }
    $lb.SelectedIndex = 0; $lb.Location = New-Object System.Drawing.Point(($hs.Left + $hs.PreferredWidth + [int](6 * $Scale)), [int](9 * $Scale))
    $lb.Add_SelectionChangeCommitted({
      $R = $Script:Review; $to = @($R.libs)[$this.SelectedIndex]
      if ($to -and $to -ne $R.lib) { $R.lib = $to; Set-RecentLibrary $to; Add-Log ('Library: "' + (Get-LibraryName $to) + '"'); Fill-LibraryBox }
    })
    $hd.Controls.Add($lb)
  }
  $hl = New-Object System.Windows.Forms.Panel; $hl.Dock = 'Top'; $hl.Height = [int](2 * $Scale); $hl.BackColor = $Gold
  $ft = New-Object System.Windows.Forms.Panel; $ft.Dock = 'Bottom'; $ft.BackColor = [System.Drawing.Color]::White
  # full width before its buttons are placed: buttons kept to the right edge are measured from the width it has now
  $ft.Size = New-Object System.Drawing.Size($d.ClientSize.Width, [int](50 * $Scale))
  $ft.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
  $note = New-Label 'Anything not added waits in "Needs your attention". Closing this window loses nothing.' (Pt 14 10) (Sz 330 30)
  $note.Font = $Small; $note.ForeColor = $Muted; $note.AutoEllipsis = $false; $note.Anchor = 'Top, Left, Right'
  $btnLater = New-Btn 'Close' (Pt 444 10) 100 'normal'; $btnLater.Anchor = 'Top, Right'
  $Script:Tips.SetToolTip($btnLater, 'Close this window. Anything not added waits in "Needs your attention".')
  $btnAdd = New-Btn 'Add selected' (Pt 552 10) 134 'gold'; $btnAdd.Anchor = 'Top, Right'
  foreach ($c in $note, $btnLater, $btnAdd) { $ft.Controls.Add($c) }
  $flow = $null; try { $flow = New-Object RefSmith.StayList } catch { }
  if (-not $flow) { $flow = New-Object System.Windows.Forms.FlowLayoutPanel }
  $flow.Dock = 'Fill'; $flow.FlowDirection = 'TopDown'; $flow.WrapContents = $false; $flow.AutoScroll = $true; $flow.BackColor = $Page
  $flow.Padding = New-Object System.Windows.Forms.Padding([int](14 * $Scale), [int](6 * $Scale), [int](14 * $Scale), [int](10 * $Scale))
  $d.Controls.Add($flow); $d.Controls.Add($hl); $d.Controls.Add($hd); $d.Controls.Add($ft)
  $R.flow = $flow; $R.btnAdd = $btnAdd
  $R.width = { [int]($Script:Review.flow.ClientSize.Width - $Script:Review.flow.Padding.Horizontal - [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth) }

  # one group: a tinted heading with an "All" box, then its rows
  $R.groupDefs = @(
    @{ key = 'ready'; title = 'Ready'; text = 'Found with confidence'; bg = $OkBg; fg = $OkText; tint = (Rgb 248 250 252); all = $true }
    @{ key = 'need'; title = 'Needs your attention'; text = 'Not sure, or details missing: click a row to fix it'; bg = (Rgb 254 243 199); fg = $WarnDark; tint = $WarnBg; all = $true }
    @{ key = 'skip'; title = 'Skipped'; text = 'Nothing to do'; bg = $Slate; fg = $Navy; tint = (Rgb 248 250 252); all = $false }
    @{ key = 'added'; title = 'Added'; text = 'Filed in Papers, in their folders'; bg = $Slate; fg = $Navy; tint = (Rgb 248 250 252); all = $false }
  )
  foreach ($gd in $R.groupDefs) {
    $mine = @($findings | Where-Object { (Get-ReviewGroup $_) -eq $gd.key })
    if (-not $mine.Count) { continue }
    if ($gd.key -eq 'ready') { $mine = Get-WithSupplements $mine }
    $g = New-GroupHeader $gd -1
    foreach ($f in $mine) { [void](New-ReviewRow $f $gd.key $g) }
    Set-GroupView $g
  }
  $flow.Add_Resize({ $w = & $Script:Review.width; foreach ($c in $this.Controls) { $c.Width = $w } })

  # Add selected: added here and now; the window stays open (added rows move to "Added", problems stay with their reason)
  $btnAdd.Add_Click({
    $R = $Script:Review
    if ($R.checking) { $R.stopCheck = $true; return }   # finish checking again first
    if ($Script:FixTarget) { Close-Fix $Script:FixTarget }
    $todo = @()
    foreach ($rs in $R.rows) {
      if (@('skip', 'added') -contains $rs.group -or $rs.f.action -eq 'remove') { continue }
      if ($rs.chk -and $rs.chk.Checked -and @('add', 'attach') -contains $rs.f.action) { $todo += $rs.f }
    }
    if (-not $todo.Count) { return }
    $old = $R.dialog.Cursor; $R.dialog.Cursor = 'WaitCursor'
    try {
      $res = Add-Findings $todo $R.found $R.lib $R.keep $R.dialog
      $doneNow = @(@($res.added) | Where-Object { $_.waiting })
      if ($doneNow.Count) { Update-ToCheck $R.lib @() $doneNow }
      foreach ($rs in @($R.rows)) {
        if (@($res.added) -contains $rs.f) { Move-RowToGroup $rs 'added' }
        elseif ($res.failed.ContainsKey($rs.f)) {
          $rs.title.Text = 'Could not be finished: ' + $res.failed[$rs.f]; $rs.title.ForeColor = Rgb 185 28 28
          $Script:Tips.SetToolTip($rs.title, $rs.title.Text)
        }
      }
      foreach ($g in @($R.groups.Values)) { Set-GroupView $g }
    } finally { $R.dialog.Cursor = $old }
    Fill-LibraryBox
    Update-ReviewCounts
  })
  $btnLater.Add_Click({ $Script:Review.dialog.Close() })
  $d.Add_Activated({ try { [void](Use-DownloadForRow) } catch { } })
  $d.Add_FormClosing({
    param($s, $e)
    $R = $Script:Review
    if ($R.checking) { $R.stopCheck = $true; $e.Cancel = $true; return }   # stop checking again first, then close
    $Script:FixTarget = $null
    if ($R.result) { return }
    $later = @(); $done = @()
    foreach ($rs in $R.rows) {
      if ($rs.f.action -eq 'remove') { if ($rs.f.waiting) { $done += $rs.f }; continue }
      if (@('skip', 'added') -notcontains $rs.group) { $later += $rs.f }
    }
    $R.result = @{ add = @(); later = $later; done = $done }
  })
  Update-ReviewCounts
  [void]$d.ShowDialog($Form)
  $res = $R.result; $d.Dispose(); $Script:Review = $null; $Script:FixTarget = $null
  return $res
}

# A group's heading: All, its name and count, what it is, (Needs you: Check again), Collapse.
# $at: where in the list (-1 = at the end).
function New-GroupHeader($gd, [int]$at) {
  $R = $Script:Review; $flow = $R.flow
  $g = @{ key = $gd.key; rows = @(); gd = $gd; collapsed = $false; showAll = $false }
  $gh = New-Object System.Windows.Forms.Panel
  $gh.Height = [int](30 * $Scale); $gh.Width = (& $R.width); $gh.BackColor = $gd.tint
  $gh.Margin = New-Object System.Windows.Forms.Padding(0, [int](10 * $Scale), 0, 0)
  $gh.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px)
    $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
  $x = 10
  if ($gd.all) {
    $ca = New-Object System.Windows.Forms.CheckBox
    $ca.Text = 'All'; $ca.AutoSize = $true; $ca.Location = (Pt 10 6); $ca.Font = $Small; $ca.ForeColor = $Muted; $ca.BackColor = $gd.tint
    $ca.Tag = $g; $g.all = $ca
    $ca.Add_Click({ $g = $this.Tag; $off = @($g.rows | Where-Object { $_.chk -and $_.chk.Enabled -and $_.f.action -ne 'remove' -and -not $_.chk.Checked }).Count; Set-GroupSelected $g ($off -gt 0) })
    $gh.Controls.Add($ca); $x = 56
  }
  $pill = New-Label ($gd.title) (Pt $x 6) $null
  $pill.AutoSize = $true; $pill.Font = New-Object System.Drawing.Font('Segoe UI', 8, [System.Drawing.FontStyle]::Bold)
  $pill.BackColor = $gd.bg; $pill.ForeColor = $gd.fg; $pill.Padding = New-Object System.Windows.Forms.Padding([int](6 * $Scale), [int](1 * $Scale), [int](6 * $Scale), [int](2 * $Scale))
  $gh.Controls.Add($pill); $g.pill = $pill
  $gt = New-Label $gd.text (Pt 0 8) $null; $gt.AutoSize = $true; $gt.Font = $Small; $gt.ForeColor = $Muted; $gt.BackColor = $gd.tint
  $gh.Controls.Add($gt); $g.text = $gt
  $fold = New-Link 'Collapse'; $fold.BackColor = $gd.tint; $fold.Anchor = 'Top, Right'; $fold.Tag = $g
  $gh.Controls.Add($fold); $fold.Location = New-Object System.Drawing.Point(($gh.Width - $fold.PreferredWidth - [int](12 * $Scale)), [int](8 * $Scale))
  $fold.Add_Click({ $this.Tag.collapsed = -not $this.Tag.collapsed; Set-GroupView $this.Tag })
  $g.fold = $fold
  if ($gd.key -eq 'need') {
    $ag = New-Btn 'Check again' (Pt 0 3) 96 'normal'; $ag.Height = [int](24 * $Scale); $ag.Anchor = 'Top, Right'; $ag.Tag.g = $g
    $ag.Left = $fold.Left - [int](106 * $Scale)
    $ag.Add_Click({ if ($Script:Review.checking) { $Script:Review.stopCheck = $true } else { Invoke-CheckAgain $this.Tag.g } })
    $gh.Controls.Add($ag); $g.again = $ag
  }
  $flow.Controls.Add($gh); if ($at -ge 0) { $flow.Controls.SetChildIndex($gh, $at) }
  $g.header = $gh
  $R.groups[$gd.key] = $g
  return $g
}

# "and N more: show all" under a long group (made when the group first grows past 6 rows).
function New-MorePanel($g) {
  $R = $Script:Review
  $more = New-Object System.Windows.Forms.Panel
  $more.Height = [int](26 * $Scale); $more.Width = (& $R.width); $more.BackColor = [System.Drawing.Color]::White; $more.Margin = New-Object System.Windows.Forms.Padding(0)
  $more.Add_Paint($Script:PaintRowEdge)
  $ml = New-Link ''; $ml.Location = (Pt 32 5); $ml.Tag = $g
  $ml.Add_Click({ $this.Tag.showAll = -not $this.Tag.showAll; Set-GroupView $this.Tag })
  $more.Controls.Add($ml); $R.flow.Controls.Add($more)
  $last = 0; foreach ($rs in $g.rows) { $last = [Math]::Max($last, $R.flow.Controls.GetChildIndex($rs.row)) }
  $R.flow.Controls.SetChildIndex($more, $last + 1)
  $g.more = $more; $g.moreLink = $ml
}

# The heading's count and words, and whether Check again still has anything to do.
function Set-GroupHeading($g, [string]$text) {
  $n = @($g.rows | Where-Object { $_.f.action -ne 'remove' }).Count
  $g.pill.Text = $g.gd.title + '  ' + $n
  if ($text) { $g.text.Text = $text }
  $g.text.Left = $g.pill.Left + $g.pill.PreferredWidth + [int](8 * $Scale)
  if ($g.again) { $g.again.Visible = @($g.rows | Where-Object { @('add', 'attach', 'remove') -notcontains $_.f.action }).Count -gt 0 }
}

# Check again (Needs you): reads those PDFs again; ones now found move to Ready, selected, marked "found now".
function Invoke-CheckAgain($g) {
  $R = $Script:Review
  $todo = @($g.rows | Where-Object { @('add', 'attach', 'remove') -notcontains $_.f.action -and $_.f.path })   # only PDFs can be read again
  if (-not $todo.Count) { return }
  if ($Script:FixTarget) { Close-Fix $Script:FixTarget }
  $R.checking = $true; $R.stopCheck = $false; $g.again.Text = 'Stop'
  $old = $R.dialog.Cursor; $R.dialog.Cursor = 'AppStarting'
  $found = 0; $done = 0
  try {
    $lib = Get-CurrentLibrary; $libText = Read-TextFile $lib; $hashes = @{}
    foreach ($rs in $todo) {
      if ($R.stopCheck) { break }
      $done++
      $g.text.Text = 'Checking again ' + $done + ' of ' + $todo.Count + ' ...  ' + $found + ' found so far'
      [System.Windows.Forms.Application]::DoEvents()
      try {
        $nf = Get-PdfFinding $rs.f.path $libText $hashes
        Set-Verdict $nf
        if (@('add', 'attach') -notcontains $nf.action) { continue }
        if (Get-Missing $nf) { continue }   # found, but must fields are empty: it still needs you
        $nf.name = $rs.f.name; $nf.folders = @($rs.f.folders)
        if ($rs.f.waiting) { $nf | Add-Member -NotePropertyName waiting -NotePropertyValue $rs.f.waiting -Force }
        $rs.f = $nf
        Move-RowToReady $rs
        $found++
      } catch { Add-Log ('Could not check ' + $rs.f.name + ' again: ' + $_.Exception.Message) }
    }
  } finally {
    $R.checking = $false; $R.dialog.Cursor = $old; $g.again.Text = 'Check again'
  }
  $left = @($g.rows | Where-Object { @('add', 'attach', 'remove') -notcontains $_.f.action }).Count
  $msg = $(if ($R.stopCheck) { 'Stopped after ' + $done + ' of ' + $todo.Count + ': ' + $found + ' found.' } else { 'Checked again: ' + $found + ' of ' + $todo.Count + ' found.' }) +
    $(if ($left) { ' The rest still need you.' } else { '' })
  Set-GroupHeading $g $msg
  Set-GroupView $g
  if ($R.groups['ready']) { Set-GroupHeading $R.groups['ready'] ''; Set-GroupView $R.groups['ready'] }
  Update-ReviewCounts
  Add-Log ('Checked again: ' + $found + ' of ' + $todo.Count + ' PDFs that needed you are now found')
}

# Moves an added row into "Added" (made, collapsed, at the end when first needed).
function Move-RowToGroup($rs, [string]$key) {
  if ($key -ne 'added') { Move-RowToReady $rs; return }
  $R = $Script:Review; $flow = $R.flow
  $g = $R.groups['added']
  if (-not $g) { $gd = @($R.groupDefs | Where-Object { $_.key -eq 'added' })[0]; $g = New-GroupHeader $gd -1; $g.collapsed = $true }
  $flow.SuspendLayout()
  try {
    if ($Script:FixTarget -eq $rs) { Close-Fix $rs }
    $rs.g.rows = @($rs.g.rows | Where-Object { $_ -ne $rs })
    $g.rows = @($g.rows) + @($rs)
    $rs.g = $g; $rs.group = 'added'
    $flow.Controls.SetChildIndex($rs.row, $flow.Controls.Count - 1)
    if ($rs.chk) { $R.syncing = $true; $rs.chk.Checked = $false; $R.syncing = $false; $rs.chk.Visible = $false }
    if ($rs.toggle) { $rs.toggle.Visible = $false }
    if ($rs.scholar) { $rs.scholar.Visible = $false }
    $rs.title.ForeColor = $Muted
    foreach ($c in $rs.row, $rs.title, $rs.file, $rs.miss) { if ($c) { $c.Cursor = [System.Windows.Forms.Cursors]::Default } }
    Set-Chip $rs.chip 'added' $OkBg $OkText
    $rs.chip.Left = $rs.row.Width - $rs.chip.PreferredWidth - [int](12 * $Scale)
  } finally { $flow.ResumeLayout($true) }
}

# Moves a row (now found) from Needs you to the top of Ready, selected and marked "found now".
function Move-RowToReady($rs) {
  $R = $Script:Review; $flow = $R.flow
  $ready = $R.groups['ready']
  if (-not $ready) {
    $gd = @($R.groupDefs | Where-Object { $_.key -eq 'ready' })[0]
    $ready = New-GroupHeader $gd 0
  }
  $flow.SuspendLayout()
  try {
    $rs.g.rows = @($rs.g.rows | Where-Object { $_ -ne $rs })
    $ready.rows = @($rs) + @($ready.rows)
    $rs.g = $ready; $rs.group = 'ready'
    $flow.Controls.SetChildIndex($rs.row, $flow.Controls.GetChildIndex($ready.header) + 1)
    if ($rs.scholar) { $rs.scholar.Visible = $false }
    $rs.row.Visible = $true
    Set-RowText $rs
    if (-not $rs.f.supp) { Set-Chip $rs.chip 'found now' $OkBg $OkText }
    $rs.chip.Left = $rs.row.Width - $rs.chip.PreferredWidth - [int](12 * $Scale)
    Set-Toggle $rs 'Change'
    if ($rs.chk) { $rs.chk.Enabled = $true; $R.syncing = $true; $rs.chk.Checked = $true; $R.syncing = $false }
    if (@($ready.rows).Count -gt 6 -and -not $ready.more) { New-MorePanel $ready }
  } finally { $flow.ResumeLayout($true) }
}

# Ready: each supplement right under its paper (same DOI); supplements whose paper is not here at the end.
function Get-WithSupplements($list) {
  $doiOf = { param($x) try { ([string](ConvertFrom-Json ([string]$x.itemJson)).DOI).ToLower() } catch { '' } }
  $papers = @($list | Where-Object { -not $_.supp }); $supps = @($list | Where-Object { $_.supp })
  if (-not $supps.Count) { return ,@($list) }
  $out = @(); $used = @{}
  foreach ($p in $papers) {
    $out += $p; $d = & $doiOf $p
    if (-not $d) { continue }
    foreach ($s in $supps) {
      if ($used.ContainsKey($s) -or (& $doiOf $s) -ne $d) { continue }
      $s | Add-Member -NotePropertyName under -NotePropertyValue $true -Force
      $s.paperPdf = $true; $used[$s] = $true; $out += $s
    }
  }
  foreach ($s in $supps) { if (-not $used.ContainsKey($s)) { $out += $s } }
  return ,$out
}

# Which rows of a group show: none when collapsed; else the first 6 unless "show all".
function Set-GroupView($g) {
  $fl = $null; if ($Script:Review) { $fl = $Script:Review.flow; $fl.SuspendLayout() }   # one re-arrangement, not one per row
  try { Set-GroupRows $g } finally { if ($fl) { $fl.ResumeLayout($true) } }
}
function Set-GroupRows($g) {
  if (@($g.rows).Count -gt 6 -and -not $g.more) { New-MorePanel $g }
  if ($g.pill -and -not $Script:Review.checking) { Set-GroupHeading $g '' }
  $i = 0; $left = 0
  foreach ($rs in $g.rows) {
    if ($rs.f.action -eq 'remove') { $rs.row.Visible = $false; continue }
    $i++
    $show = (-not $g.collapsed) -and ($g.showAll -or $i -le 6)
    if (-not $show -and -not $g.collapsed) { $left++ }
    if (-not $show -and $Script:FixTarget -eq $rs) { Close-Fix $rs }
    $rs.row.Visible = $show
  }
  if ($g.more) {
    $g.more.Visible = (-not $g.collapsed) -and $i -gt 6
    $g.moreLink.Text = $(if ($g.showAll) { 'Show fewer' } else { 'and ' + $left + ' more: show all' })
  }
  $g.fold.Text = $(if ($g.collapsed) { 'Expand' } else { 'Collapse' })
  $g.fold.Left = $g.fold.Parent.Width - $g.fold.PreferredWidth - [int](12 * $Scale)
}

# ---- the gate's verdict, set once per item and kept with it (windows only read it)
# status: 'ok' (goes in), 'attention' (waits for you), 'skip' (nothing to do); missing: the must fields it lacks.
function Set-Verdict($f) {
  $m = ''
  if ($f.action -eq 'add' -and $f.itemJson) { $m = [string](Invoke-Reader 'rsMissing' @([string]$f.itemJson)) }
  $st = switch ($f.action) { 'add' { if ($m) { 'attention' } else { 'ok' } } 'attach' { 'ok' } 'choose' { 'attention' } 'none' { 'attention' } default { 'skip' } }
  $f | Add-Member -NotePropertyName status -NotePropertyValue $st -Force
  $f | Add-Member -NotePropertyName missing -NotePropertyValue $m -Force
}
# One item through the gate again (after it was changed): PubMed fills its empty fields, then its verdict.
function Invoke-Gate($f) {
  if ($f.action -eq 'add' -and $f.itemJson) {
    $p = Complete-FromPubMed ([string]$f.itemJson)
    if ($p) { if ($p.itemJson) { $f.itemJson = [string]$p.itemJson; $f.label = [string]$p.label }; Add-Log ([string]$f.label + ': ' + [string]$p.note) }
  }
  Set-Verdict $f
}
function Get-Missing($f) { if ($f.PSObject.Properties['missing']) { return [string]$f.missing } else { return '' } }
function Get-ReviewGroup($f) {
  if (-not $f.PSObject.Properties['status']) { Set-Verdict $f }
  switch ($f.status) { 'ok' { 'ready' } 'attention' { 'need' } default { 'skip' } }
}
# a row's own height: two lines, or three with "Missing: ..."
function Get-RowBase($rs) { if ($rs.miss -and $rs.miss.Visible) { return [int](62 * $Scale) } else { return [int](46 * $Scale) } }

# the thin edge round each row (the rows of a group read as one box)
$Script:PaintRowEdge = { param($s, $e)
  $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $g = $e.Graphics
  $g.DrawLine($pen, 0, 0, 0, $s.Height); $g.DrawLine($pen, $s.Width - $Px, 0, $s.Width - $Px, $s.Height)
  $g.DrawLine($pen, 0, $s.Height - $Px, $s.Width, $s.Height - $Px); $pen.Dispose()
}

function New-ReviewRow($f, [string]$group, $g) {
  $R = $Script:Review
  $w = & $R.width
  $row = New-Object System.Windows.Forms.Panel
  $row.Width = $w; $row.Height = [int](46 * $Scale); $row.BackColor = [System.Drawing.Color]::White; $row.Margin = New-Object System.Windows.Forms.Padding(0)
  $row.Add_Paint($Script:PaintRowEdge)
  $row.Add_Resize({ $this.Invalidate() })   # drawn again when it grows or shrinks: no old bottom line left above an open panel
  $rs = @{ f = $f; group = $group; g = $g; row = $row; fix = $null; chk = $null }
  $row.Tag = $rs
  if ($group -ne 'skip') {
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Location = (Pt 10 6); $chk.Size = (Sz 16 18); $chk.Tag = $rs
    $chk.Checked = ($group -eq 'ready'); $chk.Enabled = @('add', 'attach') -contains $f.action
    $chk.Add_CheckedChanged({ if (-not $Script:Review.syncing) { Update-ReviewCounts } })
    $row.Controls.Add($chk); $rs.chk = $chk
  }
  $title = New-Label '' (Pt 32 5) (Sz ($w / $Scale - 150) 18); $title.Anchor = 'Top, Left, Right'; $title.Tag = $rs
  $row.Controls.Add($title); $rs.title = $title
  $chip = New-Label '' (Pt ($w / $Scale - 114) 6) $null; $chip.AutoSize = $true; $chip.Anchor = 'Top, Right'
  $chip.Font = New-Object System.Drawing.Font('Segoe UI', 7.5, [System.Drawing.FontStyle]::Bold)
  $chip.Padding = New-Object System.Windows.Forms.Padding([int](5 * $Scale), [int](1 * $Scale), [int](5 * $Scale), [int](1 * $Scale))
  $row.Controls.Add($chip); $rs.chip = $chip
  $sub = New-Object System.Windows.Forms.FlowLayoutPanel
  $sub.Location = (Pt 32 24); $sub.AutoSize = $false; $sub.Size = New-Object System.Drawing.Size([int]($w - 44 * $Scale), [int](18 * $Scale))
  $sub.Anchor = 'Top, Left, Right'; $sub.WrapContents = $false; $sub.BackColor = [System.Drawing.Color]::White
  $file = New-Object System.Windows.Forms.Label; $file.AutoSize = $true; $file.Font = $Small; $file.ForeColor = $Muted; $file.Margin = New-Object System.Windows.Forms.Padding(0)
  $file.AutoSize = $false; $file.AutoEllipsis = $true; $file.Height = [int](16 * $Scale)
  $sub.Controls.Add($file); $rs.file = $file
  if ($f.path) {   # a reference with no PDF has nothing to open
    $open = New-IconLink ([char]0xE8A5) 'Open PDF'; $open.Tag = $rs
    $open.Add_Click({ $p = $this.Tag.f.path; if (Test-Path -LiteralPath $p) { try { Start-Process -FilePath $p } catch { [void](Show-Message @($Script:Review.dialog, ('Could not open it: ' + $_.Exception.Message), $AppName)) } } })
    $sub.Controls.Add($open)
  }
  if ($group -eq 'need') {
    $sch = New-IconLink ([char]0xE721) 'Search Google Scholar'; $sch.Tag = $rs; $rs.scholar = $sch
    $sch.Add_Click({ Start-Process ('https://scholar.google.com/scholar?q=' + [Uri]::EscapeDataString((Get-ScholarQuery $this.Tag.f))) })
    $sub.Controls.Add($sch)
  }
  if ($group -ne 'skip') {
    $tg = New-IconLink ([char]0xE70D) 'Fix'; $tg.Tag = $rs
    $tg.Add_Click({ Switch-Fix $this.Tag })
    $sub.Controls.Add($tg); $rs.toggle = $tg; Set-Toggle $rs $(if ($group -eq 'need') { 'Fix' } else { 'Change' })
  }
  $row.Controls.Add($sub)
  $miss = New-Label '' (Pt 32 43) $null; $miss.Font = $SemiBold; $miss.ForeColor = $WarnText; $miss.Visible = $false; $miss.Tag = $rs
  $row.Controls.Add($miss); $rs.miss = $miss
  if ($group -ne 'skip') {
    # the whole row opens it (its words too), not only the icon
    $sub.Tag = $rs; $file.Tag = $rs
    foreach ($c in $row, $title, $sub, $file, $miss) { $c.Cursor = $HandCursor; $c.Add_Click({ Switch-Fix $this.Tag }) }
  }
  Set-RowText $rs
  $R.flow.Controls.Add($row)
  $R.rows += $rs; $g.rows += $rs
  return $rs
}

# What a row says: the paper (or why it needs you), the file, and what will happen.
function Set-RowText($rs) {
  $f = $rs.f
  $fixed = @('add', 'attach') -contains $f.action
  if ($fixed -and $f.supp) { $rs.title.Text = $(if ($f.under) { [char]0x21B3 + ' ' } else { '' }) + 'Supplement of ' + $f.label; $rs.title.Font = $SemiBold; $rs.title.ForeColor = $Ink }
  elseif ($fixed) { $rs.title.Text = $f.label; $rs.title.Font = $SemiBold; $rs.title.ForeColor = $Ink }
  elseif ($rs.group -eq 'need') {
    $why = switch ($f.action) { 'choose' { if (@($f.candidates).Count -gt 1) { (Get-Plural @($f.candidates).Count 'possible paper') } else { 'One possible paper: please check it' } } default { [string]$f.note } }
    if (-not $why) { $why = 'Nothing found inside' }
    $rs.title.Text = $why.Substring(0, 1).ToUpper() + $why.Substring(1); $rs.title.Font = $SemiBold; $rs.title.ForeColor = $WarnText
  } else { $rs.title.Text = $(if ($f.label) { $f.label } else { $f.name }); $rs.title.Font = $SemiBold; $rs.title.ForeColor = $Muted }
  $fileText = $f.name
  if ($f.folders -and @($f.folders).Count) { $fileText += '   (' + (@($f.folders) -join ' > ') + ')' }
  if ($rs.group -eq 'skip') { $fileText += '  -  ' + $f.note }
  $rs.file.Text = $fileText
  $rs.file.Width = [Math]::Min($rs.file.PreferredWidth + [int](2 * $Scale), [int]($rs.row.Width * 0.55))
  # a new reference that lacks must fields says which (a third line); the row and its open panel make room for it
  if ($rs.miss) {
    $m = $(if ($rs.group -ne 'added') { Get-Missing $f } else { '' })
    $rs.miss.Text = 'Missing: ' + $m; $rs.miss.Visible = [bool]$m
    $base = Get-RowBase $rs
    if ($rs.fix) { $rs.fix.Top = $base }
    if (-not ($rs.fix -and $rs.fix.Visible)) { $rs.row.Height = $base }
  }
  $Script:Tips.SetToolTip($rs.file, $fileText)
  if ($fixed -and $f.supp) { Set-Chip $rs.chip $(if ($f.paperPdf) { 'supplement' } else { 'supplement  -  no paper PDF' }) $SuppBg $SuppFg }
  else { switch ($f.action) {
    'add'    { Set-Chip $rs.chip 'new' $OkBg $OkText }
    'attach' { Set-Chip $rs.chip 'attach to existing' $Slate $Navy }
    default  { Set-Chip $rs.chip '' $Slate $Navy }
  } }
  $rs.chip.Left = $rs.row.Width - $rs.chip.PreferredWidth - [int](12 * $Scale)
  if ($rs.chk) { $rs.chk.Enabled = $fixed }
}

function Set-GroupSelected($g, [bool]$on) {
  $R = $Script:Review; $R.syncing = $true
  foreach ($rs in $g.rows) { if ($rs.chk -and $rs.chk.Enabled -and $rs.f.action -ne 'remove') { $rs.chk.Checked = $on } }
  $R.syncing = $false; Update-ReviewCounts
}

function Update-ReviewCounts {
  $R = $Script:Review; if (-not $R) { return }
  $n = 0
  foreach ($rs in $R.rows) { if ($rs.chk -and $rs.chk.Checked -and $rs.f.action -ne 'remove' -and @('add', 'attach') -contains $rs.f.action) { $n++ } }
  $R.btnAdd.Text = $(if ($n) { 'Add ' + $n + ' selected' } else { 'Add selected' }); $R.btnAdd.Enabled = $n -gt 0
  $R.syncing = $true
  foreach ($g in $R.groups.Values) {
    if (-not $g.all) { continue }
    $can = @($g.rows | Where-Object { $_.chk -and $_.chk.Enabled -and $_.f.action -ne 'remove' })
    $on = @($can | Where-Object { $_.chk.Checked }).Count
    $g.all.Enabled = $can.Count -gt 0
    $g.all.CheckState = $(if (-not $can.Count -or $on -eq 0) { 'Unchecked' } elseif ($on -eq $can.Count) { 'Checked' } else { 'Indeterminate' })
  }
  $R.syncing = $false
}

# ---- fixing one row
function Switch-Fix($rs) {
  if ($rs.group -eq 'added') { return }
  if ($rs.fix -and $rs.fix.Visible) { Close-Fix $rs; return }
  if ($Script:FixTarget -and $Script:FixTarget -ne $rs) { Close-Fix $Script:FixTarget }
  if (-not $rs.fix) { New-FixPanel $rs }
  # a Ready row: the paper it found is shown first, so it can be read before adding
  if (-not $rs.addedCurrent -and $rs.f.action -eq 'add' -and $rs.f.itemJson) {
    $rs.addedCurrent = $true
    if (-not @(@($rs.f.candidates) | Where-Object { $_ -and $_.itemJson -eq $rs.f.itemJson }).Count) {
      $rs.f.candidates = @([pscustomobject]@{ label = $rs.f.label; itemJson = $rs.f.itemJson; score = 1.0 }) + @(@($rs.f.candidates) | Where-Object { $_ })
    }
  }
  Set-Candidates $rs
  $rs.fix.Visible = $true; $Script:FixTarget = $rs
  Set-Toggle $rs 'Close'
  Set-FixLayout $rs
  $fl = $Script:Review.flow
  try { $fl.AllowJump = $true } catch { }
  $fl.ScrollControlIntoView($rs.row)
  try { $fl.AllowJump = $false } catch { }
}
function Close-Fix($rs) {
  if ($rs.fix) { $rs.fix.Visible = $false }
  $rs.row.Height = Get-RowBase $rs
  Set-Toggle $rs $(if ($rs.group -eq 'need' -and @('add', 'attach') -notcontains $rs.f.action) { 'Fix' } else { 'Change' })
  if ($Script:FixTarget -eq $rs) { $Script:FixTarget = $null }
}

function New-FixPanel($rs) {
  $fw = [int]($rs.row.Width - 44 * $Scale)
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = New-Object System.Drawing.Point([int](32 * $Scale), (Get-RowBase $rs)); $p.Width = $fw; $p.BackColor = $FixBg; $p.Anchor = 'Top, Left, Right'
  $p.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($FixLine, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
  $mk = { param($t) $l = New-Label $t (Pt 10 0) (Sz ($fw / $Scale - 20) 16); $l.Font = New-Object System.Drawing.Font('Segoe UI', 7.8, [System.Drawing.FontStyle]::Bold); $l.ForeColor = $FixLabel; $l.Anchor = 'Top, Left, Right'; $l }
  $rs.lblKind = & $mk 'This PDF is'
  $rs.kind = New-Object System.Windows.Forms.Panel; $rs.kind.Location = (Pt 10 0); $rs.kind.Size = New-Object System.Drawing.Size([int]($fw - 20 * $Scale), [int](22 * $Scale)); $rs.kind.Anchor = 'Top, Left, Right'; $rs.kind.BackColor = $FixBg
  $rs.kindPaper = New-Object System.Windows.Forms.RadioButton; $rs.kindPaper.Text = 'the paper itself'; $rs.kindPaper.AutoSize = $true; $rs.kindPaper.Location = (Pt 0 1); $rs.kindPaper.BackColor = $FixBg
  $rs.kindSupp = New-Object System.Windows.Forms.RadioButton; $rs.kindSupp.Text = 'a supplement to a paper'; $rs.kindSupp.AutoSize = $true; $rs.kindSupp.Location = (Pt 150 1); $rs.kindSupp.BackColor = $FixBg
  $rs.kind.Controls.Add($rs.kindPaper); $rs.kind.Controls.Add($rs.kindSupp)
  $rs.asSupp = [bool]$rs.f.supp
  if ($rs.asSupp) { $rs.kindSupp.Checked = $true } else { $rs.kindPaper.Checked = $true }
  $rs.kindSupp.Tag = $rs
  $rs.kindSupp.Add_CheckedChanged({ $rs = $this.Tag; $rs.asSupp = $this.Checked; Set-KindWords $rs; if ($rs.det.Visible) { Show-Details $rs ([int]$rs.detIndex) } })
  $rs.lblCands = & $mk 'Possible papers'
  $rs.cands = New-Object System.Windows.Forms.Panel; $rs.cands.Location = (Pt 10 0); $rs.cands.Width = [int]($fw - 20 * $Scale); $rs.cands.Anchor = 'Top, Left, Right'; $rs.cands.BackColor = $FixBg
  $rs.lblSearch = & $mk 'Paste a DOI, PMID, link or title, or type author + year + a few words'
  $rs.search = New-Object System.Windows.Forms.TextBox; $rs.search.Location = (Pt 10 0); $rs.search.Width = [int]($fw - 96 * $Scale); $rs.search.Anchor = 'Top, Left, Right'
  $rs.btnFind = New-Btn 'Find' (Pt 0 0) 70 'normal'; $rs.btnFind.Height = [int](24 * $Scale); $rs.btnFind.Anchor = 'Top, Right'; $rs.btnFind.Left = [int]($fw - 80 * $Scale); $rs.btnFind.Tag.rs = $rs
  $rs.msg = New-Label '' (Pt 10 0) (Sz ($fw / $Scale - 20) 16); $rs.msg.Font = $Small; $rs.msg.ForeColor = $Muted; $rs.msg.Anchor = 'Top, Left, Right'
  $rs.lblFile = & $mk 'Or use a citation file'
  $rs.drop = New-Object System.Windows.Forms.Label
  $rs.drop.Text = 'Drop a citation file here (.ris .nbib .bib .enw), or click to choose one.' + "`r`n" + 'A citation file you download from the journal page now is used here by itself.'
  $rs.drop.TextAlign = 'MiddleCenter'; $rs.drop.Location = (Pt 10 0); $rs.drop.Size = New-Object System.Drawing.Size([int]($fw - 20 * $Scale), [int](36 * $Scale)); $rs.drop.Anchor = 'Top, Left, Right'
  $rs.drop.BackColor = [System.Drawing.Color]::White; $rs.drop.ForeColor = $Muted; $rs.drop.Font = $Small; $rs.drop.Cursor = $HandCursor; $rs.drop.AllowDrop = $true; $rs.drop.Tag = $rs
  $rs.drop.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]($Px * 1.5)); $pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
    $e.Graphics.DrawRectangle($pen, [int]$Px, [int]$Px, $s.Width - 2 * $Px, $s.Height - 2 * $Px); $pen.Dispose() })
  $rs.btnHand = New-Btn 'Type by hand...' (Pt 10 0) 112 'normal'; $rs.btnHand.Height = [int](26 * $Scale); $rs.btnHand.Tag.rs = $rs
  $rs.btnRemove = New-Btn 'Not a paper: remove' (Pt 128 0) 146 'danger'; $rs.btnRemove.Height = [int](26 * $Scale); $rs.btnRemove.Tag.rs = $rs
  # the chosen paper, in full: read it (and open it at its DOI) before confirming
  $dw = [int]($fw - 20 * $Scale)
  $rs.det = New-Object System.Windows.Forms.Panel; $rs.det.Location = (Pt 10 0); $rs.det.Width = $dw; $rs.det.Anchor = 'Top, Left, Right'
  $rs.det.BackColor = [System.Drawing.Color]::White; $rs.det.Visible = $false
  $rs.det.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($FixLine, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
  $rs.detText = New-Object System.Windows.Forms.Label; $rs.detText.AutoSize = $false; $rs.detText.Location = (Pt 10 8); $rs.detText.Width = [int]($dw - 20 * $Scale)
  $rs.detText.Anchor = 'Top, Left, Right'; $rs.detText.ForeColor = $Ink; $rs.detText.BackColor = [System.Drawing.Color]::White; $rs.detText.UseMnemonic = $false
  $rs.detLinks = New-Object System.Windows.Forms.FlowLayoutPanel; $rs.detLinks.Location = (Pt 10 0); $rs.detLinks.Size = New-Object System.Drawing.Size([int]($dw - 362 * $Scale), [int](20 * $Scale))   # ends 10 before Edit
  $rs.detLinks.WrapContents = $false; $rs.detLinks.BackColor = [System.Drawing.Color]::White; $rs.detLinks.Anchor = 'Top, Left, Right'
  $rs.lnkDoi = New-Link ('Open at DOI ' + [char]0x2197); $rs.lnkDoi.Margin = New-Object System.Windows.Forms.Padding(0, [int](4 * $Scale), [int](10 * $Scale), 0)
  $rs.lnkPm = New-Link ('PubMed ' + [char]0x2197); $rs.lnkPm.Margin = New-Object System.Windows.Forms.Padding(0, [int](4 * $Scale), 0, 0)
  $rs.lnkDoi.Add_Click({ if ($this.Tag) { Start-Process ([string]$this.Tag) } }); $rs.lnkPm.Add_Click({ if ($this.Tag) { Start-Process ([string]$this.Tag) } })
  $rs.detLinks.Controls.Add($rs.lnkDoi); $rs.detLinks.Controls.Add($rs.lnkPm)
  $rs.btnConfirm = New-Btn 'Confirm' (Pt 0 0) 160 'gold'; $rs.btnConfirm.Height = [int](26 * $Scale); $rs.btnConfirm.Anchor = 'Top, Right'; $rs.btnConfirm.Left = [int]($dw - 170 * $Scale); $rs.btnConfirm.Tag.rs = $rs
  $rs.btnCancel = New-Btn 'Cancel' (Pt 0 0) 80 'normal'; $rs.btnCancel.Height = [int](26 * $Scale); $rs.btnCancel.Anchor = 'Top, Right'; $rs.btnCancel.Left = [int]($dw - 256 * $Scale); $rs.btnCancel.Tag.rs = $rs
  $rs.btnEdit = New-Btn 'Edit...' (Pt 0 0) 80 'normal'; $rs.btnEdit.Height = [int](26 * $Scale); $rs.btnEdit.Anchor = 'Top, Right'; $rs.btnEdit.Left = [int]($dw - 342 * $Scale); $rs.btnEdit.Tag.rs = $rs
  foreach ($c in $rs.detText, $rs.detLinks, $rs.btnConfirm, $rs.btnCancel, $rs.btnEdit) { $rs.det.Controls.Add($c) }
  # The card for this row comes first (Update-QuickCard): missing details, "Is this the paper?", or nothing found.
  # Every other way to fix it is under "Other ways to fix" (all of it, as before).
  $rs.quick = New-Object System.Windows.Forms.Panel; $rs.quick.Location = (Pt 10 8); $rs.quick.Width = [int]($fw - 20 * $Scale); $rs.quick.Anchor = 'Top, Left, Right'
  $rs.quick.BackColor = [System.Drawing.Color]::White
  $rs.quick.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($FixLine, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
  $rs.lnkMore = New-Object System.Windows.Forms.Label; $rs.lnkMore.AutoSize = $true; $rs.lnkMore.Font = $LinkFont; $rs.lnkMore.ForeColor = $Navy2; $rs.lnkMore.Cursor = $HandCursor
  $rs.lnkMore.Location = (Pt 10 0); $rs.lnkMore.Tag = $rs; $rs.lnkMore.BackColor = $FixBg
  $rs.lnkMore.Add_Click({ $rs = $this.Tag; $rs.moreShown = -not $rs.moreShown; Set-FixLayout $rs })
  $rs.more = New-Object System.Windows.Forms.Panel; $rs.more.Location = (Pt 0 0); $rs.more.Width = $fw; $rs.more.Anchor = 'Top, Left, Right'; $rs.more.BackColor = $FixBg
  foreach ($c in $rs.lblKind, $rs.kind, $rs.lblCands, $rs.cands, $rs.det, $rs.lblSearch, $rs.search, $rs.btnFind, $rs.msg, $rs.lblFile, $rs.drop, $rs.btnHand, $rs.btnRemove) { $rs.more.Controls.Add($c) }
  foreach ($c in $rs.quick, $rs.lnkMore, $rs.more) { $p.Controls.Add($c) }
  $rs.moreShown = $false
  $rs.fix = $p; $rs.row.Controls.Add($p)
  Set-KindWords $rs
  if ($rs.f.clues -and $rs.f.clues.title -and $rs.group -eq 'need') { $rs.search.Text = [string]$rs.f.clues.title }

  $rs.btnFind.Add_Click({ Find-ForRow $this.Tag.rs })
  $rs.search.Tag = $rs
  $rs.search.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; Find-ForRow $s.Tag } })
  $rs.drop.Add_Click({
    $o = New-Object System.Windows.Forms.OpenFileDialog
    $o.Title = 'Choose the citation file for this PDF'; $o.Filter = 'Citation files|*.nbib;*.ris;*.bib;*.enw;*.xml;*.txt|All files|*.*'; $o.InitialDirectory = $WatchFolder
    if ($o.ShowDialog($Script:Review.dialog) -eq 'OK') { Use-CitationFileForRow $this.Tag $o.FileName }
  })
  $rs.drop.Add_DragEnter({ param($s, $e) if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy } })
  $rs.drop.Add_DragDrop({ param($s, $e) $files = @($e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)); if ($files.Count) { Use-CitationFileForRow $s.Tag ([string]$files[0]) } })
  $rs.btnConfirm.Add_Click({ Confirm-Candidate $this.Tag.rs ([int]$this.Tag.rs.detIndex) })
  $rs.btnEdit.Add_Click({ Edit-Candidate $this.Tag.rs ([int]$this.Tag.rs.detIndex) })
  $rs.btnCancel.Add_Click({ Remove-Candidate $this.Tag.rs ([int]$this.Tag.rs.detIndex) })
  $rs.btnHand.Add_Click({
    $rs = $this.Tag.rs; $pre = @{}
    if ($rs.f.clues) { $pre['title'] = $rs.f.clues.title; $pre['year'] = $rs.f.clues.year; $pre['DOI'] = $rs.f.clues.doi; $pre['authors'] = $rs.f.clues.author }
    $newId = Show-HandForm 'article-journal' $pre $Script:Review.dialog
    if ($newId) {
      $rs.f.action = 'attach'; $rs.f.id = $newId; $rs.f.itemJson = ''
      $rs.f.supp = [bool]$rs.asSupp
      if ($rs.f.supp) { $rs.f.paperPdf = [bool](ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @((Read-TextFile (Get-CurrentLibrary)), $newId))).pdf }
      $rs.f.label = [string](ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @((Read-TextFile (Get-CurrentLibrary)), $newId))).label
      Complete-RowFix $rs
    }
  })
  $rs.btnRemove.Add_Click({
    $rs = $this.Tag.rs; Close-Fix $rs
    $rs.f.action = 'remove'
    if ($rs.chk) { $rs.chk.Checked = $false }
    Set-GroupView $rs.g
    Update-ReviewCounts
  })
}

# Confirm (or "Yes, that's it"): this possible paper is the one.
function Confirm-Candidate($rs, [int]$i) {
  $c = @($rs.f.candidates | Where-Object { $_ })[$i]
  if (-not $c) { return }
  $rs.f.action = 'add'; $rs.f.itemJson = [string]$c.itemJson; $rs.f.label = [string]$c.label; $rs.f.id = ''
  Set-RowSupp $rs
  $rs.msg.Text = ''
  Complete-RowFix $rs
}
# Edit: this paper in the Add by hand form, filled in. Save changes only this possible paper (not the library);
# Confirm then takes the edited one.
function Edit-Candidate($rs, [int]$i) {
  $c = @($rs.f.candidates | Where-Object { $_ })[$i]
  if (-not $c) { return }
  $e = Show-HandForm '' $null $Script:Review.dialog -EditItemJson ([string]$c.itemJson)
  if ($e -and $e.itemJson) {
    # a Ready row whose paper is this one: it takes the edited paper too, so Add selected adds what was edited
    if ($rs.f.action -eq 'add' -and [string]$rs.f.itemJson -eq [string]$c.itemJson) { $rs.f.itemJson = [string]$e.itemJson; $rs.f.label = [string]$e.label; Invoke-Gate $rs.f; Set-RowText $rs }
    $c.itemJson = [string]$e.itemJson; $c.label = [string]$e.label
    Show-Details $rs $i
    try { $rb = $rs.cands.Controls[$i]; if ($rb -is [System.Windows.Forms.RadioButton]) { $rb.Text = [string]$e.label + '   (edited)' } } catch { }
    Update-QuickCard $rs; Set-FixLayout $rs
  }
}
# Cancel (or "No"): this paper is not it. It leaves the list; a list from a file or search that is then empty
# gives back the papers there were before.
function Remove-Candidate($rs, [int]$i) {
  $list = @($rs.f.candidates | Where-Object { $_ }); $keep = @()
  for ($k = 0; $k -lt $list.Count; $k++) { if ($k -ne $i) { $keep += $list[$k] } }
  if (-not $keep.Count -and $rs.prevCands) { $keep = @($rs.prevCands); $rs.prevCands = $null }
  $rs.f.candidates = $keep
  $rs.msg.Text = ''
  Set-Candidates $rs $true
}
# Which card a row opens with: 'missing' (found, but must fields empty), 'which' (not sure which paper),
# 'none' (nothing found), or '' (a found row: no card; its other ways show at once, as before).
function Get-FixKind($rs) {
  $f = $rs.f; $fixed = @('add', 'attach') -contains $f.action
  if ($fixed -and $f.itemJson -and (Get-Missing $f)) { return 'missing' }
  if ($fixed) { return '' }
  if (@($f.candidates | Where-Object { $_ }).Count) { return 'which' }
  return 'none'
}
# The card at the top of an open row.
#   missing: only the empty must fields, Save, and "Edit all fields..."
#   which:   "Is this the paper?" with its details; Yes, that's it / No / Edit...
#   none:    "Nothing found": a box to paste a DOI, PMID, link or title, and Find
function Update-QuickCard($rs) {
  $q = $rs.quick; $kind = Get-FixKind $rs; $rs.fixKind = $kind
  foreach ($c in @($q.Controls)) { $q.Controls.Remove($c); $c.Dispose() }
  if (-not $kind) { $q.Visible = $false; return }
  $q.Visible = $true
  $w = $q.Width; $y = [int](8 * $Scale); $pad = [int](10 * $Scale)
  $head = { param([string]$t) $l = New-Label $t (Pt 10 0) $null; $l.Top = $y; $l.Font = $SemiBold; $l.ForeColor = $Ink; $q.Controls.Add($l); $l }
  $btn = { param([string]$t, [string]$kindB, [int]$wB, [int]$x) $b = New-Btn $t (Pt 0 0) $wB $kindB; $b.Height = [int](26 * $Scale); $b.Left = $x; $b.Top = $y; $b.Tag.rs = $rs; $q.Controls.Add($b); $b }
  if ($kind -eq 'missing') {
    [void](& $head 'Details missing: fill them in'); $y += [int](24 * $Scale)
    $fo = ConvertFrom-Json (Invoke-Reader 'rsFieldsOfItem' @([string]$rs.f.itemJson))
    $musts = @(ConvertFrom-Json (Invoke-Reader 'rsMustFields' @([string]$fo.type)))
    $rs.qboxes = @{}
    foreach ($m in $musts) {
      $ks = @(@($m.keys) | ForEach-Object { [string]$_ })
      if (@($ks | Where-Object { [string]$fo.$_ }).Count) { continue }        # filled: not shown
      $k = $ks[0]
      $l = New-Label ([string]$m.label) (Pt 10 0) $null; $l.Top = $y + [int](3 * $Scale); $q.Controls.Add($l)
      $t = New-Object System.Windows.Forms.TextBox; $t.Left = [int](150 * $Scale); $t.Top = $y; $t.Width = $w - [int](160 * $Scale); $t.Anchor = 'Top, Left, Right'
      if ($k -eq 'authors' -or $k -eq 'editors') { $t.Multiline = $true; $t.Height = [int](40 * $Scale); Add-BoxHint $t 'One per line: Family, Given' }
      $q.Controls.Add($t); $rs.qboxes[$k] = $t
      $y += $t.Height + [int](6 * $Scale)
    }
    $y += [int](2 * $Scale)
    $sv = & $btn 'Save' 'gold' 90 ($w - [int](100 * $Scale)); $sv.Anchor = 'Top, Right'
    $sv.Add_Click({
      $rs = $this.Tag.rs
      $fo = ConvertFrom-Json (Invoke-Reader 'rsFieldsOfItem' @([string]$rs.f.itemJson))
      foreach ($k in @($rs.qboxes.Keys)) { $fo | Add-Member -NotePropertyName $k -NotePropertyValue $rs.qboxes[$k].Text -Force }
      $r = ConvertFrom-Json (Invoke-Reader 'rsEditItem' @([string]$rs.f.itemJson, [string](ConvertTo-Json -InputObject $fo -Compress)))
      if ($r.error) { Set-FixMessage $rs ('Could not save: ' + [string]$r.error) $WarnText; return }
      $rs.f.itemJson = [string]$r.itemJson; $rs.f.label = [string]$r.label
      Complete-RowFix $rs
      if ($rs.fix.Visible) { Update-QuickCard $rs; Set-FixLayout $rs }
    })
    $ea = & $btn 'Edit all fields...' 'normal' 130 ($w - [int](236 * $Scale)); $ea.Anchor = 'Top, Right'
    $ea.Add_Click({
      $rs = $this.Tag.rs
      $e = Show-HandForm '' $null $Script:Review.dialog -EditItemJson ([string]$rs.f.itemJson)
      if ($e -and $e.itemJson) { $rs.f.itemJson = [string]$e.itemJson; $rs.f.label = [string]$e.label; Complete-RowFix $rs; if ($rs.fix.Visible) { Update-QuickCard $rs; Set-FixLayout $rs } }
    })
    $y += [int](26 * $Scale)
  } elseif ($kind -eq 'which') {
    $list = @($rs.f.candidates | Where-Object { $_ })
    $i = [int]$rs.detIndex; if ($i -lt 0 -or $i -ge $list.Count) { $i = 0 }
    [void](& $head $(if ($rs.asSupp) { 'Is this the paper it is a supplement of?' } else { 'Is this the paper?' }))
    if ($list.Count -gt 1) { $n = New-Label ('possible paper ' + ($i + 1) + ' of ' + $list.Count) (Pt 0 0) $null; $n.Font = $Small; $n.ForeColor = $Muted; $n.Top = $y + [int](3 * $Scale); $n.Left = $w - $n.PreferredWidth - $pad; $n.Anchor = 'Top, Right'; $q.Controls.Add($n) }
    $y += [int](24 * $Scale)
    $c = $list[$i]
    $txt = Format-ItemDetails ([string]$c.itemJson)
    $doi = ''; $pmid = ''; try { $it = ConvertFrom-Json ([string]$c.itemJson); $doi = [string]$it.DOI; $pmid = [string]$it.PMID } catch { }
    try { if ($doi) { $have = ConvertFrom-Json (Invoke-Reader 'rsItemByDoi' @((Read-TextFile (Get-CurrentLibrary)), $doi)); if ($have.id) { $txt += "`r`n" + 'Already in your library' + $(if ($rs.asSupp) { ': the supplement is attached to it' } else { ': the PDF is attached to it' }) } } } catch { }
    $dt = New-Object System.Windows.Forms.Label; $dt.AutoSize = $false; $dt.UseMnemonic = $false; $dt.Left = $pad; $dt.Top = $y; $dt.Width = $w - 2 * $pad; $dt.Anchor = 'Top, Left, Right'
    $dt.Text = $txt; $dt.Height = [System.Windows.Forms.TextRenderer]::MeasureText($txt, $Font, (New-Object System.Drawing.Size($dt.Width, 0)), [System.Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix').Height + [int](2 * $Scale)
    $q.Controls.Add($dt); $y += $dt.Height + [int](6 * $Scale)
    $x = $pad
    if ($doi) { $ld = New-Link ('Open at DOI ' + [char]0x2197); $ld.Margin = New-Object System.Windows.Forms.Padding(0); $ld.Left = $x; $ld.Top = $y + [int](4 * $Scale); $ld.Tag = 'https://doi.org/' + $doi; $ld.Add_Click({ Start-Process ([string]$this.Tag) }); $q.Controls.Add($ld); $x += $ld.PreferredWidth + $pad }
    if ($pmid) { $lp = New-Link ('PubMed ' + [char]0x2197); $lp.Margin = New-Object System.Windows.Forms.Padding(0); $lp.Left = $x; $lp.Top = $y + [int](4 * $Scale); $lp.Tag = 'https://pubmed.ncbi.nlm.nih.gov/' + $pmid + '/'; $lp.Add_Click({ Start-Process ([string]$this.Tag) }); $q.Controls.Add($lp) }
    $yes = & $btn $(if ($rs.asSupp) { 'Yes, a supplement of it' } else { "Yes, that's it" }) 'gold' 150 ($w - [int](160 * $Scale)); $yes.Anchor = 'Top, Right'; $yes.Tag.i = $i
    $no = & $btn 'No' 'normal' 60 ($w - [int](226 * $Scale)); $no.Anchor = 'Top, Right'; $no.Tag.i = $i
    $ed = & $btn 'Edit...' 'normal' 70 ($w - [int](302 * $Scale)); $ed.Anchor = 'Top, Right'; $ed.Tag.i = $i
    $yes.Add_Click({ Confirm-Candidate $this.Tag.rs ([int]$this.Tag.i) })
    $no.Add_Click({ Remove-Candidate $this.Tag.rs ([int]$this.Tag.i) })
    $ed.Add_Click({ Edit-Candidate $this.Tag.rs ([int]$this.Tag.i) })
    $y += [int](26 * $Scale)
  } else {
    [void](& $head 'Nothing found'); $y += [int](22 * $Scale)
    $l = New-Label 'Paste a DOI, PMID, link or title, or type author + year + a few words:' (Pt 10 0) $null; $l.Top = $y; $l.ForeColor = $Muted; $q.Controls.Add($l); $y += [int](20 * $Scale)
    $t = New-Object System.Windows.Forms.TextBox; $t.Left = $pad; $t.Top = $y; $t.Width = $w - [int](100 * $Scale); $t.Anchor = 'Top, Left, Right'; $t.Text = $rs.search.Text; $t.Tag = $rs
    $q.Controls.Add($t)
    $fb = & $btn 'Find' 'gold' 70 ($w - [int](80 * $Scale)); $fb.Anchor = 'Top, Right'; $fb.Top = $y - [int](1 * $Scale); $fb.Tag.box = $t
    $fb.Add_Click({ $rs = $this.Tag.rs; $rs.search.Text = $this.Tag.box.Text; Find-ForRow $rs })
    $t.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; $rs = $s.Tag; $rs.search.Text = $s.Text; Find-ForRow $rs } })
    $y += [int](28 * $Scale)
  }
  # what is happening (looking up, found, still missing...), shown in the card too
  $rs.qmsg = New-Label '' (Pt 10 0) $null; $rs.qmsg.AutoSize = $false; $rs.qmsg.Left = $pad; $rs.qmsg.Width = $w - 2 * $pad; $rs.qmsg.Height = [int](16 * $Scale); $rs.qmsg.Font = $Small; $rs.qmsg.Anchor = 'Top, Left, Right'
  $rs.qmsg.Top = $y; $rs.qmsg.Text = $rs.msg.Text; $rs.qmsg.ForeColor = $rs.msg.ForeColor; $rs.qmsg.Visible = [bool]$rs.msg.Text; $q.Controls.Add($rs.qmsg)
  if ($rs.qmsg.Visible) { $y += $rs.qmsg.Height + [int](2 * $Scale) }
  $q.Height = $y + [int](8 * $Scale)
}

# The possible papers as choices (the first is chosen).
function Set-Candidates($rs, [bool]$noneChosen = $false) {
  $rs.cands.Controls.Clear(); $rs.det.Visible = $false
  $list = @($rs.f.candidates | Where-Object { $_ })
  $y = 0
  if (-not $list.Count) {
    $l = New-Label 'None found yet. Use one of the ways below.' (Pt 0 2) (Sz ($rs.cands.Width / $Scale) 18); $l.ForeColor = $Muted; $l.Font = $Small
    $rs.cands.Controls.Add($l); $y = [int](22 * $Scale)
  }
  for ($i = 0; $i -lt [Math]::Min(6, $list.Count); $i++) {
    $c = $list[$i]
    $rb = New-Object System.Windows.Forms.RadioButton
    $how = if ([double]$c.score -ge 0.9) { 'title matches' } elseif ([double]$c.score -ge 0.6) { 'close' } else { 'unlikely' }
    $rb.Text = [string]$c.label + '   (' + $how + ')'; $rb.AutoSize = $false; $rb.AutoEllipsis = $true
    $rb.Location = New-Object System.Drawing.Point(0, $y); $rb.Size = New-Object System.Drawing.Size($rs.cands.Width, [int](20 * $Scale)); $rb.Anchor = 'Top, Left, Right'
    $rb.Tag = @{ i = $i; rs = $rs }; $rb.BackColor = $FixBg
    $rb.Add_CheckedChanged({ if ($this.Checked) { Show-Details $this.Tag.rs $this.Tag.i } })
    $rs.cands.Controls.Add($rb); $y += [int](21 * $Scale)
  }
  $rs.cands.Height = [Math]::Max([int](4 * $Scale), $y)
  if ($list.Count -and -not $noneChosen) { $rs.cands.Controls[0].Checked = $true }   # shows its details
  if (-not $list.Count -or $noneChosen) { $rs.detIndex = 0 }
  Update-QuickCard $rs
  Set-FixLayout $rs
}

# The fields of one possible paper, to read before confirming.
function Format-ItemDetails([string]$json) {
  try { $it = ConvertFrom-Json $json } catch { return '' }
  $names = { param($list) @(@($list) | Where-Object { $_ } | ForEach-Object { if ($_.literal) { [string]$_.literal } else { (@([string]$_.family, [string]$_.given) | Where-Object { $_ }) -join ', ' } }) }
  $first = { param($v) $x = @($v | Where-Object { $_ }); if ($x.Count) { [string]$x[0] } else { '' } }
  $types = @{ 'article-journal' = 'Journal article'; 'chapter' = 'Book chapter'; 'book' = 'Book'; 'report' = 'Report'; 'webpage' = 'Web page'
    'paper-conference' = 'Conference paper'; 'thesis' = 'Thesis'; 'document' = 'Other'; 'dataset' = 'Dataset'; 'review' = 'Review' }
  $t = [string]$it.type; $kind = if ($types[$t]) { $types[$t] } elseif ($t) { $t } else { 'Reference' }
  $lines = @()
  $title = & $first $it.title; if ($title) { $lines += $title }
  $a = @(& $names $it.author)
  if ($a.Count) { $lines += 'Authors: ' + $(if ($a.Count -gt 12) { ($a[0..9] -join '; ') + '; and ' + ($a.Count - 10) + ' more' } else { $a -join '; ' }) }
  $ed = @(& $names $it.editor); if ($ed.Count) { $lines += 'Editors: ' + ($ed -join '; ') }
  $in = & $first $it.'container-title'
  $lines += $kind + $(if ($in) { ' in: ' + $in } else { '' })
  $more = @()
  if ($it.genre) { $more += [string]$it.genre }
  if ($it.number) { $more += 'Report number ' + $it.number }
  if ($it.'collection-title') { $more += 'Series: ' + [string]$it.'collection-title' }
  if ($more.Count) { $lines += ($more -join '  -  ') }
  $year = ''; try { $dp = $it.issued.'date-parts'; if ($dp) { $year = [string]$dp[0][0] } } catch { }
  if (-not $year -and $it.issued.raw) { $year = [string]$it.issued.raw }
  $where = @()
  if ($year) { $where += $year }
  if ($it.volume) { $where += 'volume ' + $it.volume + $(if ($it.issue) { ' (' + $it.issue + ')' } else { '' }) }
  if ($it.page) { $where += 'pages ' + $it.page }
  $pub = (@([string]$it.publisher, [string]$it.'publisher-place') | Where-Object { $_ }) -join ', '
  if ($pub) { $where += $pub }
  if ($where.Count) { $lines += ($where -join '  -  ') }
  $ids = @(); if ($it.DOI) { $ids += 'DOI ' + $it.DOI }; if ($it.PMID) { $ids += 'PMID ' + $it.PMID }
  if ($ids.Count) { $lines += ($ids -join '  -  ') }
  return ($lines -join "`r`n")
}

# The words that follow the choice "the paper itself / a supplement to a paper"
function Set-KindWords($rs) {
  $rs.btnConfirm.Text = $(if ($rs.asSupp) { 'Confirm as supplement' } else { 'Confirm' })
  $rs.lblCands.Text = $(if ($rs.asSupp) { 'Which paper is it a supplement of? Possible papers' } else { 'Possible papers' })
}
# Confirmed: a supplement (or not), and whether its paper already has its PDF
function Set-RowSupp($rs) {
  $rs.f.supp = [bool]$rs.asSupp
  if (-not $rs.f.supp) { return }
  $rs.f.paperPdf = $false
  try {
    $d = [string](ConvertFrom-Json $rs.f.itemJson).DOI
    if ($d) { $rs.f.paperPdf = [bool](ConvertFrom-Json (Invoke-Reader 'rsItemByDoi' @((Read-TextFile (Get-CurrentLibrary)), $d))).pdf }
    if (-not $rs.f.paperPdf) { foreach ($o in $Script:Review.rows) { if ($o -ne $rs -and -not $o.f.supp -and $o.f.itemJson -and ([string](ConvertFrom-Json $o.f.itemJson).DOI) -eq $d) { $rs.f.paperPdf = $true } } }
  } catch { }
}

function Show-Details($rs, [int]$i) {
  $c = @($rs.f.candidates | Where-Object { $_ })[$i]
  if (-not $c) { $rs.det.Visible = $false; Set-FixLayout $rs; return }
  $rs.detIndex = $i
  $doi = ''; $pmid = ''
  try { $it = ConvertFrom-Json ([string]$c.itemJson); $doi = [string]$it.DOI; $pmid = [string]$it.PMID } catch { }
  $txt = Format-ItemDetails ([string]$c.itemJson)
  # already in the library? (then it is attached to that reference, not added again)
  try {
    if ($doi) {
      $have = ConvertFrom-Json (Invoke-Reader 'rsItemByDoi' @((Read-TextFile (Get-CurrentLibrary)), $doi))
      if ($have.id) { $txt += "`r`n" + 'Already in your library' + $(if ($rs.asSupp) { ': the supplement is attached to it' } else { ': the PDF is attached to it' }) }
    }
  } catch { }
  $rs.detText.Text = $txt
  $rs.lnkDoi.Visible = [bool]$doi; $rs.lnkDoi.Tag = $(if ($doi) { 'https://doi.org/' + $doi } else { '' })
  $rs.lnkPm.Visible = [bool]$pmid; $rs.lnkPm.Tag = $(if ($pmid) { 'https://pubmed.ncbi.nlm.nih.gov/' + $pmid + '/' } else { '' })
  $rs.det.Visible = $true
  Set-FixLayout $rs
}

function Set-FixMessage($rs, [string]$text, $color) {
  $rs.msg.Text = $text; $rs.msg.ForeColor = $(if ($color) { $color } else { $Muted })
  if ($rs.quick -and $rs.quick.Visible -and $rs.qmsg -and -not $rs.qmsg.IsDisposed) {
    $was = $rs.qmsg.Visible; $rs.qmsg.Text = $text; $rs.qmsg.ForeColor = $rs.msg.ForeColor; $rs.qmsg.Visible = [bool]$text
    if ($was -ne $rs.qmsg.Visible) { $rs.quick.Height += $(if ($rs.qmsg.Visible) { 1 } else { -1 }) * ($rs.qmsg.Height + [int](2 * $Scale)) }
  }
  Set-FixLayout $rs; [System.Windows.Forms.Application]::DoEvents()
}

# Stacks the parts of the fix panel and sizes the row to fit.
function Set-FixLayout($rs) {
  if (-not $rs.fix) { return }
  # the card, then "Other ways to fix", then (when open) every other way, stacked in their own panel
  $top = [int](8 * $Scale)
  $showMore = $rs.moreShown -or -not $rs.quick.Visible
  if ($rs.quick.Visible) { $rs.quick.Top = $top; $top += $rs.quick.Height + [int](8 * $Scale); $rs.lnkMore.Visible = $true }
  else { $rs.lnkMore.Visible = $false }
  if ($rs.lnkMore.Visible) {
    $rs.lnkMore.Text = 'Other ways to fix ' + $(if ($rs.moreShown) { [char]0x25B4 } else { [char]0x25BE })
    $rs.lnkMore.Top = $top; $top += $rs.lnkMore.Height + [int](4 * $Scale)
  }
  $rs.more.Visible = $showMore; $rs.more.Top = $top
  $y = 0; $gap = [int](6 * $Scale)
  $rs.lblKind.Top = $y; $y += $rs.lblKind.Height + [int](1 * $Scale)
  $rs.kind.Top = $y; $y += $rs.kind.Height + $gap
  $rs.lblCands.Top = $y; $y += $rs.lblCands.Height + [int](2 * $Scale)
  $rs.cands.Top = $y; $y += $rs.cands.Height + $gap
  if ($rs.det.Visible) {
    $flags = [System.Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix'
    $th = [System.Windows.Forms.TextRenderer]::MeasureText($rs.detText.Text, $rs.detText.Font, (New-Object System.Drawing.Size($rs.detText.Width, 0)), $flags).Height
    $rs.detText.Height = $th + [int](2 * $Scale)
    $ly = $rs.detText.Top + $rs.detText.Height + [int](6 * $Scale)
    $rs.detLinks.Top = $ly + [int](2 * $Scale); $rs.btnConfirm.Top = $ly; $rs.btnCancel.Top = $ly; $rs.btnEdit.Top = $ly
    $rs.det.Height = $ly + $rs.btnConfirm.Height + [int](8 * $Scale)
    $rs.det.Top = $y; $y += $rs.det.Height + $gap
  }
  $rs.lblSearch.Top = $y; $y += $rs.lblSearch.Height + [int](2 * $Scale)
  $rs.search.Top = $y; $rs.btnFind.Top = $y - [int](1 * $Scale); $y += [int](26 * $Scale)
  $rs.msg.Visible = [bool]$rs.msg.Text
  if ($rs.msg.Visible) { $rs.msg.Top = $y; $y += $rs.msg.Height + [int](2 * $Scale) }
  $y += $gap
  $rs.lblFile.Top = $y; $y += $rs.lblFile.Height + [int](2 * $Scale)
  $rs.drop.Top = $y; $y += $rs.drop.Height + [int](8 * $Scale)
  foreach ($c in $rs.btnHand, $rs.btnRemove) { $c.Top = $y }
  $y += $rs.btnHand.Height + [int](8 * $Scale)
  $rs.more.Height = $y
  $y = $(if ($showMore) { $top + $y } else { $top + [int](4 * $Scale) })
  $rs.fix.Height = $y
  if ($rs.fix.Visible) { $rs.row.Height = (Get-RowBase $rs) + $y + [int](8 * $Scale) }
}

# The row is fixed: it is selected and closes.
function Complete-RowFix($rs) {
  # the chosen or corrected reference goes through the gate again (PubMed fills empty fields), and gets its new verdict
  Set-FixMessage $rs 'Checking...' $null
  Invoke-Gate $rs.f
  Set-FixMessage $rs '' $null
  $m = Get-Missing $rs.f
  if ($m) {
    # the paper is chosen, but must fields are empty: the panel stays open (its card now asks for those fields)
    # and the row is not selected
    Set-RowText $rs
    if ($rs.quick) { Update-QuickCard $rs }
    Set-FixMessage $rs ('Still missing: ' + $m + '. Fill them in above (or Edit all fields...), or select the row to add it as it is.') $WarnText
    if ($rs.chk) { $rs.chk.Enabled = $true }
    Update-ReviewCounts
    return
  }
  Close-Fix $rs
  Set-RowText $rs
  if ($rs.chk) { $rs.chk.Enabled = $true; $rs.chk.Checked = $true }
  Update-ReviewCounts
}

# The search box: a DOI, a PMID, a link holding one of them, or words to search Crossref with.
function Find-ForRow($rs) {
  $q = $rs.search.Text.Trim()
  if (-not $q) { Set-FixMessage $rs 'Type or paste something to find first.' $WarnText; return }
  $old = $rs.fix.Cursor; $rs.fix.Cursor = 'WaitCursor'
  try {
    $found = @()
    if ($q -match '(10\.\d{4,9}/[^\s"<>]+)') {
      $doi = $Matches[1] -replace '[.,;)\]]+$', ''
      Set-FixMessage $rs ('Looking up DOI ' + $doi + ' at Crossref...') $null
      try { $j = Get-WebText ('https://api.crossref.org/works/' + (ConvertTo-UrlDoi $doi)) } catch { Set-FixMessage $rs ('Crossref does not know DOI ' + $doi + '.') $WarnText; return }
      $c = ConvertFrom-Json (Invoke-Reader 'rsFromCrossrefChecked' @($j, $rs.f.cluesJson))
      $found = @([pscustomobject]@{ label = [string]$c.label; itemJson = [string]$c.itemJson; score = 1.0 })
    } elseif ($q -match '^(pmid:?\s*)?(\d{4,9})$' -or $q -match 'pubmed\.ncbi\.nlm\.nih\.gov/(\d{4,9})') {
      $pmid = $(if ($Matches[2]) { $Matches[2] } else { $Matches[1] })
      Set-FixMessage $rs ('Looking up PMID ' + $pmid + ' at PubMed...') $null
      try { $txt = Get-WebText ('https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=pubmed&rettype=medline&retmode=text&tool=refsmith&id=' + $pmid) } catch { Set-FixMessage $rs 'PubMed could not be reached.' $WarnText; return }
      $p = ConvertFrom-Json (Invoke-Reader 'rsParse' @($txt))
      if ([int]$p.count -lt 1) { Set-FixMessage $rs ('PubMed has no paper with PMID ' + $pmid + '.') $WarnText; return }
      $found = @((ConvertFrom-Json (Invoke-Reader 'rsParsedCandidates' @())) | ForEach-Object { $_ })
    } else {
      Set-FixMessage $rs 'Searching Crossref...' $null
      try { $j = Get-WebText ('https://api.crossref.org/works?rows=6&query.bibliographic=' + [Uri]::EscapeDataString($q)) } catch { Set-FixMessage $rs 'Crossref could not be reached.' $WarnText; return }
      $c = ConvertFrom-Json (Invoke-Reader 'rsCrossrefCandidates' @($j, $rs.f.cluesJson))
      $found = @($c.candidates | Where-Object { $_ })
      if (-not $found.Count) { Set-FixMessage $rs 'Nothing found. Try other words, or the DOI.' $WarnText; return }
    }
    $rs.prevCands = @($rs.f.candidates | Where-Object { $_ })
    $rs.f.candidates = $found
    Set-Candidates $rs
    Set-FixMessage $rs ('Found ' + (Get-Plural $found.Count 'paper') + '. Check it below, then Confirm or Cancel.') $OkText
  } catch { Set-FixMessage $rs ('Could not search: ' + $_.Exception.Message) $WarnText }
  finally { $rs.fix.Cursor = $old }
}

# A citation file that has arrived in the downloads folder while a row is open is used for that row.
function Use-DownloadForRow {
  if (-not $Script:FixTarget -or -not $Script:Review -or $Script:Paused) { return $false }
  foreach ($df in Get-CandidateFiles) {
    $k = $df.FullName
    if ($Seen.ContainsKey($k) -or $df.Extension -ieq '.pdf') { continue }
    if ($df.Length -eq 0 -or -not (Test-Finished $k)) { continue }
    $Seen[$k] = $true
    Add-Log ('Citation file downloaded while fixing ' + $Script:FixTarget.f.name + ': ' + $df.Name)
    try { $Script:Review.dialog.Activate() } catch { }
    Use-CitationFileForRow $Script:FixTarget $k
    return $true
  }
  return $false
}

# A citation file for this PDF: dropped, chosen, or just downloaded while the row is open.
function Use-CitationFileForRow($rs, [string]$path) {
  $name = Split-Path -Leaf $path
  try {
    $p = ConvertFrom-Json (Invoke-Reader 'rsParse' @((Read-TextFile $path)))
    if ([int]$p.count -lt 1) { Set-FixMessage $rs ($name + ' is not a citation file RefSmith can read.') $WarnText; return }
    $rs.prevCands = @($rs.f.candidates | Where-Object { $_ })
    # each paper from it carries its own record (kept when the one confirmed goes into the library);
    # a file that cannot be cut is kept whole now, and its papers record it
    $ci = Get-CitationItems $path (Read-TextFile $path)
    $its = @($ci.items)
    if ($ci.whole) { try { $lib = Get-CurrentLibrary; if ($lib) { $rel = Save-CitationFile $path $lib $its; $its = @($its | ForEach-Object { [string](Invoke-Reader 'rsStampRecord' @([string]$_, $rel)) }) } } catch { } }
    $rs.f.candidates = @($its | ForEach-Object { [pscustomobject]@{ label = [string](Invoke-Reader 'rsLabel' @([string]$_)); itemJson = [string]$_; score = 1 } })
    Set-Candidates $rs
    Set-FixMessage $rs ('Read from ' + $name + $(if (@($rs.f.candidates).Count -gt 1) { ' (' + @($rs.f.candidates).Count + ' references: choose one)' } else { '' }) + '. Check it below, then Confirm or Cancel.') $OkText
    Add-Log ('Citation file ' + $name + ' used for ' + $rs.f.name)
  } catch { Set-FixMessage $rs ('Could not read ' + $name + ': ' + $_.Exception.Message) $WarnText }
}

# Two PDFs in one batch for the same paper: the first is used, the others are skipped.
function Set-BatchDuplicates($found) {
  $taken = @{}
  foreach ($f in $found) {
    if (@('attach', 'add', 'haspdf') -notcontains $f.action -or $f.supp) { continue }
    $key = ''
    if ($f.id) { $key = 'id:' + $f.id }
    elseif ($f.itemJson) { try { $it = ConvertFrom-Json $f.itemJson; if ($it.DOI) { $key = 'doi:' + ([string]$it.DOI).ToLower() } } catch { } }
    if (-not $key) { $key = 'label:' + $f.label }
    if ($taken.ContainsKey($key)) { $f.action = 'haspdf'; $f.note = 'another PDF here is for the same paper (' + $taken[$key] + ')'; Set-Verdict $f }
    else { $taken[$key] = $f.name }
  }
}

# Lets the window redraw while a long PDF is read (otherwise Windows calls it "Not responding").
$Script:PumpUi = { [System.Windows.Forms.Application]::DoEvents() }
$Script:Reading = $false; $Script:StopReading = $false

# PDFs from Add PDF, a drop, or the downloads folder (mode 'watch').
function Process-Pdfs($paths, [string]$mode) {
  $paths = @($paths | Where-Object { $_ })
  if (-not $paths.Count) { return }
  $lib = Get-CurrentLibrary
  if (-not $lib) {
    if ($mode -eq 'watch') { Add-Log ('PDF not looked up (no library chosen yet): ' + (Split-Path -Leaf $paths[0])) } else { [void](Need-Library $Form) }
    return
  }
  if (-not $Script:ReaderChecked) { if ($mode -ne 'watch') { [void](Show-Message @($Form, 'RefSmith is still starting. Try again in a moment.', $AppName)) }; return }
  $wasBusy = $Script:Busy; $Script:Busy = $true; $old = $Form.Cursor; $Form.Cursor = 'WaitCursor'
  $found = @(); $dropText = $Drop.Text
  $Script:Reading = $true; $Script:StopReading = $false
  try {
    $libText = Read-TextFile $lib; $hashes = @{}
    $waiting = @{}; foreach ($e in (Get-ToCheck $lib)) { $waiting[[string]$e.hash] = [string]$e.file }
    for ($i = 0; $i -lt $paths.Count; $i++) {
      if ($Script:StopReading) { Add-Log ('Stopped after ' + (Get-Plural $i 'PDF') + ' of ' + $paths.Count); break }
      $Status.Text = 'Reading PDF ' + ($i + 1) + ' of ' + $paths.Count + ': ' + (Split-Path -Leaf $paths[$i])
      if ($mode -ne 'watch' -and $paths.Count -gt 1) { $Drop.Text = 'Reading PDF ' + ($i + 1) + ' of ' + $paths.Count + '  -  click here to stop and review what is read so far' }
      [System.Windows.Forms.Application]::DoEvents()
      try {
        $f = Get-PdfFinding $paths[$i] $libText $hashes
        Set-Verdict $f   # the gate's verdict, kept with it
        # already waiting in To check: read again (RefSmith may do better now), and its waiting entry is replaced
        if ($f.hash -and $waiting.ContainsKey($f.hash)) { $f | Add-Member -NotePropertyName waiting -NotePropertyValue $waiting[$f.hash] -Force }
        $found += $f
      } catch { Add-Log ('Problem reading ' + (Split-Path -Leaf $paths[$i]) + ': ' + $_.Exception.Message) }
    }
  } finally { $Form.Cursor = $old; $Script:Reading = $false; $Drop.Text = $dropText; Update-Status }
  Set-BatchDuplicates $found
  try { Finish-Pdfs $found $mode $lib } finally { $Script:Busy = $wasBusy }
}

# The waiting PDFs ("Check now..."): the same review, with nothing read again.
# (In the review, "Check again" on Needs you reads those PDFs again.)
function Show-Waiting {
  $lib = Get-CurrentLibrary; if (-not $lib) { return }
  if ($Script:Review) { $Script:Review.dialog.Activate(); return }
  $found = @(Get-ToCheck $lib | ForEach-Object { ConvertFrom-ToCheckEntry $_ $lib })
  if (-not $found.Count) { Update-Waiting; return }
  $gone = @($found | Where-Object { $_.action -eq 'gone' })
  if ($gone.Count) { [void](Update-ToCheck $lib @() $gone); foreach ($f in $gone) { Add-Log ('Taken off the list to check (' + $f.note + '): ' + $f.name) }; $found = @($found | Where-Object { $_.action -ne 'gone' }) }
  if (-not $found.Count) { Update-Waiting; return }
  $wasBusy = $Script:Busy; $Script:Busy = $true
  try {
    Set-BatchDuplicates $found
    Finish-Pdfs $found 'waiting' $lib
  } finally { $Script:Busy = $wasBusy }
}


# Adds findings to the library and files their PDFs. Problems are shown (owner: the window in front).
function Add-Findings($todo, $found, [string]$lib, [bool]$keep, $owner) {
  $foldersOf = @{}
  foreach ($f in @($found)) { if ($f.hash) { if (-not $foldersOf.ContainsKey($f.hash)) { $foldersOf[$f.hash] = @() }; $foldersOf[$f.hash] = @($foldersOf[$f.hash] + $f.folders | Select-Object -Unique) } }
  $added = @(); $failed = @{}; $problems = @()
  foreach ($f in @($todo)) {
    try { Complete-PdfFinding $f $lib $keep $(if ($f.hash) { $foldersOf[$f.hash] } else { $f.folders }); $added += $f }
    catch { Add-Log ('Problem with ' + $f.name + ': ' + $_.Exception.Message); $problems += ($f.name + ': ' + $_.Exception.Message); $failed[$f] = $_.Exception.Message }
  }
  if ($problems.Count) {
    $list = (@($problems | Select-Object -First 5) -join "`r`n")
    if ($problems.Count -gt 5) { $list += "`r`n... and " + ($problems.Count - 5) + ' more (see Full log)' }
    [void](Show-Message @($owner, (((Get-Plural $problems.Count 'item') + ' could not be finished and stay in "Needs your attention":' + "`r`n`r`n" + $list + "`r`n`r`n" +
      (Get-Plural $added.Count 'item') + ' were added.')), ($AppName), ('OK'), ('Warning')))
  }
  if ($added.Count) {
    $np = @($added | Where-Object { $_.path }).Count; $nr = $added.Count - $np
    $what = @(); if ($np) { $what += (Get-Plural $np 'PDF') }; if ($nr) { $what += (Get-Plural $nr 'reference') }
    Show-Notice 'RefSmith' (($what -join ' and ') + ' added to "' + (Get-LibraryName $lib) + '"' + $(if ($keep -and $np) { ', PDFs kept in ' + $PapersFolderName } else { '' }))
  }
  return @{ added = $added; failed = $failed }
}

# The end of the one way in, for PDFs and references alike. Each item already carries the gate's verdict.
# $how: 'auto' (Add without asking) or 'review' (Review before adding); left out, the place's own choice is used
# (downloads: the folder's choice for PDFs; you: the choice under Add references; Check now: the latter).
function Finish-Pdfs($found, [string]$mode, [string]$lib, [string]$how = '') {
  $found = @($found | Where-Object { $_ })
  if (-not $found.Count) { return }
  foreach ($f in $found) { if (-not $f.PSObject.Properties['status']) { Set-Verdict $f } }
  $keep = $(if ($mode -eq 'watch') { $chkKeepDl.Checked } else { $chkKeepPdf.Checked })
  if (-not $how) { $how = $(if ($mode -eq 'watch') { Get-Mode 'dlPdf' } else { Get-Mode 'add' }) }
  $libName = Get-LibraryName $lib
  $todo = @(); $later = @(); $done = @()
  if ($mode -eq 'watch') {
    # downloaded PDFs with nothing that looks like a paper (receipts, forms), already kept, or twice: left alone
    foreach ($f in @($found | Where-Object { @('none', 'dupe', 'haspdf') -contains $_.action })) { Add-Log ('Downloaded PDF left alone (' + $f.note + '): ' + $f.name) }
    $found = @($found | Where-Object { @('none', 'dupe', 'haspdf') -notcontains $_.action })
    if (-not $found.Count) { Fill-LibraryBox; return }
  }
  $isRef = -not @($found | Where-Object { $_.path }).Count
  $what = $(if ($isRef) { 'reference' } else { 'PDF' })
  if ($how -eq 'review') {
    # Review before adding: everything is shown; nothing goes in until "Add selected"
    if ($mode -eq 'watch') { Show-Notice ('RefSmith: ' + $what + ' downloaded') ([string]$found[0].label); try { [System.Media.SystemSounds]::Asterisk.Play() } catch { } }
    $head = switch ($mode) { 'waiting' { 'Needs your attention: ' + $found.Count } 'watch' { 'Downloaded: ' + (Get-Plural $found.Count $what) } default { (Get-Plural $found.Count $what) + $(if ($isRef) { ' to add' } else { ' read' }) } }
    if ($Script:Review) { $later = @($found | Where-Object { $_.status -ne 'skip' }); Show-CheckNotice $later.Count }
    else { $r = Show-PdfReview $found $head ('for library "' + $libName + '"') $keep; $later = @($r.later); $done = @($r.done) }
  } else {
    # Add without asking: what the gate passed goes in now; what needs you opens the review (only those)
    $todo = @($found | Where-Object { $_.status -eq 'ok' })
    $att = @($found | Where-Object { $_.status -eq 'attention' })
    foreach ($f in @($found | Where-Object { $_.status -eq 'skip' -and $mode -ne 'watch' })) { Add-Log ('Skipped (' + $f.note + '): ' + $f.name) }
  }
  $added = 0
  if (@($todo).Count) {
    $res = Add-Findings $todo $found $lib $keep $Form
    $added = @($res.added).Count
    foreach ($f in @($res.added)) { if ($f.waiting) { $done += $f } }
    foreach ($f in @($todo)) { if ($res.failed.ContainsKey($f) -and -not $f.waiting) { $later += $f } }
  }
  if ($how -ne 'review' -and @($att).Count) {
    if ($Script:Review) { $later += $att; Show-CheckNotice $att.Count }
    else {
      $r = Show-PdfReview $att ('Needs your attention: ' + $att.Count) ('for library "' + $libName + '"') $keep
      $later += @($r.later); $done += @($r.done)
    }
  }
  # a PDF already kept, found again in a folder: its reference gets that folder's name
  foreach ($f in @($found | Where-Object { $_.action -eq 'dupe' -and $_.id -and @($_.folders).Count })) { try { Add-FoldersToReference $lib $f.id $f.folders } catch { } }
  foreach ($f in @($done | Where-Object { $_.action -eq 'remove' })) { Add-Log ('Taken off Needs your attention (removed): ' + $f.name) }
  $newLater = 0
  if ($later.Count -or $done.Count) { $newLater = [int](Update-ToCheck $lib $later $done) }
  if ($newLater) { Add-Log ((Get-Plural $newLater 'item') + ' kept in Needs your attention') }
  Fill-LibraryBox
}

# "N PDFs need checking": clicking the notice opens the review.
function Show-CheckNotice([int]$n) {
  Show-Notice 'RefSmith' ((Get-Plural $n 'item') + ' need' + $(if ($n -eq 1) { 's' } else { '' }) + ' your attention. Click to check now.')
  $Script:BalloonAction = 'check'
}

# The Needs your attention line: how many wait (references and PDFs), with Check now...
$Script:WaitingCount = 0
function Update-Waiting {
  $lib = Get-CurrentLibrary
  $n = 0; if ($lib) { $n = @(Get-ToCheck $lib).Count }
  $Script:WaitingCount = $n
  if ($n) {
    $lblWait.Text = [string]$n + ' need' + $(if ($n -eq 1) { 's' } else { '' }) + ' your attention'
    $lblWait.ForeColor = Rgb 120 53 15; $WaitBox.BackColor = Rgb 255 251 235; $WaitBox.Tag = Rgb 253 230 138
  } else {
    $lblWait.Text = 'Nothing needs your attention'
    $lblWait.ForeColor = $Muted; $WaitBox.BackColor = Rgb 248 250 252; $WaitBox.Tag = $Line
  }
  $lblWait.BackColor = $WaitBox.BackColor; $btnCheck.Visible = [bool]$n
  $WaitBox.Invalidate()
}

# -- step 3 and 4 buttons, and dropping
$btnHand.Add_Click({
  $m = New-Object System.Windows.Forms.ContextMenuStrip
  foreach ($k in $HandTypes.Keys) {
    $mi = $m.Items.Add($HandTypes[$k]); $mi.Tag = $k
    $mi.Add_Click({ param($s, $e) [void](Show-HandForm ([string]$s.Tag) @{}) })
  }
  Set-MenuTheme $m
  $m.Show($btnHand, (New-Object System.Drawing.Point(0, $btnHand.Height)))
})
$btnById.Add_Click({ Show-AddById })
$btnAddPdf.Add_Click({
  $m = New-Object System.Windows.Forms.ContextMenuStrip
  $a = $m.Items.Add('Choose PDF files...')
  $a.Add_Click({
    $o = New-Object System.Windows.Forms.OpenFileDialog
    $o.Title = 'Choose PDFs of papers'; $o.Multiselect = $true; $o.Filter = 'PDF files (*.pdf)|*.pdf'
    if ($o.ShowDialog($Form) -eq 'OK') { Process-Pdfs $o.FileNames 'manual' }
  })
  $b = $m.Items.Add('Choose a folder (with its subfolders)...')
  $b.Add_Click({
    $fb = New-Object System.Windows.Forms.FolderBrowserDialog
    $fb.Description = 'Choose a folder of PDFs (folders inside it are included)'
    if ($fb.ShowDialog($Form) -ne 'OK') { return }
    $list = Get-PdfPaths @($fb.SelectedPath)
    if (-not $list.Count) { [void](Show-Message @($Form, 'There are no PDF files in that folder.', $AppName)); return }
    Process-Pdfs $list 'manual'
  })
  Set-MenuTheme $m
  $m.Show($btnAddPdf, (New-Object System.Drawing.Point(0, $btnAddPdf.Height)))
})
$btnCheck.Add_Click({ if ($Script:Busy) { [void](Show-Message @($Form, 'RefSmith is busy. Try again in a moment.', $AppName)); return }; Show-Waiting })
$Drop.Add_Click({ if ($Script:Reading) { $Script:StopReading = $true } })
# Dropped files are handled just after the drop, so the File Explorer window is not held up.
$Script:Dropped = @()
$DropTimer = New-Object System.Windows.Forms.Timer
$DropTimer.Interval = 60
$DropTimer.Add_Tick({
  $DropTimer.Stop()
  $dropped = @($Script:Dropped)
  $list = Get-PdfPaths $dropped   # (already a list: wrapping it again in @() would make it one item holding every path)
  # citation files: the files dropped themselves (not searched for inside folders)
  $cites = @($dropped | Where-Object { (Test-Path -LiteralPath $_ -PathType Leaf) -and [IO.Path]::GetExtension($_) -ine '.pdf' })
  if (-not $list.Count -and -not $cites.Count) { [void](Show-Message @($Form, 'There are no PDFs or citation files in what was dropped.', $AppName)); return }
  if ($cites.Count) {
    if (-not $Script:ReaderChecked) { [void](Show-Message @($Form, 'RefSmith is still starting. Try again in a moment.', $AppName)); return }
    $Script:Busy = $true
    try { foreach ($c in $cites) { $Seen[$c] = $true; Safe-Handle $c $true } } finally { $Script:Busy = $false }
  }
  if ($list.Count) { Process-Pdfs $list 'manual' }
  Open-PendingReview
})
foreach ($c in @($Card4) + @($Card4.Controls)) {
  $c.AllowDrop = $true
  $c.Add_DragEnter({ param($s, $e) if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy } })
  $c.Add_DragDrop({ param($s, $e) $Script:Dropped = @($e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)); $DropTimer.Start() })
}

# ---------------------------------------------------------------- the question window
# Returns the library path to add to, or $null for "Don't add".
function Ask-Library($fileName, $labels, [int]$count) {
  $d = New-Object System.Windows.Forms.Form
  $d.Text = $AppName; $d.Font = $Font; $d.AutoScaleMode = 'None'
  $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
  $d.StartPosition = 'CenterScreen'; $d.TopMost = $true; $d.ShowInTaskbar = $true
  $d.ClientSize = (Sz 470 272); $d.BackColor = $Page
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

  $f = New-Label ('File: ' + $fileName) (Pt 14 124) (Sz 442 18)
  $f.ForeColor = [System.Drawing.Color]::DimGray
  $d.Controls.Add($f)

  $d.Controls.Add((New-Label 'Library:' (Pt 14 157) $null))
  $c = New-Object System.Windows.Forms.ComboBox
  $c.DropDownStyle = 'DropDownList'
  $c.Location = (Pt 70 153); $c.Size = (Sz 386 24)
  $recent = @(Get-RecentLibraries)
  foreach ($p in $recent) { [void]$c.Items.Add((Get-LibraryName $p)) }
  [void]$c.Items.Add($ChooseOther); [void]$c.Items.Add($CreateNew)
  $d.Controls.Add($c)

  $where = New-Label '' (Pt 70 182) (Sz 386 36)
  $where.ForeColor = [System.Drawing.Color]::DimGray
  $d.Controls.Add($where)
  $c.Add_SelectedIndexChanged({
    $i = $c.SelectedIndex
    $where.Text = if ($i -lt $recent.Count) { 'Folder: ' + (Split-Path -Parent $recent[$i]) }
                  elseif ($c.SelectedItem -eq $ChooseOther) { 'You will pick an existing library file.' }
                  else { 'You will choose a folder and a name for the new library.' }
  })
  $c.SelectedIndex = if ($recent.Count) { 0 } else { $c.Items.Count - 1 }

  $ok = New-Btn 'Add' (Pt 270 228) 90 'gold'
  $d.Controls.Add($ok); $d.AcceptButton = $ok

  $no = New-Btn "Don't add" (Pt 366 228) 90 'normal'
  $no.DialogResult = 'Cancel'
  $d.Controls.Add($no); $d.CancelButton = $no

  $Script:Chosen = $null
  $ok.Add_Click({
    $i = $c.SelectedIndex
    if ($i -lt $recent.Count) { $Script:Chosen = $recent[$i] }
    elseif ($c.SelectedItem -eq $ChooseOther) { $Script:Chosen = Choose-ExistingLibrary $d; if (-not $Script:Chosen) { return } }
    else { $Script:Chosen = Create-NewLibrary $d; if (-not $Script:Chosen) { return } }
    $d.DialogResult = 'OK'; $d.Close()
  })
  $d.Add_Shown({ $d.Activate(); $d.BringToFront(); $t.SelectionStart = 0; $t.SelectionLength = 0; $d.ActiveControl = $ok })
  [System.Media.SystemSounds]::Asterisk.Play()
  Show-Notice 'RefSmith: new citation file' ($(if (@($labels).Count) { @($labels)[0] } else { $fileName }))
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
  $ci = Get-CitationItems $path $text; $items = @($ci.items)
  # the library in use (with Review before adding, the review or form lets you choose another)
  $lib = Get-CurrentLibrary
  if (-not $lib) {
    if ($manual) { $lib = Need-Library $Form }
    if (-not $lib) { Add-Log ('Not added (no library chosen yet): ' + $name); return }
  }

  Set-RecentLibrary $lib
  # each reference carries its own record, kept in CitationFiles under its name when the reference goes in.
  # A file that cannot be cut cleanly is kept whole now, and its references record it.
  if ($ci.whole) {
    try {
      $rel = Save-CitationFile $path $lib $items
      $items = @($items | ForEach-Object { [string](Invoke-Reader 'rsStampRecord' @([string]$_, $rel)) })
      Add-Log ('Kept ' + $name + ' whole as ' + $rel + ' (it could not be cut into its records)')
    } catch { Add-Log ('Could not keep ' + $name + ' in ' + $RecordsFolderName + ': ' + $_.Exception.Message) }
  } elseif ($items.Count -gt 1) { Add-Log ('Read ' + $name + ': ' + $items.Count + ' references, each keeps its own record') }
  # the one way in: added (with the notice), or waiting for your attention (the review opens)
  [void](Submit-References $items $lib ('Citation file: ' + $name) $false $(if ($manual) { Get-Mode 'add' } else { Get-Mode 'dlCite' }) $(if ($manual) { 'manual' } else { 'watch' }))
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
    Where-Object { $Extensions -contains $_.Extension.ToLower() -or $_.Extension -ieq '.pdf' })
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
    Fill-LibraryBox
    Add-Log 'Ready.'
  }
  # a citation file downloaded while a PDF's row is open (fixing it) is used for that PDF
  if (Use-DownloadForRow) { return }
  if ($Script:Busy -or $Script:Paused) { return }
  $Script:Busy = $true
  try {
    $newPdfs = @()
    foreach ($f in Get-CandidateFiles) {
      $k = $f.FullName
      if ($Seen.ContainsKey($k)) { continue }
      # finished = has content and no other program (the browser) is still writing it
      if ($f.Length -eq 0 -or -not (Test-Finished $k)) { continue }
      $Seen[$k] = $true
      if ($f.Extension -ieq '.pdf') { if ($chkPdfWatch.Checked) { $newPdfs += $k } }
      else { Safe-Handle $k $false }
    }
    if ($newPdfs.Count) { Process-Pdfs $newPdfs 'watch' }
  } catch { Add-Log ('Problem: ' + $_.Exception.Message) }
  finally { $Script:Busy = $false }
  Open-PendingReview
})

$btnAddCite.Add_Click({
  $o = New-Object System.Windows.Forms.OpenFileDialog
  $o.Title = 'Choose citation files to add'; $o.Multiselect = $true
  $o.Filter = 'Citation files|*.nbib;*.ris;*.bib;*.enw;*.xml;*.txt|All files|*.*'
  $o.InitialDirectory = $WatchFolder
  if ($o.ShowDialog($Form) -ne 'OK') { return }
  if (-not $Script:ReaderChecked) { [void](Show-Message @($Form, 'RefSmith is still starting. Try again in a moment.', $AppName)); return }
  $Script:Busy = $true
  try { foreach ($p in $o.FileNames) { $Seen[$p] = $true; Safe-Handle $p $true } } finally { $Script:Busy = $false }
  Open-PendingReview
})

$btnFolder.Add_Click({
  $b = New-Object System.Windows.Forms.FolderBrowserDialog
  $b.Description = 'Choose the folder your browser saves downloads to'
  $b.SelectedPath = $WatchFolder
  if ($b.ShowDialog($Form) -ne 'OK') { return }
  $Script:WatchFolder = $b.SelectedPath; $lblFolder.Text = $b.SelectedPath
  $Settings.watch = $b.SelectedPath; Save-Settings
  Mark-ExistingAsSeen
  Add-Log ('Now monitoring ' + $b.SelectedPath); Update-Status
})

$Form.Add_Load({ $Reader.DocumentText = $ReaderPage })
# the window opens on Library while no library is chosen, otherwise on References; the activity box as last left
$rlStart = @(Get-RecentLibraries)
Show-Tab $(if ($rlStart.Count) { 'refs' } else { 'library' })
if ($Settings.activityHidden) { Set-ActivityShown $false }
$Form.Add_Shown({
  $Tray.Visible = $true; Set-Pill $false; Fill-LibraryBox
  Mark-ExistingAsSeen
  $rl = @(Get-RecentLibraries)
  Add-Log ('Started. ' + $(if ($rl.Count) { 'Library: "' + (Get-LibraryName $rl[0]) + '".' } else { 'You will be asked which library to use.' }))
  if ($Script:WaitingCount) { Add-Log ((Get-Plural $Script:WaitingCount 'item') + ' need your attention: click Check now...') }
  $Timer.Start()
})
$Form.Add_FormClosed({
  $Timer.Stop()
  Restore-ScriptLimit
  try { $Tray.Visible = $false; $Tray.Dispose() } catch { }
  try { $Mutex.ReleaseMutex() } catch { }
})

try { [void]$Form.ShowDialog() }
catch { Show-Error ("RefSmith stopped because of a problem:`r`n" + $_.Exception.Message) }
finally { try { $Tray.Visible = $false; $Tray.Dispose() } catch { }; Restore-ScriptLimit }
