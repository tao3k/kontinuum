;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/types
;;; Feature:   `(inference-context +silicon-pyramidal-bridge)` RFC-0006 Metal 3 Pyramidal Bridge
;;;            Contracts, Typed Structs & Yuanxu Feature Scope Contract.
;;;
;;; Strictly ZERO `server/` imports, ZERO C/FFI imports, ZERO raw mutexes,
;;; ZERO SpinLocks, ZERO hardcoded model constants.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  +ics-track-strict-zero-ulp+
  +ics-track-measure-conserving-splice+
  +ics-routing-flat-strict-zero-ulp+
  +ics-routing-star-causal-routed-top-m+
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
  ;; F6-F12 Scale-Free Runtime Structs
  (struct-out ics-byte-span)
  (struct-out ics-parser-plugin)
  (struct-out ics-bpe-seam-cert)
  (struct-out ics-thermodynamic-route-result)
  (struct-out ics-mvcc-snapshot)
  (struct-out ics-qsbr-slab-entry)
  (struct-out ics-ascent-edge-verdict)
  (struct-out ics-kv-numerical-witness)
  (struct-out ics-org-gql-node)
  (struct-out ics-org-gql-edge)
  (struct-out ics-dual-jump-result)
  (struct-out ics-zero-llm-index-report)
  (struct-out ics-hot-trigger-proposal)
  (struct-out ics-hot-trigger-verdict)
  InferenceContextFeatureContract)

(def +ics-track-strict-zero-ulp+           'strict-bit-zero-ulp)
(def +ics-track-measure-conserving-splice+ 'measure-conserving-splice)
(def +ics-routing-flat-strict-zero-ulp+    'flat-strict-zero-ulp)
(def +ics-routing-star-causal-routed-top-m+ 'star-causal-routed-top-m)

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
   (slow-mu      : :f32vector)  ;; length `n-slow-dims`: hierarchical centroid
   (slow-rho     : :flonum)     ;; monolithic hierarchical Euclidean ball radius around `slow-mu`
   (slow-sub-rho : :f32vector)) ;; length `G`: per-subspace hierarchical radii (`Theorem 4`)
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
   (slow-dim-indices  : :u32vector) ;; slow RoPE + NoPE dims using 3-way `Box ∩ Ball ∩ Subspace`
   (subspace-offsets  : :u32vector) ;; length `G + 1` monotonic partition offsets into `slow-dim-indices`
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

;; ============================================================================
;; F6-F12 Scale-Free OrgContext x ISO GQL x ASCENT x R1/AST Trigger Structs
;; ============================================================================

;; Contiguous lossless byte-span emitted by any dynamically attached `:gerbil-parser` plugin.
(defstruct ics-byte-span
  ((span-id   : :string)
   (kind      : :symbol)   ;; plugin-defined structural kind (zero hardcoded whitelist)
   (byte-start : :fixnum)
   (byte-end   : :fixnum)  ;; exclusive
   (coref-min  : :fixnum)  ;; inclusive start of local co-reference block (`-1` if none)
   (coref-max  : :fixnum)) ;; inclusive end of local co-reference block (`-1` if none)
  transparent: #t
  final: #t)

;; Dynamic POO/CLOS-MOP structural parser plugin descriptor (F8, zero hardcoded format list).
(defstruct ics-parser-plugin
  ((name          : :symbol)
   (grammar-kind  : :symbol)
   (split-fn      : :procedure) ;; `(source-bytes-or-str) -> list of ics-byte-span`
   (hard-delim-fn : :procedure)) ;; `(left-text right-text) -> boolean`
  transparent: #t
  final: #t)

;; BPE seam merge-freedom certification receipt (Theorem ICS-11c).
(defstruct ics-bpe-seam-cert
  ((left-id          : :string)
   (right-id         : :string)
   (hard-delimiter?  : :boolean)
   (merge-free?      : :boolean)
   (certified?       : :boolean)
   (expected-toks    : :fixnum)
   (actual-concat    : :fixnum))
  transparent: #t
  final: #t)

;; F6 Two-Stage Thermodynamic Anti-Dilution Routing Result (Theorems ICS-9a/9b).
(defstruct ics-thermodynamic-route-result
  ((routing-track      : :symbol)
   (admitted?          : :boolean)
   (total-regions      : :fixnum)
   (selected-ids       : :list)
   (dropped-ids        : :list)
   (dropped-mass       : :flonum)
   (quarter-ulp-floor  : :flonum)
   (flat-peak-share    : :flonum)
   (routed-peak-share  : :flonum)
   (concentration-gain : :flonum)
   (reason             : :symbol))
  transparent: #t
  final: #t)

;; F7 Multi-Agent Copy-on-Write MVCC Snapshot (Theorem ICS-10c).
(defstruct ics-mvcc-snapshot
  ((epoch          : :fixnum)
   (anchor-digest  : :string)
   (stratum-one    :~ hash-table?) ;; immutable COW copy per commit: `atom-id -> content-digest`
   (agent-id       : :string))
  transparent: #t
  final: #t)

;; F7 Epoch/QSBR Retired EMUU-KV Slab Record (Theorem ICS-10d).
(defstruct ics-qsbr-slab-entry
  ((slab-id      : :string)
   (retire-epoch : :fixnum)
   (byte-size    : :fixnum))
  transparent: #t
  final: #t)

;; F8 Epoch-Fenced SCC=0 ASCENT Relation Admission Verdict (Theorem ICS-11b).
(defstruct ics-ascent-edge-verdict
  ((src-id      : :string)
   (dst-id      : :string)
   (fact-epoch  : :fixnum)
   (admitted?   : :boolean)
   (reason      : :symbol))
  transparent: #t
  final: #t)

;; F10 Six-Guard Numerical EMUU-KV Witness (Theorem ICS-14a).
(defstruct ics-kv-numerical-witness
  ((gql-text-matched?   : :boolean)
   (same-model-weights? : :boolean)
   (same-context-cut?   : :boolean)
   (same-c4-origin?     : :boolean)
   (bpe-seam-certified? : :boolean)
   (discourse-intact?   : :boolean))
  transparent: #t
  final: #t)

;; Scale-free lossless OrgContext node (zero hardcoded 1M/3M window cap, Theorem ICS-12a).
(defstruct ics-org-gql-node
  ((id             : :string)
   (stratum        : :fixnum)
   (c4-rank        : :fixnum)
   (raw-text       : :string)
   (content-digest : :string)
   (token-len      : :fixnum)
   (kv-bytes       : :fixnum)
   (coref-spans    : :list)  ;; list of `(ant . pro)` pairs inside this discourse block
   (witness        : ics-kv-numerical-witness))
  transparent: #t
  final: #t)

;; Typed ISO GQL directed edge inside OrgContext (`RESONATED_WITH`, `DEPENDS_ON`, etc.).
(defstruct ics-org-gql-edge
  ((src-id     : :string)
   (dst-id     : :string)
   (label      : :symbol)
   (fact-epoch : :fixnum)
   (provenance : :symbol)) ;; `'symbolic-gql | `'ascent-derived | `'resonated-writeback | `'hot-r1-trigger
  transparent: #t
  final: #t)

;; F9 Dual-Channel Graph Jump Result (`ISO GQL + ASCENT` U `Pyramidal` wake-up).
(defstruct ics-dual-jump-result
  ((symbolic-ids       : :list)
   (pyramidal-ids      : :list)
   (union-ids          : :list)
   (mounted-zero-ulp   : :list)
   (rejected-witness   : :list)
   (writeback-admitted : :fixnum)
   (writeback-rejected : :fixnum)
   (active-kv-bytes    : :integer)
   (durable-bytes      : :integer))
  transparent: #t
  final: #t)

;; F11 Zero-LLM Maxwell-Bounded Incremental Indexing Report (Theorems ICS-15a/15b).
(defstruct ics-zero-llm-index-report
  ((extra-llm-calls : :fixnum)
   (dirty-nodes     : :fixnum)
   (total-nodes     : :fixnum)
   (obs-cost        : :fixnum)
   (saved-work      : :fixnum)
   (base-work       : :fixnum)
   (net-work        : :fixnum)
   (maxwell-ok?     : :boolean))
  transparent: #t
  final: #t)

;; F12 Entropy-Gated Hot-Turn R1-Hard/AST Trigger Proposal & Endorsement Verdict.
(defstruct ics-hot-trigger-proposal
  ((proposer-id           : :string)
   (endorser-id           : :string)
   (repair-choices        : :fixnum) ;; `0` = valid R1-Hard, `1` = unique minimal AST repair, `>= 2` = reject
   (src-id                : :string)
   (dst-id                : :string)
   (edge-label            : :symbol)
   (ascent-consistent?    : :boolean)
   (side-channel-isolated? : :boolean)
   (semantic-cost         : :fixnum)
   (saved-work            : :fixnum))
  transparent: #t
  final: #t)

(defstruct ics-hot-trigger-verdict
  ((endorsed? : :boolean)
   (reason    : :symbol)
   (src-id    : :string)
   (dst-id    : :string)
   (label     : :symbol))
  transparent: #t
  final: #t)

(def InferenceContextFeatureContract
  (make-feature-scope-contract
    'inference-context/silicon-pyramidal-bridge-feature
    'silicon-pyramidal-bridge
    'silicon-pyramidal-bridge
    'c4-algebraic-five-mode-structural-kv-hit-and-pyramidal-residency
    required-export-slot: 'system))
