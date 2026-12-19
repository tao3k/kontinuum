// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalSeqlockFenceSafety {
  private import ScalarValues::*;

  requirement def SeqlockReaderAcquireFenceReq {
    doc /* Every seqlock reader across all production planes MUST issue an explicit
         * `(atomic-fence (memory-order acquire))` after sequential (`let*`) payload
         * loads and before loading the closing sequence number `s2`, preventing
         * ARM64 load-load reordering past `LDAR` and guaranteeing zero torn reads. */
  }

  requirement def SeqlockWriterReleaseFenceReq {
    doc /* Every seqlock writer that enters the odd bracket via an `atomic-fxbox-set!`
         * release store MUST issue an explicit `(atomic-fence (memory-order release))`
         * before mutating payload words, preventing ARM64 store hoisting past `STLR`. */
  }

  part def StillSlabSeqlockAuthority {
    attribute tier : String = "tier-0-std-types";
    attribute sourceModule : String = "std/types/still-slab.ss";
    attribute zeroTornSnapshots : Boolean = true;
  }

  part stillSlabSeqlockAuthority : StillSlabSeqlockAuthority;
  requirement seqlockReaderAcquireFenceReq : SeqlockReaderAcquireFenceReq;
  requirement seqlockWriterReleaseFenceReq : SeqlockWriterReleaseFenceReq;

  satisfy seqlockReaderAcquireFenceReq by stillSlabSeqlockAuthority;
  satisfy seqlockWriterReleaseFenceReq by stillSlabSeqlockAuthority;
}
