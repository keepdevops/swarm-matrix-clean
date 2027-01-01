# swarm-matrix-clean (matrix-safe)

Air-gapped, multi-engine inference scaffolding for local LLMs. One Python control plane drives six interchangeable backends; swapping engines is a config-only change.

**Source code is private.** This repository is the public install face: GitHub Releases, `install.sh`, and the [product site](https://keepdevops.github.io/swarm-matrix-clean/).

## Site

https://keepdevops.github.io/swarm-matrix-clean/

## Install

```bash
curl -fsSL https://keepdevops.github.io/swarm-matrix-clean/install.sh | bash
```

Or from a clone of this repository:

```bash
./install.sh
./install.sh --dry-run
./install.sh --version 0.1.0
./install.sh --uninstall
```

The installer downloads `swarm-matrix-clean-<version>.tar.gz` plus `SHA256SUMS` from `keepdevops/swarm-matrix-clean` Releases, verifies the checksum, unpacks into `~/.swarm-matrix-clean/<version>/`, creates a Python venv, installs core `requirements.txt`, points `~/.swarm-matrix-clean/current` at that version, and links launchers under `~/.local/bin`.

See [INSTALL.md](INSTALL.md) for platform steps.

## System requirements

From the project build and CI setup:

| Requirement | Notes |
|-------------|--------|
| **Python 3.10+** | CI covers 3.10, 3.11, and 3.12 on **Ubuntu** and **macOS** |
| **Core pip packages** | httpx, pydantic, fastapi, uvicorn |
| **Models on disk** | Set `MATRIX_SAFE_MODELS_DIR` (default documented path: `/Users/Shared/llama/models`). No auto-download |
| **Optional engines** | `llama-cpp-python`, `mlx-lm` (Apple Silicon), `vllm` / `exllamav2` (CUDA/ROCm), `transformers`+`torch` |
| **llama_cpp_binary** | Needs a built `llama-server` (`MATRIX_SAFE_LLAMA_SERVER` or per-agent path) |
| **Optional UI** | Node/npm for the Vite frontend path used by `matrix-safe-launch` |
| **Docker** | Optional image using `llama_cpp_python` CPU; mount models at `/models` |

**Scripted installer platforms:** Linux and macOS. Windows is not documented or supported by the installer.

## Quick start (after install)

```bash
export MATRIX_SAFE_MODELS_DIR=/path/to/models
matrix-safe --list-backends
matrix-safe -a config/agents/developer.json --prompt "// fast inverse square root\n"
matrix-safe-launch   # FastAPI + Vite UI helpers from the release
```

## Releases

https://github.com/keepdevops/swarm-matrix-clean/releases

## License

Apache License 2.0. See [LICENSE](LICENSE).
