;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standard Kontinuum Scope Module Facade for `runtime/oopp-prefill/`
;;; (`ADR-0097` Out-of-Order Pyramidal & Phase-Disaggregated Prefill, `REQ-EMMU-48`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.)
        (prefix-in "megawave-pyramid.ss" mwp.)
        (prefix-in "tiered-vpt-ring.ss" tvr.)
        (prefix-in "vpt-migration-dag.ss" vmd.)
        (prefix-in "parallel-coalesce-zerospill.ss" pcz.)
        (prefix-in "convergence-skip-compact-act.ss" csc.)
        (prefix-in "graded-k-block-sparse.ss" gkb.)
        (prefix-in "active-shared-ctx-governor.ss" asg.)
        (prefix-in "conv-pyramid-gate-compact.ss" cpg.)
        (prefix-in "six-law-prefill.ss" slp.))

(export OoppPrefill)

(.def OoppPrefill
  identity: 'oopp-prefill
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.oopp-prefill
          kontinuum.cap.pyramidal-prefill
          kontinuum.cap.hybrid-single-cb)
  core:
  (.o admissions: (.o)
      scope-contract: OoppPrefillScopeType
      exports:
      (.o make-oopp-prefill-scheduler: impl.make-oopp-prefill-scheduler
          oopp-register-layer-kind: impl.oopp-register-layer-kind
          oopp-layer-kind-count: impl.oopp-layer-kind-count
          plan-oopp-chunk: impl.plan-oopp-chunk
          slice-prompt-into-oopp-chunks: impl.slice-prompt-into-oopp-chunks
          plan-oopp-hybrid-schedule: impl.plan-oopp-hybrid-schedule
          plan-oopp-pyramid-curve: impl.plan-oopp-pyramid-curve
          oopp-effective-compute-ratio-bps: impl.oopp-effective-compute-ratio-bps
          plan-oopp-exfold-policy: impl.plan-oopp-exfold-policy
          sort-oopp-waves-out-of-order: impl.sort-oopp-waves-out-of-order
          settle-oopp-stream-lease: impl.settle-oopp-stream-lease
          plan-oopp-hetero-pingpong: impl.plan-oopp-hetero-pingpong
          select-epistemic-bypass-k: impl.select-epistemic-bypass-k
          compute-adaptive-survival-bps: impl.compute-adaptive-survival-bps
          plan-zero-penalty-context-regime: impl.plan-zero-penalty-context-regime
          plan-megawave-slc-dispatch: impl.plan-megawave-slc-dispatch
          plan-megawave-pyramid-schedule: mwp.plan-megawave-pyramid-schedule
          plan-tiered-vpt-ring-execution: tvr.plan-tiered-vpt-ring-execution
          plan-vpt-migration-dag: vmd.plan-vpt-migration-dag
          plan-parallel-coalesce-zerospill: pcz.plan-parallel-coalesce-zerospill
          plan-convergence-skip-compact-act: csc.plan-convergence-skip-compact-act
          plan-graded-k-block-sparse: gkb.plan-graded-k-block-sparse
          plan-active-shared-spine-pure: asg.plan-active-shared-spine-pure
          evaluate-zero-penalty-ctx-governor: asg.evaluate-zero-penalty-ctx-governor
          plan-conv-novelty-pyramid-schedule: cpg.plan-conv-novelty-pyramid-schedule
          evaluate-shared-gate-warmup-policy: cpg.evaluate-shared-gate-warmup-policy
          resolve-compact-bucket-energy-slot: cpg.resolve-compact-bucket-energy-slot
          six-law-evaluate-oopp-prefill: slp.six-law-evaluate-oopp-prefill
          six-law-scale-free-residency-plan: slp.six-law-scale-free-residency-plan
          six-law-compute-prefill-bpat: slp.six-law-compute-prefill-bpat
          make-protected-spine-mask: impl.make-protected-spine-mask
          make-exfold-table: impl.make-exfold-table
          verify-oopp-prefill-plan!: impl.verify-oopp-prefill-plan!
          prototypes: (.o boundary-contract: impl.OoppPrefillBoundaryContract.
                          scheduler: impl.OoppPrefillScheduler.
                          pyramid-curve: impl.OoppPyramidCurve.
                          exfold-gpu-policy: impl.OoppExFoldGpuPolicy.
                          priority-wave-queue: impl.OoppPriorityWaveQueue.
                          superwave-hetero-policy: impl.OoppSuperwaveHeteroPolicy.
                          epistemic-bypass-policy: impl.OoppEpistemicBypassPolicy.
                          online-exfold-centroid: impl.OnlineExFoldCentroidPolicy.
                          slc-hot-affinity: impl.SlcHotExpertAffinityPolicy.
                          zero-penalty-ctx-governor: impl.ZeroPenaltyContextGovernor.
                          megawave-amortization: impl.MegaWaveAmortizationPolicy.
                          serpentine-slc-schedule: impl.SerpentineSlcSchedulePolicy.
                          megawave-pyramid-curve: mwp.MegaWavePyramidCurvePolicy.
                          tiered-vpt-precision: tvr.TieredVptPrecisionPolicy.
                          megawave-disjoint-ring: tvr.MegawaveDisjointRingPolicy.
                          autonomous-cold-migration: vmd.AutonomousColdMigrationPolicy.
                          decoupled-shared-dag: vmd.DecoupledSharedDagPolicy.
                          parallel-coalescer: pcz.ParallelCoalescerPolicy.
                          zerospill-paired-tile: pcz.ZeroSpillPairedTilePolicy.
                          context-ceiling-governor: pcz.ContextCeilingGovernorPolicy.
                          convergence-depth-skip: csc.ConvergenceDepthSkipPolicy.
                          compact-activation-pipe: csc.CompactActivationPipePolicy.
                          graded-k-budget: gkb.GradedKBudgetPolicy.
                          block-sparse-down-proj: gkb.BlockSparseDownProjPolicy.
                          active-shared-spine-pure: asg.ActiveSharedSpinePurePolicy.
                          zero-penalty-ctx-ceiling-governor: asg.ZeroPenaltyCtxCeilingGovernor.
                          conv-novelty-pyramid: cpg.ConvergenceNoveltyPyramidPolicy.
                          shared-gate-warmup-compact: cpg.SharedGateWarmupCompactPolicy.
                          protected-spine-mask: impl.ProtectedSpineMaskProto.
                          exfold-table: impl.ExFoldTableProto.
                          six-law-oopp-prefill: slp.SixLawOoppPrefillPolicy.
                          scale-free-residency-governor: slp.ScaleFreeResidencyPrefillGovernor.)
          contracts: (.o scheduler: impl.OoppPrefillSchedulerContract
                         chunk-plan: impl.OoppChunkPlanType
                         hybrid-schedule: impl.OoppHybridScheduleType
                         six-law-oopp-decision: slp.SixLawOoppDecisionType)))
  features: (.o))
