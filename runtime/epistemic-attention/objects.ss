;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Epistemic Attention Runtime Module (`ADR-0097`,
;;; `runtime/epistemic-attention/objects.ss`, `REQ-EMMU-46`, `REQ-EMMU-48`):
;;;   - Strictly separated from `runtime/prefill-oopp/` (OOPP chunking/scheduling).
;;;   - Owns open-world `N >= 1` composable sequence-mixing mechanism policies:
;;;       * `Super32SparseAttention.` (Plane-A outward-rounded FP16 [K_min, K_max],
;;;         Weaver tenant + 2-bit Seqlock fail-closed BEFORE sink/local pinning,
;;;         Decode vs Br=32 AMX FlashAttention-2 mode selection, JTMS mass hook).
;;;       * `ChunkedWyGdnRecurrence.` (`ADR-0094` Chunked-WY Gated DeltaNet
;;;         linear recurrence contracts & read-only speculative immutability).
;;;   - Pure Plane-2 Gerbil-POO (ZERO direct native FFI imports; Plane-3
;;;     actuators bind exclusively via `EpistemicAttentionActuatorPort.`).

(import :clan/poo/object
        (only-in :clan/poo/type Type. define-type String Bool List Symbol Object element?)
        (only-in :clan/poo/number Integer)
        :clan/poo/types/object-contract)

(export +epistemic-attn-contract-version+
        +epistemic-attn-max-blocks+
        +epistemic-attn-max-heads+
        (struct-out epistemic-attn-dispatch-spec)
        EpistemicAttnDispatchSpecType
        SequenceMixingLayerContract
        SequenceMixingLayer.
        Super32SparseAttention.
        ChunkedWyGdnRecurrence.
        EpistemicAttentionActuatorPort.
        EpistemicAttentionBoundaryContract.
        make-super32-attention-spec
        make-chunked-gdn-spec
        make-super32-attention-stage
        make-chunked-gdn-stage)

(def +epistemic-attn-contract-version+ 1)
(def +epistemic-attn-max-blocks+       2048)
(def +epistemic-attn-max-heads+        64)

;;; Typed final descriptor emitted by Plane-2 Epistemic Attention -> Plane-3 actuator.
(defstruct epistemic-attn-dispatch-spec
  ((kind           : :symbol)   ;; 'super32-sparse-attn | 'chunked-wy-gdn
   (batch-tokens   : :fixnum)
   (n-q-heads      : :fixnum)
   (n-kv-heads     : :fixnum)
   (head-dim       : :fixnum)
   (context-blocks : :fixnum)
   (wave-domain    : :fixnum)
   (kernel-mode    : :symbol)   ;; 'decode-scalar | 'prefill-amx-b32 | 'chunked-wy-gpu
   (emit-jtms-mass? : :boolean)
   (host-syncs     : :fixnum))
  id: tao3k/kontinuum#epistemic-attn-dispatch-spec
  transparent: #t
  final: #t)

(define-type (EpistemicAttnDispatchSpecType @ Type.)
  .element?: epistemic-attn-dispatch-spec?)

(def SequenceMixingLayerContract
  (.cc ObjectContract.
       identity: 'kontinuum.epistemic-attention.sequence-mixing-layer
       extra-fields: 'delegate
       constraints: (list Object)
       responsibilities:
       (.o kind: Symbol
           max-chunk-tokens: Integer
           supports-ro-speculative?: Bool
           zero-host-sync?: Bool)))

;;; =========================================================================
;;; 1. Open-World Sequence-Mixing Layer Prototypes (N >= 1 Extensible)
;;; =========================================================================

(.def SequenceMixingLayer.
  kind: 'abstract-sequence-mixing
  max-chunk-tokens: 32
  supports-ro-speculative?: #f
  zero-host-sync?: #t
  .plan-ok?: (lambda args #f))

(.def (Super32SparseAttention. @ SequenceMixingLayer.)
  kind: 'super32-sparse-attn
  block-tokens: 32
  sink-blocks: 2
  local-blocks: 2
  max-blocks: +epistemic-attn-max-blocks+
  max-batch: 512
  amx-prefill-min-batch: 8
  max-chunk-tokens: 32
  supports-ro-speculative?: #t
  zero-host-sync?: #t
  emit-jtms-mass?: #t
  .eligible?:
    (lambda (block-domain wave-domain seq-ver)
      (and (> wave-domain 0)
           (= block-domain wave-domain)
           (= (bitwise-and seq-ver 3) 0)))
  .admit-block?:
    (lambda (block-domain wave-domain seq-ver blk-idx n-blocks interval-ub threshold)
      ;; Fail-closed: Weaver tenant + 2-bit Seqlock BEFORE sink/local pinning!
      (and (.call Super32SparseAttention. .eligible? block-domain wave-domain seq-ver)
           (> n-blocks 0) (< blk-idx n-blocks) (<= n-blocks max-blocks)
           (or (< blk-idx sink-blocks)
               (>= (+ blk-idx local-blocks) n-blocks)
               (>= interval-ub threshold))))
  .select-kernel-mode:
    (lambda (batch-tokens)
      (if (>= batch-tokens amx-prefill-min-batch)
        'prefill-amx-b32
        'decode-scalar))
  .plan-ok?:
    (lambda (batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain)
      (and (> batch-tokens 0) (<= batch-tokens max-batch)
           (> n-q-heads 0) (> n-kv-heads 0) (<= n-kv-heads n-q-heads)
           (= (modulo n-q-heads n-kv-heads) 0)
           (> n-blocks 0) (<= n-blocks max-blocks)
           (or (= head-dim 64) (= head-dim 128) (= head-dim 256))
           (> wave-domain 0))))

(.def (ChunkedWyGdnRecurrence. @ SequenceMixingLayer.)
  kind: 'chunked-wy-gdn
  max-heads: +epistemic-attn-max-heads+
  max-chunk-tokens: 32
  col-strip: 32
  supports-ro-speculative?: #t
  zero-host-sync?: #t
  .plan-ok?:
    (lambda (n-heads chunk-tokens commit-len d-k d-v read-only-eval?)
      (and (> n-heads 0) (<= n-heads max-heads)
           (> chunk-tokens 0) (<= chunk-tokens max-chunk-tokens)
           (>= commit-len 0) (<= commit-len chunk-tokens)
           (or (not read-only-eval?) (= commit-len 0))
           (or (= d-k 64) (= d-k 128) (= d-k 256))
           (or (= d-v 64) (= d-v 128) (= d-v 256))))
  .sweeps-saved:
    (lambda (chunk-tokens)
      (if (> chunk-tokens 0) (- (* 4 chunk-tokens) 2) 0))
  .cow-saved-bytes:
    (lambda (n-heads d-k d-v)
      (* n-heads d-k d-v 4)))

;;; =========================================================================
;;; 2. Epistemic Attention Actuator Port (IoC) & Boundary Contract
;;; =========================================================================

(.def EpistemicAttentionActuatorPort.
  backend-name: 'unbound-epistemic-attention-actuator
  .dispatch-super32!:
    (lambda (spec) (error "EpistemicAttentionActuatorPort.: unbound .dispatch-super32!" spec))
  .dispatch-gdn-wy!:
    (lambda (spec) (error "EpistemicAttentionActuatorPort.: unbound .dispatch-gdn-wy!" spec)))

(.def EpistemicAttentionBoundaryContract.
  contract-version: +epistemic-attn-contract-version+
  .validate-spec!:
    (lambda (spec)
      (unless (epistemic-attn-dispatch-spec? spec)
        (error "EpistemicAttentionBoundaryContract.: expected epistemic-attn-dispatch-spec"))
      (using (s spec :- epistemic-attn-dispatch-spec)
        (unless (and (> s.batch-tokens 0)
                     (> s.n-q-heads 0)
                     (> s.n-kv-heads 0)
                     (= (modulo s.n-q-heads s.n-kv-heads) 0)
                     (or (= s.head-dim 64) (= s.head-dim 128) (= s.head-dim 256))
                     (= s.host-syncs 0))
          (error "EpistemicAttentionBoundaryContract.: invalid dispatch spec" s)))
      #t))

(def (make-super32-attention-spec (batch-tokens : :fixnum)
                                  (n-q-heads : :fixnum)
                                  (n-kv-heads : :fixnum)
                                  (n-blocks : :fixnum)
                                  (head-dim : :fixnum)
                                  (wave-domain : :fixnum))
  => epistemic-attn-dispatch-spec
  (unless (.call Super32SparseAttention. .plan-ok?
                 batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain)
    (error "Invalid Super32SparseAttention plan bounds"))
  (let ((spec (make-epistemic-attn-dispatch-spec
                'super32-sparse-attn batch-tokens n-q-heads n-kv-heads head-dim
                n-blocks wave-domain
                (.call Super32SparseAttention. .select-kernel-mode batch-tokens)
                (.@ Super32SparseAttention. emit-jtms-mass?)
                0)))
    (.call EpistemicAttentionBoundaryContract. .validate-spec! spec)
    spec))

(def (make-chunked-gdn-spec (n-heads : :fixnum)
                            (chunk-tokens : :fixnum)
                            (commit-len : :fixnum)
                            (d-k : :fixnum)
                            (d-v : :fixnum)
                            (read-only-eval? : :boolean))
  => epistemic-attn-dispatch-spec
  (unless (.call ChunkedWyGdnRecurrence. .plan-ok?
                 n-heads chunk-tokens commit-len d-k d-v read-only-eval?)
    (error "Invalid ChunkedWyGdnRecurrence plan bounds"))
  (let ((spec (make-epistemic-attn-dispatch-spec
                'chunked-wy-gdn chunk-tokens n-heads n-heads d-k
                0 1 'chunked-wy-gpu #f 0)))
    (.call EpistemicAttentionBoundaryContract. .validate-spec! spec)
    spec))

(def (make-super32-attention-stage (attn-proto Super32SparseAttention.)
                                   trigger-every: (every-n 1))
  (.o name: 'epistemic-super32-attention-stage
      trigger-every: every-n
      attn-policy: attn-proto
      .should-fire?: (lambda (_ctx event-seq) (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .build-spec!:
        (lambda (batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain)
          (make-super32-attention-spec batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain))))

(def (make-chunked-gdn-stage (gdn-proto ChunkedWyGdnRecurrence.)
                             trigger-every: (every-n 1))
  (.o name: 'epistemic-chunked-wy-gdn-stage
      trigger-every: every-n
      gdn-policy: gdn-proto
      .should-fire?: (lambda (_ctx event-seq) (and (> every-n 0) (= (modulo event-seq every-n) 0)))
      .build-spec!:
        (lambda (n-heads chunk-tokens commit-len d-k d-v read-only-eval?)
          (make-chunked-gdn-spec n-heads chunk-tokens commit-len d-k d-v read-only-eval?))))
