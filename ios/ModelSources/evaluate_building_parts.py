"""Measure reference-box recall and false positive boxes on verified absent image/label pairs (CPU Core ML)."""
import argparse
import ast
import csv
import json
import math
from collections import Counter
from pathlib import Path

import coremltools as ct
from PIL import Image, ImageOps

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("package", type=Path)
parser.add_argument("images", type=Path, help="directory with the original validation <image_id>.jpg files")
detector = parser.add_mutually_exclusive_group()
detector.add_argument("--baseline", action="store_true", help="evaluate the original eight-class decoder")
detector.add_argument("--supplement", type=Path, help="include the YOLOv8m Open Images detections used in the viewfinder and on saved photos")
parser.add_argument("--references", type=Path, default=Path(__file__).with_name("open-images-validation.csv"),
                    help="pinned reference boxes, optionally including human-verified absent image/label pairs")
args = parser.parse_args()
model = ct.models.MLModel(str(args.package), compute_units=ct.ComputeUnit.CPU_ONLY)
labels = ast.literal_eval(model.user_defined_metadata["names"])
supplement = ct.models.MLModel(str(args.supplement), compute_units=ct.ComputeUnit.CPU_ONLY) if args.supplement else None
mapped_labels = json.loads(supplement.user_defined_metadata["unbuilt.labels"]) if supplement else {}
with args.references.open(newline="") as file:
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
    if supplement is None:
        return boxes

    output = supplement.predict({"image": canvas, "confidenceThreshold": 0.40, "iouThreshold": 0.45})
    additional = []
    for scores, xywh in zip(output["confidence"], output["coordinates"]):
        winner = int(scores.argmax())
        score, label = float(scores[winner]), mapped_labels.get(str(winner))
        if not (label and 0.40 <= score <= 1):
            continue
        x, y, w, h = (float(value) * 640 for value in xywh)
        box = (max(0, (x - w / 2 - left) / width), max(0, (y - h / 2 - top) / height),
               min(1, (x + w / 2 - left) / width), min(1, (y + h / 2 - top) / height))
        if box[0] < box[2] and box[1] < box[3]:
            additional.append((score, label, box))
    for _, label, box in sorted(additional, key=lambda item: -item[0]):
        if not any(overlaps_proposal(label, box, found, existing) for found, existing in boxes):
            boxes.append((label, box))
    return boxes


def area(box):
    return (box[2] - box[0]) * (box[3] - box[1])


def intersection(a, b):
    return max(0, min(a[2], b[2]) - max(a[0], b[0])) * max(0, min(a[3], b[3]) - max(a[1], b[1]))


def iou(a, b):
    common = intersection(a, b)
    return common / (area(a) + area(b) - common)


def overlaps_proposal(label, box, other_label, other_box):
    overlap = iou(box, other_box)
    if label != other_label:
        return overlap >= (0.60 if {label, other_label} == {"table", "desk"} else 0.75)
    if overlap >= 0.45:
        return True
    small, large = sorted((box, other_box), key=area)
    if intersection(small, large) / area(small) < 0.90:
        return False
    if label in {"door handle", "light switch", "electrical outlet"}:
        return area(small) / area(large) >= 0.25
    if label == "chair":
        widths = (box[2] - box[0], other_box[2] - other_box[0])
        return min(widths) / max(widths) >= 0.80 and abs(box[1] - other_box[1]) <= 0.25 * (small[3] - small[1])
    return False


by_image = {r["image_id"]: None for r in references}
hits, counts = Counter(), Counter()
negatives, false_pairs, false_boxes = Counter(), Counter(), Counter()
mismatches = []
for r in references:
    image_id, label = r["image_id"], r["model_label"]
    if by_image[image_id] is None:
        by_image[image_id] = predictions(image_id)
    if r.get("reference") == "absent":
        n = sum(found == label for found, _ in by_image[image_id])
        negatives[label] += 1
        false_boxes[label] += n
        false_pairs[label] += int(n > 0)
        continue
    if r.get("reference", "present") != "present":
        raise ValueError(f"Unknown reference type in {r}")
    target = tuple(float(r[k]) for k in ("xmin", "ymin", "xmax", "ymax"))
    hit = any(label == found and iou(box, target) >= 0.50 for found, box in by_image[image_id])
    counts[label] += 1
    hits[label] += int(hit)
    expected = r.get("old8_hit" if args.baseline else "photo_hit" if supplement else "new84_hit")
    if expected is not None and hit != bool(int(expected)):
        mismatches.append((image_id, label, hit))
for label in sorted(counts.keys() | negatives.keys()):
    print(f"{label}: found {hits[label]}/{counts[label]}; false boxes {false_boxes[label]} "
          f"on {false_pairs[label]}/{negatives[label]} absent image/label pairs")
print(f"{sum(hits.values())}/{sum(counts.values())} reference boxes in {len(by_image)} photos.")
print(f"{sum(len(boxes) for boxes in by_image.values())} total suggestions.")
if negatives:
    print(f"{sum(false_boxes.values())} false boxes on {sum(false_pairs.values())}/{sum(negatives.values())} verified absent pairs.")
if mismatches:
    raise SystemExit(f"Results differing from the pinned run: {mismatches}")
