;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Epistemic Attention Runtime Module (`ADR-0097`,
;;; `runtime/epistemic-attention/objects.ss`, `REQ-EMMU-46`, `REQ-EMMU-48`, `REQ-EMMU-53`):
;;;   - Strictly separated from `runtime/oopp-prefill/` (OOPP chunking/scheduling).
;;;   - Owns open-world `N >= 1` composable sequence-mixing mechanism policies:
;;;       * `SuperWarpSparseAttention.` & `AnchorFirstSuperWarpAttention.` (`ATTN-1`, `ATTN-4`):
;;;         Anchor-First online softmax (`sink + local` first), outward-rounded FP16
;;;         `[K_min, K_max]`, Weaver tenant + 2-bit Seqlock fail-closed BEFORE pinning,
;;;         Decode vs Br=32 AMX FlashAttention-2, and zero-HBM register epistemic-mass epilogue.
;;;       * `HeadRoleSplitPolicy.` (`ATTN-3`): intra-layer retrieval vs local-induction
;;;         head physical split (`~15%` full Super32 pool vs `~85%` constant `O(sink+local)`).
;;;       * `ChunkedWyGdnRecurrence.` & `SpectralChunkedGdnRecurrence.` (`ADR-0094`, `OOPP-5`):
;;;         4-SG parallel delta solve, spectral decay horizon, and multi-stream batched GDN.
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
        (struct-out head-role-split-plan)
        (struct-out epistemic-epilogue-summary)
        EpistemicAttnDispatchSpecType
        SequenceMixingLayerContract
        SequenceMixingLayer.
        SuperWarpSparseAttention.
        AnchorFirstSuperWarpAttention.
        HeadRoleSplitPolicy.
        EpistemicEpilogueChannel.
        IntensionalPredicateAttention.
        ChunkedWyGdnRecurrence.
        SpectralChunkedGdnRecurrence.
        EpistemicAttentionActuatorPort.
        EpistemicAttentionBoundaryContract.
        make-super32-attention-spec
        make-chunked-gdn-spec
        make-batched-gdn-spec
        hot-tail-exfold-eligible?
        compute-wave-epistemic-surprisal-bps
        plan-head-role-split
        evaluate-epistemic-epilogue
        intensional-token-visible?
        compute-spectral-replay-horizon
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

;;; Typed final descriptor for ATTN-3 Intra-Layer Head-Role Physical Split.
(defstruct head-role-split-plan
  ((n-q-heads            : :fixnum)
   (n-kv-heads           : :fixnum)
   (n-blocks             : :fixnum)
   (sink-blocks          : :fixnum)
   (local-blocks         : :fixnum)
   (retrieval-head-mask  : :integer)
   (retrieval-head-count : :fixnum)
   (local-head-count     : :fixnum)
   (anchor-first?        : :boolean)
   (emit-epistemic-mass? : :boolean)
   (kv-bandwidth-bps     : :fixnum))
  id: tao3k/kontinuum#head-role-split-plan
  transparent: #t
  final: #t)

;;; Typed summary emitted by ATTN-4 Zero-HBM Register Epistemic Epilogue -> Plane-B / OOPP-1.
(defstruct epistemic-epilogue-summary
  ((token-count          : :fixnum)
   (sink-mass-bps        : :fixnum)
   (sink-collapse-trap?  : :boolean)
   (jtms-active-count    : :fixnum))
  id: tao3k/kontinuum#epistemic-epilogue-summary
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

(.def (SuperWarpSparseAttention. @ SequenceMixingLayer.)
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
      (and (.call SuperWarpSparseAttention. .eligible? block-domain wave-domain seq-ver)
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
  (unless (.call SuperWarpSparseAttention. .plan-ok?
                 batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain)
    (error "Invalid SuperWarpSparseAttention plan bounds"))
  (let ((spec (make-epistemic-attn-dispatch-spec
                'super32-sparse-attn batch-tokens n-q-heads n-kv-heads head-dim
                n-blocks wave-domain
                (.call SuperWarpSparseAttention. .select-kernel-mode batch-tokens)
                (.@ SuperWarpSparseAttention. emit-jtms-mass?)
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

(def (make-super32-attention-stage (attn-proto SuperWarpSparseAttention.)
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

;;; =========================================================================
;;; 3. Deep ADR-0097 Extensions: ATTN-1 Anchor-First, ATTN-3 Head-Role Split,
;;;    ATTN-4 Zero-HBM Epistemic Epilogue & OOPP-5 Spectral Batched GDN (`REQ-EMMU-53`)
;;; =========================================================================

(.def (AnchorFirstSuperWarpAttention. @ SuperWarpSparseAttention.)
  kind: 'anchor-first-super32-attn
  anchor-first?: #t
  theta-ulp: 18.0
  emit-epistemic-mass?: #t
  .short-circuit-safe?:
    (lambda (s-upper m-running)
      (< (+ s-upper theta-ulp) m-running)))

(.def HeadRoleSplitPolicy.
  default-sink-blocks: 2
  default-local-blocks: 2
  .valid-mask?:
    (lambda (n-q-heads retrieval-mask)
      (and (> n-q-heads 0) (<= n-q-heads +epistemic-attn-max-heads+)
           (>= retrieval-mask 0)
           (or (= n-q-heads 64)
               (= (arithmetic-shift retrieval-mask (- n-q-heads)) 0))))
  .popcount-mask:
    (lambda (n-q-heads retrieval-mask)
      (let lp ((i 0) (acc 0))
        (if (>= i n-q-heads)
          acc
          (lp (+ i 1)
              (if (= (bitwise-and (arithmetic-shift retrieval-mask (- i)) 1) 1)
                (+ acc 1)
                acc)))))
  .estimate-kv-bandwidth-bps:
    (lambda (n-q-heads ret-heads n-blocks sink-blocks local-blocks)
      (if (or (<= n-q-heads 0) (<= n-blocks 0))
        10000
        (let* ((local-heads (- n-q-heads ret-heads))
               (local-span (min n-blocks (+ sink-blocks local-blocks)))
               (full-work (* n-q-heads n-blocks))
               (eff-work (+ (* ret-heads n-blocks) (* local-heads local-span))))
          (quotient (* eff-work 10000) full-work)))))

(def (plan-head-role-split (n-q-heads : :fixnum)
                                (n-kv-heads : :fixnum)
                                (n-blocks : :fixnum)
                                (sink-blocks : :fixnum)
                                (local-blocks : :fixnum)
                                (retrieval-head-mask : :integer)
                                (anchor-first? : :boolean := #t)
                                (emit-epistemic-mass? : :boolean := #t))
  => head-role-split-plan
  (unless (and (> n-q-heads 0) (> n-kv-heads 0) (<= n-kv-heads n-q-heads)
               (= (modulo n-q-heads n-kv-heads) 0)
               (> n-blocks 0) (<= n-blocks +epistemic-attn-max-blocks+)
               (>= sink-blocks 0) (<= sink-blocks n-blocks)
               (>= local-blocks 0) (<= local-blocks n-blocks)
               (.call HeadRoleSplitPolicy. .valid-mask? n-q-heads retrieval-head-mask))
    (error "Invalid HeadRoleSplitPolicy plan bounds" n-q-heads n-blocks retrieval-head-mask))
  (let* ((ret-cnt (.call HeadRoleSplitPolicy. .popcount-mask n-q-heads retrieval-head-mask))
         (loc-cnt (- n-q-heads ret-cnt))
         (bw-bps (.call HeadRoleSplitPolicy. .estimate-kv-bandwidth-bps
                        n-q-heads ret-cnt n-blocks sink-blocks local-blocks)))
    (make-head-role-split-plan n-q-heads n-kv-heads n-blocks sink-blocks local-blocks
                               retrieval-head-mask ret-cnt loc-cnt
                               anchor-first? emit-epistemic-mass? bw-bps)))

(.def EpistemicEpilogueChannel.
  sink-collapse-threshold-bps: 8500
  jtms-min-support-bps: 50
  .sink-collapsed?:
    (lambda (sink-mass-bps)
      (> sink-mass-bps sink-collapse-threshold-bps))
  .jtms-supported?:
    (lambda (mass-bps)
      (>= mass-bps jtms-min-support-bps)))

(def (evaluate-epistemic-epilogue (token-mass-bps-list : :list)
                                  (sink-mass-bps : :fixnum))
  => epistemic-epilogue-summary
  (let ((cnt (length token-mass-bps-list))
        (active (let lp ((xs token-mass-bps-list) (acc 0))
                  (if (null? xs)
                    acc
                    (lp (cdr xs)
                        (if (.call EpistemicEpilogueChannel. .jtms-supported? (car xs))
                          (+ acc 1)
                          acc))))))
    (make-epistemic-epilogue-summary
      cnt sink-mass-bps
      (.call EpistemicEpilogueChannel. .sink-collapsed? sink-mass-bps)
      active)))

(.def (SpectralChunkedGdnRecurrence. @ ChunkedWyGdnRecurrence.)
  kind: 'spectral-chunked-wy-gdn
  delta-parallel-sgs: 4
  max-streams: 16
  max-batched-heads: 512
  theta-ulp-log-decay: 18.0
  .batched-plan-ok?:
    (lambda (n-streams n-heads chunk-tokens commit-len d-k d-v read-only-eval?)
      (and (> n-streams 0) (<= n-streams max-streams)
           (<= (* n-streams n-heads) max-batched-heads)
           (.call ChunkedWyGdnRecurrence. .plan-ok?
                  n-heads chunk-tokens commit-len d-k d-v read-only-eval?))))

(def (make-batched-gdn-spec (n-streams : :fixnum)
                            (n-heads : :fixnum)
                            (chunk-tokens : :fixnum)
                            (commit-len : :fixnum)
                            (d-k : :fixnum)
                            (d-v : :fixnum)
                            (read-only-eval? : :boolean))
  => epistemic-attn-dispatch-spec
  (unless (.call SpectralChunkedGdnRecurrence. .batched-plan-ok?
                 n-streams n-heads chunk-tokens commit-len d-k d-v read-only-eval?)
    (error "Invalid SpectralChunkedGdnRecurrence batched plan"))
  (let* ((tot (* n-streams n-heads))
         (spec (make-epistemic-attn-dispatch-spec
                 'chunked-wy-gdn chunk-tokens tot tot d-k
                 0 1 'chunked-wy-gpu #f 0)))
    (.call EpistemicAttentionBoundaryContract. .validate-spec! spec)
    spec))

;;; OOPP-5 minimal zero-loss backward replay chunk count for a head given
;;; positive per-chunk `|G_j^(h)|` decay magnitudes (newest chunk first).
(def (compute-spectral-replay-horizon (abs-log-decays : :list)
                                      (theta-ulp : :flonum := 18.0))
  => :fixnum
  (let lp ((xs abs-log-decays) (acc 0.0) (k 0))
    (cond
     ((>= acc theta-ulp) k)
     ((null? xs) k)
     (else (lp (cdr xs) (+ acc (car xs)) (+ k 1))))))

;;; ATTN-2 Intensional Zero-Mask Predicate Attention (`ADR-0097` §3.2, `REQ-EMMU-57`):
;;; Replaces O(N^2) materialized attention masks with a 3-instruction O(1) predicate
;;; over DFS interval ancestry `[dfs-in, dfs-out]` and 2-bit Dusa mutual-exclusion masks.
(.def (IntensionalPredicateAttention. @ SequenceMixingLayer.)
  kind: 'attn2-intensional-predicate
  mask-matrix-bytes: 0
  dusa-valid-mask: 3
  supports-ro-speculative?: #t
  zero-host-sync?: #t
  .visible?:
    (lambda (q-dfs-in q-dfs-out q-dusa-mask k-dfs-in k-dfs-out k-dusa-mask)
      (and (<= q-dfs-in q-dfs-out)
           (<= k-dfs-in k-dfs-out)
           (>= q-dusa-mask 0) (<= q-dusa-mask dusa-valid-mask)
           (>= k-dusa-mask 0) (<= k-dusa-mask dusa-valid-mask)
           (<= k-dfs-in q-dfs-in)
           (<= q-dfs-out k-dfs-out)
           (= (bitwise-and q-dusa-mask k-dusa-mask) 0))))

(def (intensional-token-visible? (q-dfs-in : :fixnum)
                                 (q-dfs-out : :fixnum)
                                 (q-dusa-mask : :fixnum)
                                 (k-dfs-in : :fixnum)
                                 (k-dfs-out : :fixnum)
                                 (k-dusa-mask : :fixnum))
  => :boolean
  (.call IntensionalPredicateAttention. .visible?
         q-dfs-in q-dfs-out q-dusa-mask k-dfs-in k-dfs-out k-dusa-mask))

;;; Wave-Local Hot-Set ExFold-2 Eligibility & Wave Epistemic Surprisal Summary
;;; (`REQ-EMMU-62..63`, strictly spine-immune and Audit-0ULP safe).
(def (hot-tail-exfold-eligible? (src-expert : :fixnum)
                                (dst-hot-expert : :fixnum)
                                (n-experts : :fixnum)
                                (src-count : :fixnum)
                                (src-prot-count : :fixnum)
                                (cold-tail-max : :fixnum)
                                (dst-hot-count : :fixnum)
                                (min-hot-tokens : :fixnum)
                                (loss-bps : :fixnum)
                                (tau-fold-bps : :fixnum)
                                (fanin-used : :fixnum)
                                (max-fanin : :fixnum))
  => :boolean
  (and (> n-experts 0)
       (>= src-expert 0) (< src-expert n-experts)
       (>= dst-hot-expert 0) (< dst-hot-expert n-experts)
       (not (= src-expert dst-hot-expert))
       (> tau-fold-bps 0) (<= tau-fold-bps 10000)
       (< loss-bps tau-fold-bps)
       (= src-prot-count 0)
       (> cold-tail-max 0) (> src-count 0) (<= src-count cold-tail-max)
       (> min-hot-tokens cold-tail-max) (>= dst-hot-count min-hot-tokens)
       (> max-fanin 0) (<= max-fanin 8) (< fanin-used max-fanin)))

(def (compute-wave-epistemic-surprisal-bps (token-scores-bps : :list))
  => :fixnum
  (if (null? token-scores-bps)
    10000
    (let lp ((xs token-scores-bps) (sum 0) (cnt 0))
      (if (null? xs)
        (min 10000 (max 0 (quotient sum cnt)))
        (lp (cdr xs) (+ sum (min 10000 (max 0 (car xs)))) (+ cnt 1))))))
