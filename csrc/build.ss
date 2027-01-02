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

(def %darwin-cc (cond-expand (darwin " -fno-asynchronous-unwind-tables -fno-unwind-tables -fno-tree-loop-distribute-patterns -Wno-disabled-optimization") (else " -Wno-disabled-optimization")))
(def %darwin-ld (cond-expand (darwin "-Wl,-no_compact_unwind") (else "")))
(def (%std-flag name)
  (let ((v (getenv name "")))
    (if (fx> (string-length v) 0) (string-append " " v) "")))

;; Discover the pinned Lean toolchain `lib/lean` and Lake `build/lib` directories strictly
;; from `dev/proofs/lean/lean-toolchain` + `dev/proofs/lean/lake-manifest.json` (never from
;; ad-hoc sibling worktrees).
(def (%elan-toolchain-slug raw)
  (let ((n (string-length raw)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n)
        (list->string (reverse acc))
        (let ((ch (string-ref raw i)))
          (cond
           ((or (char=? ch #\newline) (char=? ch #\return) (char=? ch #\space) (char=? ch #\tab))
            (lp (fx+ i 1) acc))
           ((char=? ch #\/)
            (lp (fx+ i 1) (cons #\- (cons #\- acc))))
           ((char=? ch #\:)
            (lp (fx+ i 1) (cons #\- (cons #\- (cons #\- acc)))))
           (else
            (lp (fx+ i 1) (cons ch acc)))))))))

(def (%lean-toolchain-rpath-ld)
  (let* ((lake-root (path-expand "dev/proofs/lean" %root))
         (manifest  (path-expand "lake-manifest.json" lake-root))
         (pkg-lib   (path-expand ".lake/packages/LeanPoo/.lake/build/lib" lake-root))
         (lake-flag (if (and (file-exists? manifest) (file-exists? pkg-lib))
                      (string-append " -Wl,-rpath," (path-normalize pkg-lib))
                      ""))
         (env-dir   (getenv "KONTINUUM_LEAN_LIB_DIR" "")))
    (if (and (fx> (string-length env-dir) 0) (file-exists? env-dir))
      (string-append " -Wl,-rpath," (path-normalize env-dir) lake-flag)
      (let ((home (getenv "HOME" ""))
            (tc   (path-expand "lean-toolchain" lake-root)))
        (if (or (fx= (string-length home) 0) (not (file-exists? tc)))
          lake-flag
          (let* ((line (call-with-input-file tc read-line))
                 (slug (if (string? line) (%elan-toolchain-slug line) ""))
                 (dir  (path-expand (string-append ".elan/toolchains/" slug "/lib/lean") home)))
            (if (and (fx> (string-length slug) 0) (file-exists? dir))
              (string-append " -Wl,-rpath," (path-normalize dir) lake-flag)
              lake-flag)))))))

(def (%cc) (string-append "-O2 -I" (path-expand "csrc/include" %root) %darwin-cc (%std-flag "CFLAGS")))
(def (%ld) (string-append "-L" (native-runtime-dir) " -lkontinuum_substrate" (if (fx> (string-length %darwin-ld) 0) (string-append " " %darwin-ld) "") (%std-flag "LDFLAGS")))

(def (%ffi-row m)
  (let ((extra-ld (if (equal? m "csrc/ffi-proof-kernel") (%lean-toolchain-rpath-ld) "")))
    `(gxc: ,m "-cc-options" ,(%cc) "-ld-options" ,(string-append (%ld) extra-ld))))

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

;; Match `%exe-cc-opts` (`-I<repo>/csrc/include ...`) so
;; native `:std/make` `resolve-exe-shared-stage` reuses `.bundle-obj/*.o` during
;; `just build-serve` without recompiling pure Scheme modules. Omit redundant
;; `-ld-options -Wl,-no_compact_unwind` on pure Scheme modules (`csrc/ffi*` already
;; contributes `-Wl,-no_compact_unwind` once to `libgerbil-bundle.o1`).
(def (%scheme-row m extra)
  (if (and (pair? extra) (pair? (car extra)) (keyword? (caar extra)))
    `(gxc: ,m ,(car extra) "-cc-options" ,(%cc) ,@(cdr extra))
    `(gxc: ,m "-cc-options" ,(%cc) ,@extra)))

;; Only `csrc/ffi*` sidecar entries get `-lkontinuum_substrate`; pure Scheme modules compile under
;; upstream Multiple-Hosts TCO (`--enable-trust-c-tco --enable-inline-jumps --enable-c-entries`)
;; without legacy single-host flags or C sidecar linkage; `exe:` passes through unchanged.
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
