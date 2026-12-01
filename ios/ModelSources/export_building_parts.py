"""Export the fixed-vocabulary YOLOE detector in a directory with verified upstream weights."""
import csv
import hashlib
from pathlib import Path

import coremltools as ct
from ultralytics import YOLOE

catalogue = Path(__file__).resolve().parents[1] / "UNBUILT/Models/BuildingParts.tsv"
with catalogue.open(encoding="utf-8", newline="") as file:
    rows = list(csv.DictReader(file, delimiter="\t"))
for key in ("id", "name"):
    values = [row[key] for row in rows]
    if any(not value or value != value.strip() for value in values) or len(set(values)) != len(rows):
        raise ValueError(f"Missing, padded or duplicate {key} in {catalogue}")

model = YOLOE("yoloe-26s-seg.pt")
model.set_classes([row["id"] for row in rows])
package = model.export(format="coreml", imgsz=640, nms=False, device="cpu")
compiled = ct.models.MLModel(str(package), skip_model_load=True)
compiled.user_defined_metadata["unbuilt.catalogue.sha256"] = hashlib.sha256(catalogue.read_bytes()).hexdigest()
compiled.user_defined_metadata["unbuilt.revision"] = "yoloe-26s-seg/2"
compiled.save("BuildingParts.mlpackage")
