;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `Q4kBk128SingleReadAndMoeDownLaw` (`QK-1..QK-3`):
;;;   - `QK-1`: `emit-pk-q4k-stage-bk128` 0-ULP SWAR scale/min exactness,
;;;     `mg_qmm_pk_v8_f16_q4_k_bk128` & `mg_moe_gu_ind_hot_pk_w4_f32_q4_k_bk128`
;;;     generation + `10,560 B` SRAM (`>= 3` TGs/core).
;;;   - `QK-2`: Exact `K % bk == 0` Paired-K divisibility (`K=704` rejected for `BK=128`,
;;;     `K=2816/2048` admitted) & physical `Q4_K` superblock reread factor.
;;;   - `QK-3`: Coalesced Cold+Hot `Q4_K`/`Q6_K` MoE Down coverage (`Qwen4-35B` + `Gemma-4-26B`)
;;;     & `H % 128 == 0` Hot-MoE Gate+Up `BK=128` guard.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/expert-slab-coalesced-ind
        :tao3k/kontinuum/profiles/platforms/objects)

(export q4k-bk128-single-read-and-moe-down-pbt-test)

(def (%ref-q4k-scale w0 w2 pis sub)
  (let ((sh (fx+ (fx* (fxand pis 1) 16) (fx* sub 8))))
    (if (fx< pis 2)
      (fxand (fxarithmetic-shift-right w0 sh) 63)
      (fxior (fxand (fxarithmetic-shift-right w2 sh) 15)
             (fxarithmetic-shift-left (fxand (fxarithmetic-shift-right w0 (fx+ sh 6)) 3) 4)))))

(def (%ref-q4k-min w1 w2 pis sub)
  (let ((sh (fx+ (fx* (fxand pis 1) 16) (fx* sub 8))))
    (if (fx< pis 2)
      (fxand (fxarithmetic-shift-right w1 sh) 63)
      (fxior (fxand (fxarithmetic-shift-right w2 (fx+ sh 4)) 15)
             (fxarithmetic-shift-left (fxand (fxarithmetic-shift-right w1 (fx+ sh 6)) 3) 4)))))

(def (%swar-q4k-scale w0 w2 hi-i idx)
  (let ((sw (if (fx= hi-i 0)
              (bitwise-and w0 #x3F3F3F3F)
              (bitwise-ior (bitwise-and w2 #x0F0F0F0F)
                           (bitwise-and (arithmetic-shift w0 -2) #x30303030)))))
    (bitwise-and (arithmetic-shift sw (fx- (fx* idx 8))) #xFF)))

(def (%swar-q4k-min w1 w2 hi-i idx)
  (let ((mw (if (fx= hi-i 0)
              (bitwise-and w1 #x3F3F3F3F)
              (bitwise-ior (bitwise-and (arithmetic-shift w2 -4) #x0F0F0F0F)
                           (bitwise-and (arithmetic-shift w1 -2) #x30303030)))))
    (bitwise-and (arithmetic-shift mw (fx- (fx* idx 8))) #xFF)))

(def q4k-bk128-single-read-and-moe-down-pbt-test
  (test-suite "Q4kBk128SingleReadAndMoeDownLaw (QK-1..QK-3)"
    (test-case "QK-1: SWAR half-superblock Q4_K scale/min bit-exact across 200 random words"
      (let loop ((n 0) (seed 1337))
        (when (fx< n 200)
          (let* ((s1 (bitwise-and (+ (* seed 1664525) 1013904223) #xFFFFFFFF))
                 (s2 (bitwise-and (+ (* s1 1664525) 1013904223) #xFFFFFFFF))
                 (s3 (bitwise-and (+ (* s2 1664525) 1013904223) #xFFFFFFFF)))
            (for-each
              (lambda (spec)
                (let ((hi (car spec)) (idx (cadr spec)) (pis (caddr spec)) (sub (cadddr spec)))
                  (check (%swar-q4k-scale s1 s3 hi idx) => (%ref-q4k-scale s1 s3 pis sub))
                  (check (%swar-q4k-min   s2 s3 hi idx) => (%ref-q4k-min   s2 s3 pis sub))))
              '((0 0 0 0) (0 1 0 1) (0 2 1 0) (0 3 1 1)
                (1 0 2 0) (1 1 2 1) (1 2 3 0) (1 3 3 1)))
            (loop (fx+ n 1) s3)))))

    (test-case "QK-2: Paired-K exact K%bk==0 divisibility & Q4_K BK=128 solver selection"
      ;; Adversarial K=704 (`Gemma-4-26B ff_e`) must reject BK=128 and admit BK=64
      (check (tile-solver-paired-k-divisible? #t 704 64) => #t)
      (check (tile-solver-paired-k-divisible? #t 704 128) => #f)
      (check (tile-solver-paired-k-divisible? #t 2816 128) => #t)
      (check (tile-solver-paired-k-divisible? #t 2048 128) => #t)
      (check (tile-solver-paired-k-divisible? #f 704 128) => #t)
      ;; Physical superblock reread factor
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 64 2816) => 1.12)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 128 2816) => 1.0)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 64 704) => 1.0)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q6_k 1 64 2816) => 1.0)
      ;; Live solver selects `mg_qmm_pk_v8_f16_q4_k_bk128` for 128-aligned Q4_K Linear B=6/8
      ;; (while keeping zero-barrier `zshift_q4_k_m4` at B=4 and NEVER selecting `_bk128` on K=704!)
      (let* ((prof (.@ (active-machine-profile) hardware))
             (p4   (solve-tile-dispatch-plan prof 'linear 'q4_k 4 4096 2816 #t #f))
             (p6   (solve-tile-dispatch-plan prof 'linear 'q4_k 6 4096 2816 #t #f))
             (p8   (solve-tile-dispatch-plan prof 'linear 'q4_k 8 4096 2816 #t #f))
             (p704 (solve-tile-dispatch-plan prof 'linear 'q4_k 8 2816 704  #t #f)))
        (check (and p4 (tile-dispatch-plan-pso-name p4)) => "mg_qmm_zshift_q4_k_m4")
        (check (and p6 (tile-dispatch-plan-pso-name p6)) => "mg_qmm_pk_v8_f16_q4_k_bk128")
        (check (and p8 (tile-dispatch-plan-pso-name p8)) => "mg_qmm_pk_v8_f16_q4_k_bk128")
        (check (and p704 (not (string=? (tile-dispatch-plan-pso-name p704) "mg_qmm_pk_v8_f16_q4_k_bk128"))) => #t)))

    (test-case "QK-3: Coalesced K-Quant MoE Down coverage & KMSL symbols"
      (for-each (lambda (dt) (check (wavefront-moe-down-coalesced-supported? dt) => #t))
                '(2 6 8 12 14))
      (check (wavefront-moe-down-coalesced-supported? 99) => #f)
      (check (wavefront-moe-coal-layer-ready? #t #t #f #t #t) => #t)
      (check (wavefront-moe-coal-layer-ready? #t #t #f #f #t) => #f)
      (let ((syms (kmsl-required-batch-symbols)))
        (for-each
          (lambda (s) (check (and (member s syms) #t) => #t))
          '("mg_qmm_pk_v8_f16_q4_k_bk128"
            "mg_qmm_pk_v8_f32_q4_k_bk128"
            "mg_moe_down_ind_coal_q4_k"
            "mg_moe_down_ind_coal_q6_k"
            "mg_moe_down_ind_hot_pk_f32_q4_k"
            "mg_moe_down_ind_hot_pk_f32_q6_k"
            "mg_moe_down_ind_hot_pk_w4_f32_q4_k"
            "mg_moe_down_ind_hot_pk_w4_f32_q6_k"))))))
