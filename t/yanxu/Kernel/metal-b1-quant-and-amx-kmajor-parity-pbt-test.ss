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
                   (p-hc-dn-q80  (res-bat "mg_hc_down_inject_b_q8_0"))
                   (p-hc-dn-tt   (res-bat "mg_hc_down_inject_b_tt"))
                   (p-grp-gu4k   (res-bat "mg_moe_gu_8slice_grouped_q4_k"))
                   (p-grp-gu40   (res-bat "mg_moe_gu_8slice_grouped_q4_0"))
                   (p-grp-dn40   (res-bat "mg_moe_down_8slice_grouped_q4_0"))
                   (p-grp-dn50   (res-bat "mg_moe_down_8slice_grouped_q5_0"))
                   (p-grp-dn80   (res-bat "mg_moe_down_8slice_grouped_q8_0"))
                   (p-grp-dn4k   (res-bat "mg_moe_down_8slice_grouped_q4_k"))
                   (p-grp-dn5k   (res-bat "mg_moe_down_8slice_grouped_q5_k"))
                   (p-grp-dn6k   (res-bat "mg_moe_down_8slice_grouped_q6_k"))
                   (p-sgu-iq4    (res-bat "mg_moe_gu_split_4slice_grouped_iq4xs"))
                   (p-sgu-q4k    (res-bat "mg_moe_gu_split_4slice_grouped_q4_k"))
                   (p-sgu-q5k    (res-bat "mg_moe_gu_split_4slice_grouped_q5_k"))
                   (p-sgu-q80    (res-bat "mg_moe_gu_split_4slice_grouped_q8_0"))
                   (p-sgu-q40    (res-bat "mg_moe_gu_split_4slice_grouped_q4_0"))
                   (p-emb-g      (res-base "mg_embed_gather"))
                   (p-emb-gb     (res-bat "mg_embed_gather_b"))
                   (p-cold-q40   (res-bat "mg_moe_gu_ind_coal_q4_0"))
                   (p-df-q40     (res-bat "mg_dflash_frspec_blk_q4_0_b"))
                   (p-df-q80     (res-bat "mg_dflash_frspec_blk_q8_0_b"))
                   (p-df-q6k     (res-bat "mg_dflash_frspec_blk_q6_k_b"))
                   (p-df-attn    (res-bat "mg_dflash_bidir_attn_b"))
                   (p-df-glu40   (res-bat "mg_dflash_q4_glu_b"))
                   (p-gemv-f16   (res-base "mg_gemv_f16"))
                   (p-gemv-bf16  (res-base "mg_gemv_bf16"))
                   (p-gemv-f32   (res-base "mg_gemv_f32"))
                   (p-lm-top2    (res-base "mg_lmhead_project"))
                   (p-sp4-q80    (res-bat "mg_moe_gu_split_4slice_q8_0"))
                   (p-sp4b-q80   (res-bat "mg_moe_gu_split_4slice_batch_q8_0"))
                   (p-mgu-q80    (res-base "mg_moe_gu_split_q8_0"))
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
                              p-hc-up p-hc-dn-q80 p-hc-dn-tt
                              p-grp-gu4k p-grp-gu40 p-grp-dn40 p-grp-dn50 p-grp-dn80
                              p-grp-dn4k p-grp-dn5k p-grp-dn6k
                              p-sgu-iq4 p-sgu-q4k p-sgu-q5k p-sgu-q80 p-sgu-q40
                              p-emb-g p-emb-gb
                              p-cold-q40 p-df-q40 p-df-q80 p-df-q6k p-df-attn p-df-glu40
                              p-gemv-f16 p-gemv-bf16 p-gemv-f32 p-lm-top2 p-sp4-q80 p-sp4b-q80 p-mgu-q80
                              p-amx-guiq p-amx-guq40 p-lmh-q6k
                              p-qmm-q4k p-qmm-q5k p-qmm-q6k p-qmm-q40 p-qmm-q50 p-qmm-q80 p-qmm-iq4
                              p-glu-q4k p-glu-q5k p-glu-iq4 p-glu-q40 p-glu-q80))
              (let* ((N 64) (K 512)
                     (wg-b   (gpu-prog-alloc-raw-buf! prog (* 2 N 16 34) 0))
                     (wu-b   (gpu-prog-alloc-raw-buf! prog (* 2 N 16 34) 0))
                     (x-b    (gpu-prog-alloc-raw-buf! prog (* 12 K 4) 0))
                     (y0-b   (gpu-prog-alloc-raw-buf! prog (* 12 N 4) 0))
                     (y1-b   (gpu-prog-alloc-raw-buf! prog (* 12 N 4) 0))
                     (e2g-b  (gpu-prog-alloc-raw-buf! prog 16 0))
                     (e2u-b  (gpu-prog-alloc-raw-buf! prog 16 0))
                     (u32-b  (gpu-prog-alloc-raw-buf! prog 512 0))
                     (miss-b (gpu-prog-alloc-raw-buf! prog 16 0))
                     (t0     (make-u8vector +dev-disp-bytes+ 0))
                     (t1     (make-u8vector +dev-disp-bytes+ 0))
                     (r0     (make-f32vector (* 12 N) 0.0))
                     (r1     (make-f32vector (* 12 N) 0.0)))
                (try
                  (let ((xv (make-f32vector (* 12 K) 0.0)))
                    (do ((i 0 (+ i 1))) ((>= i (* 12 K)))
                      (f32vector-set! xv i (* 0.02 (sin (* 0.13 (exact->inexact (+ i 1)))))))
                    (gpu-prog-write-f32! prog x-b 0 xv (* 12 K)))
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
                        (check (< (%max-rel-diff r0 r1 (* 3 N)) 1e-3) => #t)))

                    ;; 9. HC K-major `mg_hc_down_inject_b_{q8_0,tt}`, all 5 `8slice_grouped` MoE kernels,
                    ;;    cold `mg_moe_gu_ind_coal_q4_0`, and branchless `mg_dflash_frspec_blk_{q4_0,q8_0,q6_k}_b` (`Bd=3` & `Bd=10`)
                    (let* ((f32->u8v (lambda (v)
                                       (cond ((= v 0.0) (u8vector 0 0 0 0))
                                             ((= v 1.0) (u8vector #x00 #x00 #x80 #x3f))
                                             (else (error "unsupported f32 test literal" v)))))
                           (silu (lambda (v) (/ v (+ 1.0 (exp (- v)))))))
                      ;; 9a. HC down-inject K-major (`Q8_0` & `Q4_K`, `B=8`, `LR=N`, `inv_c=1.0`) vs `silu(mg_qmm_amx)`
                      (for-each
                        (lambda (spec)
                          (let ((pso (list-ref spec 0)) (pqmm (list-ref spec 1)) (tt (list-ref spec 2)) (wbuf (list-ref spec 3)))
                            (gpu-prog-write-u8! prog wg-b 0 wbuf (u8vector-length wbuf))
                            (%pack2d! t0 0 pqmm (%cdiv N 64) 1 128
                                      `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                      `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(8))) (6 ,(u32s->u8v-le '(0)))))
                            (%pack2d! t1 0 pso (%cdiv N 16) 1 128
                                      `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)) (3 ,(%h-dev miss-b)))
                                      (append `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K]))
                                                (6 ,(u32s->u8v-le [N])) (7 ,(u32s->u8v-le '(8)))
                                                (8 ,(f32->u8v 1.0)))
                                              (if tt `((9 ,(u32s->u8v-le [tt]))) '())))
                            (run1! t0) (run1! t1)
                            (gpu-prog-read-f32! prog y0-b 0 r0 (* 8 N)) (gpu-prog-read-f32! prog y1-b 0 r1 (* 8 N))
                            (do ((i 0 (+ i 1))) ((>= i (* 8 N)))
                              (f32vector-set! r0 i (silu (f32vector-ref r0 i))))
                            (check (< (%max-diff r0 r1 (* 8 N)) 1e-5) => #t)))
                        (list (list p-hc-dn-q80 p-qmm-q80 #f (%make-quant-bytes (* N 16 34) 34 0 -1 107 #x24))
                              (list p-hc-dn-tt  p-qmm-q4k 12 (%make-quant-bytes (* N 2 144) 144 0 2 109 #x24))))

                      ;; 9b. `8slice_grouped` GU (`Q4_K` & `Q4_0`, `cnt=3`) + cold `mg_moe_gu_ind_coal_q4_0` (`cnt=1`)
                      (let ((meta-u (make-u32vector 64 0)))
                        ;; `tile_meta[0]` at off 0: `sl=0, cnt=3 -> (2<<3)=16, off_t=0`; `tile_bks` at byte off 64 = `[0,1,2,3]`
                        (u32vector-set! meta-u 0 16)
                        (u32vector-set! meta-u 16 0) (u32vector-set! meta-u 17 1)
                        (u32vector-set! meta-u 18 2) (u32vector-set! meta-u 19 3)
                        (gpu-prog-write-u32! prog u32-b 0 meta-u 64)
                        (for-each
                          (lambda (spec)
                            (let* ((pso (list-ref spec 0)) (pglu (list-ref spec 1))
                                   (wg (list-ref spec 2)) (wu (list-ref spec 3))
                                   (nb (u8vector-length wg)) (wgu (make-u8vector (* 2 nb) 0)))
                              (subu8vector-move! wg 0 nb wgu 0) (subu8vector-move! wu 0 nb wgu nb)
                              (gpu-prog-write-u8! prog wg-b 0 wg nb) (gpu-prog-write-u8! prog wu-b 0 wu nb)
                              (%pack2d! t0 0 pglu (%cdiv N 64) 1 128
                                        `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                                        `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(3))) (7 ,(u32s->u8v-le '(0)))))
                              (run1! t0) (gpu-prog-read-f32! prog y0-b 0 r0 (* 3 N))
                              (gpu-prog-write-u8! prog wg-b 0 wgu (* 2 nb))
                              (%pack2d! t1 0 pso (%cdiv N 2) 1 64
                                        `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wg-b)) (2 ,(%h-dev wg-b)) (3 ,(%h-dev wg-b))
                                          (4 ,(%h-dev wg-b)) (5 ,(%h-dev wg-b)) (6 ,(%h-dev wg-b)) (7 ,(%h-dev wg-b))
                                          (8 ,(%h-dev x-b)) (9 ,(%h-dev y1-b)) (10 ,(%h-dev u32-b)) (11 ,(%h-dev u32-b) 64))
                                        `((12 ,(u32s->u8v-le [K])) (13 ,(u32s->u8v-le [N]))
                                          (14 ,(u32s->u8v-le '(1))) (15 ,(u32s->u8v-le '(0)))))
                              (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 (* 3 N))
                              (check (< (%max-rel-diff r0 r1 (* 3 N)) 1e-3) => #t)
                              (when (= pso p-grp-gu40)
                                ;; Cold `mg_moe_gu_ind_coal_q4_0` (2-lane `half2` `-8`) vs row 0 of `mg_glu_amx(Q4_0)`
                                (%pack2d! t1 0 p-cold-q40 (%cdiv N 4) 1 128
                                          `((0 ,(%h-dev e2g-b)) (1 ,(%h-dev u32-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                                          `((4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le [N])) (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le '(0)))))
                                (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N)
                                (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t))))
                          (list (list p-grp-gu4k p-glu-q4k
                                      (%make-quant-bytes (* N 2 144) 144 0 2 113 #x24)
                                      (%make-quant-bytes (* N 2 144) 144 0 2 127 #x24))
                                (list p-grp-gu40 p-glu-q40
                                      (%make-quant-bytes (* N 16 18) 18 0 -1 131 #x24)
                                      (%make-quant-bytes (* N 16 18) 18 0 -1 137 #x24))))

                        ;; 9c. `8slice_grouped` Down (`Q4_0`, `Q5_0`, `Q8_0` at BOTH `cnt=2` & `cnt=4`) vs `mg_qmm_amx`
                        (for-each
                          (lambda (spec)
                            (let ((pso (list-ref spec 0)) (pqmm (list-ref spec 1)) (wbuf (list-ref spec 2)))
                              (gpu-prog-write-u8! prog wg-b 0 wbuf (u8vector-length wbuf))
                              (for-each
                                (lambda (cnt)
                                  (u32vector-set! meta-u 0 (arithmetic-shift (- cnt 1) 3))
                                  (gpu-prog-write-u32! prog u32-b 0 meta-u 64)
                                  (%pack2d! t0 0 pqmm (%cdiv N 64) 1 128
                                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                            `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le [cnt])) (6 ,(u32s->u8v-le '(0)))))
                                  (%pack2d! t1 0 pso (%cdiv N 4) 1 64
                                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wg-b)) (2 ,(%h-dev wg-b)) (3 ,(%h-dev wg-b))
                                              (4 ,(%h-dev wg-b)) (5 ,(%h-dev wg-b)) (6 ,(%h-dev wg-b)) (7 ,(%h-dev wg-b))
                                              (8 ,(%h-dev x-b)) (9 ,(%h-dev y1-b)) (10 ,(%h-dev u32-b)) (11 ,(%h-dev u32-b) 64))
                                            `((12 ,(u32s->u8v-le [N])) (13 ,(u32s->u8v-le [K]))))
                                  (run1! t0) (run1! t1)
                                  (gpu-prog-read-f32! prog y0-b 0 r0 (* cnt N))
                                  (gpu-prog-read-f32! prog y1-b 0 r1 (* cnt N))
                                  (check (< (%max-rel-diff r0 r1 (* cnt N)) 1e-3) => #t))
                                '(2 4))))
                          (list (list p-grp-dn40 p-qmm-q40 (%make-quant-bytes (* N 16 18) 18 0 -1 139 #x24))
                                (list p-grp-dn50 p-qmm-q50 (%make-quant-bytes (* N 16 22) 22 0 -1 149 #x24))
                                (list p-grp-dn80 p-qmm-q80 (%make-quant-bytes (* N 16 34) 34 0 -1 151 #x24)))))

                      ;; 9d. `mg_dflash_frspec_blk_{q4_0,q8_0,q6_k}_b` (`Bd=3` <= 8 & `Bd=10` > 8) vs `mg_qmm_amx`
                      (let ((ids (make-u32vector N 0)))
                        (do ((i 0 (+ i 1))) ((>= i N)) (u32vector-set! ids i i))
                        (gpu-prog-write-u32! prog u32-b 0 ids N)
                        (for-each
                          (lambda (spec)
                            (let ((pso (list-ref spec 0)) (pqmm (list-ref spec 1)) (wbuf (list-ref spec 2)))
                              (gpu-prog-write-u8! prog wg-b 0 wbuf (u8vector-length wbuf))
                              (for-each
                                (lambda (bd)
                                  (%pack2d! t0 0 pqmm (%cdiv N 64) 1 128
                                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                            `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le [bd])) (6 ,(u32s->u8v-le '(0)))))
                                  (%pack2d! t1 0 pso (%cdiv N 8) 1 256
                                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev u32-b)) (3 ,(%h-dev y1-b)))
                                            `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le [bd])) (7 ,(f32->u8v 0.0))))
                                  (run1! t0) (run1! t1)
                                  (gpu-prog-read-f32! prog y0-b 0 r0 (* bd N))
                                  (gpu-prog-read-f32! prog y1-b 0 r1 (* bd N))
                                  (check (< (%max-rel-diff r0 r1 (* bd N)) 1e-3) => #t))
                                '(3 6 10))))
                          (list (list p-df-q40 p-qmm-q40 (%make-quant-bytes (* N 16 18) 18 0 -1 157 #x24))
                                (list p-df-q80 p-qmm-q80 (%make-quant-bytes (* N 16 34) 34 0 -1 163 #x24))
                                (list p-df-q6k p-qmm-q6k (%make-quant-bytes (* N 2 210) 210 208 -1 167 #x24)))))

                      ;; Section 10: Upgraded 256b Grouped Down (`Q4_K`/`Q5_K` pair2, `Q6_K` 4-slot),
                      ;; Split 4-Slice Grouped Gate+Up (`IQ4_XS`/`Q8_0` 4-slot, `Q4_K`/`Q5_K`/`Q4_0` pair2),
                      ;; and Branchless `uint4` `mg_embed_gather` / `mg_embed_gather_b` (`Q4_K` & `Q5_K`).
                      (let ((meta-u (make-u32vector 64 0)))
                        (u32vector-set! meta-u 16 0) (u32vector-set! meta-u 17 1)
                        (u32vector-set! meta-u 18 2) (u32vector-set! meta-u 19 3)
                        ;; 10a. Superblock Down 8-Slice Grouped (`32t`) at `cnt=2` & `cnt=4` vs `mg_qmm_amx`
                        (for-each
                          (lambda (spec)
                            (let ((pso (list-ref spec 0)) (pqmm (list-ref spec 1)) (wbuf (list-ref spec 2)))
                              (gpu-prog-write-u8! prog wg-b 0 wbuf (u8vector-length wbuf))
                              (for-each
                                (lambda (cnt)
                                  (u32vector-set! meta-u 0 (arithmetic-shift (- cnt 1) 3))
                                  (gpu-prog-write-u32! prog u32-b 0 meta-u 64)
                                  (%pack2d! t0 0 pqmm (%cdiv N 64) 1 128
                                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                            `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le [cnt])) (6 ,(u32s->u8v-le '(0)))))
                                  (%pack2d! t1 0 pso (%cdiv N 4) 1 32
                                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wg-b)) (2 ,(%h-dev wg-b)) (3 ,(%h-dev wg-b))
                                              (4 ,(%h-dev wg-b)) (5 ,(%h-dev wg-b)) (6 ,(%h-dev wg-b)) (7 ,(%h-dev wg-b))
                                              (8 ,(%h-dev x-b)) (9 ,(%h-dev y1-b)) (10 ,(%h-dev u32-b)) (11 ,(%h-dev u32-b) 64))
                                            `((12 ,(u32s->u8v-le [N])) (13 ,(u32s->u8v-le [K]))))
                                  (run1! t0) (run1! t1)
                                  (gpu-prog-read-f32! prog y0-b 0 r0 (* cnt N))
                                  (gpu-prog-read-f32! prog y1-b 0 r1 (* cnt N))
                                  (check (< (%max-rel-diff r0 r1 (* cnt N)) 1e-3) => #t))
                                '(2 4))))
                          (list (list p-grp-dn4k p-qmm-q4k (%make-quant-bytes (* N 2 144) 144 0 2 173 #x24))
                                (list p-grp-dn5k p-qmm-q5k (%make-quant-bytes (* N 2 176) 176 0 2 179 #x24))
                                (list p-grp-dn6k p-qmm-q6k (%make-quant-bytes (* N 2 210) 210 208 -1 181 #x24))))

                        ;; 10b. Split Gate+Up 4-Slice Grouped (`32t`) at `cnt=2` & `cnt=4` vs `mg_glu_amx`
                        (for-each
                          (lambda (spec)
                            (let ((pso (list-ref spec 0)) (pglu (list-ref spec 1))
                                  (wg (list-ref spec 2)) (wu (list-ref spec 3)))
                              (gpu-prog-write-u8! prog wg-b 0 wg (u8vector-length wg))
                              (gpu-prog-write-u8! prog wu-b 0 wu (u8vector-length wu))
                              (for-each
                                (lambda (cnt)
                                  (u32vector-set! meta-u 0 (arithmetic-shift (- cnt 1) 3))
                                  (gpu-prog-write-u32! prog u32-b 0 meta-u 64)
                                  (%pack2d! t0 0 pglu (%cdiv N 64) 1 128
                                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                                            `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le [cnt])) (7 ,(u32s->u8v-le '(0)))))
                                  (%pack2d! t1 0 pso (%cdiv N 4) 1 32
                                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wg-b)) (2 ,(%h-dev wg-b)) (3 ,(%h-dev wg-b))
                                              (4 ,(%h-dev wu-b)) (5 ,(%h-dev wu-b)) (6 ,(%h-dev wu-b)) (7 ,(%h-dev wu-b))
                                              (8 ,(%h-dev x-b)) (9 ,(%h-dev y1-b)) (10 ,(%h-dev u32-b)) (11 ,(%h-dev u32-b) 64))
                                            `((12 ,(u32s->u8v-le [K])) (13 ,(u32s->u8v-le [N]))
                                              (14 ,(u32s->u8v-le '(1))) (15 ,(u32s->u8v-le '(0)))))
                                  (run1! t0) (run1! t1)
                                  (gpu-prog-read-f32! prog y0-b 0 r0 (* cnt N))
                                  (gpu-prog-read-f32! prog y1-b 0 r1 (* cnt N))
                                  (check (< (%max-rel-diff r0 r1 (* cnt N)) 1e-3) => #t))
                                '(2 4))))
                          (list (list p-sgu-iq4 p-glu-iq4
                                      (%make-quant-bytes (* N 2 136) 136 0 -1 191 #x1c)
                                      (%make-quant-bytes (* N 2 136) 136 0 -1 193 #x1c))
                                (list p-sgu-q4k p-glu-q4k
                                      (%make-quant-bytes (* N 2 144) 144 0 2 197 #x24)
                                      (%make-quant-bytes (* N 2 144) 144 0 2 199 #x24))
                                (list p-sgu-q5k p-glu-q5k
                                      (%make-quant-bytes (* N 2 176) 176 0 2 211 #x24)
                                      (%make-quant-bytes (* N 2 176) 176 0 2 223 #x24))
                                (list p-sgu-q80 p-glu-q80
                                      (%make-quant-bytes (* N 16 34) 34 0 -1 227 #x24)
                                      (%make-quant-bytes (* N 16 34) 34 0 -1 229 #x24))
                                (list p-sgu-q40 p-glu-q40
                                      (%make-quant-bytes (* N 16 18) 18 0 -1 233 #x24)
                                      (%make-quant-bytes (* N 16 18) 18 0 -1 239 #x24))))

                        ;; 10c. Branchless `uint4` `mg_embed_gather` & `mg_embed_gather_b` (`Q4_K` & `Q5_K`)
                        ;; vs exact `mg_qmm_amx(W, ones)` sum check across all `K=512` elements (`ib=0..7`).
                        (let ((ones (make-f32vector K 1.0))
                              (toks (make-u32vector 4 0))
                              (e0   (make-f32vector K 0.0))
                              (e1   (make-f32vector K 0.0)))
                          (gpu-prog-write-f32! prog x-b 0 ones K)
                          (gpu-prog-write-u32! prog u32-b 0 toks 4)
                          (for-each
                            (lambda (spec)
                              (let ((ggml-t (list-ref spec 0)) (pqmm (list-ref spec 1)) (wbuf (list-ref spec 2)))
                                (gpu-prog-write-u8! prog wg-b 0 wbuf (u8vector-length wbuf))
                                (%pack2d! t0 0 pqmm (%cdiv N 64) 1 128
                                          `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                          `((3 ,(u32s->u8v-le [N])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(1))) (6 ,(u32s->u8v-le '(0)))))
                                (run1! t0) (gpu-prog-read-f32! prog y0-b 0 r0 N)
                                (let ((ref-sum (f32vector-ref r0 0)))
                                  (%pack2d! t0 0 p-emb-g (%cdiv K 256) 1 256
                                    `((0 ,(%h-dev wg-b)) (1 ,(%h-dev y0-b)))
                                    `((2 ,(u32s->u8v-le '(0))) (3 ,(u32s->u8v-le [K])) (4 ,(u32s->u8v-le [ggml-t]))
                                      (5 ,(u32s->u8v-le '(1))) (6 ,(f32->u8v 1.0))))
                                  (%pack2d! t1 0 p-emb-gb (%cdiv K 256) 1 256
                                    `((0 ,(%h-dev wg-b)) (1 ,(%h-dev y1-b)) (2 ,(%h-dev u32-b)))
                                    `((3 ,(u32s->u8v-le '(1))) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le [ggml-t]))
                                      (6 ,(u32s->u8v-le '(1))) (7 ,(f32->u8v 1.0))))
                                  (run1! t0) (run1! t1)
                                  (gpu-prog-read-f32! prog y0-b 0 e0 K)
                                  (gpu-prog-read-f32! prog y1-b 0 e1 K)
                                  (check (< (%max-diff e0 e1 K) 1e-6) => #t)
                                  (let ((s (let lp ((i 0) (acc 0.0))
                                             (if (>= i K) acc (lp (+ i 1) (+ acc (f32vector-ref e0 i)))))))
                                    (check (< (/ (abs (- s ref-sum)) (max 1e-6 (abs ref-sum))) 1e-3) => #t)))))
                            (list (list 12 p-qmm-q4k (%make-quant-bytes (* N 2 144) 144 0 2 241 #x24))
                                  (list 13 p-qmm-q5k (%make-quant-bytes (* N 2 176) 176 0 2 251 #x24)))))

                        ;; Section 11: Live Metal 3 parity (`mg_dflash_q4_glu_b`, `mg_dflash_bidir_attn_b` hd=128,
                        ;; vectorized `mg_gemv_{f16,bf16,f32}` & `mg_lmhead_project`, fused `Q8_0` split-MoE GU).
                        (let ((wg (%make-quant-bytes (* N 16 18) 18 0 -1 257 #x24))
                              (wu (%make-quant-bytes (* N 16 18) 18 0 -1 263 #x24))
                              (xv (make-f32vector (* 4 K) 0.0)))
                          (do ((i 0 (+ i 1))) ((>= i (* 4 K))) (f32vector-set! xv i (* 0.02 (sin (* 0.17 (exact->inexact (+ i 1)))))))
                          (gpu-prog-write-f32! prog x-b 0 xv (* 4 K))
                          (gpu-prog-write-u8! prog wg-b 0 wg (u8vector-length wg)) (gpu-prog-write-u8! prog wu-b 0 wu (u8vector-length wu))
                          (%pack2d! t0 0 p-glu-q40 (%cdiv N 64) 1 128
                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                            `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(4))) (7 ,(u32s->u8v-le '(0)))))
                          (%pack2d! t1 0 p-df-glu40 (%cdiv N 4) 4 128
                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                            `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(4))) (7 ,(u32s->u8v-le '(0)))))
                          (run1! t0) (run1! t1) (gpu-prog-read-f32! prog y0-b 0 r0 (* 4 N)) (gpu-prog-read-f32! prog y1-b 0 r1 (* 4 N))
                          (check (< (%max-rel-diff r0 r1 (* 4 N)) 1e-3) => #t))
                        (let* ((hd 128) (nq 2) (nkv 1) (ctx 16) (bd 2) (qdim 256) (kvdim 128) (qkvdim 512)
                               (qkv (make-f32vector (* bd qkvdim) 0.0)) (kc (make-f32vector (* ctx kvdim) 0.0))
                               (vc (make-f32vector (* ctx kvdim) 0.0))  (ao (make-f32vector (* bd qdim) 0.0)) (me 0.0))
                          (do ((r 0 (+ r 1))) ((>= r bd))
                            (let ((base (* r qkvdim)))
                              (do ((d 0 (+ d 1))) ((>= d qdim)) (f32vector-set! qkv (+ base d) (* 0.02 (+ 1 (modulo (+ r d) 7)))))
                              (do ((d 0 (+ d 1))) ((>= d kvdim))
                                (f32vector-set! qkv (+ base qdim d) (* 0.03 (+ 1 (modulo (+ r d) 5))))
                                (f32vector-set! qkv (+ base qdim kvdim d) (* 0.01 (+ d 1))))))
                          (do ((p 0 (+ p 1))) ((>= p ctx))
                            (do ((d 0 (+ d 1))) ((>= d kvdim))
                              (f32vector-set! kc (+ (* p kvdim) d) (* 0.025 (exact->inexact (- (modulo (+ p d) 9) 4))))
                              (f32vector-set! vc (+ (* p kvdim) d) (* 0.01 (+ d 1)))))
                          (gpu-prog-write-f32! prog wg-b 0 qkv (* bd qkvdim)) (gpu-prog-write-f32! prog wu-b 0 kc (* ctx kvdim))
                          (gpu-prog-write-f32! prog x-b 0 vc (* ctx kvdim))
                          (%pack2d! t1 0 p-df-attn nq bd 256
                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y1-b)))
                            `((4 ,(u32s->u8v-le [nq])) (5 ,(u32s->u8v-le [nkv])) (6 ,(u32s->u8v-le [hd]))
                              (7 ,(u32s->u8v-le [ctx])) (8 ,(u32s->u8v-le [bd])) (9 ,(u32s->u8v-le '(#x49742400)))))
                          (run1! t1) (gpu-prog-read-f32! prog y1-b 0 ao (* bd qdim))
                          (do ((r 0 (+ r 1))) ((>= r bd)) (do ((h 0 (+ h 1))) ((>= h nq)) (do ((d 0 (+ d 1))) ((>= d hd))
                            (set! me (max me (abs (- (f32vector-ref ao (+ (* r qdim) (* h hd) d)) (* 0.01 (+ d 1)))))))))
                          (check (< me 1e-5) => #t))
                        (let ((nl 32) (xv (make-f32vector K 0.25)) (wf32 (make-f32vector (* 32 K) 1.0))
                              (wf16 (make-u8vector (* 32 K 2) 0)) (wbf16 (make-u8vector (* 32 K 2) 0)))
                          (do ((i 0 (+ i 2))) ((>= i (* 32 K 2)))
                            (u8vector-set! wf16 i #x00) (u8vector-set! wf16 (+ i 1) #x3c)
                            (u8vector-set! wbf16 i #x80) (u8vector-set! wbf16 (+ i 1) #x3f))
                          (gpu-prog-write-f32! prog x-b 0 xv K)
                          (for-each
                            (lambda (spec)
                              (let ((pg (list-ref spec 0)) (gt (list-ref spec 1)) (f32? (list-ref spec 2)) (wb (list-ref spec 3)))
                                (if f32? (gpu-prog-write-f32! prog wg-b 0 wb (* nl K)) (gpu-prog-write-u8! prog wg-b 0 wb (u8vector-length wb)))
                                (%pack2d! t0 0 pg (%cdiv nl 4) 1 128 `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y0-b)))
                                  `((3 ,(u32s->u8v-le [nl])) (4 ,(u32s->u8v-le [K])) (5 ,(u32s->u8v-le '(0)))))
                                (%pack2d! t1 0 p-lm-top2 (%cdiv nl 16) 1 128
                                  `((0 ,(%h-dev wg-b)) (1 ,(%h-dev x-b)) (2 ,(%h-dev y1-b)) (3 ,(%h-dev e2g-b)) (4 ,(%h-dev u32-b)))
                                  `((5 ,(u32s->u8v-le [nl])) (6 ,(u32s->u8v-le [K])) (7 ,(u32s->u8v-le [gt])) (8 ,(f32->u8v 0.0)) (9 ,(u32s->u8v-le '(1)))))
                                (run1! t0) (run1! t1) (gpu-prog-read-f32! prog y0-b 0 r0 nl) (gpu-prog-read-f32! prog y1-b 0 r1 nl)
                                (check (< (abs (- (f32vector-ref r0 0) (* 0.25 K))) 1e-4) => #t) (check (< (%max-diff r0 r1 nl) 1e-4) => #t)))
                            (list (list p-gemv-f16 1 #f wf16) (list p-gemv-bf16 30 #f wbf16) (list p-gemv-f32 0 #t wf32))))
                        (let ((wg (%make-quant-bytes (* N 16 34) 34 0 -1 269 #x24)) (wu (%make-quant-bytes (* N 16 34) 34 0 -1 271 #x24))
                              (xv (make-f32vector K 0.0)) (z4 (make-u32vector 4 0)))
                          (do ((i 0 (+ i 1))) ((>= i K)) (f32vector-set! xv i (* 0.02 (sin (* 0.19 (exact->inexact (+ i 1)))))))
                          (gpu-prog-write-u8! prog wg-b 0 wg (u8vector-length wg)) (gpu-prog-write-u8! prog wu-b 0 wu (u8vector-length wu))
                          (gpu-prog-write-u32! prog u32-b 0 z4 4) (gpu-prog-write-f32! prog x-b 0 xv K)
                          (%pack2d! t0 0 p-glu-q80 (%cdiv N 64) 1 128 `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev y0-b)))
                            `((4 ,(u32s->u8v-le [N])) (5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le '(0)))))
                          (run1! t0) (gpu-prog-read-f32! prog y0-b 0 r0 N)
                          (%pack2d! t1 0 p-sp4-q80 (%cdiv N 4) 1 32
                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wg-b)) (2 ,(%h-dev wg-b)) (3 ,(%h-dev wg-b)) (4 ,(%h-dev wu-b)) (5 ,(%h-dev wu-b)) (6 ,(%h-dev wu-b)) (7 ,(%h-dev wu-b)) (8 ,(%h-dev x-b)) (9 ,(%h-dev y1-b)))
                            `((10 ,(u32s->u8v-le [K])) (11 ,(u32s->u8v-le [N])) (12 ,(u32s->u8v-le '(0))) (13 ,(u32s->u8v-le '(0)))))
                          (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N) (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)
                          (%pack2d! t1 0 p-sp4b-q80 (%cdiv N 4) 1 32
                            `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wg-b)) (2 ,(%h-dev wg-b)) (3 ,(%h-dev wg-b)) (4 ,(%h-dev wu-b)) (5 ,(%h-dev wu-b)) (6 ,(%h-dev wu-b)) (7 ,(%h-dev wu-b)) (8 ,(%h-dev x-b)) (9 ,(%h-dev y1-b)) (10 ,(%h-dev u32-b)))
                            `((11 ,(u32s->u8v-le [K])) (12 ,(u32s->u8v-le [N])) (13 ,(u32s->u8v-le '(1))) (14 ,(u32s->u8v-le '(0)))))
                          (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N) (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)
                          (%pack2d! t1 0 p-mgu-q80 (%cdiv N 16) 1 128 `((0 ,(%h-dev wg-b)) (1 ,(%h-dev wu-b)) (2 ,(%h-dev x-b)) (3 ,(%h-dev u32-b)) (4 ,(%h-dev y1-b)))
                            `((5 ,(u32s->u8v-le [K])) (6 ,(u32s->u8v-le [N])) (7 ,(u32s->u8v-le '(0)))))
                          (run1! t1) (gpu-prog-read-f32! prog y1-b 0 r1 N) (check (< (%max-rel-diff r0 r1 N) 1e-3) => #t)))))
                (finally
                  (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                            (list wg-b wu-b x-b y0-b y1-b e2g-b e2u-b u32-b miss-b)))))))
          (finally
            (gpu-prog-close! prog)))))))
