;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/types
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Sealed `:clan/poo` policy prototype hierarchy, feature scope contract, and
;;; typed immutable result records for zero-seed multi-root search, lazy
;;; copy-on-repulsion checkpointing, compaction PSO pre-warm, and depth-2
;;; speculative tree expansion (`4x2 = 8/8` Hybrid-GDN / `8x2 = 16/16` attn).

(import (only-in :clan/poo/object .def .@ .slot? object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 make-feature-scope-contract))

(export
  MconeSearchPolicyBase.
  MconeZeroSeedPolicy.
  MconeSpeculativeDepth2Policy.
  MconeFeatureContract
  (struct-out mcone-depth2-eval-outcome)
  (struct-out mcone-spec-search-outcome)
  mcone-policy-slot-cap
  mcone-policy-valid?
  mcone-types-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. `:clan/poo` M-Cone Search Policy Prototype Hierarchy
;; ============================================================================

(.def (MconeSearchPolicyBase. self [])
  policy-id:            'mcone-search-base
  rounds:               2
  max-repulsions:       2
  steer-layer:          16
  repulsion-alpha:      1.5
  gamma:                0.5
  rep-penalty:          1.5
  warm-row-idx:         0
  allow-warm-entry?:    #t
  lazy-checkpoint?:     #t
  prewarm-compaction?:  #t
  gdn-slot-cap:         8
  attn-slot-cap:        16
  cert-mask:            #xFF
  genesis-digest:       "mcone-spec-multi-root-genesis-v1")

(.def (MconeZeroSeedPolicy. self [MconeSearchPolicyBase.])
  policy-id:            'mcone-zero-seed
  beam-width:           8
  lazy-checkpoint?:     #f
  prewarm-compaction?:  #f
  genesis-digest:       "mcone-zero-seed-genesis-v1")

(.def (MconeSpeculativeDepth2Policy. self [MconeSearchPolicyBase.])
  policy-id:            'mcone-speculative-depth2
  root-width:           4
  lazy-checkpoint?:     #t
  prewarm-compaction?:  #t)

;; ============================================================================
;; 2. Typed Immutable Result Structures
;; ============================================================================

(defstruct mcone-depth2-eval-outcome
  ((rc               : :fixnum)
   (root-count       : :fixnum)
   (wave-nodes       : :fixnum)
   (cross-bits       : :fixnum)
   (win-index        : :fixnum)
   (spec-hit?        : :boolean)
   (committed-len    : :fixnum)
   (promoted-tokens  : :list)
   (next-token       : :fixnum)
   (frontier-tokens  : :list)
   (frontier-values  : :list)
   (frontier-margin  : :flonum)
   (needs-compact?   : :boolean)
   (eval-ms          : :flonum)
   (promote-ms       : :flonum)
   (pre-pos          : :fixnum)
   (post-pos         : :fixnum))
  final: #t)

(defstruct mcone-spec-search-outcome
  ((rc                     : :fixnum)
   (rounds-executed        : :fixnum)
   (certified-rounds       : :fixnum)
   (warm-entry?            : :boolean)
   (lazy-checkpoint?       : :boolean)
   (prewarmed-pso-count    : :fixnum)
   (healthy-inter-blits    : :fixnum)
   (total-seed-waves       : :fixnum)
   (forwarded-seed-waves   : :fixnum)
   (spec-hits              : :fixnum)
   (spec-misses            : :fixnum)
   (start-pos              : :fixnum)
   (final-pos              : :fixnum)
   (total-committed-tokens : :fixnum)
   (committed-tokens       : :list)
   (last-next-token        : :fixnum)
   (repulsions-used        : :fixnum)
   (added-prompt-tokens    : :fixnum)
   (rolled-back?           : :boolean)
   (digest-chain           : :list)
   (round-telemetry        : :list)
   (total-ms               : :flonum))
  final: #t)

;; ============================================================================
;; 3. Yuanxu Feature Scope Contract & Validation
;; ============================================================================

(def MconeFeatureContract
  (make-feature-scope-contract
    'mtl-graph/mcone-feature
    'mcone
    'mcone
    'mcone-speculative-multi-root-search
    required-export-slot: 'policy))

(def (mcone-policy-slot-cap (policy :~ object?) (is-recurrent? : :boolean)) => :fixnum
  (:- (if is-recurrent? (.@ policy gdn-slot-cap) (.@ policy attn-slot-cap)) :fixnum))

(def (mcone-policy-valid? (policy :~ object?)) => :boolean
  (and (object? policy)
       (.slot? policy 'policy-id)
       (.slot? policy 'rounds)
       (.slot? policy 'gdn-slot-cap)
       (.slot? policy 'attn-slot-cap)
       (.slot? policy 'cert-mask)
       (fx>= (:- (.@ policy rounds) :fixnum) 1)
       (fx<= (:- (.@ policy max-repulsions) :fixnum) 2)
       (fx=  (:- (.@ policy gdn-slot-cap) :fixnum) 8)
       (fx=  (:- (.@ policy attn-slot-cap) :fixnum) 16)))

(for-each force-object
          (list MconeSearchPolicyBase.
                MconeZeroSeedPolicy.
                MconeSpeculativeDepth2Policy.))

(def (mcone-types-sealed?) => :boolean
  (and (mcone-policy-valid? MconeSearchPolicyBase.)
       (mcone-policy-valid? MconeZeroSeedPolicy.)
       (mcone-policy-valid? MconeSpeculativeDepth2Policy.)))
