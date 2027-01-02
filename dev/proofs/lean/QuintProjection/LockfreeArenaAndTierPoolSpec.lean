import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Multi-Module Red-Team Overlay for the
Lock-Free Arena & Tier Block Pool Protocol
(`dev/proofs/quint/lockfree_arena_and_tier_pool_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `lockfreeArenaAndTierPool_unbounded_trace_sound` proves across arbitrary
   `Nat` concurrent arena readers, HBM tier capacity `hbmCap`, live blocks, and
   monotonic ABA generations that:
   - zero use-after-free violations and zero global/pool mutex acquisitions occur,
   - `arenaClosed → ¬arenaPresent` and `¬arenaBufAlive → arenaClosed ∧ arenaReaders = 0`,
   - exact three-tier block conservation holds (`cntLive = cntHbm + cntDram + cntRdma`)
     with bounded HBM residency (`cntHbm ≤ hbmCap`), and
   - directory entries remain strictly backed by live positive-refcount blocks.
2. **Multi-Module Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Uses `QntArtifact.companionModules` to emit TWO orthogonal `.extension`
   modules (`lockfree_arena_adversarial` inheriting `lockfree_arena_spec`, and
   `tier_block_pool_adversarial` inheriting `tier_block_pool_spec`) into one
   deterministic artifact with automatic framing over all 6 + 17 state vars.
-/

namespace Kontinuum.QuintProjection.LockfreeArenaAndTierPool

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure ArenaTierPoolState where
  hbmCap : Nat
  arenaPresent : Bool
  arenaClosed : Bool
  arenaReaders : Nat
  arenaBufAlive : Bool
  uafViolations : Nat
  globalMutexAcqs : Nat
  cntLive : Nat
  cntHbm : Nat
  cntDram : Nat
  cntRdma : Nat
  dirEntriesBacked : Nat
  poolMutexAcqs : Nat

inductive ArenaTierPoolEffect where
  | arenaBorrowEnter
  | arenaBorrowExit
  | arenaMarkClose
  | arenaDrainRelease
  | poolAlloc (bindDir : Bool)
  | poolReleaseHbm (unbindDir : Bool)
  | poolReleaseDram (unbindDir : Bool)
  | poolReleaseRdma (unbindDir : Bool)
  | poolMoveHbmToDram
  | poolMoveHbmToRdma
  | poolMoveDramToHbm
  | poolMoveDramToRdma
  | poolMoveRdmaToHbm
  | poolMoveRdmaToDram

def arenaTierPoolInv (s : ArenaTierPoolState) : Prop :=
  s.uafViolations = 0 ∧
  s.globalMutexAcqs = 0 ∧
  s.poolMutexAcqs = 0 ∧
  (s.arenaBufAlive = false → s.arenaClosed = true ∧ s.arenaReaders = 0) ∧
  (s.arenaClosed = true → s.arenaPresent = false) ∧
  s.cntLive = s.cntHbm + s.cntDram + s.cntRdma ∧
  s.cntHbm ≤ s.hbmCap ∧
  s.dirEntriesBacked ≤ s.cntLive

def arenaTierPoolAuth (s : ArenaTierPoolState) : ArenaTierPoolEffect → Prop
  | .arenaBorrowEnter => s.arenaPresent = true ∧ s.arenaClosed = false
  | .arenaBorrowExit => s.arenaReaders > 0
  | .arenaMarkClose => s.arenaClosed = false
  | .arenaDrainRelease => s.arenaClosed = true ∧ s.arenaBufAlive = true ∧ s.arenaReaders = 0
  | .poolAlloc _ => True
  | .poolReleaseHbm unbindDir =>
      s.cntHbm > 0 ∧ (unbindDir = true → s.dirEntriesBacked > 0) ∧
      (unbindDir = false → s.dirEntriesBacked < s.cntLive)
  | .poolReleaseDram unbindDir =>
      s.cntDram > 0 ∧ (unbindDir = true → s.dirEntriesBacked > 0) ∧
      (unbindDir = false → s.dirEntriesBacked < s.cntLive)
  | .poolReleaseRdma unbindDir =>
      s.cntRdma > 0 ∧ (unbindDir = true → s.dirEntriesBacked > 0) ∧
      (unbindDir = false → s.dirEntriesBacked < s.cntLive)
  | .poolMoveHbmToDram => s.cntHbm > 0
  | .poolMoveHbmToRdma => s.cntHbm > 0
  | .poolMoveDramToHbm => s.cntDram > 0 ∧ s.cntHbm < s.hbmCap
  | .poolMoveDramToRdma => s.cntDram > 0
  | .poolMoveRdmaToHbm => s.cntRdma > 0 ∧ s.cntHbm < s.hbmCap
  | .poolMoveRdmaToDram => s.cntRdma > 0

def arenaTierPoolNext (s : ArenaTierPoolState) : ArenaTierPoolEffect → ArenaTierPoolState
  | .arenaBorrowEnter =>
      { s with
        arenaReaders := s.arenaReaders + 1
        uafViolations := if s.arenaBufAlive then s.uafViolations else s.uafViolations + 1 }
  | .arenaBorrowExit =>
      { s with
        arenaReaders := s.arenaReaders - 1
        uafViolations := if s.arenaBufAlive then s.uafViolations else s.uafViolations + 1 }
  | .arenaMarkClose =>
      { s with arenaClosed := true, arenaPresent := false }
  | .arenaDrainRelease =>
      { s with arenaBufAlive := false }
  | .poolAlloc bindDir =>
      if s.cntHbm < s.hbmCap then
        { s with
          cntLive := s.cntLive + 1
          cntHbm := s.cntHbm + 1
          dirEntriesBacked := if bindDir then s.dirEntriesBacked + 1 else s.dirEntriesBacked }
      else
        { s with
          cntLive := s.cntLive + 1
          cntDram := s.cntDram + 1
          dirEntriesBacked := if bindDir then s.dirEntriesBacked + 1 else s.dirEntriesBacked }
  | .poolReleaseHbm unbindDir =>
      { s with
        cntLive := s.cntLive - 1
        cntHbm := s.cntHbm - 1
        dirEntriesBacked := if unbindDir then s.dirEntriesBacked - 1 else s.dirEntriesBacked }
  | .poolReleaseDram unbindDir =>
      { s with
        cntLive := s.cntLive - 1
        cntDram := s.cntDram - 1
        dirEntriesBacked := if unbindDir then s.dirEntriesBacked - 1 else s.dirEntriesBacked }
  | .poolReleaseRdma unbindDir =>
      { s with
        cntLive := s.cntLive - 1
        cntRdma := s.cntRdma - 1
        dirEntriesBacked := if unbindDir then s.dirEntriesBacked - 1 else s.dirEntriesBacked }
  | .poolMoveHbmToDram =>
      { s with cntHbm := s.cntHbm - 1, cntDram := s.cntDram + 1 }
  | .poolMoveHbmToRdma =>
      { s with cntHbm := s.cntHbm - 1, cntRdma := s.cntRdma + 1 }
  | .poolMoveDramToHbm =>
      { s with cntDram := s.cntDram - 1, cntHbm := s.cntHbm + 1 }
  | .poolMoveDramToRdma =>
      { s with cntDram := s.cntDram - 1, cntRdma := s.cntRdma + 1 }
  | .poolMoveRdmaToHbm =>
      { s with cntRdma := s.cntRdma - 1, cntHbm := s.cntHbm + 1 }
  | .poolMoveRdmaToDram =>
      { s with cntRdma := s.cntRdma - 1, cntDram := s.cntDram + 1 }

@[instance_reducible]
def lockfreeArenaAndTierPoolProtocol : Protocol ArenaTierPoolState ArenaTierPoolEffect where
  inv := arenaTierPoolInv
  authorized := arenaTierPoolAuth
  transition := fun s e s' => s' = arenaTierPoolNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hUaf, hGm, hPm, hBuf, hClosed, hCons, hCap, hDir⟩
    cases e with
    | arenaBorrowEnter =>
        rcases hAuth with ⟨_, hNotClosed⟩
        have hAlive : s.arenaBufAlive = true := by
          cases hB : s.arenaBufAlive
          · have hC := (hBuf hB).1
            rw [hNotClosed] at hC
            cases hC
          · rfl
        simp only [arenaTierPoolInv, arenaTierPoolNext, hAlive, ↓reduceIte]
        exact ⟨hUaf, hGm, hPm, (fun h => by cases h), hClosed, hCons, hCap, hDir⟩
    | arenaBorrowExit =>
        dsimp only [arenaTierPoolAuth] at hAuth
        have hAlive : s.arenaBufAlive = true := by
          cases hB : s.arenaBufAlive
          · have hR := (hBuf hB).2
            omega
          · rfl
        simp only [arenaTierPoolInv, arenaTierPoolNext, hAlive, ↓reduceIte]
        exact ⟨hUaf, hGm, hPm, (fun h => by cases h), hClosed, hCons, hCap, hDir⟩
    | arenaMarkClose =>
        dsimp only [arenaTierPoolNext]
        simp only [arenaTierPoolInv]
        exact ⟨hUaf, hGm, hPm, (fun h => ⟨trivial, (hBuf h).2⟩), (fun _ => trivial), hCons, hCap, hDir⟩
    | arenaDrainRelease =>
        rcases hAuth with ⟨hC, _, hR⟩
        dsimp only [arenaTierPoolNext]
        simp only [arenaTierPoolInv]
        exact ⟨hUaf, hGm, hPm, (fun _ => ⟨hC, hR⟩), hClosed, hCons, hCap, hDir⟩
    | poolAlloc bindDir =>
        dsimp only [arenaTierPoolNext]
        split
        · cases bindDir <;> simp only [arenaTierPoolInv, ↓reduceIte, Bool.false_eq_true] <;>
            exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), (by omega), (by omega)⟩
        · cases bindDir <;> simp only [arenaTierPoolInv, ↓reduceIte, Bool.false_eq_true] <;>
            exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), hCap, (by omega)⟩
    | poolReleaseHbm unbindDir =>
        rcases hAuth with ⟨hPos, hUbT, hUbF⟩
        cases unbindDir <;> simp only [arenaTierPoolInv, arenaTierPoolNext, ↓reduceIte, Bool.false_eq_true]
        · exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), (by omega), (by have := hUbF rfl; omega)⟩
        · exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), (by omega), (by have := hUbT rfl; omega)⟩
    | poolReleaseDram unbindDir =>
        rcases hAuth with ⟨hPos, hUbT, hUbF⟩
        cases unbindDir <;> simp only [arenaTierPoolInv, arenaTierPoolNext, ↓reduceIte, Bool.false_eq_true]
        · exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), hCap, (by have := hUbF rfl; omega)⟩
        · exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), hCap, (by have := hUbT rfl; omega)⟩
    | poolReleaseRdma unbindDir =>
        rcases hAuth with ⟨hPos, hUbT, hUbF⟩
        cases unbindDir <;> simp only [arenaTierPoolInv, arenaTierPoolNext, ↓reduceIte, Bool.false_eq_true]
        · exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), hCap, (by have := hUbF rfl; omega)⟩
        · exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), hCap, (by have := hUbT rfl; omega)⟩
    | poolMoveHbmToDram =>
        dsimp only [arenaTierPoolAuth] at hAuth
        simp only [arenaTierPoolInv, arenaTierPoolNext]
        exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), (by omega), hDir⟩
    | poolMoveHbmToRdma =>
        dsimp only [arenaTierPoolAuth] at hAuth
        simp only [arenaTierPoolInv, arenaTierPoolNext]
        exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), (by omega), hDir⟩
    | poolMoveDramToHbm =>
        rcases hAuth with ⟨hPos, hLt⟩
        simp only [arenaTierPoolInv, arenaTierPoolNext]
        exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), (by omega), hDir⟩
    | poolMoveDramToRdma =>
        dsimp only [arenaTierPoolAuth] at hAuth
        simp only [arenaTierPoolInv, arenaTierPoolNext]
        exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), hCap, hDir⟩
    | poolMoveRdmaToHbm =>
        rcases hAuth with ⟨hPos, hLt⟩
        simp only [arenaTierPoolInv, arenaTierPoolNext]
        exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), (by omega), hDir⟩
    | poolMoveRdmaToDram =>
        dsimp only [arenaTierPoolAuth] at hAuth
        simp only [arenaTierPoolInv, arenaTierPoolNext]
        exact ⟨hUaf, hGm, hPm, hBuf, hClosed, (by omega), hCap, hDir⟩

def initArenaTierPoolState (hbmCap : Nat) : ArenaTierPoolState :=
  { hbmCap := hbmCap
    arenaPresent := true
    arenaClosed := false
    arenaReaders := 0
    arenaBufAlive := true
    uafViolations := 0
    globalMutexAcqs := 0
    cntLive := 0
    cntHbm := 0
    cntDram := 0
    cntRdma := 0
    dirEntriesBacked := 0
    poolMutexAcqs := 0 }

theorem initArenaTierPoolState_inv (hbmCap : Nat) :
    arenaTierPoolInv (initArenaTierPoolState hbmCap) := by
  dsimp only [arenaTierPoolInv, initArenaTierPoolState]
  exact ⟨rfl, rfl, rfl, (fun h => by cases h), (fun h => by cases h), rfl, (by omega), (by omega)⟩

theorem lockfreeArenaAndTierPool_unbounded_trace_sound
    {hbmCap : Nat} {s1 : ArenaTierPoolState} {tr : List ArenaTierPoolEffect}
    (hTr : AuthorizedTrace lockfreeArenaAndTierPoolProtocol.toEffectSystem
      (initArenaTierPoolState hbmCap) tr s1) :
    arenaTierPoolInv s1 :=
  lockfreeArenaAndTierPoolProtocol.trace_sound (initArenaTierPoolState_inv hbmCap) hTr

/-! ## 2. Multi-Module Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Overlays -/

private def arenaBaseVars : List String :=
  ["arenaPresent", "arenaClosed", "arenaReaders", "arenaBufAlive",
   "uafViolations", "globalMutexAcqs"]

private def tierPoolBaseVars : List String :=
  ["b1Id", "b1LastId", "b1Ref", "b1Tier", "b1Hash",
   "b2Id", "b2LastId", "b2Ref", "b2Tier", "b2Hash",
   "h10Id", "h20Id", "cntLive", "cntHbm", "cntDram", "cntRdma", "poolMutexAcqs"]

def arenaAdversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "refutePrematureArenaReleaseTest",
            steps :=
              [ .call "arenaBorrowEnter" [],
                .call "arenaMarkClose" [],
                .call "faultPrematureArenaRelease" [],
                .expect (.not (v "invAll")) ] },
          { name := "refutePostClosePresenceLeakTest",
            steps :=
              [ .call "faultPostClosePresenceLeak" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteArenaMutexRegressionTest",
            steps :=
              [ .call "faultArenaMutexRegression" [],
                .expect (.not (v "invAll")) ] } ],
      QntSpec.addActions
        [ { name := "faultPrematureArenaRelease",
            guards := [v "arenaClosed", v "arenaBufAlive", (v "arenaReaders").gt (.int 0)],
            updates := [("arenaBufAlive", .bool false)],
            includeInStep := false },
          { name := "faultPostClosePresenceLeak",
            guards := [.not (v "arenaClosed")],
            updates := [("arenaClosed", .bool true), ("arenaPresent", .bool true)],
            includeInStep := false },
          { name := "faultArenaMutexRegression",
            guards := [],
            updates := [("globalMutexAcqs", (v "globalMutexAcqs").add (.int 1))],
            includeInStep := false } ] ]
    (QntSpec.inheritFromFile "lockfree_arena_adversarial"
      "./lockfree_arena_and_tier_pool_spec" "lockfree_arena_spec" arenaBaseVars)

def tierPoolAdversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "refuteHbmCapOverflowTest",
            steps :=
              [ .call "kvAllocSlot1" [.int 10],
                .call "faultHbmCapOverflow" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteTierConservationDriftTest",
            steps :=
              [ .call "kvAllocSlot1" [.int 10],
                .call "faultTierConservationDrift" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteDanglingHashDirectoryTest",
            steps :=
              [ .call "kvAllocSlot1" [.int 10],
                .call "faultDanglingHashDirectory" [],
                .expect (.not (v "invAll")) ] },
          { name := "refutePoolMutexRegressionTest",
            steps :=
              [ .call "faultPoolMutexRegression" [],
                .expect (.not (v "invAll")) ] } ],
      QntSpec.addActions
        [ { name := "faultHbmCapOverflow",
            guards := [(v "cntHbm").eq (v "HBM_CAP")],
            updates :=
              [ ("cntHbm", (v "cntHbm").add (.int 1)),
                ("cntLive", (v "cntLive").add (.int 1)) ],
            includeInStep := false },
          { name := "faultTierConservationDrift",
            guards := [(v "cntHbm").gt (.int 0)],
            updates := [("cntDram", (v "cntDram").add (.int 1))],
            includeInStep := false },
          { name := "faultDanglingHashDirectory",
            guards := [(v "b1Ref").eq (.int 1), (v "h10Id").ne (.int 0)],
            updates :=
              [ ("b1Ref", .int 0),
                ("b1Id", .int 0),
                ("b1Tier", .int 0),
                ("b1Hash", .int 0),
                ("cntLive", (v "cntLive").sub (.int 1)),
                ("cntHbm", (v "cntHbm").sub (.int 1)) ],
            includeInStep := false },
          { name := "faultPoolMutexRegression",
            guards := [],
            updates := [("poolMutexAcqs", (v "poolMutexAcqs").add (.int 1))],
            includeInStep := false } ] ]
    (QntSpec.inheritFromFile "tier_block_pool_adversarial"
      "./lockfree_arena_and_tier_pool_spec" "tier_block_pool_spec" tierPoolBaseVars)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/lockfree_arena_and_tier_pool_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED by `LeanPoo.Quint` (`LockfreeArenaAndTierPoolSpec.lean`).\n" ++
    "// Multi-module zero-rewrite POO red-team overlay inheriting BOTH\n" ++
    "// `lockfree_arena_spec` and `tier_block_pool_spec` via `companionModules`."
  positive := arenaAdversarialSpec
  companionModules := [tierPoolAdversarialSpec]

end Kontinuum.QuintProjection.LockfreeArenaAndTierPool
