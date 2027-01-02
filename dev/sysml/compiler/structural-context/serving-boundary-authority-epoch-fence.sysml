/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural Architecture: Strict Serving-Boundary Authority and
 * Monotonic Positive-Epoch Cancellation Fencing.
 */
package ServingBoundaryAuthorityEpochFence {
    private import ScalarValues::*;

    part def PositiveEpochCancellationFence {
        attribute minValidEpoch : Integer = 1;
        attribute wildcardCancelSentinels : Integer = 0;
        attribute unversionedCancelVerbs : Integer = 0;
        attribute failClosedOnNonPositive : Boolean = true;
    }

    part def GatewayConfigSingleAuthority {
        attribute configSnapshotSlot : String = "atomic-box:delimited-gateway-config-snapshot";
        attribute globalFallbackSnapshotBoxes : Integer = 0;
        attribute failClosedWithoutGateway : Boolean = true;
    }

    part def PortableDeviceCacheAuthority {
        attribute canonicalPrefix : String = "cir-device-cache";
        attribute runtimeEntrySlot : String = "device-cache";
        attribute backendSpecificAliasExports : Integer = 0;
        attribute exactOnceReleaseCas : Boolean = true;
    }

    part def ServingBoundaryAuthorityClosure {
        part epochFence : PositiveEpochCancellationFence;
        part gatewayConfig : GatewayConfigSingleAuthority;
        part deviceCache : PortableDeviceCacheAuthority;
        attribute acyclicDagSccs : Integer = 0;
    }
}
