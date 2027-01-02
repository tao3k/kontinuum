;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export bootstrap-baseline-test)

(def bootstrap-baseline-test
  (test-suite "Scenarios.bootstrap-baseline"
    (test-case "Phase-0 executable verification scenario completes cleanly"
      (let ((mod (.get Scenarios bootstrap-baseline)))
        (check ((.get mod run-phase0-verification)) => 'ok)))))
