;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture for ContinuousWaveScalingAndPortableDevice (`REQ-DELC-68`).

(import :tao3k/kontinuum/runtime/residency/features/memory-floor-guard/objects
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/features/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/device-shadow-anchor-bridge)

(def (check! cond? msg)
  (unless cond?
    (error (string-append "REQ-DELC-68 ADVERSARIAL FAILURE: " msg))))

(def (run-adversarial-continuous-wave-scaling-test!)
  ;; 1. Smooth 1-Lipschitz monotonic wave caps across 64 MiB .. 256 GiB (ZERO 4.4x cliff at 24 GiB!).
  (let ((ram-grid '(64 512 4096 8192 16384 23552 24576 32768 65536 131072 262144))
        (prev-h 0)
        (prev-g 0))
    (for-each
      (lambda (h)
        (let-values (((holes gamma _vsync) (scale-invariant-wave-caps h 64 0 0 #f 0)))
          (check! (and (fx>= holes 2) (fx<= holes 64)) "holes out of [2, 64]")
          (check! (and (fx>= gamma 3) (fx<= gamma 63)) "gamma out of [3, 63]")
          (check! (fx>= holes prev-h) "holes not monotonic in H")
          (check! (fx>= gamma prev-g) "gamma not monotonic in H")
          (set! prev-h holes)
          (set! prev-g gamma)))
      ram-grid))

  ;; Verify 1-Lipschitz across the old 24 GiB cliff (`23552 -> 24576 MiB`): delta MUST be <= 1!
  (let-values (((_h1 g-lo _v1) (adaptive-derive-hardware-wave-caps 23552 16 60 0 #t 0))
               ((_h2 g-hi _v2) (adaptive-derive-hardware-wave-caps 24576 16 60 0 #t 0)))
    (check! (fx<= (fx- g-hi g-lo) 1)
            "gamma violated 1-Lipschitz across 24 GiB boundary!"))

  ;; Verify high-core 128 GiB server breaks past old 16-hole hard ceiling!
  (let-values (((h-srv g-srv _v) (scale-invariant-wave-caps 131072 64 0 0 #f 0)))
    (check! (fx> h-srv 16) "128 GiB 64-core server must exceed legacy 16-hole ceiling")
    (check! (fx= g-srv 63) "128 GiB server gamma must reach 63"))

  ;; Verify thermal back-off stays bounded in [3, base_gamma].
  (let-values (((_h0 g-base _v0) (scale-invariant-wave-caps 32768 12 60 0 #t 20000))
               ((_h1 g-warn _v1) (scale-invariant-wave-caps 32768 12 60 150000 #t 20000))
               ((_h2 g-crit _v2) (scale-invariant-wave-caps 32768 12 60 250000 #t 20000)))
    (check! (and (fx>= g-crit 3) (fx<= g-crit g-warn) (fx<= g-warn g-base))
            "thermal back-off must be monotonically bounded [3, g_crit <= g_warn <= g_base]"))

  ;; 2. Small edge aux scratch & fallback governor free of desktop magic numbers.
  (let ((spec (derive-streaming-model-floor-spec 'edge-tiny 256 32 8 4 512)))
    (check! (fx<= (floor-model-spec-scratch-mib spec) 64)
            "small edge streaming model must not force 128 MiB scratch floor"))
  (check! (list? (delc-session-residency-floor-telemetry))
          "neutral fallback floor governor telemetry must succeed")

  ;; 3. Portable renamed `device-shadow-anchor-bridge` module operates cleanly.
  (let ((coord (make-metal-shadow-anchor-coordinator)))
    (check! (metal-shadow-anchor-coordinator? coord)
            "portable device-shadow-anchor-bridge must construct coordinator cleanly"))

  (displayln "CONTINUOUS_WAVE_SCALING_AND_PORTABLE_DEVICE_ADVERSARIAL_OK"))

(run-adversarial-continuous-wave-scaling-test!)
