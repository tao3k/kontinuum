// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CapabilityMopRegistryAndOverrideSafety {
  private import ScalarValues::*;

  requirement def AdmissibilityNonDefaultIdentityReq {
    doc /* engine-contract-admissible? rejects unspecified-slice and unregistered provider identities even when registered? is true. */
  }

  requirement def UnregisteredFallbackIsolationReq {
    doc /* resolve-capability-slice rejects any non-UnregisteredCapabilitySlice or registered fallback object before dispatch. */
  }

  requirement def ScopedOverrideThunkAndMaterializationReq {
    doc /* with-capability-slice validates procedure thunk and CLOS contract-and admissibility and eagerly materializes before publication. */
  }

  part def CapabilityMopModule {
    attribute sourcePath : String = "std/contracts/capability-mop.ss";
  }
}
