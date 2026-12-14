<#
  GAS_Sides_RandFuellen.ps1

  Fuellt in den Stirnseiten-Bildern (GAS_SIDES_Color.png) den Bereich ausserhalb des gemalten Bogens
  mit gespiegeltem Motiv. Verschieben die Noise-/Transition-Effekte in Blend.vl die UVs, landen sie
  dann auf Motiv statt auf der dunklen Bogenkante.

  Je Bildhaelfte:
    1. Gruppenmaske: Bogenform der Gruppe (_A .. _E, ohne Endung), berechnet wie in GAS_Sides_Bogenanalyse.ps1
       (Anteil der Bilder, die an der Stelle hell sind; Maske = Anteil >= -GroupThreshold).
    2. Fuellbereich = Flaechen in der Farbe des aeusseren Bildrands (dunkel, gleichmaessig), die vom Rand her
       zusammenhaengen; gesucht wird nur ausserhalb der Gruppenmaske und im Band -Ring innerhalb davon.
       Echtes Motiv bleibt erhalten. Mit -Gruppenmaske wird zusaetzlich alles ausserhalb der Gruppenmaske gefuellt.
       Dazu kommt das Sicherheitsband -Inset (deckt die gemalte Kantenlinie ab).
    3. Jeder Pixel im Fuellbereich bekommt den Pixel, der an der naechsten Motivkante gespiegelt liegt.
       An der Kante ist der Uebergang dadurch nahtlos.

  Die Originale werden nicht veraendert. Ausgabe (Standard C:\_Backup_Asset-GAS-03\Image_SidesGefuellt):
    <Ordner>\GAS_SIDES_Color.png   gefuellte Kopie
    _vorschau\<Ordner>.png         oben Original, Mitte gefuellt, unten Fuellbereich rot markiert
    _gruppenmasken\gruppe_<X>.png  Bogenform je Gruppe (hell = in vielen Bildern Motiv)
    protokoll.csv                  je Bild und Haelfte: Anteil Fuellbereich, Status

  Aufruf:
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_RandFuellen.ps1
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_RandFuellen.ps1 -Only "roteblaetter*","hearts-11_*"
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_RandFuellen.ps1 -Inset 0.02 -RebuildMasks
#>
param(
    [string]$Root = "C:\asset-gas-03\Image",
    [string]$Out = "C:\_Backup_Asset-GAS-03\Image_SidesGefuellt",
    [string]$FileName = "GAS_SIDES_Color.png",
    [string[]]$Only = @(),          # nur diese Ordner (Platzhalter * erlaubt); Gruppenmasken nutzen trotzdem alle Bilder
    [double]$GroupThreshold = 0.5,  # Gruppenmaske: Anteil der Bilder mit Motiv an der Stelle
    [double]$DarkLevel = 0.20,      # Helligkeit 0..1: Rand ist dunkler als dieser Wert ...
    [double]$StdMax = 0.02,         # ... und gleichmaessig: lokale Streuung der Helligkeit unter diesem Wert
    [double]$ColorTol = 0.06,       # ... und farblich nah am aeusseren Bildrand (max. Abweichung je Kanal, 0..1)
    [double]$Ring = 0.18,           # Band innerhalb der Gruppenmaske (Anteil der Bildhoehe), in dem dunkle Randflaechen mitgefuellt werden
    [double]$Inset = 0.015,         # Sicherheitsband um den Fuellbereich (Anteil der Bildhoehe)
    [int]$CloseRadius = 2,          # schliesst kleine helle Punkte (Sterne) im schwarzen Rand, in Arbeitspixeln (= 4 Bildpixel)
    [double]$MinValid = 0.3,        # bleibt weniger Motivflaeche als dieser Anteil, wird die Haelfte nicht veraendert
    [double]$MinEdgeMotif = 0.6,    # nur fuellen, wenn an der Grenze zum Fuellbereich mindestens dieser Anteil Motiv liegt (sonst: Motiv frei auf Schwarz)
    [double]$EdgeMotifLum = 0.08,   # ab dieser Helligkeit zaehlt ein Grenzpixel als Motiv
    [switch]$Gruppenmaske,          # zusaetzlich ALLES ausserhalb der Gruppenmaske fuellen (ersetzt dort auch echtes Motiv)
    [switch]$RebuildMasks,
    [switch]$NoPreview,
    [switch]$NoPause
)

# System.Drawing + Add-Type laufen zuverlaessig in Windows PowerShell 5.1
if ($PSVersionTable.PSEdition -eq 'Core') {
    Write-Host "Starte in Windows PowerShell neu ..."
    $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $PSCommandPath)
    foreach ($k in $PSBoundParameters.Keys) {
        $v = $PSBoundParameters[$k]
        if ($v -is [switch]) { if ($v.IsPresent) { $a += "-$k" } }
        elseif ($v -is [array]) { $a += "-$k"; $a += ($v -join ',') }
        else { $a += "-$k"; $a += [string]::Format([Globalization.CultureInfo]::InvariantCulture, "{0}", $v) }
    }
    & "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" @a
    exit $LASTEXITCODE
}

$ErrorActionPreference = 'Stop'

$code = @'
using System;
using System.IO;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.Runtime.InteropServices;

public static class GasFill
{
    static readonly CultureInfo IC = CultureInfo.InvariantCulture;
    const int INF = int.MaxValue / 4;

    // ---------- Bild-I/O ----------
    static byte[] LoadBytes(string path, out int W, out int H, out int stride)
    {
        using (var img = new Bitmap(path))
        {
            W = img.Width; H = img.Height;
            var d = img.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            stride = d.Stride;
            var buf = new byte[stride * H];
            Marshal.Copy(d.Scan0, buf, 0, buf.Length);
            img.UnlockBits(d);
            return buf;
        }
    }

    static Bitmap ToBitmap(byte[] buf, int W, int H, int stride)
    {
        var bmp = new Bitmap(W, H, PixelFormat.Format24bppRgb);
        var d = bmp.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.WriteOnly, PixelFormat.Format24bppRgb);
        if (d.Stride == stride) Marshal.Copy(buf, 0, d.Scan0, buf.Length);
        else for (int y = 0; y < H; y++) Marshal.Copy(buf, y * stride, d.Scan0 + y * d.Stride, W * 3);
        bmp.UnlockBits(d);
        return bmp;
    }

    static float[] BlockLum(byte[] b, int W, int H, int stride, int f, out int lw, out int lh)
    {
        lw = W / f; lh = H / f;
        var L = new float[lw * lh];
        double norm = 1.0 / (f * f * 255.0);
        for (int y = 0; y < lh; y++)
            for (int x = 0; x < lw; x++)
            {
                double s = 0;
                for (int yy = 0; yy < f; yy++)
                {
                    int o = (y * f + yy) * stride + x * f * 3;
                    for (int xx = 0; xx < f; xx++, o += 3)
                        s += 0.0722 * b[o] + 0.7152 * b[o + 1] + 0.2126 * b[o + 2];
                }
                L[y * lw + x] = (float)(s * norm);
            }
        return L;
    }

    static float Median(List<float> v) { var a = v.ToArray(); Array.Sort(a); return a.Length == 0 ? 0 : a[a.Length / 2]; }

    static float[][] BlockRGB(byte[] b, int W, int H, int stride, int f)
    {
        int lw = W / f, lh = H / f;
        var o = new float[3][];
        for (int k = 0; k < 3; k++) o[k] = new float[lw * lh];
        double norm = 1.0 / (f * f * 255.0);
        for (int y = 0; y < lh; y++)
            for (int x = 0; x < lw; x++)
            {
                double sb = 0, sg = 0, sr = 0;
                for (int yy = 0; yy < f; yy++)
                {
                    int p = (y * f + yy) * stride + x * f * 3;
                    for (int xx = 0; xx < f; xx++, p += 3) { sb += b[p]; sg += b[p + 1]; sr += b[p + 2]; }
                }
                int i = y * lw + x;
                o[0][i] = (float)(sr * norm); o[1][i] = (float)(sg * norm); o[2][i] = (float)(sb * norm);
            }
        return o;
    }

    static void SaveGray(float[] a, int W, int H, string path)
    {
        var buf = new byte[W * 3 * H];
        for (int i = 0; i < W * H; i++)
        {
            byte v = (byte)Math.Max(0, Math.Min(255, Math.Round(a[i] * 255)));
            buf[i * 3] = v; buf[i * 3 + 1] = v; buf[i * 3 + 2] = v;
        }
        Directory.CreateDirectory(Path.GetDirectoryName(path));
        using (var bmp = ToBitmap(buf, W, H, W * 3)) bmp.Save(path, ImageFormat.Png);
    }

    static float[] LoadGray(string path, out int W, out int H)
    {
        int stride;
        var b = LoadBytes(path, out W, out H, out stride);
        var a = new float[W * H];
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
                a[y * W + x] = b[y * stride + x * 3 + 1] / 255f;
        return a;
    }

    // ---------- Hilfsfunktionen ----------
    static float[] Blur(float[] a, int W, int H, int r)
    {
        if (r <= 0) return (float[])a.Clone();
        var t = new float[a.Length]; var o = new float[a.Length];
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
        return c[(int)Math.Round(p * (c.Length - 1))];
    }

    // Chamfer-3-4-Abstand zu den Pixeln mit src==true. outsideIsSource: Pixel ausserhalb des Feldes zaehlen als Quelle.
    static int[] Distance(bool[] src, int W, int H, bool outsideIsSource)
    {
        var d = new int[W * H];
        for (int i = 0; i < d.Length; i++) d[i] = src[i] ? 0 : INF;
        int ob = outsideIsSource ? 0 : INF;
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                int i = y * W + x; int v = d[i];
                v = Math.Min(v, (x > 0 ? d[i - 1] : ob) + 3);
                v = Math.Min(v, (y > 0 ? d[i - W] : ob) + 3);
                v = Math.Min(v, (x > 0 && y > 0 ? d[i - W - 1] : ob) + 4);
                v = Math.Min(v, (x < W - 1 && y > 0 ? d[i - W + 1] : ob) + 4);
                d[i] = v;
            }
        for (int y = H - 1; y >= 0; y--)
            for (int x = W - 1; x >= 0; x--)
            {
                int i = y * W + x; int v = d[i];
                v = Math.Min(v, (x < W - 1 ? d[i + 1] : ob) + 3);
                v = Math.Min(v, (y < H - 1 ? d[i + W] : ob) + 3);
                v = Math.Min(v, (x < W - 1 && y < H - 1 ? d[i + W + 1] : ob) + 4);
                v = Math.Min(v, (x > 0 && y < H - 1 ? d[i + W - 1] : ob) + 4);
                d[i] = v;
            }
        return d;
    }

    static bool[] Dilate(bool[] a, int W, int H, int r)
    {
        if (r <= 0) return (bool[])a.Clone();
        var d = Distance(a, W, H, false);
        var o = new bool[a.Length];
        for (int i = 0; i < a.Length; i++) o[i] = d[i] <= 3 * r;
        return o;
    }

    static bool[] Erode(bool[] a, int W, int H, int r)
    {
        var inv = new bool[a.Length];
        for (int i = 0; i < a.Length; i++) inv[i] = !a[i];
        var di = Dilate(inv, W, H, r);
        for (int i = 0; i < a.Length; i++) di[i] = !di[i];
        return di;
    }

    // groesste zusammenhaengende Flaeche behalten, Loecher fuellen
    static bool[] CleanMask(bool[] m, int W, int H)
    {
        var lab = new int[W * H]; int best = 0, bestSize = 0, cur = 0;
        var q = new Queue<int>();
        for (int s = 0; s < m.Length; s++)
        {
            if (!m[s] || lab[s] != 0) continue;
            cur++; int size = 0; lab[s] = cur; q.Enqueue(s);
            while (q.Count > 0)
            {
                int i = q.Dequeue(); size++; int x = i % W, y = i / W;
                if (x > 0 && m[i - 1] && lab[i - 1] == 0) { lab[i - 1] = cur; q.Enqueue(i - 1); }
                if (x < W - 1 && m[i + 1] && lab[i + 1] == 0) { lab[i + 1] = cur; q.Enqueue(i + 1); }
                if (y > 0 && m[i - W] && lab[i - W] == 0) { lab[i - W] = cur; q.Enqueue(i - W); }
                if (y < H - 1 && m[i + W] && lab[i + W] == 0) { lab[i + W] = cur; q.Enqueue(i + W); }
            }
            if (size > bestSize) { bestSize = size; best = cur; }
        }
        var o = new bool[m.Length];
        for (int i = 0; i < m.Length; i++) o[i] = lab[i] == best && best != 0;
        // Loecher: nicht vom Rand erreichbare Aussenpixel
        var reach = new bool[m.Length];
        for (int x = 0; x < W; x++) { Seed(o, reach, q, x); Seed(o, reach, q, (H - 1) * W + x); }
        for (int y = 0; y < H; y++) { Seed(o, reach, q, y * W); Seed(o, reach, q, y * W + W - 1); }
        while (q.Count > 0)
        {
            int i = q.Dequeue(); int x = i % W, y = i / W;
            if (x > 0) Seed(o, reach, q, i - 1);
            if (x < W - 1) Seed(o, reach, q, i + 1);
            if (y > 0) Seed(o, reach, q, i - W);
            if (y < H - 1) Seed(o, reach, q, i + W);
        }
        for (int i = 0; i < m.Length; i++) if (!o[i] && !reach[i]) o[i] = true;
        return o;
    }
    static void Seed(bool[] o, bool[] reach, Queue<int> q, int i)
    {
        if (!o[i] && !reach[i]) { reach[i] = true; q.Enqueue(i); }
    }

    // Jump Flooding: naechster gueltiger Pixel fuer jedes Feld
    static void Nearest(bool[] valid, int W, int H, out int[] sx, out int[] sy)
    {
        sx = new int[W * H]; sy = new int[W * H];
        for (int i = 0; i < valid.Length; i++) { if (valid[i]) { sx[i] = i % W; sy[i] = i / W; } else { sx[i] = -1; sy[i] = -1; } }
        int step = 1; while (step < Math.Max(W, H)) step <<= 1; step >>= 1;
        var nx = new int[W * H]; var ny = new int[W * H];
        bool extra = true;
        while (step >= 1)
        {
            for (int y = 0; y < H; y++)
                for (int x = 0; x < W; x++)
                {
                    int i = y * W + x; int bx = sx[i], by = sy[i];
                    long bd = bx < 0 ? long.MaxValue : (long)(bx - x) * (bx - x) + (long)(by - y) * (by - y);
                    for (int dy = -step; dy <= step; dy += step)
                        for (int dx = -step; dx <= step; dx += step)
                        {
                            int xx = x + dx, yy = y + dy;
                            if (xx < 0 || yy < 0 || xx >= W || yy >= H) continue;
                            int j = yy * W + xx; int cx = sx[j]; if (cx < 0) continue; int cy = sy[j];
                            long cd = (long)(cx - x) * (cx - x) + (long)(cy - y) * (cy - y);
                            if (cd < bd) { bd = cd; bx = cx; by = cy; }
                        }
                    nx[i] = bx; ny[i] = by;
                }
            var t = sx; sx = nx; nx = t; t = sy; sy = ny; ny = t;
            if (step == 1 && extra) { extra = false; continue; }   // ein Zusatzdurchlauf mit Schritt 1
            step >>= 1;
        }
    }

    // ---------- Gruppenmaske ----------
    public static string BuildGroupMask(string[] files, string outPng, int f, int blurR, double thr)
    {
        float[] acc = null; int lw = 0, lh = 0, n = 0;
        foreach (var file in files)
        {
            int W, H, stride, w, h;
            byte[] b;
            try { b = LoadBytes(file, out W, out H, out stride); } catch { continue; }
            var L = BlockLum(b, W, H, stride, f, out w, out h);
            if (acc == null) { acc = new float[w * h]; lw = w; lh = h; }
            else if (w != lw || h != lh) continue;
            var B = Blur(L, lw, lh, blurR);
            float t = (float)(thr * Percentile(B, 0.95));
            for (int i = 0; i < acc.Length; i++) if (B[i] > t) acc[i] += 1;
            n++;
        }
        if (n == 0) return "0";
        for (int i = 0; i < acc.Length; i++) acc[i] /= n;
        SaveGray(acc, lw, lh, outPng);
        return n.ToString(IC);
    }

    // ---------- Fuellen ----------
    public static string Process(string inFile, string outFile, string maskPng, string previewFile, int f,
        double groupThr, double darkLevel, double stdMax, double colorTol, double ringFrac, double insetFrac, int closeR, double minValid, bool forceOutside, double minEdgeMotif, double edgeMotifLum)
    {
        int W, H, stride;
        var src = LoadBytes(inFile, out W, out H, out stride);
        int lw, lh;
        var lum = BlockLum(src, W, H, stride, f, out lw, out lh);
        var rgb = BlockRGB(src, W, H, stride, f);
        int cw, ch;
        var cov = LoadGray(maskPng, out cw, out ch);

        int hw = lw / 2, hwFull = W / 2;
        var dst = (byte[])src.Clone();
        var fillAll = new bool[lw * lh];
        var parts = new List<string>();

        for (int h = 0; h < 2; h++)
        {
            // Arbeitsfelder dieser Haelfte
            var gm = new bool[hw * lh]; var dark = new bool[hw * lh];
            for (int y = 0; y < lh; y++)
                for (int x = 0; x < hw; x++)
                {
                    int gx = h * hw + x;
                    // Gruppenmaske bilinear auf Arbeitsaufloesung
                    double u = (gx + 0.5) * cw / lw - 0.5, v = (y + 0.5) * ch / lh - 0.5;
                    int u0 = (int)Math.Floor(u), v0 = (int)Math.Floor(v); double fu = u - u0, fv = v - v0;
                    int u1 = Math.Min(cw - 1, Math.Max(0, u0 + 1)), v1 = Math.Min(ch - 1, Math.Max(0, v0 + 1));
                    u0 = Math.Min(cw - 1, Math.Max(0, u0)); v0 = Math.Min(ch - 1, Math.Max(0, v0));
                    double c = (cov[v0 * cw + u0] * (1 - fu) + cov[v0 * cw + u1] * fu) * (1 - fv)
                             + (cov[v1 * cw + u0] * (1 - fu) + cov[v1 * cw + u1] * fu) * fv;
                    gm[y * hw + x] = c >= groupThr;
                    dark[y * hw + x] = lum[y * lw + gx] < darkLevel;
                }
            gm = CleanMask(gm, hw, lh);

            // Rand = Farbe wie der aeussere Bildrand, dunkel und gleichmaessig (Motiv hat Struktur)
            var cR = new float[hw * lh]; var cG = new float[hw * lh]; var cB = new float[hw * lh];
            var hl = new float[hw * lh]; var hl2 = new float[hw * lh];
            for (int y = 0; y < lh; y++) for (int x = 0; x < hw; x++)
            {
                int gi = y * lw + h * hw + x, li = y * hw + x;
                cR[li] = rgb[0][gi]; cG[li] = rgb[1][gi]; cB[li] = rgb[2][gi];
                hl[li] = lum[gi]; hl2[li] = lum[gi] * lum[gi];
            }
            var edgeR = new List<float>(); var edgeG = new List<float>(); var edgeB = new List<float>();
            for (int y = 0; y < lh; y++) for (int x = 0; x < hw; x++)
                if (x < 2 || y < 2 || x >= hw - 2 || y >= lh - 2) { int li = y * hw + x; edgeR.Add(cR[li]); edgeG.Add(cG[li]); edgeB.Add(cB[li]); }
            float r0 = Median(edgeR), g0 = Median(edgeG), b0 = Median(edgeB);
            var m1 = Blur(hl, hw, lh, 2); var m2 = Blur(hl2, hw, lh, 2);
            var bR = Blur(cR, hw, lh, 1); var bG = Blur(cG, hw, lh, 1); var bB = Blur(cB, hw, lh, 1);
            for (int i = 0; i < dark.Length; i++)
            {
                double sd = Math.Sqrt(Math.Max(0, m2[i] - m1[i] * m1[i]));
                double dc = Math.Max(Math.Abs(bR[i] - r0), Math.Max(Math.Abs(bG[i] - g0), Math.Abs(bB[i] - b0)));
                dark[i] = m1[i] < darkLevel && sd < stdMax && dc < colorTol;
            }

            // Band innerhalb der Maske
            var outside = new bool[gm.Length];
            for (int i = 0; i < gm.Length; i++) outside[i] = !gm[i];
            var dIn = Distance(outside, hw, lh, true);
            int ringPx = (int)Math.Round(ringFrac * lh);
            var cand = new bool[gm.Length];
            for (int i = 0; i < gm.Length; i++) cand[i] = !gm[i] || dIn[i] <= 3 * ringPx;

            // dunkle Randflaechen vom Rand bzw. von aussen her fluten
            var darkC = Erode(Dilate(dark, hw, lh, closeR), hw, lh, closeR);
            var flood = new bool[gm.Length];
            var q = new Queue<int>();
            for (int i = 0; i < gm.Length; i++)
            {
                int x = i % hw, y = i / hw;
                bool border = x == 0 || y == 0 || x == hw - 1 || y == lh - 1;
                if (darkC[i] && cand[i] && (border || !gm[i])) { flood[i] = true; q.Enqueue(i); }
            }
            while (q.Count > 0)
            {
                int i = q.Dequeue(); int x = i % hw, y = i / hw;
                int[] nb = { x > 0 ? i - 1 : -1, x < hw - 1 ? i + 1 : -1, y > 0 ? i - hw : -1, y < lh - 1 ? i + hw : -1 };
                foreach (int j in nb) if (j >= 0 && !flood[j] && darkC[j] && cand[j]) { flood[j] = true; q.Enqueue(j); }
            }

            // Flutflaeche glaetten: kleine Luecken schliessen, Fransen entfernen
            flood = Erode(Dilate(flood, hw, lh, closeR), hw, lh, closeR);
            var fill = new bool[gm.Length];
            for (int i = 0; i < gm.Length; i++) fill[i] = flood[i] || (forceOutside && !gm[i]);
            fill = Dilate(fill, hw, lh, (int)Math.Round(insetFrac * lh));
            var valid = new bool[gm.Length]; int nValid = 0, nFill = 0;
            for (int i = 0; i < gm.Length; i++) { valid[i] = !fill[i]; if (valid[i]) nValid++; else nFill++; }

            string side = h == 0 ? "L" : "R";
            double fillPct = 100.0 * nFill / gm.Length;
            if (nValid < minValid * gm.Length)
            {
                parts.Add(side + ";" + fillPct.ToString("0.0", IC) + ";uebersprungen (zu wenig Motivflaeche)");
                continue;
            }
            // Rahmen oder Hintergrund? An der Grenze zum Fuellbereich muss ueberwiegend Motiv liegen.
            // Steht das Motiv frei auf Schwarz, gehoert das Schwarz zum Bild: Haelfte nicht veraendern.
            int nEdge = 0, nEdgeMotif = 0;
            for (int y = 0; y < lh; y++)
                for (int x = 0; x < hw; x++)
                {
                    int i = y * hw + x;
                    if (!valid[i]) continue;
                    bool nearFill = (x > 0 && fill[i - 1]) || (x < hw - 1 && fill[i + 1]) || (y > 0 && fill[i - hw]) || (y < lh - 1 && fill[i + hw]);
                    if (!nearFill) continue;
                    nEdge++;
                    if (!dark[i] && m1[i] >= edgeMotifLum) nEdgeMotif++;
                }
            double edgeShare = nEdge == 0 ? 0 : (double)nEdgeMotif / nEdge;
            if (nFill > 0 && edgeShare < minEdgeMotif)
            {
                parts.Add(side + ";" + fillPct.ToString("0.0", IC) + ";uebersprungen (Motiv frei auf dunklem Grund, Kante " + (edgeShare * 100).ToString("0", IC) + " % Motiv)");
                continue;
            }
            for (int y = 0; y < lh; y++) for (int x = 0; x < hw; x++) fillAll[y * lw + h * hw + x] = fill[y * hw + x];

            int[] sx, sy;
            Nearest(valid, hw, lh, out sx, out sy);

            // Vollaufloesung: Pixel im Fuellbereich an der naechsten Motivkante spiegeln
            int x0 = h * hwFull;
            for (int y = 0; y < H; y++)
            {
                int cy = Math.Min(lh - 1, y / f);
                double v = (y + 0.5) / f - 0.5;
                int v0 = (int)Math.Floor(v); double fv = v - v0;
                int va = Math.Max(0, Math.Min(lh - 1, v0)), vb = Math.Max(0, Math.Min(lh - 1, v0 + 1));
                for (int px = 0; px < hwFull; px++)
                {
                    int cx = Math.Min(hw - 1, px / f);
                    if (!fill[cy * hw + cx]) continue;
                    double u = (px + 0.5) / f - 0.5;
                    int u0 = (int)Math.Floor(u); double fu = u - u0;
                    int ua = Math.Max(0, Math.Min(hw - 1, u0)), ub = Math.Max(0, Math.Min(hw - 1, u0 + 1));
                    // naechster Motivpunkt, bilinear aus den 4 Nachbarfeldern (Vollaufloesung)
                    double qx = 0, qy = 0;
                    Acc(sx, sy, hw, ua, va, (1 - fu) * (1 - fv), f, ref qx, ref qy);
                    Acc(sx, sy, hw, ub, va, fu * (1 - fv), f, ref qx, ref qy);
                    Acc(sx, sy, hw, ua, vb, (1 - fu) * fv, f, ref qx, ref qy);
                    Acc(sx, sy, hw, ub, vb, fu * fv, f, ref qx, ref qy);
                    // spiegeln; landet der Punkt wieder im Rand, erneut an dessen naechster Kante spiegeln (max. 4x)
                    double rx = 2 * qx - px, ry = 2 * qy - y; bool ok = false;
                    for (int it = 0; it < 4; it++)
                    {
                        if (rx < 0) rx = -rx;
                        if (rx > hwFull - 1) rx = 2 * (hwFull - 1) - rx;
                        if (ry < 0) ry = -ry;
                        if (ry > H - 1) ry = 2 * (H - 1) - ry;
                        int rcx = Math.Max(0, Math.Min(hw - 1, (int)Math.Floor((rx + 0.5) / f)));
                        int rcy = Math.Max(0, Math.Min(lh - 1, (int)Math.Floor((ry + 0.5) / f)));
                        int ri = rcy * hw + rcx;
                        if (valid[ri]) { ok = true; break; }
                        double q2x = (sx[ri] + 0.5) * f - 0.5, q2y = (sy[ri] + 0.5) * f - 0.5;
                        rx = 2 * q2x - rx; ry = 2 * q2y - ry;
                    }
                    if (!ok) { rx = qx; ry = qy; }
                    rx = Math.Max(0, Math.Min(hwFull - 1, rx)); ry = Math.Max(0, Math.Min(H - 1, ry));
                    Sample(src, stride, x0, hwFull, H, rx, ry, dst, y * stride + (x0 + px) * 3);
                }
            }
            parts.Add(side + ";" + fillPct.ToString("0.0", IC) + ";gefuellt");
        }

        Directory.CreateDirectory(Path.GetDirectoryName(outFile));
        using (var bmp = ToBitmap(dst, W, H, stride)) bmp.Save(outFile, ImageFormat.Png);

        if (!string.IsNullOrEmpty(previewFile)) WritePreview(src, dst, fillAll, W, H, stride, lw, lh, previewFile);
        return string.Join("|", parts.ToArray());
    }

    static void Acc(int[] sx, int[] sy, int hw, int x, int y, double w, int f, ref double qx, ref double qy)
    {
        int i = y * hw + x;
        qx += w * ((sx[i] + 0.5) * f - 0.5);
        qy += w * ((sy[i] + 0.5) * f - 0.5);
    }

    static void Sample(byte[] s, int stride, int x0, int wHalf, int H, double x, double y, byte[] d, int o)
    {
        int xa = (int)Math.Floor(x), ya = (int)Math.Floor(y);
        double fx = x - xa, fy = y - ya;
        int xb = Math.Min(wHalf - 1, xa + 1), yb = Math.Min(H - 1, ya + 1);
        int a = ya * stride + (x0 + xa) * 3, b = ya * stride + (x0 + xb) * 3, c = yb * stride + (x0 + xa) * 3, e = yb * stride + (x0 + xb) * 3;
        for (int k = 0; k < 3; k++)
        {
            double v = (s[a + k] * (1 - fx) + s[b + k] * fx) * (1 - fy) + (s[c + k] * (1 - fx) + s[e + k] * fx) * fy;
            d[o + k] = (byte)Math.Max(0, Math.Min(255, Math.Round(v)));
        }
    }

    static void WritePreview(byte[] src, byte[] dst, bool[] fill, int W, int H, int stride, int lw, int lh, string path)
    {
        int PW = 1600, PH = (int)Math.Round(1600.0 * H / W);
        using (var a = ToBitmap(src, W, H, stride))
        using (var b = ToBitmap(dst, W, H, stride))
        using (var m = new Bitmap(lw, lh, PixelFormat.Format32bppArgb))
        using (var outBmp = new Bitmap(PW, PH * 3 + 8, PixelFormat.Format24bppRgb))
        using (var g = Graphics.FromImage(outBmp))
        {
            for (int y = 0; y < lh; y++)
                for (int x = 0; x < lw; x++)
                    m.SetPixel(x, y, fill[y * lw + x] ? Color.FromArgb(120, 255, 0, 0) : Color.FromArgb(0, 0, 0, 0));
            g.Clear(Color.FromArgb(40, 40, 40));
            g.InterpolationMode = InterpolationMode.HighQualityBilinear;
            g.DrawImage(a, new Rectangle(0, 0, PW, PH));
            g.DrawImage(b, new Rectangle(0, PH + 4, PW, PH));
            g.DrawImage(b, new Rectangle(0, 2 * PH + 8, PW, PH));
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            g.DrawImage(m, new Rectangle(0, 2 * PH + 8, PW, PH));
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            outBmp.Save(path, ImageFormat.Png);
        }
    }
}
'@

function Get-Group([string]$folder) {
    if ($folder -match '_([A-Ea-e])$') { return $Matches[1].ToUpper() }
    return 'ohne'
}

try {
    Add-Type -TypeDefinition $code -ReferencedAssemblies System.Drawing -Language CSharp

    if (-not (Test-Path $Root)) { throw "Ordner nicht gefunden: $Root" }
    $files = @(Get-ChildItem $Root -Recurse -Filter $FileName | Sort-Object FullName)
    if ($files.Count -eq 0) { throw "Keine $FileName unter $Root gefunden." }
    $items = foreach ($f in $files) {
        $folder = $f.Directory.Name
        [pscustomobject]@{ File = $f.FullName; Folder = $folder; Group = (Get-Group $folder) }
    }

    # Gruppenmasken (immer aus allen Bildern der Gruppe)
    $maskDir = Join-Path $Out "_gruppenmasken"
    New-Item -ItemType Directory -Force -Path $maskDir | Out-Null
    foreach ($grp in ($items | Group-Object Group)) {
        $mask = Join-Path $maskDir ("gruppe_{0}.png" -f $grp.Name)
        if ($RebuildMasks -or -not (Test-Path $mask)) {
            Write-Host ("Gruppenmaske {0}: {1} Bilder ..." -f $grp.Name, $grp.Count)
            $n = [GasFill]::BuildGroupMask([string[]]@($grp.Group | ForEach-Object File), $mask, 16, 3, 0.15)
            if ($n -eq "0") { throw "Gruppenmaske $($grp.Name) konnte nicht berechnet werden." }
        }
    }

    # bei -File kommt eine Liste als ein Text "a,b" an
    $Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $sel = if ($Only.Count -gt 0) { @($items | Where-Object { $fo = $_.Folder; @($Only | Where-Object { $fo -like $_ }).Count -gt 0 }) } else { @($items) }
    if ($sel.Count -eq 0) { throw "Kein Ordner passt zu -Only $($Only -join ', ')" }

    Write-Host ("Fuelle {0} Bilder -> {1}" -f $sel.Count, $Out)
    $log = New-Object System.Collections.Generic.List[object]
    $i = 0
    foreach ($it in $sel) {
        $i++
        $outFile = Join-Path (Join-Path $Out $it.Folder) $FileName
        $prev = if ($NoPreview) { "" } else { Join-Path (Join-Path $Out "_vorschau") ($it.Folder + ".png") }
        $mask = Join-Path $maskDir ("gruppe_{0}.png" -f $it.Group)
        try {
            $res = [GasFill]::Process($it.File, $outFile, $mask, $prev, 4, $GroupThreshold, $DarkLevel, $StdMax, $ColorTol, $Ring, $Inset, $CloseRadius, $MinValid, [bool]$Gruppenmaske, $MinEdgeMotif, $EdgeMotifLum)
            foreach ($p in $res.Split('|')) {
                $c = $p.Split(';')
                $log.Add([pscustomobject][ordered]@{ Ordner = $it.Folder; Gruppe = $it.Group; Haelfte = $c[0]; Fuellbereich_Prozent = $c[1]; Status = $c[2] })
            }
        }
        catch {
            $log.Add([pscustomobject][ordered]@{ Ordner = $it.Folder; Gruppe = $it.Group; Haelfte = ""; Fuellbereich_Prozent = ""; Status = "FEHLER: $($_.Exception.Message)" })
        }
        if ($i % 10 -eq 0 -or $i -eq $sel.Count) { Write-Host ("  {0} / {1}" -f $i, $sel.Count) }
    }

    $csv = Join-Path $Out "protokoll.csv"
    $log | Export-Csv $csv -Delimiter ';' -NoTypeInformation -Encoding UTF8
    $skipped = @($log | Where-Object { $_.Status -ne 'gefuellt' })
    Write-Host ""
    Write-Host ("Fertig: {0} Bilder, {1} Haelften nicht gefuellt (siehe protokoll.csv)" -f $sel.Count, $skipped.Count)
    foreach ($s in $skipped) { Write-Host ("  {0} {1}: {2}" -f $s.Ordner, $s.Haelfte, $s.Status) }
    Write-Host "Ergebnisse: $Out"
    Write-Host "  <Ordner>\$FileName, _vorschau\*.png, _gruppenmasken\*.png, protokoll.csv"
}
catch {
    Write-Host ""
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Enter druecken zum Schliessen" | Out-Null }
    exit 1
}
if (-not $NoPause) { Invoke-Item $Out; Write-Host ""; Read-Host "Enter druecken zum Schliessen" | Out-Null }
