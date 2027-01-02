;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme 23-Opcode Parametric Dispatch Encoder Core
;;; (`runtime/wavefront/graph-dispatch-ops.ss`).
;;;
;;; Extracted from `graph-dispatch-encoder.ss` per Vyzo `26.02` modularization.
;;; ZERO Metal/CUDA/C-FFI imports; ZERO POO `.@` lookups per op.

(import (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 fp-gdn-narrow-linear-admissible? fp-lmhead-row-offset)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 lmhead-shortlist-amx-admissible?
                 lmhead-shortlist-q4gpu-admissible?
                 lmhead-shortlist-tile-m
                 router-proj-amx-admissible?
                 amx-verify-gqa-eff-span
                 amx-verify-gqa-admissible?
                 amx-verify-gqa-dyadic-batch-cap
                 amx-verify-gqa-part-ml-off
                 amx-verify-gqa-splits)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-gqa-vgrp-admissible?
                 wavefront-gqa-regshare-queries-per-tg
                 wavefront-gqa-regshare-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/superwave-roofline-policy
                 router-proj-amx-occupancy-admissible?)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/contiguous-q6k-shortlist-and-dual-slot-policy
                 q6k-gpu-lmhead-dispatch-admissible?)
        "graph-dispatch-spec.ss"
        "unified-wave-compiler.ss"
        "graph-tape-core.ss")

(export %encode-one-op!)

;; Pure-Scheme 23-Opcode Parametric Dispatch Encoder (ZERO POO `.@` lookups per op!).
;; `gdn-ro-mode`: 0=write, 1=ro-linear, 2=ro-tree.
(def (%encode-one-op! (enc : graph-tape-encoder) (ps : dispatch-policy-snapshot)
                      (col : tape-patch-collector) (op : :u32vector)
                      (B : :fixnum) (pos0 : :fixnum) (run-lm? : :boolean)
                      (active-topk : :fixnum) (expert-budget : :fixnum)
                      (gdn-ro-mode : :fixnum) (oopp-rope? #f) (oopp-router-imms #f))
  (let* ((kind (u32vector-ref op 0))
         (b0 (u32vector-ref op 1)) (b1 (u32vector-ref op 2)) (b2 (u32vector-ref op 3))
         (b3 (u32vector-ref op 4)) (b4 (u32vector-ref op 5)) (b5 (u32vector-ref op 6))
         (w0 (u32vector-ref op 9)) (w1 (u32vector-ref op 10))
         (w2 (u32vector-ref op 11)) (w3 (u32vector-ref op 12))
         (t0 (u32vector-ref op 17))
         (u0 (u32vector-ref op 25)) (u1 (u32vector-ref op 26)) (u2 (u32vector-ref op 27))
         (u3 (u32vector-ref op 28)) (u4 (u32vector-ref op 29)) (u5 (u32vector-ref op 30)) (u6 (u32vector-ref op 31))
         (f0 (u32vector-ref op 33)) (f1 (u32vector-ref op 34)) (s0 (u32vector-ref op 37))
         (mv4-max (dispatch-policy-snapshot-mv4-max ps)) (mv8-max (dispatch-policy-snapshot-mv8-max ps))
         (wb-mode (dispatch-policy-snapshot-wide-batch-mode ps))
         (spec? (dispatch-policy-snapshot-use-spec-quant? ps)) (sxh? (dispatch-policy-snapshot-use-sxhalf? ps)))
    (case kind
      ((0) ;; EMBED
       (let* ((H u0) (ns (if (> u1 0) u1 1)) (tt (if (%has-w? w0) t0 0))
              (base (%emit-th! enc (%pso enc 1 "mg_embed_gather_b") H B 1 256 1 1
                               `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%rt-slot enc 0))) `((3 ,B) (4 ,H) (5 ,tt) (6 ,ns) (7 ,f0)))))
         (tape-patch-record-batch-mul! col (fx+ base 12) 1) (tape-patch-record-batch-mul! col (fx+ base 176) 1)))
      ((1) ;; RMSNORM
       (%emit-gxb-tg! enc col (%pso enc 1 "mg_rmsnorm_b") B 256 `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1)))
                      `((3 ,u0) (4 ,f0) (5 ,(if (%has-w? w0) 1 0)))))
      ((2) ;; RMSNORM_ADD
       (%emit-gxb-tg! enc col (%pso enc 1 "mg_rmsnorm_add_b") B 256 `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1))) `((3 ,u0) (4 ,f0))))
      ((3) ;; MERGE_NORM_SCALE
       (%emit-gxb-tg! enc col (%pso enc 1 "mg_merge_norm_scale_b") B 256
                      `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w0)) (3 ,(%h-weight w1)) (4 ,(%h-scratch b2)))
                      `((5 ,u0) (6 ,f0) (7 ,(if (%has-w? w1) 1 0)))))
      ((21) ;; RESIDUAL_ADD
       (let ((base (%emit-th! enc (%pso enc 0 "mg_residual_add") (* u0 B) 1 1 256 1 1 `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1))) `((2 ,(* u0 B)) (3 ,f0)))))
         (tape-patch-record-batch-mul! col (fx+ base 8) u0) (tape-patch-record-batch-mul! col (fx+ base 176) u0)))
      ((22) ;; BROADCAST_CONCAT
       (let ((H u0) (ns (if (> u1 0) u1 1)) (ord u2) (bufs `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2)))))
         (cond
           ((= ord 2)
            (let ((base (%emit-btg! enc col (%pso enc 1 "mg_pair_concat_b") (%ceil-div (* B (+ u0 u1)) 128) 1 128 bufs `((3 ,u0) (4 ,u1) (5 ,B)) 184)))
              (tape-patch-record-batch-ceil-div! col (fx+ base 8) (+ u0 u1) 128)))
           ((and (> B 1) (%pso enc 1 "mg_broadcast_concat_b"))
            => (lambda (pid)
                 (let ((base (%emit-btg! enc col pid (%ceil-div (* B ns 2 H) 128) 1 128 bufs `((3 ,H) (4 ,ns) (5 ,ord) (6 ,B)) 188)))
                   (tape-patch-record-batch-ceil-div! col (fx+ base 8) (* ns 2 H) 128))))
           (else (%emit-th! enc (%pso enc 0 "mg_broadcast_concat") (* ns 2 H) 1 1 256 1 1 bufs `((3 ,H) (4 ,ns) (5 ,ord)))))))
      ((4) ;; LINEAR
       (let* ((N u0) (K u1) (add-y u2) (mult (if (> u3 0) u3 1)) (eff-B (* B mult))
              (tt (if (%has-w? w0) t0 0)) (rpt (if (memv tt '(2 6 8 12 13 14)) 16 4))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1))))
              (imms `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y) (7 ,tt)))
              (sp   (and spec? (not (and (> eff-B mv4-max) (eq? wb-mode 'amx))) (spec-qmm-plan tt eff-B sxh? N K)))
              (sp-p (and sp (%pso enc 1 (plan-name sp))))
              (pk16? (and sp-p (string-prefix? "mg_qmm_pk_m64_f16_" (plan-name sp))))
              (ffn-dn? (and pk16? (fx= b0 (graph-tape-encoder-last-glu-out-buf enc))
                            (fx= K (graph-tape-encoder-last-glu-n enc))
                            (not (prefill-audit-exact?)) (fx> *ffn-sparse-bps* 0))))
         (set! (graph-tape-encoder-last-glu-out-buf enc) -1)
         (when (and (> mult 1) (not (dyadic-class? mult))) (tape-patch-collector-mark-non-dyadic! col))
         (cond
           (sp-p
            (%emit-btg! enc col sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                        (if pk16? (append bufs `((7 ,(%rt-slot enc 8) 65536))) bufs)
                        (if pk16? `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y) (8 ,(if ffn-dn? *ffn-sparse-bps* 0)))
                          `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y)))
                        184 (plan-tm sp) mult))
           ((and (= tt 0) (> eff-B 1) (<= N 64) (%pso enc 1 "mg_qmm_f32_narrow_b"))
            => (lambda (pid) (%emit-btg! enc col pid (%ceil-div N 4) (%ceil-div eff-B 4) 128 bufs `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y)) 184 4 mult)))
           ((and (= tt 0) (= eff-B 1) (<= N 128) (%pso enc 1 "mg_gemv_f32_fast"))
            => (lambda (pid) (%emit-tg! enc pid N 1 1 128 1 1 bufs `((3 ,N) (4 ,K) (5 ,add-y)))))
           ((= eff-B 1) (%emit-tg! enc (%pso enc 0 (spec-gemv-b1-name tt)) (%ceil-div N rpt) 1 1 128 1 1 bufs `((3 ,N) (4 ,K) (5 ,add-y))))
           (else
            (let* ((bm16? (<= N (dispatch-policy-snapshot-amx-bm16-max-n ps))) (tm (if bm16? 16 32))
                   (pid (%pso enc 1 "mg_qmm_amx" (if bm16? 5 0) 1 tt 1 (if bm16? 1 0))))
              (%emit-btg! enc col pid (%ceil-div N 64) (%ceil-div eff-B tm) 128 bufs `((3 ,N) (4 ,K) (5 ,eff-B) (6 ,add-y)) 184 tm mult))))))
      ((5) ;; GLU_LINEAR
       (let* ((N u0) (K u1) (act u2) (tt (if (%has-w? w0) t0 2))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1))))
              (imms `((4 ,N) (5 ,K) (6 ,B) (7 ,act) (8 ,tt)))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-glu-plan tt B sxh? N K)))
              (sp-p (and sp (%pso enc 1 (plan-name sp))))
              (pk16? (and sp-p (string-prefix? "mg_glu_pk_m64_f16_" (plan-name sp))))
              (emit-e? (and pk16? (not run-lm?) (not (prefill-audit-exact?)) (fx> *ffn-sparse-bps* 0) (fx<= B 2048) (fx<= N 16320))))
         (when emit-e?
           (let ((zpid (%pso enc 1 "mg_oopp_zero_u32_b")) (nw (fx* (%ceil-div B 64) 256)))
             (when zpid (%emit-tg! enc zpid (%ceil-div nw 256) 1 1 256 1 1 `((0 ,(%rt-slot enc 8) 65536)) `((1 ,nw)))))
           (set! (graph-tape-encoder-last-glu-out-buf enc) b1)
           (set! (graph-tape-encoder-last-glu-n enc) N))
         (cond
           (sp-p (%emit-btg! enc col sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                             (if pk16? (append bufs `((8 ,(%rt-slot enc 8) 65536))) bufs)
                             (if pk16? `((4 ,N) (5 ,K) (6 ,B) (7 ,act) (9 ,(if emit-e? 1 0))) `((4 ,N) (5 ,K) (6 ,B) (7 ,act)))
                             184 (plan-tm sp)))
           ((and (= B 1) (memv tt '(2 8 12 13)))
            (let ((nm (case tt ((8) "mg_glu_q8_0") ((12) "mg_glu_q4_k") ((13) "mg_glu_q5_k") (else "mg_glu_q4_0"))))
              (%emit-tg! enc (%pso enc 0 nm) (%ceil-div N 16) 1 1 128 1 1 bufs `((4 ,N) (5 ,K) (6 ,act)))))
           (else (%emit-btg! enc col (%pso enc 1 "mg_glu_amx" 1 1 tt 0 0) (%ceil-div N 64) (%ceil-div B 16) 128
                             bufs `((4 ,N) (5 ,K) (6 ,B) (7 ,act)) 184 16)))))
      ((6) ;; QKV_PREP
       (let* ((rot (if (> u3 0) u3 u2)) (kv-cap u4) (qfl (if oopp-rope? (bitwise-ior u5 32) u5))
              (base (%emit-btg! enc col (%pso enc 1 "mg_qkv_prep_b") (+ u0 u1) B 256
                                `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                                  (3 ,(%h-weight w0)) (4 ,(%h-weight w1)) (5 ,(%h-weight w2))
                                  (6 ,(%h-scratch b3)) (7 ,(%h-scratch b4)) (10 ,(%rt-slot enc 1))
                                  (11 ,(%rt-slot enc 8) 16384))
                                `((8 ,u0 ,u1 ,u2 ,rot ,pos0 0 ,qfl ,f0 ,f1) (9 ,kv-cap)) 0 -1)))
         (tape-patch-record-pos! col (fx+ base 192))))
      ((7) ;; GQA_ATTN — Q-Tiled Epistemic Super32 AMX (Prefill B>=33) + Tree/CB/Decode GQA (run-lm? or B<=32)
       (let* ((ep (and (not run-lm?) (fx>= B 33) (epistemic-attn-dispatch-plan u0 u1 u2 u5 u6 B)))
              (ep-pid (and ep (%pso enc 1 (car ep)))))
         (if ep-pid
           (let* ((br (cadr ep)) (sb (caddr ep)) (lb (cadddr ep)) (rest (cddddr ep))
                  (rlo (car rest)) (rhi (cadr rest)) (eflg (caddr rest)) (thb (cadddr rest))
                  (s32-b (if (and (fx> u6 0) (fx= u5 0) (fx< b4 #x0FFFFFFF)) (%h-scratch b4) (%h-scratch b1)))
                  (epi-b (if (fx< b5 #x0FFFFFFF) (%h-scratch b5) (%rt-slot enc 3))))
             (when (and (fx> u6 0) (fx= u5 0) (fx< b4 #x0FFFFFFF))
               (let ((sp (%pso enc 1 "mg_kv_super32_summarize_b")))
                 (when sp
                   (let ((sb0 (%emit-btg! enc col sp u1 (%ceil-div B 32) 128
                                          `((0 ,(%h-scratch b1)) (1 ,s32-b))
                                          `((2 ,u1 ,u2 ,pos0 ,B ,u3 ,u6)) 188 32)))
                     (tape-patch-record-pos! col (fx+ sb0 184))))))
             (let ((ab0 (%emit-btg! enc col ep-pid u0 (%ceil-div B br) 256
                                    `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                                      (3 ,(%h-scratch b3)) (4 ,s32-b) (5 ,epi-b))
                                    `((6 ,u0 ,u1 ,u2 ,u5 ,pos0 ,B ,u3 ,u4 ,f0 ,sb ,lb ,rlo ,rhi ,eflg ,thb ,u6))
                                    196 br)))
               (tape-patch-record-pos! col (fx+ ab0 192))))
           (let* ((gsize (if (fx> u1 0) (fxquotient u0 u1) 1))
                  (ef-sp (amx-verify-gqa-eff-span pos0 B u5))
                  (mtmp  (%rt-slot enc 3))
                  (amx-p (and (amx-verify-gqa-admissible? B u2 u1 gsize ef-sp #f oopp-rope?)
                              (not (fx= mtmp +gpu-buf-none+))
                              (case u2 ((256) (%pso enc 1 "mg_gqa_amx_d256_b"))
                                       ((512) (%pso enc 1 "mg_gqa_amx_d512_b"))
                                       (else #f))))
                  (amx-P (if amx-p (amx-verify-gqa-splits u2 u1 gsize B ef-sp u0) 1))
                  (amx-r (and amx-p (or (fx<= amx-P 1) (%pso enc 1 "mg_gqa_amx_sk_reduce_b"))))
                  (rsh-m (wavefront-gqa-regshare-queries-per-tg u2))
                  (rsh  (and (not amx-r) (wavefront-gqa-regshare-admissible? u1 gsize B u2) (fx> u1 0) (fx> rsh-m 0)
                             (case u2 ((128) (%pso enc 1 "mg_gqa_rsh_d128_b")) ((256) (%pso enc 1 "mg_gqa_rsh_d256_b")) ((512) (%pso enc 1 "mg_gqa_rsh_d512_b")) (else #f))))
                  (vgrp (and (not amx-r) (not rsh) (wavefront-gqa-vgrp-admissible? B gsize u2) (fx> u1 0)
                             (case u2 ((128) (%pso enc 1 "mg_gqa_vgrp_d128_b")) ((256) (%pso enc 1 "mg_gqa_vgrp_d256_b")) ((512) (%pso enc 1 "mg_gqa_vgrp_d512_b")) (else #f))))
                  (abufs `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2)) (3 ,(%h-scratch b3)) (5 ,(%rt-slot enc 1))))
                  (base (cond
                          (amx-r
                           (let* ((b-cap  (amx-verify-gqa-dyadic-batch-cap B))
                                  (ml-off (if (fx> amx-P 1) (amx-verify-gqa-part-ml-off b-cap u0 amx-P u2) 0))
                                  (ngq    (fx* gsize B))
                                  (xb     `((0 ,(%h-scratch b0) 0) (1 ,(%h-scratch b1) 0) (2 ,(%h-scratch b2) 0)
                                            (3 ,(%h-scratch b3) 0) (4 ,mtmp 0) (5 ,mtmp ,ml-off) (7 ,(%rt-slot enc 1) 0)))
                                  (b0-a   (%emit-btg! enc col amx-p (fx* u1 amx-P) (%ceil-div ngq 8) 256 xb
                                                      `((6 ,u0 ,u1 ,u2 ,u5 ,(+ pos0 1) ,u3 ,u4 ,f0)
                                                        (8 ,ngq ,amx-P 0 0))
                                                      208 8 gsize)))
                             (when (fx> amx-P 1)
                               (%emit-btg! enc col amx-r u0 B 32
                                           `((0 ,mtmp 0) (1 ,mtmp ,ml-off) (2 ,(%h-scratch b0) 0) (3 ,(%h-scratch b3) 0))
                                           `((4 ,u0 ,u2 ,amx-P ,u4))
                                           0 -1))
                             b0-a))
                          (rsh
                           (%emit-btg! enc col rsh u1 (%ceil-div (fx* gsize B) rsh-m) 256 abufs `((4 ,u0 ,u1 ,u2 ,u5 ,(+ pos0 1) ,u3 ,u4 ,f0) (6 ,(fx* gsize B))) 208 rsh-m gsize))
                          (vgrp
                           (%emit-btg! enc col vgrp u1 (%ceil-div (fx* gsize B) 8) 256 abufs `((4 ,u0 ,u1 ,u2 ,u5 ,(+ pos0 1) ,u3 ,u4 ,f0) (6 ,(fx* gsize B))) 208 8 gsize))
                          (else
                           (let ((vp (case u2 ((128) (%pso enc 1 "mg_gqa_attn_d128_b")) ((256) (%pso enc 1 "mg_gqa_attn_d256_b")) ((512) (%pso enc 1 "mg_gqa_attn_d512_b")) (else #f))))
                             (%emit-btg! enc col (or vp (%pso enc 1 "mg_gqa_attn_b")) u0 B (if vp 256 128) abufs `((4 ,u0 ,u1 ,u2 ,u5 ,(+ pos0 1) ,u3 ,u4 ,f0)) 0 -1))))))
             (tape-patch-record-pos-plus-one! col (fx+ base 192))))))
      ((8) ;; ROUTER_TOPK
       (let* ((H u0) (E u1) (K u2) (flags u3)
              (eff-k (if (and (> active-topk 0) (< active-topk K)) active-topk K))
              (log-off (bitwise-and (+ (* B H 4) 255) (bitwise-not 255)))
              (rp `(,H ,E ,K ,flags ,f0)) (mtmp (%rt-slot enc 3))
              (has-norm? (not (fx= (bitwise-and flags 1) 0)))
              (p1 (and (<= B 2) (%pso enc 1 "mg_router_proj_b1")))
              (pa (and (router-proj-amx-occupancy-admissible? B E H) (%pso enc 1 "mg_router_proj_amx_b")))
              (hr-buf (if has-norm? mtmp (%h-scratch b0))))
         (set! (graph-tape-encoder-last-E enc) E)
         (set! (graph-tape-encoder-last-k enc) eff-k)
         (set! (graph-tape-encoder-last-tw-buf enc) b2)
         (when has-norm?
           (%emit-gxb-tg! enc col (%pso enc 1 "mg_router_norm_b") B 256
                          `((0 ,(%h-scratch b0)) (1 ,(%h-weight w1)) (2 ,mtmp 0)) `((3 . ,rp))))
         (let ((bp (cond
                     (p1
                      (%emit-btg! enc col p1 (%ceil-div E 2) B 64
                                  `((0 ,hr-buf 0) (1 ,(%h-weight w0)) (2 ,(%h-weight w3)) (3 ,mtmp ,log-off) (4 ,(%h-scratch b3)))
                                  `((5 . ,rp)) 0 -1))
                     (pa
                      (%emit-btg! enc col pa (%ceil-div E 32) (%ceil-div B 32) 128
                                  `((0 ,hr-buf 0) (1 ,(%h-weight w0)) (2 ,(%h-weight w3)) (3 ,mtmp ,log-off) (4 ,(%h-scratch b3)))
                                  `((5 . ,rp) (6 ,B)) 196 32))
                     (else
                      (%emit-btg! enc col (%pso enc 1 "mg_router_proj_b") (%ceil-div E 4) (%ceil-div B 8) 128
                                  `((0 ,hr-buf 0) (1 ,(%h-weight w0)) (2 ,(%h-weight w3)) (3 ,mtmp ,log-off) (4 ,(%h-scratch b3)))
                                  `((5 . ,rp) (6 ,B)) 196 8)))))
           (tape-patch-record-batch-align! col (fx+ bp 104) (* H 4) 256))
         (let* ((rbuf (graph-tape-encoder-moe-rho-buf-id enc))
                (opid (and oopp-router-imms (%pso enc 1 "mg_router_sel_oopp_b")))
                (mpid (and (not opid) (fx>= rbuf 0) (fx< eff-k K) (%pso enc 1 "mg_router_sel_mass_b")))
                (bs (cond
                      (opid
                       (%emit-gxb-tg! enc col opid B 32
                                      `((0 ,mtmp ,log-off) (1 ,(%h-weight w2))
                                        (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%rt-slot enc 8)))
                                      `((5 . ,rp) (6 ,eff-k . ,oopp-router-imms))))
                      (mpid
                       (let ((rst (if (fx= (graph-tape-encoder-moe-router-seen enc) 0) 1 0)))
                         (set! (graph-tape-encoder-moe-router-seen enc) (fx+ (graph-tape-encoder-moe-router-seen enc) 1))
                         (%emit-gxb-tg! enc col mpid B 32
                                        `((0 ,mtmp ,log-off) (1 ,(%h-weight w2))
                                          (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch rbuf)))
                                        `((5 . ,rp) (6 ,eff-k) (7 ,rst)))))
                      (else
                       (%emit-gxb-tg! enc col (%pso enc 1 "mg_router_sel_b") B 32
                                      `((0 ,mtmp ,log-off) (1 ,(%h-weight w2))
                                        (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)))
                                      `((4 . ,rp) (5 ,eff-k)))))))
           (tape-patch-record-batch-align! col (fx+ bs 92) (* H 4) 256))))
      ((9) ;; MOE_GU
       (let* ((H u0) (ff-e u1) (lk (graph-tape-encoder-last-k enc)) (eff-k (if (> lk 0) lk u2))
              (act u3) (le (graph-tape-encoder-last-E enc)) (E (if (> le 0) le 256))
              (split? (%has-w? w1)) (tt (if (%has-w? w0) t0 23)) (max-q (if (= B 1) 1 2))
              (vc (graph-tape-encoder-moe-verify-count enc)) (conf? (and (fx> vc 0) (fx< vc B))))
         (when (or conf? (and split? (fx= tt 23) (or (fx= B 3) (fx= B 4)))) (tape-patch-collector-mark-non-dyadic! col))
         (cond
           ((and (= B 1) (= expert-budget 0) (not split?) (= tt 2))
            (let ((f1 (%pso enc 1 "mg_moe_gu_b1_q4_0")))
              (if f1
                (%emit-tg! enc f1 (%ceil-div ff-e 4) eff-k 1 64 1 1 `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))) `((4 ,H) (5 ,ff-e) (6 ,act)))
                (%emit-tg! enc (%pso enc 0 "mg_moe_gu_fused_q4_0") (%ceil-div ff-e 16) eff-k 1 128 1 1 `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))) `((4 ,H) (5 ,ff-e) (6 ,act))))))
           ((and (not conf?) (<= B 3) (= expert-budget 0) split? (= tt 23) (%pso enc 1 "mg_moe_gu_b1_iq4xs"))
            => (lambda (fi) (%emit-btg! enc col fi (%ceil-div ff-e 4) (* B eff-k) 64 `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1)) (4 ,(%h-scratch b2))) `((5 ,H) (6 ,ff-e) (7 ,act) (8 ,eff-k)) 0 -1 eff-k)))
           ((and (= B 1) (= expert-budget 0) split? (memv tt '(8 12 13 23)))
            (%emit-tg! enc (%pso enc 0 (case tt ((8) "mg_moe_gu_split_q8_0") ((12) "mg_moe_gu_split_q4_k") ((13) "mg_moe_gu_split_q5_k") (else "mg_moe_gu_split_iq4xs"))) (%ceil-div ff-e 16) eff-k 1 128 1 1 `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,(%h-scratch b1)) (4 ,(%h-scratch b2))) `((5 ,H) (6 ,ff-e) (7 ,act))))
           (else
            (let* ((bkt (%rt-slot enc 2)) (pln (%rt-slot enc 1)) (twb (%h-scratch (graph-tape-encoder-last-tw-buf enc)))
                   (cm1-nm (and spec? sxh? (not (eq? wb-mode 'amx)) (spec-moe-gu-camx-name split? tt B ff-e H)))
                   (pk16-gu? (and cm1-nm (string-prefix? "mg_moe_gu_pk_f16_" cm1-nm) (%pso enc 1 cm1-nm)))
                   (all-amx? (and pk16-gu? (not run-lm?) (fx>= B 33) (not (prefill-audit-exact?))))
                   (eb-arg   (if all-amx? (bitwise-ior expert-budget #x80000000) expert-budget)))
              (when conf?
                (let* ((cpid (%pso enc 1 "mg_moe_confine_lookahead_b"))
                       (cbuf (graph-tape-encoder-moe-confine-buf-id enc))
                       (rst  (if (fx= (graph-tape-encoder-moe-confine-seen enc) 0) 1 0)))
                  (when (and cpid (fx>= cbuf 0))
                    (set! (graph-tape-encoder-moe-confine-seen enc) (fx+ (graph-tape-encoder-moe-confine-seen enc) 1))
                    (%emit-tg! enc cpid 1 1 1 32 1 1 `((0 ,(%h-scratch b1)) (1 ,twb) (2 ,(%h-scratch cbuf)))
                               `((3 ,B) (4 ,eff-k) (5 ,E) (6 ,vc) (7 ,rst))))))
              (%emit-btg! enc col (%pso enc 1 "mg_moe_coalesce_buckets") 1 1 32
                          `((0 ,(%h-scratch b1)) (1 ,bkt) (7 ,twb) (9 ,pln))
                          `((2 ,B) (3 ,eff-k) (4 ,E) (5 ,ff-e) (6 ,H) (8 ,eb-arg)) 176)
              (when (and all-amx? (fx> *moe-dn-mass-bps* 0))
                (let ((zpid (%pso enc 1 "mg_oopp_zero_u32_b")))
                  (when zpid (%emit-tg! enc zpid 64 1 1 256 1 1 `((0 ,(%rt-slot enc 8) 98304)) '((1 16384))))))
              (do ((q (if all-amx? 1 0) (fx+ q 1))) ((fx= q max-q))
                (let* ((fast-nm  (and (= q 0) spec? (spec-moe-gu-fast-name split? tt)))
                       (fast-pid (and fast-nm (%pso enc 1 fast-nm)))
                       (cm-nm    (and (= q 1) cm1-nm))
                       (cm-pid   (and cm-nm (%pso enc 1 cm-nm)))
                       (pk-gu?   (and cm-pid (string-prefix? "mg_moe_gu_pk_" cm-nm)))
                       (f16-gu?  (and cm-pid (string-prefix? "mg_moe_gu_pk_f16_" cm-nm)))
                       (sx-nm    (and (not cm-pid) (= q 1) spec? sxh? (<= B 8) (not (eq? wb-mode 'amx)) (spec-moe-gu-sx-name split? tt)))
                       (sx-pid   (and sx-nm (%pso enc 1 sx-nm)))
                       (pid (or fast-pid cm-pid sx-pid
                                (%pso enc 1 (if split?
                                              (if (= q 0) "mg_moe_gu_c1_iq4xs" "mg_moe_gu_amx_iq4xs")
                                              (if (= q 0) "mg_moe_gu_c1_q4_0"  "mg_moe_gu_amx_q4_0")))))
                       (tg (if (or sx-pid pk-gu?) 256 128)) (ioff (cond ((= q 0) 0) (pk-gu? 48) (else 24)))
                       (em-e (if (and f16-gu? all-amx? (fx> *moe-dn-mass-bps* 0)) 1 0)))
                  (if (not split?)
                    (%emit-indir! enc pid bkt ioff tg 1 1
                                  (append `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,bkt) (3 ,(%h-scratch b2)))
                                          (if f16-gu? `((8 ,(%rt-slot enc 8) 98304)) '()))
                                  (append `((4 ,H) (5 ,ff-e) (6 ,eff-k) (7 ,act)) (if f16-gu? `((9 ,em-e)) '())))
                    (%emit-indir! enc pid bkt ioff tg 1 1
                                  (append `((0 ,(%h-weight w0)) (1 ,(%h-weight w1)) (2 ,(%h-scratch b0)) (3 ,bkt) (4 ,(%h-scratch b2)))
                                          (if f16-gu? `((9 ,(%rt-slot enc 8) 98304)) '()))
                                  (append `((5 ,H) (6 ,ff-e) (7 ,eff-k) (8 ,act)) (if f16-gu? `((10 ,em-e)) '())))))))))))
      ((10) ;; MOE_DOWN_ACC
       (let* ((H u0) (ff-e u1) (lk (graph-tape-encoder-last-k enc))
              (eff-k (if (> lk 0) lk u2)) (tt (if (%has-w? w0) t0 2)) (max-q (if (= B 1) 1 2))
              (vc (graph-tape-encoder-moe-verify-count enc)) (conf? (and (fx> vc 0) (fx< vc B))))
         (when (or conf? (and (fx= tt 12) (or (fx= B 3) (fx= B 4)))) (tape-patch-collector-mark-non-dyadic! col))
         (cond
           ((and (not conf?) (<= B 3) (= expert-budget 0) (= tt 12) (%pso enc 1 "mg_moe_dn_b1_q4_k"))
            => (lambda (fq4k) (%emit-btg! enc col fq4k (%ceil-div H 4) B 64 `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3))) `((5 ,H) (6 ,ff-e) (7 ,eff-k)) 0 -1)))
           ((and (= B 1) (= expert-budget 0) (= tt 2) (fx<= eff-k 8) (%pso enc 1 "mg_moe_down_b1_q4_0"))
            => (lambda (fd) (%emit-tg! enc fd (%ceil-div H 4) 1 1 256 1 1 `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3))) `((5 ,H) (6 ,ff-e) (7 ,eff-k)))))
           ((and (= B 1) (= expert-budget 0) (memv tt '(2 8 12 13 14)))
            (%emit-tg! enc (%pso enc 0 (case tt ((8) "mg_moe_down_q8_0") ((12) "mg_moe_down_q4_k") ((13) "mg_moe_down_q5_k") ((14) "mg_moe_down_q6_k") (else "mg_moe_down_q4_0")))
                       (%ceil-div H 16) 1 1 128 1 1
                       `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                       `((5 ,H) (6 ,ff-e) (7 ,eff-k))))
           (else
            (let* ((bkt (%rt-slot enc 2)) (mtmp (%rt-slot enc 3))
                   (cm1-nm (and spec? sxh? (not (eq? wb-mode 'amx)) (spec-moe-dn-camx-name tt B H ff-e)))
                   (f16-dn? (and cm1-nm (string-prefix? "mg_moe_dn_pk_f16_" cm1-nm) (%pso enc 1 cm1-nm)))
                   (all-amx? (and f16-dn? (not run-lm?) (fx>= B 33) (not (prefill-audit-exact?)))))
              (do ((q (if all-amx? 1 0) (fx+ q 1))) ((fx= q max-q))
                (let* ((fast-nm  (and (= q 0) spec? (spec-moe-dn-fast-name tt)))
                       (fast-pid (and fast-nm (%pso enc 1 fast-nm)))
                       (cm-nm    (and (= q 1) cm1-nm))
                       (cm-pid   (and cm-nm (%pso enc 1 cm-nm)))
                       (pk-dn?   (and cm-pid (string-prefix? "mg_moe_dn_pk_" cm-nm)))
                       (pk16-dn? (and cm-pid (string-prefix? "mg_moe_dn_pk_f16_" cm-nm)))
                       (sx-nm    (and (not cm-pid) (= q 1) spec? sxh? (<= B 8) (not (eq? wb-mode 'amx)) (spec-moe-dn-sx-name tt)))
                       (sx-pid   (and sx-nm (%pso enc 1 sx-nm)))
                       (pid (or fast-pid cm-pid sx-pid (%pso enc 1 (if (= q 0) "mg_moe_dn_c1" "mg_moe_dn_amx") (+ 3 q) 1 tt 0 0)))
                       (tg (if (or sx-pid pk-dn?) 256 128)) (ioff (if (= q 0) 12 36))
                       (mbps (if (and pk16-dn? all-amx?) *moe-dn-mass-bps* 0)))
                  (%emit-indir! enc pid bkt ioff tg 1 1
                                (append `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,bkt) (3 ,mtmp))
                                        (if pk16-dn? `((7 ,(%rt-slot enc 8) 98304)) '()))
                                (append `((4 ,H) (5 ,ff-e) (6 ,eff-k)) (if pk16-dn? `((8 ,mbps)) '())))))
              (let* ((red-h? (and f16-dn? (%pso enc 1 "mg_moe_down_reduce_h")))
                     (br (%emit-th! enc (or red-h? (%pso enc 1 "mg_moe_down_reduce"))
                                    (if red-h? (%ceil-div H 4) H) B 1 256 1 1
                                    `((0 ,mtmp) (1 ,(%h-scratch b2)) (2 ,(%h-scratch b3)))
                                    `((3 ,H) (4 ,eff-k) (5 ,B)))))
                (tape-patch-record-batch-mul! col (fx+ br 12) 1)
                (tape-patch-record-batch-mul! col (fx+ br 184) 1)))))))
      ((11) ;; SHEXP_DOWN_ADD
       (let* ((tt (if (%has-w? w0) t0 8))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-shexp-down-plan tt B sxh? u0 u1)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           (sp-p (%emit-btg! enc col sp-p (%ceil-div u0 (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                             bufs `((4 ,u0) (5 ,u1) (6 ,B)) 184 (plan-tm sp)))
           ((and (= B 1) (memv tt '(8 13 14)))
            (%emit-tg! enc (%pso enc 0 (case tt ((13) "mg_shexp_down_add_q5_k") ((14) "mg_shexp_down_add_q6_k") (else "mg_shexp_down_add_q8_0")))
                       (%ceil-div u0 16) 1 1 128 1 1 bufs `((4 ,u0) (5 ,u1))))
           ((and (<= B mv4-max) (%pso enc 1 "mg_shexp_down_add_sb_tt"))
            (%emit-btg! enc col (%pso enc 1 "mg_shexp_down_add_sb_tt") (%ceil-div u0 16) 1 128 bufs `((4 ,u0) (5 ,u1) (6 ,B) (7 ,tt)) 184))
           ((= tt 8) (%emit-btg! enc col (%pso enc 1 "mg_shexp_down_add_b_q8_0") (%ceil-div u0 64) (%ceil-div B 32) 128 bufs `((4 ,u0) (5 ,u1) (6 ,B)) 184 32))
           (else (%emit-btg! enc col (%pso enc 1 "mg_shexp_down_add_b_tt") (%ceil-div u0 64) (%ceil-div B 32) 128 bufs `((4 ,u0) (5 ,u1) (6 ,B) (7 ,tt)) 184 32)))))
      ((12) ;; HC_GROUP_RMSNORM
       (%emit-btg! enc col (%pso enc 1 "mg_hc_group_rmsnorm_b") u1 B 256
                   `((0 ,(%h-scratch b0)) (1 ,(%h-weight w0)) (2 ,(%h-scratch b1)))
                   `((3 ,u0) (4 ,u1) (5 ,f0)) 0 -1))
      ((13) ;; HC_DOWN_INJECT
       (let* ((N u0) (CH u1) (LR u2) (tt (if (%has-w? w0) t0 8))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-hc-down-plan tt B sxh? N CH)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           ((and (= B 1) (= tt 13))
            (%emit-tg! enc (%pso enc 0 "mg_hc_down_inject_q5_k") (%ceil-div N 4) 1 1 128 1 1
                       bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,f0))))
           (sp-p (%emit-btg! enc col sp-p (%ceil-div N (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                             bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0)) 188 (plan-tm sp)))
           ((and (<= B mv4-max) (= tt 8) (%pso enc 1 "mg_hc_down_sb_q8_0"))
            (%emit-btg! enc col (%pso enc 1 "mg_hc_down_sb_q8_0") (%ceil-div N 16) 1 128 bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0)) 188))
           ((and (<= B mv4-max) (%pso enc 1 "mg_hc_down_sb_tt"))
            (%emit-btg! enc col (%pso enc 1 "mg_hc_down_sb_tt") (%ceil-div N 16) 1 128 bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0) (9 ,tt)) 188))
           ((= tt 8) (%emit-btg! enc col (%pso enc 1 "mg_hc_down_inject_b_q8_0") (%ceil-div N 16) (%ceil-div B 16) 128 bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0)) 188 16))
           (else (%emit-btg! enc col (%pso enc 1 "mg_hc_down_inject_b_tt") (%ceil-div N 16) (%ceil-div B 16) 128 bufs `((4 ,N) (5 ,CH) (6 ,LR) (7 ,B) (8 ,f0) (9 ,tt)) 188 16)))))
      ((14) ;; HC_UP_MIX
       (let* ((H u0) (LR u1) (ns u2) (tt (if (%has-w? w0) t0 14))
              (bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0)) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2))))
              (sp   (and spec? (not (and (> B mv4-max) (eq? wb-mode 'amx))) (spec-hc-up-plan tt B sxh? H LR)))
              (sp-p (and sp (%pso enc 1 (plan-name sp)))))
         (cond
           (sp-p (%emit-btg! enc col sp-p (%ceil-div H (plan-rpt sp)) (plan-gy sp) (plan-tg sp)
                             bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B)) 188 (plan-tm sp)))
           ((and (<= B mv4-max) (%pso enc 1 "mg_hc_up_mix_sb"))
            (%emit-btg! enc col (%pso enc 1 "mg_hc_up_mix_sb") (%ceil-div H 16) 1 128
                        bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B) (8 ,tt)) 188))
           (else (%emit-btg! enc col (%pso enc 1 "mg_hc_up_mix_b") (%ceil-div H 64) (%ceil-div B 32) 128
                             bufs `((4 ,H) (5 ,LR) (6 ,ns) (7 ,B) (8 ,tt)) 188 32)))))
      ((15) ;; HC_POST_INJECT
       (let ((base (%emit-th! enc (%pso enc 1 "mg_hc_post_inject_b") u0 B 1 256 1 1
                              `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))) `((3 ,u0) (4 ,u1) (5 ,B)))))
         (tape-patch-record-batch-mul! col (fx+ base 12) 1) (tape-patch-record-batch-mul! col (fx+ base 184) 1)))
      ((16) ;; PLE_GATE_CONV
       (let ((p-prep (and (fx>= B 32) (%pso enc 1 "mg_ple_gate_prep_b")))
             (p-fir  (and (fx>= B 32) (%pso enc 1 "mg_ple_conv_fir_b")))
             (p-com  (and (fx>= B 32) (%pso enc 1 "mg_ple_conv_hist_commit_b"))))
         (if (and p-prep p-fir p-com)
           (begin
             (%emit-btg! enc col p-prep u1 B 256
                         `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                           (3 ,(%h-weight w0)) (4 ,(%h-weight w1)) (5 ,(%h-weight w2)))
                         `((6 ,u0) (7 ,u1) (8 ,B) (9 ,f0)) 184 -1)
             (let ((bfir (%emit-btg! enc col p-fir u1 B 256
                                     `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w3)) (3 ,(%h-scratch b3)))
                                     `((4 ,u0) (5 ,pos0) (6 ,u1) (7 ,u2) (8 ,B) (9 ,(u32vector-ref op 20))) 192 -1)))
               (tape-patch-record-pos! col (fx+ bfir 180)))
             (let ((bcom (%emit-btg! enc col p-com u1 1 256
                                     `((0 ,(%h-scratch b1)) (1 ,(%h-scratch b3)))
                                     `((2 ,u0) (3 ,pos0) (4 ,u1) (5 ,u2) (6 ,B)) 192 0)))
               (tape-patch-record-pos! col (fx+ bcom 180))))
           (let ((base (%emit-btg! enc col (%pso enc 1 "mg_ple_gate_and_conv_b") u1 1 256
                                   `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-scratch b2))
                                     (3 ,(%h-weight w0)) (4 ,(%h-weight w1)) (5 ,(%h-weight w2)) (6 ,(%h-weight w3)) (7 ,(%h-scratch b3)))
                                   `((8 ,u0) (9 ,pos0) (10 ,u1) (11 ,u2) (12 ,B) (13 ,f0) (14 ,(u32vector-ref op 20))) 192)))
             (tape-patch-record-pos! col (fx+ base 180))))))
      ((17) ;; GDN_CONV_SILU (`ro-flag`: 0=write, 1=ro-linear, 3=ro-tree)
       (let* ((ro-flag (cond ((= gdn-ro-mode 2) 3) ((= gdn-ro-mode 1) 1) (else 0)))
              (base (%emit-th! enc (%pso enc 1 "mg_gdn_conv1d_silu_b") u0 1 1 256 1 1
                               `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w0)) (6 ,(%rt-slot enc 1)))
                               `((3 ,u0) (4 ,(quotient s0 4)) (5 ,B) (7 ,ro-flag)))))
         (tape-patch-record-batch-mul! col (fx+ base 184) 1)))
      ((18) ;; GDN_L2NORM_QK
       (%emit-btg! enc col (%pso enc 1 "mg_gdn_l2norm_qk_b") (* 2 u0) B 128
                   `((0 ,(%h-scratch b0))) `((1 ,u0) (2 ,u1) (3 ,(quotient s0 4)) (4 ,f0)) 0 -1))
      ((19) ;; GDN_RECURRENCE (`gate_act`: bit1=ro, bit2=tree-wy)
       (let* ((nk u0) (nv u1) (dk u2)
              (ro-ok? (and (<= B (dispatch-policy-snapshot-gdn-readonly-max-b ps)) (= dk 128)))
              (ga (cond ((and (= gdn-ro-mode 2) ro-ok?) (bitwise-ior u3 6)) ((and (= gdn-ro-mode 1) ro-ok?) (bitwise-ior u3 2)) (else u3)))
              (wide? (= dk (dispatch-policy-snapshot-gdn-wide-tg-dk ps)))
              (b1-pid   (and (= B 1) (= gdn-ro-mode 0) (= dk 128) (%pso enc 1 "mg_gdn_recurrence_b1")))
              (nlin-pid (and (fp-gdn-narrow-linear-admissible? B gdn-ro-mode dk) (%pso enc 1 "mg_gdn_recurrence_narrow_b")))
              (ntre-pid (and (> B 1) (<= B 16) (or (= gdn-ro-mode 1) (= gdn-ro-mode 2)) ro-ok? (%pso enc 1 "mg_gdn_recurrence_tree_narrow_b")))
              (c16-pid  (and wide? (= gdn-ro-mode 0) (>= B 32) (%pso enc 1 "mg_gdn_recurrence_c16_b")))
              (bufs `((0 ,(%h-scratch b0)) (1 ,(%h-scratch b1)) (2 ,(%h-weight w0)) (3 ,(%h-weight w1))
                      (4 ,(%h-weight w2)) (5 ,(%h-scratch b2)) (6 ,(%h-scratch b3)))))
         (cond
           (b1-pid   (%emit-tg! enc b1-pid nv 1 1 512 1 1 bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,ga) (11 ,f0))))
           (nlin-pid (%emit-btg! enc col nlin-pid nv 1 512 bufs `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0)) 188))
           (ntre-pid (%emit-btg! enc col ntre-pid nv 1 512 (append bufs `((13 ,(%rt-slot enc 1)))) `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0)) 188))
           (c16-pid
             (%emit-btg! enc col c16-pid nv 4 256
                         (append bufs `((13 ,(%rt-slot enc 1)))) `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0)) 188)
             (%emit-btg! enc col (%pso enc 1 "mg_gdn_rmsnorm_gate_b") nv B 128
                         `((0 ,(%h-scratch b0)) (1 ,(%h-weight w2)) (2 ,(%h-scratch b3))) `((3 ,nk) (4 ,nv) (5 ,ga) (6 ,f0)) 0 -1))
           (else
             (%emit-btg! enc col (%pso enc 1 "mg_gdn_recurrence_b") nv (if wide? 2 1) (if wide? 512 128)
                         (append bufs `((13 ,(%rt-slot enc 1)))) `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,ga) (12 ,f0)) 188)
             (when wide? (%emit-btg! enc col (%pso enc 1 "mg_gdn_rmsnorm_gate_b") nv B 128
                                     `((0 ,(%h-scratch b0)) (1 ,(%h-weight w2)) (2 ,(%h-scratch b3))) `((3 ,nk) (4 ,nv) (5 ,ga) (6 ,f0)) 0 -1))))))
      ((20) ;; LM_HEAD_ARGMAX (`FP-1a` rule: zero-waste tail-only row slice `[lm-off .. B-1]`)
       (set! (graph-tape-encoder-last-lm-nb enc) 0)
       (when run-lm?
         (let* ((V u0) (H u1) (tt (if (%has-w? w0) t0 14))
                (lm-off (fp-lmhead-row-offset B)) (lmB (fx- B lm-off)) (x-off (fx* lm-off H 4)) (o-off (fx* lm-off 4))
                (_nd    (when (fx> lm-off 0) (tape-patch-collector-mark-non-dyadic! col)))
                (sl-buf (graph-tape-encoder-shortlist-buf-id enc)) (sl-len (graph-tape-encoder-shortlist-len enc))
                (sl-q4-buf (graph-tape-shortlist-q4gpu-buf-id enc)) (sl-q4-len (graph-tape-shortlist-q4gpu-len enc))
                (sl-q4-ok? (and (fx>= lmB 2) (fx<= lmB 32)
                                (lmhead-shortlist-q4gpu-admissible?
                                  (dispatch-policy-snapshot-enable-shortlist? ps)
                                  sl-buf sl-len sl-q4-buf sl-q4-len V tt H (fxmin 16 lmB))))
                (sl-q4-v16 (and sl-q4-ok? (fx>= lmB 9) (%pso enc 1 "mg_lmhead_q4gpu_frspec_m16")))
                (sl-q4-pid (or sl-q4-v16 (and sl-q4-ok? (%pso enc 1 "mg_lmhead_q4gpu_frspec_m8"))))
                (sl-q6-buf (graph-tape-shortlist-q6kgpu-buf-id enc)) (sl-q6-len (graph-tape-shortlist-q6kgpu-len enc))
                (sl-q6-env (getenv "KONTINUUM_Q6K_GPU_SHORTLIST" #f))
                (sl-q6-ok? (and (not sl-q4-pid)
                                (not (and (string? sl-q6-env) (string=? sl-q6-env "0")))
                                (q6k-gpu-lmhead-dispatch-admissible?
                                  (dispatch-policy-snapshot-enable-shortlist? ps)
                                  (fx>= sl-buf 0) (fx>= sl-q6-buf 0)
                                  sl-len sl-q6-len V tt H lmB)))
                (sl-q6-v16 (and sl-q6-ok? (fx>= lmB 9) (%pso enc 1 "mg_lmhead_q6kgpu_frspec_m16")))
                (sl-q6-pid (or sl-q6-v16 (and sl-q6-ok? (%pso enc 1 "mg_lmhead_q6kgpu_frspec_m8"))))
                (sl-amx-ok? (and (not sl-q4-pid) (not sl-q6-pid)
                                 (lmhead-shortlist-amx-admissible?
                                   (dispatch-policy-snapshot-enable-shortlist? ps) sl-buf sl-len V tt H lmB)))
                (sl-km-ok?  (and sl-amx-ok? (fx= tt 14) (fx= (fxand H 255) 0)))
                (sl-km-v16  (and sl-km-ok? (fx>= lmB 9) (%pso enc 1 "mg_lmhead_shortlist_kmajor_pf_f32_q6_k_m16")))
                (sl-km-pid  (or sl-km-v16 (and sl-km-ok? (%pso enc 1 "mg_lmhead_shortlist_kmajor_pf_f32_q6_k_m8"))))
                (sl-amx-v16 (and (not sl-km-pid) sl-amx-ok? (fx>= lmB 9)
                                 (%pso enc 1 (if (fx= tt 14)
                                               "mg_lmhead_shortlist_r1_pk_v16_f16_q6_k"
                                               "mg_lmhead_shortlist_r1_pk_v16_f16_q4_0"))))
                (sl-amx-tm  (lmhead-shortlist-tile-m lmB (and (or sl-km-v16 sl-amx-v16) #t)))
                (sl-amx-bn  (if sl-km-pid 32 64))
                (sl-amx-pid (or sl-km-pid
                                sl-amx-v16
                                (and sl-amx-ok?
                                     (%pso enc 1 (if (fx= tt 14)
                                                   "mg_lmhead_shortlist_r1_pk_v8_f16_q6_k"
                                                   "mg_lmhead_shortlist_r1_pk_v8_f16_q4_0")))))
                (sl-pid (and (not sl-amx-pid) (dispatch-policy-snapshot-enable-shortlist? ps) (>= sl-buf 0) (> sl-len 0) (<= sl-len V) (%pso enc 1 "mg_lmhead_shortlist")))
                (red-bufs `((0 ,(%h-scratch b2)) (1 ,(%h-scratch b3)) (2 ,(%h-scratch b4) ,o-off) (3 ,(%h-scratch b5) ,o-off)))
                (emit-red! (lambda (nb b1?)
                             (set! (graph-tape-encoder-last-lm-nb enc) nb)
                             (if b1? (%emit-tg! enc (%pso enc 0 "mg_argmax_reduce") 1 1 1 256 1 1 red-bufs `((4 ,nb)))
                               (%emit-gxb-tg! enc col (%pso enc 1 "mg_argmax_reduce_b") lmB 256 red-bufs `((4 ,nb))))))
                (std-bufs `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch b2)) (3 ,(%h-scratch b3))))
                (lm-sp   (and spec? (<= lmB (dispatch-policy-snapshot-lm-spec-max-batch ps))
                              (not (and (> lmB mv4-max) (eq? wb-mode 'amx)))
                              (let ((p (spec-lmhead-q6k-plan tt lmB sxh? V H)))
                                (and p (not (and (= tt 2) (>= lmB 3) (string-prefix? "mg_lmhead_spec_" (plan-name p)))) p))))
                (lm-sp-p (and lm-sp (%pso enc 1 (plan-name lm-sp)))))
           (cond
             (sl-q4-pid (let ((nb (%ceil-div sl-len 64))
                              (tm (if sl-q4-v16 16 8)))
                          (%emit-btg! enc col sl-q4-pid nb (%ceil-div lmB tm) 256
                                      `((0 ,(%h-scratch sl-q4-buf)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch sl-buf)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                                      `((5 ,sl-len) (6 ,H) (7 ,lmB) (8 ,f0) (9 ,nb)) 184 tm) (emit-red! nb #f)))
             (sl-q6-pid (let ((nb (%ceil-div sl-len 64))
                              (tm (if sl-q6-v16 16 8)))
                          (%emit-btg! enc col sl-q6-pid nb (%ceil-div lmB tm) 256
                                      `((0 ,(%h-scratch sl-q6-buf)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch sl-buf)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                                      `((5 ,sl-len) (6 ,H) (7 ,lmB) (8 ,f0) (9 ,nb)) 184 tm) (emit-red! nb #f)))
             (sl-amx-pid (let ((nb (%ceil-div sl-len sl-amx-bn)))
                           (%emit-btg! enc col sl-amx-pid nb (%ceil-div lmB sl-amx-tm) 256
                                       `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch sl-buf)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                                       `((5 ,sl-len) (6 ,H) (7 ,lmB) (8 ,f0) (9 ,nb)) 184 sl-amx-tm) (emit-red! nb #f)))
             (sl-pid (let ((nb (%ceil-div sl-len 16)))
                       (%emit-btg! enc col sl-pid nb (%ceil-div lmB 4) 128
                                   `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch sl-buf)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                                   `((5 ,sl-len) (6 ,V) (7 ,H) (8 ,lmB) (9 ,f0) (10 ,nb) (11 ,tt)) 188 4) (emit-red! nb #f)))
             (lm-sp-p (let ((nb (%ceil-div V (plan-rpt lm-sp))))
                        (%emit-btg! enc col lm-sp-p nb (plan-gy lm-sp) (plan-tg lm-sp) std-bufs `((4 ,V) (5 ,H) (6 ,lmB) (7 ,f0) (8 ,nb)) 184 (plan-tm lm-sp)) (emit-red! nb #f)))
             ((= lmB 1) (let ((nb (%ceil-div V 16)))
                          (%emit-tg! enc (%pso enc 0 "mg_lmhead_project") nb 1 1 128 1 1
                                     `((0 ,(%h-weight w0)) (1 ,(%h-scratch b0) ,x-off) (2 ,(%h-scratch b1)) (3 ,(%h-scratch b2)) (4 ,(%h-scratch b3)))
                                     `((5 ,V) (6 ,H) (7 ,tt) (8 ,f0) (9 0))) (emit-red! nb #t)))
             ((and (= tt 14) (dispatch-policy-snapshot-lm-q6k-nr2? ps) (<= lmB mv8-max) (%pso enc 1 "mg_lmhead_q6k_nr2"))
              => (lambda (pid) (let ((nb (%ceil-div V 8))) (%emit-btg! enc col pid nb 1 128 std-bufs `((4 ,V) (5 ,H) (6 ,lmB) (7 ,f0) (8 ,nb)) 184) (emit-red! nb #f))))
             (else
              (let* ((nb (%ceil-div V 64)) (bm16? (<= lmB (dispatch-policy-snapshot-lm-amx-bm16-max-b ps))) (tm (if bm16? 16 32))
                     (pid (%pso enc 1 "mg_lmhead_amx" (if bm16? 6 2) 1 tt 1 (if bm16? 1 0))))
                (%emit-btg! enc col pid nb (%ceil-div lmB tm) 128 std-bufs `((4 ,V) (5 ,H) (6 ,lmB) (7 ,f0) (8 ,nb)) 184 tm)
                (emit-red! nb #f)))))))
      (else (void)))))
