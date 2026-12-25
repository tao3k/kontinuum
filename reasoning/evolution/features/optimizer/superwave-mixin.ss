;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO Subclass Specialization of `Evolution.Optimizing` for Proof-Carrying
;;; S-Tile-Lang Super-Wave & Cross-Layer Counterfactual Optimization
;;; (`reasoning/evolution/features/optimizer/superwave-mixin.ss`).
;;;
;;; Mechanically certified by:
;;;   - `dev/proofs/lean/STileLang/PersistentLayerAndEvolutionSoundness.lean`
;;;     (Theorems 4 & 5: monotone certified-champion improvement + ceteris-paribus
;;;      causal taboo isolation)
;;;   - `dev/proofs/lean/STileLang/CausalContextEvolutionSoundness.lean`
;;;     (Theorems 1..5: Stratum-0/1 EMUU-KV prefix invariance, bi-temporal
;;;      TemporalCausality supersession/DReD, Causal Action Frontier soundness,
;;;      and structural non-duplication by dynamic `oneOf` Byte-DFA grammar).
;;;
;;; Architectural design: ZERO post-hoc retry or guided-fallback band-aids.
;;; `SuperwaveOpenAiAgentOptimizer.` cleanly inherits `OpenAiAgentOptimizer.`'s
;;; prefix-stable multi-turn + Causal-Frontier Byte-DFA `optimizer-propose-next`
;;; via `:clan/poo/mop`, specializing only its Stratum-0 proof-carrying domain
;;; invariants (`optimizer-stratum0-constraints`).
;;;
;;; Strictly Layer 6 (`reasoning/evolution/`) — ZERO `kernel/` imports;
;;; polymorphic over any `Std.Testing` `OperatorVerificationSpec.`!

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .mix object? force-object)
        (only-in :clan/poo/mop .defmethod prototype)
        "objects.ss"
        "wave-runner.ss")

(export
  SuperwaveOptimizationMixin.
  SuperwaveHumanUserOptimizer.
  SuperwaveFactorGuidedOptimizer.
  SuperwaveOpenAiAgentOptimizer.
  make-superwave-human-optimizer
  make-superwave-openai-optimizer
  list-untried-single-factor-moves
  run-superwave-counterfactual-evolution!
  superwave-optimizer-sealed?)

;; Enumerate strictly untried, non-taboo single-factor moves directly from
;; `Reasoning.TemporalCausality` via `causal-optimizer-action-frontier`.
(def (list-untried-single-factor-moves (session : opt-session) (max-moves : :fixnum := 12))
  (let ((frontier (causal-optimizer-action-frontier session
                    max-moves: max-moves
                    include-two-factor?: #f)))
    (map (lambda (m) (car (causal-frontier-move-overrides m))) frontier)))

;; POO Subclass Specialization extending `KernelOptimizationMixin.` ->
;; `OptimizerProposerBase.` with 7-gate proof-carrying super-wave invariants.
(.def (SuperwaveOptimizationMixin. @ [KernelOptimizationMixin.])
  domain-label:
    "S-Tile-Lang 7-Gate Proof-Carrying Super-Wave & Cross-Layer Persistent Arena Optimization"
  system-prompt:
    "You are an autonomous Proof-Carrying Compiler Optimizer for Kontinuum S-Tile-Lang Super-Waves. Reason explicitly over (1) algebraic HBM cuts (MLA weight absorption, GDN Chunked-WY Cube lift, Q4_0/Q2_LM64 prologues), (2) cross-stage interval-graph SRAM lifetime reuse (< 176 KiB UB ceiling), (3) arbitrary non-16 fractal tail efficiency & Ascend 910C uFlag safety, and (4) 1 AIC : 2 AIV WaitFlag bubble elimination. Reply strictly with one compact JSON object selecting an untried move from the Causal Action Frontier with a concise ASCII hypothesis (<= 48 chars).")

(.def (SuperwaveHumanUserOptimizer. @ [SuperwaveOptimizationMixin. KernelHumanUserOptimizer.])
  proposer-id: 'superwave-human-optimizer)

(.def (SuperwaveFactorGuidedOptimizer. @ [SuperwaveOptimizationMixin. KernelFactorGuidedOptimizer.])
  proposer-id: 'superwave-factor-guided-optimizer)

;; Inherits `OpenAiAgentOptimizer.`'s prefix-stable Stratum-0/1 multi-turn
;; context compilation & dynamic Causal-Frontier Byte-DFA grammar projection.
(.def (SuperwaveOpenAiAgentOptimizer. @ [SuperwaveOptimizationMixin. KernelOpenAiAgentOptimizer.])
  proposer-id: 'superwave-openai-llm-optimizer
  use-json-schema?: #t)

;; Immutable Stratum-0 Proof-Carrying Constraints (frozen at Turn 0 for 100% EMUU-KV LCP reuse).
(.defmethod (optimizer-stratum0-constraints (p (prototype SuperwaveOptimizationMixin.)) _session)
  (string-append
    "Proof-Carrying Super-Wave Constraints (Stratum 0):\n"
    "- Every candidate must pass all 7 compile-time gates (0-ULP, non-16 tail/uFlag, cross-stage SRAM non-overlap, 5-backend CST syntax/0-ULP, NPU linear pipe deadlock-freedom, CANN hygiene).\n"
    "- Prioritize persistent-superwave fusion, Cube lift, and low-bit quantization prologues to eliminate inter-stage HBM flushes and kernel launches."))

;; Single-turn diagnostic prompt specialization (preserves backward compatibility for non-multi-turn callers).
(.defmethod (optimizer-build-prompt (p (prototype SuperwaveOptimizationMixin.)) session)
  (string-append
    (build-optimizer-llm-prompt session (.@ p domain-label))
    "\n"
    (optimizer-stratum0-constraints p session)
    "\n"))

(def (make-superwave-human-optimizer callback-fn: (cb #f)
                                     scripted-overrides: (ovs '()))
  (.mix (.o callback-fn: cb
            scripted-queue-box: (make-atomic-box ovs))
        SuperwaveHumanUserOptimizer.))

(def (make-superwave-openai-optimizer base-url: (url "http://127.0.0.1:18440")
                                      model: (mdl "gemma-4-26b-a4b")
                                      max-tokens: (mtok 160)
                                      temperature: (temp 0.0)
                                      enable-thinking?: (think? #f)
                                      use-json-schema?: (jschema? #t))
  (.mix (.o base-url: url
            model: mdl
            max-tokens: mtok
            temperature: temp
            enable-thinking?: think?
            use-json-schema?: jschema?)
        SuperwaveOpenAiAgentOptimizer.))

;; Unified counterfactual evolution runner: executes monotone non-regression
;; super-wave optimization (either sequential or parallel Chase-Lev WSDeque wave)
;; and returns `(values session summary)`.
(def (run-superwave-counterfactual-evolution!
       spec
       proposer: (proposer SuperwaveFactorGuidedOptimizer.)
       max-iters: (max-iters : :fixnum := 6)
       parallel?: (parallel? : :boolean := #f)
       max-workers: (max-workers : :fixnum := 4))
  (if parallel?
    (let-values (((sess _rcpt summary)
                  (run-s-tile-operator-parallel-wave!
                    spec
                    proposer: proposer
                    max-candidates: max-iters
                    max-workers: max-workers)))
      (values sess summary))
    (let-values (((sess _hist summary)
                  (run-s-tile-operator-optimization! spec proposer max-iters)))
      (values sess summary))))

(for-each force-object
          (list SuperwaveOptimizationMixin.
                SuperwaveHumanUserOptimizer.
                SuperwaveFactorGuidedOptimizer.
                SuperwaveOpenAiAgentOptimizer.))

(def (superwave-optimizer-sealed?) => :boolean
  (if (and (object? SuperwaveOptimizationMixin.)
           (object? SuperwaveFactorGuidedOptimizer.)
           (object? SuperwaveHumanUserOptimizer.)
           (object? SuperwaveOpenAiAgentOptimizer.)
           (causal-context-sealed?))
    #t
    #f))
