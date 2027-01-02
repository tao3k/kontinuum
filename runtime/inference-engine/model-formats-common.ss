;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Fault Telemetry, DType Conversion & Tensor Export Collector
;;; for `model-formats` (`runtime/inference-engine/model-formats-common.ss`).

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/plan-policy
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-create-directory*
                 host-storage-file-exists?))

(export
  +gguf-reference-max-bytes+
  model-formats-gguf-reference-admissible?
  *model-formats-fault-count*
  model-formats-fault-count
  reset-model-formats-fault-count!
  %model-formats-record-fault!
  %ensure-dir!
  %kont-dtype->ggml
  %ggml->kont-dtype
  %effective-matrix-dtype
  %collect-model-tensors)

;; Hard fail-closed ceiling (`64 MiB`) for the `f32vector` reference loader:
;; real multi-GB quantized GGUF checkpoints MUST use `kontinuum gateway` /
;; `models/mtl-graph::open-model-session` zero-copy `mmap` instead of silently
;; serving unhydrated synthetic weights.
(def +gguf-reference-max-bytes+ 67108864)
(def (model-formats-gguf-reference-admissible? (file-bytes : :integer)) => :boolean
  (and (> file-bytes 0) (<= file-bytes +gguf-reference-max-bytes+)))

(def *model-formats-fault-count* (make-atomic-fxbox 0))
(def (model-formats-fault-count) => :fixnum (atomic-fxbox-ref *model-formats-fault-count* (memory-order acquire)))
(def (reset-model-formats-fault-count!) (atomic-fxbox-set! *model-formats-fault-count* 0 (memory-order release)) (void))
(def (%model-formats-record-fault! _e) (atomic-fxbox-fetch-add! *model-formats-fault-count* 1 (memory-order relaxed)) (void))

;; ── Directory & GGML DType Helpers ───────────────────────────────────────────

(def (%ensure-dir! dir) (unless (host-storage-file-exists? dir) (host-storage-create-directory* dir)))

(def (%kont-dtype->ggml dt)
  (cond ((fx= dt +dtype-f32+) 0) ((fx= dt +dtype-f16+) 1) ((fx= dt +dtype-q4-0+) 2) ((fx= dt +dtype-q8-0+) 8)
        ((fx= dt +dtype-q4-k-m+) 12) ((fx= dt +dtype-q6-k+) 14) ((fx= dt +dtype-bf16+) 30) ((fx= dt +dtype-ptq1-0+) 34) (else 0)))

(def (%ggml->kont-dtype g)
  (cond ((fx= g 0) +dtype-f32+) ((fx= g 1) +dtype-f16+) ((fx= g 2) +dtype-q4-0+) ((fx= g 8) +dtype-q8-0+)
        ((fx= g 12) +dtype-q4-k-m+) ((fx= g 14) +dtype-q6-k+) ((fx= g 30) +dtype-bf16+) ((fx= g 34) +dtype-ptq1-0+) (else +dtype-f32+)))

(def (%effective-matrix-dtype target cols)
  (cond ((and (fx= target +dtype-ptq1-0+) (fx= (fxmodulo cols 128) 0)) +dtype-ptq1-0+)
        ((and (or (fx= target +dtype-q4-0+) (fx= target +dtype-q8-0+) (fx= target +dtype-mxfp4+)) (fx= (fxmodulo cols 32) 0)) target)
        ((or (fx= target +dtype-f16+) (fx= target +dtype-bf16+) (fx= target +dtype-fp8-e4m3+)) target)
        (else +dtype-f32+)))

;; ── Collect Model Tensors for Export (GGUF or Safetensors) ───────────────────

(def (%collect-model-tensors m gguf? target-dt split-qkv? per-exp?)
  (let* ((nl     (model-n-layers m))
         (hdim   (model-hidden-dim m))
         (nh     (model-prop m 'n-heads))
         (nkv    (model-prop m 'n-kv-heads))
         (hd     (model-head-dim m))
         (qdim   (* nh hd))
         (kvdim  (model-prop m 'kv-dim))
         (ffn-d  (model-prop m 'ffn-dim))
         (vsz    (model-vocab-size m))
         (nexp   (model-n-routed-experts m))
         (moed   (model-prop m 'moe-ffn-dim 0))
         (shd    (model-prop m 'shared-ffn-dim 0))
         (sk     (model-state-kind m))
         (lvec   (model-prop m 'layers))
         (out    '()))
    (def (add! name fv rows cols force-f32?)
      (when fv
        (let ((dt (if force-f32? +dtype-f32+ (%effective-matrix-dtype target-dt cols))))
          (set! out (cons (list name fv rows cols dt) out)))))
    (add! (if gguf? "token_embd.weight" "model.embed_tokens.weight")
          (model-prop m 'tok-embed) vsz hdim #f)
    (add! (if gguf? "output_norm.weight" "model.norm.weight")
          (model-prop m 'rms-final) hdim 1 #t)
    (add! (if gguf? "output.weight" "lm_head.weight")
          (model-prop m 'lm-head) vsz hdim #f)
    (let lp ((l 0))
      (when (fx< l nl)
        (let* ((lw (vector-ref lvec l))
               (p  (if gguf?
                     (string-append "blk." (number->string l) ".")
                     (string-append "model.layers." (number->string l) "."))))
          (add! (string-append p (if gguf? "attn_norm.weight" "input_layernorm.weight"))
                (layer-weights-rms-att lw) hdim 1 #t)
          (add! (string-append p (if gguf? "ffn_norm.weight" "post_attention_layernorm.weight"))
                (layer-weights-rms-ffn lw) hdim 1 #t)
          (when (layer-weights-post-attn-norm lw)
            (add! (string-append p (if gguf? "post_attention_norm.weight" "post_attention_layernorm_sw.weight"))
                  (layer-weights-post-attn-norm lw) hdim 1 #t))
          (when (layer-weights-post-ffn-norm lw)
            (add! (string-append p (if gguf? "post_ffw_norm.weight" "post_feedforward_layernorm.weight"))
                  (layer-weights-post-ffn-norm lw) hdim 1 #t))
          (cond
            ((fx= sk +state-mla-latent+)
             (let* ((kvl  (model-prop m 'mla-kv-lora-rank))
                    (npd  (model-prop m 'mla-qk-nope-dim))
                    (rpd  (model-prop m 'mla-qk-rope-dim))
                    (mqd  (* nh (+ npd rpd)))
                    (mvd  (* nh npd)))
               (add! (string-append p (if gguf? "attn_q.weight"       "self_attn.q_proj.weight"))       (layer-weights-mla-wq lw)      mqd hdim #f)
               (add! (string-append p (if gguf? "attn_kv_a_mqa.weight" "self_attn.kv_a_proj_with_mqa.weight")) (layer-weights-mla-wdkv lw) kvl hdim #f)
               (add! (string-append p (if gguf? "attn_kv_a_norm.weight" "self_attn.kv_a_layernorm.weight")) (layer-weights-mla-kv-norm lw) kvl 1 #t)
               (add! (string-append p (if gguf? "attn_k_rope.weight"  "self_attn.k_rope_proj.weight"))  (layer-weights-mla-wkr lw)     rpd hdim #f)
               (add! (string-append p (if gguf? "attn_k_b.weight"     "self_attn.k_b_proj.weight"))     (layer-weights-mla-wuk lw)     mvd kvl #f)
               (add! (string-append p (if gguf? "attn_v_b.weight"     "self_attn.v_b_proj.weight"))     (layer-weights-mla-wuv lw)     mvd kvl #f)
               (add! (string-append p (if gguf? "attn_output.weight"  "self_attn.o_proj.weight"))       (layer-weights-wo lw)          hdim mvd #f)))
            ((fx= (layer-weights-kind lw) +layer-linear-ssm+)
             (let* ((snh  (model-ssm-n-heads m))
                    (shk  (model-ssm-head-k-dim m))
                    (shv  (model-ssm-head-v-dim m))
                    (ck   (model-ssm-conv-kernel m))
                    (dk   (* snh shk))
                    (dv   (* snh shv))
                    (dqkv (+ (* 2 dk) dv)))
               (add! (string-append p (if gguf? "ssm_qkv.weight"      "linear_attn.in_proj_qkv.weight")) (layer-weights-ssm-wqkv lw)    dqkv hdim #f)
               (add! (string-append p (if gguf? "ssm_z.weight"        "linear_attn.in_proj_z.weight"))   (layer-weights-ssm-wz lw)      dv   hdim #f)
               (add! (string-append p (if gguf? "ssm_alpha.weight"    "linear_attn.in_proj_a.weight"))   (layer-weights-ssm-wa lw)      snh  hdim #f)
               (add! (string-append p (if gguf? "ssm_beta.weight"     "linear_attn.in_proj_b.weight"))   (layer-weights-ssm-wb lw)      snh  hdim #f)
               (add! (string-append p (if gguf? "ssm_conv1d.weight"   "linear_attn.conv1d.weight"))      (layer-weights-ssm-conv-w lw)  dqkv ck   #t)
               (add! (string-append p (if gguf? "ssm_dt.bias"         "linear_attn.A_log"))              (layer-weights-ssm-a-bias lw)  snh  1    #t)
               (add! (string-append p (if gguf? "ssm_a"               "linear_attn.dt_bias"))            (layer-weights-ssm-a-scale lw) snh  1    #t)
               (add! (string-append p (if gguf? "ssm_norm.weight"     "linear_attn.norm.weight"))        (layer-weights-ssm-norm-w lw)  shv  1    #t)
               (add! (string-append p (if gguf? "ssm_out.weight"      "linear_attn.out_proj.weight"))    (layer-weights-wo lw)          hdim dv   #f)))
            (else
             (add! (string-append p (if gguf? "attn_q.weight"      "self_attn.q_proj.weight")) (layer-weights-wq lw) qdim  hdim #f)
             (add! (string-append p (if gguf? "attn_k.weight"      "self_attn.k_proj.weight")) (layer-weights-wk lw) kvdim hdim #f)
             (add! (string-append p (if gguf? "attn_v.weight"      "self_attn.v_proj.weight")) (layer-weights-wv lw) kvdim hdim #f)
             (add! (string-append p (if gguf? "attn_output.weight" "self_attn.o_proj.weight")) (layer-weights-wo lw) hdim  qdim #f)
             (when (layer-weights-q-norm lw)
               (add! (string-append p (if gguf? "attn_q_norm.weight" "self_attn.q_norm.weight")) (layer-weights-q-norm lw) hd 1 #t))
             (when (layer-weights-k-norm lw)
               (add! (string-append p (if gguf? "attn_k_norm.weight" "self_attn.k_norm.weight")) (layer-weights-k-norm lw) hd 1 #t))
             (when (layer-weights-v-norm lw)
               (add! (string-append p (if gguf? "attn_v_norm.weight" "self_attn.v_norm.weight")) (layer-weights-v-norm lw) hd 1 #t))))
          ;; FFN / MoE
          (if (> nexp 0)
            (begin
              (add! (string-append p (if gguf? "ffn_gate_inp.weight" "mlp.gate.weight")) (layer-weights-moe-router lw) nexp hdim #t)
              (when (layer-weights-moe-router-bias lw)
                (add! (string-append p (if gguf? "ffn_gate_inp_b.weight" "mlp.gate.e_score_correction_bias")) (layer-weights-moe-router-bias lw) nexp 1 #t))
              (if (or gguf? (not per-exp?))
                (begin
                  (add! (string-append p (if gguf? "ffn_gate_exps.weight" "mlp.experts.gate_proj.weight")) (layer-weights-moe-w-gate lw) (* nexp moed) hdim #f)
                  (add! (string-append p (if gguf? "ffn_up_exps.weight"   "mlp.experts.up_proj.weight"))   (layer-weights-moe-w-up lw)   (* nexp moed) hdim #f)
                  (add! (string-append p (if gguf? "ffn_down_exps.weight" "mlp.experts.down_proj.weight")) (layer-weights-moe-w-down lw) (* nexp hdim) moed #f))
                (let elp ((e 0))
                  (when (fx< e nexp)
                    (let* ((ep (string-append p "mlp.experts." (number->string e) "."))
                           (gw (make-f32vector (* moed hdim) 0.0))
                           (uw (make-f32vector (* moed hdim) 0.0))
                           (dw (make-f32vector (* hdim moed) 0.0))
                           (gs (layer-weights-moe-w-gate lw))
                           (us (layer-weights-moe-w-up lw))
                           (ds (layer-weights-moe-w-down lw))
                           (go (* e moed hdim))
                           (do (* e hdim moed)))
                      (let cp1 ((i 0)) (when (fx< i (* moed hdim)) (f32vector-set! gw i (f32vector-ref gs (+ go i))) (f32vector-set! uw i (f32vector-ref us (+ go i))) (cp1 (fx+ i 1))))
                      (let cp2 ((i 0)) (when (fx< i (* hdim moed)) (f32vector-set! dw i (f32vector-ref ds (+ do i))) (cp2 (fx+ i 1))))
                      (add! (string-append ep "gate_proj.weight") gw moed hdim #f)
                      (add! (string-append ep "up_proj.weight")   uw moed hdim #f)
                      (add! (string-append ep "down_proj.weight") dw hdim moed #f)
                      (elp (fx+ e 1))))))
              (when (> shd 0)
                (add! (string-append p (if gguf? "ffn_gate_shexp.weight" "mlp.shared_expert.gate_proj.weight")) (layer-weights-moe-sh-gate lw) shd hdim #f)
                (add! (string-append p (if gguf? "ffn_up_shexp.weight"   "mlp.shared_expert.up_proj.weight"))   (layer-weights-moe-sh-up lw)   shd hdim #f)
                (add! (string-append p (if gguf? "ffn_down_shexp.weight" "mlp.shared_expert.down_proj.weight")) (layer-weights-moe-sh-down lw) hdim shd #f)))
            (begin
              (add! (string-append p (if gguf? "ffn_gate.weight" "mlp.gate_proj.weight")) (layer-weights-w-gate lw) ffn-d hdim #f)
              (add! (string-append p (if gguf? "ffn_up.weight"   "mlp.up_proj.weight"))   (layer-weights-w-up lw)   ffn-d hdim #f)
              (add! (string-append p (if gguf? "ffn_down.weight" "mlp.down_proj.weight")) (layer-weights-w-down lw) hdim  ffn-d #f)))
          (lp (fx+ l 1)))))
    (reverse out)))
