// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumInferenceProfileBundleMopAndPatchSafety {
  private import ScalarValues::*;

  part def InferenceProfileBundleMopAndPatchBoundary {
    attribute sourceModule : String = "profiles/inference/configs.ss";
    attribute enforceStrictBooleanGovernanceMeet : Boolean = true;
    attribute forbidRequirePooContractFalse : Boolean = true;
    attribute rejectDuplicatePatchKeys : Boolean = true;
    attribute rejectUnknownStateKind : Boolean = true;
    attribute eagerForcePooPrototypes : Boolean = true;
  }

  requirement def InferenceProfileBundleMopAndPatchSafetyReq {
    doc /* 8-axis POO/CLOS-MOP profile bundles must enforce strict boolean
           Band-5 governance meets, reject duplicate patch keys, unknown
           state-kind symbols, negative SSM slot bytes, and unroutable axes. */
  }
}
