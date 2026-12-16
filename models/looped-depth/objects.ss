;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Scheme POO `ModelSpec` & Pass-Indexed Hybrid KV/DeltaNet COW
;;; Slot Algebra for Native Zero-Python `Looped-Qwen3.8-27B` + `PTQ1_0` + FWHT.
;;; Re-exports pure Scheme Executable Reference Oracles from `oracles.ss`.
(import :clan/poo/object
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/spec/objects
        :tao3k/kontinuum/models/hybrid-ssm/types
        :tao3k/kontinuum/models/hybrid-ssm/objects
        "types.ss"
        "oracles.ss")
(export LoopedRecurrentDepthSpec.
        LoopedQwen38-27B-Spec.
        build-looped-depth-config
        looped-total-cache-slots
        looped-slot-for-layer
        looped-hybrid-slab-bytes
        looped-pass-escalation-admissible?
        looped-27b-memory-budget-mb
        qwen35-hybrid-cow-budget-mb
        ptq1-quantize-block-oracle
        ptq1-dequant-block-oracle
        ptq1-lut-equivalence-oracle
        fwht-block-oracle
        qwen35-gdn-v-perm-oracle
        qwen35-attn-qg-split-gate-oracle
        qwen35-partial-rope-oracle
        workspace-entry-oracle
        cross-pass-mixer-oracle
        loop-cd-hidden-oracle
        emit-ptq1-kernel-descriptor)

(.def (LoopedRecurrentDepthSpec. @ HybridDeltaNetGQASpec.)
  family: 'hybrid-ssm
  name: "Looped-Recurrent-Depth-Hybrid"
  loop-mode: 'gated-workspace
  core-start: 24
  core-end: 40
  max-passes: 4
  active-passes: 3
  entry-rank: 128
  mixer-rank: 128
  lora-rank: 16
  lora-alpha: 32.0
  coda-lora-layers: 12
  loop-cd-omega: 0.15
  hadamard-block: 128)

(.def (LoopedQwen38-27B-Spec. @ LoopedRecurrentDepthSpec.)
  name: "Looped-Qwen3.8-27B"
  n-layers: 64
  hidden-dim: 5120
  q-dim: 6144
  n-heads: 24
  n-kv-heads: 4
  head-dim: 256
  rope-dim: 64
  has-attn-q-gate?: #t
  ffn-dim: 17408
  vocab-size: 248320
  tie-word-embeddings?: #f
  rms-eps: 1e-6
  rope-theta: 10000000.0
  ssm-n-heads: 48
  ssm-n-k-heads: 16
  ssm-head-k-dim: 128
  ssm-head-v-dim: 128
  ssm-conv-kernel: 4
  hadamard-block: 1024
  hadamard-sign-widths: '(5120 6144 17408))

(def (align64 (n : :fixnum)) => :fixnum
  (if (<= n 0) 0 (* (quotient (+ n 63) 64) 64)))

(def (build-looped-depth-config
       (core-start : :fixnum)
       (core-end : :fixnum)
       (max-passes : :fixnum)
       (active-passes : :fixnum)
       (entry-rank : :fixnum)
       (mixer-rank : :fixnum)
       (lora-rank : :fixnum)
       (lora-alpha : :real)
       (coda-lora-layers : :fixnum)
       (loop-cd-omega : :real)
       (loop-cd-ref-first? : :boolean)
       (loop-cd-rms-match? : :boolean)
       (hadamard-block : :fixnum))
  => looped-depth-config
  (when (or (< core-start 0) (<= core-end core-start)
            (< max-passes 1) (> max-passes 8)
            (< active-passes 1) (> active-passes max-passes)
            (< entry-rank 0) (< mixer-rank 0) (< lora-rank 0)
            (< coda-lora-layers 0)
            (not (finite? lora-alpha)) (< lora-alpha 0)
            (not (finite? loop-cd-omega)) (< loop-cd-omega 0)
            (< hadamard-block 0)
            (and (> hadamard-block 0)
                 (not (= (bitwise-and hadamard-block (- hadamard-block 1)) 0))))
    (error "invalid looped recurrent depth config"
           core-start core-end max-passes active-passes hadamard-block))
  (make-looped-depth-config
    core-start core-end max-passes active-passes
    entry-rank mixer-rank lora-rank (exact->inexact lora-alpha)
    coda-lora-layers (exact->inexact loop-cd-omega)
    loop-cd-ref-first? loop-cd-rms-match? hadamard-block))

(def (looped-total-cache-slots (n-layers : :fixnum) (cfg : looped-depth-config))
  => :fixnum
  (let* ((cs (looped-depth-config-core-start cfg))
         (ce (looped-depth-config-core-end cfg))
         (mp (looped-depth-config-max-passes cfg))
         (nc (- ce cs)))
    (when (> ce n-layers)
      (error "core_end exceeds n_layers" ce n-layers))
    (+ n-layers (* (- mp 1) nc))))

(def (looped-slot-for-layer (cfg : looped-depth-config)
                            (segment : :symbol)
                            (idx : :fixnum)
                            (pass-idx : :fixnum))
  => :fixnum
  (let* ((cs (looped-depth-config-core-start cfg))
         (ce (looped-depth-config-core-end cfg))
         (mp (looped-depth-config-max-passes cfg))
         (nc (- ce cs)))
    (cond
     ((eq? segment 'prelude)
      (when (or (< idx 0) (>= idx cs)) (error "prelude index out of range" idx cs))
      idx)
     ((eq? segment 'core)
      (when (or (< idx 0) (>= idx nc) (< pass-idx 0) (>= pass-idx mp))
        (error "core (idx, pass) out of range" idx pass-idx nc mp))
      (+ cs (* pass-idx nc) idx))
     ((eq? segment 'coda)
      (when (< idx 0) (error "coda index out of range" idx))
      (+ cs (* mp nc) idx))
     (else (error "unknown loop segment" segment)))))

(def (looped-hybrid-slab-bytes (ssm-cfg : deltanet-ssm-config)
                               (loop-cfg : looped-depth-config)
                               (kv-dim : :fixnum)
                               (tokens-per-block : :fixnum)
                               (kv-dtype : :symbol))
  => :fixnum
  (when (or (<= kv-dim 0) (<= tokens-per-block 0))
    (error "looped-hybrid-slab-bytes: kv-dim and tokens-per-block must be positive"
           kv-dim tokens-per-block))
  (let* ((sched (deltanet-ssm-config-layer-schedule ssm-cfg))
         (n-layers (string-length sched))
         (cs (looped-depth-config-core-start loop-cfg))
         (ce (looped-depth-config-core-end loop-cfg))
         (mp (looped-depth-config-max-passes loop-cfg))
         (base-bytes (hybrid-slab-bytes ssm-cfg kv-dim tokens-per-block kv-dtype))
         (ssm-b (ssm-snapshot-bytes ssm-cfg))
         (kv-slot-b (cond
                     ((eq? kv-dtype 'q8_0) (+ (* 2 kv-dim) (* 4 (quotient kv-dim 32))))
                     ((eq? kv-dtype 'f32)  (* 2 kv-dim 4))
                     (else                 (* 2 kv-dim 2))))
         (gqa-b (align64 (* tokens-per-block kv-slot-b))))
    (when (> ce n-layers)
      (error "core_end exceeds schedule length" ce n-layers))
    (let lp ((l cs) (core-bytes 0))
      (if (= l ce)
        (+ base-bytes (* (- mp 1) core-bytes))
        (let ((ch (string-ref sched l)))
          (lp (+ l 1)
              (+ core-bytes (if (or (char=? ch #\S) (char=? ch #\s)) ssm-b gqa-b))))))))

(def (looped-pass-escalation-admissible? (cached-watermark : :fixnum)
                                         (target-passes : :fixnum))
  => :boolean
  (and (>= target-passes 1) (<= target-passes cached-watermark)))
