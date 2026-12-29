;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Zero-PyTorch-Tax Whole-Model `1-CB` / `CUgraph` CUDA Resident
;;; Execution Engine & Async `bit 29`/`bit 55` Double-Buffered Over-VRAM
;;; Streaming Pipeline (`runtime/inference-engine/cuda-resident-whole-model-graph.ss`).
;;;
;;; Drives 100% of real multi-layer Hybrid-SSM (`Gated DeltaNet`) + Full-Attention
;;; (`OOPP x EMMU-KV`) + 256-Expert MoE (`Q4_K`/`Q5_K`/`Q8_0`/`Q6_K`) execution
;;; through the 13-primitive Zero-Shackle Blind CUDA Actuator (`0` C policy,
;;; `0` pthread, `0` hardcoded model dims or GPU SKUs).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-ref-u32-le u8-put-f32-le! u8-ref-f32-le u32s->u8v-le
                 +gpu-flag-graph-capture+ +gpu-flag-graph-replay+ +gpu-flag-graph-destroy+
                 tape-record-set-graph-mode!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-gguf-reader
                 cuda-gguf-tensor-dims cuda-gguf-tensor-offset cuda-gguf-tensor-nbytes
                 cuda-gguf-index-meta cuda-gguf-index-tensors cuda-gguf-index-data-start
                 cuda-gguf-open-index cuda-gguf-dequant-embed-row!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-dp4a-quant-kernels-ast
                 render-cuda-dp4a-quant-kernels-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-dp4a-moe-and-ops-ast
                 render-cuda-dp4a-moe-and-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-whole-model-1cb-ops-ast
                 render-cuda-whole-model-1cb-ops-source)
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
        cuda-async-stream-copy-layer!
        cuda-stream-wait-copy-event!
        cuda-whole-model-load-resident!
        cuda-whole-model-step!
        cuda-whole-model-close!)

(declare (block) (standard-bindings) (extended-bindings))

(def +cuda-copy-mmap-sync-mask+       #x80000000)
(def +cuda-copy-mmap-async-mask+      #xA0000000) ;; bit 31 (mmap) | bit 29 (copy_stream async DMA)
(def +cuda-copy-sync-wait-event-flag+ #x0080000000000001) ;; bit 55 | 1: GPU-side cuStreamWaitEvent
(def +cuda-copy-sync-host-flag+       #x0080000000000002) ;; bit 55 | 2: copy_stream sync

(defstruct cuda-whole-model-engine
  (dev idx mmap-idx layer-bufs layer-base-offs out-w-buf out-norm-buf
   scratch-bufs state-bufs pos-buf out-tok-buf out-val-buf x-buf
   tape n-dispatches graph-slot graph-captured? max-seq)
  transparent: #t final: #t)

(def (%f32->u32 x) (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

;; Scheme-owned non-blocking PCIe HtoD DMA on `copy_stream` (`bit 29`) & GPU-side `cuStreamWaitEvent` (`bit 55`).
(def (cuda-async-stream-copy-layer! dev (mmap-idx : :fixnum) (file-off : :integer)
                                    (dst-buf : :fixnum) (n-bytes : :integer))
  (blind-gpu-dev-copy-buf! dev (bitwise-ior +cuda-copy-mmap-async-mask+ mmap-idx)
                           file-off dev dst-buf 0 n-bytes))

(def (cuda-stream-wait-copy-event! dev (host-sync? : :boolean := #f))
  (blind-gpu-dev-bind-file-range!
    dev "" 0 (if host-sync? +cuda-copy-sync-host-flag+ +cuda-copy-sync-wait-event-flag+)))

;; Load full Hybrid-GDN + Full-Attn + 256-Expert MoE model 100% resident in GPU VRAM
;; (zero PyTorch tax, 1 contiguous buffer per layer, pre-baked `1-CB` / `CUgraph` tape!).
(def (cuda-whole-model-load-resident! dev (path : :string)
                                      max-seq: (max-seq : :fixnum := 256)
                                      load-vocab?: (load-vocab? : :boolean := #t)
                                      graph-slot: (gslot : :fixnum := 0))
  => cuda-whole-model-engine
  (let* ((idx   (cuda-gguf-open-index path load-vocab?))
         (meta  (cuda-gguf-index-meta idx))
         (tmap  (cuda-gguf-index-tensors idx))
         (arch  (or (hash-get meta "general.architecture") "qwen35moe"))
         (mp    (lambda (k defv) (or (hash-get meta (string-append arch "." k)) defv)))
         (nl    (mp "block_count" 40))
         (H     (mp "embedding_length" 2048))
         (nh    (mp "attention.head_count" 16))
         (nkv   (mp "attention.head_count_kv" 2))
         (hd    (mp "attention.key_length" 256))
         (rdim  (mp "rope.dimension_count" 64))
         (rbase (exact->inexact (mp "rope.freq_base" 10000000.0)))
         (eps   (exact->inexact (mp "attention.layer_norm_rms_epsilon" 1e-6)))
         (nexp  (mp "expert_count" 256))
         (topk  (mp "expert_used_count" 8))
         (mffn  (mp "expert_feed_forward_length" 512))
         (sffn  (mp "expert_shared_feed_forward_length" 512))
         (nk    (mp "ssm.group_count" 16))
         (nv    (mp "ssm.time_step_rank" 32))
         (dk    (mp "ssm.state_size" 128))
         (dv    dk)
         (conv-ch (+ (* 2 nk dk) (* nv dv)))
         (vdim  (* nv dv))
         (qdim  (* nh hd))
         (kvdim (* nkv hd))
         (out-t (hash-ref tmap "output.weight"))
         (on-t  (hash-ref tmap "output_norm.weight"))
         (V     (cadr (cuda-gguf-tensor-dims out-t)))
         (ds    (cuda-gguf-index-data-start idx))
         (mi    (blind-gpu-dev-bind-file-range! dev path 0 #x1000000000000000)))
    (unless (fx>= mi 0) (error "cuda-whole-model: mmap bind failed" path mi))
    (unless (and (fx= (blind-gpu-dev-load-library! dev 0 (render-cuda-dp4a-quant-kernels-source) 0) 0)
                 (fx= (blind-gpu-dev-load-library! dev 1 (render-cuda-dp4a-moe-and-ops-source) 0) 0)
                 (fx= (blind-gpu-dev-load-library! dev 2 (render-cuda-whole-model-1cb-ops-source) 0) 0))
      (error "cuda-whole-model: NVRTC library load failed"))
    (let* ((p-q81    (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_quantize_q8_1_f32" 0 0 0 0))
           (p-q6k    (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_dp4a_gemm_q6_k_f32" 0 0 0 0))
           (p-q80    (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_dp4a_gemm_q8_0_f32" 0 0 0 0))
           (p-mgu    (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_moe_topk_q4k_swiglu_f32" 0 0 0 0))
           (p-mdn    (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_moe_topk_q5k_down_acc_f32" 0 0 0 0))
           (p-shdn   (blind-gpu-dev-resolve-pso! dev 1 "kont_cuda_shexp_q8_0_down_add_f32" 0 0 0 0))
           (p-rms    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_rmsnorm_f32" 0 0 0 0))
           (p-swig   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_swiglu_f32" 0 0 0 0))
           (p-rlog   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_router_logits_f32" 0 0 0 0))
           (p-rtr    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_router_topk_shexp_f32" 0 0 0 0))
           (p-conv   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_gdn_conv1d_silu_f32" 0 0 0 0))
           (p-gdn    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_gdn_state_step_f32" 0 0 0 0))
           (p-grms   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_gdn_rmsnorm_gated_f32" 0 0 0 0))
           (p-qkvp   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_qwen35_qkv_prep_f32" 0 0 0 0))
           (p-oopp   (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_oopp_gqa_gated_decode_f32" 0 0 0 0))
           (p-am1    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_argmax_stage1_f32" 0 0 0 0))
           (p-am2    (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_argmax_stage2_f32" 0 0 0 0))
           (alloc    (lambda (n) (let ((b (blind-gpu-dev-alloc-buf! dev n 0)))
                                   (unless (fx>= b 0) (error "cuda-whole-model: VRAM alloc failed" n b)) b)))
           (copy-rg  (lambda (foff n)
                       (let ((b (alloc n)))
                         (unless (fx= (blind-gpu-dev-copy-buf! dev (bitwise-ior +cuda-copy-mmap-sync-mask+ mi) (+ ds foff) dev b 0 n) 0)
                           (error "cuda-whole-model: weight upload failed" foff n))
                         b)))
           (lbufs    (make-vector nl -1))
           (lbases   (make-vector nl 0))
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
           (b-outw   (copy-rg (cuda-gguf-tensor-offset out-t) (cuda-gguf-tensor-nbytes out-t)))
           (b-onorm  (copy-rg (cuda-gguf-tensor-offset on-t)  (cuda-gguf-tensor-nbytes on-t)))
           (b-x      (alloc (* H 4)))
           (b-h      (alloc (* H 4)))
           (b-q8     (alloc (* (fxquotient (max H vdim qdim (* topk mffn)) 32) 40)))
           (b-qkv    (alloc (* (max conv-ch (* 2 qdim)) 4)))
           (b-gate   (alloc (* (max vdim qdim) 4)))
           (b-al     (alloc (* nv 4)))
           (b-bt     (alloc (* nv 4)))
           (b-yraw   (alloc (* vdim 4)))
           (b-yout   (alloc (* (max vdim qdim) 4)))
           (b-k      (alloc (* kvdim 4)))
           (b-v      (alloc (* kvdim 4)))
           (b-q      (alloc (* qdim 4)))
           (b-rlog   (alloc (* nexp 4)))
           (b-tids   (alloc (* topk 4)))
           (b-tw     (alloc (* topk 4)))
           (b-shg    (alloc 16))
           (b-mact   (alloc (* topk mffn 4)))
           (b-sg     (alloc (* sffn 4)))
           (b-su     (alloc (* sffn 4)))
           (b-sact   (alloc (* sffn 4)))
           (b-logits (alloc (* V 4)))
           (b-bval   (alloc (* 256 4)))
           (b-bidx   (alloc (* 256 4)))
           (b-otok   (alloc 16))
           (b-oval   (alloc 16))
           (b-pos    (alloc 16))
           (b-dummy  (alloc 64))
           (sc-bufs  (list b-x b-h b-q8 b-qkv b-gate b-al b-bt b-yraw b-yout b-k b-v b-q
                           b-rlog b-tids b-tw b-shg b-mact b-sg b-su b-sact b-logits b-bval b-bidx b-otok b-oval b-pos b-dummy))
           (st-bufs  '())
           (tape     (make-u8vector (* (+ (* nl 24) 16) 256) 0))
           (rc       0)
           (emit!    (lambda (pso gx gy bx by bufs imms)
                       (pack-gpu-dispatch-256b! tape rc 0 pso gx gy 1 bx by 1 bufs imms)
                       (set! rc (fx+ rc 1))))
           (eps-u    (%f32->u32 eps))
           (rb-u     (%f32->u32 rbase))
           (asc-u    (%f32->u32 (/ 1.0 (sqrt (exact->inexact hd)))))
           (mgu-str  (* mffn (fxquotient H 256) 144))
           (mdn-str  (* H (fxquotient mffn 256) 176)))
      (let lp ((l 0))
        (when (fx< l nl)
          (let* ((pfx  (string-append "blk." (number->string l) "."))
                 (lb   (vector-ref lbufs l))
                 (base (vector-ref lbases l))
                 (wref (lambda (suf) (let ((t (hash-ref tmap (string-append pfx suf))))
                                       (list lb (- (cuda-gguf-tensor-offset t) base)))))
                 (rec? (hash-get tmap (string-append pfx "ssm_a"))))
            (emit! p-rms 1 1 256 1 (list (list 0 b-x) (cons 1 (wref "attn_norm.weight")) (list 2 b-h))
                   (list (list 3 (u32s->u8v-le (list H eps-u)))))
            (emit! p-q81 (fxquotient H 32) 1 32 1 (list (list 0 b-h) (list 1 b-q8))
                   (list (list 2 (u32s->u8v-le (list 1 H)))))
            (if rec?
              (let ((b-cst (alloc (* 3 conv-ch 4))) (b-S (alloc (* nv dv dk 4))))
                (set! st-bufs (cons b-cst (cons b-S st-bufs)))
                (emit! p-q80 (fxquotient conv-ch 4) 1 32 4 (list (cons 0 (wref "attn_qkv.weight")) (list 1 b-q8) (list 2 b-qkv))
                       (list (list 3 (u32s->u8v-le (list conv-ch H 1 0)))))
                (emit! p-q80 (fxquotient vdim 4) 1 32 4 (list (cons 0 (wref "attn_gate.weight")) (list 1 b-q8) (list 2 b-gate))
                       (list (list 3 (u32s->u8v-le (list vdim H 1 0)))))
                (emit! p-q80 (fxquotient nv 4) 1 32 4 (list (cons 0 (wref "ssm_alpha.weight")) (list 1 b-q8) (list 2 b-al))
                       (list (list 3 (u32s->u8v-le (list nv H 1 0)))))
                (emit! p-q80 (fxquotient nv 4) 1 32 4 (list (cons 0 (wref "ssm_beta.weight")) (list 1 b-q8) (list 2 b-bt))
                       (list (list 3 (u32s->u8v-le (list nv H 1 0)))))
                (emit! p-conv (fxquotient (+ conv-ch 255) 256) 1 256 1 (list (list 0 b-qkv) (list 1 b-cst) (cons 2 (wref "ssm_conv1d.weight")))
                       (list (list 3 (u32s->u8v-le (list conv-ch 4)))))
                (emit! p-gdn nv dv 32 1
                       (list (list 0 b-qkv) (list 1 b-al) (list 2 b-bt) (cons 3 (wref "ssm_a"))
                             (cons 4 (wref "ssm_dt.bias")) (list 5 b-S) (list 6 b-yraw))
                       (list (list 7 (u32s->u8v-le (list nk nv dk dv eps-u)))))
                (emit! p-grms nv 1 32 1 (list (list 0 b-yraw) (list 1 b-gate) (cons 2 (wref "ssm_norm.weight")) (list 3 b-yout))
                       (list (list 4 (u32s->u8v-le (list nk nv dk dv eps-u)))))
                (emit! p-q81 (fxquotient vdim 32) 1 32 1 (list (list 0 b-yout) (list 1 b-q8))
                       (list (list 2 (u32s->u8v-le (list 1 vdim)))))
                (emit! p-q80 (fxquotient H 4) 1 32 4 (list (cons 0 (wref "ssm_out.weight")) (list 1 b-q8) (list 2 b-x))
                       (list (list 3 (u32s->u8v-le (list H vdim 1 1))))))
              (let ((b-kc (alloc (* max-seq kvdim 4))) (b-vc (alloc (* max-seq kvdim 4))))
                (set! st-bufs (cons b-kc (cons b-vc st-bufs)))
                (emit! p-q80 (fxquotient (* 2 qdim) 4) 1 32 4 (list (cons 0 (wref "attn_q.weight")) (list 1 b-q8) (list 2 b-qkv))
                       (list (list 3 (u32s->u8v-le (list (* 2 qdim) H 1 0)))))
                (emit! p-q80 (fxquotient kvdim 4) 1 32 4 (list (cons 0 (wref "attn_k.weight")) (list 1 b-q8) (list 2 b-k))
                       (list (list 3 (u32s->u8v-le (list kvdim H 1 0)))))
                (emit! p-q80 (fxquotient kvdim 4) 1 32 4 (list (cons 0 (wref "attn_v.weight")) (list 1 b-q8) (list 2 b-v))
                       (list (list 3 (u32s->u8v-le (list kvdim H 1 0)))))
                (emit! p-qkvp (+ nh nkv) 1 32 1
                       (list (list 0 b-qkv) (list 1 b-k) (list 2 b-v) (cons 3 (wref "attn_q_norm.weight"))
                             (cons 4 (wref "attn_k_norm.weight")) (list 5 b-pos) (list 6 b-q)
                             (list 7 b-gate) (list 8 b-kc) (list 9 b-vc))
                       (list (list 10 (u32s->u8v-le (list nh nkv hd rdim rb-u eps-u)))))
                (emit! p-oopp nh 1 32 1
                       (list (list 0 b-q) (list 1 b-gate) (list 2 b-kc) (list 3 b-vc)
                             (list 4 b-pos) (list 5 b-dummy) (list 6 b-yout))
                       (list (list 7 (u32s->u8v-le (list nh nkv hd 0 asc-u)))))
                (emit! p-q81 (fxquotient qdim 32) 1 32 1 (list (list 0 b-yout) (list 1 b-q8))
                       (list (list 2 (u32s->u8v-le (list 1 qdim)))))
                (emit! p-q80 (fxquotient H 4) 1 32 4 (list (cons 0 (wref "attn_output.weight")) (list 1 b-q8) (list 2 b-x))
                       (list (list 3 (u32s->u8v-le (list H qdim 1 1)))))))
            (emit! p-rms 1 1 256 1 (list (list 0 b-x) (cons 1 (wref "post_attention_norm.weight")) (list 2 b-h))
                   (list (list 3 (u32s->u8v-le (list H eps-u)))))
            (emit! p-rlog (fx+ (fxquotient (fx+ nexp 3) 4) 1) 1 32 4
                   (list (list 0 b-h) (cons 1 (wref "ffn_gate_inp.weight")) (cons 2 (wref "ffn_gate_inp_shexp.weight"))
                         (list 3 b-rlog) (list 4 b-shg))
                   (list (list 5 (u32s->u8v-le (list H nexp topk)))))
            (emit! p-rtr 1 1 32 1
                   (list (list 0 b-rlog) (list 1 b-tids) (list 2 b-tw))
                   (list (list 3 (u32s->u8v-le (list H nexp topk)))))
            (emit! p-q81 (fxquotient H 32) 1 32 1 (list (list 0 b-h) (list 1 b-q8))
                   (list (list 2 (u32s->u8v-le (list 1 H)))))
            (emit! p-q80 (fxquotient sffn 4) 1 32 4 (list (cons 0 (wref "ffn_gate_shexp.weight")) (list 1 b-q8) (list 2 b-sg))
                   (list (list 3 (u32s->u8v-le (list sffn H 1 0)))))
            (emit! p-q80 (fxquotient sffn 4) 1 32 4 (list (cons 0 (wref "ffn_up_shexp.weight")) (list 1 b-q8) (list 2 b-su))
                   (list (list 3 (u32s->u8v-le (list sffn H 1 0)))))
            (emit! p-swig (fxquotient (+ sffn 255) 256) 1 256 1 (list (list 0 b-sg) (list 1 b-su) (list 2 b-sact))
                   (list (list 3 (u32s->u8v-le (list sffn)))))
            (emit! p-mgu (fxquotient mffn 4) topk 32 4
                   (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight"))
                         (list 2 b-q8) (list 3 b-tids) (list 4 b-mact))
                   (list (list 5 (u32s->u8v-le (list mffn H topk mgu-str)))))
            (emit! p-q81 (fxquotient mffn 32) topk 32 1 (list (list 0 b-mact) (list 1 b-q8))
                   (list (list 2 (u32s->u8v-le (list topk mffn)))))
            (emit! p-mdn (fxquotient H 4) 1 32 4
                   (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-tids) (list 3 b-tw) (list 4 b-x))
                   (list (list 5 (u32s->u8v-le (list H mffn topk mdn-str)))))
            (emit! p-q81 (fxquotient sffn 32) 1 32 1 (list (list 0 b-sact) (list 1 b-q8))
                   (list (list 2 (u32s->u8v-le (list 1 sffn)))))
            (emit! p-shdn (fxquotient H 4) 1 32 4
                   (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-q8) (list 2 b-shg) (list 3 b-x))
                   (list (list 4 (u32s->u8v-le (list H sffn 1 0))))))
          (lp (fx+ l 1))))
      (emit! p-rms 1 1 256 1 (list (list 0 b-x) (list 1 b-onorm) (list 2 b-h))
             (list (list 3 (u32s->u8v-le (list H eps-u)))))
      (emit! p-q81 (fxquotient H 32) 1 32 1 (list (list 0 b-h) (list 1 b-q8))
             (list (list 2 (u32s->u8v-le (list 1 H)))))
      (emit! p-q6k (fxquotient (+ V 3) 4) 1 32 4 (list (list 0 b-outw) (list 1 b-q8) (list 2 b-logits) (list 3 b-dummy))
             (list (list 4 (u32s->u8v-le (list V H 1 0)))))
      (emit! p-am1 256 1 256 1 (list (list 0 b-logits) (list 1 b-bval) (list 2 b-bidx))
             (list (list 3 (u32s->u8v-le (list V 256)))))
      (emit! p-am2 1 1 256 1 (list (list 0 b-bval) (list 1 b-bidx) (list 2 b-otok) (list 3 b-oval))
             (list (list 4 (u32s->u8v-le (list V 256)))))
      (make-cuda-whole-model-engine
        dev idx mi lbufs lbases b-outw b-onorm sc-bufs st-bufs
        b-pos b-otok b-oval b-x tape rc gslot #f max-seq))))

(def (cuda-whole-model-step! (eng : cuda-whole-model-engine) (tok-id : :fixnum) (pos : :fixnum)
                             use-graph?: (use-graph? : :boolean := #t))
  (let* ((dev  (cuda-whole-model-engine-dev eng))
         (idx  (cuda-whole-model-engine-idx eng))
         (H    (car (cuda-gguf-tensor-dims (hash-ref (cuda-gguf-index-tensors idx) "output.weight"))))
         (xbuf (make-u8vector (* H 4) 0))
         (pbuf (u32s->u8v-le (list pos)))
         (tape (cuda-whole-model-engine-tape eng))
         (rc   (cuda-whole-model-engine-n-dispatches eng))
         (gs   (cuda-whole-model-engine-graph-slot eng)))
    (cuda-gguf-dequant-embed-row! idx tok-id xbuf)
    (blind-gpu-dev-write-buf! dev (cuda-whole-model-engine-x-buf eng) 0 xbuf (u8vector-length xbuf))
    (blind-gpu-dev-write-buf! dev (cuda-whole-model-engine-pos-buf eng) 0 pbuf 4)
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
              (append (list (cuda-whole-model-engine-out-w-buf eng)
                            (cuda-whole-model-engine-out-norm-buf eng))
                      (cuda-whole-model-engine-scratch-bufs eng)
                      (cuda-whole-model-engine-state-bufs eng)))))
