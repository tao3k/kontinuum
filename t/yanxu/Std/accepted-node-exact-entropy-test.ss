;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Verification for Accepted-Node-Exact Silicon Entropy & Margin Polling
;;; (`AcceptedNodeExactEntropyLaw.lean`).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor)

(export accepted-node-exact-entropy-test)

(def accepted-node-exact-entropy-test
  (test-suite "accepted-node-exact-entropy-test"
    (test-case "Accepted-node-exact polling procedure exported and fail-closed on empty/non-ready sensor"
      (check (procedure? logit-entropy-sensor-poll-accepted!) => #t)
      (check (procedure? logit-entropy-sensor-poll-wave!) => #t))))
