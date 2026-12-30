;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Zero-PyTorch-Tax Whole-Model `1-CB` / `CUgraph` CUDA Resident
;;; Execution Engine (Hardware-Ceiling Saturated: Fused RMSNorm+Q8_1, Fused4
;;; `uint4` Q8_0, Zero-Spill Warp Top-K & OOPP Decode, Inline-Q8 ShExp,
;;; `bit 56` L2 Persistence Pinning, Optional Live `VCE-1` Exact `0-ULP`
;;; Progressive Bitplane LM-Head, & Async `bit 29`/`bit 55` Streaming)
;;; (`runtime/inference-engine/features/cuda/resident-graph.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-ref-u32-le u8-put-f32-le! u8-ref-f32-le u32s->u8v-le
                 +gpu-flag-graph-capture+ +gpu-flag-graph-replay+ +gpu-flag-graph-destroy+
                 tape-record-set-graph-mode!)
        (only-in "./gguf-reader.ss"
                 cuda-gguf-tensor-dims cuda-gguf-tensor-offset cuda-gguf-tensor-nbytes
                 cuda-gguf-index-meta cuda-gguf-index-tensors cuda-gguf-index-data-start
                 cuda-gguf-open-index cuda-gguf-dequant-embed-row!)
        (only-in "./ast/dp4a-quant-kernels.ss"
                 build-cuda-dp4a-quant-kernels-cst)
        (only-in "./ast/dp4a-moe-ops.ss"
                 build-cuda-dp4a-moe-and-ops-cst)
        (only-in "./ast/whole-model-1cb-ops.ss"
                 build-cuda-whole-model-1cb-ops-cst)
        (only-in "./ast/whole-model-fused-ops.ss"
                 build-cuda-whole-model-fused-ops-cst)
        (only-in "./ast/vce-exact-lmhead.ss"
                 build-cuda-vce-exact-lmhead-cst vce-conformal-z-from-tau)
        (prefix-in "./nvrtc-certify.ss" nvrtc.)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-copy-buf! blind-gpu-dev-bind-file-range!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!
                 blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket!
                 blind-gpu-dev-release-tickets!))

(export (struct-out cuda-whole-model-engine)
        +cuda-copy-mmap-sync-mask+
        +cuda-copy-mmap-async-mask+
        +cuda-copy-sync-wait-event-flag+
        +cuda-copy-sync-host-flag+
        +cuda-l2-persist-flag+
        cuda-async-stream-copy-layer!
        cuda-stream-wait-copy-event!
        cuda-pin-buffer-l2!
        cuda-whole-model-load-resident!
        cuda-whole-model-step!
        cuda-whole-model-vce-surv-count
        cuda-whole-model-close!)

(declare (block) (standard-bindings) (extended-bindings))

(def +cuda-copy-mmap-sync-mask+       #x80000000)
(def +cuda-copy-mmap-async-mask+      #xA0000000)
(def +cuda-copy-sync-wait-event-flag+ #x0080000000000001)
(def +cuda-copy-sync-host-flag+       #x0080000000000002)
(def +cuda-l2-persist-flag+           #x0100000000000000)

(defstruct cuda-whole-model-engine
  (dev idx mmap-idx layer-bufs layer-base-offs layer-states emb-buf out-w-buf out-norm-buf
   scratch-bufs state-bufs vce-bufs vce-surv-buf pos-buf tok-in-buf out-tok-buf out-val-buf x-buf
   tape n-dispatches graph-slot graph-captured? max-seq use-vce?)
  transparent: #t final: #t)

(def (%f32->u32 x) (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def (cuda-async-stream-copy-layer! dev (mmap-idx : :fixnum) (file-off : :integer)
                                    (dst-buf : :fixnum) (n-bytes : :integer))
  (blind-gpu-dev-copy-buf! dev (bitwise-ior +cuda-copy-mmap-async-mask+ mmap-idx)
                           file-off dev dst-buf 0 n-bytes))

(def (cuda-stream-wait-copy-event! dev (host-sync? : :boolean := #f))
  (blind-gpu-dev-bind-file-range!
    dev "" 0 (if host-sync? +cuda-copy-sync-host-flag+ +cuda-copy-sync-wait-event-flag+)))

;; Scheme-owned `bit 56` L2 persistence window (`0` extra FFI, dynamically capped to GPU hardware L2!).
(def (cuda-pin-buffer-l2! dev (buf-hdl : :fixnum) (win-bytes : :integer) (hit-permille : :fixnum := 1000))
  (blind-gpu-dev-bind-file-range!
    dev "" (bitwise-ior (arithmetic-shift buf-hdl 32) (bitwise-and hit-permille #xFFFFFFFF))
    (bitwise-ior +cuda-l2-persist-flag+ (bitwise-and win-bytes #x00FFFFFFFFFFFFFF))))

(def (cuda-whole-model-load-resident! dev (path : :string)
                                      max-seq: (max-seq : :fixnum := 256)
                                      load-vocab?: (load-vocab? : :boolean := #t)
                                      graph-slot: (gslot : :fixnum := 0)
                                      use-vce?: (use-vce? : :boolean := #f)
                                      vce-tau-mnats: (vce-tau : :fixnum := 0)
                                      vce-max-surv: (vce-cap : :fixnum := 16384))
  => cuda-whole-model-engine
  (let* ((idx   (cuda-gguf-open-index path load-vocab?))
         (meta  (cuda-gguf-index-meta idx))
         (tmap  (cuda-gguf-index-tensors idx))
         (arch  (or (hash-get meta "general.architecture") "qwen35moe"))
         (mp    (lambda (k defv) (or (hash-get meta (string-append arch "." k)) defv)))
         (nl    (mp "block_count" 40)) (H (mp "embedding_length" 2048))
         (nh    (mp "attention.head_count" 16)) (nkv (mp "attention.head_count_kv" 2))
         (hd    (mp "attention.key_length" 256)) (rdim (mp "rope.dimension_count" 64))
         (rbase (exact->inexact (mp "rope.freq_base" 10000000.0)))
         (eps   (exact->inexact (mp "attention.layer_norm_rms_epsilon" 1e-6)))
         (nexp  (mp "expert_count" 256)) (topk (mp "expert_used_count" 8))
         (mffn  (mp "expert_feed_forward_length" 512)) (sffn (mp "expert_shared_feed_forward_length" 512))
         (nk    (mp "ssm.group_count" 16)) (nv (mp "ssm.time_step_rank" 32))
         (dk    (mp "ssm.state_size" 128)) (dv dk)
         (conv-ch (+ (* 2 nk dk) (* nv dv))) (vdim (* nv dv)) (qdim (* nh hd)) (kvdim (* nkv hd))
         (emb-t (hash-ref tmap "token_embd.weight"))
         (out-t (hash-ref tmap "output.weight")) (on-t (hash-ref tmap "output_norm.weight"))
         (V     (cadr (cuda-gguf-tensor-dims out-t))) (ds (cuda-gguf-index-data-start idx))
         (mi    (blind-gpu-dev-bind-file-range! dev path 0 #x1000000000000000)))
    (unless (fx>= mi 0) (error "cuda-whole-model: mmap bind failed" path mi))
    (let ((phys (nvrtc.cuda-probe-live-stile-physics dev)))
      (nvrtc.cuda-certified-load-library! dev 0 phys (list (list 'dp4a-quant-kernels 'high-occ-cta 10 (build-cuda-dp4a-quant-kernels-cst))) "cuda-whole-model: NVRTC slot 0")
      (nvrtc.cuda-certified-load-library! dev 1 phys (list (list 'dp4a-moe-ops 'high-occ-cta 12 (build-cuda-dp4a-moe-and-ops-cst))) "cuda-whole-model: NVRTC slot 1")
      (nvrtc.cuda-certified-load-library! dev 2 phys (list (list 'whole-model-1cb-ops 'high-occ-cta 10 (build-cuda-whole-model-1cb-ops-cst))) "cuda-whole-model: NVRTC slot 2")
      (nvrtc.cuda-certified-load-library! dev 3 phys (list (list 'whole-model-fused-ops 'high-occ-cta 12 (build-cuda-whole-model-fused-ops-cst))) "cuda-whole-model: NVRTC slot 3")
      (when use-vce?
        (nvrtc.cuda-certified-load-library! dev 4 phys (list (list 'vce-exact-lmhead 'high-occ-cta 8 (build-cuda-vce-exact-lmhead-cst))) "cuda-whole-model: NVRTC slot 4")))
    (let* ((p-q81    (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_quantize_q8_1_f32" 0 0 0 0))
           (p-q6k    (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_dp4a_gemm_q6_k_f32" 0 0 0 0))
           (p-q80    (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_dp4a_gemm_q8_0_f32" 0 0 0 0))
           (p-mgu    (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_moe_topk_q4k_swiglu_f32" 0 0 0 0))
           (p-mdn    (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_moe_topk_q5k_down_acc_f32" 0 0 0 0))
           (p-shdn   (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_shexp_q8_0_down_add_f32" 0 0 0 0))
           (p-emb    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_embed_q8_0_lookup_f32" 0 0 0 0))
           (p-swig   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_swiglu_f32" 0 0 0 0))
           (p-rlog   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_router_logits_f32" 0 0 0 0))
           (p-rtr    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_router_topk_shexp_f32" 0 0 0 0))
           (p-conv   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_gdn_conv1d_silu_f32" 0 0 0 0))
           (p-gdn    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_gdn_state_step_f32" 0 0 0 0))
           (p-qkvp   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_qwen35_qkv_prep_f32" 0 0 0 0))
           (p-am1    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_argmax_stage1_f32" 0 0 0 0))
           (p-am2    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_argmax_stage2_f32" 0 0 0 0))
           ;; Fused hardware-ceiling PSOs (Library Slot 3)
           (p-rmsq8  (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_rmsnorm_q8_1_f32" 0 0 0 0))
           (p-grmsq8 (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_gdn_rmsnorm_gated_q8_1_f32" 0 0 0 0))
           (p-oopq8  (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_oopp_gqa_decode_q8_1_f32" 0 0 0 0))
           (p-q80f4  (blind-gpu-dev-resolve-pso! dev 3 "kont_cuda_q8_0_fused4_f32" 0 0 0 0))
           (alloc    (lambda (n) (let ((b (blind-gpu-dev-alloc-buf! dev n 0)))
                                   (unless (fx>= b 0) (error "cuda-whole-model: VRAM alloc failed" n b)) b)))
           (copy-rg  (lambda (foff n)
                       (let ((b (alloc n)))
                         (unless (fx= (blind-gpu-dev-copy-buf! dev (bitwise-ior +cuda-copy-mmap-sync-mask+ mi) (+ ds foff) dev b 0 n) 0)
                           (error "cuda-whole-model: weight upload failed" foff n))
                         b)))
           (lbufs    (make-vector nl -1))
           (lbases   (make-vector nl 0))
           (lstates  (make-vector nl #f))
           (_up-l    (let lp ((l 0))
                       (when (fx< l nl)
                         (let* ((pfx (string-append "blk." (number->string l) ".")) (lo #f) (hi 0))
                           (hash-for-each
                             (lambda (nm t)
                               (when (and (fx>= (string-length nm) (string-length pfx))
                                          (string=? (substring nm 0 (string-length pfx)) pfx))
                                 (let ((o (cuda-gguf-tensor-offset t))
                                       (e (+ (cuda-gguf-tensor-offset t) (cuda-gguf-tensor-nbytes t))))
                                   (when (or (not lo) (< o lo)) (set! lo o))
                                   (when (> e hi) (set! hi e)))))
                             tmap)
                           (vector-set! lbases l lo)
                           (vector-set! lbufs  l (copy-rg lo (- hi lo))))
                         (lp (fx+ l 1)))))
           (b-emb    (copy-rg (cuda-gguf-tensor-offset emb-t) (cuda-gguf-tensor-nbytes emb-t)))
           (b-outw   (copy-rg (cuda-gguf-tensor-offset out-t) (cuda-gguf-tensor-nbytes out-t)))
           (b-onorm  (copy-rg (cuda-gguf-tensor-offset on-t)  (cuda-gguf-tensor-nbytes on-t)))
           (b-x      (alloc (* H 4))) (b-h (alloc (* H 4)))
           (b-q8     (alloc (* (fxquotient (max H vdim qdim (* topk mffn)) 32) 40)))
           (b-qkv    (alloc (* (max conv-ch (* 2 qdim)) 4))) (b-gate (alloc (* (max vdim qdim) 4)))
           (b-al     (alloc (* nv 4))) (b-bt (alloc (* nv 4))) (b-yraw (alloc (* vdim 4)))
           (b-k      (alloc (* kvdim 4))) (b-v (alloc (* kvdim 4))) (b-q (alloc (* qdim 4)))
           (b-rlog   (alloc (* nexp 4))) (b-tids (alloc (* topk 4))) (b-tw (alloc (* topk 4)))
           (b-shg    (alloc 16)) (b-mact (alloc (* topk mffn 4))) (b-sg (alloc (* sffn 4))) (b-su (alloc (* sffn 4))) (b-sact (alloc (* sffn 4)))
           (b-logits (alloc (* V 4))) (b-bval (alloc (* 256 4))) (b-bidx (alloc (* 256 4)))
           (b-otok   (alloc 16)) (b-oval (alloc 16)) (b-pos (alloc 16)) (b-tin (alloc 16)) (b-dummy (alloc 64))
           (sc-bufs  (list b-x b-h b-q8 b-qkv b-gate b-al b-bt b-yraw b-k b-v b-q
                           b-rlog b-tids b-tw b-shg b-mact b-sact b-logits b-bval b-bidx b-otok b-oval b-pos b-dummy b-sg b-su b-tin))
           (st-bufs  '())
           (vce-bufs '())
           (b-vsurv  -1)
           (tape     (make-u8vector (* (+ (* nl 16) 16) 256) 0))
           (rc       0)
           (emit!    (lambda (pso gx gy bx by bufs imms)
                       (pack-gpu-dispatch-256b! tape rc 0 pso gx gy 1 bx by 1 bufs imms)
                       (set! rc (fx+ rc 1))))
           (eps-u    (%f32->u32 eps))
           (rb-u     (%f32->u32 rbase))
           (asc-u    (%f32->u32 (/ 1.0 (sqrt (exact->inexact hd)))))
           (mgu-str  (* mffn (fxquotient H 256) 144))
           (mdn-str  (* H (fxquotient mffn 256) 176)))
      ;; Pin hot Q8_1 activation buffer in hardware L2 (`bit 56`, 0 extra FFI!)
      (cuda-pin-buffer-l2! dev b-q8 (* (fxquotient (max H vdim qdim (* topk mffn)) 32) 40) 1000)
      ;; Dispatch 0: GPU-Resident `Q8_0` Token Embedding Lookup (`0.002 ms`, ZERO disk seek!)
      (emit! p-emb (fxquotient H 32) 1 32 1 (list (list 0 b-emb) (list 1 b-tin) (list 2 b-x))
             (list (list 3 (u32s->u8v-le (list H 1)))))
      (let lp ((l 0))
        (when (fx< l nl)
          (let* ((pfx  (string-append "blk." (number->string l) "."))
                 (lb   (vector-ref lbufs l))
                 (base (vector-ref lbases l))
                 (wref (lambda (suf) (let ((t (hash-ref tmap (string-append pfx suf))))
                                       (list lb (- (cuda-gguf-tensor-offset t) base)))))
                 (rec? (hash-get tmap (string-append pfx "ssm_a"))))
            ;; 1. Fused RMSNorm -> Q8_1 (eliminates separate q8_1_quant!)
            (emit! p-rmsq8 1 1 256 1 (list (list 0 b-x) (cons 1 (wref "attn_norm.weight")) (list 2 b-h) (list 3 b-q8))
                   (list (list 4 (u32s->u8v-le (list H 0 1 eps-u)))))
            (if rec?
              (let ((b-cst (alloc (* 3 conv-ch 4))) (b-S (alloc (* nv dv dk 4))))
                (vector-set! lstates l (cons b-cst b-S))
                (set! st-bufs (cons b-cst (cons b-S st-bufs)))
                ;; 2a. Fused4 `uint4` Q8_0: QKV + Gate + Alpha + Beta in ONE launch!
                (emit! p-q80f4 (fxquotient (+ conv-ch vdim nv nv) 4) 1 32 4
                       (list (cons 0 (wref "attn_qkv.weight")) (cons 1 (wref "attn_gate.weight"))
                             (cons 2 (wref "ssm_alpha.weight")) (cons 3 (wref "ssm_beta.weight"))
                             (list 4 b-q8) (list 5 b-qkv) (list 6 b-gate) (list 7 b-al) (list 8 b-bt))
                       (list (list 9 (u32s->u8v-le (list conv-ch vdim nv nv H 1)))))
                (emit! p-conv (fxquotient (+ conv-ch 255) 256) 1 256 1 (list (list 0 b-qkv) (list 1 b-cst) (cons 2 (wref "ssm_conv1d.weight")))
                       (list (list 3 (u32s->u8v-le (list conv-ch 4)))))
                ;; 4-warp SMEM-shared GDN state step (`block=(32, 4)`)
                (emit! p-gdn nv (fxquotient (+ dv 3) 4) 32 4
                       (list (list 0 b-qkv) (list 1 b-al) (list 2 b-bt) (cons 3 (wref "ssm_a"))
                             (cons 4 (wref "ssm_dt.bias")) (list 5 b-S) (list 6 b-yraw))
                       (list (list 7 (u32s->u8v-le (list nk nv dk dv eps-u)))))
                ;; Fused GDN RMSNormGated -> direct Q8_1 (eliminates separate q8_1_quant!)
                (emit! p-grmsq8 nv 1 32 1 (list (list 0 b-yraw) (list 1 b-gate) (cons 2 (wref "ssm_norm.weight")) (list 3 b-q8))
                       (list (list 4 (u32s->u8v-le (list nk nv dk dv eps-u)))))
                (emit! p-q80 (fxquotient H 4) 1 32 4 (list (cons 0 (wref "ssm_out.weight")) (list 1 b-q8) (list 2 b-x))
                       (list (list 3 (u32s->u8v-le (list H vdim 1 1))))))
              (let ((b-kc (alloc (* max-seq kvdim 4))) (b-vc (alloc (* max-seq kvdim 4))))
                (vector-set! lstates l (cons b-kc b-vc))
                (set! st-bufs (cons b-kc (cons b-vc st-bufs)))
                ;; 2b. Fused4 `uint4` Q8_0: Q + K + V in ONE launch!
                (emit! p-q80f4 (fxquotient (+ (* 2 qdim) kvdim kvdim) 4) 1 32 4
                       (list (cons 0 (wref "attn_q.weight")) (cons 1 (wref "attn_k.weight"))
                             (cons 2 (wref "attn_v.weight")) (list 3 b-dummy)
                             (list 4 b-q8) (list 5 b-qkv) (list 6 b-k) (list 7 b-v) (list 8 b-dummy))
                       (list (list 9 (u32s->u8v-le (list (* 2 qdim) kvdim kvdim 0 H 1)))))
                (emit! p-qkvp (+ nh nkv) 1 32 1
                       (list (list 0 b-qkv) (list 1 b-k) (list 2 b-v) (cons 3 (wref "attn_q_norm.weight"))
                             (cons 4 (wref "attn_k_norm.weight")) (list 5 b-pos) (list 6 b-q)
                             (list 7 b-gate) (list 8 b-kc) (list 9 b-vc))
                       (list (list 10 (u32s->u8v-le (list nh nkv hd rdim rb-u eps-u)))))
                ;; 8-Warp Cooperative `float4` OOPP Gated GQA Decode -> direct Q8_1!
                (emit! p-oopq8 nh 1 32 8
                       (list (list 0 b-q) (list 1 b-gate) (list 2 b-kc) (list 3 b-vc)
                             (list 4 b-pos) (list 5 b-dummy) (list 6 b-q8))
                       (list (list 7 (u32s->u8v-le (list nh nkv hd 0 asc-u)))))
                (emit! p-q80 (fxquotient H 4) 1 32 4 (list (cons 0 (wref "attn_output.weight")) (list 1 b-q8) (list 2 b-x))
                       (list (list 3 (u32s->u8v-le (list H qdim 1 1)))))))
            ;; 3. Post-Attn Fused RMSNorm -> F32 H (for Router) + Q8_1 (for MoE & ShExp)
            (emit! p-rmsq8 1 1 256 1 (list (list 0 b-x) (cons 1 (wref "post_attention_norm.weight")) (list 2 b-h) (list 3 b-q8))
                   (list (list 4 (u32s->u8v-le (list H 1 1 eps-u)))))
            (emit! p-rlog (fx+ (fxquotient (fx+ nexp 3) 4) 1) 1 32 4
                   (list (list 0 b-h) (cons 1 (wref "ffn_gate_inp.weight")) (cons 2 (wref "ffn_gate_inp_shexp.weight"))
                         (list 3 b-rlog) (list 4 b-shg))
                   (list (list 5 (u32s->u8v-le (list H nexp topk)))))
            ;; Zero-Spill 1-Warp Parallel Router Top-K!
            (emit! p-rtr 1 1 32 1 (list (list 0 b-rlog) (list 1 b-tids) (list 2 b-tw))
                   (list (list 3 (u32s->u8v-le (list H nexp topk)))))
            ;; Fused Shared-Expert Gate+Up via high-BW `q8_0_fused4` (`229 GB/s`) + SwiGLU!
            (emit! p-q80f4 (fxquotient (+ sffn sffn) 4) 1 32 4
                   (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight"))
                         (list 2 b-dummy) (list 3 b-dummy) (list 4 b-q8)
                         (list 5 b-sg) (list 6 b-su) (list 7 b-dummy) (list 8 b-dummy))
                   (list (list 9 (u32s->u8v-le (list sffn sffn 0 0 H 1)))))
            (emit! p-swig (fxquotient (+ sffn 255) 256) 1 256 1 (list (list 0 b-sg) (list 1 b-su) (list 2 b-sact))
                   (list (list 3 (u32s->u8v-le (list sffn)))))
            ;; `128-bit uint4` + SMEM Q8_1 MoE Gate+Up SwiGLU
            (emit! p-mgu (fxquotient mffn 4) topk 32 4
                   (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight"))
                         (list 2 b-q8) (list 3 b-tids) (list 4 b-mact))
                   (list (list 5 (u32s->u8v-le (list mffn H topk mgu-str)))))
            (emit! p-q81 (fxquotient mffn 32) topk 32 1 (list (list 0 b-mact) (list 1 b-q8))
                   (list (list 2 (u32s->u8v-le (list topk mffn)))))
            ;; `128-bit uint4` + SMEM Q8_1 MoE Down Weighted-Acc
            (emit! p-mdn (fxquotient H 4) 1 32 4
                   (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-tids) (list 3 b-tw) (list 4 b-x))
                   (list (list 5 (u32s->u8v-le (list H mffn topk mdn-str)))))
            (emit! p-q81 (fxquotient sffn 32) 1 32 1 (list (list 0 b-sact) (list 1 b-q8))
                   (list (list 2 (u32s->u8v-le (list 1 sffn)))))
            (emit! p-shdn (fxquotient H 4) 1 32 4
                   (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-q8) (list 2 b-shg) (list 3 b-x))
                   (list (list 4 (u32s->u8v-le (list H sffn 1 0))))))
          (lp (fx+ l 1))))
      ;; Final Fused Output RMSNorm -> Q8_1 (for Q6_K and VCE-2 dp4a!)
      (emit! p-rmsq8 1 1 256 1 (list (list 0 b-x) (list 1 b-onorm) (list 2 b-h) (list 3 b-q8))
             (list (list 4 (u32s->u8v-le (list H 0 1 eps-u)))))
      (if use-vce?
        (let* ((p-vbld (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_build_q2msb_f32" 0 0 0 0))
               (p-vscr (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_screen_q2msb_f32" 0 0 0 0))
               (p-vsed (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_seed_exact_q6k_f32" 0 0 0 0))
               (p-vcmp (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_compact_survivors_f32" 0 0 0 0))
               (p-vver (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_verify_survivors_q6k_f32" 0 0 0 0))
               (nb64   (fxquotient H 64))
               (b-wcod (alloc (* V nb64 16)))
               (b-wsc  (alloc (* V nb64 4)))
               (b-rmsb (alloc (* V 4)))
               (b-sdv  (alloc (* (fxquotient (+ V 3) 4) 4)))
               (b-sdi  (alloc (* (fxquotient (+ V 3) 4) 4)))
               (b-glb  (alloc 16))
               (b-sid  (alloc (* (if (fx> vce-cap 0) (min V vce-cap) V) 4)))
               (b-sn   (alloc 16))
               (bt     (make-u8vector 256 0))
               (gd-u   (%f32->u32 1.0005))
               (cz-u   (%f32->u32 (vce-conformal-z-from-tau V vce-tau)))
               (vp-imm (u32s->u8v-le (list V H 256 vce-cap gd-u cz-u))))
          (set! vce-bufs (list b-wcod b-wsc b-rmsb b-sdv b-sdi b-glb b-sid b-sn))
          (set! b-vsurv b-sn)
          ;; One-time GPU build of `128-bit uint4` `dp4a`-ready `Wcode`, `Wsc` & exact `Rmsb`
          (pack-gpu-dispatch-256b! bt 0 0 p-vbld (fxquotient (+ V 3) 4) 1 1 32 4 1
            (list (list 0 b-outw) (list 1 b-wcod) (list 2 b-wsc) (list 3 b-rmsb))
            (list (list 4 vp-imm)))
          (let ((tk (blind-gpu-dev-submit-tape! dev bt 1)))
            (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0))
              (error "cuda-whole-model: VCE-2 Q2U4 GPU build failed" tk))
            (blind-gpu-dev-release-tickets! dev))
          (emit! p-vscr (fxquotient (+ V 3) 4) 1 32 4
                 (list (list 0 b-wcod) (list 1 b-wsc) (list 2 b-rmsb) (list 3 b-q8)
                       (list 4 b-logits) (list 5 b-sdv) (list 6 b-sdi))
                 (list (list 7 vp-imm)))
          (emit! p-vsed 1 1 32 1
                 (list (list 0 b-outw) (list 1 b-q8) (list 2 b-sdv) (list 3 b-sdi) (list 4 b-glb) (list 5 b-sn) (list 6 b-otok))
                 (list (list 7 vp-imm)))
          (emit! p-vcmp 256 1 256 1
                 (list (list 0 b-logits) (list 1 b-glb) (list 2 b-otok) (list 3 b-sid) (list 4 b-sn))
                 (list (list 5 vp-imm)))
          (emit! p-vver 256 1 32 4
                 (list (list 0 b-outw) (list 1 b-q8) (list 2 b-sid) (list 3 b-sn) (list 4 b-bval) (list 5 b-bidx))
                 (list (list 6 vp-imm)))
          (emit! p-am2 1 1 256 1 (list (list 0 b-bval) (list 1 b-bidx) (list 2 b-otok) (list 3 b-oval))
                 (list (list 4 (u32s->u8v-le (list V 256))))))
        (begin
          (emit! p-q6k (fxquotient (+ V 3) 4) 1 32 4 (list (list 0 b-outw) (list 1 b-q8) (list 2 b-logits) (list 3 b-dummy))
                 (list (list 4 (u32s->u8v-le (list V H 1 0)))))
          (emit! p-am1 256 1 256 1 (list (list 0 b-logits) (list 1 b-bval) (list 2 b-bidx))
                 (list (list 3 (u32s->u8v-le (list V 256)))))
          (emit! p-am2 1 1 256 1 (list (list 0 b-bval) (list 1 b-bidx) (list 2 b-otok) (list 3 b-oval))
                 (list (list 4 (u32s->u8v-le (list V 256)))))))
      (make-cuda-whole-model-engine
        dev idx mi lbufs lbases lstates b-emb b-outw b-onorm sc-bufs st-bufs vce-bufs b-vsurv
        b-pos b-tin b-otok b-oval b-x tape rc gslot #f max-seq use-vce?))))

(def (cuda-whole-model-vce-surv-count (eng : cuda-whole-model-engine)) => :fixnum
  (let ((sb (cuda-whole-model-engine-vce-surv-buf eng)))
    (if (fx< sb 0) 0
      (let ((b (make-u8vector 4 0)))
        (blind-gpu-dev-read-buf! (cuda-whole-model-engine-dev eng) sb 0 b 4)
        (u8-ref-u32-le b 0)))))

(def (cuda-whole-model-step! (eng : cuda-whole-model-engine) (tok-id : :fixnum) (pos : :fixnum)
                             use-graph?: (use-graph? : :boolean := #t))
  (let* ((dev  (cuda-whole-model-engine-dev eng))
         (tape (cuda-whole-model-engine-tape eng))
         (rc   (cuda-whole-model-engine-n-dispatches eng))
         (gs   (cuda-whole-model-engine-graph-slot eng)))
    ;; Write ONLY 4B tok-id + 4B pos to GPU (`0` disk I/O, `0` host dequant!)
    (blind-gpu-dev-write-buf! dev (cuda-whole-model-engine-tok-in-buf eng) 0 (u32s->u8v-le (list tok-id)) 4)
    (blind-gpu-dev-write-buf! dev (cuda-whole-model-engine-pos-buf eng) 0 (u32s->u8v-le (list pos)) 4)
    (cond
      ((and use-graph? (cuda-whole-model-engine-graph-captured? eng))
       (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-replay+ gs))
      (use-graph?
       (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-capture+ gs)
       (cuda-whole-model-engine-graph-captured?-set! eng #t))
      (else
       (tape-record-set-graph-mode! tape 0 0 gs)))
    (let ((tk (blind-gpu-dev-submit-tape! dev tape rc)))
      (unless (fx>= tk 0) (error "cuda-whole-model-step!: submit failed" tk))
      (let ((wrc (blind-gpu-dev-wait-ticket! dev tk)))
        (unless (fx= wrc 0) (error "cuda-whole-model-step!: wait failed" wrc)))
      (blind-gpu-dev-release-tickets! dev))
    (let ((tb (make-u8vector 4 0)) (vb (make-u8vector 4 0)))
      (blind-gpu-dev-read-buf! dev (cuda-whole-model-engine-out-tok-buf eng) 0 tb 4)
      (blind-gpu-dev-read-buf! dev (cuda-whole-model-engine-out-val-buf eng) 0 vb 4)
      (values (u8-ref-u32-le tb 0) (u8-ref-f32-le vb 0)))))

(def (cuda-whole-model-close! (eng : cuda-whole-model-engine))
  (let ((dev (cuda-whole-model-engine-dev eng)))
    (when (cuda-whole-model-engine-graph-captured? eng)
      (let ((dt (make-u8vector 256 0)))
        (tape-record-set-graph-mode! dt 0 +gpu-flag-graph-destroy+ (cuda-whole-model-engine-graph-slot eng))
        (let ((tk (blind-gpu-dev-submit-tape! dev dt 1)))
          (when (fx>= tk 0) (blind-gpu-dev-wait-ticket! dev tk) (blind-gpu-dev-release-tickets! dev))))
      (cuda-whole-model-engine-graph-captured?-set! eng #f))
    (let ((lb (cuda-whole-model-engine-layer-bufs eng)))
      (let lp ((i 0))
        (when (fx< i (vector-length lb))
          (let ((b (vector-ref lb i))) (when (fx>= b 0) (blind-gpu-dev-alloc-buf! dev 0 b)))
          (lp (fx+ i 1)))))
    (for-each (lambda (b) (when (fx>= b 0) (blind-gpu-dev-alloc-buf! dev 0 b)))
              (append (list (cuda-whole-model-engine-emb-buf eng)
                            (cuda-whole-model-engine-out-w-buf eng)
                            (cuda-whole-model-engine-out-norm-buf eng))
                      (cuda-whole-model-engine-scratch-bufs eng)
                      (cuda-whole-model-engine-state-bufs eng)
                      (cuda-whole-model-engine-vce-bufs eng)))))
