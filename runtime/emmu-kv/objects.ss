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

(import (only-in :clan/poo/object .def .o .@ .call .+)
        (only-in :clan/poo/type define-type Record String Bool validate)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/substrate-bridge/substrate-bridge
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/contract
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor)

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
  ;; DELC-GraphKV Epistemic MMU Policy Prototypes (`REQ-DELC-1..6`)
  DelcGraphKvPolicyContract
  DelcGraphKvBase.
  DelcSplitMerkleHybridPolicy.
  DelcSymbolicEscapePolicy.
  DelcSuperpositionJtmsPolicy.
  emmu-kv-policy-override
  make-emmu-kv-tree
  emmu-kv-tree-reset!
  emmu-kv-tree-set-causal-experts!
  emmu-kv-pack-plan-u8!
  emmu-kv-stage-tree!
  emmu-kv-commit-greedy-path!
  emmu-kv-verify-tree-on-actuator!
  emmu-kv-self-draft-on-actuator!
  tier-cow-parent
  tier-fast-elided
  tier-fast-q4
  tier-mid-q8
  tier-slow-fp16
  substrate-has-emmu-super32-attn?
  substrate-has-emmu-strat-gdn-wy?
  substrate-has-emmu-batched-super32?
  substrate-has-emmu-neon-strat-codec?
  substrate-has-emmu-fused-pipeline?
  substrate-has-emmu-fp16-kv-2d?
  substrate-has-emmu-int8-i8mm-kv?
  substrate-has-emmu-mixed-kv-1024x?
  substrate-has-emmu-tier-migrate-overlap?
  substrate-has-emmu-merkle-hybrid?
  substrate-has-emmu-spec-tree-i8mm-gdn?
  substrate-has-emmu-metal-async-ffn?
  EmmuKvBaseScope.)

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
               (prefer-snap? #t) (rrst-rpl-fn #f) (has-ple? #f) (inline-snap? #f))
     (let* ((eff-akb (if (and (= akb 0)
                              (.@ self enable-causal-experts)
                              (> (.@ self default-expert-budget) 0))
                       (arithmetic-shift (bitwise-and (.@ self default-expert-budget) #xFF) 8)
                       akb))
            (use-masks (and (.@ self enable-ascent-cert) ascent-masks-u64))
            (cap-n     (min n (.@ self max-nodes)))
            (force-l?  (and (.@ self force-linear-chain) #t)))
       (emmu-kv-verify-tree-on-actuator!
         st toks-s32 parents-s32 use-masks cap-n eff-akb temp seed out-acc-s32 meta4
         fwd-fn cmp-fn spos-fn pos-fn hrec-fn rsnp-fn rrst-fn rrpl-fn step-fn
         prefer-snap? force-l? rrst-rpl-fn has-ple? inline-snap?)))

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
;; DELC-GraphKV Epistemic MMU Policy Prototypes (`REQ-DELC-1..6`)
;; ============================================================================
;; Permanently abolishes 1D passive token-prefix caching (vLLM/SGLang Radix) in
;; favor of Split-Merkle `H_spine`/`H_dirty` graph addressing, Ascent Datalog
;; `dead_override`/`pic_eligible` surgical DRed, Four-Phase Thermodynamic
;; Condensation (`Plasma -> Liquid -> Crystalline -> Phase-4 Symbolic Escape`
;; at 0 GPU FLOPs), 128-bit `ghost-sig` resonance recall, and Verification-Work
;; shadow pricing.

(define-type DelcGraphKvPolicyContract
  (Record
   policy-name:             [String]
   uses-1d-radix-prefix?:   [Bool]
   split-merkle-h-spine?:   [Bool]
   ascent-graph-dred?:      [Bool]
   symbolic-escape-phase4?: [Bool]
   ghost-scan-max-hamming:  [Integer]
   ast-bridge-cap-pct:      [Integer]
   drift-tau-safe-bp:       [Integer]
   nsr-target-pct:          [Integer]
   milestone-k-max:         [Integer]
   supersede-mass-rebase:   [Integer]
   swa-frontier-relay-pct:  [Integer]))

(.def DelcGraphKvBase.
  policy-name:             "delc-graph-kv-base"
  uses-1d-radix-prefix?:   #f
  split-merkle-h-spine?:   #t
  ascent-graph-dred?:      #t
  symbolic-escape-phase4?: #t
  ghost-scan-max-hamming:  52
  ast-bridge-cap-pct:      8
  drift-tau-safe-bp:       500
  nsr-target-pct:          85
  milestone-k-max:         8
  supersede-mass-rebase:   2
  swa-frontier-relay-pct:  0)

;; Pillar 1+2: Split-Merkle Hybrid GDN+GQA Graph Policy (`REQ-DELC-1`, `REQ-DELC-2`)
(.def (DelcSplitMerkleHybridPolicy. @ [DelcGraphKvBase.])
  policy-name:             "delc-split-merkle-hybrid"
  uses-1d-radix-prefix?:   #f
  ast-bridge-cap-pct:      8)

;; Pillar 4+5: Aggressive Phase-4 Symbolic Escape & Post-Bandwidth NSR Policy (`REQ-DELC-4`, `REQ-DELC-5`)
(.def (DelcSymbolicEscapePolicy. @ [DelcGraphKvBase.])
  policy-name:             "delc-symbolic-escape-epistemic"
  uses-1d-radix-prefix?:   #f
  symbolic-escape-phase4?: #t
  ghost-scan-max-hamming:  56
  nsr-target-pct:          90)

;; Pillar 3: Ascent x Dusa 2-Bit Superposition & PosBool JTMS Policy (`REQ-DELC-3`)
(.def (DelcSuperpositionJtmsPolicy. @ [DelcGraphKvBase.])
  policy-name:             "delc-superposition-jtms"
  uses-1d-radix-prefix?:   #f
  drift-tau-safe-bp:       500)

(def tier-cow-parent  +emmu-tier-cow-parent+)
(def tier-fast-elided +emmu-tier-fast-elided+)
(def tier-fast-q4     +emmu-tier-fast-q4+)
(def tier-mid-q8      +emmu-tier-mid-q8+)
(def tier-slow-fp16   +emmu-tier-slow-fp16+)

(def EmmuKvBaseScope.
  (.o (audit-c-scheme-boundary := audit-c-scheme-boundary)
      (assert-c-scheme-boundary! := assert-c-scheme-boundary!)
      (make-emmu-kv-tree := make-emmu-kv-tree)
      (tier-cow-parent := tier-cow-parent)
      (tier-fast-elided := tier-fast-elided)
      (tier-fast-q4 := tier-fast-q4)
      (tier-mid-q8 := tier-mid-q8)
      (tier-slow-fp16 := tier-slow-fp16)
      (substrate-has-emmu-super32-attn? := substrate-has-emmu-super32-attn?)
      (substrate-has-emmu-strat-gdn-wy? := substrate-has-emmu-strat-gdn-wy?)
      (substrate-has-emmu-batched-super32? := substrate-has-emmu-batched-super32?)
      (substrate-has-emmu-neon-strat-codec? := substrate-has-emmu-neon-strat-codec?)
      (substrate-has-emmu-fused-pipeline? := substrate-has-emmu-fused-pipeline?)
      (substrate-has-emmu-fp16-kv-2d? := substrate-has-emmu-fp16-kv-2d?)
      (substrate-has-emmu-int8-i8mm-kv? := substrate-has-emmu-int8-i8mm-kv?)
      (substrate-has-emmu-mixed-kv-1024x? := substrate-has-emmu-mixed-kv-1024x?)
      (substrate-has-emmu-tier-migrate-overlap? := substrate-has-emmu-tier-migrate-overlap?)
      (substrate-has-emmu-merkle-hybrid? := substrate-has-emmu-merkle-hybrid?)
      (substrate-has-emmu-spec-tree-i8mm-gdn? := substrate-has-emmu-spec-tree-i8mm-gdn?)
      (substrate-has-emmu-metal-async-ffn? := substrate-has-emmu-metal-async-ffn?)))
