// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Red-Blue Adversarial Model for 15-Slice Total Physical-World
// Decoupling (Crypto, Ensemble, Binary Storage, Stdio & VM Intrinsics).
//
// Positive model (`stepSafe`) verifies `InvSafe` across all 15 slices & 8 planes.
// Five distinct negative mutants (`stepMut1..5`) inject real physical escapes
// and cross-slice/LIFO regressions — all MUST be caught (`[NEG-CAUGHT]`).

module total_crypto_ensemble_stdio_decoupling_negative_mutants {
  // 15 orthogonal Tier-1 capability slices indexed 0..14:
  //   0..12 = prior 13 slices (blind-gpu .. console)
  //   13    = host.crypto
  //   14    = host.ensemble
  pure val SLICES: Set[int] = 0.to(14)

  var activeProv: int -> int       // slice -> active provider ID (1=Posix/OpenSSL, 2=Hermetic)
  var lifoDepth: int -> int        // slice -> nested with-*-capability depth
  var savedProv: int -> int        // slice -> saved provider before outermost hermetic override
  var opensslEscapes: int          // raw :std/crypto/* calls bypassing HostCryptoCap.
  var ensembleEscapes: int         // raw :std/ensemble/* calls bypassing HostEnsembleCap.
  var stdioEscapes: int            // raw displayln/read-line/force-output bypassing HostConsoleCap.
  var rawStdIoFileEscapes: int     // raw call-with-file-reader bypassing HostStorageCap.
  var crossSliceCorruptions: int   // slice mutation corrupting another slice or LIFO restore
  var hermeticCryptoOps: int
  var hermeticEnsembleOps: int
  var hermeticStdinRemaining: int
  var hermeticStdoutCount: int

  action init = all {
    activeProv' = SLICES.mapBy(s => 2),   // start in full 15-slice hermetic mode
    lifoDepth' = SLICES.mapBy(s => 0),
    savedProv' = SLICES.mapBy(s => 2),
    opensslEscapes' = 0,
    ensembleEscapes' = 0,
    stdioEscapes' = 0,
    rawStdIoFileEscapes' = 0,
    crossSliceCorruptions' = 0,
    hermeticCryptoOps' = 0,
    hermeticEnsembleOps' = 0,
    hermeticStdinRemaining' = 4,
    hermeticStdoutCount' = 0,
  }

  action safeCryptoOp = all {
    activeProv.get(13) == 2,
    hermeticCryptoOps' = hermeticCryptoOps + 1,
    activeProv' = activeProv,
    lifoDepth' = lifoDepth,
    savedProv' = savedProv,
    opensslEscapes' = opensslEscapes,
    ensembleEscapes' = ensembleEscapes,
    stdioEscapes' = stdioEscapes,
    rawStdIoFileEscapes' = rawStdIoFileEscapes,
    crossSliceCorruptions' = crossSliceCorruptions,
    hermeticEnsembleOps' = hermeticEnsembleOps,
    hermeticStdinRemaining' = hermeticStdinRemaining,
    hermeticStdoutCount' = hermeticStdoutCount,
  }

  action safeEnsembleOp = all {
    activeProv.get(14) == 2,
    hermeticEnsembleOps' = hermeticEnsembleOps + 1,
    activeProv' = activeProv,
    lifoDepth' = lifoDepth,
    savedProv' = savedProv,
    opensslEscapes' = opensslEscapes,
    ensembleEscapes' = ensembleEscapes,
    stdioEscapes' = stdioEscapes,
    rawStdIoFileEscapes' = rawStdIoFileEscapes,
    crossSliceCorruptions' = crossSliceCorruptions,
    hermeticCryptoOps' = hermeticCryptoOps,
    hermeticStdinRemaining' = hermeticStdinRemaining,
    hermeticStdoutCount' = hermeticStdoutCount,
  }

  action safeConsoleWrite = all {
    activeProv.get(12) == 2,
    hermeticStdoutCount' = hermeticStdoutCount + 1,
    activeProv' = activeProv,
    lifoDepth' = lifoDepth,
    savedProv' = savedProv,
    opensslEscapes' = opensslEscapes,
    ensembleEscapes' = ensembleEscapes,
    stdioEscapes' = stdioEscapes,
    rawStdIoFileEscapes' = rawStdIoFileEscapes,
    crossSliceCorruptions' = crossSliceCorruptions,
    hermeticCryptoOps' = hermeticCryptoOps,
    hermeticEnsembleOps' = hermeticEnsembleOps,
    hermeticStdinRemaining' = hermeticStdinRemaining,
  }

  action safeConsoleReadLine = all {
    activeProv.get(12) == 2,
    hermeticStdinRemaining' = if (hermeticStdinRemaining > 0) hermeticStdinRemaining - 1 else 0,
    activeProv' = activeProv,
    lifoDepth' = lifoDepth,
    savedProv' = savedProv,
    opensslEscapes' = opensslEscapes,
    ensembleEscapes' = ensembleEscapes,
    stdioEscapes' = stdioEscapes,
    rawStdIoFileEscapes' = rawStdIoFileEscapes,
    crossSliceCorruptions' = crossSliceCorruptions,
    hermeticCryptoOps' = hermeticCryptoOps,
    hermeticEnsembleOps' = hermeticEnsembleOps,
    hermeticStdoutCount' = hermeticStdoutCount,
  }

  action safeScopedPush = {
    nondet s = SLICES.oneOf()
    all {
      lifoDepth.get(s) == 0,
      savedProv' = savedProv.set(s, activeProv.get(s)),
      activeProv' = activeProv.set(s, 2),
      lifoDepth' = lifoDepth.set(s, 1),
      opensslEscapes' = opensslEscapes,
      ensembleEscapes' = ensembleEscapes,
      stdioEscapes' = stdioEscapes,
      rawStdIoFileEscapes' = rawStdIoFileEscapes,
      crossSliceCorruptions' = crossSliceCorruptions,
      hermeticCryptoOps' = hermeticCryptoOps,
      hermeticEnsembleOps' = hermeticEnsembleOps,
      hermeticStdinRemaining' = hermeticStdinRemaining,
      hermeticStdoutCount' = hermeticStdoutCount,
    }
  }

  action safeScopedPop = {
    nondet s = SLICES.oneOf()
    all {
      lifoDepth.get(s) == 1,
      activeProv' = activeProv.set(s, savedProv.get(s)),
      lifoDepth' = lifoDepth.set(s, 0),
      savedProv' = savedProv,
      opensslEscapes' = opensslEscapes,
      ensembleEscapes' = ensembleEscapes,
      stdioEscapes' = stdioEscapes,
      rawStdIoFileEscapes' = rawStdIoFileEscapes,
      crossSliceCorruptions' = crossSliceCorruptions,
      hermeticCryptoOps' = hermeticCryptoOps,
      hermeticEnsembleOps' = hermeticEnsembleOps,
      hermeticStdinRemaining' = hermeticStdinRemaining,
      hermeticStdoutCount' = hermeticStdoutCount,
    }
  }

  action stepSafe = any {
    safeCryptoOp,
    safeEnsembleOp,
    safeConsoleWrite,
    safeConsoleReadLine,
    safeScopedPush,
    safeScopedPop,
  }

  // Mutant 1: Direct `:std/crypto/libcrypto` / `EVP_aes_256_ctr` escape outside HostCryptoCap.
  action stepMut1 = any {
    stepSafe,
    all {
      opensslEscapes' = opensslEscapes + 1,
      activeProv' = activeProv, lifoDepth' = lifoDepth, savedProv' = savedProv,
      ensembleEscapes' = ensembleEscapes, stdioEscapes' = stdioEscapes,
      rawStdIoFileEscapes' = rawStdIoFileEscapes, crossSliceCorruptions' = crossSliceCorruptions,
      hermeticCryptoOps' = hermeticCryptoOps, hermeticEnsembleOps' = hermeticEnsembleOps,
      hermeticStdinRemaining' = hermeticStdinRemaining, hermeticStdoutCount' = hermeticStdoutCount,
    }
  }

  // Mutant 2: Direct `:std/ensemble/network` or SQLite UCAN keystore open outside HostEnsembleCap.
  action stepMut2 = any {
    stepSafe,
    all {
      ensembleEscapes' = ensembleEscapes + 1,
      activeProv' = activeProv, lifoDepth' = lifoDepth, savedProv' = savedProv,
      opensslEscapes' = opensslEscapes, stdioEscapes' = stdioEscapes,
      rawStdIoFileEscapes' = rawStdIoFileEscapes, crossSliceCorruptions' = crossSliceCorruptions,
      hermeticCryptoOps' = hermeticCryptoOps, hermeticEnsembleOps' = hermeticEnsembleOps,
      hermeticStdinRemaining' = hermeticStdinRemaining, hermeticStdoutCount' = hermeticStdoutCount,
    }
  }

  // Mutant 3: Bare `(displayln ...)` / `(read-line)` / `(force-output)` escape outside HostConsoleCap.
  action stepMut3 = any {
    stepSafe,
    all {
      stdioEscapes' = stdioEscapes + 1,
      activeProv' = activeProv, lifoDepth' = lifoDepth, savedProv' = savedProv,
      opensslEscapes' = opensslEscapes, ensembleEscapes' = ensembleEscapes,
      rawStdIoFileEscapes' = rawStdIoFileEscapes, crossSliceCorruptions' = crossSliceCorruptions,
      hermeticCryptoOps' = hermeticCryptoOps, hermeticEnsembleOps' = hermeticEnsembleOps,
      hermeticStdinRemaining' = hermeticStdinRemaining, hermeticStdoutCount' = hermeticStdoutCount,
    }
  }

  // Mutant 4: Raw `:std/io` `call-with-file-reader` escape bypassing HostStorageCap.
  action stepMut4 = any {
    stepSafe,
    all {
      rawStdIoFileEscapes' = rawStdIoFileEscapes + 1,
      activeProv' = activeProv, lifoDepth' = lifoDepth, savedProv' = savedProv,
      opensslEscapes' = opensslEscapes, ensembleEscapes' = ensembleEscapes,
      stdioEscapes' = stdioEscapes, crossSliceCorruptions' = crossSliceCorruptions,
      hermeticCryptoOps' = hermeticCryptoOps, hermeticEnsembleOps' = hermeticEnsembleOps,
      hermeticStdinRemaining' = hermeticStdinRemaining, hermeticStdoutCount' = hermeticStdoutCount,
    }
  }

  // Mutant 5: Cross-slice interference or broken LIFO unwind across the 15 slices.
  action stepMut5 = any {
    stepSafe,
    all {
      crossSliceCorruptions' = crossSliceCorruptions + 1,
      activeProv' = activeProv, lifoDepth' = lifoDepth, savedProv' = savedProv,
      opensslEscapes' = opensslEscapes, ensembleEscapes' = ensembleEscapes,
      stdioEscapes' = stdioEscapes, rawStdIoFileEscapes' = rawStdIoFileEscapes,
      hermeticCryptoOps' = hermeticCryptoOps, hermeticEnsembleOps' = hermeticEnsembleOps,
      hermeticStdinRemaining' = hermeticStdinRemaining, hermeticStdoutCount' = hermeticStdoutCount,
    }
  }

  val InvSafe: bool = and {
    opensslEscapes == 0,
    ensembleEscapes == 0,
    stdioEscapes == 0,
    rawStdIoFileEscapes == 0,
    crossSliceCorruptions == 0,
    hermeticStdinRemaining >= 0,
    SLICES.forall(s => activeProv.get(s) == 2),
  }
}
