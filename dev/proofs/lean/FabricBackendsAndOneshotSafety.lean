-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Modular Umbrella for Hardware-Backend, SRFI-226/230, Zero-GC Staging & EMUU-KV Proofs
-- (34 Sections, 43 Paper-Grounded Constructive `AlgorithmicRefutation` Disproofs).
--
-- Decomposed into 5 cohesive domain submodules (< 450 LOC each) under `FabricBackends/`:
--   1. `FabricBackends.HardwareAndOneshotCore`            (Sections 1-5,   Refutations #1-#10)
--   2. `FabricBackends.FederationAndRooflineSafety`       (Sections 6-11,  Refutations #11-#22)
--   3. `FabricBackends.ClusterBatchAndRxRehydrationSafety` (Sections 12-23, Refutations #23-#32)
--   4. `FabricBackends.ZeroCopyArenaAndDirectTxSafety`    (Sections 24-29, Refutations #33-#38)
--   5. `FabricBackends.RelayLoopbackAndHashSafety`        (Sections 30-34, Refutations #39-#43)

import FabricBackends.HardwareAndOneshotCore
import FabricBackends.FederationAndRooflineSafety
import FabricBackends.ClusterBatchAndRxRehydrationSafety
import FabricBackends.ZeroCopyArenaAndDirectTxSafety
import FabricBackends.RelayLoopbackAndHashSafety
