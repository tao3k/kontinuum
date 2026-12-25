/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: KontinuumRuntime::EmmuKvTierDiskStorePersistence
 * Target Runtime Module: :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store
 *
 * Feature Description:
 *   Structural architecture and safety requirements for the Pure-Scheme
 *   Tier-3 Content-Addressed Persistent Disk KV Prefix Store.
 */

package KontinuumRuntime {
    package EmmuKvTierDiskStorePersistence {
        private import ScalarValues::*;

        doc /* Tier-3 persistent NVMe/Disk KV prefix slab store architecture:
             * 2-hex-char sharded content-addressed storage, fail-closed lstat
             * symlink defense, strict 64-byte KONTSLB1 header and SHA-256
             * verification, lock-free fan-out I/O staging, exact byte-budget
             * conservation, and zero-leak HBM slab custody. */

        part def TierDiskStoreEngine {
            doc /* Runtime owner of :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store
                 * and tracked CLOS-MOP facade EmmuKvTierDiskStoreEngine. */
            attribute shardedLayout : String = "<root>/<hex[0..1]>/<hex[0..63]>.kslab";
            attribute headerMagic : String = "KONTSLB1";
            attribute headerBytes : Integer = 64;
            attribute zeroLockNesting : Boolean = true;
            attribute zeroForeignFfi : Boolean = true;
        }

        part def OnDiskIntegrityGate {
            doc /* Validates lstat regular-file type (rejecting symlinks with -2),
                 * exact file length (64 + bytes_per_block), KONTSLB1 magic,
                 * version == 1, geometry fields, reserved == 0, and SHA-256. */
            attribute rejectSymlinks : Boolean = true;
            attribute requireReservedZero : Boolean = true;
            attribute requireExactFileSize : Boolean = true;
        }

        part def ByteBudgetConservator {
            doc /* Maintains used_bytes == sum(entry.file_bytes) <= max_bytes
                 * across startup trim, stale-entry reconciliation, oversized
                 * entry rejection, atomic temp cleanup, and LRU eviction. */
            attribute enforceStartupTrim : Boolean = true;
            attribute rejectOversizedBeforeEvict : Boolean = true;
            attribute unlinkTempOnAbort : Boolean = true;
        }

        part def HbmSlabCustodian {
            doc /* Enforces checked HBM read before hashing/writing, HBM slab
                 * release on write fault or concurrent store close, and
                 * unwind-protected rollback on prefix assembly failure. */
            attribute failClosedHbmRead : Boolean = true;
            attribute rollbackHbmOnWriteOrCloseFault : Boolean = true;
            attribute rollbackPrefixOnAssembleFailure : Boolean = true;
        }

        part tierDiskStoreSystem {
            part engine : TierDiskStoreEngine;
            part integrityGate : OnDiskIntegrityGate;
            part budgetConservator : ByteBudgetConservator;
            part slabCustodian : HbmSlabCustodian;
        }

        requirement def ExactOnceCloseAndPostDestroyGuard {
            doc /* Store destruction uses an acquire-release atomic fence once;
                 * every subsequent persist, load, or chain-key call fails closed. */
        }

        requirement def SymlinkAndHeaderTamperFailClosed {
            doc /* Symlinks, non-regular files, non-zero reserved header words,
                 * geometry mismatches, truncation, and SHA-256 mismatches are
                 * rejected with -2 and zero HBM slab allocations. */
        }

        requirement def DiskByteBudgetAndTempHygiene {
            doc /* Disk byte accounting equals the exact sum of indexed regular
                 * entries, never exceeds max_bytes, and leaves zero orphan .tmp.*
                 * files on write, rename, dedup, or concurrent-close aborts. */
        }

        requirement def LockFreeFanoutIoAndZeroHbmLeak {
            doc /* SHA-256 hashing, file I/O, and HBM slab reads/writes run outside
                 * the disk store mutex (zero st.mu -> arena.mu lock nesting), and
                 * every HBM failure or failed prefix assembly releases all slabs. */
        }

        requirement exactOnceCloseReq : ExactOnceCloseAndPostDestroyGuard;
        requirement symlinkAndHeaderReq : SymlinkAndHeaderTamperFailClosed;
        requirement diskBudgetReq : DiskByteBudgetAndTempHygiene;
        requirement lockFreeIoReq : LockFreeFanoutIoAndZeroHbmLeak;

        satisfy exactOnceCloseReq by tierDiskStoreSystem.engine;
        satisfy symlinkAndHeaderReq by tierDiskStoreSystem.integrityGate;
        satisfy diskBudgetReq by tierDiskStoreSystem.budgetConservator;
        satisfy lockFreeIoReq by tierDiskStoreSystem.slabCustodian;
    }
}
