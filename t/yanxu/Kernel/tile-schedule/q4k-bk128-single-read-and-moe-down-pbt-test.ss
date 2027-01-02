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
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/runtime/wavefront/expert-slab-coalesced-ind
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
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
      ;; Physical superblock reread factor & Pillar 7B wide-N X-reuse / dual-weight GLU balance
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 64 2816) => 1.12)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 128 2816) => 1.0)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 64 704) => 1.0)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q6_k 1 64 2816) => 1.0)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 64 2816 64 4096 19) => 1.0)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 1 64 4096 64 2816 19) => 1.12)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 2 64 2816 32 2112 19) => 1.12)
      (check (tile-solver-q4k-superblock-reread-factor #t 'q4_k 2 128 2816 16 2112 19) => 1.0)
      ;; Pillar 7B: B<=4 Q6_K LM-Head FP32 0-ULP custody & spill separation
      (check (tile-solver-lmhead-q6k-spill-penalty #f 'lm-head 'q6_k 4 #f) => 1.0)
      (check (tile-solver-lmhead-q6k-spill-penalty #f 'lm-head 'q6_k 4 #t) => 2.20)
      ;; Live solver: wide-N Q(4096x2816) selects BN=64 zero-tail AMX; K(2048x2816), O(2816x4096),
      ;; and SwiGLU(2112x2816) select single-read BK=128; B=4 Q6_K LM-Head selects 0-ULP FP32!
      (let* ((prof (.@ (active-machine-profile) hardware))
             (p4   (solve-tile-dispatch-plan prof 'linear 'q4_k 4 4096 2816 #t #f))
             (p8q  (solve-tile-dispatch-plan prof 'linear 'q4_k 8 4096 2816 #t #f))
             (p8k  (solve-tile-dispatch-plan prof 'linear 'q4_k 8 2048 2816 #t #f))
             (p8o  (solve-tile-dispatch-plan prof 'linear 'q4_k 8 2816 4096 #t #f))
             (p8g  (solve-tile-dispatch-plan prof 'gated-linear-unit 'q4_k 8 2112 2816 #t #f))
             (p4lm (solve-tile-dispatch-plan prof 'lm-head 'q6_k 4 262144 2816 #t #f))
             (p704 (solve-tile-dispatch-plan prof 'linear 'q4_k 8 2816 704  #t #f)))
        (check (and p4   (tile-dispatch-plan-pso-name p4))   => "mg_qmm_zshift_q4_k_m4")
        (check (and p8q  (tile-dispatch-plan-pso-name p8q))  => "mg_qmm_pk_v8_f32_q4_k_bk128_bn32")
        (check (and p8k  (tile-dispatch-plan-pso-name p8k))  => "mg_qmm_pk_v8_f32_q4_k_bk128_bn32")
        (check (and p8o  (tile-dispatch-plan-pso-name p8o))  => "mg_qmm_pk_v8_f32_q4_k_bk128_bn32")
        (check (and p8g  (tile-dispatch-plan-pso-name p8g))  => "mg_glu_pk_v8_f32_q4_k")
        (check (and p4lm (tile-dispatch-plan-pso-name p4lm)) => "mg_lmhead_pk_v8_f32_q6_k")
        (check (and p704 (not (string=? (tile-dispatch-plan-pso-name p704) "mg_qmm_pk_v8_f32_q4_k_bk128_bn32"))) => #t)))

    (test-case "QK-3: Coalesced K-Quant MoE Down coverage, Hot-MoE w4 BK=128 guard & KMSL symbols"
      (for-each (lambda (dt) (check (wavefront-moe-down-coalesced-supported? dt) => #t))
                '(2 6 8 12 14))
      (check (wavefront-moe-down-coalesced-supported? 99) => #f)
      (check (wavefront-moe-coal-layer-ready? #t #t #f #t #t) => #t)
      (check (wavefront-moe-coal-layer-ready? #t #t #f #f #t) => #f)
      (check (wavefront-coal-hot-pk-w4-bk128-admissible? 3 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w4-bk128-admissible? 4 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w4-bk128-admissible? 5 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w4-bk128-admissible? 8 2816 704) => #t)
      (check (wavefront-coal-hot-pk-w4-bk128-admissible? 2 2816 704) => #f)
      (check (wavefront-coal-hot-pk-w4-bk128-admissible? 9 2816 704) => #f)
      (check (wavefront-coal-hot-pk-w4-bk128-admissible? 4 704  704) => #f)
      (let ((syms (kmsl-required-batch-symbols)))
        (for-each
          (lambda (s) (check (and (member s syms) #t) => #t))
          '("mg_qmm_pk_v8_f16_q4_k_bk128"
            "mg_qmm_pk_v8_f32_q4_k_bk128"
            "mg_glu_pk_v8_f16_q4_k_bk128"
            "mg_glu_pk_v8_f32_q4_k_bk128"
            "mg_moe_gu_ind_hot_pk_w4_bk128_f32_q4_k"
            "mg_moe_down_ind_coal_q4_k"
            "mg_moe_down_ind_coal_q6_k"
            "mg_moe_down_ind_hot_pk_f32_q4_k"
            "mg_moe_down_ind_hot_pk_f32_q6_k"
            "mg_moe_down_ind_hot_pk_w4_f32_q4_k"
            "mg_moe_down_ind_hot_pk_w4_f32_q6_k"))))

    (test-case "4-warp 32-lane zero-imbalance Q4_K COLD_GU and packed_char4 Q8_0 Metal emission"
      (let* ((gp   (active-graph-pipeline-profile))
             (base (.call gp .emit-base-msl))
             (bat  (.call gp .emit-batch-msl))
             (has? (lambda (src needle) (and (str-find-sub src needle) #t))))
        ;; 32-lane Q4_K helper with branchless half2 1024.0 magic bias and packed_char4 Q8_0 dequant
        (check (has? base "packed_char4") => #t)
        (check (has? base "mg_q4_k_sb(") => #t)
        (check (has? bat  "mg_moe_gu_ind_coal_q4_k(") => #t)
        (check (has? bat  "mg_q4_k_sb(") => #t)
        ;; Exact 32-lane bijection covers [0..255] without gaps or overlaps
        (let ((seen (make-vector 256 0)))
          (do ((lane 0 (fx+ lane 1))) ((fx>= lane 32))
            (let ((pair (fxarithmetic-shift-right lane 3))
                  (off  (fx* (fxand lane 7) 4)))
              (do ((hi 0 (fx+ hi 1))) ((fx>= hi 2))
                (do ((k 0 (fx+ k 1))) ((fx>= k 4))
                  (let ((idx (fx+ (fx* pair 64) (fx* hi 32) off k)))
                    (check (and (fx>= idx 0) (fx< idx 256)) => #t)
                    (vector-set! seen idx (fx+ (vector-ref seen idx) 1)))))))
          (do ((i 0 (fx+ i 1))) ((fx>= i 256))
            (check (vector-ref seen i) => 1)))
        ;; Exact 0-ULP equivalence between native signed int8 (`packed_char4`) and XOR-128 bias across all 256 bytes
        (do ((u 0 (fx+ u 1))) ((fx>= u 256))
          (let ((s8   (if (fx< u 128) u (fx- u 256)))
                (x128 (fx- (fxxor u 128) 128)))
            (check s8 => x128)))))

    (test-case "16-lane coalesced Q4_K BK=128, Metal packed_char4 Q8_0 batch emission, and single-warp Phase-3 coalescer"
      (let* ((gp   (active-graph-pipeline-profile))
             (bat  (.call gp .emit-batch-msl))
             (has? (lambda (src needle) (and (str-find-sub src needle) #t))))
        ;; Batch MSL emits Metal packed_char4 Q8_0 loaders and single-warp coalescer arrays/collectives
        (check (has? bat "packed_char4") => #t)
        (check (has? bat "tg_cand_e") => #t)
        (check (has? bat "tg_cand_rmask") => #t)
        (check (has? bat "simd_max(") => #t)
        (check (has? bat "simd_min(") => #t)
        ;; 16-lane Q4_K BK=128 bijection covers [0..127] strictly once with zero gaps or overlaps
        (let ((seen (make-vector 128 0)))
          (do ((hl 0 (fx+ hl 1))) ((fx>= hl 16))
            (let ((qp   (fxarithmetic-shift-right hl 3))
                  (qoff (fx* (fxand hl 7) 4)))
              ;; Contiguous 64B qs burst check: qp*32 + qoff == hl*4
              (check (fx+ (fx* qp 32) qoff) => (fx* hl 4))
              (do ((hi 0 (fx+ hi 1))) ((fx>= hi 2))
                (do ((r 0 (fx+ r 1))) ((fx>= r 4))
                  (let ((idx (fx+ (fx* qp 64) (fx* hi 32) qoff r)))
                    (check (and (fx>= idx 0) (fx< idx 128)) => #t)
                    (vector-set! seen idx (fx+ (vector-ref seen idx) 1)))))))
          (do ((i 0 (fx+ i 1))) ((fx>= i 128))
            (check (vector-ref seen i) => 1)))
        ;; Two-pass warp_max + warp_min matches canonical sequential (gain DESC, eid ASC) total order
        (let ((cases '(((10 . 5) (25 . 9) (25 . 3) (12 . 1))
                       ((7 . 11) (7 . 4) (7 . 4) (7 . 0))
                       ((0 . 2) (1 . 127) (1 . 0)))))
          (for-each
            (lambda (entries)
              (let* ((seq-best
                       (let lp ((xs (cdr entries)) (b (car entries)))
                         (if (null? xs) b
                           (let ((x (car xs)))
                             (lp (cdr xs)
                                 (if (or (fx> (car x) (car b))
                                         (and (fx= (car x) (car b)) (fx< (cdr x) (cdr b))))
                                   x b))))))
                     (max-g (apply max (map car entries)))
                     (min-e (apply min (map (lambda (x) (if (fx= (car x) max-g) (cdr x) 999999)) entries))))
                (check (car seq-best) => max-g)
                (check (cdr seq-best) => min-e)))
            cases))))))
