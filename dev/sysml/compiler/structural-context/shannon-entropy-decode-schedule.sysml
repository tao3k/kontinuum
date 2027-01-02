// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumShannonEntropyDecodeSchedule {
    doc /* Structural contract for Shannon Predictive Entropy-Governed Decode &
           Speculative Scheduling Closure across `runtime/decode/` and
           `server/scheduler-plane/features/speculative-cascade/`. */

    private import ScalarValues::*;

    attribute def SlotCount :> Integer;
    attribute def LegacyShackleCount :> Integer;

    part def DecodeBackendSurface {
        attribute activeCallbackSlots : SlotCount = 8;
        attribute selfDraftTombstoneSlots : LegacyShackleCount = 0;
    }

    part def EntropyGovernorDecodeLoopSurface {
        attribute liveGovernorEmbedded : Boolean = true;
        attribute perWaveBpatObserved : Boolean = true;
        attribute coldProbeGated : Boolean = true;
    }

    part def ModeSelectorMaxwellSurface {
        attribute maxwellObserverGateWired : Boolean = true;
        attribute rooflineRidgeCapBranches : LegacyShackleCount = 0;
    }

    part def SpecDraftProviderRegistrySurface {
        attribute failClosedOnPurgedKinds : Boolean = true;
        attribute purgedExternalAllowed : LegacyShackleCount = 0;
        attribute purgedTopkTreeAllowed : LegacyShackleCount = 0;
        attribute liveMetricSlots : SlotCount = 15;
    }

    part def ShannonEntropyDecodeScheduleClosure {
        part decodeBackend : DecodeBackendSurface;
        part entropyLoop : EntropyGovernorDecodeLoopSurface;
        part modeSelector : ModeSelectorMaxwellSurface;
        part providerRegistry : SpecDraftProviderRegistrySurface;
        attribute totalHardGates : Integer = 52;
    }
}
