;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for standalone `Runtime.InferenceContext`.
;;; Strictly acyclic DAG across Core -> 4 zero-overlap outward features.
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
        "interface"
        ;; Feature 1: Open POO & `:gerbil-parser` Dynamic Structural Plugins
        "features/dynamic-parser-plugins/plugins"
        "features/dynamic-parser-plugins/parser-plugin-bridge"
        "features/dynamic-parser-plugins/types"
        "features/dynamic-parser-plugins/objects"
        "features/dynamic-parser-plugins/interface"
        ;; Feature 2: 5-Mode Structural KV-Hit Lattice & 3-Level Pyramidal Index
        "features/structural-kv-hit-lattice/lattice"
        "features/structural-kv-hit-lattice/hit-lattice"
        "features/structural-kv-hit-lattice/subspace-bounds"
        "features/structural-kv-hit-lattice/pyramidal-index"
        "features/structural-kv-hit-lattice/thermodynamic-router"
        "features/structural-kv-hit-lattice/cross-layer-allocator"
        "features/structural-kv-hit-lattice/selective-fallback-gate"
        "features/structural-kv-hit-lattice/types"
        "features/structural-kv-hit-lattice/objects"
        "features/structural-kv-hit-lattice/interface"
        ;; Feature 3: Scale-Free Dual-Channel OrgGqlJumpMaterializer & Resonance Bus
        "features/org-gql-jump-materializer/materializer"
        "features/org-gql-jump-materializer/org-gql-jump"
        "features/org-gql-jump-materializer/org-contract-bridge"
        "features/org-gql-jump-materializer/org-babel-graph"
        "features/org-gql-jump-materializer/org-babel-gql-compress-core"
        "features/org-gql-jump-materializer/org-babel-gql-compressor"
        "features/org-gql-jump-materializer/residency-resonance"
        "features/org-gql-jump-materializer/holographic-corouting"
        "features/org-gql-jump-materializer/org-metadata-ssot"
        "features/org-gql-jump-materializer/org-temporal-memory-dsl"
        "features/org-gql-jump-materializer/org-elements-sexpr-search"
        "features/org-gql-jump-materializer/uncompressed-kv-precision-search"
        "features/org-gql-jump-materializer/org-symbiotic-enrich-persistence"
        "features/org-gql-jump-materializer/org-homoiconic-dsl-ssot"
        "features/org-gql-jump-materializer/org-mrr-graphar-sediment"
        "features/org-gql-jump-materializer/org-mrr-graphar-disk-store"
        "features/org-gql-jump-materializer/org-mrr-graphar-delta-store"
        "features/org-gql-jump-materializer/org-mrr-graphar-merkle-index"
        "features/org-gql-jump-materializer/org-mrr-graphar-merkle-store"
        "features/org-gql-jump-materializer/org-mrr-graphar-delta-compactor"
        "features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port"
        "features/org-gql-jump-materializer/types"
        "features/org-gql-jump-materializer/objects"
        "features/org-gql-jump-materializer/interface"
        ;; Feature 4: Temporal-Scope & Entropy-Weighted Residency MOP Feature
        "features/temporal-scope-residency/types"
        "features/temporal-scope-residency/residency-projector"
        "features/temporal-scope-residency/objects"
        "features/temporal-scope-residency/interface"
        ;; Feature 5: Model-Blind Metal 3 GPU-Program Silicon Adapter
        "features/silicon-pyramidal-bridge/silicon-bridge"
        "features/silicon-pyramidal-bridge/types"
        "features/silicon-pyramidal-bridge/objects"
        "features/silicon-pyramidal-bridge/interface")))
