// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CudaNvidiaProfileInheritanceAndAudit0ulpSafety {
  private import ScalarValues::*;

  part def CudaNvidiaProfileContract {
    attribute smCode : Integer;
    attribute ramMib : Integer;
    attribute sramBytes : Integer;
    attribute ssmRingMib : Integer;
    attribute ssmPoolMib : Integer;
    attribute audit0UlpOverlay : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-PROF-CUDA-01'> CudaNvidiaProfileInheritanceSafety {
    doc /* NVIDIA CUDA SM89 Ada and SM90 Hopper POO profiles eagerly
           materialize immutable hardware and kernel profiles, verify staged
           spec inheritance and SSM ring/pool bounds at load time, fail closed
           on unknown silicon targets, and derive strict Audit0ULP overlays. */
  }
}
