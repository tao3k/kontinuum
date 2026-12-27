;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/beyond-transformer/types
;;; Module:    Runtime.BeyondTransformer
;;;
;;; First-class independent top-level Runtime module for Beyond-Transformer
;;; epistemic execution (peer to `Runtime.EmmuKv`, `Runtime.Wavefront`,
;;; `Runtime.Continuation`, `Runtime.EpistemicCollapse`, `Runtime.Residency`):
;;;   1. Conformal Risk-Semiring `<think>` Convergence & Spin-Loop (`VCV = 0`) Folding (`WY-Fold`),
;;;   2. Compact `<= 2048 B` Condensed Lemma Capsules for `eMMU-KV` persistence,
;;;   3. Margin-Certified Adaptive Depth Exit (`REQ-MCDE-1..4`) admission contracts.
;;;
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO raw mutexes, ZERO `Any`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List String Symbol)
        (only-in :clan/poo/number Integer))

(export
  +bt-max-lemma-capsule-bytes+
  +bt-hard-budget-grace+
  +bt-spin-boundary-grace+
  (struct-out beyond-transformer-policy)
  (struct-out beyond-transformer-lemma-capsule)
  (struct-out beyond-transformer-session)
  (struct-out beyond-transformer-verdict)
  BeyondTransformerPolicyType
  BeyondTransformerLemmaCapsuleType
  BeyondTransformerSessionType
  BeyondTransformerVerdictType
  BeyondTransformerScopeType)

(declare (block) (standard-bindings) (extended-bindings))

(def +bt-max-lemma-capsule-bytes+ 2048)
(def +bt-hard-budget-grace+       128)
(def +bt-spin-boundary-grace+     2)

(defstruct beyond-transformer-policy
  ((mode                   : :symbol)   ;; 'exact-lossless | 'certified-fold
   (min-think-tokens       : :fixnum)
   (max-think-budget       : :fixnum)
   (spin-stall-threshold   : :fixnum)
   (calm-entropy-mbits     : :fixnum)
   (min-margin-milli       : :fixnum)
   (tau-cert-milli         : :fixnum)
   (depth-exit-enabled?    : :boolean)
   (json-strict-bypass?    : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/beyond-transformer#policy)

(defstruct beyond-transformer-lemma-capsule
  ((cut-pos          : :fixnum)
   (raw-think-tokens : :fixnum)
   (risk-milli       : :fixnum)
   (reason           : :symbol)   ;; 'spin-loop | 'budget-bound | 'conformal-converged
   (digest-u64       : :integer)
   (capsule-bytes    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/beyond-transformer#lemma-capsule)

(defstruct beyond-transformer-session
  ((policy               : beyond-transformer-policy)
   (json-constrained?    : :boolean)
   (in-think?            : :boolean)
   (think-tokens         : :fixnum)
   (waves-evaluated      : :fixnum)
   (consec-calm-waves    : :fixnum)
   (consec-spin-waves    : :fixnum)
   (last-entropy-mbits   : :fixnum)
   (last-margin-milli    : :fixnum)
   (last-risk-milli      : :fixnum)
   (folded-closed?       : :boolean)
   (last-fold-cut-pos    : :fixnum)
   (think-tokens-saved   : :fixnum)
   (depth-exits-cert     : :fixnum)
   (lemma-capsules       : :list)
   (pieces-observed      : :fixnum)
   (in-code-fence?       : :boolean)
   (backtick-run         : :fixnum)
   (at-clause-boundary?  : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/beyond-transformer#session)

(defstruct beyond-transformer-verdict
  ((action            : :symbol)   ;; 'continue | 'bypass | 'fold-close-think
   (reason            : :symbol)   ;; 'active | 'lossless-or-json | 'spin-loop | 'budget-bound | 'conformal-converged
   (should-close?     : :boolean)
   (risk-milli        : :fixnum)
   (folded-span-toks  : :fixnum)
   (lemma-opt         : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/beyond-transformer#verdict)

(define-type (BeyondTransformerPolicyType @ Type.)
  .element?: beyond-transformer-policy?)

(define-type (BeyondTransformerLemmaCapsuleType @ Type.)
  .element?: beyond-transformer-lemma-capsule?)

(define-type (BeyondTransformerSessionType @ Type.)
  .element?: beyond-transformer-session?)

(define-type (BeyondTransformerVerdictType @ Type.)
  .element?: beyond-transformer-verdict?)

(define-type (BeyondTransformerProcedureType @ Type.)
  .element?: procedure?)

(define-type BeyondTransformerScopeType
  (.cc (Record bt-think-fold-admissible?:
                 [(.cc Function.
                       inputs: [Bool Bool Bool Bool Bool
                                Integer Integer Integer
                                Integer Integer
                                Integer Integer Integer
                                Integer Integer Integer Integer]
                       outputs: [Bool])]
               bt-boundary-safe-think-fold-admissible?:
                 [(.cc Function.
                       inputs: [Bool Bool Bool Bool Bool
                                Bool Bool
                                Integer Integer Integer
                                Integer Integer
                                Integer Integer Integer
                                Integer Integer Integer Integer]
                       outputs: [Bool])]
               bt-lemma-capsule-bytes-bounded?:
                 [(.cc Function. inputs: [Integer] outputs: [Bool])]
               bt-depth-exit-admissible?:
                 [(.cc Function. inputs: [Bool Integer Integer Integer Integer] outputs: [Bool])]
               bt-mcde-moe-admissible?:
                 [(.cc Function. inputs: [Bool Bool Bool Integer Integer] outputs: [Bool])]
               bt-latent-loop-step-verdict:
                 [(.cc Function.
                       inputs: [Bool Integer Integer Integer Integer
                                Integer Integer Integer Integer
                                Integer Integer Integer]
                       outputs: [Symbol])]
               bt-dflash-tri-epoch-handoff:
                 [(.cc Function. inputs: [List Integer] outputs: [List])]
               bt-minimax-cold-expert-offload?:
                 [(.cc Function.
                       inputs: [Integer Integer Integer Integer Integer Integer]
                       outputs: [Bool])]
               create-beyond-transformer-session:
                 [(.cc Function. inputs: [] optional: [Bool Bool] outputs: [BeyondTransformerSessionType])]
               beyond-transformer-observe-piece!:
                 [(.cc Function.
                       inputs: [BeyondTransformerSessionType String]
                       outputs: [Bool])]
               beyond-transformer-session-boundary-safe?:
                 [(.cc Function.
                       inputs: [BeyondTransformerSessionType]
                       outputs: [Bool])]
               beyond-transformer-observe-wave!:
                 [(.cc Function.
                       inputs: [BeyondTransformerSessionType Integer Bool Bool Bool
                                Integer Integer Integer Integer]
                       outputs: [BeyondTransformerVerdictType])]
               beyond-transformer-certify-depth-exit!:
                 [(.cc Function.
                       inputs: [BeyondTransformerSessionType Integer Integer Integer Integer]
                       outputs: [Bool])]
               beyond-transformer-evaluate-mcde-moe!:
                 [(.cc Function.
                       inputs: [BeyondTransformerSessionType Integer Integer]
                       outputs: [Bool])]
               beyond-transformer-metrics:
                 [(.cc Function. inputs: [] outputs: [List])]
               beyond-transformer-component-sealed?:
                 [(.cc Function. inputs: [] outputs: [Bool])]
               create-latent-loop-controller:          [BeyondTransformerProcedureType]
               latent-loop-controller-step!:           [BeyondTransformerProcedureType]
               latent-loop-handoff-to-dflash!:         [BeyondTransformerProcedureType]
               latent-loop-metrics:                    [BeyondTransformerProcedureType]
               reset-latent-loop-metrics!:             [BeyondTransformerProcedureType]
               oestm-orthogonal-admissible?:           [BeyondTransformerProcedureType]
               oestm-bank-create:                      [BeyondTransformerProcedureType]
               oestm-make-tx:                          [BeyondTransformerProcedureType]
               oestm-commit-tx!:                       [BeyondTransformerProcedureType]
               promise-key-coherent?:                  [BeyondTransformerProcedureType]
               linear-dma-pool-create:                 [BeyondTransformerProcedureType]
               single-flight-run-batch-srfi226!:       [BeyondTransformerProcedureType]
               oestm-single-flight-metrics:            [BeyondTransformerProcedureType]
               reset-oestm-single-flight-metrics!:     [BeyondTransformerProcedureType]
               run-preemptive-micro-quantum-schedule!: [BeyondTransformerProcedureType]
               evolution-vector-admissible?:           [BeyondTransformerProcedureType]
               pareto-strictly-better?:                [BeyondTransformerProcedureType]
               next-step-toward-shannon-floor:         [BeyondTransformerProcedureType]
               pareto-governor-create:                 [BeyondTransformerProcedureType]
               pareto-governor-propose-evolution!:     [BeyondTransformerProcedureType]
               micro-quantum-pareto-metrics:           [BeyondTransformerProcedureType]
               reset-micro-quantum-pareto-metrics!:    [BeyondTransformerProcedureType])
       identity: 'beyond-transformer/scope
       sealed: #t))
