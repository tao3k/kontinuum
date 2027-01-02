/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: EmmuKvTierDramBankOffloadRestore
 * Target Runtime Module: `:tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank`
 *
 * Feature Scope:
 *   Pure-Scheme Tier-2 Host-DRAM Reusable Slab Bank, COW HBM Mirror
 *   Deduplication, Reconvergent Restore, and Sliced Offload/Restore Lifecycle.
 */
package EmmuKvTierDramBankOffloadRestore {
  private import ScalarValues::*;

  part def EmmuSlabArenaHost;
  part def TierDramBankState {
    attribute maxFreeBlocks : Integer;
    attribute allocBlocks : Integer;
    attribute liveBlocks : Integer;
    attribute freeCount : Integer;
    attribute cowDedupEnabled : Boolean;
  }
  part def DramOffloadSequence {
    attribute numBlocks : Integer;
    attribute copiedBlocks : Integer;
    attribute destroyedAtomic : Integer;
    attribute committedAtomic : Integer;
  }
  part def TierDramBankEngineProto;

  requirement def ReqSingleBankInitAndPinSafeLifecycle {
    doc /* Lazy `dram-bank-state` initialization shall serialize under
         * `emmu-slab-arena-mu`, bind each `dram-offload-seq` to its bank at
         * creation, enforce exact-once atomic CAS destroy (`0 -> 1`), and pin
         * `dram-slot` refcounts across unlocked HBM slice transfers. */
  }

  requirement def ReqPoolBufferConservationAndCheckedIo {
    doc /* DRAM buffer accounting shall maintain `allocBlocks = liveBlocks +
         * freeCount + inFlightBuffers` and `freeCount <= maxFreeBlocks` across
         * pool hit/miss, HBM/SSM read fault rollback, dedup loser release,
         * pool trim, and `set-pool-config!` shrink. */
  }

  requirement def ReqMirrorMapZeroZombiesAndOriginArenaReconverge {
    doc /* Restored block mirror rotation shall delete the superseded mirror key
         * before installing the new `(bid, gen)` key, never re-insert a
         * destroyed slot, never nest `emmu-slab-arena-mu` inside
         * `dram-bank-state-mu`, and restrict reconvergence to the offload's
         * originating arena. */
  }

  requirement def ReqSlicedOffloadRestoreReturnContracts {
    doc /* `emmu-seq-offload-commit!` and `emmu-seq-copy-dram-slice!` shall
         * return `1` on success and `0` on failure; `emmu-seq-offload-copy-slice!`
         * shall return copied count `>= 0` on success and `-1` on error; commit
         * shall be exact-once and shall never release the source HBM sequence
         * when any block or SSM snapshot failed to copy. */
  }

  requirement def ReqZeroClosureLocksAndTrackedEngine {
    doc /* All bank mutex critical sections shall use zero-closure
         * `unwind-protect` locking; the module shall remain pure-Scheme
         * (`< 800` lines, zero FFI, zero `Any`) and expose tracked CLOS-MOP
         * engine prototype `EmmuKvTierDramBankEngine.`. */
  }

  part def TierDramBankSubsystem {
    part arenaHost : EmmuSlabArenaHost;
    part bankState : TierDramBankState;
    part offloadSeq : DramOffloadSequence;
    part trackedEngine : TierDramBankEngineProto;
  }

  verification def VerifyTierDramBankOffloadRestore {
    subject dramBank : TierDramBankSubsystem;
    objective {
      verify requirement rSingleBankInit : ReqSingleBankInitAndPinSafeLifecycle;
      verify requirement rPoolConservation : ReqPoolBufferConservationAndCheckedIo;
      verify requirement rMirrorZeroZombies : ReqMirrorMapZeroZombiesAndOriginArenaReconverge;
      verify requirement rSlicedContracts : ReqSlicedOffloadRestoreReturnContracts;
      verify requirement rZeroClosureEngine : ReqZeroClosureLocksAndTrackedEngine;
    }
  }
}
