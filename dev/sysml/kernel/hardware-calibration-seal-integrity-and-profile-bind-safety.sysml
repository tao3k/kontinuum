// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package HardwareCalibrationSealIntegrityAndProfileBindSafety {
  requirement def R_HardwareCalibrationSealAndReloadSafety {
    doc /* kernel/tile-crucible/hardware-calibration.ss must enforce finite
           rounding, include dynamic-overlay-json inside the FNV-1a calibration
           seal, fail closed on require-hardware when offline, reject tampered
           factors or overlays, and eagerly force POO contracts. */
  }
  part def HardwareCalibrationCaptureAndPersistence {
    attribute modulePath = "kernel/tile-crucible/hardware-calibration.ss";
    attribute proofFile = "dev/proofs/lean/EmmuPooPolicySafety.lean";
    attribute quintSpec = "dev/proofs/quint/hardware_calibration_seal_integrity_and_profile_bind_safety_spec.qnt";
  }
}
