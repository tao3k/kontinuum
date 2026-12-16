;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Model-Version-Agnostic Hybrid Gated DeltaNet SSM + GQA + Sparse MoE POO
;;; Mixins (ADR-0025; Quint Spec #33; Lean 4 Theorems 116--119).
;;; Composes cleanly with `TransformerSpec.` and `SparseMoESpec.` via C4
;;; inheritance with ZERO hardcoded layer-ratio or head-dim ceilings.
(import :clan/poo/object
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/spec/objects
        :tao3k/kontinuum/models/mla-moe/objects
        "types.ss")
(export GatedDeltaNetSpec.
        HybridDeltaNetGQASpec.
        HybridDeltaNetMoESpec.
        valid-layer-schedule?
        build-deltanet-ssm-config
        ssm-snapshot-bytes
        hybrid-slab-bytes)

;; Pure O(1) linear-attention Gated DeltaNet SSM mixin (`KONT_STATE_SSM_SNAPSHOT = 2`).
(.def (GatedDeltaNetSpec. @ TransformerSpec.)
  family: 'hybrid-ssm
  name: "Gated-DeltaNet-SSM-Base"
  attention-kind: 'deltanet
  rope-style: 'neox
  norm-kind: 'rmsnorm
  state-kind: 'ssm-snapshot
  has-qkv-bias?: #f
  has-qk-norm?: #f
  ssm-checkpoint-policy: 'block-boundary-cow)

;; Arbitrary-schedule Hybrid Gated DeltaNet + GQA (+ QK-Norm) mixin.
(.def (HybridDeltaNetGQASpec. @ GatedDeltaNetSpec.)
  family: 'hybrid-ssm
  name: "Hybrid-DeltaNet-GQA-QKNorm"
  attention-kind: 'hybrid-deltanet
  norm-kind: 'rmsnorm-qk
  has-qk-norm?: #t)

;; Frontier Hybrid Gated DeltaNet + GQA + Sparse MoE mixin (e.g. Qwen3-Next class).
(.def (HybridDeltaNetMoESpec. @ [HybridDeltaNetGQASpec. SparseMoESpec.])
  family: 'hybrid-ssm
  name: "Hybrid-DeltaNet-GQA-MoE")

(def (align64 (n : :fixnum)) => :fixnum
  (if (<= n 0) 0 (* (quotient (+ n 63) 64) 64)))

(def (valid-layer-schedule? (sched : :string)) => :boolean
  (let ((len (string-length sched)))
    (if (= len 0)
      #f
      (let lp ((i 0) (has-ssm? #f))
        (if (= i len)
          has-ssm?
          (let ((ch (string-ref sched i)))
            (cond
             ((or (char=? ch #\S) (char=? ch #\s)) (lp (+ i 1) #t))
             ((or (char=? ch #\A) (char=? ch #\a)) (lp (+ i 1) has-ssm?))
             (else #f))))))))

(def (build-deltanet-ssm-config (ssm-n-heads : :fixnum)
                                (ssm-head-k-dim : :fixnum)
                                (ssm-head-v-dim : :fixnum)
                                (ssm-conv-kernel : :fixnum)
                                (layer-schedule : :string)) => deltanet-ssm-config
  (when (or (<= ssm-n-heads 0) (<= ssm-head-k-dim 0) (<= ssm-head-v-dim 0)
            (< ssm-conv-kernel 2))
    (error "invalid Gated DeltaNet SSM geometry"
           ssm-n-heads ssm-head-k-dim ssm-head-v-dim ssm-conv-kernel))
  (unless (valid-layer-schedule? layer-schedule)
    (error "invalid hybrid SSM layer schedule (must contain only A/S and >= 1 S)"
           layer-schedule))
  (make-deltanet-ssm-config ssm-n-heads ssm-head-k-dim ssm-head-v-dim
                            ssm-conv-kernel layer-schedule))

;; Exact 64-byte-aligned per-layer SSM snapshot size matching `kont_model_ssm_snapshot_bytes`.
(def (ssm-snapshot-bytes (cfg : deltanet-ssm-config)) => :fixnum
  (let* ((nh (deltanet-ssm-config-ssm-n-heads cfg))
         (dk (deltanet-ssm-config-ssm-head-k-dim cfg))
         (dv (deltanet-ssm-config-ssm-head-v-dim cfg))
         (dc (deltanet-ssm-config-ssm-conv-kernel cfg)))
    (if (or (<= nh 0) (<= dk 0) (<= dv 0) (< dc 2))
      0
      (let* ((d-qkv (+ (* 2 nh dk) (* nh dv)))
             (conv-elems (* (- dc 1) d-qkv))
             (state-elems (* nh dk dv)))
        (align64 (* (+ conv-elems state-elems) 4))))))

(def (kv-slot-bytes-for-dtype (kv-dim : :fixnum) (kv-dtype : :symbol)) => :fixnum
  (cond
   ((<= kv-dim 0) 0)
   ((eq? kv-dtype 'q8_0)
    (if (= (modulo kv-dim 32) 0)
      (+ (* 2 kv-dim) (* 4 (quotient kv-dim 32)))
      0))
   ((eq? kv-dtype 'f32) (* 2 kv-dim 4))
   ((or (eq? kv-dtype 'f16) (eq? kv-dtype 'bf16)) (* 2 kv-dim 2))
   (else 0)))

;; Exact 64-byte-aligned hybrid slab byte footprint (Lean Theorem 119).
(def (hybrid-slab-bytes (cfg : deltanet-ssm-config)
                        (kv-dim : :fixnum)
                        (tokens-per-block : :fixnum)
                        (kv-dtype : :symbol)) => :fixnum
  (let* ((sched (deltanet-ssm-config-layer-schedule cfg))
         (len (string-length sched))
         (ssm-b (ssm-snapshot-bytes cfg))
         (slot-b (kv-slot-bytes-for-dtype kv-dim kv-dtype))
         (gqa-b (if (<= tokens-per-block 0) 0 (align64 (* tokens-per-block slot-b)))))
    (if (or (not (valid-layer-schedule? sched))
            (<= kv-dim 0)
            (<= tokens-per-block 0)
            (= ssm-b 0)
            (= gqa-b 0))
      0
      (let lp ((i 0) (acc 0))
        (if (= i len)
          acc
          (let ((ch (string-ref sched i)))
            (if (or (char=? ch #\S) (char=? ch #\s))
              (lp (+ i 1) (+ acc ssm-b))
              (lp (+ i 1) (+ acc gqa-b)))))))))
