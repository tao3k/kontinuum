// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Organic Queue-Saturation Placement &
// Lost-KV Failed-Branch Failover (`dev/sysml/compiler/structural-context/lost-kv-crash-failover.sysml`).

package KontinuumLostKvCrashFailover {
  private import ScalarValues::*;

  part def PlacedClusterShard {
    attribute nodeId : String;
    attribute healthy : Boolean;
    attribute isAudit0ULP : Boolean;
    attribute syncedEpoch : Integer;
    attribute inflightSlots : Integer;
    attribute holdsKvAffinity : Boolean;
  }

  part def FailoverController {
    part primaryAudit : PlacedClusterShard;
    part backupAudit : PlacedClusterShard;
    part fastCommodity : PlacedClusterShard;
    attribute clusterEpoch : Integer;
    attribute lostKvRecoveries : Integer;
    attribute organicCostSpills : Integer;
  }

  requirement def ReqOrganicInflightSpill {
    doc /* Atomic in-flight reservation under router lock causes concurrent waves
         * to spill off a saturated KV-owning shard onto an idle admitted shard
         * whenever `inflight * perSlotQueueMs > coldPrefillMs` with zero manual hints. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqLostKvFailedBranchRecovery {
    doc /* On SIGKILL of the KV-owning shard, disconnect wake-up advances clusterEpoch,
         * purges stale affinity, clears lost parentSessionId, and retries on a surviving
         * Audit0ULP shard with deterministic KV rebuild. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqFailClosedAuditExhaustion {
    doc /* When all Audit0ULP shards have crashed leaving only FastCommodity shards,
         * lost-KV recovery MUST fail closed with `audit-0ulp-fail-closed`. */
    attribute admitted : Boolean = true;
  }

  part controller : FailoverController;
  requirement reqSpill : ReqOrganicInflightSpill;
  requirement reqRecovery : ReqLostKvFailedBranchRecovery;
  requirement reqExhaust : ReqFailClosedAuditExhaustion;
}
