<#
  GAS_Sides_Bogenanalyse.ps1

  Ermittelt die in den Stirnseiten-Bildern (GAS_SIDES_Color.png) gemalte Bogenform,
  gruppiert nach der Endung des Ordnernamens (_A, _B, _C, _D, _E, ohne Endung).

  Ausgabe (Standard: Desktop\GAS_Bogenanalyse):
    uebersicht.png        je Gruppe: Abdeckung (hell = in vielen Bildern hell) + 50%-Kontur
    kontur_vergleich.png  alle Gruppen-Konturen uebereinander, farbig
    gruppe_<X>.png        Abdeckung + Kontur einer Gruppe, groesser
    gruppen.csv           Kennzahlen je Gruppe und Bildhaelfte (Anteile 0..1)
    bilder.csv            je Bild: Uebereinstimmung (IoU) mit der Form seiner Gruppe, Ausreisser oben

  Aufruf:
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_Bogenanalyse.ps1
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_Bogenanalyse.ps1 -Root "C:\asset-gas-03\Image" -Out "C:\temp\analyse"
#>
param(
    [string]$Root = "C:\asset-gas-03\Image",
    [string]$Out = (Join-Path ([Environment]::GetFolderPath('Desktop')) "GAS_Bogenanalyse"),
    [string]$FileName = "GAS_SIDES_Color.png",
    [int]$Width = 480,          # Analyse-Aufloesung (32:9)
    [int]$Height = 135,
    [int]$BlurRadius = 3,       # Glaettung in Analyse-Pixeln
    [double]$Threshold = 0.15,  # "hell" = ueber 15 % der Bildhelligkeit (95. Perzentil)
    [switch]$NoPause
)

# System.Drawing + Add-Type laufen zuverlaessig in Windows PowerShell 5.1
if ($PSVersionTable.PSEdition -eq 'Core') {
    Write-Host "Starte in Windows PowerShell neu ..."
    $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $PSCommandPath)
    $a += "-Root", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $Root))
    $a += "-Out", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $Out))
    $a += "-FileName", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $FileName))
    $a += "-Width", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $Width))
    $a += "-Height", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $Height))
    $a += "-BlurRadius", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $BlurRadius))
    $a += "-Threshold", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $Threshold))
    if ($NoPause) { $a += "-NoPause" }
    & powershell.exe @a
    exit $LASTEXITCODE
}

$ErrorActionPreference = 'Stop'

$code = @'
using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;

public static class GasArch
{
    static readonly CultureInfo IC = CultureInfo.InvariantCulture;

    static float[] LoadLum(string path, int W, int H)
    {
        using (var src = Image.FromFile(path))
        using (var bmp = new Bitmap(W, H, PixelFormat.Format24bppRgb))
        {
            using (var g = Graphics.FromImage(bmp))
            using (var ia = new ImageAttributes())
            {
                ia.SetWrapMode(WrapMode.TileFlipXY);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.CompositingMode = CompositingMode.SourceCopy;
                g.DrawImage(src, new Rectangle(0, 0, W, H), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel, ia);
            }
            var d = bmp.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            var buf = new byte[d.Stride * H];
            Marshal.Copy(d.Scan0, buf, 0, buf.Length);
            int stride = d.Stride;
            bmp.UnlockBits(d);
            var L = new float[W * H];
            for (int y = 0; y < H; y++)
                for (int x = 0; x < W; x++)
                {
                    int o = y * stride + x * 3; // BGR
                    L[y * W + x] = (0.0722f * buf[o] + 0.7152f * buf[o + 1] + 0.2126f * buf[o + 2]) / 255f;
                }
            return L;
        }
    }

    static float[] Blur(float[] a, int W, int H, int r)
    {
        if (r <= 0) return (float[])a.Clone();
        var t = new float[a.Length];
        var o = new float[a.Length];
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                float s = 0; int c = 0;
                for (int k = -r; k <= r; k++) { int xx = x + k; if (xx < 0 || xx >= W) continue; s += a[y * W + xx]; c++; }
                t[y * W + x] = s / c;
            }
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                float s = 0; int c = 0;
                for (int k = -r; k <= r; k++) { int yy = y + k; if (yy < 0 || yy >= H) continue; s += t[yy * W + x]; c++; }
                o[y * W + x] = s / c;
            }
        return o;
    }

    static float Percentile(float[] a, double p)
    {
        var c = (float[])a.Clone();
        Array.Sort(c);
        int i = (int)Math.Round(p * (c.Length - 1));
        return c[Math.Max(0, Math.Min(c.Length - 1, i))];
    }

    static bool[] Contour(bool[] m, int W, int H)
    {
        var c = new bool[m.Length];
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                int i = y * W + x;
                if (!m[i]) continue;
                bool edge = x == 0 || y == 0 || x == W - 1 || y == H - 1
                    || !m[i - 1] || !m[i + 1] || !m[i - W] || !m[i + W];
                c[i] = edge;
            }
        return c;
    }

    // RGB-Puffer (W*H*3, 0..255) -> PNG, Faktor s vergroessert (Nearest)
    static Bitmap ToBitmap(byte[] rgb, int W, int H, int s)
    {
        var bmp = new Bitmap(W * s, H * s, PixelFormat.Format24bppRgb);
        var d = bmp.LockBits(new Rectangle(0, 0, W * s, H * s), ImageLockMode.WriteOnly, PixelFormat.Format24bppRgb);
        var buf = new byte[d.Stride * H * s];
        for (int y = 0; y < H * s; y++)
            for (int x = 0; x < W * s; x++)
            {
                int i = ((y / s) * W + (x / s)) * 3;
                int o = y * d.Stride + x * 3;
                buf[o] = rgb[i + 2]; buf[o + 1] = rgb[i + 1]; buf[o + 2] = rgb[i];
            }
        Marshal.Copy(buf, 0, d.Scan0, buf.Length);
        bmp.UnlockBits(d);
        return bmp;
    }

    static readonly int[][] Palette = {
        new[]{255, 80, 80}, new[]{80, 200, 255}, new[]{255, 220, 60}, new[]{120, 255, 120},
        new[]{255, 120, 255}, new[]{255, 160, 60}, new[]{200, 200, 200}, new[]{60, 255, 220}
    };

    public static string GroupKey(string folderName)
    {
        var m = Regex.Match(folderName, @"_([A-Za-z])$");
        return m.Success ? m.Groups[1].Value.ToUpperInvariant() : "ohne";
    }

    public static string Run(string[] files, string outDir, int W, int H, int r, double rel)
    {
        Directory.CreateDirectory(outDir);
        int n = files.Length;
        var keys = new string[n];
        var masks = new bool[n][];
        var lums = new float[n][];
        var ok = new bool[n];
        for (int i = 0; i < n; i++)
        {
            keys[i] = GroupKey(new DirectoryInfo(Path.GetDirectoryName(files[i])).Name);
            try
            {
                var B = Blur(LoadLum(files[i], W, H), W, H, r);
                float p95 = Math.Max(1e-4f, Percentile(B, 0.95));
                float thr = (float)Math.Max(0.02, rel * p95);
                var m = new bool[W * H];
                var l = new float[W * H];
                for (int k = 0; k < m.Length; k++) { m[k] = B[k] > thr; l[k] = Math.Min(1f, B[k] / p95); }
                masks[i] = m; lums[i] = l; ok[i] = true;
            }
            catch (Exception e)
            {
                Console.WriteLine("  Nicht lesbar: " + files[i] + " (" + e.Message + ")");
            }
            if ((i + 1) % 10 == 0 || i == n - 1) Console.WriteLine("  " + (i + 1) + " / " + n);
        }

        var groups = new SortedDictionary<string, List<int>>(StringComparer.Ordinal);
        for (int i = 0; i < n; i++)
        {
            if (!ok[i]) continue;
            if (!groups.ContainsKey(keys[i])) groups[keys[i]] = new List<int>();
            groups[keys[i]].Add(i);
        }

        var gcsv = new StringBuilder();
        gcsv.AppendLine("Gruppe;Anzahl;Bildhaelfte;Scheitel_oben;Links_25;Rechts_25;Links_50;Rechts_50;Links_75;Rechts_75;Flaeche");
        var bcsv = new List<Tuple<double, string>>();
        var m50s = new Dictionary<string, bool[]>();
        var covs = new Dictionary<string, float[]>();

        foreach (var kv in groups)
        {
            var idx = kv.Value;
            var cov = new float[W * H];
            var mean = new float[W * H];
            foreach (int i in idx)
                for (int k = 0; k < cov.Length; k++) { if (masks[i][k]) cov[k] += 1; mean[k] += lums[i][k]; }
            for (int k = 0; k < cov.Length; k++) { cov[k] /= idx.Count; mean[k] /= idx.Count; }
            var m50 = cov.Select(v => v >= 0.5f).ToArray();
            m50s[kv.Key] = m50; covs[kv.Key] = cov;

            for (int h = 0; h < 2; h++)
            {
                int hw = W / 2, x0 = h * hw, cx = x0 + hw / 2;
                int top = -1;
                for (int y = 0; y < H; y++) if (m50[y * W + cx]) { top = y; break; }
                var parts = new List<string>();
                parts.Add(top < 0 ? "" : ((double)top / H).ToString("0.000", IC));
                foreach (double fr in new[] { 0.25, 0.5, 0.75 })
                {
                    int y = (int)(fr * H), lft = -1, rgt = -1;
                    for (int x = x0; x < x0 + hw; x++) if (m50[y * W + x]) { if (lft < 0) lft = x; rgt = x; }
                    parts.Add(lft < 0 ? "" : ((double)(lft - x0) / hw).ToString("0.000", IC));
                    parts.Add(rgt < 0 ? "" : ((double)(rgt - x0 + 1) / hw).ToString("0.000", IC));
                }
                int area = 0;
                for (int y = 0; y < H; y++) for (int x = x0; x < x0 + hw; x++) if (m50[y * W + x]) area++;
                parts.Add(((double)area / (hw * H)).ToString("0.000", IC));
                gcsv.AppendLine(kv.Key + ";" + idx.Count + ";" + (h == 0 ? "links" : "rechts") + ";" + string.Join(";", parts));
            }

            foreach (int i in idx)
            {
                int inter = 0, uni = 0;
                for (int k = 0; k < m50.Length; k++) { bool a = masks[i][k], b = m50[k]; if (a && b) inter++; if (a || b) uni++; }
                double iou = uni == 0 ? 1 : (double)inter / uni;
                bcsv.Add(Tuple.Create(iou, kv.Key + ";" + iou.ToString("0.000", IC) + ";" + new DirectoryInfo(Path.GetDirectoryName(files[i])).Name));
            }

            // Gruppenbild: links Abdeckung, rechts mittlere Helligkeit, beide mit roter 50%-Kontur
            var con = Contour(m50, W, H);
            var rgb = new byte[W * H * 3 * 2];
            int W2 = W * 2;
            for (int y = 0; y < H; y++)
                for (int x = 0; x < W; x++)
                {
                    int k = y * W + x;
                    byte c1 = (byte)(cov[k] * 255), c2 = (byte)(mean[k] * 255);
                    int o1 = (y * W2 + x) * 3, o2 = (y * W2 + x + W) * 3;
                    rgb[o1] = rgb[o1 + 1] = rgb[o1 + 2] = c1;
                    rgb[o2] = rgb[o2 + 1] = rgb[o2 + 2] = c2;
                    if (con[k]) { rgb[o1] = 255; rgb[o1 + 1] = 0; rgb[o1 + 2] = 0; rgb[o2] = 255; rgb[o2 + 1] = 0; rgb[o2 + 2] = 0; }
                }
            using (var bmp = ToBitmap(rgb, W2, H, 2))
            using (var g = Graphics.FromImage(bmp))
            using (var f = new Font("Segoe UI", 14, FontStyle.Bold))
            {
                g.DrawString("Gruppe " + kv.Key + " (" + idx.Count + " Bilder)  |  links: Abdeckung  |  rechts: mittlere Helligkeit", f, Brushes.Yellow, 8, 6);
                bmp.Save(Path.Combine(outDir, "gruppe_" + kv.Key + ".png"), ImageFormat.Png);
            }
        }

        // Uebersicht: Abdeckung je Gruppe untereinander
        int S = 2, rowH = H * S + 34;
        using (var ov = new Bitmap(W * S, Math.Max(1, rowH * groups.Count), PixelFormat.Format24bppRgb))
        using (var g = Graphics.FromImage(ov))
        using (var f = new Font("Segoe UI", 13, FontStyle.Bold))
        {
            g.Clear(Color.FromArgb(30, 30, 30));
            int row = 0;
            foreach (var kv in groups)
            {
                var cov = covs[kv.Key]; var con = Contour(m50s[kv.Key], W, H);
                var rgb = new byte[W * H * 3];
                for (int k = 0; k < W * H; k++)
                {
                    byte c = (byte)(cov[k] * 255);
                    rgb[k * 3] = rgb[k * 3 + 1] = rgb[k * 3 + 2] = c;
                    if (con[k]) { rgb[k * 3] = 255; rgb[k * 3 + 1] = 0; rgb[k * 3 + 2] = 0; }
                }
                using (var b = ToBitmap(rgb, W, H, S)) g.DrawImage(b, 0, row * rowH + 34);
                g.DrawString("Gruppe " + kv.Key + "  (" + kv.Value.Count + " Bilder)", f, Brushes.White, 6, row * rowH + 6);
                row++;
            }
            ov.Save(Path.Combine(outDir, "uebersicht.png"), ImageFormat.Png);
        }

        // Konturvergleich: alle Gruppen-Konturen farbig uebereinander
        {
            var rgb = new byte[W * H * 3];
            int gi = 0;
            var legend = new List<Tuple<string, int[]>>();
            foreach (var kv in groups)
            {
                var col = Palette[gi % Palette.Length];
                var con = Contour(m50s[kv.Key], W, H);
                for (int k = 0; k < W * H; k++) if (con[k]) { rgb[k * 3] = (byte)col[0]; rgb[k * 3 + 1] = (byte)col[1]; rgb[k * 3 + 2] = (byte)col[2]; }
                legend.Add(Tuple.Create(kv.Key + " (" + kv.Value.Count + ")", col));
                gi++;
            }
            for (int y = 0; y < H; y++) { int k = y * W + W / 2; rgb[k * 3] = rgb[k * 3 + 1] = rgb[k * 3 + 2] = 90; }
            using (var bmp = ToBitmap(rgb, W, H, 3))
            using (var g = Graphics.FromImage(bmp))
            using (var f = new Font("Segoe UI", 13, FontStyle.Bold))
            {
                int lx = 8;
                foreach (var l in legend)
                {
                    using (var br = new SolidBrush(Color.FromArgb(l.Item2[0], l.Item2[1], l.Item2[2])))
                        g.DrawString(l.Item1, f, br, lx, 6);
                    lx += 110;
                }
                bmp.Save(Path.Combine(outDir, "kontur_vergleich.png"), ImageFormat.Png);
            }
        }

        File.WriteAllText(Path.Combine(outDir, "gruppen.csv"), gcsv.ToString(), new UTF8Encoding(true));
        var b2 = new StringBuilder("Gruppe;IoU_zur_Gruppenform;Ordner\r\n");
        foreach (var t in bcsv.OrderBy(t => t.Item1)) b2.AppendLine(t.Item2);
        File.WriteAllText(Path.Combine(outDir, "bilder.csv"), b2.ToString(), new UTF8Encoding(true));

        var sum = new StringBuilder();
        foreach (var kv in groups)
        {
            var ious = bcsv.Where(t => t.Item2.StartsWith(kv.Key + ";")).Select(t => t.Item1).ToList();
            sum.AppendLine(string.Format(IC, "  Gruppe {0,-5} {1,4} Bilder   IoU Mittel {2:0.00}   Minimum {3:0.00}",
                kv.Key, kv.Value.Count, ious.Average(), ious.Min()));
        }
        return sum.ToString();
    }
}
'@

trap {
    Write-Host ""
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Enter druecken zum Schliessen" | Out-Null }
    exit 1
}

Add-Type -TypeDefinition $code -ReferencedAssemblies System.Drawing -Language CSharp

if (-not (Test-Path $Root)) { throw "Ordner nicht gefunden: $Root" }
$files = @(Get-ChildItem $Root -Recurse -Filter $FileName | Sort-Object FullName | ForEach-Object FullName)
if ($files.Count -eq 0) { throw "Keine $FileName unter $Root gefunden." }

Write-Host "Analysiere $($files.Count) Bilder aus $Root ..."
$summary = [GasArch]::Run([string[]]$files, $Out, $Width, $Height, $BlurRadius, $Threshold)
Write-Host ""
Write-Host "Gruppen (IoU = Uebereinstimmung der Bilder mit der Form ihrer Gruppe, 1.00 = identisch):"
Write-Host $summary
Write-Host "Ergebnisse: $Out"
Write-Host "  uebersicht.png, kontur_vergleich.png, gruppe_*.png, gruppen.csv, bilder.csv"
if (-not $NoPause) { Invoke-Item $Out; Write-Host ""; Read-Host "Enter druecken zum Schliessen" | Out-Null }
