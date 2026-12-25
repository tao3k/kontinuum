;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Reasoning.temporal-causality`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("store"
        "bitemporal-cone-eval"
        "causal-ir-kernel"
        "causal-dag-planner"
        "causal-abduction-loop"
        "epistemic-mvcc-sexpr-interlock"
        "epistemic-graph-search-index"
        "epistemic-graph-query-engine"
        "epistemic-gql-org-translator"
        "epistemic-gql-org-symbiotic"
        "epistemic-memory-belief-revision"
        "epistemic-micro-graphar"
        "epistemic-micro-graphar-codec"
        "epistemic-worklist-dred"
        "epistemic-sediment-lifecycle"
        "epistemic-causal-cut"
        "epistemic-causal-admission-gate"
        "epistemic-context-drafter"
        "epistemic-fact-skeleton-drafter"
        "epistemic-nodecode-template-lifter"
        "epistemic-org-subsection-folder"
        "epistemic-bpat-unified-coordinator"
        "epistemic-scale-free-closure-policy"
        "epistemic-delta-sediment-policy"
        "epistemic-compaction-focal-policy"
        "epistemic-zero-reprefill-prewarm-policy"
        "epistemic-dyadic-tiered-uma-policy"
        "epistemic-prefix-floor-tiered-disk-policy"
        "epistemic-causal-lookahead-prefetch-policy"
        "epistemic-direct-mount-fanout-policy"
        "epistemic-multi-stratum-composition-policy"
        "epistemic-radix-batch-tenant-policy"
        "epistemic-async-spill-radix-policy"
        "epistemic-topology-kv-tiered-eviction-policy"
        "epistemic-cross-turn-prefix-reload-policy"
        "epistemic-merkle-range-hydration-policy"
        "epistemic-causal-world-bridge"
        "causal-cert-verifier"
        "context-ledger"
        "think-risk-semiring"
        "think-deduction"
        "think-stream"
        "beyond-transformer-deliberation"
        "features/declarative-operator/types"
        "types"
        "features/declarative-operator/objects"
        "objects"
        "features/declarative-operator/interface"
        "interface")))
