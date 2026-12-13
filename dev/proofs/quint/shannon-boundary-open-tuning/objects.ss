;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export ShannonBoundaryOpenTuningDescriptor
        ShannonBoundaryOpenTuningFunflow)

(.def ShannonBoundaryOpenTuningDescriptor
  model-id: 'shannon-boundary-open-tuning
  spec-file: "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning.qnt"
  adversarial-file: "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning_adversarial.qnt"
  invariants: '(invZeroSilentCrossTierCut
                invStatefulCowNeverFusedInRegister
                invMegakernelCodebookCeiling
                invSufficientStatConservesInfo
                invAntiPreemptNoSmContention
                invRewardHackingUlpAndLnZBlocked
                invRewardHackingTtftAndVsyncBlocked
                invMarlinDonorRequiresCutAndGrant
                invDisjointMConeNoCausalOverlap
                invEpochCasAndQuiescentCoherency))

(def ShannonBoundaryOpenTuningFunflow
  (make-formal-proof-funflow
    identity: 'shannon-boundary-open-tuning
    scope-paths: '("kernel/tile-crucible/wave-boundary.ss"
                   "kernel/tile-crucible/llm-feedback.ss"
                   "kernel/tile-crucible/crucible.ss"
                   "server/scheduler-plane/crucible-cadence-stage.ss"
                   "server/http-plane/tile-crucible-serving.ss")
    quint-spec: "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning.qnt"
    quint-adversarial: "dev/proofs/quint/shannon-boundary-open-tuning/shannon_boundary_open_tuning_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/ShannonBoundaryCapacityAndAntiHackingSafety.lean"
                   "dev/proofs/lean/FusedTileOpBlueprintAndLinearDpsSafety.lean")))
