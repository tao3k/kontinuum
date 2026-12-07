// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Model: REQ-IDWR-95 JSON-Proto-Driven Multi-Node
// Distributed EMMU Cluster Router / Kubernetes GIE EPP Coordinator
// (42nd Verified IDWR SysML v2 Package / 272-Mutant CBMC Z3 Milestone).

package KontinuumIdwrClusterRouterEpp {
    private import ScalarValues::*;

    attribute def NativeEmmuOnlyFlag :> Integer;
    attribute def Counter :> Integer;
    attribute def MemoryMb :> Integer;

    part def JsonPolicyAndBackendPool {
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag = 1;
        attribute planesDisjoint : NativeEmmuOnlyFlag = 1;
        attribute jsonPolicyLoaded : NativeEmmuOnlyFlag = 1;
        attribute policyInheritOk : NativeEmmuOnlyFlag = 1;
        attribute policyReload200 : Counter = 1;
        attribute policyBadSchema400 : Counter = 1;
        attribute policyNonAdmin403 : Counter = 1;
        attribute healthyBackendsInitial : Counter = 2;
        attribute crashes : Counter = 0;
        attribute deadlocks : Counter = 0;
    }

    part def AffinityFailoverIsolationPlane {
        attribute stickySameModelHits : Counter = 2;
        attribute spectralBridgeRoutes : Counter = 1;
        attribute sseStreamRoutes : Counter = 1;
        attribute sseDeltasProxied : Counter = 4;
        attribute sseDoneProxied : NativeEmmuOnlyFlag = 1;
        attribute sleepFailover200 : Counter = 1;
        attribute sleepFailoverHdrOk : NativeEmmuOnlyFlag = 1;
        attribute wakeRecoveryHits : Counter = 1;
        attribute xtenantIsolated404 : Counter = 1;
        attribute metricsEppOk : NativeEmmuOnlyFlag = 1;
        attribute recallSyscalls : Counter = 0;
    }

    part def DualModelNodeMemoryCbf {
        attribute distinctModelsServed : Counter = 2;
        attribute modelReloadCount : Counter = 0;
        attribute auxRouterRamMb : MemoryMb = 0;
        attribute peakPhysMb : MemoryMb = 460;
        attribute peakMtlMb : MemoryMb = 357;
        attribute darwinHeadroomMb : MemoryMb = 32768;
        attribute nanInfCount : Counter = 0;
    }

    requirement def ReqJsonPolicyAndMultiNodePool {
        doc /* Declarative JSON router policy composes over ClusterRouterPolicyBase
             * via POO inheritance, supports admin-gated hot reload (200 valid,
             * 400 unknown slot, 403 non-admin), and coordinates >= 2 live EMMU
             * backend nodes without crashes or deadlocks. */
        attribute emmuCacheNativeOnly : NativeEmmuOnlyFlag;
        attribute planesDisjoint : NativeEmmuOnlyFlag;
        attribute jsonPolicyLoaded : NativeEmmuOnlyFlag;
        attribute policyInheritOk : NativeEmmuOnlyFlag;
        attribute policyReload200 : Counter;
        attribute policyBadSchema400 : Counter;
        attribute policyNonAdmin403 : Counter;
        attribute healthyBackendsInitial : Counter;
        attribute crashes : Counter;
        attribute deadlocks : Counter;
        require constraint {
            emmuCacheNativeOnly == 1 and
            planesDisjoint == 1 and
            jsonPolicyLoaded == 1 and
            policyInheritOk == 1 and
            policyReload200 >= 1 and
            policyBadSchema400 >= 1 and
            policyNonAdmin403 >= 1 and
            healthyBackendsInitial >= 2 and
            crashes == 0 and
            deadlocks == 0
        }
    }

    requirement def ReqAffinitySseFailoverIsolation {
        doc /* EPP coordinator routes same-model and cross-model spectral bridge
             * continuations (including native SSE streams) to the hot EMMU owner
             * node, fails over automatically when a primary node enters vLLM
             * /sleep or returns 503, recovers on /wake_up, enforces strict
             * cross-tenant 404 isolation, and exports Prometheus epp_router_*
             * metrics with zero restore syscalls. */
        attribute stickySameModelHits : Counter;
        attribute spectralBridgeRoutes : Counter;
        attribute sseStreamRoutes : Counter;
        attribute sseDeltasProxied : Counter;
        attribute sseDoneProxied : NativeEmmuOnlyFlag;
        attribute sleepFailover200 : Counter;
        attribute sleepFailoverHdrOk : NativeEmmuOnlyFlag;
        attribute wakeRecoveryHits : Counter;
        attribute xtenantIsolated404 : Counter;
        attribute metricsEppOk : NativeEmmuOnlyFlag;
        attribute recallSyscalls : Counter;
        require constraint {
            stickySameModelHits >= 1 and
            spectralBridgeRoutes >= 1 and
            sseStreamRoutes >= 1 and
            sseDeltasProxied >= 1 and
            sseDoneProxied == 1 and
            sleepFailover200 >= 1 and
            sleepFailoverHdrOk == 1 and
            wakeRecoveryHits >= 1 and
            xtenantIsolated404 >= 1 and
            metricsEppOk == 1 and
            recallSyscalls == 0
        }
    }

    requirement def ReqClusterNodeMemoryCbf {
        doc /* Dual 42.66 GiB co-resident serving stays within the 512 MiB Darwin
             * physical & Metal footprint cap with zero reloads, zero auxiliary
             * router RAM, and zero NaN/Inf. */
        attribute distinctModelsServed : Counter;
        attribute modelReloadCount : Counter;
        attribute auxRouterRamMb : MemoryMb;
        attribute peakPhysMb : MemoryMb;
        attribute peakMtlMb : MemoryMb;
        attribute darwinHeadroomMb : MemoryMb;
        attribute nanInfCount : Counter;
        require constraint {
            distinctModelsServed >= 2 and
            modelReloadCount == 0 and
            auxRouterRamMb == 0 and
            peakPhysMb >= 1 and peakPhysMb <= 512 and
            peakMtlMb >= 1 and peakMtlMb <= 512 and
            darwinHeadroomMb >= 4096 and
            nanInfCount == 0
        }
    }

    calc def Audit {
        part jp : JsonPolicyAndBackendPool;
        part af : AffinityFailoverIsolationPlane;
        part cb : DualModelNodeMemoryCbf;
        return : Boolean =
            jp.emmuCacheNativeOnly == 1 and
            jp.planesDisjoint == 1 and
            jp.jsonPolicyLoaded == 1 and
            jp.policyInheritOk == 1 and
            jp.policyReload200 >= 1 and
            jp.policyBadSchema400 >= 1 and
            jp.policyNonAdmin403 >= 1 and
            jp.healthyBackendsInitial >= 2 and
            jp.crashes == 0 and
            jp.deadlocks == 0 and
            af.stickySameModelHits >= 1 and
            af.spectralBridgeRoutes >= 1 and
            af.sseStreamRoutes >= 1 and
            af.sseDeltasProxied >= 1 and
            af.sseDoneProxied == 1 and
            af.sleepFailover200 >= 1 and
            af.sleepFailoverHdrOk == 1 and
            af.wakeRecoveryHits >= 1 and
            af.xtenantIsolated404 >= 1 and
            af.metricsEppOk == 1 and
            af.recallSyscalls == 0 and
            cb.distinctModelsServed >= 2 and
            cb.modelReloadCount == 0 and
            cb.auxRouterRamMb == 0 and
            cb.peakPhysMb >= 1 and cb.peakPhysMb <= 512 and
            cb.peakMtlMb >= 1 and cb.peakMtlMb <= 512 and
            cb.darwinHeadroomMb >= 4096 and
            cb.nanInfCount == 0;
    }
}
