;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/inference-context/types
;;; Feature:   `(residency +inference-context)` RFC-0006 Inference Context System
;;;            Contracts, Typed Structs & Yuanxu Feature Scope Contract.
;;;
;;; Strictly ZERO `server/` imports, ZERO C/FFI imports, ZERO raw mutexes,
;;; ZERO SpinLocks, ZERO hardcoded model constants.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  +ics-track-strict-zero-ulp+
  +ics-track-measure-conserving-splice+
  +ics-tier-hot+
  +ics-tier-warm+
  +ics-tier-cold-folded+
  +ics-codec-lossless-fp-or-mla+
  +ics-codec-quantized-subbit+
  (interface-out InferenceContextIface)
  (interface-out PyramidalIndexIface)
  (struct-out ics-cached-region)
  (struct-out ics-region-hit-decision)
  (struct-out ics-hit-plan)
  (struct-out ics-gdn-affine-monoid)
  (struct-out ics-pyramid-node)
  (struct-out ics-pyramid-index)
  (struct-out ics-pyramid-query-result)
  (struct-out ics-residency-tier-plan)
  (struct-out ics-shard-partial-tile)
  (struct-out ics-distributed-reduce-result)
  (struct-out ics-resonance-snapshot)
  (struct-out ics-resonance-decision)
  InferenceContextFeatureContract)

(def +ics-track-strict-zero-ulp+          'strict-bit-zero-ulp)
(def +ics-track-measure-conserving-splice+ 'measure-conserving-splice)

(def +ics-tier-hot+         'tier-hot)
(def +ics-tier-warm+        'tier-warm)
(def +ics-tier-cold-folded+ 'tier-cold-folded)

(def +ics-codec-lossless-fp-or-mla+ 'lossless-fp-or-mla)
(def +ics-codec-quantized-subbit+   'quantized-subbit)

(interface InferenceContextIface
  (verify-track) => :symbol
  (published-epoch) => :fixnum
  (plan-hits graph cached-table track has-gdn?) => :t
  (step-resonance! region-id heat-score observer-cost-ns savings-ns) => :t
  (telemetry) => :list)

(interface PyramidalIndexIface
  (token-count) => :fixnum
  (head-dim) => :fixnum
  (level-counts) => :list
  (query-surviving q-f32 scale running-max margin) => :t)

;; Cached physical residency entry for one `Context-C4-IR` atom.
(defstruct ics-cached-region
  ((id             : :string)
   (stratum        : :fixnum)
   (anchor-digest  : :string)
   (content-digest : :string)
   (origin-pos     : :fixnum)
   (token-len      : :fixnum)
   (orthogonal?    : :boolean)
   (star-causal?   : :boolean)
   (tier           : :symbol)   ;; `'tier-hot | `'tier-warm | `'tier-cold-folded
   (codec          : :symbol)   ;; `'lossless-fp-or-mla | `'quantized-subbit
   (eps-k-milli    : :fixnum)
   (eps-v-milli    : :fixnum)
   (has-capsule?   : :boolean))
  transparent: #t
  final: #t)

;; Per-region 5-mode Structural KV-Hit Lattice decision.
(defstruct ics-region-hit-decision
  ((id              : :string)
   (mode            : :symbol)  ;; `'mode-prefix | `'mode-star-causal | `'mode-opt-in-splice
                                ;; | `'mode-commutative-reorder | `'mode-causal-diff-splice
                                ;; | `'mode-capsule-trace-jit | `'cold-prefill
   (hit-tokens      : :fixnum)
   (recompute-tokens : :fixnum)
   (mount-pos       : :fixnum)
   (origin-pos      : :fixnum)
   (zero-ulp-exact? : :boolean)
   (reason          : :symbol))
  transparent: #t
  final: #t)

;; Aggregate 5-mode plan across a linearized `Context-C4-IR` graph.
(defstruct ics-hit-plan
  ((verify-track       : :symbol)
   (anchor-digest      : :string)
   (root-digest        : :string)
   (decisions          : :list)
   (total-tokens       : :fixnum)
   (structural-hit-toks : :fixnum)
   (prefix-only-toks   : :fixnum)
   (recompute-tokens   : :fixnum)
   (max-star-pos       : :fixnum)
   (mode-counts        : :list))
  transparent: #t
  final: #t)

;; Associative GDN affine state-transition monoid `Phi(S) = S * M + B` (F3 closure).
;; Represented as exact `d x d` row-major transition matrix `m-f32` and `d`-vector `b-f32`.
(defstruct ics-gdn-affine-monoid
  ((dim   : :fixnum)
   (m-f32 : :f32vector)  ;; length `dim * dim`
   (b-f32 : :f32vector)) ;; length `dim`
  transparent: #t
  final: #t)

;; One node in the Hybrid Frequency-Split 3-Level Pyramidal Super-Block Index
;; (`Super32 -> Super1024 -> Super32768`, Theorem ICS-1 & ICS-6).
(defstruct ics-pyramid-node
  ((level       : :fixnum)     ;; `0` = leaf (32), `1` = mid (1024), `2` = top (32768)
   (block-idx   : :fixnum)
   (tok-start   : :fixnum)
   (tok-end     : :fixnum)     ;; exclusive
   (fast-rad    : :f32vector)  ;; length `n-fast-pairs`: max 2D radial norm per fast RoPE pair
   (fast-min    : :f32vector)  ;; length `2 * n-fast-pairs`: coordinatewise exact min (for `min(rad, box)`)
   (fast-max    : :f32vector)  ;; length `2 * n-fast-pairs`: coordinatewise exact max (for `min(rad, box)`)
   (slow-min    : :f32vector)  ;; length `n-slow-dims`: coordinatewise exact min
   (slow-max    : :f32vector)  ;; length `n-slow-dims`: coordinatewise exact max
   (slow-mu     : :f32vector)  ;; length `n-slow-dims`: hierarchical centroid
   (slow-rho    : :flonum))    ;; hierarchical Euclidean ball radius around `slow-mu`
  transparent: #t
  final: #t)

;; Complete 3-level Hybrid Frequency-Split Pyramidal Index.
(defstruct ics-pyramid-index
  ((n-toks           : :fixnum)
   (head-dim         : :fixnum)
   (rotary-dim       : :fixnum)
   (rope-theta       : :flonum)
   (leaf-stride      : :fixnum)
   (mid-fanout       : :fixnum)
   (top-fanout       : :fixnum)
   (fast-pair-indices : :u32vector) ;; RoPE pair indices `p` (`dims 2p, 2p+1`) using 2D radial norm
   (slow-dim-indices  : :u32vector) ;; slow RoPE + NoPE dims using `Box ∩ CentroidBall`
   (level-zero       : :vector)     ;; vector of `ics-pyramid-node`
   (level-one        : :vector)
   (level-two        : :vector))
  transparent: #t
  final: #t)

(defstruct ics-pyramid-query-result
  ((surviving-leaves   : :list)   ;; sorted list of surviving leaf `block-idx`
   (evals-level-two    : :fixnum)
   (evals-level-one    : :fixnum)
   (evals-level-zero   : :fixnum)
   (total-evals        : :fixnum)
   (flat-leaf-count    : :fixnum)
   (pruned-leaf-count  : :fixnum)
   (box-only-survivors : :fixnum)
   (cutoff-threshold   : :flonum))
  transparent: #t
  final: #t)

(defstruct ics-residency-tier-plan
  ((tier-one-bytes     : :integer)
   (naive-flat-bytes   : :integer)
   (compression-ratio  : :flonum)
   (within-budget?     : :boolean)
   (tier-one-ids       : :list)
   (tier-two-ids       : :list)
   (tier-three-ids     : :list))
  transparent: #t
  final: #t)

;; Proof-carrying distributed partial Softmax tile (F5 closure).
(defstruct ics-shard-partial-tile
  ((c4-order-idx : :fixnum)
   (root-digest  : :string)
   (epoch        : :fixnum)
   (max-logit    : :flonum)
   (sum-exp      : :flonum)
   (out-f32      : :f32vector))
  transparent: #t
  final: #t)

(defstruct ics-distributed-reduce-result
  ((admitted-count  : :fixnum)
   (rejected-count  : :fixnum)
   (canonical-order : :list)
   (max-logit       : :flonum)
   (sum-exp         : :flonum)
   (out-f32         : :f32vector))
  transparent: #t
  final: #t)

;; Wait-free CAS-COW immutable snapshot published by `ContextDecodeResonanceBus`.
(defstruct ics-resonance-snapshot
  ((epoch          : :fixnum)
   (anchor-digest  : :string)
   (verify-track   : :symbol)
   (region-tiers   :~ hash-table?) ;; immutable copy on publish: `region-id -> tier symbol`
   (promotions     : :fixnum)
   (folds          : :fixnum)
   (deadband-holds : :fixnum)
   (maxwell-blocks : :fixnum))
  transparent: #t
  final: #t)

(defstruct ics-resonance-decision
  ((region-id  : :string)
   (prev-tier  : :symbol)
   (next-tier  : :symbol)
   (action     : :symbol) ;; `'promote | `'fold | `'deadband-hold | `'maxwell-blocked
   (epoch      : :fixnum))
  transparent: #t
  final: #t)

(def InferenceContextFeatureContract
  (make-feature-scope-contract
    'residency/inference-context-feature
    'inference-context
    'inference-context-system
    'c4-algebraic-five-mode-structural-kv-hit-and-pyramidal-residency
    required-export-slot: 'system))
