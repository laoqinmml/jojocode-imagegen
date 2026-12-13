---
name: jojocode-imagegen
description: Generate raster images through the user's fixed image APIs (JojoCode, ZenMux). Use when the user asks to generate or create an image with JojoCode, the fixed image API, the configured third-party image API, or says "用固定接口生图" or "用 JojoCode 生图". Do not use for editing an existing image or when the user explicitly requests the built-in image generator.
---

# JojoCode Image Generator

Generate one new raster image through a configured provider. Credentials live in
`config.json` at the skill root; never print, echo, or re-paste a stored key.

## Providers

`config.json` holds one entry per provider and a `default_provider`. Switch with
`-Provider <name>`; omit it to use the default.

| Provider   | Base URL                    | Default model                 | Status |
| ---------- | --------------------------- | ----------------------------- | ------ |
| `jojocode` | `https://jojocode.com/v1`   | `gpt-image-2`                 | Working. Returns `b64_json`. |
| `zenmux`   | `https://zenmux.ai/api/v1`  | `openai/gpt-image-2.5-flare`  | Blocked on this machine: `zenmux.ai` resolves to Facebook IPs, so DNS is polluted. Needs a proxy/VPN. |

If `OPENAI_API_KEY` is set in the environment it overrides the stored key for the
selected provider — useful for a one-off key without editing `config.json`.

## Workflow

1. Treat the request as a new image generation. If the user wants to edit an
   existing image, use an image-editing workflow instead.
2. Turn the request into a concise production prompt covering subject, setting,
   style, composition, lighting, and constraints. Add only details that
   materially improve a generic request.
3. Choose a semantic, non-existing output path under the current project's
   `output/imagegen/`. Use a versioned filename when the desired file already
   exists.
4. Run `scripts/generate.ps1` with an absolute output path. Pass optional
   structured fields only when they help.
5. Inspect the generated image with the available image-viewing tool. Check
   subject count, anatomy, composition, style, text, watermark, and user
   constraints.
6. If one targeted correction is needed, generate a new version without
   overwriting the first result.
7. Display the final image and report its absolute path, prompt summary, and
   which provider/model was used.

## Command

```powershell
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\generate.ps1" `
  -Prompt "A charming kitten painted in traditional oils" `
  -Style "classical oil painting, visible brushwork" `
  -Constraints "one kitten only; no text; no watermark" `
  -Out "<absolute-project-path>\output\imagegen\oil-kitten.png"
```

Defaults are the provider's configured model, `1024x1024`, and medium quality.
Use `-Quality high` only when the final asset needs extra detail. Use `-DryRun`
to validate the request and show the resolved provider, endpoint, and key source
without spending a call.

Useful switches:

- `-Provider jojocode|zenmux` — pick a provider explicitly.
- `-Model <id>` — override the provider's default model. Models starting with
  `gpt-image-` go through the bundled Codex image CLI; any other id (such as a
  vendor-prefixed relay model) is posted straight to the provider, which is what
  lets non-OpenAI model names work.
- `-Size 1152x2048` — `gpt-image-2` accepts any `WIDTHxHEIGHT` where both edges
  are multiples of 16, the long:short ratio is at most 3:1, and total pixels sit
  between 655,360 and 8,294,400. `1152x2048` is exactly 9:16.

## Security

- Read authentication from `config.json`, or from `OPENAI_API_KEY` when set.
- The script passes the selected provider's `base_url` to the bundled CLI and
  never falls back to the public OpenAI endpoint.
- Never print, persist to chat, or echo a stored key. Report only whether a key
  is configured and where it came from.
- Do not overwrite an existing image unless the user explicitly requests
  replacement.
