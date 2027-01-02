// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package DecisionHeadProfileContractSafety {
  private import ScalarValues::*;

  part def DecisionHeadProfile {
    attribute finitePositiveTemp : Boolean = true;
    attribute divisibleHeadGeometry : Boolean = true;
    attribute acquireReleaseFaultCounter : Boolean = true;
  }

  requirement def ZeroInvalidGeometryOrNonFiniteCalibration {
    doc /* Declarative DecisionHeadProfile derivation and directory resolution
           enforce set_dim % set_heads == 0, finite positive temperature and
           layer_norm_eps, non-empty tensor bindings, and operator override
           preservation with acquire-release fault accounting. */
  }
}
