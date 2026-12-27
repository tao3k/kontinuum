#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
#
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

mkdir -p "$HOME/.local/bin" "$HOME/.local/share"

# 1. Prepare ~/.bashrc for non-interactive shells and persist tool exports idempotently.
if [ -f "$HOME/.bashrc" ]; then
  sed -i '/case \$- in/,/esac/d' "$HOME/.bashrc" 2>/dev/null || true
  sed -i 's/if \[ -n "\$force_color_prompt" \]; then/if [ -n "${force_color_prompt:-}" ]; then/' "$HOME/.bashrc" 2>/dev/null || true
  grep -qxF 'if [ -z "${PS1+x}" ]; then export PS1=""; fi' "$HOME/.bashrc" 2>/dev/null || \
    sed -i '1i if [ -z "${PS1+x}" ]; then export PS1=""; fi' "$HOME/.bashrc" 2>/dev/null || true
fi

touch "$HOME/.bashrc"
grep -qxF 'export PATH="$HOME/.local/bin:$HOME/.elan/bin:$PATH"' "$HOME/.bashrc" || \
  echo 'export PATH="$HOME/.local/bin:$HOME/.elan/bin:$PATH"' >> "$HOME/.bashrc"
grep -qxF 'export KONTINUUM_MAX_HEAP="${KONTINUUM_MAX_HEAP:-4G}"' "$HOME/.bashrc" || \
  echo 'export KONTINUUM_MAX_HEAP="${KONTINUUM_MAX_HEAP:-4G}"' >> "$HOME/.bashrc"
grep -qxF 'if [ -z "${GERBIL_PREFIX:-}" ] && [ -f "$HOME/.local/share/gerbil-v0.19/activate" ]; then export GAMBOPT="${GAMBOPT:-max-heap=4G,debug=q}"; source "$HOME/.local/share/gerbil-v0.19/activate"; fi' "$HOME/.bashrc" || \
  echo 'if [ -z "${GERBIL_PREFIX:-}" ] && [ -f "$HOME/.local/share/gerbil-v0.19/activate" ]; then export GAMBOPT="${GAMBOPT:-max-heap=4G,debug=q}"; source "$HOME/.local/share/gerbil-v0.19/activate"; fi' >> "$HOME/.bashrc"

export PATH="$HOME/.local/bin:$HOME/.elan/bin:$PATH"
export KONTINUUM_MAX_HEAP="${KONTINUUM_MAX_HEAP:-4G}"

# 2. Install system native build & runtime dependencies on Debian/Ubuntu Linux.
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"

if [ "$OS_NAME" = "Linux" ] && command -v apt-get >/dev/null 2>&1; then
  APT_PKGS=(
    build-essential ca-certificates curl git jq
    libsqlite3-dev libssl-dev openjdk-17-jre-headless
    openssl pkg-config protobuf-compiler sqlite3 zlib1g-dev
  )
  if ! dpkg -s "${APT_PKGS[@]}" >/dev/null 2>&1; then
    sudo DEBIAN_FRONTEND=noninteractive apt-get update -y
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${APT_PKGS[@]}"
  fi
fi

# 3. Install pinned `just` recipe runner (1.56.0) if missing.
if ! command -v just >/dev/null 2>&1; then
  JUST_VER="1.56.0"
  case "${OS_NAME}-${ARCH_NAME}" in
    Linux-x86_64)   JUST_TARGET="x86_64-unknown-linux-musl" ;;
    Linux-aarch64)  JUST_TARGET="aarch64-unknown-linux-musl" ;;
    Darwin-arm64)   JUST_TARGET="aarch64-apple-darwin" ;;
    Darwin-x86_64)  JUST_TARGET="x86_64-apple-darwin" ;;
    *) echo "Unsupported platform for prebuilt just: ${OS_NAME}-${ARCH_NAME}" >&2; exit 1 ;;
  esac
  curl -sSfL --retry 3 --retry-all-errors \
    "https://github.com/casey/just/releases/download/${JUST_VER}/just-${JUST_VER}-${JUST_TARGET}.tar.gz" \
    | tar -xz -C "$HOME/.local/bin" just
  chmod +x "$HOME/.local/bin/just"
fi

# 4. Install SHA-256 verified portable Gerbil v0.19 toolchain if missing.
GERBIL_INSTALL_ROOT="$HOME/.local/share/gerbil-v0.19"
if ! command -v gerbil >/dev/null 2>&1 && [ ! -f "$GERBIL_INSTALL_ROOT/activate" ]; then
  GERBIL_REV="2591dcd9b7c6d2c4e9dd8611a17c5b1a5d82bbdb"
  case "${OS_NAME}-${ARCH_NAME}" in
    Linux-x86_64)
      GERBIL_TAG="gerbil-v0.19-${GERBIL_REV}-linux-x86_64-portable-full-single-host-unlimited-patchf5cedd8168cb"
      GERBIL_SHA="9844ba362fdf6f1c5e8a4411e462a466d52dee0d541f8e84f61091cec0e5e740"
      ;;
    Darwin-arm64)
      GERBIL_TAG="gerbil-v0.19-${GERBIL_REV}-darwin-aarch64-gcc16-arm64-aot-tools-single-host-unlimited-patchf5cedd8168cb"
      GERBIL_SHA="8d9c88434aed6301eaebb719bf52472f05c2368eafc630e8a9f1d67cc9895a21"
      ;;
    *)
      echo "Unsupported platform for prebuilt Gerbil v0.19 archive: ${OS_NAME}-${ARCH_NAME}" >&2
      exit 1
      ;;
  esac
  TMP_DL="$(mktemp -d)"
  trap 'rm -rf "$TMP_DL"' EXIT
  curl -sSfL --retry 3 --retry-all-errors \
    -o "$TMP_DL/gerbil.tar.gz" \
    "https://github.com/tao3k/gerbil-bazel/releases/download/${GERBIL_TAG}/${GERBIL_TAG}.tar.gz"
  if command -v sha256sum >/dev/null 2>&1; then
    echo "${GERBIL_SHA}  $TMP_DL/gerbil.tar.gz" | sha256sum -c -
  else
    echo "${GERBIL_SHA}  $TMP_DL/gerbil.tar.gz" | shasum -a 256 -c -
  fi
  mkdir -p "$GERBIL_INSTALL_ROOT"
  tar -xzf "$TMP_DL/gerbil.tar.gz" -C "$GERBIL_INSTALL_ROOT" --strip-components=1
  rm -rf "$TMP_DL"
  trap - EXIT
fi

if [ -z "${GERBIL_PREFIX:-}" ] && [ -f "$GERBIL_INSTALL_ROOT/activate" ]; then
  export GAMBOPT="${GAMBOPT:-max-heap=4G,debug=q}"
  # shellcheck disable=SC1091
  source "$GERBIL_INSTALL_ROOT/activate"
fi

# 5. Install Quint 0.33.0 + Rust evaluator v0.7.0 and Lean 4.36.0 for formal verification.
if command -v npm >/dev/null 2>&1; then
  if [ "$(quint --version 2>/dev/null || true)" != "0.33.0" ]; then
    npm install -g @informalsystems/quint@0.33.0 --no-audit --no-fund
  fi
  QUINT_EVAL_DIR="${QUINT_HOME:-$HOME/.quint}/rust-evaluator-v0.7.0"
  if [ ! -x "$QUINT_EVAL_DIR/quint_evaluator" ]; then
    case "${OS_NAME}-${ARCH_NAME}" in
      Linux-x86_64)   QEVAL_ASSET="quint_evaluator-x86_64-unknown-linux-gnu.tar.gz" ;;
      Linux-aarch64)  QEVAL_ASSET="quint_evaluator-aarch64-unknown-linux-gnu.tar.gz" ;;
      Darwin-arm64)   QEVAL_ASSET="quint_evaluator-aarch64-apple-darwin.tar.gz" ;;
      Darwin-x86_64)  QEVAL_ASSET="quint_evaluator-x86_64-apple-darwin.tar.gz" ;;
      *)              QEVAL_ASSET="" ;;
    esac
    if [ -n "$QEVAL_ASSET" ]; then
      mkdir -p "$QUINT_EVAL_DIR"
      curl -sSfL --retry 3 --retry-all-errors \
        "https://github.com/quint-co/quint/releases/download/evaluator%2Fv0.7.0/${QEVAL_ASSET}" \
        | tar -xz -C "$QUINT_EVAL_DIR"
      chmod +x "$QUINT_EVAL_DIR/quint_evaluator"
    fi
  fi
fi

if ! lean --version 2>/dev/null | grep -q "4.36.0"; then
  if [ ! -x "$HOME/.elan/bin/elan" ]; then
    curl -sSfL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh \
      | sh -s -- -y --default-toolchain leanprover/lean4:v4.36.0
  else
    "$HOME/.elan/bin/elan" toolchain install leanprover/lean4:v4.36.0
    "$HOME/.elan/bin/elan" default leanprover/lean4:v4.36.0
  fi
fi

# 6. Install pinned Gerbil dependencies in .gerbil and build Kontinuum substrate & mounts.
GERBIL_LOCAL="$REPO_ROOT/.gerbil"
mkdir -p "$HOME/.gerbil/pkg" "$GERBIL_LOCAL"
if ! gerbil pkg dir 2>/dev/null | grep -q "git.cons.io/mighty-gerbils/gerbil-directory"; then
  gerbil pkg dir --add git.cons.io/mighty-gerbils/gerbil-directory >/dev/null 2>&1 || true
fi

if [ ! -f "$GERBIL_LOCAL/pkg/github.com/tao3k/agentic-ai-lab.tag" ] || \
   ! GERBIL_PATH="$GERBIL_LOCAL" GERBIL_LOADPATH="$GERBIL_LOCAL/lib:$REPO_ROOT" \
     gxi -:max-heap=4G,debug=q -e '(import :clan/poo/object :tao3k/yuanxu/module-system/selection/init-syntax :gerbil-parser/language-support/grammar :gerbil-ascent/program/api)' >/dev/null 2>&1; then
  GERBIL_PATH="$GERBIL_LOCAL" GERBIL_LOADPATH="$GERBIL_LOCAL/lib:$REPO_ROOT" \
    gxi -:max-heap=4G,debug=q -e '
      (import (only-in :gerbil/tools/gxpkg pkg-install pkg-update pkg-root-dir with-pkg-build-env)
              (only-in :std/misc/process run-process/batch))
      (def (ensure-source! dep)
        (let* ((parts (string-split dep #\@))
               (pkg (car parts))
               (rev (and (pair? (cdr parts)) (cadr parts)))
               (dir (path-expand pkg (pkg-root-dir))))
          (unless (file-exists? dir)
            (create-directory* (path-directory dir))
            (run-process/batch (list "git" "clone" "--no-checkout" (string-append "https://" pkg ".git") dir)))
          (when rev
            (run-process/batch (list "git" "fetch" "--no-tags" "origin" rev) directory: dir))
          (pkg-update dep)
          dir))
      (def (read-deps dir)
        (pgetq depend: (call-with-input-file (path-expand "gerbil.pkg" dir) read) (quote ())))
      (def (orgize-rust-dep dir)
        (call-with-input-file (path-expand "Cargo.lock" dir)
          (lambda (port)
            (let lp ()
              (let ((line (read-line port)))
                (cond
                  ((eof-object? line) #f)
                  ((string-prefix? "source = \"git+https://github.com/tao3k/gerbil-scheme-rust?" line)
                   (let* ((src (cadr (string-split line #\")))
                          (rev (cadr (string-split src #\#))))
                     (string-append "github.com/tao3k/gerbil-scheme-rust@" rev)))
                  (else (lp))))))))
      (def seen (make-hash-table))
      (def (ensure-tree! dep compile?)
        (unless (hash-get seen dep)
          (hash-put! seen dep #t)
          (let ((dir (ensure-source! dep)))
            (for-each
              (lambda (sub)
                (if (string-prefix? "github.com/tao3k/orgize@" sub)
                  (let* ((odir (ensure-source! sub))
                         (rdep (orgize-rust-dep odir)))
                    (for-each (lambda (od) (ensure-tree! od #t)) (read-deps odir))
                    (when rdep (ensure-tree! rdep #t)))
                  (ensure-tree! sub #t)))
              (read-deps dir))
            (when compile?
              (pkg-install dep)))))
      (with-pkg-build-env
        (for-each (lambda (dep) (ensure-tree! dep #f)) (read-deps ".")))'
fi

if [ "$OS_NAME" = "Darwin" ]; then
  SUBSTRATE_LIB="$GERBIL_LOCAL/runtime/libkontinuum_substrate.dylib"
else
  SUBSTRATE_LIB="$GERBIL_LOCAL/runtime/libkontinuum_substrate.so"
fi

if [ ! -f "$SUBSTRATE_LIB" ] || [ ! -d "$GERBIL_LOCAL/lib/tao3k/kontinuum" ]; then
  just build
fi
