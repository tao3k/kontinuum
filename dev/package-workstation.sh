#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#
# Relocatable Single-Bundle Multi-Agent Workstation Packager (`dev/package-workstation.sh`).
#
# Implements Priority 4 (Stage III) of `composable-continuation-program-and-plan-ir.org`:
#   - Packages `kontinuum-serve`, `kontinuum-metal-eval-worker`, `libkontinuum_substrate`,
#     and all non-system runtime shared libraries (`libgerbil`, `libgambit`, etc.) into a
#     self-contained relocatable bundle (`dist/kontinuum-workstation-<os>-<arch>/`).
#   - Rewrites Mach-O `LC_RPATH` & `LC_LOAD_DYLIB` paths to `@executable_path/../lib` and
#     `@rpath/<basename>`, ad-hoc signs all Mach-O binaries on macOS arm64, and fails
#     closed if ANY hardcoded build-host path (`/tmp/`, `/Users/`, `/opt/homebrew/`,
#     `/nix/store/`) remains in `otool -L` / `otool -l`.
#   - Bundles ergonomic `bin/kontinuum` workstation CLI and a cryptographic
#     `MANIFEST.sha256` (zero Python/Node runtime required; callers connect via
#     standard OpenAI HTTP/SSE clients, Claude Code, OpenCode, or Weaver).

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OS_NAME="$(uname -s | tr '[:upper:]' '[:lower:]')"
ARCH_NAME="$(uname -m)"
OUT_BASE="${1:-${ROOT_DIR}/dist}"
BUNDLE_NAME="kontinuum-workstation-${OS_NAME}-${ARCH_NAME}"
BUNDLE_DIR="${OUT_BASE}/${BUNDLE_NAME}"
TARBALL="${OUT_BASE}/${BUNDLE_NAME}.tar.gz"

SERVE_BIN="${ROOT_DIR}/.gerbil/bin/kontinuum-serve"
RUNTIME_DIR="${ROOT_DIR}/.gerbil/runtime"

if [ ! -x "${SERVE_BIN}" ]; then
  echo "ERROR: ${SERVE_BIN} not found. Run 'just build-serve' first." >&2
  exit 1
fi

rm -rf "${BUNDLE_DIR}" "${TARBALL}"
mkdir -p "${BUNDLE_DIR}/bin" "${BUNDLE_DIR}/libexec" "${BUNDLE_DIR}/lib"

cp "${SERVE_BIN}" "${BUNDLE_DIR}/libexec/kontinuum-serve"
chmod 0755 "${BUNDLE_DIR}/libexec/kontinuum-serve"

if [ -x "${RUNTIME_DIR}/kontinuum-metal-eval-worker" ]; then
  cp "${RUNTIME_DIR}/kontinuum-metal-eval-worker" "${BUNDLE_DIR}/libexec/kontinuum-metal-eval-worker"
  chmod 0755 "${BUNDLE_DIR}/libexec/kontinuum-metal-eval-worker"
fi

if [ "${OS_NAME}" = "darwin" ]; then
  # Resolve all non-system dylibs recursively using otool -L + LC_RPATH
  python3 - "${BUNDLE_DIR}" "${SERVE_BIN}" "${RUNTIME_DIR}" << 'PY'
import os, shutil, subprocess, sys

bundle_dir, orig_serve, runtime_dir = sys.argv[1], sys.argv[2], sys.argv[3]
libexec_dir = os.path.join(bundle_dir, "libexec")
lib_dir = os.path.join(bundle_dir, "lib")

def run(cmd):
    return subprocess.check_output(cmd, text=True)

def get_rpaths(path):
    out = run(["otool", "-l", path])
    rpaths = []
    lines = out.splitlines()
    for i, ln in enumerate(lines):
        if "cmd LC_RPATH" in ln:
            for j in range(i + 1, min(i + 5, len(lines))):
                s = lines[j].strip()
                if s.startswith("path "):
                    rpaths.append(s.split("path ", 1)[1].split(" (offset")[0].strip())
                    break
    return rpaths

def get_deps(path):
    out = run(["otool", "-L", path])
    deps = []
    for ln in out.splitlines()[1:]:
        dep = ln.strip().split(" (", 1)[0].strip()
        if dep:
            deps.append(dep)
    return deps

def is_system(dep):
    return dep.startswith("/usr/lib/") or dep.startswith("/System/Library/")

def resolve_dep(dep, owner_orig_path, search_rpaths):
    if dep.startswith("@rpath/"):
        rel = dep[len("@rpath/"):]
        for rp in search_rpaths:
            if rp.startswith("@loader_path"):
                rp_exp = rp.replace("@loader_path", os.path.dirname(owner_orig_path))
            elif rp.startswith("@executable_path"):
                rp_exp = rp.replace("@executable_path", os.path.dirname(orig_serve))
            else:
                rp_exp = rp
            cand = os.path.join(rp_exp, rel)
            if os.path.exists(cand):
                return os.path.realpath(cand)
        cand_rt = os.path.join(runtime_dir, rel)
        if os.path.exists(cand_rt):
            return os.path.realpath(cand_rt)
        raise RuntimeError(f"Unable to resolve {dep} from rpaths={search_rpaths}")
    if dep.startswith("@loader_path/"):
        cand = os.path.join(os.path.dirname(owner_orig_path), dep[len("@loader_path/"):])
        return os.path.realpath(cand)
    if os.path.exists(dep):
        return os.path.realpath(dep)
    raise RuntimeError(f"Missing dylib dependency: {dep}")

global_rpaths = list(dict.fromkeys(get_rpaths(orig_serve) + [runtime_dir]))
orig_to_bundled = {}
queue = []

for name in sorted(os.listdir(libexec_dir)):
    bpath = os.path.join(libexec_dir, name)
    orig = orig_serve if name == "kontinuum-serve" else os.path.join(runtime_dir, name)
    queue.append((bpath, orig))

copied_libs = {}
while queue:
    cur_bundled, cur_orig = queue.pop(0)
    rpaths = list(dict.fromkeys(get_rpaths(cur_orig) + global_rpaths))
    for dep in get_deps(cur_orig):
        if is_system(dep):
            continue
        real_src = resolve_dep(dep, cur_orig, rpaths)
        base = os.path.basename(real_src)
        # Skip self-id entries on dylibs
        if os.path.basename(cur_bundled) == base and os.path.dirname(cur_bundled) == lib_dir:
            continue
        dst = os.path.join(lib_dir, base)
        if base not in copied_libs:
            shutil.copy2(real_src, dst)
            os.chmod(dst, 0o755)
            copied_libs[base] = real_src
            queue.append((dst, real_src))

# Rewrite all load commands & RPATHs cleanly
all_targets = [
    os.path.join(libexec_dir, n) for n in sorted(os.listdir(libexec_dir))
] + [
    os.path.join(lib_dir, n) for n in sorted(os.listdir(lib_dir))
]

for tpath in all_targets:
    is_lib = os.path.dirname(tpath) == lib_dir
    base = os.path.basename(tpath)
    if is_lib:
        subprocess.check_call(["install_name_tool", "-id", f"@rpath/{base}", tpath])
    for rp in get_rpaths(tpath):
        subprocess.check_call(["install_name_tool", "-delete_rpath", rp, tpath])
    new_rp = "@loader_path" if is_lib else "@executable_path/../lib"
    subprocess.check_call(["install_name_tool", "-add_rpath", new_rp, tpath])
    for dep in get_deps(tpath):
        if is_system(dep):
            continue
        dep_base = os.path.basename(dep)
        if is_lib and dep_base == base and dep == f"@rpath/{base}":
            continue
        if dep != f"@rpath/{dep_base}":
            subprocess.check_call(["install_name_tool", "-change", dep, f"@rpath/{dep_base}", tpath])
    subprocess.check_call(["codesign", "--force", "--sign", "-", tpath],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

# Fail-closed relocation audit: ZERO build-host paths allowed!
forbidden = ("/tmp/", "/private/tmp/", "/Users/", "/opt/homebrew/", "/nix/store/")
for tpath in all_targets:
    for dep in get_deps(tpath):
        if not is_system(dep):
            for bad in forbidden:
                if bad in dep:
                    raise RuntimeError(f"Relocation audit FAILED on {tpath}: forbidden dep {dep}")
    for rp in get_rpaths(tpath):
        for bad in forbidden:
            if bad in rp:
                raise RuntimeError(f"Relocation audit FAILED on {tpath}: forbidden rpath {rp}")

print(f"MACOS_RELOCATION_OK binaries={len(all_targets)} bundled_dylibs={len(copied_libs)}")
PY
else
  # Linux ELF staging (`$ORIGIN/../lib`)
  cp "${RUNTIME_DIR}/libkontinuum_substrate.so" "${BUNDLE_DIR}/lib/" 2>/dev/null || true
  if command -v patchelf >/dev/null 2>&1; then
    patchelf --set-rpath '$ORIGIN/../lib' "${BUNDLE_DIR}/libexec/kontinuum-serve"
  fi
fi

# Create ergonomic zero-Scheme workstation CLI wrapper `bin/kontinuum`
cat << 'CLI_EOF' > "${BUNDLE_DIR}/bin/kontinuum"
#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SERVE="${ROOT}/libexec/kontinuum-serve"
WORKER="${ROOT}/libexec/kontinuum-metal-eval-worker"

usage() {
  cat << 'HELP'
Kontinuum Multi-Agent Workstation CLI (Zero-Python / Zero-Scheme Relocatable Bundle)

Usage:
  kontinuum serve --model <path> [options]
  kontinuum doctor

Serve options:
  --model <path>          Path to GGUF file or Safetensors model directory (required)
  --port <port>           HTTP listen port (default: 8080)
  --backend <name>        auto | metal | cpu | cuda (default: auto)
  --dtype <name>          auto/q4_0/f16/ptq1_0/... (default: auto or ptq1_0 with --27b-low-ram)
  --27b-low-ram           Preset for 27B PTQ1_0 in <7 GiB unified RAM (q2t-mmap + q8_0 decoupled SSM + 2048 MB cap)
  --stage-msl             Enable Scheme homoiconic MSL staging & isolated 0-ULP Metal PSO promotion
  --audit-0ulp            Strict 0-ULP batch-invariant custody mode (default)
  --fast                  Opt-in FastCommodity throughput mode
  --max-mem-mb <mb>       Fail-closed anonymous physical footprint cap in MB (default: 0 / 2048 with --27b-low-ram)
  --cartridge-dir <dir>   Enable Tier-3 SHA-256 Disk KV-Cartridge store directory
  --providers <so1:so2>   Load Layer-4 dynamic shared-library provider plugins (fail-closed)
  --workers <n>           Gambit True-SMP OS worker threads (default: 4)
  --max-heap <size>       Gambit heap limit (default: 2G)
HELP
}

if [ $# -lt 1 ]; then
  usage
  exit 1
fi

CMD="$1"
shift

case "${CMD}" in
  doctor)
    echo "=== Kontinuum Workstation Doctor ==="
    echo "Bundle root : ${ROOT}"
    echo "Serve bin   : ${SERVE}"
    if [ -f "${ROOT}/MANIFEST.sha256" ]; then
      (cd "${ROOT}" && shasum -a 256 -c MANIFEST.sha256 >/dev/null)
      echo "SHA-256     : OK"
    fi
    if [ "$(uname -s)" = "Darwin" ]; then
      BAD=$(otool -L "${SERVE}" "${ROOT}/lib/"*.dylib 2>/dev/null | grep -E "^[[:space:]]" | grep -E "/tmp/|/Users/|/opt/homebrew/|/nix/store/" || true)
      if [ -n "${BAD}" ]; then
        echo "Relocation  : FAIL (${BAD})" >&2
        exit 1
      fi
      echo "Relocation  : OK (100% @executable_path / @rpath self-contained)"
    fi
    echo "WORKSTATION_DOCTOR_OK"
    exit 0
    ;;
  serve)
    MODEL=""
    PORT="${KONTINUUM_PORT:-8080}"
    BACKEND="${KONTINUUM_BACKEND:-auto}"
    DTYPE="${KONTINUUM_DTYPE:-q4_0}"
    LINEAR_MODE="${KONTINUUM_LINEAR_MODE:-audit}"
    STAGE_MSL="${KONTINUUM_STAGE_MSL:-0}"
    MAX_MEM_MB="${KONTINUUM_MAX_MEM_MB:-0}"
    WEIGHT_MEM="${KONTINUUM_WEIGHT_MEM:-auto}"
    SSM_STATE="${KONTINUUM_SSM_STATE:-auto}"
    SSM_DECOUPLED="${KONTINUUM_SSM_DECOUPLED:-auto}"
    CARTRIDGE_DIR="${KONTINUUM_KV_DISK_DIR:-}"
    PROVIDERS="${KONTINUUM_PROVIDER_PLUGINS:-}"
    WORKERS="4"
    MAX_HEAP="2G"

    while [ $# -gt 0 ]; do
      case "$1" in
        --model)         MODEL="$2"; shift 2 ;;
        --port)          PORT="$2"; shift 2 ;;
        --backend)       BACKEND="$2"; shift 2 ;;
        --dtype)         DTYPE="$2"; shift 2 ;;
        --27b-low-ram)
          DTYPE="ptq1_0"
          WEIGHT_MEM="q2t-mmap"
          SSM_STATE="q8_0"
          SSM_DECOUPLED="1"
          MAX_MEM_MB="2048"
          LINEAR_MODE="fast"
          shift ;;
        --stage-msl)     STAGE_MSL="1"; shift ;;
        --audit-0ulp)    LINEAR_MODE="audit"; shift ;;
        --fast)          LINEAR_MODE="fast"; shift ;;
        --max-mem-mb)    MAX_MEM_MB="$2"; shift 2 ;;
        --cartridge-dir) CARTRIDGE_DIR="$2"; shift 2 ;;
        --providers)     PROVIDERS="$2"; shift 2 ;;
        --workers)       WORKERS="$2"; shift 2 ;;
        --max-heap)      MAX_HEAP="$2"; shift 2 ;;
        -h|--help)       usage; exit 0 ;;
        *)               echo "Unknown option: $1" >&2; usage; exit 2 ;;
      esac
    done

    if [ -z "${MODEL}" ]; then
      echo "ERROR: --model <path> is required" >&2
      exit 2
    fi

    export KONTINUUM_MODEL_DIR="${MODEL}"
    export KONTINUUM_PORT="${PORT}"
    export KONTINUUM_BACKEND="${BACKEND}"
    export KONTINUUM_DTYPE="${DTYPE}"
    export KONTINUUM_LINEAR_MODE="${LINEAR_MODE}"
    export KONTINUUM_STAGE_MSL="${STAGE_MSL}"
    export KONTINUUM_MAX_MEM_MB="${MAX_MEM_MB}"
    export KONTINUUM_WEIGHT_MEM="${WEIGHT_MEM}"
    export KONTINUUM_SSM_STATE="${SSM_STATE}"
    export KONTINUUM_SSM_DECOUPLED="${SSM_DECOUPLED}"
    export KONTINUUM_NATIVE_RUNTIME_DIR="${ROOT}/libexec"
    if [ -x "${WORKER}" ]; then
      export KONTINUUM_METAL_EVAL_WORKER="${WORKER}"
    fi
    if [ -n "${CARTRIDGE_DIR}" ]; then
      export KONTINUUM_KV_DISK_DIR="${CARTRIDGE_DIR}"
    fi
    if [ -n "${PROVIDERS}" ]; then
      export KONTINUUM_PROVIDER_PLUGINS="${PROVIDERS}"
    fi
    exec "${SERVE}" "-:p${WORKERS},max-heap=${MAX_HEAP}"
    ;;
  -h|--help)
    usage
    exit 0
    ;;
  *)
    echo "Unknown subcommand: ${CMD}" >&2
    usage
    exit 2
    ;;
esac
CLI_EOF
chmod 0755 "${BUNDLE_DIR}/bin/kontinuum"

# Emit cryptographic SHA-256 manifest of all packaged executables & libraries
(
  cd "${BUNDLE_DIR}"
  find bin libexec lib -type f | sort | xargs shasum -a 256 > MANIFEST.sha256
)

# Emit compressed distributable archive
tar -C "${OUT_BASE}" -czf "${TARBALL}" "${BUNDLE_NAME}"
echo "WORKSTATION_PACKAGE_OK dir=${BUNDLE_DIR} tarball=${TARBALL}"
