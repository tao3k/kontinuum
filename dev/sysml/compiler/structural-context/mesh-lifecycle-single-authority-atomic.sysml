/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural Architecture: Single-Authority Atomic Mesh Lifecycle
 * and Cluster Router State (Zero Dual-Write Legacy Shadow Boxes).
 */
package MeshLifecycleSingleAuthorityAtomic {
    private import ScalarValues::*;

    part def ClusterRouterAtomicPlane {
        attribute policySnapshotAtomic : String = "atomic-box:(policy . version)";
        attribute lastHealthyAtomic : String = "atomic-fxbox:nonneg";
        attribute lastSleepingAtomic : String = "atomic-fxbox:nonneg";
        attribute stateMigrationsAtomic : String = "atomic-fxbox:monotonic";
        attribute shadowBoxCount : Integer = 0;
    }

    part def GatewayLifecycleSharedAtomicPlane {
        attribute sleepWordAtomic : String = "atomic-fxbox:{0,1,2}";
        attribute sleep503Atomic : String = "atomic-fxbox:monotonic";
        attribute tenantInflight503Atomic : String = "atomic-fxbox:monotonic";
        attribute responsesSeqAtomic : String = "atomic-fxbox:monotonic";
        attribute responsesHitsAtomic : String = "atomic-fxbox:monotonic";
        attribute responsesMissesAtomic : String = "atomic-fxbox:monotonic";
        attribute responsesCrossModelAtomic : String = "atomic-fxbox:monotonic";
        attribute stateHandoffProtoAtomic : String = "atomic-box:protocol";
        attribute stateExportsAtomic : String = "atomic-fxbox:monotonic";
        attribute stateImportsAtomic : String = "atomic-fxbox:monotonic";
        attribute stateTamper409Atomic : String = "atomic-fxbox:monotonic";
        attribute shadowBoxCount : Integer = 0;
    }

    part def MeshSingleAuthorityClosure {
        part routerPlane : ClusterRouterAtomicPlane;
        part lifecyclePlane : GatewayLifecycleSharedAtomicPlane;
        attribute excisedShadowBoxes : Integer = 18;
        attribute acyclicDagSccs : Integer = 0;
    }
}
