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
# "Opening RefSmith..." first thing (0.9.70): the reader, the C# parts and the main window are made behind it. The app's
# own name and Windows' look are set now, as they must come before the first window.
try { [void][RefSmith.Native]::SetCurrentProcessExplicitAppUserModelID('RefSmith.Collector') } catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()
$Script:Splash = $null
try {
  $sg = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $ss = $sg.DpiX / 96.0; $sg.Dispose()
  $Script:Splash = New-Object System.Windows.Forms.Form
  $Script:Splash.FormBorderStyle = 'None'; $Script:Splash.StartPosition = 'CenterScreen'; $Script:Splash.ShowInTaskbar = $false
  $Script:Splash.Size = New-Object System.Drawing.Size([int](320 * $ss), [int](72 * $ss))
  $Script:Splash.BackColor = [System.Drawing.Color]::FromArgb(18, 32, 56)                 # the theme's navy (the theme loads after)
  $sl = New-Object System.Windows.Forms.Label; $sl.Dock = 'Fill'; $sl.TextAlign = 'MiddleCenter'; $sl.Text = 'Opening RefSmith...'
  $sl.ForeColor = [System.Drawing.Color]::FromArgb(229, 190, 89)                           # the theme's gold
  $sl.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11); $Script:Splash.Controls.Add($sl)
  $Script:Splash.Show(); $Script:Splash.Refresh()
} catch { $Script:Splash = $null }
function Close-Splash { if ($Script:Splash) { try { $Script:Splash.Close(); $Script:Splash.Dispose() } catch { }; $Script:Splash = $null } }
# StayList: UNUSED since 0.9.63 (the review list is drawn by RefSmith now): delete it after the test.
# BufferedPanel (0.9.68): the review list (0.9.69) and the open row's part in it. Windows draws it and everything in it
# out of sight first and shows it in one go (WS_EX_COMPOSITED), so scrolling does not smear.
# A scrolling list that stays where it was scrolled when its window is clicked again
# (a normal one jumps to the control that has the focus, usually at the top). Windows draws it, and everything in it
# (rows, buttons), out of sight first and shows it in one go (WS_EX_COMPOSITED), so scrolling does not smear.
$StayListError = ''
try {
  Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
namespace RefSmith {
  public class StayList : System.Windows.Forms.FlowLayoutPanel {
    public bool AllowJump = false;
    protected override System.Drawing.Point ScrollToControl(System.Windows.Forms.Control c) {
      if (AllowJump) return base.ScrollToControl(c);
      return this.DisplayRectangle.Location;
    }
    protected override System.Windows.Forms.CreateParams CreateParams {
      get { System.Windows.Forms.CreateParams p = base.CreateParams; p.ExStyle |= 0x02000000; return p; }   // WS_EX_COMPOSITED
    }
  }
  public class BufferedPanel : System.Windows.Forms.Panel {
    protected override System.Windows.Forms.CreateParams CreateParams {
      get { System.Windows.Forms.CreateParams p = base.CreateParams; p.ExStyle |= 0x02000000; return p; }   // WS_EX_COMPOSITED
    }
  }
}
'@
} catch { $StayListError = $_.Exception.Message }
# The buttons and the review list (collector-only, so C# may be used; approved). RefSmith.Btn draws EVERY button (the only
# copy of the drawing rules; the theme hands it its values). RefSmith.ReviewList draws only the lines on screen, works out
# what was clicked, and tells PowerShell; drawn out of sight, so scrolling does not smear. Compiled in memory at start-up.
$ReviewListError = ''
try {
  Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using System.Windows.Forms.VisualStyles;
namespace RefSmith {

  // The Preview's divider (Show / edit references): Windows' own left-right resize cursor over it, which is drawn at the
  // screen's size (Windows Forms' own "split" cursor is a small fixed picture, tiny on a scaled screen) (0.9.77, approved)
  public class SplitList : SplitContainer {
    public Cursor SizeCursor;
    protected override void OnMouseMove(MouseEventArgs e) {
      base.OnMouseMove(e);
      if (SizeCursor != null && (SplitterRectangle.Contains(e.Location) || Capture)) Cursor = SizeCursor;
    }
  }

  // One kind of button's colours (handed over from the theme's $BtnColors; Color.Empty = none)
  public class BtnKind { public Color Bg = Color.Empty, Shade = Color.Empty, Hover = Color.Empty, Down = Color.Empty, Fg = Color.Empty, Line = Color.Empty, Shadow = Color.Empty; public bool Round; }   // Round: fully rounded ends (the jump buttons)

  // How one button is to look right now
  public class BtnLook {
    public string Kind = "normal", Text = "", Icon = null, T2Top = null, T2Low = null, Sub = null, Chip = null;   // Chip: a count after the words (C4)
    public bool Enabled = true, Hover, Down, Open, Focus, Hang, Mini, Arrow;   // Arrow: the drawn down arrow (A1) before the words
    public Color NameColor = Color.Empty;                                      // a tile's name in another colour (Need attention: amber)
  }

  // EVERY RefSmith button is drawn here, and only here (0.9.72, approved: one copy of the drawing rules, in C#, for speed).
  // The values (colours, fonts, sizes) are the theme's: RefSmith-theme.ps1 hands them over when it loads.
  // Buttons, bar items and tabs are rounded; normal and navy buttons have a soft shadow (normal: a faint shade too).
  // Under the mouse only the fill changes; pressed = darker again. The gold line along the bottom is only for the open tab.
  // A hanging tab or button: square top corners, rounded bottom ones.
  public static class Btn {
    public static Dictionary<string, BtnKind> Kinds = new Dictionary<string, BtnKind>(StringComparer.OrdinalIgnoreCase);
    public static Color Gold, OpenGold, Muted, Navy;
    public static Font BtnFont, TabOpenFont, MiniFont, SmallFont, T2Font, IconFont;
    public static float Scale = 1f; public static int Px = 1;
    // sizes in units at 100% (the theme's $Ui values)
    public static double Radius, HangRadius, ShadowU, HoverLine, PadX, IconW, Small, Hair;
    // the count chip after a button's words (approved C4, 0.9.80): its font, colours (left to right), height and side space
    public static Font ChipFont; public static Color ChipFrom, ChipTo, ChipFg; public static double ChipH, ChipPadX;

    public static Color Blend(Color c, Color toward, double t) {
      return Color.FromArgb((int)(c.R + (toward.R - c.R) * t), (int)(c.G + (toward.G - c.G) * t), (int)(c.B + (toward.B - c.B) * t));
    }
    // A rounded shape w x h, its corners r, drawn inset from its edge; hang: square top corners
    public static GraphicsPath RoundPath(double w, double h, double r, double inset, bool hang) { return RoundPathAt(0, 0, w, h, r, inset, hang); }
    static GraphicsPath RoundPathAt(double ox, double oy, double w, double h, double r, double inset, bool hang) {
      GraphicsPath p = new GraphicsPath(); float d = (float)(2 * r);
      float x0 = (float)(ox + inset), y0 = (float)(oy + inset), x1 = (float)(ox + w - inset), y1 = (float)(oy + h - inset);
      if (hang) p.AddLine(x0, y0, x1, y0); else { p.AddArc(x0, y0, d, d, 180, 90); p.AddArc(x1 - d, y0, d, d, 270, 90); }
      p.AddArc(x1 - d, y1 - d, d, d, 0, 90); p.AddArc(x0, y1 - d, d, d, 90, 90); p.CloseFigure();
      return p;
    }

    // F1: the gold focus edge shows only once the keyboard has been used in the window (Windows' own rule)
    static readonly System.Reflection.PropertyInfo FocusCues = typeof(Control).GetProperty("ShowFocusCues", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic);
    public static bool FocusCue(Control c) {
      if (!c.Focused) return false; if (FocusCues == null) return true;
      try { return (bool)FocusCues.GetValue(c, null); } catch { return true; }
    }
    // The letters themselves in the middle (0.9.77, approved): Windows centres a whole line, with room for tall letters and
    // for g, p, y, so words sit off-centre. Here the visible letters are centred: the capitals' height when the words have
    // capitals or numbers, else the small letters' height (Segoe UI: capitals 0.7 of the font size, small letters 0.5).
    // Every button, pill and chip draws its words with this (one copy).
    public static void DrawLetters(Graphics g, string text, Font f, Rectangle r, Color c, bool center) {
      if (string.IsNullOrEmpty(text) || f == null) return;
      bool caps = false; foreach (char ch in text) { if (char.IsUpper(ch) || char.IsDigit(ch)) { caps = true; break; } }
      FontFamily ff = f.FontFamily; FontStyle fs = f.Style;
      float em = f.SizeInPoints * g.DpiY / 72f;
      float asc = em * ff.GetCellAscent(fs) / ff.GetEmHeight(fs);
      float core = em * (caps ? 0.7f : 0.5f);
      int y = (int)Math.Round(r.Y + (r.Height + core) / 2f - asc);
      int lh = (int)Math.Ceiling(f.GetHeight(g)) + 2;
      TextFormatFlags tf = (center ? TextFormatFlags.HorizontalCenter : TextFormatFlags.Left) | TextFormatFlags.Top | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPadding;
      TextRenderer.DrawText(g, text, f, new Rectangle(r.X, y, r.Width, lh), c, tf);
    }

    static bool B(System.Collections.IDictionary t, string k) { object o = t[k]; return o is bool && (bool)o; }
    static string S(System.Collections.IDictionary t, string k) { object o = t[k]; return o == null ? null : o.ToString(); }

    // A button control (the theme's New-Btn): its state is in its Tag (kind, hover, down, open, hang, mini, icon, t2, sub)
    public static void Paint(Control c, Graphics g) {
      System.Collections.IDictionary t = c.Tag as System.Collections.IDictionary; if (t == null) return;
      BtnLook b = new BtnLook();
      b.Kind = S(t, "kind") ?? "normal"; b.Text = c.Text; b.Enabled = c.Enabled;
      b.Hover = B(t, "hover"); b.Down = B(t, "down"); b.Open = B(t, "open"); b.Hang = B(t, "hang"); b.Mini = B(t, "mini");
      b.Icon = S(t, "icon"); b.Sub = S(t, "sub"); b.Focus = FocusCue(c); b.Arrow = B(t, "arrow"); b.Chip = S(t, "chip");
      if (t["nameColor"] is Color) b.NameColor = (Color)t["nameColor"];
      object[] t2 = t["t2"] as object[]; if (t2 != null && t2.Length == 2) { b.T2Top = "" + t2[0]; b.T2Low = "" + t2[1]; }
      Color back = c.Parent != null ? c.Parent.BackColor : SystemColors.Control;
      g.Clear(back);
      Draw(g, new Rectangle(0, 0, c.Width, c.Height), back, b);
    }

    // A button drawn at r on a background of colour back (the review list draws its small buttons this way)
    public static void Draw(Graphics g, Rectangle r, Color back, BtnLook st) {
      BtnKind pal; if (!Kinds.TryGetValue(st.Kind, out pal)) return;
      SmoothingMode oldSm = g.SmoothingMode; g.SmoothingMode = SmoothingMode.AntiAlias;
      bool flat = pal.Line.IsEmpty;                                  // a bar item: no edge
      Color rest = !pal.Bg.IsEmpty ? pal.Bg : (st.Open ? OpenGold : back);
      Color bg = !st.Enabled ? rest : (st.Down ? pal.Down : (st.Open ? OpenGold : (st.Hover ? pal.Hover : rest)));
      Color fg = pal.Fg, ln = pal.Line;
      if (!st.Enabled) { bg = Blend(bg, back, 0.55); fg = Blend(fg, back, 0.55); if (!flat) ln = Blend(ln, back, 0.55); }
      int X = r.X, Y = r.Y, w = r.Width, h = r.Height;
      int shPx = pal.Shadow.IsEmpty ? 0 : Math.Max(1, (int)(ShadowU * Scale));
      double rad = pal.Round ? (h - shPx) / 2.0 : (st.Hang ? HangRadius : Radius) * Scale, inset = Px / 2.0;
      if (!pal.Shadow.IsEmpty) {
        // the soft shadow: the button's shape moved down 1, 2 ... px, fainter the further down; pressed: none (pushed down)
        int sh = shPx; h -= sh;
        for (int k = sh; k >= 1 && !(st.Enabled && st.Down); k--) {
          Color sc = Color.FromArgb((int)(pal.Shadow.A * (sh - k + 1) / (double)(sh + 1)), pal.Shadow);
          if (!st.Enabled) sc = Color.FromArgb((int)(sc.A * 0.45), sc);
          using (GraphicsPath sp = RoundPathAt(X, Y + k, w, h, rad, inset, st.Hang)) using (SolidBrush sb = new SolidBrush(sc)) g.FillPath(sb, sp);
        }
      }
      using (GraphicsPath path = RoundPathAt(X, Y, w, h, rad, inset, st.Hang)) {
        Brush br;
        if (!pal.Shade.IsEmpty && (!st.Enabled || !(st.Hover || st.Down || st.Open))) {
          // at rest: the faint shade, from the fill at the top to the shade at the bottom
          Color c2 = pal.Shade; if (!st.Enabled) c2 = Blend(c2, back, 0.55);
          br = new LinearGradientBrush(new RectangleF(X, Y, w, Math.Max(1, h)), bg, c2, 90f);
        } else br = new SolidBrush(bg);
        g.FillPath(br, path); br.Dispose();
        if (st.Enabled && st.Open) {
          // the open tab's gold line: the shape minus the same shape moved up, so the line bends up round the bottom corners
          using (GraphicsPath up = RoundPathAt(X, Y - HoverLine * Scale, w, h, rad, inset, st.Hang))
          using (Region rg = new Region(path)) using (SolidBrush gb = new SolidBrush(Gold)) { rg.Exclude(up); g.FillRegion(gb, rg); }
        }
        if (!flat) {
          Color edge = (st.Enabled && st.Kind == "normal" && (st.Open || st.Focus)) ? Gold : (st.Kind == "primary" ? bg : ln);   // navy: its own colour
          using (Pen pen = new Pen(edge, Px)) g.DrawPath(pen, path);
        }
      }
      g.SmoothingMode = oldSm;
      string text = st.Text ?? "";
      if (st.Icon != null) {
        // a bar item: its icon, then its words, from the left
        Font font = st.Open ? TabOpenFont : BtnFont; int x = (int)(PadX * Scale);
        if (IconFont != null) {
          TextRenderer.DrawText(g, st.Icon, IconFont, new Rectangle(X + x, Y, (int)(IconW * Scale), h), fg, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPadding);
          x += (int)((IconW + Small + 2) * Scale);
        }
        TextRenderer.DrawText(g, text, font, new Rectangle(X + x, Y, w - x, h), fg, TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
        return;
      }
      int hair = (int)(Hair * Scale), half = h / 2;
      if (st.T2Top != null) {
        // a two-line button (T2): a small grey word, and under it the bold one
        Color mut = st.Kind == "normal" ? Muted : Blend(fg, bg, 0.25); if (!st.Enabled) mut = Blend(mut, back, 0.55);
        TextRenderer.DrawText(g, st.T2Top, SmallFont, new Rectangle(X, Y, w, half + hair), mut, TextFormatFlags.HorizontalCenter | TextFormatFlags.Bottom | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
        TextRenderer.DrawText(g, st.T2Low, T2Font, new Rectangle(X, Y + half + hair, w, half - hair), fg, TextFormatFlags.HorizontalCenter | TextFormatFlags.Top | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
        return;
      }
      if (st.Sub != null) {
        // a tile: its name, and under it what it takes ("type or paste"); a navy one: its own colours (as the T2 button)
        Color name = !st.NameColor.IsEmpty ? st.NameColor : (st.Kind == "normal" ? Navy : fg);
        Color mut = st.Kind == "normal" ? Muted : Blend(fg, bg, 0.25);
        if (!st.Enabled) { mut = Blend(mut, back, 0.55); name = Blend(name, back, 0.55); }   // greyed (Need attention / None)
        TextRenderer.DrawText(g, text, BtnFont, new Rectangle(X, Y, w, half + (int)(1 * Scale)), name, TextFormatFlags.HorizontalCenter | TextFormatFlags.Bottom | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
        TextRenderer.DrawText(g, st.Sub, SmallFont, new Rectangle(X, Y + half + (int)(2 * Scale), w, half), mut, TextFormatFlags.HorizontalCenter | TextFormatFlags.Top | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
        return;
      }
      if (text.Contains("\n")) {
        // two lines ("Delete`nselected"): measured, then centred
        TextFormatFlags ml = TextFormatFlags.HorizontalCenter | TextFormatFlags.WordBreak;
        Size sz = TextRenderer.MeasureText(g, text, BtnFont, new Size(w, h), ml);
        TextRenderer.DrawText(g, text, BtnFont, new Rectangle(X, Y + (h - sz.Height) / 2, w, sz.Height), fg, ml);
        return;
      }
      Font f = st.Mini ? MiniFont : BtnFont;
      if (st.Arrow) {
        // a jump button: the drawn arrow (A1), then the words, together in the middle
        int aw = (int)(8 * Scale), ah = (int)(12 * Scale), gap = (int)(Small * Scale);
        int tw = TextRenderer.MeasureText(g, text, f, new Size(w, h), TextFormatFlags.SingleLine | TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix).Width;
        int ax = X + Math.Max(0, (w - aw - gap - tw) / 2), ay = Y + (h - ah) / 2;
        SmoothingMode sm2 = g.SmoothingMode; g.SmoothingMode = SmoothingMode.AntiAlias;
        using (Pen ap = new Pen(fg, Math.Max(1.5f, 2f * Scale / 1.5f))) {
          ap.StartCap = LineCap.Round; ap.EndCap = LineCap.Round; ap.LineJoin = LineJoin.Round;
          float cx = ax + aw / 2f;
          g.DrawLine(ap, cx, ay, cx, ay + ah - 1);
          g.DrawLines(ap, new PointF[] { new PointF(ax + 0.5f, ay + ah * 0.55f), new PointF(cx, ay + ah - 1), new PointF(ax + aw - 0.5f, ay + ah * 0.55f) });
        }
        g.SmoothingMode = sm2;
        DrawLetters(g, text, f, new Rectangle(ax + aw + gap, Y, tw + 2, h), fg, false);
        return;
      }
      if (!string.IsNullOrEmpty(st.Chip) && ChipFont != null) {
        // the count after the words (approved C4, 0.9.80): a rounded chip, gold to pale gold from left to right, the number
        // in navy, ChipPadX after the words; the words and the chip together in the middle
        TextFormatFlags nf = TextFormatFlags.SingleLine | TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix;
        int tw = TextRenderer.MeasureText(g, text, f, new Size(w, h), nf).Width;
        int cpx = (int)(ChipPadX * Scale), ch = Math.Max(1, (int)(ChipH * Scale));
        int cw = TextRenderer.MeasureText(g, st.Chip, ChipFont, new Size(w, h), nf).Width + 2 * cpx;
        int x0 = X + Math.Max(0, (w - tw - cpx - cw) / 2);
        DrawLetters(g, text, f, new Rectangle(x0, Y, tw + 2, h), fg, false);
        Rectangle cr = new Rectangle(x0 + tw + cpx, Y + (h - ch) / 2, cw, ch);
        Color c1 = ChipFrom, c2 = ChipTo, cf = ChipFg;
        if (!st.Enabled) { c1 = Blend(c1, back, 0.55); c2 = Blend(c2, back, 0.55); cf = Blend(cf, back, 0.55); }
        SmoothingMode sm3 = g.SmoothingMode; g.SmoothingMode = SmoothingMode.AntiAlias;
        using (GraphicsPath cp = RoundPathAt(cr.X, cr.Y, cr.Width, cr.Height, ch / 2.0, 0, false))
        using (LinearGradientBrush cb = new LinearGradientBrush(new RectangleF(cr.X - 1, cr.Y, cr.Width + 2, cr.Height), c1, c2, 0f)) g.FillPath(cb, cp);
        g.SmoothingMode = sm3;
        DrawLetters(g, st.Chip, ChipFont, cr, cf, true);
        return;
      }
      DrawLetters(g, text, f, new Rectangle(X, Y, w, h), fg, true);
    }
  }

  // A Yes/No answer's round button (approved 0.9.80): D across (the theme's $Ui.radioD), drawn here (Windows draws its
  // own at one fixed size, larger than needed); the dot Inset in from the edge; the word Gap after it. It is still
  // Windows' radio button: the answers of one pair stay one choice, and keys work as before.
  public class Radio : RadioButton {
    public static int D = 10, Gap = 4, PxW = 1; public static float Inset = 2f; public static Color Edge = Color.Black;
    public Radio() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
      AutoSize = true;
    }
    public override Size GetPreferredSize(Size proposed) {
      Size t = TextRenderer.MeasureText(Text ?? "", Font, Size.Empty, TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix);
      return new Size(D + Gap + t.Width, Math.Max(D, t.Height));
    }
    protected override void OnPaint(PaintEventArgs e) {
      // the background: the parent's colour, or (a see-through parent, as in the drop panel) what is drawn under it;
      // a faded colour is blended with the nearest solid one
      Graphics g = e.Graphics; Control pc = Parent;
      while (pc != null && pc.BackColor.A < 255) pc = pc.Parent;
      Color back = pc != null ? pc.BackColor : Color.White;
      if (Parent != null && Parent.BackColor.A == 255) g.Clear(back); else ButtonRenderer.DrawParentBackground(g, ClientRectangle, this);
      Color fg = Enabled ? ForeColor : Btn.Blend(ForeColor, back, 0.55), ed = Enabled ? Edge : Btn.Blend(Edge, back, 0.55);
      int y = (Height - D) / 2; float hp = PxW / 2f;
      g.SmoothingMode = SmoothingMode.AntiAlias;
      using (Pen p = new Pen(ed, PxW)) g.DrawEllipse(p, hp, y + hp, D - PxW, D - PxW);
      if (Checked) using (SolidBrush b = new SolidBrush(ed)) g.FillEllipse(b, Inset, y + Inset, D - 2 * Inset, D - 2 * Inset);
      g.SmoothingMode = SmoothingMode.Default;
      Rectangle tr = new Rectangle(D + Gap, 0, Math.Max(0, Width - D - Gap), Height);
      TextRenderer.DrawText(g, Text, Font, tr, fg, TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix);
      if (Focused && Btn.FocusCue(this)) ControlPaint.DrawFocusRectangle(g, tr);
    }
  }
  // One line of the review list, as PowerShell describes it (a group heading, a row, or "and N more: show all")
  public class RvLine {
    public string Kind = "row"; public int Y, H; public int Id; public string Group = "";
    // a row
    public bool Open, CanCheck, Clickable, Focus;
    public int Check = -1;                       // -1 no box, 0 not selected, 1 selected
    public string Title = "", File = "", Chip = null, Toggle = null, Miss = null;
    public Color TitleColor = Color.Black, ChipBg = Color.White, ChipFg = Color.Black;
    // a heading
    public Color Tint = Color.White, PillBg = Color.White, PillFg = Color.Black;
    public int AllMode = -1;                     // -1 no "All" box, 0 none, 1 all, 2 some
    public bool AllEnabled, HeadBold, Arrow;
    public string Pill = "", Text = "", Fold = "", Again = null;
    public string Source = null;   // where it came from, after the boxed word SOURCE ("PDF · added by you")
    // "show all"
    public string More = "";
  }

  // The review list: draws only the lines on screen (as Show / edit references does), works out what was clicked, and
  // tells PowerShell (PartClick, PartHover). Windows draws it out of sight and shows each scroll step in one go.
  // Every size, font and colour is handed over from RefSmith's theme; nothing here is a design choice of its own.
  public class ReviewList : Panel {
    public RvLine[] Lines = new RvLine[0];
    public int Gutter, Pad, Small, Inner, Hair, TextH, CheckW, RowIndent, LabelW, MiniH, MiniPadX, GroupH, ArrowW, ArrowH, FieldH, BtnPadX, SmallBtnH, OpenGap;
    public int RowPad;             // a row's space above its first line (and below its last): the theme's $Ui.margin (approved 0.9.80)
    public double FileShare = 0.55; public float Zoom = 1f; public int Px = 1;
    public Font FSmall, FSmallBold, FSemiBold, FCount, FChip, FLink, FIcon, FSrcTag;   // (button fonts: Btn's)
    public Color CLine, CMuted, CNavy, CNavy2, CWarn, CInk, CShadow, CSrcEdge;
    public string HotPart = ""; public int HotIndex = -1;     // what the mouse is over
    public string ClickPart = ""; public int ClickIndex = -1; // what was clicked
    public event EventHandler PartClick;
    public event EventHandler PartHover;
    string downPart = ""; int downIndex = -1;

    public ReviewList() {
      DoubleBuffered = true; SetStyle(ControlStyles.Selectable, true); TabStop = true; AutoScroll = true;
    }
    protected override CreateParams CreateParams {
      get { CreateParams p = base.CreateParams; p.ExStyle |= 0x02000000; return p; }   // WS_EX_COMPOSITED
    }
    public int W { get { return ClientSize.Width - 2 * Gutter; } }
    static int TW(string t, Font f) { return (string.IsNullOrEmpty(t) || f == null) ? 0 : TextRenderer.MeasureText(t, f).Width; }

    // Where each part of a line is, in the list's own place (y from the top of the whole list)
    public Dictionary<string, Rectangle> Parts(RvLine ln) {
      Dictionary<string, Rectangle> p = new Dictionary<string, Rectangle>();
      int x0 = Gutter, w = W, y0 = ln.Y, h = ln.H;
      if (ln.Kind == "head") {
        p["box"] = new Rectangle(x0, y0, w, h);
        int gy = y0 + (GroupH - TextH) / 2, x = x0 + Pad;
        if (ln.AllMode >= 0) { int aw = CheckW + Small + TW("All", FSmall); p["all"] = new Rectangle(x, gy, aw, TextH); x += aw + Pad; }
        int pw = TW(ln.Pill, FCount) + 2 * Small; p["pill"] = new Rectangle(x, gy, pw, TextH); x += pw + Inner;
        int tw = TW(ln.Text, ln.HeadBold ? FSmallBold : FSmall); p["text"] = new Rectangle(x, gy, tw, TextH);
        if (ln.Arrow) p["arrow"] = new Rectangle(x + tw + Small, y0 + (GroupH - ArrowH) / 2, ArrowW, ArrowH);
        int fw = TW(ln.Fold, FLink); p["fold"] = new Rectangle(x0 + w - Gutter - fw, gy, fw, TextH);
        if (ln.Again != null) { int agw = TW(ln.Again, Btn.BtnFont) + 2 * BtnPadX; p["again"] = new Rectangle(p["fold"].X - Pad - agw, y0 + (GroupH - FieldH) / 2, agw, FieldH); }
      } else if (ln.Kind == "more") {
        p["box"] = new Rectangle(x0, y0, w, h);
        p["more"] = new Rectangle(x0 + RowIndent, y0 + (SmallBtnH - TextH) / 2, TW(ln.More, FLink), TextH);
      } else {
        if (ln.Open) { y0 += OpenGap; h -= 2 * OpenGap; }   // the open row: space above and below; its sides line up with the other rows (approved)
        p["box"] = new Rectangle(x0, y0, w, h);
        if (ln.Check >= 0) p["chk"] = new Rectangle(x0 + Pad, y0 + RowPad, CheckW, TextH);
        if (ln.Chip != null) { int cw = TW(ln.Chip, FChip) + 2 * Small; p["chip"] = new Rectangle(x0 + w - Gutter - cw, y0 + RowPad, cw, TextH); }
        p["title"] = new Rectangle(x0 + RowIndent, y0 + RowPad, Math.Max(0, w - RowIndent - LabelW), TextH);
        int sy = y0 + RowPad + TextH + Hair;
        int fw = Math.Min(TW(ln.File, FSmall) + Hair, (int)(w * FileShare));
        p["file"] = new Rectangle(x0 + RowIndent, sy, fw, MiniH);
        int x = x0 + RowIndent + fw;
        if (ln.Source != null && FSrcTag != null) {
          // the boxed word SOURCE, the box as tall as the words after it (0.9.79, approved), then where it came from
          x += Pad; int tagW = TW("SOURCE", FSrcTag) + 2 * Small, bh = Math.Min(MiniH, FSmall.Height);
          p["srcbox"] = new Rectangle(x, sy + (MiniH - bh) / 2, tagW, bh); x += tagW + Small;
          int sw = TW(ln.Source, FSmall) + Hair; p["src"] = new Rectangle(x, sy, sw, MiniH); x += sw;
        }
        if (ln.Toggle != null) { x += Pad; p["tog"] = new Rectangle(x, sy, TW(ln.Toggle, FIcon != null ? FIcon : FLink), MiniH); }
        if (ln.Miss != null) p["miss"] = new Rectangle(x0 + RowIndent, sy + MiniH + 2 * Hair, Math.Max(0, w - RowIndent - Gutter), TextH);
      }
      return p;
    }
    // A part's place (in the list's own place), or an empty rectangle when the line has no such part
    public Rectangle PartRect(int index, string part) {
      if (index < 0 || index >= Lines.Length) return Rectangle.Empty;
      Dictionary<string, Rectangle> p = Parts(Lines[index]);
      return p.ContainsKey(part) ? p[part] : Rectangle.Empty;
    }

    static readonly TextFormatFlags TF = TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding;

    void Check(Graphics g, Rectangle r, CheckBoxState st) {
      Size gs = CheckBoxRenderer.GetGlyphSize(g, CheckBoxState.UncheckedNormal);
      CheckBoxRenderer.DrawCheckBox(g, new Point(r.X, r.Y + (r.Height - gs.Height) / 2), st);
    }
    // A small button in the list (PDF, Google Scholar, Check again): drawn by Btn, hovered and pressed like any button
    void ListBtn(Graphics g, int i, string part, Rectangle r, Color back, string text, bool mini) {
      BtnLook b = new BtnLook(); b.Text = text; b.Mini = mini;
      b.Hover = (HotIndex == i && HotPart == part);
      b.Down = b.Hover && downIndex == i && downPart == part;
      Btn.Draw(g, r, back, b);
    }
    // A box's edge, on its outermost pixels (filled, not smoothed: one crisp line, no white sliver beside it)
    static void Edge(Graphics g, Brush br, Rectangle b, int px, bool top) {
      if (top) g.FillRectangle(br, b.X, b.Y, b.Width, px);
      g.FillRectangle(br, b.X, b.Y, px, b.Height); g.FillRectangle(br, b.Right - px, b.Y, px, b.Height); g.FillRectangle(br, b.X, b.Bottom - px, b.Width, px);
    }

    protected override void OnPaint(PaintEventArgs e) {
      base.OnPaint(e);
      Graphics g = e.Graphics; g.SmoothingMode = SmoothingMode.AntiAlias;
      int oy = AutoScrollPosition.Y, top = e.ClipRectangle.Top - oy, bot = e.ClipRectangle.Bottom - oy, slack = OpenGap + 4 * Px;
      using (SolidBrush pen = new SolidBrush(CLine)) {
        for (int i = 0; i < Lines.Length; i++) {
          RvLine ln = Lines[i];
          if (ln.Y + ln.H + slack < top) continue;
          if (ln.Y - slack > bot) break;
          Dictionary<string, Rectangle> p = Parts(ln);
          Rectangle b = p["box"]; b.Offset(0, oy);
          if (ln.Kind == "head") {
            using (SolidBrush br = new SolidBrush(ln.Tint)) g.FillRectangle(br, b);
            Edge(g, pen, b, Px, true);
            Rectangle r;
            if (p.ContainsKey("all")) {
              r = p["all"]; r.Offset(0, oy);
              CheckBoxState cs = ln.AllMode == 1 ? CheckBoxState.CheckedNormal : (ln.AllMode == 2 ? CheckBoxState.MixedNormal : CheckBoxState.UncheckedNormal);
              if (!ln.AllEnabled) cs = ln.AllMode == 1 ? CheckBoxState.CheckedDisabled : (ln.AllMode == 2 ? CheckBoxState.MixedDisabled : CheckBoxState.UncheckedDisabled);
              Check(g, r, cs);
              Size gs = CheckBoxRenderer.GetGlyphSize(g, CheckBoxState.UncheckedNormal);
              TextRenderer.DrawText(g, "All", FSmall, new Rectangle(r.X + gs.Width + Small, r.Y, r.Width, r.Height), CMuted, TF);
            }
            r = p["pill"]; r.Offset(0, oy);
            using (SolidBrush br = new SolidBrush(ln.PillBg)) g.FillRectangle(br, r);
            Btn.DrawLetters(g, ln.Pill, FCount, r, ln.PillFg, true);
            r = p["text"]; r.Offset(0, oy);
            TextRenderer.DrawText(g, ln.Text, ln.HeadBold ? FSmallBold : FSmall, r, ln.HeadBold ? CNavy : CMuted, TF);
            if (p.ContainsKey("arrow")) {
              r = p["arrow"]; r.Offset(0, oy);
              using (Pen ap = new Pen(CNavy, 2 * Zoom)) {
                ap.StartCap = LineCap.Round; ap.EndCap = LineCap.Round; ap.LineJoin = LineJoin.Round;
                float cx = r.X + r.Width / 2f, tip = r.Bottom - 3 * Zoom, hw = 4.5f * Zoom;
                g.DrawLine(ap, cx, r.Y + 2 * Zoom, cx, tip);
                g.DrawLines(ap, new PointF[] { new PointF(cx - hw, tip - hw), new PointF(cx, tip), new PointF(cx + hw, tip - hw) });
              }
            }
            if (p.ContainsKey("again")) { r = p["again"]; r.Offset(0, oy); ListBtn(g, i, "again", r, ln.Tint, ln.Again, false); }
            r = p["fold"]; r.Offset(0, oy);
            TextRenderer.DrawText(g, ln.Fold, FLink, r, CNavy2, TF);
          } else if (ln.Kind == "more") {
            g.FillRectangle(Brushes.White, b); Edge(g, pen, b, Px, false);
            Rectangle r = p["more"]; r.Offset(0, oy);
            TextRenderer.DrawText(g, ln.More, FLink, r, CNavy2, TF);
          } else {
            if (ln.Open) {
              // the open row: a raised card (white, one edge all round, a soft shadow fading out from its edge, mostly below)
              int n = Math.Max(2, (int)(3 * Zoom));
              for (int k = n; k >= 1; k--) {
                using (SolidBrush sb = new SolidBrush(Color.FromArgb(CShadow.A / n, CShadow)))
                  g.FillRectangle(sb, b.X - (k + 1) / 2, b.Y + k, b.Width + 2 * ((k + 1) / 2), b.Height);
              }
              g.FillRectangle(Brushes.White, b); Edge(g, pen, b, Px, true);
            } else {
              g.FillRectangle(Brushes.White, b); Edge(g, pen, b, Px, false);   // the rows of a group read as one box
            }
            Rectangle r;
            if (p.ContainsKey("chk")) {
              r = p["chk"]; r.Offset(0, oy);
              bool hot = (HotIndex == i && HotPart == "chk");
              CheckBoxState cs;
              if (!ln.CanCheck) cs = ln.Check == 1 ? CheckBoxState.CheckedDisabled : CheckBoxState.UncheckedDisabled;
              else if (hot) cs = ln.Check == 1 ? CheckBoxState.CheckedHot : CheckBoxState.UncheckedHot;
              else cs = ln.Check == 1 ? CheckBoxState.CheckedNormal : CheckBoxState.UncheckedNormal;
              Check(g, r, cs);
            }
            r = p["title"]; r.Offset(0, oy); TextRenderer.DrawText(g, ln.Title, FSemiBold, r, ln.TitleColor, TF);
            if (p.ContainsKey("chip")) {
              r = p["chip"]; r.Offset(0, oy);
              using (SolidBrush br = new SolidBrush(ln.ChipBg)) g.FillRectangle(br, r);
              Btn.DrawLetters(g, ln.Chip, FChip, r, ln.ChipFg, true);
            }
            r = p["file"]; r.Offset(0, oy); TextRenderer.DrawText(g, ln.File, FSmall, r, CMuted, TF);
            if (p.ContainsKey("srcbox")) {
              r = p["srcbox"]; r.Offset(0, oy);
              using (SolidBrush eb = new SolidBrush(CSrcEdge)) Edge(g, eb, r, Px, true);
              Btn.DrawLetters(g, "SOURCE", FSrcTag, r, CMuted, true);
              r = p["src"]; r.Offset(0, oy); TextRenderer.DrawText(g, ln.Source, FSmall, r, CInk, TF);
            }
            if (p.ContainsKey("tog")) { r = p["tog"]; r.Offset(0, oy); TextRenderer.DrawText(g, ln.Toggle, FIcon != null ? FIcon : FLink, r, CNavy2, TF); }
            if (p.ContainsKey("miss")) { r = p["miss"]; r.Offset(0, oy); TextRenderer.DrawText(g, ln.Miss, FSemiBold, r, CWarn, TF); }
            if (ln.Focus && Focused) { Rectangle f = b; f.Inflate(-(int)(2 * Zoom), -(int)(2 * Zoom)); ControlPaint.DrawFocusRectangle(g, f); }
          }
        }
      }
    }

    // What is at a point of the list (on screen): the line's number and the part ("" when nothing)
    public void Hit(Point pt, out int index, out string part) {
      index = -1; part = "";
      Point v = new Point(pt.X, pt.Y - AutoScrollPosition.Y);
      for (int i = 0; i < Lines.Length; i++) {
        RvLine ln = Lines[i];
        if (v.Y < ln.Y || v.Y >= ln.Y + ln.H) continue;
        Dictionary<string, Rectangle> p = Parts(ln);
        string[] order = ln.Kind == "head" ? new string[] { "all", "again", "fold" } : (ln.Kind == "more" ? new string[] { "more" } : new string[] { "chk", "tog", "title", "file" });
        foreach (string k in order) { if (p.ContainsKey(k) && p[k].Contains(v)) { index = i; part = k; return; } }
        if (ln.Kind == "row" && p["box"].Contains(v)) { index = i; part = "row"; }
        return;
      }
    }
    bool Clickable(int i, string part) {
      if (i < 0 || part == "") return false;
      RvLine ln = Lines[i];
      if (part == "fold" || part == "again" || part == "more") return true;
      if (part == "all") return ln.AllEnabled;
      if (part == "chk") return ln.CanCheck;
      return ln.Clickable;
    }
    protected override void OnMouseMove(MouseEventArgs e) {
      base.OnMouseMove(e);
      int i; string part; Hit(e.Location, out i, out part);
      if (i == HotIndex && part == HotPart) return;
      HotIndex = i; HotPart = part;
      Cursor = Clickable(i, part) ? (HandCursor ?? Cursors.Hand) : Cursors.Default;
      if (PartHover != null) PartHover(this, EventArgs.Empty);
      Invalidate();
    }
    public Cursor HandCursor;
    protected override void OnMouseLeave(EventArgs e) {
      base.OnMouseLeave(e);
      if (HotIndex == -1 && HotPart == "") return;
      HotIndex = -1; HotPart = ""; Invalidate();
      if (PartHover != null) PartHover(this, EventArgs.Empty);
    }
    protected override void OnMouseDown(MouseEventArgs e) {
      base.OnMouseDown(e);
      if (e.Button != MouseButtons.Left) return;
      Focus();
      Hit(e.Location, out downIndex, out downPart);
      Invalidate();
    }
    protected override void OnMouseUp(MouseEventArgs e) {
      base.OnMouseUp(e);
      if (e.Button != MouseButtons.Left) return;
      int i; string part; Hit(e.Location, out i, out part);
      if (i >= 0 && i == downIndex && part == downPart && Clickable(i, part)) {
        ClickIndex = i; ClickPart = part;
        if (PartClick != null) PartClick(this, EventArgs.Empty);
      }
      downIndex = -1; downPart = ""; Invalidate();
    }
  }
}
'@
} catch { $ReviewListError = $_.Exception.Message }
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
# (Its own app name, so the taskbar shows RefSmith's icon: set before the opening message, above.)
$HandCursor = [System.Windows.Forms.Cursors]::Default
try { $h = [RefSmith.Native]::LoadCursor([IntPtr]::Zero, 32649); if ($h -ne [IntPtr]::Zero) { $HandCursor = New-Object System.Windows.Forms.Cursor($h) } } catch { }
# Windows' own left-right resize cursor (the Preview's divider), drawn at the screen's size
$SizeWECursor = [System.Windows.Forms.Cursors]::VSplit
try { $h = [RefSmith.Native]::LoadCursor([IntPtr]::Zero, 32644); if ($h -ne [IntPtr]::Zero) { $SizeWECursor = New-Object System.Windows.Forms.Cursor($h) } } catch { }
# (Windows' look: switched on before the opening message, above.)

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
# RefSmith's C# parts: without them it cannot draw its windows (no slower stand-ins, approved 0.9.72), so a part Windows
# refused is said here, in Windows' own message box (RefSmith's needs the C# buttons), and RefSmith does not open
$CsErrors = @(@(@('the list and button drawing', $StayListError), @('the review list and buttons', $ReviewListError), @('the references list', $SortListError)) | Where-Object { $_[1] })
if ($CsErrors.Count) {
  Close-Splash
  $msg = "RefSmith could not start: Windows could not prepare part of it.`r`n`r`n" + (($CsErrors | ForEach-Object { $_[0] + ': ' + $_[1] }) -join "`r`n`r`n") + "`r`n`r`nPlease send this message to the person who gave you RefSmith."
  [void][System.Windows.Forms.MessageBox]::Show($msg, 'RefSmith', 'OK', 'Error')
  return
}

# The look of every window: one file, RefSmith-theme.ps1 (colours, fonts, sizes, buttons, bars, bands, menus, messages)
try { . (Join-Path $Here 'RefSmith-theme.ps1') }
catch { Close-Splash; [void][System.Windows.Forms.MessageBox]::Show("Some of RefSmith's files are missing or damaged (RefSmith-theme.ps1). Unzip the whole folder again.`r`n`r`n" + $_.Exception.Message, 'RefSmith', 'OK', 'Error'); return }

# A problem, in RefSmith's own message window (its look is loaded first thing).
function Show-Error([string]$msg) { Close-Splash; [void](Show-Message @($msg, $AppName, 'OK', 'Error')) }

# ---------------------------------------------------------------- one copy only
$createdNew = $false
$Mutex = New-Object System.Threading.Mutex($true, 'Local\RefSmithWindow', [ref]$createdNew)
if (-not $createdNew) {
  Close-Splash
  [void](Show-Message @("$AppName is already open. Look for its window on the taskbar, or its icon next to the clock.", $AppName))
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

# A JSON list from the reader -> its items, one by one. (Windows PowerShell 5.1's ConvertFrom-Json hands a list on as
# ONE item, so @(ConvertFrom-Json ...) would hold the whole list as its only item; newer PowerShell hands on each item.)
function Get-JsonList([string]$json) { $v = ConvertFrom-Json $json; return @($v) }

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
# UNUSED (the reader moved to JavaScript): delete after the test.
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
  $d.StartPosition = 'CenterParent'; $d.ShowInTaskbar = $false; $d.ClientSize = (Sz $Ui.newLibW 200)
  if ($Form.Icon) { $d.Icon = $Form.Icon }
  $band = New-HeadBand $d 'New library' '' ''
  $inW = $Ui.newLibW - 2 * $Ui.margin
  $y = $band.height + $Ui.margin
  $l1 = New-Label 'Name' (Pt $Ui.margin $y) $null; $l1.ForeColor = $Muted; $d.Controls.Add($l1)
  $y += $Ui.textH
  $tName = New-Object System.Windows.Forms.TextBox; $tName.Location = (Pt $Ui.margin $y); $tName.Size = (Sz $inW $Ui.fieldH); $tName.Text = 'My project'
  $d.Controls.Add($tName)
  $y += $Ui.fieldH + $Ui.inner
  $l2 = New-Label 'Folder' (Pt $Ui.margin $y) $null; $l2.ForeColor = $Muted; $d.Controls.Add($l2)
  $y += $Ui.textH
  $chooseW = Get-BtnW 'Choose...'
  $tDir = New-Object System.Windows.Forms.TextBox; $tDir.Location = (Pt $Ui.margin $y); $tDir.Size = (Sz ($inW - $chooseW - $Ui.inner) $Ui.fieldH)
  $tDir.Text = [Environment]::GetFolderPath('MyDocuments'); $d.Controls.Add($tDir)
  $bDir = New-AutoBtn 'Choose...' ($Ui.newLibW - $Ui.margin - $chooseW) ($y - [int](($Ui.btnH - $Ui.fieldH) / 2)); $d.Controls.Add($bDir)
  $y += $Ui.fieldH + $Ui.inner
  $note = New-Label '' (Pt $Ui.margin $y) (Sz $inW (2 * $Ui.textH)); $note.ForeColor = $Muted; $note.AutoEllipsis = $false; $d.Controls.Add($note)
  $y += 2 * $Ui.textH + $Ui.margin
  $d.ClientSize = (Sz $Ui.newLibW ($y + $Ui.footH))
  $setNote = { $note.Text = 'Creates "' + $tName.Text.Trim() + ' - citation library.json" in that folder. Papers and CitationFiles are made next to it when needed.' }
  & $setNote; $tName.Add_TextChanged($setNote)
  $bDir.Add_Click({
    $fb = New-Object System.Windows.Forms.FolderBrowserDialog
    $fb.Description = 'Choose the folder for the new library'; $fb.SelectedPath = $tDir.Text
    if ($fb.ShowDialog($d) -eq 'OK') { $tDir.Text = $fb.SelectedPath }
  })
  $foot = New-Footer $d
  $no = New-FootBtn 'Cancel'; $no.DialogResult = 'Cancel'; $d.CancelButton = $no
  $ok = New-FootBtn 'Create' 'primary'; $d.AcceptButton = $ok
  Set-FootButtons $foot @($no, $ok)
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

# Every position and size below comes from the theme ($Ui in RefSmith-theme.ps1). The window (approved 0.9.80): under
# the tabs, the open tab's card in a left column and, on the right on every tab, the navy box ($Ui.sideW) with the library
# and the folder monitored, then (References only) Manage references, and Pause and Close at the bottom; the activity log
# across the window under them; the status line at the very bottom. Inside a card, things are stacked from
# $Ui.contentTop, $Ui.inner apart, $Ui.pad from the edges.
# The left column is $Ui.leftW wide, or wider if the Monitor grid needs it: measured here, before the window is made.
$mu = { param([string]$t, $f) [int][Math]::Ceiling([System.Windows.Forms.TextRenderer]::MeasureText($t, $f).Width / $Scale) }   # words' width (units)
$Grid = @{ rows = @('Monitor', 'Review before adding', 'Store file in library') }
$Grid.labW = [int](($Grid.rows | ForEach-Object { & $mu $_ $Font } | Measure-Object -Maximum).Maximum) + $Ui.hair
$Grid.ynW = 2 * $Ui.ynPadX + ($Ui.radioD + $Ui.small + (& $mu 'Yes' $Font)) + $Ui.ynItemGap + ($Ui.radioD + $Ui.small + (& $mu 'No' $Font))
$Grid.colW = @(([Math]::Max([Math]::Max((& $mu 'Citation files' $LabelFont), (& $mu 'Always' $Font)), $Grid.ynW)), ([Math]::Max((& $mu 'PDFs' $LabelFont), $Grid.ynW)))
$LeftW = [int][Math]::Max($Ui.leftW, ($Grid.labW + $Ui.gridColGap + $Grid.colW[0] + $Ui.gridPdfGap + $Grid.colW[1] + 2 * $Ui.pad))
$Ui.winW = 2 * $Ui.margin + $LeftW + $Ui.gap + $Ui.sideW
$CardW = $Ui.winW - 2 * $Ui.margin            # a card across the window (the activity log)
$InnerW = $CardW - 2 * $Ui.pad                 # what fits inside it
$LeftInnerW = $LeftW - 2 * $Ui.pad             # what fits inside a card of the left column
$SideX = $Ui.winW - $Ui.margin - $Ui.sideW     # the right column (kept to the window's right edge)
$Form = New-Object System.Windows.Forms.Form
$Form.Text = $AppName
$Form.AutoScaleMode = 'None'     # sizes are already scaled by Pt/Sz
$Form.Font = $Font; $Form.BackColor = $Page; $Form.ForeColor = $Ink
$Form.ClientSize = (Sz $Ui.winW 640)           # the height is set once the parts are placed (below)
$Form.StartPosition = 'CenterScreen'
$IconPath = Join-Path $Here 'refsmith.ico'
try { $Form.Icon = New-Object System.Drawing.Icon($IconPath, (Sz $Ui.logo $Ui.logo)) } catch { }
$Form.Controls.Add($Reader)


# -- header: logo, RefSmith / Citation collector, and the status box at the right (approved 0.9.80)
$Head = New-Object System.Windows.Forms.Panel
$Head.Location = (Pt 0 0); $Head.Size = (Sz $Ui.winW $Ui.headerH); $Head.BackColor = $Navy; $Head.Anchor = 'Top, Left, Right'
$Head.Add_Paint($PaintNavyBand)
$Head.Add_Resize({ $this.Invalidate() })
$Form.Controls.Add($Head)
$GoldLine = New-Object System.Windows.Forms.Panel
$GoldLine.Location = (Pt 0 $Ui.headerH); $GoldLine.Size = (Sz $Ui.winW $Ui.goldLine); $GoldLine.BackColor = $Gold; $GoldLine.Anchor = 'Top, Left, Right'
$Form.Controls.Add($GoldLine)
$logoTop = [int](($Ui.headerH - $Ui.logo) / 2)
$Logo = New-Object System.Windows.Forms.PictureBox
$Logo.Location = (Pt $Ui.margin $logoTop); $Logo.Size = (Sz $Ui.logo $Ui.logo); $Logo.SizeMode = 'Zoom'; $Logo.BackColor = $Navy
$Logo.Region = New-Object System.Drawing.Region((Get-RoundPath $Logo.Width $Logo.Height ($Ui.logoRadius * $Scale) 0))
$Logo.Add_Paint({ param($s, $e)
  $e.Graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $edge = Get-RoundPath $s.Width $s.Height ($Ui.logoRadius * $Scale) ($Px / 2.0)
  $pen = New-Object System.Drawing.Pen($Gold, [single]$Px); $e.Graphics.DrawPath($pen, $edge); $pen.Dispose(); $edge.Dispose()
})
try { $Logo.Image = [System.Drawing.Image]::FromStream((New-Object System.IO.MemoryStream(,[IO.File]::ReadAllBytes((Join-Path $Here 'refsmith.png'))))) } catch { }
$Head.Controls.Add($Logo)
$titleX = $Ui.margin + $Ui.logo + $Ui.inner
$lblTitle = New-Label 'RefSmith' (Pt $titleX ($logoTop - $Ui.small)) $null
$lblTitle.Font = $TitleFont; $lblTitle.ForeColor = $White; $lblTitle.BackColor = [System.Drawing.Color]::Transparent
$Head.Controls.Add($lblTitle)
$lblSub = New-Label 'Citation collector' (Pt $titleX ($logoTop - $Ui.small + $Ui.textH + $Ui.small)) $null
$lblSub.Font = $Small; $lblSub.ForeColor = $HeadText; $lblSub.BackColor = [System.Drawing.Color]::Transparent
$Head.Controls.Add($lblSub)
# the status box (approved B, 0.9.80; colours approved C with B, 0.9.84), drawn on the header against its right
# ($Ui.margin in): $PanelBg, corners $Ui.cardRadius, an outline $Ui.statusEdgeW wide ($PanelEdgeMid, gold in the middle,
# $PanelEdgeMid, from left to right); three gold dots ($Ui.statusDotD across, $Ui.statusDotGap apart) centred on its
# height, $Ui.pad in; then, against its right, "Status · MONITORING" ($Gold) over what is monitored ($PanelGrey), in
# $PanelSmallFont. Set-StatusBox. Its width is fixed (0.9.85): as wide as the widest words it can show, so it does not
# change size when the words change
$Script:StatusText = [ordered]@{ on = 'MONITORING'; off = 'PAUSED'; cit = 'Citation files'; both = 'Citation files & PDFs'; paused = 'Downloads not watched' }
$Script:StatusWords = @{ state = $Script:StatusText.on; what = $Script:StatusText.cit }
$Head.Add_Paint({ param($s, $e)
  $g = $e.Graphics; $sw = $Script:StatusWords
  $nf = [System.Windows.Forms.TextFormatFlags]'NoPadding, SingleLine, NoPrefix'
  $t1 = 'Status ' + [char]0x00B7 + ' '
  $mt = { param([string]$t, $f) [System.Windows.Forms.TextRenderer]::MeasureText($g, $t, $f, [System.Drawing.Size]::Empty, $nf) }
  $a = & $mt $t1 $PanelSmallFont; $b = & $mt ([string]$sw.state) $PanelSmallFont; $c = & $mt ([string]$sw.what) $PanelSmallFont
  $h1 = [Math]::Max($a.Height, $b.Height)
  # the words' width: the widest of every line the box can show, not of the words shown now
  $st = $Script:StatusText; $txW = 0
  foreach ($w in @($st.on, $st.off)) { $txW = [Math]::Max($txW, ($a.Width + (& $mt $w $PanelSmallFont).Width)) }
  foreach ($w in @($st.cit, $st.both, $st.paused)) { $txW = [Math]::Max($txW, (& $mt $w $PanelSmallFont).Width) }
  $vp = [int](($Ui.small + $Ui.hair) * $Scale); $hp = [int]($Ui.pad * $Scale)
  $dd = [int][Math]::Round($Ui.statusDotD * $Scale); $dg = [int][Math]::Round($Ui.statusDotGap * $Scale)
  $bw = $hp + $dd + [int]($Ui.gap * $Scale) + $txW + $hp; $bh = 2 * $vp + $h1 + $c.Height
  $bx = $s.Width - [int]($Ui.margin * $Scale) - $bw; $by = [int](($s.Height - $bh) / 2)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $path = Get-RoundPath $bw $bh ($Ui.cardRadius * $Scale) 0
  $mx = New-Object System.Drawing.Drawing2D.Matrix; $mx.Translate($bx, $by); $path.Transform($mx)
  $br = New-Object System.Drawing.SolidBrush($PanelBg); $g.FillPath($br, $path)
  $br.Dispose(); $path.Dispose(); $mx.Dispose()
  # the outline, drawn on its own line through the middle of the pen ($ew / 2 in), so all of it is inside the box
  $ew = [single][Math]::Max(1, $Ui.statusEdgeW * $Scale)
  $ep = Get-RoundPath ($bw - $ew) ($bh - $ew) ($Ui.cardRadius * $Scale - $ew / 2) 0
  $mx = New-Object System.Drawing.Drawing2D.Matrix; $mx.Translate(($bx + $ew / 2), ($by + $ew / 2)); $ep.Transform($mx)
  $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.RectangleF(($bx - 1), $by, ($bw + 2), $bh)), $Gold, $Gold, [single]0)
  $cb = New-Object System.Drawing.Drawing2D.ColorBlend(3); $cb.Colors = [System.Drawing.Color[]]@($PanelEdgeMid, $Gold, $PanelEdgeMid); $cb.Positions = [single[]]@(0, 0.5, 1)
  $lg.InterpolationColors = $cb
  $pen = New-Object System.Drawing.Pen($lg, $ew); $g.DrawPath($pen, $ep)
  $pen.Dispose(); $lg.Dispose(); $ep.Dispose(); $mx.Dispose()
  # the dots: the first at (box height - the three dots and their two gaps) / 2, so they are centred on the box
  $dy = $by + [int](($bh - (3 * $dd + 2 * $dg)) / 2); $gb = New-Object System.Drawing.SolidBrush($Gold)
  for ($i = 0; $i -lt 3; $i++) { $g.FillEllipse($gb, ($bx + $hp), ($dy + $i * ($dd + $dg)), $dd, $dd) }
  $gb.Dispose(); $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::Default
  $rx = $bx + $bw - $hp; $ty = $by + $vp; $low = $nf -bor [System.Windows.Forms.TextFormatFlags]::Bottom
  [System.Windows.Forms.TextRenderer]::DrawText($g, $t1, $PanelSmallFont, (New-Object System.Drawing.Rectangle(($rx - $b.Width - $a.Width), $ty, $a.Width, $h1)), $Gold, $low)
  [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$sw.state, $PanelSmallFont, (New-Object System.Drawing.Rectangle(($rx - $b.Width), $ty, $b.Width, $h1)), $Gold, $low)
  [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$sw.what, $PanelSmallFont, (New-Object System.Drawing.Rectangle(($rx - $c.Width), ($ty + $h1), $c.Width, $c.Height)), $PanelGrey, $nf)
})
# its words: MONITORING (citation files, and PDFs when they are monitored) or PAUSED
function Set-StatusBox([bool]$isPaused) {
  $st = $Script:StatusText
  $Script:StatusWords.state = $(if ($isPaused) { $st.off } else { $st.on })
  $Script:StatusWords.what = $(if ($isPaused) { $st.paused } elseif ($chkPdfWatch -and $chkPdfWatch.Checked) { $st.both } else { $st.cit })
  $Head.Invalidate()
}

# Tabs (the theme's bar): Library, Monitor, References, About; each tab's page holds its card (the left column).
# Opens on Library while no library is chosen, otherwise on References.
$TabBar = New-Bar $Form ($Ui.headerH + $Ui.goldLine) -Hang
$TabTop = [int]($TabBar.Bottom / $Scale)
$Pages = [ordered]@{}; $Tabs = @{}
foreach ($t in @(@('library', 'Library'), @('monitor', 'Monitor'), @('refs', 'References'), @('about', 'About'))) {
  $b = New-BarItem $t[1] $t[0] 'tab'; $b.Tag.page = $t[0]; Add-BarItem $TabBar $b; $Tabs[$t[0]] = $b
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = (Pt 0 $TabTop); $p.Size = (Sz ($Ui.margin + $LeftW) 100); $p.Anchor = 'Top, Left, Right'; $p.BackColor = $Page; $p.Visible = $false
  $Form.Controls.Add($p); $Pages[$t[0]] = $p
  $b.Add_Click({ Show-Tab ([string]$this.Tag.page) })
}
function Show-Tab([string]$name) {
  foreach ($k in @($Pages.Keys)) { $on = ($k -eq $name); $Pages[$k].Visible = $on; $Tabs[$k].Tag.open = $on; $Tabs[$k].Invalidate() }
  if ($Card7) { $Card7.Visible = ($name -eq 'refs') }   # Manage references: in the right column, on References only
}
function Add-ToPage([string]$name, $card) { $Pages[$name].Controls.Add($card); return $card }
# a card's height once its last item is placed: down to y, then the card's own padding
function Set-CardHeight($card, [int]$y) { $card.Height = [int](($y + $Ui.pad) * $Scale); $card.Region = New-Object System.Drawing.Region((Get-RoundPath $card.Width $card.Height ($Ui.cardRadius * $Scale) 0)) }

# A question's answer (approved 0.9.80): Yes and No side by side, no box; their round buttons drawn by RefSmith
# ($Ui.radioD across), $Ui.ynH high, $Ui.ynPadX before and after, $Ui.ynItemGap between Yes and No; the words light grey
function New-YesNo([int]$x, [int]$y) {
  # the window's font before measuring: measured in Windows' smaller default font, the pair grew on the card and was cut
  $p = New-Object System.Windows.Forms.Panel; $p.BackColor = $White; $p.Location = (Pt $x $y); $p.Font = $Font
  $ry = New-Object RefSmith.Radio; $ry.Text = 'Yes'; $ry.ForeColor = $Muted; $ry.Font = $Font
  $rn = New-Object RefSmith.Radio; $rn.Text = 'No'; $rn.ForeColor = $Muted; $rn.Font = $Font
  $p.Controls.Add($ry); $p.Controls.Add($rn)
  $h = [int]($Ui.ynH * $Scale); $padX = [int]($Ui.ynPadX * $Scale)
  $ry.Size = $ry.PreferredSize; $rn.Size = $rn.PreferredSize
  $ry.Location = New-Object System.Drawing.Point($padX, [int](($h - $ry.Height) / 2))
  $rn.Location = New-Object System.Drawing.Point(($ry.Right + [int]($Ui.ynItemGap * $Scale)), [int](($h - $rn.Height) / 2))
  $p.Size = New-Object System.Drawing.Size(($rn.Right + $padX), $h)
  return @{ panel = $p; yes = $ry; no = $rn }
}

# -- Library tab
$Card2 = Add-ToPage 'library' (New-Card $Ui.gap 100 $Ui.margin $LeftW 'Top, Left, Right')
[void](New-Step 'Library' $Card2 $Ui.textH $Ui.headTop)
$y = $Ui.contentTop
$lblLibName = New-Label '' (Pt $Ui.pad $y) (Sz $LeftInnerW $Ui.textH)
$lblLibName.Font = $Bold
$lblLibInfo = New-Label '' (Pt $Ui.pad ($y + $Ui.textH)) (Sz $LeftInnerW $Ui.textH)
$lblLibInfo.ForeColor = $Muted
$lblNoLib = New-Label 'No library yet. Make one for your project, or open one you already have.' (Pt $Ui.pad $y) (Sz $LeftInnerW (2 * $Ui.textH))
$lblNoLib.ForeColor = $Muted; $lblNoLib.AutoEllipsis = $false
$y += 2 * $Ui.textH + $Ui.inner
$btnNewLib = New-AutoBtn 'New library...' 0 0 'primary'
$btnOpenLib = New-AutoBtn 'Open library...' 0 0
$btnOpen2 = New-AutoBtn 'Open...' 0 0
$btnSwitch = New-AutoBtn ('Switch ' + [char]0x25BE) 0 0
$btnNewLib2 = New-AutoBtn 'New...' 0 0
[void](Set-InRow @($btnNewLib, $btnOpenLib) $Ui.pad $y)
[void](Set-InRow @($btnOpen2, $btnSwitch, $btnNewLib2) $Ui.pad $y)
$y += $Ui.btnH
foreach ($c in $lblLibName, $lblLibInfo, $lblNoLib, $btnNewLib, $btnOpenLib, $btnOpen2, $btnSwitch, $btnNewLib2) { $Card2.Controls.Add($c) }
Set-CardHeight $Card2 $y

# -- Monitor tab: the folder monitored for downloads (a grid: citation files and PDFs side by side)
$Card1 = Add-ToPage 'monitor' (New-Card $Ui.gap 100 $Ui.margin $LeftW 'Top, Left, Right')
[void](New-Step 'Folder to monitor for downloads' $Card1 $Ui.textH $Ui.headTop)
$y = $Ui.contentTop
$lblFolder = New-Label $WatchFolder (Pt $Ui.pad $y) (Sz $LeftInnerW $Ui.textH)
$lblFolder.Font = $Bold
$y += $Ui.textH + $Ui.inner
$btnFolder = New-AutoBtn 'Select...' $Ui.pad $y
$y += $Ui.btnH + $Ui.gap
foreach ($c in $lblFolder, $btnFolder) { $Card1.Controls.Add($c) }
$gridTop = $y
# the grid (approved 0.9.80): the labels' column as wide as the longest label; then $Ui.gridColGap, Citation files,
# $Ui.gridPdfGap, PDFs, each column as wide as its widest item (worked out above, before the window was made); headings,
# "Always" and the Yes/No pairs centred in their column; under each heading the B1 line, $Ui.gridHeadLineShare of its
# column; one row a Yes/No pair high and $Ui.ynRowGap apart
$gridRows = $Grid.rows
$colX = @(($Ui.pad + $Grid.labW + $Ui.gridColGap), ($Ui.pad + $Grid.labW + $Ui.gridColGap + $Grid.colW[0] + $Ui.gridPdfGap))
$centre = { param($c, [int]$col) $c.Left = [int](($colX[$col] + $Grid.colW[$col] / 2) * $Scale) - [int]($c.Width / 2) }
$headLineTop = $gridTop + $Ui.textH + $Ui.hair
$gridRowsTop = $headLineTop + [int][Math]::Ceiling($Ui.headMarkH) + $Ui.ynRowGap
$rowStep = $Ui.ynH + $Ui.ynRowGap
$cellY = { param([int]$row) $gridRowsTop + $row * $rowStep }                                   # a pair's top
$textY = { param([int]$row) $gridRowsTop + $row * $rowStep + [int](($Ui.ynH - $Ui.textH) / 2) }   # words in the middle of it
for ($i = 0; $i -lt $gridRows.Count; $i++) { $rl = New-Label $gridRows[$i] (Pt $Ui.pad (& $textY $i)) $null; $Card1.Controls.Add($rl) }
foreach ($hdr in @(@('Citation files', 0), @('PDFs', 1))) {
  $hl = New-Label $hdr[0] (Pt 0 $gridTop) $null; $hl.Font = $LabelFont; $hl.ForeColor = $Navy
  $Card1.Controls.Add($hl); $hl.Size = $hl.PreferredSize; & $centre $hl $hdr[1]
  $hline = New-FadeLine ([int]($Grid.colW[$hdr[1]] * $Ui.gridHeadLineShare * $Scale)) 'b1'; $hline.Top = [int]($headLineTop * $Scale)
  $Card1.Controls.Add($hline); & $centre $hline $hdr[1]
}
# every row a question with Yes / No in each column (approved 0.9.77); "Always" where citation files cannot be switched off
$cellYN = { param([int]$col, [int]$row)
  $yn = New-YesNo 0 (& $cellY $row); $Card1.Controls.Add($yn.panel); & $centre $yn.panel $col
  return $yn }
foreach ($row in 0, 2) { $al = New-Label 'Always' (Pt 0 (& $textY $row)) $null; $al.ForeColor = $Muted; $Card1.Controls.Add($al); $al.Size = $al.PreferredSize; & $centre $al 0 }
$yn = & $cellYN 0 1; $rbCiteReview = $yn.yes; $rbCiteAuto = $yn.no
$yn = & $cellYN 1 0; $rbPdfWatchYes = $yn.yes; $rbPdfWatchNo = $yn.no; $chkPdfWatch = $rbPdfWatchYes
if ($Settings.pdfWatch) { $rbPdfWatchYes.Checked = $true } else { $rbPdfWatchNo.Checked = $true }
$yn = & $cellYN 1 1; $rbPdfReview = $yn.yes; $rbPdfAuto = $yn.no; $pnlPdfReview = $yn.panel
$yn = & $cellYN 1 2; $rbKeepDlYes = $yn.yes; $rbKeepDlNo = $yn.no; $pnlPdfKeep = $yn.panel; $chkKeepDl = $rbKeepDlYes
if ($(if ($null -ne $Settings.keepDlPdf) { [bool]$Settings.keepDlPdf } else { [bool]$Settings.keepPdf })) { $rbKeepDlYes.Checked = $true } else { $rbKeepDlNo.Checked = $true }
$y = $gridRowsTop + $gridRows.Count * $rowStep - $Ui.ynRowGap
Set-CardHeight $Card1 $y
# the first time (approved defaults): downloaded citation files are not reviewed, downloaded PDFs are
if (-not $Settings.dlCiteMode) { $Settings.dlCiteMode = 'auto' }
if (-not $Settings.dlPdfMode) { $Settings.dlPdfMode = 'review' }
if (-not $Settings.addMode) { $Settings.addMode = 'review' }
if ($Settings.dlCiteMode -eq 'auto') { $rbCiteAuto.Checked = $true } else { $rbCiteReview.Checked = $true }
if ($Settings.dlPdfMode -eq 'auto') { $rbPdfAuto.Checked = $true } else { $rbPdfReview.Checked = $true }

# -- References tab: Add references (approved 0.9.81, 2 + 3): under the card's title a drop panel fills the card. It holds
# the ↓ mark and the drop words, "or choose:", the four add buttons on one row ($Ui.btnH, each with its words under it),
# and the two questions at its bottom. The whole card takes dropped files, as before.
$Card4 = Add-ToPage 'refs' (New-Card $Ui.gap 100 $Ui.margin $LeftW 'Top, Left, Right')
[void](New-Step 'Add references' $Card4 $Ui.textH $Ui.headTop)
$DropPanel = New-Object RefSmith.BufferedPanel
$DropPanel.Location = (Pt $Ui.pad $Ui.contentTop); $DropPanel.Size = (Sz $LeftInnerW 100); $DropPanel.BackColor = $White
$DropPanel.Anchor = 'Top, Bottom, Left, Right'
$DropPanel.Add_Paint({ param($s, $e)
  $g = $e.Graphics
  # the faint shade inside the edge: rings 1 px apart, fading to nothing $Ui.dropShade in (as the drop area's)
  $n = [Math]::Max(1, [int]($Ui.dropShade * $Scale))
  for ($i = 0; $i -lt $n -and (2 * $i + 2) -lt $s.Width -and (2 * $i + 2) -lt $s.Height; $i++) {
    $tt = 1.0 - ($i / $n); $a = [int]($DropShade.A * $tt * $tt); if ($a -lt 1) { break }
    $sp = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb($a, $DropShade), [single]1)
    $g.DrawRectangle($sp, $i, $i, $s.Width - 1 - 2 * $i, $s.Height - 1 - 2 * $i); $sp.Dispose()
  }
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $path = Get-RoundPath $s.Width $s.Height ($Ui.dropRadius * $Scale) ($Px / 2.0)
  $pen = New-Object System.Drawing.Pen($Navy2, [single]$Px); $pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
  $g.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
  # the ↓ mark: a $Slate circle, the arrow in $Navy2
  $md = [int]($Ui.dropMarkD * $Scale); $mx = [int]($Ui.pad * $Scale)
  $br = New-Object System.Drawing.SolidBrush($Slate); $g.FillEllipse($br, $mx, $mx, $md, $md); $br.Dispose()
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::Default
  [System.Windows.Forms.TextRenderer]::DrawText($g, [string][char]0x2193, $Bold, (New-Object System.Drawing.Rectangle($mx, $mx, $md, $md)), $Navy2,
    [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, NoPadding')
})
$DropPanel.Add_Resize({ $this.Region = New-Object System.Drawing.Region((Get-RoundPath $this.Width $this.Height ($Ui.dropRadius * $Scale) 0)); $this.Invalidate() })
$dpW = $LeftInnerW - 2 * $Ui.pad                 # what fits inside the panel
$wordsX = $Ui.pad + $Ui.dropMarkD + $Ui.gap      # the words, after the ↓ mark
$headH = [Math]::Max($Ui.dropMarkD, 2 * $Ui.textH)
$y = $Ui.pad + [int](($headH - 2 * $Ui.textH) / 2)
$Drop = New-Label 'Drop PDFs, folders or citation files here' (Pt $wordsX $y) (Sz ($LeftInnerW - $wordsX - $Ui.pad) $Ui.textH)
$Drop.ForeColor = $Navy2; $Drop.BackColor = [System.Drawing.Color]::Transparent; $Drop.Anchor = 'Top, Left, Right'
$DropSub = New-Label 'RefSmith works out which is which' (Pt $wordsX ($y + $Ui.textH)) (Sz ($LeftInnerW - $wordsX - $Ui.pad) $Ui.textH)
$DropSub.Font = $Small; $DropSub.ForeColor = $Muted; $DropSub.BackColor = [System.Drawing.Color]::Transparent; $DropSub.Anchor = 'Top, Left, Right'
$y = $Ui.pad + $headH + $Ui.inner
$orLbl = New-Label 'or choose:' (Pt $Ui.pad $y) $null; $orLbl.Font = $Small; $orLbl.ForeColor = $Muted; $orLbl.BackColor = [System.Drawing.Color]::Transparent
$y += $Ui.textH + $Ui.small
# the four add buttons on one row (approved 0.9.81): $Ui.btnH high, the panel's inner width shared out, $Ui.small apart;
# under each, what it does ($Small, $Muted, centred)
$tileW = [int][Math]::Floor(($dpW - 3 * $Ui.small) / 4); $tileW4 = $dpW - 3 * ($tileW + $Ui.small)
$btnById = New-Btn 'PMID / DOI' (Pt 0 0) $tileW 'normal'
$btnAddCite = New-Btn 'Citation file' (Pt 0 0) $tileW 'normal'
$btnAddPdf = New-Btn ('PDF ' + [char]0x25BE) (Pt 0 0) $tileW 'normal'
$btnHand = New-Btn ('By hand ' + [char]0x25BE) (Pt 0 0) $tileW4 'normal'
[void](Set-InRow @($btnById, $btnAddCite, $btnAddPdf, $btnHand) $Ui.pad $y)
$y += $Ui.btnH + $Ui.hair
$addSubs = @()
foreach ($pair in @(@($btnById, 'type or paste'), @($btnAddCite, 'choose a file'), @($btnAddPdf, 'files or a folder'), @($btnHand, 'type it in'))) {
  $l = New-Label $pair[1] (Pt 0 $y) $null; $l.AutoSize = $false; $l.TextAlign = 'TopCenter'; $l.Font = $Small; $l.ForeColor = $Muted; $l.BackColor = [System.Drawing.Color]::Transparent
  $l.Left = $pair[0].Left; $l.Width = $pair[0].Width; $l.Height = [int]($Ui.textH * $Scale); $addSubs += $l
}
$y += $Ui.textH + $Ui.margin
# two questions, Yes / No beside each, at the bottom of the panel (they keep to its bottom edge as the card grows)
$q1 = New-Label 'Review before adding' (Pt $Ui.pad ($y + [int](($Ui.ynH - $Ui.textH) / 2))) (Sz $Ui.gridLabelW $Ui.textH)
$yn = New-YesNo ($Ui.pad + $Ui.gridLabelW) $y; $rbAddReview = $yn.yes; $rbAddAuto = $yn.no; $q1yn = $yn.panel
if ($Settings.addMode -eq 'auto') { $rbAddAuto.Checked = $true } else { $rbAddReview.Checked = $true }
$y += $Ui.ynH + $Ui.ynRowGap
$q2 = New-Label 'Store PDF in library' (Pt $Ui.pad ($y + [int](($Ui.ynH - $Ui.textH) / 2))) (Sz $Ui.gridLabelW $Ui.textH)
$yn = New-YesNo ($Ui.pad + $Ui.gridLabelW) $y; $rbKeepPdfYes = $yn.yes; $rbKeepPdfNo = $yn.no; $chkKeepPdf = $rbKeepPdfYes; $q2yn = $yn.panel
if ($Settings.keepPdf) { $rbKeepPdfYes.Checked = $true } else { $rbKeepPdfNo.Checked = $true }
$y += $Ui.ynH + $Ui.pad
foreach ($c in $q1, $q1yn, $q2, $q2yn) { $c.BackColor = [System.Drawing.Color]::Transparent; $c.Anchor = 'Bottom, Left' }   # see-through: the panel's shade shows under them
# the heights first, then each part added: a part kept to a bottom edge moves when that edge moves after it is added
$DropPanel.Height = [int]($y * $Scale)
foreach ($c in @($Drop, $DropSub, $orLbl, $btnById, $btnAddCite, $btnAddPdf, $btnHand) + $addSubs + @($q1, $q1yn, $q2, $q2yn)) { $DropPanel.Controls.Add($c) }
Set-CardHeight $Card4 ($Ui.contentTop + $y)
$Card4.Controls.Add($DropPanel)   # from here the panel grows with the card (every card is made as tall as the tallest, below)

# While files are dragged over the card (approved 0.9.81, 3 with E5): over the panel, a picture of it under a $Slate wash,
# the larger ↓ mark, "Drop to add" and what can be dropped; $Navy2 dashes run round its edge. It goes when the files are
# dropped or the drag leaves the card (no drag seen for a moment).
$DropOver = New-Object RefSmith.BufferedPanel
$DropOver.Dock = 'Fill'; $DropOver.Visible = $false; $DropOver.BackColor = $White
$DropOver.Tag = @{ shot = $null; phase = 0.0 }
$DropOver.Add_Paint({ param($s, $e)
  $g = $e.Graphics; $st = $s.Tag
  if ($st.shot) { $g.DrawImageUnscaled($st.shot, 0, 0) }
  $wb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb([int](255 * $Ui.dragWashAlpha), $Slate)); $g.FillRectangle($wb, 0, 0, $s.Width, $s.Height); $wb.Dispose()
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $aw = [single]([Math]::Max(1, $Ui.antW * $Scale))
  $path = Get-RoundPath $s.Width $s.Height ($Ui.dropRadius * $Scale) ($aw / 2.0)
  $pen = New-Object System.Drawing.Pen($Navy2, $aw)
  $dl = [single]($Ui.antDash * $Scale / $aw); $pen.DashPattern = [single[]]@($dl, $dl); $pen.DashOffset = [single]$st.phase
  $g.DrawPath($pen, $path); $pen.Dispose(); $path.Dispose()
  # in the middle: the larger ↓ mark (white circle), "Drop to add", what can be dropped
  $md = [int]($Ui.dropMarkBigD * $Scale); $th = [System.Windows.Forms.TextRenderer]::MeasureText('Drop to add', $TitleFont).Height; $sh2 = [int]($Ui.textH * $Scale)
  $total = $md + [int]($Ui.small * $Scale) + $th + $sh2; $top = [int](($s.Height - $total) / 2); $cx = [int]($s.Width / 2)
  $br = New-Object System.Drawing.SolidBrush($White); $g.FillEllipse($br, ($cx - [int]($md / 2)), $top, $md, $md); $br.Dispose()
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::Default
  $cf = [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, NoPadding'
  [System.Windows.Forms.TextRenderer]::DrawText($g, [string][char]0x2193, $TitleFont, (New-Object System.Drawing.Rectangle(($cx - [int]($md / 2)), $top, $md, $md)), $Navy2, $cf)
  $ty = $top + $md + [int]($Ui.small * $Scale)
  [System.Windows.Forms.TextRenderer]::DrawText($g, 'Drop to add', $TitleFont, (New-Object System.Drawing.Rectangle(0, $ty, $s.Width, $th)), $Navy, $cf)
  [System.Windows.Forms.TextRenderer]::DrawText($g, 'PDFs, folders or citation files', $Small, (New-Object System.Drawing.Rectangle(0, ($ty + $th), $s.Width, $sh2)), $Muted, $cf)
})
$DropPanel.Controls.Add($DropOver)
$DropOver.BringToFront()
$Script:DragSeen = [DateTime]::MinValue
$AntTimer = New-Object System.Windows.Forms.Timer
$AntTimer.Interval = $Ui.antMs
$AntTimer.Add_Tick({
  # no drag over the card for a moment: it has left (or ended)
  if (([DateTime]::Now - $Script:DragSeen).TotalMilliseconds -gt (4 * $Ui.antMs)) { Hide-DropOver; return }
  $DropOver.Tag.phase = $DropOver.Tag.phase - $Ui.antStep; $DropOver.Invalidate()
})
function Show-DropOver {
  $Script:DragSeen = [DateTime]::Now
  if ($DropOver.Visible) { return }
  try {
    $bmp = New-Object System.Drawing.Bitmap($DropPanel.Width, $DropPanel.Height)
    $DropPanel.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $DropPanel.Width, $DropPanel.Height)))
    if ($DropOver.Tag.shot) { $DropOver.Tag.shot.Dispose() }
    $DropOver.Tag.shot = $bmp
  } catch { Add-Log ('Could not draw the drop panel: ' + $_.Exception.Message) }
  $DropOver.Visible = $true; $DropOver.BringToFront(); $AntTimer.Start()
}
function Hide-DropOver {
  $AntTimer.Stop(); $DropOver.Visible = $false
  if ($DropOver.Tag.shot) { $DropOver.Tag.shot.Dispose(); $DropOver.Tag.shot = $null }
}

# -- About tab (approved 0.9.80): its card title, RefSmith's name, the words $Ui.margin under it, and the version line
# $Ui.aboutVerShare of the way down the space left under the words (placed once the cards' height is known, below)
$Card6 = Add-ToPage 'about' (New-Card $Ui.gap 100 $Ui.margin $LeftW 'Top, Left, Right')
[void](New-Step 'About' $Card6 $Ui.textH $Ui.headTop)
$y = $Ui.contentTop
$abTitle = New-Label 'RefSmith - citation collector' (Pt $Ui.pad $y) $null; $abTitle.Font = $Bold; $Card6.Controls.Add($abTitle)
$y += $Ui.textH + $Ui.margin
$abWords = 'RefSmith gathers references into a citation library for each project: it monitors your downloads for citation files and PDFs of papers, ' +
  'and adds references you type in, paste (PMID or DOI) or drop. The RefSmith panel in Word cites them and makes the bibliography.'
$abH = [int][Math]::Ceiling([System.Windows.Forms.TextRenderer]::MeasureText($abWords, $Font, (New-Object System.Drawing.Size([int]($LeftInnerW * $Scale), 0)), [System.Windows.Forms.TextFormatFlags]'WordBreak').Height / $Scale)
$abText = New-Label $abWords (Pt $Ui.pad $y) (Sz $LeftInnerW $abH)
$abText.AutoEllipsis = $false; $Card6.Controls.Add($abText)
$y += $abH; $abTextBottom = $y
$abVer = ''; try { $abVer = ([IO.File]::ReadAllText((Join-Path $Here 'version.txt'))).Trim() } catch { }
$abVersion = New-Label ('Version ' + $(if ($abVer) { $abVer } else { '(unknown: version.txt is missing)' })) (Pt $Ui.pad $y) $null; $abVersion.ForeColor = $Muted
$Card6.Controls.Add($abVersion)
$y += $Ui.textH
Set-CardHeight $Card6 $y

# -- the right column (approved 0.9.80), the same on every tab: the navy box with the library (and how many references)
# and the folder monitored ($Ui.margin inside and between them), then on References Manage references, and Pause and
# Close at the bottom, $Ui.small above the bottom of the left card
$InfoPanel = New-Object RefSmith.BufferedPanel   # the readout panel (named so no other $info can hide it: PowerShell names ignore case) (approved C with B, 0.9.84): drawn whole by its own painting (below), its shadow on the window
$InfoPanel.BackColor = $PanelBg; $InfoPanel.Anchor = 'Top, Right'
# its height: the padding, a label and its value, $Ui.margin twice, a label and its value, the padding
$InfoH = 2 * $Ui.panelPadY + 4 * $Ui.textH + 2 * $Ui.margin
$InfoPanel.Location = (Pt $SideX ($TabTop + $Ui.gap)); $InfoPanel.Size = (Sz $Ui.sideW $InfoH)
$InfoPanel.Region = New-Object System.Drawing.Region((Get-RoundPath $InfoPanel.Width $InfoPanel.Height ($Ui.cardRadius * $Scale) 0))
$Script:InfoText = @{ lib = ''; count = ''; folder = '' }
# UNUSED since 0.9.84: the 0.9.83 test panel's painting (hatching, frame, double rule, brackets, divider, pipe); delete after the test
$InfoPanelPaintOld = { param($s, $e)
  $g = $e.Graphics; $W = $s.Width; $H = $s.Height; $u = { param([double]$n) [int][Math]::Round($n * $Scale) }
  $g.Clear($PanelBg)
  $lineCol = { param([double]$a) [System.Drawing.Color]::FromArgb([int](255 * $a), $PanelSlate) }
  # the hatching: thin lines rising at $Ui.panelHatchAngle degrees, $Ui.panelHatchGap apart
  $rad = $Ui.panelHatchAngle * [Math]::PI / 180; $dx = [single]($Ui.panelHatchGap * $Scale / [Math]::Sin($rad)); $run = [single]($H / [Math]::Tan($rad))
  $hp = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb([int](255 * $Ui.panelHatchAlpha), [System.Drawing.Color]::White), [single]$Px)
  for ([single]$x = -$run; $x -lt $W; $x += $dx) { $g.DrawLine($hp, $x, [single]$H, ($x + $run), [single]0) }
  $hp.Dispose()
  # the faint frame, $Ui.panelInset in
  $ins = & $u $Ui.panelInset
  $fp = New-Object System.Drawing.Pen((& $lineCol $Ui.panelFrameAlpha), [single]$Px); $g.DrawRectangle($fp, $ins, $ins, ($W - 2 * $ins - $Px), ($H - 2 * $ins - $Px)); $fp.Dispose()
  # the double rule along the top: slate over gold
  $ry = & $u $Ui.panelRuleTop; $rx = & $u $Ui.panelRuleX
  $rp = New-Object System.Drawing.Pen((& $lineCol $Ui.panelRuleAlpha), [single]$Px); $g.DrawLine($rp, $rx, $ry, ($W - $rx), $ry); $rp.Dispose()
  $gp = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb([int](255 * $Ui.panelGoldAlpha), $PanelGold), [single]$Px)
  $g.DrawLine($gp, $rx, ($ry + (& $u $Ui.panelRuleGap)), ($W - $rx), ($ry + (& $u $Ui.panelRuleGap))); $gp.Dispose()
  # the gold corner brackets
  $bl = & $u $Ui.panelBracket; $bw = [single][Math]::Max(1, $Ui.panelBracketW * $Scale); $o = [single]($ins + $bw / 2)
  $bp = New-Object System.Drawing.Pen($PanelGold, $bw)
  $g.DrawLines($bp, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF($o, ($o + $bl))), (New-Object System.Drawing.PointF($o, $o)), (New-Object System.Drawing.PointF(($o + $bl), $o))))
  $g.DrawLines($bp, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(($W - $o - $bl), $o)), (New-Object System.Drawing.PointF(($W - $o), $o)), (New-Object System.Drawing.PointF(($W - $o), ($o + $bl)))))
  $g.DrawLines($bp, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF($o, ($H - $o - $bl))), (New-Object System.Drawing.PointF($o, ($H - $o))), (New-Object System.Drawing.PointF(($o + $bl), ($H - $o)))))
  $g.DrawLines($bp, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(($W - $o - $bl), ($H - $o))), (New-Object System.Drawing.PointF(($W - $o), ($H - $o))), (New-Object System.Drawing.PointF(($W - $o), ($H - $o - $bl)))))
  $bp.Dispose()
  # the words
  $nf = [System.Windows.Forms.TextFormatFlags]'NoPadding, SingleLine, NoPrefix, VerticalCenter'
  # the left padding is $padL, not $px: PowerShell names ignore case, and $Px is the theme's line width
  $padL = & $u $Ui.panelPadX; $rowH = & $u $Ui.textH; $maxX = $W - $padL
  $caps = { param([string]$t, [int]$x, [int]$y)   # a label in capitals, its letters $Ui.panelTrack apart
    foreach ($ch in $t.ToUpper().ToCharArray()) {
      $cw = [System.Windows.Forms.TextRenderer]::MeasureText($g, [string]$ch, $PanelCapsFont, [System.Drawing.Size]::Empty, $nf).Width
      [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$ch, $PanelCapsFont, (New-Object System.Drawing.Rectangle($x, $y, ($cw + 2), $rowH)), $PanelLabel, $nf)
      $x += $cw + (& $u $Ui.panelTrack)
    } }
  $txt = { param([string]$t, $f, $c, [int]$x, [int]$y, [int]$maxW)
    [System.Windows.Forms.TextRenderer]::DrawText($g, $t, $f, (New-Object System.Drawing.Rectangle($x, $y, [Math]::Max(0, $maxW), $rowH)), $c, ($nf -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis))
    [Math]::Min($maxW, [System.Windows.Forms.TextRenderer]::MeasureText($g, $t, $f, [System.Drawing.Size]::Empty, $nf).Width) }
  $it = $Script:InfoText
  $y = & $u $Ui.panelPadY
  # LIBRARY, after the gold pill
  $pw = & $u $Ui.panelPillW; $ph = [int][Math]::Max(2, $Ui.panelPillH * $Scale)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $pp = Get-RoundPath $pw $ph ($ph / 2.0) 0; $mx = New-Object System.Drawing.Drawing2D.Matrix; $mx.Translate($padL, ($y + [int](($rowH - $ph) / 2))); $pp.Transform($mx)
  $gb = New-Object System.Drawing.SolidBrush($PanelGold); $g.FillPath($gb, $pp); $gb.Dispose(); $pp.Dispose(); $mx.Dispose()
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::Default
  & $caps 'Library' ($padL + $pw + (& $u $Ui.small)) $y
  $y += $rowH
  # the library's name in gold, then | and the count
  $cntText = ([string]$it.count -replace '^[\s\u00B7]+', '')
  $pipeW = [System.Windows.Forms.TextRenderer]::MeasureText($g, ' | ', $PanelFont, [System.Drawing.Size]::Empty, $nf).Width
  $cntW = $(if ($cntText) { [System.Windows.Forms.TextRenderer]::MeasureText($g, $cntText, $PanelSmallFont, [System.Drawing.Size]::Empty, $nf).Width } else { 0 })
  $nameMax = $maxX - $padL - $(if ($cntText) { $pipeW + $cntW } else { 0 })
  $nw = & $txt ([string]$it.lib) $PanelFont $PanelGold $padL $y $nameMax
  if ($cntText) {
    $x = $padL + $nw
    [void](& $txt ' | ' $PanelFont ([System.Drawing.Color]::FromArgb([int](255 * $Ui.panelPipeAlpha), $PanelSlate)) $x $y $pipeW)
    [void](& $txt $cntText $PanelSmallFont $PanelMeta ($x + $pipeW) $y ($maxX - $x - $pipeW))
  }
  $y += $rowH + (& $u $Ui.margin)
  # the divider
  $dp = New-Object System.Drawing.Pen((& $lineCol $Ui.panelDivAlpha), [single]$Px); $g.DrawLine($dp, $padL, $y, $maxX, $y); $dp.Dispose()
  $y += & $u $Ui.margin
  & $caps 'Folder monitored' $padL $y
  $y += $rowH
  [void](& $txt ([string]$it.folder) $PanelFont $PanelGold $padL $y ($maxX - $padL))
}
# its painting (approved C with B, 0.9.84): on $PanelBg, LIBRARY after the gold pill, the library's name in $Gold and,
# $Ui.pad after it, the count in $PanelGrey; $Ui.margin twice under that, FOLDER MONITORED and the folder in $Gold
$InfoPanel.Add_Paint({ param($s, $e)
  $g = $e.Graphics; $W = $s.Width; $u = { param([double]$n) [int][Math]::Round($n * $Scale) }
  $g.Clear($PanelBg)
  $nf = [System.Windows.Forms.TextFormatFlags]'NoPadding, SingleLine, NoPrefix, VerticalCenter'
  # the left padding is $padL, not $px: PowerShell names ignore case, and $Px is the theme's line width
  $padL = & $u $Ui.panelPadX; $rowH = & $u $Ui.textH; $maxX = $W - $padL
  $caps = { param([string]$t, [int]$x, [int]$y)   # a label in capitals, its letters $Ui.panelTrack apart
    foreach ($ch in $t.ToUpper().ToCharArray()) {
      $cw = [System.Windows.Forms.TextRenderer]::MeasureText($g, [string]$ch, $PanelCapsFont, [System.Drawing.Size]::Empty, $nf).Width
      [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$ch, $PanelCapsFont, (New-Object System.Drawing.Rectangle($x, $y, ($cw + 2), $rowH)), $PanelGrey, $nf)
      $x += $cw + (& $u $Ui.panelTrack)
    } }
  $txt = { param([string]$t, $f, $c, [int]$x, [int]$y, [int]$maxW)
    [System.Windows.Forms.TextRenderer]::DrawText($g, $t, $f, (New-Object System.Drawing.Rectangle($x, $y, [Math]::Max(0, $maxW), $rowH)), $c, ($nf -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis))
    [Math]::Min($maxW, [System.Windows.Forms.TextRenderer]::MeasureText($g, $t, $f, [System.Drawing.Size]::Empty, $nf).Width) }
  $it = $Script:InfoText
  $y = & $u $Ui.panelPadY
  # LIBRARY, after the gold pill
  $pw = & $u $Ui.panelPillW; $ph = [int][Math]::Max(2, $Ui.panelPillH * $Scale)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $pp = Get-RoundPath $pw $ph ($ph / 2.0) 0; $mx = New-Object System.Drawing.Drawing2D.Matrix; $mx.Translate($padL, ($y + [int](($rowH - $ph) / 2))); $pp.Transform($mx)
  $gb = New-Object System.Drawing.SolidBrush($Gold); $g.FillPath($gb, $pp); $gb.Dispose(); $pp.Dispose(); $mx.Dispose()
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::Default
  & $caps 'Library' ($padL + $pw + (& $u $Ui.small)) $y
  $y += $rowH
  # the library's name in gold, then $Ui.pad and the count
  $cntText = ([string]$it.count -replace '^[\s\u00B7|]+', '')
  $cg = & $u $Ui.pad
  $cntW = $(if ($cntText) { [System.Windows.Forms.TextRenderer]::MeasureText($g, $cntText, $PanelSmallFont, [System.Drawing.Size]::Empty, $nf).Width } else { 0 })
  $nameMax = $maxX - $padL - $(if ($cntText) { $cg + $cntW } else { 0 })
  $nw = & $txt ([string]$it.lib) $PanelFont $Gold $padL $y $nameMax
  if ($cntText) { [void](& $txt $cntText $PanelSmallFont $PanelGrey ($padL + $nw + $cg) $y ($maxX - $padL - $nw - $cg)) }
  $y += $rowH + 2 * (& $u $Ui.margin)
  & $caps 'Folder monitored' $padL $y
  $y += $rowH
  [void](& $txt ([string]$it.folder) $PanelFont $Gold $padL $y ($maxX - $padL))
})
$Form.Controls.Add($InfoPanel)
# its shadow (approved C with B, 0.9.84), painted on the window under the panel: black at $Ui.panelShadowAlpha, the panel's
# shape moved $Ui.panelShadowY down, blurred over $Ui.panelShadowBlur by one ring a pixel apart for each pixel of blur,
# from half the blur outside the panel's edge to half inside; each ring adds the same share, so where all overlap the
# shadow is $Ui.panelShadowAlpha
$Form.Add_Paint({ param($s, $e)
  $p = $Script:InfoPanel; if (-not $p.Visible) { return }
  $g = $e.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $n = [Math]::Max(1, [int][Math]::Round($Ui.panelShadowBlur * $Scale)); $dy = [int][Math]::Round($Ui.panelShadowY * $Scale)
  $share = 1 - [Math]::Pow((1 - $Ui.panelShadowAlpha), (1.0 / ($n + 1)))
  $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb([int][Math]::Round(255 * $share), [System.Drawing.Color]::Black))
  for ($i = 0; $i -le $n; $i++) {
    $grow = $n / 2.0 - $i
    $sp = Get-RoundPath ($p.Width + 2 * $grow) ($p.Height + 2 * $grow) ([Math]::Max(0, $Ui.cardRadius * $Scale + $grow)) 0
    $mx = New-Object System.Drawing.Drawing2D.Matrix; $mx.Translate(($p.Left - $grow), ($p.Top + $dy - $grow)); $sp.Transform($mx)
    $g.FillPath($br, $sp); $sp.Dispose(); $mx.Dispose()
  }
  $br.Dispose(); $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::Default
})
$InfoPanel.Add_LocationChanged({ $Form.Invalidate() }); $InfoPanel.Add_VisibleChanged({ $Form.Invalidate() })
# the panel's folder and library (called by Update-Status); a long name ends in ...
function Set-HeadInfo([string]$folder, [string]$lib, [string]$count) {
  $Script:InfoText = @{ lib = $lib; count = $count; folder = $folder }
  $Script:InfoPanel.Invalidate()   # (by its script name: a caller's own $info must not hide it)
}
# Manage references (approved 0.9.80): under the navy box, on References only; two small buttons, one under the other:
# Need attention (with its count in the C4 chip while something waits) and Show / Edit
$Card7 = New-Card ($TabTop + $Ui.gap + $InfoH + $Ui.gap) 100 $SideX $Ui.sideW 'Top, Right'
[void](New-Step 'Manage references' $Card7 $Ui.textH $Ui.headTop)
$y = $Ui.contentTop
$btnCheck = New-Btn 'Need attention' (Pt $Ui.pad $y) ($Ui.sideW - 2 * $Ui.pad) 'normal'   # $Ui.btnH, as every button here (approved 0.9.81)
$y += $Ui.btnH + $Ui.small
$btnList = New-Btn 'Show / Edit' (Pt $Ui.pad $y) ($Ui.sideW - 2 * $Ui.pad) 'normal'
$y += $Ui.btnH
$Card7.Controls.Add($btnCheck); $Card7.Controls.Add($btnList)
Set-CardHeight $Card7 $y

# every tab's card as tall as the tallest, and tall enough for the right column (so nothing moves when the tab changes):
# then Pause and Close sit $Ui.small above the cards' bottom, and About's version line takes its place
$CardH = [int]($InfoH + $Ui.gap + [int][Math]::Ceiling($Card7.Height / $Scale) + $Ui.gap + $Ui.btnH + $Ui.small)   # the right column, from the top of the cards
foreach ($c in $Card2, $Card1, $Card4, $Card6) { $CardH = [Math]::Max($CardH, [int][Math]::Ceiling($c.Height / $Scale)) }
foreach ($c in $Card2, $Card1, $Card4, $Card6) { $c.Height = [int]($CardH * $Scale); $c.Region = New-Object System.Drawing.Region((Get-RoundPath $c.Width $c.Height ($Ui.cardRadius * $Scale) 0)) }
foreach ($p in $Pages.Values) { $p.Height = [int](($Ui.gap + $CardH) * $Scale) }
$abVersion.Top = [int](($abTextBottom + [Math]::Round(($CardH - $Ui.pad - $abTextBottom - $Ui.textH) * $Ui.aboutVerShare)) * $Scale)
$btnY = $TabTop + $Ui.gap + $CardH - $Ui.small - $Ui.btnH
$btnPause = New-Btn 'Pause' (Pt $SideX $btnY) ([Math]::Max((Get-BtnW 'Pause'), (Get-BtnW 'Resume'))) 'primary'   # navy (approved); as wide as Resume
$btnClose = New-Btn 'Close' (Pt ($SideX + $Ui.sideW - (Get-BtnW 'Close')) $btnY) (Get-BtnW 'Close') 'normal'
foreach ($b in $btnPause, $btnClose) { $b.Anchor = 'Top, Right'; $Form.Controls.Add($b) }   # $Ui.btnH high (approved 0.9.81)
$btnClose.Add_Click({ $Form.Close() })

# -- activity (Show / Hide; Full log), across the window under the cards
$actTop = $TabTop + $Ui.gap + $CardH + $Ui.gap
$actH = $Ui.contentTop + $Ui.logLines * $Ui.lineH + $Ui.pad
# the window's height (before the activity box is added, so its bottom edge keeps to the window's): everything above,
# the activity box, a gap and the status line
$Form.ClientSize = New-Object System.Drawing.Size([int]($Ui.winW * $Scale), ([int](($actTop + $actH + $Ui.gap + $Ui.statusH) * $Scale) + $Px))
$Form.MinimumSize = $Form.Size
$Card5 = New-Card $actTop $actH $Ui.margin $CardW
$Card5.Anchor = 'Top, Bottom, Left, Right'
[void](New-Step 'Activity' $Card5 $Ui.textH $Ui.headTop)
$lnkLog = New-Object System.Windows.Forms.Label
$lnkLog.Text = 'Full log'; $lnkLog.AutoSize = $true; $lnkLog.Font = $SmallLink
$lnkLog.Location = (Pt ($CardW - $Ui.pad - [int]($lnkLog.PreferredWidth / $Scale)) $Ui.headTop); $lnkLog.Anchor = 'Top, Right'; $lnkLog.ForeColor = $Navy2; $lnkLog.Cursor = $HandCursor
$Card5.Controls.Add($lnkLog); $lnkLog.BringToFront()
$lnkAct = New-Object System.Windows.Forms.Label
$lnkAct.Text = 'Hide'; $lnkAct.AutoSize = $true; $lnkAct.Font = $lnkLog.Font
$lnkAct.Location = (Pt ([int]($lnkLog.Left / $Scale) - $Ui.gap - [int]($lnkAct.PreferredWidth / $Scale)) $Ui.headTop); $lnkAct.Anchor = 'Top, Right'; $lnkAct.ForeColor = $Navy2; $lnkAct.Cursor = $HandCursor
$Card5.Controls.Add($lnkAct); $lnkAct.BringToFront()
$Log = New-Object System.Windows.Forms.ListBox
$Log.Location = (Pt $Ui.pad $Ui.contentTop); $Log.Size = (Sz $InnerW ($actH - $Ui.contentTop - $Ui.pad)); $Log.BorderStyle = 'None'
$Log.Anchor = 'Top, Bottom, Left, Right'; $Log.HorizontalScrollbar = $true; $Log.IntegralHeight = $false
Set-ListLines $Log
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
    $folded = [int]((2 * $Ui.headTop + $Ui.textH) * $Scale)     # only the heading line, with the same space above and below it
    $Script:ActDelta = $Card5.Height - $folded
    $Log.Visible = $false; $Card5.Anchor = 'Top, Left, Right'; $Card5.Height = $folded
    $Form.MinimumSize = New-Object System.Drawing.Size($Form.MinimumSize.Width, ($Form.MinimumSize.Height - $Script:ActDelta))
    $Form.Height -= $Script:ActDelta; $lnkAct.Text = 'Show'
  }
  $Script:ActHidden = -not $show
  $Settings.activityHidden = $Script:ActHidden; Save-Settings
}
$lnkAct.Add_Click({ Set-ActivityShown $Script:ActHidden })

# Placed in whole pixels from both edges (0.9.80): on a scaled screen each position and width is rounded on its own, which
# could leave the right gap a pixel off the left one. So the right column is placed from the window's right edge
# ($Ui.margin in), the cards of the left column reach to $Ui.gap before it, and the activity log to $Ui.margin before
# the right edge: both gaps are exactly $Ui.margin
$mPx = [int]($Ui.margin * $Scale); $rightPx = $Form.ClientSize.Width - $mPx
$InfoPanel.Left = $rightPx - $InfoPanel.Width; $Card7.Left = $rightPx - $Card7.Width
$btnClose.Left = $rightPx - $btnClose.Width; $btnPause.Left = $InfoPanel.Left
$leftCardW = $InfoPanel.Left - [int]($Ui.gap * $Scale) - $mPx
foreach ($p in $Pages.Values) { $p.Width = $mPx + $leftCardW }   # first: a card kept to its page's right edge would grow with it
foreach ($c in $Card2, $Card1, $Card4, $Card6) { $c.Left = $mPx; $c.Width = $leftCardW }   # (a card's corners follow its size)
$Card5.Left = $mPx; $Card5.Width = $rightPx - $mPx
# and in height: the navy box's top on the cards' top, Pause and Close $Ui.small above the cards' bottom
$InfoPanel.Top = $Pages['refs'].Top + $Card4.Top; $Card7.Top = $InfoPanel.Bottom + [int]($Ui.gap * $Scale)
$btnPause.Top = $Pages['refs'].Top + $Card4.Bottom - [int]($Ui.small * $Scale) - $btnPause.Height; $btnClose.Top = $btnPause.Top

# -- the status line at the bottom (approved 0.9.80: the bar with Pause and Close is gone; they are in the right column)
$Status = New-Object System.Windows.Forms.Label
$Status.Dock = 'Bottom'; $Status.Height = [int]($Ui.statusH * $Scale); $Status.BackColor = $Navy; $Status.ForeColor = $SoftBg
$Status.Font = $Small; $Status.TextAlign = 'MiddleLeft'; $Status.Padding = New-Object System.Windows.Forms.Padding([int]($Ui.margin * $Scale), 0, 0, 0)
$StatusLine = New-Object System.Windows.Forms.Panel
$StatusLine.Dock = 'Bottom'; $StatusLine.Height = $Px; $StatusLine.BackColor = $Gold
$Form.Controls.Add($StatusLine); $Form.Controls.Add($Status)
$tip = New-Object System.Windows.Forms.ToolTip
$tip.SetToolTip($btnAddCite, 'Add citation files (.ris, .nbib, .bib, .enw, EndNote .xml) that are already on your computer')
$tip.SetToolTip($btnHand, 'Type in a journal article, book, book chapter, conference paper, thesis, report, web page or other reference')
$tip.SetToolTip($btnById, 'Fetch references from PubMed (PMID) or Crossref (DOI)')
$tip.SetToolTip($btnAddPdf, 'Find the reference for PDFs from the DOI or title inside them')
$tip.SetToolTip($btnCheck, 'What waits for you, and references in the library that are still incomplete: open them now or later')
$tip.SetToolTip($btnList, 'See, search and edit the references in the library')
$tip.SetToolTip($chkKeepPdf, 'PDFs you add: keep a copy of each in a folder named Papers, next to the library')
$tip.SetToolTip($chkKeepDl, 'Downloaded PDFs: keep a copy of each in a folder named Papers, next to the library')
$tip.SetToolTip($chkPdfWatch, 'When a PDF of a paper is downloaded, find its reference too (other PDFs are left alone)')
foreach ($c in $rbCiteAuto, $rbPdfAuto, $rbAddAuto) { $tip.SetToolTip($c, 'No: what is complete goes in by itself; what needs you opens the review') }
foreach ($c in $rbCiteReview, $rbPdfReview, $rbAddReview) { $tip.SetToolTip($c, 'Yes: everything is shown first; nothing goes in until you add it') }
$tip.SetToolTip($lblFolder, $WatchFolder)
foreach ($c in $DropPanel, $Drop, $DropSub) { $tip.SetToolTip($c, 'PDFs (and folders of PDFs) are read, then shown for review; citation files are added') }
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
# a line written while Downloads is being handled (the timer sets $Script:FromDownloads) is marked as from Downloads:
# a tab after its time, drawn as the boxed word DOWNLOADS (approved T4, 0.9.82); in the log file "Downloads: "
$Script:FromDownloads = $false
function Add-Log([string]$msg) {
  $fromDl = [bool]$Script:FromDownloads
  $line = (Get-Date).ToString('HH:mm') + '  ' + $(if ($fromDl) { "`t" } else { '' }) + $msg
  $Log.Items.Insert(0, $line); Set-ListWidth $Log ($line -replace "`t", ($LogTagWord + '   '))
  while ($Log.Items.Count -gt 300) { $Log.Items.RemoveAt($Log.Items.Count - 1) }
  try {
    if (-not (Test-Path -LiteralPath $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }
    if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 1MB) {
      Move-Item -LiteralPath $LogFile -Destination ($LogFile -replace '\.log$', '.old.log') -Force
    }
    [IO.File]::AppendAllText($LogFile, (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $(if ($fromDl) { 'Downloads: ' } else { '' }) + $msg + "`r`n", $Utf8NoBom)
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
  $d.StartPosition = 'CenterParent'; $d.ShowInTaskbar = $false; $d.MinimizeBox = $false; $d.ClientSize = (Sz $Ui.logW $Ui.logH); $d.MinimumSize = (Sz ([int]($Ui.logW / 2)) ([int]($Ui.logH / 2)))
  if ($Form.Icon) { $d.Icon = $Form.Icon }
  $band = New-HeadBand $d 'Activity log' '' ("$($lines.Count) lines, newest first")
  $bar = New-Bar $d $band.height
  $find = New-BarItem 'Find' 'find'; Add-BarItem $bar $find
  $copy = New-BarItem 'Copy all' 'copy'; Add-BarItem $bar $copy
  $open = New-BarItem 'Open log file' 'page'; Add-BarItem $bar $open
  $q = New-Object System.Windows.Forms.TextBox
  $q.Location = New-Object System.Drawing.Point($bar.Tag.x, [int](($Ui.barPad + ($Ui.btnH - $Ui.fieldH) / 2) * $Scale)); $q.Size = (Sz ([int]($Ui.searchW / 2)) $Ui.fieldH); $q.Visible = $false
  $bar.Controls.Add($q)
  $top = [int]($bar.Bottom / $Scale)
  $box = New-Object System.Windows.Forms.ListBox
  $box.Location = (Pt $Ui.margin ($top + $Ui.inner)); $box.Size = (Sz ($Ui.logW - 2 * $Ui.margin) ($Ui.logH - $top - $Ui.inner - $Ui.footH)); $box.Anchor = 'Top, Bottom, Left, Right'
  $box.BorderStyle = 'None'; $box.HorizontalScrollbar = $true; $box.IntegralHeight = $false; $box.SelectionMode = 'MultiExtended'
  Set-ListLines $box
  $d.Controls.Add($box)
  $fill = {
    $needle = $q.Text.Trim().ToLower()
    $box.BeginUpdate(); $box.Items.Clear()
    foreach ($l in $lines) { if (-not $needle -or $l.ToLower().Contains($needle)) { [void]$box.Items.Add($l); Set-ListWidth $box $l } }
    $box.EndUpdate()
  }
  & $fill
  $find.Add_Click({ $q.Visible = $true; $q.Focus() })
  $q.Add_TextChanged($fill)
  $copy.Add_Click({ try { [System.Windows.Forms.Clipboard]::SetText(($lines -join "`r`n")) } catch { [void](Show-Message @($d, ('Could not copy: ' + $_.Exception.Message), $AppName)) } })
  $open.Add_Click({ Start-Process notepad.exe -ArgumentList ('"' + $LogFile + '"') })
  $foot = New-Footer $d -AnchorBottom
  $cl = New-FootBtn 'Close'; $cl.DialogResult = 'Cancel'; $d.CancelButton = $cl; Set-FootButtons $foot @($cl)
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
  if ($recent.Count) { Set-HeadInfo $folder (Get-LibraryName $recent[0]) $(if ($null -ne $Script:LibCount) { '  ' + [char]0x00B7 + '  ' + (Get-Plural $Script:LibCount 'reference') } else { '' }) }
  else { Set-HeadInfo $folder 'none chosen yet' '' }
  if ($Script:AttentionCount) {
    $more = [string]$Script:AttentionCount + ' need your attention'
    $Status.Text += '  -  ' + $more
    $Tray.Text = ('RefSmith - ' + $(if ($Script:Paused) { 'paused' } else { 'monitoring' }) + ' - ' + $more)
  }
}

function Fill-LibraryBox {
  $recent = @(Get-RecentLibraries)
  $has = $recent.Count -gt 0
  foreach ($c in $lblLibName, $lblLibInfo, $btnOpen2, $btnSwitch, $btnNewLib2) { $c.Visible = $has }
  foreach ($c in $lblNoLib, $btnNewLib, $btnOpenLib) { $c.Visible = -not $has }
  if (-not $has) { $Script:LibIncomplete = 0 }
  $btnList.Enabled = $has
  $Card2.Tag = if ($has) { '' } else { 'accent' }; $Card2.Invalidate()
  if ($has) {
    $lblLibName.Text = Get-LibraryName $recent[0]
    $info = @()
    try {
      $rows = ConvertFrom-Json (Invoke-Reader 'rsList' @((Read-TextFile $recent[0])))
      $n = @($rows).Count; if (-not $rows) { $n = 0 }; $Script:LibCount = $n
      # added with your yes but still incomplete: they also need your attention (approved 0.9.77)
      $Script:LibIncomplete = @(@($rows) | Where-Object { $_ -and [string]$_.missing }).Count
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
# Monitor PDFs No: their answers show No, greyed (what was chosen is kept, and comes back with Yes) (approved 0.9.77)
$Script:GridSync = $false
function Set-PdfAnswers {
  $on = $rbPdfWatchYes.Checked
  $Script:GridSync = $true
  try {
    if ($on) {
      if ($Settings.dlPdfMode -eq 'auto') { $rbPdfAuto.Checked = $true } else { $rbPdfReview.Checked = $true }
      if ($(if ($null -ne $Settings.keepDlPdf) { [bool]$Settings.keepDlPdf } else { [bool]$Settings.keepPdf })) { $rbKeepDlYes.Checked = $true } else { $rbKeepDlNo.Checked = $true }
    } else { $rbPdfAuto.Checked = $true; $rbKeepDlNo.Checked = $true }
  } finally { $Script:GridSync = $false }
  $pnlPdfReview.Enabled = $on; $pnlPdfKeep.Enabled = $on
}
$chkPdfWatch.Add_CheckedChanged({
  $Settings.pdfWatch = $chkPdfWatch.Checked; Save-Settings
  Add-Log $(if ($chkPdfWatch.Checked) { 'Downloaded PDFs of papers will be looked up too.' } else { 'Downloaded PDFs are left alone.' })
  Set-PdfAnswers
  Set-StatusBox $Script:Paused   # the status box says what is monitored
})
$chkKeepPdf.Add_CheckedChanged({ $Settings.keepPdf = $chkKeepPdf.Checked; Save-Settings })
$chkKeepDl.Add_CheckedChanged({ if ($Script:GridSync) { return }; $Settings.keepDlPdf = $chkKeepDl.Checked; Save-Settings })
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
    if ($Script:GridSync) { return }   # shown No only because Monitor is No: what was chosen is kept
    $Settings.($this.Tag.key) = $(if ($this.Checked) { 'auto' } else { 'review' }); Save-Settings
    Add-Log ($this.Tag.what + ': ' + $(if ($this.Checked) { 'added without asking' } else { 'reviewed before adding' }))
    Update-Status
  })
}

Set-PdfAnswers

function Set-Paused([bool]$p) {
  $Script:Paused = $p
  $btnPause.Text = if ($p) { 'Resume' } else { 'Pause' }
  $miPause.Text = $btnPause.Text
  Set-StatusBox $p
  if ($p) { Add-Log 'Paused. New downloads are left alone.' }
  else { Mark-ExistingAsSeen; Add-Log 'Monitoring again (files downloaded while paused are left alone).' }
  Update-Status
}
$btnPause.Add_Click({ Set-Paused (-not $Script:Paused) })
$miPause.Add_Click({ Set-Paused (-not $Script:Paused) })
Set-StatusBox $false

# ---------------------------------------------------------------- the library's references (search, delete)
function Show-LibraryList {
  $recent = @(Get-RecentLibraries)
  if (-not $recent.Count) { return }
  $path = $recent[0]
  $d = New-Object System.Windows.Forms.Form
  $d.Text = 'RefSmith - ' + (Get-LibraryName $path); $d.Font = $Font; $d.AutoScaleMode = 'None'
  $d.StartPosition = 'CenterParent'; $d.ClientSize = (Sz $Ui.listW $Ui.listH); $d.MinimumSize = (Sz ([int]($Ui.listW * 0.75)) ([int]($Ui.listH * 0.7)))
  $d.ShowInTaskbar = $false; $d.MinimizeBox = $false; $d.BackColor = $Page
  if ($Form.Icon) { $d.Icon = $Form.Icon }

  # navy band, then the commands, then the search, then the list with the Preview on its right
  $band = New-HeadBand $d (Get-LibraryName $path) '' ''   # (the count, "9 references", is on the right)
  $cnt = $band.right
  $bar = New-Bar $d $band.height
  $edit = New-BarItem 'Edit' 'edit'; Add-BarItem $bar $edit
  $attach = New-BarItem 'Attach PDF' 'attach'; Add-BarItem $bar $attach
  $openPdf = New-BarItem 'Open PDF' 'doc'; Add-BarItem $bar $openPdf
  $attachRec = New-BarItem 'Attach citation file' 'add'; Add-BarItem $bar $attachRec
  $openRec = New-BarItem 'Open citation file' 'page'; Add-BarItem $bar $openRec
  $del = New-BarItem 'Delete' 'delete' 'cmdDanger'; Add-BarItem $bar $del -Right
  foreach ($b in $del, $edit, $attach, $openPdf, $attachRec, $openRec) { $b.Enabled = $false }

  $top = [int]($bar.Bottom / $Scale) + $Ui.pad
  $sl = New-Label 'Search:' (Pt $Ui.margin ($top + [int](($Ui.fieldH - $Ui.textH) / 2))) $null; $d.Controls.Add($sl)
  $q = New-Object System.Windows.Forms.TextBox
  $q.Location = (Pt ($Ui.margin + [int]($sl.PreferredWidth / $Scale) + $Ui.small) $top); $q.Size = (Sz $Ui.searchW $Ui.fieldH)
  $d.Controls.Add($q)

  $sp = New-Object RefSmith.SplitList; $sp.SizeCursor = $SizeWECursor
  $spTop = $top + $Ui.fieldH + $Ui.inner
  $sp.Location = (Pt $Ui.margin $spTop); $sp.Size = (Sz ($Ui.listW - 2 * $Ui.margin) ($Ui.listH - $spTop - $Ui.inner - $Ui.footH)); $sp.Anchor = 'Top, Bottom, Left, Right'
  $sp.FixedPanel = 'Panel2'; $sp.SplitterWidth = [int]($Ui.splitW * $Scale); $sp.BackColor = $Page
  $d.Controls.Add($sp)
  $sp.Panel2MinSize = [int]($Ui.previewMinW * $Scale); $sp.SplitterDistance = $sp.Width - [int]($Ui.previewW * $Scale)

  $lv = New-Object RefSmith.SortList
  $lv.HeaderCursor = $HandCursor; $lv.HeaderTip = 'Click to sort; click again to reverse'
  Set-DoubleBuffered $lv        # its lines are drawn by RefSmith: drawn out of sight first, so scrolling does not smear
  $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.MultiSelect = $true; $lv.HideSelection = $false; $lv.Dock = 'Fill'
  foreach ($col in 'Year', 'First author', 'Title', 'Journal', 'PDF', 'Cite', 'Topics', 'Added', 'Required fields') { [void]$lv.Columns.Add($col, [int]($Ui.listCols[$col] * $Scale)) }
  $sp.Panel1.Controls.Add($lv)

  # the Preview: the clicked reference, laid out by rsPreview (refsmith-core.js), the same for every type.
  # Title, authors and journal line in one text box (bold title, italic journal); links, topics and files under it as
  # labels styled as links, with RefSmith's hand cursor (a text box's own links show Windows Forms' tiny hand).
  $pv = New-Object System.Windows.Forms.FlowLayoutPanel
  $pv.Dock = 'Fill'; $pv.FlowDirection = 'TopDown'; $pv.WrapContents = $false; $pv.AutoScroll = $true
  $pv.BackColor = [System.Drawing.Color]::White; $pv.Padding = New-Object System.Windows.Forms.Padding([int]($Ui.pad * $Scale))
  $pv.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
  $sp.Panel2.Controls.Add($pv)
  $pvHead = $CapsFont
  $pvTitle = $Bold
  $pvItalic = $Italic
  $pvLink = $Underline
  $pvWidth = { [Math]::Max([int]($Ui.dlgBtnW * $Scale), $pv.ClientSize.Width - $pv.Padding.Horizontal - [int](2 * $Ui.pad * $Scale)) }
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
  $preview = {
    $pv.SuspendLayout()
    foreach ($c in @($pv.Controls)) { $pv.Controls.Remove($c); $c.Dispose() }
    try {
      # its heading as a card's title: navy bold, the B4 line under it as wide as the word (approved 0.9.80)
      & $pvLine 'Preview' $SmallBold $Navy $null 0
      $mk = New-FadeLine ([System.Windows.Forms.TextRenderer]::MeasureText('Preview', $SmallBold).Width) 'b4'
      $mk.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, [int]($Ui.margin * $Scale)); $pv.Controls.Add($mk)
      $n = $lv.SelectedItems.Count
      if ($n -ne 1) { & $pvLine $(if ($n) { "$n references selected" } else { 'Click a reference to see it here.' }) $Font $Muted $null; return }
      $p = ConvertFrom-Json (Invoke-Reader 'rsPreview' @([string]$Script:ListText, [string]$lv.SelectedItems[0].Tag))
      if ($p.error) { & $pvLine ('Could not show it: ' + [string]$p.error) $Font $Muted $null; return }
      # title, authors, journal line: one text box, as tall as its text
      $rt = New-Object System.Windows.Forms.RichTextBox
      $rt.ReadOnly = $true; $rt.BorderStyle = 'None'; $rt.BackColor = [System.Drawing.Color]::White; $rt.ScrollBars = 'None'
      $rt.DetectUrls = $false; $rt.TabStop = $false; $rt.WordWrap = $true; $rt.Cursor = [System.Windows.Forms.Cursors]::Arrow
      $rt.Width = & $pvWidth; $rt.Height = [int]($Ui.textH * $Scale); $rt.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, [int]($Ui.inner * $Scale))
      $rt.Add_ContentsResized({ param($s, $e) $s.Height = $e.NewRectangle.Height + [int]($Ui.small * $Scale) })
      # in its place and made first: fonts set on a text box Windows has not made yet were lost (the title showed plain)
      $pv.Controls.Add($rt); $rt.CreateControl()
      $put = { param([string]$text, $font) $at = $rt.TextLength; $rt.AppendText($text); $rt.Select($at, $text.Length); $rt.SelectionFont = $font; $rt.SelectionColor = $Ink }
      & $put ([string]$p.title) $pvTitle
      if ($p.who) { & $put ("`n`n" + [string]$p.who) $Font }
      if ($p.container -or $p.rest) {
        & $put "`n`n" $Font
        if ($p.container) { & $put ([string]$p.container) $pvItalic; if ($p.rest) { & $put ' ' $Font } }
        & $put ([string]$p.rest) $Font
      }
      $rt.Select(0, 0)
      $links = @($p.links | Where-Object { $_ })
      for ($i = 0; $i -lt $links.Count; $i++) {
        $l = $links[$i]; $last = ($i -eq $links.Count - 1)
        if ($l.url -and [string]$l.url -ne [string]$l.label) {
          & $pvLine ([string]$l.label) $Font $Ink $null 0
          & $pvLine ([string]$l.url) $pvLink $LinkBlue ([string]$l.url) $(if ($last) { $Ui.pad } else { $Ui.small })
        } elseif ($l.url) { & $pvLine ([string]$l.label) $pvLink $LinkBlue ([string]$l.url) $(if ($last) { $Ui.pad } else { $Ui.small }) }
        else { & $pvLine ([string]$l.label) $Font $Ink $null $(if ($last) { $Ui.pad } else { $Ui.small }) }
      }
      $tops = @($p.topics | Where-Object { $_ })
      if ($tops.Count) { & $pvLine 'TOPICS' $pvHead $Muted $null $Ui.hair; & $pvLine ($tops -join ', ') $Font $Ink $null $Ui.pad }
      if ($p.pdf -or $p.rec) {
        & $pvLine 'FILES' $pvHead $Muted $null $Ui.hair
        if ($p.pdf) { & $pvLine 'Open PDF' $pvLink $LinkBlue $doOpen $Ui.hair }
        if ($p.rec) { & $pvLine 'Open citation file' $pvLink $LinkBlue $doOpenRec $Ui.hair }
      }
    } finally {
      # the last line: $Ui.pad under it (Windows does not count the panel's own padding when it works out how far it
      # scrolls, so without this the last line ends under the panel's edge)
      if ($pv.Controls.Count) { $lc = $pv.Controls[$pv.Controls.Count - 1]; $lc.Margin = New-Object System.Windows.Forms.Padding($lc.Margin.Left, $lc.Margin.Top, $lc.Margin.Right, [int]($Ui.pad * $Scale)) }
      $pv.ResumeLayout()
    }
  }
  $pv.Add_SizeChanged({ & $preview })

  $lfoot = New-Footer $d -AnchorBottom
  $close = New-FootBtn 'Close'; $close.DialogResult = 'Cancel'; $d.CancelButton = $close; Set-FootButtons $lfoot @($close)

  # sorting: click a heading to sort by it, click it again to reverse; opens newest added first
  $Script:ListRows = @(); $Script:ListText = ''; $Script:ListSortBy = 7; $Script:ListSortDesc = $true
  $sortKeys = @('year', 'author', 'title', 'journal', 'pdf', 'rec', 'folders', 'added', 'req')
  $load = {
    $Script:ListRows = @(); $Script:ListText = [string](Read-TextFile $path)
    try { $rows = ConvertFrom-Json (Invoke-Reader 'rsList' @($Script:ListText)); if ($rows) { $Script:ListRows = @($rows) } } catch { }   # not piped: piping keeps the whole list as one item
    # Required fields: Present or Missing (the same check as the gate's, worked out by the reader for each row)
    foreach ($r in $Script:ListRows) { $r | Add-Member -NotePropertyName req -NotePropertyValue $(if ([string]$r.missing) { 'Missing' } else { 'Present' }) -Force }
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
      [void]$it.SubItems.Add([string]$r.req)
      $it.Tag = [string]$r.id; $it.ToolTipText = (@([string]$r.pdf, [string]$r.rec, $(if ([string]$r.missing) { 'Missing: ' + [string]$r.missing } else { '' })) | Where-Object { $_ }) -join '   '
      [void]$lv.Items.Add($it); $shown++
    }
    $lv.EndUpdate()
    $lv.SetSortArrow($Script:ListSortBy, $Script:ListSortDesc)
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
  $d.Add_Shown({ $q.Focus(); $lv.SetSortArrow($Script:ListSortBy, $Script:ListSortDesc) })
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
# THE GATE'S WRITER for a changed reference (Edit): only after the required-fields question was answered (the form asks)
function Update-LibraryRecord([string]$lib, [string]$id, [string]$fieldsJson) {
  $r = ConvertFrom-Json (Invoke-Reader 'rsUpdateItem' @([string](Read-TextFile $lib), [string]$id, $fieldsJson))
  if ($r.error) { throw [string]$r.error }
  Write-Library $lib ([string]$r.library)
  Add-Log ('Edited in "' + (Get-LibraryName $lib) + '": ' + [string]$r.label)
  [void](Clear-WaitingInLibrary $lib)
}
# Adds references (a JSON list) to the library; returns the reader's answer (added, already, ids).
# Low level: called only by the gate (Submit-References for merges, and the gate's writer Complete-PdfFinding).
function Add-ToLibrary([string]$lib, [string]$itemsJson) {
  $r = ConvertFrom-Json (Invoke-Reader 'rsAdd' @((Read-TextFile $lib), $itemsJson))
  Write-Library $lib ([string]$r.library)
  $libName = Get-LibraryName $lib
  foreach ($x in @($r.labelsAdded)) { if ($x) { Add-Log ('Added to "' + $libName + '": ' + $x) } }
  foreach ($x in @($r.labelsAlready)) { if ($x) { Add-Log ('Already in "' + $libName + '", not added again: ' + $x) } }
  # each reference's own record from a citation file: kept now that the reference is in (unless it has one already)
  foreach ($x in @(Get-JsonList (Invoke-Reader 'rsRecordTexts' @($itemsJson)))) {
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
  return @{ whole = $true; items = @(Get-JsonList (Invoke-Reader 'rsParsedCandidates' @()) | Where-Object { $_.itemJson } | ForEach-Object { [string]$_.itemJson }) }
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
# The types of reference and their fields: ONE shared list (parsers.js refTypes), the same as the Word panel's and the
# Mac collector's. Read once from the reader, when a form first needs it.
$Script:RefTypes = $null
function Get-RefTypes {
  if (-not $Script:RefTypes) { $Script:RefTypes = @(Get-JsonList (Invoke-Reader 'rsRefTypes' @())) }
  return $Script:RefTypes
}
function Get-RefType([string]$type) { $all = Get-RefTypes; $t = @($all | Where-Object { $_.type -eq $type })[0]; if ($t) { return $t }; return $all[$all.Count - 1] }
function Test-RefType([string]$type) { return [bool](@(Get-RefTypes | Where-Object { $_.type -eq $type }).Count) }

# Shows the form for one type; adds the reference. Returns its id, or $null if cancelled.
# Editing (0.9.40): with -EditId the form opens filled with that reference of the library and Save changes it there
# (returns $true); with -EditItemJson it opens filled with a possible paper for a PDF and Save gives back the edited
# paper ({itemJson, label}) without touching the library. Only the fields whose text is changed are changed.
# -ReviewItemJson: "Review before adding" for one reference: the form shows it (edit it, choose the library);
# Add sends it in (an empty must field asks first), Don't add leaves it out. -SourceText says where it came from.
function Show-HandForm([string]$type, $prefill, $owner, [string]$EditId = '', [string]$EditItemJson = '', [string]$ReviewItemJson = '', [string]$SourceText = '', [string]$SourceLabel = '', [string[]]$Topics = @()) {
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
    $rt = Get-RefType $type; $formType = $rt.type                       # (a type the list does not have: Other's fields)
    $specs = @($rt.fields); $boxes = [ordered]@{}
    if ($EditId) { $specs += [pscustomobject]@{ key = 'topics'; label = 'Topics'; hint = 'One per line'; lines = 2 } }   # a reference of the library: its topics too
    $multi = @($specs | Where-Object { [int]$_.lines -gt 2 -or $_.key -eq 'author' -or $_.key -eq 'editor' -or $_.key -eq 'topics' } | ForEach-Object { [string]$_.key })
    # the must fields of this type: a * by the label, and an amber edge round an empty must box
    $musts = @(Get-JsonList (Invoke-Reader 'rsMustFields' @([string]$formType)))
    $mustKeys = @{}; foreach ($m in $musts) { foreach ($k in @($m.keys)) { $mustKeys[[string]$k] = $true } }
    $edges = @{}
    # Grouped: What, Who, Where published, Identifiers (then Topics, and Library when reviewing). Hints show inside the
    # boxes while they are empty. The strip under the band says which required fields are empty (approved M2); Add or
    # Save with any empty asks first (Confirm-Missing). The window is $Ui.formH high (less on a small screen): the fields scroll, the band, the
    # strip and the footer stay. It opens scrolled to the first empty must box, with the cursor in it.
    $groupOrder = @('What', 'Who', 'Where published', 'Identifiers', 'Topics')
    $groupOf = { param($k) switch ($k) { 'title' { 'What' } { $_ -in 'author', 'editor' } { 'Who' } { $_ -in 'DOI', 'PMID', 'ISBN', 'URL', 'accessed' } { 'Identifiers' } 'topics' { 'Topics' } default { 'Where published' } } }
    $title = if ($reviewing) { 'RefSmith - add this to a citation library?' } elseif ($editing) { 'RefSmith - edit reference' } else { 'RefSmith - add ' + ([string]$rt.label).ToLower() }
    $bandTitle = if ($reviewing) { 'Add this to a citation library?' } elseif ($editing) { 'Edit reference' } else { 'Add ' + ([string]$rt.label).ToLower() }
    # the height: $Ui.formH, or what the screen leaves (its working area less the window's title bar and edges)
    $wa = [System.Windows.Forms.Screen]::FromControl($owner).WorkingArea
    $frame = [System.Windows.Forms.SystemInformation]::CaptionHeight + 2 * [System.Windows.Forms.SystemInformation]::FixedFrameBorderSize.Height
    $formH = [Math]::Min($Ui.formH, [int](($wa.Height - $frame) / $Scale))
    $d = New-Dialog $title $Ui.formW $formH
    $sbW = [int]([System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth / $Scale)
    $fx = $Ui.margin + $Ui.formLabelW                     # where the boxes start
    $fw = $Ui.formW - $fx - $Ui.margin - $sbW            # how wide they are (room for the scroll bar)
    $d.BackColor = [System.Drawing.Color]::White
    $band = New-HeadBand $d $bandTitle '' $(if ($formType -ne $type -and $editing) { 'type: ' + $type } else { '' })
    # the strip: pale amber with a warning icon while must fields are empty; quiet once they are filled
    $strip = New-Object System.Windows.Forms.Panel; $strip.Location = (Pt 0 $band.height); $strip.Size = (Sz $Ui.formW $Ui.noteH)
    $strip.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($s.Tag, [single]$Px); $e.Graphics.DrawLine($pen, 0, $s.Height - $Px, $s.Width, $s.Height - $Px); $pen.Dispose() })
    $noteIcon = New-Label '' (Pt $Ui.margin 0) (Sz $Ui.iconW $Ui.noteH); $noteIcon.TextAlign = 'MiddleLeft'
    if ($IconFont) { $noteIcon.Font = $IconFont; $noteIcon.Text = [string][char]0xE7BA }
    $noteX = $(if ($IconFont) { $Ui.margin + $Ui.iconW + $Ui.small } else { $Ui.margin })
    $mustNote = New-Label '' (Pt $noteX 0) (Sz ($Ui.formW - $noteX - $Ui.margin) $Ui.noteH); $mustNote.TextAlign = 'MiddleLeft'; $mustNote.AutoEllipsis = $true; $mustNote.Font = $SemiBold
    $strip.Controls.Add($noteIcon); $strip.Controls.Add($mustNote); $d.Controls.Add($strip)
    $setNote = { param([string]$text, [bool]$warn)
      $mustNote.Text = $text; $noteIcon.Visible = $warn -and [bool]$IconFont
      # (by the warning itself: before the window is on screen Windows answers "not visible", and the icon covered a letter)
      $mustNote.Left = [int]($(if ($warn -and $IconFont) { $noteX } else { $Ui.margin }) * $Scale)
      if ($warn) { $strip.BackColor = $WarnBg; $strip.Tag = $WarnLine; $mustNote.ForeColor = $WarnDark; $noteIcon.ForeColor = $WarnText }
      else { $strip.BackColor = $SoftBg; $strip.Tag = $Line; $mustNote.ForeColor = $Muted }
      $strip.Invalidate()
    }.GetNewClosure()
    # the fields: in a panel that scrolls, between the strip and the footer
    $bodyTop = $band.height + $Ui.noteH
    $body = New-Object System.Windows.Forms.Panel; $body.Location = (Pt 0 $bodyTop); $body.Size = (Sz $Ui.formW ($formH - $bodyTop - $Ui.footH))
    $body.BackColor = [System.Drawing.Color]::White; $body.AutoScroll = $true; $body.AutoScrollMargin = (Sz 0 $Ui.pad)
    $d.Controls.Add($body)
    $y = 0
    $addGroup = { param([string]$name)
      $g = New-Label $name.ToUpper() (Pt $Ui.margin ($y + $Ui.inner)) $null; $g.Font = $CapsFont; $g.ForeColor = $Muted; $body.Controls.Add($g)
      $script:formY = $y + $Ui.inner + $Ui.textH + $Ui.small
    }
    $typeBox = $null
    foreach ($grp in $groupOrder) {
      $inGroup = @($specs | Where-Object { (& $groupOf ([string]$_.key)) -eq $grp })
      if (-not $inGroup.Count -and -not ($grp -eq 'What' -and $editing)) { continue }
      & $addGroup $grp; $y = $script:formY
      if ($grp -eq 'What' -and $editing) {
        $body.Controls.Add((New-Label 'Type' (Pt $Ui.margin ($y + [int](($Ui.fieldH - $Ui.textH) / 2))) $null))
        $typeBox = New-Object System.Windows.Forms.ComboBox; $typeBox.DropDownStyle = 'DropDownList'; $typeBox.Location = (Pt $fx $y); $typeBox.Width = [int]($Ui.typeBoxW * $Scale)
        $keys = @(Get-RefTypes | ForEach-Object { [string]$_.type })
        foreach ($tt in Get-RefTypes) { [void]$typeBox.Items.Add([string]$tt.label) }
        if (Test-RefType $type) { $typeBox.SelectedIndex = [array]::IndexOf($keys, $type) }
        else { [void]$typeBox.Items.Add($type); $typeBox.SelectedIndex = $typeBox.Items.Count - 1 }   # its own type, shown as it is
        $body.Controls.Add($typeBox)
        $y += $Ui.fieldH + $Ui.inner
      }
      foreach ($sp in $inGroup) {
        $key = [string]$sp.key; $lab = [string]$sp.label
        $l = New-Label $lab (Pt $Ui.margin ($y + [int](($Ui.fieldH - $Ui.textH) / 2))) $null; $body.Controls.Add($l)
        if ($mustKeys.ContainsKey($key)) {
          $star = New-Label '*' (New-Object System.Drawing.Point(($l.Left + $l.PreferredWidth), $l.Top)) $null; $star.ForeColor = $WarnText; $star.Font = $SemiBold; $body.Controls.Add($star)
        }
        $t = New-Object System.Windows.Forms.TextBox
        $t.Location = (Pt $fx $y); $t.Width = [int]($fw * $Scale)
        if ($multi -contains $key) { $t.Multiline = $true; $t.Height = [int]($Ui.multiH * $Scale); $t.ScrollBars = 'Vertical' }
        if ($key -eq 'accessed' -and -not $editing) { $t.Text = (Get-Date).ToString('yyyy-MM-dd') }
        if ($prefill.ContainsKey($key) -and $prefill[$key]) { $t.Text = [string]$prefill[$key] }
        if ($sp.hint) { Add-BoxHint $t ([string]$sp.hint) }
        $body.Controls.Add($t); $boxes[$key] = $t
        if ($mustKeys.ContainsKey($key)) {
          # the edge: an amber panel just behind the box (added after it, so it sits under it)
          $edge = New-Object System.Windows.Forms.Panel; $edge.BackColor = $WarnText; $edge.Visible = $false
          $edge.Location = New-Object System.Drawing.Point(($t.Left - [int]($Ui.edge * $Scale)), ($t.Top - [int]($Ui.edge * $Scale)))
          $edge.Size = New-Object System.Drawing.Size(($t.Width + [int](2 * $Ui.edge * $Scale)), ($t.Height + [int](2 * $Ui.edge * $Scale)))
          $body.Controls.Add($edge); $edges[$key] = $edge
        }
        $y += $(if ($multi -contains $key) { $Ui.multiH } else { $Ui.fieldH }) + $Ui.inner
      }
    }
    # Required fields: Present / Missing, set by the check, greyed (it cannot be changed by hand)
    & $addGroup 'Required fields'; $y = $script:formY
    $rqPresent = New-Object System.Windows.Forms.RadioButton; $rqPresent.Text = 'Present'; $rqPresent.AutoSize = $true; $rqPresent.Enabled = $false; $rqPresent.AutoCheck = $false
    $rqMissing = New-Object System.Windows.Forms.RadioButton; $rqMissing.Text = 'Missing'; $rqMissing.AutoSize = $true; $rqMissing.Enabled = $false; $rqMissing.AutoCheck = $false
    $rqPresent.Location = (Pt $fx $y); $body.Controls.Add($rqPresent)
    $rqMissing.Location = (Pt ($fx + [int]($rqPresent.PreferredSize.Width / $Scale) + 2 * $Ui.gap) $y); $body.Controls.Add($rqMissing)
    $y += $Ui.lineH + $Ui.inner
    $libBox = $null
    if ($reviewing) {
      # the library in use, as plain text (it is changed only on the Library tab; approved 0.9.79), where it came from,
      # and for a citation file how to put it in another library
      & $addGroup 'Library'; $y = $script:formY
      $body.Controls.Add((New-Label 'Library' (Pt $Ui.margin $y) $null))
      $libLbl = New-Label (Get-LibraryName $lib) (Pt $fx $y) (Sz $fw $Ui.textH); $libLbl.Font = $Bold; $body.Controls.Add($libLbl)
      $y += $Ui.textH + $Ui.small
      $src = New-Label ('From: ' + $SourceText) (Pt $fx $y) (Sz $fw $Ui.textH); $src.ForeColor = $Muted; $body.Controls.Add($src)
      $y += $Ui.textH
      if ($SourceText -like 'Citation file*') {
        $q1 = [string][char]0x2018; $q2 = [string][char]0x2019
        $nt = 'Wrong library? Click ' + $q1 + "Don't add" + $q2 + '. Then switch library using ' + $q1 + 'Library' + $q2 + ' tab in RefSmith Collector App, and drop this citation file onto Add references.'
        $nh = [System.Windows.Forms.TextRenderer]::MeasureText($nt, $Small, (New-Object System.Drawing.Size([int]($fw * $Scale), 0)), [System.Windows.Forms.TextFormatFlags]'WordBreak').Height
        $note = New-Label $nt (Pt $fx ($y + $Ui.small)) $null; $note.AutoSize = $false; $note.Size = New-Object System.Drawing.Size([int]($fw * $Scale), $nh)
        $note.Font = $Small; $note.ForeColor = $Muted; $note.UseMnemonic = $false; $body.Controls.Add($note)
        $y += $Ui.small + [int][Math]::Ceiling($nh / $Scale)
      }
      $y += $Ui.inner
    }
    # the footer: the buttons
    $foot = New-Footer $d ($formH - $Ui.footH)
    $adding = -not $editing -or $reviewing
    $okText = if ($reviewing) { 'Add' } elseif ($editing) { 'Save' } else { 'Add' }
    $ok = New-Btn $okText (Pt 0 0) $Ui.dlgBtnW 'primary'
    $no = New-FootBtn $(if ($reviewing) { "Don't add" } else { 'Cancel' }); $no.DialogResult = 'Cancel'
    Set-FootButtons $foot @($ok, $no); $d.CancelButton = $no
    # an empty must box gets its edge (for "Authors or Editors": both, until one is filled); the footer says which
    $showEdges = {
      $empty = @()
      foreach ($m in $musts) {
        $ks = @(@($m.keys) | ForEach-Object { [string]$_ } | Where-Object { $boxes.Contains($_) })
        $isEmpty = $ks.Count -and -not @($ks | Where-Object { $boxes[$_].Text.Trim() }).Count
        foreach ($k in $ks) {
          if (-not $edges.ContainsKey($k)) { continue }
          # placed from where its box is now: Windows does not move a hidden edge when the fields scroll
          if ($isEmpty) { $bx = $boxes[$k]; $ew = [int]($Ui.edge * $Scale); $edges[$k].Bounds = New-Object System.Drawing.Rectangle(($bx.Left - $ew), ($bx.Top - $ew), ($bx.Width + 2 * $ew), ($bx.Height + 2 * $ew)) }
          $edges[$k].Visible = $isEmpty
        }
        if ($isEmpty) { $empty += [string]$m.label }
      }
      if ($empty.Count) { & $setNote ($(if ($empty.Count -eq 1) { '1 required field empty: ' } else { "$($empty.Count) required fields empty: " }) + ($empty -join ', ')) $true }
      else { & $setNote 'All required fields (*) are filled.' $false }
      # the status, as the gate would set it (shown, not changed by hand)
      $rqPresent.Checked = -not $empty.Count; $rqMissing.Checked = [bool]$empty.Count
    }.GetNewClosure()
    foreach ($k in @($boxes.Keys)) { $boxes[$k].Add_TextChanged($showEdges) }
    & $showEdges
    $Script:HandRetype = $null
    if ($typeBox) {
      # another type: the form is shown again with that type's fields; what was typed is kept
      $typeBox.Add_SelectionChangeCommitted({
        $keys = @(Get-RefTypes | ForEach-Object { [string]$_.type }); $i = $typeBox.SelectedIndex
        if ($i -ge 0 -and $i -lt $keys.Count -and $keys[$i] -ne $type) {
          foreach ($k in $boxes.Keys) { $prefill[$k] = $boxes[$k].Text }
          $Script:HandRetype = $keys[$i]; $d.DialogResult = 'Retry'; $d.Close()
        }
      })
    }
    $ok.Add_Click({
      if (-not $boxes['title'].Text.Trim()) { [void](Show-Message @($d, 'A title is needed.', $AppName)); return }
      $fields = [ordered]@{ type = $(if ($editing -and -not (Test-RefType $type)) { $keepType } else { $type }) }
      foreach ($k in $boxes.Keys) { $fields[$k] = $boxes[$k].Text }
      $fieldsJson = [string](ConvertTo-Json -InputObject $fields -Compress)
      try {
        if ($EditId) {
          # a reference of the library, changed: required fields emptied ask first (the one warning); then the gate saves it
          $arr = [string](Invoke-Reader 'rsMakeItem' @($fieldsJson)); $probe = $arr.Substring(1, $arr.Length - 2)
          $rq = Get-RequiredStatus $probe
          if ($rq.status -eq 'Missing' -and -not (Confirm-Missing $d $rq.missing 1 'Save')) { return }
          Update-LibraryRecord $lib $EditId $fieldsJson
          $Script:HandEdit = $true
        } elseif ($reviewing) {
          # the reference as corrected here; required fields missing ask first (the one warning); then the gate adds it,
          # told that you said yes, to the library in use
          $r = ConvertFrom-Json (Invoke-Reader 'rsEditItem' @([string]$ReviewItemJson, $fieldsJson))
          if ($r.error) { throw [string]$r.error }
          $rq = Get-RequiredStatus ([string]$r.itemJson)
          if ($rq.status -eq 'Missing' -and -not (Confirm-Missing $d $rq.missing)) { return }
          [void](Submit-References @([string]$r.itemJson) $lib $SourceText $true 'auto' 'manual' $SourceLabel -Topics $Topics)
          $Script:HandEdit = 'added'
        } elseif ($EditItemJson) {
          $r = ConvertFrom-Json (Invoke-Reader 'rsEditItem' @([string]$EditItemJson, $fieldsJson))
          if ($r.error) { throw [string]$r.error }
          $Script:HandEdit = [pscustomobject]@{ itemJson = [string]$r.itemJson; label = [string]$r.label }
        } else {
          $arr = [string](Invoke-Reader 'rsMakeItem' @($fieldsJson)); $one = $arr.Substring(1, $arr.Length - 2)   # "[item]" -> item
          $rq = Get-RequiredStatus $one
          if ($rq.status -eq 'Missing' -and -not (Confirm-Missing $d $rq.missing)) { return }
          # to the gate, told that you said yes (when you were asked)
          $res = Submit-References @($one) $lib 'Typed in' $true
          $Script:HandId = [string]@($res.ids)[0]
        }
        $d.DialogResult = 'OK'; $d.Close()
      } catch { [void](Show-Message @($d, ($(if ($editing) { 'Could not save it: ' } else { 'Could not add it: ' }) + $_.Exception.Message), $AppName)) }
    })
    # a drop-down that is closed: the wheel scrolls the form, so a turn of the wheel never changes the type or library
    foreach ($cb in @($typeBox, $libBox)) {
      if ($cb) { $cb.Add_MouseWheel({ param($s, $e) if (-not $s.DroppedDown) { $e.Handled = $true; $v = $body.VerticalScroll; $body.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, $v.Value - $e.Delta)) } }.GetNewClosure()) }
    }
    # opens scrolled to the first empty must box, with the cursor in it (the title box when all are filled)
    $d.Add_Shown({
      $first = $null
      foreach ($k in @($boxes.Keys)) { if ($mustKeys.ContainsKey($k) -and $edges.ContainsKey($k) -and $edges[$k].Visible) { $first = $boxes[$k]; break } }
      if (-not $first) { $first = $boxes['title'] }
      $body.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, $first.Top - [int](($Ui.textH + 2 * $Ui.inner) * $Scale)))
      $first.Focus()
    }.GetNewClosure())
    if ($owner -ne $Form) { $d.TopMost = $true }
    else { Show-Main }   # a window of the main window is hidden while it is minimized: RefSmith comes back first, so the form is seen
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
# -Topics: folder names to add to these references as topics (citation files from folders, approved 0.9.82): to those
# already in the library when they are merged, and to the new ones when they go in (kept while they wait)
function Submit-References($items, [string]$lib, [string]$source, [bool]$accept = $false, [string]$how = 'auto', [string]$mode = 'manual', [string]$label = '', [string[]]$Topics = @()) {
  $items = @($items | Where-Object { $_ }); $Topics = @($Topics | Where-Object { $_ })
  $out = @{ ids = @(); added = 0; already = 0; waiting = 0 }
  if (-not $items.Count) { return $out }
  $libName = Get-LibraryName $lib
  $exist = @(Get-JsonList (Invoke-Reader 'rsExisting' @([string](Read-TextFile $lib), ('[' + ($items -join ',') + ']'))))
  $merge = @(); $new = @()
  for ($i = 0; $i -lt $items.Count; $i++) {
    $j = [string]$items[$i]
    if ($exist[$i]) { $merge += $j; continue }
    $p = Complete-FromPubMed $j
    if ($p) { if ($p.itemJson) { $j = [string]$p.itemJson }; Add-Log ([string](Invoke-Reader 'rsLabel' @($j)) + ': ' + [string]$p.note) }
    $new += $j
  }
  # already in the library: merged (it only gains its empty fields), not added again
  if ($merge.Count) {
    $r = Add-ToLibrary $lib ('[' + ($merge -join ',') + ']')
    $out.ids = @($r.ids); $out.already = [int]$r.already
    if ($Topics.Count) { foreach ($mid in @($r.ids)) { try { Add-FoldersToReference $lib ([string]$mid) $Topics } catch { Add-Log ('Could not add the topics (folder names) to a reference already in "' + $libName + '": ' + $_.Exception.Message) } } }
    if (-not $new.Count) { Show-Notice 'RefSmith' ('Already in "' + $libName + '": ' + (Get-Plural $out.already 'reference') + ', not added again') }
    else { Add-Log ('Already in "' + $libName + '": ' + (Get-Plural $out.already 'reference') + ' (only empty fields filled)') }
    [void](Clear-WaitingInLibrary $lib)
  }
  Fill-LibraryBox
  if (-not $new.Count) { return $out }
  # each new reference is a record with the gate's verdict
  $found = @($new | ForEach-Object { New-RefFinding $_ $source $mode $label })
  if ($Topics.Count) { foreach ($f in $found) { $f.topics = @($Topics) } }   # added when it goes in (kept in To check while it waits)
  if ($accept) {
    # the person has already said yes (in a form): written by the gate's writer, without asking again
    foreach ($f in $found) { Set-Accepted $f }
    $res = Add-Findings $found $found $lib $false $(if ($Script:Review) { $Script:Review.dialog } else { $Form })
    $out.ids = @($out.ids) + @(@($res.added) | ForEach-Object { [string]$_.id }); $out.added = @($res.added).Count
    Fill-LibraryBox
    return $out
  }
  # one reference to look at: its card (form). With "Review before adding" always; with "Add without asking" when its
  # required fields are missing (it pops up saying so; you can edit it, then Add asks to confirm)
  if ($found.Count -eq 1 -and -not $Script:Review -and ($how -eq 'review' -or $found[0].status -eq 'attention')) {
    # "Don't add" means not added, complete or not: nothing is kept (approved 0.9.79); the form logs "Not added"
    [void](Show-HandForm '' $null $Form -ReviewItemJson ([string]$found[0].itemJson) -SourceText $source -SourceLabel ([string]$found[0].sourceLabel) -Topics $Topics)
    $out.waiting = @(Get-ToCheck $lib).Count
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
function New-RefFinding([string]$itemJson, [string]$source, [string]$mode = 'manual', [string]$label = '') {
  $f = [pscustomobject]@{ path = $null; name = $source; hash = 'ref:' + [guid]::NewGuid().ToString('N'); action = 'add'; id = ''
    itemJson = $itemJson; label = [string](Invoke-Reader 'rsLabel' @($itemJson)); candidates = @(); clues = $null; cluesJson = '{}'
    note = ''; folders = @(); topics = @(); waiting = ''; supp = $false; paperPdf = $true; tried = @()
    sourceLabel = $(if ($label) { $label } else { Get-RefSourceLabel $source $mode $itemJson }) }
  Set-Verdict $f
  return $f
}

# ---------------------------------------------------------------- add by PMID or DOI
function Show-AddById {
  $lib = Need-Library $Form; if (-not $lib) { return }
  $d = New-Dialog 'RefSmith - add by PMID or DOI' $Ui.addIdW 200
  $d.BackColor = [System.Drawing.Color]::White
  $band = New-HeadBand $d 'Add by PMID or DOI' '' ''
  $y = $band.height + $Ui.margin
  $d.Controls.Add((New-Label 'PubMed IDs (PMID) or DOIs, separated by spaces or new lines:' (Pt $Ui.margin $y) $null))
  $y += $Ui.textH + $Ui.small
  $t = New-Object System.Windows.Forms.TextBox
  $t.Multiline = $true; $t.Location = (Pt $Ui.margin $y); $t.Size = (Sz ($Ui.addIdW - 2 * $Ui.margin) $Ui.textBoxH); $t.ScrollBars = 'Vertical'
  $d.Controls.Add($t)
  $y += $Ui.textBoxH + $Ui.margin
  $d.ClientSize = (Sz $Ui.addIdW ($y + $Ui.footH))
  $foot = New-Footer $d
  $no = New-FootBtn 'Cancel'; $no.DialogResult = 'Cancel'
  $ok = New-FootBtn 'Fetch and add' 'primary'; $ok.DialogResult = 'OK'
  Set-FootButtons $foot @($no, $ok); $d.CancelButton = $no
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
          foreach ($c in @(Get-JsonList (Invoke-Reader 'rsParsedCandidates' @()))) { if ($c.itemJson) { $items += [string]$c.itemJson } }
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
  $Script:AddByIdDois = @{}; foreach ($dx in $dois) { $Script:AddByIdDois[([string]$dx).ToLower()] = $true }   # so each one's SOURCE says DOI or PMID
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
$Script:PdfFromFolder = @{}   # PDFs found in a folder that was chosen or dropped (their source: "PDF · from a folder")
$Dot = ' ' + [char]0x00B7 + ' '
# Where a reference came from, as its SOURCE label says (approved 0.9.77)
function Get-PdfSourceLabel([string]$path, [string]$mode) {
  if ($mode -eq 'watch') { return 'PDF' + $Dot + 'auto (Downloads)' }
  if ($Script:PdfFromFolder.ContainsKey($path)) { return 'PDF' + $Dot + 'from a folder' }
  return 'PDF' + $Dot + 'added by you'
}
function Get-RefSourceLabel([string]$source, [string]$mode, [string]$itemJson) {
  if ($source -like 'Citation file*') { return 'Citation file' + $Dot + $(if ($mode -eq 'watch') { 'auto (Downloads)' } else { 'added by you' }) }
  if ($source -eq 'Typed in') { return 'Typed by hand' }
  if ($source -eq 'PMID / DOI') {
    $doi = ''; try { $doi = ([string](ConvertFrom-Json $itemJson).DOI).ToLower() } catch { }
    if ($doi -and $Script:AddByIdDois -and $Script:AddByIdDois.ContainsKey($doi)) { return 'DOI' } else { return 'PMID' }
  }
  return $source
}
function Get-RowSource($f) { if ($f.PSObject.Properties['sourceLabel']) { return [string]$f.sourceLabel } else { return '' } }
# The files to add from what was chosen or dropped (0.9.82: one walker for PDFs and citation files): a folder is searched
# with its subfolders for the kinds of file given (by ending), each file found keeping its folders (below the one
# chosen); a file given itself counts when it has one of those endings. -> paths
function Get-FilePaths($items, [string[]]$exts) {
  $out = New-Object System.Collections.Generic.List[string]
  foreach ($p in @($items)) {
    if (-not $p) { continue }
    if (Test-Path -LiteralPath $p -PathType Container) {
      $root = (Get-Item -LiteralPath $p).FullName.TrimEnd('\', '/')
      foreach ($f in @(Get-ChildItem -LiteralPath $p -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $exts -contains $_.Extension.ToLower() })) {
        $out.Add($f.FullName); $Script:PdfFromFolder[$f.FullName] = $true
        $sub = $f.DirectoryName.Substring([Math]::Min($root.Length, $f.DirectoryName.Length)).Trim('\', '/')
        $Script:PdfSubfolders[$f.FullName] = @($sub -split '[\\/]' | Where-Object { $_ })
      }
    } elseif ($exts -contains ([IO.Path]::GetExtension([string]$p)).ToLower()) { $out.Add([string]$p) }
  }
  return ,$out.ToArray()
}
# Is this a citation file? (approved 0.9.82, the one check for every way a file comes in) .nbib, .ris, .bib and .enw are;
# a .txt or .xml only when its start shows a citation format: PubMed / MEDLINE (PMID-), RIS (TY  -), BibTeX (@article{...),
# EndNote tagged (%0); for .xml an EndNote export (<records>). Only the start of the file is read.
function Test-CitationFile([string]$path) {
  $ext = ([IO.Path]::GetExtension($path)).ToLower()
  if (@('.nbib', '.ris', '.bib', '.enw') -contains $ext) { return $true }
  if (@('.txt', '.xml') -notcontains $ext) { return $false }
  $head = ''
  try {
    $fs = [IO.File]::OpenRead($path)
    try { $buf = New-Object byte[] 4096; $n = $fs.Read($buf, 0, $buf.Length); $head = [Text.Encoding]::UTF8.GetString($buf, 0, $n) } finally { $fs.Dispose() }
  } catch { Add-Log ('Could not read ' + (Split-Path -Leaf $path) + ': ' + $_.Exception.Message); return $false }
  if ($ext -eq '.xml') { return [bool]($head -match '<records[\s>]') }
  return [bool](($head -match '(?m)^\s*PMID-\s') -or ($head -match '(?m)^TY  - ') -or ($head -match '(?m)^\s*@[A-Za-z]+\s*[\{\(]') -or ($head -match '(?m)^%0 '))
}
# Files that are not citation files (approved 0.9.82): one activity line for each kind ("4 text files (.txt) were not
# citation files", "1 XML file (.xml) was not a citation file"); for files you dropped or chose ($box) also one message:
# "Skipped 5 files", "They are not citation files:", "4 text files (.txt), 1 XML file (.xml)"
function Report-Skipped($paths, [bool]$box) {
  $paths = @($paths | Where-Object { $_ }); if (-not $paths.Count) { return }
  $kinds = [ordered]@{}
  foreach ($q in $paths) { $x = ([IO.Path]::GetExtension($q)).ToLower(); if (-not $kinds.Contains($x)) { $kinds[$x] = 0 }; $kinds[$x]++ }
  $parts = @()
  foreach ($x in @($kinds.Keys)) {
    $n = [int]$kinds[$x]
    $what = $(switch ($x) { '.txt' { 'text file' } '.xml' { 'XML file' } default { 'file' } })
    $words = (Get-Plural $n $what) + ' (' + $(if ($x) { $x } else { 'no ending' }) + ')'
    Add-Log ($words + $(if ($n -eq 1) { ' was not a citation file' } else { ' were not citation files' }))
    $parts += $words
  }
  if ($box) {
    [void](Show-Message @($Form, ($(if ($paths.Count -eq 1) { 'It is not a citation file:' } else { 'They are not citation files:' }) + "`r`n" + ($parts -join ', ')), ('Skipped ' + (Get-Plural $paths.Count 'file'))))
  }
}
function Get-PdfFolders([string]$path) { if ($Script:PdfSubfolders.ContainsKey($path)) { return @($Script:PdfSubfolders[$path]) } else { return @() } }
# The folder names that become topics on a PDF's reference: only those ticked in "Use folder names as topics?"
# (the copy in Papers keeps all its folders either way)
$Script:PdfTopics = @{}
function Get-PdfTopics([string]$path) { if ($Script:PdfTopics.ContainsKey($path)) { return @($Script:PdfTopics[$path]) } else { return @() } }

# Asked once per drop or folder choice, when the files (PDFs and citation files, 0.9.82) sit in folders (approved
# 2026-12-30): which folder names become topics. Yes: the ticked ones; No (or closing the window): none, the files are
# still added; Cancel: stops this add. -> $false when stopped
function Ask-FolderTopics($paths) {
  $inFolders = @($paths | Where-Object { @(Get-PdfFolders $_).Count })
  if (-not $inFolders.Count) { return $true }
  # each folder name, with how many PDFs and citation files sit in it ("2 PDFs · 1 citation file")
  $names = New-Object System.Collections.Generic.List[string]; $countP = @{}; $countC = @{}
  foreach ($p in $inFolders) {
    $isPdf = ([IO.Path]::GetExtension($p) -ieq '.pdf')
    foreach ($n in @(Get-PdfFolders $p | Select-Object -Unique)) {
      if (-not $countP.ContainsKey($n)) { $countP[$n] = 0; $countC[$n] = 0; $names.Add($n) }
      if ($isPdf) { $countP[$n]++ } else { $countC[$n]++ }
    }
  }
  $countText = @{}
  foreach ($n in $names) { $countText[$n] = (@($(if ($countP[$n]) { Get-Plural $countP[$n] 'PDF' }), $(if ($countC[$n]) { Get-Plural $countC[$n] 'citation file' })) | Where-Object { $_ }) -join $Dot }
  $anyPdf = @($inFolders | Where-Object { [IO.Path]::GetExtension($_) -ieq '.pdf' }).Count -gt 0
  $u = { param([double]$n) [int]($n * $Scale) }
  $d = New-Object System.Windows.Forms.Form
  $d.Text = $AppName; $d.Font = $Font; $d.AutoScaleMode = 'None'; $d.BackColor = $White
  $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false; $d.StartPosition = 'CenterParent'; $d.ShowInTaskbar = $false
  if ($Form.Icon) { $d.Icon = $Form.Icon }
  $w = $Ui.msgW; $d.ClientSize = (Sz $w 300)
  $band = New-HeadBand $d 'Use folder names as topics?' '' ''
  $tw = & $u ($w - 2 * $Ui.margin)
  $text = $(if ($inFolders.Count -eq 1) { 'This file sits in ' + $(if ($names.Count -eq 1) { 'a folder' } else { 'folders' }) } else { 'These ' + $inFolders.Count + ' files sit in folders' }) + ". Tick the folder names that you want to use as 'Topics' for references."
  $th = [System.Windows.Forms.TextRenderer]::MeasureText($text, $Font, (New-Object System.Drawing.Size($tw, 0)), [System.Windows.Forms.TextFormatFlags]'WordBreak').Height
  $l = New-Object System.Windows.Forms.Label; $l.Text = $text; $l.UseMnemonic = $false; $l.Location = (Pt $Ui.margin ($band.height + $Ui.margin)); $l.Size = New-Object System.Drawing.Size($tw, $th)
  $d.Controls.Add($l)
  # the folder names, ticked; a list that scrolls when there are many
  $box = New-Object System.Windows.Forms.Panel; $box.AutoScroll = $true; $box.BackColor = $White
  $box.Location = New-Object System.Drawing.Point((& $u $Ui.margin), ($l.Bottom + (& $u $Ui.margin)))
  $checks = @(); $y = 0
  # the counts against the right, as wide as the widest
  $cw = [Math]::Max((& $u $Ui.dlgBtnW), (($names | ForEach-Object { [System.Windows.Forms.TextRenderer]::MeasureText([string]$countText[$_], $Font).Width } | Measure-Object -Maximum).Maximum))
  foreach ($n in $names) {
    $c = New-Object System.Windows.Forms.CheckBox; $c.Text = $n; $c.UseMnemonic = $false; $c.Checked = $true; $c.AutoEllipsis = $true
    $c.Location = New-Object System.Drawing.Point(0, $y); $c.Size = New-Object System.Drawing.Size(($tw - $cw - (& $u $Ui.pad)), (& $u $Ui.textH))
    $k = New-Label ([string]$countText[$n]) (Pt 0 0) $null; $k.ForeColor = $Muted
    $k.Location = New-Object System.Drawing.Point(($tw - $cw), ($y + (& $u $Ui.hair)))
    $box.Controls.Add($c); $box.Controls.Add($k); $checks += $c; $y += & $u $Ui.lineH
  }
  $box.Size = New-Object System.Drawing.Size($tw, [Math]::Min($y, (& $u (8 * $Ui.lineH))))
  $d.Controls.Add($box)
  $bottom = $box.Bottom
  if ($anyPdf -and $chkKeepPdf.Checked) {
    $nt = New-Label 'The PDFs are still kept in these folders inside Papers.' (Pt 0 0) $null; $nt.Font = $Small; $nt.ForeColor = $Muted
    $nt.Location = New-Object System.Drawing.Point((& $u $Ui.margin), ($box.Bottom + (& $u $Ui.inner))); $d.Controls.Add($nt); $bottom = $nt.Bottom
  }
  # the footer: Cancel on its own at the left; No and Yes at the right; each button $Ui.btnH high with what it does under
  # it ($Small, $Muted, even under Yes), as the add buttons (approved 0.9.82)
  $fh = $Ui.inner + $Ui.btnH + $Ui.hair + $Ui.textH + $Ui.inner
  $d.ClientSize = New-Object System.Drawing.Size((& $u $w), ($bottom + (& $u ($Ui.margin + $Ui.inner)) + (& $u $fh)))
  $foot = New-Footer $d; $foot.Height = & $u $fh; $foot.Top = $d.ClientSize.Height - $foot.Height
  $Script:TopicsAnswer = 'No'                                  # closing the window: as No
  $mk = { param([string]$t, [string]$sub, [string]$kind, [string]$ans, [int]$x)
    $b = New-Btn $t (Pt $x $Ui.inner) $Ui.tileW $kind
    $b.Tag.answer = $ans; $b.Add_Click({ $Script:TopicsAnswer = [string]$this.Tag.answer; $this.FindForm().Close() })
    $foot.Controls.Add($b)
    $sl = New-Label $sub (Pt 0 ($Ui.inner + $Ui.btnH + $Ui.hair)) $null; $sl.AutoSize = $false; $sl.TextAlign = 'TopCenter'; $sl.Font = $Small; $sl.ForeColor = $Muted
    $sl.Width = [Math]::Max($b.Width, [System.Windows.Forms.TextRenderer]::MeasureText($sub, $Small).Width); $sl.Height = [int]($Ui.textH * $Scale)
    $sl.Left = $b.Left + [int](($b.Width - $sl.Width) / 2); $foot.Controls.Add($sl)
    $b }
  $yes = & $mk 'Yes' 'use as topics' 'primary' 'Yes' ($w - $Ui.margin - $Ui.tileW)
  [void](& $mk 'No' "don't use as topics" 'normal' 'No' ($w - $Ui.margin - 2 * $Ui.tileW - $Ui.inner))
  [void](& $mk 'Cancel' 'stop this add' 'normal' 'Cancel' $Ui.margin)
  $d.Add_Shown({ $yes.Focus() }.GetNewClosure())
  Show-Main
  [void]$d.ShowDialog($Form)
  $ans = $Script:TopicsAnswer
  $use = @{}; if ($ans -eq 'Yes') { foreach ($c in $checks) { if ($c.Checked) { $use[$c.Text] = $true } } }
  $d.Dispose()
  if ($ans -eq 'Cancel') { Add-Log 'Adding stopped (Cancel in "Use folder names as topics?")'; return $false }
  foreach ($p in $inFolders) { $Script:PdfTopics[$p] = @(Get-PdfFolders $p | Where-Object { $use.ContainsKey($_) }) }
  return $true
}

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
# A duplicate (dupe / haspdf) records in dupOf why (approved 0.9.80): where = 'batch' (another PDF added at the same time)
# or 'library'; how = 'file' (the same file), 'doi' or 'title' (the same paper); path (the other file) or id (the reference)
function Get-PdfFinding([string]$path, [string]$libText, $hashesSeen) {
  $f = [pscustomobject]@{ path = $path; name = (Split-Path -Leaf $path); hash = ''; action = 'none'; id = ''; itemJson = ''; label = ''
    candidates = @(); clues = $null; cluesJson = '{}'; note = ''; folders = @(Get-PdfFolders $path); topics = @(Get-PdfTopics $path); supp = $false; paperPdf = $true; verdict = ''; tried = @()
    dupOf = $null; matchHow = '' }
  try { $f.hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower() } catch { $f.note = 'it could not be read'; return $f }
  if ($hashesSeen.ContainsKey($f.hash)) {
    $f.action = 'dupe'; $f.note = 'same file as ' + (Split-Path -Leaf $hashesSeen[$f.hash])
    $f.dupOf = @{ where = 'batch'; how = 'file'; path = [string]$hashesSeen[$f.hash]; id = '' }; return $f
  }
  $hashesSeen[$f.hash] = $f.path   # (the path: a duplicate links to the other file)
  $known = ConvertFrom-Json (Invoke-Reader 'rsFindPdf' @([string]$libText, [string]$f.hash))
  if ($known.id) { $f.action = 'dupe'; $f.id = [string]$known.id; $f.label = [string]$known.label; $f.note = 'this PDF is already kept'; $f.dupOf = @{ where = 'library'; how = 'file'; path = ''; id = [string]$known.id }; return $f }
  try { $r = Read-PdfJs $path } catch { $f.note = 'it could not be read as a PDF (' + $_.Exception.Message + ')'; return $f }
  try {
    $f.cluesJson = Invoke-Reader 'rsPdfWatcherClues' @([int]$r.Id, [string]$f.name, '')
    $f.clues = ConvertFrom-Json $f.cluesJson
    # already in the library (the same DOI, or a very close title)? Not for a supplement: its DOI is its paper's
    if ($r.Kind -ne 'supplement') {
      $m = ConvertFrom-Json (Invoke-Reader 'rsFindMatch' @([string]$libText, [string]$f.cluesJson))
      if ($m.id) {
        $info = ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @([string]$libText, [string]$m.id))
        $f.id = [string]$m.id; $f.label = [string]$info.label; $f.matchHow = [string]$m.how
        if ($info.pdf) { $f.action = 'haspdf'; $f.note = 'its reference already has a PDF'; $f.dupOf = @{ where = 'library'; how = [string]$m.how; path = ''; id = [string]$m.id } } else { $f.action = 'attach' }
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
        $f.id = [string]$m.id; $f.label = [string]$info.label; $f.matchHow = [string]$m.how
        if ($info.pdf) { $f.action = 'haspdf'; $f.note = 'its reference already has a PDF'; $f.dupOf = @{ where = 'library'; how = [string]$m.how; path = ''; id = [string]$m.id } } else { $f.action = 'attach' }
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
# UNUSED (replaced by Get-PdfFinding): delete after the test.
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
# THE GATE'S WRITER (0.9.76): every new reference is written here and nowhere else. Required fields missing: refused,
# unless the person has already said yes (Set-Accepted); then it goes in, and the Activity says what it lacks.
function Complete-PdfFinding($f, [string]$lib, [bool]$keep, $folders) {
  $id = $f.id
  if ($f.action -eq 'add') {
    $rq = Get-RequiredStatus ([string]$f.itemJson)
    if ($rq.status -eq 'Missing' -and -not (Test-Accepted $f)) { throw ('required fields missing: ' + $rq.missing + ' (not added without your yes)') }
    $sl = Get-RowSource $f; if ($sl) { $f.itemJson = [string](Invoke-Reader 'rsWithSource' @([string]$f.itemJson, $sl)) }   # where it came from, kept with it
    $r = Add-ToLibrary $lib ('[' + $f.itemJson + ']'); $id = [string]@($r.ids)[0]; $f.id = $id
    if ($rq.status -eq 'Missing') { Add-Log ('Added with required fields missing (you said yes): ' + $rq.missing + '  -  ' + $f.label) }
  }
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
    folders = @(@($e.folders) | Where-Object { $_ } | ForEach-Object { [string]$_ }); topics = @(@($e.topics) | Where-Object { $_ } | ForEach-Object { [string]$_ }); waiting = [string]$e.file
    supp = [bool]$e.supp; paperPdf = $(if ($null -ne $e.paperPdf) { [bool]$e.paperPdf } else { $true }) }
  try { $f.clues = ConvertFrom-Json $f.cluesJson } catch { }
  $f | Add-Member -NotePropertyName sourceLabel -NotePropertyValue ([string]$e.sourceLabel) -Force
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
      $same = @(Get-JsonList (Invoke-Reader 'rsExisting' @($waitText, ('[' + ((@($refsNew | ForEach-Object { [string]$_.itemJson })) -join ',') + ']'))))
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
      note = $f.note; cluesJson = $f.cluesJson; folders = @($f.folders); topics = @($f.topics); saved = (Get-Date).ToString('yyyy-MM-dd HH:mm')
      supp = [bool]$f.supp; paperPdf = $(if ($null -ne $f.paperPdf) { [bool]$f.paperPdf } else { $true })
      status = [string]$f.status; missing = [string]$f.missing; sourceLabel = (Get-RowSource $f)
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

# A reference waiting in "Needs your attention" that is now in the library (added another way, or completed there) is
# taken off the list (approved 0.9.77). References only: a waiting PDF keeps its place, so its file is not lost.
function Clear-WaitingInLibrary([string]$lib) {
  if (-not $lib) { return 0 }
  $entries = @(Get-ToCheck $lib | Where-Object { $_.itemJson -and ([string]$_.file).StartsWith('ref:') })
  if (-not $entries.Count) { return 0 }
  $ex = @(Get-JsonList (Invoke-Reader 'rsExisting' @([string](Read-TextFile $lib), ('[' + ((@($entries | ForEach-Object { [string]$_.itemJson })) -join ',') + ']'))))
  $gone = @(); for ($i = 0; $i -lt $entries.Count; $i++) { if ($ex[$i]) { $gone += (ConvertFrom-ToCheckEntry $entries[$i] $lib) } }
  if (-not $gone.Count) { return 0 }
  [void](Update-ToCheck $lib @() $gone)
  foreach ($f in $gone) { Add-Log ('Taken off Needs your attention (now in the library): ' + [string]$f.label) }
  return $gone.Count
}

# ---- the review window
# Groups: Ready (found with confidence), Needs you (not sure, or nothing found), Skipped (nothing to do).
# A row opens to fix it: possible papers, a search box (DOI, PMID, link, title or words), a citation file
# (dropped, chosen, or downloaded while the row is open), typing it in, or removing it from the list.
# Returns @{ add = findings to add now; later = findings to keep in "To check"; done = waiting ones to take off the list }.
# The list (0.9.63, approved): ONE control that draws only the lines on screen (group headings, rows, "show all"), like
# Show / edit references: fast, any length, opens at once. Its rows look as before; clicks are worked out by position.
# The open row's part (preview, steps, ways) is a real panel placed under its row.
$Script:FixTarget = $null
$Script:BtnImages = @{}

function Get-ScholarQuery($f) {
  if ($f.clues -and $f.clues.title) { return [string]$f.clues.title }
  return ([IO.Path]::GetFileNameWithoutExtension($f.name) -replace '[_\-]+', ' ')
}

function Show-PdfReview($findings, [string]$heading, [string]$subheading, $keepPdf = $null) {
  if ($null -eq $keepPdf) { $keepPdf = [bool]$chkKeepPdf.Checked }
  $d = New-Dialog 'RefSmith - review' 700 600
  $d.FormBorderStyle = 'Sizable'; $d.MaximizeBox = $true; $d.MinimumSize = (Sz ([int]($Ui.reviewW * 0.8)) ([int]($Ui.reviewH * 0.6))); $d.ShowInTaskbar = $true; $d.MinimizeBox = $true
  # in front when it opens, but not kept in front: an opened PDF must be able to sit beside or over it
  $d.TopMost = $true; $d.Add_Shown({ $this.Activate(); $this.TopMost = $false })
  $R = @{ rows = @(); groups = @{}; order = (New-Object System.Collections.ArrayList); result = $null; dialog = $d; syncing = $false
    lib = (Get-CurrentLibrary); keep = [bool]$keepPdf; found = @($findings); lines = @(); W = 0; building = $true; hot = $null; press = $null; cur = $null; keys = $false }
  $Script:Review = $R

  # header, footer, and the list
  $hd = New-Object System.Windows.Forms.Panel; $hd.Dock = 'Top'; $hd.Size = New-Object System.Drawing.Size($d.ClientSize.Width, [int]($Ui.bandH * $Scale)); $hd.BackColor = $Navy
  $hd.Add_Paint($PaintNavyBand)
  $hd.Add_Resize({ $this.Invalidate() })
  $ht = New-Label $heading (Pt $Ui.margin ([int](($Ui.bandH - $Ui.textH - 2) / 2))) $null; $ht.AutoSize = $true; $ht.Font = $BandFont; $ht.ForeColor = [System.Drawing.Color]::White
  $ht.BackColor = [System.Drawing.Color]::Transparent; $hd.Controls.Add($ht)
  $hs = New-Label $subheading (Pt 0 ([int](($Ui.bandH - $Ui.textH) / 2) + $Ui.hair)) $null; $hs.AutoSize = $true; $hs.Font = $Small; $hs.ForeColor = $HeadText; $hs.BackColor = [System.Drawing.Color]::Transparent
  $hd.Controls.Add($hs); $hs.Left = $ht.Left + $ht.PreferredWidth + [int]($Ui.inner * $Scale)
  $R.ht = $ht; $R.hs = $hs; $R.headBase = $(if ($heading -like 'Needs your attention*') { 'Needs your attention' } else { '' })
  # the library: said as plain text ('for library "..."'); it is changed only on the Library tab (approved 0.9.79)
  $hl = New-Object System.Windows.Forms.Panel; $hl.Dock = 'Top'; $hl.Height = [int]($Ui.goldLine * $Scale); $hl.BackColor = $Gold
  $ft = New-Object System.Windows.Forms.Panel; $ft.Dock = 'Bottom'; $ft.BackColor = $FooterBg
  # full width before its buttons are placed: buttons kept to the right edge are measured from the width it has now
  $ft.Size = New-Object System.Drawing.Size($d.ClientSize.Width, [int]($Ui.footH * $Scale))
  $ft.Add_Paint($PaintTopLine)
  $note = New-Label 'Anything not added waits in "Needs your attention". Closing this window loses nothing.' (Pt $Ui.margin $Ui.inner) (Sz $Ui.noteW ($Ui.footH - 2 * $Ui.inner))
  $note.Font = $Small; $note.ForeColor = $Muted; $note.AutoEllipsis = $false; $note.Anchor = 'Top, Left, Right'
  $btnLater = New-FootBtn 'Close'
  $Script:Tips.SetToolTip($btnLater, 'Close this window. Anything not added waits in "Needs your attention".')
  $btnAdd = New-Btn 'Add selected' (Pt 0 0) ([Math]::Max($Ui.dlgBtnW, (Get-BtnW 'Add 99 selected'))) 'primary'   # wide enough for its count
  $ft.Controls.Add($note); Set-FootButtons $ft @($btnLater, $btnAdd)
  # the list: one control, drawn by RefSmith (only what is on screen), scrolled by Windows. It is a BufferedPanel: Windows
  # draws it and everything in it (the open row's part too) out of sight and shows each scroll step in one go, instead of
  # copying what is on screen and drawing the new strip after (which smeared at the edge, and the open part in the middle)
  $list = New-Object RefSmith.ReviewList; Set-ReviewListTheme $list
  $list.Dock = 'Fill'; $list.BackColor = $Page
  $d.Controls.Add($list); $d.Controls.Add($hl); $d.Controls.Add($hd); $d.Controls.Add($ft)
  $R.list = $list; $R.btnAdd = $btnAdd

  # one group: a tinted heading with an "All" box, then its rows
  # "Needs your attention" (Check now): references already in the library but still incomplete come too, in their own
  # area, "In your library" (navy); the waiting ones are then "Not in the library yet" (approved 0.9.77)
  $libRows = @($Script:ReviewLibRows | Where-Object { $_ }); $Script:ReviewLibRows = $null
  $R.groupDefs = @(
    @{ key = 'ready'; title = 'Ready'; text = 'Found with confidence'; bg = $OkBg; fg = $OkText; tint = $SoftBg; all = $true }
    @{ key = 'need'; title = $(if ($libRows.Count) { 'Not in the library yet' } else { 'Needs your attention' }); text = 'Click a row below to fix it'; bg = $OpenGold; fg = $WarnDark; tint = $WarnBg; all = $true }
    @{ key = 'lib'; title = 'In your library'; text = 'Added with your yes, still incomplete: click a row to edit it'; bg = $Navy; fg = [System.Drawing.Color]::White; tint = $LibTint; all = $false }
    @{ key = 'skip'; title = 'Skipped'; text = 'Skipped because they are duplicates'; bg = $Slate; fg = $Navy; tint = $SoftBg; all = $false }
    @{ key = 'added'; title = 'Added'; text = 'Filed in Papers, in their folders'; bg = $Slate; fg = $Navy; tint = $SoftBg; all = $false }
  )
  foreach ($gd in $R.groupDefs) {
    $mine = @($findings | Where-Object { (Get-ReviewGroup $_) -eq $gd.key })
    if (-not $mine.Count) { continue }
    if ($gd.key -eq 'ready') { $mine = Get-WithSupplements $mine }
    $g = New-GroupHeader $gd -1
    foreach ($f in $mine) { [void](New-ReviewRow $f $gd.key $g) }
  }
  if ($libRows.Count) {
    $gd = @($R.groupDefs | Where-Object { $_.key -eq 'lib' })[0]
    # (made where the groups are ordered: after Needs your attention)
    $g = New-GroupHeader $gd -1
    if ($R.order.Contains('need')) { $R.order.Remove('lib'); $R.order.Insert($R.order.IndexOf('need') + 1, 'lib') }
    foreach ($lr in $libRows) { [void](New-ReviewRow (New-LibFinding $lr) 'lib' $g) }
    # the jump buttons, in the band (J2 colours, the drawn arrow A1)
    $mkJump = { param([string]$text, [string]$kind, [string]$key)
      $b = New-Btn $text (Pt 0 0) ((Get-BtnW ($text + ' 00')) + $Ui.arrowW) $kind; $b.Height = [int]($Ui.smallBtnH * $Scale); $b.Tag.arrow = $true; $b.Tag.jump = $key
      $b.Add_Click({ Jump-ToGroup ([string]$this.Tag.jump) }); $hd.Controls.Add($b); $b }
    $R.jumpB = & $mkJump ('In your library' + $Dot + $libRows.Count) 'jumpB' 'lib'
    $R.jumpA = & $mkJump ('Not in the library' + $Dot + 0) 'jumpA' 'need'
    # on a line of their own, under the heading and the Library box: the band is not wide enough for all in one (0.9.78)
    $hd.Height = [int](($Ui.bandH + $Ui.smallBtnH + $Ui.pad) * $Scale)
    $jx = $d.ClientSize.Width - [int]($Ui.margin * $Scale); $jy = [int]($Ui.bandH * $Scale)
    foreach ($b in $R.jumpB, $R.jumpA) { $jx -= $b.Width; $b.Location = New-Object System.Drawing.Point($jx, $jy); $b.Anchor = 'Top, Right'; $jx -= [int]($Ui.inner * $Scale) }
    $hd.BackColor = $Navy2   # (the band's right end, round the jump buttons' corners)
  }
  $R.building = $false
  foreach ($g in @($R.groups.Values)) { Set-GroupHeading $g '' }

  $list.Add_PartClick({
    $R = $Script:Review; $ln = @($R.lines)[$this.ClickIndex]; if (-not $ln) { return }
    $h = @{ part = [string]$this.ClickPart; rs = $(if ($ln.kind -eq 'row') { $ln.rs } else { $null }); g = $(if ($ln.kind -ne 'row') { $ln.g } else { $null }) }
    $R.keys = $false
    Invoke-ReviewHit $h
  })
  $list.Add_PartHover({
    $R = $Script:Review; $h = $null
    if ($this.HotIndex -ge 0 -and $this.HotPart) { $ln = @($R.lines)[$this.HotIndex]; if ($ln) { $h = @{ part = [string]$this.HotPart; rs = $(if ($ln.kind -eq 'row') { $ln.rs } else { $null }); g = $(if ($ln.kind -ne 'row') { $ln.g } else { $null }) } } }
    Set-ReviewHover $this $h
  })
  $list.Add_Resize({ Update-ReviewLayout })
  # the list keys: up / down move between rows, Space selects, Enter opens (when the list has the focus)
  $d.KeyPreview = $true
  $d.Add_KeyDown({ param($s, $e)
    $R = $Script:Review; if (-not $R -or $s.ActiveControl -ne $R.list) { return }
    $vis = @($R.lines | Where-Object { $_.kind -eq 'row' } | ForEach-Object { $_.rs })
    if (-not $vis.Count) { return }
    $i = [Array]::IndexOf($vis, $R.cur)
    switch ($e.KeyCode) {
      'Down'  { $R.cur = $vis[[Math]::Min($vis.Count - 1, $i + 1)]; $e.Handled = $true }
      'Up'    { $R.cur = $vis[[Math]::Max(0, $(if ($i -lt 0) { 0 } else { $i - 1 }))]; $e.Handled = $true }
      'Space' { if ($R.cur -and $R.cur.canCheck -and @('skip', 'added') -notcontains $R.cur.group) { $R.cur.checked = -not $R.cur.checked; Update-ReviewCounts }; $e.Handled = $true }
      'Return' { if ($R.cur) { Switch-Fix $R.cur }; $e.Handled = $true }
      default { return }
    }
    $e.SuppressKeyPress = $true; $R.keys = $true
    if ($R.cur) { Show-ReviewRow $R.cur }
    Update-ReviewView
  })

  # Add selected: added here and now; the window stays open (added rows move to "Added", problems stay with their reason)
  $btnAdd.Add_Click({
    $R = $Script:Review
    if ($R.checking) { $R.stopCheck = $true; return }   # finish checking again first
    if ($Script:FixTarget) { Close-Fix $Script:FixTarget }
    $todo = @()
    foreach ($rs in $R.rows) {
      if (@('skip', 'added', 'lib') -contains $rs.group -or $rs.f.action -eq 'remove') { continue }
      if ($rs.checked -and @('add', 'attach') -contains $rs.f.action) { $todo += $rs.f; $rs.failed = $null }
    }
    if (-not $todo.Count) { return }
    # ticked with required fields missing: asked once (the one warning); yes is told to the gate, so it lets them through
    $inc = @($todo | Where-Object { $_.action -eq 'add' -and (Get-Missing $_) })
    if ($inc.Count) {
      $yes = Confirm-Missing $R.dialog $(if ($inc.Count -eq 1) { Get-Missing $inc[0] } else { '' }) $inc.Count 'Add' @($inc | ForEach-Object { [string]$_.label + ':  ' + (Get-Missing $_) })
      if (-not $yes) { return }
      foreach ($f in $inc) { Set-Accepted $f }
    }
    $old = $R.dialog.Cursor; $R.dialog.Cursor = 'WaitCursor'
    try {
      $res = Add-Findings $todo $R.found $R.lib $R.keep $R.dialog
      $doneNow = @(@($res.added) | Where-Object { $_.waiting })
      if ($doneNow.Count) { Update-ToCheck $R.lib @() $doneNow }
      foreach ($rs in @($R.rows)) {
        if (@($res.added) -contains $rs.f) { Move-RowToGroup $rs 'added' }
        elseif ($res.failed.ContainsKey($rs.f)) { $rs.failed = [string]$res.failed[$rs.f]; Set-RowText $rs }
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
      if (@('skip', 'added', 'lib') -notcontains $rs.group) { $later += $rs.f }   # (In your library: already in it)
    }
    $R.result = @{ add = @(); later = $later; done = $done }
  })
  Update-ReviewLayout
  Update-ReviewCounts
  Show-Main   # a window of the main window is hidden while it is minimized: RefSmith comes back first, so the review is seen
  [void]$d.ShowDialog($Form)
  $res = $R.result; $d.Dispose(); $Script:Review = $null; $Script:FixTarget = $null
  return $res
}

# A group's heading: All, its name and count, what it is, (Needs you: Check again), Collapse. Drawn by the list.
# $at: where in the list (0 = first, -1 = at the end).
function New-GroupHeader($gd, [int]$at) {
  $R = $Script:Review
  $g = @{ key = $gd.key; rows = @(); gd = $gd; collapsed = $false; showAll = $false; headText = $gd.text
    allState = 'Unchecked'; allEnabled = $false; againVisible = $false; againText = 'Check again'; hasAgain = ($gd.key -eq 'need') }
  $R.groups[$gd.key] = $g
  if ($at -eq 0) { $R.order.Insert(0, $gd.key) } else { [void]$R.order.Add($gd.key) }
  return $g
}

# The heading's words, and whether Check again still has anything to do.
function Set-GroupHeading($g, [string]$text) {
  if ($text) { $g.headText = $text }
  if ($g.hasAgain) { $g.againVisible = @($g.rows | Where-Object { @('add', 'attach', 'remove') -notcontains $_.f.action }).Count -gt 0 }
  if ($Script:Review -and $Script:Review.list) { Update-ReviewView }
}

# Check again (Needs you): reads those PDFs again; ones now found move to Ready, selected, marked "found now".
function Invoke-CheckAgain($g) {
  $R = $Script:Review
  $todo = @($g.rows | Where-Object { @('add', 'attach', 'remove') -notcontains $_.f.action -and $_.f.path })   # only PDFs can be read again
  if (-not $todo.Count) { return }
  if ($Script:FixTarget) { Close-Fix $Script:FixTarget }
  $R.checking = $true; $R.stopCheck = $false; $g.againText = 'Stop'; Update-ReviewView
  $old = $R.dialog.Cursor; $R.dialog.Cursor = 'AppStarting'
  $found = 0; $done = 0
  try {
    $lib = Get-CurrentLibrary; $libText = Read-TextFile $lib; $hashes = @{}
    foreach ($rs in $todo) {
      if ($R.stopCheck) { break }
      $done++
      $g.headText = 'Checking again ' + $done + ' of ' + $todo.Count + ' ...  ' + $found + ' found so far'; Update-ReviewView
      [System.Windows.Forms.Application]::DoEvents()
      try {
        $nf = Get-PdfFinding $rs.f.path $libText $hashes
        Set-Verdict $nf
        if (@('add', 'attach') -notcontains $nf.action) { continue }
        if (Get-Missing $nf) { continue }   # found, but must fields are empty: it still needs you
        $nf.name = $rs.f.name; $nf.folders = @($rs.f.folders); $nf.topics = @($rs.f.topics)
        $nf | Add-Member -NotePropertyName sourceLabel -NotePropertyValue (Get-RowSource $rs.f) -Force
        if ($rs.f.waiting) { $nf | Add-Member -NotePropertyName waiting -NotePropertyValue $rs.f.waiting -Force }
        $rs.f = $nf
        Move-RowToReady $rs
        $found++
      } catch { Add-Log ('Could not check ' + $rs.f.name + ' again: ' + $_.Exception.Message) }
    }
  } finally {
    $R.checking = $false; $R.dialog.Cursor = $old; $g.againText = 'Check again'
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
  $R = $Script:Review
  $g = $R.groups['added']
  if (-not $g) { $gd = @($R.groupDefs | Where-Object { $_.key -eq 'added' })[0]; $g = New-GroupHeader $gd -1; $g.collapsed = $true }
  if ($Script:FixTarget -eq $rs) { Close-Fix $rs }
  $rs.g.rows = @($rs.g.rows | Where-Object { $_ -ne $rs })
  $g.rows = @($g.rows) + @($rs)
  $rs.g = $g; $rs.group = 'added'; $rs.checked = $false
  Set-RowText $rs
}

# Moves a row (now found) from Needs you to the top of Ready, selected and marked "found now".
function Move-RowToReady($rs) {
  $R = $Script:Review
  $ready = $R.groups['ready']
  if (-not $ready) { $gd = @($R.groupDefs | Where-Object { $_.key -eq 'ready' })[0]; $ready = New-GroupHeader $gd 0 }
  $rs.g.rows = @($rs.g.rows | Where-Object { $_ -ne $rs })
  $ready.rows = @($rs) + @($ready.rows)
  $rs.g = $ready; $rs.group = 'ready'; $rs.foundNow = $true
  $rs.toggleState = 'Change'
  Set-RowText $rs
  $rs.checked = $true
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

# Which rows of a group show (none when collapsed; else the first 6 unless "show all"): the list is laid out again.
function Set-GroupView($g) {
  if ($g -and -not $Script:Review.checking) { Set-GroupHeading $g '' }
  Update-ReviewLayout
}

# ---- the required fields: ONE check, and ONE warning, for everyone who needs them (the gate, the review, the forms,
# Show / edit references) (approved 2026-12-30)
# -> @{ status = 'Present' or 'Missing'; missing = the labels it lacks ("Volume, Pages / article no.") }
function Get-RequiredStatus([string]$itemJson) {
  $m = ''; if ($itemJson) { $m = [string](Invoke-Reader 'rsMissing' @($itemJson)) }
  return @{ status = $(if ($m) { 'Missing' } else { 'Present' }); missing = $m }
}
# "Required fields missing: ... Add anyway?" -> $true for Yes. $lines: one per reference when there are several.
function Confirm-Missing($owner, [string]$missing, [int]$count = 1, [string]$verb = 'Add', $lines = @()) {
  if ($count -gt 1) {
    $shown = @($lines | Select-Object -First 5) -join "`r`n"; if (@($lines).Count -gt 5) { $shown += "`r`n... and " + (@($lines).Count - 5) + ' more' }
    $text = "$count of these have required fields missing:`r`n`r`n" + $shown + "`r`n`r`n" + $verb + ' them anyway?'
  } else { $text = 'Required fields missing: ' + $missing + ".`r`n`r`n" + $verb + ' anyway?' }
  return ((Show-Message @($owner, $text, $AppName, 'YesNo', 'Question', 'Button2')) -eq 'Yes')
}
# A record the person has already said yes to (Add anyway): the gate lets it through without asking again
function Set-Accepted($f) { $f | Add-Member -NotePropertyName accepted -NotePropertyValue $true -Force }
function Test-Accepted($f) { return [bool]($f.PSObject.Properties['accepted'] -and $f.accepted) }

# ---- the gate's verdict, set once per item and kept with it (windows only read it)
# status: 'ok' (goes in), 'attention' (waits for you), 'skip' (nothing to do); missing: the must fields it lacks.
function Set-Verdict($f) {
  $m = ''
  if ($f.action -eq 'add' -and $f.itemJson) { $m = (Get-RequiredStatus ([string]$f.itemJson)).missing }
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
  switch ($f.status) { 'ok' { 'ready' } 'attention' { 'need' } 'lib' { 'lib' } default { 'skip' } }
}
# What a closed row's open / close arrow says: Fix (needs you), Compare (a skipped duplicate), else Change
function Get-ClosedToggle($rs) {
  if ($rs.group -eq 'skip') { return 'Compare' }
  if ($rs.group -eq 'need' -and @('add', 'attach') -notcontains $rs.f.action) { return 'Fix' }
  return 'Change'
}
# a row's own height: two lines, or three with "Missing: ..."
function Get-RowBase($rs) { if ($rs.missText) { return [int]($Ui.rowMissH * $Scale) } else { return [int]($Ui.rowH * $Scale) } }

# One row (no controls: the list draws it from what is kept here).
function New-ReviewRow($f, [string]$group, $g) {
  $R = $Script:Review
  $R.nextId = [int]$R.nextId + 1
  $rs = @{ id = $R.nextId; f = $f; group = $group; g = $g; fix = $null; checked = ($group -eq 'ready'); canCheck = $false
    toggleState = 'Change'; foundNow = $false; failed = $null }
  $rs.toggleState = Get-ClosedToggle $rs
  Set-RowText $rs
  $R.rows += $rs; $g.rows += $rs
  return $rs
}

# A reference of the library that is still incomplete (a row of "In your library"): from its line in the list (rsList)
function New-LibFinding($row) {
  [pscustomobject]@{ path = $null; name = ''; hash = 'lib:' + [string]$row.id; action = 'lib'; id = [string]$row.id; itemJson = ''
    label = ([string]$row.author + ' ' + [string]$row.year + ': ' + [string]$row.title).Trim(); candidates = @(); clues = $null; cluesJson = '{}'
    note = ''; folders = @(); topics = @(); waiting = ''; supp = $false; paperPdf = $true; tried = @()
    status = 'lib'; missing = [string]$row.missing; sourceLabel = [string]$row.source; added = [string]$row.added }
}
# Click a row of "In your library": its Edit form. Complete now: off the list; else what it still lacks.
function Edit-LibRow($rs) {
  $R = $Script:Review
  $saved = Show-HandForm '' $null $R.dialog -EditId ([string]$rs.f.id)
  if (-not $saved) { return }
  $row = @(@(Get-JsonList (Invoke-Reader 'rsList' @([string](Read-TextFile $R.lib)))) | Where-Object { $_ -and [string]$_.id -eq [string]$rs.f.id })[0]
  if ($row -and [string]$row.missing) { $nf = New-LibFinding $row; $rs.f = $nf; Set-RowText $rs; return }
  $rs.g.rows = @($rs.g.rows | Where-Object { $_ -ne $rs }); $R.rows = @($R.rows | Where-Object { $_ -ne $rs })
  Add-Log ('Complete now, taken off Needs your attention: ' + [string]$rs.f.label)
  Set-GroupView $rs.g; Fill-LibraryBox; Update-ReviewCounts
}
# A jump button: the list scrolls to that area (opened if it was collapsed)
function Jump-ToGroup([string]$key) {
  $R = $Script:Review; if (-not $R) { return }
  $g = $R.groups[$key]; if (-not $g) { return }
  if ($g.collapsed) { $g.collapsed = $false; Set-GroupView $g }
  $ln = @($R.lines | Where-Object { $_.kind -eq 'head' -and $_.g -eq $g })[0]
  if ($ln) { $R.list.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, [int]$ln.y - [int]($Ui.small * $Scale))); Update-ReviewLayout }
}

# What a row says: the paper (or why it needs you), the file, what will happen, and what it lacks.
function Set-RowText($rs) {
  $f = $rs.f
  if ($rs.group -eq 'lib') {
    # In your library: the reference, when it was added, and what it still lacks; clicking opens its Edit form
    $rs.titleText = [string]$f.label; $rs.titleColor = $Ink
    $ad = [string]$f.added; $rs.fileText = 'added ' + $(if ($ad.Length -ge 10) { $ad.Substring(0, 10) } else { $ad }); $rs.fileW = $null
    $rs.missText = $(if ($f.missing) { 'Missing: ' + $f.missing } else { '' })
    $rs.chip = $null; $rs.canCheck = $false; $rs.showScholar = $false; $rs.clickable = $true
    if ($Script:Review -and -not $Script:Review.building) { Update-ReviewLayout }
    return
  }
  $fixed = @('add', 'attach') -contains $f.action
  if ($fixed -and $f.supp) { $t = $(if ($f.under) { [string][char]0x21B3 + ' ' } else { '' }) + 'Supplement of ' + $f.label; $c = $Ink }
  elseif ($fixed) { $t = [string]$f.label; $c = $Ink }
  elseif ($rs.group -eq 'need') {
    $why = switch ($f.action) { 'choose' { if (@($f.candidates).Count -gt 1) { (Get-Plural @($f.candidates).Count 'possible paper') } else { 'One possible paper: please check it' } } default { [string]$f.note } }
    if (-not $why) { $why = 'Nothing found inside' }
    $t = $why.Substring(0, 1).ToUpper() + $why.Substring(1); $c = $WarnText
  } else { $t = $(if ($f.label) { [string]$f.label } else { [string]$f.name }); $c = $Muted }
  if ($rs.group -eq 'added') { $c = $Muted }
  if ($rs.failed) { $t = 'Could not be finished: ' + $rs.failed; $c = $Red }
  $rs.titleText = $t; $rs.titleColor = $c
  # the file and its folders (a skipped row's reason is its chip "duplicate"; opened, it says why: approved 0.9.80)
  $fileText = [string]$f.name
  if ($f.folders -and @($f.folders).Count) { $fileText += '   (' + (@($f.folders) -join ' > ') + ')' }
  $rs.fileText = $fileText; $rs.fileW = $null
  $m = $(if ($rs.group -ne 'added') { Get-Missing $f } else { '' })
  $rs.missText = $(if ($m) { 'Missing: ' + $m } else { '' })
  if ($rs.group -eq 'added') { $rs.chip = @('added', $OkBg, $OkText) }
  elseif ($rs.foundNow -and -not $f.supp) { $rs.chip = @('found now', $OkBg, $OkText) }
  elseif ($fixed -and $f.supp) { $rs.chip = @($(if ($f.paperPdf) { 'supplement' } else { 'supplement  -  no paper PDF' }), $SuppBg, $SuppFg) }
  elseif ($rs.group -eq 'skip') { $rs.chip = @('duplicate', $Slate, $Navy) }   # the one reason a row is skipped (approved 0.9.80)
  else { switch ($f.action) { 'add' { $rs.chip = @('new', $OkBg, $OkText) } 'attach' { $rs.chip = @('attach to existing', $Slate, $Navy) } default { $rs.chip = $null } } }
  $rs.canCheck = $fixed
  $rs.showScholar = ($rs.group -eq 'need')
  $rs.clickable = ($rs.group -ne 'added')   # a skipped row opens too: to compare it with the copy kept (approved 0.9.80)
  if ($Script:Review -and -not $Script:Review.building) { Update-ReviewLayout }
}

function Set-GroupSelected($g, [bool]$on) {
  foreach ($rs in $g.rows) { if ($rs.canCheck -and $rs.f.action -ne 'remove') { $rs.checked = $on } }
  Update-ReviewCounts
}

function Update-ReviewCounts {
  $R = $Script:Review; if (-not $R) { return }
  $n = 0
  foreach ($rs in $R.rows) { if ($rs.checked -and $rs.f.action -ne 'remove' -and @('skip', 'added') -notcontains $rs.group -and @('add', 'attach') -contains $rs.f.action) { $n++ } }
  $R.btnAdd.Text = $(if ($n) { 'Add ' + $n + ' selected' } else { 'Add selected' }); $R.btnAdd.Enabled = $n -gt 0
  # "Needs your attention": every row in it needs you, so all are counted but the ones added (approved 0.9.79)
  if ($R.headBase) {
    $R.ht.Text = $R.headBase + $Dot + @($R.rows | Where-Object { $_.group -ne 'added' -and $_.f.action -ne 'remove' }).Count
    $R.hs.Left = $R.ht.Left + $R.ht.PreferredWidth + [int]($Ui.inner * $Scale)
  }
  # the jump buttons' counts
  if ($R.jumpA) { $na = $(if ($R.groups['need']) { @($R.groups['need'].rows).Count } else { 0 }); $R.jumpA.Text = 'Not in the library' + $Dot + $na; $R.jumpA.Enabled = $na -gt 0; $R.jumpA.Invalidate() }
  if ($R.jumpB) { $nb = $(if ($R.groups['lib']) { @($R.groups['lib'].rows).Count } else { 0 }); $R.jumpB.Text = 'In your library' + $Dot + $nb; $R.jumpB.Enabled = $nb -gt 0; $R.jumpB.Invalidate() }
  foreach ($g in $R.groups.Values) {
    if (-not $g.gd.all) { continue }
    $can = @($g.rows | Where-Object { $_.canCheck -and $_.f.action -ne 'remove' })
    $on = @($can | Where-Object { $_.checked }).Count
    $g.allEnabled = $can.Count -gt 0
    $g.allState = $(if (-not $can.Count -or $on -eq 0) { 'Unchecked' } elseif ($on -eq $can.Count) { 'Checked' } else { 'Mixed' })
  }
  if ($R.list) { Update-ReviewView }
}

# ---- the list: lines (headings, rows, "show all"), where each is, and how each is drawn and clicked
function Update-ReviewLayout {
  $R = $Script:Review; if (-not $R -or -not $R.list -or $R.building) { return }
  $l = $R.list; $u = { param([double]$n) [int]($n * $Scale) }
  $W = $l.ClientSize.Width - 2 * (& $u $Ui.margin); $gap = & $u $Ui.openGap
  $y = & $u $Ui.small
  $lines = New-Object System.Collections.ArrayList
  foreach ($k in @($R.order)) {
    $g = $R.groups[$k]; if (-not $g) { continue }
    $y += & $u $Ui.gap
    [void]$lines.Add(@{ kind = 'head'; g = $g; y = $y; h = (& $u $Ui.groupH) }); $y += & $u $Ui.groupH
    $vis = @($g.rows | Where-Object { $_.f.action -ne 'remove' }); $i = 0; $left = 0
    foreach ($rs in $g.rows) { $rs.shown = $false }
    foreach ($rs in $vis) {
      $i++
      if ($g.collapsed -or (-not $g.showAll -and $i -gt 6)) {
        if (-not $g.collapsed) { $left++ }
        if ($Script:FixTarget -eq $rs) { $rs.fix.Visible = $false; $rs.toggleState = Get-ClosedToggle $rs; $Script:FixTarget = $null }
        continue
      }
      $rs.shown = $true; $base = Get-RowBase $rs
      $h = $(if (Test-RowOpen $rs) { 2 * $gap + $base + $rs.fix.Height + (& $u $Ui.inner) } else { $base })
      [void]$lines.Add(@{ kind = 'row'; rs = $rs; g = $g; y = $y; h = $h }); $rs.lineY = $y; $y += $h
    }
    $g.left = $left; $g.count = $vis.Count
    if (-not $g.collapsed -and $vis.Count -gt 6) { [void]$lines.Add(@{ kind = 'more'; g = $g; y = $y; h = (& $u $Ui.smallBtnH) }); $y += & $u $Ui.smallBtnH }
  }
  $y += & $u $Ui.pad
  $R.lines = $lines.ToArray(); $R.W = $W
  if ($l.AutoScrollMinSize.Height -ne $y) { $l.AutoScrollMinSize = New-Object System.Drawing.Size(0, $y) }
  # the open row's part, under its row (in the list's own place, moved by Windows when it scrolls)
  $t = $Script:FixTarget
  if ($t -and (Test-RowOpen $t) -and $t.shown) {
    # (the open row has $gap above and below it; its sides line up with the other rows)
    $x0 = (& $u $Ui.margin); $y0 = $t.lineY + $gap
    $t.fix.SetBounds(($x0 + (& $u $Ui.rowIndent)), ($y0 + (Get-RowBase $t) + $l.AutoScrollPosition.Y), ($W - (& $u ($Ui.rowIndent + $Ui.margin))), $t.fix.Height)
  }
  Update-ReviewView
}

# The list shows what is kept: it is handed its lines again
function Update-ReviewView {
  $R = $Script:Review; if (-not $R -or -not $R.list) { return }
  Sync-ReviewLines
}

# The C# list's sizes, fonts and colours: all from the theme
function Set-ReviewListTheme($list) {
  $u = { param([double]$n) [int]($n * $Scale) }
  $list.Gutter = & $u $Ui.margin; $list.Pad = & $u $Ui.pad; $list.Small = & $u $Ui.small; $list.Inner = & $u $Ui.inner; $list.Hair = & $u $Ui.hair
  $list.TextH = & $u $Ui.textH; $list.CheckW = & $u $Ui.check; $list.RowIndent = & $u $Ui.rowIndent; $list.LabelW = & $u $Ui.formLabelW
  $list.MiniH = & $u $Ui.miniBtnH; $list.MiniPadX = & $u $Ui.miniPadX; $list.GroupH = & $u $Ui.groupH; $list.ArrowW = & $u $Ui.arrowW; $list.ArrowH = & $u $Ui.arrowH
  $list.FieldH = & $u $Ui.fieldH; $list.BtnPadX = & $u $Ui.btnPadX; $list.SmallBtnH = & $u $Ui.smallBtnH; $list.OpenGap = & $u $Ui.openGap
  $list.RowPad = & $u $Ui.margin   # a row's space above and below its lines (approved 0.9.80)
  $list.FileShare = [double]$Ui.fileShare; $list.Zoom = [single]$Scale; $list.Px = $Px
  $list.FSmall = $Small; $list.FSmallBold = $SmallBold; $list.FSemiBold = $SemiBold; $list.FCount = $CountFont; $list.FChip = $ChipFont
  $list.FLink = $LinkFont; if ($IconFont) { $list.FIcon = $IconFont }
  $list.CLine = $Line; $list.CMuted = $Muted; $list.CNavy = $Navy; $list.CNavy2 = $Navy2; $list.CWarn = $WarnText; $list.CInk = $Ink
  $list.CShadow = $BtnShadow; $list.HandCursor = $HandCursor; $list.FSrcTag = $SrcTagFont; $list.CSrcEdge = $SrcEdge
  # (its small buttons are drawn by RefSmith.Btn, as every button is)
}

# The C# list is handed what each line on screen shows (in the same order as $R.lines)
function Sync-ReviewLines {
  $R = $Script:Review; $u = { param([double]$n) [int]($n * $Scale) }
  $src = @($R.lines); $arr = New-Object 'RefSmith.RvLine[]' ($src.Count)
  for ($i = 0; $i -lt $src.Count; $i++) {
    $ln = $src[$i]; $o = New-Object RefSmith.RvLine
    $o.Kind = [string]$ln.kind; $o.Y = [int]$ln.y; $o.H = [int]$ln.h
    switch ($ln.kind) {
      'head' {
        $g = $ln.g; $gd = $g.gd; $o.Group = [string]$g.key; $o.Tint = $gd.tint
        $o.AllMode = $(if (-not $gd.all) { -1 } elseif ($g.allState -eq 'Checked') { 1 } elseif ($g.allState -eq 'Mixed') { 2 } else { 0 }); $o.AllEnabled = [bool]$g.allEnabled
        $o.Pill = $gd.title + $Dot + [string]$g.count; $o.PillBg = $gd.bg; $o.PillFg = $gd.fg
        $o.Text = [string]$g.headText; $o.HeadBold = ($gd.key -eq 'need'); $o.Arrow = ($gd.key -eq 'need')
        $o.Fold = $(if ($g.collapsed) { 'Expand' } else { 'Collapse' })
        if ($g.againVisible) { $o.Again = [string]$g.againText }
      }
      'more' { $g = $ln.g; $o.More = $(if ($g.showAll) { 'Show fewer' } else { 'and ' + $g.left + ' more: show all' }) }
      'row' {
        $rs = $ln.rs; $o.Id = [int]$rs.id; $o.Open = (Test-RowOpen $rs)
        $o.Check = $(if (@('skip', 'added', 'lib') -contains $rs.group) { -1 } elseif ($rs.checked) { 1 } else { 0 })
        $o.CanCheck = [bool]$rs.canCheck; $o.Clickable = [bool]$rs.clickable
        $o.Title = [string]$rs.titleText; $o.TitleColor = $rs.titleColor; $o.File = [string]$rs.fileText
        if ($rs.chip) { $o.Chip = [string]$rs.chip[0]; $o.ChipBg = $rs.chip[1]; $o.ChipFg = $rs.chip[2] }
        $srcLabel = Get-RowSource $rs.f; if ($srcLabel) { $o.Source = $srcLabel }   # SOURCE: where it came from (approved; its own name: $src is the list of lines)
        if ($rs.clickable) { $o.Toggle = $(if ($IconFont) { [string][char]$(if ($rs.toggleState -eq 'Close') { 0xE70E } else { 0xE70D }) } else { [string]$rs.toggleState }) }
        if ($rs.missText) { $o.Miss = [string]$rs.missText }
        $o.Focus = [bool]($R.keys -and $R.cur -and $R.cur.id -eq $rs.id)
      }
    }
    $arr[$i] = $o
  }
  $R.list.Lines = $arr; $R.list.Invalidate()
}

# Open: its part is shown, or about to be (placed first, shown after, so its words are not drawn in the wrong place)
function Test-RowOpen($rs) { return [bool]($rs.fix -and ($rs.fix.Visible -or $rs.opening)) }
# Scrolls so the whole row (open or not) is in view, if it can be.
function Show-ReviewRow($rs) {
  $R = $Script:Review; $l = $R.list
  $ln = @($R.lines | Where-Object { $_.rs -eq $rs })[0]; if (-not $ln) { return }
  $top = -$l.AutoScrollPosition.Y; $ch = $l.ClientSize.Height
  if ($ln.y -lt $top) { $l.AutoScrollPosition = New-Object System.Drawing.Point(0, $ln.y) }
  elseif ($ln.y + $ln.h -gt $top + $ch) { $l.AutoScrollPosition = New-Object System.Drawing.Point(0, [Math]::Max(0, [Math]::Min($ln.y, $ln.y + $ln.h - $ch))) }
  Update-ReviewLayout
  $l.Invalidate($true); $l.Update()       # drawn again once after the scroll, its open part too (no copied smear)
}

# UNUSED since 0.9.72 (the C# list and RefSmith.Btn draw it; no fallback): delete after the test
# A small button's picture, made once per words, size and state with the theme's own drawing (then only copied)
function Get-BtnImage([string]$text, [string]$kind, [int]$w, [int]$h, [bool]$hover, [bool]$down, [bool]$mini, $back) {
  # (the picture is the button's shape only: its words are drawn straight on the screen, so they stay crisp)
  $key = $kind + '|' + $w + '|' + $h + '|' + $hover + '|' + $down + '|' + $mini + '|' + $back.ToArgb()
  $img = $Script:BtnImages[$key]; if ($img) { return $img }
  # no see-through: Windows' text drawing needs a solid picture; at the screen's resolution, so the words are centred as on screen
  $img = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppRgb)
  $img.SetResolution([single](96 * $Scale), [single](96 * $Scale))
  $gr = [System.Drawing.Graphics]::FromImage($img)
  $fake = [pscustomobject]@{ Tag = @{ kind = $kind; hover = $hover; down = $down; mini = $mini }; Parent = [pscustomobject]@{ BackColor = $back }
    Enabled = $true; Width = $w; Height = $h; Text = ''; Focused = $false }
  try { & $PaintBtn $fake ([pscustomobject]@{ Graphics = $gr }) }
  catch { Add-Log ('A button could not be drawn: ' + $_.Exception.Message) }   # said, not hidden
  finally { $gr.Dispose() }
  $Script:BtnImages[$key] = $img
  return $img
}

# UNUSED since 0.9.72 (the C# list and RefSmith.Btn draw it; no fallback): delete after the test
# A small button's words, on the screen over its picture: centred in the button above its shadow; a small one's capitals
# in the middle (as the theme draws them)
function Draw-BtnWords($g, $r, [string]$text, [bool]$mini) {
  $sh = [Math]::Max(1, [int]($Ui.shadow * $Scale)); $h = $r.Height - $sh
  $font = $BtnFont; $ty = 0
  if ($mini) {
    $font = $MiniBtnFont; $ff = $font.FontFamily; $fs = $font.Style
    $lineH = $font.GetHeight($g); $em = $font.SizeInPoints * $g.DpiY / 72
    $ty = [int][Math]::Round($lineH / 2 - ($lineH * $ff.GetCellAscent($fs) / $ff.GetLineSpacing($fs)) + 0.7 * $em / 2)
  }
  [System.Windows.Forms.TextRenderer]::DrawText($g, $text, $font, (New-Object System.Drawing.Rectangle($r.X, ($r.Y + $ty), $r.Width, $h)), $BtnColors['normal'].fg, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, EndEllipsis, SingleLine, NoPrefix')
}

# UNUSED since 0.9.72 (the C# list and RefSmith.Btn draw it; no fallback): delete after the test
# Where each part of a line is (in the list's own place: y from the top of the whole list)
function Get-LineParts($ln) {
  $R = $Script:Review; $u = { param([double]$n) [int]($n * $Scale) }
  $p = @{}
  $x0 = & $u $Ui.margin; $w = $R.W; $y0 = $ln.y; $h = $ln.h
  switch ($ln.kind) {
    'head' {
      $g = $ln.g; $gd = $g.gd
      $p.box = New-Object System.Drawing.Rectangle($x0, $y0, $w, $h)
      $gy = $y0 + (& $u (($Ui.groupH - $Ui.textH) / 2)); $th = & $u $Ui.textH
      $x = $x0 + (& $u $Ui.pad)
      if ($gd.all) {
        $aw = (& $u $Ui.check) + (& $u $Ui.small) + [System.Windows.Forms.TextRenderer]::MeasureText('All', $Small).Width
        $p.all = New-Object System.Drawing.Rectangle($x, $gy, $aw, $th); $x += $aw + (& $u $Ui.pad)
      }
      $pt = $gd.title + '  ' + [string]$g.count
      $pw = [System.Windows.Forms.TextRenderer]::MeasureText($pt, $CountFont).Width + 2 * (& $u $Ui.small)
      $p.pill = New-Object System.Drawing.Rectangle($x, $gy, $pw, $th); $p.pillText = $pt; $x += $pw + (& $u $Ui.inner)
      $hf = $(if ($gd.key -eq 'need') { $SmallBold } else { $Small })
      $tw = [System.Windows.Forms.TextRenderer]::MeasureText([string]$g.headText, $hf).Width
      $p.text = New-Object System.Drawing.Rectangle($x, $gy, $tw, $th); $p.textFont = $hf
      if ($gd.key -eq 'need') { $p.arrow = New-Object System.Drawing.Rectangle(($x + $tw + (& $u $Ui.small)), ($y0 + (& $u (($Ui.groupH - $Ui.arrowH) / 2))), (& $u $Ui.arrowW), (& $u $Ui.arrowH)) }
      $ft = $(if ($g.collapsed) { 'Expand' } else { 'Collapse' }); $fw = [System.Windows.Forms.TextRenderer]::MeasureText($ft, $LinkFont).Width
      $p.fold = New-Object System.Drawing.Rectangle(($x0 + $w - (& $u $Ui.margin) - $fw), $gy, $fw, $th); $p.foldText = $ft
      if ($g.againVisible) {
        $agw = [System.Windows.Forms.TextRenderer]::MeasureText([string]$g.againText, $BtnFont).Width + 2 * (& $u $Ui.btnPadX)
        $p.again = New-Object System.Drawing.Rectangle(($p.fold.X - (& $u $Ui.pad) - $agw), ($y0 + (& $u (($Ui.groupH - $Ui.fieldH) / 2))), $agw, (& $u $Ui.fieldH))
      }
    }
    'more' {
      $g = $ln.g
      $p.box = New-Object System.Drawing.Rectangle($x0, $y0, $w, $h)
      $mt = $(if ($g.showAll) { 'Show fewer' } else { 'and ' + $g.left + ' more: show all' })
      $mw = [System.Windows.Forms.TextRenderer]::MeasureText($mt, $LinkFont).Width
      $p.more = New-Object System.Drawing.Rectangle(($x0 + (& $u $Ui.rowIndent)), ($y0 + (& $u (($Ui.smallBtnH - $Ui.textH) / 2))), $mw, (& $u $Ui.textH)); $p.moreText = $mt
    }
    'row' {
      $rs = $ln.rs; $open = Test-RowOpen $rs
      if ($open) { $gp = & $u $Ui.openGap; $x0 += $gp; $w -= 2 * $gp; $y0 += $gp; $h -= 2 * $gp }
      $p.open = $open
      $p.box = New-Object System.Drawing.Rectangle($x0, $y0, $w, $h)
      $th = & $u $Ui.textH
      if ($rs.group -ne 'skip' -and $rs.group -ne 'added') { $p.chk = New-Object System.Drawing.Rectangle(($x0 + (& $u $Ui.pad)), ($y0 + (& $u $Ui.small)), (& $u $Ui.check), $th) }
      if ($rs.chip) {
        $cw = [System.Windows.Forms.TextRenderer]::MeasureText([string]$rs.chip[0], $ChipFont).Width + 2 * (& $u $Ui.small)
        $p.chip = New-Object System.Drawing.Rectangle(($x0 + $w - (& $u $Ui.margin) - $cw), ($y0 + (& $u $Ui.small)), $cw, $th)
      }
      $p.title = New-Object System.Drawing.Rectangle(($x0 + (& $u $Ui.rowIndent)), ($y0 + (& $u $Ui.small)), ($w - (& $u ($Ui.rowIndent + $Ui.formLabelW))), $th)
      $sy = $y0 + (& $u ($Ui.small + $Ui.textH + $Ui.hair)); $sh = & $u $Ui.miniBtnH
      $key = [string]$w
      if ($rs.fileWKey -ne $key -or $null -eq $rs.fileW) { $rs.fileW = [Math]::Min(([System.Windows.Forms.TextRenderer]::MeasureText([string]$rs.fileText, $Small).Width + (& $u $Ui.hair)), [int]($w * $Ui.fileShare)); $rs.fileWKey = $key }
      $p.file = New-Object System.Drawing.Rectangle(($x0 + (& $u $Ui.rowIndent)), $sy, $rs.fileW, $sh)
      $x = $p.file.Right
      $mw = { param([string]$t) [System.Windows.Forms.TextRenderer]::MeasureText($t, $MiniBtnFont).Width + 2 * (& $u $Ui.miniPadX) }
      if ($rs.f.path) { $x += & $u $Ui.pad; $bw = & $mw 'PDF'; $p.pdf = New-Object System.Drawing.Rectangle($x, $sy, $bw, $sh); $x += $bw }
      if ($rs.showScholar) { $x += & $u $Ui.inner; $bw = & $mw 'Google Scholar'; $p.sch = New-Object System.Drawing.Rectangle($x, $sy, $bw, $sh); $x += $bw }
      if ($rs.clickable) {
        $x += & $u $Ui.pad
        $gt = $(if ($IconFont) { [string][char]$(if ($rs.toggleState -eq 'Close') { 0xE70E } else { 0xE70D }) } else { [string]$rs.toggleState })
        $gf = $(if ($IconFont) { $IconFont } else { $LinkFont })
        $p.tog = New-Object System.Drawing.Rectangle($x, $sy, ([System.Windows.Forms.TextRenderer]::MeasureText($gt, $gf).Width), $sh); $p.togText = $gt; $p.togFont = $gf
      }
      if ($rs.missText) { $p.miss = New-Object System.Drawing.Rectangle(($x0 + (& $u $Ui.rowIndent)), ($y0 + (& $u ($Ui.small + $Ui.textH + $Ui.hair + $Ui.miniBtnH + 2 * $Ui.hair))), ($w - (& $u ($Ui.rowIndent + $Ui.margin))), $th) }
    }
  }
  return $p
}

# Draws the lines on screen (only those the window asks for).
# UNUSED since 0.9.72 (the C# list and RefSmith.Btn draw it; no fallback): delete after the test
function Paint-ReviewList($s, $e) {
  $R = $Script:Review; if (-not $R -or -not $R.lines) { return }
  $g = $e.Graphics; $oy = $s.AutoScrollPosition.Y
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $top = $e.ClipRectangle.Top - $oy; $bot = $e.ClipRectangle.Bottom - $oy
  $u = { param([double]$n) [int]($n * $Scale) }
  $at = { param($r) New-Object System.Drawing.Rectangle($r.X, ($r.Y + $oy), $r.Width, $r.Height) }   # from the list's place to the screen
  $tf = [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, EndEllipsis, SingleLine, NoPrefix, NoPadding'
  $pen = New-Object System.Drawing.Pen($Line, [single]$Px)
  $slack = & $u ($Ui.openGap + 4)
  foreach ($ln in $R.lines) {
    if ($ln.y + $ln.h + $slack -lt $top) { continue }
    if ($ln.y - $slack -gt $bot) { break }
    $p = Get-LineParts $ln
    switch ($ln.kind) {
      'head' {
        $gg = $ln.g; $gd = $gg.gd; $b = & $at $p.box
        $br = New-Object System.Drawing.SolidBrush($gd.tint); $g.FillRectangle($br, $b); $br.Dispose()
        $g.DrawRectangle($pen, $b.X, $b.Y, $b.Width - $Px, $b.Height - $Px)
        if ($p.all) {
          $r = & $at $p.all
          $cs = switch ($gg.allState) { 'Checked' { 'CheckedNormal' } 'Mixed' { 'MixedNormal' } default { 'UncheckedNormal' } }
          if (-not $gg.allEnabled) { $cs = $cs -replace 'Normal', 'Disabled' }
          $gs = [System.Windows.Forms.CheckBoxRenderer]::GetGlyphSize($g, [System.Windows.Forms.VisualStyles.CheckBoxState]::UncheckedNormal)
          [System.Windows.Forms.CheckBoxRenderer]::DrawCheckBox($g, (New-Object System.Drawing.Point($r.X, ($r.Y + [int](($r.Height - $gs.Height) / 2)))), [System.Windows.Forms.VisualStyles.CheckBoxState]$cs)
          [System.Windows.Forms.TextRenderer]::DrawText($g, 'All', $Small, (New-Object System.Drawing.Rectangle(($r.X + $gs.Width + (& $u $Ui.small)), $r.Y, $r.Width, $r.Height)), $Muted, $tf)
        }
        $r = & $at $p.pill
        $br = New-Object System.Drawing.SolidBrush($gd.bg); $g.FillRectangle($br, $r); $br.Dispose()
        [System.Windows.Forms.TextRenderer]::DrawText($g, $p.pillText, $CountFont, $r, $gd.fg, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, NoPrefix')
        [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$gg.headText, $p.textFont, (& $at $p.text), $(if ($gd.key -eq 'need') { $Navy } else { $Muted }), $tf)
        if ($p.arrow) {
          $r = & $at $p.arrow
          $ap = New-Object System.Drawing.Pen($Navy, [single](2 * $Scale)); $ap.StartCap = 'Round'; $ap.EndCap = 'Round'; $ap.LineJoin = 'Round'
          $cx = [single]($r.X + $r.Width / 2); $tip = [single]($r.Bottom - 3 * $Scale); $hw = [single](4.5 * $Scale)
          $g.DrawLine($ap, $cx, [single]($r.Y + 2 * $Scale), $cx, $tip)
          $g.DrawLines($ap, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(($cx - $hw), ($tip - $hw))), (New-Object System.Drawing.PointF($cx, $tip)), (New-Object System.Drawing.PointF(($cx + $hw), ($tip - $hw)))))
          $ap.Dispose()
        }
        if ($p.again) {
          $hot = ([string]$R.hotKey -eq ('again|' + $gg.key)); $dn = ($hot -and [string]$R.pressKey -eq ('again|' + $gg.key))
          $r = & $at $p.again; $g.DrawImage((Get-BtnImage ([string]$gg.againText) 'normal' $r.Width $r.Height $hot $dn $false $gd.tint), $r); Draw-BtnWords $g $r ([string]$gg.againText) $false
        }
        [System.Windows.Forms.TextRenderer]::DrawText($g, $p.foldText, $LinkFont, (& $at $p.fold), $Navy2, $tf)
      }
      'more' {
        $b = & $at $p.box
        $g.FillRectangle([System.Drawing.Brushes]::White, $b)
        $g.DrawLine($pen, $b.X, $b.Y, $b.X, $b.Bottom); $g.DrawLine($pen, ($b.Right - $Px), $b.Y, ($b.Right - $Px), $b.Bottom); $g.DrawLine($pen, $b.X, ($b.Bottom - $Px), $b.Right, ($b.Bottom - $Px))
        [System.Windows.Forms.TextRenderer]::DrawText($g, $p.moreText, $LinkFont, (& $at $p.more), $Navy2, $tf)
      }
      'row' {
        $rs = $ln.rs; $b = & $at $p.box
        if ($p.open) {
          # the open row: a raised card (approved G4): a soft shadow, white, an edge all round
          for ($k = 4; $k -ge 1; $k--) {
            $sb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb([int]($BtnShadow.A * (5 - $k) / 10), $BtnShadow))
            $g.FillRectangle($sb, ($b.X - [int]($k * $Scale / 2)), ($b.Y - [int]($k * $Scale / 2) + [int](2 * $Scale)), ($b.Width + [int]($k * $Scale)), ($b.Height + [int]($k * $Scale))); $sb.Dispose()
          }
          $g.FillRectangle([System.Drawing.Brushes]::White, $b)
          $g.DrawRectangle($pen, $b.X, $b.Y, $b.Width - $Px, $b.Height - $Px)
        } else {
          # the rows of a group read as one box: edges at the sides and the bottom
          $g.FillRectangle([System.Drawing.Brushes]::White, $b)
          $g.DrawLine($pen, $b.X, $b.Y, $b.X, $b.Bottom); $g.DrawLine($pen, ($b.Right - $Px), $b.Y, ($b.Right - $Px), $b.Bottom); $g.DrawLine($pen, $b.X, ($b.Bottom - $Px), $b.Right, ($b.Bottom - $Px))
        }
        if ($p.chk) {
          $r = & $at $p.chk
          $hot = ([string]$R.hotKey -eq ('chk|' + $rs.id))
          $cs = $(if ($rs.checked) { 'Checked' } else { 'Unchecked' }) + $(if (-not $rs.canCheck) { 'Disabled' } elseif ($hot) { 'Hot' } else { 'Normal' })
          $gs = [System.Windows.Forms.CheckBoxRenderer]::GetGlyphSize($g, [System.Windows.Forms.VisualStyles.CheckBoxState]::UncheckedNormal)
          [System.Windows.Forms.CheckBoxRenderer]::DrawCheckBox($g, (New-Object System.Drawing.Point($r.X, ($r.Y + [int](($r.Height - $gs.Height) / 2)))), [System.Windows.Forms.VisualStyles.CheckBoxState]$cs)
        }
        [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$rs.titleText, $SemiBold, (& $at $p.title), $rs.titleColor, $tf)
        if ($p.chip) {
          $r = & $at $p.chip
          $br = New-Object System.Drawing.SolidBrush($rs.chip[1]); $g.FillRectangle($br, $r); $br.Dispose()
          [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$rs.chip[0], $ChipFont, $r, $rs.chip[2], [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, NoPrefix')
        }
        [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$rs.fileText, $Small, (& $at $p.file), $Muted, $tf)
        foreach ($bk in @(@('pdf', 'PDF'), @('sch', 'Google Scholar'))) {
          if (-not $p[$bk[0]]) { continue }
          $k = [string]$bk[0] + '|' + $rs.id
          $hot = ([string]$R.hotKey -eq $k); $dn = ($hot -and [string]$R.pressKey -eq $k)
          $r = & $at $p[$bk[0]]; $g.DrawImage((Get-BtnImage $bk[1] 'normal' $r.Width $r.Height $hot $dn $true ([System.Drawing.Color]::White)), $r); Draw-BtnWords $g $r $bk[1] $true
        }
        if ($p.tog) { [System.Windows.Forms.TextRenderer]::DrawText($g, $p.togText, $p.togFont, (& $at $p.tog), $Navy2, [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, NoPrefix, NoPadding') }
        if ($p.miss) { [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$rs.missText, $SemiBold, (& $at $p.miss), $WarnText, $tf) }
        if ($R.keys -and $R.cur -and $R.cur.id -eq $rs.id -and $s.Focused) { [System.Windows.Forms.ControlPaint]::DrawFocusRectangle($g, [System.Drawing.Rectangle]::Inflate($b, -[int](2 * $Scale), -[int](2 * $Scale))) }
      }
    }
  }
  $pen.Dispose()
}

# A part as plain words, e.g. "pdf|12" (row 12's PDF button) or "again|need": hover and press are compared by these
function Get-HitKey($h) { if (-not $h) { return '' }; return [string]$h.part + '|' + $(if ($h.rs) { [string]$h.rs.id } else { [string]$h.g.key }) }
# What is under the mouse: @{ part; rs or g } (parts: all, fold, again, more, chk, pdf, sch, tog, title, file, row)
# UNUSED since 0.9.72 (the C# list and RefSmith.Btn draw it; no fallback): delete after the test
function Get-ReviewHit($s, [int]$x, [int]$y) {
  $R = $Script:Review; if (-not $R) { return $null }
  $vy = $y - $s.AutoScrollPosition.Y; $pt = New-Object System.Drawing.Point($x, $vy)
  foreach ($ln in $R.lines) {
    if ($vy -lt $ln.y -or $vy -ge $ln.y + $ln.h) { continue }
    $p = Get-LineParts $ln
    switch ($ln.kind) {
      'head' { foreach ($k in 'all', 'again', 'fold') { if ($p[$k] -and $p[$k].Contains($pt)) { return @{ part = $k; g = $ln.g; rs = $null } } }; return $null }
      'more' { if ($p.more -and $p.more.Contains($pt)) { return @{ part = 'more'; g = $ln.g; rs = $null } }; return $null }
      'row' {
        if (-not $p.box.Contains($pt)) { return $null }
        foreach ($k in 'chk', 'pdf', 'sch', 'tog', 'title', 'file') { if ($p[$k] -and $p[$k].Contains($pt)) { return @{ part = $k; rs = $ln.rs; g = $null } } }
        return @{ part = 'row'; rs = $ln.rs; g = $null }
      }
    }
  }
  return $null
}

# The mouse moved: what it is over is drawn as hovered, with a hand where it can be clicked and its tip.
# UNUSED since 0.9.72 (the C# list and RefSmith.Btn draw it; no fallback): delete after the test
function Update-ReviewHot($s, [int]$x, [int]$y) {
  $R = $Script:Review; if (-not $R) { return }
  $h = Get-ReviewHit $s $x $y
  $key = Get-HitKey $h
  if ($key -eq [string]$R.hotKey) { return }
  Set-ReviewHover $s $h
  $click = $false
  if ($h) {
    switch ($h.part) {
      'pdf' { $click = $true; $tip = 'Open the PDF' }
      'sch' { $click = $true; $tip = 'Search Google Scholar' }
      'tog' { $click = $true; $tip = [string]$h.rs.toggleState }
      'file' { $click = $h.rs.clickable; $tip = [string]$h.rs.fileText }
      'title' { $click = $h.rs.clickable; if ($h.rs.failed) { $tip = [string]$h.rs.titleText } }
      'chk' { $click = ($h.rs.canCheck) }
      'row' { $click = $h.rs.clickable }
      'all' { $click = [bool]$h.g.allEnabled }
      default { $click = $true }
    }
  }
  $s.Cursor = $(if ($click) { $HandCursor } else { [System.Windows.Forms.Cursors]::Default })
  $s.Invalidate()
}
# What the mouse is over now: kept, and its tip shown (the list draws the hover and sets the hand itself)
function Set-ReviewHover($s, $h) {
  $R = $Script:Review; if (-not $R) { return }
  $R.hot = $h; $R.hotKey = Get-HitKey $h
  $tip = ''
  if ($h) { switch ($h.part) { 'pdf' { $tip = 'Open the PDF' } 'sch' { $tip = 'Search Google Scholar' } 'tog' { $tip = [string]$h.rs.toggleState } 'file' { $tip = [string]$h.rs.fileText } 'title' { if ($h.rs.failed) { $tip = [string]$h.rs.titleText } } } }
  if ($Script:Tips.GetToolTip($s) -ne $tip) { $Script:Tips.SetToolTip($s, $tip) }
}

# The row under the mouse: its two real buttons are placed over the drawn ones (hidden when it has none, or on scrolling)
# UNUSED since 0.9.72 (the C# list and RefSmith.Btn draw it; no fallback): delete after the test
function Show-RowButtons($rs) {
  $R = $Script:Review; if (-not $R -or -not $R.ovPdf) { return }
  if ($R.ovPdf.Tag.rs -and $R.ovPdf.Tag.rs.id -eq $rs.id -and ($R.ovPdf.Visible -or $R.ovSch.Visible)) { return }
  $ln = @($R.lines | Where-Object { $_.kind -eq 'row' -and $_.rs.id -eq $rs.id })[0]
  if (-not $ln) { Hide-RowButtons; return }
  if ($R.cs) { $ix = [Array]::IndexOf(@($R.lines), $ln); $p = @{ pdf = $R.list.PartRect($ix, 'pdf'); sch = $R.list.PartRect($ix, 'sch') } } else { $p = Get-LineParts $ln }
  $oy = $R.list.AutoScrollPosition.Y
  foreach ($pair in @(@($R.ovPdf, 'pdf'), @($R.ovSch, 'sch'))) {
    $b = $pair[0]; $r = $p[$pair[1]]
    $b.Tag.rs = $rs; $b.Tag.hover = $false; $b.Tag.down = $false
    if ($r -and -not $r.IsEmpty) { $b.SetBounds($r.X, ($r.Y + $oy), $r.Width, $r.Height); $b.Visible = $true; $b.BringToFront() } else { $b.Visible = $false }
  }
}
# UNUSED since 0.9.72 (the C# list and RefSmith.Btn draw it; no fallback): delete after the test
function Hide-RowButtons {
  $R = $Script:Review; if (-not $R -or -not $R.ovPdf) { return }
  foreach ($b in $R.ovPdf, $R.ovSch) { if ($b.Visible) { $b.Visible = $false }; $b.Tag.rs = $null }
}

# A click on a part of the list
function Invoke-ReviewHit($h) {
  $R = $Script:Review
  switch ($h.part) {
    'all' { $g = $h.g; if (-not $g.allEnabled) { return }; $off = @($g.rows | Where-Object { $_.canCheck -and $_.f.action -ne 'remove' -and -not $_.checked }).Count; Set-GroupSelected $g ($off -gt 0) }
    'fold' { $h.g.collapsed = -not $h.g.collapsed; Set-GroupView $h.g }
    'again' { if ($R.checking) { $R.stopCheck = $true } else { Invoke-CheckAgain $h.g } }
    'more' { $h.g.showAll = -not $h.g.showAll; Set-GroupView $h.g }
    'chk' { $rs = $h.rs; $R.cur = $rs; if ($rs.canCheck) { $rs.checked = -not $rs.checked; Update-ReviewCounts } }
    'pdf' { $p = [string]$h.rs.f.path; if (Test-Path -LiteralPath $p) { try { Start-Process -FilePath $p } catch { [void](Show-Message @($R.dialog, ('Could not open it: ' + $_.Exception.Message), $AppName)) } } }
    'sch' { Start-Process ('https://scholar.google.com/scholar?q=' + [Uri]::EscapeDataString((Get-ScholarQuery $h.rs.f))) }
    default { $R.cur = $h.rs; if ($h.rs.clickable) { Switch-Fix $h.rs } }   # the whole row opens it (its words too), not only the arrow
  }
}

# ---- fixing one row
function Switch-Fix($rs) {
  if (-not $rs.clickable) { return }
  if ($rs.group -eq 'lib') { Edit-LibRow $rs; return }   # In your library: its Edit form
  if ($rs.fix -and $rs.fix.Visible) { Close-Fix $rs; return }
  if ($Script:FixTarget -and $Script:FixTarget -ne $rs) { Close-Fix $Script:FixTarget }
  if ($rs.group -eq 'skip') {
    # a skipped duplicate: its comparison, made again each time it opens (at the list's width now)
    if ($rs.fix) { $Script:Review.list.Controls.Remove($rs.fix); $rs.fix.Dispose(); $rs.fix = $null }
    New-DupPanel $rs
  } else {
    if (-not $rs.fix) { New-FixPanel $rs }
    # a Ready row: the paper it found is shown first, so it can be read before adding
    if (-not $rs.addedCurrent -and $rs.f.action -eq 'add' -and $rs.f.itemJson) {
      $rs.addedCurrent = $true
      if (-not @(@($rs.f.candidates) | Where-Object { $_ -and $_.itemJson -eq $rs.f.itemJson }).Count) {
        $rs.f.candidates = @([pscustomobject]@{ label = $rs.f.label; itemJson = $rs.f.itemJson; score = 1.0 }) + @(@($rs.f.candidates) | Where-Object { $_ })
      }
    }
    if ($rs.open) { Open-FixWay $rs $rs.open }    # every time a row opens: no way open
    Update-FixPanel $rs
  }
  # placed under its row and scrolled into view first, then shown (so its words are drawn once, in their place)
  $Script:FixTarget = $rs; $rs.opening = $true; $rs.toggleState = 'Close'
  Set-FixLayout $rs; Update-ReviewLayout
  Show-ReviewRow $rs
  $rs.fix.Visible = $true; $rs.opening = $false
  $Script:Review.list.Invalidate($true); $Script:Review.list.Update()
}
function Close-Fix($rs) {
  if ($rs.fix) { $rs.fix.Visible = $false }
  $rs.toggleState = Get-ClosedToggle $rs
  if ($Script:FixTarget -eq $rs) { $Script:FixTarget = $null }
  Update-ReviewLayout
}

# ======== OLD review list (a panel per row), UNUSED since 0.9.63 (replaced by the drawn list above).
# Kept, renamed with "Old", only until the new list is tested: then delete this whole block.
# (Also unused since 0.9.63, delete then too: New-MiniBtn in RefSmith-theme.ps1, and the StayList C# class.)
# Groups: Ready (found with confidence), Needs you (not sure, or nothing found), Skipped (nothing to do).
# A row opens to fix it: possible papers, a search box (DOI, PMID, link, title or words), a citation file
# (dropped, chosen, or downloaded while the row is open), typing it in, or removing it from the list.
# Returns @{ add = findings to add now; later = findings to keep in "To check"; done = waiting ones to take off the list }.

# The row's open / close icon: chevron down (Fix, or Change on a found one), chevron up (Close)
function Set-ToggleOld($rs, [string]$state) {
  if (-not $rs.toggle) { return }
  if ($IconFont) { $rs.toggle.Text = $(if ($state -eq 'Close') { [string][char]0xE70E } else { [string][char]0xE70D }) } else { $rs.toggle.Text = $state }
  $Script:Tips.SetToolTip($rs.toggle, $state)
}
function Set-ChipOld($label, [string]$text, $bg, $fg) {
  $label.Text = $text; $label.BackColor = $bg; $label.ForeColor = $fg; $label.Visible = [bool]$text
}
function Show-PdfReviewOld($findings, [string]$heading, [string]$subheading, $keepPdf = $null) {
  if ($null -eq $keepPdf) { $keepPdf = [bool]$chkKeepPdf.Checked }
  $d = New-Dialog 'RefSmith - review' 700 600
  $d.FormBorderStyle = 'Sizable'; $d.MaximizeBox = $true; $d.MinimumSize = (Sz ([int]($Ui.reviewW * 0.8)) ([int]($Ui.reviewH * 0.6))); $d.ShowInTaskbar = $true; $d.MinimizeBox = $true
  # in front when it opens, but not kept in front: an opened PDF must be able to sit beside or over it
  $d.TopMost = $true; $d.Add_Shown({ $this.Activate(); $this.TopMost = $false })
  $R = @{ rows = @(); groups = @{}; result = $null; dialog = $d; syncing = $false
    lib = (Get-CurrentLibrary); keep = [bool]$keepPdf; found = @($findings) }
  $Script:Review = $R

  # header, footer, and the scrolling list
  $hd = New-Object System.Windows.Forms.Panel; $hd.Dock = 'Top'; $hd.Size = New-Object System.Drawing.Size($d.ClientSize.Width, [int]($Ui.bandH * $Scale)); $hd.BackColor = $Navy
  $hd.Add_Paint($PaintNavyBand)
  $hd.Add_Resize({ $this.Invalidate() })
  $ht = New-Label $heading (Pt $Ui.margin ([int](($Ui.bandH - $Ui.textH - 2) / 2))) $null; $ht.AutoSize = $true; $ht.Font = $BandFont; $ht.ForeColor = [System.Drawing.Color]::White
  $ht.BackColor = [System.Drawing.Color]::Transparent; $hd.Controls.Add($ht)
  $hs = New-Label $subheading (Pt 0 ([int](($Ui.bandH - $Ui.textH) / 2) + $Ui.hair)) $null; $hs.AutoSize = $true; $hs.Font = $Small; $hs.ForeColor = $HeadText; $hs.BackColor = [System.Drawing.Color]::Transparent
  $hd.Controls.Add($hs); $hs.Left = $ht.Left + $ht.PreferredWidth + [int]($Ui.inner * $Scale)
  # the library it goes into: another can be chosen here (it becomes the library in use)
  $libs = @(Get-RecentLibraries); $R.libs = $libs   # (the list as shown: choosing one reorders the recent list)
  if ($libs.Count -gt 1) {
    $hs.Text = 'Library:'
    $lb = New-Object System.Windows.Forms.ComboBox; $lb.DropDownStyle = 'DropDownList'; $lb.Width = [int]($Ui.typeBoxW * $Scale); $lb.Font = $Small
    foreach ($lp in $libs) { [void]$lb.Items.Add((Get-LibraryName $lp)) }
    $lb.SelectedIndex = 0; $lb.Location = New-Object System.Drawing.Point(($hs.Left + $hs.PreferredWidth + [int]($Ui.small * $Scale)), [int]((($Ui.bandH - $Ui.fieldH) / 2) * $Scale))
    $lb.Add_SelectionChangeCommitted({
      $R = $Script:Review; $to = @($R.libs)[$this.SelectedIndex]
      if ($to -and $to -ne $R.lib) { $R.lib = $to; Set-RecentLibrary $to; Add-Log ('Library: "' + (Get-LibraryName $to) + '"'); Fill-LibraryBox }
    })
    $hd.Controls.Add($lb)
  }
  $hl = New-Object System.Windows.Forms.Panel; $hl.Dock = 'Top'; $hl.Height = [int]($Ui.goldLine * $Scale); $hl.BackColor = $Gold
  $ft = New-Object System.Windows.Forms.Panel; $ft.Dock = 'Bottom'; $ft.BackColor = $FooterBg
  # full width before its buttons are placed: buttons kept to the right edge are measured from the width it has now
  $ft.Size = New-Object System.Drawing.Size($d.ClientSize.Width, [int]($Ui.footH * $Scale))
  $ft.Add_Paint($PaintTopLine)
  $note = New-Label 'Anything not added waits in "Needs your attention". Closing this window loses nothing.' (Pt $Ui.margin $Ui.inner) (Sz $Ui.noteW ($Ui.footH - 2 * $Ui.inner))
  $note.Font = $Small; $note.ForeColor = $Muted; $note.AutoEllipsis = $false; $note.Anchor = 'Top, Left, Right'
  $btnLater = New-FootBtn 'Close'
  $Script:Tips.SetToolTip($btnLater, 'Close this window. Anything not added waits in "Needs your attention".')
  $btnAdd = New-Btn 'Add selected' (Pt 0 0) ([Math]::Max($Ui.dlgBtnW, (Get-BtnW 'Add 99 selected'))) 'primary'   # wide enough for its count
  $ft.Controls.Add($note); Set-FootButtons $ft @($btnLater, $btnAdd)
  $flow = $null; try { $flow = New-Object RefSmith.StayList } catch { if (-not $StayListError) { $StayListError = $_.Exception.Message } }
  if (-not $flow) {
    # said, not hidden: without it the list jumps when a row opens, and scrolling may smear
    Add-Log ('The review list without its own drawing (it may jump and smear): ' + $StayListError)
    $flow = New-Object System.Windows.Forms.FlowLayoutPanel
  }
  $flow.Dock = 'Fill'; $flow.FlowDirection = 'TopDown'; $flow.WrapContents = $false; $flow.AutoScroll = $true; $flow.BackColor = $Page
  $flow.Padding = New-Object System.Windows.Forms.Padding([int]($Ui.margin * $Scale), [int]($Ui.small * $Scale), [int]($Ui.margin * $Scale), [int]($Ui.pad * $Scale))
  $d.Controls.Add($flow); $d.Controls.Add($hl); $d.Controls.Add($hd); $d.Controls.Add($ft)
  $R.flow = $flow; $R.btnAdd = $btnAdd
  $R.width = { [int]($Script:Review.flow.ClientSize.Width - $Script:Review.flow.Padding.Horizontal - [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth) }

  # one group: a tinted heading with an "All" box, then its rows
  $R.groupDefs = @(
    @{ key = 'ready'; title = 'Ready'; text = 'Found with confidence'; bg = $OkBg; fg = $OkText; tint = $SoftBg; all = $true }
    @{ key = 'need'; title = 'Needs your attention'; text = 'Click a row below to fix it'; bg = $OpenGold; fg = $WarnDark; tint = $WarnBg; all = $true }
    @{ key = 'skip'; title = 'Skipped'; text = 'Nothing to do'; bg = $Slate; fg = $Navy; tint = $SoftBg; all = $false }
    @{ key = 'added'; title = 'Added'; text = 'Filed in Papers, in their folders'; bg = $Slate; fg = $Navy; tint = $SoftBg; all = $false }
  )
  foreach ($gd in $R.groupDefs) {
    $mine = @($findings | Where-Object { (Get-ReviewGroup $_) -eq $gd.key })
    if (-not $mine.Count) { continue }
    if ($gd.key -eq 'ready') { $mine = Get-WithSupplements $mine }
    $g = New-GroupHeader $gd -1
    foreach ($f in $mine) { [void](New-ReviewRow $f $gd.key $g) }
    Set-GroupView $g
  }
  $flow.Add_Resize({ $w = & $Script:Review.width; foreach ($c in $this.Controls) { $c.Width = $w - $(if ($c.Tag -is [hashtable] -and $c.Tag.raised) { 2 * [int]($Ui.openGap * $Scale) } else { 0 }) } })
  # the open row's soft shadow, on the list behind it (drawn again when the list scrolls)
  $flow.Add_Paint({ param($s, $e)
    $t = $Script:FixTarget; if (-not $t -or -not $t.raised -or $t.row.Parent -ne $s) { return }
    $r = $t.row.Bounds; $g = $e.Graphics
    for ($k = 4; $k -ge 1; $k--) {
      $a = [int]($BtnShadow.A * (5 - $k) / 10); $sb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($a, $BtnShadow))
      $g.FillRectangle($sb, ($r.X - [int]($k * $Scale / 2)), ($r.Y - [int]($k * $Scale / 2) + [int](2 * $Scale)), ($r.Width + [int]($k * $Scale)), ($r.Height + [int]($k * $Scale))); $sb.Dispose()
    } })
  # on scrolling, only the strips round the open row (where its shadow is) are drawn again, where it was and where it is
  # (only needed without RefSmith's own list, which Windows draws in one go)
  if ($flow.GetType().FullName -ne 'RefSmith.StayList') { $flow.Add_Scroll({ Update-OpenRowShadow $this }); $flow.Add_MouseWheel({ Update-OpenRowShadow $this }); Set-DoubleBuffered $flow }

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
          $rs.title.Text = 'Could not be finished: ' + $res.failed[$rs.f]; $rs.title.ForeColor = $Red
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
function New-GroupHeaderOld($gd, [int]$at) {
  $R = $Script:Review; $flow = $R.flow
  $g = @{ key = $gd.key; rows = @(); gd = $gd; collapsed = $false; showAll = $false }
  $gh = New-Object System.Windows.Forms.Panel
  $gh.Height = [int]($Ui.groupH * $Scale); $gh.Width = (& $R.width); $gh.BackColor = $gd.tint
  $gh.Margin = New-Object System.Windows.Forms.Padding(0, [int]($Ui.gap * $Scale), 0, 0)
  $gy = [int](($Ui.groupH - $Ui.textH) / 2)               # words in the middle of the heading
  $gh.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px)
    $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
  $x = $Ui.pad
  if ($gd.all) {
    $ca = New-Object System.Windows.Forms.CheckBox
    $ca.Text = 'All'; $ca.AutoSize = $true; $ca.Location = (Pt $Ui.pad $gy); $ca.Font = $Small; $ca.ForeColor = $Muted; $ca.BackColor = $gd.tint
    $ca.Tag = $g; $g.all = $ca
    $ca.Add_Click({ $g = $this.Tag; $off = @($g.rows | Where-Object { $_.chk -and $_.chk.Enabled -and $_.f.action -ne 'remove' -and -not $_.chk.Checked }).Count; Set-GroupSelected $g ($off -gt 0) })
    $gh.Controls.Add($ca); $x = $Ui.pad + [int]($ca.PreferredSize.Width / $Scale) + $Ui.pad
  }
  $pill = New-Label ($gd.title) (Pt $x $gy) $null
  $pill.AutoSize = $true; $pill.Font = $CountFont
  $pill.BackColor = $gd.bg; $pill.ForeColor = $gd.fg; $pill.Padding = New-Object System.Windows.Forms.Padding([int]($Ui.small * $Scale), 0, [int]($Ui.small * $Scale), [int]($Ui.hair * $Scale))
  $gh.Controls.Add($pill); $g.pill = $pill
  $gt = New-Label $gd.text (Pt 0 $gy) $null; $gt.AutoSize = $true; $gt.Font = $Small; $gt.ForeColor = $Muted; $gt.BackColor = $gd.tint
  if ($gd.key -eq 'need') { $gt.Font = $SmallBold; $gt.ForeColor = $Navy }   # what to do, so it is seen (each row says what it lacks)
  $gh.Controls.Add($gt); $g.text = $gt
  if ($gd.key -eq 'need') {
    # after the words, a drawn arrow pointing down at the rows (a line 2 units thick, round ends; the font's arrow is too thin)
    $ar = New-Object System.Windows.Forms.Panel; $ar.Size = (Sz $Ui.arrowW $Ui.arrowH); $ar.BackColor = $gd.tint; $ar.Top = [int](($Ui.groupH - $Ui.arrowH) / 2 * $Scale)
    $ar.Add_Paint({ param($s, $e) $g = $e.Graphics; $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
      $pen = New-Object System.Drawing.Pen($Navy, [single](2 * $Scale)); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
      $cx = [single]($s.Width / 2); $tip = [single]($s.Height - 3 * $Scale); $hw = [single](4.5 * $Scale)
      $g.DrawLine($pen, $cx, [single](2 * $Scale), $cx, $tip)
      $g.DrawLines($pen, [System.Drawing.PointF[]]@((New-Object System.Drawing.PointF(($cx - $hw), ($tip - $hw))), (New-Object System.Drawing.PointF($cx, $tip)), (New-Object System.Drawing.PointF(($cx + $hw), ($tip - $hw)))))
      $pen.Dispose() })
    $gh.Controls.Add($ar); $g.arrow = $ar
  }
  $fold = New-Link 'Collapse'; $fold.BackColor = $gd.tint; $fold.Anchor = 'Top, Right'; $fold.Tag = $g
  $gh.Controls.Add($fold); $fold.Location = New-Object System.Drawing.Point(($gh.Width - $fold.PreferredWidth - [int]($Ui.margin * $Scale)), [int]($gy * $Scale))
  $fold.Add_Click({ $this.Tag.collapsed = -not $this.Tag.collapsed; Set-GroupView $this.Tag })
  $g.fold = $fold
  if ($gd.key -eq 'need') {
    $ag = New-AutoBtn 'Check again' 0 ([int](($Ui.groupH - $Ui.fieldH) / 2)); $ag.Height = [int]($Ui.fieldH * $Scale); $ag.Anchor = 'Top, Right'; $ag.Tag.g = $g
    $ag.Left = $fold.Left - $ag.Width - [int]($Ui.pad * $Scale)
    $ag.Add_Click({ if ($Script:Review.checking) { $Script:Review.stopCheck = $true } else { Invoke-CheckAgain $this.Tag.g } })
    $gh.Controls.Add($ag); $g.again = $ag
  }
  $flow.Controls.Add($gh); if ($at -ge 0) { $flow.Controls.SetChildIndex($gh, $at) }
  $g.header = $gh
  $R.groups[$gd.key] = $g
  return $g
}

# "and N more: show all" under a long group (made when the group first grows past 6 rows).
function New-MorePanelOld($g) {
  $R = $Script:Review
  $more = New-Object System.Windows.Forms.Panel
  $more.Height = [int]($Ui.smallBtnH * $Scale); $more.Width = (& $R.width); $more.BackColor = [System.Drawing.Color]::White; $more.Margin = New-Object System.Windows.Forms.Padding(0)
  $more.Add_Paint($Script:PaintRowEdge)
  $ml = New-Link ''; $ml.Location = (Pt $Ui.rowIndent ([int](($Ui.smallBtnH - $Ui.textH) / 2))); $ml.Tag = $g
  $ml.Add_Click({ $this.Tag.showAll = -not $this.Tag.showAll; Set-GroupView $this.Tag })
  $more.Controls.Add($ml); $R.flow.Controls.Add($more)
  $last = 0; foreach ($rs in $g.rows) { $last = [Math]::Max($last, $R.flow.Controls.GetChildIndex($rs.row)) }
  $R.flow.Controls.SetChildIndex($more, $last + 1)
  $g.more = $more; $g.moreLink = $ml
}

# The heading's count and words, and whether Check again still has anything to do.
function Set-GroupHeadingOld($g, [string]$text) {
  $n = @($g.rows | Where-Object { $_.f.action -ne 'remove' }).Count
  $g.pill.Text = $g.gd.title + '  ' + $n
  if ($text) { $g.text.Text = $text }
  $g.text.Left = $g.pill.Left + $g.pill.PreferredWidth + [int]($Ui.inner * $Scale)
  if ($g.arrow) { $g.arrow.Left = $g.text.Left + $g.text.PreferredWidth + [int]($Ui.small * $Scale) }
  if ($g.again) { $g.again.Visible = @($g.rows | Where-Object { @('add', 'attach', 'remove') -notcontains $_.f.action }).Count -gt 0 }
}

# Check again (Needs you): reads those PDFs again; ones now found move to Ready, selected, marked "found now".
function Invoke-CheckAgainOld($g) {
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
function Move-RowToGroupOld($rs, [string]$key) {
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
    $rs.chip.Left = $rs.row.Width - $rs.chip.PreferredWidth - [int]($Ui.margin * $Scale)
  } finally { $flow.ResumeLayout($true) }
}

# Moves a row (now found) from Needs you to the top of Ready, selected and marked "found now".
function Move-RowToReadyOld($rs) {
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
    $rs.chip.Left = $rs.row.Width - $rs.chip.PreferredWidth - [int]($Ui.margin * $Scale)
    Set-Toggle $rs 'Change'
    if ($rs.chk) { $rs.chk.Enabled = $true; $R.syncing = $true; $rs.chk.Checked = $true; $R.syncing = $false }
    if (@($ready.rows).Count -gt 6 -and -not $ready.more) { New-MorePanel $ready }
  } finally { $flow.ResumeLayout($true) }
}

# Which rows of a group show: none when collapsed; else the first 6 unless "show all".
function Set-GroupViewOld($g) {
  $fl = $null; if ($Script:Review) { $fl = $Script:Review.flow; $fl.SuspendLayout() }   # one re-arrangement, not one per row
  try { Set-GroupRows $g } finally { if ($fl) { $fl.ResumeLayout($true) } }
}
function Set-GroupRowsOld($g) {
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
  $g.fold.Left = $g.fold.Parent.Width - $g.fold.PreferredWidth - [int]($Ui.margin * $Scale)
}

# a row's own height: two lines, or three with "Missing: ..."
function Get-RowBaseOld($rs) { if ($rs.miss -and $rs.miss.Visible) { return [int]($Ui.rowMissH * $Scale) } else { return [int]($Ui.rowH * $Scale) } }

# the thin edge round each row (the rows of a group read as one box)
$Script:PaintRowEdgeOld = { param($s, $e)
  $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $g = $e.Graphics
  if ($s.Tag -is [hashtable] -and $s.Tag.raised) { $g.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose(); return }   # an open row: a card, edge all round
  $g.DrawLine($pen, 0, 0, 0, $s.Height); $g.DrawLine($pen, $s.Width - $Px, 0, $s.Width - $Px, $s.Height)
  $g.DrawLine($pen, 0, $s.Height - $Px, $s.Width, $s.Height - $Px); $pen.Dispose()
}

function New-ReviewRowOld($f, [string]$group, $g) {
  $R = $Script:Review
  $w = & $R.width
  $row = New-Object System.Windows.Forms.Panel
  $row.Width = $w; $row.Height = [int]($Ui.rowH * $Scale); $row.BackColor = [System.Drawing.Color]::White; $row.Margin = New-Object System.Windows.Forms.Padding(0)
  $row.Add_Paint($Script:PaintRowEdge); Set-DoubleBuffered $row
  $row.Add_Resize({ $this.Invalidate() })   # drawn again when it grows or shrinks: no old bottom line left above an open panel
  $rs = @{ f = $f; group = $group; g = $g; row = $row; fix = $null; chk = $null }
  $row.Tag = $rs
  if ($group -ne 'skip') {
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Location = (Pt $Ui.pad $Ui.small); $chk.Size = (Sz $Ui.check $Ui.textH); $chk.Tag = $rs
    $chk.Checked = ($group -eq 'ready'); $chk.Enabled = @('add', 'attach') -contains $f.action
    $chk.Add_CheckedChanged({ if (-not $Script:Review.syncing) { Update-ReviewCounts } })
    $row.Controls.Add($chk); $rs.chk = $chk
  }
  $title = New-Label '' (Pt $Ui.rowIndent $Ui.small) (Sz ($w / $Scale - $Ui.rowIndent - $Ui.formLabelW) $Ui.textH); $title.Anchor = 'Top, Left, Right'; $title.Tag = $rs
  $row.Controls.Add($title); $rs.title = $title
  $chip = New-Label '' (Pt ($w / $Scale - $Ui.formLabelW + $Ui.rowIndent) $Ui.small) $null; $chip.AutoSize = $true; $chip.Anchor = 'Top, Right'
  $chip.Font = $ChipFont
  $chip.Padding = New-Object System.Windows.Forms.Padding([int]($Ui.small * $Scale), 0, [int]($Ui.small * $Scale), 0)
  $row.Controls.Add($chip); $rs.chip = $chip
  $sub = New-Object System.Windows.Forms.FlowLayoutPanel
  $sub.Location = (Pt $Ui.rowIndent ($Ui.small + $Ui.textH + $Ui.hair)); $sub.AutoSize = $false; $sub.Size = New-Object System.Drawing.Size([int]($w - ($Ui.rowIndent + $Ui.margin) * $Scale), [int]($Ui.miniBtnH * $Scale))
  $sub.Anchor = 'Top, Left, Right'; $sub.WrapContents = $false; $sub.BackColor = [System.Drawing.Color]::White
  $file = New-Object System.Windows.Forms.Label; $file.AutoSize = $true; $file.Font = $Small; $file.ForeColor = $Muted; $file.Margin = New-Object System.Windows.Forms.Padding(0)
  $file.AutoSize = $false; $file.AutoEllipsis = $true; $file.Height = [int]($Ui.check * $Scale)
  $file.Margin = New-Object System.Windows.Forms.Padding(0, [int](($Ui.miniBtnH - $Ui.check) / 2 * $Scale), 0, 0)   # in the middle of the small buttons' height
  $sub.Controls.Add($file); $rs.file = $file
  if ($f.path) {   # a reference with no PDF has nothing to open
    $open = New-MiniBtn 'PDF' 'Open the PDF'; $open.Tag.rs = $rs
    $open.Margin = New-Object System.Windows.Forms.Padding([int]($Ui.pad * $Scale), 0, 0, 0)
    $open.Add_Click({ $p = $this.Tag.rs.f.path; if (Test-Path -LiteralPath $p) { try { Start-Process -FilePath $p } catch { [void](Show-Message @($Script:Review.dialog, ('Could not open it: ' + $_.Exception.Message), $AppName)) } } })
    $sub.Controls.Add($open)
  }
  if ($group -eq 'need') {
    $sch = New-MiniBtn 'Google Scholar' 'Search Google Scholar'; $sch.Tag.rs = $rs; $rs.scholar = $sch
    $sch.Margin = New-Object System.Windows.Forms.Padding([int]($Ui.inner * $Scale), 0, 0, 0)
    $sch.Add_Click({ Start-Process ('https://scholar.google.com/scholar?q=' + [Uri]::EscapeDataString((Get-ScholarQuery $this.Tag.rs.f))) })
    $sub.Controls.Add($sch)
  }
  if ($group -ne 'skip') {
    $tg = New-IconLink ([char]0xE70D) 'Fix'; $tg.Tag = $rs
    $tg.Add_Click({ Switch-Fix $this.Tag })
    $sub.Controls.Add($tg); $rs.toggle = $tg; Set-Toggle $rs $(if ($group -eq 'need') { 'Fix' } else { 'Change' })
  }
  $row.Controls.Add($sub)
  $miss = New-Label '' (Pt $Ui.rowIndent ($Ui.small + $Ui.textH + $Ui.hair + $Ui.miniBtnH + 2 * $Ui.hair)) $null; $miss.Font = $SemiBold; $miss.ForeColor = $WarnText; $miss.Visible = $false; $miss.Tag = $rs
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
function Set-RowTextOld($rs) {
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
  $rs.file.Width = [Math]::Min($rs.file.PreferredWidth + [int]($Ui.hair * $Scale), [int]($rs.row.Width * $Ui.fileShare))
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
  $rs.chip.Left = $rs.row.Width - $rs.chip.PreferredWidth - [int]($Ui.margin * $Scale)
  if ($rs.chk) { $rs.chk.Enabled = $fixed }
}

function Set-GroupSelectedOld($g, [bool]$on) {
  $R = $Script:Review; $R.syncing = $true
  foreach ($rs in $g.rows) { if ($rs.chk -and $rs.chk.Enabled -and $rs.f.action -ne 'remove') { $rs.chk.Checked = $on } }
  $R.syncing = $false; Update-ReviewCounts
}

function Update-ReviewCountsOld {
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
function Switch-FixOld($rs) {
  if ($rs.group -eq 'added') { return }
  if ($rs.fix -and $rs.fix.Visible) { Close-Fix $rs; return }
  if ($Script:FixTarget -and $Script:FixTarget -ne $rs) { Close-Fix $Script:FixTarget }
  Set-RowRaised $rs $true
  if (-not $rs.fix) { New-FixPanel $rs }
  # a Ready row: the paper it found is shown first, so it can be read before adding
  if (-not $rs.addedCurrent -and $rs.f.action -eq 'add' -and $rs.f.itemJson) {
    $rs.addedCurrent = $true
    if (-not @(@($rs.f.candidates) | Where-Object { $_ -and $_.itemJson -eq $rs.f.itemJson }).Count) {
      $rs.f.candidates = @([pscustomobject]@{ label = $rs.f.label; itemJson = $rs.f.itemJson; score = 1.0 }) + @(@($rs.f.candidates) | Where-Object { $_ })
    }
  }
  if ($rs.open) { Open-FixWay $rs $rs.open }    # every time a row opens: no way open
  Update-FixPanel $rs
  $rs.fix.Visible = $true; $Script:FixTarget = $rs
  Set-Toggle $rs 'Close'
  Set-FixLayout $rs
  $fl = $Script:Review.flow
  try { $fl.AllowJump = $true } catch { }
  $fl.ScrollControlIntoView($rs.row)
  try { $fl.AllowJump = $false } catch { }
}
# The list scrolled: the area round the open row is drawn again (where its shadow was, and where it is now), not the
# whole list
function Update-OpenRowShadowOld($flow) {
  $t = $Script:FixTarget
  $was = $Script:Review.shadowRect
  if ($was) { $flow.Invalidate($was, $false) }
  if ($t -and $t.raised -and $t.row.Parent -eq $flow) {
    $m = [int](($Ui.openGap) * $Scale)
    $r = [System.Drawing.Rectangle]::Inflate($t.row.Bounds, $m, $m)
    $flow.Invalidate($r, $false); $Script:Review.shadowRect = $r
  } else { $Script:Review.shadowRect = $null }
}
# An open row is a raised card: $Ui.openGap of space round it, an edge all round, a soft shadow (approved G4)
function Set-RowRaisedOld($rs, [bool]$on) {
  $gap = [int]($Ui.openGap * $Scale)
  $rs.raised = $on
  $rs.row.Margin = $(if ($on) { New-Object System.Windows.Forms.Padding($gap) } else { New-Object System.Windows.Forms.Padding(0) })
  $rs.row.Width = (& $Script:Review.width) - $(if ($on) { 2 * $gap } else { 0 })
  $rs.row.Invalidate(); $Script:Review.flow.Invalidate(); $Script:Review.shadowRect = $null
}
function Close-FixOld($rs) {
  if ($rs.fix) { $rs.fix.Visible = $false }
  if ($rs.raised) { Set-RowRaised $rs $false }
  $rs.row.Height = Get-RowBase $rs
  Set-Toggle $rs $(if ($rs.group -eq 'need' -and @('add', 'attach') -notcontains $rs.f.action) { 'Fix' } else { 'Change' })
  if ($Script:FixTarget -eq $rs) { $Script:FixTarget = $null }
}

# ======== end of the OLD review list

# ---- a skipped row, opened (approved 0.9.80, layout C): why it was skipped, in one line; then the two copies side by
# side, as a table in a box ($FixLine): THIS PDF (SKIPPED), and KEPT (the other PDF added at the same time) or IN YOUR
# LIBRARY; rows File, Location (its folder, or "Library: name"), Title, Authors, Journal, Year, Volume, Pages / article no.,
# DOI (a value that differs from the other copy's: amber); then "See the reference:" with Open PDF, PubMed (when there
# is a PMID) and Google Scholar under each copy, and Publisher page in its own row, centred between the two groups of
# buttons. Only to look at: nothing to tick. Each row $Ui.lineH high, a line ($Line) between rows.
# The fields of a finding to compare: its reference (found, or in the library), else what was read from the PDF
function ConvertTo-CompareFields($fo) {
  return @{ title = [string]$fo.title; author = (([string]$fo.author -split "`r?`n" | Where-Object { $_.Trim() }) -join '; ')
    journal = [string]$fo.'container-title'; year = [string]$fo.year; volume = [string]$fo.volume; page = [string]$fo.page; doi = [string]$fo.DOI; pmid = [string]$fo.PMID }
}
function Get-FindingFields($f, [string]$libText) {
  $fo = $null
  try {
    if ($f.itemJson) { $fo = ConvertFrom-Json (Invoke-Reader 'rsFieldsOfItem' @([string]$f.itemJson)) }
    elseif ($f.clues) { $fo = $null }
    elseif ($f.id -and $libText) { $fo = ConvertFrom-Json (Invoke-Reader 'rsItemFields' @($libText, [string]$f.id)) }
  } catch { Add-Log ('Could not read the fields of ' + [string]$f.name + ': ' + $_.Exception.Message) }
  if ($fo -and -not $fo.error) { return (ConvertTo-CompareFields $fo) }
  if ($f.clues) { return @{ title = [string]$f.clues.title; author = [string]$f.clues.author; journal = ''; year = [string]$f.clues.year; volume = ''; page = ''; doi = [string]$f.clues.doi; pmid = '' } }
  return $null
}
function New-DupPanel($rs) {
  $R = $Script:Review; $f = $rs.f; $u = { param([double]$n) [int]($n * $Scale) }
  $libText = ''; try { $libText = [string](Read-TextFile $R.lib) } catch { Add-Log ('Could not read the library: ' + $_.Exception.Message) }
  $d = $(if ($f.PSObject.Properties['dupOf']) { $f.dupOf } else { $null })
  $where = $(if ($d) { [string]$d.where } else { '' }); $how = $(if ($d) { [string]$d.how } else { '' })
  # the other copy
  $oF = $null; $oPdf = ''; $oName = ''; $oLoc = ''
  if ($where -eq 'library') {
    $oid = $(if ([string]$d.id) { [string]$d.id } else { [string]$f.id })
    $info = ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @($libText, $oid))
    $ofo = $null; try { $ofo = ConvertFrom-Json (Invoke-Reader 'rsItemFields' @($libText, $oid)) } catch { Add-Log ('Could not read the library reference: ' + $_.Exception.Message) }
    if ($ofo -and -not $ofo.error) { $oF = ConvertTo-CompareFields $ofo }
    if ([string]$info.pdf) { $oPdf = Join-Path (Split-Path -Parent $R.lib) ([string]$info.pdf -replace '/', '\') }
    $oName = $(if ($oPdf) { Split-Path -Leaf $oPdf } else { 'no PDF kept' })
    $oLoc = 'Library: ' + (Get-LibraryName $R.lib); $head2 = 'IN YOUR LIBRARY'
  } else {
    $k = $null; if ($d -and [string]$d.path) { $k = @(@($R.found) | Where-Object { $_ -and [string]$_.path -eq [string]$d.path })[0] }
    if ($k) { $oF = Get-FindingFields $k $libText }
    if ($d) { $oPdf = [string]$d.path }
    if ($oPdf) { $oName = Split-Path -Leaf $oPdf; $oLoc = Split-Path -Parent $oPdf }
    $head2 = 'KEPT'
  }
  # this PDF: the same file has the same paper as the other copy; else its reference, or what was read from it
  $tF = $(if ($how -eq 'file') { $oF } else { Get-FindingFields $f $libText })
  $tLoc = $(if ($f.path) { Split-Path -Parent ([string]$f.path) } else { '' })
  $byWhat = switch ($how) { 'file' { 'same file' } 'doi' { 'same DOI' } 'title' { 'same title' } default { '' } }
  $reason = $(if ($where -eq 'library') { 'Skipped: this paper is already in your library' + $(if ($byWhat) { ' (' + $byWhat + ').' } else { '.' }) }
    elseif ($where -eq 'batch' -and $how -eq 'file') { 'Skipped: another PDF added at the same time is the same file.' }
    elseif ($where -eq 'batch') { 'Skipped: another PDF added at the same time is the same paper' + $(if ($byWhat) { ' (' + $byWhat + ').' } else { '.' }) }
    else { 'Skipped: ' + [string]$f.note + '.' })

  $fw = [int]($R.W - ($Ui.rowIndent + $Ui.margin) * $Scale)
  $p = New-Object RefSmith.BufferedPanel
  $p.Location = New-Object System.Drawing.Point(0, 0); $p.Width = $fw; $p.BackColor = $White; $p.Visible = $false
  $iw = [int]($fw - 2 * $Ui.pad * $Scale)
  $y = & $u $Ui.inner
  $rl = New-Label $reason (Pt $Ui.pad 0) $null; $rl.AutoSize = $false; $rl.AutoEllipsis = $true; $rl.UseMnemonic = $false
  $rl.Top = $y; $rl.Width = $iw; $rl.Height = & $u $Ui.textH; $rl.Font = $Bold; $rl.ForeColor = $Navy; $rl.BackColor = $White
  $p.Controls.Add($rl); $y += & $u ($Ui.textH + $Ui.inner)
  # the table
  $tb = New-Object System.Windows.Forms.Panel; $tb.Location = New-Object System.Drawing.Point((& $u $Ui.pad), $y); $tb.Width = $iw; $tb.BackColor = $White
  $rows = @(@('File', 'file'), @('Location', 'loc'), @('Title', 'title'), @('Authors', 'author'), @('Journal', 'journal'), @('Year', 'year'), @('Volume', 'volume'), @('Pages / article no.', 'page'), @('DOI', 'doi'))
  $see = 'See the reference:'
  $labW = [System.Windows.Forms.TextRenderer]::MeasureText($see, $SmallBold).Width
  foreach ($r in $rows) { $labW = [Math]::Max($labW, [System.Windows.Forms.TextRenderer]::MeasureText($r[0], $Font).Width) }
  $labW += & $u (2 * $Ui.pad)
  $colW = [int](($iw - $labW) / 2); $cx = @($labW, ($labW + $colW)); $rh = & $u $Ui.lineH
  $lines = New-Object System.Collections.ArrayList
  $vals = @(@{ file = [string]$f.name; loc = $tLoc }, @{ file = $oName; loc = $oLoc })
  foreach ($k2 in 'title', 'author', 'journal', 'year', 'volume', 'page', 'doi') { $vals[0][$k2] = $(if ($tF) { [string]$tF[$k2] } else { '' }); $vals[1][$k2] = $(if ($oF) { [string]$oF[$k2] } else { '' }) }
  $norm = { param([string]$v) (($v.ToLower() -replace '\s+', ' ').Trim()).TrimEnd('.') }
  $cell = { param([string]$text, [int]$x, [int]$yy, [int]$w, $font, $color)
    $l = New-Object System.Windows.Forms.Label; $l.AutoSize = $false; $l.AutoEllipsis = $true; $l.UseMnemonic = $false; $l.BackColor = $White
    $l.Text = $text; $l.Font = $font; $l.ForeColor = $color; $l.Location = New-Object System.Drawing.Point($x, $yy); $l.Size = New-Object System.Drawing.Size($w, $rh)
    $l.TextAlign = 'MiddleLeft'; $tb.Controls.Add($l); $Script:Tips.SetToolTip($l, $text); $l }
  $ty = 0
  # the heading row
  [void](& $cell 'THIS PDF (SKIPPED)' $cx[0] $ty ($colW - (& $u $Ui.pad)) $CapsFont $Muted)
  [void](& $cell $head2 $cx[1] $ty ($colW - (& $u $Ui.pad)) $CapsFont $Muted)
  $ty += $rh; [void]$lines.Add($ty)
  foreach ($r in $rows) {
    [void](& $cell $r[0] (& $u $Ui.pad) $ty ($labW - (& $u $Ui.pad)) $Font $Muted)
    $a = [string]$vals[0][$r[1]]; $b = [string]$vals[1][$r[1]]
    $differs = (@('file', 'loc') -notcontains $r[1]) -and $a -and $b -and ((& $norm $a) -ne (& $norm $b))
    for ($c = 0; $c -lt 2; $c++) {
      $v = @($a, $b)[$c]
      $col = $(if (-not $v) { $HintGrey } elseif ($differs) { $WarnText } else { $Ink })
      [void](& $cell $(if ($v) { $v } else { [string][char]0x2014 }) $cx[$c] $ty ($colW - (& $u $Ui.pad)) $Font $col)
    }
    $ty += $rh; [void]$lines.Add($ty)
  }
  # See the reference: under each copy
  $bh = & $u ($Ui.miniBtnH + 2 * $Ui.small)
  [void](& $cell $see (& $u $Ui.pad) ($ty + [int](($bh - $rh) / 2)) ($labW - (& $u $Ui.pad)) $SmallBold $Muted)
  $mkLink = { param([string]$text, [string]$url, [string]$tip, [int]$x, [int]$yy)
    $a = New-MiniBtn $text $tip; $a.Left = $x; $a.Top = $yy
    if ($url) {
      $a.Tag.url = $url
      $a.Add_Click({ $t = [string]$this.Tag.url; if ($t.StartsWith('file:')) { $t = $t.Substring(5); if (-not (Test-Path -LiteralPath $t)) { return } }; try { Start-Process $t } catch { [void](Show-Message @($Script:Review.dialog, ('Could not open it: ' + $_.Exception.Message), $AppName)) } })
    } else { $a.Enabled = $false }
    $tb.Controls.Add($a); $a }
  $pdfs = @([string]$f.path, $oPdf); $flds = @($tF, $oF); $ends = @(0, 0)
  for ($c = 0; $c -lt 2; $c++) {
    $x = $cx[$c]; $by = $ty + (& $u $Ui.small)
    $pp = $pdfs[$c]; $ff = $flds[$c]
    $b1 = & $mkLink 'Open PDF' $(if ($pp -and (Test-Path -LiteralPath $pp)) { 'file:' + $pp } else { '' }) '' $x $by; $x = $b1.Right + (& $u $Ui.small)
    if ($ff -and [string]$ff.pmid) { $b2 = & $mkLink 'PubMed' ('https://pubmed.ncbi.nlm.nih.gov/' + [string]$ff.pmid + '/') '' $x $by; $x = $b2.Right + (& $u $Ui.small) }
    $q = $(if ($ff -and [string]$ff.title) { [string]$ff.title } else { [string]@([string]$f.name, $oName)[$c] })
    $b3 = & $mkLink 'Google Scholar' ('https://scholar.google.com/scholar?q=' + [Uri]::EscapeDataString($q)) '' $x $by
    $ends[$c] = $b3.Right
  }
  $ty += $bh; [void]$lines.Add($ty)
  # Publisher page: centred between the end of the first copy's buttons and the start of the second's (approved)
  $doi = $(if ($oF -and [string]$oF.doi) { [string]$oF.doi } elseif ($tF -and [string]$tF.doi) { [string]$tF.doi } else { '' })
  $pb = & $mkLink 'Publisher page' $(if ($doi) { 'https://doi.org/' + $doi } else { '' }) 'Opens the DOI link' 0 ($ty + (& $u $Ui.small))
  $pb.Left = [int](($ends[0] + $cx[1]) / 2 - $pb.Width / 2)
  $ty += $bh
  $tb.Height = $ty; $tb.Tag = $lines.ToArray()
  $tb.Add_Paint({ param($s, $e)
    $pen = New-Object System.Drawing.Pen($Line, [single]$Px)
    foreach ($ly in @($s.Tag)) { if ($ly -lt $s.Height - $Px) { $e.Graphics.DrawLine($pen, 0, $ly, $s.Width, $ly) } }
    $pen.Dispose()
    $pen = New-Object System.Drawing.Pen($FixLine, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
  $p.Controls.Add($tb)
  $y += $tb.Height + (& $u $Ui.inner)
  $p.Height = $y
  $rs.fix = $p; $R.list.Controls.Add($p)
}

function New-FixPanel($rs) {
  # An open row (approved 2026-12-30): a preview of the required fields (missing ones marked) with links to see the
  # reference; 1. classify the PDF; 2. a row of two-line buttons hanging from a line, each opening its own section:
  # Use DOI or title, Use citation file, Type by hand, Check suggestions (when RefSmith has some), Remove (not a paper).
  # Nothing is searched by itself when a row opens.
  # the open row is a raised card as wide as the other rows ($Ui.openGap above and below it); this part sits under its row
  $fw = [int]($Script:Review.W - ($Ui.rowIndent + $Ui.margin) * $Scale)
  $p = New-Object RefSmith.BufferedPanel
  $p.Location = New-Object System.Drawing.Point(0, 0); $p.Width = $fw; $p.BackColor = [System.Drawing.Color]::White; $p.Visible = $false   # no grey card: white, inside the raised row
  $iw = [int]($fw - 2 * $Ui.pad * $Scale)                          # the width inside the panel
  $si = $Ui.stepNum + $Ui.inner                                   # a step's contents start after its number (units)
  $sw = $iw - [int]($si * $Scale)                                  # and are this wide
  $rs.si = $si; $rs.sw = $sw
  $edgePaint = { param($s, $e) $pen = New-Object System.Drawing.Pen($FixLine, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() }
  # the preview
  $rs.pvCap = New-Label 'PREVIEW' (Pt $Ui.pad 0) $null; $rs.pvCap.Font = $CapsFont; $rs.pvCap.ForeColor = $Muted; $rs.pvCap.BackColor = [System.Drawing.Color]::White
  $rs.pv = New-Object System.Windows.Forms.Panel; $rs.pv.Location = (Pt $Ui.pad 0); $rs.pv.Width = $iw; $rs.pv.Anchor = 'Top, Left, Right'
  $rs.pv.BackColor = [System.Drawing.Color]::White; $rs.pv.Add_Paint($edgePaint)
  # 1. classify this PDF file
  $rs.n1 = New-StepNumber '1'; $rs.n1.Left = [int]($Ui.pad * $Scale)
  $rs.s1 = New-Label 'Classify this PDF file' (Pt ($Ui.pad + $si) 0) $null; $rs.s1.Font = $Bold; $rs.s1.ForeColor = $Navy; $rs.s1.BackColor = [System.Drawing.Color]::White
  $rs.s1h = New-Label '(use the links above to see it)' (Pt 0 0) $null; $rs.s1h.ForeColor = $Muted; $rs.s1h.BackColor = [System.Drawing.Color]::White
  $rs.kind = New-Object System.Windows.Forms.Panel; $rs.kind.Location = (Pt ($Ui.pad + $si) 0); $rs.kind.Size = New-Object System.Drawing.Size($sw, [int]($Ui.lineH * $Scale)); $rs.kind.Anchor = 'Top, Left, Right'; $rs.kind.BackColor = [System.Drawing.Color]::White
  $rs.kindPaper = New-Object System.Windows.Forms.RadioButton; $rs.kindPaper.Text = 'An article'; $rs.kindPaper.AutoSize = $true; $rs.kindPaper.Location = (Pt 0 0); $rs.kindPaper.BackColor = [System.Drawing.Color]::White
  $rs.kindSupp = New-Object System.Windows.Forms.RadioButton; $rs.kindSupp.Text = 'Supplement to an article'; $rs.kindSupp.AutoSize = $true; $rs.kindSupp.Location = (Pt $Ui.formLabelW 0); $rs.kindSupp.BackColor = [System.Drawing.Color]::White
  $rs.kind.Controls.Add($rs.kindPaper); $rs.kind.Controls.Add($rs.kindSupp)
  $rs.asSupp = [bool]$rs.f.supp
  if ($rs.asSupp) { $rs.kindSupp.Checked = $true } else { $rs.kindPaper.Checked = $true }
  $rs.kindSupp.Tag = $rs
  $rs.kindSupp.Add_CheckedChanged({ $rs = $this.Tag; $rs.asSupp = $this.Checked; Set-KindWords $rs })
  # 2. the ways, as two-line buttons hanging from a line (the line turns gold while one is open)
  $rs.n2 = New-StepNumber '2'; $rs.n2.Left = [int]($Ui.pad * $Scale)
  $rs.s2 = New-Label '' (Pt ($Ui.pad + $si) 0) $null; $rs.s2.Font = $Bold; $rs.s2.ForeColor = $Navy; $rs.s2.BackColor = [System.Drawing.Color]::White
  $rs.s2h = New-Label '(choose a way)' (Pt 0 0) $null; $rs.s2h.ForeColor = $Muted; $rs.s2h.BackColor = [System.Drawing.Color]::White
  $rs.rule = New-Object System.Windows.Forms.Panel; $rs.rule.Location = (Pt ($Ui.pad + $si) 0); $rs.rule.Size = New-Object System.Drawing.Size($sw, [int]($Ui.hair * $Scale)); $rs.rule.BackColor = $Line; $rs.rule.Anchor = 'Top, Left, Right'
  $rs.ways = [ordered]@{}
  $rs.ways['find'] = New-T2Btn 'Use' 'DOI or title' 'normal' -Hang
  $rs.ways['file'] = New-T2Btn 'Use' 'citation file' 'normal' -Hang
  $rs.ways['hand'] = New-T2Btn 'Type by' 'hand' 'normal' -Hang
  $rs.ways['sugg'] = New-T2Btn 'Check' 'suggestions' 'normal' -Hang
  $x = [int](($Ui.pad + $si) * $Scale)
  foreach ($k in @($rs.ways.Keys)) { $b = $rs.ways[$k]; $b.Left = $x; $x += $b.Width + [int]($Ui.small * $Scale); $b.Tag.rs = $rs; $b.Tag.way = $k; $b.Add_Click({ Open-FixWay $this.Tag.rs $this.Tag.way }) }
  $rs.btnRemove = New-T2Btn 'Remove' 'Not a paper' 'danger' -Hang; $rs.btnRemove.Tag.rs = $rs
  $rs.btnRemove.Left = [int]($Ui.pad * $Scale) + $iw - $rs.btnRemove.Width; $rs.btnRemove.Anchor = 'Top, Right'
  $Script:Tips.SetToolTip($rs.btnRemove, 'This PDF is not a paper: it is not added')
  # the sections (one open at a time), under the buttons
  $mkSec = { $s = New-Object System.Windows.Forms.Panel; $s.Location = (Pt ($Ui.pad + $si) 0); $s.Width = $sw; $s.Anchor = 'Top, Left, Right'; $s.BackColor = [System.Drawing.Color]::White; $s.Visible = $false; $s.Add_Paint($edgePaint); $s }
  $mkHint = { param($t) $l = New-Label $t (Pt $Ui.pad $Ui.inner) (Sz ($sw / $Scale - 2 * $Ui.pad) $Ui.textH); $l.Font = $Small; $l.ForeColor = $Muted; $l.Anchor = 'Top, Left, Right'; $l }
  $mkList = { $l = New-Object System.Windows.Forms.Panel; $l.Location = (Pt $Ui.pad 0); $l.Width = $sw - [int](2 * $Ui.pad * $Scale); $l.Height = 0; $l.Anchor = 'Top, Left, Right'; $l.BackColor = [System.Drawing.Color]::White; $l }
  $rs.secs = @{}
  # Use DOI or title
  $s = & $mkSec; $rs.secs['find'] = $s
  $h = & $mkHint 'Paste a DOI, PMID or link, or type the title (or author + year + a few words).'
  $rs.btnFind = New-AutoBtn 'Find' 0 0; $rs.btnFind.Height = [int]($Ui.fieldH * $Scale); $rs.btnFind.Anchor = 'Top, Right'; $rs.btnFind.Tag.rs = $rs
  $rs.btnFind.Left = $sw - [int]($Ui.pad * $Scale) - $rs.btnFind.Width; $rs.btnFind.Top = [int](($Ui.inner + $Ui.textH + $Ui.small) * $Scale)
  $rs.search = New-Object System.Windows.Forms.TextBox; $rs.search.Location = New-Object System.Drawing.Point([int]($Ui.pad * $Scale), $rs.btnFind.Top); $rs.search.Width = $rs.btnFind.Left - [int](($Ui.pad + $Ui.inner) * $Scale); $rs.search.Anchor = 'Top, Left, Right'
  $rs.foundList = & $mkList; $rs.foundList.Top = $rs.btnFind.Top + [int](($Ui.fieldH + $Ui.inner) * $Scale)
  foreach ($c in $h, $rs.search, $rs.btnFind, $rs.foundList) { $s.Controls.Add($c) }
  # Use citation file
  $s = & $mkSec; $rs.secs['file'] = $s
  $h = & $mkHint 'Download it from the publisher''s page (.ris .nbib .bib .enw), then drop it here or choose it. One you download while this is open is used here by itself.'
  $h.Height = [int](2 * $Ui.textH * $Scale)
  $rs.drop = New-Object System.Windows.Forms.Label
  $rs.drop.Text = 'Drop the citation file here, or click to choose it'
  $rs.drop.TextAlign = 'MiddleCenter'; $rs.drop.Location = (Pt $Ui.pad ($Ui.inner + 2 * $Ui.textH + $Ui.small)); $rs.drop.Size = New-Object System.Drawing.Size(($sw - [int](2 * $Ui.pad * $Scale)), [int]($Ui.dropSmallH * $Scale)); $rs.drop.Anchor = 'Top, Left, Right'
  $rs.drop.BackColor = [System.Drawing.Color]::White; $rs.drop.ForeColor = $Muted; $rs.drop.Font = $Small; $rs.drop.Cursor = $HandCursor; $rs.drop.AllowDrop = $true; $rs.drop.Tag = $rs
  $rs.drop.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]($Px * 1.5)); $pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
    $e.Graphics.DrawRectangle($pen, [int]$Px, [int]$Px, $s.Width - 2 * $Px, $s.Height - 2 * $Px); $pen.Dispose() })
  $rs.fileList = & $mkList; $rs.fileList.Top = $rs.drop.Bottom + [int]($Ui.inner * $Scale)
  foreach ($c in $h, $rs.drop, $rs.fileList) { $s.Controls.Add($c) }
  # Type by hand (filled in when it opens)
  $s = & $mkSec; $rs.secs['hand'] = $s
  # Check suggestions
  $s = & $mkSec; $rs.secs['sugg'] = $s
  $rs.suggList = & $mkList; $rs.suggList.Top = [int]($Ui.inner * $Scale); $s.Controls.Add($rs.suggList)
  # what is happening (looking up, found, still missing...)
  $rs.msg = New-Label '' (Pt ($Ui.pad + $si) 0) (Sz ($sw / $Scale) $Ui.textH); $rs.msg.AutoEllipsis = $false; $rs.msg.Font = $Small; $rs.msg.ForeColor = $Muted; $rs.msg.Anchor = 'Top, Left, Right'; $rs.msg.BackColor = [System.Drawing.Color]::White
  foreach ($c in $rs.pvCap, $rs.pv, $rs.n1, $rs.s1, $rs.s1h, $rs.kind, $rs.n2, $rs.s2, $rs.s2h, $rs.rule) { $p.Controls.Add($c) }
  foreach ($k in @($rs.ways.Keys)) { $p.Controls.Add($rs.ways[$k]) }
  $p.Controls.Add($rs.btnRemove)
  foreach ($k in @($rs.secs.Keys)) { $p.Controls.Add($rs.secs[$k]) }
  $p.Controls.Add($rs.msg)
  $rs.open = ''; $rs.found = @(); $rs.fileCands = @(); $rs.fileName = ''
  $rs.fix = $p; $Script:Review.list.Controls.Add($p)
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
  $rs.btnRemove.Add_Click({
    $rs = $this.Tag.rs; Close-Fix $rs
    $rs.f.action = 'remove'
    $rs.checked = $false
    Set-GroupView $rs.g
    Update-ReviewCounts
  })
}

# Opens one way (its section) and closes the others; the same button again closes it.
function Open-FixWay($rs, [string]$key) {
  $rs.open = $(if ($rs.open -eq $key) { '' } else { $key })
  foreach ($k in @($rs.ways.Keys)) { $rs.ways[$k].Tag.open = ($k -eq $rs.open); $rs.ways[$k].Invalidate() }
  foreach ($k in @($rs.secs.Keys)) { $rs.secs[$k].Visible = ($k -eq $rs.open) }
  $rs.rule.BackColor = $(if ($rs.open) { $Gold } else { $Line })
  if ($rs.open) { Update-Section $rs $rs.open }
  Set-FixLayout $rs
  if ($rs.open -eq 'find') { $rs.search.Focus() | Out-Null; $rs.search.SelectAll() }
}

# Everything in an open row that follows the reference: the preview, the step words, the suggestions button, and
# the open section.
function Update-FixPanel($rs) {
  Update-Preview $rs
  $n = @($rs.f.candidates | Where-Object { $_ }).Count
  $rs.ways['sugg'].Visible = [bool]$n
  $rs.ways['sugg'].Tag.t2 = @('Check', ('suggestions (' + $n + ')')); $rs.ways['sugg'].Text = 'Check suggestions (' + $n + ')'; $rs.ways['sugg'].Invalidate()
  if (-not $n -and $rs.open -eq 'sugg') { Open-FixWay $rs 'sugg' }        # it had none left: closed
  # the buttons after a hidden one move left
  $x = [int](($Ui.pad + $rs.si) * $Scale)
  foreach ($k in @($rs.ways.Keys)) { $b = $rs.ways[$k]; if ($b.Visible) { $b.Left = $x; $x += $b.Width + [int]($Ui.small * $Scale) } }
  Set-KindWords $rs
}

# Which kind of row this is: 'missing' (found, but must fields empty), 'which' (not sure which paper),
# 'none' (nothing found), or '' (found: it can still be changed).
function Get-FixKind($rs) {
  $f = $rs.f; $fixed = @('add', 'attach') -contains $f.action
  if ($fixed -and $f.itemJson -and (Get-Missing $f)) { return 'missing' }
  if ($fixed) { return '' }
  if (@($f.candidates | Where-Object { $_ }).Count) { return 'which' }
  return 'none'
}

# The words that follow the reference's state and the choice "an article / supplement to an article"
function Set-KindWords($rs) {
  $rs.fixKind = Get-FixKind $rs
  $rs.s2.Text = switch ($rs.fixKind) { 'missing' { 'Provide the missing information' } '' { 'Change the reference' } default { 'Find which paper this PDF is' } }
  $rs.s1h.Left = $rs.s1.Left + $rs.s1.PreferredWidth + [int]($Ui.small * $Scale)
  $rs.s2h.Left = $rs.s2.Left + $rs.s2.PreferredWidth + [int]($Ui.small * $Scale)
  if ($rs.open -and $rs.open -ne 'hand') { Update-Section $rs $rs.open }
  Set-FixLayout $rs
}

# The preview: the required fields of the reference (from what RefSmith found), the missing ones marked; or what it
# read from the PDF when it has not found the paper. Under it, links to see the reference.
function Update-Preview($rs) {
  $pv = $rs.pv
  foreach ($c in @($pv.Controls)) { $pv.Controls.Remove($c); $c.Dispose() }
  $u = { param([double]$n) [int]($n * $Scale) }
  $lw = $Ui.formLabelW; $vw = $pv.Width - (& $u ($Ui.pad * 2 + $lw))
  $y = & $u $Ui.inner
  $rows = @(); $doi = ''; $pmid = ''
  if ($rs.f.itemJson) {
    $rs.pvCap.Text = 'PREVIEW'
    $fo = $null; try { $fo = ConvertFrom-Json (Invoke-Reader 'rsFieldsOfItem' @([string]$rs.f.itemJson)) } catch { }
    if ($fo) {
      foreach ($m in @(Get-JsonList (Invoke-Reader 'rsMustFields' @([string]$fo.type)))) {
        $v = ''; foreach ($k in @($m.keys)) { if (-not $v -and [string]$fo.$k) { $v = [string]$fo.$k } }
        $rows += , @([string]$m.label, (($v -split "`r?`n" | Where-Object { $_.Trim() }) -join '; '), $true)
      }
      $doi = [string]$fo.DOI; $pmid = [string]$fo.PMID
      $rows += , @('DOI', $doi, $false)
    }
  } elseif ($rs.f.clues -and ($rs.f.clues.title -or $rs.f.clues.doi -or $rs.f.clues.author)) {
    $rs.pvCap.Text = 'READ FROM THE PDF'
    $cl = $rs.f.clues
    $rows += , @('Title', [string]$cl.title, $false)
    $rows += , @('First author', [string]$cl.author, $false)
    $rows += , @('Year', [string]$cl.year, $false)
    $rows += , @('DOI', [string]$cl.doi, $false)
    $doi = [string]$cl.doi
  } else {
    $rs.pvCap.Text = 'PREVIEW'
    $l = New-Label 'Nothing read from this PDF yet.' (Pt $Ui.pad 0) $null; $l.Top = $y; $l.ForeColor = $Muted; $pv.Controls.Add($l); $y += & $u ($Ui.textH + $Ui.small)
  }
  foreach ($r in $rows) {
    $l = New-Label ([string]$r[0]) (Pt $Ui.pad 0) (Sz $lw $Ui.textH); $l.Top = $y; $l.ForeColor = $Muted; $pv.Controls.Add($l)
    $v = New-Label '' (Pt ($Ui.pad + $lw) 0) $null; $v.AutoSize = $false; $v.AutoEllipsis = $true; $v.Top = $y; $v.Width = $vw; $v.Height = & $u $Ui.textH; $v.Anchor = 'Top, Left, Right'; $v.UseMnemonic = $false
    if ([string]$r[1]) { $v.Text = [string]$r[1]; $v.ForeColor = $Ink }
    elseif ($r[2]) { $v.Text = 'missing'; $v.ForeColor = $WarnText; $v.Font = $Bold }
    else { $v.Text = 'none'; $v.ForeColor = $HintGrey }
    $pv.Controls.Add($v); $y += & $u $Ui.textH
  }
  # a thin line, then "See the reference:" and its links
  $y += & $u $Ui.small
  $ln = New-Object System.Windows.Forms.Panel; $ln.Location = New-Object System.Drawing.Point((& $u $Ui.pad), $y); $ln.Size = New-Object System.Drawing.Size(($pv.Width - (& $u (2 * $Ui.pad))), $Px); $ln.BackColor = $Line; $ln.Anchor = 'Top, Left, Right'; $pv.Controls.Add($ln)
  $y += & $u $Ui.small
  $see = New-Label 'See the reference:' (Pt $Ui.pad 0) $null; $see.Top = $y; $see.Font = $SmallBold; $see.ForeColor = $Muted; $pv.Controls.Add($see)
  $x = $see.Left + $see.PreferredWidth + (& $u $Ui.inner)
  # small buttons, not links (approved 0.9.77): breaks in a text-rich area; greyed when there is nothing to open
  $links = @()
  if ($rs.f.path) { $links += , @('Open PDF', ('file:' + [string]$rs.f.path), '') }
  $links += , @('Publisher page', $(if ($doi) { 'https://doi.org/' + $doi } else { '' }), 'Opens the DOI link')
  if ($pmid) { $links += , @('PubMed', ('https://pubmed.ncbi.nlm.nih.gov/' + $pmid + '/'), '') }
  $links += , @('Google Scholar', ('https://scholar.google.com/scholar?q=' + [Uri]::EscapeDataString((Get-ScholarQuery $rs.f))), '')
  foreach ($lk in $links) {
    $a = New-MiniBtn ([string]$lk[0]) ([string]$lk[2]); $a.Left = $x; $a.Top = $y - [int](($Ui.miniBtnH - $Ui.textH) / 2 * $Scale)
    if ([string]$lk[1]) {
      $a.Tag.url = [string]$lk[1]
      $a.Add_Click({ $t = [string]$this.Tag.url; if ($t.StartsWith('file:')) { $t = $t.Substring(5); if (-not (Test-Path -LiteralPath $t)) { return } }; try { Start-Process $t } catch { [void](Show-Message @($Script:Review.dialog, ('Could not open it: ' + $_.Exception.Message), $AppName)) } })
    } else { $a.Enabled = $false }
    $pv.Controls.Add($a); $x += $a.Width + (& $u $Ui.inner)
  }
  $y += & $u ($Ui.textH + $Ui.inner)
  $pv.Height = $y
}

# A section's contents, when it opens (or what it shows changes).
function Update-Section($rs, [string]$key) {
  $sup = [bool]$rs.asSupp
  $pick = $(if ($sup) { 'pick the paper this PDF is a supplement of' } else { 'check one against the PDF' })
  switch ($key) {
    'find' {
      $n = @($rs.found).Count
      $hd = $(if ($n) { 'Possible matches (' + $n + '): ' + $pick } else { '' })
      Set-PaperList $rs $rs.foundList 'found' $hd
      $rs.secs['find'].Height = $rs.foundList.Top + $rs.foundList.Height + [int]($Ui.inner * $Scale) - $(if ($n) { 0 } else { [int]($Ui.inner * $Scale) })
    }
    'file' {
      $n = @($rs.fileCands).Count
      $hd = $(if ($n) { 'From ' + $rs.fileName + ' (' + $n + '): ' + $pick } else { '' })
      Set-PaperList $rs $rs.fileList 'file' $hd
      $rs.secs['file'].Height = $rs.fileList.Top + $rs.fileList.Height + [int]($Ui.inner * $Scale) - $(if ($n) { 0 } else { [int]($Ui.inner * $Scale) })
    }
    'sugg' {
      $n = @($rs.f.candidates | Where-Object { $_ }).Count
      Set-PaperList $rs $rs.suggList 'sugg' ('Suggestions (' + $n + '): ' + $pick)
      $rs.secs['sugg'].Height = $rs.suggList.Top + $rs.suggList.Height + [int]($Ui.inner * $Scale)
    }
    'hand' { Update-HandSection $rs }
  }
}

# The papers of one list, each with what it is, View, Edit... and Use this (the first in navy).
function Get-PaperList($rs, [string]$key) {
  switch ($key) { 'found' { return @($rs.found | Where-Object { $_ }) } 'file' { return @($rs.fileCands | Where-Object { $_ }) } default { return @($rs.f.candidates | Where-Object { $_ }) } }
}
function Set-PaperList($rs, $panel, [string]$key, [string]$head) {
  foreach ($c in @($panel.Controls)) { $panel.Controls.Remove($c); $c.Dispose() }
  $u = { param([double]$n) [int]($n * $Scale) }
  $list = @(Get-PaperList $rs $key)
  $y = 0
  if (-not $list.Count) { $panel.Height = 0; return }
  if ($head) { $l = New-Label $head (Pt 0 0) (Sz ($panel.Width / $Scale) $Ui.textH); $l.Font = $SmallBold; $l.ForeColor = $OkText; $l.Anchor = 'Top, Left, Right'; $panel.Controls.Add($l); $y += & $u ($Ui.textH + $Ui.small) }
  $libText = ''; try { $libText = [string](Read-TextFile (Get-CurrentLibrary)) } catch { }
  for ($i = 0; $i -lt [Math]::Min(6, $list.Count); $i++) {
    $c = $list[$i]
    $card = New-Object System.Windows.Forms.Panel; $card.Location = New-Object System.Drawing.Point(0, $y); $card.Size = New-Object System.Drawing.Size($panel.Width, (& $u $Ui.paperH)); $card.Anchor = 'Top, Left, Right'; $card.BackColor = [System.Drawing.Color]::White
    $card.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line, [single]$Px); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - $Px, $s.Height - $Px); $pen.Dispose() })
    $it = $null; try { $it = ConvertFrom-Json ([string]$c.itemJson) } catch { }
    $doi = [string]$it.DOI; $pmid = [string]$it.PMID
    # the buttons and View, from the right edge
    $use = New-AutoBtn 'Use this' 0 0 $(if ($i -eq 0) { 'primary' } else { 'normal' }); $use.Height = & $u $Ui.smallBtnH
    $ed = New-AutoBtn 'Edit...' 0 0; $ed.Height = & $u $Ui.smallBtnH
    $bx = $card.Width - (& $u $Ui.pad); $by = [int](($card.Height - $use.Height) / 2)
    foreach ($b in $use, $ed) { $bx -= $b.Width; $b.Left = $bx; $b.Top = $by; $b.Anchor = 'Top, Right'; $b.Tag.rs = $rs; $b.Tag.key = $key; $b.Tag.i = $i; $card.Controls.Add($b); $bx -= & $u $Ui.inner }
    $use.Add_Click({ $c = @(Get-PaperList $this.Tag.rs $this.Tag.key)[[int]$this.Tag.i]; if ($c) { Use-Paper $this.Tag.rs $c } })
    $ed.Add_Click({ Edit-Paper $this.Tag.rs $this.Tag.key ([int]$this.Tag.i) })
    $view = $(if ($doi) { 'https://doi.org/' + $doi } elseif ($pmid) { 'https://pubmed.ncbi.nlm.nih.gov/' + $pmid + '/' } else { '' })
    if ($view) {
      $v = New-Link ('View ' + [char]0x2197); $v.Font = $SmallLink; $v.Margin = New-Object System.Windows.Forms.Padding(0); $v.Tag = $view; $v.Anchor = 'Top, Right'
      $bx -= $v.PreferredWidth; $v.Left = $bx; $v.Top = $by + (& $u (($Ui.smallBtnH - $Ui.textH) / 2)); $v.Add_Click({ Start-Process ([string]$this.Tag) }); $card.Controls.Add($v); $bx -= & $u $Ui.inner
    }
    # what it is: its title (bold), and under it the journal, year, how close it is, and whether you have it
    $tw = $bx - (& $u $Ui.pad)
    $t = New-Label '' (Pt $Ui.pad $Ui.small) $null; $t.AutoSize = $false; $t.AutoEllipsis = $true; $t.UseMnemonic = $false; $t.Width = $tw; $t.Height = & $u $Ui.textH; $t.Anchor = 'Top, Left, Right'; $t.Font = $SemiBold
    $t.Text = $(if ($it -and $it.title) { [string]@($it.title)[0] } else { [string]$c.label }) + $(if ($c.edited) { '   (edited)' } else { '' })
    $meta = @()
    if ($it) {
      $in = [string]@($it.'container-title' | Where-Object { $_ })[0]; if ($in) { $meta += $in }
      try { $yr = [string]$it.issued.'date-parts'[0][0]; if ($yr) { $meta += $yr } } catch { }
      $a = @($it.author | Where-Object { $_ }); if ($a.Count) { $meta += ([string]$(if ($a[0].family) { $a[0].family } else { $a[0].literal }) + $(if ($a.Count -gt 1) { ' et al.' } else { '' })) }
    }
    if ($key -ne 'file') { $meta += $(if ([double]$c.score -ge 0.9) { 'title matches' } elseif ([double]$c.score -ge 0.6) { 'close' } else { 'unlikely' }) }
    try { if ($doi -and $libText) { $have = ConvertFrom-Json (Invoke-Reader 'rsItemByDoi' @($libText, $doi)); if ($have.id) { $meta += 'already in your library' } } } catch { }
    $m = New-Label ($meta -join '  ·  ') (Pt $Ui.pad ($Ui.small + $Ui.textH)) $null; $m.AutoSize = $false; $m.AutoEllipsis = $true; $m.UseMnemonic = $false; $m.Width = $tw; $m.Height = & $u $Ui.textH; $m.Anchor = 'Top, Left, Right'; $m.Font = $Small; $m.ForeColor = $Muted
    $card.Controls.Add($t); $card.Controls.Add($m)
    $panel.Controls.Add($card); $y += $card.Height + (& $u $Ui.small)
  }
  $panel.Height = $y
}

# Type by hand: the empty must fields to fill in (when the paper is found), Edit all fields..., or a new reference.
function Update-HandSection($rs) {
  $s = $rs.secs['hand']
  foreach ($c in @($s.Controls)) { $s.Controls.Remove($c); $c.Dispose() }
  $u = { param([double]$n) [int]($n * $Scale) }
  $w = $s.Width; $pad = & $u $Ui.pad; $y = & $u $Ui.inner
  $kind = Get-FixKind $rs
  $rs.qboxes = @{}
  if ($kind -eq 'missing') {
    $l = New-Label 'Fill in what is missing:' (Pt $Ui.pad 0) $null; $l.Top = $y; $l.Font = $SmallBold; $l.ForeColor = $Ink; $s.Controls.Add($l); $y += & $u ($Ui.textH + $Ui.small)
    $fo = ConvertFrom-Json (Invoke-Reader 'rsFieldsOfItem' @([string]$rs.f.itemJson))
    foreach ($m in @(Get-JsonList (Invoke-Reader 'rsMustFields' @([string]$fo.type)))) {
      $ks = @(@($m.keys) | ForEach-Object { [string]$_ })
      if (@($ks | Where-Object { [string]$fo.$_ }).Count) { continue }        # filled: not shown
      $k = $ks[0]
      $l = New-Label ([string]$m.label) (Pt $Ui.pad 0) $null; $l.Top = $y + (& $u (($Ui.fieldH - $Ui.textH) / 2)); $s.Controls.Add($l)
      $t = New-Object System.Windows.Forms.TextBox; $t.Left = & $u ($Ui.pad + $Ui.formLabelW); $t.Top = $y; $t.Width = $w - $t.Left - $pad; $t.Anchor = 'Top, Left, Right'
      if ($k -eq 'author' -or $k -eq 'editor') { $t.Multiline = $true; $t.Height = & $u $Ui.multiH; Add-BoxHint $t 'One per line: Family, Given' }
      $s.Controls.Add($t); $rs.qboxes[$k] = $t
      $y += $t.Height + (& $u $Ui.inner)
    }
  } else {
    $txt = $(if ($rs.f.itemJson) { 'Change any field of this reference, or type a new reference by hand.' } else { 'Type the reference in a new form, filled with what RefSmith read from the PDF.' })
    $l = New-Label $txt (Pt $Ui.pad 0) (Sz ($w / $Scale - 2 * $Ui.pad) $Ui.textH); $l.Top = $y; $l.Font = $Small; $l.ForeColor = $Muted; $l.Anchor = 'Top, Left, Right'; $s.Controls.Add($l); $y += & $u ($Ui.textH + $Ui.small)
  }
  # the buttons, to the right edge
  $btns = @()
  $nb = New-AutoBtn 'New reference by hand...' 0 0; $btns += $nb
  $nb.Add_Click({ New-HandReference $this.Tag.rs })
  if ($rs.f.itemJson) {
    $ea = New-AutoBtn 'Edit all fields...' 0 0; $btns += $ea
    $ea.Add_Click({
      $rs = $this.Tag.rs
      $e = Show-HandForm '' $null $Script:Review.dialog -EditItemJson ([string]$rs.f.itemJson)
      if ($e -and $e.itemJson) { $rs.f.itemJson = [string]$e.itemJson; $rs.f.label = [string]$e.label; Complete-RowFix $rs; if ($rs.fix.Visible) { Update-FixPanel $rs; if ($rs.open -eq 'hand') { Update-HandSection $rs; Set-FixLayout $rs } } }
    })
  }
  if ($kind -eq 'missing' -and $rs.qboxes.Count) {
    $sv = New-AutoBtn 'Save' 0 0 'primary'; $btns += $sv
    $sv.Add_Click({
      $rs = $this.Tag.rs
      $fo = ConvertFrom-Json (Invoke-Reader 'rsFieldsOfItem' @([string]$rs.f.itemJson))
      foreach ($k in @($rs.qboxes.Keys)) { $fo | Add-Member -NotePropertyName $k -NotePropertyValue $rs.qboxes[$k].Text -Force }
      $r = ConvertFrom-Json (Invoke-Reader 'rsEditItem' @([string]$rs.f.itemJson, [string](ConvertTo-Json -InputObject $fo -Compress)))
      if ($r.error) { Set-FixMessage $rs ('Could not save: ' + [string]$r.error) $WarnText; return }
      $rs.f.itemJson = [string]$r.itemJson; $rs.f.label = [string]$r.label
      Complete-RowFix $rs
      if ($rs.fix.Visible) { Update-FixPanel $rs; if ($rs.open -eq 'hand') { Update-HandSection $rs; Set-FixLayout $rs } }
    })
  }
  $x = $w - $pad
  foreach ($b in @($btns)[($btns.Count - 1)..0]) { $b.Height = & $u $Ui.smallBtnH; $x -= $b.Width; $b.Left = $x; $b.Top = $y; $b.Anchor = 'Top, Right'; $b.Tag.rs = $rs; $s.Controls.Add($b); $x -= & $u $Ui.inner }
  $s.Height = $y + (& $u ($Ui.smallBtnH + $Ui.inner))
}

# A new reference typed in for this PDF (it is filed with it)
function New-HandReference($rs) {
  $pre = @{}
  if ($rs.f.clues) { $pre['title'] = $rs.f.clues.title; $pre['year'] = $rs.f.clues.year; $pre['DOI'] = $rs.f.clues.doi; $pre['author'] = $rs.f.clues.author }
  $newId = Show-HandForm 'article-journal' $pre $Script:Review.dialog
  if ($newId) {
    $rs.f.action = 'attach'; $rs.f.id = $newId; $rs.f.itemJson = ''
    $rs.f.supp = [bool]$rs.asSupp
    if ($rs.f.supp) { $rs.f.paperPdf = [bool](ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @((Read-TextFile (Get-CurrentLibrary)), $newId))).pdf }
    $rs.f.label = [string](ConvertFrom-Json (Invoke-Reader 'rsItemInfo' @((Read-TextFile (Get-CurrentLibrary)), $newId))).label
    Complete-RowFix $rs
  }
}

# Use this: this paper is the one (or, for a supplement, the paper it belongs to).
function Use-Paper($rs, $c) {
  if (-not $c) { return }
  $rs.f.action = 'add'; $rs.f.itemJson = [string]$c.itemJson; $rs.f.label = [string]$c.label; $rs.f.id = ''
  Set-RowSupp $rs
  $rs.msg.Text = ''
  Complete-RowFix $rs
}
# Edit...: this paper in the reference form, filled in. Save changes only this paper in the list (not the library);
# Use this then takes the edited one.
function Edit-Paper($rs, [string]$key, [int]$i) {
  $c = @(Get-PaperList $rs $key)[$i]
  if (-not $c) { return }
  $e = Show-HandForm '' $null $Script:Review.dialog -EditItemJson ([string]$c.itemJson)
  if ($e -and $e.itemJson) {
    # a Ready row whose paper is this one: it takes the edited paper too, so Add selected adds what was edited
    if ($rs.f.action -eq 'add' -and [string]$rs.f.itemJson -eq [string]$c.itemJson) { $rs.f.itemJson = [string]$e.itemJson; $rs.f.label = [string]$e.label; Invoke-Gate $rs.f; Set-RowText $rs; Update-Preview $rs }
    $c.itemJson = [string]$e.itemJson; $c.label = [string]$e.label
    $c | Add-Member -NotePropertyName edited -NotePropertyValue $true -Force
    Update-Section $rs $key; Set-FixLayout $rs
  }
}

# What is happening (looking up, found, still missing...), under the ways
function Set-FixMessage($rs, [string]$text, $color) {
  $rs.msg.Text = $text; $rs.msg.ForeColor = $(if ($color) { $color } else { $Muted })
  Set-FixLayout $rs; [System.Windows.Forms.Application]::DoEvents()
}

# Stacks the parts of the open row and sizes the row to fit.
function Set-FixLayout($rs) {
  if (-not $rs.fix -or -not $rs.pv) { return }
  $u = { param([double]$n) [int]($n * $Scale) }
  $y = & $u $Ui.inner
  $rs.pvCap.Top = $y; $y += $rs.pvCap.Height + (& $u $Ui.hair)
  $rs.pv.Top = $y; $y += $rs.pv.Height + (& $u $Ui.pad)
  $ty = [int](((& $u $Ui.stepNum) - $rs.s1.Height) / 2)
  $rs.n1.Top = $y; $rs.s1.Top = $y + $ty; $rs.s1h.Top = $y + $ty; $y += & $u ($Ui.stepNum + $Ui.small)
  $rs.kind.Top = $y; $y += $rs.kind.Height + (& $u $Ui.pad)      # step 2 starts a new block: the same space as above step 1
  $rs.n2.Top = $y; $rs.s2.Top = $y + $ty; $rs.s2h.Top = $y + $ty; $y += & $u ($Ui.stepNum + $Ui.small)
  $rs.rule.Top = $y; $y += $rs.rule.Height
  foreach ($k in @($rs.ways.Keys)) { $rs.ways[$k].Top = $y }
  $rs.btnRemove.Top = $y; $y += $rs.btnRemove.Height + (& $u $Ui.inner)
  if ($rs.open) { $s = $rs.secs[$rs.open]; $s.Top = $y; $y += $s.Height + (& $u $Ui.inner) }
  $rs.msg.Visible = [bool]$rs.msg.Text
  if ($rs.msg.Visible) {
    $rs.msg.Height = [System.Windows.Forms.TextRenderer]::MeasureText($rs.msg.Text, $rs.msg.Font, (New-Object System.Drawing.Size($rs.msg.Width, 0)), [System.Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix').Height + $Px
    $rs.msg.Top = $y; $y += $rs.msg.Height + (& $u $Ui.small)
  }
  $rs.fix.Height = $y
  if (Test-RowOpen $rs) { Update-ReviewLayout }   # the list makes room under the row
}

# The fields of one possible paper, to read before confirming.
# UNUSED since 0.9.59 (the open row shows a preview instead): delete after the test.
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
    if ($rs.fix) { Update-FixPanel $rs }
    Set-FixMessage $rs ('Still missing: ' + $m + '. Use "Type by hand" to fill them in, or tick the row to add it as it is (you will be asked to confirm).') $WarnText
    $rs.canCheck = $true
    Update-ReviewCounts
    return
  }
  Close-Fix $rs
  Set-RowText $rs
  $rs.canCheck = $true; $rs.checked = $true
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
    $rs.found = $found
    Update-Section $rs 'find'
    Set-FixMessage $rs '' $null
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
    # each paper from it carries its own record (kept when the one confirmed goes into the library);
    # a file that cannot be cut is kept whole now, and its papers record it
    $ci = Get-CitationItems $path (Read-TextFile $path)
    $its = @($ci.items)
    if ($ci.whole) { try { $lib = Get-CurrentLibrary; if ($lib) { $rel = Save-CitationFile $path $lib $its; $its = @($its | ForEach-Object { [string](Invoke-Reader 'rsStampRecord' @([string]$_, $rel)) }) } } catch { } }
    $rs.fileCands = @($its | ForEach-Object { [pscustomobject]@{ label = [string](Invoke-Reader 'rsLabel' @([string]$_)); itemJson = [string]$_; score = 1 } })
    $rs.fileName = $name
    if ($rs.open -ne 'file') { Open-FixWay $rs 'file' } else { Update-Section $rs 'file'; Set-FixLayout $rs }
    Set-FixMessage $rs '' $null
    Add-Log ('Citation file ' + $name + ' used for ' + $rs.f.name)
  } catch { Set-FixMessage $rs ('Could not read ' + $name + ': ' + $_.Exception.Message) $WarnText }
}

# Two PDFs in one batch for the same paper: the first is used, the others are skipped (each records which was kept, and
# how they were told to be the same paper: dupOf, as Get-PdfFinding's).
function Set-BatchDuplicates($found) {
  $taken = @{}
  foreach ($f in $found) {
    if (@('attach', 'add', 'haspdf') -notcontains $f.action -or $f.supp) { continue }
    $key = ''; $how = ''
    if ($f.id) { $key = 'id:' + $f.id; $how = $(if ($f.PSObject.Properties['matchHow'] -and $f.matchHow) { [string]$f.matchHow } else { 'doi' }) }
    elseif ($f.itemJson) { try { $it = ConvertFrom-Json $f.itemJson; if ($it.DOI) { $key = 'doi:' + ([string]$it.DOI).ToLower(); $how = 'doi' } } catch { } }
    if (-not $key) { $key = 'label:' + $f.label; $how = 'title' }
    if ($taken.ContainsKey($key)) {
      # already a duplicate of the library's copy: it stays so (that is where the paper is kept)
      if ($f.action -eq 'haspdf' -and $f.PSObject.Properties['dupOf'] -and $f.dupOf) { continue }
      $k = $taken[$key]
      $f.action = 'haspdf'; $f.note = 'another PDF here is for the same paper (' + $k.name + ')'
      $f | Add-Member -NotePropertyName dupOf -NotePropertyValue @{ where = 'batch'; how = $how; path = [string]$k.path; id = '' } -Force
      Set-Verdict $f
    }
    else { $taken[$key] = $f }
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
  $found = @(); $dropText = $Drop.Text; $dropSubText = $DropSub.Text
  $Script:Reading = $true; $Script:StopReading = $false
  try {
    $libText = Read-TextFile $lib; $hashes = @{}
    $waiting = @{}; foreach ($e in (Get-ToCheck $lib)) { $waiting[[string]$e.hash] = [string]$e.file }
    for ($i = 0; $i -lt $paths.Count; $i++) {
      if ($Script:StopReading) { Add-Log ('Stopped after ' + (Get-Plural $i 'PDF') + ' of ' + $paths.Count); break }
      $Status.Text = 'Reading PDF ' + ($i + 1) + ' of ' + $paths.Count + ': ' + (Split-Path -Leaf $paths[$i])
      if ($mode -ne 'watch' -and $paths.Count -gt 1) { $Drop.Text = 'Reading PDF ' + ($i + 1) + ' of ' + $paths.Count; $DropSub.Text = 'Click here to stop and review what is read so far' }
      [System.Windows.Forms.Application]::DoEvents()
      try {
        $f = Get-PdfFinding $paths[$i] $libText $hashes
        Set-Verdict $f   # the gate's verdict, kept with it
        $f | Add-Member -NotePropertyName sourceLabel -NotePropertyValue (Get-PdfSourceLabel $paths[$i] $mode) -Force
        # already waiting in To check: read again (RefSmith may do better now), and its waiting entry is replaced
        if ($f.hash -and $waiting.ContainsKey($f.hash)) { $f | Add-Member -NotePropertyName waiting -NotePropertyValue $waiting[$f.hash] -Force }
        $found += $f
      } catch { Add-Log ('Problem reading ' + (Split-Path -Leaf $paths[$i]) + ': ' + $_.Exception.Message) }
    }
  } finally { $Form.Cursor = $old; $Script:Reading = $false; $Drop.Text = $dropText; $DropSub.Text = $dropSubText; Update-Status }
  Set-BatchDuplicates $found
  try { Finish-Pdfs $found $mode $lib } finally { $Script:Busy = $wasBusy }
}

# The waiting PDFs ("Check now..."): the same review, with nothing read again.
# (In the review, "Check again" on Needs you reads those PDFs again.)
function Show-Waiting {
  $lib = Get-CurrentLibrary; if (-not $lib) { return }
  if ($Script:Review) { $Script:Review.dialog.Activate(); return }
  [void](Clear-WaitingInLibrary $lib)   # waiting references already in the library come off first
  # the library's references added with your yes and still incomplete (they show in "In your library")
  $libRows = @(@(Get-JsonList (Invoke-Reader 'rsList' @([string](Read-TextFile $lib)))) | Where-Object { $_ -and [string]$_.missing })
  $found = @(Get-ToCheck $lib | ForEach-Object { ConvertFrom-ToCheckEntry $_ $lib })
  $gone = @($found | Where-Object { $_.action -eq 'gone' })
  if ($gone.Count) { [void](Update-ToCheck $lib @() $gone); foreach ($f in $gone) { Add-Log ('Taken off the list to check (' + $f.note + '): ' + $f.name) }; $found = @($found | Where-Object { $_.action -ne 'gone' }) }
  if (-not $found.Count -and -not $libRows.Count) { Update-Waiting; return }
  $wasBusy = $Script:Busy; $Script:Busy = $true
  $Script:ReviewLibRows = $libRows
  try {
    if ($found.Count) { Set-BatchDuplicates $found; Finish-Pdfs $found 'waiting' $lib }
    # nothing waiting needed the review (or nothing waits): the review still opens for "In your library"
    if ($Script:ReviewLibRows) { [void](Show-PdfReview @() 'Needs your attention' ('for library "' + (Get-LibraryName $lib) + '"') ([bool]$chkKeepPdf.Checked)); Fill-LibraryBox }
  } finally { $Script:ReviewLibRows = $null; $Script:Busy = $wasBusy }
}


# Adds findings to the library and files their PDFs. Problems are shown (owner: the window in front).
function Add-Findings($todo, $found, [string]$lib, [bool]$keep, $owner) {
  $foldersOf = @{}
  foreach ($f in @($found)) { if ($f.hash) { if (-not $foldersOf.ContainsKey($f.hash)) { $foldersOf[$f.hash] = @() }; $foldersOf[$f.hash] = @($foldersOf[$f.hash] + @($f.topics) | Where-Object { $_ } | Select-Object -Unique) } }
  $added = @(); $failed = @{}; $problems = @()
  foreach ($f in @($todo)) {
    try { Complete-PdfFinding $f $lib $keep $(if ($f.hash) { $foldersOf[$f.hash] } else { @($f.topics) }); $added += $f }   # topics: the folder names ticked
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
    [void](Clear-WaitingInLibrary $lib)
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
    $head = switch ($mode) { 'waiting' { 'Needs your attention' + $Dot + $found.Count } 'watch' { 'Downloaded: ' + (Get-Plural $found.Count $what) } default { (Get-Plural $found.Count $what) + $(if ($isRef) { ' to add' } else { ' read' }) } }
    if ($Script:Review) { $later = @($found | Where-Object { $_.status -ne 'skip' }); Show-CheckNotice $later.Count }
    else { $r = Show-PdfReview $found $head ('for library "' + $libName + '"') $keep; $later = @($r.later); $done = @($r.done) }
  } else {
    # Add without asking: what the gate passed goes in now; what needs you opens the review (only those)
    $todo = @($found | Where-Object { $_.status -eq 'ok' })
    $att = @($found | Where-Object { $_.status -eq 'attention' })
    $skipped = @($found | Where-Object { $_.status -eq 'skip' -and $mode -ne 'watch' })
    foreach ($f in $skipped) { Add-Log ('Skipped (' + $f.note + '): ' + $f.name) }
    # said as for citation files: a notice by the clock (the reference is not changed, no topics added)
    if ($skipped.Count) {
      $sw = $(if ($isRef) { 'reference' } else { 'PDF' })
      Show-Notice 'RefSmith' ('Already in "' + $libName + '": ' + (Get-Plural $skipped.Count $sw) + ', not added again' + $(if ($skipped.Count -eq 1) { ' (' + $skipped[0].note + ')' } else { '' }))
    }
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
      $r = Show-PdfReview $att ('Needs your attention' + $Dot + $att.Count) ('for library "' + $libName + '"') $keep
      $later += @($r.later); $done += @($r.done)
    }
  }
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
$Script:WaitingCount = 0; $Script:AttentionCount = 0
function Update-Waiting {
  $lib = Get-CurrentLibrary
  $n = 0; if ($lib) { $n = @(Get-ToCheck $lib).Count }
  $Script:WaitingCount = $n
  # the button counts what waits and what is in the library still incomplete, in its chip (approved C4); none: greyed, no chip
  $all = $n + [int]$Script:LibIncomplete
  $Script:AttentionCount = $all   # (the startup line and the tray's tip say the same)
  if ($all) { $btnCheck.Enabled = $true; $btnCheck.Tag.chip = [string]$all }
  else { $btnCheck.Enabled = $false; $btnCheck.Tag.chip = $null }
  $btnCheck.Invalidate()
}

# -- step 3 and 4 buttons, and dropping
$btnHand.Add_Click({
  if (-not $Script:ReaderChecked) { [void](Show-Message @($Form, 'RefSmith is still starting. Try again in a moment.', $AppName)); return }   # the types come from the reader
  $m = New-Object System.Windows.Forms.ContextMenuStrip
  foreach ($tt in Get-RefTypes) {
    $mi = $m.Items.Add([string]$tt.label); $mi.Tag = [string]$tt.type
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
    $list = Get-FilePaths @($fb.SelectedPath) @('.pdf')
    if (-not $list.Count) { [void](Show-Message @($Form, 'There are no PDF files in that folder.', $AppName)); return }
    if (-not (Ask-FolderTopics $list)) { return }
    Process-Pdfs $list 'manual'
  })
  Set-MenuTheme $m
  $m.Show($btnAddPdf, (New-Object System.Drawing.Point(0, $btnAddPdf.Height)))
})
$btnCheck.Add_Click({ if ($Script:Busy) { [void](Show-Message @($Form, 'RefSmith is busy. Try again in a moment.', $AppName)); return }; Show-Waiting })   # (the Need attention button)
foreach ($c in $DropPanel, $Drop, $DropSub) { $c.Add_Click({ if ($Script:Reading) { $Script:StopReading = $true } }) }   # while reading: stop and review
# Dropped files are handled just after the drop, so the File Explorer window is not held up.
$Script:Dropped = @()
$DropTimer = New-Object System.Windows.Forms.Timer
$DropTimer.Interval = 60
$DropTimer.Add_Tick({
  $DropTimer.Stop()
  $dropped = @($Script:Dropped)
  # PDFs and citation files, the folders searched with their subfolders (approved 0.9.82)
  $files = Get-FilePaths $dropped (@('.pdf') + $Extensions)
  $list = @($files | Where-Object { [IO.Path]::GetExtension($_) -ieq '.pdf' })
  $maybe = @($files | Where-Object { [IO.Path]::GetExtension($_) -ine '.pdf' })
  $cites = @($maybe | Where-Object { Test-CitationFile $_ })
  # not citation files: a .txt or .xml that is not one, and any other file dropped itself (a folder's other files are not)
  $skipped = @($maybe | Where-Object { $cites -notcontains $_ }) + @($dropped | Where-Object { (Test-Path -LiteralPath $_ -PathType Leaf) -and $files -notcontains $_ })
  if (-not $list.Count -and -not $cites.Count) {
    if ($skipped.Count) { Report-Skipped $skipped $true } else { [void](Show-Message @($Form, 'There are no PDFs or citation files in what was dropped.', $AppName)) }
    return
  }
  if ($cites.Count -and -not $Script:ReaderChecked) { [void](Show-Message @($Form, 'RefSmith is still starting. Try again in a moment.', $AppName)); return }
  if (-not (Ask-FolderTopics (@($list) + @($cites)))) { return }   # asked once, before anything is added: Cancel stops this whole add
  if ($cites.Count) {
    $Script:Busy = $true
    try { foreach ($c in $cites) { $Seen[$c] = $true; Safe-Handle $c $true (Get-PdfTopics $c) } } finally { $Script:Busy = $false }
  }
  if ($list.Count) { Process-Pdfs $list 'manual' }
  Report-Skipped $skipped $true   # once the rest is handled
  Open-PendingReview
})
# The whole Add card takes dropped files: the card and every control in it (the panel's too). While files are dragged
# over it, the drop picture shows (Show-DropOver); dropped, it goes and the files are handled as before.
function Get-AllControls($c) { @($c) + @($c.Controls | ForEach-Object { Get-AllControls $_ }) }
foreach ($c in (Get-AllControls $Card4)) {
  $c.AllowDrop = $true
  $c.Add_DragEnter({ param($s, $e) if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy; Show-DropOver } })
  $c.Add_DragOver({ param($s, $e) if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy; $Script:DragSeen = [DateTime]::Now } })
  $c.Add_DragDrop({ param($s, $e) Hide-DropOver; $Script:Dropped = @($e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)); $DropTimer.Start() })
}

# ---------------------------------------------------------------- the question window
# Returns the library path to add to, or $null for "Don't add".
# UNUSED (the library is chosen in the review window): delete after the test.
function Ask-Library($fileName, $labels, [int]$count) {
  $d = New-Object System.Windows.Forms.Form
  $d.Text = $AppName; $d.Font = $Font; $d.AutoScaleMode = 'None'
  $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
  $d.StartPosition = 'CenterScreen'; $d.TopMost = $true; $d.ShowInTaskbar = $true
  $d.ClientSize = (Sz 470 272); $d.BackColor = $Page
  if ($Form.Icon) { $d.Icon = $Form.Icon }

  $q = New-Object System.Windows.Forms.Label
  $q.Text = 'Add this to a citation library?'
  $q.Font = $QuestionFont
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

  $ok = New-Btn 'Add' (Pt 270 228) 90 'primary'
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

function Handle-File([string]$path, [bool]$manual, $topics = @()) {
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
  [void](Submit-References $items $lib ('Citation file: ' + $name) $false $(if ($manual) { Get-Mode 'add' } else { Get-Mode 'dlCite' }) $(if ($manual) { 'manual' } else { 'watch' }) -Topics @($topics))
}

function Safe-Handle([string]$path, [bool]$manual, $topics = @()) {
  try { Handle-File $path $manual $topics }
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
    # (said now: only once the reader runs can the library's incomplete references be counted)
    if ($Script:AttentionCount) { Add-Log ((Get-Plural $Script:AttentionCount 'item') + ' need your attention: click Need attention on the References tab') }
  }
  # a citation file downloaded while a PDF's row is open (fixing it) is used for that PDF
  if (Use-DownloadForRow) { return }
  if ($Script:Busy -or $Script:Paused) { return }
  $Script:Busy = $true
  try {
    $Script:FromDownloads = $true   # what is written now is from Downloads (the activity log marks it)
    $newPdfs = @()
    foreach ($f in Get-CandidateFiles) {
      $k = $f.FullName
      if ($Seen.ContainsKey($k)) { continue }
      # finished = has content and no other program (the browser) is still writing it
      if ($f.Length -eq 0 -or -not (Test-Finished $k)) { continue }
      $Seen[$k] = $true
      if ($f.Extension -ieq '.pdf') { if ($chkPdfWatch.Checked) { $newPdfs += $k } }
      elseif (Test-CitationFile $k) { Safe-Handle $k $false }
      else { Report-Skipped @($k) $false }
    }
    if ($newPdfs.Count) { Process-Pdfs $newPdfs 'watch' }
  } catch { Add-Log ('Problem: ' + $_.Exception.Message) }
  finally { $Script:Busy = $false; $Script:FromDownloads = $false }
  Open-PendingReview
})

$btnAddCite.Add_Click({
  $o = New-Object System.Windows.Forms.OpenFileDialog
  $o.Title = 'Choose citation files to add'; $o.Multiselect = $true
  $o.Filter = 'Citation files|*.nbib;*.ris;*.bib;*.enw;*.xml;*.txt|All files|*.*'
  $o.InitialDirectory = $WatchFolder
  if ($o.ShowDialog($Form) -ne 'OK') { return }
  if (-not $Script:ReaderChecked) { [void](Show-Message @($Form, 'RefSmith is still starting. Try again in a moment.', $AppName)); return }
  $chosen = @($o.FileNames); $cites = @($chosen | Where-Object { Test-CitationFile $_ }); $skipped = @($chosen | Where-Object { $cites -notcontains $_ })
  $Script:Busy = $true
  try { foreach ($p in $cites) { $Seen[$p] = $true; Safe-Handle $p $true } } finally { $Script:Busy = $false }
  Report-Skipped $skipped $true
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
  $Tray.Visible = $true; Set-StatusBox $Script:Paused; Fill-LibraryBox
  Mark-ExistingAsSeen
  $rl = @(Get-RecentLibraries)
  Add-Log ('Started. ' + $(if ($rl.Count) { 'Library: "' + (Get-LibraryName $rl[0]) + '".' } else { 'You will be asked which library to use.' }))
  $Timer.Start()
})
$Form.Add_FormClosed({
  $Timer.Stop()
  Restore-ScriptLimit
  try { $Tray.Visible = $false; $Tray.Dispose() } catch { }
  try { $Mutex.ReleaseMutex() } catch { }
})

# The opening message closes first: ShowDialog makes the active window the owner, and closing an owner closes its window too
Close-Splash
try { [void]$Form.ShowDialog() }
catch { Show-Error ("RefSmith stopped because of a problem:`r`n" + $_.Exception.Message) }
finally { try { $Tray.Visible = $false; $Tray.Dispose() } catch { }; Restore-ScriptLimit }
