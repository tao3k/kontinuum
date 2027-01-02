;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/types
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Sealed `:clan/poo` policy prototype hierarchy, feature scope contract, and
;;; typed immutable result records for zero-seed multi-root search, lazy
;;; copy-on-repulsion checkpointing, compaction PSO pre-warm, entropy-adaptive
;;; variable-depth speculative trees (`<= 8` Hybrid-GDN / `<= 16` attn),
;;; hierarchical suffix draft prediction, and zero-allocation scratch workspaces.

(import (only-in :clan/poo/object .def .@ .slot? object? force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 make-feature-scope-contract))

(export
  MconeSearchPolicyBase.
  MconeZeroSeedPolicy.
  MconeSpeculativeDepth2Policy.
  MconeDraftPredictorPolicy.
  MconeCalibratorPolicy.
  MconeAdaptiveTreePolicy.
  MconeStreamPolicy.
  MconeNeuralSpinePolicy.
  MconeFeatureContract
  (struct-out mcone-depth2-eval-outcome)
  (struct-out mcone-spec-search-outcome)
  (struct-out mcone-adaptive-tree-plan)
  (struct-out mcone-scratch-workspace)
  mcone-policy-slot-cap
  mcone-policy-depth-cap
  mcone-policy-valid?
  mcone-types-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. `:clan/poo` M-Cone Search & Draft Predictor Policy Prototype Hierarchy
;; ============================================================================

(.def (MconeDraftPredictorPolicy. self [])
  policy-id:              'mcone-hierarchical-draft
  enable-4gram?:          #t
  enable-trigram?:        #t
  enable-all-node-learn?: #t
  enable-prompt-seed?:    #t
  max-chain-depth:        4)

(.def (MconeCalibratorPolicy. self [])
  policy-id:                'mcone-shannon-ewma-calibrator
  alpha-bps:                3000
  init-accept-bps:          4000
  high-accept-bps:          5000
  low-accept-bps:           2500
  low-deep-margin-thresh:   1.8
  high-deep-margin-thresh:  3.8
  low-fanout-margin-thresh: 0.6
  guard-max-depth:          3)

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
  use-fast-topk?:       #t
  gdn-slot-cap:           8
  attn-slot-cap:          16
  gdn-depth-cap:          4
  attn-depth-cap:         6
  neural-spine?:          #f
  gdn-neural-depth-cap:   7
  attn-neural-depth-cap:  12
  cert-mask:              #xFF
  genesis-digest:       "mcone-spec-multi-root-genesis-v1")

(.def (MconeZeroSeedPolicy. self [MconeSearchPolicyBase.])
  policy-id:            'mcone-zero-seed
  beam-width:           8
  lazy-checkpoint?:     #f
  prewarm-compaction?:  #f
  genesis-digest:       "mcone-zero-seed-genesis-v1")

(.def (MconeSpeculativeDepth2Policy. self [MconeSearchPolicyBase.])
  policy-id:                'mcone-speculative-depth2
  root-width:               4
  adaptive-tree?:           #f
  leading-spine?:           #f
  harvest-multi-row-topk?:  #f
  deep-margin-thresh:       2.5
  fanout-margin-thresh:     1.2
  max-spec-depth:           2
  lazy-checkpoint?:         #t
  prewarm-compaction?:      #t
  draft-policy:             MconeDraftPredictorPolicy.)

(.def (MconeAdaptiveTreePolicy. self [MconeSpeculativeDepth2Policy.])
  policy-id:                'mcone-adaptive-tree
  root-width:               4
  adaptive-tree?:           #t
  leading-spine?:           #t
  harvest-multi-row-topk?:  #t
  deep-margin-thresh:       2.5
  fanout-margin-thresh:     1.2
  max-spec-depth:           4
  use-fast-topk?:           #t
  draft-policy:             MconeDraftPredictorPolicy.
  calibrator-policy:        MconeCalibratorPolicy.)

(.def (MconeStreamPolicy. self [MconeAdaptiveTreePolicy.])
  policy-id:            'mcone-contiguous-stream
  contiguous-stream?:   #t
  history-window:       64
  calibrator-policy:    MconeCalibratorPolicy.)

(.def (MconeNeuralSpinePolicy. self [MconeStreamPolicy.])
  policy-id:              'mcone-neural-spine
  neural-spine?:          #t
  leading-spine?:         #t
  max-spec-depth:         7
  high-p1-bps:            7500
  mid-p1-bps:             5000
  high-margin-bps:        3000
  mid-margin-bps:         1500
  min-ewma-expand-bps:    3500
  enable-neural-forks?:     #t
  fork-min-p2-bps:          1200
  fork-min-parent-p1-bps:   4000
  max-neural-forks:         2
  adaptive-root-compress?:  #t
  fork-compress-margin-bps: 2500
  min-competing-roots:      2
  dflash-block-size:        8
  dflash-max-frspec-k:      8192)

;; ============================================================================
;; 2. Typed Result & Workspace Structures
;; ============================================================================

(defstruct mcone-adaptive-tree-plan
  ((st             : :t)
   (root-count     : :fixnum)
   (primary-depth  : :fixnum)
   (primary-fanout : :fixnum)
   (total-nodes    : :fixnum)
   (cross-bits     : :fixnum)
   (mode-tag       : :symbol)
   (root-tokens    : :list)
   (root-indices   : :list)
   (node-tokens    : :s32vector)
   (node-parents   : :s32vector))
  final: #t)

(defstruct mcone-scratch-workspace
  ((bv-buf          : :fixnum)
   (bi-buf          : :fixnum)
   (vbuf            : :fixnum)
   (vocab-size      : :fixnum)
   (prewarmed?      : :boolean)
   (prewarmed-count : :fixnum)
   (nb-cap          : :fixnum)
   (vals-buf        : :f32vector)
   (idxs-buf        : :u32vector)
   (bt-buf          : :s32vector)
   (bv-buf-k        : :f32vector)
   (cout-buf        : :s32vector)
   (vout-buf        : :f32vector)
   (st4-buf         : :u32vector)
   (rof-buf         : :s32vector)
   (sm-buf          : :u64vector)
   (tree-st         : :t)
   (op-scans        : :fixnum)
   (warm-reuses     : :fixnum))
  final: #t)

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

(def (mcone-policy-depth-cap (policy :~ object?) (is-recurrent? : :boolean)) => :fixnum
  (let ((ns? (and (.slot? policy 'neural-spine?) (.@ policy neural-spine?) #t)))
    (:- (if is-recurrent?
          (if (and ns? (.slot? policy 'gdn-neural-depth-cap))
            (.@ policy gdn-neural-depth-cap)
            (.@ policy gdn-depth-cap))
          (if (and ns? (.slot? policy 'attn-neural-depth-cap))
            (.@ policy attn-neural-depth-cap)
            (.@ policy attn-depth-cap)))
        :fixnum)))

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
       (fx=  (:- (.@ policy attn-slot-cap) :fixnum) 16)
       (fx<  (:- (.@ policy gdn-neural-depth-cap) :fixnum) 8)
       (fx<  (:- (.@ policy attn-neural-depth-cap) :fixnum) 16)))

(for-each force-object
          (list MconeDraftPredictorPolicy.
                MconeCalibratorPolicy.
                MconeSearchPolicyBase.
                MconeZeroSeedPolicy.
                MconeSpeculativeDepth2Policy.
                MconeAdaptiveTreePolicy.
                MconeStreamPolicy.
                MconeNeuralSpinePolicy.))

(def (mcone-types-sealed?) => :boolean
  (and (object? MconeDraftPredictorPolicy.)
       (object? MconeCalibratorPolicy.)
       (mcone-policy-valid? MconeSearchPolicyBase.)
       (mcone-policy-valid? MconeZeroSeedPolicy.)
       (mcone-policy-valid? MconeSpeculativeDepth2Policy.)
       (mcone-policy-valid? MconeAdaptiveTreePolicy.)
       (mcone-policy-valid? MconeStreamPolicy.)
       (mcone-policy-valid? MconeNeuralSpinePolicy.)))
