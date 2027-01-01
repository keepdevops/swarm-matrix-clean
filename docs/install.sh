#!/usr/bin/env bash
# swarm-matrix-clean (matrix-safe) public installer: fetches release packages only.
# Packaging contract:
#   asset  swarm-matrix-clean-<version>.tar.gz   tag  v<version>
#   SHA256SUMS line: <sha256>  swarm-matrix-clean-<version>.tar.gz
#   tarball top-level: swarm-matrix-clean-<version>/
#   unpack --strip-components=1 into ~/.swarm-matrix-clean/<version>/
#   current  ~/.swarm-matrix-clean/current -> that version
#   PATH     ~/.local/bin/matrix-safe* launchers
set -euo pipefail

INSTALLER_VERSION="0.1.0"
PRODUCT_NAME="swarm-matrix-clean"
RELEASE_ASSET_PREFIX="swarm-matrix-clean"
CHECKSUMS_FILE="SHA256SUMS"
DEFAULT_REPO="keepdevops/swarm-matrix-clean"
REPO="${SWARM_MATRIX_CLEAN_REPO:-${DEFAULT_REPO}}"
INSTALL_ROOT="${SWARM_MATRIX_CLEAN_HOME:-${HOME}/.swarm-matrix-clean}"
BIN_DIR="${SWARM_MATRIX_CLEAN_BIN:-${HOME}/.local/bin}"
GITHUB_API="${GITHUB_API:-https://api.github.com}"
GITHUB_HOST="${GITHUB_HOST:-https://github.com}"
PYTHON_MIN_MAJOR=3
PYTHON_MIN_MINOR=10

DRY_RUN=0
DO_UNINSTALL=0
SKIP_VENV=0
SHOW_VERSION=0
REQUESTED_VERSION=""

usage() {
  cat <<EOF
${PRODUCT_NAME} installer ${INSTALLER_VERSION}

Usage: $(basename "$0") [options]

Options:
  --version [X.Y.Z]   Print installer version, or install release X.Y.Z
  --skip-venv         Unpack only; do not create .venv or pip install
  --uninstall         Remove installed versions, current, and launchers
  --dry-run           Print actions without changing the system
  -h, --help          Show this help

Environment:
  SWARM_MATRIX_CLEAN_REPO   GitHub owner/repo (default: ${DEFAULT_REPO})
  SWARM_MATRIX_CLEAN_HOME   Install root (default: ~/.swarm-matrix-clean)
  SWARM_MATRIX_CLEAN_BIN    Symlink directory (default: ~/.local/bin)
EOF
}

info() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --skip-venv) SKIP_VENV=1; shift ;;
    --uninstall) DO_UNINSTALL=1; shift ;;
    --version|-V)
      if [[ $# -ge 2 && "$2" != -* ]]; then
        REQUESTED_VERSION="$2"; shift 2
      else
        SHOW_VERSION=1; shift
      fi
      ;;
    --version=*) REQUESTED_VERSION="${1#--version=}"; shift ;;
    *) die "unknown option: $1 (try --help)" ;;
  esac
done

if [[ "$SHOW_VERSION" -eq 1 ]]; then
  printf '%s-installer %s\n' "$PRODUCT_NAME" "$INSTALLER_VERSION"
  exit 0
fi

normalize_version() {
  local v="$1"
  printf '%s' "${v#v}"
}

uninstall() {
  info "Uninstalling ${PRODUCT_NAME}"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    info "[dry-run] would remove launchers under ${BIN_DIR} and ${INSTALL_ROOT}"
    return 0
  fi
  rm -f \
    "${BIN_DIR}/matrix-safe" \
    "${BIN_DIR}/matrix-safe-server" \
    "${BIN_DIR}/matrix-safe-check" \
    "${BIN_DIR}/matrix-safe-launch" \
    "${BIN_DIR}/matrix-safe-shutdown"
  rm -rf "${INSTALL_ROOT}"
  info "Removed launchers and ${INSTALL_ROOT}"
}

if [[ "$DO_UNINSTALL" -eq 1 ]]; then
  uninstall
  exit 0
fi

detect_python() {
  local candidate ver major minor
  for candidate in python3.12 python3.11 python3.10 python3; do
    if command -v "$candidate" >/dev/null 2>&1; then
      ver="$("$candidate" -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null || true)"
      major="${ver%%.*}"
      minor="${ver#*.}"
      if [[ -n "$ver" && "$major" -gt "$PYTHON_MIN_MAJOR" ]] || \
         [[ -n "$ver" && "$major" -eq "$PYTHON_MIN_MAJOR" && "$minor" -ge "$PYTHON_MIN_MINOR" ]]; then
        printf '%s' "$candidate"
        return 0
      fi
    fi
  done
  return 1
}

resolve_latest_version() {
  local api_url tag
  api_url="${GITHUB_API}/repos/${REPO}/releases/latest"
  tag="$(curl -fsSL "$api_url" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
  [[ -n "$tag" ]] || die "Could not resolve latest release for ${REPO}. Publish a release tagged v<version> first."
  normalize_version "$tag"
}

download_url_candidates() {
  local version="$1" tag="$2" name="$3"
  printf '%s/%s/releases/download/%s/%s\n' "$GITHUB_HOST" "$REPO" "$tag" "$name"
  printf '%s/%s/releases/download/v%s/%s\n' "$GITHUB_HOST" "$REPO" "$version" "$name"
  printf '%s/%s/releases/download/%s/%s\n' "$GITHUB_HOST" "$REPO" "$version" "$name"
}

fetch_to() {
  local dest="$1"
  shift
  local url
  for url in "$@"; do
    if curl -fsSL "$url" -o "$dest"; then
      return 0
    fi
  done
  return 1
}

verify_checksum() {
  local archive_path="$1" sums_path="$2" archive_name="$3"
  local expected actual
  expected="$(awk -v f="$archive_name" '$2 == f { print $1; exit }' "$sums_path")"
  [[ -n "$expected" ]] || die "No SHA256 entry for ${archive_name} in ${CHECKSUMS_FILE}."
  if command -v sha256sum >/dev/null 2>&1; then
    actual="$(sha256sum "$archive_path" | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    actual="$(shasum -a 256 "$archive_path" | awk '{print $1}')"
  else
    die "Need sha256sum or shasum to verify the download."
  fi
  [[ "$actual" == "$expected" ]] || die "Checksum mismatch for ${archive_name}."
}

unpack_archive() {
  local archive_path="$1" dest_dir="$2"
  local stage entries top
  stage="$(mktemp -d)"
  tar -xzf "$archive_path" -C "$stage"
  # shellcheck disable=SC2012
  entries="$(ls -A "$stage" | wc -l | tr -d ' ')"
  top=""
  if [[ "$entries" -eq 1 ]]; then
    top="$(ls -A "$stage")"
  fi
  mkdir -p "$dest_dir"
  if [[ "$entries" -eq 1 && -n "$top" && -d "${stage}/${top}" ]]; then
    tar -xzf "$archive_path" -C "$dest_dir" --strip-components=1
  else
    tar -xzf "$archive_path" -C "$dest_dir"
  fi
  rm -rf "$stage"
}

setup_venv() {
  local dest_dir="$1" py="$2"
  if [[ "$SKIP_VENV" -eq 1 ]]; then
    warn "Skipping venv (--skip-venv). Install deps from ${dest_dir}/requirements.txt yourself."
    return 0
  fi
  if ! "$py" -c 'import venv, ensurepip' >/dev/null 2>&1; then
    die "Python venv/ensurepip missing. On Debian/Ubuntu: sudo apt-get install -y python3-venv"
  fi
  info "Creating venv with ${py}"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    info "[dry-run] would create ${dest_dir}/.venv and pip install -r requirements.txt"
    return 0
  fi
  if ! "$py" -m venv "${dest_dir}/.venv"; then
    die "Failed to create virtualenv. On Debian/Ubuntu: sudo apt-get install -y python3-venv"
  fi
  "${dest_dir}/.venv/bin/pip" install --upgrade pip
  "${dest_dir}/.venv/bin/pip" install -r "${dest_dir}/requirements.txt"
}

write_python_launcher() {
  local name="$1"
  local rel="$2"
  local dest="${BIN_DIR}/${name}"
  cat > "${dest}" <<EOF
#!/usr/bin/env bash
set -euo pipefail
ROOT="\${SWARM_MATRIX_CLEAN_CURRENT:-${INSTALL_ROOT}/current}"
PY="\${ROOT}/.venv/bin/python"
if [[ ! -x "\$PY" ]]; then
  PY="\${PYTHON:-python3}"
fi
export PYTHONPATH="\${ROOT}\${PYTHONPATH:+:\${PYTHONPATH}}"
exec "\$PY" "\${ROOT}/${rel}" "\$@"
EOF
  chmod 755 "${dest}"
}

write_module_launcher() {
  local name="$1"
  local module="$2"
  local dest="${BIN_DIR}/${name}"
  cat > "${dest}" <<EOF
#!/usr/bin/env bash
set -euo pipefail
ROOT="\${SWARM_MATRIX_CLEAN_CURRENT:-${INSTALL_ROOT}/current}"
PY="\${ROOT}/.venv/bin/python"
if [[ ! -x "\$PY" ]]; then
  PY="\${PYTHON:-python3}"
fi
export PYTHONPATH="\${ROOT}\${PYTHONPATH:+:\${PYTHONPATH}}"
cd "\$ROOT"
exec "\$PY" -m ${module} "\$@"
EOF
  chmod 755 "${dest}"
}

write_script_launcher() {
  local name="$1"
  local rel="$2"
  local dest="${BIN_DIR}/${name}"
  cat > "${dest}" <<EOF
#!/usr/bin/env bash
set -euo pipefail
ROOT="\${SWARM_MATRIX_CLEAN_CURRENT:-${INSTALL_ROOT}/current}"
export PYTHONPATH="\${ROOT}\${PYTHONPATH:+:\${PYTHONPATH}}"
export PYTHON="\${ROOT}/.venv/bin/python"
if [[ ! -x "\$PYTHON" ]]; then
  PYTHON="\${PYTHON_FALLBACK:-\${PYTHON:-python3}}"
fi
cd "\$ROOT"
exec "\${ROOT}/${rel}" "\$@"
EOF
  chmod 755 "${dest}"
}

link_launchers() {
  local dest_dir="$1"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    info "[dry-run] would write matrix-safe* launchers into ${BIN_DIR}"
    return 0
  fi
  mkdir -p "$BIN_DIR"
  [[ -f "${dest_dir}/run_agent.py" ]] || die "Entry missing: ${dest_dir}/run_agent.py"
  write_python_launcher "matrix-safe" "run_agent.py"
  write_module_launcher "matrix-safe-server" "server"
  write_script_launcher "matrix-safe-check" "scripts/matrix-1-check.sh"
  write_script_launcher "matrix-safe-launch" "scripts/matrix-2-launch.sh"
  write_script_launcher "matrix-safe-shutdown" "scripts/matrix-3-shutdown.sh"
  info "Linked launchers in ${BIN_DIR}"
}

main() {
  need_cmd curl
  need_cmd tar

  local os_name
  os_name="$(uname -s | tr '[:upper:]' '[:lower:]')"
  case "$os_name" in
    linux|darwin) ;;
    *) die "Unsupported OS: $(uname -s). Supported: Linux and macOS." ;;
  esac

  local version tag archive_name sums_name tmp dest_dir py
  if [[ -n "$REQUESTED_VERSION" ]]; then
    version="$(normalize_version "$REQUESTED_VERSION")"
  else
    info "Resolving latest release for ${REPO}"
    version="$(resolve_latest_version)"
  fi
  tag="v${version}"
  archive_name="${RELEASE_ASSET_PREFIX}-${version}.tar.gz"
  sums_name="${CHECKSUMS_FILE}"
  dest_dir="${INSTALL_ROOT}/${version}"

  py="$(detect_python)" || die "Python ${PYTHON_MIN_MAJOR}.${PYTHON_MIN_MINOR}+ required."

  if [[ "$DRY_RUN" -eq 1 ]]; then
    info "[dry-run] would download ${archive_name} and ${sums_name} from ${REPO} @ ${tag}"
    info "[dry-run] would verify SHA256 and unpack to ${dest_dir}"
    setup_venv "$dest_dir" "$py"
    link_launchers "$dest_dir"
    info "[dry-run] done"
    exit 0
  fi

  tmp="$(mktemp -d)"
  # Use a global so the EXIT trap still sees the path under `set -u`.
  SMC_INSTALL_TMP="$tmp"
  trap 'rm -rf "${SMC_INSTALL_TMP:-}"' EXIT

  info "Downloading ${archive_name}"
  # shellcheck disable=SC2046
  fetch_to "${tmp}/${archive_name}" $(download_url_candidates "$version" "$tag" "$archive_name") || \
    die "Failed to download ${archive_name} from ${REPO} release ${tag}."
  # shellcheck disable=SC2046
  fetch_to "${tmp}/${sums_name}" $(download_url_candidates "$version" "$tag" "$sums_name") || \
    die "Failed to download ${sums_name} from ${REPO} release ${tag}."

  info "Verifying checksum"
  verify_checksum "${tmp}/${archive_name}" "${tmp}/${sums_name}" "$archive_name"

  info "Installing into ${dest_dir}"
  rm -rf "$dest_dir"
  unpack_archive "${tmp}/${archive_name}" "$dest_dir"
  setup_venv "$dest_dir" "$py"

  mkdir -p "$INSTALL_ROOT"
  ln -sfn "$dest_dir" "${INSTALL_ROOT}/current"
  link_launchers "$dest_dir"

  info "Installed ${PRODUCT_NAME} ${version}"
  printf 'Run: matrix-safe --list-backends\n'
  if [[ ":${PATH}:" != *":${BIN_DIR}:"* ]]; then
    warn "${BIN_DIR} is not on PATH. Add it, then re-open your shell."
  fi
}

main "$@"
