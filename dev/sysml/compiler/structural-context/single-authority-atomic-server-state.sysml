// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumSingleAuthorityAtomicServerState {
    doc /* Structural contract for Single-Authority Atomic Server State & Legacy
           Shadow-Box Excision across `server/http-plane/features/delimited-gateway/` and `server/http-plane/features/cluster-gateway/`. */

    private import ScalarValues::*;

    attribute def SingleAuthoritySlotCount :> Integer;
    attribute def LegacyShadowCopies :> Integer;

    part def DelimitedControlAtomicPlane {
        attribute atomicSlots : SingleAuthoritySlotCount = 10;
        attribute legacyShadowBoxes : LegacyShadowCopies = 0;
    }

    part def ClusterTrafficGovernanceAtomicPlane {
        attribute atomicCounters : SingleAuthoritySlotCount = 7;
        attribute legacyShadowBoxes : LegacyShadowCopies = 0;
        attribute bidirectionalSyncHacks : LegacyShadowCopies = 0;
    }

    part def MeshGatewayImmutableSnapshotPlane {
        attribute atomicSnapshotSlot : SingleAuthoritySlotCount = 1;
        attribute legacyStatsVecMirror : LegacyShadowCopies = 0;
    }

    part def ClusterRouterEppAtomicCursorPlane {
        attribute atomicCursorSlot : SingleAuthoritySlotCount = 1;
        attribute legacyCursorBox : LegacyShadowCopies = 0;
    }

    part def SingleAuthorityServerClosure {
        part delimitedControl : DelimitedControlAtomicPlane;
        part trafficGovernance : ClusterTrafficGovernanceAtomicPlane;
        part meshGateway : MeshGatewayImmutableSnapshotPlane;
        part routerEpp : ClusterRouterEppAtomicCursorPlane;
        attribute totalHardGates : Integer = 51;
    }
}
