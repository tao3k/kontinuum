// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEpistemicInfoCertSafety {
  requirement def InformationCertificateLatticeSafety {
    doc /* Continuous InformationCertificate POO lattice enforces strictness monotonicity,
           eager multicore prototype materialization, O(1) LUT coercion/cutoff lookup,
           and fail-closed rejection of NaN/non-finite/negative admission bounds. */
  }
  part def InformationCertificateLattice {
    attribute sourceModule = "runtime/epistemic-attention/information-certificate.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_epistemic_info_cert_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/QuantizedMlaMoeDsa.lean";
    attribute lutSize = 5;
  }
}
