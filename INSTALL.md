# Install matrix-safe (swarm-matrix-clean)

One-command public installer. Application source stays private.

## One command

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash
```

Allow sudo without a prompt:

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash -s -- --yes
```

## What it automates

1. Detects OS/arch: Linux x86_64, Linux arm64, macOS arm64 (macOS x86_64 is detected and refused for llama-server)
2. Installs Python 3.10-3.12 with venv if missing (apt/dnf on Linux, Homebrew on macOS), asking once before sudo unless `--yes`
3. Downloads `swarm-matrix-clean-<version>.tar.gz` + `SHA256SUMS` from this repo's Releases
4. Creates a venv and installs core `requirements.txt`
5. On Apple Silicon, installs `mlx-lm` into that venv
6. Installs a prebuilt `llama-server` from `ggml-org/llama.cpp` into `~/.swarm-matrix-clean/bin/`
7. Creates `~/.swarm-matrix-clean/models/` and downloads a small default GGUF (skip with `--no-models`)
8. Writes `~/.swarm-matrix-clean/env` so launchers set `MATRIX_SAFE_MODELS_DIR` and `MATRIX_SAFE_LLAMA_SERVER` with no manual exports
9. Installs launchers in `~/.local/bin` and runs health checks (`matrix-safe --list-backends`, server start/stop)

The installer is idempotent: re-running skips work that is already done.

## Flags

```bash
./install.sh --yes
./install.sh --no-models
./install.sh --version 0.2.0
./install.sh --uninstall
./install.sh --help
```

## After install

```bash
matrix-safe --list-backends
matrix-safe -a config/agents/default.json --prompt "hello\n"
matrix-safe-server
```

## Still manual

- Providing larger or custom models (drop GGUF files into `~/.swarm-matrix-clean/models`)
- Optional CUDA/ROCm engines (`vllm`, `exllamav2`) and `transformers`/`torch`
- Node/npm if you use `matrix-safe-launch` for the Vite UI
- macOS Intel llama-server (not published by ggml-org for that arch)
- Windows (unsupported)

## Uninstall

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash -s -- --uninstall
```
