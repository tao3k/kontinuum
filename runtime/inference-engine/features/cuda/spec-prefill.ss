;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Whole-Model `M`-Way Weight-Shared Speculative Verification
;;; (`M=4/8`, `0-ULP` Exact Parity, Zero-Replay Multi-Slot `GDN` Instant
;;; `1-CB BLIT_COPY` Rollback Ring, Optional Batched `M`-Way Conformal
;;; `VCE-2` Wave Fusion) + Dynamic-CC Tensor Core `mma.sync` & Native
;;; `OOPP x EMMU-KV` Block-Sparse Chunked Prefill Engine
;;; (`runtime/inference-engine/features/cuda/spec-prefill.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-blit-copy-256b!
                 u8-put-f32-le! u8-ref-f32-le u8-ref-u32-le u32s->u8v-le
                 +gpu-flag-graph-capture+ +gpu-flag-graph-replay+
                 +gpu-flag-graph-destroy+ tape-record-set-graph-mode!)
        (only-in "./gguf-reader.ss"
                 cuda-gguf-tensor-dims cuda-gguf-tensor-offset
                 cuda-gguf-index-meta cuda-gguf-index-tensors)
        (only-in "./silicon-probe.ss" probe-cuda-silicon-caps) (prefix-in "./nvrtc-certify.ss" nvrtc.)
        (only-in "./ast/tensorcore-oopp.ss" cuda-caps-supports-tensorcore-mma? build-cuda-tensorcore-oopp-cst)
        (only-in "./ast/spec-prefill-ops.ss" build-cuda-whole-model-spec-prefill-cst)
        (only-in "./ast/hybrid-spec-tree-ops.ss" build-cuda-hybrid-spec-tree-cst)
        (only-in "./ast/paged-emmu-batch-ops.ss" build-cuda-paged-emmu-batch-ops-cst)
        (only-in "./ast/multisess-spec-ops.ss" build-cuda-multisess-spec-ops-cst)
        (only-in "./ast/spec-moe-ops.ss" build-cuda-whole-model-spec-moe-cst)
        (only-in "./ast/grouped-moe-ops.ss" build-cuda-grouped-moe-ops-cst)
        (only-in "./ast/q80-m8-batch-ops.ss" build-cuda-q80-m8-batch-ops-cst)
        (only-in "./ast/m16-fused-batch-ops.ss" build-cuda-m16-fused-batch-ops-cst)
        (only-in "./ast/vce2-batch-spec.ss" build-cuda-vce2-batch-spec-cst cuda-vce2-batch-attach! cuda-vce2-batch-emit-lmhead!)
        (only-in "./resident-graph.ss"
                 cuda-whole-model-engine cuda-whole-model-engine-dev cuda-whole-model-engine-idx
                 cuda-whole-model-engine-layer-bufs cuda-whole-model-engine-layer-base-offs
                 cuda-whole-model-engine-layer-states cuda-whole-model-engine-emb-buf
                 cuda-whole-model-engine-out-w-buf cuda-whole-model-engine-out-norm-buf
                 cuda-whole-model-engine-use-vce? cuda-whole-model-engine-vce-bufs)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-resolve-pso!
                 blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket! blind-gpu-dev-release-tickets!))

(export (struct-out cuda-whole-model-spec-ctx)
        cuda-whole-model-spec-attach! cuda-whole-model-spec-wave!
        cuda-whole-model-spec-rollback! cuda-whole-model-spec-verify-and-commit!
        cuda-whole-model-chunked-prefill! cuda-whole-model-spec-reset-telemetry!
        cuda-whole-model-spec-detach!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-whole-model-spec-ctx
  (base max-batch tc-enabled? psos bufs snap-states snap-slots
   rollback-tapes rollback-n vce-batch-psos vce-batch-bufs vce-tau-mnats vce-max-surv
   zero-replay-rollbacks replay-fallbacks
   graph-slot-m4 graph-m4-captured? graph-m4-tape graph-m4-n)
  transparent: #t final: #t)

(def (%f32->u32 x) (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def (%model-cfg idx)
  (let* ((meta (cuda-gguf-index-meta idx)) (tmap (cuda-gguf-index-tensors idx))
         (arch (or (hash-get meta "general.architecture") "qwen35moe"))
         (mp   (lambda (k d) (or (hash-get meta (string-append arch "." k)) d))))
    (vector (mp "block_count" 40) (mp "embedding_length" 2048) (mp "attention.head_count" 16)
            (mp "attention.head_count_kv" 2) (mp "attention.key_length" 256) (mp "rope.dimension_count" 64)
            (exact->inexact (mp "rope.freq_base" 10000000.0)) (exact->inexact (mp "attention.layer_norm_rms_epsilon" 1e-6))
            (mp "expert_count" 256) (mp "expert_used_count" 8) (mp "expert_feed_forward_length" 512)
            (mp "expert_shared_feed_forward_length" 512) (mp "ssm.group_count" 16) (mp "ssm.time_step_rank" 32)
            (mp "ssm.state_size" 128) (cadr (cuda-gguf-tensor-dims (hash-ref tmap "output.weight"))))))

(def (cuda-whole-model-spec-attach! (eng : cuda-whole-model-engine)
                                    max-batch: (max-b : :fixnum := 64)
                                    graph-slot-m4: (gs4 : :fixnum := 1)
                                    snap-slots: (nslots-in : :fixnum := 3)
                                    use-vce-batch?: (use-vb? : :boolean := #t)
                                    vce-tau-mnats: (vce-tau : :fixnum := 100)
                                    vce-max-surv: (vce-cap : :fixnum := 4096))
  => cuda-whole-model-spec-ctx
  (let* ((dev  (cuda-whole-model-engine-dev eng)) (idx (cuda-whole-model-engine-idx eng))
         (tmap (cuda-gguf-index-tensors idx)) (cfg (%model-cfg idx))
         (nl (vector-ref cfg 0)) (H (vector-ref cfg 1)) (nh (vector-ref cfg 2)) (nkv (vector-ref cfg 3))
         (hd (vector-ref cfg 4)) (nexp (vector-ref cfg 8)) (topk (vector-ref cfg 9))
         (mffn (vector-ref cfg 10)) (sffn (vector-ref cfg 11)) (nk (vector-ref cfg 12))
         (nv (vector-ref cfg 13)) (dk (vector-ref cfg 14)) (V (vector-ref cfg 15))
         (conv-ch (+ (* 2 nk dk) (* nv dk))) (vdim (* nv dk)) (qdim (* nh hd)) (kvdim (* nkv hd))
         (nslots (max 1 (min 7 nslots-in))) (caps (probe-cuda-silicon-caps dev))
         (tc?  (and caps (cuda-caps-supports-tensorcore-mma? caps)))
         (vb?  (and use-vb? (cuda-whole-model-engine-use-vce? eng) (fx>= (length (cuda-whole-model-engine-vce-bufs eng)) 3)))
         (alloc (lambda (n) (let ((b (blind-gpu-dev-alloc-buf! dev n 0))) (unless (fx>= b 0) (error "cuda-spec-attach: alloc" n b)) b)))
         (phys (nvrtc.cuda-silicon-caps->stile-physics caps)))
    (nvrtc.cuda-certified-load-library! dev 5 phys
      (list (list 'spec-prefill-ops 'high-occ-cta 8 (build-cuda-whole-model-spec-prefill-cst)) (list 'hybrid-spec-tree-ops 'high-occ-cta 6 (build-cuda-hybrid-spec-tree-cst))
            (list 'paged-emmu-batch-ops 'high-occ-cta 8 (build-cuda-paged-emmu-batch-ops-cst)) (list 'multisess-spec-ops 'high-occ-cta 4 (build-cuda-multisess-spec-ops-cst))) "cuda-spec-attach: NVRTC slot 5")
    (nvrtc.cuda-certified-load-library! dev 6 phys
      (append (list (list 'spec-moe-ops 'high-occ-cta 8 (build-cuda-whole-model-spec-moe-cst)) (list 'grouped-moe-ops 'high-occ-cta 10 (build-cuda-grouped-moe-ops-cst))
                    (list 'q80-m8-batch-ops 'high-occ-cta 6 (build-cuda-q80-m8-batch-ops-cst)) (list 'm16-fused-batch-ops 'high-occ-cta 10 (build-cuda-m16-fused-batch-ops-cst)))
              (if vb? (list (list 'vce2-batch-spec 'high-occ-cta 6 (build-cuda-vce2-batch-spec-cst))) '())) "cuda-spec-attach: NVRTC slot 6")
    (when tc? (nvrtc.cuda-certified-load-library! dev 7 phys (list (list 'tensorcore-oopp 'tc-mma 8 (build-cuda-tensorcore-oopp-cst))) "cuda-spec-attach: NVRTC slot 7"))
    (let* ((rp (lambda (s n) (blind-gpu-dev-resolve-pso! dev s n 0 0 0 0)))
           (psos (vector
                   (rp 0 "kont_cuda_quantize_q8_1_f32") (rp 0 "kont_cuda_dp4a_gemm_q6_k_f32")
                   (rp 1 "kont_cuda_dp4a_gemm_q8_0_f32") (rp 3 "kont_cuda_rmsnorm_q8_1_f32")
                   (rp 3 "kont_cuda_q8_0_fused4_f32") (rp 3 "kont_cuda_shexp_q8_0_gu_swiglu_f32")
                   (rp 3 "kont_cuda_shexp_q8_0_down_inline_q8_f32") (rp 5 "kont_cuda_gdn_conv1d_silu_batch_f32")
                   (rp 5 "kont_cuda_gdn_state_batch_f32") (rp 5 "kont_cuda_gdn_rmsnorm_gated_batch_q8_1_f32")
                   (rp 5 "kont_cuda_qwen35_qkv_prep_batch_f32") (rp 5 "kont_cuda_oopp_gqa_causal_batch_q8_1_f32")
                   (rp 5 "kont_cuda_argmax_batch_stage1_f32") (rp 5 "kont_cuda_argmax_batch_stage2_f32")
                   (rp 6 "kont_cuda_router_logits_batch_f32") (rp 6 "kont_cuda_router_topk_batch_f32")
                   (rp 6 "kont_cuda_moe_batch_q4k_swiglu_f32") (rp 6 "kont_cuda_moe_batch_q5k_down_acc_f32")
                   (rp 6 "kont_cuda_dequant_q8_0_to_f16u32") (rp 6 "kont_cuda_add_inplace_f32")
                   (if tc? (rp 7 "kont_cuda_f32_to_f16_pack_u32") -1) (if tc? (rp 7 "kont_cuda_tc_mma_gemm_f16_f32") -1)
                   (rp 2 "kont_cuda_embed_q8_0_lookup_f32")))
           (lm-m (min max-b 16))
           (bufs (vector
                   (alloc (* max-b H 4)) (alloc (* max-b H 4))
                   (alloc (* max-b (fxquotient (max H vdim qdim (* topk mffn)) 32) 40))
                   (alloc (* max-b (max conv-ch (* 2 qdim)) 4)) (alloc (* max-b (max vdim qdim) 4))
                   (alloc (* max-b nv 4)) (alloc (* max-b nv 4)) (alloc (* max-b vdim 4))
                   (alloc (* max-b kvdim 4)) (alloc (* max-b kvdim 4)) (alloc (* max-b qdim 4))
                   (alloc (* max-b nexp 4)) (alloc (* max-b topk 4)) (alloc (* max-b topk 4))
                   (alloc (* max-b 4)) (alloc (* max-b topk mffn 4)) (alloc (* max-b sffn 4))
                   (alloc (* lm-m V 4)) (alloc (* lm-m 256 4)) (alloc (* lm-m 256 4))
                   (alloc (* lm-m 4)) (alloc (* lm-m 4)) (alloc 16) (alloc 64)
                   (if tc? (alloc (* (max conv-ch (* 2 qdim)) H 2)) -1)
                   (if tc? (alloc (* max-b (max H vdim qdim) 2)) -1)
                   (if tc? (alloc (* max-b H 4)) -1) (alloc (* max-b 4))))
           (snaps (make-vector nl #f)) (lsts (cuda-whole-model-engine-layer-states eng))
           (csz (* 3 conv-ch 4)) (ssz (* nv dk dk 4)) (rbtapes (make-vector nslots #f)) (rbn 0))
      (let-values (((vb-psos vb-bufs) (if vb? (cuda-vce2-batch-attach! dev 6 V lm-m vce-cap) (values #f #f))))
        (let slp ((s 0)) (when (fx< s nslots) (vector-set! rbtapes s (make-u8vector (* nl 2 256) 0)) (slp (fx+ s 1))))
        (let lp ((l 0))
          (when (fx< l nl)
            (when (hash-get tmap (string-append "blk." (number->string l) ".ssm_a"))
              (let ((sc (alloc (* nslots csz))) (ss (alloc (* nslots ssz))) (st (vector-ref lsts l)))
                (vector-set! snaps l (cons sc ss))
                (let slp ((s 0))
                  (when (fx< s nslots)
                    (let ((rt (vector-ref rbtapes s)))
                      (pack-gpu-blit-copy-256b! rt rbn sc (car st) csz (* s csz) 0)
                      (pack-gpu-blit-copy-256b! rt (fx+ rbn 1) ss (cdr st) ssz (* s ssz) 0))
                    (slp (fx+ s 1))))
                (set! rbn (fx+ rbn 2))))
            (lp (fx+ l 1))))
        (make-cuda-whole-model-spec-ctx eng max-b tc? psos bufs snaps nslots rbtapes rbn
                                        vb-psos vb-bufs vce-tau vce-cap 0 0 gs4 #f #f 0)))))

(def (cuda-whole-model-spec-reset-telemetry! (ctx : cuda-whole-model-spec-ctx))
  (cuda-whole-model-spec-ctx-zero-replay-rollbacks-set! ctx 0)
  (cuda-whole-model-spec-ctx-replay-fallbacks-set! ctx 0))

(def (%build-wave-tape (ctx : cuda-whole-model-spec-ctx) (M : :fixnum)
                       save-snap-mode: (ss-mode : :fixnum := 0) lmhead-mode: (lm-mode : :symbol := 'all)
                       use-tc?: (use-tc? : :boolean := #f) oopp-bmask: (bmask-buf : :fixnum := -1)
                       oopp-block-size: (bsz : :fixnum := 0))
  (let* ((eng (cuda-whole-model-spec-ctx-base ctx)) (idx (cuda-whole-model-engine-idx eng))
         (tmap (cuda-gguf-index-tensors idx)) (lbufs (cuda-whole-model-engine-layer-bufs eng))
         (lbases (cuda-whole-model-engine-layer-base-offs eng)) (lsts (cuda-whole-model-engine-layer-states eng))
         (snaps (cuda-whole-model-spec-ctx-snap-states ctx)) (psos (cuda-whole-model-spec-ctx-psos ctx))
         (B (cuda-whole-model-spec-ctx-bufs ctx)) (cfg (%model-cfg idx))
         (nl (vector-ref cfg 0)) (H (vector-ref cfg 1)) (nh (vector-ref cfg 2)) (nkv (vector-ref cfg 3))
         (hd (vector-ref cfg 4)) (rdim (vector-ref cfg 5)) (rbase (vector-ref cfg 6)) (eps (vector-ref cfg 7))
         (nexp (vector-ref cfg 8)) (topk (vector-ref cfg 9)) (mffn (vector-ref cfg 10)) (sffn (vector-ref cfg 11))
         (nk (vector-ref cfg 12)) (nv (vector-ref cfg 13)) (dk (vector-ref cfg 14)) (V (vector-ref cfg 15))
         (conv-ch (+ (* 2 nk dk) (* nv dk))) (vdim (* nv dk)) (qdim (* nh hd)) (kvdim (* nkv hd))
         (b-x (vector-ref B 0)) (b-h (vector-ref B 1)) (b-q8 (vector-ref B 2)) (b-qkv (vector-ref B 3))
         (b-gate (vector-ref B 4)) (b-al (vector-ref B 5)) (b-bt (vector-ref B 6)) (b-yraw (vector-ref B 7))
         (b-k (vector-ref B 8)) (b-v (vector-ref B 9)) (b-q (vector-ref B 10)) (b-rlog (vector-ref B 11))
         (b-tids (vector-ref B 12)) (b-tw (vector-ref B 13)) (b-shg (vector-ref B 14)) (b-mact (vector-ref B 15))
         (b-sact (vector-ref B 16)) (b-log (vector-ref B 17)) (b-bv (vector-ref B 18)) (b-bi (vector-ref B 19))
         (b-otok (vector-ref B 20)) (b-oval (vector-ref B 21)) (b-pos (vector-ref B 22)) (b-dum (vector-ref B 23))
         (b-wf16 (vector-ref B 24)) (b-xf16 (vector-ref B 25)) (b-tmp (vector-ref B 26)) (b-tin (vector-ref B 27))
         (b-bm (if (fx>= bmask-buf 0) bmask-buf b-dum))
         (tc-on? (and use-tc? (cuda-whole-model-spec-ctx-tc-enabled? ctx) (fx>= M 16)))
         (gy4 (fxquotient (fx+ M 3) 4)) (tape (make-u8vector (* (+ (* nl 28) 24) 256) 0)) (rc 0)
         (emit-raw! (lambda (pso gx gy bx by bufs imms)
                      (pack-gpu-dispatch-256b! tape rc 0 pso gx gy 1 bx by 1 bufs imms) (set! rc (fx+ rc 1))))
         (emit! (lambda (pi gx gy bx by bufs imms) (emit-raw! (vector-ref psos pi) gx gy bx by bufs imms)))
         (emit-tc-q80!
           (lambda (wref N K ybuf add?)
             (emit! 18 (fxquotient K 32) N 16 1 (list (cons 0 wref) (list 1 b-wf16)) (list (list 2 (u32s->u8v-le (list N K 0 0)))))
             (emit! 21 (fxquotient (+ N 63) 64) (fxquotient (+ M 63) 64) 32 4
                    (list (list 0 b-xf16) (list 1 b-wf16) (list 2 (if add? b-tmp ybuf))) (list (list 3 (u32s->u8v-le (list M N K 0 0)))))
             (when add? (emit! 19 (fxquotient (+ (* M N) 255) 256) 1 256 1 (list (list 0 b-tmp) (list 1 ybuf)) (list (list 2 (u32s->u8v-le (list (* M N) 0 0 0))))))))
         (eps-u (%f32->u32 eps)) (rb-u (%f32->u32 rbase)) (asc-u (%f32->u32 (/ 1.0 (sqrt (exact->inexact hd)))))
         (mgu-str (* mffn (fxquotient H 256) 144)) (mdn-str (* H (fxquotient mffn 256) 176)))
    (emit! 22 (fxquotient H 32) M 32 1 (list (list 0 (cuda-whole-model-engine-emb-buf eng)) (list 1 b-tin) (list 2 b-x))
           (list (list 3 (u32s->u8v-le (list H M)))))
    (let lp ((l 0))
      (when (fx< l nl)
        (let* ((pfx (string-append "blk." (number->string l) "."))
               (lb (vector-ref lbufs l)) (base (vector-ref lbases l))
               (wref (lambda (s) (let ((t (hash-ref tmap (string-append pfx s)))) (list lb (- (cuda-gguf-tensor-offset t) base)))))
               (st (vector-ref lsts l)) (rec? (hash-get tmap (string-append pfx "ssm_a"))))
          (emit! 3 M 1 256 1 (list (list 0 b-x) (cons 1 (wref "attn_norm.weight")) (list 2 b-h) (list 3 b-q8))
                 (list (list 4 (u32s->u8v-le (list H (if tc-on? 1 0) M eps-u)))))
          (when tc-on?
            (emit! 20 (fxquotient (+ (fxquotient (* M H) 2) 255) 256) 1 256 1
                   (list (list 0 b-h) (list 1 b-xf16)) (list (list 2 (u32s->u8v-le (list (fxquotient (* M H) 2)))))))
          (if rec?
            (let ((sn (vector-ref snaps l)))
              (if tc-on?
                (begin (emit-tc-q80! (wref "attn_qkv.weight") conv-ch H b-qkv #f)
                       (emit-tc-q80! (wref "attn_gate.weight") vdim H b-gate #f)
                       (emit! 4 (fxquotient (+ nv nv) 4) gy4 32 4
                              (list (cons 0 (wref "ssm_alpha.weight")) (cons 1 (wref "ssm_beta.weight")) (list 2 b-dum) (list 3 b-dum)
                                    (list 4 b-q8) (list 5 b-al) (list 6 b-bt) (list 7 b-dum) (list 8 b-dum))
                              (list (list 9 (u32s->u8v-le (list nv nv 0 0 H M))))))
                (emit! 4 (fxquotient (+ conv-ch vdim nv nv) 4) gy4 32 4
                       (list (cons 0 (wref "attn_qkv.weight")) (cons 1 (wref "attn_gate.weight"))
                             (cons 2 (wref "ssm_alpha.weight")) (cons 3 (wref "ssm_beta.weight"))
                             (list 4 b-q8) (list 5 b-qkv) (list 6 b-gate) (list 7 b-al) (list 8 b-bt))
                       (list (list 9 (u32s->u8v-le (list conv-ch vdim nv nv H M))))))
              (emit! 7 (fxquotient (+ conv-ch 255) 256) 1 256 1
                     (list (list 0 b-qkv) (list 1 (car st)) (list 2 (car sn)) (cons 3 (wref "ssm_conv1d.weight")))
                     (list (list 4 (u32s->u8v-le (list conv-ch M ss-mode 0)))))
              (emit! 8 nv (fxquotient (+ dk 3) 4) 32 4
                     (list (list 0 b-qkv) (list 1 b-al) (list 2 b-bt) (cons 3 (wref "ssm_a")) (cons 4 (wref "ssm_dt.bias"))
                           (list 5 (cdr st)) (list 6 (cdr sn)) (list 7 b-yraw))
                     (list (list 8 (u32s->u8v-le (list nk nv dk dk M ss-mode eps-u)))))
              (emit! 9 nv M 32 1 (list (list 0 b-yraw) (list 1 b-gate) (cons 2 (wref "ssm_norm.weight")) (list 3 b-q8))
                     (list (list 4 (u32s->u8v-le (list nk nv dk dk M 0 eps-u)))))
              (emit! 2 (fxquotient H 4) gy4 32 4 (list (cons 0 (wref "ssm_out.weight")) (list 1 b-q8) (list 2 b-x))
                     (list (list 3 (u32s->u8v-le (list H vdim M 1))))))
            (begin
              (if tc-on?
                (begin (emit-tc-q80! (wref "attn_q.weight") (* 2 qdim) H b-qkv #f)
                       (emit! 4 (fxquotient (+ kvdim kvdim) 4) gy4 32 4
                              (list (cons 0 (wref "attn_k.weight")) (cons 1 (wref "attn_v.weight")) (list 2 b-dum) (list 3 b-dum)
                                    (list 4 b-q8) (list 5 b-k) (list 6 b-v) (list 7 b-dum) (list 8 b-dum))
                              (list (list 9 (u32s->u8v-le (list kvdim kvdim 0 0 H M))))))
                (emit! 4 (fxquotient (+ (* 2 qdim) kvdim kvdim) 4) gy4 32 4
                       (list (cons 0 (wref "attn_q.weight")) (cons 1 (wref "attn_k.weight")) (cons 2 (wref "attn_v.weight"))
                             (list 3 b-dum) (list 4 b-q8) (list 5 b-qkv) (list 6 b-k) (list 7 b-v) (list 8 b-dum))
                       (list (list 9 (u32s->u8v-le (list (* 2 qdim) kvdim kvdim 0 H M))))))
              (emit! 10 (+ nh nkv) M 32 1
                     (list (list 0 b-qkv) (list 1 b-k) (list 2 b-v) (cons 3 (wref "attn_q_norm.weight")) (cons 4 (wref "attn_k_norm.weight"))
                           (list 5 b-pos) (list 6 b-q) (list 7 b-gate) (list 8 (car st)) (list 9 (cdr st)))
                     (list (list 10 (u32s->u8v-le (list nh nkv hd rdim M rb-u eps-u)))))
              (emit! 11 nh M 32 8
                     (list (list 0 b-q) (list 1 b-gate) (list 2 (car st)) (list 3 (cdr st)) (list 4 b-pos) (list 5 b-bm) (list 6 b-q8))
                     (list (list 7 (u32s->u8v-le (list nh nkv hd M bsz asc-u)))))
              (emit! 2 (fxquotient H 4) gy4 32 4 (list (cons 0 (wref "attn_output.weight")) (list 1 b-q8) (list 2 b-x))
                     (list (list 3 (u32s->u8v-le (list H qdim M 1)))))))
          (emit! 3 M 1 256 1 (list (list 0 b-x) (cons 1 (wref "post_attention_norm.weight")) (list 2 b-h) (list 3 b-q8))
                 (list (list 4 (u32s->u8v-le (list H 1 M eps-u)))))
          (emit! 14 (fx+ (fxquotient (fx+ nexp 3) 4) 1) gy4 32 4
                 (list (list 0 b-h) (cons 1 (wref "ffn_gate_inp.weight")) (cons 2 (wref "ffn_gate_inp_shexp.weight")) (list 3 b-rlog) (list 4 b-shg))
                 (list (list 5 (u32s->u8v-le (list H nexp topk M)))))
          (emit! 15 M 1 32 1 (list (list 0 b-rlog) (list 1 b-tids) (list 2 b-tw)) (list (list 3 (u32s->u8v-le (list H nexp topk M)))))
          (emit! 5 (fxquotient sffn 4) gy4 32 4
                 (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact))
                 (list (list 4 (u32s->u8v-le (list sffn H M 0)))))
          (emit! 16 (fxquotient mffn 4) (* M topk) 32 4
                 (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8) (list 3 b-tids) (list 4 b-mact))
                 (list (list 5 (u32s->u8v-le (list mffn H topk M mgu-str)))))
          (emit! 0 (fxquotient mffn 32) (* M topk) 32 1 (list (list 0 b-mact) (list 1 b-q8)) (list (list 2 (u32s->u8v-le (list (* M topk) mffn)))))
          (emit! 17 (fxquotient H 4) M 32 4
                 (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-tids) (list 3 b-tw) (list 4 b-x))
                 (list (list 5 (u32s->u8v-le (list H mffn topk M mdn-str)))))
          (emit! 6 (fxquotient H 4) M 32 4
                 (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-sact) (list 2 b-shg) (list 3 b-x))
                 (list (list 4 (u32s->u8v-le (list H sffn M 0))))))
        (lp (fx+ l 1))))
    (cond
      ((eq? lm-mode 'all)
       (emit! 3 M 1 256 1 (list (list 0 b-x) (list 1 (cuda-whole-model-engine-out-norm-buf eng)) (list 2 b-h) (list 3 b-q8))
              (list (list 4 (u32s->u8v-le (list H 0 M eps-u)))))
       (let ((vbp (cuda-whole-model-spec-ctx-vce-batch-psos ctx)) (vbb (cuda-whole-model-spec-ctx-vce-batch-bufs ctx)))
         (if (and vbp vbb)
           (cuda-vce2-batch-emit-lmhead! emit-raw! vbp vbb (cuda-whole-model-engine-vce-bufs eng)
                                         (cuda-whole-model-engine-out-w-buf eng) b-q8 b-log b-bv b-bi b-otok
                                         V H M gy4 (cuda-whole-model-spec-ctx-vce-max-surv ctx)
                                         (cuda-whole-model-spec-ctx-vce-tau-mnats ctx))
           (begin
             (emit! 1 (fxquotient (+ V 3) 4) gy4 32 4
                    (list (list 0 (cuda-whole-model-engine-out-w-buf eng)) (list 1 b-q8) (list 2 b-log) (list 3 b-dum))
                    (list (list 4 (u32s->u8v-le (list V H M 0)))))
             (emit! 12 256 M 256 1 (list (list 0 b-log) (list 1 b-bv) (list 2 b-bi)) (list (list 3 (u32s->u8v-le (list V 256 M 0))))))))
       (emit! 13 1 M 256 1 (list (list 0 b-bv) (list 1 b-bi) (list 2 b-otok) (list 3 b-oval)) (list (list 4 (u32s->u8v-le (list V 256 M 0))))))
      ((eq? lm-mode 'last-only)
       (let ((lo (* (- M 1) H 4)))
         (emit! 3 1 1 256 1 (list (list 0 b-x lo) (list 1 (cuda-whole-model-engine-out-norm-buf eng)) (list 2 b-h) (list 3 b-q8))
                (list (list 4 (u32s->u8v-le (list H 0 1 eps-u)))))
         (emit! 1 (fxquotient (+ V 3) 4) 1 32 4
                (list (list 0 (cuda-whole-model-engine-out-w-buf eng)) (list 1 b-q8) (list 2 b-log) (list 3 b-dum))
                (list (list 4 (u32s->u8v-le (list V H 1 0)))))
         (emit! 12 256 1 256 1 (list (list 0 b-log) (list 1 b-bv) (list 2 b-bi)) (list (list 3 (u32s->u8v-le (list V 256 1 0)))))
         (emit! 13 1 1 256 1 (list (list 0 b-bv) (list 1 b-bi) (list 2 b-otok) (list 3 b-oval)) (list (list 4 (u32s->u8v-le (list V 256 1 0))))))))
    (values tape rc)))

(def (%upload-tok-ids! (ctx : cuda-whole-model-spec-ctx) (tok-ids : :list) (pos0 : :fixnum))
  (let ((dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base ctx))) (B (cuda-whole-model-spec-ctx-bufs ctx)))
    (blind-gpu-dev-write-buf! dev (vector-ref B 27) 0 (u32s->u8v-le tok-ids) (* (length tok-ids) 4))
    (blind-gpu-dev-write-buf! dev (vector-ref B 22) 0 (u32s->u8v-le (list pos0)) 4)))

(def (cuda-whole-model-spec-rollback! (ctx : cuda-whole-model-spec-ctx) slot: (slot : :fixnum := 0))
  (let* ((dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base ctx)))
         (rt  (vector-ref (cuda-whole-model-spec-ctx-rollback-tapes ctx) slot))
         (tk  (blind-gpu-dev-submit-tape! dev rt (cuda-whole-model-spec-ctx-rollback-n ctx))))
    (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0))
      (error "cuda-spec-rollback!: failed" tk slot))
    (blind-gpu-dev-release-tickets! dev)))

(def (cuda-whole-model-spec-wave! (ctx : cuda-whole-model-spec-ctx) (tok-ids : :list) (pos0 : :fixnum)
                                  save-snap?: (save-snap? : :boolean := #t)
                                  multi-slot?: (multi-slot? : :boolean := #t)
                                  use-graph?: (use-graph? : :boolean := #f))
  (let* ((M (length tok-ids)) (dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base ctx)))
         (B (cuda-whole-model-spec-ctx-bufs ctx))
         (ss-mode (cond ((not save-snap?) 0)
                        ((and multi-slot? (fx> M 1)) (fx+ 1 (min (fx- M 1) (cuda-whole-model-spec-ctx-snap-slots ctx))))
                        (else 1))))
    (%upload-tok-ids! ctx tok-ids pos0)
    (let-values (((tape rc)
                  (if (and use-graph? (fx= M 4) (fx> ss-mode 1) (cuda-whole-model-spec-ctx-graph-m4-tape ctx))
                    (values (cuda-whole-model-spec-ctx-graph-m4-tape ctx) (cuda-whole-model-spec-ctx-graph-m4-n ctx))
                    (%build-wave-tape ctx M save-snap-mode: ss-mode lmhead-mode: 'all use-tc?: #f))))
      (when (and use-graph? (fx= M 4) (fx> ss-mode 1))
        (unless (cuda-whole-model-spec-ctx-graph-m4-tape ctx)
          (cuda-whole-model-spec-ctx-graph-m4-tape-set! ctx tape)
          (cuda-whole-model-spec-ctx-graph-m4-n-set! ctx rc))
        (let ((gs (cuda-whole-model-spec-ctx-graph-slot-m4 ctx)))
          (if (cuda-whole-model-spec-ctx-graph-m4-captured? ctx)
            (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-replay+ gs)
            (begin (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-capture+ gs)
                   (cuda-whole-model-spec-ctx-graph-m4-captured?-set! ctx #t)))))
      (let ((tk (blind-gpu-dev-submit-tape! dev tape rc)))
        (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0)) (error "cuda-spec-wave!: failed" tk))
        (blind-gpu-dev-release-tickets! dev))
      (let ((tb (make-u8vector (* M 4) 0)) (vb (make-u8vector (* M 4) 0)) (ids (make-vector M 0)) (vals (make-vector M 0.0)))
        (blind-gpu-dev-read-buf! dev (vector-ref B 20) 0 tb (* M 4))
        (blind-gpu-dev-read-buf! dev (vector-ref B 21) 0 vb (* M 4))
        (let lp ((i 0)) (when (fx< i M) (vector-set! ids i (u8-ref-u32-le tb (* i 4))) (vector-set! vals i (u8-ref-f32-le vb (* i 4))) (lp (fx+ i 1))))
        (values ids vals)))))

(def (cuda-whole-model-spec-verify-and-commit! (ctx : cuda-whole-model-spec-ctx)
                                               (draft-ids : :list) (pos0 : :fixnum)
                                               use-graph?: (use-graph? : :boolean := #f))
  (let* ((M (length draft-ids)) (dvec (list->vector draft-ids)) (nslots (cuda-whole-model-spec-ctx-snap-slots ctx)))
    (let-values (((preds _pvals) (cuda-whole-model-spec-wave! ctx draft-ids pos0 save-snap?: #t multi-slot?: #t use-graph?: use-graph?)))
      (let lp ((k 0) (acc '()))
        (let ((tk (vector-ref preds k)))
          (cond
            ((fx= (fx+ k 1) M) (values (reverse (cons tk acc)) (fx+ pos0 M) M #f))
            ((fx= tk (vector-ref dvec (fx+ k 1))) (lp (fx+ k 1) (cons tk acc)))
            ((fx< k nslots)
             ;; Zero-Replay Instant Rollback (`1-CB BLIT_COPY` from post-token-`k` slot, 0 replay!)
             (cuda-whole-model-spec-rollback! ctx slot: k)
             (cuda-whole-model-spec-ctx-zero-replay-rollbacks-set! ctx (fx+ (cuda-whole-model-spec-ctx-zero-replay-rollbacks ctx) 1))
             (values (reverse (cons tk acc)) (fx+ pos0 (fx+ k 1)) (fx+ k 1) #t))
            (else
             ;; Tail fallback when `k >= nslots`: restore slot `s = nslots-1`, replay only `(k - s)` tokens!
             (let* ((s (fx- nslots 1))
                    (rem (let g ((i (fx+ s 1)) (r '())) (if (fx> i k) (reverse r) (g (fx+ i 1) (cons (vector-ref dvec i) r)))))
                    (dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base ctx))))
               (cuda-whole-model-spec-rollback! ctx slot: s)
               (cuda-whole-model-spec-ctx-replay-fallbacks-set! ctx (fx+ (cuda-whole-model-spec-ctx-replay-fallbacks ctx) 1))
               (%upload-tok-ids! ctx rem (fx+ pos0 (fx+ s 1)))
               (let-values (((rtape rrc) (%build-wave-tape ctx (length rem) save-snap-mode: 0 lmhead-mode: 'none use-tc?: #f)))
                 (let ((tid (blind-gpu-dev-submit-tape! dev rtape rrc)))
                   (unless (and (fx>= tid 0) (fx= (blind-gpu-dev-wait-ticket! dev tid) 0)) (error "cuda-spec-verify: tail replay failed" tid))
                   (blind-gpu-dev-release-tickets! dev))))
             (values (reverse (cons tk acc)) (fx+ pos0 (fx+ k 1)) (fx+ k 1) #t))))))))

(def (cuda-whole-model-chunked-prefill! (ctx : cuda-whole-model-spec-ctx) (prompt-ids : :list) (pos0 : :fixnum)
                                        use-tc?: (use-tc? : :boolean := #t)
                                        oopp-bmask: (bmask-buf : :fixnum := -1)
                                        oopp-block-size: (bsz : :fixnum := 0))
  (let* ((M (length prompt-ids)) (dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base ctx)))
         (B (cuda-whole-model-spec-ctx-bufs ctx)))
    (%upload-tok-ids! ctx prompt-ids pos0)
    (let-values (((tape rc) (%build-wave-tape ctx M save-snap-mode: 0 lmhead-mode: 'last-only
                                              use-tc?: use-tc? oopp-bmask: bmask-buf oopp-block-size: bsz)))
      (let ((tk (blind-gpu-dev-submit-tape! dev tape rc)))
        (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0)) (error "cuda-chunked-prefill!: failed" tk))
        (blind-gpu-dev-release-tickets! dev)))
    (let ((tb (make-u8vector 4 0)) (vb (make-u8vector 4 0)))
      (blind-gpu-dev-read-buf! dev (vector-ref B 20) 0 tb 4) (blind-gpu-dev-read-buf! dev (vector-ref B 21) 0 vb 4)
      (values (u8-ref-u32-le tb 0) (u8-ref-f32-le vb 0) (fx+ pos0 M)))))

(def (cuda-whole-model-spec-detach! (ctx : cuda-whole-model-spec-ctx))
  (let ((dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base ctx))))
    (when (cuda-whole-model-spec-ctx-graph-m4-captured? ctx)
      (let ((dt (make-u8vector 256 0)))
        (tape-record-set-graph-mode! dt 0 +gpu-flag-graph-destroy+ (cuda-whole-model-spec-ctx-graph-slot-m4 ctx))
        (let ((tk (blind-gpu-dev-submit-tape! dev dt 1)))
          (when (fx>= tk 0) (blind-gpu-dev-wait-ticket! dev tk) (blind-gpu-dev-release-tickets! dev))))
      (cuda-whole-model-spec-ctx-graph-m4-captured?-set! ctx #f))
    (for-each (lambda (vec)
                (when (vector? vec)
                  (let lp ((i 0)) (when (fx< i (vector-length vec)) (let ((b (vector-ref vec i))) (when (fx>= b 0) (blind-gpu-dev-alloc-buf! dev 0 b))) (lp (fx+ i 1))))))
              (list (cuda-whole-model-spec-ctx-bufs ctx) (cuda-whole-model-spec-ctx-vce-batch-bufs ctx)))
    (let ((sn (cuda-whole-model-spec-ctx-snap-states ctx)))
      (let lp ((i 0)) (when (fx< i (vector-length sn)) (let ((p (vector-ref sn i))) (when (pair? p) (blind-gpu-dev-alloc-buf! dev 0 (car p)) (blind-gpu-dev-alloc-buf! dev 0 (cdr p)))) (lp (fx+ i 1)))))))
