;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal `leanpoo.counterexample.v1` Algorithmic, Optimization & Algebraic
;;; Witness Replay Dispatcher (`t/conformance/algorithmic-witness-replay.ss`).
;;;
;;; Lazily imports ONLY the single shard module owning the witness property so
;;; cold `gxi` startup stays ~1s even under parallel `--workers 4` campaigns.

(import (only-in :std/encoding/json/util read-json)
        :gerbil/expander
        "./witness-replay-common")

(export main)

(def +CORE-SHARD+ "t/conformance/algorithmic-witness-replay-core.ss")
(def +EXT1-SHARD+ "t/conformance/algorithmic-witness-replay-ext.ss")
(def +EXT2-SHARD+ "t/conformance/algorithmic-witness-replay-ext2.ss")
(def +EXT3-SHARD+ "t/conformance/algorithmic-witness-replay-ext3.ss")
(def +EXT4-SHARD+ "t/conformance/algorithmic-witness-replay-ext4.ss")
(def +EXT5-SHARD+ "t/conformance/algorithmic-witness-replay-ext5.ss")
(def +EXT6-SHARD+ "t/conformance/algorithmic-witness-replay-ext6.ss")
(def +EXT7-SHARD+ "t/conformance/algorithmic-witness-replay-ext7.ss")

(def (property->shard-path prop)
  (cond
    ;; Core shard (#1-#11)
    ((member prop
             '("asymmetric-silicon-naive-cube-energy-dominance"
               "quotient-idempotence-closure"
               "depth-adaptive-exit-margin-tightness"
               "proto-ascent-bloom-and-self-endorsement"
               "ascent-stale-epoch-and-stratum-regression"
               "hierarchical-ring-flat-memory-domination"
               "cartridge-skip-probation-fastpath"
               "egraph-rewrite-non-zero-ulp-fastpath"
               "seqlock-ab-naive-single-candidate-fallback"
               "mcde-naive-uncertified-early-exit"
               "reversible-cone-rewind-vs-full-recompute-cost"))
     +CORE-SHARD+)
    ;; Ext1 shard (#12-#33)
    ((member prop
             '("graph-diff-overlapping-write-conflict"
               "sediment-naive-ttl-eviction"
               "worklist-dred-cyclic-zombie"
               "pareto-goodhart-rank0"
               "naive-eager-flat-mount-preserves-gpu-kv-budget"
               "right-affine-operator-composition-is-commutative"
               "naive-static-oversubscribe-preserves-memory-floor-and-pinning-reserve"
               "naive-single-pass-overdelete-preserves-alt-supported-workaround"
               "naive-mvcc-read-preserves-ephemeral-whatif-branch-isolation"
               "naive-sink-tail-eviction-satisfies-ratio-floor-and-lease-conservation"
               "naive-unguarded-exec-admit-under-high-pressure-and-stale-token-release"
               "naive-flat-eviction-preserves-pinned-experts-and-budget-under-pressure"
               "naive-handoff-and-rewind-skip-compensation-and-irreversible-floor"
               "naive-unfenced-drafter-indexes-zombie-foreign-and-crossmodel-trajectories"
               "naive-offload-router-upgrades-cold-p1-and-starves-prefill-on-cpu"
               "naive-std-sync-admits-symlink-oversize-and-negative-vm-offset-budget"
               "naive-residency-guard-admits-under-warn-second-primary-and-low-reserve"
               "naive-event-latch-loses-signal-or-blocks-after-close"
               "naive-unified-coordinator-admits-unconfined-moe-stale-epoch-and-foreign-bundle"
               "naive-scale-free-policy-relaxes-few-global-layer-floor-and-reads-full-manifest"
               "naive-still-ring-misaligns-stride-and-overwrites-full-ring"
               "naive-coherent-lease-serves-dirty-slot-cone-and-wipes-warm-epoch-on-resource-edit"))
     +EXT1-SHARD+)
    ;; Ext2 shard (#34-#48)
    ((member prop
             '("naive-delta-sediment-rewrites-historical-base-and-bleeds-interwave-tenant-hologram"
               "naive-max-risk-dogmatic-halt-ignores-additive-boole-union-and-ood-saturation"
               "naive-unbounded-observer-and-high-surprisal-wide-probe-worsen-bpat"
               "naive-byte-out-degree-one-jump-preserves-bpe-zero-ulp"
               "naive-federated-oracle-admits-multihop-relay-inner-smuggling-and-lineage-cycles"
               "naive-uncompacted-chain-and-base-rewrite-preserve-law-compaction-safety"
               "naive-uncoalesced-expert-reads-and-full-wave-tail-dominate-cegar-planner"
               "naive-federated-import-accepts-tampered-digest-and-mutated-frozen-slots"
               "naive-uniform-fp16-and-undirected-rounding-dominate-stratified-quant"
               "naive-fabric-capsule-accepts-cyclic-parents-and-tampered-mac"
               "naive-flat-unsealed-chain-matches-bounded-subhorizon-drift-and-zero-dead-reads"
               "naive-unamortized-raw-survival-selector-matches-bw-amortized-plas-reshaper"
               "naive-uncapped-sybil-and-non-ulp-selector-matches-custody-safe-pareto-lcb"
               "naive-single-axis-valid-time-filter-matches-bitemporal-cone-dominance"))
     +EXT2-SHARD+)
    ;; Ext3 shard (#49+)
    ((member prop
             '("naive-dfs-and-approx-kv-reuse-match-c4-diamond-zero-ulp-salvage"
               "naive-wide-fork-moe-drafter-beats-b1-and-respects-union-cap"
               "naive-short-match-and-unmerged-trie-match-longest-prefix-suffix-drafter"
               "naive-stale-branch-and-unverified-drift-match-six-plane-resumable-coordinator"
               "naive-inward-fp16-rounding-and-1x-margin-gate-preserve-zero-ulp-attention"
               "naive-stateless-byte-mask-and-greedy-split-preserve-utf8-phase-and-maximal-munch"
               "naive-fp8-overflow-nan-and-unclamped-e8m0-preserve-finite-quantization"
               "naive-unprotected-exfold-and-uncapped-fanin-preserve-spine-and-audit-zero-ulp"
               "naive-direct-super32-blinding-over-gdn-and-inside-swa-window-is-bleed-free"
               "naive-outward-eviction-and-unpinned-qsbr-skip-preserve-vm-residency-safety"
               "naive-unverified-topo-and-forward-parent-tree-preserve-dag-soundness"
               "naive-unmasked-tail-word-and-nan-argmax-preserve-vocab-bitset-safety"
               "naive-unchunked-prefill-and-active-focal-eviction-preserve-zero-recompile-and-uma-cap"
               "naive-short-order-and-unclamped-score-match-longest-order-engram-prior"
               "naive-serial-latency-and-unclamped-vsync-slice-satisfy-roofline-and-frame-margin"
               "naive-strict-gt-cone-prune-and-untruncated-gumbel-preserve-zero-ulp-argmax"
               "naive-midblock-ceil-and-corrupt-disk-fence-preserve-envelope-and-zero-trust"
               "naive-corrupt-prealloc-and-defeated-prefetch-preserve-zero-alloc-and-gpu-zero"
               "naive-cycle-edge-and-low-authority-override-preserve-symbiotic-dag-law"
               "naive-unclamped-forgetting-and-asymmetric-covariance-preserve-rls-pd-law"))
     +EXT3-SHARD+)
    ;; Ext4 shard (#69+)
    ((member prop
             '("naive-argmax-world-and-unsafe-abduction-match-minimax-gate"
               "naive-undirected-reach-and-retracted-edge-match-mvcc-query-law"
               "naive-uncapped-backoff-and-dup-disconnect-match-event-wire-guard"
               "naive-unendorsed-update-and-single-pass-judge-match-fail-closed-router"
               "naive-unbacked-direct-live-and-dirty-reuse-match-law24-policy"
               "naive-commutative-transform-chain-and-inverted-clamp-match-algebra"
               "naive-low-authority-override-and-whatif-retract-match-causal-bridge"
               "naive-unfused-cost-and-nan-argmax-match-tensor-ops-contract"
               "naive-raw-kv-concat-and-stale-cone-match-law25-policy"
               "naive-arrival-batch-and-cross-tenant-reuse-dominate-radix-c4"
               "naive-sequential-concat-preserves-orthogonal-sibling-commutativity"
               "naive-f32-inflation-matches-prepacked-q8-simd-tile-bytes"
               "naive-early-close-and-uncertified-projection-match-bitemporal-deduction"
               "naive-incremental-sync-skips-prefix-overwrite-and-partial-tail-block"
               "naive-unbounded-splitk-and-short-seq-admission-match-mimo-plan"
               "naive-double-release-and-split-brain-takeover-match-credit-stock"
               "naive-opaque-skip-and-stale-min-epoch-match-watch-index"
               "naive-unclaimed-double-gpu-and-unmasked-pack-match-dual-slot"
               "naive-always-replay-dominates-joint-online-continuation-schedule"
               "naive-sequential-lane-shift-commutes-under-shared-donor-headroom"))
     +EXT4-SHARD+)
    ;; Ext5 shard (#89+)
    ((member prop
             '("naive-ungated-async-spill-admits-gpu-handle-and-defeated-commit"
               "naive-multishot-fork-skips-linear-clone-and-opaque-barrier"
               "naive-length-only-arbiter-dominates-context-depth-federation"
               "naive-single-hop-rebase-preserves-c4-spine-under-chained-supersession"
               "naive-dense-collapse-and-uncommitted-lru-eviction-match-law-twenty-eight"
               "naive-superstage-fusion-ignores-live-scratch-and-buffer-aliasing"
               "naive-megakernel-matcher-dominates-guarded-liveness-and-alignment-bounds"
               "naive-single-hop-datalog-matches-transitive-ascent-fixpoint-convergence"
               "naive-unmasked-cone-and-odd-seqlock-preserve-still-slab-freshness-law"
               "naive-unbounded-frame-admit-dominates-vsync-headroom-and-slc-quota"
               "naive-head-split-under-audit-and-negative-mu2-match-dispatch-spec"
               "naive-short-prefix-and-protected-evict-match-law-twenty-nine"
               "naive-floor-weaken-and-single-wave-relax-preserve-entropy-cert-law"
               "naive-cst-keyword-drift-and-unquoted-split-match-zero-cst-fold"))
     +EXT5-SHARD+)
    ;; Ext7 lightweight shard (`causal-spec-tree`, `host-uma-process-lease` & `epistemic-governor`)
    ((member prop
             '("naive-unguarded-spec-tree-and-retract-evict-match-ascent-causal-cert"
               "naive-lazy-mmap-and-dual-primary-respect-windowserver-uma-bound"
               "naive-eager-jit-slc-cascade-and-unbounded-slice-preserve-positive-roi"))
     +EXT7-SHARD+)
    ;; Ext6 shard (#105+)
    ((member prop
             '("naive-spoof-and-packed-mtl-preserve-sparse-moe-working-set-bound"
               "naive-full-cold-read-and-zombie-cut-match-law-thirty-hydration"
               "naive-unverified-slice-and-offset-splice-preserve-merkle-index-law"
               "naive-prefix-split-and-misaligned-v4-preserve-neox-pair-closure"
               "naive-uma-overflow-and-unbounded-rollout-respect-keg3-budget-bound"
               "naive-assistant-and-gaslight-turns-preserve-bitemporal-endorser-law"
               "naive-unbounded-overflow-pruner-matches-circuit-breaker-convergence"
               "naive-cfg-full-retry-dominates-delimited-clause-rollback-waste"))
     +EXT6-SHARD+)
    (else #f)))

(def (main . args)
  (when (null? args)
    (displayln "Usage: gxi algorithmic-witness-replay.ss <counterexample.json>")
    (exit 2))
  (let* ((path (car args))
         (doc  (call-with-input-file path read-json))
         (sch  (jref doc "schema"))
         (prop (jref doc "property"))
         (wit  (jref doc "witness"))
         (exp  (jref doc "expected"))
         (act  (jref doc "actual")))
    (unless (string=? sch "leanpoo.counterexample.v1")
      (displayln "[WITNESS-BAD-SCHEMA] " sch)
      (exit 0))
    (let ((shard (property->shard-path prop)))
      (unless shard
        (displayln "[WITNESS-UNKNOWN-PROPERTY] " prop)
        (exit 0))
      (eval-module (import-module shard #f #t))
      (invoke-witness-shard-dispatch prop wit exp act))))
