-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Modular Umbrella for `PrefillRooflineAndDecodeVelocitySafety`
-- (`Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity`, Sections 1-61).
--
-- Decomposed into 8 cohesive submodules (< 450 LOC each) under `Wavefront/PrefillRoofline/`:
--   1. `CoreGroupedGemmOoppAndRouter`              (Sections 1-10)
--   2. `DflashDiffusionSplitKAndVerifyTiles`       (Sections 11-23)
--   3. `InRamPrewarmAndFeatureModuleGraph`         (Sections 24-33)
--   4. `SidecarMtpOoppSinkAndOpenRecursion`        (Sections 34-40)
--   5. `FourStratumCbfAndFisherWaterfill`          (Sections 41-47)
--   6. `AdaptiveScaleInvarianceAndRecurrentPrewarm`(Sections 48-53)
--   7. `ServerPuritySoftcapAndSplitKMerge`         (Sections 54-57)
--   8. `ElasticVmmColdBytePruningAndTrident`       (Sections 58-61)

import Wavefront.PrefillRoofline.CoreGroupedGemmOoppAndRouter
import Wavefront.PrefillRoofline.DflashDiffusionSplitKAndVerifyTiles
import Wavefront.PrefillRoofline.InRamPrewarmAndFeatureModuleGraph
import Wavefront.PrefillRoofline.SidecarMtpOoppSinkAndOpenRecursion
import Wavefront.PrefillRoofline.FourStratumCbfAndFisherWaterfill
import Wavefront.PrefillRoofline.AdaptiveScaleInvarianceAndRecurrentPrewarm
import Wavefront.PrefillRoofline.ServerPuritySoftcapAndSplitKMerge
import Wavefront.PrefillRoofline.ElasticVmmColdBytePruningAndTrident
