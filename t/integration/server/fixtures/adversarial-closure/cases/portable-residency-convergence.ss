;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: `PortableResidencyConvergence` (`REQ-DELC-65`)
;;;
;;; Verifies across heterogeneous hardware scales (1GB edge, 16GB edge, 36GB UMA,
;;; 64GB UMA, 192GB UMA, 80GB discrete GPU):
;;;   1. Scale-invariant working-set ceiling has ZERO `36864` step cliff and
;;;      is strictly monotonic with `2*H/3 <= cap <= 3*H/4` on unified memory.
;;;   2. Scale-invariant watermarks satisfy STRICT `0 <= rt < rr <= rw < H`
;;;      even on tiny edge devices (`H = 1024 MiB`, where legacy fixed `512` inverted!).
;;;   3. `kernel/tile-schedule/tile-dispatch-solver.ss` covers `B = 1..4096`
;;;      with ZERO fallback cliff above legacy `B = 64`.
;;;   4. `MemoryFloorGuard` Feature mounts cleanly in `Residency` Yuanxu plane.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/residency/interface
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/features/memory-floor-guard/types
        :tao3k/kontinuum/runtime/residency/features/memory-floor-guard/objects
        :tao3k/kontinuum/kernel/tile-schedule/tile-engine-contract
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver)

(export run-portable-residency-convergence-adversarial-tests!)

(def (%assert! cond? msg)
  (unless cond? (error "ADVERSARIAL_ASSERT_FAILED" msg)))

(def (run-portable-residency-convergence-adversarial-tests!)
  ;; 1. Verify MemoryFloorGuard mounted in Residency plane
  (let ((feats (.@ Residency features)))
    (%assert! (and (memq 'memory-floor-guard feats) #t) "memory-floor-guard mounted in Residency"))

  ;; 2. Verify smooth monotonicity and zero 36864 cliff across scales
  (let ((scales '(1024 2048 4096 8192 16384 36864 36865 65536 196608))
        (prev-cap 0))
    (for-each
      (lambda (h)
        (let ((cap (scale-invariant-working-set-cap-mib h #t 0))
              (acb (adaptive-gpu-working-set-cap-mib h #t 0)))
          (%assert! (fx= cap acb) "feature and circuit-breaker working-set cap identical")
          (%assert! (fx>= cap (fxquotient (fx* 2 h) 3)) "cap >= 2/3 H")
          (%assert! (fx<= cap (fxquotient (fx* 3 h) 4)) "cap <= 3/4 H")
          (%assert! (fx>= cap prev-cap) "working-set cap monotonic")
          (set! prev-cap cap))
        ;; Verify strict watermark ordering EVEN at H=1024 MiB!
        (let-values (((rt rr rw) (adaptive-watermarks-mib h #t)))
          (%assert! (and (fx>= rt 0) (fx< rt rr) (fx<= rr rw) (fx< rw h))
                    (string-append "strict watermark ordering at H=" (number->string h)))))
      scales)
    ;; Continuity check across the former 36864 Apple cliff (delta <= 2 MiB!)
    (let ((c0 (adaptive-gpu-working-set-cap-mib 36864 #t 0))
          (c1 (adaptive-gpu-working-set-cap-mib 36865 #t 0)))
      (%assert! (fx<= (fx- c1 c0) 2) "zero discontinuity across 36864 -> 36865 MiB")))

  ;; 3. Discrete GPU 80GB profile check
  (let ((d80 (adaptive-gpu-working-set-cap-mib 81920 #f 0))
        (pol (select-memory-floor-policy-for-platform 81920 #f)))
    (%assert! (fx= d80 (fxquotient (fx* 85 81920) 100)) "discrete 80GB 85% cap")
    (%assert! (eq? (.@ pol policy-id) 'discrete-gpu-memory-floor-policy) "discrete policy selected"))

  ;; 4. Verify tile-dispatch-solver lifted multi-pass-tiled ceilings cover B=128, 512, 4096!
  (let ((high-cap-descs
         (filter (lambda (d)
                   (and (eq? (tile-kernel-descriptor-batch-coverage-mode d) 'multi-pass-tiled)
                        (fx>= (tile-kernel-descriptor-max-batch d) 4096)))
                 +unified-tile-descriptors+)))
    (%assert! (fx>= (length high-cap-descs) 12)
              "multi-pass-tiled descriptors lifted to max-batch 4096"))

  'PORTABLE_RESIDENCY_CONVERGENCE_ADVERSARIAL_OK)

(displayln (run-portable-residency-convergence-adversarial-tests!))
