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
         (cands (cons (path-expand "runtime" gp)
                      (cons (path-normalize (path-expand "../runtime" gp))
                            (map (lambda (d) (path-normalize (path-expand "../runtime" d)))
                                 (filter (lambda (d) (fx> (string-length d) 0))
                                         (string-split (getenv "GERBIL_LOADPATH" "") #\:)))))))
    (or (find file-exists? cands) (car cands))))

(def (%cc) (string-append "-I" (path-expand "csrc/include" %root) " -D___SINGLE_HOST_LIMIT=512"))
(def (%ld) (string-append "-L" (native-runtime-dir) " -lkontinuum_substrate"))

(def (%ffi-row m) `(gxc: ,m "-cc-options" ,(%cc) "-ld-options" ,(%ld)))

(def (ffi-sidecar-spec)
  (let* ((raw  (filter (lambda (f) (and (string-prefix? "ffi" f) (string-suffix? ".ss" f)))
                       (directory-files (path-expand "csrc" %root))))
         (mods (list-sort string<? (map (lambda (f) (string-append "csrc/" (path-strip-extension f))) raw)))
         (mid  (filter (lambda (m) (not (member m '("csrc/ffi-syntax" "csrc/ffi")))) mods)))
    (cons '(gxc: "compiler/abi/spec-tables")
          (map %ffi-row (append (if (member "csrc/ffi-syntax" mods) '("csrc/ffi-syntax") '())
                                mid
                                (if (member "csrc/ffi" mods) '("csrc/ffi") '()))))))

(def %scheme-cc "-D___SINGLE_HOST_LIMIT=512")

;; Only `csrc/ffi*` sidecar entries get `-lkontinuum_substrate`; pure Scheme caps GCC single-host
;; blocks (`-D___SINGLE_HOST_LIMIT=512`) without C sidecar linkage; `exe:` passes through unchanged.
(def (attach-ffi-sidecar-flags raw include-exe?)
  (filter-map (lambda (e)
                (cond
                 ((and (pair? e) (eq? (car e) 'exe:)) (and include-exe? e))
                 ((and (pair? e) (memq (car e) '(gxc gxc:)) (string-prefix? "csrc/ffi" (cadr e)))
                  (%ffi-row (cadr e)))
                 ((and (pair? e) (memq (car e) '(gxc gxc:)) (pair? (cdr e)) (string? (cadr e)))
                  `(gxc: ,(cadr e) "-cc-options" ,%scheme-cc ,@(cddr e)))
                 ((string? e)
                  `(gxc: ,e "-cc-options" ,%scheme-cc))
                 (else e)))
              raw))
