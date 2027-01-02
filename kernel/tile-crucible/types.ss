;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO types & scope contract for `Kernel.tile-crucible`
;;; (`kernel/tile-crucible/types.ss`, ZERO `Any`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type
                 define-type Type Type. Function. Object Record
                 Symbol String Bool Unit Keyword List Pair Or)
        (only-in :clan/poo/number Integer Real)
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/std/cache/types CacheStoreDomainRecord)
        (only-in :tao3k/kontinuum/std/testing/types VerificationSpecContract)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
                 tile-solver-calibration?)
        (only-in :tao3k/kontinuum/profiles/platforms/types
                 MachineProfileContract)
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 AcceleratorProfileContract)
        (only-in :tao3k/kontinuum/std/contracts/quiescent-catalog-capability
                 QuiescentCatalogCoordinatorHandleType)
        "./formal-cas.ss"
        "./crucible.ss"
        "./crystallize.ss"
        "./wave-boundary.ss"
        "./llm-feedback.ss"
        "./hardware-timing.ss"
        "./wave-timing.ss"
        "./residency-tier-timing.ss"
        "./platform-adaptation.ss"
        "./hardware-calibration.ss"
        "./catalog-persistence.ss")

(export
  SolverCalibrationStructType
  TileCruciblePrototypesType
  TileCrucibleContractsType
  TileCrucibleScopeType)

(define-type (SolverCalibrationStructType @ Type.)
  identity: 'tile-crucible/solver-calibration-struct
  .element?: tile-solver-calibration?)

(define-type TileCruciblePrototypesType
  (.cc (Record engine:                             [EngineProtocolContract]
               spec-base:                          [Object]
               default-hardware:                   [Object]
               live-metal-actuator:                [GpuTapeActuatorContract]
               formal-l1-domain:                   [CacheStoreDomainRecord]
               invariant-l1-domain:                [CacheStoreDomainRecord]
               formal-unit-base:                   [FormalProofUnitContract]
               tile-geometry-formal:               [FormalProofUnitContract]
               fused-blueprint-formal:             [FormalProofUnitContract]
               zero-shift-formal:                  [FormalProofUnitContract]
               shannon-boundary-formal:            [FormalProofUnitContract]
               cas-coherency-quint-formal:         [FormalProofUnitContract]
               shannon-open-tuning-quint-formal:   [FormalProofUnitContract]
               default-distortion-limits:          [Object]
               wave-schedule-solver:               [Object]
               default-decode-wave-spec:           [Object]
               sparse-moe-wave-spec:               [Object]
               recurrent-gdn-cow-wave-spec:        [Object]
               attention-super-prune-wave-spec:    [Object]
               cold-bitplane-stream-wave-spec:     [Object]
               packstore-async-pagein-wave-spec:   [Object]
               fused-rmsnorm-gemm:                 [Object]
               fused-rmsnorm-swiglu-ffn:           [Object]
               fused-rope-shortlist-decode:        [Object]
               formal-verified-rmsnorm-gemm:       [Object]
               apple-silicon-combat:               [Object]
               fused-sparse-moe-gate-up:           [Object]
               fused-moe-mega-prefill:             [Object]
               recurrent-gdn-cow-state:            [Object]
               epistemic-super-attention:          [Object])
       identity: 'tile-crucible/prototypes
       sealed: #t))

(define-type TileCrucibleContractsType
  (.cc (Record formal-policy-symbol:              [Type]
               formal-proof-unit:                 [Type]
               formal-gate-receipt:               [Type]
               cache-regime-symbol:               [Type]
               tile-bottleneck-symbol:            [Type]
               trial-receipt:                     [Type]
               pareto-winner:                     [Type]
               crucible-report:                   [Type]
               crystallized-winner-entry:         [Type]
               crystallized-module-artifact:      [Type]
               boundary-sync-mode-symbol:         [Type]
               migration-effect-symbol:           [Type]
               sufficient-stat-symbol:            [Type]
               wave-main-topology-symbol:         [Type]
               wave-aux-schedule-symbol:          [Type]
               failover-consistency-tier-symbol:  [Type]
               shannon-boundary-ledger:           [Type]
               epistemic-throughput-ledger:       [Type]
               distortion-risk-envelope:          [Type]
               wave-boundary-receipt:             [Type]
               wave-candidate-receipt:            [Type]
               wave-schedule-plan:                [Type]
               cross-node-failover-receipt:       [Type]
               wave-single-mode-receipt:          [Type]
               wave-boundary-comparison:          [Type]
               cross-tier-migration-trial:        [Type]
               cross-tier-uma-comparison:         [Type]
               cross-tier-residency-suite:        [Type]
               formal-cas-tier-symbol:            [Type]
               crucible-next-action-symbol:       [Type]
               crucible-mutation-hint:            [Type]
               crucible-llm-feedback:             [Type]
               gpu-tape-actuator:                 [Type]
               metal-timer-stats:                 [Type]
               platform-adaptation-receipt:       [Type]
               quiescent-hotswap-receipt:         [Type]
               calibration-capture-source-symbol: [Type]
               hardware-calibration-snapshot:     [Type]
               persisted-catalog-bundle:          [Type]
               catalog-recovery-drill-receipt:    [Type])
       identity: 'tile-crucible/contracts
       sealed: #t))

(define-type TileCrucibleScopeType
  (.cc (Record prototypes: [TileCruciblePrototypesType]
               contracts:  [TileCrucibleContractsType]
               evaluate-formal-funflow-gate!:
               [(.cc Function. inputs: [(List FormalProofUnitContract)]
                               rest: (Or Keyword DomainValueType)
                               outputs: [FormalGateReceiptContract])]
               compute-formal-unit-fingerprint:
               [(.cc Function. inputs: [FormalProofUnitContract] outputs: [String])]
               formal-cas-node-path:
               [(.cc Function. inputs: [String String] outputs: [String])]
               formal-cas-disk-hit?:
               [(.cc Function. inputs: [String Symbol String] outputs: [Bool])]
               reset-tile-formal-l1-cache!:
               [(.cc Function. inputs: [] optional: [DomainValueType] outputs: [Unit])]
               reset-tile-invariant-l1-cache!:
               [(.cc Function. inputs: [] optional: [DomainValueType] outputs: [Unit])]
               compute-cold-dram-rotation-slots:
               [(.cc Function. inputs: [CacheRegimeSymbol Symbol Integer Integer]
                               optional: [Integer Integer]
                               outputs: [PositiveInt])]
               verify-multi-tier-residency-edges?:
               [(.cc Function. inputs: [Object] outputs: [Bool])]
               verify-cow-state-evolution-invariants?:
               [(.cc Function. inputs: [Object Object] outputs: [Bool])]
               verify-tile-op-invariants:
               [(.cc Function. inputs: [Object Object]
                               rest: (Or Keyword Bool)
                               outputs: [Bool])]
               expand-tile-crucible-candidates:
               [(.cc Function. inputs: [Object]
                               rest: (Or Keyword DomainValueType (List DomainValueType))
                               outputs: [(List Object)])]
               run-tile-crucible-sweep!:
               [(.cc Function. inputs: [Object] outputs: [TileCrucibleReportContract])]
               calibrate-solver-from-crucible-report:
               [(.cc Function. inputs: [TileCrucibleReportContract]
                               optional: [SolverCalibrationStructType]
                               outputs: [SolverCalibrationStructType])]
               crucible->algorithm-verification-spec:
               [(.cc Function. inputs: [Object] outputs: [VerificationSpecContract])]
               tile-op->dsl-spec-json:
               [(.cc Function. inputs: [Object] outputs: [String])]
               crystallize-pareto-winner:
               [(.cc Function. inputs: [TileCrucibleWinnerContract Object]
                               rest: (Or Keyword Symbol)
                               outputs: [CrystallizedWinnerEntryContract])]
               crystallize-crucible-pareto-module:
               [(.cc Function. inputs: [(Or Object (List Object)) TileCrucibleReportContract]
                               rest: (Or Keyword Symbol SolverCalibrationStructType)
                               outputs: [CrystallizedModuleArtifactContract])]
               write-crystallized-pareto-module!:
               [(.cc Function. inputs: [CrystallizedModuleArtifactContract String]
                               outputs: [String])]
               validate-and-price-wave-boundary-spec:
               [(.cc Function. inputs: [DomainValueType]
                               optional: [Object]
                               outputs: [WaveBoundaryValidationReceiptContract])]
               validate-wave-boundary-json:
               [(.cc Function. inputs: [String]
                               optional: [Object]
                               outputs: [WaveBoundaryValidationReceiptContract])]
               wave-dps-ranges-hazard-free?:
               [(.cc Function. inputs: [(List (Pair Integer Integer))
                                        (List (Pair Integer Integer))
                                        (List (Pair Integer Integer))
                                        (List (Pair Integer Integer))]
                               outputs: [Bool])]
               compute-wave-relay-latency-us:
               [(.cc Function. inputs: [Integer]
                               optional: [Integer Real Real]
                               rest: (Or Keyword DomainValueType)
                               outputs: [NonNegativeReal Bool])]
               solve-wave-schedule-plan:
               [(.cc Function. inputs: [Object]
                               rest: (Or Keyword DomainValueType)
                               outputs: [WaveSchedulePlanContract])]
               validate-cross-node-failover-witness:
               [(.cc Function. inputs: [DomainValueType]
                               optional: [Object]
                               outputs: [CrossNodeFailoverReceiptContract])]
               compute-normalized-pareto-drift-bps:
               [(.cc Function. inputs: [Integer Integer]
                               rest: (Or Keyword Integer)
                               outputs: [PositiveInt])]
               wave-boundary-receipt->hash:
               [(.cc Function. inputs: [WaveBoundaryValidationReceiptContract]
                               outputs: [DomainValueType])]
               build-crucible-llm-feedback:
               [(.cc Function. inputs: [TileCrucibleReportContract]
                               optional: [SolverCalibrationStructType DomainValueType]
                               outputs: [CrucibleLlmFeedbackContract])]
               crucible-llm-feedback->json:
               [(.cc Function. inputs: [CrucibleLlmFeedbackContract]
                               outputs: [String])]
               crucible-report->llm-feedback-json:
               [(.cc Function. inputs: [TileCrucibleReportContract]
                               optional: [SolverCalibrationStructType DomainValueType]
                               outputs: [String])]
               parse-crucible-llm-feedback-json:
               [(.cc Function. inputs: [String]
                               outputs: [DomainValueType])]
               seed-real-quant-weights-u8:
               [(.cc Function. inputs: [Symbol Integer]
                               optional: [Integer]
                               outputs: [U8VectorObjType])]
               seed-real-f32-tensor-u8:
               [(.cc Function. inputs: [Integer]
                               rest: (Or Keyword DomainValueType)
                               outputs: [U8VectorObjType])]
               audit-f32-output-buffer-u8:
               [(.cc Function. inputs: [U8VectorObjType]
                               outputs: [Integer Integer Integer])]
               stage-tile-op-metal-msl:
               [(.cc Function. inputs: [Object] outputs: [String])]
               make-deterministic-mock-tape-actuator:
               [(.cc Function. inputs: []
                               rest: (Or Keyword DomainValueType)
                               outputs: [GpuTapeActuatorContract])]
               make-metal-crucible-measure-fn:
               [(.cc Function. inputs: []
                               rest: (Or Keyword DomainValueType SolverCalibrationStructType)
                               outputs: [ProcedureType ProcedureType])]
               resolve-wave-timing-preset:
               [(.cc Function. inputs: [(Or Symbol String)]
                               outputs: [DomainValueType])]
               measure-operator-wave-boundary!:
               [(.cc Function. inputs: [Object BoundarySyncModeSymbol]
                               rest: (Or Keyword DomainValueType)
                               outputs: [WaveSingleModeReceiptContract])]
               compare-wave-boundary-modes!:
               [(.cc Function. inputs: []
                               optional: [Object]
                               rest: (Or Keyword DomainValueType)
                               outputs: [WaveBoundaryComparisonReportContract])]
               compare-cross-tier-residency-migration!:
               [(.cc Function. inputs: [Object]
                               rest: (Or Keyword DomainValueType)
                               outputs: [CrossTierUmaComparisonReportContract])]
               compare-cross-tier-uma-migration!:
               [(.cc Function. inputs: []
                               optional: [Object]
                               rest: (Or Keyword DomainValueType)
                               outputs: [CrossTierUmaComparisonReportContract])]
               compare-cold-bitplane-stream-migration!:
               [(.cc Function. inputs: []
                               optional: [Object]
                               rest: (Or Keyword DomainValueType)
                               outputs: [CrossTierUmaComparisonReportContract])]
               compare-packstore-async-pagein-migration!:
               [(.cc Function. inputs: []
                               optional: [Object]
                               rest: (Or Keyword DomainValueType)
                               outputs: [CrossTierUmaComparisonReportContract])]
               compare-all-cross-tier-migrations!:
               [(.cc Function. inputs: []
                               rest: (Or Keyword DomainValueType)
                               outputs: [CrossTierResidencySuiteReportContract])]
               wave-boundary-comparison->hash:
               [(.cc Function. inputs: [WaveBoundaryComparisonReportContract]
                               outputs: [DomainValueType])]
               wave-boundary-comparison->json:
               [(.cc Function. inputs: [WaveBoundaryComparisonReportContract]
                               outputs: [String])]
               cross-tier-uma-comparison->hash:
               [(.cc Function. inputs: [CrossTierUmaComparisonReportContract]
                               outputs: [DomainValueType])]
               cross-tier-uma-comparison->json:
               [(.cc Function. inputs: [CrossTierUmaComparisonReportContract]
                               outputs: [String])]
               cross-tier-residency-suite->hash:
               [(.cc Function. inputs: [CrossTierResidencySuiteReportContract]
                               outputs: [DomainValueType])]
               cross-tier-residency-suite->json:
               [(.cc Function. inputs: [CrossTierResidencySuiteReportContract]
                               outputs: [String])]
               crucible-hardware-from-machine:
               [(.cc Function. inputs: []
                               optional: [(Or Symbol String Object)]
                               outputs: [AcceleratorProfileContract])]
               crystallize-crucible->machine-profile:
               [(.cc Function. inputs: [(Or Object (List Object)) TileCrucibleReportContract]
                               rest: (Or Keyword DomainValueType)
                               outputs: [MachineProfileContract])]
               run-crucible-platform-adaptation!:
               [(.cc Function. inputs: [Object]
                               rest: (Or Keyword DomainValueType)
                               outputs: [PlatformAdaptationReceiptContract])]
               hotswap-crucible-adaptation-at-quiescent-epoch!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorHandleType
                                        PlatformAdaptationReceiptContract]
                               rest: (Or Keyword DomainValueType)
                               outputs: [CrucibleQuiescentHotswapReceiptContract])]
               run-and-hotswap-crucible-platform!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorHandleType Object]
                               rest: (Or Keyword DomainValueType)
                               outputs: [CrucibleQuiescentHotswapReceiptContract])]
               capture-hardware-wave-and-tier-calibration!:
               [(.cc Function. inputs: []
                               rest: (Or Keyword DomainValueType)
                               outputs: [HardwareCalibrationSnapshotContract])]
               hardware-calibration-snapshot->hash:
               [(.cc Function. inputs: [HardwareCalibrationSnapshotContract]
                               outputs: [DomainValueType])]
               hardware-calibration-snapshot->json:
               [(.cc Function. inputs: [HardwareCalibrationSnapshotContract]
                               outputs: [String])]
               write-hardware-calibration-snapshot!:
               [(.cc Function. inputs: [HardwareCalibrationSnapshotContract String]
                               outputs: [String])]
               load-hardware-calibration-snapshot:
               [(.cc Function. inputs: [String]
                               outputs: [HardwareCalibrationSnapshotContract])]
               apply-calibration-snapshot->machine-profile:
               [(.cc Function. inputs: [HardwareCalibrationSnapshotContract]
                               rest: (Or Keyword DomainValueType (List String))
                               outputs: [MachineProfileContract])]
               persist-crystallized-catalog-bundle!:
               [(.cc Function. inputs: [(List PlatformAdaptationReceiptContract) String]
                               rest: (Or Keyword DomainValueType)
                               outputs: [PersistedCatalogBundleContract])]
               load-persisted-catalog->machine-profile:
               [(.cc Function. inputs: [String]
                               rest: (Or Keyword DomainValueType)
                               outputs: [MachineProfileContract])]
               verify-machine-catalog-parity?:
               [(.cc Function. inputs: [Object Object]
                               outputs: [Bool])]
               hot-recover-quiescent-coordinator-from-bundle!:
               [(.cc Function. inputs: [QuiescentCatalogCoordinatorHandleType String]
                               rest: (Or Keyword DomainValueType)
                               outputs: [DomainValueType])]
               run-crystallized-cold-and-hot-recovery-drill!:
               [(.cc Function. inputs: [String]
                               rest: (Or Keyword DomainValueType)
                               outputs: [CatalogRecoveryDrillReceiptContract])])
       identity: 'tile-crucible/scope
       sealed: #t))
