// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Model: Bare-Pointer Linear Backend Mode & Zero-Copy KV Custody
// Verifies concurrent mode selection (FastCommodity vs Audit0ULP), runtime
// external zero-Python C provider registration (ggml/mlx-c/CUTLASS), fail-closed
// audit integrity (zero silent downgrade), and zero-copy COW KV slab stability
// across provider swaps and in-flight GPU waves.
module linear_backend_mode_custody {
  type LinearMode = FastCommodity | Audit0ULP
  type ProviderKind = BuiltinAudit0Ulp | VendorFastBarePtr | ExternalFastBarePtr | ExternalVerified0Ulp

  type WaveRecord = {
    waveId: int,
    requestedMode: LinearMode,
    provider: ProviderKind,
    slabBasePtr: int,
    zeroCopy: bool,
  }

  var activeMode: LinearMode
  var externalInstalled: bool
  var externalVerified0Ulp: bool
  var builtin0UlpVerified: bool
  var waveInFlight: bool
  var inflightWave: WaveRecord
  var arenaSlabBasePtr: int
  var liveCowSlabs: int
  var nextWaveId: int
  var rejectedRequests: int
  var completedWaves: List[WaveRecord]

  pure def providerSupports0Ulp(p: ProviderKind, builtinOk: bool, extOk: bool): bool = {
    match p {
      | BuiltinAudit0Ulp => builtinOk
      | VendorFastBarePtr => false
      | ExternalFastBarePtr => false
      | ExternalVerified0Ulp => extOk
    }
  }

  // Fail-closed provider selector matching `kont_linear_select` in C:
  // - FastCommodity prefers external bare-pointer C provider if registered,
  //   else vendor bare-pointer (MPS / cuBLASLt), else builtin.
  // - Audit0ULP NEVER selects a non-0-ULP provider (returns empty set = fail-closed).
  pure def selectProvider(
    mode: LinearMode,
    extInstalled: bool,
    ext0Ulp: bool,
    builtin0Ulp: bool
  ): Set[ProviderKind] = {
    match mode {
      | FastCommodity =>
        if (extInstalled) {
          if (ext0Ulp) Set(ExternalVerified0Ulp) else Set(ExternalFastBarePtr)
        } else {
          Set(VendorFastBarePtr)
        }
      | Audit0ULP =>
        if (extInstalled and ext0Ulp) Set(ExternalVerified0Ulp)
        else if (builtin0Ulp) Set(BuiltinAudit0Ulp)
        else Set()
    }
  }

  action init = all {
    activeMode' = FastCommodity,
    externalInstalled' = false,
    externalVerified0Ulp' = false,
    builtin0UlpVerified' = true,
    waveInFlight' = false,
    inflightWave' = { waveId: 0, requestedMode: FastCommodity, provider: VendorFastBarePtr, slabBasePtr: 1001, zeroCopy: true },
    arenaSlabBasePtr' = 1001,
    liveCowSlabs' = 4,
    nextWaveId' = 1,
    rejectedRequests' = 0,
    completedWaves' = [],
  }

  // Switch active linear execution mode only at wave safe-points (single-writer scheduler).
  action switchMode(m: LinearMode): bool = all {
    not(waveInFlight),
    activeMode' = m,
    externalInstalled' = externalInstalled,
    externalVerified0Ulp' = externalVerified0Ulp,
    builtin0UlpVerified' = builtin0UlpVerified,
    waveInFlight' = waveInFlight,
    inflightWave' = inflightWave,
    arenaSlabBasePtr' = arenaSlabBasePtr,
    liveCowSlabs' = liveCowSlabs,
    nextWaveId' = nextWaveId,
    rejectedRequests' = rejectedRequests,
    completedWaves' = completedWaves,
  }

  // Register a zero-Python bare-pointer external C provider (e.g. ggml / mlx-c / CUTLASS)
  // at a wave safe-point. Never alters COW KV arena pointers or live slab custody.
  action registerExternalProvider(is0Ulp: bool): bool = all {
    not(waveInFlight),
    externalInstalled' = true,
    externalVerified0Ulp' = is0Ulp,
    activeMode' = activeMode,
    builtin0UlpVerified' = builtin0UlpVerified,
    waveInFlight' = waveInFlight,
    inflightWave' = inflightWave,
    arenaSlabBasePtr' = arenaSlabBasePtr,
    liveCowSlabs' = liveCowSlabs,
    nextWaveId' = nextWaveId,
    rejectedRequests' = rejectedRequests,
    completedWaves' = completedWaves,
  }

  // Submit wave: fail-closed if Audit0ULP has no verified 0-ULP provider.
  action submitWave: bool = {
    val chosen = selectProvider(activeMode, externalInstalled, externalVerified0Ulp, builtin0UlpVerified)
    all {
      not(waveInFlight),
      if (chosen == Set()) all {
        waveInFlight' = false,
        inflightWave' = inflightWave,
        rejectedRequests' = rejectedRequests + 1,
        nextWaveId' = nextWaveId,
      } else {
        nondet p = oneOf(chosen)
        all {
          waveInFlight' = true,
          inflightWave' = {
            waveId: nextWaveId,
            requestedMode: activeMode,
            provider: p,
            slabBasePtr: arenaSlabBasePtr,
            zeroCopy: true,
          },
          rejectedRequests' = rejectedRequests,
          nextWaveId' = nextWaveId + 1,
        }
      },
      activeMode' = activeMode,
      externalInstalled' = externalInstalled,
      externalVerified0Ulp' = externalVerified0Ulp,
      builtin0UlpVerified' = builtin0UlpVerified,
      arenaSlabBasePtr' = arenaSlabBasePtr,
      liveCowSlabs' = liveCowSlabs,
      completedWaves' = completedWaves,
    }
  }

  action completeWave: bool = all {
    waveInFlight,
    waveInFlight' = false,
    inflightWave' = inflightWave,
    completedWaves' = completedWaves.append(inflightWave),
    activeMode' = activeMode,
    externalInstalled' = externalInstalled,
    externalVerified0Ulp' = externalVerified0Ulp,
    builtin0UlpVerified' = builtin0UlpVerified,
    arenaSlabBasePtr' = arenaSlabBasePtr,
    liveCowSlabs' = liveCowSlabs,
    nextWaveId' = nextWaveId,
    rejectedRequests' = rejectedRequests,
  }

  // Simulate unverified startup probe (e.g., unknown GPU without 0-ULP witness) at safe-point.
  action loseBuiltinVerification: bool = all {
    not(waveInFlight),
    builtin0UlpVerified' = false,
    activeMode' = activeMode,
    externalInstalled' = externalInstalled,
    externalVerified0Ulp' = externalVerified0Ulp,
    waveInFlight' = waveInFlight,
    inflightWave' = inflightWave,
    arenaSlabBasePtr' = arenaSlabBasePtr,
    liveCowSlabs' = liveCowSlabs,
    nextWaveId' = nextWaveId,
    rejectedRequests' = rejectedRequests,
    completedWaves' = completedWaves,
  }

  action step = any {
    switchMode(FastCommodity),
    switchMode(Audit0ULP),
    registerExternalProvider(false),
    registerExternalProvider(true),
    submitWave,
    completeWave,
    loseBuiltinVerification,
  }

  // Core safety invariants:
  // 1. Audit Integrity: NO Audit0ULP wave ever runs on a non-0-ULP commodity provider.
  val auditIntegrityInv: bool =
    (not(waveInFlight) or inflightWave.requestedMode != Audit0ULP or
      providerSupports0Ulp(inflightWave.provider, builtin0UlpVerified, externalVerified0Ulp)) and
    completedWaves.foldl(true, (ok, w) =>
      ok and (w.requestedMode != Audit0ULP or
              w.provider == BuiltinAudit0Ulp or w.provider == ExternalVerified0Ulp))

  // 2. Zero-Copy COW KV Arena Custody: provider swaps never alias, copy, or drop KV slabs.
  val zeroCopyArenaCustodyInv: bool =
    arenaSlabBasePtr == 1001 and
    liveCowSlabs == 4 and
    (not(waveInFlight) or (inflightWave.zeroCopy and inflightWave.slabBasePtr == arenaSlabBasePtr)) and
    completedWaves.foldl(true, (ok, w) => ok and w.zeroCopy and w.slabBasePtr == 1001)

  val allSafetyInvariants: bool = auditIntegrityInv and zeroCopyArenaCustodyInv

  // Positive test: FastCommodity -> ExternalFast (ggml/mlx-c) -> Audit0ULP (fail-closed verified)
  run providerSwapAndAuditCustodyTest = {
    init
    .then(submitWave)          // FastCommodity -> VendorFastBarePtr
    .then(completeWave)
    .then(registerExternalProvider(false))
    .then(submitWave)          // FastCommodity -> ExternalFastBarePtr
    .then(completeWave)
    .then(switchMode(Audit0ULP))
    .then(submitWave)          // Audit0ULP -> BuiltinAudit0Ulp (never silently uses ExternalFast!)
    .then(completeWave)
    .then(loseBuiltinVerification)
    .then(submitWave)          // Audit0ULP with no verified provider -> rejected fail-closed!
    .then(all {
      assert(allSafetyInvariants),
      assert(completedWaves.length() == 3),
      assert(completedWaves[0].provider == VendorFastBarePtr),
      assert(completedWaves[1].provider == ExternalFastBarePtr),
      assert(completedWaves[2].provider == BuiltinAudit0Ulp),
      assert(rejectedRequests == 1),
      assert(not(waveInFlight)),
      init,
    })
  }

  // Negative mutant: silently downgrading an Audit0ULP request to ExternalFastBarePtr
  // MUST violate `auditIntegrityInv`.
  action badSilentAuditDowngradeMutant: bool = all {
    not(waveInFlight),
    activeMode == Audit0ULP,
    waveInFlight' = true,
    inflightWave' = {
      waveId: nextWaveId,
      requestedMode: Audit0ULP,
      provider: ExternalFastBarePtr,
      slabBasePtr: arenaSlabBasePtr,
      zeroCopy: true,
    },
    nextWaveId' = nextWaveId + 1,
    activeMode' = activeMode,
    externalInstalled' = externalInstalled,
    externalVerified0Ulp' = externalVerified0Ulp,
    builtin0UlpVerified' = builtin0UlpVerified,
    arenaSlabBasePtr' = arenaSlabBasePtr,
    liveCowSlabs' = liveCowSlabs,
    rejectedRequests' = rejectedRequests,
    completedWaves' = completedWaves,
  }

  run silentAuditDowngradeMutantCaughtTest = {
    init
    .then(switchMode(Audit0ULP))
    .then(badSilentAuditDowngradeMutant)
    .then(all {
      assert(not(auditIntegrityInv)),
      init,
    })
  }
}
