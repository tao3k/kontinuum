;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export server-module-test)

(def server-module-test
  (test-suite "Server.subpackages"
    (test-case "mounted Server layer exposes all 11 modular Yuanxu subpackages and sole kontinuum exe slot"
      (let ((total 0)
            (exe-slots '()))
        (for-each
          (lambda (sub-sym)
            (let* ((sub (.ref Server sub-sym))
                   (spec (.get sub __std-make-spec)))
              (check (list? spec) => #t)
              (check (pair? spec) => #t)
              (for-each
                (lambda (e)
                  (when (and (pair? e) (eq? (car e) 'exe:))
                    (set! exe-slots (cons (cons sub-sym e) exe-slots))))
                spec)
              (set! total (+ total (length spec)))))
          '(delimited-control
            idwr-mesh
            actor-protocol
            delta-strata
            scheduler-plane
            emmu-kv-tiering-plane
            continuation-plane
            speculative-plane
            compute-plane
            epistemic-plane
            http-plane))
        (check (length exe-slots) => 1)
        (check (car exe-slots) => '(http-plane exe: "kontinuum" bin: "kontinuum"))
        (check (> total 100) => #t)))))
