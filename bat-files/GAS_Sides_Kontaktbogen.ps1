<#
  GAS_Sides_Kontaktbogen.ps1

  Legt die Stirnseiten-Bilder mit den meisten dunklen Flaechen (niedrigster IoU-Wert aus
  bilder.csv von GAS_Sides_Bogenanalyse.ps1) als Vorschaubilder auf einen Kontaktbogen.
  Daran sieht man, welche Bilder einen eingemalten Bogen mit dunklem Rand haben
  und welche nur ein dunkles Motiv.

  Ausgabe: <Analyse-Ordner>\kontaktbogen.png

  Aufruf:
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_Kontaktbogen.ps1
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_Kontaktbogen.ps1 -Count 80
#>
param(
    [string]$Root = "C:\asset-gas-03\Image",
    [string]$Analyse = (Join-Path ([Environment]::GetFolderPath('Desktop')) "GAS_Bogenanalyse"),
    [string]$FileName = "GAS_SIDES_Color.png",
    [int]$Count = 50,          # Anzahl Bilder mit dem niedrigsten IoU
    [int]$Columns = 3,
    [int]$ThumbWidth = 640,    # Vorschaubreite (Hoehe = Breite * 9/32)
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

function Wait-Exit([int]$code) {
    if (-not $NoPause) { Write-Host ""; Read-Host "Enter druecken zum Schliessen" | Out-Null }
    exit $code
}

try {
    $csv = Join-Path $Analyse "bilder.csv"
    if (-not (Test-Path $csv)) { throw "bilder.csv nicht gefunden in $Analyse - zuerst GAS_Sides_Bogenanalyse.ps1 ausfuehren." }
    if (-not (Test-Path $Root)) { throw "Bildordner nicht gefunden: $Root" }

    $ic = [Globalization.CultureInfo]::InvariantCulture
    $rows = Import-Csv $csv -Delimiter ';' |
        ForEach-Object { [pscustomobject]@{ Gruppe = $_.Gruppe; IoU = [double]::Parse($_.IoU_zur_Gruppenform, $ic); Ordner = $_.Ordner } } |
        Sort-Object IoU | Select-Object -First $Count

    # Ordnername -> Bildpfad
    $map = @{}
    Get-ChildItem $Root -Recurse -Filter $FileName | ForEach-Object { $map[$_.Directory.Name] = $_.FullName }

    $tw = $ThumbWidth; $th = [int]($ThumbWidth * 9 / 32); $label = 26; $gap = 8
    $n = @($rows).Count
    $rowsCount = [math]::Ceiling($n / $Columns)
    $W = $Columns * $tw + ($Columns + 1) * $gap
    $H = $rowsCount * ($th + $label + $gap) + $gap

    $sheet = New-Object System.Drawing.Bitmap($W, $H, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g = [System.Drawing.Graphics]::FromImage($sheet)
    $g.Clear([System.Drawing.Color]::FromArgb(28, 28, 28))
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(160, 255, 60, 60), 1)

    $i = 0
    foreach ($r in $rows) {
        $col = $i % $Columns; $row = [math]::Floor($i / $Columns)
        $x = $gap + $col * ($tw + $gap)
        $y = $gap + $row * ($th + $label + $gap)
        $text = ("{0:0.00}  {1}  {2}" -f $r.IoU, $r.Gruppe, $r.Ordner)
        if ($text.Length -gt 78) { $text = $text.Substring(0, 75) + "..." }
        $g.DrawString($text, $font, [System.Drawing.Brushes]::White, $x, $y + 3)
        $p = $map[$r.Ordner]
        if ($p) {
            $img = [System.Drawing.Image]::FromFile($p)
            try { $g.DrawImage($img, (New-Object System.Drawing.Rectangle($x, ($y + $label), $tw, $th))) }
            finally { $img.Dispose() }
            # Trennlinie zwischen den beiden Bildhaelften
            $g.DrawLine($pen, $x + $tw / 2, $y + $label, $x + $tw / 2, $y + $label + $th - 1)
        } else {
            $g.DrawString("Bild nicht gefunden", $font, [System.Drawing.Brushes]::OrangeRed, $x + 10, $y + $label + 10)
        }
        $i++
        Write-Host ("  {0} / {1}  {2}" -f $i, $n, $r.Ordner)
    }

    $out = Join-Path $Analyse "kontaktbogen.png"
    $sheet.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $sheet.Dispose()
    Write-Host ""
    Write-Host "Kontaktbogen gespeichert: $out"
    if (-not $NoPause) { Invoke-Item $Analyse }
    Wait-Exit 0
}
catch {
    Write-Host ""
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    Wait-Exit 1
}
