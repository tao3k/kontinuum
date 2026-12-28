;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for standalone `Runtime.InferenceContext`.
;;; Strictly acyclic DAG across Core -> 8 orthogonal zero-bridge features -> `system`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '(;; Core (`Runtime.InferenceContext`)
        "types"
        "ics-types"
        "objects"
        "lifecycle"
        "causal-mvcc-ascent"
        "ascent-bitemporal-dred"
        "interface"
        ;; Feature 1: Open POO & `:gerbil-parser` Dynamic Structural Plugins
        "features/parser-plugins/plugins"
        "features/parser-plugins/plugin-engine"
        "features/parser-plugins/types"
        "features/parser-plugins/objects"
        "features/parser-plugins/interface"
        ;; Feature 2: 5-Mode Structural KV-Hit Lattice & 3-Level Pyramidal Index
        "features/kv-hit-lattice/lattice"
        "features/kv-hit-lattice/hit-lattice"
        "features/kv-hit-lattice/subspace-bounds"
        "features/kv-hit-lattice/pyramidal-index"
        "features/kv-hit-lattice/thermodynamic-router"
        "features/kv-hit-lattice/cross-layer-allocator"
        "features/kv-hit-lattice/selective-fallback-gate"
        "features/kv-hit-lattice/structural-kv-policy"
        "features/kv-hit-lattice/types"
        "features/kv-hit-lattice/objects"
        "features/kv-hit-lattice/interface"
        ;; Feature 3: Orgize AST, Org Contract, Org-Babel Compression & GQL Jump Context
        "features/org-gql-context/materializer"
        "features/org-gql-context/org-gql-jump"
        "features/org-gql-context/org-contract"
        "features/org-gql-context/org-layer-envelope"
        "features/org-gql-context/star-causal-org-kv-projector"
        "features/org-gql-context/org-babel-graph"
        "features/org-gql-context/org-babel-gql-compress-core"
        "features/org-gql-context/org-babel-gql-compressor"
        "features/org-gql-context/residency-resonance"
        "features/org-gql-context/holographic-corouting"
        "features/org-gql-context/org-metadata-ssot"
        "features/org-gql-context/org-temporal-memory-dsl"
        "features/org-gql-context/org-elements-sexpr-search"
        "features/org-gql-context/org-multi-doc-epistemic-corpus"
        "features/org-gql-context/gql-ast-contract-validator"
        "features/org-gql-context/open-ontology-gql-contract"
        "features/org-gql-context/org-babel-gql-eval"
        "features/org-gql-context/equivariance-ast-verifier"
        "features/org-gql-context/memory-architecture-contract"
        "features/org-gql-context/memory-bench-adapter"
        "features/org-gql-context/org-elements-gql-factor-enricher"
        "features/org-gql-context/memory-reasoning-policy"
        "features/org-gql-context/org-gql-delta-ast-parser"
        "features/org-gql-context/epistemic-dred-org-renderer"
        "features/org-gql-context/epistemic-dred-ledger"
        "features/org-gql-context/memory-math-kernel"
        "features/org-gql-context/epistemic-dred-unfold-bridge"
        "features/org-gql-context/unified-org-fold-memory"
        "features/org-gql-context/interactive-gql-unfold-controller"
        "features/org-gql-context/zero-fold-hierarchical-gql-planner"
        "features/org-gql-context/recursive-pyramidal-org-fold"
        "features/org-gql-context/pyramidal-monoid-directory-router"
        "features/org-gql-context/jepa-pyramidal-dred-memory"
        "features/org-gql-context/uncompressed-kv-precision-search"
        "features/org-gql-context/org-symbiotic-enrich-persistence"
        "features/org-gql-context/org-homoiconic-dsl-ssot"
        ;; Feature 4: MRR GraphAr Disk/Delta/Merkle Sediment & EMUU-KV Disk Accelerator
        "features/graphar-sediment/org-mrr-graphar-sediment"
        "features/graphar-sediment/org-mrr-graphar-disk-store"
        "features/graphar-sediment/org-mrr-graphar-delta-store"
        "features/graphar-sediment/org-mrr-graphar-merkle-index"
        "features/graphar-sediment/org-mrr-graphar-merkle-store"
        "features/graphar-sediment/org-mrr-graphar-delta-compactor"
        "features/graphar-sediment/emmu-kv-disk-accelerator-port"
        "features/graphar-sediment/types"
        "features/graphar-sediment/objects"
        "features/graphar-sediment/interface"
        ;; Finalize org-gql-context feature exports (re-exports sediment adapters)
        "features/org-gql-context/types"
        "features/org-gql-context/objects"
        "features/org-gql-context/interface"
        ;; Feature 5: Temporal-Scope & Entropy-Weighted Residency MOP Feature
        "features/temporal-residency/types"
        "features/temporal-residency/residency-projector"
        "features/temporal-residency/objects"
        "features/temporal-residency/interface"
        ;; Feature 6: Model-Blind Silicon Pyramidal Index
        "features/pyramidal-index/silicon-index"
        "features/pyramidal-index/types"
        "features/pyramidal-index/objects"
        "features/pyramidal-index/interface"
        ;; Feature 7: Unified 3-Pillar Reasoning Causality (Temporal + Evidence + Lineage)
        "features/reasoning-causality/types"
        "features/reasoning-causality/unified-causality-graph"
        "features/reasoning-causality/objects"
        "features/reasoning-causality/interface"
        ;; Feature 8: Multi-Mode Structural Org+C4+GQL Context Feed
        "features/structural-context-feed/types"
        "features/structural-context-feed/context-feed"
        "features/structural-context-feed/objects"
        "features/structural-context-feed/interface"
        ;; Feature 9: Extensible POO/MOP Memory Benchmark Framework (LME-V2 + MEME + Blind Runner + Difficulty Escalators)
        "features/memory-bench/types"
        "features/memory-bench/suite-protocol"
        "features/memory-bench/lmev2-dom-control-extractor"
        "features/memory-bench/lmev2-trajectory-monoid-index"
        "features/memory-bench/bench-org-document-adapter"
        "features/memory-bench/longmemeval-v2-suite"
        "features/memory-bench/meme-suite"
        "features/memory-bench/difficulty-escalators"
        "features/memory-bench/kontinuum-memory-system"
        "features/memory-bench/benchmark-runner"
        "features/memory-bench/objects"
        "features/memory-bench/interface"
        ;; Top-Level Composed System Assembly
        "system")))
