;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-authority runtime scratch-path resolver for `Std.Ops`
;;; (`std/ops/runtime-paths.ss`).
;;;
;;; Resolves ephemeral runtime artifact paths from standard POSIX `TMPDIR`
;;; (falling back to `.cache/kontinuum-runtime` under the active working
;;; directory) with zero hardcoded host `/tmp` paths and zero custom
;;; environment flags.

(export runtime-scratch-dir
        runtime-scratch-path)

(def (%strip-trailing-sep (dir : :string))
  => :string
  (let ((n (string-length dir)))
    (if (and (fx> n 1) (char=? (string-ref dir (fx- n 1)) #\/))
      (%strip-trailing-sep (:- (substring dir 0 (fx- n 1)) :string))
      dir)))

(def (%ensure-dir! (dir : :string))
  => :string
  (unless (file-exists? dir)
    (let ((parent (path-directory dir)))
      (when (and (string? parent)
                 (fx> (string-length parent) 1)
                 (not (string=? parent dir)))
        (%ensure-dir! (%strip-trailing-sep parent))))
    (create-directory dir))
  dir)

(def (runtime-scratch-dir)
  => :string
  (let ((env-dir (getenv "TMPDIR" #f)))
    (if (and (string? env-dir) (fx> (string-length env-dir) 0))
      (%strip-trailing-sep env-dir)
      (%ensure-dir! (:- (path-expand ".cache/kontinuum-runtime" (current-directory)) :string)))))

(def (runtime-scratch-path (rel : :string))
  => :string
  (:- (path-expand rel (runtime-scratch-dir)) :string))
