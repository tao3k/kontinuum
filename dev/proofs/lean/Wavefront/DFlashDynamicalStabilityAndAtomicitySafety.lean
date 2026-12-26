-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Modular Umbrella for `DFlashDynamicalStabilityAndAtomicitySafety`
-- (`Kontinuum.Wavefront.DFlashDynamicalStabilityAndAtomicitySafety`).
--
-- Decomposed into 3 cohesive submodules (< 450 LOC each) under
-- `Wavefront/DFlashDynamicalStability/`:
--   1. `CoreStabilityRebaseAndBreakerAtomicity` (ADS-DF-1..4, DF-5, CB-ATOM-1..3 & refutations)
--   2. `TapFreshnessShortlistAndPrefillGround`  (ADS-DF-4b, ADS-SPEC-1..2, DF-6..11 & refutations)
--   3. `CooldownParityAndContiguityClosure`     (single-authority cooldown, cap parity, KV contiguity)

import Wavefront.DFlashDynamicalStability.CoreStabilityRebaseAndBreakerAtomicity
import Wavefront.DFlashDynamicalStability.TapFreshnessShortlistAndPrefillGround
import Wavefront.DFlashDynamicalStability.CooldownParityAndContiguityClosure
