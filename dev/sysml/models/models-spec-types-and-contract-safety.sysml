// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelsSpecTypesAndContractSafety {
  private import ScalarValues::*;

  part def ModelSpecTypeContract {
    attribute nLayers : Integer;
    attribute nHeads : Integer;
    attribute nKvHeads : Integer;
    attribute headDim : Integer;
    attribute hiddenDim : Integer;
    attribute vocabSize : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-MOD-SPEC-01'> ModelsSpecTypesAndContract {
    doc /* ModelSpec POO contract and arch-config geometry predicates enforce
           non-empty names, positive dimensions, exact hiddenDim = nHeads * headDim,
           even headDim, GQA divisibility, finite positive rms-eps/rope-theta,
           and race-free eagerly forced POO contract prototypes. */
  }
}
