;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Kernel.tile-crucible`
;;; (`kernel/tile-crucible/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export TileCrucible
        (import: "types.ss")
        (import: "objects.ss"))

(.def TileCrucible
  identity: 'tile-crucible
  tags: '(kontinuum
          kontinuum.layer.kernel
          kontinuum.cap.declarative-tile-crucible
          kontinuum.cap.funflow-formal-cas-skip
          kontinuum.cap.pareto-residual-attribution
          kontinuum.cap.pareto-self-crystallization
          kontinuum.cap.llm-json-feedback
          kontinuum.cap.shannon-wave-boundary-verification
          kontinuum.cap.wave-level-coscheduling-solver
          kontinuum.cap.real-data-wave-tape-timing
          kontinuum.cap.cross-tier-uma-zero-copy-wave
          kontinuum.cap.multi-tier-emmu-residency-waves
          kontinuum.cap.super-attention-interval-pruning
          kontinuum.cap.metal-blind-tape-timer
          kontinuum.cap.platform-profile-bridge
          kontinuum.cap.quiescent-epoch-hotswap
          kontinuum.cap.moe-and-cow-gdn-evolution
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: TileCrucibleScopeType
      exports:
      (.o prototypes:
          (.o engine:                             impl.TileCrucibleEngine.
              spec-base:                          impl.TileCrucibleSpecBase.
              default-hardware:                   impl.DefaultCrucibleHardwareProfile.
              live-metal-actuator:                impl.MetalTapeActuator.
              formal-l1-domain:                   impl.TileFormalL1CacheDomain.
              invariant-l1-domain:                impl.TileInvariantL1CacheDomain.
              formal-unit-base:                   impl.FormalProofUnitBase.
              tile-geometry-formal:               impl.TileGeometryFormalUnit.
              fused-blueprint-formal:             impl.FusedBlueprintDpsFormalUnit.
              zero-shift-formal:                  impl.ZeroShiftNarrowMmaFormalUnit.
              shannon-boundary-formal:            impl.ShannonBoundaryFormalUnit.
              cas-coherency-quint-formal:         impl.TileCrucibleCasCoherencyQuintUnit.
              shannon-open-tuning-quint-formal:   impl.ShannonBoundaryOpenTuningQuintUnit.
              default-distortion-limits:          impl.DefaultDistortionRiskLimits.
              wave-schedule-solver:               impl.WaveScheduleSolver.
              default-decode-wave-spec:           impl.DefaultDecodeSubgraphWaveSpec.
              sparse-moe-wave-spec:               impl.SparseMoeGateUpDownWaveSpec.
              recurrent-gdn-cow-wave-spec:        impl.RecurrentGdnCowEvolutionWaveSpec.
              attention-super-prune-wave-spec:    impl.AttentionSuperIntervalPruneWaveSpec.
              cold-bitplane-stream-wave-spec:     impl.ColdBitplaneStreamWaveSpec.
              packstore-async-pagein-wave-spec:   impl.PackstoreAsyncPageInWaveSpec.
              fused-rmsnorm-gemm:                 impl.FusedRmsNormGemmCrucible.
              fused-rmsnorm-swiglu-ffn:           impl.FusedRmsNormSwiGluFfnCrucible.
              fused-rope-shortlist-decode:        impl.FusedRopeShortlistDecodeCrucible.
              formal-verified-rmsnorm-gemm:       impl.FormalVerifiedFusedRmsNormGemmCrucible.
              apple-silicon-combat:               impl.AppleSiliconCombatCrucible.
              fused-sparse-moe-gate-up:           impl.FusedSparseMoeGateUpCrucible.
              fused-moe-mega-prefill:             impl.FusedMoeMegaPrefillCrucible.
              recurrent-gdn-cow-state:            impl.RecurrentGdnCowStateCrucible.
              epistemic-super-attention:          impl.EpistemicSuperAttentionCrucible.)
          contracts:
          (.o formal-policy-symbol:              impl.FormalGatePolicySymbol
              formal-proof-unit:                 impl.FormalProofUnitContract
              formal-gate-receipt:               impl.FormalGateReceiptContract
              cache-regime-symbol:               impl.CacheRegimeSymbol
              tile-bottleneck-symbol:            impl.TileBottleneckSymbol
              trial-receipt:                     impl.TileCrucibleTrialReceiptContract
              pareto-winner:                     impl.TileCrucibleWinnerContract
              crucible-report:                   impl.TileCrucibleReportContract
              crystallized-winner-entry:         impl.CrystallizedWinnerEntryContract
              crystallized-module-artifact:      impl.CrystallizedModuleArtifactContract
              boundary-sync-mode-symbol:         impl.BoundarySyncModeSymbol
              migration-effect-symbol:           impl.MigrationEffectSymbol
              sufficient-stat-symbol:            impl.SufficientStatSymbol
              wave-main-topology-symbol:         impl.WaveMainTopologySymbol
              wave-aux-schedule-symbol:          impl.WaveAuxScheduleSymbol
              failover-consistency-tier-symbol:  impl.FailoverConsistencyTierSymbol
              shannon-boundary-ledger:           impl.ShannonBoundaryLedgerContract
              epistemic-throughput-ledger:       impl.EpistemicThroughputLedgerContract
              distortion-risk-envelope:          impl.DistortionRiskEnvelopeContract
              wave-boundary-receipt:             impl.WaveBoundaryValidationReceiptContract
              wave-candidate-receipt:            impl.WaveCandidateReceiptContract
              wave-schedule-plan:                impl.WaveSchedulePlanContract
              cross-node-failover-receipt:       impl.CrossNodeFailoverReceiptContract
              wave-single-mode-receipt:          impl.WaveSingleModeReceiptContract
              wave-boundary-comparison:          impl.WaveBoundaryComparisonReportContract
              cross-tier-migration-trial:        impl.CrossTierMigrationTrialContract
              cross-tier-uma-comparison:         impl.CrossTierUmaComparisonReportContract
              cross-tier-residency-suite:        impl.CrossTierResidencySuiteReportContract
              formal-cas-tier-symbol:            impl.FormalCasTierSymbol
              crucible-next-action-symbol:       impl.CrucibleNextActionSymbol
              crucible-mutation-hint:            impl.CrucibleMutationHintContract
              crucible-llm-feedback:             impl.CrucibleLlmFeedbackContract
              gpu-tape-actuator:                 impl.GpuTapeActuatorContract
              metal-timer-stats:                 impl.MetalTimerStatsContract
              platform-adaptation-receipt:       impl.PlatformAdaptationReceiptContract
              quiescent-hotswap-receipt:         impl.CrucibleQuiescentHotswapReceiptContract
              calibration-capture-source-symbol: impl.CalibrationCaptureSourceSymbol
              hardware-calibration-snapshot:     impl.HardwareCalibrationSnapshotContract
              persisted-catalog-bundle:          impl.PersistedCatalogBundleContract
              catalog-recovery-drill-receipt:    impl.CatalogRecoveryDrillReceiptContract)
          evaluate-formal-funflow-gate!:                   impl.evaluate-formal-funflow-gate!
          compute-formal-unit-fingerprint:                 impl.compute-formal-unit-fingerprint
          formal-cas-node-path:                            impl.formal-cas-node-path
          formal-cas-disk-hit?:                            impl.formal-cas-disk-hit?
          reset-tile-formal-l1-cache!:                     impl.reset-tile-formal-l1-cache!
          reset-tile-invariant-l1-cache!:                  impl.reset-tile-invariant-l1-cache!
          compute-cold-dram-rotation-slots:                impl.compute-cold-dram-rotation-slots
          verify-multi-tier-residency-edges?:              impl.verify-multi-tier-residency-edges?
          verify-cow-state-evolution-invariants?:          impl.verify-cow-state-evolution-invariants?
          verify-tile-op-invariants:                       impl.verify-tile-op-invariants
          expand-tile-crucible-candidates:                 impl.expand-tile-crucible-candidates
          run-tile-crucible-sweep!:                        impl.run-tile-crucible-sweep!
          calibrate-solver-from-crucible-report:           impl.calibrate-solver-from-crucible-report
          crucible->algorithm-verification-spec:           impl.crucible->algorithm-verification-spec
          tile-op->dsl-spec-json:                          impl.tile-op->dsl-spec-json
          crystallize-pareto-winner:                       impl.crystallize-pareto-winner
          crystallize-crucible-pareto-module:              impl.crystallize-crucible-pareto-module
          write-crystallized-pareto-module!:               impl.write-crystallized-pareto-module!
          validate-and-price-wave-boundary-spec:           impl.validate-and-price-wave-boundary-spec
          validate-wave-boundary-json:                     impl.validate-wave-boundary-json
          wave-dps-ranges-hazard-free?:                    impl.wave-dps-ranges-hazard-free?
          compute-wave-relay-latency-us:                   impl.compute-wave-relay-latency-us
          solve-wave-schedule-plan:                        impl.solve-wave-schedule-plan
          validate-cross-node-failover-witness:            impl.validate-cross-node-failover-witness
          compute-normalized-pareto-drift-bps:             impl.compute-normalized-pareto-drift-bps
          wave-boundary-receipt->hash:                     impl.wave-boundary-receipt->hash
          build-crucible-llm-feedback:                     impl.build-crucible-llm-feedback
          crucible-llm-feedback->json:                     impl.crucible-llm-feedback->json
          crucible-report->llm-feedback-json:              impl.crucible-report->llm-feedback-json
          parse-crucible-llm-feedback-json:                impl.parse-crucible-llm-feedback-json
          seed-real-quant-weights-u8:                      impl.seed-real-quant-weights-u8
          seed-real-f32-tensor-u8:                         impl.seed-real-f32-tensor-u8
          audit-f32-output-buffer-u8:                      impl.audit-f32-output-buffer-u8
          stage-tile-op-metal-msl:                         impl.stage-tile-op-metal-msl
          make-deterministic-mock-tape-actuator:           impl.make-deterministic-mock-tape-actuator
          make-metal-crucible-measure-fn:                  impl.make-metal-crucible-measure-fn
          resolve-wave-timing-preset:                      impl.resolve-wave-timing-preset
          measure-operator-wave-boundary!:                 impl.measure-operator-wave-boundary!
          compare-wave-boundary-modes!:                    impl.compare-wave-boundary-modes!
          compare-cross-tier-residency-migration!:         impl.compare-cross-tier-residency-migration!
          compare-cross-tier-uma-migration!:               impl.compare-cross-tier-uma-migration!
          compare-cold-bitplane-stream-migration!:         impl.compare-cold-bitplane-stream-migration!
          compare-packstore-async-pagein-migration!:       impl.compare-packstore-async-pagein-migration!
          compare-all-cross-tier-migrations!:              impl.compare-all-cross-tier-migrations!
          wave-boundary-comparison->hash:                  impl.wave-boundary-comparison->hash
          wave-boundary-comparison->json:                  impl.wave-boundary-comparison->json
          cross-tier-uma-comparison->hash:                 impl.cross-tier-uma-comparison->hash
          cross-tier-uma-comparison->json:                 impl.cross-tier-uma-comparison->json
          cross-tier-residency-suite->hash:                impl.cross-tier-residency-suite->hash
          cross-tier-residency-suite->json:                impl.cross-tier-residency-suite->json
          crucible-hardware-from-machine:                  impl.crucible-hardware-from-machine
          crystallize-crucible->machine-profile:           impl.crystallize-crucible->machine-profile
          run-crucible-platform-adaptation!:               impl.run-crucible-platform-adaptation!
          hotswap-crucible-adaptation-at-quiescent-epoch!: impl.hotswap-crucible-adaptation-at-quiescent-epoch!
          run-and-hotswap-crucible-platform!:              impl.run-and-hotswap-crucible-platform!
          capture-hardware-wave-and-tier-calibration!:     impl.capture-hardware-wave-and-tier-calibration!
          hardware-calibration-snapshot->hash:             impl.hardware-calibration-snapshot->hash
          hardware-calibration-snapshot->json:             impl.hardware-calibration-snapshot->json
          write-hardware-calibration-snapshot!:            impl.write-hardware-calibration-snapshot!
          load-hardware-calibration-snapshot:              impl.load-hardware-calibration-snapshot
          apply-calibration-snapshot->machine-profile:     impl.apply-calibration-snapshot->machine-profile
          persist-crystallized-catalog-bundle!:            impl.persist-crystallized-catalog-bundle!
          load-persisted-catalog->machine-profile:         impl.load-persisted-catalog->machine-profile
          verify-machine-catalog-parity?:                  impl.verify-machine-catalog-parity?
          hot-recover-quiescent-coordinator-from-bundle!:  impl.hot-recover-quiescent-coordinator-from-bundle!
          run-crystallized-cold-and-hot-recovery-drill!:   impl.run-crystallized-cold-and-hot-recovery-drill!))
  features: (.o))
