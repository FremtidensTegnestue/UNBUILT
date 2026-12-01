"""Measure reference-box recall on the pinned Open Images validation subset (CPU Core ML)."""
import argparse
import ast
import csv
import math
from collections import Counter
from pathlib import Path

import coremltools as ct
from PIL import Image, ImageOps

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("package", type=Path)
parser.add_argument("images", type=Path, help="directory with the original validation <image_id>.jpg files")
parser.add_argument("--baseline", action="store_true", help="evaluate the original eight-class decoder")
args = parser.parse_args()
model = ct.models.MLModel(str(args.package), compute_units=ct.ComputeUnit.CPU_ONLY)
labels = ast.literal_eval(model.user_defined_metadata["names"])
with Path(__file__).with_name("open-images-validation.csv").open(newline="") as file:
    references = list(csv.DictReader(file))


def predictions(image_id):
    with Image.open(args.images / (image_id + ".jpg")) as file:
        image = ImageOps.exif_transpose(file).convert("RGB")
    scale = 640 / max(image.size)
    width, height = (math.floor(v * scale + 0.5) for v in image.size)
    left, top = (640 - width) // 2, (640 - height) // 2
    canvas = Image.new("RGB", (640, 640), (114, 114, 114))
    canvas.paste(image.resize((width, height), Image.Resampling.BILINEAR), (left, top))
    arrays = model.predict({"image": canvas}).values()
    rows = next(a[0] for a in arrays if a.shape == (1, 300, 38))
    seen = set()
    boxes = []
    for row in rows:
        x1, y1, x2, y2, score, label = map(float, row[:6])
        proposal = x1, y1, x2, y2
        if not (0.45 <= score <= 1 and x1 < x2 and y1 < y2 and all(map(math.isfinite, proposal))):
            continue
        if not args.baseline and proposal in seen:
            continue
        seen.add(proposal)
        box = (max(0, (x1 - left) / width), max(0, (y1 - top) / height),
               min(1, (x2 - left) / width), min(1, (y2 - top) / height))
        if box[0] < box[2] and box[1] < box[3]:
            boxes.append((labels[int(label)], box))
    return boxes


def iou(a, b):
    area = max(0, min(a[2], b[2]) - max(a[0], b[0])) * max(0, min(a[3], b[3]) - max(a[1], b[1]))
    union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - area
    return area / union


by_image = {r["image_id"]: None for r in references}
hits, counts = Counter(), Counter()
mismatches = []
for r in references:
    image_id, label = r["image_id"], r["model_label"]
    if by_image[image_id] is None:
        by_image[image_id] = predictions(image_id)
    target = tuple(float(r[k]) for k in ("xmin", "ymin", "xmax", "ymax"))
    hit = any(label == found and iou(box, target) >= 0.50 for found, box in by_image[image_id])
    counts[label] += 1
    hits[label] += int(hit)
    if hit != bool(int(r["old8_hit" if args.baseline else "new84_hit"])):
        mismatches.append((image_id, label, hit))
for label in sorted(counts):
    print(f"{label}: {hits[label]}/{counts[label]}")
print(f"{sum(hits.values())}/{len(references)} references in {len(by_image)} photos.")
if mismatches:
    raise SystemExit(f"Results differing from the pinned run: {mismatches}")
