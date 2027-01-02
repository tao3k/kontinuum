// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TokenizerAndTernaryOracleBoundarySafety {
  private import ScalarValues::*;

  part def TokenizerTernaryOraclePart {
    attribute bpeByte : Integer;
    attribute tritIdx : Integer;
    attribute ssmSlabBytes : Integer;
    attribute cudaFlags : Integer;
    attribute q2tAllowed : Boolean;
  }

  requirement def <R1> SafeSpecialSplitAndBoundedPtq1Q2tAccess {
    doc /* Filter non-string/empty specials in oracle-bpe-split-specials and enforce 28B PTQ1 block and [0,127] trit index bounds. */
  }

  requirement def <R2> NonNegativeSsmLayoutAndCudaFlagsCustody {
    doc /* Return 0 on negative SSM/GDN dimensions and reject negative two's-complement CUDA custody flags fail-closed. */
  }

  part oracleEngine : TokenizerTernaryOraclePart {
    attribute :>> bpeByte = 65;
    attribute :>> tritIdx = 127;
    attribute :>> ssmSlabBytes = 4096;
    attribute :>> cudaFlags = 1048576;
    attribute :>> q2tAllowed = true;
  }
}
