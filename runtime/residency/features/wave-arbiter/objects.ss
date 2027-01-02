;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +wave-arbiter)`.

(import (only-in :clan/poo/object .o object?)
        "arbiter.ss")

(export WaveArbiterExports
        EnableWaveArbiter)

(def WaveArbiterExports
  (.o (feature := 'wave-residency-arbiter)
      (implementation := 'epistemic-wave-residency-c4-arbiter)
      (library := 'tao3k/kontinuum/runtime/residency/features/wave-arbiter/interface)
      (arbiter := WaveResidencyArbiterProto.)
      (policy := WaveArbiterPolicy.)
      (classify := classify-wave-residency-mode)
      (vsync-pressure-threshold-us := wave-arbiter-vsync-pressure-threshold-us)
      (vsync-pressure-flag := wave-arbiter-vsync-pressure-flag)
      (coalesce-target := wave-arbiter-coalesce-target)
      (effective-k-max := wave-arbiter-effective-k-max)
      (gpu-admissible? := wave-arbiter-gpu-admissible?)
      (denial-plan := wave-arbiter-denial-plan)
      (make-arbiter := make-wave-residency-arbiter)
      (default-arbiter := default-wave-residency-arbiter)))

(def (EnableWaveArbiter (inherited :~ object?))
  (.o (:: self inherited)
      (wave-arbiter := WaveArbiterExports)))
