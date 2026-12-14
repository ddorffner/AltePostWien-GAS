# GAS Logo-Layer (Stirnseiten Restaurant)

Zeigt ein Logo mittig und unverzerrt auf den beiden Stirnseiten des Gastraums, mit einfarbigem Hintergrund.
Die Ebene liegt über dem Content, aber außerhalb von `Blend`. Die Textur-Effekte greifen hier also nicht.

| Datei | Inhalt |
|---|---|
| `CORE/shaders/GASLogo_DrawFX.sdsl` | Shader-Node `GASLogoShader` (Kategorie `Stride.Rendering.DrawShaders`): Hintergrund + Logo im gewarpten Pfad |
| `Mapping/shaders/GASLogoOverlay_DrawFX.sdsl` | Shader-Node `GASLogoOverlayShader`: Logo ungewarpt direkt im Ausgabefenster |
| `Mapping/VL.Viewports-Setup-GAS5.vl` | `Viewports-Rendering-GAS5-Logo`: Kopie von `Viewports-Rendering-GAS5` mit Logo-Overlay und Optimierungen, nur von `ClientRenderer-GAS5` genutzt |
| `CORE/ClientRenderer-GAS5.vl` | Block „GAS Logo Layer“ rechts neben dem Content (ab ca. x 1400, y 1180) |
| `Assets/Images/Logos/HPE/HPE-logo-full-clr-neg-rgb.png` | HPE-Logo, weiße Schrift, 2100 × 600 px |
| `Assets/Images/Logos/HPE/HPE-logo-full-clr-pos-rgb.png` | HPE-Logo Original, schwarze Schrift, grünes „E“, 2100 × 600 px |

## Funktionsweise

- Gezeichnet wird dasselbe Mesh wie bei `GAS_Sidewalls`: `Projection_Master.fbx`, Mesh-Index 5 (`mesh_02_gastro`), ohne Transformation.
  Die kalibrierte Projektorkamera in `Viewports-Rendering-GAS5-Logo` übernimmt die Entzerrung, wie beim Content auch.
- Der Shader arbeitet in Objektkoordinaten des Meshes und projiziert das Logo planar auf die Wandebene.
  Weil die Stirnwände flach sind, bleibt das Logo exakt im Seitenverhältnis, egal wie der Projektor steht.
- Wände (Objektkoordinaten, Meter):
  - **A**: z = −12,34, sichtbarer Bereich x 20,51 … 27,64
  - **B**: z = +13,14, sichtbarer Bereich x 20,50 … 27,03
  - Die x-Bereiche entsprechen den Masken in `GAS_Sidewalls` (`Blend.vl`), der Hintergrund hat also dieselbe Form wie der Content.
- `RenderEntity` liegt in der Stage `Transparent` mit `AlphaBlend`. Zusätzlich schiebt `DepthBias` die Ebene minimal nach vorn.
  Das Logo gewinnt dadurch immer gegen den deckungsgleichen Content, und `Opacity` blendet sauber über.
- Das Logo-Entity und `TransitionEntity` hängen zusammen in einem `Group`, der jetzt in `TransitionEntity4k` geht.

## Getrennt von den anderen Maschinen

`Mapping/VL.Viewports-Setup-NEW.vl` wird von allen Render-PCs geladen und bleibt **unverändert**.
Die GAS5-Ausspielung nutzt stattdessen `Viewports-Rendering-GAS5-Logo` aus `Mapping/VL.Viewports-Setup-GAS5.vl`.
Diese Datei bindet `VL.Viewports-Setup-NEW.vl` nur ein, um dessen Hilfsknoten (`SceneTexturesWithViewports`, `SetNearAndFarPlane` …) zu nutzen.
Die alte Definition `Viewports-Rendering-GAS5` in der gemeinsamen Datei ist damit ungenutzt, aber unangetastet.
Änderungen an der GAS5-Kamera, am Fenster oder am Mapper müssen ab jetzt in `VL.Viewports-Setup-GAS5.vl` gemacht werden.

## Warp-Bypass (`GASLogo-BypassWarp`)

Nach der 3D-Kalibrierung verbiegt `RemoteMapper` (VL.Mapper) das fertige Projektorbild noch einmal in 2D.
Für organischen Content fällt das nicht auf, ein Logo wird davon aber sichtbar wellig. Mit `GASLogo-BypassWarp` = True (Standard):

- Der gewarpte Pfad zeichnet nur noch den **Hintergrund** (`Draw Logo` = False). Seine Ränder passen dadurch weiter zum Warp der Lünette.
- Das **Logo** wird in `Viewports-Rendering-GAS5-Logo` in der Fenster-Schleife direkt nach dem `QuadRenderer` des Projektors gezeichnet:
  ein `MeshRenderer` mit `PlaneMesh` (Vorderseite = Wand A, Rückseite = Wand B), projiziert mit derselben
  View/Projection wie die Szenenkamera des Projektors und mit derselben Transformation wie der `QuadRenderer` ins Fenster gelegt.
- Kosten: keine zusätzliche Textur, kein Fullscreen-Pass, ein Draw Call pro Projektor. Es werden nur die Pixel der Logofläche gerechnet.
  Bei `GASLogo-BypassWarp` = False oder `Opacity` = 0 wird das Quad schon im Vertex-Shader verworfen.

Mit False ist alles wie vorher: Das Logo läuft mit durch den Warp.

### Formkorrektur (`GASLogo-WarpA/B-L/M/R`)

Weil der Bypass nur der 3D-Kalibrierung folgt, zeigt das Logo deren Restfehler (leichte Schräge, Trapez, Krümmung),
den der Mapper-Warp sonst ausgleicht. Dafür gibt es je Wand drei Stützpunkte an Ober- und Unterkante des Logos:

| Key (Redis, Vector4) | Stützpunkt |
|---|---|
| `GASLogo-WarpA-L` / `-M` / `-R` | Wand A (z−): links / Mitte / rechts |
| `GASLogo-WarpB-L` / `-M` / `-R` | Wand B (z+): links / Mitte / rechts |

- Wert = **(oben x, oben y, unten x, unten y) in Zentimetern** auf der Wand. x = nach rechts, y = nach oben, so wie man vom Raum aus auf die Wand schaut.
  Beispiel: rechte obere Ecke 2 cm nach unten → `GASLogo-WarpA-R` = `0, -2, 0, 0`.
- Durch die drei Punkte einer Kante läuft eine monotone kubische Kurve: Sie geht genau durch alle drei Punkte, hat in der Mitte keinen Knick und schwingt nicht über.
  Stehen links und Mitte auf 0, bleibt die linke Hälfte also exakt, wo sie ist. Zwischen Ober- und Unterkante wird linear überblendet.
- Alles 0 = keine Korrektur.
- Wirkt nur im Bypass-Pfad (`GASLogo-BypassWarp` = True). Dafür ist das `PlaneMesh` in `Viewports-Rendering-GAS5-Logo` mit `Tessellation` 32 × 4 unterteilt.
- IOBoxen im Block „GAS Logo Layer“ unter den Center-Bindings (ab ca. x 2320, y 1720), InOut wie die anderen Logo-Keys.
- Vorgehen: zuerst `Logo Center` passend setzen, dann die Ecken korrigieren, die Mitte nur bei sichtbarer Krümmung.

Bekannt bzw. vor Ort zu prüfen:
- Sitzt das ungewarpte Logo leicht versetzt zum gewarpten Hintergrund, mit `Logo Center A/B` nachziehen.
  Der Warp verschiebt das Bild teils global, der Bypass folgt nur der 3D-Kalibrierung.
- Weicht das Grün zwischen True und False ab, am `GASLogoOverlayShader` `Gamma` setzen (2,2 = dunkler, 0,4545 = heller).
- Im Kalibriermodus „Points 2D“ zeigt das Fenster die rohen Szenentexturen, das Overlay liegt dann trotzdem darüber.

## Performance

- `RenderEntity` des Logo-Layers ist nur aktiv, wenn `Opacity` > 0,001 oder `Test Pattern` > 0. Sonst kostet die Ebene nichts.
- Beide Shader geben vormultiplizierte Farben aus, passend zu Strides `AlphaBlend`. Vorher war der Fade bei halber Deckkraft zu hell.
- In `Viewports-Rendering-GAS5-Logo` (betrifft nur GAS5, nicht nur das Logo):
  - **Softedge Pass** (IOBox, Standard False): Die Softedge-Szene wurde bisher jedes Frame pro Projektor ein zweites Mal gerendert
    und mit `Blend` gemischt, obwohl der `Switch` dahinter unverbunden war und immer die rohen Texturen nahm.
    Jetzt laufen `SceneTexturesWithViewportsSoftedges` und `Blend` nur, wenn `Softedge Pass` = True. Das Bild bleibt gleich.
    Hinweis: Der Eingang `ActivateSoftedge` war innen nie angeschlossen.
  - **Skia-Overlay je Viewport**: `SkiaRenderer` (Kalibrier-Vorschau und Projector-Black) hängt nur noch am Viewport, wenn die Vorschau
    aktiv ist oder der Projektor auf Black steht. Sonst ein leerer `Group`.

## Steuerung über Redis

| Key | Typ | Bedeutung |
|---|---|---|
| `GASLogo-Opacity` | Float | 0 = aus, 1 = Logo voll. Die Überblendung läuft über einen Damper (`Fade Time` 1,5 s). |
| `GASLogo-Variant` | Int | Index in die Variantentabelle, siehe unten |
| `GASLogo-Width` | Float | Logobreite in Metern (Standard 3,2) |
| `GASLogo-CenterA` | Vector2 | Logomitte Wand A (x, y), Standard 24,02 / 4,65 |
| `GASLogo-CenterB` | Vector2 | Logomitte Wand B (x, y), Standard 24,02 / 4,65 |
| `GASLogo-BypassWarp` | Bool | True (Standard) = Logo ungewarpt ins Fenster, False = Logo durch den Warp |
| `GASLogo-WarpA-L/M/R`, `GASLogo-WarpB-L/M/R` | Vector4 | Formkorrektur des Logos im Bypass-Pfad, (oben x, oben y, unten x, unten y) in cm, siehe oben |

Alle Bindings sind `InOut`: Die IOBoxen im Patch schreiben ebenfalls nach Redis.

### Varianten

Die Tabelle steht im Patch als zwei Spreads mit gleichem Index:

| Index | Hintergrund | Logo |
|---|---|---|
| 0 | Schwarz `0, 0, 0` | HPE weiß |
| 1 | HPE-Anthrazit `#292D3A` (0.1608, 0.1765, 0.2275) | HPE weiß |
| 2 | Rot `#B62124` (0.7137, 0.1294, 0.1412), Rotton der Blüten im Referenzbild | HPE schwarz mit grünem „E“ (Original) |

Für eine neue Variante in beiden Spreads einen Eintrag ergänzen. `#1D1F27` (0.1137, 0.1216, 0.1529) ist das dunklere HPE-Grau,
falls `#292D3A` projiziert zu hell wirkt. Für Variante 2 ist `#792624` (0.4745, 0.149, 0.1412) der dunklere Wandton aus demselben Bild,
mit schwarzem Logo aber deutlich kontrastärmer.

## Einmessen vor Ort

Diese IOBoxen sind Startwerte der Redis-Channels (`GASLogo-Width`, `GASLogo-CenterA`, `GASLogo-CenterB`) und wirken auf beide Pfade (gewarpt und Bypass):

- `Logo Width (m)`: Logobreite, Standard 3,2 m. Die Höhe folgt aus dem Seitenverhältnis der Datei.
- `Logo Center A (z-)` / `Logo Center B (z+)`: Logomitte (x, y), Standard 24,02 / 4,65.
  24,02 ist die Achse des Gewölbes. y = 4,65 liegt etwas unter der Mitte der sichtbaren Lünette, weil sich der Bogen nach oben verengt.
- `Test Pattern`: 1 = Raster (1 m / 10 cm), Wand A rot, Wand B blau, gelbes Mittelkreuz und gelber Logorahmen. 2 = Weiß. Danach wieder 0.

Weitere Parameter am Shader-Node (im Inspektor oder als Pin einblenden): `Enable A/B`, `Region A/B`, `Wall ZA/ZB`,
`Plane Tolerance`, `Use Normals`, `Mirror X` (falls das Logo spiegelverkehrt erscheint), `SRGB To Linear`, `Depth Bias`, `Draw Logo`.

`GASLogoOverlayShader` (in `Viewports-Rendering-GAS5-Logo`, Fenster-Schleife): `Mirror X`, `Enable A/B`, `Wall ZA/ZB`, `Gamma`, `Warp Left/Middle/Right A/B`.
Breite und Mitten kommen über die Eingänge `Logo Width` / `Logo Center A` / `Logo Center B` aus denselben IOBoxen wie oben.


## Stirnseiten-Content: Bildskalierung je Wand (`BLEND/Blend.vl`)

Die KI-Bilder der Stirnseiten enthalten einen fest gemalten Bogenausschnitt (aus den Normal-Maps `GAS_LEFT`/`GAS_RIGHT`).
Passt er nicht zum Maskenbogen der echten Wand, steht am Bogen eine dunkle Kante. Korrektur pro Bildhälfte in
`ProjectJointUVs (GAS,SideWalls)` (nur GAS5 nutzt `GAS_Sidewalls`):

| IOBox | Wirkung |
|---|---|
| `Scale linke Bildhälfte (View 0)` / `Scale rechte Bildhälfte (View 1)` | > 1 zieht das Bild auf der Wand größer (X/Y getrennt) |
| `Offset linke …` / `Offset rechte …` | verschiebt das Bild: +X nach rechts, +Y nach oben (Bildanteile) |
| `UV Center` | Drehpunkt der Skalierung, Standard 0.5, 0.5 |

Neutral: Scale `1, 1`, Offset `0, 0`. Formel im Shader: `uv' = (uv - Center) / Scale + Center - Offset`.
Projektoren, Kalibrierung und Masken bleiben unverändert. Werte nach dem Einstellen in `Blend.vl` speichern.
