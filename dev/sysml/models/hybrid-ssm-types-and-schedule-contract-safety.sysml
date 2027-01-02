// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package HybridSsmTypesAndScheduleContractSafety {
  private import ScalarValues::*;

  part def HybridSsmTypesContract {
    attribute ssmHeads : Integer;
    attribute headKDim : Integer;
    attribute headVDim : Integer;
    attribute convKernel : Integer;
    attribute schedLen : Integer;
    attribute layerKindCode : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-MOD-HSSM-01'> HybridSsmTypesAndScheduleContract {
    doc /* DeltanetSsmConfigType and HybridSsmScopeType enforce strictly positive
           head counts and key/value dimensions, convKernel >= 2, non-empty valid
           hybrid layer-schedule strings over S/s/A/a/G/g, closed LayerKindSymbol,
           and eagerly forced POO contracts. */
  }
}
