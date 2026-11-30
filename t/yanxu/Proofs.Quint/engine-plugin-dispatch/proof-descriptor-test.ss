;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export engine-plugin-dispatch-proof-test)

(def engine-plugin-dispatch-proof-test
  (test-suite "Proofs.Quint.engine-plugin-dispatch"
    (test-case "Quint ADR-0006 engine plugin dispatch descriptor binds clean & adversarial specs and 5 invariants"
      (let* ((mod (.get Proofs.Quint engine-plugin-dispatch))
             (desc (.get mod descriptor)))
        (check (.@ desc model-id) => 'engine-plugin-dispatch)
        (check (file-exists? (.@ desc spec-file)) => #t)
        (check (file-exists? (.@ desc adversarial-file)) => #t)
        (check (length (.@ desc invariants)) => 5)))))
