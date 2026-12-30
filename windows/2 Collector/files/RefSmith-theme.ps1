# RefSmith-theme.ps1 - ONE LOOK FOR EVERY REFSMITH WINDOW (Windows collector), the same as the Word panel.
# Every colour, font, size and drawing part of the windows is here. The windows use these names, never their own numbers:
# change something here and every window changes with it.
# Loaded by RefSmith.ps1 at its start (it needs $Scale, $Px, $HandCursor and $AppName from there).
# No C# here: plain PowerShell and Windows Forms.

# ================================================================ colours
function Rgb([int]$r, [int]$g, [int]$b) { [System.Drawing.Color]::FromArgb($r, $g, $b) }
$White = [System.Drawing.Color]::White
# navy and gold (the header band, primary buttons, the open tab)
$Navy = Rgb 18 32 56; $Navy2 = Rgb 29 50 87                       # navy band: from $Navy to $Navy2
$Gold = Rgb 229 190 89; $GoldHover = Rgb 236 201 111; $GoldDown = Rgb 217 173 69
$OpenGold = Rgb 254 243 199                                       # an open tab
$HeadText = Rgb 219 234 254                                       # pale blue words on the navy band
$HeadLabel = Rgb 159 179 209                                      # the header's labels (Folder monitored, Library)
# text and surfaces
$Ink = Rgb 15 23 42; $Muted = Rgb 91 104 125; $HintGrey = Rgb 148 163 184
$Page = Rgb 244 246 250                                           # window background
$SoftBg = Rgb 248 250 252                                         # drop areas, quiet boxes, status-line words
$Line = Rgb 215 223 236                                           # edges and dividing lines
$FooterBg = Rgb 244 244 244                                       # window footers, a menu item under the mouse
$HoverGrey = Rgb 241 241 241; $DownGrey = Rgb 228 228 228         # a bar item or tab under the mouse / pressed
# the normal button (approved N2 + N3): a faint shade from white down to $BtnShade, its edge, a soft shadow under it,
# and its own hover and pressed colours (darker than the shade), so bar items and tabs keep $HoverGrey and $DownGrey
$BtnShade = Rgb 235 239 245; $BtnEdge = Rgb 201 211 226; $BtnHover = Rgb 227 231 238; $BtnDown = Rgb 214 220 230
$BtnShadow = [System.Drawing.Color]::FromArgb(41, 18, 32, 56)     # navy at 16%, under a normal button
# the navy button (primary; approved R1): rests on $Navy2, a clearly lighter navy under the mouse, $Navy pressed, a stronger shadow
$NavyHover = Rgb 44 74 126; $NavyShadow = [System.Drawing.Color]::FromArgb(77, 18, 32, 56)   # navy at 30%
# the drop area (approved E1b): white, with a faint navy shade inside its dashed edge that fades out $Ui.dropShade in
$DropShade = [System.Drawing.Color]::FromArgb(28, 45, 59, 92)     # the shade at the edge (11%)
$LinkBlue = Rgb 29 78 216                                         # links in the Preview
# slate (quiet buttons such as Pause, chips)
$Slate = Rgb 226 232 240; $SlateBg = Rgb 230 236 245; $SlateHover = Rgb 218 226 238; $SlateDown = Rgb 205 215 231
# meaning: red (can't be undone), amber (needs you), green (fine), violet (supplement)
$Red = Rgb 185 28 28; $DangerBg = Rgb 254 242 242; $DangerLine = Rgb 254 202 202; $DangerHover = Rgb 241 230 230
$WarnBg = Rgb 255 251 235; $WarnLine = Rgb 253 230 138; $WarnText = Rgb 180 83 9; $WarnDark = Rgb 120 53 15
$OkBg = Rgb 204 251 241; $OkText = Rgb 15 118 110
$SuppBg = Rgb 237 233 254; $SuppFg = Rgb 76 29 149
# the open fix panel under a review row: light grey, so the row's own actions stay what catches the eye
$FixBg = Rgb 243 244 246; $FixLine = Rgb 209 213 219; $FixLabel = Rgb 55 65 81

# ================================================================ fonts
# Sizes from the Word panel's CSS (px x 0.75 = points): text 12.5px, small text 11px, buttons 11.5px semibold, title 15px bold
$Font = New-Object System.Drawing.Font('Segoe UI', 9.4)
$Bold = New-Object System.Drawing.Font('Segoe UI', 9.4, [System.Drawing.FontStyle]::Bold)
$SemiBold = New-Object System.Drawing.Font('Segoe UI Semibold', 9.4)
$Italic = New-Object System.Drawing.Font('Segoe UI', 9.4, [System.Drawing.FontStyle]::Italic)
$Underline = New-Object System.Drawing.Font('Segoe UI', 9.4, [System.Drawing.FontStyle]::Underline)
$Small = New-Object System.Drawing.Font('Segoe UI', 8.25)
$SmallItalic = New-Object System.Drawing.Font('Segoe UI', 8.25, [System.Drawing.FontStyle]::Italic)   # the header's labels
$SmallBold = New-Object System.Drawing.Font('Segoe UI', 8.25, [System.Drawing.FontStyle]::Bold)   # card titles
$SmallLink = New-Object System.Drawing.Font('Segoe UI', 8.25, [System.Drawing.FontStyle]::Underline)
$LinkFont = New-Object System.Drawing.Font('Segoe UI Semibold', 8.25, [System.Drawing.FontStyle]::Underline)
$BtnFont = New-Object System.Drawing.Font('Segoe UI Semibold', 8.6)
$T2Font = New-Object System.Drawing.Font('Segoe UI', 8.6, [System.Drawing.FontStyle]::Bold)           # the bold second line of a two-line button
$MiniBtnFont = New-Object System.Drawing.Font('Segoe UI Semibold', 8.25)                    # a small low button (PDF, Google Scholar)
$TabOpenFont = New-Object System.Drawing.Font('Segoe UI', 8.6, [System.Drawing.FontStyle]::Bold)
$TitleFont = New-Object System.Drawing.Font('Segoe UI', 11.25, [System.Drawing.FontStyle]::Bold)   # "RefSmith" in the main header
$BandFont = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold)     # a window's title on its band
$LabelFont = New-Object System.Drawing.Font('Segoe UI Semibold', 8)                               # the pill, grid headings
$CapsFont = New-Object System.Drawing.Font('Segoe UI Semibold', 7.5)                              # small capital headings (PREVIEW, WHAT, ...)
$ChipFont = New-Object System.Drawing.Font('Segoe UI', 7.5, [System.Drawing.FontStyle]::Bold)     # chips on review rows
$CountFont = New-Object System.Drawing.Font('Segoe UI', 8, [System.Drawing.FontStyle]::Bold)      # counts in review group headings
$FixHeadFont = New-Object System.Drawing.Font('Segoe UI', 7.8, [System.Drawing.FontStyle]::Bold)  # headings inside a fix panel
$QuestionFont = New-Object System.Drawing.Font('Segoe UI', 11)
# icons: Windows' own icon font (Windows 10 and 11); without it, items show their words only
$IconFont = New-Object System.Drawing.Font('Segoe MDL2 Assets', 10)
if ($IconFont.Name -ne 'Segoe MDL2 Assets') { $IconFont = $null }
$Icons = @{ edit = [char]0xE70F; attach = [char]0xE723; doc = [char]0xE8A5; add = [char]0xE710; page = [char]0xE7C3; delete = [char]0xE74D
  find = [char]0xE721; copy = [char]0xE8C8; library = [char]0xE8F1; monitor = [char]0xE890; refs = [char]0xE8FD; about = [char]0xE946 }

# ================================================================ sizes (units at 100%; Pt / Sz scale them)
$Ui = @{
  radius = 6; cardRadius = 8     # rounded corners: buttons and bar items; cards
  hoverLine = 3                  # the gold line along the bottom of the open tab
  hangRadius = 8                 # a hanging tab or button (square top, rounded bottom; approved): its bottom corners
  t2W = 108; t2H = 44            # a two-line button (a small grey word over a bold one; approved T2)
  stepNum = 20                   # the round number before a step (1, 2) in a fix panel
  paperH = 52                    # a paper in a list of possible papers (title, one line under it)
  openGap = 12                   # the space round an open review row (a raised card, approved G4)
  arrowW = 14; arrowH = 18       # the drawn arrow after "Click a row below to fix it" (approved A1: a line, 2 units thick)
  btnH = 30                      # a button, a bar item
  barPad = 6                     # space above and below each bar item (the bar's line is under that space)
  bandH = 40; goldLine = 2       # the navy band at the top of a window, and the gold line under it
  footH = 50                     # a window's footer (grey, with its buttons)
  # inside a card (approved S2): the heading 12 from the top, the content from 36, lines of a list 23 apart
  headTop = 12; contentTop = 36; lineH = 23
  # space
  margin = 12                    # from a window's edge to its cards
  pad = 10                       # inside a card, panel or box, from its edge
  gap = 10                       # between cards, and between groups
  inner = 8                      # between items stacked inside a card
  small = 4                      # between buttons side by side; between a label and the box under it
  # parts
  textH = 18                     # one line of text
  fieldH = 24                    # a text box, a drop-down
  smallBtnH = 26                 # a small button (Check now, Find, the buttons in a fix panel)
  btnPadX = 14                   # space left and right of a button's words (buttons sized to their words)
  check = 16                     # a check box or radio button without words
  tileH = 46; tileW = 110        # the add buttons (name and a line under it), centred in their row (approved F)
  dropH = 88                     # the drop area
  dropShade = 18                 # how far in the drop area's shade reaches from its edge
  shadow = 2                     # the soft shadow under a normal button (the button is that much shorter than its control)
  # the main window
  winW = 640; headerH = 56; logo = 32; logoRadius = 7; pillW = 90; pillH = 20; statusH = 24
  gridLabelW = 130; gridColW = 48 # the Monitor grid: the words column; each column of boxes
  logLines = 4                   # lines the activity box shows
  iconW = 18                     # an icon in a bar item
  bandRightW = 300               # the note at the right of a window's band
  dlgBtnW = 84                   # the buttons in a window's footer (OK, Cancel, Close, ...)
  msgW = 460                     # the message window
  # other windows (width x height)
  newLibW = 460; addIdW = 470; formW = 560; logW = 760; logH = 500; listW = 920; listH = 540; reviewW = 700; reviewH = 600
  searchW = 420                  # a search box at the top of a list
  previewW = 280; previewMinW = 200; splitW = 6   # Show / edit references: the Preview pane, and the bar between it and the list
  textBoxH = 86                  # a box for several lines (PMID / DOI)
  formLabelW = 136               # the reference form: the labels' column; the boxes start after it
  formH = 560                    # the reference form's height (shorter on a small screen); its fields scroll inside it
  noteH = 32                     # the strip under a window's band that says what is missing (the reference form)
  multiH = 46                    # a box for names, one per line (authors, editors, topics)
  dot = 7                        # the gold dot before a card's title
  hair = 2                       # a hair's nudge (text against a box, a line inside an edge)
  # the review window: a group heading; a row (two lines, three with "Missing: ..."); its words start after the box
  groupH = 30; rowH = 48; rowMissH = 70; rowIndent = 32; fileShare = 0.55; dropSmallH = 36
  miniBtnH = 20; miniPadX = 8    # a small low button inside a line of text (PDF, Google Scholar on a review row; approved W4)
  typeBoxW = 200                 # the Type drop-down
  edge = 2                       # the amber edge round an empty must box
  noteW = 320                    # the words at the left of the review window's footer
  listCols = @{ Year = 52; 'First author' = 120; Title = 250; Journal = 110; PDF = 44; Cite = 40; Topics = 90; Added = 80 }
}
$Script:Tips = New-Object System.Windows.Forms.ToolTip

# ================================================================ drawing parts
# Buttons, bar items and tabs are rounded; normal and navy buttons have a soft shadow (normal: a faint shade too).
# Under the mouse only the fill changes (approved: the typical hover, no gold line); pressed = darker again.
# The gold line along the bottom is only for the open tab (pale gold + the gold line). Tabs (and the two-line buttons that
# open sections) can hang from the line above them: square top corners, rounded bottom ones.
# Kinds: normal (white, edge), primary (navy, gold text), gold (gold, navy text), danger (pale red), slate (quiet),
#        cmd (a bar item: no edge, the bar's colour at rest), cmdDanger (a red bar item), tab (a bar item that can be open).
$BtnColors = @{
  normal    = @{ bg = $White; shade = $BtnShade; hover = $BtnHover; down = $BtnDown; fg = $Ink; line = $BtnEdge; shadow = $BtnShadow }
  cmd       = @{ bg = $null; hover = $HoverGrey; down = $DownGrey; fg = $Navy; line = $null }
  cmdDanger = @{ bg = $null; hover = $HoverGrey; down = $DownGrey; fg = $Red; line = $null }
  tab       = @{ bg = $null; hover = $HoverGrey; down = $DownGrey; fg = $Navy; line = $null }
  primary   = @{ bg = $Navy2; hover = $NavyHover; down = $Navy; fg = $Gold; line = $Navy2; shadow = $NavyShadow }
  gold      = @{ bg = $Gold; hover = $GoldHover; down = $GoldDown; fg = $Navy; line = $Gold }
  slate     = @{ bg = $SlateBg; hover = $SlateHover; down = $SlateDown; fg = $Navy2; line = $SlateBg }
  danger    = @{ bg = $DangerBg; hover = $DangerHover; down = $SlateBg; fg = $Red; line = $DangerLine }
}
# the navy band (main header, every window's band): from $Navy to $Navy2
$PaintNavyBand = { param($s, $e)
  if ($s.Width -lt 2 -or $s.Height -lt 2) { return }
  $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($s.ClientRectangle, $Navy, $Navy2, [single]45, $true)
  $e.Graphics.FillRectangle($gb, $s.ClientRectangle); $gb.Dispose()
}
# a line along the top edge (footers)
$PaintTopLine = { param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() }

function Blend($c, $toward, [double]$t) {
  [System.Drawing.Color]::FromArgb([int]($c.R + ($toward.R - $c.R) * $t), [int]($c.G + ($toward.G - $c.G) * $t), [int]($c.B + ($toward.B - $c.B) * $t))
}

function Get-RoundPath([double]$w, [double]$h, [double]$r, [double]$inset, [switch]$Hang) {
  # -Hang: square top corners, rounded bottom ones (a tab or button hanging from the line above it)
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath; $d = [single](2 * $r)
  $x0 = [single]$inset; $y0 = [single]$inset; $x1 = [single]($w - $inset); $y1 = [single]($h - $inset)
  if ($Hang) { $p.AddLine($x0, $y0, $x1, $y0) } else { $p.AddArc($x0, $y0, $d, $d, 180, 90); $p.AddArc($x1 - $d, $y0, $d, $d, 270, 90) }
  $p.AddArc($x1 - $d, $y1 - $d, $d, $d, 0, 90); $p.AddArc($x0, $y1 - $d, $d, $d, 90, 90); $p.CloseFigure()
  return ,$p
}

function New-Label([string]$text, $pt, $size) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.Location = $pt
  if ($size) { $l.Size = $size; $l.AutoEllipsis = $true } else { $l.AutoSize = $true }
  return $l
}

# F1: a button's gold focus edge shows only once the keyboard has been used in its window (Windows' own rule for focus
# cues), so a mouse click, or a window closing and handing focus back, leaves no gold edge
$FocusCues = [System.Windows.Forms.Control].GetProperty('ShowFocusCues', [System.Reflection.BindingFlags]'Instance, NonPublic')
# Drawn out of sight first, then shown in one go (no flicker or building up while scrolling); plain PowerShell, no C#
$DoubleBufferedProp = [System.Windows.Forms.Control].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance, NonPublic')
function Set-DoubleBuffered($c) { if ($DoubleBufferedProp) { try { $DoubleBufferedProp.SetValue($c, $true, $null) } catch { } } }
function Test-FocusCue($c) { if (-not $c.Focused) { return $false }; if (-not $FocusCues) { return $true }; try { return [bool]$FocusCues.GetValue($c, $null) } catch { return $true } }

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
  $hang = [bool]$st.hang; $rad = $(if ($hang) { $Ui.hangRadius } else { $Ui.radius }) * $Scale
  $sh = 0
  if ($pal.shadow) {
    # the soft shadow: the button's shape moved down 1, 2 ... px, fainter the further down; the button is drawn over it.
    # Pressed: no shadow (it is pushed down)
    $sh = [Math]::Max(1, [int]($Ui.shadow * $Scale)); $h = $h - $sh
    for ($k = $sh; $k -ge 1 -and -not ($s.Enabled -and $st.down); $k--) {
      $sp = Get-RoundPath $w $h $rad ($Px / 2.0) -Hang:$hang
      $mx = New-Object System.Drawing.Drawing2D.Matrix; $mx.Translate(0, [single]$k); $sp.Transform($mx); $mx.Dispose()
      $sc = [System.Drawing.Color]::FromArgb([int]($pal.shadow.A * ($sh - $k + 1) / ($sh + 1)), $pal.shadow)
      if (-not $s.Enabled) { $sc = [System.Drawing.Color]::FromArgb([int]($sc.A * 0.45), $sc) }
      $sb = New-Object System.Drawing.SolidBrush($sc); $g.FillPath($sb, $sp); $sb.Dispose(); $sp.Dispose()
    }
  }
  $path = Get-RoundPath $w $h $rad ($Px / 2.0) -Hang:$hang
  if ($pal.shade -and ((-not $s.Enabled) -or -not ($st.hover -or $st.down -or $st.open))) {
    # at rest: the faint shade, white at the top to $pal.shade at the bottom
    $c2 = $pal.shade; if (-not $s.Enabled) { $c2 = Blend $c2 $s.Parent.BackColor 0.55 }
    $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.RectangleF(0, 0, $w, $h)), $bg, $c2, [single]90)
  } else { $br = New-Object System.Drawing.SolidBrush($bg) }
  $g.FillPath($br, $path); $br.Dispose()
  if ($s.Enabled -and $st.open) {
    # the open tab's gold line, as the Word panel draws it (inset 0 -3px 0 gold): the rounded shape minus the same shape moved up
    # 3 px, so the line bends up around the bottom corners
    $up = Get-RoundPath $w $h $rad ($Px / 2.0) -Hang:$hang
    $mx = New-Object System.Drawing.Drawing2D.Matrix; $mx.Translate(0, [single](-$Ui.hoverLine * $Scale)); $up.Transform($mx); $mx.Dispose()
    $rg = New-Object System.Drawing.Region($path); $rg.Exclude($up)
    $gb = New-Object System.Drawing.SolidBrush($Gold); $g.FillRegion($gb, $rg); $gb.Dispose(); $rg.Dispose(); $up.Dispose()
  }
  if (-not $flat) {
    $edge = if ($s.Enabled -and $st.kind -eq 'normal' -and ($st.open -or (Test-FocusCue $s))) { $Gold } elseif ($st.kind -eq 'primary') { $bg } else { $ln }   # navy: its edge is its own colour; an open one: gold
    $pen = New-Object System.Drawing.Pen($edge, [single]$Px); $g.DrawPath($pen, $path); $pen.Dispose()
  }
  $path.Dispose()
  if ($st.icon) {
    # a bar item: its icon, then its words, from the left
    $font = if ($st.open) { $TabOpenFont } else { $BtnFont }; $x = [int]($Ui.pad * $Scale)
    if ($IconFont) {
      $ir = New-Object System.Drawing.Rectangle($x, 0, [int]($Ui.iconW * $Scale), $h)
      [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$st.icon, $IconFont, $ir, $fg, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, NoPadding')
      $x += [int](($Ui.iconW + $Ui.small + 2) * $Scale)
    }
    [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $font, (New-Object System.Drawing.Rectangle($x, 0, ($w - $x), $h)), $fg, [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine')
    return
  }
  if ($st.t2) {
    # a two-line button (T2): a small grey word, and under it the bold one
    $half = [int]($h / 2); $top = [string]$st.t2[0]; $low = [string]$st.t2[1]
    $mut = $(if ($st.kind -eq 'normal') { $Muted } else { Blend $fg $bg 0.25 }); if (-not $s.Enabled) { $mut = Blend $mut $s.Parent.BackColor 0.55 }
    [System.Windows.Forms.TextRenderer]::DrawText($g, $top, $Small, (New-Object System.Drawing.Rectangle(0, 0, $w, ($half + [int]($Ui.hair * $Scale)))), $mut, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, Bottom, EndEllipsis, SingleLine')
    [System.Windows.Forms.TextRenderer]::DrawText($g, $low, $T2Font, (New-Object System.Drawing.Rectangle(0, ($half + [int]($Ui.hair * $Scale)), $w, ($half - [int]($Ui.hair * $Scale)))), $fg, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, Top, EndEllipsis, SingleLine')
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
  $font = $BtnFont; $ty = 0
  if ($st.mini) {
    # a small low button: the smaller font, and its capitals in the middle of the button. Windows centres the whole line,
    # with room under it for letters such as g and p, so words such as PDF sit low; move them up by that difference
    $font = $MiniBtnFont; $ff = $font.FontFamily; $fs = $font.Style
    $lineH = $font.GetHeight($g); $em = $font.SizeInPoints * $g.DpiY / 72
    $asc = $lineH * $ff.GetCellAscent($fs) / $ff.GetLineSpacing($fs)
    $ty = [int][Math]::Round($lineH / 2 - $asc + 0.7 * $em / 2)   # Segoe UI capitals: 0.7 of the font size
  }
  [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $font, (New-Object System.Drawing.Rectangle(0, $ty, $w, $h)), $fg, $flags)
}

function New-Btn([string]$text, $pt, [int]$w, [string]$kind) {
  if (-not $kind) { $kind = 'normal' }
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.Location = $pt; $b.Size = (Sz $w $Ui.btnH); $b.Cursor = $HandCursor
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.UseVisualStyleBackColor = $false
  $b.Tag = @{ kind = $kind; hover = $false; down = $false }
  $b.Add_Paint($PaintBtn)
  $b.Add_MouseEnter({ $this.Tag.hover = $true; $this.Invalidate() })
  $b.Add_MouseLeave({ $this.Tag.hover = $false; $this.Tag.down = $false; $this.Invalidate() })
  $b.Add_MouseDown({ $this.Tag.down = $true; $this.Invalidate() })
  $b.Add_MouseUp({ $this.Tag.down = $false; $this.Invalidate() })
  $b.Add_EnabledChanged({ $this.Invalidate() })
  $b.Add_GotFocus({ $this.Invalidate() }); $b.Add_LostFocus({ $this.Invalidate() }); $b.Add_ChangeUICues({ $this.Invalidate() })
  return $b
}

function New-Button([string]$text, $pt, [int]$w) { New-Btn $text $pt $w 'normal' }

function New-Tile([string]$title, [string]$sub, $pt, [int]$w) {
  $b = New-Btn $title $pt $w 'normal'; $b.Size = (Sz $w $Ui.tileH); $b.Tag.sub = $sub
  return $b
}

# A bar item (command or tab): icon (a key of $Icons) and words; as wide as its words.
function New-BarItem([string]$text, [string]$icon, [string]$kind = 'cmd') {
  $b = New-Btn $text (Pt 0 0) 60 $kind
  $b.Tag.icon = $(if ($icon) { [string]$Icons[$icon] } else { ' ' }); $b.Tag.open = $false
  $font = if ($kind -eq 'tab') { $TabOpenFont } else { $BtnFont }
  $w = [System.Windows.Forms.TextRenderer]::MeasureText($text, $font).Width + [int]((2 * $Ui.pad + 2) * $Scale) + $(if ($IconFont -and $icon) { [int](($Ui.iconW + $Ui.small + 2) * $Scale) } else { 0 })
  $b.Size = New-Object System.Drawing.Size($w, [int]($Ui.btnH * $Scale))
  return $b
}

# A white bar across a window (commands, or tabs), with a line under it. Items go in with Add-BarItem.
function New-Bar($parent, [int]$y, [switch]$Hang) {
  $p = New-Object System.Windows.Forms.Panel
  # the same space above and below each item ($Ui.barPad); the line under the bar comes after that space.
  # -Hang (the main window's tabs): the items hang from the line above the bar, so space below them only
  $above = $(if ($Hang) { 0 } else { [int]($Ui.barPad * $Scale) })
  $p.Location = (Pt 0 $y); $p.Size = New-Object System.Drawing.Size($parent.ClientSize.Width, ($above + [int]($Ui.barPad * $Scale) + [int]($Ui.btnH * $Scale) + $Px))
  $p.BackColor = [System.Drawing.Color]::White; $p.Anchor = 'Top, Left, Right'
  $p.Tag = @{ x = [int]($Ui.inner * $Scale); rx = $p.Width - [int]($Ui.inner * $Scale); above = $above; hang = [bool]$Hang }
  $p.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawLine($pen, 0, $s.Height - $Px, $s.Width, $s.Height - $Px); $pen.Dispose() })
  $parent.Controls.Add($p)
  return $p
}

function Add-BarItem($bar, $item, [switch]$Right) {
  $y = $bar.Tag.above
  if ($bar.Tag.hang) { $item.Tag.hang = $true }
  if ($Right) { $bar.Tag.rx -= $item.Width; $item.Location = New-Object System.Drawing.Point($bar.Tag.rx, $y); $item.Anchor = 'Top, Right'; $bar.Tag.rx -= [int]($Ui.small * $Scale) }
  else { $item.Location = New-Object System.Drawing.Point($bar.Tag.x, $y); $bar.Tag.x += $item.Width + [int]($Ui.small * $Scale) }
  $bar.Controls.Add($item)
}

# The navy band at the top of a window, with the gold line under it: title, a lighter note after it, a note on the right.
# -> @{ height (in 100% units); note; right } (labels, to change their text)
function New-HeadBand($parent, [string]$title, [string]$note, [string]$right) {
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = (Pt 0 0); $p.Size = New-Object System.Drawing.Size($parent.ClientSize.Width, [int]($Ui.bandH * $Scale)); $p.Anchor = 'Top, Left, Right'
  $p.Add_Paint($PaintNavyBand)
  $p.Add_Resize({ $this.Invalidate() })
  $t = New-Label $title (Pt $Ui.margin ([int](($Ui.bandH - $Ui.textH - 2) / 2))) $null
  $t.Font = $BandFont; $t.ForeColor = [System.Drawing.Color]::White; $t.BackColor = [System.Drawing.Color]::Transparent
  $p.Controls.Add($t)
  $tw = [System.Windows.Forms.TextRenderer]::MeasureText($title, $t.Font).Width
  $n = New-Label $note (New-Object System.Drawing.Point(($t.Left + $tw), [int]((($Ui.bandH - $Ui.textH) / 2 + 2) * $Scale))) $null
  $n.ForeColor = $HeadText; $n.BackColor = [System.Drawing.Color]::Transparent
  $p.Controls.Add($n)
  $r = New-Label $right (Pt 0 0) (Sz $Ui.bandRightW $Ui.textH)
  $r.Location = New-Object System.Drawing.Point(($p.Width - $r.Width - [int]($Ui.margin * $Scale)), [int]((($Ui.bandH - $Ui.textH) / 2) * $Scale))
  $r.TextAlign = 'TopRight'; $r.Anchor = 'Top, Right'; $r.ForeColor = $HeadText; $r.BackColor = [System.Drawing.Color]::Transparent
  $p.Controls.Add($r)
  $parent.Controls.Add($p)
  $gl = New-Object System.Windows.Forms.Panel
  $gl.Location = (Pt 0 $Ui.bandH); $gl.Size = New-Object System.Drawing.Size($parent.ClientSize.Width, [int]($Ui.goldLine * $Scale)); $gl.BackColor = $Gold; $gl.Anchor = 'Top, Left, Right'
  $parent.Controls.Add($gl)
  return @{ height = ($Ui.bandH + $Ui.goldLine); note = $n; right = $r }
}

# Menus in the theme (as the Word panel's): white, no picture margin; hover = light grey with a 3 px gold bar on the left.
# Each item is painted over after Windows draws it, so the look is the same however Windows would draw a menu.
$PaintMenuItem = {
  param($s, $e)
  $g = $e.Graphics; $w = $s.Width; $h = $s.Height
  $bg = if ($s.Selected -and $s.Enabled) { $FooterBg } else { $White }
  $br = New-Object System.Drawing.SolidBrush($bg); $g.FillRectangle($br, 0, 0, $w, $h); $br.Dispose()
  $fg = if ($s.Enabled) { $Ink } else { $Muted }
  $text = $s.Text; if ($s.DropDownItems.Count) { $text += '  ' + [char]0x25B8 }
  [System.Windows.Forms.TextRenderer]::DrawText($g, $text, $s.Font, (New-Object System.Drawing.Rectangle([int]($Ui.margin * $Scale), 0, ($w - [int](($Ui.margin + $Ui.small) * $Scale)), $h)), $fg, [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, EndEllipsis')
}

function Set-MenuTheme($m) {
  $m.ShowImageMargin = $false; $m.ShowCheckMargin = $false
  $m.BackColor = [System.Drawing.Color]::White; $m.Font = $Font
  foreach ($it in $m.Items) {
    if ($it -is [System.Windows.Forms.ToolStripMenuItem]) {
      $it.Padding = New-Object System.Windows.Forms.Padding([int]($Ui.inner * $Scale), [int]($Ui.small * $Scale), [int]($Ui.inner * $Scale), [int]($Ui.small * $Scale))
      $it.Add_Paint($PaintMenuItem)
    }
  }
}

function New-Card([int]$y, [int]$h, [int]$x = 12, [int]$w = 616, [string]$anchor = 'Top, Left, Right') {
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = (Pt $x $y); $p.Size = (Sz $w $h); $p.BackColor = [System.Drawing.Color]::White
  $p.Anchor = $anchor
  $p.Add_Paint({ param($s, $e)
    $g = $e.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $edge = Get-RoundPath $s.Width $s.Height ($Ui.cardRadius * $Scale) ($Px / 2.0)
    if ($s.Tag -eq 'accent') { $g.SetClip($edge); $br = New-Object System.Drawing.SolidBrush($Gold); $g.FillRectangle($br, 0, 0, [int]($Ui.hoverLine * $Scale), $s.Height); $br.Dispose(); $g.ResetClip() }
    $edgeColor = if ($s.Tag -is [System.Drawing.Color]) { $s.Tag } else { $Line }   # a colour in Tag: its edge (amber: needs you)
    $pen = New-Object System.Drawing.Pen($edgeColor, [single]$Px); $g.DrawPath($pen, $edge); $pen.Dispose(); $edge.Dispose()
  })
  $p.Add_Resize({ $this.Region = New-Object System.Drawing.Region((Get-RoundPath $this.Width $this.Height ($Ui.cardRadius * $Scale) 0)); $this.Invalidate() })
  $p.Region = New-Object System.Drawing.Region((Get-RoundPath $p.Width $p.Height ($Ui.cardRadius * $Scale) 0))
  $Form.Controls.Add($p)
  return $p
}

# A card's title (approved G2): a gold dot, then the title in navy bold. -> the title's label
function New-Step([string]$text, $card, [int]$h, [int]$top = 8) {
  $dot = New-Object System.Windows.Forms.Panel
  $dot.Size = (Sz $Ui.dot $Ui.dot); $dot.Location = (Pt $Ui.pad ($top + [int](($h - $Ui.dot) / 2))); $dot.BackColor = $Gold
  $ring = New-Object System.Drawing.Drawing2D.GraphicsPath; $ring.AddEllipse(0, 0, $dot.Width, $dot.Height)
  $dot.Region = New-Object System.Drawing.Region($ring)
  $card.Controls.Add($dot)
  $x = $Ui.pad + $Ui.dot + $Ui.small + $Ui.hair
  $l = New-Label $text (Pt $x $top) (Sz ([int]($card.Width / $Scale) - $x - $Ui.pad) $h)
  $l.Font = $SmallBold; $l.ForeColor = $Navy; $l.AutoEllipsis = $false
  $card.Controls.Add($l)
  return $l
}

function New-Link([string]$text) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.AutoSize = $true; $l.Font = $LinkFont; $l.ForeColor = $Navy2; $l.Cursor = $HandCursor
  $l.Margin = New-Object System.Windows.Forms.Padding([int]($Ui.inner * $Scale), 0, 0, 0)
  return $l
}

# A row's small action as an icon (Windows' icon font), with its name as a tip; its words if the font is missing.
function New-IconLink([string]$glyph, [string]$name) {
  $l = New-Object System.Windows.Forms.Label
  $l.AutoSize = $true; $l.Cursor = $HandCursor; $l.ForeColor = $Navy2
  if ($IconFont) { $l.Text = [string]$glyph; $l.Font = $IconFont } else { $l.Text = $name; $l.Font = $LinkFont }
  $l.Margin = New-Object System.Windows.Forms.Padding([int]($Ui.pad * $Scale), 0, 0, 0)
  $Script:Tips.SetToolTip($l, $name)
  return $l
}

# A hint inside an empty box (grey; gone as soon as something is typed). A label on the box: no C# needed.
function Add-BoxHint($t, [string]$text) {
  $h = New-Object System.Windows.Forms.Label
  $h.Text = $text; $h.ForeColor = $HintGrey; $h.BackColor = [System.Drawing.Color]::White; $h.AutoSize = $true
  $h.Location = New-Object System.Drawing.Point([int](1 * $Scale), [int](1 * $Scale)); $h.Cursor = [System.Windows.Forms.Cursors]::IBeam
  $h.Tag = $t; $h.Add_Click({ $this.Tag.Focus() })
  $t.Controls.Add($h)
  $sync = { $h.Visible = -not $t.Text }.GetNewClosure()
  $t.Add_TextChanged($sync); & $sync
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
  $w = $Ui.msgW; $d.ClientSize = (Sz $w 200)
  $band = New-HeadBand $d $title '' ''
  $tw = [int](($w - 2 * $Ui.margin) * $Scale)
  $th = [System.Windows.Forms.TextRenderer]::MeasureText($text, $Font, (New-Object System.Drawing.Size($tw, 0)), [System.Windows.Forms.TextFormatFlags]'WordBreak').Height
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.UseMnemonic = $false; $l.Location = (Pt $Ui.margin ($band.height + $Ui.margin)); $l.Size = New-Object System.Drawing.Size($tw, $th)
  $d.Controls.Add($l)
  $d.ClientSize = New-Object System.Drawing.Size([int]($w * $Scale), ($l.Bottom + [int](($Ui.margin + $Ui.inner) * $Scale) + [int]($Ui.footH * $Scale)))
  $foot = New-Footer $d
  $mk = { param($t, $kind, $res, [int]$x) $b = New-Btn $t (Pt $x ([int](($Ui.footH - $Ui.btnH) / 2))) $Ui.dlgBtnW $kind; $b.DialogResult = $res; $foot.Controls.Add($b); $b }
  if ($buttons -eq 'YesNo') {
    $no = & $mk 'No' 'normal' 'No' ($w - $Ui.margin - 2 * $Ui.dlgBtnW - $Ui.inner)
    $yes = & $mk 'Yes' $(if ($icon -eq 'Warning') { 'danger' } else { 'primary' }) 'Yes' ($w - $Ui.margin - $Ui.dlgBtnW)
    $d.CancelButton = $no; $d.AcceptButton = $(if ($noFirst) { $no } else { $yes })
    $first = $(if ($noFirst) { $no } else { $yes })
  } else {
    $ok = & $mk 'OK' 'primary' 'OK' ($w - $Ui.margin - $Ui.dlgBtnW); $d.AcceptButton = $ok; $d.CancelButton = $ok; $first = $ok
  }
  $d.Add_Shown({ $first.Focus() })
  $r = if ($owner) { $d.ShowDialog($owner) } else { $d.ShowDialog() }
  $d.Dispose()
  if ($buttons -eq 'YesNo') { if ($r -eq 'Yes') { return 'Yes' } else { return 'No' } }
  return 'OK'
}

# A list of lines (the activity log): each line $Ui.lineH tall, drawn by RefSmith (Windows' own list draws them closer).
# Lines added later: call Set-ListWidth so a long line can still be scrolled to.
function Set-ListLines($box) {
  $box.DrawMode = 'OwnerDrawFixed'; $box.ItemHeight = [int]($Ui.lineH * $Scale)
  $box.Add_DrawItem({ param($s, $e)
    if ($e.Index -lt 0) { return }
    $e.DrawBackground()
    $sel = ($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0
    $fg = if ($sel) { [System.Drawing.SystemColors]::HighlightText } else { $Ink }
    [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, [string]$s.Items[$e.Index], $s.Font, $e.Bounds, $fg, [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, NoPrefix')
  })
}
function Set-ListWidth($box, [string]$text) {
  $w = [System.Windows.Forms.TextRenderer]::MeasureText($text, $box.Font).Width + [int]($Ui.inner * $Scale)
  if ($w -gt $box.HorizontalExtent) { $box.HorizontalExtent = $w }
}

# A button as wide as its words (with $Ui.btnPadX each side). Its width in units: Get-BtnW.
function Get-BtnW([string]$text) { [int]([System.Windows.Forms.TextRenderer]::MeasureText($text, $BtnFont).Width / $Scale) + 2 * $Ui.btnPadX }
# A two-line button (approved T2): a small grey word over a bold one, e.g. "Use" over "DOI or title"; -Hang for a row of
# them hanging from a line (they open sections, like tabs)
function New-T2Btn([string]$top, [string]$low, [string]$kind = 'normal', [switch]$Hang) {
  $b = New-Btn ($top + ' ' + $low) (Pt 0 0) $Ui.t2W $kind; $b.Height = [int]($Ui.t2H * $Scale)
  $b.Tag.t2 = @($top, $low); $b.Tag.open = $false; if ($Hang) { $b.Tag.hang = $true }
  return $b
}
# The round number before a step in a fix panel: navy, its number in gold
function New-StepNumber([string]$n) {
  $p = New-Object System.Windows.Forms.Panel; $p.Size = (Sz $Ui.stepNum $Ui.stepNum); $p.Tag = $n
  $p.Add_Paint({ param($s, $e) $g = $e.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias; $g.Clear($s.Parent.BackColor)
    $b = New-Object System.Drawing.SolidBrush($Navy2); $g.FillEllipse($b, 0, 0, $s.Width - 1, $s.Height - 1); $b.Dispose()
    [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$s.Tag, $SmallBold, (New-Object System.Drawing.Rectangle(0, 0, $s.Width, $s.Height)), $Gold, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine') })
  return $p
}
# A small low button in a line of text: a normal button, $Ui.miniBtnH high, as wide as its words
function New-MiniBtn([string]$text, [string]$tip) {
  $w = [int]([System.Windows.Forms.TextRenderer]::MeasureText($text, $MiniBtnFont).Width / $Scale) + 2 * $Ui.miniPadX
  $b = New-Btn $text (Pt 0 0) $w 'normal'; $b.Height = [int]($Ui.miniBtnH * $Scale); $b.Tag.mini = $true
  if ($tip) { $Script:Tips.SetToolTip($b, $tip) }
  return $b
}
function New-AutoBtn([string]$text, [int]$x, [int]$y, [string]$kind = 'normal') { New-Btn $text (Pt $x $y) (Get-BtnW $text) $kind }
# A footer button: at least $Ui.dlgBtnW wide, wider if its words need it
function New-FootBtn([string]$text, [string]$kind = 'normal') { $w = [Math]::Max($Ui.dlgBtnW, (Get-BtnW $text)); New-Btn $text (Pt 0 0) $w $kind }
# A footer's buttons, kept to its right edge ($Ui.margin from it), $Ui.inner apart, in the middle of its height
function Set-FootButtons($foot, $buttons) {
  $x = $foot.Width - [int]($Ui.margin * $Scale); $y = [int](($foot.Height - [int]($Ui.btnH * $Scale)) / 2)
  foreach ($b in @($buttons)[($buttons.Count - 1)..0]) { $x -= $b.Width; $b.Location = New-Object System.Drawing.Point($x, $y); $b.Anchor = 'Top, Right'; $foot.Controls.Add($b); $x -= [int]($Ui.inner * $Scale) }
}
# Controls side by side from x (units), $Ui.small apart; -> the x after the last one
function Set-InRow($controls, [int]$x, [int]$y) {
  foreach ($c in $controls) { $c.Location = (Pt $x $y); $x += [int]($c.Width / $Scale) + $Ui.small }
  return $x
}

# A window's footer: grey, with a line along its top, $Ui.footH tall; its buttons go in it. -> the panel
# $y: units from the top (-1: at the bottom of the window as it is now); -AnchorBottom: it stays at the bottom when the window grows.
function New-Footer($parent, [int]$y = -1, [switch]$AnchorBottom) {
  $f = New-Object System.Windows.Forms.Panel
  $f.BackColor = $FooterBg; $f.Size = New-Object System.Drawing.Size($parent.ClientSize.Width, [int]($Ui.footH * $Scale))
  $f.Location = $(if ($y -ge 0) { Pt 0 $y } else { New-Object System.Drawing.Point(0, ($parent.ClientSize.Height - $f.Height)) })
  if ($AnchorBottom) { $f.Anchor = 'Bottom, Left, Right' }
  $f.Add_Paint($PaintTopLine)
  $parent.Controls.Add($f)
  return $f
}
