# GAS Logo-Layer (Stirnseiten Restaurant)

Zeigt ein Logo mittig und unverzerrt auf den beiden Stirnseiten des Gastraums, mit einfarbigem Hintergrund.
Die Ebene liegt über dem Content, aber außerhalb von `Blend`. Die Textur-Effekte greifen hier also nicht.

| Datei | Inhalt |
|---|---|
| `CORE/shaders/GASLogo_DrawFX.sdsl` | Shader-Node `GASLogoShader` (Kategorie `Stride.Rendering.DrawShaders`) |
| `CORE/ClientRenderer-GAS5.vl` | Block „GAS Logo Layer“ rechts neben dem Content (ab ca. x 1400, y 1180) |
| `Assets/Images/Logos/HPE/HPE-logo-full-clr-neg-rgb.png` | HPE-Logo, weiße Schrift, 2100 × 600 px |

## Funktionsweise

- Gezeichnet wird dasselbe Mesh wie bei `GAS_Sidewalls`: `Projection_Master.fbx`, Mesh-Index 5 (`mesh_02_gastro`), ohne Transformation.
  Die kalibrierte Projektorkamera in `Viewports-Rendering-GAS5` übernimmt die Entzerrung, wie beim Content auch.
- Der Shader arbeitet in Objektkoordinaten des Meshes und projiziert das Logo planar auf die Wandebene.
  Weil die Stirnwände flach sind, bleibt das Logo exakt im Seitenverhältnis, egal wie der Projektor steht.
- Wände (Objektkoordinaten, Meter):
  - **A**: z = −12,34, sichtbarer Bereich x 20,51 … 27,64
  - **B**: z = +13,14, sichtbarer Bereich x 20,50 … 27,03
  - Die x-Bereiche entsprechen den Masken in `GAS_Sidewalls` (`Blend.vl`), der Hintergrund hat also dieselbe Form wie der Content.
- `RenderEntity` liegt in der Stage `Transparent` mit `AlphaBlend`. Zusätzlich schiebt `DepthBias` die Ebene minimal nach vorn.
  Das Logo gewinnt dadurch immer gegen den deckungsgleichen Content, und `Opacity` blendet sauber über.
- Das Logo-Entity und `TransitionEntity` hängen zusammen in einem `Group`, der jetzt in `TransitionEntity4k` geht.

## Steuerung über Redis

| Key | Typ | Bedeutung |
|---|---|---|
| `GASLogo-Opacity` | Float | 0 = aus, 1 = Logo voll. Die Überblendung läuft über einen Damper (`Fade Time` 1,5 s). |
| `GASLogo-Variant` | Int | Index in die Variantentabelle, siehe unten |

Beide Bindings sind `InOut`: Die IOBoxen im Patch schreiben ebenfalls nach Redis.

### Varianten

Die Tabelle steht im Patch als zwei Spreads mit gleichem Index:

| Index | Hintergrund | Logo |
|---|---|---|
| 0 | Schwarz `0, 0, 0` | HPE weiß |
| 1 | HPE-Anthrazit `#292D3A` (0.1608, 0.1765, 0.2275) | HPE weiß |

Für eine neue Variante in beiden Spreads einen Eintrag ergänzen. `#1D1F27` (0.1137, 0.1216, 0.1529) ist das dunklere HPE-Grau,
falls `#292D3A` projiziert zu hell wirkt.

## Einmessen vor Ort

Diese IOBoxen sind am Shader angeschlossen:

- `Logo Width (m)`: Logobreite, Standard 3,2 m. Die Höhe folgt aus dem Seitenverhältnis der Datei.
- `Logo Center A (z-)` / `Logo Center B (z+)`: Logomitte (x, y), Standard 24,02 / 4,65.
  24,02 ist die Achse des Gewölbes. y = 4,65 liegt etwas unter der Mitte der sichtbaren Lünette, weil sich der Bogen nach oben verengt.
- `Test Pattern`: 1 = Raster (1 m / 10 cm), Wand A rot, Wand B blau, gelbes Mittelkreuz und gelber Logorahmen. 2 = Weiß. Danach wieder 0.

Weitere Parameter am Shader-Node (im Inspektor oder als Pin einblenden): `Enable A/B`, `Region A/B`, `Wall ZA/ZB`,
`Plane Tolerance`, `Use Normals`, `Mirror X` (falls das Logo spiegelverkehrt erscheint), `SRGB To Linear`, `Depth Bias`.
