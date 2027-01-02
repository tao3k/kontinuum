// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Immutable Persistent Prefix Page-Table Segment COW
// (`dev/sysml/compiler/structural-context/persistent-prefix-segment-cow.sysml`).
//
// Models `kont_pt_seg_t` in `csrc/core/arena.c`, which upgrades full-prefix COW
// fork and non-final sibling discard from O(prefix_blocks) to strict O(1) while
// honestly separating:
//   - Full prefix fork: O(1) (1 segment refcount++ + at most 1 tail slab retain)
//   - Non-final sibling discard: O(1 + tail_blocks) (1 segment refcount--)
//   - Partial tail COW write on block P-1: 1 slab copy, 0 prefix detach
//   - Final last-owner reclamation: O(prefix_blocks) ONCE across all K siblings.

package KontinuumPersistentPrefixSegmentCow {
  private import ScalarValues::*;

  part def PrefixSegmentNode {
    attribute segRefcount : Integer;
    attribute parentBlocks : Integer;
    attribute ownedBlocks : Integer;
    attribute snapBlocks : Integer;
    attribute immutableOnceFrozen : Boolean = true;
  }

  part def SequenceHandle {
    attribute numBlocks : Integer;
    attribute sharedPrefixBlocks : Integer;
    attribute directTailBlocks : Integer;
    attribute blockIdsOwned : Boolean;
  }

  part def PersistentCowArena {
    part segment : PrefixSegmentNode;
    part seq : SequenceHandle;
    attribute livePhysicalSlabs : Integer;
    attribute livePrefixSegs : Integer;
  }

  requirement def ReqConstantTimeLogicalFork {
    doc /* Full-prefix fork (`kont_seq_fork`) performs 0 KV data copies and O(1)
         * metadata work (1 atomic segment retain + at most 1 direct tail retain),
         * independent of `prefix_blocks`. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqConstantTimeNonFinalDiscard {
    doc /* Discarding a forked sibling while another handle still owns the
         * immutable prefix segment performs 1 atomic segment release + O(tail_blocks)
         * tail releases, deferring O(prefix_blocks) slab reclamation once to the last owner. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqTailWriteNoPrefixDetach {
    doc /* Mid-block COW write on the partial last block (`P - 1`) copies 1 slab
         * and keeps `sharedPrefixBlocks == P - 1` intact without detaching the body. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqZeroZombieTailAndSafeDetach {
    doc /* Partial-prefix rewind selects only an ancestor segment with
         * `ownedBlocks <= keepBlocks` (zero zombie tail slabs), and historical-block
         * writes retain slabs strictly BEFORE releasing the prefix segment. */
    attribute admitted : Boolean = true;
  }

  part cowArena : PersistentCowArena;
  requirement reqFork : ReqConstantTimeLogicalFork;
  requirement reqDiscard : ReqConstantTimeNonFinalDiscard;
  requirement reqTailWrite : ReqTailWriteNoPrefixDetach;
  requirement reqZeroZombie : ReqZeroZombieTailAndSafeDetach;
}
