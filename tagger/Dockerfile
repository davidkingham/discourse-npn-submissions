# NPN tag suggester: see README.md in this folder.
FROM python:3.13-slim

ENV PIP_NO_CACHE_DIR=1 \
    PYTHONUNBUFFERED=1 \
    FASTEMBED_CACHE_PATH=/opt/models \
    HF_HUB_DISABLE_XET=1

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt

# Bake the CLIP image model into the image, so the running container never
# needs the network.
COPY weights.json .
RUN python -c "import json; from fastembed import ImageEmbedding; ImageEmbedding(json.load(open('weights.json'))['model'])"
ENV HF_HUB_OFFLINE=1

COPY server.py .
RUN useradd --system tagger && chown -R tagger /opt/models
USER tagger

EXPOSE 8765
HEALTHCHECK --interval=60s --timeout=5s --start-period=30s \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8765/health', timeout=4)"
CMD ["python", "server.py"]
