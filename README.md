# JojoCode Image Generator

A Codex skill for generating raster images through configured JojoCode or ZenMux image APIs.

## Installation

Copy this folder into your Codex skills directory. Copy `config.example.json` to `config.json` and add your API key for the provider you use. `config.json` is ignored by Git.

The JojoCode provider is the default. Set `default_provider` to `zenmux` or pass `-Provider zenmux` when running the script to use ZenMux.

See [SKILL.md](SKILL.md) for the complete workflow and command options.
