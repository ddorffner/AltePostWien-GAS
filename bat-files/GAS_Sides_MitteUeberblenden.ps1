<#
  GAS_Sides_MitteUeberblenden.ps1

  Ersetzt in den Stirnseiten-Bildern (GAS_SIDES_Color.png) den harten Schnitt zwischen linker und rechter
  Bildhaelfte durch eine weiche Ueberblendung: in einem Band von -Breite px links und rechts der Mitte
  werden die Inhalte beider Haelften ineinander gemischt.

  Dazu wird jede Haelfte an der Mitte gespiegelt ueber die Mitte hinaus fortgesetzt; im Band wird zwischen
  beiden mit weichem Verlauf (Smoothstep) gemischt. Direkt an der Mitte stehen beide je 50 %, an den
  Bandraendern ist das Bild unveraendert.

  Die Originale werden nicht veraendert. Ausgabe (Standard C:\_Backup_Asset-GAS-03\Image_SidesUebergang):
    <Ordner>\GAS_SIDES_Color.png   ueberblendete Kopie
    _vorschau\<Ordner>.jpg         oben Original, unten Ergebnis (Ausschnitt um die Mitte)

  Mit -Uebernehmen werden die Ergebnisse ueber die Originale kopiert (vorher Sicherung nach
  <Out>\_original\<Ordner>\GAS_SIDES_Color.png; eine schon vorhandene Sicherung bleibt erhalten).

  Aufruf:
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_MitteUeberblenden.ps1 -Only "japanahorn-dicht2_C"
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_MitteUeberblenden.ps1 -Only "japanahorn*" -Breite 600 -Uebernehmen
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_MitteUeberblenden.ps1 -Alle
#>
param(
    [string]$Root = "C:\asset-gas-03\Image",
    [string]$Out = "C:\_Backup_Asset-GAS-03\Image_SidesUebergang",
    [string]$FileName = "GAS_SIDES_Color.png",
    [string[]]$Only = @(),          # nur diese Ordner (Platzhalter * erlaubt)
    [int]$Breite = 480,             # Breite des Mischbereichs je Seite der Mitte in px
    [switch]$Alle,                  # ohne -Only alle Bilder bearbeiten
    [switch]$Uebernehmen,           # Ergebnisse ueber die Originale kopieren (mit Sicherung)
    [switch]$NoPreview,
    [switch]$NoPause
)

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
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;

public static class GasMitte
{
    public static void Process(string inFile, string outFile, string previewFile, int band)
    {
        byte[] src; int W, H, stride;
        using (var img = new Bitmap(inFile))
        {
            W = img.Width; H = img.Height;
            var d = img.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            stride = d.Stride; src = new byte[stride * H];
            Marshal.Copy(d.Scan0, src, 0, src.Length);
            img.UnlockBits(d);
        }
        int c = W / 2;
        band = Math.Max(1, Math.Min(band, c));
        var dst = (byte[])src.Clone();
        for (int k = 0; k < band; k++)
        {
            // Spalte links der Mitte (c-1-k) und ihr Spiegelbild rechts (c+k)
            double t = (k + 0.5) / band;                 // 0 an der Mitte, 1 am Bandrand
            double s = t * t * (3 - 2 * t);
            double own = 0.5 + 0.5 * s;                  // Anteil der eigenen Haelfte
            int xl = c - 1 - k, xr = c + k;
            for (int y = 0; y < H; y++)
            {
                int ol = y * stride + xl * 3, or = y * stride + xr * 3;
                for (int ch = 0; ch < 3; ch++)
                {
                    double L = src[ol + ch], R = src[or + ch];
                    dst[ol + ch] = (byte)Math.Round(own * L + (1 - own) * R);
                    dst[or + ch] = (byte)Math.Round(own * R + (1 - own) * L);
                }
            }
        }
        Directory.CreateDirectory(Path.GetDirectoryName(outFile));
        using (var bmp = ToBitmap(dst, W, H, stride)) bmp.Save(outFile, ImageFormat.Png);

        if (!string.IsNullOrEmpty(previewFile))
        {
            int cw = Math.Min(W, Math.Max(4 * band, 1600)), cx0 = Math.Max(0, c - cw / 2);
            int PW = 1600, PH = (int)Math.Round(1600.0 * H / cw);
            using (var a = ToBitmap(src, W, H, stride))
            using (var b = ToBitmap(dst, W, H, stride))
            using (var o = new Bitmap(PW, 2 * PH + 4, PixelFormat.Format24bppRgb))
            using (var g = Graphics.FromImage(o))
            {
                g.Clear(Color.FromArgb(40, 40, 40));
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.DrawImage(a, new Rectangle(0, 0, PW, PH), new Rectangle(cx0, 0, cw, H), GraphicsUnit.Pixel);
                g.DrawImage(b, new Rectangle(0, PH + 4, PW, PH), new Rectangle(cx0, 0, cw, H), GraphicsUnit.Pixel);
                Directory.CreateDirectory(Path.GetDirectoryName(previewFile));
                var enc = Array.Find(ImageCodecInfo.GetImageEncoders(), e => e.MimeType == "image/jpeg");
                var ep = new EncoderParameters(1); ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 88L);
                o.Save(previewFile, enc, ep);
            }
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
}
'@

try {
    Add-Type -TypeDefinition $code -ReferencedAssemblies System.Drawing -Language CSharp

    if (-not (Test-Path $Root)) { throw "Ordner nicht gefunden: $Root" }
    $files = @(Get-ChildItem $Root -Recurse -Filter $FileName | Sort-Object FullName)
    if ($files.Count -eq 0) { throw "Keine $FileName unter $Root gefunden." }

    $Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($Only.Count -eq 0 -and -not $Alle) { throw "Bitte Bilder mit -Only auswaehlen oder -Alle angeben." }
    $sel = if ($Only.Count -gt 0) { @($files | Where-Object { $fo = $_.Directory.Name; @($Only | Where-Object { $fo -like $_ }).Count -gt 0 }) } else { @($files) }
    if ($sel.Count -eq 0) { throw "Kein Ordner passt zu -Only $($Only -join ', ')" }

    Write-Host ("Ueberblende {0} Bilder (je {1} px links/rechts der Mitte) -> {2}" -f $sel.Count, $Breite, $Out)
    $i = 0
    foreach ($f in $sel) {
        $i++
        $folder = $f.Directory.Name
        $outFile = Join-Path (Join-Path $Out $folder) $FileName
        $prev = if ($NoPreview) { "" } else { Join-Path (Join-Path $Out "_vorschau") ($folder + ".jpg") }
        [GasMitte]::Process($f.FullName, $outFile, $prev, $Breite)
        if ($Uebernehmen) {
            $bak = Join-Path (Join-Path (Join-Path $Out "_original") $folder) $FileName
            if (-not (Test-Path $bak)) { New-Item -ItemType Directory -Force -Path (Split-Path $bak) | Out-Null; Copy-Item $f.FullName $bak }
            Copy-Item $outFile $f.FullName -Force
        }
        Write-Host ("  [{0}/{1}] {2}{3}" -f $i, $sel.Count, $folder, $(if ($Uebernehmen) { " (uebernommen)" } else { "" }))
    }
    if ($Uebernehmen) { Write-Host ("Originale ersetzt, Sicherung unter {0}" -f (Join-Path $Out "_original")) }
    Write-Host "Ergebnisse: $Out"
}
catch {
    Write-Host ""
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Enter druecken zum Schliessen" | Out-Null }
    exit 1
}
if (-not $NoPause) { Invoke-Item $Out; Write-Host ""; Read-Host "Enter druecken zum Schliessen" | Out-Null }
