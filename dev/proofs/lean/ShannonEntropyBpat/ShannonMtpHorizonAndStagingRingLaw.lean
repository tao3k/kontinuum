-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Modular Umbrella for `ShannonMtpHorizonAndStagingRingLaw` (`SMH-1` .. `SMH-11c`)
-- (`Kontinuum.ShannonEntropyBpat.ShannonMtpHorizonAndStagingRingLaw`).
--
-- Decomposed into 3 cohesive submodules (< 450 LOC each) under
-- `ShannonEntropyBpat/ShannonMtpHorizon/`:
--   1. `CensoredSurvivalAndThreeTensorStaging` (Sections 1-5:   censored survival, 3-tensor staging, Tier-2 ring)
--   2. `TileQuantumTurnAdmissionAndProofObject`(Sections 5b-6:  M=4 tile quantum, turn admission, LeanPoo POO)
--   3. `AffinePiecewiseAndDirectUsHorizon`     (Sections 6b-8:  affine, piecewise M=2/M=4, direct-us & spine-tip)

import ShannonEntropyBpat.ShannonMtpHorizon.CensoredSurvivalAndThreeTensorStaging
import ShannonEntropyBpat.ShannonMtpHorizon.TileQuantumTurnAdmissionAndProofObject
import ShannonEntropyBpat.ShannonMtpHorizon.AffinePiecewiseAndDirectUsHorizon
