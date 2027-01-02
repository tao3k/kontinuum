// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesPlatformsCudaTensorSafety {
  requirement def CudaTensorMachineSealAndLutSafety {
    doc /* profiles/platforms/cuda-tensor.ss enforces load-time JSON
         * machine-spec validation, eager materialization of C3-MRO concrete
         * machine slices, O(1) calibration factor LUT lookup, and op-catalog
         * sealing. */
  }

  part def CudaTensorMachine {
    attribute sourcePath : String = "profiles/platforms/cuda-tensor.ss";
    attribute leanProof  : String = "dev/proofs/lean/WaveFourteenStdOpsConvergenceSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/profiles_platforms_cuda_tensor_safety_spec.qnt";
  }
}
