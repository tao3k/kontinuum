;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for `ND-4a..4e` Dependent-Tier Single-Hole Direct `FPV` Promotion,
;;; Multi-Lane `M-Cone` Shared-Stem Folding, Tight-MoE Layer-Union Staging-Fit
;;; (`nw = 1`) & Cut-Digest Drafter Memoization
;;; (`std/lease/dependent-tier-fpv-and-zero-spill-moe.ss`).

(import :std/test
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/dependent-tier-fpv-and-zero-spill-moe)

(export dependent-tier-fpv-and-zero-spill-moe-pbt-test)

(def dependent-tier-fpv-and-zero-spill-moe-pbt-test
  (test-suite "ND-4a..4e Dependent-Tier FPV & Zero-Spill Tight-MoE Closure PBT"
    (test-case "ND-4a & RED-NEG-ND4-1/2: single-hole residual tier FPV promotion & wave collapse"
      (check (nd4-single-hole-fpv-admissible? 1 512 0 0 20 #t) => #t)
      ;; RED-NEG-ND4-1: multi-hole queue (|mqueue| >= 2) stays on batched M-Cone
      (check (nd4-single-hole-fpv-admissible? 2 512 0 0 20 #t) => #f)
      (check (nd4-single-hole-fpv-admissible? 0 512 0 0 20 #t) => #f)
      ;; RED-NEG-ND4-2: stale cut, unresolved defeater, or unadmitted cut fail closed
      (check (nd4-single-hole-fpv-admissible? 1 512 1 0 20 #t) => #f)
      (check (nd4-single-hole-fpv-admissible? 1 512 0 1 20 #t) => #f)
      (check (nd4-single-hole-fpv-admissible? 1 512 0 0 20 #f) => #f)
      (check (nd4-single-hole-fpv-admissible? 1 0 0 0 20 #t) => #f)
      ;; Strict wave dominance: Warm FPV (1) & Cold FPV (1 + tail) < M-Cone serial (stem + out)
      (check (< (nd4-single-hole-fpv-waves 0 #t) (nd4-single-hole-mcone-serial-waves 34 9)) => #t)
      (check (< (nd4-single-hole-fpv-waves 3 #f) (nd4-single-hole-mcone-serial-waves 34 9)) => #t))

    (test-case "ND-4b & RED-NEG-ND4-3: multi-lane M-Cone shared-stem prefix folding"
      (check (nd4-mcone-shared-stem-fold-admissible? 3 10 18 512 4096 0) => #t)
      (check (< (nd4-mcone-folded-stem-waves 8) (nd4-mcone-unfolded-stem-waves 10 8)) => #t)
      (check (< (nd4-mcone-folded-kv-tokens 10 24) (nd4-mcone-unfolded-kv-tokens 3 10 24)) => #t)
      ;; RED-NEG-ND4-3: lcp == min-stem (0 private tail) or lcp < 2 or stale cut rejected
      (check (nd4-mcone-shared-stem-fold-admissible? 2 8 8 512 4096 0) => #f)
      (check (nd4-mcone-shared-stem-fold-admissible? 2 1 8 512 4096 0) => #f)
      (check (nd4-mcone-shared-stem-fold-admissible? 2 6 12 512 4096 1) => #f)
      (check (nd4-mcone-shared-stem-fold-admissible? 1 6 12 512 4096 0) => #f))

    (test-case "ND-4c & RED-NEG-ND4-4/5/6: layer-union staging-fit nw=1 & critical-role protection"
      (check (nd4-layer-union-staging-fit-admissible? #t 34499 25 25 48 60 22) => #t)
      (check (nd4-layer-union-shed-count #t 34499 25 25 48 60 22 30) => 12)
      (check (nd4-layer-union-micro-waves (- 60 12) 48) => 1)
      ;; RED-NEG-ND4-4: ZeroUlpExactCert (alpha = 0) NEVER sheds
      (check (nd4-layer-union-staging-fit-admissible? #t 0 25 25 48 60 22) => #f)
      (check (nd4-layer-union-shed-count #t 0 25 25 48 60 22 30) => 0)
      ;; RED-NEG-ND4-5: Spine, Verify, Top-1, and Resident Hot-Core unconditionally protected
      (check (nd4-union-fit-row-allowed? 34499 #t #f #f #f 60000) => #f)
      (check (nd4-union-fit-row-allowed? 34499 #f #t #f #f 60000) => #f)
      (check (nd4-union-fit-row-allowed? 34499 #f #f #t #f 60000) => #f)
      (check (nd4-union-fit-row-allowed? 34499 #f #f #f #t 60000) => #f)
      ;; RED-NEG-ND4-6: Hard 80.0% certified floor underflow rejected
      (check (nd4-union-fit-row-allowed? 34499 #f #f #f #f 52430) => #f)
      (check (nd4-union-fit-row-allowed? 34499 #f #f #f #f 52431) => #t))

    (test-case "ND-4c live in-place nd4-fit-layer-union-to-staging!: nw=1, 0-ULP & L1 conservation"
      ;; Build a tiny 1-layer 128-expert pool with cap=16 (tight < 48), stage-cap=8, B=6, K=4:
      ;; Rows 0..3: non-spine prefix rows (each has Top-1 expert + 3 unique cold tail experts -> 12 cold)
      ;; Row 4: primary spine (4 unique cold experts -> MUST stay 100% intact!)
      ;; Row 5: verify row (4 unique cold experts -> MUST stay 100% intact!)
      ;; Wait: use stage-cap=12 so protected (8 from spine+verify + 4 top1 = 12) or smaller so prot <= stage-cap!
      ;; Let's put shared spine+verify protected cold = 6, stage-cap = 10, sheddable cold = 8 -> unique = 14 > 10!
      (let* ((pool (create-pre-wired-pool-state 1 128 4 cap-per-layer: 16))
             (B    6)
             (K    4)
             (E    128)
             (ids  (make-u32vector (* B K) 0))
             (ws   (make-f32vector (* B K) 0.0)))
        ;; Row 0..3 (non-spine prefix): Top-1 = eid 0 (weight 0.82), plus 3 cold tail experts (0.08, 0.06, 0.04)
        ;; Dropping up to all 3 tail experts preserves `0.82 >= 0.80` certified ArgmaxInvariantCert hard floor!
        ;; Row 0: (0, 10, 11, 12), Row 1: (0, 13, 14, 15), Row 2: (0, 16, 17, 18), Row 3: (0, 19, 20, 21)
        ;; Row 4 (primary spine): (1, 2, 3, 4) -> protected cold = {0, 1, 2, 3, 4} = 5
        ;; Row 5 (verify row):    (1, 2, 5, 6) -> protected cold = {0, 1, 2, 3, 4, 5, 6} = 7
        ;; Total unique cold = 7 protected + 12 sheddable = 19 > stage-cap = 10!
        ;; After union-fit: MUST shed 9 lowest-mass sheddable experts so unique cold <= 10 (nw = 1!),
        ;; keeping Row 4 (spine), Row 5 (verify), all Top-1s (eid 0), and exact L1 sum = 1.0!
        (do ((b 0 (fx+ b 1))) ((fx>= b 4))
          (let ((base (fx* b K)) (e0 (fx+ 10 (fx* b 3))))
            (u32vector-set! ids base 0)             (f32vector-set! ws base 0.82)
            (u32vector-set! ids (fx+ base 1) e0)    (f32vector-set! ws (fx+ base 1) 0.08)
            (u32vector-set! ids (fx+ base 2) (fx+ e0 1)) (f32vector-set! ws (fx+ base 2) 0.06)
            (u32vector-set! ids (fx+ base 3) (fx+ e0 2)) (f32vector-set! ws (fx+ base 3) 0.04)))
        (let ((b4 (* 4 K)) (b5 (* 5 K)))
          (u32vector-set! ids b4 1) (f32vector-set! ws b4 0.40)
          (u32vector-set! ids (+ b4 1) 2) (f32vector-set! ws (+ b4 1) 0.30)
          (u32vector-set! ids (+ b4 2) 3) (f32vector-set! ws (+ b4 2) 0.20)
          (u32vector-set! ids (+ b4 3) 4) (f32vector-set! ws (+ b4 3) 0.10)
          (u32vector-set! ids b5 1) (f32vector-set! ws b5 0.40)
          (u32vector-set! ids (+ b5 1) 2) (f32vector-set! ws (+ b5 1) 0.30)
          (u32vector-set! ids (+ b5 2) 5) (f32vector-set! ws (+ b5 2) 0.20)
          (u32vector-set! ids (+ b5 3) 6) (f32vector-set! ws (+ b5 3) 0.10))
        ;; First verify ZeroUlpExactCert (alpha = 0) touches NOTHING!
        (let-values (((d0 r0 s0) (nd4-fit-layer-union-to-staging! pool 0 B K E ids ws 0 16 16 10 4 0)))
          (check d0 => 0) (check r0 => #f) (check s0 => 0))
        ;; Now run with ArgmaxInvariantCert (alpha = 34499) -> sheds 9, reaches unique <= 10 (nw = 1)!
        (let-values (((dn ren? se) (nd4-fit-layer-union-to-staging! pool 0 B K E ids ws 34499 16 16 10 4 0)))
          (check ren? => #t)
          (check se => 9)
          (check dn => 9)
          ;; Spine (row 4) and Verify (row 5) 100% untouched!
          (check (u32vector-ref ids (* 4 K)) => 1)
          (check (u32vector-ref ids (+ (* 4 K) 3)) => 4)
          (check (u32vector-ref ids (* 5 K)) => 1)
          (check (u32vector-ref ids (+ (* 5 K) 3)) => 6)
          ;; Every row's Top-1 intact & exact L1 sum conserved (1.0)!
          (do ((b 0 (fx+ b 1))) ((fx>= b B))
            (let ((s (let lp ((k 0) (acc 0.0))
                       (if (fx>= k K) acc
                         (let ((idx (fx+ (fx* b K) k)))
                           (lp (fx+ k 1)
                               (if (fx< (u32vector-ref ids idx) E)
                                 (fl+ acc (f32vector-ref ws idx))
                                 acc)))))))
              (check (< (abs (- s 1.0)) 1e-4) => #t)))
          ;; Unique surviving cold count <= 10 -> single micro-wave!
          (let ((seen (make-s32vector E 0)) (uc 0))
            (do ((i 0 (fx+ i 1))) ((fx>= i (* B K)))
              (let ((e (u32vector-ref ids i)))
                (when (and (fx>= e 0) (fx< e E) (fx= (s32vector-ref seen e) 0))
                  (s32vector-set! seen e 1) (set! uc (fx+ uc 1)))))
            (check (<= uc 10) => #t)
            (check (nd4-layer-union-micro-waves uc 10) => 1)))))

    (test-case "ND-4d/4e & RED-NEG-ND4-7/8: drafter cut-seed fence & exact cut rewind"
      (check (nd4-drafter-cut-seed-hit? #t 1 1 999 999 77 77) => #t)
      ;; RED-NEG-ND4-7: epoch bump, cut switch, tenant switch, or zero digest -> miss
      (check (nd4-drafter-cut-seed-hit? #t 1 2 999 999 77 77) => #f)
      (check (nd4-drafter-cut-seed-hit? #t 1 1 999 888 77 77) => #f)
      (check (nd4-drafter-cut-seed-hit? #t 1 1 999 999 77 88) => #f)
      (check (nd4-drafter-cut-seed-hit? #t 1 1 0 0 77 77) => #f)
      (check (nd4-drafter-cut-seed-hit? #f 1 1 999 999 77 77) => #f)
      ;; RED-NEG-ND4-8: cut rewind exactness on Attn & GDN
      (check (nd4-cut-rewind-exact? 512 512 #f #f) => #t)
      (check (nd4-cut-rewind-exact? 512 512 #t #t) => #t)
      (check (nd4-cut-rewind-exact? 512 520 #f #f) => #f)
      (check (nd4-cut-rewind-exact? 512 512 #t #f) => #f))))
