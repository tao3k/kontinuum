;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True POO Prototype Hierarchy & Incremental Inheritance for `runtime/emmu-kv/`
;;; (`runtime/emmu-kv/objects.ss`).
;;;
;;; Uses the 3-in-1 unified `json-proto` decoder (`./emmu-kv-policy.json`) +
;;; POO prototype method inheritance (`.make-state`, `.stage!`, `.commit!`,
;;; `.verify-on-actuator!`, `.self-draft-on-actuator!`) so child policies
;;; (`EmmuKvLinearChain.`, `EmmuKvBranchingTree.`, `EmmuKvCausalGovernedTree.`)
;;; override ONLY delta slots with ZERO duplicated control-plane logic!

(import (only-in :clan/poo/object .def .@ .call .+)
        (only-in :clan/poo/type define-type Record String Bool validate)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/contract
        :tao3k/kontinuum/runtime/emmu-kv/tree)

(export
  +emmu-kv-max-nodes+
  +emmu-kv-expert-words+
  +emmu-kv-plan-bytes+
  (struct-out emmu-kv-tree-state)
  (struct-out emmu-kv-commit-result)
  HardwareActuatorBoundaryContract
  ActuatorBoundaryPolicy.
  actuator-boundary-override
  audit-c-scheme-boundary
  assert-c-scheme-boundary!
  EmmuKvPolicyContract
  EmmuKvTreeProto.
  EmmuKvLinearChain.
  EmmuKvBranchingTree.
  EmmuKvCausalGovernedTree.
  ;; Dual-Track Temporal Causality EMMU-KV Policy Prototypes (Star-Root vs GDN/SWA Trajectory)
  EmmuTrackPolicyContract
  EmmuTrackPolicyBase.
  EmmuStarRootDecisionPolicy.
  EmmuGdnTrajectoryPolicy.
  EmmuSwaTrajectoryPolicy.
  emmu-kv-policy-override
  make-emmu-kv-tree
  emmu-kv-tree-reset!
  emmu-kv-tree-set-causal-experts!
  emmu-kv-pack-plan-u8!
  emmu-kv-stage-tree!
  emmu-kv-commit-greedy-path!
  emmu-kv-verify-tree-on-actuator!
  emmu-kv-self-draft-on-actuator!)

(define-type EmmuKvPolicyContract
  (Record
   name:                  [String]
   max-nodes:             [Integer]
   default-max-seq:       [Integer]
   force-linear-chain:    [Bool]
   enable-ascent-cert:    [Bool]
   enable-causal-experts: [Bool]
   default-expert-budget: [Integer]
   self-draft-topk:       [Integer]))

(def EmmuKvPolicyJson
  (json-proto EmmuKvPolicyContract "./emmu-kv-policy.json"))

;; Base POO prototype: owns ALL EMMU-KV tree methods driven by `self`'s inherited slots!
(.def (EmmuKvTreeProto. self [EmmuKvPolicyJson])
  .make-state:
   (lambda ((max-seq #f))
     (validate EmmuKvPolicyContract self)
     (make-emmu-kv-tree (or max-seq (.@ self default-max-seq))))

  .stage!:
   (lambda (st spine-len toks-s32 parents-s32 n (ascent-masks-u64 #f))
     (let ((use-masks (and (.@ self enable-ascent-cert) ascent-masks-u64))
           (linear?   (.@ self force-linear-chain))
           (cap-n     (min n (.@ self max-nodes))))
       (emmu-kv-stage-tree! st spine-len toks-s32 parents-s32 cap-n use-masks linear?)))

  .commit!:
   (lambda (st preds-s32 out-acc-s32)
     (emmu-kv-commit-greedy-path! st preds-s32 out-acc-s32))

  .verify-on-actuator!:
   (lambda (st toks-s32 parents-s32 ascent-masks-u64 n akb temp seed out-acc-s32 meta4
               fwd-fn cmp-fn spos-fn pos-fn hrec-fn rsnp-fn rrst-fn rrpl-fn step-fn
               (prefer-snap? #t))
     (let* ((eff-akb (if (and (= akb 0)
                              (.@ self enable-causal-experts)
                              (> (.@ self default-expert-budget) 0))
                       (arithmetic-shift (bitwise-and (.@ self default-expert-budget) #xFF) 8)
                       akb))
            (use-masks (and (.@ self enable-ascent-cert) ascent-masks-u64))
            (cap-n     (min n (.@ self max-nodes)))
            (eff-hrec  (if (.@ self force-linear-chain) (lambda () #t) hrec-fn)))
       (emmu-kv-verify-tree-on-actuator!
         st toks-s32 parents-s32 use-masks cap-n eff-akb temp seed out-acc-s32 meta4
         fwd-fn cmp-fn spos-fn pos-fn eff-hrec rsnp-fn rrst-fn rrpl-fn step-fn prefer-snap?)))

  .self-draft-on-actuator!:
   (lambda (st start-tok draft-n draft-topk eos-tok
               fwd-fn spos-fn pos-fn mseq-fn hrec-fn rsnp-fn rrst-fn)
     (let ((tk (if (and draft-topk (> draft-topk 0)) draft-topk (.@ self self-draft-topk))))
       (emmu-kv-self-draft-on-actuator!
         st start-tok draft-n tk eos-tok
         fwd-fn spos-fn pos-fn mseq-fn hrec-fn rsnp-fn rrst-fn))))

;; True incremental child prototypes — override ONLY delta slots, inherit ALL methods!
(.def (EmmuKvLinearChain. @ [EmmuKvTreeProto.])
  name: "emmu-kv-linear-chain"
  force-linear-chain: #t)

(.def (EmmuKvBranchingTree. @ [EmmuKvTreeProto.])
  name: "emmu-kv-branching-tree"
  force-linear-chain: #f)

(.def (EmmuKvCausalGovernedTree. @ [EmmuKvBranchingTree.])
  name: "emmu-kv-causal-governed-tree"
  enable-causal-experts: #t
  default-expert-budget: 16)

(def (emmu-kv-policy-override (base-proto : :t) (json-str : :string))
  (.+ base-proto (json-proto-text EmmuKvPolicyContract json-str)))

;; ============================================================================
;; Dual-Track Temporal Causality EMMU-KV Policy Prototypes
;; ============================================================================
;; Separates Decision-Head Markov Cross-Section (`EmmuStarRootDecisionPolicy.`,
;; pinned `Slot_0` star-root, zero chitchat accumulation, bounded micro-window)
;; from Generative Trajectory Continuity (`EmmuGdnTrajectoryPolicy.` for Qwen/OpenJEV
;; with `Supersede-Mass` GDN flush vs `EmmuSwaTrajectoryPolicy.` for Gemma-4 with
;; SWA frontier axiom relay + `Supersede-Mass` rebase).

(define-type EmmuTrackPolicyContract
  (Record
   track-name:              [String]
   topology:                [String]   ;; "star-root" | "gdn-trajectory" | "swa-trajectory"
   accumulate-history?:     [Bool]
   pin-star-root?:          [Bool]
   max-micro-window-tokens: [Integer]
   milestone-k-max:         [Integer]
   supersede-mass-rebase:   [Integer]
   swa-frontier-relay-pct:  [Integer]))

(.def EmmuTrackPolicyBase.
  track-name:              "emmu-track-base"
  topology:                "gdn-trajectory"
  accumulate-history?:     #t
  pin-star-root?:          #f
  max-micro-window-tokens: 256
  milestone-k-max:         8
  supersede-mass-rebase:   2
  swa-frontier-relay-pct:  0)

;; Track 1 (Decision Model — e.g. OpenJEV-4B Decision Head):
;; Pinned Star-Root in `PinProtectedLruPolicy.`, bounded micro-window (<= 256 tok),
;; zero multi-turn chitchat accumulation!
(.def (EmmuStarRootDecisionPolicy. @ [EmmuTrackPolicyBase.])
  track-name:              "emmu-star-root-decision"
  topology:                "star-root"
  accumulate-history?:     #f
  pin-star-root?:          #t
  max-micro-window-tokens: 256
  milestone-k-max:         1
  supersede-mass-rebase:   1)

;; Track 2A (Hybrid GDN+GQA Generative Models — e.g. Qwen / OpenJEV):
;; Monotonic prefix reuse within epoch + `Supersede-Mass >= 2` immediate GDN flush!
(.def (EmmuGdnTrajectoryPolicy. @ [EmmuTrackPolicyBase.])
  track-name:              "emmu-gdn-trajectory"
  topology:                "gdn-trajectory"
  accumulate-history?:     #t
  pin-star-root?:          #f
  milestone-k-max:         8
  supersede-mass-rebase:   2)

;; Track 2B (Sliding-Window SWA+Global GQA Generative Models — e.g. Gemma-4):
;; SWA frontier ACTIVE-ledger relay at 70% window + `Supersede-Mass >= 2` rebase!
(.def (EmmuSwaTrajectoryPolicy. @ [EmmuTrackPolicyBase.])
  track-name:              "emmu-swa-trajectory"
  topology:                "swa-trajectory"
  accumulate-history?:     #t
  pin-star-root?:          #f
  milestone-k-max:         8
  supersede-mass-rebase:   2
  swa-frontier-relay-pct:  70)
