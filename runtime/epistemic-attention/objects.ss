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
        (only-in :clan/poo/type Type. Record define-type String Bool List Symbol Object element?)
        (only-in :clan/poo/number Integer))

(declare (block) (standard-bindings) (extended-bindings))

(export +epistemic-attn-contract-version+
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
        epistemic-attn-head-dim-valid?
        epistemic-attn-spec-valid?
        epistemic-attention-sealed?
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
(def +epistemic-attn-max-heads+        64)

(def (epistemic-attn-head-dim-valid? d) => :boolean
  (and (fixnum? d)
       (or (fx= d 64) (fx= d 128) (fx= d 256) (fx= d 512))))

(def (%epistemic-gdn-dim-valid? d) => :boolean
  (and (fixnum? d)
       (or (fx= d 64) (fx= d 128) (fx= d 256))))

(def (%epistemic-attn-kind-valid? k) => :boolean
  (or (eq? k 'super32-sparse-attn) (eq? k 'chunked-wy-gdn)))

(def (%epistemic-kernel-mode-valid? m) => :boolean
  (or (eq? m 'decode-scalar) (eq? m 'prefill-amx-b32) (eq? m 'chunked-wy-gpu)))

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
   (kv-bpat-bps          : :fixnum))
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

(define-type SequenceMixingLayerContract
  (.cc (Record kind: [Symbol]
               max-chunk-tokens: [Integer]
               supports-ro-speculative?: [Bool]
               zero-host-sync?: [Bool])
       identity: 'kontinuum.epistemic-attention.sequence-mixing-layer))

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
  scale-free-blocks?: #t
  max-batch: 512
  amx-prefill-min-batch: 8
  max-chunk-tokens: 32
  supports-ro-speculative?: #t
  zero-host-sync?: #t
  emit-jtms-mass?: #t
  .eligible?:
    (lambda (block-domain wave-domain seq-ver)
      (and (fixnum? block-domain) (fixnum? wave-domain) (fixnum? seq-ver)
           (fx> wave-domain 0)
           (fx= block-domain wave-domain)
           (fx= (fxand seq-ver 3) 0)))
  .admit-block?:
    (lambda (block-domain wave-domain seq-ver blk-idx n-blocks interval-ub threshold)
      ;; Fail-closed: Weaver tenant + 2-bit Seqlock + non-negative index + finite score BEFORE pinning!
      (and (fixnum? block-domain) (fixnum? wave-domain) (fixnum? seq-ver)
           (fixnum? blk-idx) (fixnum? n-blocks)
           (fx> wave-domain 0)
           (fx= block-domain wave-domain)
           (fx= (fxand seq-ver 3) 0)
           (fx> n-blocks 0) (fx>= blk-idx 0) (fx< blk-idx n-blocks)
           (real? interval-ub) (finite? interval-ub)
           (real? threshold) (finite? threshold)
           (or (fx< blk-idx sink-blocks)
               (fx>= (fx+ blk-idx local-blocks) n-blocks)
               (>= interval-ub threshold))))
  .select-kernel-mode:
    (lambda (batch-tokens)
      (if (fx>= batch-tokens amx-prefill-min-batch)
        'prefill-amx-b32
        'decode-scalar))
  .plan-ok?:
    (lambda (batch-tokens n-q-heads n-kv-heads n-blocks head-dim wave-domain)
      (and (fixnum? batch-tokens) (fx> batch-tokens 0) (fx<= batch-tokens max-batch)
           (fixnum? n-q-heads) (fixnum? n-kv-heads)
           (fx> n-q-heads 0) (fx> n-kv-heads 0) (fx<= n-kv-heads n-q-heads)
           (fx= (fxmodulo n-q-heads n-kv-heads) 0)
           (fixnum? n-blocks) (fx> n-blocks 0)
           (epistemic-attn-head-dim-valid? head-dim)
           (fixnum? wave-domain) (fx> wave-domain 0))))

(.def (ChunkedWyGdnRecurrence. @ SequenceMixingLayer.)
  kind: 'chunked-wy-gdn
  max-heads: +epistemic-attn-max-heads+
  max-chunk-tokens: 32
  col-strip: 32
  supports-ro-speculative?: #t
  zero-host-sync?: #t
  .plan-ok?:
    (lambda (n-heads chunk-tokens commit-len d-k d-v read-only-eval?)
      (and (fixnum? n-heads) (fx> n-heads 0) (fx<= n-heads max-heads)
           (fixnum? chunk-tokens) (fx> chunk-tokens 0) (fx<= chunk-tokens max-chunk-tokens)
           (fixnum? commit-len) (fx>= commit-len 0) (fx<= commit-len chunk-tokens)
           (or (not read-only-eval?) (fx= commit-len 0))
           (%epistemic-gdn-dim-valid? d-k)
           (%epistemic-gdn-dim-valid? d-v)))
  .sweeps-saved:
    (lambda (chunk-tokens)
      (if (and (fixnum? chunk-tokens) (fx> chunk-tokens 0))
        (fx- (fx* 4 chunk-tokens) 2)
        0))
  .cow-saved-bytes:
    (lambda (n-heads d-k d-v)
      (if (and (fixnum? n-heads) (fx> n-heads 0)
               (fixnum? d-k) (fx> d-k 0)
               (fixnum? d-v) (fx> d-v 0))
        (* n-heads d-k d-v 4)
        0)))

;;; =========================================================================
;;; 2. Epistemic Attention Actuator Port (IoC) & Boundary Contract
;;; =========================================================================

(.def EpistemicAttentionActuatorPort.
  backend-name: 'unbound-epistemic-attention-actuator
  .dispatch-super32!:
    (lambda (spec) (error "EpistemicAttentionActuatorPort.: unbound .dispatch-super32!" spec))
  .dispatch-gdn-wy!:
    (lambda (spec) (error "EpistemicAttentionActuatorPort.: unbound .dispatch-gdn-wy!" spec)))

(def (epistemic-attn-spec-valid? spec) => :boolean
  (if (not (epistemic-attn-dispatch-spec? spec))
    #f
    (using (s spec :- epistemic-attn-dispatch-spec)
      (and (%epistemic-attn-kind-valid? s.kind)
           (%epistemic-kernel-mode-valid? s.kernel-mode)
           (fx> s.batch-tokens 0)
           (fx> s.n-q-heads 0)
           (fx> s.n-kv-heads 0)
           (fx<= s.n-kv-heads s.n-q-heads)
           (fx= (fxmodulo s.n-q-heads s.n-kv-heads) 0)
           (epistemic-attn-head-dim-valid? s.head-dim)
           (fx>= s.context-blocks 0)
           (fx> s.wave-domain 0)
           (fx= s.host-syncs 0)))))

(.def EpistemicAttentionBoundaryContract.
  contract-version: +epistemic-attn-contract-version+
  .validate-spec!:
    (lambda (spec)
      (unless (epistemic-attn-spec-valid? spec)
        (error "EpistemicAttentionBoundaryContract.: invalid dispatch spec" spec))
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
      (and (real? s-upper) (finite? s-upper)
           (real? m-running) (finite? m-running)
           (fl< (fl+ (exact->inexact s-upper) theta-ulp)
                (exact->inexact m-running)))))

(.def HeadRoleSplitPolicy.
  default-sink-blocks: 2
  default-local-blocks: 2
  .valid-mask?:
    (lambda (n-q-heads retrieval-mask)
      (and (fixnum? n-q-heads) (fx> n-q-heads 0) (fx<= n-q-heads +epistemic-attn-max-heads+)
           (exact-integer? retrieval-mask) (>= retrieval-mask 0)
           (if (fx= n-q-heads 64)
             (= (arithmetic-shift retrieval-mask -64) 0)
             (= (arithmetic-shift retrieval-mask (fx- 0 n-q-heads)) 0))))
  .popcount-mask:
    (lambda (n-q-heads retrieval-mask)
      (if (and (fixnum? retrieval-mask) (fx>= retrieval-mask 0))
        (let ((clipped (if (fx< n-q-heads 60)
                         (fxand retrieval-mask (fx- (fxarithmetic-shift-left 1 n-q-heads) 1))
                         retrieval-mask)))
          (fxbit-count clipped))
        (let lp ((m (bitwise-and retrieval-mask (- (arithmetic-shift 1 n-q-heads) 1))) (acc 0))
          (if (= m 0)
            acc
            (lp (bitwise-and m (- m 1)) (fx+ acc 1))))))
  .estimate-kv-bpat-bps:
    (lambda (n-q-heads ret-heads n-blocks sink-blocks local-blocks)
      (if (or (fx<= n-q-heads 0) (fx<= n-blocks 0))
        10000
        (let* ((local-heads (fx- n-q-heads ret-heads))
               (local-span  (fxmin n-blocks (fx+ sink-blocks local-blocks)))
               (full-work   (* n-q-heads n-blocks))
               (eff-work    (+ (* ret-heads n-blocks) (* local-heads local-span))))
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
  (unless (and (fx> n-q-heads 0) (fx<= n-q-heads +epistemic-attn-max-heads+)
               (fx> n-kv-heads 0) (fx<= n-kv-heads n-q-heads)
               (fx= (fxmodulo n-q-heads n-kv-heads) 0)
               (fx> n-blocks 0)
               (fx>= sink-blocks 0) (fx<= sink-blocks n-blocks)
               (fx>= local-blocks 0) (fx<= local-blocks n-blocks)
               (.call HeadRoleSplitPolicy. .valid-mask? n-q-heads retrieval-head-mask))
    (error "Invalid HeadRoleSplitPolicy plan bounds" n-q-heads n-blocks retrieval-head-mask))
  (let* ((ret-cnt  (.call HeadRoleSplitPolicy. .popcount-mask n-q-heads retrieval-head-mask))
         (loc-cnt  (fx- n-q-heads ret-cnt))
         (bpat-bps (.call HeadRoleSplitPolicy. .estimate-kv-bpat-bps
                          n-q-heads ret-cnt n-blocks sink-blocks local-blocks)))
    (make-head-role-split-plan n-q-heads n-kv-heads n-blocks sink-blocks local-blocks
                               retrieval-head-mask ret-cnt loc-cnt
                               anchor-first? emit-epistemic-mass? bpat-bps)))

(def +epistemic-sink-collapse-bps+ 8500)
(def +epistemic-jtms-support-bps+  50)

(.def EpistemicEpilogueChannel.
  sink-collapse-threshold-bps: +epistemic-sink-collapse-bps+
  jtms-min-support-bps: +epistemic-jtms-support-bps+
  .sink-collapsed?:
    (lambda (sink-mass-bps)
      (and (fixnum? sink-mass-bps) (fx> sink-mass-bps sink-collapse-threshold-bps)))
  .jtms-supported?:
    (lambda (mass-bps)
      (and (fixnum? mass-bps) (fx>= mass-bps jtms-min-support-bps))))

;;; Single-pass O(N) epilogue evaluation (fuses token count + JTMS active support).
(def (evaluate-epistemic-epilogue (token-mass-bps-list : :list)
                                  (sink-mass-bps : :fixnum))
  => epistemic-epilogue-summary
  (unless (and (fx>= sink-mass-bps 0) (fx<= sink-mass-bps 10000))
    (error "evaluate-epistemic-epilogue: sink-mass-bps out of [0,10000]" sink-mass-bps))
  (let lp ((xs token-mass-bps-list) (cnt 0) (active 0))
    (if (null? xs)
      (make-epistemic-epilogue-summary
        cnt sink-mass-bps (fx> sink-mass-bps +epistemic-sink-collapse-bps+) active)
      (let ((m (car xs)))
        (unless (and (fixnum? m) (fx>= m 0) (fx<= m 10000))
          (error "evaluate-epistemic-epilogue: token mass out of [0,10000]" m))
        (lp (cdr xs)
            (fx+ cnt 1)
            (if (fx>= m +epistemic-jtms-support-bps+) (fx+ active 1) active))))))

(.def (SpectralChunkedGdnRecurrence. @ ChunkedWyGdnRecurrence.)
  kind: 'spectral-chunked-wy-gdn
  delta-parallel-sgs: 4
  max-streams: 16
  max-batched-heads: 512
  theta-ulp-log-decay: 18.0
  .batched-plan-ok?:
    (lambda (n-streams n-heads chunk-tokens commit-len d-k d-v read-only-eval?)
      (and (fixnum? n-streams) (fx> n-streams 0) (fx<= n-streams max-streams)
           (fixnum? n-heads) (fx<= (fx* n-streams n-heads) max-batched-heads)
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
  (let* ((tot (fx* n-streams n-heads))
         (spec (make-epistemic-attn-dispatch-spec
                 'chunked-wy-gdn chunk-tokens tot tot d-k
                 0 1 'chunked-wy-gpu #f 0)))
    (.call EpistemicAttentionBoundaryContract. .validate-spec! spec)
    spec))

;;; OOPP-5 minimal zero-loss backward replay chunk count for a head given
;;; non-negative finite per-chunk `|G_j^(h)|` decay magnitudes (newest chunk first).
(def (compute-spectral-replay-horizon (abs-log-decays : :list)
                                      (theta-ulp : :flonum := 18.0))
  => :fixnum
  (if (or (not (finite? theta-ulp)) (fl<= theta-ulp 0.0))
    0
    (let lp ((xs abs-log-decays) (acc 0.0) (k 0))
      (cond
       ((fl>= acc theta-ulp) k)
       ((null? xs) k)
       (else
        (let ((d (car xs)))
          (unless (and (real? d) (finite? d) (>= d 0.0))
            (error "compute-spectral-replay-horizon: invalid negative or non-finite decay" d))
          (lp (cdr xs) (fl+ acc (exact->inexact d)) (fx+ k 1))))))))

;;; ATTN-2 Intensional Zero-Mask Predicate Attention (`ADR-0097` §3.2, `REQ-EMMU-57`):
;;; Replaces O(N^2) materialized attention masks with a 3-instruction O(1) predicate
;;; over non-negative DFS interval ancestry `[dfs-in, dfs-out]` and 2-bit Dusa masks.
(.def (IntensionalPredicateAttention. @ SequenceMixingLayer.)
  kind: 'attn2-intensional-predicate
  mask-matrix-bytes: 0
  dusa-valid-mask: 3
  supports-ro-speculative?: #t
  zero-host-sync?: #t
  .visible?:
    (lambda (q-dfs-in q-dfs-out q-dusa-mask k-dfs-in k-dfs-out k-dusa-mask)
      (and (fixnum? q-dfs-in) (fixnum? q-dfs-out) (fixnum? q-dusa-mask)
           (fixnum? k-dfs-in) (fixnum? k-dfs-out) (fixnum? k-dusa-mask)
           (fx>= q-dfs-in 0) (fx>= k-dfs-in 0)
           (fx<= q-dfs-in q-dfs-out)
           (fx<= k-dfs-in k-dfs-out)
           (fx>= q-dusa-mask 0) (fx<= q-dusa-mask dusa-valid-mask)
           (fx>= k-dusa-mask 0) (fx<= k-dusa-mask dusa-valid-mask)
           (fx<= k-dfs-in q-dfs-in)
           (fx<= q-dfs-out k-dfs-out)
           (fx= (fxand q-dusa-mask k-dusa-mask) 0))))

(def (intensional-token-visible? (q-dfs-in : :fixnum)
                                 (q-dfs-out : :fixnum)
                                 (q-dusa-mask : :fixnum)
                                 (k-dfs-in : :fixnum)
                                 (k-dfs-out : :fixnum)
                                 (k-dusa-mask : :fixnum))
  => :boolean
  (and (fx>= q-dfs-in 0) (fx>= k-dfs-in 0)
       (fx<= q-dfs-in q-dfs-out)
       (fx<= k-dfs-in k-dfs-out)
       (fx>= q-dusa-mask 0) (fx<= q-dusa-mask 3)
       (fx>= k-dusa-mask 0) (fx<= k-dusa-mask 3)
       (fx<= k-dfs-in q-dfs-in)
       (fx<= q-dfs-out k-dfs-out)
       (fx= (fxand q-dusa-mask k-dusa-mask) 0)))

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
  (and (fx> n-experts 0)
       (fx>= src-expert 0) (fx< src-expert n-experts)
       (fx>= dst-hot-expert 0) (fx< dst-hot-expert n-experts)
       (not (fx= src-expert dst-hot-expert))
       (fx> tau-fold-bps 0) (fx<= tau-fold-bps 10000)
       (fx>= loss-bps 0) (fx< loss-bps tau-fold-bps)
       (fx= src-prot-count 0)
       (fx> cold-tail-max 0) (fx> src-count 0) (fx<= src-count cold-tail-max)
       (fx> min-hot-tokens cold-tail-max) (fx>= dst-hot-count min-hot-tokens)
       (fx> max-fanin 0) (fx<= max-fanin 8)
       (fx>= fanin-used 0) (fx< fanin-used max-fanin)))

(def (compute-wave-epistemic-surprisal-bps (token-scores-bps : :list))
  => :fixnum
  (if (null? token-scores-bps)
    10000
    (let lp ((xs token-scores-bps) (sum 0) (cnt 0))
      (if (null? xs)
        (fxmin 10000 (fxmax 0 (fxquotient sum cnt)))
        (lp (cdr xs)
            (fx+ sum (fxmin 10000 (fxmax 0 (:- (car xs) :fixnum))))
            (fx+ cnt 1))))))

(def (epistemic-attention-sealed?) => :boolean
  (and (fx= +epistemic-attn-contract-version+ 1)
       (fx= +epistemic-attn-max-heads+ 64)
       (epistemic-attn-head-dim-valid? 128)
       (not (epistemic-attn-head-dim-valid? 96))
       (eq? (.@ SuperWarpSparseAttention. kind) 'super32-sparse-attn)
       (eq? (.@ AnchorFirstSuperWarpAttention. kind) 'anchor-first-super32-attn)
       (eq? (.@ ChunkedWyGdnRecurrence. kind) 'chunked-wy-gdn)
       (eq? (.@ SpectralChunkedGdnRecurrence. kind) 'spectral-chunked-wy-gdn)
       (eq? (.@ IntensionalPredicateAttention. kind) 'attn2-intensional-predicate)))

(force-object SequenceMixingLayer.)
(force-object SuperWarpSparseAttention.)
(force-object AnchorFirstSuperWarpAttention.)
(force-object HeadRoleSplitPolicy.)
(force-object EpistemicEpilogueChannel.)
(force-object IntensionalPredicateAttention.)
(force-object ChunkedWyGdnRecurrence.)
(force-object SpectralChunkedGdnRecurrence.)
(force-object EpistemicAttentionActuatorPort.)
(force-object EpistemicAttentionBoundaryContract.)
