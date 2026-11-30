;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export transactional-plan-rollback-proof-test)

(def transactional-plan-rollback-proof-test
  (test-suite "Proofs.Quint.transactional-plan-rollback"
    (test-case "Quint P0 transactional rollback descriptor binds clean & adversarial specs and 5 invariants"
      (let* ((mod (.get Proofs.Quint transactional-plan-rollback))
             (desc (.get mod descriptor)))
        (check (.@ desc model-id) => 'transactional-plan-rollback)
        (check (file-exists? (.@ desc spec-file)) => #t)
        (check (file-exists? (.@ desc adversarial-file)) => #t)
        (check (length (.@ desc invariants)) => 5)))))
