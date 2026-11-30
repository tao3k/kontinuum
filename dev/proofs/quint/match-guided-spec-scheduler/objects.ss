;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export MatchGuidedSpecSchedulerDescriptor)

(.def MatchGuidedSpecSchedulerDescriptor
  model-id: 'match-guided-spec-scheduler
  spec-file: "dev/proofs/quint/match-guided-spec-scheduler/match_guided_spec_scheduler.qnt"
  adversarial-file: "dev/proofs/quint/match-guided-spec-scheduler/match_guided_spec_scheduler_adversarial.qnt"
  invariants: '(invZeroWasteOnZeroMatch
                invMatchConfidenceCapped
                invWaveBudgetBounded
                invSlaRooflineProtected
                invPreStageTenantIsolated
                invPrefill0UlpOptimal
                invExactSlabConservation
                invZeroLeakWhenDrained))
