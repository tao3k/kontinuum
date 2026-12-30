;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit Tests for `Dev.paper` Pure Research Monograph Catalog
;;; (`t/yanxu/Dev/paper/paper-test.ss`).
;;; Verifies `dev/paper/` stays strictly a research-paper/monograph catalog with
;;; zero formal-verification orchestrators, zero duplicate crucibles, and zero
;;; legacy `GraphKV` mental-model residue.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/dev/paper/types
        :tao3k/kontinuum/dev/paper/interface)

(export paper-test)

(def (%has-sub? hay ndl)
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def paper-test
  (test-suite "Dev.paper pure research monograph catalog"

    (test-case "Dev.paper contains only pure monograph .org files and thin 4-file catalog (zero formal/crucible bloat)"
      (let* ((files (directory-files "dev/paper"))
             (ss-files (filter (lambda (f) (%has-sub? f ".ss")) files))
             (org-files (filter (lambda (f) (%has-sub? f ".org")) files)))
        (check (length ss-files) => 4)
        (check (fx>= (length org-files) 5) => #t)
        (for-each
          (lambda (f)
            (check (%has-sub? f "crucible") => #f)
            (check (%has-sub? f "studies") => #f)
            (check (%has-sub? f "ablation") => #f)
            (check (%has-sub? f "graph-kv") => #f))
          files)))

    (test-case "Paper scope satisfies PaperScopeType and resolves all 5 research monographs"
      (let ((exports (.@ Paper core exports)))
        (check (element? PaperScopeType exports) => #t)
        (check ((.@ exports monograph-count)) => 5)
        (for-each
          (lambda (m)
            (check (element? PaperMonographType m) => #t)
            (check (file-exists? (.@ m path)) => #t)
            (check (eq? (.@ ((.@ exports lookup-monograph) (.@ m id)) id) (.@ m id)) => #t))
          (.@ exports monographs))
        (let ((listing ((.@ exports report) "--list"))
              (body    ((.@ exports report) "edvm-byzantine-federation-and-shannon-channel")))
          (check (%has-sub? listing "edvm-byzantine-federation-and-shannon-channel") => #t)
          (check (%has-sub? body "Shannon") => #t))))))
