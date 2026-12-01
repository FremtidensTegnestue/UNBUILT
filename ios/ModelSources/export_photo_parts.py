"""Export the YOLOv8m Open Images photo detector in a directory with the official checkpoint."""
import csv
import hashlib
import json
from pathlib import Path

import coremltools as ct
from ultralytics import YOLO

catalogue = Path(__file__).resolve().parents[1] / "UNBUILT/Models/BuildingParts.tsv"
with catalogue.open(encoding="utf-8", newline="") as file:
    names = {row["id"] for row in csv.DictReader(file, delimiter="\t")}

# These synonyms have the same meaning in the two catalogues. All other mappings are exact.
aliases = {
    "stairs": "staircase", "couch": "sofa", "window blind": "window blinds", "tap": "faucet",
    "power plugs and sockets": "electrical outlet", "cabinetry": "cabinet", "cupboard": "cabinet",
}
model = YOLO("yolov8m-oiv7.pt")
labels = {}
for index, original in model.names.items():
    label = aliases.get(original.lower(), original.lower())
    if label in names:
        labels[index] = label

package = model.export(format="coreml", imgsz=640, quantize=16, nms=True, conf=0.40, iou=0.45, device="cpu")
compiled = ct.models.MLModel(str(package), skip_model_load=True)
compiled.user_defined_metadata["unbuilt.catalogue.sha256"] = hashlib.sha256(catalogue.read_bytes()).hexdigest()
compiled.user_defined_metadata["unbuilt.revision"] = "yolov8m-oiv7/1"
compiled.user_defined_metadata["unbuilt.labels"] = json.dumps(labels, sort_keys=True)
compiled.save("PhotoParts.mlpackage")
