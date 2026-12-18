;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Std.Lease`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        "ledger"
        "objects"
        "host-os-probe"
        "host-uma-weight-profile"
        "per-expert-sliced-residency"
        "pre-wired-expert-slab-pool"
        "holographic-residency-corouting"
        "belady-moe-envelope-residency"
        "expert-grouped-decode-convergence"
        "holographic-branch-corouting-closure"
        "fused-prefill-verify-and-hotcore-closure"
        "full-line-nodecode-closure"
        "holedag-mcone-nodecode-closure"
        "tight-moe-shared-cut-nodecode"
        "dependent-tier-fpv-and-zero-spill-moe"
        "hotcore-invariant-prefix-and-cold-fpv"
        "granular-list-fold-and-cold-subslice"
        "tight-causality-cold-convergence"
        "tight-moe-zero-spill-and-title-cold-subslice"
        "single-authority-corouting-and-mcone-bulk-prefill"
        "lineage-demand-expert-hot-reload"
        "expert-base-core-and-ascent-policy"
        "pre-mount-hydration-and-topic-lifecycle"
        "topic-sediment-and-certificate-budget"
        "stream-cert-and-memory-rectification"
        "online-expert-residency-convergence"
        "temporal-scope-expert-quota"
        "entropy-weighted-layer-quota"
        "emmu-kv-followup-closure"
        "persistent-branch-kv-packstore-closure"
        "hierarchical-emmu-kv-folding-closure"
        "stratum-prefix-gdn-keyframe-closure"
        "epistemic-collapse-think-oopp-closure"
        "host-uma-process-lease"
        "residency-headroom"
        "memory-floor-reclaim"
        "memory-floor-governor"
        "dispatch-residency-governor"
        "slice-residency-governor"
        "hybrid-compute-offload-router"
        "moe-exfold-tripath"
        "sparse-expert-residency"
        "execution-residency-governor"
        "profile-bundle"
        "shm-slab-engine"
        "emmu-slab-storage"
        "emmu-slab-arena"
        "interface")))
