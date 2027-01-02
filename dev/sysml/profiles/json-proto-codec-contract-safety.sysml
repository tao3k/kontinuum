// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package JsonProtoCodecContractSafety {
  private import ScalarValues::*;

  part def PlaneOneJsonProtoCodec {
    attribute strictFiniteRealValidation : Boolean = true;
    attribute failClosedUnknownSlots : Boolean = true;
    attribute acquireReleaseFaultAccounting : Boolean = true;
  }

  requirement def TypedPrototypeCompositionSoundness {
    doc /* Plane-1 json-proto decoding validates exact integers, finite reals,
           enums, typed lists, string keys, and declared record slots while
           preserving absent-slot prototype inheritance across proto-compose
           and record-extend. */
  }
}
