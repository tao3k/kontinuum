;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export inference-profiles-test)

(def inference-profiles-test
  (test-suite "Profiles.inference-profiles"
    (test-case "3-axis orthogonal profiles and Band-5 monotonic governance floor"
      (let ((mod (.get Profiles inference-profiles)))
        (check (.@ (.get mod governance-floor) require-poo-contract?) => #t)
        (check (.@ (.get mod default-slots) backend-tier) => 'phase0-sim)
        (check (.@ (.get mod default-slots) kv-tiering-mode) => 'eta-predictive)
        (check (pair? (.get mod slot-specs)) => #t)))))
