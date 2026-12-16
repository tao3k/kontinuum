// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StagedJsonWireCodecAndStillRingSafety {
  private import ScalarValues::*;

  requirement def BoundsAndMinFixnumCodecReq {
    doc /* Staged JSON/SSE encoders fail closed with -1 on negative offsets, inflated caps, insufficient capacity, or scalar type mismatches, and serialize all fixnums including most-negative-fixnum without overflow. */
  }

  requirement def StillWireRingConservationReq {
    doc /* Lock-free SRFI-230 still-wire-ring enforces bounded ring geometry, exclusive CAS slot ownership, saturation fallback, and exact active-borrow conservation. */
  }

  part def StagedJsonCodecModule {
    attribute sourcePath : String = "std/codec/staged-json.ss";
    attribute maxRingSlots : Integer = 4096;
    attribute maxSlotBytes : Integer = 16777216;
  }
}
