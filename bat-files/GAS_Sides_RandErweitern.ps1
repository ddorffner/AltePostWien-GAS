<#
  GAS_Sides_RandErweitern.ps1

  Uebermalt in den Stirnseiten-Bildern (GAS_SIDES_Color.png) den dunklen Rahmen um den gemalten Bogen,
  indem das Motiv nach aussen weiter waechst: der Rahmen wird mit Bloecken aus dem Motiv selbst belegt
  (Quilting), nicht gespiegelt. Bei dichten Mustern (Blaetter, Ranken, Ornamente) entsteht so eine
  durchgehende Flaeche ohne harte Kante. Fuer Bilder mit Einzelmotiv (Mond, Baum, Gesicht) taugt es nicht:
  das Motiv wuerde im Rand wiederholt.

  Je Bildhaelfte:
    1. Rahmen erkennen: glatte, dunkle Flaechen (staerkster Farbkanal < -DarkMax), die vom Bildrand her
       zusammenhaengen, auch hellere Halos im Rahmen, solange sie glatt sind. Das Motiv ist die groesste
       verbleibende Flaeche. Plus Sicherheitsband -Inset ueber die gemalte Kante am Bogen.
    2. Uebersprungen wird die Haelfte, wenn kaum Rahmen da ist (< -MinFrame), zu wenig Motiv bleibt
       (< -MinMotif) oder die Grenze sehr zerklueftet ist (> -MaxRough).
    3. Fuellen: Bloecke von -Block px, beginnend direkt am Motiv, nach aussen. Jeder Block ist ein Stueck
       aus dem Motiv, das in der Ueberlappung (-Overlap) am besten zum Vorhandenen passt (Zufallsauswahl
       unter den fast besten, schon benutzte Stellen werden gemieden). Die Naht laeuft per Min-Cut dort,
       wo alt und neu sich am wenigsten unterscheiden, bevorzugt entlang von Kanten, 3 px weich.

  WICHTIG: Dunkle Bildinhalte (Weltall, Nachthimmel, schwarzer Grund) sehen fuer die Erkennung genauso aus
  wie ein Rahmen. Deshalb nur ausgewaehlte Bilder mit -Only fuellen. Ohne -Only laeuft nur -NurAnalyse
  (oder ausdruecklich -Alle).

  Die Originale werden nicht veraendert. Ausgabe (Standard C:\_Backup_Asset-GAS-03\Image_SidesErweitert):
    <Ordner>\GAS_SIDES_Color.png   erweiterte Kopie (nur fuer Bilder, bei denen etwas gefuellt wurde)
    _vorschau\<Ordner>.jpg         oben Original, Mitte Ergebnis, unten Fuellbereich tuerkis markiert
    protokoll.csv                  je Bild und Haelfte: Rahmenanteil, Rauigkeit, Status

  Mit -Uebernehmen werden die Ergebnisse ueber die Originale kopiert (vorher Sicherung nach
  <Out>\_original\<Ordner>\GAS_SIDES_Color.png).

  Aufruf:
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_RandErweitern.ps1 -NurAnalyse
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_RandErweitern.ps1 -Only "japanahorn-dicht2_C"
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_RandErweitern.ps1 -Only "japanahorn-dicht2_C","rotbeeren_B" -Block 256
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_RandErweitern.ps1 -Only "japanahorn-dicht2_C" -Uebernehmen
#>
param(
    [string]$Root = "C:\asset-gas-03\Image",
    [string]$Out = "C:\_Backup_Asset-GAS-03\Image_SidesErweitert",
    [string]$FileName = "GAS_SIDES_Color.png",
    [string[]]$Only = @(),          # nur diese Ordner (Platzhalter * erlaubt)
    [double]$DarkMax = 0.30,        # Rahmen: lokale Helligkeit (staerkster Farbkanal, 0..1) unter diesem Wert ...
    [double]$StdMax = 0.035,        # ... und glatt: lokale Streuung der Helligkeit unter diesem Wert
    [int]$CloseRadius = 2,          # schliesst kleine helle Punkte im Rahmen (Arbeitszellen zu 8 px)
    [int]$Smooth = 2,               # glaettet die Rahmengrenze (Arbeitszellen)
    [double]$Inset = 0.012,         # Sicherheitsband ins Motiv hinein (Anteil der Bildhoehe)
    [double]$MinFrame = 0.02,       # weniger Rahmen als dieser Anteil der Haelfte: nichts tun
    [double]$MinMotif = 0.25,       # weniger Motiv als dieser Anteil: nichts tun
    [double]$MaxRough = 3.0,        # Grenzlaenge / Umfang eines Kreises gleicher Flaeche; darueber = Motiv frei auf Schwarz
    [int]$Block = 320,              # Blockgroesse in px (Vielfaches von 8); groesser = mehr zusammenhaengendes Motiv, weniger Naehte
    [int]$Overlap = 128,            # Ueberlappung der Bloecke in px, darin laeuft die Naht
    [double]$Toleranz = 0.15,       # Zufallsauswahl unter allen Bloecken, die hoechstens so viel schlechter passen als der beste
    [double]$Vielfalt = 1.0,        # Aufschlag fuer Quellstellen nahe schon benutzter (0 = aus); hoeher = weniger Wiederholung
    [switch]$NurAnalyse,            # nur Rahmen erkennen und Masken-Vorschau schreiben, nicht fuellen
    [switch]$Alle,                  # ohne -Only wirklich alle Bilder fuellen
    [switch]$Uebernehmen,           # Ergebnisse ueber die Originale kopieren (mit Sicherung)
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
using System.Threading.Tasks;

public static class GasExt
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

    // ---------- Masken-Hilfen ----------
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

    static int[] Distance(bool[] src, int W, int H)
    {
        var d = new int[W * H];
        for (int i = 0; i < d.Length; i++) d[i] = src[i] ? 0 : INF;
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                int i = y * W + x; int v = d[i];
                if (x > 0) v = Math.Min(v, d[i - 1] + 3);
                if (y > 0) v = Math.Min(v, d[i - W] + 3);
                if (x > 0 && y > 0) v = Math.Min(v, d[i - W - 1] + 4);
                if (x < W - 1 && y > 0) v = Math.Min(v, d[i - W + 1] + 4);
                d[i] = v;
            }
        for (int y = H - 1; y >= 0; y--)
            for (int x = W - 1; x >= 0; x--)
            {
                int i = y * W + x; int v = d[i];
                if (x < W - 1) v = Math.Min(v, d[i + 1] + 3);
                if (y < H - 1) v = Math.Min(v, d[i + W] + 3);
                if (x < W - 1 && y < H - 1) v = Math.Min(v, d[i + W + 1] + 4);
                if (x > 0 && y < H - 1) v = Math.Min(v, d[i + W - 1] + 4);
                d[i] = v;
            }
        return d;
    }

    static bool[] Dilate(bool[] a, int W, int H, int r)
    {
        if (r <= 0) return (bool[])a.Clone();
        var d = Distance(a, W, H);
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

    // quadratische Dilatation (Maximum im Fenster (2r+1)^2)
    static bool[] SquareDilate(bool[] a, int W, int H, int r)
    {
        var t = new bool[a.Length]; var o = new bool[a.Length];
        for (int y = 0; y < H; y++)
        {
            int prev = -INF;
            for (int x = 0; x < W; x++) { if (a[y * W + x]) prev = x; if (x - prev <= r) t[y * W + x] = true; }
            int next = INF;
            for (int x = W - 1; x >= 0; x--) { if (a[y * W + x]) next = x; if (next - x <= r) t[y * W + x] = true; }
        }
        for (int x = 0; x < W; x++)
        {
            int prev = -INF;
            for (int y = 0; y < H; y++) { if (t[y * W + x]) prev = y; if (y - prev <= r) o[y * W + x] = true; }
            int next = INF;
            for (int y = H - 1; y >= 0; y--) { if (t[y * W + x]) next = y; if (next - y <= r) o[y * W + x] = true; }
        }
        return o;
    }

    static int[] Label(bool[] m, int W, int H, out List<int> sizes, out List<bool> touchesBorder)
    {
        var lab = new int[W * H]; sizes = new List<int> { 0 }; touchesBorder = new List<bool> { false };
        var q = new Queue<int>(); int cur = 0;
        for (int s = 0; s < m.Length; s++)
        {
            if (!m[s] || lab[s] != 0) continue;
            cur++; int size = 0; bool tb = false; lab[s] = cur; q.Enqueue(s);
            while (q.Count > 0)
            {
                int i = q.Dequeue(); size++; int x = i % W, y = i / W;
                if (x == 0 || y == 0 || x == W - 1 || y == H - 1) tb = true;
                if (x > 0 && m[i - 1] && lab[i - 1] == 0) { lab[i - 1] = cur; q.Enqueue(i - 1); }
                if (x < W - 1 && m[i + 1] && lab[i + 1] == 0) { lab[i + 1] = cur; q.Enqueue(i + 1); }
                if (y > 0 && m[i - W] && lab[i - W] == 0) { lab[i - W] = cur; q.Enqueue(i - W); }
                if (y < H - 1 && m[i + W] && lab[i + W] == 0) { lab[i + W] = cur; q.Enqueue(i + W); }
            }
            sizes.Add(size); touchesBorder.Add(tb);
        }
        return lab;
    }

    // ---------- Rahmenerkennung je Haelfte (Arbeitsraster f x f) ----------
    // Rueckgabe: Rahmenmaske (true = Rahmen) im Arbeitsraster; frameFrac, motifFrac, rough
    static bool[] DetectFrame(byte[] b, int stride, int x0, int Wh, int H, int f,
        double darkMax, double stdMax, int closeR, int smoothR,
        out int lw, out int lh, out double frameFrac, out double rough)
    {
        lw = Wh / f; lh = H / f; int N = lw * lh;
        var L = new float[N];
        double norm = 1.0 / (f * f * 255.0);
        for (int y = 0; y < lh; y++)
            for (int x = 0; x < lw; x++)
            {
                double s = 0;
                for (int yy = 0; yy < f; yy++)
                {
                    int o = (y * f + yy) * stride + (x0 + x * f) * 3;
                    for (int xx = 0; xx < f; xx++, o += 3) s += Math.Max(b[o], Math.Max(b[o + 1], b[o + 2]));   // Helligkeit = staerkster Kanal (sattes Rot zaehlt als hell)
                }
                L[y * lw + x] = (float)(s * norm);
            }
        var L2 = new float[N]; for (int i = 0; i < N; i++) L2[i] = L[i] * L[i];
        var m1 = Blur(L, lw, lh, 2); var m2 = Blur(L2, lw, lh, 2);
        var cand = new bool[N];
        for (int i = 0; i < N; i++)
        {
            double sd = Math.Sqrt(Math.Max(0, m2[i] - m1[i] * m1[i]));
            cand[i] = m1[i] < darkMax && sd < stdMax;
        }
        cand = Erode(Dilate(cand, lw, lh, closeR), lw, lh, closeR);

        // nur Flaechen, die den Bildrand beruehren
        List<int> sizes; List<bool> tb;
        var lab = Label(cand, lw, lh, out sizes, out tb);
        var frame = new bool[N];
        for (int i = 0; i < N; i++) frame[i] = lab[i] != 0 && tb[lab[i]];

        // Motiv = groesste Flaeche ausserhalb des Rahmens, Loecher darin gehoeren zum Motiv
        var motif = new bool[N]; for (int i = 0; i < N; i++) motif[i] = !frame[i];
        lab = Label(motif, lw, lh, out sizes, out tb);
        int best = 0; for (int k = 1; k < sizes.Count; k++) if (sizes[k] > sizes[best]) best = k;
        for (int i = 0; i < N; i++) motif[i] = best != 0 && lab[i] == best;
        var notMotif = new bool[N]; for (int i = 0; i < N; i++) notMotif[i] = !motif[i];
        lab = Label(notMotif, lw, lh, out sizes, out tb);
        for (int i = 0; i < N; i++) frame[i] = lab[i] != 0 && tb[lab[i]];

        // Grenze glaetten
        if (smoothR > 0)
        {
            frame = Dilate(Erode(frame, lw, lh, smoothR), lw, lh, smoothR);
            frame = Erode(Dilate(frame, lw, lh, smoothR), lw, lh, smoothR);
        }

        int nF = 0, per = 0, nM = 0;
        for (int y = 0; y < lh; y++)
            for (int x = 0; x < lw; x++)
            {
                int i = y * lw + x;
                if (frame[i]) { nF++; continue; }
                nM++;
                if (x > 0 && frame[i - 1]) per++;
                if (x < lw - 1 && frame[i + 1]) per++;
                if (y > 0 && frame[i - lw]) per++;
                if (y < lh - 1 && frame[i + lw]) per++;
            }
        frameFrac = (double)nF / N;
        // Grenzlaenge im Verhaeltnis zum Umfang eines Kreises gleicher Flaeche (4er-Nachbarschaft ~ x1.27)
        rough = nM == 0 ? 99 : per / (2 * Math.Sqrt(Math.PI * nM) * 1.27);
        return frame;
    }

    // ---------- Fuellen mit Motivbloecken (Quilting mit Graph-Cut-Naht) ----------
    // Der Rahmen wird mit Bloecken aus dem Motiv belegt, angefangen direkt am Motiv und nach aussen weiter.
    // Jeder Block wird so gewaehlt, dass er zu dem, was schon da ist (Motiv oder fruehere Bloecke), am
    // besten passt; die Naht zum Bestehenden laeuft per Min-Cut dort, wo sich alt und neu am wenigsten
    // unterscheiden, und wird um 2 px weich geblendet. Der Inhalt wird 1:1 kopiert, nicht gemittelt.

    // Max-Flow (Dinic) auf einem Gitter, Kapazitaeten als double
    class Flow
    {
        int n; List<int> to = new List<int>(), nxt = new List<int>(); List<double> cap = new List<double>(); int[] head;
        public Flow(int n) { this.n = n; head = new int[n]; for (int i = 0; i < n; i++) head[i] = -1; }
        public void Add(int a, int b, double c1, double c2)
        {
            to.Add(b); cap.Add(c1); nxt.Add(head[a]); head[a] = to.Count - 1;
            to.Add(a); cap.Add(c2); nxt.Add(head[b]); head[b] = to.Count - 1;
        }
        public bool[] Cut(int s, int t)
        {
            var To = to.ToArray(); var Nx = nxt.ToArray(); var C = cap.ToArray();
            var level = new int[n]; var it = new int[n]; var q = new int[n];
            var pathE = new int[n + 1];
            while (true)
            {
                for (int i = 0; i < n; i++) level[i] = -1;
                int qh = 0, qt = 0; q[qt++] = s; level[s] = 0;
                while (qh < qt) { int u = q[qh++]; for (int e = head[u]; e >= 0; e = Nx[e]) if (C[e] > 1e-9 && level[To[e]] < 0) { level[To[e]] = level[u] + 1; q[qt++] = To[e]; } }
                if (level[t] < 0) break;
                for (int i = 0; i < n; i++) it[i] = head[i];
                while (true)
                {
                    int u = s, depth = 0; bool found = false;
                    while (true)
                    {
                        if (u == t) { found = true; break; }
                        int e = it[u];
                        while (e >= 0 && !(C[e] > 1e-9 && level[To[e]] == level[u] + 1)) e = Nx[e];
                        it[u] = e;
                        if (e < 0)
                        {
                            level[u] = -1;   // Sackgasse
                            if (depth == 0) break;
                            depth--; u = To[pathE[depth] ^ 1]; it[u] = Nx[it[u]];
                            continue;
                        }
                        pathE[depth++] = e; u = To[e];
                    }
                    if (!found) break;
                    double f = double.MaxValue;
                    for (int k = 0; k < depth; k++) f = Math.Min(f, C[pathE[k]]);
                    for (int k = 0; k < depth; k++) { C[pathE[k]] -= f; C[pathE[k] ^ 1] += f; }
                }
            }
            // von s im Restgraph erreichbar = Seite von s
            var side = new bool[n]; int h2 = 0, t2 = 0; q[t2++] = s; side[s] = true;
            while (h2 < t2) { int u = q[h2++]; for (int e = head[u]; e >= 0; e = Nx[e]) if (C[e] > 1e-9 && !side[To[e]]) { side[To[e]] = true; q[t2++] = To[e]; } }
            return side;
        }
    }

    static double PixErr(byte[] a, int ia, byte[] b, int ib)
    {
        int d0 = a[ia] - b[ib], d1 = a[ia + 1] - b[ib + 1], d2 = a[ia + 2] - b[ib + 2];
        return Math.Sqrt(d0 * d0 + d1 * d1 + d2 * d2);
    }

    static void Quilt(byte[] src, byte[] dst, int stride, int x0, int Wh, int H, bool[] hole0, int B, int O, double tol, double lam, int seed)
    {
        var rnd = new Random(seed);
        const int g = 8;
        int lw = Wh / g, lh = H / g;
        B = Math.Min(B, Math.Min(lw, lh) * g / 2) / g * g;
        O = Math.Max(g, Math.Min(O, B / 2) / g * g);
        int S = B - O, bc = B / g;

        // Original grob: Farbe je Zelle, Zelle gueltig, wenn kein Rahmenpixel darin liegt
        var S8 = new float[lw * lh * 3]; var inv8 = new bool[lw * lh];
        for (int cy = 0; cy < lh; cy++)
            for (int cx = 0; cx < lw; cx++)
            {
                double r = 0, gg = 0, b = 0; bool bad = false;
                for (int yy = 0; yy < g; yy++)
                {
                    int y = cy * g + yy;
                    for (int xx = 0; xx < g; xx++)
                    {
                        int x = cx * g + xx;
                        if (hole0[y * Wh + x]) bad = true;
                        int o = y * stride + (x0 + x) * 3; b += src[o]; gg += src[o + 1]; r += src[o + 2];
                    }
                }
                int i = cy * lw + cx; inv8[i] = bad;
                S8[i * 3] = (float)(r / 64); S8[i * 3 + 1] = (float)(gg / 64); S8[i * 3 + 2] = (float)(b / 64);
            }
        var II8 = new int[(lw + 1) * (lh + 1)];
        for (int y = 0; y < lh; y++) for (int x = 0; x < lw; x++)
            II8[(y + 1) * (lw + 1) + x + 1] = (inv8[y * lw + x] ? 1 : 0) + II8[y * (lw + 1) + x + 1] + II8[(y + 1) * (lw + 1) + x] - II8[y * (lw + 1) + x];
        // dasselbe in voller Aufloesung fuer die Feinsuche
        var IIF = new int[(Wh + 1) * (H + 1)];
        for (int y = 0; y < H; y++)
        {
            int run = 0;
            for (int x = 0; x < Wh; x++) { run += hole0[y * Wh + x] ? 1 : 0; IIF[(y + 1) * (Wh + 1) + x + 1] = IIF[y * (Wh + 1) + x + 1] + run; }
        }

        var K = new bool[Wh * H];
        for (int i = 0; i < K.Length; i++) K[i] = !hole0[i];

        // Blockraster, Reihenfolge: zuerst Bloecke nah am Motiv
        var xs = new List<int>(); for (int x = 0; ; x += S) { if (x + B >= Wh) { xs.Add(Math.Max(0, Wh - B)); break; } xs.Add(x); }
        var ys = new List<int>(); for (int y = 0; ; y += S) { if (y + B >= H) { ys.Add(Math.Max(0, H - B)); break; } ys.Add(y); }
        var motif8 = new bool[lw * lh]; for (int i = 0; i < motif8.Length; i++) motif8[i] = !inv8[i];
        var dM = Distance(motif8, lw, lh);
        var blocks = new List<double[]>();
        foreach (int by in ys) foreach (int bx in xs)
        {
            int dmin = INF; bool any = false;
            for (int cy = by / g; cy < (by + B) / g && cy < lh; cy++)
                for (int cx = bx / g; cx < (bx + B) / g && cx < lw; cx++)
                { int i = cy * lw + cx; dmin = Math.Min(dmin, dM[i]); if (inv8[i]) any = true; }
            if (any) blocks.Add(new double[] { bx, by, dmin + rnd.NextDouble() });
        }
        blocks.Sort((a, b) => a[2].CompareTo(b[2]));

        var used = new List<int[]>();
        var cost = new float[lw * lh];
        int cw2 = B / 2, n2 = cw2 * cw2;
        int band = Math.Max(2, O / 2);   // Ueberlappungszone in 2-px-Zellen (= O px)
        foreach (var bl in blocks)
        {
            int rx = (int)bl[0], ry = (int)bl[1];

            // noch unbekannte Pixel im Block, auf 2-px-Zellen
            var isU = new bool[n2]; int nU = 0;
            for (int y = 0; y < B; y++)
                for (int x = 0; x < B; x++)
                    if (!K[(ry + y) * Wh + rx + x]) { isU[(y / 2) * cw2 + x / 2] = true; nU++; }
            if (nU == 0) continue;
            var dU = Distance(isU, cw2, cw2);
            int bandD = 3 * band;

            // Ziel grob: bekannte 8-px-Zellen in der Ueberlappungszone
            var T8 = new float[bc * bc * 3]; var kIdx = new List<int>();
            for (int cy = 0; cy < bc; cy++)
                for (int cx = 0; cx < bc; cx++)
                {
                    if (dU[(cy * 4 + 2) * cw2 + cx * 4 + 2] > bandD) continue;
                    double r = 0, gg = 0, b = 0; bool ok = true;
                    for (int yy = 0; yy < g && ok; yy++)
                    {
                        int y = ry + cy * g + yy;
                        for (int xx = 0; xx < g; xx++)
                        {
                            int x = rx + cx * g + xx;
                            if (!K[y * Wh + x]) { ok = false; break; }
                            int o = y * stride + (x0 + x) * 3; b += dst[o]; gg += dst[o + 1]; r += dst[o + 2];
                        }
                    }
                    if (!ok) continue;
                    int i = cy * bc + cx; kIdx.Add(i);
                    T8[i * 3] = (float)(r / 64); T8[i * 3 + 1] = (float)(gg / 64); T8[i * 3 + 2] = (float)(b / 64);
                }
            var kArr = kIdx.ToArray();

            // Grobsuche ueber alle Quellstellen, deren Block ganz im Motiv liegt
            Parallel.For(0, lh, sy =>
            {
                for (int sx = 0; sx < lw; sx++)
                {
                    int i0 = sy * lw + sx; cost[i0] = float.MaxValue;
                    if (sx + bc > lw || sy + bc > lh) continue;
                    int bad = II8[(sy + bc) * (lw + 1) + sx + bc] - II8[sy * (lw + 1) + sx + bc] - II8[(sy + bc) * (lw + 1) + sx] + II8[sy * (lw + 1) + sx];
                    if (bad > 0) continue;
                    double c = 0;
                    foreach (int k in kArr)
                    {
                        int cx = k % bc, cy = k / bc;
                        int si = ((sy + cy) * lw + sx + cx) * 3;
                        float d0 = T8[k * 3] - S8[si], d1 = T8[k * 3 + 1] - S8[si + 1], d2 = T8[k * 3 + 2] - S8[si + 2];
                        c += d0 * d0 + d1 * d1 + d2 * d2;
                    }
                    c = kArr.Length > 0 ? c / kArr.Length : 1;
                    cost[i0] = (float)c;
                }
            });

            // beste grobe Kandidaten (mit Abstand zueinander), Wiederholung wird teurer
            var order = new List<int>();
            for (int i = 0; i < cost.Length; i++) if (cost[i] < float.MaxValue) order.Add(i);
            if (order.Count == 0) throw new Exception("Motiv zu klein fuer Bloecke von " + B + " px (-Block kleiner waehlen)");
            Func<int, double> pc = i =>
            {
                double c = cost[i]; int sx = i % lw, sy = i / lw;
                foreach (var u in used) { double dx = u[0] - sx, dy = u[1] - sy; if (dx * dx + dy * dy < 0.25 * bc * bc) { c *= 1 + lam; break; } }
                return c;
            };

            order.Sort((a, b) => cost[a].CompareTo(cost[b]));
            var top = new List<int>();
            foreach (int i in order)
            {
                if (top.Count >= 24) break;
                int sx = i % lw, sy = i / lw; bool near = false;
                foreach (int t in top) { int dx = t % lw - sx, dy = t / lw - sy; if (dx * dx + dy * dy < 9) { near = true; break; } }
                if (near) continue;
                top.Add(i);
            }

            // Feinvergleich der Kandidaten in voller Aufloesung (jedes 2. Pixel der Ueberlappungszone), +-4 px
            var fine = new List<double[]>();   // {kosten, sx0, sy0, grobIndex}
            var kp = new List<int>();
            for (int y = 0; y < B; y += 2)
                for (int x = (y >> 1) & 1; x < B; x += 2)
                    if (K[(ry + y) * Wh + rx + x] && dU[(y / 2) * cw2 + x / 2] <= bandD) kp.Add(y * B + x);
            var kpA = kp.ToArray();
            var fineArr = new double[top.Count][];
            Parallel.For(0, top.Count, ti =>
            {
                int i = top[ti]; int bx = (i % lw) * g, by = (i / lw) * g;
                double bestC = double.MaxValue; int bsx = bx, bsy = by;
                for (int oy = -4; oy <= 4; oy += 2)
                    for (int ox = -4; ox <= 4; ox += 2)
                    {
                        int sx0 = bx + ox, sy0 = by + oy;
                        if (sx0 < 0 || sy0 < 0 || sx0 + B > Wh || sy0 + B > H) continue;
                        int bad = IIF[(sy0 + B) * (Wh + 1) + sx0 + B] - IIF[sy0 * (Wh + 1) + sx0 + B] - IIF[(sy0 + B) * (Wh + 1) + sx0] + IIF[sy0 * (Wh + 1) + sx0];
                        if (bad > 0) continue;
                        double c = 0;
                        foreach (int q in kpA)
                        {
                            int x = q % B, y = q / B;
                            c += PixErr(dst, (ry + y) * stride + (x0 + rx + x) * 3, src, (sy0 + y) * stride + (x0 + sx0 + x) * 3);
                            if (c > bestC * kpA.Length) break;
                        }
                        c = kpA.Length > 0 ? c / kpA.Length : 0;
                        if (c < bestC) { bestC = c; bsx = sx0; bsy = sy0; }
                    }
                fineArr[ti] = new double[] { bestC, bsx, bsy, i };
            });
            foreach (var fa in fineArr) if (fa != null && fa[0] < double.MaxValue) fine.Add(fa);
            if (fine.Count == 0) { int i = top[0]; fine.Add(new double[] { 0, (i % lw) * g, (i / lw) * g, i }); }
            // Wiederholungsaufschlag, dann Zufallsauswahl unter den fast besten
            foreach (var fa in fine) { int i = (int)fa[3]; if (cost[i] > 0) fa[0] *= pc(i) / cost[i]; }
            double fb = double.MaxValue; foreach (var fa in fine) fb = Math.Min(fb, fa[0]);
            var ok2 = fine.FindAll(fa => fa[0] <= fb * (1 + tol) + 1e-6);
            var ch = ok2[rnd.Next(ok2.Count)];
            int bestX = (int)ch[1], bestY = (int)ch[2];
            used.Add(new[] { bestX / g, bestY / g });
            int tx = bestX - rx, ty = bestY - ry;

            // Naht per Min-Cut auf 2-px-Zellen; Schnitte entlang von Kanten (Blattraendern) sind billiger
            var err = new double[n2]; var grd = new double[n2];
            for (int cy = 0; cy < cw2; cy++)
                for (int cx = 0; cx < cw2; cx++)
                {
                    int i = cy * cw2 + cx; if (isU[i]) continue;
                    double e = 0, gr = 0;
                    for (int yy = 0; yy < 2; yy++) for (int xx = 0; xx < 2; xx++)
                    {
                        int x = rx + 2 * cx + xx, y = ry + 2 * cy + yy;
                        int od = y * stride + (x0 + x) * 3, os = (y + ty) * stride + (x0 + x + tx) * 3;
                        e += PixErr(dst, od, src, os);
                        if (x + 1 < Wh && y + 1 < H)
                        {
                            gr += PixErr(dst, od, dst, od + 3) + PixErr(dst, od, dst, od + stride);
                            if (x + 1 + tx < Wh && y + 1 + ty < H) gr += PixErr(src, os, src, os + 3) + PixErr(src, os, src, os + stride);
                        }
                    }
                    err[i] = e / 4; grd[i] = gr / 4;
                }
            var fl = new Flow(n2 + 2); int SRC = n2, SNK = n2 + 1;
            const double BIG = 1e12;
            for (int cy = 0; cy < cw2; cy++)
                for (int cx = 0; cx < cw2; cx++)
                {
                    int i = cy * cw2 + cx;
                    if (isU[i]) fl.Add(SRC, i, BIG, 0);
                    else
                    {
                        bool edgeKnown = (cx == 0 && rx > 0) || (cy == 0 && ry > 0) || (cx == cw2 - 1 && rx + B < Wh) || (cy == cw2 - 1 && ry + B < H);
                        if (dU[i] > bandD || edgeKnown) fl.Add(i, SNK, BIG, 0);
                    }
                    if (cx + 1 < cw2) { double c = (err[i] + err[i + 1] + 1) / (1 + 0.02 * (grd[i] + grd[i + 1])); fl.Add(i, i + 1, c, c); }
                    if (cy + 1 < cw2) { double c = (err[i] + err[i + cw2] + 1) / (1 + 0.02 * (grd[i] + grd[i + cw2])); fl.Add(i, i + cw2, c, c); }
                }
            var side = fl.Cut(SRC, SNK);

            // Alpha (neu = 1), 3 px weich, unbekannte Pixel immer neu
            var al = new float[B * B];
            for (int y = 0; y < B; y++) for (int x = 0; x < B; x++) al[y * B + x] = side[(y / 2) * cw2 + x / 2] ? 1f : 0f;
            al = Blur(al, B, B, 3);
            for (int y = 0; y < B; y++)
                for (int x = 0; x < B; x++)
                {
                    int p = (ry + y) * Wh + rx + x;
                    float a = K[p] ? al[y * B + x] : 1f;
                    if (a <= 0) continue;
                    int od = (ry + y) * stride + (x0 + rx + x) * 3, os = (ry + y + ty) * stride + (x0 + rx + x + tx) * 3;
                    for (int k = 0; k < 3; k++) dst[od + k] = (byte)Math.Round(dst[od + k] * (1 - a) + src[os + k] * a);
                    K[p] = true;
                }
        }
    }

    // ---------- je Bild ----------
    public static string Process(string inFile, string outFile, string previewFile, bool analyseOnly,
        double darkMax, double stdMax, int closeR, int smoothR, double insetFrac,
        double minFrame, double minMotif, double maxRough, int B, int O, double tol, double lam)
    {
        int W, H, stride;
        var src = LoadBytes(inFile, out W, out H, out stride);
        var dst = (byte[])src.Clone();
        const int f = 8;
        int Wh = W / 2;
        var parts = new List<string>();
        var fillAll = new bool[W / f * (H / f)];
        int LWall = W / f;
        bool changed = false;

        for (int h = 0; h < 2; h++)
        {
            int x0 = h * Wh, lw, lh; double frameFrac, rough;
            var frame = DetectFrame(src, stride, x0, Wh, H, f, darkMax, stdMax, closeR, smoothR, out lw, out lh, out frameFrac, out rough);
            string side = h == 0 ? "L" : "R";
            string stat = side + ";" + (frameFrac * 100).ToString("0.0", IC) + ";" + rough.ToString("0.00", IC) + ";";
            if (frameFrac < minFrame) { parts.Add(stat + "kein Rahmen"); continue; }
            if (1 - frameFrac < minMotif) { parts.Add(stat + "uebersprungen (zu wenig Motiv)"); continue; }
            if (rough > maxRough) { parts.Add(stat + "uebersprungen (Motiv frei auf dunklem Grund)"); continue; }

            int insetCells = Math.Max(0, (int)Math.Round(insetFrac * H / f));
            var holeLow = Dilate(frame, lw, lh, insetCells);
            for (int y = 0; y < lh; y++) for (int x = 0; x < lw; x++) fillAll[y * LWall + h * lw + x] = holeLow[y * lw + x];
            if (analyseOnly) { parts.Add(stat + "Rahmen erkannt"); changed = true; continue; }

            var hole0 = new bool[Wh * H];
            for (int y = 0; y < H; y++)
            {
                int cy = Math.Min(lh - 1, y / f);
                for (int x = 0; x < Wh; x++) hole0[y * Wh + x] = holeLow[cy * lw + Math.Min(lw - 1, x / f)];
            }
            Quilt(src, dst, stride, x0, Wh, H, hole0, B, O, tol, lam, 1234 + h);
            parts.Add(stat + "gefuellt");
            changed = true;
        }

        if (changed && !analyseOnly)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(outFile));
            using (var bmp = ToBitmap(dst, W, H, stride)) bmp.Save(outFile, ImageFormat.Png);
        }
        if (changed && !string.IsNullOrEmpty(previewFile)) WritePreview(src, dst, fillAll, W, H, stride, LWall, H / f, previewFile, analyseOnly);
        return string.Join("|", parts.ToArray());
    }

    static void WritePreview(byte[] src, byte[] dst, bool[] fill, int W, int H, int stride, int lw, int lh, string path, bool analyseOnly)
    {
        int PW = 1600, PH = (int)Math.Round(1600.0 * H / W);
        int rows = analyseOnly ? 2 : 3;
        using (var a = ToBitmap(src, W, H, stride))
        using (var b = ToBitmap(dst, W, H, stride))
        using (var m = new Bitmap(lw, lh, PixelFormat.Format32bppArgb))
        using (var outBmp = new Bitmap(PW, PH * rows + 4 * (rows - 1), PixelFormat.Format24bppRgb))
        using (var g = Graphics.FromImage(outBmp))
        {
            for (int y = 0; y < lh; y++)
                for (int x = 0; x < lw; x++)
                    m.SetPixel(x, y, fill[y * lw + x] ? Color.FromArgb(150, 0, 255, 255) : Color.FromArgb(0, 0, 0, 0));
            g.Clear(Color.FromArgb(40, 40, 40));
            g.InterpolationMode = InterpolationMode.HighQualityBilinear;
            g.DrawImage(a, new Rectangle(0, 0, PW, PH));
            int yy = PH + 4;
            if (!analyseOnly) { g.DrawImage(b, new Rectangle(0, yy, PW, PH)); yy += PH + 4; }
            g.DrawImage(analyseOnly ? a : b, new Rectangle(0, yy, PW, PH));
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            g.DrawImage(m, new Rectangle(0, yy, PW, PH));
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            var enc = Array.Find(ImageCodecInfo.GetImageEncoders(), e => e.MimeType == "image/jpeg");
            var ep = new EncoderParameters(1); ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 88L);
            outBmp.Save(path, enc, ep);
        }
    }
}
'@

try {
    Add-Type -TypeDefinition $code -ReferencedAssemblies System.Drawing -Language CSharp

    if (-not (Test-Path $Root)) { throw "Ordner nicht gefunden: $Root" }
    $files = @(Get-ChildItem $Root -Recurse -Filter $FileName | Sort-Object FullName)
    if ($files.Count -eq 0) { throw "Keine $FileName unter $Root gefunden." }

    # bei -File kommt eine Liste als ein Text "a,b" an
    $Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $sel = if ($Only.Count -gt 0) { @($files | Where-Object { $fo = $_.Directory.Name; @($Only | Where-Object { $fo -like $_ }).Count -gt 0 }) } else { @($files) }
    if ($sel.Count -eq 0) { throw "Kein Ordner passt zu -Only $($Only -join ', ')" }
    if (-not $NurAnalyse -and $Only.Count -eq 0 -and -not $Alle) { throw "Bitte Bilder mit -Only auswaehlen (dunkle Bildinhalte werden sonst als Rahmen ueberschrieben). Uebersicht: -NurAnalyse; alle trotzdem: -Alle" }

    $mode = if ($NurAnalyse) { "Analysiere" } else { "Erweitere" }
    Write-Host ("{0} {1} Bilder -> {2}" -f $mode, $sel.Count, $Out)
    $log = New-Object System.Collections.Generic.List[object]
    $i = 0
    $sw = [Diagnostics.Stopwatch]::StartNew()
    foreach ($f in $sel) {
        $i++
        $folder = $f.Directory.Name
        $outFile = Join-Path (Join-Path $Out $folder) $FileName
        $prev = if ($NoPreview) { "" } else { Join-Path (Join-Path $Out "_vorschau") ($folder + ".jpg") }
        try {
            $res = [GasExt]::Process($f.FullName, $outFile, $prev, [bool]$NurAnalyse, $DarkMax, $StdMax, $CloseRadius, $Smooth, $Inset, $MinFrame, $MinMotif, $MaxRough, $Block, $Overlap, $Toleranz, $Vielfalt)
            foreach ($p in $res.Split('|')) {
                $c = $p.Split(';')
                $log.Add([pscustomobject][ordered]@{ Ordner = $folder; Haelfte = $c[0]; Rahmen_Prozent = $c[1]; Rauigkeit = $c[2]; Status = $c[3] })
            }
            Write-Host ("  [{0}/{1}] {2}: {3}" -f $i, $sel.Count, $folder, (($res.Split('|') | ForEach-Object { $c = $_.Split(';'); "$($c[0]) $($c[3])" }) -join ', '))
        }
        catch {
            $log.Add([pscustomobject][ordered]@{ Ordner = $folder; Haelfte = ""; Rahmen_Prozent = ""; Rauigkeit = ""; Status = "FEHLER: $($_.Exception.Message)" })
            Write-Host ("  [{0}/{1}] {2}: FEHLER {3}" -f $i, $sel.Count, $folder, $_.Exception.Message) -ForegroundColor Red
        }
    }

    New-Item -ItemType Directory -Force -Path $Out | Out-Null
    $csv = Join-Path $Out ($(if ($NurAnalyse) { "analyse.csv" } else { "protokoll.csv" }))
    $log | Export-Csv $csv -Delimiter ';' -NoTypeInformation -Encoding UTF8
    $done = @($log | Where-Object { $_.Status -eq 'gefuellt' })
    Write-Host ""
    Write-Host ("Fertig in {0:0} s: {1} Bilder, {2} Haelften gefuellt (siehe {3})" -f $sw.Elapsed.TotalSeconds, $sel.Count, $done.Count, (Split-Path $csv -Leaf))

    if ($Uebernehmen -and -not $NurAnalyse) {
        $folders = @($done | ForEach-Object Ordner | Sort-Object -Unique)
        foreach ($fo in $folders) {
            $orig = Join-Path (Join-Path $Root $fo) $FileName
            $neu = Join-Path (Join-Path $Out $fo) $FileName
            $bak = Join-Path (Join-Path (Join-Path $Out "_original") $fo) $FileName
            if (-not (Test-Path $neu)) { continue }
            if (-not (Test-Path $bak)) { New-Item -ItemType Directory -Force -Path (Split-Path $bak) | Out-Null; Copy-Item $orig $bak }
            Copy-Item $neu $orig -Force
            Write-Host "  uebernommen: $fo"
        }
        Write-Host ("{0} Originale ersetzt, Sicherung unter {1}" -f $folders.Count, (Join-Path $Out "_original"))
    }
    Write-Host "Ergebnisse: $Out"
}
catch {
    Write-Host ""
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Enter druecken zum Schliessen" | Out-Null }
    exit 1
}
if (-not $NoPause) { Invoke-Item $Out; Write-Host ""; Read-Host "Enter druecken zum Schliessen" | Out-Null }
