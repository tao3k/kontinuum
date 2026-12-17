// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdHostCryptoEnsemblePortCapSafety {
  requirement def StdHostCryptoEnsemblePortCapSafetyReq {
    doc /* Host cryptography and ensemble capability ports enforce 2-slice
           isolation, unboxed fixnum FIPS 180-4 SHA-256/HMAC/CTR with strict
           32B key and 16B IV checks, wait-free atomic-fxbox telemetry, and
           fail-closed procedure/path/peer validation. */
  }
  part def HostCryptoEnsemblePortCapability {
    attribute sourceModule = "std/contracts/host-crypto-ensemble-port-capability.ss";
    attribute quintSpec = "dev/proofs/quint/std_host_crypto_ensemble_port_cap_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/FanoutTokenizerAndCudaQ2tGdn.lean";
    attribute cryptoEnsembleSliceCount = 2;
  }
}
