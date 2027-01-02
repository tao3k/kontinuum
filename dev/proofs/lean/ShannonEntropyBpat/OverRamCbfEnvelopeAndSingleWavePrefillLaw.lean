-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Modular Umbrella for `OverRamCbfEnvelopeAndSingleWavePrefillLaw`
-- (`Kontinuum.ShannonEntropyBpat.OverRamCbfEnvelopeAndSingleWavePrefillLaw`).
--
-- Decomposed into 3 cohesive submodules (< 450 LOC each) under
-- `ShannonEntropyBpat/OverRamCbfEnvelope/`:
--   1. `CoreCbfPrefillAndRoi`               (Sections 1-5:   C3, OR-CBF-1, OR-PF-2, OR-ROI-3, LeanPoo POO)
--   2. `DirectNocacheGroupedGemmAndTier2Ring` (Sections 5b-10: F_NOCACHE CBF, 1-CB GG, SMH-2g/2h, Tier-2 ring)
--   3. `MtpKvSyncCooldownAndFreeFill`       (Sections 11-13: multi-bonus KV, cooldown stash, SMH-6a/6c/10b)

import ShannonEntropyBpat.OverRamCbfEnvelope.CoreCbfPrefillAndRoi
import ShannonEntropyBpat.OverRamCbfEnvelope.DirectNocacheGroupedGemmAndTier2Ring
import ShannonEntropyBpat.OverRamCbfEnvelope.MtpKvSyncCooldownAndFreeFill
