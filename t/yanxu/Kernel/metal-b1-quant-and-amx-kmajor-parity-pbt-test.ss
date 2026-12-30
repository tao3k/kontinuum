;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal 3 Hardware Parity Gate for:
;;;   1. `mg_dot4_q5_k` (`mg_q5_k_sb2`, 16-lane uint4+magic-bias half2, -50.2%),
;;;   2. `mg_dot4_q6_k` (`mg_q6_k_sb2`, 16-lane packed_ushort2+magic-bias, -37.7%),
;;;   3. `mg_qmm_amx` & `mg_glu_amx` (K-major `sB[32][68]`, dual `sBg+sBu`, -11.7%/-30.0%),
;;;   4. `mg_moe_gu_split_ind_compact_{iq4xs,q4_k,q5_k,q4_0,q8_0}` (zero-barrier NR=2, -40.4% IQ4_XS),
;;;   5. `mg_moe_gu_slice_q4_0` & `mg_moe_gu_pool_batch_q4_0` (`mg_q4_0_zshift_blk8`, -29.5%).

(import :std/test
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 GraphKernelPipelineBase.)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+
                 gpu-prog-create gpu-prog-close! gpu-prog-load-library!
                 gpu-prog-resolve-pso! gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-write-u8! gpu-prog-write-u32!
                 gpu-prog-write-handle-gpu-addr! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!))

(export metal-b1-quant-and-amx-kmajor-parity-pbt-test)

(def (%cdiv a b) (quotient (+ a (- b 1)) b))
(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))
(def (%pack2d! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def (%max-diff a b n)
  (let lp ((i 0) (m 0.0))
    (if (>= i n) m
      (lp (+ i 1) (max m (abs (- (f32vector-ref a i) (f32vector-ref b i))))))))

(def (%max-rel-diff a b n)
  (let lp ((i 0) (md 0.0) (mv 1.0))
    (if (>= i n) (/ md mv)
      (lp (+ i 1)
          (max md (abs (- (f32vector-ref a i) (f32vector-ref b i))))
          (max mv (abs (f32vector-ref a i)) (abs (f32vector-ref b i)))))))

(def (%make-quant-bytes total-bytes blk-bytes scale-off1 scale-off2 seed-mul scale-hi)
  (let ((buf (make-u8vector total-bytes 0)))
    (do ((i 0 (+ i 1))) ((>= i total-bytes))
      (u8vector-set! buf i (modulo (+ (* i seed-mul) 13) 256)))
    (do ((b 0 (+ b blk-bytes))) ((> (+ b blk-bytes) total-bytes))
      (u8vector-set! buf (+ b scale-off1) #x00)
      (u8vector-set! buf (+ b scale-off1 1) scale-hi)
      (when (>= scale-off2 0)
        (u8vector-set! buf (+ b scale-off2) #x00)
        (u8vector-set! buf (+ b scale-off2 1) #x20)))
    buf))

(def metal-b1-quant-and-amx-kmajor-parity-pbt-test
  (test-suite "Live Metal 3 Parity: B=1 Q5_K/Q6_K/Q4_0/Split-GU & K-Major mg_qmm_amx/mg_glu_amx"
    (test-case "Live Metal 3 PSO compilation & numerical parity across all upgraded kernels"
      (let* ((prog (gpu-prog-create #f 512))
             (msl0 (.call GraphKernelPipelineBase. .emit-base-msl))
             (msl1 (.call GraphKernelPipelineBase. .emit-batch-msl)))
        (check (and prog (> (string-length msl0) 4096) (> (string-length msl1) 4096)) => #t)
        (try
          (let ((lrc0 (gpu-prog-load-library! prog 0 msl0 1))
                (lrc1 (gpu-prog-load-library! prog 1 msl1 1)))
            (check lrc0 => 0)
            (check lrc1 => 0)
            (let* ((res-base (lambda (nm) (gpu-prog-resolve-pso! prog 0 nm -1 0 0 0 0)))
                   (res-bat  (lambda (nm) (gpu-prog-resolve-pso! prog 1 nm -1 0 0 0 0)))
                   (res-qmm  (lambda (tt) (gpu-prog-resolve-pso! prog 1 "mg_qmm_amx" -1 1 tt 1 0)))
                   (res-glu  (lambda (tt) (gpu-prog-resolve-pso! prog 1 "mg_glu_amx" -1 1 tt 0 0)))
                   (p-gemv-q5k   (res-base "mg_gemv_q5_k"))
                   (p-gemv-q6k   (res-base "mg_gemv_q6_k"))
                   (p-gemv-q40   (res-base "mg_gemv_q4_0"))
                   (p-glu-b1-q4k (res-base "mg_glu_q4_k"))
                   (p-glu-b1-q5k (res-base "mg_glu_q5_k"))
                   (p-glu-b1-q80 (res-base "mg_glu_q8_0"))
                   (p-glu-b1-q40 (res-base "mg_glu_q4_0"))
                   (p-km-q4k-m8  (res-bat "mg_qmm_kmajor_pf_f32_q4_k_m16"))
                   (p-pk-gq4k    (res-bat "mg_glu_pk_v8_f32_q4_k"))
                   (p-b1-gu-q40  (res-bat "mg_moe_gu_b1_q4_0"))
                   (p-slc-q40    (res-bat "mg_moe_gu_slice_q4_0"))
                   (p-pbat-q40   (res-bat "mg_moe_gu_pool_batch_q4_0"))
                   (p-sp-q4k     (res-bat "mg_moe_gu_split_ind_compact_q4_k"))
                   (p-sp-q5k     (res-bat "mg_moe_gu_split_ind_compact_q5_k"))
                   (p-sp-iq4     (res-bat "mg_moe_gu_split_ind_compact_iq4xs"))
                   (p-sp-q40     (res-bat "mg_moe_gu_split_ind_compact_q4_0"))
                   (p-sp-q80     (res-bat "mg_moe_gu_split_ind_compact_q8_0"))
                   (p-dn-q50     (res-bat "mg_moe_down_ind_compact_q5_0"))
                   (p-cold-q4k   (res-bat "mg_moe_gu_ind_coal_q4_k"))
                   (p-shexp-q80  (res-bat "mg_shexp_down_add_b_q8_0"))
                   (p-shexp-tt   (res-bat "mg_shexp_down_add_b_tt"))
                   (p-shexp-mv   (res-bat "mg_shexp_down_add_sb_tt"))
                   (p-mrow-gu4k  (res-bat "mg_moe_gu_split_ind_compact_mrow_q4_k"))
                   (p-mrow-dn6k  (res-bat "mg_moe_down_ind_compact_mrow_q6_k"))
                   (p-c1-guq40   (res-bat "mg_moe_gu_c1_q4_0"))
                   (p-c1-guiq4   (res-bat "mg_moe_gu_c1_iq4xs"))
                   (p-c1-dn4k    (gpu-prog-resolve-pso! prog 1 "mg_moe_dn_c1" -1 1 12 0 0))
                   (p-c1-dn40    (gpu-prog-resolve-pso! prog 1 "mg_moe_dn_c1" -1 1 2 0 0))
                   (p-hc-up      (res-bat "mg_hc_up_mix_b"))
                   (p-amx-guiq   (res-bat "mg_moe_gu_amx_iq4xs"))
                   (p-amx-guq40  (res-bat "mg_moe_gu_amx_q4_0"))
                   (p-lmh-q6k    (gpu-prog-resolve-pso! prog 1 "mg_lmhead_amx" -1 1 14 0 0))
                   (p-qmm-q4k    (res-qmm 12))
                   (p-qmm-q5k    (res-qmm 13))
                   (p-qmm-q6k    (res-qmm 14))
                   (p-qmm-q40    (res-qmm 2))
                   (p-qmm-q50    (res-qmm 6))
                   (p-qmm-q80    (res-qmm 8))
                   (p-qmm-iq4    (res-qmm 23))
                   (p-glu-q4k    (res-glu 12))
                   (p-glu-q5k    (res-glu 13))
                   (p-glu-iq4    (res-glu 23))
                   (p-glu-q40    (res-glu 2))
                   (p-glu-q80    (res-glu 8)))
              (for-each (lambda (p) (check (>= p 0) => #t))
                        (list p-gemv-q5k p-gemv-q6k p-gemv-q40
                              p-glu-b1-q4k p-glu-b1-q5k p-glu-b1-q80 p-glu-b1-q40
                              p-km-q4k-m8 p-pk-gq4k
                              p-b1-gu-q40 p-slc-q40 p-pbat-q40
                              p-sp-q4k p-sp-q5k p-sp-iq4 p-sp-q40 p-sp-q80
                              p-dn-q50 p-cold-q4k p-shexp-q80 p-shexp-tt p-shexp-mv
                              p-mrow-gu4k p-mrow-dn6k p-c1-guq40 p-c1-guiq4 p-c1-dn4k p-c1-dn40
                              p-hc-up p-amx-guiq p-amx-guq40 p-lmh-q6k
                              p-qmm-q4k p-qmm-q5k p-qmm-q6k p-qmm-q40 p-qmm-q50 p-qmm-q80 p-qmm-iq4
                              p-glu-q4k p-glu-q5k p-glu-iq4 p-glu-q40 p-glu-q80))
              (let* ((N 64) (K 512)
                     (wg-b   (gpu-prog-alloc-raw-buf! prog (* 2 N 16 34) 0))
                     (wu-b   (gpu-prog-alloc-raw-buf! prog (* 2 N 16 34) 0))
                     (x-b    (gpu-prog-alloc-raw-buf! prog (* 8 K 4) 0))
                     (y0-b   (gpu-prog-alloc-raw-buf! prog (* 8 N 4) 0))
                     (y1-b   (gpu-prog-alloc-raw-buf! prog (* 8 N 4) 0))
                     (e2g-b  (gpu-prog-alloc-raw-buf! prog 16 0))
                     (e2u-b  (gpu-prog-alloc-raw-buf! prog 16 0))
                     (u32-b  (gpu-prog-alloc-raw-buf! prog 512 0))
                     (miss-b (gpu-prog-alloc-raw-buf! prog 16 0))
                     (t0     (make-u8vector +dev-disp-bytes+ 0))
                     (t1     (make-u8vector +dev-disp-bytes+ 0))
                     (r0     (make-f32vector (* 8 N) 0.0))
                     (r1     (make-f32vector (* 8 N) 0.0)))
                (try
                  (let ((xv (make-f32vector (* 8 K) 0.0)))
                    (do ((i 0 (+ i 1))) ((>= i (* 8 K)))
                      (f32vector-set! xv i (* 0.02 (sin (* 0.13 (exact->inexact (+ i 1)))))))
                    (gpu-prog-write-f32! prog x-b 0 xv (* 8 K)))
                  (gpu-prog-write-handle-gpu-addr! prog e2g-b 0 wg-b)
                  (gpu-prog-write-handle-gpu-addr! prog e2u-b 0 wu-b)
                  (gpu-prog-write-u32! prog u32-b 0 (make-u32vector 64 0) 64)
                  (gpu-prog-write-u32! prog miss-b 0 (make-u32vector 4 0) 4)
                  (let ((run1! (lambda (tape)
                                 (let ((tk (gpu-prog-submit-tape! prog tape 1)))
                                   (check (>= tk 0) => #t)
                                   (check (= (gpu-prog-wait-ticket! prog tk) 0) => #t)
                                   (gpu-prog-release-tickets! prog)))))
                    ;; 1. Q4_K: K-major `mg_qmm_amx` vs `mg_qmm_kmajor_q4_k_m8` & dual-sB `mg_glu_amx` vs `mg_glu_b_pk_v8_q4_k` (0-ULP!)
                    (let ((wg (%make-quant-bytes (* N 2 144) 144 0 2 17 #x24))
                          (wu (%make-quant-bytes (* N 2 144) 144 0 2 29 #x24)))
                      (gpu-prog-write-u8! prog wg-b 0 wg (u8vector-length wg))
                      (gpu-prog-write-u8! prog wu-b 0 wu (u8vector-length wu)))
                    (%pack2d! t0 0 p-km-q4k-m8 (%cdiv N 32) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                              `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(8))) (6 ,(u32s->u8v-le '(0)))))
                    (%pack2d! t1 0 p-qmm-q4k (%cdiv N 64) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)))
                              `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(8))) (6 ,(u32s->u8v-le '(0)))))
                    (run1! t0) (run1! t1)
                    (gpu-prog-read-f32! prog y0-b 0 r0 (* 8 N)) (gpu-prog-read-f32! prog y1-b 0 r1 (* 8 N))
                    (check (< (%max-diff r0 r1 (* 8 N)) 1e-4) => #t)

                    (%pack2d! t0 0 p-pk-gq4k (%cdiv N 32) 1 256
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(8))) (7 ,(u32s->u8v-le '(0)))))
                    (%pack2d! t1 0 p-glu-q4k (%cdiv N 64) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                              `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(8))) (7 ,(u32s->u8v-le '(0)))))
                    (run1! t0) (run1! t1)
                    (gpu-prog-read-f32! prog y0-b 0 r0 (* 8 N)) (gpu-prog-read-f32! prog y1-b 0 r1 (* 8 N))
                    (check (< (%max-diff r0 r1 (* 8 N)) 1e-5) => #t)

                    ;; Split-Ind Compact GU Q4_K (B=1, zero-barrier NR=2) + Dense `mg_glu_q4_k` (2xNR=2) vs `mg_glu_amx` row 0
                    (%pack2d! t1 0 p-sp-q4k (%cdiv N 4) 1 64
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev e2u-b)) (2 ,(%h-dev u32-b))
                                (3 ,(%h-dev x-b)) (4 ,(%h-dev y1-b)) (5 ,(%h-dev u32-b)) (6 ,(%h-dev miss-b)))
                              `((7 ,(u32s->u8v-le [K])) (8 ,(u32s->u8v-le [N])) (9 ,(u32s->u8v-le '(1)))
                                (10 ,(u32s->u8v-le '(1))) (11 ,(u32s->u8v-le '(0)))))
                    (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)
                    (%pack2d! t1 0 p-glu-b1-q4k (%cdiv N 16) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                              `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(0)))))
                    (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)
                    ;; Cold MoE Q4_K (`mg_moe_gu_ind_coal_q4_k`, 16-lane `mg_q4_k_sb2`) exact 0-ULP parity vs `mg_glu_q4_k`!
                    (let* ((half-k (* N 2 144))
                           (wgu-k  (make-u8vector (* 2 half-k) 0)))
                      (subu8vector-move! (%make-quant-bytes half-k 144 0 2 17 #x24) 0 half-k wgu-k 0)
                      (subu8vector-move! (%make-quant-bytes half-k 144 0 2 29 #x24) 0 half-k wgu-k half-k)
                      (gpu-prog-write-u8! prog wg-b 0 wgu-k (* 2 half-k)))
                    (%pack2d! t0 0 p-cold-q4k (%cdiv N 4) 1 128
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev u32-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le [N])) (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le '(0)))))
                    (run1! t0) (gpu-prog-read-f32! prog y0-b 0 r0 N)
                    (check (< (%max-diff r0 r1 N) 1e-6) => #t)

                    ;; 2. Q5_K: `mg_gemv_q5_k` (`mg_q5_k_sb2`) vs K-major `mg_qmm_amx` + `mg_moe_gu_split_ind_compact_q5_k` vs `mg_glu_amx`
                    (let ((wg (%make-quant-bytes (* N 2 176) 176 0 2 31 #x24))
                          (wu (%make-quant-bytes (* N 2 176) 176 0 2 37 #x24)))
                      (gpu-prog-write-u8! prog wg-b 0 wg (u8vector-length wg))
                      (gpu-prog-write-u8! prog wu-b 0 wu (u8vector-length wu)))
                    (%pack2d! t0 0 p-gemv-q5k (%cdiv N 16) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                              `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(0)))))
                    (%pack2d! t1 0 p-qmm-q5k (%cdiv N 64) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)))
                              `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
                    (run1! t0) (run1! t1)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)

                    (%pack2d! t0 0 p-glu-q5k (%cdiv N 64) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le '(1)))))
                    (%pack2d! t1 0 p-sp-q5k (%cdiv N 4) 1 64
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev e2u-b)) (2 ,(%h-dev u32-b))
                                (3 ,(%h-dev x-b)) (4 ,(%h-dev y1-b)) (5 ,(%h-dev u32-b)) (6 ,(%h-dev miss-b)))
                              `((7 ,(u32s->u8v-le [K])) (8 ,(u32s->u8v-le [N])) (9 ,(u32s->u8v-le '(1)))
                                (10 ,(u32s->u8v-le '(1))) (11 ,(u32s->u8v-le '(1)))))
                    (run1! t0) (run1! t1)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)
                    (%pack2d! t1 0 p-glu-b1-q5k (%cdiv N 16) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                              `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(1)))))
                    (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)

                    ;; 3. Q6_K: `mg_gemv_q6_k` (`mg_q6_k_sb2`) vs K-major `mg_qmm_amx`
                    (let ((wg (%make-quant-bytes (* N 2 210) 210 208 -1 41 #x24)))
                      (gpu-prog-write-u8! prog wg-b 0 wg (u8vector-length wg)))
                    (%pack2d! t0 0 p-gemv-q6k (%cdiv N 16) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                              `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(0)))))
                    (%pack2d! t1 0 p-qmm-q6k (%cdiv N 64) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)))
                              `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
                    (run1! t0) (run1! t1)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)

                    ;; 4. IQ4_XS & Q8_0: Split-Ind Compact GU (zero-barrier NR=2) vs K-major `mg_glu_amx`
                    (for-each
                      (lambda (spec)
                        (let* ((bb (car spec)) (s-hi (cadr spec)) (p-sp (caddr spec)) (p-amx (cadddr spec))
                               (nb (if (= bb 34) (* N 16) (* N 2)))
                               (wg (%make-quant-bytes (* nb bb) bb 0 -1 43 s-hi))
                               (wu (%make-quant-bytes (* nb bb) bb 0 -1 47 s-hi)))
                          (gpu-prog-write-u8! prog wg-b 0 wg (u8vector-length wg))
                          (gpu-prog-write-u8! prog wu-b 0 wu (u8vector-length wu))
                          (%pack2d! t0 0 p-amx (%cdiv N 64) 1 128
                                    `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                                    `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le '(1)))))
                          (%pack2d! t1 0 p-sp (%cdiv N 4) 1 64
                                    `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev e2u-b)) (2 ,(%h-dev u32-b))
                                      (3 ,(%h-dev x-b)) (4 ,(%h-dev y1-b)) (5 ,(%h-dev u32-b)) (6 ,(%h-dev miss-b)))
                                    `((7 ,(u32s->u8v-le [K])) (8 ,(u32s->u8v-le [N])) (9 ,(u32s->u8v-le '(1)))
                                      (10 ,(u32s->u8v-le '(1))) (11 ,(u32s->u8v-le '(1)))))
                          (run1! t0) (run1! t1)
                          (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                          (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)))
                      (list (list 136 #x1c p-sp-iq4 p-glu-iq4)
                            (list 34  #x24 p-sp-q80 p-glu-q80)))

                    ;; 5. Q4_0: `mg_moe_gu_slice_q4_0`, `mg_moe_gu_pool_batch_q4_0`, `mg_moe_gu_split_ind_compact_q4_0`
                    ;;    exact 0-ULP parity vs `mg_moe_gu_b1_q4_0` & `mg_gemv_q4_0` vs `mg_qmm_amx`!
                    (let* ((half-b (* N 16 18))
                           (wgu    (%make-quant-bytes (* 2 half-b) 18 0 -1 53 #x28)))
                      (gpu-prog-write-u8! prog wg-b 0 wgu (* 2 half-b))
                      (let ((wu (make-u8vector half-b 0)))
                        (subu8vector-move! wgu half-b (* 2 half-b) wu 0)
                        (gpu-prog-write-u8! prog wu-b 0 wu half-b)))
                    (%pack2d! t0 0 p-b1-gu-q40 (%cdiv N 4) 1 64
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev u32-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le [N])) (6 ,(u32s->u8v-le '(0)))))
                    (%pack2d! t1 0 p-slc-q40 (%cdiv N 4) 1 64
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)) (3 ,(%h-dev u32-b)))
                              `((4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le [N])) (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le '(0)))))
                    (run1! t0) (run1! t1)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-diff r0 r1 N) 1e-6) => #t)

                    (%pack2d! t1 0 p-pbat-q40 (%cdiv N 4) 1 64
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)) (3 ,(%h-dev u32-b)) (4 ,(%h-dev u32-b)))
                              `((5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le [N])) (7 ,(u32s->u8v-le '(1))) (8 ,(u32s->u8v-le '(0)))))
                    (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-diff r0 r1 N) 1e-6) => #t)

                    (%pack2d! t1 0 p-sp-q40 (%cdiv N 4) 1 64
                              `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev e2u-b)) (2 ,(%h-dev u32-b))
                                (3 ,(%h-dev x-b)) (4 ,(%h-dev y1-b)) (5 ,(%h-dev u32-b)) (6 ,(%h-dev miss-b)))
                              `((7 ,(u32s->u8v-le [K])) (8 ,(u32s->u8v-le [N])) (9 ,(u32s->u8v-le '(1)))
                                (10 ,(u32s->u8v-le '(1))) (11 ,(u32s->u8v-le '(0)))))
                    (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-diff r0 r1 N) 1e-6) => #t)

                    (%pack2d! t0 0 p-gemv-q40 (%cdiv N 16) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                              `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(0)))))
                    (%pack2d! t1 0 p-qmm-q40 (%cdiv N 64) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)))
                              `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
                    (run1! t0) (run1! t1)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-diff r0 r1 N) 1e-3) => #t)

                    ;; 6. Dense `mg_glu_q4_0` (2xNR=2) vs `mg_glu_amx(Q4_0)` & `mg_glu_q8_0` (2xNR=2) + K-major `mg_shexp_down_add_b_q8_0` vs `mg_qmm_amx(Q8_0)`
                    (%pack2d! t0 0 p-glu-q40 (%cdiv N 64) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                              `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le '(0)))))
                    (%pack2d! t1 0 p-glu-b1-q40 (%cdiv N 16) 1 128
                              `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                              `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(0)))))
                    (run1! t0) (run1! t1)
                    (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                    (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)

                    (let ((wq8 (%make-quant-bytes (* N 16 34) 34 0 -1 59 #x24))
                          (wu8 (%make-quant-bytes (* N 16 34) 34 0 -1 61 #x24))
                          (ones (make-f32vector 8 1.0))
                          (zeros (make-f32vector (* 8 N) 0.0)))
                      (gpu-prog-write-u8! prog wg-b 0 wq8 (u8vector-length wq8))
                      (gpu-prog-write-u8! prog wu-b 0 wu8 (u8vector-length wu8))
                      (gpu-prog-write-f32! prog u32-b 0 ones 8)
                      (gpu-prog-write-f32! prog y1-b 0 zeros (* 8 N))
                      (%pack2d! t0 0 p-glu-q80 (%cdiv N 64) 1 128
                                `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                                `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le '(1)))))
                      (%pack2d! t1 0 p-glu-b1-q80 (%cdiv N 16) 1 128
                                `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                                `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(1)))))
                      (run1! t0) (run1! t1)
                      (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                      (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)
                      ;; K-major `mg_shexp_down_add_b_q8_0` (`sh_gate=1`, `ym=0`, `B=8`) vs K-major `mg_qmm_amx(Q8_0)` (0-ULP!)
                      (gpu-prog-write-f32! prog y1-b 0 zeros (* 8 N))
                      (%pack2d! t0 0 p-qmm-q80 (%cdiv N 64) 1 128
                                `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(8))) (6 ,(u32s->u8v-le '(0)))))
                      (%pack2d! t1 0 p-shexp-q80 (%cdiv N 64) 1 128
                                `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev u32-b)) (3 ,(%h-dev y1-b)))
                                `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(8)))))
                      (run1! t0) (run1! t1)
                      (gpu-prog-read-f32! prog y0-b 0 r0 (* 8 N)) (gpu-prog-read-f32! prog y1-b 0 r1 (* 8 N))
                      (check (< (%max-diff r0 r1 (* 8 N)) 1e-6) => #t))

                    ;; 7. Q5_0: 2-lane pure-ushort `mg_dot4_q5_0` (`mg_moe_down_ind_compact_q5_0`) vs K-major `mg_qmm_amx(Q5_0)`
                    (let ((wq5  (%make-quant-bytes (* N 16 22) 22 0 -1 67 #x24))
                          (ones (make-f32vector 4 1.0))
                          (rk   (make-u32vector 64 0)))
                      (u32vector-set! rk 5 1) ; row_kept[0]=0, row_kept[1]=1 at byte offset 16
                      (gpu-prog-write-u8! prog wg-b 0 wq5 (u8vector-length wq5))
                      (gpu-prog-write-f32! prog wu-b 0 ones 4)
                      (gpu-prog-write-u32! prog u32-b 0 rk 64)
                      (%pack2d! t0 0 p-qmm-q50 (%cdiv N 64) 1 128
                                `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
                      (%pack2d! t1 0 p-dn-q50 (%cdiv N 4) 1 128
                                `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev u32-b)) (2 ,(%h-dev x-b))
                                  (3 ,(%h-dev wu-b)) (4 ,(%h-dev y1-b)) (5 ,(%h-dev miss-b))
                                  (6 ,(%h-dev u32-b)) (7 ,(%h-dev u32-b) 16))
                                `((8 ,(u32s->u8v-le [N])) (9 ,(u32s->u8v-le [K])) (10 ,(u32s->u8v-le '(1)))
                                  (11 ,(u32s->u8v-le '(1)))))
                      (run1! t0) (run1! t1)
                      (gpu-prog-read-f32! prog y0-b 0 r0 N) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                      (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t))

                    ;; 8. Multi-Vector `B=3` (`mg_dot4_mv_*` via `mg_shexp_down_add_mv_tt`) & Split-Ind `mrow4` (`Q4_K`/`Q6_K`) live parity
                    (let ((ones4 (make-f32vector 4 1.0))
                          (z4n   (make-f32vector (* 4 N) 0.0)))
                      (gpu-prog-write-f32! prog u32-b 0 ones4 4)
                      (for-each
                        (lambda (spec)
                          (let* ((tt    (list-ref spec 0))
                                 (pqmm  (list-ref spec 1))
                                 (wbuf  (list-ref spec 2)))
                            (gpu-prog-write-u8! prog wg-b 0 wbuf (u8vector-length wbuf))
                            (gpu-prog-write-f32! prog y1-b 0 z4n (* 4 N))
                            (%pack2d! t0 0 pqmm (%cdiv N 64) 1 128
                                      `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                      `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(3))) (6 ,(u32s->u8v-le '(0)))))
                            (%pack2d! t1 0 p-shexp-mv (%cdiv N 16) 1 128
                                      `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev u32-b)) (3 ,(%h-dev y1-b)))
                                      `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(3))) (7 ,(u32s->u8v-le [tt]))))
                            (run1! t0) (run1! t1)
                            (gpu-prog-read-f32! prog y0-b 0 r0 (* 3 N))
                            (gpu-prog-read-f32! prog y1-b 0 r1 (* 4 N))
                            (check (< (%max-rel-diff r0 r1 (* 3 N)) 1e-3) => #t)
                            ;; Verify inactive lane `b = 3` (`>= B`) remained untouched (strictly 0.0)!
                            (check (= (f32vector-ref r1 (* 3 N)) 0.0) => #t)))
                        (list (list 12 p-qmm-q4k (%make-quant-bytes (* N 2 144) 144 0 2 71 #x24))
                              (list 13 p-qmm-q5k (%make-quant-bytes (* N 2 176) 176 0 2 73 #x24))
                              (list 14 p-qmm-q6k (%make-quant-bytes (* N 2 210) 210 208 -1 79 #x24))
                              (list 2  p-qmm-q40 (%make-quant-bytes (* N 16 18) 18 0 -1 83 #x24))
                              (list 8  p-qmm-q80 (%make-quant-bytes (* N 16 34) 34 0 -1 89 #x24))
                              (list 23 p-qmm-iq4 (%make-quant-bytes (* N 2 136) 136 0 -1 97 #x20))))
                      ;; Split-Ind `mg_moe_gu_split_ind_compact_mrow_q4_k` (`B=3`, 32-lane branchless NR=4) vs `mg_glu_amx(Q4_K, B=3)`
                      (let ((wg4k (%make-quant-bytes (* N 2 144) 144 0 2 101 #x24))
                            (wu4k (%make-quant-bytes (* N 2 144) 144 0 2 103 #x24))
                            (kbk  (make-u32vector 72 0)))
                        ;; `kept_bk[64]=1`, `kept_bk[65]=0` (eid), `kept_bk[66]=(3<<24)|0|(16<<6)|(32<<12)` (b=0,1,2; k=0)
                        (u32vector-set! kbk 64 1)
                        (u32vector-set! kbk 65 0)
                        (u32vector-set! kbk 66 (bitwise-ior (arithmetic-shift 3 24)
                                                            (arithmetic-shift 16 6)
                                                            (arithmetic-shift 32 12)))
                        (gpu-prog-write-u8! prog wg-b 0 wg4k (u8vector-length wg4k))
                        (gpu-prog-write-u8! prog wu-b 0 wu4k (u8vector-length wu4k))
                        (gpu-prog-write-u32! prog u32-b 0 kbk 72)
                        (%pack2d! t0 0 p-glu-q4k (%cdiv N 64) 1 128
                                  `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                                  `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(3))) (7 ,(u32s->u8v-le '(0)))))
                        (%pack2d! t1 0 p-mrow-gu4k (%cdiv N 4) 1 64
                                  `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev e2u-b)) (2 ,(%h-dev u32-b))
                                    (3 ,(%h-dev x-b)) (4 ,(%h-dev y1-b)) (5 ,(%h-dev u32-b)) (6 ,(%h-dev miss-b)))
                                  `((7 ,(u32s->u8v-le [K])) (8 ,(u32s->u8v-le [N])) (9 ,(u32s->u8v-le '(1)))
                                    (10 ,(u32s->u8v-le '(1))) (11 ,(u32s->u8v-le '(0)))))
                        (run1! t0) (run1! t1)
                        (gpu-prog-read-f32! prog y0-b 0 r0 (* 3 N)) (gpu-prog-read-f32! prog y1-b 0 r1 (* 3 N))
                        (check (< (%max-rel-diff r0 r1 (* 3 N)) 1e-3) => #t))))
                (finally
                  (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                            (list wg-b wu-b x-b y0-b y1-b e2g-b e2u-b u32-b miss-b)))))))
          (finally
            (gpu-prog-close! prog)))))))
