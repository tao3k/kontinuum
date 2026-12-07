;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +unified-end2end-wave)` (ADR-0113).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu/unified-end2end-wave)

(export EmmuUnifiedEnd2EndWaveExports
        EnableEmmuUnifiedEnd2EndWave)

(def EmmuUnifiedEnd2EndWaveExports
  (.o (feature := 'unified-end2end-wave)
      (library := 'tao3k/kontinuum/runtime/emmu/features/unified-end2end-wave/interface)
      (make-unified-e2e-wave-policy := make-unified-e2e-wave-policy)
      (unified-e2e-wave-caps := unified-e2e-wave-caps)
      (coalesce-active-subspace-union := coalesce-active-subspace-union)
      (plan-unified-e2e-wave := plan-unified-e2e-wave)
      (open-e2e-lmhead-ctx := open-e2e-lmhead-ctx)
      (close-e2e-lmhead-ctx! := close-e2e-lmhead-ctx!)
      (project-e2e-leaf-tails-sparse! := project-e2e-leaf-tails-sparse!)
      (project-e2e-leaf-tails-dense-ref! := project-e2e-leaf-tails-dense-ref!)
      (merge-e2e-cegar-clean-freeze! := merge-e2e-cegar-clean-freeze!)
      (execute-unified-e2e-overlapped! := execute-unified-e2e-overlapped!)))

(def (EnableEmmuUnifiedEnd2EndWave (inherited :~ object?))
  (.o (:: self inherited)
      (unified-end2end-wave := EmmuUnifiedEnd2EndWaveExports)))
