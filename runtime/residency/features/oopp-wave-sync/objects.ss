;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +oopp-wave-sync)`.

(import (only-in :clan/poo/object .o object?)
        "./wave-sync.ss")

(export ResidencyOoppWaveBridgeExports
        EnableResidencyOoppWaveBridge)

(def ResidencyOoppWaveBridgeExports
  (.o (feature := 'residency-oopp-wave-bridge)
      (implementation := 'residency-zero-rollback-oopp-wave-effect-bridge)
      (library := 'tao3k/kontinuum/runtime/residency/features/oopp-wave-sync/interface)
      (oopp-wave-sync-iface := (make-oopp-wave-bridge-iface))
      (oopp-wave-bridge-iface := (make-oopp-wave-bridge-iface))
      (compute-cached-rmsnorm-f32 := compute-cached-rmsnorm-f32)
      (make-sse-disconnect-abort-handler := make-sse-disconnect-abort-handler)
      (make-hysteresis-block-migration-handler := make-hysteresis-block-migration-handler)
      (execute-unified-hybrid-oopp-wave/sse-guarded! := execute-unified-hybrid-oopp-wave/sse-guarded!)
      (execute-adapted-model-sparse-vocab! := execute-adapted-model-sparse-vocab!)))

(def (EnableResidencyOoppWaveBridge (inherited :~ object?))
  (.o (:: self inherited)
      (oopp-wave-sync := ResidencyOoppWaveBridgeExports)))
