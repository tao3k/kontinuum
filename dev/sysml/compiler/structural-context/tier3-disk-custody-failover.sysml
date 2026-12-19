// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Custody-Isolated Cross-Process Tier-3 Shared-Disk
// Warm KV Failover (`dev/sysml/compiler/structural-context/tier3-disk-custody-failover.sysml`).

package KontinuumTier3DiskCustodyFailover {
  private import ScalarValues::*;

  part def Tier3CustodyDomainKey {
    attribute modelName : String;
    attribute backendName : String;
    attribute weightDtype : String;
    attribute kvDtype : String;
    attribute linearMode : String;      // "audit" | "fast"
    attribute linear0ulp : Boolean;
    attribute compositeScopeKey : String;
  }

  part def SharedDiskSlabRecord {
    attribute sha256Verified : Boolean;
    attribute headerValid : Boolean;
    attribute writtenByAtomicRename : Boolean;
    attribute peerDiscovered : Boolean;
  }

  part def WarmFailoverCluster {
    part domainKey : Tier3CustodyDomainKey;
    part slabRecord : SharedDiskSlabRecord;
    attribute liveHbmSlabs : Integer;
    attribute corruptRejects : Integer;
    attribute crossCustodyHits : Integer;
  }

  requirement def ReqCrossCustodyTier3Disjointness {
    doc /* Tier-3 disk domain roots MUST bind `linearMode` and `linear0ulp` so
         * `FastCommodity` shards can NEVER poison `Audit0ULP` shards sharing
         * `KONTINUUM_KV_DISK_DIR`. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqCrossProcessPeerDiscoveryWithSha256 {
    doc /* An already-booted peer shard MUST discover atomic-renamed `.kvd` blocks
         * written by another OS process on shared storage and verify `"KONTSLB1"`
         * metadata + constant-time SHA-256 digest before admitting slabs into HBM. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqCorruptPeerSlabFailClosedZeroLeak {
    doc /* Corrupt peer slabs MUST release their tentative HBM slab immediately
         * (`liveHbmSlabs` unchanged) and increment `corruptRejects`. */
    attribute admitted : Boolean = true;
  }

  part failoverCluster : WarmFailoverCluster;
  requirement reqDisjoint : ReqCrossCustodyTier3Disjointness;
  requirement reqPeerSha : ReqCrossProcessPeerDiscoveryWithSha256;
  requirement reqCorrupt : ReqCorruptPeerSlabFailClosedZeroLeak;
}
