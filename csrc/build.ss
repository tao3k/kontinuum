;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Thin C/Metal hardware sidecar FFI build flags (`csrc/ffi*.ss`).
(import (only-in :std/source this-source-path))

(export ffi-sidecar-spec attach-ffi-sidecar-flags native-runtime-dir)

(def %root (path-normalize (this-source-path this-source-path "..")))

;; Resolve native sidecar dir from standard `(gerbil-path)` / `GERBIL_LOADPATH` (no hardcoded `.gerbil/runtime`).
(def (native-runtime-dir)
  (let* ((gp    (gerbil-path))
         (safe-norm (lambda (p) (if (file-exists? p) (path-normalize p) p)))
         (cands (cons (path-expand "runtime" gp)
                      (cons (safe-norm (path-expand "../runtime" gp))
                            (map (lambda (d) (safe-norm (path-expand "../runtime" d)))
                                 (filter (lambda (d) (fx> (string-length d) 0))
                                         (string-split (getenv "GERBIL_LOADPATH" "") #\:)))))))
    (or (find file-exists? cands) (car cands))))

(def %darwin-cc (cond-expand (darwin " -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-tree-loop-distribute-patterns -Wno-disabled-optimization") (else "")))
(def %darwin-ld (cond-expand (darwin "-Wl,-no_compact_unwind") (else "")))
(def (%cc-opt) (let ((v (getenv "KONTINUUM_CC_OPT" "-O2"))) (if (fx> (string-length v) 0) (string-append v " ") "")))
(def (%cc) (string-append (%cc-opt) "-I" (path-expand "csrc/include" %root) " -D___SINGLE_HOST_LIMIT=512" %darwin-cc))
(def (%ld) (string-append "-L" (native-runtime-dir) " -lkontinuum_substrate" (if (fx> (string-length %darwin-ld) 0) (string-append " " %darwin-ld) "")))

;; Optional interconnect flags injected by the host build environment (`dev/just/build.just`);
;; keep OS/Nix SDK resolution strictly outside Scheme build scripts.
(def (%env-opt name)
  (let ((v (getenv name "")))
    (if (fx> (string-length v) 0) (string-append " " v) "")))

(def (%ffi-row m)
  (if (string=? m "csrc/ffi-interconnect")
    `(gxc: ,m "-cc-options" ,(string-append (%cc) (%env-opt "KONTINUUM_INTERCONNECT_CC"))
              "-ld-options" ,(string-append (%ld) (%env-opt "KONTINUUM_INTERCONNECT_LD")))
    `(gxc: ,m "-cc-options" ,(%cc) "-ld-options" ,(%ld))))

(def (ffi-sidecar-spec)
  (let* ((raw  (filter (lambda (f) (and (string-prefix? "ffi" f) (string-suffix? ".ss" f)))
                       (directory-files (path-expand "csrc" %root))))
         (mods (list-sort string<? (map (lambda (f) (string-append "csrc/" (path-strip-extension f))) raw)))
         (mid  (filter (lambda (m) (not (member m '("csrc/ffi-syntax" "csrc/ffi")))) mods)))
    (append
      (map (lambda (m) (%scheme-row m '()))
           '("compiler/abi/c/tree"
             "compiler/abi/c/audit"
             "compiler/abi/c-ast"
             "compiler/abi/gvm-c-inline"
             "compiler/abi/spec-tables"))
      (map %ffi-row (append (if (member "csrc/ffi-syntax" mods) '("csrc/ffi-syntax") '())
                            mid
                            (if (member "csrc/ffi" mods) '("csrc/ffi") '()))))))

;; Match `%exe-cc-opts` (`-I<repo>/csrc/include -D___SINGLE_HOST_LIMIT=512 ...`) so
;; native `:std/make` `resolve-exe-shared-stage` reuses `.bundle-obj/*.o` during
;; `just build-serve` without recompiling pure Scheme modules. Omit redundant
;; `-ld-options -Wl,-no_compact_unwind` on pure Scheme modules (`csrc/ffi*` already
;; contributes `-Wl,-no_compact_unwind` once to `libgerbil-bundle.o1`).
(def (%scheme-row m extra)
  (if (and (pair? extra) (pair? (car extra)) (keyword? (caar extra)))
    `(gxc: ,m ,(car extra) "-cc-options" ,(%cc) ,@(cdr extra))
    `(gxc: ,m "-cc-options" ,(%cc) ,@extra)))

;; Only `csrc/ffi*` sidecar entries get `-lkontinuum_substrate`; pure Scheme caps GCC single-host
;; blocks (`-D___SINGLE_HOST_LIMIT=512`) without C sidecar linkage; `exe:` passes through unchanged.
(def (attach-ffi-sidecar-flags raw include-exe?)
  (filter-map (lambda (e)
                (cond
                 ((and (pair? e) (eq? (car e) 'exe:)) (and include-exe? e))
                 ((and (pair? e) (memq (car e) '(gxc gxc:)) (string-prefix? "csrc/ffi" (cadr e)))
                  (%ffi-row (cadr e)))
                 ((and (pair? e) (memq (car e) '(gxc gxc:)) (pair? (cdr e)) (string? (cadr e)))
                  (%scheme-row (cadr e) (cddr e)))
                 ((string? e)
                  (%scheme-row e '()))
                 (else e)))
              raw))
