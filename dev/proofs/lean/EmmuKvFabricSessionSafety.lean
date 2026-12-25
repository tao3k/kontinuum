-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Modular Umbrella for Single-Authority Epistemic Fabric Session,
-- Zero-Raw-Mutex Storage/Transport, and Atomic Epoch-Ledger Convergence.
--
-- Decomposed into 3 cohesive submodules (< 320 LOC each) under `EmmuKvFabricSession/`:
--   1. `EmmuKvFabricSession.ComponentGuards`                      (Sections A-E)
--   2. `EmmuKvFabricSession.StateAndInvariant`                    (Section F1)
--   3. `EmmuKvFabricSession.TraceMonotonicityAndIrreversibility`  (Section F2 + CodeContract)

import EmmuKvFabricSession.ComponentGuards
import EmmuKvFabricSession.StateAndInvariant
import EmmuKvFabricSession.TraceMonotonicityAndIrreversibility
