;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared `s-tile-lang +cuda` Multi-Session / Multi-Session-Spec FFN, MoE,
;;; Shared-Expert (`M16`), and Conformal `VCE-2` LM-Head Tape Emitter
;;; (`runtime/inference-engine/features/cuda/multisess-ffn-emit.ss`).
;;;
;;; Eliminates tape-emission duplication across `multisess-batch-serve.ss` and
;;; `multisess-spec-serve.ss`, routing ALL `M4`/`M8`/`M16` dense/Router/ShExp
;;; and L2-physics spillover `Q5_K` MoE decisions strictly through
;;; `:tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface` SSOT.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-f32-le! u8-ref-u32-le u32s->u8v-le)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (only-in "./gguf-reader.ss" cuda-gguf-tensor-dims cuda-gguf-index-meta cuda-gguf-index-tensors)
        (only-in "./resident-graph.ss"
                 cuda-whole-model-engine-out-w-buf cuda-whole-model-engine-out-norm-buf
                 cuda-whole-model-engine-vce-bufs)
        (only-in "./ast/vce2-batch-spec.ss" cuda-vce2-batch-emit-lmhead!)
        (only-in "./spec-prefill.ss"
                 cuda-whole-model-spec-ctx-vce-batch-psos cuda-whole-model-spec-ctx-vce-batch-bufs
                 cuda-whole-model-spec-ctx-vce-tau-mnats cuda-whole-model-spec-ctx-vce-max-surv))

(export cuda-multisess-f32->u32
        cuda-multisess-model-cfg
        cuda-multisess-select-q80-psos
        cuda-multisess-emit-layer-ffn!
        cuda-multisess-emit-lmhead!)

(declare (block) (standard-bindings) (extended-bindings))

(def (cuda-multisess-f32->u32 x)
  (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def (cuda-multisess-model-cfg idx)
  (let* ((meta (cuda-gguf-index-meta idx)) (tmap (cuda-gguf-index-tensors idx))
         (arch (or (hash-get meta "general.architecture") "qwen35moe"))
         (mp   (lambda (k d) (or (hash-get meta (string-append arch "." k)) d))))
    (vector (mp "block_count" 40) (mp "embedding_length" 2048) (mp "attention.head_count" 16)
            (mp "attention.head_count_kv" 2) (mp "attention.key_length" 256) (mp "rope.dimension_count" 64)
            (exact->inexact (mp "rope.freq_base" 10000000.0)) (exact->inexact (mp "attention.layer_norm_rms_epsilon" 1e-6))
            (mp "expert_count" 256) (mp "expert_used_count" 8) (mp "expert_feed_forward_length" 512)
            (mp "expert_shared_feed_forward_length" 512) (mp "ssm.group_count" 16) (mp "ssm.time_step_rank" 32)
            (mp "ssm.state_size" 128) (cadr (cuda-gguf-tensor-dims (hash-ref tmap "output.weight"))))))

;; Select `(values f4-pso q8-pso rt-pso gy-q row-per-cta)` strictly via `s-tile-lang +cuda` SSOT.
(def (cuda-multisess-select-q80-psos (M : :fixnum) phys psos pgps)
  (let* ((gy4  (fxquotient (fx+ M 3) 4))
         (gy8  (fxquotient (fx+ M 7) 8))
         (gy16 (fxquotient (fx+ M 15) 16))
         (tile (stl-cuda.cuda-select-multisess-q80-tile M phys)))
    (case tile
      ((m16) (values (vector-ref pgps 11) (vector-ref pgps 12) (vector-ref pgps 13) gy16 4))
      ((m8)  (values (vector-ref pgps 8)  (vector-ref pgps 9)  (vector-ref pgps 10) gy8  4))
      (else  (values (vector-ref psos 4)  (vector-ref psos 2)  (vector-ref psos 14) gy4  4)))))

;; Emit post-attention RMSNorm + Router/TopK + Zero-Spill Cooperative M16 Shared-Expert + Grouped MoE.
(def (cuda-multisess-emit-layer-ffn! emit! emit-raw! wref pgps B G
                                     rt-p gy-q (rpc : :fixnum) (M : :fixnum) (H : :fixnum) (nexp : :fixnum) (topk : :fixnum)
                                     (mffn : :fixnum) (sffn : :fixnum) (eps-u : :integer)
                                     (mgu-str : :integer) (mdn-str : :integer) (grp-q5k? : :boolean)) => :void
  (let* ((b-x (vector-ref B 0)) (b-h (vector-ref B 1)) (b-q8 (vector-ref B 2))
         (b-rlog (vector-ref B 11)) (b-tids (vector-ref B 12)) (b-tw (vector-ref B 13))
         (b-shg (vector-ref B 14)) (b-mact (vector-ref B 15)) (b-sact (vector-ref B 16))
         (b-ucnt (vector-ref G 0)) (b-ueid (vector-ref G 1)) (b-uscnt (vector-ref G 2))
         (b-usl  (vector-ref G 3)) (b-mout (vector-ref G 4))
         (gy4 (fxquotient (fx+ M 3) 4)) (gy16 (fxquotient (fx+ M 15) 16)) (nslots (* M topk)))
    (emit! 3 M 1 256 1 (list (list 0 b-x) (cons 1 (wref "post_attention_norm.weight")) (list 2 b-h) (list 3 b-q8))
           (list (list 4 (u32s->u8v-le (list H 1 M eps-u)))))
    (emit-raw! rt-p (fxquotient (fx+ nexp rpc) rpc) gy-q 32 4
               (list (list 0 b-h) (cons 1 (wref "ffn_gate_inp.weight")) (cons 2 (wref "ffn_gate_inp_shexp.weight")) (list 3 b-rlog) (list 4 b-shg))
               (list (list 5 (u32s->u8v-le (list H nexp topk M)))))
    (emit! 15 M 1 32 1 (list (list 0 b-rlog) (list 1 b-tids) (list 2 b-tw)) (list (list 3 (u32s->u8v-le (list H nexp topk M)))))
    (if (fx>= M 5)
      (emit-raw! (vector-ref pgps 14) (fxquotient sffn 2) gy16 32 4
                 (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact))
                 (list (list 4 (u32s->u8v-le (list sffn H M 0)))))
      (emit! 5 (fxquotient sffn 4) gy4 32 4
             (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact))
             (list (list 4 (u32s->u8v-le (list sffn H M 0))))))
    (if (fx>= M 4)
      (begin
        (emit-raw! (vector-ref pgps 4) 1 1 256 1
                   (list (list 0 b-tids) (list 1 b-ucnt) (list 2 b-ueid) (list 3 b-uscnt) (list 4 b-usl))
                   (list (list 5 (u32s->u8v-le (list nslots nexp 8 0)))))
        (emit-raw! (vector-ref pgps 5) (fxquotient mffn 4) nslots 32 4
                   (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8)
                         (list 3 b-ucnt) (list 4 b-ueid) (list 5 b-uscnt) (list 6 b-usl) (list 7 b-mact))
                   (list (list 8 (u32s->u8v-le (list mffn H topk nslots mgu-str))))))
      (emit! 16 (fxquotient mffn 4) nslots 32 4
             (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8) (list 3 b-tids) (list 4 b-mact))
             (list (list 5 (u32s->u8v-le (list mffn H topk M mgu-str))))))
    (emit! 0 (fxquotient mffn 32) nslots 32 1 (list (list 0 b-mact) (list 1 b-q8)) (list (list 2 (u32s->u8v-le (list nslots mffn)))))
    (if (and (fx>= M 4) grp-q5k?)
      (begin
        (emit-raw! (vector-ref pgps 6) (fxquotient H 4) nslots 32 4
                   (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-ucnt) (list 3 b-ueid)
                         (list 4 b-uscnt) (list 5 b-usl) (list 6 b-mout))
                   (list (list 7 (u32s->u8v-le (list H mffn topk nslots mdn-str)))))
        (emit-raw! (vector-ref pgps 7) (fxquotient (+ H 255) 256) M 256 1
                   (list (list 0 b-mout) (list 1 b-tw) (list 2 b-x))
                   (list (list 3 (u32s->u8v-le (list H topk M 0))))))
      (emit! 17 (fxquotient H 4) M 32 4
             (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-tids) (list 3 b-tw) (list 4 b-x))
             (list (list 5 (u32s->u8v-le (list H mffn topk M mdn-str))))))
    (if (fx>= M 5)
      (begin
        ;; Quantize `b-sact` (`M x sffn`) ONCE into `b-q8` (`~1.5 us`) instead of 512x per-CTA redundant warp quantization!
        (emit! 0 (fxquotient sffn 32) M 32 1 (list (list 0 b-sact) (list 1 b-q8)) (list (list 2 (u32s->u8v-le (list M sffn)))))
        (emit-raw! (vector-ref pgps 15) (fxquotient H 4) gy16 32 4
                   (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-q8) (list 2 b-shg) (list 3 b-x))
                   (list (list 4 (u32s->u8v-le (list H sffn M 0))))))
      (emit! 6 (fxquotient H 4) M 32 4
             (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-sact) (list 2 b-shg) (list 3 b-x))
             (list (list 4 (u32s->u8v-le (list H sffn M 0))))))
    (void)))

;; Emit final RMSNorm + Conformal `VCE-2` (or dense `Q6_K`) LM-Head + 2-Stage Argmax.
(def (cuda-multisess-emit-lmhead! emit! emit-raw! eng sctx B (b-dum : :fixnum)
                                  (V : :fixnum) (H : :fixnum) (M : :fixnum) (eps-u : :integer)) => :void
  (let* ((b-x (vector-ref B 0)) (b-h (vector-ref B 1)) (b-q8 (vector-ref B 2))
         (b-log (vector-ref B 17)) (b-bv (vector-ref B 18)) (b-bi (vector-ref B 19))
         (b-otok (vector-ref B 20)) (b-oval (vector-ref B 21))
         (gy4 (fxquotient (fx+ M 3) 4))
         (vbp (cuda-whole-model-spec-ctx-vce-batch-psos sctx))
         (vbb (cuda-whole-model-spec-ctx-vce-batch-bufs sctx)))
    (emit! 3 M 1 256 1 (list (list 0 b-x) (list 1 (cuda-whole-model-engine-out-norm-buf eng)) (list 2 b-h) (list 3 b-q8))
           (list (list 4 (u32s->u8v-le (list H 0 M eps-u)))))
    (if (and vbp vbb)
      (cuda-vce2-batch-emit-lmhead! emit-raw! vbp vbb (cuda-whole-model-engine-vce-bufs eng)
                                    (cuda-whole-model-engine-out-w-buf eng) b-q8 b-log b-bv b-bi b-otok
                                    V H M gy4 (cuda-whole-model-spec-ctx-vce-max-surv sctx)
                                    (cuda-whole-model-spec-ctx-vce-tau-mnats sctx))
      (begin
        (emit! 1 (fxquotient (+ V 3) 4) gy4 32 4
               (list (list 0 (cuda-whole-model-engine-out-w-buf eng)) (list 1 b-q8) (list 2 b-log) (list 3 b-dum))
               (list (list 4 (u32s->u8v-le (list V H M 0)))))
        (emit! 12 256 M 256 1 (list (list 0 b-log) (list 1 b-bv) (list 2 b-bi)) (list (list 3 (u32s->u8v-le (list V 256 M 0)))))))
    (emit! 13 1 M 256 1 (list (list 0 b-bv) (list 1 b-bi) (list 2 b-otok) (list 3 b-oval)) (list (list 4 (u32s->u8v-le (list V 256 M 0)))))
    (void)))
