;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/func
;;; Feature:   `(wavefront +latent-depth-loop)` — Pure Functional Bellman Stopping,
;;;            Lyapunov Period `p <= 3` Limit-Cycle Detection & `:clan/poo` Prototype.
;;;
;;; Grounded 1-to-1 in Lean 4 `UnifiedSpeculativeSpacetimeAndCoexistentElasticMoeLaw.lean`
;;; (`latentBellmanVerdict`, verified via `DomainEquivalenceOracle.lean` C-ABI).

(import (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.))

(export
  +latent-verdict-continue+
  +latent-verdict-dflash-exit+
  +latent-verdict-mcone-bifurc+
  +latent-verdict-sphere-fallback+
  LatentDepthLoopProto.
  latent-bellman-verdict
  latent-verdict-code->symbol
  latent-depth-pack-bellman-u32!)

(declare (block) (standard-bindings) (extended-bindings))

(def +latent-verdict-continue+        0)
(def +latent-verdict-dflash-exit+     1)
(def +latent-verdict-mcone-bifurc+    2)
(def +latent-verdict-sphere-fallback+ 3)

(.def (LatentDepthLoopProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.])
  feature-name:                'wavefront-onchip-latent-depth-loop
  implementation-name:         'gdn-ro-bellman-lyapunov-mcone-bifurcator
  default-max-steps:           6
  default-tap-dim:             32
  default-max-drift-ratio:     1.15
  default-cycle-eps-sq:        1.0e-4
  default-calm-floor-mbits:    900
  requires-frozen-gdn-ro?:     #t)

(force-object LatentDepthLoopProto.)

;; Bit-identical to Lean 4 `latentBellmanVerdict` & GPU `mg_latent_bellman_loop_gate`:
;;   0 = continue coordinate-frozen on-chip latent loop (`gdn_ro_mode = 1`)
;;   1 = exit to `DFlash` / discrete emission
;;   2 = bifurcate into `M-Cone` dark slots (period `p <= 3` cycle or `max-steps`)
;;   3 = fail-closed sphere-drift fallback (`Mode-A`)
(def (latent-bellman-verdict
       (trained-adapter? : :boolean)
       (rms-cur-m : :fixnum) (rms-anchor-m : :fixnum) (max-drift-m : :fixnum)
       (d1-m : :fixnum) (d2-m : :fixnum) (d3-m : :fixnum) (eps-m : :fixnum)
       (step-idx : :fixnum) (max-steps : :fixnum)
       (live-h-m : :fixnum) (calm-h-m : :fixnum)
       (total-cost : :fixnum) (step-cost : :fixnum)
       (cur-acc : :fixnum) (marg-gain : :fixnum) (blk-width : :fixnum)) => :fixnum
  (cond
    ((and (not trained-adapter?)
          (or (fx= rms-cur-m 0)
              (> (* rms-cur-m 1000) (* rms-anchor-m max-drift-m))
              (> (* rms-anchor-m 1000) (* rms-cur-m max-drift-m))))
     +latent-verdict-sphere-fallback+)
    ((fx<= live-h-m calm-h-m)
     +latent-verdict-dflash-exit+)
    ((or (and (fx>= step-idx 1) (fx<= d1-m eps-m))
         (and (fx>= step-idx 2) (fx<= d2-m eps-m))
         (and (fx>= step-idx 3) (fx<= d3-m eps-m))
         (fx>= (fx+ step-idx 1) max-steps))
     +latent-verdict-mcone-bifurc+)
    ((and (fx> cur-acc 0)
          (fx> marg-gain 0)
          (fx<= (fx+ cur-acc marg-gain) blk-width)
          (< (* step-cost cur-acc) (* marg-gain total-cost)))
     +latent-verdict-continue+)
    (else +latent-verdict-dflash-exit+)))

(def (latent-verdict-code->symbol (code : :fixnum)) => :symbol
  (case code
    ((0) 'continue-latent)
    ((1) 'exit-dflash)
    ((2) 'bifurcate-mcone)
    ((3) 'sphere-fallback)
    (else 'unknown)))

(def (latent-depth-pack-bellman-u32!
       (buf : :u32vector)
       (step-idx : :fixnum) (max-steps : :fixnum)
       (live-h-mbits : :fixnum) (calm-h-mbits : :fixnum)
       (total-cost : :fixnum) (step-cost : :fixnum)
       (cur-acc : :fixnum) (marg-gain : :fixnum) (blk-width : :fixnum)) => :void
  (u32vector-set! buf 0 (fxmax 0 step-idx))
  (u32vector-set! buf 1 (fxmax 1 max-steps))
  (u32vector-set! buf 2 (fxmax 0 live-h-mbits))
  (u32vector-set! buf 3 (fxmax 0 calm-h-mbits))
  (u32vector-set! buf 4 (fxmax 1 total-cost))
  (u32vector-set! buf 5 (fxmax 0 step-cost))
  (u32vector-set! buf 6 (fxmax 0 cur-acc))
  (u32vector-set! buf 7 (fxmax 0 marg-gain))
  (u32vector-set! buf 8 (fxmax 1 blk-width))
  (void))
