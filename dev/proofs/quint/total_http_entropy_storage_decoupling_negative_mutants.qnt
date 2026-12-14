// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint verification for Kontinuum's Complete 12-Slice Physical-World
// Port Architecture across all 8 production planes:
//   - Slice #11: HostHttpServerCap. (`host.http-server`)
//   - Slice #12: HostEntropyCap.    (`host.entropy`)
//   - Polymorphic `HostStorageCap.` file-info accessors & `HostTransportCap.` HTTP-client response
//   - Zero raw `:std/net/http/server`, `:std/net/http/client`, `:std/crypto/random`,
//     `:std/misc/ports`, and raw Gambit `file-info-*` outside Tier-1 ports.
//
// Positive spec must hold with 0 violations; all 5 negative mutants
// (`NEG_MUTANT_1..5`) MUST be caught (`[NEG-CAUGHT]`).

module total_http_entropy_storage_decoupling_negative_mutants {

  var httpStarted: bool
  var httpStopped: bool
  var activeServers: int
  var osSocketBinds: int
  var dispatchedCount: int
  var rejectedStoppedCount: int
  var entropyDraws: int
  var osUrandomCalls: int
  var replayDiverged: bool
  var slice11Provider: int
  var slice12Provider: int
  var otherSliceClobbered: bool
  var nonPortHttpServerImports: int
  var nonPortHttpClientImports: int
  var nonPortOsEntropyCalls: int
  var nonPortRawFileInfoCalls: int
  var nonPortMiscPortsImports: int

  action init = all {
    httpStarted' = false,
    httpStopped' = false,
    activeServers' = 0,
    osSocketBinds' = 0,
    dispatchedCount' = 0,
    rejectedStoppedCount' = 0,
    entropyDraws' = 0,
    osUrandomCalls' = 0,
    replayDiverged' = false,
    slice11Provider' = 1,
    slice12Provider' = 1,
    otherSliceClobbered' = false,
    nonPortHttpServerImports' = 0,
    nonPortHttpClientImports' = 0,
    nonPortOsEntropyCalls' = 0,
    nonPortRawFileInfoCalls' = 0,
    nonPortMiscPortsImports' = 0,
  }

  // Positive hermetic transitions
  action hermeticHttpStart = all {
    not(httpStarted),
    httpStarted' = true,
    httpStopped' = false,
    activeServers' = activeServers + 1,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }

  action hermeticHttpDispatchRunning = all {
    httpStarted,
    not(httpStopped),
    httpStarted' = httpStarted,
    httpStopped' = httpStopped,
    activeServers' = activeServers,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount + 1,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }

  action hermeticHttpDispatchStopped = all {
    httpStopped,
    httpStarted' = httpStarted,
    httpStopped' = httpStopped,
    activeServers' = activeServers,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount + 1,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }

  action hermeticHttpStopOnce = all {
    httpStarted,
    not(httpStopped),
    httpStarted' = httpStarted,
    httpStopped' = true,
    activeServers' = activeServers - 1,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }

  action hermeticHttpStopIdempotent = all {
    httpStopped,
    httpStarted' = httpStarted,
    httpStopped' = true,
    activeServers' = activeServers,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }

  action hermeticEntropyDraw = all {
    entropyDraws < 100,
    httpStarted' = httpStarted,
    httpStopped' = httpStopped,
    activeServers' = activeServers,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws + 1,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = false,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }

  action rebindSlice11And12Orthogonal = all {
    httpStarted' = httpStarted,
    httpStopped' = httpStopped,
    activeServers' = activeServers,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = if (slice11Provider == 1) 2 else 1,
    slice12Provider' = if (slice12Provider == 1) 3 else 1,
    otherSliceClobbered' = false,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }

  // Positive step
  action step = any {
    hermeticHttpStart,
    hermeticHttpDispatchRunning,
    hermeticHttpDispatchStopped,
    hermeticHttpStopOnce,
    hermeticHttpStopIdempotent,
    hermeticEntropyDraw,
    rebindSlice11And12Orthogonal,
  }

  // Master safety invariant
  val InvSafe = and {
    osSocketBinds == 0,
    activeServers >= 0,
    activeServers <= 1,
    (httpStarted and not(httpStopped)) implies (activeServers == 1),
    httpStopped implies (activeServers == 0),
    osUrandomCalls == 0,
    not(replayDiverged),
    not(otherSliceClobbered),
    nonPortHttpServerImports == 0,
    nonPortHttpClientImports == 0,
    nonPortOsEntropyCalls == 0,
    nonPortRawFileInfoCalls == 0,
    nonPortMiscPortsImports == 0,
  }

  // ── Negative Mutants (Red Team: MUST all fail InvSafe) ───────────────────

  // NEG_MUTANT_1: Hermetic HTTP server binds a real OS TCP listening socket
  action negMutant1OsSocketBind = all {
    httpStarted' = true,
    httpStopped' = false,
    activeServers' = 1,
    osSocketBinds' = osSocketBinds + 1,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }
  action stepNeg1 = any { step, negMutant1OsSocketBind }

  // NEG_MUTANT_2: Double-stop decrements activeServers below 0
  action negMutant2DoubleStopUnderflow = all {
    httpStarted' = true,
    httpStopped' = true,
    activeServers' = activeServers - 1,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }
  action stepNeg2 = any { step, negMutant2DoubleStopUnderflow }

  // NEG_MUTANT_3: Hermetic entropy leaks to OS /dev/urandom or diverges on replay
  action negMutant3EntropyEscape = all {
    httpStarted' = httpStarted,
    httpStopped' = httpStopped,
    activeServers' = activeServers,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws + 1,
    osUrandomCalls' = osUrandomCalls + 1,
    replayDiverged' = true,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }
  action stepNeg3 = any { step, negMutant3EntropyEscape }

  // NEG_MUTANT_4: Production module outside Tier-1 ports directly calls raw HTTP/entropy/file-info
  action negMutant4NonPortEscape = all {
    httpStarted' = httpStarted,
    httpStopped' = httpStopped,
    activeServers' = activeServers,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = otherSliceClobbered,
    nonPortHttpServerImports' = nonPortHttpServerImports + 1,
    nonPortHttpClientImports' = nonPortHttpClientImports + 1,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls + 1,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls + 1,
    nonPortMiscPortsImports' = nonPortMiscPortsImports + 1,
  }
  action stepNeg4 = any { step, negMutant4NonPortEscape }

  // NEG_MUTANT_5: Binding Slice #11 or Slice #12 clobbers an orthogonal slice
  action negMutant5SliceClobber = all {
    httpStarted' = httpStarted,
    httpStopped' = httpStopped,
    activeServers' = activeServers,
    osSocketBinds' = osSocketBinds,
    dispatchedCount' = dispatchedCount,
    rejectedStoppedCount' = rejectedStoppedCount,
    entropyDraws' = entropyDraws,
    osUrandomCalls' = osUrandomCalls,
    replayDiverged' = replayDiverged,
    slice11Provider' = slice11Provider,
    slice12Provider' = slice12Provider,
    otherSliceClobbered' = true,
    nonPortHttpServerImports' = nonPortHttpServerImports,
    nonPortHttpClientImports' = nonPortHttpClientImports,
    nonPortOsEntropyCalls' = nonPortOsEntropyCalls,
    nonPortRawFileInfoCalls' = nonPortRawFileInfoCalls,
    nonPortMiscPortsImports' = nonPortMiscPortsImports,
  }
  action stepNeg5 = any { step, negMutant5SliceClobber }
}
