# RefSmith - opens a reference's kept PDF for the Word panel's "PDF" link.
# Windows starts this with the link (refsmith:open?h=<fingerprint>&p=<place in Papers>&t=<title>), registered for
# this Windows user by "Set up RefSmith". It looks through RefSmith's recent libraries for the reference whose PDF
# has that fingerprint (or, for a PDF kept without one, that exact place) and opens it. It opens only a .pdf file
# inside that library's Papers folder, and only one a library names: a link cannot open any other file.
param([string]$Link = '')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Web.Extensions
$PapersFolderName = 'Papers'

function Say([string]$text) { [void][System.Windows.Forms.MessageBox]::Show($text, 'RefSmith', 'OK', 'Information') }

# the link's parts
$query = $Link -replace '^refsmith:(//)?(open)?/?\??', ''
$part = @{}
foreach ($pair in $query.Split('&')) {
  $kv = $pair.Split('=', 2)
  if ($kv.Count -eq 2 -and $kv[0]) { $part[$kv[0]] = [Uri]::UnescapeDataString($kv[1].Replace('+', ' ')) }
}
$hash = ([string]$part['h']).ToLower(); $rel = [string]$part['p']; $title = [string]$part['t']
$what = if ($title) { '"' + $title + '"' } else { 'this reference' }
if (-not $hash -and -not $rel) { Say 'This RefSmith link does not name a PDF.'; exit }

# RefSmith's recent libraries (the collector keeps up to 8)
$libs = @()
try { $libs = @((ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $env:APPDATA 'RefSmith\settings.json')))).recent) } catch { }
$json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$json.MaxJsonLength = [int]::MaxValue

foreach ($lib in $libs) {
  if (-not $lib -or -not (Test-Path -LiteralPath $lib)) { continue }
  try { $data = $json.DeserializeObject([IO.File]::ReadAllText($lib)) } catch { continue }
  if (-not $data -or -not $data.ContainsKey('items')) { continue }
  $items = $data['items']
  foreach ($key in @($items.Keys)) {
    $it = $items[$key]
    if (-not ($it -is [System.Collections.IDictionary]) -or -not $it.ContainsKey('cpPdf')) { continue }
    $pdf = [string]$it['cpPdf']; if (-not $pdf) { continue }
    $itHash = if ($it.ContainsKey('cpPdfHash')) { ([string]$it['cpPdfHash']).ToLower() } else { '' }
    $match = if ($hash) { $itHash -eq $hash } else { $pdf -eq $rel }
    if (-not $match) { continue }
    $root = Split-Path -Parent $lib
    $papers = [IO.Path]::GetFullPath((Join-Path $root $PapersFolderName)).TrimEnd('\') + '\'
    $full = [IO.Path]::GetFullPath((Join-Path $root ($pdf -replace '/', '\')))
    if (-not $full.StartsWith($papers, [StringComparison]::OrdinalIgnoreCase)) {
      Say ("The PDF of " + $what + " is not inside its library's " + $PapersFolderName + " folder, so RefSmith does not open it.")
      exit
    }
    if ([IO.Path]::GetExtension($full).ToLower() -ne '.pdf') {
      Say ("The file kept for " + $what + " is not a .pdf file, so RefSmith does not open it:`r`n" + $full)
      exit
    }
    if (Test-Path -LiteralPath $full) { Start-Process -FilePath $full; exit }
    Say ("The PDF of " + $what + " is not where the library expects it:`r`n" + $full + "`r`n`r`nIf the library was moved, move its " + $PapersFolderName + " folder with it.")
    exit
  }
}
Say ("The PDF of " + $what + " is not in any of your RefSmith libraries.`r`n`r`nIt was kept in another library, or that library is not among RefSmith's recent ones. Open that library in RefSmith once, then try again.")
