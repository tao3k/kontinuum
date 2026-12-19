;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Contract for Yuanxu feature `(residency +bpat-wave-solver)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export ResidencyBpatWaveSolverFeatureContract)

(def ResidencyBpatWaveSolverFeatureContract
  (make-feature-scope-contract
    'residency/bpat-wave-solver-feature
    'bpat-wave-solver
    'residency-bpat-wave-solver
    'residency-srfi230-srfi226-shannon-bpat-concurrency-minimax-solver))
