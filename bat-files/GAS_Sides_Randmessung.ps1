<#
  GAS_Sides_Randmessung.ps1

  Misst in jedem Stirnseiten-Bild (GAS_SIDES_Color.png) je Bildhaelfte den schwarzen Rand
  oben, unten, links und rechts. Diese Raender erscheinen auf der Wand als gerade Kanten.

  Ausgabe (Standard: Desktop\GAS_Randmessung):
    raender.csv                   je Bild und Haelfte die Randbreiten in Prozent, groesste zuerst
                                  (Ecken_oben = Rand oben nur in den aeusseren 15 %, fuer Bilder mit Bogen in der Mitte)
    kontaktbogen_raender_N.png    betroffene Bilder, gruener Rahmen = erkannter Motivbereich
    (Bilder ohne Rand stehen nur in der CSV)

  Eine Zeile (Spalte) zaehlt als Rand, wenn mindestens -RowFraction (Standard 80 %) ihrer Pixel
  dunkler als -DarkLevel (Standard 6 % Helligkeit) sind, von aussen nach innen durchgehend.

  Aufruf:
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_Randmessung.ps1
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_Randmessung.ps1 -Root "C:\asset-gas-03\Image" -Out "C:\temp\raender"
#>
param(
    [string]$Root = "C:\asset-gas-03\Image",
    [string]$Out = (Join-Path ([Environment]::GetFolderPath('Desktop')) "GAS_Randmessung"),
    [string]$FileName = "GAS_SIDES_Color.png",
    [double]$DarkLevel = 0.06,     # Helligkeit 0..1, darunter gilt ein Pixel als schwarz
    [double]$RowFraction = 0.80,   # Anteil schwarzer Pixel, ab dem eine Zeile/Spalte Rand ist
    [double]$MinMargin = 0.5,      # Rand in Prozent, ab dem ein Bild als betroffen gilt
    [int]$PerPage = 60,            # Bilder pro Kontaktbogen-Seite
    [switch]$NoPause
)

if ($PSVersionTable.PSEdition -eq 'Core') {
    Write-Host "Starte in Windows PowerShell neu ..."
    $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $PSCommandPath)
    $a += "-Root", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $Root))
    $a += "-Out", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $Out))
    $a += "-FileName", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $FileName))
    $a += "-DarkLevel", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $DarkLevel))
    $a += "-RowFraction", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $RowFraction))
    $a += "-MinMargin", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $MinMargin))
    $a += "-PerPage", ([string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $PerPage))
    if ($NoPause) { $a += "-NoPause" }
    & powershell.exe @a
    exit $LASTEXITCODE
}

$ErrorActionPreference = 'Stop'

trap {
    Write-Host ""
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Enter druecken zum Schliessen" | Out-Null }
    exit 1
}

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
using System.Runtime.InteropServices;

public static class GasMargins
{
    static readonly CultureInfo IC = CultureInfo.InvariantCulture;
    const int W = 1920, H = 540, HW = W / 2;          // Messaufloesung (1/4 von 7680x2160)
    const int TW = 640, TH = 180;                     // Vorschau

    class Result
    {
        public string Folder;
        public double[] M = new double[8];   // L_oben, L_unten, L_links, L_rechts, R_oben, R_unten, R_links, R_rechts (Prozent)
        public int[] Px = new int[8];        // dieselben Werte in Messpixeln
        public double[] Corner = new double[2]; // Rand oben in den aeusseren 15 % je Haelfte (Bogenform), Prozent
        public double Max;
        public Bitmap Thumb;
        public string Error;
    }

    static Bitmap LoadScaled(string path, int w, int h)
    {
        using (var src = Image.FromFile(path))
        {
            var bmp = new Bitmap(w, h, PixelFormat.Format24bppRgb);
            using (var g = Graphics.FromImage(bmp))
            using (var ia = new ImageAttributes())
            {
                ia.SetWrapMode(WrapMode.TileFlipXY);
                g.InterpolationMode = InterpolationMode.HighQualityBilinear;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.CompositingMode = CompositingMode.SourceCopy;
                g.DrawImage(src, new Rectangle(0, 0, w, h), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel, ia);
            }
            return bmp;
        }
    }

    static bool[] DarkMap(Bitmap bmp, double level)
    {
        var d = bmp.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
        var buf = new byte[d.Stride * H];
        Marshal.Copy(d.Scan0, buf, 0, buf.Length);
        int stride = d.Stride;
        bmp.UnlockBits(d);
        var dark = new bool[W * H];
        float lv = (float)level;
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                int o = y * stride + x * 3;
                float l = (0.0722f * buf[o] + 0.7152f * buf[o + 1] + 0.2126f * buf[o + 2]) / 255f;
                dark[y * W + x] = l < lv;
            }
        return dark;
    }

    static double RowDark(bool[] dark, int y, int x0, int x1)
    {
        int c = 0; for (int x = x0; x < x1; x++) if (dark[y * W + x]) c++;
        return (double)c / (x1 - x0);
    }

    static double ColDark(bool[] dark, int x, int y0, int y1)
    {
        if (y1 <= y0) return 1;
        int c = 0; for (int y = y0; y < y1; y++) if (dark[y * W + x]) c++;
        return (double)c / (y1 - y0);
    }

    static void Measure(bool[] dark, int half, double frac, int[] px)
    {
        int x0 = half * HW, x1 = x0 + HW;
        int top = 0; while (top < H / 2 && RowDark(dark, top, x0, x1) >= frac) top++;
        int bot = 0; while (bot < H / 2 && RowDark(dark, H - 1 - bot, x0, x1) >= frac) bot++;
        int y0 = top, y1 = H - bot;
        int lft = 0; while (lft < HW / 2 && ColDark(dark, x0 + lft, y0, y1) >= frac) lft++;
        int rgt = 0; while (rgt < HW / 2 && ColDark(dark, x1 - 1 - rgt, y0, y1) >= frac) rgt++;
        int b = half * 4;
        px[b] = top; px[b + 1] = bot; px[b + 2] = lft; px[b + 3] = rgt;
    }

    // Rand oben nur in den aeusseren Streifen (je 15 % Breite) - erkennt Bilder mit Bogen in der Mitte
    static double CornerTop(bool[] dark, int half, double frac)
    {
        int x0 = half * HW, bw = (int)(HW * 0.15);
        int a = 0; while (a < H / 2 && RowDark(dark, a, x0, x0 + bw) >= frac) a++;
        int c = 0; while (c < H / 2 && RowDark(dark, c, x0 + HW - bw, x0 + HW) >= frac) c++;
        return 100.0 * Math.Max(a, c) / H;
    }

    public static string Run(string[] files, string outDir, double level, double frac, double minMargin, int perPage)
    {
        Directory.CreateDirectory(outDir);
        var results = new List<Result>();
        for (int i = 0; i < files.Length; i++)
        {
            var r = new Result { Folder = new DirectoryInfo(Path.GetDirectoryName(files[i])).Name };
            try
            {
                using (var bmp = LoadScaled(files[i], W, H))
                {
                    var dark = DarkMap(bmp, level);
                    Measure(dark, 0, frac, r.Px);
                    Measure(dark, 1, frac, r.Px);
                    for (int k = 0; k < 8; k++)
                    {
                        bool vertical = (k % 4) < 2;
                        r.M[k] = 100.0 * r.Px[k] / (vertical ? H : HW);
                    }
                    r.Corner[0] = CornerTop(dark, 0, frac);
                    r.Corner[1] = CornerTop(dark, 1, frac);
                    r.Max = Math.Max(r.M.Max(), r.Corner.Max());
                    if (r.Max >= minMargin)
                    {
                        var t = new Bitmap(TW, TH, PixelFormat.Format24bppRgb);
                        using (var g = Graphics.FromImage(t))
                        {
                            g.InterpolationMode = InterpolationMode.HighQualityBilinear;
                            g.DrawImage(bmp, new Rectangle(0, 0, TW, TH));
                            using (var pen = new Pen(Color.Lime, 1))
                            using (var sep = new Pen(Color.FromArgb(180, 255, 60, 60), 1))
                            {
                                for (int h = 0; h < 2; h++)
                                {
                                    int b = h * 4; double s = (double)TW / W;
                                    int x0 = (int)((h * HW + r.Px[b + 2]) * s);
                                    int x1 = (int)(((h + 1) * HW - r.Px[b + 3]) * s) - 1;
                                    int y0 = (int)(r.Px[b] * s);
                                    int y1 = (int)((H - r.Px[b + 1]) * s) - 1;
                                    g.DrawRectangle(pen, x0, y0, Math.Max(1, x1 - x0), Math.Max(1, y1 - y0));
                                }
                                g.DrawLine(sep, TW / 2, 0, TW / 2, TH);
                            }
                        }
                        r.Thumb = t;
                    }
                }
            }
            catch (Exception e)
            {
                r.Error = e.Message;
                Console.WriteLine("  Nicht lesbar: " + files[i] + " (" + e.Message + ")");
            }
            results.Add(r);
            if ((i + 1) % 10 == 0 || i == files.Length - 1) Console.WriteLine("  " + (i + 1) + " / " + files.Length);
        }

        // CSV
        var sb = new StringBuilder();
        sb.AppendLine("Ordner;Max_Prozent;Status;L_oben;L_unten;L_links;L_rechts;R_oben;R_unten;R_links;R_rechts;L_Ecken_oben;R_Ecken_oben");
        foreach (var r in results.OrderByDescending(r => r.Max))
        {
            if (r.Error != null) { sb.AppendLine(r.Folder + ";;FEHLER;;;;;;;;;;"); continue; }
            sb.Append(r.Folder).Append(';').Append(r.Max.ToString("0.0", IC)).Append(';')
              .Append(r.Max >= minMargin ? "Rand" : "ok");
            foreach (var v in r.M) sb.Append(';').Append(v.ToString("0.0", IC));
            foreach (var v in r.Corner) sb.Append(';').Append(v.ToString("0.0", IC));
            sb.AppendLine();
        }
        File.WriteAllText(Path.Combine(outDir, "raender.csv"), sb.ToString(), new UTF8Encoding(true));

        // Kontaktboegen
        var hit = results.Where(r => r.Thumb != null).OrderByDescending(r => r.Max).ToList();
        int cols = 3, label = 34, gap = 8;
        int pages = (hit.Count + perPage - 1) / perPage;
        foreach (var f in Directory.GetFiles(outDir, "kontaktbogen_raender_*.png")) File.Delete(f);
        for (int p = 0; p < pages; p++)
        {
            var part = hit.Skip(p * perPage).Take(perPage).ToList();
            int rows = (part.Count + cols - 1) / cols;
            int SW = cols * TW + (cols + 1) * gap, SH = rows * (TH + label + gap) + gap;
            using (var sheet = new Bitmap(SW, SH, PixelFormat.Format24bppRgb))
            using (var g = Graphics.FromImage(sheet))
            using (var f1 = new Font("Segoe UI", 9, FontStyle.Bold))
            using (var f2 = new Font("Consolas", 8))
            {
                g.Clear(Color.FromArgb(28, 28, 28));
                for (int i = 0; i < part.Count; i++)
                {
                    var r = part[i];
                    int x = gap + (i % cols) * (TW + gap), y = gap + (i / cols) * (TH + label + gap);
                    string name = r.Folder.Length > 70 ? r.Folder.Substring(0, 67) + "..." : r.Folder;
                    g.DrawString(name, f1, Brushes.White, x, y);
                    string m = string.Format(IC, "L o{0,4:0.0} u{1,4:0.0} l{2,4:0.0} r{3,4:0.0} E{8,4:0.0}  R o{4,4:0.0} u{5,4:0.0} l{6,4:0.0} r{7,4:0.0} E{9,4:0.0} %",
                        r.M[0], r.M[1], r.M[2], r.M[3], r.M[4], r.M[5], r.M[6], r.M[7], r.Corner[0], r.Corner[1]);
                    g.DrawString(m, f2, Brushes.Yellow, x, y + 16);
                    g.DrawImage(r.Thumb, x, y + label);
                }
                sheet.Save(Path.Combine(outDir, "kontaktbogen_raender_" + (p + 1) + ".png"), ImageFormat.Png);
            }
        }
        foreach (var r in hit) r.Thumb.Dispose();

        // Zusammenfassung
        var ok = results.Where(r => r.Error == null).ToList();
        var sum = new StringBuilder();
        sum.AppendLine("  Bilder gesamt:        " + results.Count);
        sum.AppendLine("  mit Rand (>= " + minMargin.ToString("0.0", IC) + " %): " + hit.Count);
        sum.AppendLine("  ohne Rand:            " + ok.Count(r => r.Max < minMargin));
        sum.AppendLine("  nicht lesbar:         " + results.Count(r => r.Error != null));
        sum.AppendLine();
        sum.AppendLine("  Rand oben inkl. Ecken (groesster Wert beider Haelften):");
        var bins = new[] { 0.5, 2, 4, 6, 8, 10, 15, 100 };
        double lo = 0;
        foreach (var b in bins)
        {
            int c = ok.Count(r => { double t = Math.Max(Math.Max(r.M[0], r.M[4]), r.Corner.Max()); return t >= lo && t < b; });
            sum.AppendLine(string.Format(IC, "    {0,5:0.0} - {1,5:0.0} %: {2,4} Bilder", lo, b, c));
            lo = b;
        }
        sum.AppendLine("  Seiten: " + pages + " Kontaktbogen-Seite(n)");
        return sum.ToString();
    }
}
'@

Add-Type -TypeDefinition $code -ReferencedAssemblies System.Drawing -Language CSharp

if (-not (Test-Path $Root)) { throw "Ordner nicht gefunden: $Root" }
$files = @(Get-ChildItem $Root -Recurse -Filter $FileName | Sort-Object FullName | ForEach-Object FullName)
if ($files.Count -eq 0) { throw "Keine $FileName unter $Root gefunden." }

Write-Host "Messe Raender in $($files.Count) Bildern aus $Root ..."
$summary = [GasMargins]::Run([string[]]$files, $Out, $DarkLevel, $RowFraction, $MinMargin, $PerPage)
Write-Host ""
Write-Host $summary
Write-Host "Ergebnisse: $Out"
Write-Host "  raender.csv, kontaktbogen_raender_*.png"
if (-not $NoPause) { Invoke-Item $Out; Write-Host ""; Read-Host "Enter druecken zum Schliessen" | Out-Null }
