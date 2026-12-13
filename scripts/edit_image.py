#!/usr/bin/env python
"""Generate an image from a text prompt plus one or more reference images.

This is the reference-image companion to ``generate.ps1``. It posts to
``{base_url}/images/edits`` on the provider configured in the skill's
``config.json`` and writes whichever shape the provider returns (``b64_json``
or ``url``) to disk.

Usage:
    python edit_image.py --prompt "<prompt>" --out <path> --image <ref> [--image <ref> ...]

Credentials resolution mirrors ``generate.ps1``: ``OPENAI_API_KEY`` (or
``JOJOCODE_API_KEY``) overrides the key stored in ``config.json``. Never print,
echo, or log the key.
"""

import argparse
import base64
import json
import os
import sys
from pathlib import Path

import requests

SKILL_ROOT = Path(__file__).resolve().parent.parent
CONFIG_PATH = Path(os.environ.get("JOJOCODE_CONFIG", SKILL_ROOT / "config.json"))


def fail(message, code=1):
    print(f"[edit_image] error: {message}", file=sys.stderr)
    raise SystemExit(code)


def load_config():
    if not CONFIG_PATH.exists():
        fail(f"no config.json at {CONFIG_PATH}")
    try:
        return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        fail(f"{CONFIG_PATH} is not valid JSON: {exc}")


def resolve(config, provider_name):
    providers = config.get("providers") or {}
    name = provider_name or config.get("default_provider") or "jojocode"
    provider = providers.get(name)
    if provider is None:
        fail(f"unknown provider {name!r}; configured: {', '.join(providers) or '(none)'}")
    key = (
        os.environ.get("JOJOCODE_API_KEY")
        or os.environ.get("OPENAI_API_KEY")
        or provider.get("api_key")
        or ""
    ).strip()
    if not key:
        fail(f"no API key for provider {name!r}")
    base = (provider.get("base_url") or "").rstrip("/")
    if not base:
        fail(f"provider {name!r} has no base_url")
    return name, base, key, provider.get("model") or "gpt-image-2"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--prompt", required=True)
    ap.add_argument("--image", action="append", required=True, help="reference image; repeatable")
    ap.add_argument("--out", required=True)
    ap.add_argument("--size", default="1024x1024")
    ap.add_argument("--quality", default=None)
    ap.add_argument("--model", default=None)
    ap.add_argument("--provider", default=None)
    ap.add_argument("--timeout", type=float, default=600.0)
    args = ap.parse_args()

    name, base, key, model = resolve(load_config(), args.provider)
    model = args.model or model

    files = []
    handles = []
    for path in args.image:
        p = Path(path)
        if not p.exists():
            fail(f"reference image not found: {p}")
        handle = p.open("rb")
        handles.append(handle)
        files.append(("image" if len(args.image) == 1 else "image[]",
                      (p.name, handle, "image/png")))

    data = {"model": model, "prompt": args.prompt, "n": "1", "size": args.size}
    if args.quality:
        data["quality"] = args.quality

    endpoint = f"{base}/images/edits"
    print(f"[edit_image] POST {endpoint} model={model} size={args.size} "
          f"refs={len(args.image)}", file=sys.stderr)
    try:
        response = requests.post(
            endpoint,
            headers={"Authorization": f"Bearer {key}"},
            data=data,
            files=files,
            timeout=args.timeout,
        )
    finally:
        for handle in handles:
            handle.close()

    if response.status_code != 200:
        fail(f"HTTP {response.status_code} from {endpoint}: {response.text[:600]}")
    try:
        payload = response.json()
    except ValueError:
        fail(f"non-JSON response: {response.text[:400]}")

    items = payload.get("data") or []
    if not items:
        fail(f"no image data in response: {json.dumps(payload)[:400]}")
    item = items[0]

    if item.get("b64_json"):
        blob = base64.b64decode(item["b64_json"])
    elif item.get("url"):
        download = requests.get(item["url"], timeout=args.timeout)
        if download.status_code != 200:
            fail(f"could not download {item['url']} (HTTP {download.status_code})")
        blob = download.content
    else:
        fail(f"response item had neither b64_json nor url: {list(item)}")

    out = Path(args.out).resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(blob)
    print(f"[edit_image] saved: {out} ({len(blob) / 1024:.1f} KB)", file=sys.stderr)
    if payload.get("usage"):
        print(f"[edit_image] usage: {json.dumps(payload['usage'])}", file=sys.stderr)
    print(json.dumps({"provider": name, "model": model, "size": args.size,
                      "saved": str(out)}, indent=2))


if __name__ == "__main__":
    main()
