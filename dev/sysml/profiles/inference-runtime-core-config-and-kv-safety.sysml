// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package InferenceRuntimeCoreConfigAndKvSafety {
  private import ScalarValues::*;

  part def InferenceRuntimeCoreContract {
    attribute generation : Integer;
    attribute poolSlots : Integer;
    attribute reservedActive : Integer;
    attribute spineCap : Integer;
    attribute requirePoo : Boolean;
    attribute requireAudit0Ulp : Boolean;
    attribute ssmStateF32 : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-IRC-01'> InferenceRuntimeCoreGovernanceSafety {
    doc /* AOT runtime profile composition and validation reject duplicate
           patch slots, unknown dtypes, negative generations, and spine SSM
           slot caps exceeding pool minus reserved active slots while latching
           Audit0ULP SSM state to FP32. */
  }
}
