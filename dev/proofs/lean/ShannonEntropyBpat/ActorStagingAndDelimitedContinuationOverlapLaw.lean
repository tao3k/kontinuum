-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Modular Umbrella for `ActorStagingAndDelimitedContinuationOverlapLaw`
-- (`Kontinuum.ShannonEntropyBpat.ActorStagingAndDelimitedContinuationOverlapLaw`).
--
-- Decomposed into 3 cohesive submodules (< 450 LOC each) under
-- `ShannonEntropyBpat/ActorStagingOverlap/`:
--   1. `CoreFanoutAndVisibility`             (Sections 1-4:  C3, adaptive fan-out, acq/rel, QSBR)
--   2. `ContinuationProofObjectAndNmBridge`  (Sections 5-9:  one-shot continuation, LeanPoo POO, N:M bridge)
--   3. `LookaheadSecondChanceAndNvmeLaw`     (Sections 10-13: lookahead, second-chance credits, 1-MiB stripe)

import ShannonEntropyBpat.ActorStagingOverlap.CoreFanoutAndVisibility
import ShannonEntropyBpat.ActorStagingOverlap.ContinuationProofObjectAndNmBridge
import ShannonEntropyBpat.ActorStagingOverlap.LookaheadSecondChanceAndNvmeLaw
