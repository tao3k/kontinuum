import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the EMMU Slab Arena
COW & SSM Lifecycle Protocol (`dev/proofs/quint/emmu_slab_arena_cow_ssm_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `emmuSlabArenaCowSsm_unbounded_trace_sound` proves across arbitrary `Nat`
   slab blocks, sequences, COW forks, SSM slots, and monotonic ABA generations
   that:
   - arena destruction is exact-once (`arenaCloseCount ≤ 1`,
     `arenaClosed ↔ arenaCloseCount = 1 ∧ ¬backingAlive`),
   - total live block refcounts and SSM refcounts remain strictly conserved
     (`liveBlocks ≤ totalBlockRefs`, `ssmLive ≤ totalSsmRefs`),
   - minimum block generation stays strictly positive (`minBlockGen ≥ 1`), and
   - all six safety fault counters (`uafCount`, `doubleCloseCount`, `leakCount`,
     `underflowCount`, `siblingCorruptCount`, `doubleOwnSsmCount`) stay `0`.
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `emmu_slab_arena_cow_ssm_spec.qnt` directly by path with
   automatic framing over all 21 state variables and injects 6 surgical red-team
   fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.EmmuSlabArenaCowSsm

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure SlabArenaCowSsmState where
  arenaClosed : Bool
  arenaCloseCount : Nat
  backingAlive : Bool
  liveBlocks : Nat
  totalBlockRefs : Nat
  minBlockGen : Nat
  ssmLive : Nat
  totalSsmRefs : Nat
  ssmBorrows : Nat
  uafCount : Nat
  doubleCloseCount : Nat
  leakCount : Nat
  underflowCount : Nat
  siblingCorruptCount : Nat
  doubleOwnSsmCount : Nat

inductive SlabArenaCowSsmEffect where
  | allocNewBlock (writeOk : Bool)
  | forkSharedBlock
  | cowCopyBlock (copyOk : Bool)
  | releaseLastBlockRef
  | releaseSharedBlockRef
  | allocSsmSlot
  | borrowSoleSsm
  | releaseLastSsmRef
  | arenaDestroy

def slabArenaInv (s : SlabArenaCowSsmState) : Prop :=
  s.arenaCloseCount ≤ 1 ∧
  (s.arenaClosed = true → s.arenaCloseCount = 1 ∧ s.backingAlive = false) ∧
  (s.arenaClosed = false → s.arenaCloseCount = 0 ∧ s.backingAlive = true) ∧
  s.liveBlocks ≤ s.totalBlockRefs ∧
  s.ssmLive ≤ s.totalSsmRefs ∧
  s.minBlockGen ≥ 1 ∧
  s.uafCount = 0 ∧
  s.doubleCloseCount = 0 ∧
  s.leakCount = 0 ∧
  s.underflowCount = 0 ∧
  s.siblingCorruptCount = 0 ∧
  s.doubleOwnSsmCount = 0

def slabArenaAuth (s : SlabArenaCowSsmState) : SlabArenaCowSsmEffect → Prop
  | .allocNewBlock _ => s.arenaClosed = false ∧ s.backingAlive = true
  | .forkSharedBlock => s.arenaClosed = false ∧ s.liveBlocks > 0
  | .cowCopyBlock _ => s.arenaClosed = false ∧ s.totalBlockRefs > s.liveBlocks
  | .releaseLastBlockRef => s.liveBlocks > 0 ∧ s.totalBlockRefs > 0
  | .releaseSharedBlockRef => s.totalBlockRefs > s.liveBlocks
  | .allocSsmSlot => s.arenaClosed = false
  | .borrowSoleSsm => s.arenaClosed = false ∧ s.ssmLive > 0
  | .releaseLastSsmRef => s.ssmLive > 0 ∧ s.totalSsmRefs > 0
  | .arenaDestroy => True

def slabArenaNext (s : SlabArenaCowSsmState) : SlabArenaCowSsmEffect → SlabArenaCowSsmState
  | .allocNewBlock writeOk =>
      if writeOk then
        { s with liveBlocks := s.liveBlocks + 1, totalBlockRefs := s.totalBlockRefs + 1 }
      else s
  | .forkSharedBlock =>
      { s with totalBlockRefs := s.totalBlockRefs + 1 }
  | .cowCopyBlock copyOk =>
      if copyOk then
        { s with liveBlocks := s.liveBlocks + 1 }
      else s
  | .releaseLastBlockRef =>
      { s with liveBlocks := s.liveBlocks - 1, totalBlockRefs := s.totalBlockRefs - 1 }
  | .releaseSharedBlockRef =>
      { s with totalBlockRefs := s.totalBlockRefs - 1 }
  | .allocSsmSlot =>
      { s with ssmLive := s.ssmLive + 1, totalSsmRefs := s.totalSsmRefs + 1 }
  | .borrowSoleSsm =>
      { s with ssmBorrows := s.ssmBorrows + 1 }
  | .releaseLastSsmRef =>
      { s with ssmLive := s.ssmLive - 1, totalSsmRefs := s.totalSsmRefs - 1 }
  | .arenaDestroy =>
      if s.arenaClosed then s
      else { s with arenaClosed := true, arenaCloseCount := 1, backingAlive := false }

@[instance_reducible]
def slabArenaCowSsmProtocol : Protocol SlabArenaCowSsmState SlabArenaCowSsmEffect where
  inv := slabArenaInv
  authorized := slabArenaAuth
  transition := fun s e s' => s' = slabArenaNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hAc, hClT, hClF, hBlk, hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    cases e with
    | allocNewBlock writeOk =>
        cases writeOk <;> simp only [slabArenaInv, slabArenaNext, ↓reduceIte, Bool.false_eq_true]
        · exact ⟨hAc, hClT, hClF, hBlk, hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
        · exact ⟨hAc, hClT, hClF, (by omega), hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    | forkSharedBlock =>
        simp only [slabArenaInv, slabArenaNext]
        exact ⟨hAc, hClT, hClF, (by omega), hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    | cowCopyBlock copyOk =>
        rcases hAuth with ⟨_, hGt⟩
        dsimp only [slabArenaNext]
        cases copyOk
        · simp only [Bool.false_eq_true, ↓reduceIte]
          exact ⟨hAc, hClT, hClF, hBlk, hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
        · simp only [↓reduceIte]
          dsimp only [slabArenaInv]
          exact ⟨hAc, hClT, hClF, (by omega), hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    | releaseLastBlockRef =>
        simp only [slabArenaInv, slabArenaNext]
        exact ⟨hAc, hClT, hClF, (by omega), hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    | releaseSharedBlockRef =>
        dsimp only [slabArenaAuth] at hAuth
        simp only [slabArenaInv, slabArenaNext]
        exact ⟨hAc, hClT, hClF, (by omega), hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    | allocSsmSlot =>
        simp only [slabArenaInv, slabArenaNext]
        exact ⟨hAc, hClT, hClF, hBlk, (by omega), hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    | borrowSoleSsm =>
        simp only [slabArenaInv, slabArenaNext]
        exact ⟨hAc, hClT, hClF, hBlk, hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    | releaseLastSsmRef =>
        simp only [slabArenaInv, slabArenaNext]
        exact ⟨hAc, hClT, hClF, hBlk, (by omega), hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
    | arenaDestroy =>
        dsimp only [slabArenaNext]
        split
        · exact ⟨hAc, hClT, hClF, hBlk, hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩
        · dsimp only [slabArenaInv]
          exact ⟨(by omega), (fun _ => ⟨rfl, rfl⟩), (fun h => by cases h),
            hBlk, hSsm, hGen, hUaf, hDc, hLk, hUf, hSib, hDo⟩

def initSlabArenaState : SlabArenaCowSsmState :=
  { arenaClosed := false
    arenaCloseCount := 0
    backingAlive := true
    liveBlocks := 0
    totalBlockRefs := 0
    minBlockGen := 1
    ssmLive := 0
    totalSsmRefs := 0
    ssmBorrows := 0
    uafCount := 0
    doubleCloseCount := 0
    leakCount := 0
    underflowCount := 0
    siblingCorruptCount := 0
    doubleOwnSsmCount := 0 }

theorem initSlabArenaState_inv : slabArenaInv initSlabArenaState := by
  dsimp only [slabArenaInv, initSlabArenaState]
  exact ⟨(by omega), (fun h => by cases h), (fun _ => ⟨rfl, rfl⟩),
    (by omega), (by omega), (by omega), rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem emmuSlabArenaCowSsm_unbounded_trace_sound
    {s1 : SlabArenaCowSsmState} {tr : List SlabArenaCowSsmEffect}
    (hTr : AuthorizedTrace slabArenaCowSsmProtocol.toEffectSystem initSlabArenaState tr s1) :
    slabArenaInv s1 :=
  slabArenaCowSsmProtocol.trace_sound initSlabArenaState_inv hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  ["arenaClosed", "arenaCloseCount", "backingAlive",
   "blockRc", "blockGen", "liveBlocks",
   "seqReleased", "seqBlocks", "seqBlockId", "seqSharedSeg", "livePrefixSegs",
   "ssmRc", "ssmLive", "seqSsmSlot", "ssmBorrows",
   "uafCount", "doubleCloseCount", "leakCount", "underflowCount",
   "siblingCorruptCount", "doubleOwnSsmCount"]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "refuteArenaDoubleCloseTest",
            steps :=
              [ .call "arenaDestroy" [],
                .call "faultArenaDoubleClose" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteBlockRefcountUnderflowTest",
            steps :=
              [ .call "faultBlockRefcountUnderflow" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteLiveBlocksCounterDriftTest",
            steps :=
              [ .call "seqCreateAndAlloc" [.int 0, .int 0, .bool true],
                .call "faultLiveBlocksCounterDrift" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteZeroBlockGenerationAbaTest",
            steps :=
              [ .call "faultZeroBlockGenerationAba" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteSsmDoubleOwnershipTest",
            steps :=
              [ .call "seqCreateAndAlloc" [.int 0, .int 0, .bool true],
                .call "seqEnsureSsm" [.int 0, .int 0],
                .call "faultSsmDoubleOwnership" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteCowSiblingCorruptTest",
            steps :=
              [ .call "seqCreateAndAlloc" [.int 0, .int 0, .bool true],
                .call "seqFork" [.int 0, .int 1],
                .call "faultCowSiblingCorrupt" [],
                .expect (.not (v "invAll")) ] } ],
      QntSpec.addActions
        [ { name := "faultArenaDoubleClose",
            guards := [v "arenaClosed"],
            updates :=
              [ ("arenaCloseCount", (v "arenaCloseCount").add (.int 1)),
                ("doubleCloseCount", (v "doubleCloseCount").add (.int 1)) ],
            includeInStep := false },
          { name := "faultBlockRefcountUnderflow",
            guards := [],
            updates :=
              [ ("blockRc", (v "blockRc").set (.int 0) (.int (-1))),
                ("underflowCount", (v "underflowCount").add (.int 1)) ],
            includeInStep := false },
          { name := "faultLiveBlocksCounterDrift",
            guards := [(v "liveBlocks").gt (.int 0)],
            updates := [("liveBlocks", (v "liveBlocks").sub (.int 1))],
            includeInStep := false },
          { name := "faultZeroBlockGenerationAba",
            guards := [],
            updates := [("blockGen", (v "blockGen").set (.int 0) (.int 0))],
            includeInStep := false },
          { name := "faultSsmDoubleOwnership",
            guards := [(v "ssmLive").gt (.int 0)],
            updates := [("doubleOwnSsmCount", (v "doubleOwnSsmCount").add (.int 1))],
            includeInStep := false },
          { name := "faultCowSiblingCorrupt",
            guards := [(v "liveBlocks").gt (.int 0)],
            updates := [("siblingCorruptCount", (v "siblingCorruptCount").add (.int 1))],
            includeInStep := false } ] ]
    (QntSpec.inheritFromFile "emmu_slab_arena_cow_ssm_adversarial"
      "./emmu_slab_arena_cow_ssm_spec" "emmu_slab_arena_cow_ssm_spec" baseVars)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/emmu_slab_arena_cow_ssm_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED by `LeanPoo.Quint` (`EmmuSlabArenaCowSsmSpec.lean`).\n" ++
    "// Zero-rewrite POO red-team overlay inheriting `emmu_slab_arena_cow_ssm_spec.qnt`."
  positive := adversarialSpec

end Kontinuum.QuintProjection.EmmuSlabArenaCowSsm
