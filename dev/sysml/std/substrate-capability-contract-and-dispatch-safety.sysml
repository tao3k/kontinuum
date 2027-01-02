// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package SubstrateCapabilityContractAndDispatchSafety {
  private import ScalarValues::*;

  part def SubstrateCapabilityDispatch {
    attribute activeSlices : Integer;
    attribute maxBlocks : Integer;
    attribute ringCapacity : Integer;
    attribute nHeads : Integer;
    attribute nKvHeads : Integer;
    attribute decodePos : Integer;
    attribute tokenId : Integer;
    attribute plasBudget : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-STD-SUBCAP-01'> SubstrateCapabilityContractAndDispatch {
    doc /* Five orthogonal blind substrate capability slices enforce eager
           constructor validation of non-empty provider-id and procedure handlers,
           slice-typed registration and scoped override, fail-closed positive/non-negative
           domain guards on arena/slab/ring/engine/PLAS dispatch, and eagerly forced
           POO contracts and prototypes. */
  }
}
