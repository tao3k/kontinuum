;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Native `:clan/poo/type` `Record` Yuanxu Scope Contract for
;;; `Std.Algorithms` (`std/algorithms/types.ss`, ADR-0203 Wave-16).
;;;
;;; Strictly validates all 33 registered `Std.Algorithms` prototypes against
;;; `AlgorithmContract` inside a `sealed: #t` `Record` — completing 100%
;;; (10/10) top-level `Std.*` sealed `Record` + `Function.` convergence (ZERO `Any`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record)
        "../contracts/types.ss")

(export
  StdAlgorithmsPrototypesType
  StdAlgorithmsScopeType)

(define-type StdAlgorithmsPrototypesType
  (.cc (Record smooth-roofline: [AlgorithmContract]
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
               spec-roofline: [AlgorithmContract]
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
               epistemic-silicon-synthesis: [AlgorithmContract])
       identity: 'std/algorithms-prototypes
       sealed: #t))

(define-type StdAlgorithmsScopeType
  (.cc (Record prototypes: [StdAlgorithmsPrototypesType])
       identity: 'std/algorithms-scope
       sealed: #t))
