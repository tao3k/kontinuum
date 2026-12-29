;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Live `LeanPoo.FFI` Verification for RFC-0009 (`01.09`):
;;; 3D Adaptive Compute Spacetime (`D_depth x T_block x B_cone`) &
;;; 5-Tier Shannon Thermodynamic Continuum (`L0 | S0 | S1 | S2 | S3`).

(import :std/test
        (only-in :clan/poo/object .o .@ .mix)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter)

(export thermodynamic-hierarchy-and-spacetime-pbt-test)

(def (lcg-step (s : :integer)) => :integer
  (bitwise-and (+ (* s 6364136223846793005) 1442695040888963407)
               #xFFFFFFFFFFFFFFFF))

(def thermodynamic-hierarchy-and-spacetime-pbt-test
  (test-suite "RFC-0009 3D Adaptive Compute Spacetime & 5-Tier Thermodynamic Continuum Laws"

    (test-case "Section 1: POO CLOS-MOP contract admissibility & 256-trial period-p latent limit-cycle escape"
      (check (engine-contract-admissible? ThermodynamicContinuumMixin. 'audit) => #t)
      (let ((bad-vram (.mix (.o engram-gpu-vram-bytes: 4096) ThermodynamicContinuumMixin.))
            (bad-swap (.mix (.o mcone-extra-cold-swaps: 1) ThermodynamicContinuumMixin.)))
        (check (engine-contract-admissible? bad-vram 'audit) => #f)
        (check (engine-contract-admissible? bad-swap 'audit) => #f))
      (let lp ((trial 0) (seed 900901))
        (when (fx< trial 256)
          (let* ((s1 (lcg-step seed))
                 (s2 (lcg-step s1))
                 (amp (+ 5 (modulo s1 50)))
                 (neg-amp (- 0 amp))
                 (drift (+ 800 (modulo s2 300)))
                 ;; Period-2 limit cycle `[amp, -amp, amp, -amp]` MUST bifurcate at step >= 2
                 (v-p2 (latent-loop-step-verdict #f drift 1150 2 6 amp neg-amp amp neg-amp 2 2200 900))
                 ;; Period-3 limit cycle `[amp, 0, -amp, amp]` MUST bifurcate at step >= 3
                 (v-p3 (latent-loop-step-verdict #f drift 1150 3 6 amp 0 neg-amp amp 2 2200 900))
                 ;; Hard cap `step + 1 >= max-steps` MUST never continue
                 (v-cap (latent-loop-step-verdict #t 1600 1150 5 6 100 40 -20 7 2 2200 900)))
            (check v-p2 => 'bifurcate-mcone)
            (check v-p3 => 'bifurcate-mcone)
            (check v-cap => 'bifurcate-mcone)
            (lp (fx+ trial 1) s2)))))

    (test-case "Section 2: 256-trial tri-epoch DFlash handoff, S1 tree-union prefetch & S2 PCIe-vs-UMA minimax"
      (let lp ((trial 0) (seed 77123))
        (when (fx< trial 256)
          (let* ((s1 (lcg-step seed))
                 (s2 (lcg-step s1))
                 (s3 (lcg-step s2))
                 (ep0 (modulo s1 16384))
                 (blk (+ 1 (modulo s2 32)))
                 (tri1 (dflash-tri-epoch-handoff (list ep0 ep0 ep0) blk))
                 (tree-edges '(0 1 2 3 4 5 6 7))
                 (win-edge (modulo s3 8))
                 (is-uma? (even? s3))
                 (gpu-hot (+ 300 (modulo s1 400)))
                 (dma-us (if is-uma? 0 1330))
                 (gpu-cold (+ 25 (modulo s2 40)))
                 (simd-us (+ 180 (modulo s3 120)))
                 (uma-pen (if is-uma? (+ 120 (modulo s2 120)) 0))
                 (no-off (+ gpu-hot dma-us gpu-cold))
                 (chosen (minimax-cold-expert-wall-us
                           1 gpu-hot dma-us gpu-cold simd-us uma-pen)))
            (check (dflash-tri-epoch-aligned? tri1) => #t)
            (check (car tri1) => (+ ep0 blk))
            (check (engram-tree-union-prefetch-covered? tree-edges win-edge) => #t)
            (check (<= chosen no-off) => #t)
            (lp (fx+ trial 1) s3)))))

    (test-case "Section 3: L2 -> L0 Kolmogorov GPU energy decay & live LeanPoo.FFI closePending frame"
      (check (epistemic-morphism-short-circuit-gpu-wakes #t 9 16 64 105) => 0)
      (check (epistemic-morphism-short-circuit-gpu-wakes #t 22 16 64 105) => 1)
      (check (epistemic-morphism-short-circuit-gpu-wakes #t 9 16 140 105) => 1)
      (let* ((cap (make-native-leanpoo-proof-kernel-capability))
             (obl-tbl (leanpoo-make-u64-table (.@ ThermodynamicContinuumMixin. obligation-dep-masks)))
             (c3-h (leanpoo-make-c3-graph
                     '(("RateDistortionBase")
                       ("DepthLatentLoopMixin" "RateDistortionBase")
                       ("DflashBlockDiffusionMixin" "RateDistortionBase")
                       ("MConeDarkSlotMixin" "RateDistortionBase")
                       ("ThermodynamicContinuumMixin" "RateDistortionBase")
                       ("AdaptiveSpacetimeThermodynamicProto"
                        "DepthLatentLoopMixin" "DflashBlockDiffusionMixin"
                        "MConeDarkSlotMixin" "ThermodynamicContinuumMixin")))))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (check (formal-proof-kernel-linearize-inheritance
                     "AdaptiveSpacetimeThermodynamicProto" c3-h)
                   => '(ok "AdaptiveSpacetimeThermodynamicProto"
                           "DepthLatentLoopMixin"
                           "DflashBlockDiffusionMixin"
                           "MConeDarkSlotMixin"
                           "ThermodynamicContinuumMixin"
                           "RateDistortionBase"))
            (let* ((full (.@ ThermodynamicContinuumMixin. full-obligation-mask))
                   (tbit (.@ ThermodynamicContinuumMixin. thermodynamic-bit-mask))
                   (pend (formal-proof-kernel-pending-mask obl-tbl tbit)))
              (check pend => #b1000)
              (check (formal-proof-kernel-close-pending-mask full full pend tbit) => #b1111)
              (check (formal-proof-kernel-close-pending-mask full full pend 0) => 0))))))))
