// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdContractsExecPlatformPortSafety {
  requirement def ExecutionPlatformPortCapabilityLutAndBoundsSafety {
    doc /* std/contracts/execution-platform-port-capability.ss enforces O(1)
         * built-in platform LUT resolution, lock-free COW registry integrity,
         * full fail-closed prototype bounds validation, and eager materialization. */
  }

  part def ExecutionPlatformPortCapability {
    attribute sourcePath : String = "std/contracts/execution-platform-port-capability.ss";
    attribute leanProof  : String = "dev/proofs/lean/PostBandwidthAttentionAndDraftingSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/std_contracts_exec_platform_port_safety_spec.qnt";
  }
}
