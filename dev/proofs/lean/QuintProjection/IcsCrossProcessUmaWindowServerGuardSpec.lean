import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Machine-Wide Cross-Process Unified Memory
& WindowServer Anti-Swap Admission Guard (`IcsCrossProcessUmaWindowServerGuardSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsCrossProcessUmaWindowServerGuard

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure HostUmaGuardState where
  totalRamMb          : Nat
  osReserveMb         : Nat
  liveExternalUsedMb  : Nat
  procAReservedMb     : Nat
  procBReservedMb     : Nat
  activePrimaries     : Nat
  kernelPressureLevel : Nat
  swapoutRate         : Nat
  lazyMmapRaceErr     : Nat
  windowServerFloorErr : Nat
  swapAdmitErr        : Nat
  stalePidLeakErr     : Nat
  dualPrimaryErr      : Nat
  releaseLeakErr      : Nat
  bgReloadPressureErr : Nat
  procAActiveWsMb     : Nat
  procADirtyKvMb      : Nat
  effectiveAvailMb    : Nat
  zeroSwapAvailMb     : Nat
  antiSwapMarginMb    : Nat
  moeSpoofErr         : Nat
  dirtyKvSwapFloorErr : Nat
  dualPrimaryWsBypassErr : Nat

inductive HostUmaGuardEffect where
  | procAAcquirePrimary
  | procAAcquireSparseMoEPrimary
  | procBAcquireAux
  | procAReleasePrimary
  | procAReleaseSparseMoEPrimary
  | procACrashAndReapStalePid
  | procBReleaseAux
  | bgReloadUnderNominalHeadroom

def hostUmaInv (s : HostUmaGuardState) : Prop :=
  s.osReserveMb ≤ s.totalRamMb ∧
  s.liveExternalUsedMb + s.procAReservedMb + s.procBReservedMb + s.osReserveMb ≤ s.totalRamMb ∧
  s.procAActiveWsMb ≤ s.procAReservedMb ∧
  (s.procAActiveWsMb = 0 ∨ s.procAActiveWsMb + s.antiSwapMarginMb ≤ s.effectiveAvailMb) ∧
  (s.procADirtyKvMb = 0 ∨ s.procADirtyKvMb + s.antiSwapMarginMb ≤ s.zeroSwapAvailMb) ∧
  s.activePrimaries ≤ 1 ∧
  s.lazyMmapRaceErr = 0 ∧
  s.windowServerFloorErr = 0 ∧
  s.swapAdmitErr = 0 ∧
  s.stalePidLeakErr = 0 ∧
  s.dualPrimaryErr = 0 ∧
  s.releaseLeakErr = 0 ∧
  s.bgReloadPressureErr = 0 ∧
  s.moeSpoofErr = 0 ∧
  s.dirtyKvSwapFloorErr = 0 ∧
  s.dualPrimaryWsBypassErr = 0

def hostUmaAuth (s : HostUmaGuardState) : HostUmaGuardEffect → Prop
  | .procAAcquirePrimary =>
      s.procAReservedMb = 0 ∧
      s.activePrimaries = 0 ∧
      s.kernelPressureLevel < 2 ∧
      s.swapoutRate = 0 ∧
      s.liveExternalUsedMb + 15000 + s.procBReservedMb + s.osReserveMb ≤ s.totalRamMb
  | .procAAcquireSparseMoEPrimary =>
      s.procAReservedMb = 0 ∧
      s.activePrimaries = 0 ∧
      s.kernelPressureLevel < 2 ∧
      s.swapoutRate = 0 ∧
      s.liveExternalUsedMb + 14411 + s.procBReservedMb + s.osReserveMb ≤ s.totalRamMb ∧
      4901 + s.antiSwapMarginMb ≤ s.effectiveAvailMb ∧
      640 + s.antiSwapMarginMb ≤ s.zeroSwapAvailMb
  | .procBAcquireAux =>
      s.procBReservedMb = 0 ∧
      s.kernelPressureLevel < 2 ∧
      s.swapoutRate = 0 ∧
      s.liveExternalUsedMb + s.procAReservedMb + 2500 + s.osReserveMb ≤ s.totalRamMb
  | .procAReleasePrimary =>
      s.procAReservedMb = 15000 ∧ s.procAActiveWsMb = 0 ∧ s.activePrimaries ≥ 1
  | .procAReleaseSparseMoEPrimary =>
      s.procAReservedMb = 14411 ∧ s.procAActiveWsMb = 4901 ∧ s.activePrimaries ≥ 1
  | .procACrashAndReapStalePid =>
      s.procAReservedMb ≥ 14411 ∧ s.activePrimaries ≥ 1
  | .procBReleaseAux =>
      s.procBReservedMb = 2500
  | .bgReloadUnderNominalHeadroom =>
      s.kernelPressureLevel = 0 ∧ s.swapoutRate = 0

def hostUmaStep (s : HostUmaGuardState) :
    HostUmaGuardEffect → HostUmaGuardState
  | .procAAcquirePrimary =>
      { s with procAReservedMb := 15000, procAActiveWsMb := 0, procADirtyKvMb := 0,
               activePrimaries := s.activePrimaries + 1 }
  | .procAAcquireSparseMoEPrimary =>
      { s with procAReservedMb := 14411, procAActiveWsMb := 4901, procADirtyKvMb := 640,
               activePrimaries := s.activePrimaries + 1 }
  | .procBAcquireAux =>
      { s with procBReservedMb := 2500 }
  | .procAReleasePrimary =>
      { s with procAReservedMb := 0, procAActiveWsMb := 0, procADirtyKvMb := 0,
               activePrimaries := s.activePrimaries - 1 }
  | .procAReleaseSparseMoEPrimary =>
      { s with procAReservedMb := 0, procAActiveWsMb := 0, procADirtyKvMb := 0,
               activePrimaries := s.activePrimaries - 1 }
  | .procACrashAndReapStalePid =>
      { s with procAReservedMb := 0, procAActiveWsMb := 0, procADirtyKvMb := 0,
               activePrimaries := s.activePrimaries - 1 }
  | .procBReleaseAux =>
      { s with procBReservedMb := 0 }
  | .bgReloadUnderNominalHeadroom => s

def hostUmaInit : HostUmaGuardState :=
  { totalRamMb             := 32768,
    osReserveMb            := 11468,
    liveExternalUsedMb     := 3000,
    procAReservedMb        := 0,
    procBReservedMb        := 0,
    activePrimaries        := 0,
    kernelPressureLevel    := 0,
    swapoutRate            := 0,
    lazyMmapRaceErr        := 0,
    windowServerFloorErr   := 0,
    swapAdmitErr           := 0,
    stalePidLeakErr        := 0,
    dualPrimaryErr         := 0,
    releaseLeakErr         := 0,
    bgReloadPressureErr    := 0,
    procAActiveWsMb        := 0,
    procADirtyKvMb         := 0,
    effectiveAvailMb       := 7305,
    zeroSwapAvailMb        := 5498,
    antiSwapMarginMb       := 1638,
    moeSpoofErr            := 0,
    dirtyKvSwapFloorErr    := 0,
    dualPrimaryWsBypassErr := 0 }

@[instance_reducible]
def hostUmaProtocol : Protocol HostUmaGuardState HostUmaGuardEffect where
  inv := hostUmaInv
  authorized := hostUmaAuth
  transition := fun s e s' => s' = hostUmaStep s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hRes, hBud, hWsLe, hWsHead, hKvHead, hPrim, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    cases e with
    | procAAcquirePrimary =>
        simp only [hostUmaStep, hostUmaInv, hostUmaAuth] at hAuth ⊢
        exact ⟨hRes, by omega, by omega, Or.inl True.intro, Or.inl True.intro, by omega, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | procAAcquireSparseMoEPrimary =>
        simp only [hostUmaStep, hostUmaInv, hostUmaAuth] at hAuth ⊢
        exact ⟨hRes, by omega, by omega, Or.inr hAuth.2.2.2.2.2.1, Or.inr hAuth.2.2.2.2.2.2, by omega, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | procBAcquireAux =>
        simp only [hostUmaStep, hostUmaInv, hostUmaAuth] at hAuth ⊢
        exact ⟨hRes, by omega, hWsLe, hWsHead, hKvHead, hPrim, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | procAReleasePrimary =>
        simp only [hostUmaStep, hostUmaInv, hostUmaAuth] at hAuth ⊢
        exact ⟨hRes, by omega, by omega, Or.inl True.intro, Or.inl True.intro, by omega, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | procAReleaseSparseMoEPrimary =>
        simp only [hostUmaStep, hostUmaInv, hostUmaAuth] at hAuth ⊢
        exact ⟨hRes, by omega, by omega, Or.inl True.intro, Or.inl True.intro, by omega, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | procACrashAndReapStalePid =>
        simp only [hostUmaStep, hostUmaInv, hostUmaAuth] at hAuth ⊢
        exact ⟨hRes, by omega, by omega, Or.inl True.intro, Or.inl True.intro, by omega, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | procBReleaseAux =>
        simp only [hostUmaStep, hostUmaInv, hostUmaAuth] at hAuth ⊢
        exact ⟨hRes, by omega, hWsLe, hWsHead, hKvHead, hPrim, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | bgReloadUnderNominalHeadroom =>
        simp only [hostUmaStep, hostUmaInv]
        exact ⟨hRes, hBud, hWsLe, hWsHead, hKvHead, hPrim, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩

theorem hostUmaInit_inv : hostUmaInv hostUmaInit := by
  refine ⟨by decide, by decide, by decide, Or.inl rfl, Or.inl rfl, by decide, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem hostUma_trace_soundness
    {s0 s1 : HostUmaGuardState} {tr : List HostUmaGuardEffect}
    (hinit : hostUmaProtocol.inv s0)
    (htr : AuthorizedTrace hostUmaProtocol.toEffectSystem s0 tr s1) :
    hostUmaInv s1 :=
  hostUmaProtocol.trace_sound hinit htr

/-! ## 2. Positive Quint Specification (`ics_cross_process_uma_windowserver_guard_spec`) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "crossProcessUmaWindowServerGuardTest",
            steps :=
              [ .call "procAAcquirePrimary" [],
                .call "procBAcquireAux" [],
                .call "bgReloadUnderNominalHeadroom" [],
                .call "procACrashAndReapStalePid" [],
                .call "procAAcquireSparseMoEPrimary" [],
                .call "procAReleaseSparseMoEPrimary" [],
                .call "procAAcquirePrimary" [],
                .call "procAReleasePrimary" [],
                .call "procBReleaseAux" [],
                .expect (.conj
                  [ (v "procAReservedMb").eq (.int 0),
                    (v "procAActiveWsMb").eq (.int 0),
                    (v "procADirtyKvMb").eq (.int 0),
                    (v "procBReservedMb").eq (.int 0),
                    (v "activePrimaries").eq (.int 0),
                    (v "lazyMmapRaceErr").eq (.int 0),
                    (v "windowServerFloorErr").eq (.int 0),
                    (v "swapAdmitErr").eq (.int 0),
                    (v "stalePidLeakErr").eq (.int 0),
                    (v "dualPrimaryErr").eq (.int 0),
                    (v "releaseLeakErr").eq (.int 0),
                    (v "bgReloadPressureErr").eq (.int 0),
                    (v "moeSpoofErr").eq (.int 0),
                    (v "dirtyKvSwapFloorErr").eq (.int 0),
                    (v "dualPrimaryWsBypassErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "windowServerFloorAndBudgetInv",
            expr := .conj
              [ (v "procAReservedMb").ge (.int 0),
                (v "procAActiveWsMb").ge (.int 0),
                (v "procAActiveWsMb").le (v "procAReservedMb"),
                (v "procBReservedMb").ge (.int 0),
                (v "activePrimaries").ge (.int 0),
                (v "activePrimaries").le (.int 1),
                ((((v "liveExternalUsedMb").add (v "procAReservedMb")).add (v "procBReservedMb")).add (v "osReserveMb")).le (v "totalRamMb"),
                .or ((v "procAActiveWsMb").eq (.int 0)) (((v "procAActiveWsMb").add (v "antiSwapMarginMb")).le (v "effectiveAvailMb")),
                .or ((v "procADirtyKvMb").eq (.int 0)) (((v "procADirtyKvMb").add (v "antiSwapMarginMb")).le (v "zeroSwapAvailMb")) ] },
          { name := "zeroCrossProcessGuardFaultsInv",
            expr := .conj
              [ (v "lazyMmapRaceErr").eq (.int 0),
                (v "windowServerFloorErr").eq (.int 0),
                (v "swapAdmitErr").eq (.int 0),
                (v "stalePidLeakErr").eq (.int 0),
                (v "dualPrimaryErr").eq (.int 0),
                (v "releaseLeakErr").eq (.int 0),
                (v "bgReloadPressureErr").eq (.int 0),
                (v "moeSpoofErr").eq (.int 0),
                (v "dirtyKvSwapFloorErr").eq (.int 0),
                (v "dualPrimaryWsBypassErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "procAAcquirePrimary",
            guards :=
              [ (v "procAReservedMb").eq (.int 0),
                (v "activePrimaries").eq (.int 0),
                (v "kernelPressureLevel").lt (.int 2),
                (v "swapoutRate").eq (.int 0),
                ((((v "liveExternalUsedMb").add (.int 15000)).add (v "procBReservedMb")).add (v "osReserveMb")).le (v "totalRamMb") ],
            updates :=
              [ ("procAReservedMb", .int 15000),
                ("procAActiveWsMb", .int 0),
                ("procADirtyKvMb", .int 0),
                ("activePrimaries", (v "activePrimaries").add (.int 1)) ] },
          { name := "procAAcquireSparseMoEPrimary",
            guards :=
              [ (v "procAReservedMb").eq (.int 0),
                (v "activePrimaries").eq (.int 0),
                (v "kernelPressureLevel").lt (.int 2),
                (v "swapoutRate").eq (.int 0),
                ((((v "liveExternalUsedMb").add (.int 14411)).add (v "procBReservedMb")).add (v "osReserveMb")).le (v "totalRamMb"),
                ((QntExpr.int 4901).add (v "antiSwapMarginMb")).le (v "effectiveAvailMb"),
                ((QntExpr.int 640).add (v "antiSwapMarginMb")).le (v "zeroSwapAvailMb") ],
            updates :=
              [ ("procAReservedMb", .int 14411),
                ("procAActiveWsMb", .int 4901),
                ("procADirtyKvMb", .int 640),
                ("activePrimaries", (v "activePrimaries").add (.int 1)) ] },
          { name := "procBAcquireAux",
            guards :=
              [ (v "procBReservedMb").eq (.int 0),
                (v "kernelPressureLevel").lt (.int 2),
                (v "swapoutRate").eq (.int 0),
                ((((v "liveExternalUsedMb").add (v "procAReservedMb")).add (.int 2500)).add (v "osReserveMb")).le (v "totalRamMb") ],
            updates :=
              [ ("procBReservedMb", .int 2500) ] },
          { name := "procAReleasePrimary",
            guards := [ (v "procAReservedMb").eq (.int 15000), (v "procAActiveWsMb").eq (.int 0), (v "activePrimaries").ge (.int 1) ],
            updates :=
              [ ("procAReservedMb", .int 0),
                ("procAActiveWsMb", .int 0),
                ("procADirtyKvMb", .int 0),
                ("activePrimaries", (v "activePrimaries").sub (.int 1)) ] },
          { name := "procAReleaseSparseMoEPrimary",
            guards := [ (v "procAReservedMb").eq (.int 14411), (v "procAActiveWsMb").eq (.int 4901), (v "activePrimaries").ge (.int 1) ],
            updates :=
              [ ("procAReservedMb", .int 0),
                ("procAActiveWsMb", .int 0),
                ("procADirtyKvMb", .int 0),
                ("activePrimaries", (v "activePrimaries").sub (.int 1)) ] },
          { name := "procACrashAndReapStalePid",
            guards := [ (v "procAReservedMb").ge (.int 14411), (v "activePrimaries").ge (.int 1) ],
            updates :=
              [ ("procAReservedMb", .int 0),
                ("procAActiveWsMb", .int 0),
                ("procADirtyKvMb", .int 0),
                ("activePrimaries", (v "activePrimaries").sub (.int 1)) ] },
          { name := "procBReleaseAux",
            guards := [ (v "procBReservedMb").eq (.int 2500) ],
            updates := [ ("procBReservedMb", .int 0) ] },
          { name := "bgReloadUnderNominalHeadroom",
            guards := [ (v "kernelPressureLevel").eq (.int 0), (v "swapoutRate").eq (.int 0) ],
            updates := [] } ],
      QntSpec.addVars
        [ { name := "totalRamMb",             ty := .int, init := .int 32768 },
          { name := "osReserveMb",            ty := .int, init := .int 11468 },
          { name := "liveExternalUsedMb",     ty := .int, init := .int 3000 },
          { name := "procAReservedMb",        ty := .int, init := .int 0 },
          { name := "procBReservedMb",        ty := .int, init := .int 0 },
          { name := "activePrimaries",        ty := .int, init := .int 0 },
          { name := "kernelPressureLevel",    ty := .int, init := .int 0 },
          { name := "swapoutRate",            ty := .int, init := .int 0 },
          { name := "lazyMmapRaceErr",        ty := .int, init := .int 0 },
          { name := "windowServerFloorErr",   ty := .int, init := .int 0 },
          { name := "swapAdmitErr",           ty := .int, init := .int 0 },
          { name := "stalePidLeakErr",        ty := .int, init := .int 0 },
          { name := "dualPrimaryErr",         ty := .int, init := .int 0 },
          { name := "releaseLeakErr",         ty := .int, init := .int 0 },
          { name := "bgReloadPressureErr",    ty := .int, init := .int 0 },
          { name := "procAActiveWsMb",        ty := .int, init := .int 0 },
          { name := "procADirtyKvMb",         ty := .int, init := .int 0 },
          { name := "effectiveAvailMb",       ty := .int, init := .int 7305 },
          { name := "zeroSwapAvailMb",        ty := .int, init := .int 5498 },
          { name := "antiSwapMarginMb",       ty := .int, init := .int 1638 },
          { name := "moeSpoofErr",            ty := .int, init := .int 0 },
          { name := "dirtyKvSwapFloorErr",    ty := .int, init := .int 0 },
          { name := "dualPrimaryWsBypassErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_cross_process_uma_windowserver_guard_spec")

/-! ## 3. Seven Kernel-Checked Adversarial Delta Mutants (`[RED-NEG-UM-1..7]`) -/

def neg1LazyMmapSecondPrimary : QntSpec :=
  positiveSpec.deriveMutant "neg1_lazy_mmap_second_primary_admitted"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitSecond14GbPrimaryOverLazyMmap",
          guards := [(v "lazyMmapRaceErr").eq (.int 0)],
          updates := [("lazyMmapRaceErr", .int 1), ("activePrimaries", .int 2)] } ]

def neg2WindowServerFloorBreach : QntSpec :=
  positiveSpec.deriveMutant "neg2_windowserver_os_floor_breached"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitModelBreachingWindowServerFloor",
          guards := [(v "windowServerFloorErr").eq (.int 0)],
          updates := [("windowServerFloorErr", .int 1)] } ]

def neg3AdmitDuringActiveSwapout : QntSpec :=
  positiveSpec.deriveMutant "neg3_admit_model_during_active_swapout"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitModelWhileWindowServerSwapping",
          guards := [(v "swapAdmitErr").eq (.int 0)],
          updates := [("swapAdmitErr", .int 1)] } ]

def neg4StalePidNotReaped : QntSpec :=
  positiveSpec.deriveMutant "neg4_stale_dead_pid_lease_not_reaped"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugLeakDeadPidReservationForever",
          guards := [(v "stalePidLeakErr").eq (.int 0)],
          updates := [("stalePidLeakErr", .int 1)] } ]

def neg5DualPrimaryCrossProcess : QntSpec :=
  positiveSpec.deriveMutant "neg5_dual_primary_cross_process_collision"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBypassCrossProcessSinglePrimaryMutex",
          guards := [(v "dualPrimaryErr").eq (.int 0)],
          updates := [("dualPrimaryErr", .int 1), ("activePrimaries", .int 2)] } ]

def neg6SessionCloseLeaksLease : QntSpec :=
  positiveSpec.deriveMutant "neg6_session_close_leaks_uma_lease"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugCloseSessionWithoutReleasingUmaLease",
          guards := [(v "releaseLeakErr").eq (.int 0)],
          updates := [("releaseLeakErr", .int 1)] } ]

def neg7BgReloadIgnoresPressure : QntSpec :=
  positiveSpec.deriveMutant "neg7_bg_cold_reload_ignores_host_pressure"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugBgReloadPromotesSlabUnderKernelWarnOrSwap",
          guards := [(v "bgReloadPressureErr").eq (.int 0)],
          updates := [("bgReloadPressureErr", .int 1)] } ]

def neg8MoeSpoofDropsBelowFloor : QntSpec :=
  positiveSpec.deriveMutant "neg8_moe_metadata_spoof_drops_below_floor"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitSpoofedMoeBelowAntiSpoofFloor",
          guards := [(v "moeSpoofErr").eq (.int 0)],
          updates := [("moeSpoofErr", .int 1)] } ]

def neg9DirtyKvBreachesZeroSwapFloor : QntSpec :=
  positiveSpec.deriveMutant "neg9_dirty_kv_breaches_zero_swap_floor"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitDirtyKvWithoutZeroSwapCushion",
          guards := [(v "dirtyKvSwapFloorErr").eq (.int 0)],
          updates := [("dirtyKvSwapFloorErr", .int 1)] } ]

def neg10DualPrimaryActiveWsBypass : QntSpec :=
  positiveSpec.deriveMutant "neg10_dual_primary_uses_active_ws_bypass"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitSecondMoePrimaryUsingActiveWsPoolCap",
          guards := [(v "dualPrimaryWsBypassErr").eq (.int 0)],
          updates := [("dualPrimaryWsBypassErr", .int 1), ("activePrimaries", .int 2)] } ]

theorem neg1_preserves_oracle :
    neg1LazyMmapSecondPrimary.vars = positiveSpec.vars ∧
    neg1LazyMmapSecondPrimary.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2WindowServerFloorBreach.vars = positiveSpec.vars ∧
    neg2WindowServerFloorBreach.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3AdmitDuringActiveSwapout.vars = positiveSpec.vars ∧
    neg3AdmitDuringActiveSwapout.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4StalePidNotReaped.vars = positiveSpec.vars ∧
    neg4StalePidNotReaped.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5DualPrimaryCrossProcess.vars = positiveSpec.vars ∧
    neg5DualPrimaryCrossProcess.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6SessionCloseLeaksLease.vars = positiveSpec.vars ∧
    neg6SessionCloseLeaksLease.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7BgReloadIgnoresPressure.vars = positiveSpec.vars ∧
    neg7BgReloadIgnoresPressure.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8MoeSpoofDropsBelowFloor.vars = positiveSpec.vars ∧
    neg8MoeSpoofDropsBelowFloor.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg9_preserves_oracle :
    neg9DirtyKvBreachesZeroSwapFloor.vars = positiveSpec.vars ∧
    neg9DirtyKvBreachesZeroSwapFloor.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg10_preserves_oracle :
    neg10DualPrimaryActiveWsBypass.vars = positiveSpec.vars ∧
    neg10DualPrimaryActiveWsBypass.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_cross_process_uma_windowserver_guard_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsCrossProcessUmaWindowServerGuardSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1LazyMmapSecondPrimary,
      neg2WindowServerFloorBreach,
      neg3AdmitDuringActiveSwapout,
      neg4StalePidNotReaped,
      neg5DualPrimaryCrossProcess,
      neg6SessionCloseLeaksLease,
      neg7BgReloadIgnoresPressure,
      neg8MoeSpoofDropsBelowFloor,
      neg9DirtyKvBreachesZeroSwapFloor,
      neg10DualPrimaryActiveWsBypass ]
  deltaBase := some "ics_cross_process_uma_windowserver_guard_base"

end Kontinuum.QuintProjection.IcsCrossProcessUmaWindowServerGuard
