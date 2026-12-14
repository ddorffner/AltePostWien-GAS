<#
  GAS_Sides_KantenMaske.ps1

  Erzeugt die Kantenmaske fuer den Shader (TexturePipeline in BLEND/Blend.vl): eine Graustufen-PNG im Layout
  von GAS_SIDES_Color.png (linke und rechte Bildhaelfte nebeneinander).
    Wert 0 = an der Bogenkante bzw. ausserhalb des Bogens (hier soll nichts verschoben werden)
    Wert 1 = mindestens -Ramp (Anteil der Bildhoehe) von der Kante entfernt (volle Verschiebung)
  Dazwischen steigt der Wert linear mit dem Abstand zur Kante. Im Shader formt ein Smoothstep daraus das Gewicht:
    z. B. Min 0.2 / Max 0.8 bei Ramp 0.10  ->  bis 2 % Abstand keine Verschiebung, ab 8 % volle Verschiebung.
  Bildrand und die Naht zwischen den Haelften zaehlen als Kante (dort wuerde sonst die andere Haelfte hineingelesen).

  Grundlage sind die Gruppenmasken aus GAS_Sides_RandFuellen.ps1 (Anteil der Bilder einer Gruppe, die an der Stelle
  Motiv haben). An die Maske (Schwelle -Threshold) wird je Haelfte eine glatte Bogenform angepasst: senkrechte Seiten,
  gerade Unterkante, oben ein Ellipsenbogen (flach = Rechteck).
  Die gemeinsame Maske ist die Schnittmenge der Gruppen -Groups: verschoben wird nur, wo alle Gruppen
  Motiv haben. Zusaetzlich entsteht je Gruppe eine eigene Maske.

  Ausgabe (Standard: Assets\Masks im Repo):
    GAS_SIDES_EdgeMask.png          gemeinsame Maske (Schnittmenge)
    GAS_SIDES_EdgeMask_<X>.png      Maske je Gruppe
    GAS_SIDES_EdgeMask_vorschau.jpg gemeinsame Maske ueber je einem Beispielbild der Gruppen

  Hinweis: Die PNG enthaelt lineare Werte. In vvvv/Stride als lineare Textur laden (nicht sRGB), sonst werden die
  Werte beim Laden verbogen und Min/Max im Smoothstep stimmen nicht mehr.

  Aufruf:
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_KantenMaske.ps1
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_KantenMaske.ps1 -Groups "B,C,D" -Ramp 0.15
#>
param(
    [string]$MaskDir = "C:\_Backup_Asset-GAS-03\Image_SidesGefuellt\_gruppenmasken",
    [string]$Out = (Join-Path (Split-Path $PSScriptRoot -Parent) "Assets\Masks"),
    [string]$Root = "C:\asset-gas-03\Image",
    [string]$FileName = "GAS_SIDES_Color.png",
    [string]$Groups = "A,B,C,D,E",  # Gruppen fuer die gemeinsame Maske (Schnittmenge)
    [double]$Threshold = 0.8,       # Gruppenmaske: Anteil der Bilder mit Motiv (ab ca. 0.8 zeichnet sich der Bogen ab)
    [double]$Ramp = 0.10,           # Abstand zur Kante (Anteil der Bildhoehe), bei dem der Wert 1 erreicht
    [int]$Width = 1920,             # Ausgabegroesse (beide Haelften zusammen)
    [int]$Height = 540,
    [switch]$NoFit,                 # rohe (ausgefranste) Gruppenmaske statt angepasster Bogenform verwenden
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'

$code = @'
using System;
using System.IO;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;

public static class GasEdgeMask
{
    const int INF = int.MaxValue / 4;

    static float[] LoadGray(string path, out int W, out int H)
    {
        using (var img = new Bitmap(path))
        {
            W = img.Width; H = img.Height;
            var d = img.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            var buf = new byte[d.Stride * H]; Marshal.Copy(d.Scan0, buf, 0, buf.Length);
            int s = d.Stride; img.UnlockBits(d);
            var a = new float[W * H];
            for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) a[y * W + x] = buf[y * s + x * 3 + 1] / 255f;
            return a;
        }
    }

    static void SaveGray(float[] a, int W, int H, string path)
    {
        using (var bmp = new Bitmap(W, H, PixelFormat.Format24bppRgb))
        {
            var d = bmp.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.WriteOnly, PixelFormat.Format24bppRgb);
            var buf = new byte[d.Stride * H];
            for (int y = 0; y < H; y++) for (int x = 0; x < W; x++)
            {
                byte v = (byte)Math.Max(0, Math.Min(255, Math.Round(a[y * W + x] * 255)));
                int o = y * d.Stride + x * 3; buf[o] = v; buf[o + 1] = v; buf[o + 2] = v;
            }
            Marshal.Copy(buf, 0, d.Scan0, buf.Length); bmp.UnlockBits(d);
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            bmp.Save(path, ImageFormat.Png);
        }
    }

    // Gruppenmaske bilinear auf W x H, Schwelle -> bool
    static bool[] Resample(float[] c, int cw, int ch, int W, int H, double thr)
    {
        var m = new bool[W * H];
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                double u = (x + 0.5) * cw / W - 0.5, v = (y + 0.5) * ch / H - 0.5;
                int u0 = (int)Math.Floor(u), v0 = (int)Math.Floor(v); double fu = u - u0, fv = v - v0;
                int u1 = Math.Min(cw - 1, Math.Max(0, u0 + 1)), v1 = Math.Min(ch - 1, Math.Max(0, v0 + 1));
                u0 = Math.Min(cw - 1, Math.Max(0, u0)); v0 = Math.Min(ch - 1, Math.Max(0, v0));
                double val = (c[v0 * cw + u0] * (1 - fu) + c[v0 * cw + u1] * fu) * (1 - fv) + (c[v1 * cw + u0] * (1 - fu) + c[v1 * cw + u1] * fu) * fv;
                m[y * W + x] = val >= thr;
            }
        return m;
    }

    // je Haelfte: groesste Flaeche behalten, Loecher fuellen
    static void Clean(bool[] m, int W, int H, int x0, int hw)
    {
        var sub = new bool[hw * H];
        for (int y = 0; y < H; y++) for (int x = 0; x < hw; x++) sub[y * hw + x] = m[y * W + x0 + x];
        var lab = new int[hw * H]; int best = 0, bestSize = 0, cur = 0; var q = new Queue<int>();
        for (int s = 0; s < sub.Length; s++)
        {
            if (!sub[s] || lab[s] != 0) continue;
            cur++; int size = 0; lab[s] = cur; q.Enqueue(s);
            while (q.Count > 0)
            {
                int i = q.Dequeue(); size++; int x = i % hw, y = i / hw;
                int[] nb = { x > 0 ? i - 1 : -1, x < hw - 1 ? i + 1 : -1, y > 0 ? i - hw : -1, y < H - 1 ? i + hw : -1 };
                foreach (int j in nb) if (j >= 0 && sub[j] && lab[j] == 0) { lab[j] = cur; q.Enqueue(j); }
            }
            if (size > bestSize) { bestSize = size; best = cur; }
        }
        var reach = new bool[hw * H];
        for (int i = 0; i < sub.Length; i++)
        {
            int x = i % hw, y = i / hw;
            sub[i] = best != 0 && lab[i] == best;
        }
        for (int i = 0; i < sub.Length; i++)
        {
            int x = i % hw, y = i / hw;
            if ((x == 0 || y == 0 || x == hw - 1 || y == H - 1) && !sub[i] && !reach[i]) { reach[i] = true; q.Enqueue(i); }
        }
        while (q.Count > 0)
        {
            int i = q.Dequeue(); int x = i % hw, y = i / hw;
            int[] nb = { x > 0 ? i - 1 : -1, x < hw - 1 ? i + 1 : -1, y > 0 ? i - hw : -1, y < H - 1 ? i + hw : -1 };
            foreach (int j in nb) if (j >= 0 && !sub[j] && !reach[j]) { reach[j] = true; q.Enqueue(j); }
        }
        for (int y = 0; y < H; y++) for (int x = 0; x < hw; x++) { int i = y * hw + x; m[y * W + x0 + x] = sub[i] || !reach[i]; }
    }

    // Chamfer-3-4-Abstand zur naechsten Kante (ausserhalb der Maske oder ausserhalb der Haelfte), in Pixeln
    static float[] InnerDistance(bool[] m, int W, int H, int x0, int hw)
    {
        var d = new int[hw * H];
        for (int y = 0; y < H; y++) for (int x = 0; x < hw; x++) d[y * hw + x] = m[y * W + x0 + x] ? INF : 0;
        for (int y = 0; y < H; y++) for (int x = 0; x < hw; x++)
        {
            int i = y * hw + x; int v = d[i];
            v = Math.Min(v, (x > 0 ? d[i - 1] : 0) + 3); v = Math.Min(v, (y > 0 ? d[i - hw] : 0) + 3);
            v = Math.Min(v, (x > 0 && y > 0 ? d[i - hw - 1] : 0) + 4); v = Math.Min(v, (x < hw - 1 && y > 0 ? d[i - hw + 1] : 0) + 4);
            d[i] = v;
        }
        for (int y = H - 1; y >= 0; y--) for (int x = hw - 1; x >= 0; x--)
        {
            int i = y * hw + x; int v = d[i];
            v = Math.Min(v, (x < hw - 1 ? d[i + 1] : 0) + 3); v = Math.Min(v, (y < H - 1 ? d[i + hw] : 0) + 3);
            v = Math.Min(v, (x < hw - 1 && y < H - 1 ? d[i + hw + 1] : 0) + 4); v = Math.Min(v, (x > 0 && y < H - 1 ? d[i + hw - 1] : 0) + 4);
            d[i] = v;
        }
        var o = new float[hw * H];
        for (int i = 0; i < o.Length; i++) o[i] = d[i] / 3f;
        return o;
    }

    public static string LastFit = "";

    public static bool[] GroupMask(string png, int W, int H, double thr, bool fit)
    {
        int cw, ch; var c = LoadGray(png, out cw, out ch);
        var m = Resample(c, cw, ch, W, H, thr);
        int hw = W / 2; Clean(m, W, H, 0, hw); Clean(m, W, H, hw, hw);
        if (!fit) return m;
        LastFit = "";
        var o = new bool[W * H];
        for (int h = 0; h < 2; h++)
        {
            double[] p = FitArch(m, W, H, h * hw, hw);
            for (int y = 0; y < H; y++) for (int x = 0; x < hw; x++)
                o[y * W + h * hw + x] = Inside(p, (x + 0.5) / hw, (y + 0.5) / H);
            LastFit += string.Format(System.Globalization.CultureInfo.InvariantCulture,
                "{0}: Seiten {1:0.000}-{2:0.000}, unten {3:0.000}, Bogenansatz {4:0.000}, Scheitel {5:0.000}   ",
                h == 0 ? "L" : "R", p[0], 1 - p[0], p[1], p[2], p[3]);
        }
        return o;
    }

    // Bogenform je Haelfte (u, v in 0..1, v von oben): p = { Seitenabstand l, Unterkante vb, Bogenansatz vs, Scheitel va }
    // senkrechte Seiten bei l und 1-l, unten gerade bei vb, oben Ellipsenbogen von vs (Seiten) bis va (Mitte); vs = va -> Rechteck
    static bool Inside(double[] p, double u, double v)
    {
        double l = p[0], vb = p[1], vs = p[2], va = p[3];
        if (u < l || u > 1 - l || v > vb) return false;
        if (v >= vs) return true;
        double du = (u - 0.5) / (0.5 - l);
        if (Math.Abs(du) >= 1) return false;
        return v >= vs - (vs - va) * Math.Sqrt(1 - du * du);
    }

    static double[] FitArch(bool[] m, int W, int H, int x0, int hw)
    {
        int step = 4; var us = new List<double>(); var vs = new List<double>(); var ts = new List<bool>();
        for (int y = 0; y < H; y += step) for (int x = 0; x < hw; x += step)
        { us.Add((x + 0.5) / hw); vs.Add((y + 0.5) / H); ts.Add(m[y * W + x0 + x]); }
        Func<double[], double> iou = p =>
        {
            int inter = 0, uni = 0;
            for (int i = 0; i < ts.Count; i++) { bool a = Inside(p, us[i], vs[i]), b = ts[i]; if (a && b) inter++; if (a || b) uni++; }
            return uni == 0 ? 0 : (double)inter / uni;
        };
        double[] best = { 0.05, 0.95, 0.35, 0.05 }; double bestScore = iou(best);
        double[] lo = { 0.0, 0.5, 0.0, 0.0 }, hi = { 0.45, 1.0, 1.0, 1.0 };
        double delta = 0.25;
        for (int round = 0; round < 8; round++, delta *= 0.55)
            for (int k = 0; k < 4; k++)
                for (int s = -10; s <= 10; s++)
                {
                    var p = (double[])best.Clone();
                    p[k] = Math.Max(lo[k], Math.Min(hi[k], best[k] + delta * s / 10.0));
                    if (p[3] > p[2]) continue;           // Scheitel nicht unter dem Bogenansatz
                    if (p[2] > p[1]) continue;           // Bogenansatz nicht unter der Unterkante
                    double sc = iou(p);
                    if (sc > bestScore) { bestScore = sc; best = p; }
                }
        return best;
    }

    public static bool[] Intersect(bool[] a, bool[] b)
    {
        var o = new bool[a.Length]; for (int i = 0; i < a.Length; i++) o[i] = a[i] && b[i]; return o;
    }

    // Maske -> Rampe 0..1 und speichern; gibt den Anteil der Flaeche mit voller Verschiebung zurueck
    public static double Write(bool[] m, int W, int H, double rampFrac, string path)
    {
        int hw = W / 2; var a = new float[W * H]; double ramp = rampFrac * H; int full = 0;
        for (int h = 0; h < 2; h++)
        {
            var d = InnerDistance(m, W, H, h * hw, hw);
            for (int y = 0; y < H; y++) for (int x = 0; x < hw; x++)
            {
                float v = (float)Math.Min(1.0, d[y * hw + x] / ramp);
                a[y * W + h * hw + x] = v; if (v >= 1f) full++;
            }
        }
        SaveGray(a, W, H, path);
        return (double)full / (W * H);
    }

    // Vorschau: Beispielbilder, Maske rot ueberlagert (rot = keine Verschiebung), gruene Linie = Wert 0.5
    public static void Preview(string maskPng, string[] images, string[] labels, string path)
    {
        int mw, mh; var m = LoadGray(maskPng, out mw, out mh);
        int PW = 1600, PH = 450, gap = 26;
        using (var outBmp = new Bitmap(PW, (PH + gap) * images.Length, PixelFormat.Format24bppRgb))
        using (var g = Graphics.FromImage(outBmp))
        using (var ov = new Bitmap(mw, mh, PixelFormat.Format32bppArgb))
        using (var font = new Font("Segoe UI", 11, FontStyle.Bold))
        {
            for (int y = 0; y < mh; y++) for (int x = 0; x < mw; x++)
            {
                float v = m[y * mw + x];
                bool line = false;
                if (x > 0 && y > 0) { float a = m[y * mw + x - 1], b = m[(y - 1) * mw + x]; line = (v >= 0.5f) != (a >= 0.5f) || (v >= 0.5f) != (b >= 0.5f); }
                ov.SetPixel(x, y, line ? Color.FromArgb(255, 0, 255, 0) : Color.FromArgb((int)Math.Round((1 - v) * 150), 255, 0, 0));
            }
            g.Clear(Color.FromArgb(30, 30, 30));
            for (int k = 0; k < images.Length; k++)
            {
                int top = k * (PH + gap);
                g.DrawString(labels[k], font, Brushes.White, 6, top + 4);
                using (var img = Image.FromFile(images[k]))
                {
                    g.InterpolationMode = InterpolationMode.HighQualityBilinear;
                    g.DrawImage(img, new Rectangle(0, top + gap, PW, PH));
                }
                g.InterpolationMode = InterpolationMode.NearestNeighbor;
                g.DrawImage(ov, new Rectangle(0, top + gap, PW, PH));
            }
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            outBmp.Save(path, ImageFormat.Jpeg);
        }
    }
}
'@

try {
    Add-Type -TypeDefinition $code -ReferencedAssemblies System.Drawing -Language CSharp
    if (-not (Test-Path $MaskDir)) { throw "Gruppenmasken nicht gefunden: $MaskDir  (zuerst GAS_Sides_RandFuellen.ps1 ausfuehren)" }
    New-Item -ItemType Directory -Force -Path $Out | Out-Null

    $sel = @($Groups -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $all = @(Get-ChildItem $MaskDir -Filter "gruppe_*.png" | Sort-Object Name)
    if ($all.Count -eq 0) { throw "Keine gruppe_*.png in $MaskDir" }

    $common = $null
    foreach ($f in $all) {
        $g = $f.BaseName.Substring(7)
        $m = [GasEdgeMask]::GroupMask($f.FullName, $Width, $Height, $Threshold, -not $NoFit)
        $p = Join-Path $Out ("GAS_SIDES_EdgeMask_{0}.png" -f $g)
        $full = [GasEdgeMask]::Write($m, $Width, $Height, $Ramp, $p)
        Write-Host ("Gruppe {0,-5} volle Verschiebung auf {1,5:N1} % der Flaeche -> {2}" -f $g, ($full * 100), (Split-Path $p -Leaf))
        if (-not $NoFit) { Write-Host ("             " + [GasEdgeMask]::LastFit) }
        if ($sel -contains $g) { $common = if ($null -eq $common) { $m } else { [GasEdgeMask]::Intersect($common, $m) } }
    }
    if ($null -eq $common) { throw "Keine der Gruppen $Groups gefunden." }
    $mainPng = Join-Path $Out "GAS_SIDES_EdgeMask.png"
    $full = [GasEdgeMask]::Write($common, $Width, $Height, $Ramp, $mainPng)
    Write-Host ("Gemeinsam ({0}): volle Verschiebung auf {1:N1} % der Flaeche -> GAS_SIDES_EdgeMask.png" -f ($sel -join ','), ($full * 100))

    # Vorschau mit je einem Beispielbild der Gruppen
    $imgs = @(); $labels = @()
    foreach ($g in $sel) {
        $f = Get-ChildItem $Root -Directory | Where-Object { $_.Name -match ('_' + $g + '$') } | Sort-Object Name | Select-Object -First 1
        if ($f -and (Test-Path (Join-Path $f.FullName $FileName))) { $imgs += (Join-Path $f.FullName $FileName); $labels += ("Gruppe {0}: {1}" -f $g, $f.Name) }
    }
    if ($imgs.Count -gt 0) {
        [GasEdgeMask]::Preview($mainPng, [string[]]$imgs, [string[]]$labels, (Join-Path $Out "GAS_SIDES_EdgeMask_vorschau.jpg"))
    }
    Write-Host "Ergebnisse: $Out"
    Write-Host "Im Shader: Rotkanal mit der UNVERSCHOBENEN UV lesen, Smoothstep (z. B. 0.2 / 0.8), mit Noise-, Refraction- (und Blur-)Anteil multiplizieren."
}
catch {
    Write-Host ""
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Enter druecken zum Schliessen" | Out-Null }
    exit 1
}
if (-not $NoPause) { Invoke-Item $Out; Write-Host ""; Read-Host "Enter druecken zum Schliessen" | Out-Null }
