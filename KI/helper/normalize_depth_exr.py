"""
Normiert die metrischen DepthPro-Tiefenkarten (*_Depth.exr) im Asset-Ordner
auf 0..1 (nah = 1, fern = 0) und ueberschreibt die Originale.

Formel pro Bild:  d' = clip((p_hi - d) / (p_hi - p_lo), 0, 1)
mit p_lo / p_hi = 1. / 99. Perzentil (robust gegen Ausreisser), berechnet nur
innerhalb der sichtbaren Projektionsflaeche (Masken siehe MASKS).

Bereits verarbeitete Dateien stehen in <root>/depth_normalize_log.csv und werden
uebersprungen (das Skript kann also gefahrlos mehrfach laufen). Das Log enthaelt
auch die Originalwerte (min/max/p_lo/p_hi), damit die metrische Skala grob
rekonstruierbar bleibt.

Aufruf (conda env "post"):
    python normalize_depth_exr.py C:\\Asset-GAS-03\\Image
    python normalize_depth_exr.py C:\\Asset-GAS-03\\Image --dry-run
"""
import argparse
import csv
import glob
import os
import sys

os.environ["OPENCV_IO_ENABLE_OPENEXR"] = "1"
import cv2  # noqa: E402
import numpy as np  # noqa: E402

P_LO, P_HI = 1.0, 99.0
LOG_NAME = "depth_normalize_log.csv"
LOG_FIELDS = ["file", "width", "height", "mask", "min", "max", "p_lo", "p_hi"]
WRITE_PARAMS = [
    cv2.IMWRITE_EXR_TYPE, cv2.IMWRITE_EXR_TYPE_FLOAT,          # 32-bit float wie das Original
    cv2.IMWRITE_EXR_COMPRESSION, cv2.IMWRITE_EXR_COMPRESSION_ZIP,  # ZIP16, von VL.OpenEXR unterstuetzt
]


REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
# Sichtbare Projektionsflaeche je Raum. Nur dort werden p_lo/p_hi bestimmt, damit der
# dunkle Layout-Rand (den DepthPro als "sehr nah" schaetzt) die Skala nicht verzerrt.
MASKS = {
    "GAS": os.path.join(REPO, "Assets", "Images", "Mask", "GAS.png"),
    "GAS_SIDES": os.path.join(REPO, "Assets", "Masks", "GAS_SIDES_EdgeMask.png"),
}
_mask_cache = {}


def region_mask(kind, shape):
    """Bool-Maske (True = sichtbar) in Groesse der Tiefenkarte, oder None."""
    key = (kind, shape)
    if key not in _mask_cache:
        m, path = None, MASKS.get(kind)
        if path and os.path.exists(path):
            img = cv2.imread(path, cv2.IMREAD_UNCHANGED)
            if img is not None:
                g = img if img.ndim == 2 else img[..., :3].max(axis=2)
                g = cv2.resize(g, (shape[1], shape[0]), interpolation=cv2.INTER_AREA)
                m = g > 127
                if m.mean() < 0.05:
                    m = None
        _mask_cache[key] = m
    return _mask_cache[key]


def normalize(depth, mask=None):
    lo, hi = np.percentile(depth[mask] if mask is not None else depth, [P_LO, P_HI])
    rng = hi - lo
    if not np.isfinite(rng) or rng < 1e-9:
        return np.full_like(depth, 0.5), lo, hi
    out = np.clip((hi - depth) / rng, 0.0, 1.0).astype(np.float32)
    return out, lo, hi


def process(path, dry_run):
    img = cv2.imread(path, cv2.IMREAD_UNCHANGED)
    if img is None:
        raise RuntimeError("konnte nicht gelesen werden")
    depth = (img[..., 0] if img.ndim == 3 else img).astype(np.float32)
    finite = np.isfinite(depth)
    if not finite.any():
        raise RuntimeError("keine gueltigen Tiefenwerte")
    far = float(depth[finite].max())
    depth = np.nan_to_num(depth, nan=far, posinf=far, neginf=float(depth[finite].min()))
    kind = os.path.basename(path)[:-len("_Depth.exr")]
    mask = region_mask(kind, depth.shape)
    norm, lo, hi = normalize(depth, mask)
    info = dict(file=path, width=depth.shape[1], height=depth.shape[0], mask=mask is not None,
                min=float(depth.min()), max=float(depth.max()), p_lo=float(lo), p_hi=float(hi))
    if dry_run:
        return info

    out = cv2.merge([norm, norm, norm])  # 3 identische Kanaele wie im Original
    tmp = path + ".tmp.exr"
    if not cv2.imwrite(tmp, out, WRITE_PARAMS):
        raise RuntimeError("Schreiben fehlgeschlagen")
    check = cv2.imread(tmp, cv2.IMREAD_UNCHANGED)
    if check is None or check.shape != out.shape or check.dtype != np.float32 \
            or not np.allclose(check[..., 0], norm, atol=1e-6):
        os.remove(tmp)
        raise RuntimeError("Kontrolle nach dem Schreiben fehlgeschlagen")
    os.replace(tmp, path)
    return info


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root", help="Asset-Bildordner, z.B. C:\\Asset-GAS-03\\Image")
    ap.add_argument("--dry-run", action="store_true", help="nur anzeigen, nichts schreiben")
    args = ap.parse_args()

    root = os.path.abspath(args.root)
    files = sorted(glob.glob(os.path.join(root, "*", "*_Depth.exr")))
    log_path = os.path.join(root, LOG_NAME)
    done = set()
    if os.path.exists(log_path):
        with open(log_path, newline="", encoding="utf-8") as f:
            done = {os.path.normcase(r["file"]) for r in csv.DictReader(f)}

    todo = [p for p in files if os.path.normcase(p) not in done]
    print(f"{len(files)} Tiefendateien gefunden, {len(files) - len(todo)} bereits normiert, {len(todo)} zu bearbeiten")

    new_log = not os.path.exists(log_path)
    errors = 0
    log = None if args.dry_run else open(log_path, "a", newline="", encoding="utf-8")
    try:
        writer = None
        if log:
            writer = csv.DictWriter(log, fieldnames=LOG_FIELDS)
            if new_log:
                writer.writeheader()
        for i, p in enumerate(todo, 1):
            try:
                info = process(p, args.dry_run)
                if writer:
                    writer.writerow(info)
                    log.flush()
                print(f"[{i}/{len(todo)}] ok  {os.path.relpath(p, root)}  "
                      f"(orig {info['min']:.3g}..{info['max']:.3g}, p1/p99 {info['p_lo']:.3g}/{info['p_hi']:.3g})")
            except Exception as e:  # weiter mit der naechsten Datei
                errors += 1
                print(f"[{i}/{len(todo)}] FEHLER {os.path.relpath(p, root)}: {e}", file=sys.stderr)
    finally:
        if log:
            log.close()
    print(f"fertig, {errors} Fehler")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
