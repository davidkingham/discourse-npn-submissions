"""NPN tag suggester.

A small HTTP service that looks at a photograph and suggests descriptive tags.
It runs next to Discourse on the forum's own server, so photographs never
leave it. No outside service is called at run time.

How it works: an open CLIP image model (ViT-B/32, ONNX, CPU) turns the
photograph into 512 numbers, and small classifiers trained on NPN's own tagged
critiques (weights.json) score each subject tag. Black and white is decided
from the pixels, not the model.

POST /suggest   body = image bytes  ->  {"tags": ["birds", "black-and-white"]}
GET  /health                        ->  {"ok": true}
"""

import io
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Lock

import numpy as np
from fastembed import ImageEmbedding
from PIL import Image

HERE = Path(__file__).parent
WEIGHTS = json.loads((HERE / "weights.json").read_text())
MAX_BYTES = int(os.environ.get("TAGGER_MAX_BYTES", 60 * 1024 * 1024))
# A subject tag is suggested at or above this score; at most two are.
SUBJECT_THRESHOLD = float(os.environ.get("TAGGER_SUBJECT_THRESHOLD", 0.65))
MAX_SUBJECTS = 2
# Intimate / grand are only added to a landscape when the model is sure.
SCALE_CONFIDENCE = float(os.environ.get("TAGGER_SCALE_CONFIDENCE", 0.8))
# Mean per-pixel spread between the colour channels (0-255) under which the
# photograph is black and white. Toned monochrome sits just above pure grey.
MONOCHROME_SPREAD = float(os.environ.get("TAGGER_MONOCHROME_SPREAD", 6))

Image.MAX_IMAGE_PIXELS = 200_000_000

_model = ImageEmbedding(
    WEIGHTS["model"], threads=int(os.environ.get("TAGGER_THREADS", 2))
)
_lock = Lock()


def _probability(entry, features):
    z = float(np.dot(np.asarray(entry["w"], dtype=np.float32), features)) + entry["b"]
    return 1.0 / (1.0 + np.exp(-z))


def is_monochrome(image):
    small = np.asarray(image.resize((64, 64))).astype(int)
    return float((small.max(axis=2) - small.min(axis=2)).mean()) < MONOCHROME_SPREAD


def suggest(data):
    image = Image.open(io.BytesIO(data))
    image.draft("RGB", (1024, 1024))  # cheap JPEG downscale while decoding
    image = image.convert("RGB")
    image.thumbnail((1024, 1024))

    with _lock:
        features = next(iter(_model.embed([image])))
    features = features / np.linalg.norm(features)

    scores = {
        tag: _probability(entry, features) for tag, entry in WEIGHTS["subjects"].items()
    }
    ranked = sorted(scores, key=scores.get, reverse=True)
    tags = [tag for tag in ranked if scores[tag] >= SUBJECT_THRESHOLD][:MAX_SUBJECTS]
    if not tags:
        tags = ranked[:1]

    if "landscape" in tags:
        intimate = _probability(WEIGHTS["intimate_vs_grand"], features)
        if intimate >= SCALE_CONFIDENCE:
            tags.append("intimate")
        elif intimate <= 1 - SCALE_CONFIDENCE:
            tags.append("grand")

    if is_monochrome(image):
        tags.append("black-and-white")

    return tags, {tag: round(float(score), 3) for tag, score in scores.items()}


class Handler(BaseHTTPRequestHandler):
    def _json(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self._json(200, {"ok": True})
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/suggest":
            return self._json(404, {"error": "not found"})
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > MAX_BYTES:
            return self._json(413, {"error": "image missing or too large"})
        try:
            tags, scores = suggest(self.rfile.read(length))
        except Exception as error:  # an unreadable image is the caller's problem
            return self._json(422, {"error": f"could not read image: {type(error).__name__}"})
        self._json(200, {"tags": tags, "scores": scores})

    def log_message(self, *args):  # no per-request log lines
        pass


if __name__ == "__main__":
    port = int(os.environ.get("TAGGER_PORT", 8765))
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
