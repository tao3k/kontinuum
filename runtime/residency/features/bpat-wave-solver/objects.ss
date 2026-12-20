;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Feature refinement object for `(residency +bpat-wave-solver)`.

(import (only-in :clan/poo/object .o object?)
        "./solver.ss")

(export BpatWaveSolverExports
        EnableBpatWaveSolver)

(def BpatWaveSolverExports
  (.o (feature := 'residency-bpat-wave-solver)
      (implementation := 'residency-srfi230-srfi226-shannon-bpat-concurrency-minimax-solver)
      (library := 'tao3k/kontinuum/runtime/residency/features/bpat-wave-solver/interface)
      (create-solver := create-bpat-wave-solver)
      (plan-pack-60 := bpat-plan-pack-60)
      (plan-unpack-k-star := bpat-plan-unpack-k-star)
      (plan-unpack-cold-cutoff := bpat-plan-unpack-cold-cutoff)
      (plan-unpack-obs-degraded? := bpat-plan-unpack-obs-degraded?)
      (plan-unpack-lent-slots := bpat-plan-unpack-lent-slots)
      (plan-unpack-epoch := bpat-plan-unpack-epoch)
      (minimax-cold-cutoff := bpat-minimax-cold-cutoff)
      (solve-optimal-k-star := bpat-solve-optimal-k-star)
      (closed-loop-verify-cap := bpat-closed-loop-verify-cap)
      (fiber-park-admissible? := bpat-fiber-park-admissible?)
      (qsbr-lend-safe? := bpat-qsbr-lend-safe?)
      (observer-within-budget? := bpat-observer-within-budget?)
      (decode-observer-fork-safe? := bpat-wave-decode-observer-fork-safe?)
      (derive-live-inputs := bpat-wave-derive-live-inputs)
      (expected-cold-demand := bpat-wave-expected-cold-demand)
      (record-telemetry! := bpat-wave-record-telemetry!)
      (enter-wave! := bpat-wave-solver-enter-wave!)
      (leave-wave! := bpat-wave-solver-leave-wave!)
      (solve-plan! := bpat-solve-right-sized-plan!)
      (try-lend-slots! := bpat-wave-try-lend-hibernated-slots!)
      (admit-or-park! := bpat-wave-admit-or-park-fiber!)
      (dispatch-cold-experts! := bpat-wave-dispatch-cold-experts!)
      (stats := bpat-wave-solver-stats)))

(def (EnableBpatWaveSolver (inherited :~ object?))
  (.o (:: self inherited)
      (bpat-wave-solver := BpatWaveSolverExports)))
