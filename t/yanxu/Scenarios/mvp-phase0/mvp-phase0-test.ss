;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export mvp-phase0-test)

(def mvp-phase0-test
  (test-suite "Scenarios.mvp-phase0"
    (test-case "Phase-0 executable verification scenario completes cleanly"
      (let ((mod (.get Scenarios mvp-phase0)))
        (check ((.get mod run-phase0-verification)) => 'ok)))))
