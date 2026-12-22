;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu Feature refinement object for `(residency +silence-warm)`.

(import (only-in :clan/poo/object .o object?)
        "./lifecycle.ss")

(export SilenceWarmExports
        EnableSilenceWarm)

(def SilenceWarmExports
  (.o (feature := 'residency-silence-warm)
      (implementation := 'residency-srfi230-preemptible-single-flight-silence-warm)
      (library := 'tao3k/kontinuum/runtime/residency/features/silence-warm/interface)
      (phase-idle := +silence-warm-phase-idle+)
      (phase-core := +silence-warm-phase-core+)
      (phase-aux := +silence-warm-phase-aux+)
      (phase-yielded := +silence-warm-phase-yielded+)
      (phase-ready := +silence-warm-phase-ready+)
      (phase-should-yield? := silence-warm-phase-should-yield?)
      (request-action := silence-warm-request-action)
      (perceived-wait-ms := silence-warm-perceived-wait-ms)
      (post-turn-resume-admissible? := silence-warm-post-turn-resume-admissible?)
      (phase2-order-ttft-safe? := silence-warm-phase2-order-ttft-safe?)
      (overram-calib-tokens := silence-warm-overram-calib-tokens)
      (overram-fallback-prime-needed? := silence-warm-overram-fallback-prime-needed?)
      (post-hook-reclosure-needed? := silence-warm-post-hook-reclosure-needed?)
      (oopp-psos-prewarmed? := silence-warm-oopp-psos-prewarmed?)
      (effective-inram-prime-batch := silence-warm-effective-inram-prime-batch)
      (grouped-gemm-prime-batch := silence-warm-grouped-gemm-prime-batch)
      (linear-plan-prewarm-admissible? := silence-warm-linear-plan-prewarm-admissible?)
      (shortlist-prewarm-widths := silence-warm-shortlist-prewarm-widths)
      (shortlist-prewarm-positions := silence-warm-shortlist-prewarm-positions)
      (coherent-prime-token-id := silence-warm-coherent-prime-token-id)
      (bg-advise-layer-admissible? := silence-warm-bg-advise-layer-admissible?)
      (execute-phases! := silence-warm-execute-phases!)
      (make-controller := create-silence-warm-controller)
      (phase := silence-warm-controller-phase)
      (slot := silence-warm-controller-slot)
      (live-waiters := silence-warm-controller-live-waiters)
      (enter-live-turn! := silence-warm-enter-live-turn!)
      (leave-live-turn! := silence-warm-leave-live-turn!)
      (on-slot-switch! := silence-warm-on-slot-switch!)
      (should-yield-now? := silence-warm-should-yield-now?)
      (mark-aux-phase! := silence-warm-mark-aux-phase!)
      (finish-phase! := silence-warm-finish-phase!)
      (close-post-turn-resume! := silence-warm-close-post-turn-resume!)
      (dispatch! := silence-warm-dispatch!)))

(def (EnableSilenceWarm (inherited :~ object?))
  (.o (:: self inherited)
      (silence-warm := SilenceWarmExports)))
