;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `Q6kTwoHalfZeroSpillAndAdaptiveDflashHorizonSafety.lean`:
;;;   1. `Q6KHoistedLmHeadOp.` `sX4`-shared 2-half zero-spill geometry & bounds
;;;   2. `dflash-adaptive-diffusion-block-size` (power-of-two bounds, idle-tail 16->8 shrink,
;;;      saturation 8->16 re-expansion, small-checkpoint preservation)
;;;   3. `lmhead-shortlist-cert-admissible?` (strictly OFF under ZeroUlpExact, hard-escape,
;;;      positive temp, small vocab, or invalid shortlist; ON for calm BoundedKl/ArgmaxInvariant)

(import (only-in :clan/poo/object .cc .@)
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kquant-and-q5-hoisted-tiles
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy)

(def (assert-eq! lbl got want)
  (unless (equal? got want)
    (error (string-append "FAIL " lbl) got want)))

(def (assert-true! lbl ok?)
  (unless ok?
    (error (string-append "FAIL " lbl) ok?)))

;; 1. Q6KHoistedLmHeadOp m1/m2/m4/m8 rock-solid 4-warp (128t) zero-K-barrier geometry
(let ((op1 (.cc Q6KHoistedLmHeadOp. bm: 1))
      (op2 (.cc Q6KHoistedLmHeadOp. bm: 2))
      (op4 (.cc Q6KHoistedLmHeadOp. bm: 4))
      (op8 (.cc Q6KHoistedLmHeadOp. bm: 8)))
  (assert-eq! "m1-warps" (.@ op1 warps) 4)
  (assert-eq! "m1-nr"    (.@ op1 nr)    4)
  (assert-eq! "m1-bn"    (.@ op1 bn)    16)
  (assert-eq! "m2-warps" (.@ op2 warps) 4)
  (assert-eq! "m2-nr"    (.@ op2 nr)    2)
  (assert-eq! "m2-bn"    (.@ op2 bn)    8)
  (assert-eq! "m4-warps" (.@ op4 warps) 4)
  (assert-eq! "m4-nr"    (.@ op4 nr)    2)
  (assert-eq! "m4-bn"    (.@ op4 bn)    8)
  (assert-eq! "m8-warps" (.@ op8 warps) 4)
  (assert-eq! "m8-nr"    (.@ op8 nr)    1)
  (assert-eq! "m8-bn"    (.@ op8 bn)    4))

;; 2. Adaptive DFlash Block-Diffusion Horizon (exhaustive grid + hysteresis)
(for-each
  (lambda (cfg)
    (let ((top (cond ((>= cfg 16) 16) ((>= cfg 8) 8) (else 4))))
      (for-each
        (lambda (cur)
          (for-each
            (lambda (need)
              (for-each
                (lambda (obs)
                  (for-each
                    (lambda (sat)
                      (let ((bd (dflash-adaptive-diffusion-block-size cfg cur need obs sat)))
                        (assert-true! "pow2" (and (memv bd '(4 8 16)) #t))
                        (assert-true! "le-top" (<= bd top))
                        (when (< cfg 16)
                          (assert-eq! "small-ckpt" bd top))))
                    '(0 1 2 3 5)))
                '(0 3 4 10)))
            '(1 4 6 7 12)))
        '(4 8 16))))
  '(4 8 12 16 32))

(assert-eq! "warmup-stays-16"   (dflash-adaptive-diffusion-block-size 16 16 4 3 0) 16)
(assert-eq! "shrink-16-to-8"    (dflash-adaptive-diffusion-block-size 16 16 4 4 0) 8)
(assert-eq! "stay-8-below-sat"  (dflash-adaptive-diffusion-block-size 16 8  7 8 2) 8)
(assert-eq! "expand-8-to-16"    (dflash-adaptive-diffusion-block-size 16 8  7 8 3) 16)
(assert-eq! "small-ckpt-8"      (dflash-adaptive-diffusion-block-size 8  8  2 20 0) 8)

;; 3. Above-Shannon Certificate-Gated FR-Spec Shortlist LM-Head
(assert-eq! "admit-bkl-49k"     (lmhead-shortlist-cert-admissible? 0 #f #f #t 49152 262144) #t)
(assert-eq! "admit-arg-32k"     (lmhead-shortlist-cert-admissible? 1 #f #f #t 32768 262144) #t)
(assert-eq! "admit-bkl-16k"     (lmhead-shortlist-cert-admissible? 0 #f #f #t 16384 151936) #t)
(assert-eq! "deny-zero-ulp-2"   (lmhead-shortlist-cert-admissible? 2 #f #f #t 49152 262144) #f)
(assert-eq! "deny-zero-ulp-3"   (lmhead-shortlist-cert-admissible? 3 #f #f #t 49152 262144) #f)
(assert-eq! "deny-hard-esc"     (lmhead-shortlist-cert-admissible? 0 #t #f #t 49152 262144) #f)
(assert-eq! "deny-temp-pos"     (lmhead-shortlist-cert-admissible? 0 #f #t #t 49152 262144) #f)
(assert-eq! "deny-invalid-buf"  (lmhead-shortlist-cert-admissible? 0 #f #f #f 49152 262144) #f)
(assert-eq! "deny-small-vocab"  (lmhead-shortlist-cert-admissible? 0 #f #f #t 16384 65536)  #f)
(assert-eq! "deny-tiny-sl"      (lmhead-shortlist-cert-admissible? 0 #f #f #t 8192  262144) #f)
(assert-eq! "deny-full-sl"      (lmhead-shortlist-cert-admissible? 0 #f #f #t 262144 262144) #f)

(displayln "[PASS] q6k-two-half-and-adaptive-dflash-horizon-pbt-test")
