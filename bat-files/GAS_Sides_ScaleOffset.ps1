<#
  GAS_Sides_ScaleOffset.ps1

  Rechnet aus raender.csv (von GAS_Sides_Randmessung.ps1) je Gruppe (_A .. _E, ohne Endung, alle)
  und Bildhaelfte die Werte fuer die IOBoxen in BLEND/Blend.vl, ProjectJointUVs (GAS,SideWalls):
    Scale linke Bildhaelfte (View 0)  / Offset linke Bildhaelfte (View 0)
    Scale rechte Bildhaelfte (View 1) / Offset rechte Bildhaelfte (View 1)

  Shader-Formel: uv' = (uv - Center) / Scale + Center - Offset   (+X = rechts, +Y = oben)
  Gesucht ist die Abbildung, die den Motivbereich ohne schwarzen Rand auf die volle Bildhaelfte zieht:
    Scale  = 1 / (1 - Rand_a - Rand_b)
    Offset so, dass die Motivmitte auf die Wandmitte faellt: (0.5 - Center)/Scale + Center - Offset = Motivmitte
    (bei Center 0.5:  Offset.X = (rechts - links) / 2,  Offset.Y = (oben - unten) / 2)

  Je Seite wird ein Perzentil der Randbreiten einer Gruppe genommen (Standard 75 %: drei von vier
  Bildern der Gruppe haben danach keinen sichtbaren Rand mehr). Bilder mit einer Seite ueber -MaxBorder
  (Standard 15 %) zaehlen als Ausreisser (dunkles Motiv, freistehend auf Schwarz) und werden nicht
  mitgerechnet; sie stehen in ausreisser.csv.

  Ausgabe (im Ordner der raender.csv):
    scale_offset.csv   je Gruppe und Haelfte: Scale/Offset fertig zum Eintragen ("x, y"), plus Randwerte
    ausreisser.csv     die nicht mitgerechneten Bilder

  Aufruf:
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_ScaleOffset.ps1
    powershell -ExecutionPolicy Bypass -File .\GAS_Sides_ScaleOffset.ps1 -Percentile 90 -Margin 1 -Uniform
#>
param(
    [string]$Csv = (Join-Path ([Environment]::GetFolderPath('Desktop')) "GAS_Randmessung\raender.csv"),
    [double]$Percentile = 75,     # Perzentil der Randbreiten je Seite (50 = Median)
    [double]$MaxBorder = 15,      # Bilder mit einer Seite ueber diesem Wert (%) sind Ausreisser
    [double]$Margin = 0.5,        # Sicherheitszuschlag je Seite in Prozent
    [double]$CenterX = 0.5,       # muss zur IOBox "UV Center" in Blend.vl passen
    [double]$CenterY = 0.5,
    [switch]$Uniform,             # gleiche Skalierung in X und Y (keine Verzerrung, schneidet mehr ab)
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture

function Get-Percentile([double[]]$values, [double]$p) {
    if ($values.Count -eq 0) { return 0.0 }
    $s = @($values | Sort-Object)
    $pos = ($s.Count - 1) * $p / 100.0
    $lo = [math]::Floor($pos); $hi = [math]::Ceiling($pos)
    return $s[$lo] + ($s[$hi] - $s[$lo]) * ($pos - $lo)
}
function Format-Vec([double]$x, [double]$y) {
    return [string]::Format($inv, "{0:0.0000}, {1:0.0000}", $x, $y)
}
function Get-Group([string]$folder) {
    if ($folder -match '_([A-Ea-e])$') { return $Matches[1].ToUpper() }
    return 'ohne'
}

try {
    if (-not (Test-Path $Csv)) { throw "raender.csv nicht gefunden: $Csv  (zuerst GAS_Sides_Randmessung.ps1 ausfuehren)" }
    $outDir = Split-Path $Csv -Parent
    $rows = @(Import-Csv $Csv -Delimiter ';')
    if ($rows.Count -eq 0) { throw "raender.csv ist leer: $Csv" }

    $sides = 'oben', 'unten', 'links', 'rechts'
    $halves = @{ L = 'links (View 0)'; R = 'rechts (View 1)' }

    # Zahlen einlesen, Gruppe bestimmen, Ausreisser markieren
    $data = foreach ($r in $rows) {
        $o = [ordered]@{ Ordner = $r.Ordner; Gruppe = (Get-Group $r.Ordner) }
        $max = 0.0
        foreach ($h in 'L', 'R') { foreach ($s in $sides) {
            $v = [double]::Parse($r."$($h)_$s", $inv)
            $o["$($h)_$s"] = $v
            if ($v -gt $max) { $max = $v }
        } }
        $o.MaxSeite = $max
        $o.Ausreisser = ($max -gt $MaxBorder)
        [pscustomobject]$o
    }
    $outliers = @($data | Where-Object Ausreisser)
    $valid = @($data | Where-Object { -not $_.Ausreisser })

    $groups = @('A', 'B', 'C', 'D', 'E', 'ohne') | Where-Object { $g = $_; @($valid | Where-Object Gruppe -eq $g).Count -gt 0 }
    $groups = @($groups) + 'alle'

    $result = foreach ($g in $groups) {
        $set = if ($g -eq 'alle') { $valid } else { @($valid | Where-Object Gruppe -eq $g) }
        $all = if ($g -eq 'alle') { $data.Count } else { @($data | Where-Object Gruppe -eq $g).Count }
        foreach ($h in 'L', 'R') {
            $b = @{}
            foreach ($s in $sides) {
                $p = Get-Percentile ([double[]]@($set | ForEach-Object { $_."$($h)_$s" })) $Percentile
                $b[$s] = ($p + $(if ($p -gt 0) { $Margin } else { 0 })) / 100.0
            }
            $sx = 1.0 / (1.0 - $b.links - $b.rechts)
            $sy = 1.0 / (1.0 - $b.oben - $b.unten)
            if ($Uniform) { $sx = $sy = [math]::Max($sx, $sy) }
            # Motivmitte m auf Wandmitte 0.5 legen: (0.5 - C)/S + C - O = m
            $mx = ($b.links + 1.0 - $b.rechts) / 2.0
            $my = ($b.unten + 1.0 - $b.oben) / 2.0
            $ox = (0.5 - $CenterX) / $sx + $CenterX - $mx
            $oy = (0.5 - $CenterY) / $sy + $CenterY - $my
            [pscustomobject][ordered]@{
                Gruppe     = $g
                Haelfte    = $halves[$h]
                Bilder     = "$($set.Count)/$all"
                Scale      = Format-Vec $sx $sy
                Offset     = Format-Vec $ox $oy
                Rand_oben  = [math]::Round($b.oben * 100, 1)
                Rand_unten = [math]::Round($b.unten * 100, 1)
                Rand_links = [math]::Round($b.links * 100, 1)
                Rand_rechts = [math]::Round($b.rechts * 100, 1)
            }
        }
    }

    $outCsv = Join-Path $outDir "scale_offset.csv"
    $outOut = Join-Path $outDir "ausreisser.csv"
    $result | Export-Csv $outCsv -Delimiter ';' -NoTypeInformation -Encoding UTF8
    $outliers | Sort-Object MaxSeite -Descending | Select-Object Ordner, Gruppe, MaxSeite, L_oben, L_unten, L_links, L_rechts, R_oben, R_unten, R_links, R_rechts |
        Export-Csv $outOut -Delimiter ';' -NoTypeInformation -Encoding UTF8

    $mode = if ($Uniform) { "gleichmaessig (X = Y)" } else { "X und Y getrennt" }
    Write-Host ""
    Write-Host ("Randwerte: {0}. Perzentil je Seite, +{1} % Zuschlag, Skalierung {2}, Center {3}" -f $Percentile, $Margin, $mode, (Format-Vec $CenterX $CenterY))
    Write-Host ("Ausreisser (eine Seite > {0} %): {1} von {2} Bildern, nicht mitgerechnet -> ausreisser.csv" -f $MaxBorder, $outliers.Count, $data.Count)
    $result | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
    Write-Host "Werte in Blend.vl eintragen: Scale/Offset linke Bildhaelfte (View 0) bzw. rechte Bildhaelfte (View 1)."
    Write-Host "Die IOBoxen gelten fuer alle Bilder: eine Gruppe als Referenz waehlen oder 'alle' nehmen."
    Write-Host "Ergebnisse: $outCsv"
}
catch {
    Write-Host ""
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Enter druecken zum Schliessen" | Out-Null }
    exit 1
}
if (-not $NoPause) { Write-Host ""; Read-Host "Enter druecken zum Schliessen" | Out-Null }
