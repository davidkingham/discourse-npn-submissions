# NPN tag suggester

A small service that looks at a photograph and suggests descriptive tags for
the submission forms. It runs in its own container next to Discourse on the
forum's server. Photographs never leave the server and no outside service is
called at run time.

## How it works

- An open CLIP image model (ViT-B/32, ONNX, CPU only) turns the photograph into
  512 numbers.
- Small classifiers trained on NPN's own tagged critiques (`weights.json`)
  score each subject tag: landscape, plant-life, birds, wildlife, abstract,
  macro-close-up, astro, non-nature. Up to two are suggested.
- `intimate` / `grand` are added to a landscape only when the model is sure.
- `black-and-white` is decided from the pixels, not the model.

The plugin then drops anything that isn't an existing descriptive tag, so a
renamed or removed tag is never suggested.

Tested December 2026 on 400 Editors' Picks it had not seen: it found 87% of
their tags, and about 3 photographs in 100 got a clearly wrong first pick.

Needs about 600 MB of RAM and well under a second of CPU per photograph.

## Install on the forum server

```bash
git clone --depth 1 https://github.com/davidkingham/discourse-npn-submissions /opt/npn-tagger
docker build -t npn-tagger /opt/npn-tagger/tagger
docker run -d --name npn-tagger --restart unless-stopped \
  --memory 1g --cpus 1 \
  -p 172.17.0.1:8765:8765 \
  npn-tagger
```

`172.17.0.1` is the Docker bridge address, so the service is reachable from
the Discourse container but not from the internet. Check it from inside the
Discourse container:

```bash
docker exec web_only curl -s http://172.17.0.1:8765/health
```

If that hangs, the firewall is blocking the bridge; allow just that port from
the Docker network:

```bash
ufw allow from 172.17.0.0/16 to 172.17.0.1 port 8765 proto tcp
```

Then in Discourse admin set `npn_submissions_tag_suggester_url` to
`http://172.17.0.1:8765` and turn on
`npn_submissions_ai_tag_suggestions_enabled`.

## Update

```bash
git -C /opt/npn-tagger pull
docker build -t npn-tagger /opt/npn-tagger/tagger
docker rm -f npn-tagger   # then the docker run command above
```

## Remove

Turn the setting off, then `docker rm -f npn-tagger && docker rmi npn-tagger`.
Discourse is unaffected: with the service gone the form shows no suggestions.

## API

- `POST /suggest` with the image bytes as the body returns
  `{"tags": ["birds", "black-and-white"], "scores": {...}}`.
- `GET /health` returns `{"ok": true}`.

## Retraining

`weights.json` holds logistic-regression weights over the CLIP image
features, one set per subject tag, trained on about 4,100 Image Critiques
photographs and their tags. To retrain, embed tagged photographs with the same
model (`fastembed`, `Qdrant/clip-ViT-B-32-vision`, features L2-normalised),
fit one balanced logistic regression per tag, and write the coefficients and
intercepts in the same shape.
