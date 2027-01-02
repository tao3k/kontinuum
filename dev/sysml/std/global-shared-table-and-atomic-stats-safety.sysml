// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalSharedTableAndAtomicStatsSafety {
  private import ScalarValues::*;

  requirement def TopLevelCowRegistryReq {
    doc /* Every top-level mutable registry hash table across all production planes
         * MUST publish updates via copy-on-write `atomic-box` (`atomic-cow-hash-put!`)
         * and serve wait-free reads via acquire loads (`atomic-cow-hash-get` /
         * `atomic-cow-hash-keys`), eliminating unsynchronized bucket mutation races. */
  }

  requirement def GatedSharedTableMutationReq {
    doc /* Every shared Gambit `make-table` / `table-set!` and concurrent chunk
         * reassembly `inflight` hash table MUST serialize reads and mutations under
         * a leaf `with-completion-fifo-gate` lock, preventing rehash corruption. */
  }

  requirement def WaitFreeAtomicStatsVectorReq {
    doc /* Every shared telemetry/stats vector MUST store wait-free SRFI-230
         * `atomic-fxbox` cells (`make-atomic-fx-vector`) updated via
         * `atomic-fx-vector-add!`, `atomic-fx-vector-max!`, `atomic-fx-vector-min!`,
         * or immutable atomic snapshot publication (`mesh-gateway-record-probe-stats!`),
         * guaranteeing zero lost increments under SMP contention. */
  }

  part def AtomicCellOpsAuthority {
    attribute tier : String = "tier-1-std-ops";
    attribute sourceModule : String = "std/ops/atomic-cell-ops.ss";
    attribute zeroLostIncrements : Boolean = true;
    attribute zeroBucketCorruptions : Boolean = true;
  }

  part atomicCellOpsAuthority : AtomicCellOpsAuthority;
  requirement topLevelCowRegistryReq : TopLevelCowRegistryReq;
  requirement gatedSharedTableMutationReq : GatedSharedTableMutationReq;
  requirement waitFreeAtomicStatsVectorReq : WaitFreeAtomicStatsVectorReq;

  satisfy topLevelCowRegistryReq by atomicCellOpsAuthority;
  satisfy gatedSharedTableMutationReq by atomicCellOpsAuthority;
  satisfy waitFreeAtomicStatsVectorReq by atomicCellOpsAuthority;
}
