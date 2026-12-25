;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +convergence-zerospill-wave)` (ADR-0112).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave)

(export EmmuConvergenceZeroSpillWaveExports
        EnableEmmuConvergenceZeroSpillWave)

(def EmmuConvergenceZeroSpillWaveExports
  (.o (feature := 'convergence-zerospill-wave)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/convergence-zerospill-wave/interface)
      (make-convergence-zerospill-wave-policy := make-convergence-zerospill-wave-policy)
      (convergence-zerospill-wave-caps := convergence-zerospill-wave-caps)
      (plan-convergence-zerospill-wave := plan-convergence-zerospill-wave)
      (open-convergence-zerospill-wave-engine := open-convergence-zerospill-wave-engine)
      (close-convergence-zerospill-wave-engine! := close-convergence-zerospill-wave-engine!)
      (migrate-cold-tail-online! := migrate-cold-tail-online!)
      (restore-czw-full-q4k! := restore-czw-full-q4k!)
      (execute-convergence-zerospill-wave-ring! := execute-convergence-zerospill-wave-ring!)
      (execute-whole-layer-hetero-convergence-wave! := execute-whole-layer-hetero-convergence-wave!)))

(def (EnableEmmuConvergenceZeroSpillWave (inherited :~ object?))
  (.o (:: self inherited)
      (convergence-zerospill-wave := EmmuConvergenceZeroSpillWaveExports)))
