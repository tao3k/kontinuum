// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumDistributedTreeRaceAndCpuSpec {
    private import ScalarValues::*;

    /* Unified Cross-Backend ModelSpec Graph IR (Metal + CPU)
     * & Cross-Node Distributed Parallel SRFI-226/230 Tree-Race with Mid-Flight
     * Remote Cancellation and O(1) Zombie COW Slab Reclamation over
     * `:std/ensemble/network`. */

    part def CrossBackendSpecContract {
        attribute metalDrivenByModelSpec : Boolean;
        attribute cpuDrivenByModelSpec : Boolean;
        attribute sameTopologyDigest : Boolean;
        attribute cpuMetal0UlpParity : Boolean;
        attribute liveServeFastMpsActive : Boolean;
        attribute liveServeAuditZeroDowngrade : Boolean;
    }

    part def DistributedTreeRaceContract {
        attribute workerNodeCount : Integer;
        attribute remoteTransportEncrypted : Boolean;
        attribute auditShardCustodyEnforced : Boolean;
        attribute uniqueCoordinatorCasWinner : Boolean;
        attribute losingWorkersCancelledMidFlight : Boolean;
        attribute totalRemoteLiveSlabsAfterFinish : Integer;
        attribute zeroThreadSleep : Boolean;
    }

    calc def DistributedRaceAndCpuSpecAdmitted {
        in metalSpec : Boolean;
        in cpuSpec : Boolean;
        in sameDigest : Boolean;
        in parity0Ulp : Boolean;
        in fastMpsLive : Boolean;
        in auditSafe : Boolean;
        in workerNodes : Integer;
        in tlsUcan : Boolean;
        in auditCustody : Boolean;
        in uniqueWinner : Boolean;
        in losersCancelled : Boolean;
        in remoteSlabsDone : Integer;
        in zeroSleep : Boolean;
        return ok : Boolean =
            metalSpec
            and cpuSpec
            and sameDigest
            and parity0Ulp
            and fastMpsLive
            and auditSafe
            and (workerNodes >= 2)
            and tlsUcan
            and auditCustody
            and uniqueWinner
            and losersCancelled
            and (remoteSlabsDone == 0)
            and zeroSleep;
    }

    part def DistributedRaceAndCpuSpecBoundary {
        part crossBackend : CrossBackendSpecContract {
            attribute redefines metalDrivenByModelSpec = true;
            attribute redefines cpuDrivenByModelSpec = true;
            attribute redefines sameTopologyDigest = true;
            attribute redefines cpuMetal0UlpParity = true;
            attribute redefines liveServeFastMpsActive = true;
            attribute redefines liveServeAuditZeroDowngrade = true;
        }
        part distributedRace : DistributedTreeRaceContract {
            attribute redefines workerNodeCount = 2;
            attribute redefines remoteTransportEncrypted = true;
            attribute redefines auditShardCustodyEnforced = true;
            attribute redefines uniqueCoordinatorCasWinner = true;
            attribute redefines losingWorkersCancelledMidFlight = true;
            attribute redefines totalRemoteLiveSlabsAfterFinish = 0;
            attribute redefines zeroThreadSleep = true;
        }
        attribute admitted : Boolean = DistributedRaceAndCpuSpecAdmitted(
            crossBackend.metalDrivenByModelSpec,
            crossBackend.cpuDrivenByModelSpec,
            crossBackend.sameTopologyDigest,
            crossBackend.cpuMetal0UlpParity,
            crossBackend.liveServeFastMpsActive,
            crossBackend.liveServeAuditZeroDowngrade,
            distributedRace.workerNodeCount,
            distributedRace.remoteTransportEncrypted,
            distributedRace.auditShardCustodyEnforced,
            distributedRace.uniqueCoordinatorCasWinner,
            distributedRace.losingWorkersCancelledMidFlight,
            distributedRace.totalRemoteLiveSlabsAfterFinish,
            distributedRace.zeroThreadSleep
        );
    }
}
