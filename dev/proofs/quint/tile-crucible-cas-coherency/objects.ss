;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export TileCrucibleCasCoherencyDescriptor
        TileCrucibleCasCoherencyFunflow)

(.def TileCrucibleCasCoherencyDescriptor
  model-id: 'tile-crucible-cas-coherency
  spec-file: "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency.qnt"
  adversarial-file: "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency_adversarial.qnt"
  invariants: '(invAsymmetricTestIsolation
                invProofMutationForcesReverify
                invEpochFenceMonotonicNoStaleL1
                invCrashAtomicL2NoTornReceipt
                invStageBPremiseBridgeFailClosed
                invPlatformPromotionCertified
                invPinnedWaveZeroMidTurnTear
                invThinkAndToolCloseFirewall
                invShadowBaseGenAndJitterGate
                invZeroWeightReloadMonotonicRollback))

(def TileCrucibleCasCoherencyFunflow
  (make-formal-proof-funflow
    identity: 'tile-crucible-cas-coherency
    scope-paths: '("kernel/tile-crucible/formal-cas.ss"
                   "kernel/tile-crucible/crucible.ss"
                   "kernel/tile-crucible/crystallize.ss"
                   "kernel/tile-crucible/hardware-timing.ss"
                   "kernel/tile-crucible/platform-bridge.ss"
                   "runtime/evolution/quiescent-catalog-swap.ss"
                   "server/http-plane/tile-crucible-serving.ss")
    quint-spec: "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency.qnt"
    quint-adversarial: "dev/proofs/quint/tile-crucible-cas-coherency/tile_crucible_cas_coherency_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/TileGeometrySoundness.lean"
                   "dev/proofs/lean/FusedBlueprintDpsSoundness.lean"
                   "dev/proofs/lean/ZeroShiftAndNarrowMmaSoundness.lean")))
