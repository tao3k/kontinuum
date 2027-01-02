;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Native `:clan/poo/type` `Record` Yuanxu Scope Contract for
;;; `Std.Algorithms` (`std/algorithms/types.ss`, ADR-0203 Wave-16).
;;;
;;; Strictly validates all 41 registered `Std.Algorithms` prototypes against
;;; `AlgorithmContract` inside a `sealed: #t` `Record` — completing 100%
;;; (10/10) top-level `Std.*` sealed `Record` + `Function.` convergence (ZERO `Any`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Object)
        :tao3k/kontinuum/std/contracts/types)

(export
  StdAlgorithmsPrototypesType
  StdAlgorithmsScopeType)

(define-type StdAlgorithmsPrototypesType
  (.cc (Record pareto-overlap-model: [AlgorithmContract]
               csr-graph: [AlgorithmContract]
               spherical-cone-gumbel: [AlgorithmContract]
               sherman-morrison-rls: [AlgorithmContract]
               stratified-quant: [AlgorithmContract]
               interval-pruner: [AlgorithmContract]
               content-packstore: [AlgorithmContract]
               residency-vm: [AlgorithmContract]
               quant-codecs: [AlgorithmContract]
               suffix-automaton: [AlgorithmContract]
               ngram-engram: [AlgorithmContract]
               latent-micro-propagator: [AlgorithmContract]
               entropy-tree-governor: [AlgorithmContract]
               plas-tree-reshaper: [AlgorithmContract]
               utf-bpe-normalizer: [AlgorithmContract]
               lossless-gemv-cegar-planner: [AlgorithmContract]
               epistemic-tlb-slab: [AlgorithmContract]
               epistemic-governor: [AlgorithmContract]
               epistemic-frontier-kernels: [AlgorithmContract]
               lineage-pool: [AlgorithmContract]
               single-node-lowmem-energy-engine: [AlgorithmContract]
               long-horizon-lineage-ascent-evolution: [AlgorithmContract]
               long-horizon-resumable-branch-governor: [AlgorithmContract]
               epistemic-slab-packstore: [AlgorithmContract]
               diamond-suffix-salvage: [AlgorithmContract]
               still-ring-slab: [AlgorithmContract]
               tool-effect-and-causal-handoff: [AlgorithmContract]
               turn-quiescent-config-governor: [AlgorithmContract]
               coherent-serving-lease-governor: [AlgorithmContract]
               decision-head-uma-lease-governor: [AlgorithmContract]
               epistemic-decision-collapse: [AlgorithmContract]
               proof-carrying-skill-cartridge: [AlgorithmContract]
               epistemic-decision-packstore: [AlgorithmContract]
               reversible-epistemic-continuation: [AlgorithmContract]
               byzantine-epistemic-mesh: [AlgorithmContract]
               graph-diff-morphism: [AlgorithmContract]
               counterfactual-causal-refutation: [AlgorithmContract]
               self-evolving-verifier: [AlgorithmContract]
               semantic-residual-transport: [AlgorithmContract]
               epistemic-silicon-synthesis: [AlgorithmContract]
               margin-certified-depth-exit: [AlgorithmContract]
               epistemic-state-algebra: [AlgorithmContract]
               epistemic-fabric-governor: [AlgorithmContract]
               epistemic-sync-governor: [AlgorithmContract])
       identity: 'std/algorithms-prototypes
       sealed: #t))

(define-type StdAlgorithmsScopeType
  (.cc (Record prototypes: [StdAlgorithmsPrototypesType]
               pareto-overlap-model: [Object optional: #t]
               csr-graph: [Object optional: #t]
               spherical-cone-gumbel: [Object optional: #t]
               sherman-morrison-rls: [Object optional: #t]
               stratified-quant: [Object optional: #t]
               interval-pruner: [Object optional: #t]
               content-packstore: [Object optional: #t]
               residency-vm: [Object optional: #t]
               quant-codecs: [Object optional: #t]
               suffix-automaton: [Object optional: #t]
               ngram-engram: [Object optional: #t]
               latent-micro-propagator: [Object optional: #t]
               entropy-tree-governor: [Object optional: #t]
               plas-tree-reshaper: [Object optional: #t]
               utf-bpe-normalizer: [Object optional: #t]
               lossless-gemv-cegar-planner: [Object optional: #t]
               epistemic-tlb-slab: [Object optional: #t]
               epistemic-governor: [Object optional: #t]
               epistemic-frontier-kernels: [Object optional: #t]
               lineage-pool: [Object optional: #t]
               single-node-lowmem-energy-engine: [Object optional: #t]
               long-horizon-lineage-ascent-evolution: [Object optional: #t]
               long-horizon-resumable-branch-governor: [Object optional: #t]
               epistemic-slab-packstore: [Object optional: #t]
               diamond-suffix-salvage: [Object optional: #t]
               still-ring-slab: [Object optional: #t]
               tool-effect-and-causal-handoff: [Object optional: #t]
               turn-quiescent-config-governor: [Object optional: #t]
               coherent-serving-lease-governor: [Object optional: #t]
               decision-head-uma-lease-governor: [Object optional: #t]
               epistemic-decision-collapse: [Object optional: #t]
               proof-carrying-skill-cartridge: [Object optional: #t]
               epistemic-decision-packstore: [Object optional: #t]
               reversible-epistemic-continuation: [Object optional: #t]
               byzantine-epistemic-mesh: [Object optional: #t]
               graph-diff-morphism: [Object optional: #t]
               counterfactual-causal-refutation: [Object optional: #t]
               self-evolving-verifier: [Object optional: #t]
               semantic-residual-transport: [Object optional: #t]
               epistemic-silicon-synthesis: [Object optional: #t]
               margin-certified-depth-exit: [Object optional: #t]
               epistemic-state-algebra: [Object optional: #t]
               epistemic-fabric-governor: [Object optional: #t]
               epistemic-sync-governor: [Object optional: #t])
       identity: 'std/algorithms-scope
       sealed: #t))
