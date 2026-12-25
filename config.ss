;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export Config)

(.def Config
  kontinuum:
  (.o
    execution:
    (.o
      default-profile: 'exec.baseline-sim
      tiering-profile: 'tiering.eta-predictive
      assurance-profile: 'assurance.contract-verified)
    formal:
    (.o
      quint: (.o enable: #t profile: 'assurance.formal-bounded max-steps: 12)
      lean:  (.o enable: #t path: "dev/proofs/lean/ContinuationKV.lean"))))
