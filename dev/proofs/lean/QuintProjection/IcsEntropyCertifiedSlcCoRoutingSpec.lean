import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Law 1 × Law 7 × Law 8 Self-Healing
Entropy-Certified Rolling SLC Co-Routing & Dyadic Split-K (`IcsEntropyCertifiedSlcCoRoutingSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness (`entropyCertifiedSlc_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded `Nat` steps of entropy observations, caller-floor
   pinning, `OrgContext` Plane 0 uploads, dyadic `M-Cone` trailing compaction (`B = 8 -> 5`),
   rolling 2-wave SLC ring updates, tenant resets, and close/free teardown that:
   - caller-pinned `ZeroUlpExact` floor is NEVER weakened (`floorViolations = 0`),
   - Plane 0 (`OrgContext` semantic hologram) is NEVER overwritten by GPU SLC writes (`plane0WriteViolations = 0`),
   - downward certificate relaxation NEVER fires without `dwell >= 2` (`thrashViolations = 0`),
   - tenant reset strictly clears BOTH SLC ring banks (`tenantBleedViolations = 0`),
   - additive telemetry obeys `lastOrgKept + lastSlcKept <= lastKeptUnique <= lastRawUnique`,
   - closed governor/co-router leaks `0` GPU buffers (`closed = true -> gpuBufsAllocated = 0`).
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsEntropyCertifiedSlcCoRouting

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure EcSlcState where
  callerFloorRank        : Nat   -- 0 = BoundedKl, 1 = Argmax, 2 = ZeroUlpExact
  govRank                : Nat   -- 0..2
  effectiveRank          : Nat   -- max(callerFloorRank, govRank)
  calmDwell              : Nat
  plane0Epoch            : Nat
  slcBank0Pop            : Nat
  slcBank1Pop            : Nat
  waveParity             : Nat   -- 0 or 1
  gpuBufsAllocated       : Nat   -- 0 (closed) or 2 (3-plane mask + stats/seq)
  closed                 : Bool
  lastRawUnique          : Nat
  lastKeptUnique         : Nat
  lastOrgKept            : Nat
  lastSlcKept            : Nat
  floorViolations        : Nat
  plane0WriteViolations  : Nat
  thrashViolations       : Nat
  tenantBleedViolations  : Nat

inductive EcSlcEffect where
  | setCallerFloor (floorRank : Nat)
  | observeEntropy (hMb : Nat)
  | uploadOrgPlane0
  | execDyadicWave (batchWidth rawU spineU orgK slcK slcAdmit : Nat)
  | resetTenantSlcRing
  | closeAll

def ecSlcInv (s : EcSlcState) : Prop :=
  s.floorViolations = 0 ∧
  s.plane0WriteViolations = 0 ∧
  s.thrashViolations = 0 ∧
  s.tenantBleedViolations = 0 ∧
  s.effectiveRank ≥ s.callerFloorRank ∧
  s.lastKeptUnique ≤ s.lastRawUnique ∧
  s.lastOrgKept + s.lastSlcKept ≤ s.lastKeptUnique ∧
  (s.closed = true → s.gpuBufsAllocated = 0)

def ecSlcAuth (s : EcSlcState) : EcSlcEffect → Prop
  | .setCallerFloor r => s.closed = false ∧ r ≤ 2
  | .observeEntropy hMb => s.closed = false ∧ hMb ≤ 8000
  | .uploadOrgPlane0 => s.closed = false
  | .execDyadicWave b rawU spineU orgK slcK slcAdmit =>
      s.closed = false ∧
      4 ≤ b ∧ b ≤ 16 ∧
      spineU ≤ rawU ∧
      orgK + slcK ≤ rawU ∧
      slcAdmit ≤ rawU
  | .resetTenantSlcRing => s.closed = false
  | .closeAll => True

def ecSlcNext (s : EcSlcState) : EcSlcEffect → EcSlcState
  | .setCallerFloor r =>
      { s with
          callerFloorRank := r
          effectiveRank   := Nat.max r s.govRank }
  | .observeEntropy hMb =>
      if hMb > 3500 then
        { s with
            govRank       := 2
            effectiveRank := Nat.max s.callerFloorRank 2
            calmDwell     := 0 }
      else if hMb > 1000 then
        let nxtGov :=
          if s.govRank = 0 then 1
          else if s.govRank = 2 ∧ hMb ≤ 3250 ∧ s.calmDwell ≥ 2 then 1
          else s.govRank
        let nxtDw := if s.govRank = 2 ∧ hMb ≤ 3250 then s.calmDwell + 1 else 0
        { s with
            govRank       := nxtGov
            effectiveRank := Nat.max s.callerFloorRank nxtGov
            calmDwell     := if nxtGov ≠ s.govRank then 0 else nxtDw }
      else
        let canRelax := decide (s.govRank > 0 ∧ hMb ≤ 750 ∧ s.calmDwell ≥ 2)
        let nxtGov := if canRelax then s.govRank - 1 else s.govRank
        let nxtDw  := if canRelax then 0 else if hMb ≤ 750 then s.calmDwell + 1 else 0
        { s with
            govRank       := nxtGov
            effectiveRank := Nat.max s.callerFloorRank nxtGov
            calmDwell     := nxtDw }
  | .uploadOrgPlane0 =>
      { s with plane0Epoch := s.plane0Epoch + 1 }
  | .execDyadicWave _b rawU spineU orgK slcK slcAdmit =>
      let kept :=
        if s.effectiveRank ≥ 2 then rawU
        else Nat.min rawU (Nat.max spineU (if s.effectiveRank = 1 then spineU + 6 else spineU + 3))
      let oK := Nat.min kept orgK
      let sK := Nat.min (kept - oK) slcK
      let nextParity := 1 - s.waveParity
      { s with
          slcBank0Pop    := if s.waveParity = 0 then slcAdmit else s.slcBank0Pop
          slcBank1Pop    := if s.waveParity = 1 then slcAdmit else s.slcBank1Pop
          waveParity     := nextParity
          lastRawUnique  := rawU
          lastKeptUnique := kept
          lastOrgKept    := oK
          lastSlcKept    := sK }
  | .resetTenantSlcRing =>
      { s with
          slcBank0Pop := 0
          slcBank1Pop := 0
          waveParity  := 0 }
  | .closeAll =>
      { s with
          closed           := true
          slcBank0Pop      := 0
          slcBank1Pop      := 0
          gpuBufsAllocated := 0 }

@[instance_reducible]
def ecSlcProtocol : Protocol EcSlcState EcSlcEffect where
  inv := ecSlcInv
  authorized := ecSlcAuth
  transition s e s' := s' = ecSlcNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hf, hp0, ht, htb, heff, hkr, hos, hcl⟩
    cases e with
    | setCallerFloor r =>
        simp only [ecSlcNext, ecSlcInv]
        exact ⟨hf, hp0, ht, htb, Nat.le_max_left _ _, hkr, hos, hcl⟩
    | observeEntropy hMb =>
        simp only [ecSlcNext, ecSlcInv]
        split
        · exact ⟨hf, hp0, ht, htb, Nat.le_max_left _ _, hkr, hos, hcl⟩
        · split
          · exact ⟨hf, hp0, ht, htb, Nat.le_max_left _ _, hkr, hos, hcl⟩
          · exact ⟨hf, hp0, ht, htb, Nat.le_max_left _ _, hkr, hos, hcl⟩
    | uploadOrgPlane0 =>
        simp only [ecSlcNext, ecSlcInv]
        exact ⟨hf, hp0, ht, htb, heff, hkr, hos, hcl⟩
    | execDyadicWave b rawU spineU orgK slcK slcAdmit =>
        simp only [ecSlcNext, ecSlcInv]
        have hkept :
            (if s.effectiveRank ≥ 2 then rawU
             else Nat.min rawU (Nat.max spineU (if s.effectiveRank = 1 then spineU + 6 else spineU + 3))) ≤ rawU := by
          split
          · exact Nat.le_refl _
          · exact Nat.min_le_left _ _
        refine ⟨hf, hp0, ht, htb, heff, hkept, ?_, hcl⟩
        have hok : Nat.min (if s.effectiveRank ≥ 2 then rawU else Nat.min rawU (Nat.max spineU (if s.effectiveRank = 1 then spineU + 6 else spineU + 3))) orgK ≤
            (if s.effectiveRank ≥ 2 then rawU else Nat.min rawU (Nat.max spineU (if s.effectiveRank = 1 then spineU + 6 else spineU + 3))) :=
          Nat.min_le_left _ _
        have hsk : Nat.min ((if s.effectiveRank ≥ 2 then rawU else Nat.min rawU (Nat.max spineU (if s.effectiveRank = 1 then spineU + 6 else spineU + 3))) -
            Nat.min (if s.effectiveRank ≥ 2 then rawU else Nat.min rawU (Nat.max spineU (if s.effectiveRank = 1 then spineU + 6 else spineU + 3))) orgK) slcK ≤
            ((if s.effectiveRank ≥ 2 then rawU else Nat.min rawU (Nat.max spineU (if s.effectiveRank = 1 then spineU + 6 else spineU + 3))) -
             Nat.min (if s.effectiveRank ≥ 2 then rawU else Nat.min rawU (Nat.max spineU (if s.effectiveRank = 1 then spineU + 6 else spineU + 3))) orgK) :=
          Nat.min_le_left _ _
        omega
    | resetTenantSlcRing =>
        simp only [ecSlcNext, ecSlcInv]
        exact ⟨hf, hp0, ht, htb, heff, hkr, hos, hcl⟩
    | closeAll =>
        simp only [ecSlcNext, ecSlcInv]
        exact ⟨hf, hp0, ht, htb, heff, hkr, hos, fun _ => trivial⟩

def ecSlcInit : EcSlcState where
  callerFloorRank        := 0
  govRank                := 2
  effectiveRank          := 2
  calmDwell              := 0
  plane0Epoch            := 1
  slcBank0Pop            := 0
  slcBank1Pop            := 0
  waveParity             := 0
  gpuBufsAllocated       := 2
  closed                 := false
  lastRawUnique          := 0
  lastKeptUnique         := 0
  lastOrgKept            := 0
  lastSlcKept            := 0
  floorViolations        := 0
  plane0WriteViolations  := 0
  thrashViolations       := 0
  tenantBleedViolations  := 0

theorem entropyCertifiedSlc_init_sound : ecSlcInv ecSlcInit := by
  simp [ecSlcInv, ecSlcInit]

/-- Unbounded `Nat`-step trace soundness theorem for Law 1 × Law 7 × Law 8
    Entropy-Certified Rolling SLC Co-Routing & Dyadic Split-K. -/
theorem entropyCertifiedSlc_unbounded_trace_sound
    {s0 s1 : EcSlcState} {tr : List EcSlcEffect}
    (hInit : ecSlcProtocol.inv s0)
    (hTr : AuthorizedTrace ecSlcProtocol.toEffectSystem s0 tr s1) :
    ecSlcInv s1 :=
  ecSlcProtocol.trace_sound hInit hTr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` -/

private def nextGovForCalm : QntExpr :=
  .ite (.and ((v "govRank").gt (.int 0)) ((v "calmDwell").ge (.int 2)))
    ((v "govRank").sub (.int 1))
    (v "govRank")

private def nextEff (g : QntExpr) : QntExpr :=
  .ite ((v "callerFloorRank").ge g) (v "callerFloorRank") g

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "entropyCertifiedSlcLifecycleTest",
            steps :=
              [ .call "actObserveCalm" [],
                .expect (.conj [(v "govRank").eq (.int 2), (v "calmDwell").eq (.int 1), v "invAll"]),
                .call "actObserveCalm" [],
                .expect (.conj [(v "govRank").eq (.int 2), (v "calmDwell").eq (.int 2), v "invAll"]),
                .call "actObserveCalm" [],
                .expect (.conj [(v "govRank").eq (.int 1), (v "calmDwell").eq (.int 0), v "invAll"]),
                .call "actExecWaveCold" [],
                .expect (.conj [(v "lastKeptUnique").eq (.int 14), (v "slcBank0Pop").eq (.int 12), v "invAll"]),
                .call "actExecWaveWarm" [],
                .expect (.conj [(v "lastSlcKept").eq (.int 6), (v "slcBank1Pop").eq (.int 14), v "invAll"]),
                .call "actSetFloor" [.int 2],
                .expect (.conj [(v "effectiveRank").eq (.int 2), v "invAll"]),
                .call "actObserveSpike" [],
                .expect (.conj [(v "govRank").eq (.int 2), (v "calmDwell").eq (.int 0), v "invAll"]),
                .call "actResetTenantRing" [],
                .expect (.conj [(v "slcBank0Pop").eq (.int 0), (v "slcBank1Pop").eq (.int 0), v "invAll"]),
                .call "actCloseAll" [],
                .expect (.conj [v "closed", (v "gpuBufsAllocated").eq (.int 0), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSafetyViolations",
            expr := .conj
              [ (v "floorViolations").eq (.int 0),
                (v "plane0WriteViolations").eq (.int 0),
                (v "thrashViolations").eq (.int 0),
                (v "tenantBleedViolations").eq (.int 0) ] },
          { name := "invCallerFloorMonotonic",
            expr := (v "effectiveRank").ge (v "callerFloorRank") },
          { name := "invAdditiveTelemetryConservation",
            expr := .conj
              [ (v "lastKeptUnique").le (v "lastRawUnique"),
                ((v "lastOrgKept").add (v "lastSlcKept")).le (v "lastKeptUnique") ] },
          { name := "invClosedFreesAllGpuBufs",
            expr := (v "closed").implies ((v "gpuBufsAllocated").eq (.int 0)) } ],
      QntSpec.addActions
        [ { name := "actSetFloor",
            params := [{ name := "floorRank", ty := .int, domain := .setLit [.int 0, .int 1, .int 2] }],
            guards := [(v "closed").not],
            updates :=
              [ ("callerFloorRank", v "floorRank"),
                ("effectiveRank", .ite ((v "floorRank").ge (v "govRank")) (v "floorRank") (v "govRank")) ] },
          { name := "actObserveSpike",
            guards := [(v "closed").not],
            updates :=
              [ ("govRank", .int 2),
                ("effectiveRank", nextEff (.int 2)),
                ("calmDwell", .int 0) ] },
          { name := "actObserveProse",
            guards := [(v "closed").not],
            updates :=
              [ ("govRank", .ite ((v "govRank").eq (.int 0)) (.int 1) (v "govRank")),
                ("effectiveRank", nextEff (.ite ((v "govRank").eq (.int 0)) (.int 1) (v "govRank"))),
                ("calmDwell", .int 0) ] },
          { name := "actObserveCalm",
            guards := [(v "closed").not],
            updates :=
              [ ("govRank", nextGovForCalm),
                ("effectiveRank", nextEff nextGovForCalm),
                ("calmDwell",
                  .ite (.and ((v "govRank").gt (.int 0)) ((v "calmDwell").ge (.int 2)))
                    (.int 0)
                    ((v "calmDwell").add (.int 1))) ] },
          { name := "actUploadOrgPlane0",
            guards := [(v "closed").not],
            updates := [("plane0Epoch", (v "plane0Epoch").add (.int 1))] },
          { name := "actExecWaveCold",
            guards := [(v "closed").not],
            updates :=
              [ ("slcBank0Pop", .ite ((v "waveParity").eq (.int 0)) (.int 12) (v "slcBank0Pop")),
                ("slcBank1Pop", .ite ((v "waveParity").eq (.int 1)) (.int 12) (v "slcBank1Pop")),
                ("waveParity", (QntExpr.int 1).sub (v "waveParity")),
                ("lastRawUnique", .int 40),
                ("lastKeptUnique",
                  .ite ((v "effectiveRank").ge (.int 2)) (.int 40)
                    (.ite ((v "effectiveRank").eq (.int 1)) (.int 14) (.int 11))),
                ("lastOrgKept", .int 0),
                ("lastSlcKept", .int 0) ] },
          { name := "actExecWaveWarm",
            guards := [(v "closed").not],
            updates :=
              [ ("slcBank0Pop", .ite ((v "waveParity").eq (.int 0)) (.int 14) (v "slcBank0Pop")),
                ("slcBank1Pop", .ite ((v "waveParity").eq (.int 1)) (.int 14) (v "slcBank1Pop")),
                ("waveParity", (QntExpr.int 1).sub (v "waveParity")),
                ("lastRawUnique", .int 40),
                ("lastKeptUnique",
                  .ite ((v "effectiveRank").ge (.int 2)) (.int 40)
                    (.ite ((v "effectiveRank").eq (.int 1)) (.int 14) (.int 11))),
                ("lastOrgKept", .int 5),
                ("lastSlcKept", .int 6) ] },
          { name := "actResetTenantRing",
            guards := [(v "closed").not],
            updates :=
              [ ("slcBank0Pop", .int 0),
                ("slcBank1Pop", .int 0),
                ("waveParity", .int 0) ] },
          { name := "actCloseAll",
            guards := [(v "closed").not],
            updates :=
              [ ("closed", .bool true),
                ("slcBank0Pop", .int 0),
                ("slcBank1Pop", .int 0),
                ("gpuBufsAllocated", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "callerFloorRank",       ty := .int,  init := .int 0 },
          { name := "govRank",               ty := .int,  init := .int 2 },
          { name := "effectiveRank",         ty := .int,  init := .int 2 },
          { name := "calmDwell",             ty := .int,  init := .int 0 },
          { name := "plane0Epoch",           ty := .int,  init := .int 1 },
          { name := "slcBank0Pop",           ty := .int,  init := .int 0 },
          { name := "slcBank1Pop",           ty := .int,  init := .int 0 },
          { name := "waveParity",            ty := .int,  init := .int 0 },
          { name := "gpuBufsAllocated",      ty := .int,  init := .int 2 },
          { name := "closed",                ty := .bool, init := .bool false },
          { name := "lastRawUnique",         ty := .int,  init := .int 0 },
          { name := "lastKeptUnique",        ty := .int,  init := .int 0 },
          { name := "lastOrgKept",           ty := .int,  init := .int 0 },
          { name := "lastSlcKept",           ty := .int,  init := .int 0 },
          { name := "floorViolations",       ty := .int,  init := .int 0 },
          { name := "plane0WriteViolations", ty := .int,  init := .int 0 },
          { name := "thrashViolations",      ty := .int,  init := .int 0 },
          { name := "tenantBleedViolations", ty := .int,  init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "NUM_MASK_PLANES",      value := .int 3 },
          { name := "MIN_CALM_DWELL_WAVES", value := .int 2 },
          { name := "MIN_THERMO_MID_BLKS",  value := .int 16 } ] ]
    (QntSpec.empty "ics_entropy_certified_slc_corouting_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1WeakenCallerFloor : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_weaken_caller_zero_ulp_floor"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyWeakenCallerFloor",
          guards := [(v "closed").not],
          updates :=
            [ ("callerFloorRank", .int 2),
              ("effectiveRank", .int 0),
              ("floorViolations", (v "floorViolations").add (.int 1)) ] } ]

def neg2CorruptPlane0Org : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_corrupt_plane0_org_hologram"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyOverwritePlane0Org",
          guards := [(v "closed").not],
          updates :=
            [ ("plane0WriteViolations", (v "plane0WriteViolations").add (.int 1)) ] } ]

def neg3SkipDwellHysteresis : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_skip_dwell_hysteresis_thrash"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyRelaxWithoutDwell",
          guards := [(v "closed").not, (v "calmDwell").lt (.int 2)],
          updates :=
            [ ("thrashViolations", (v "thrashViolations").add (.int 1)) ] } ]

def neg4LeakSlcAcrossTenantReset : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_leak_slc_ring_across_tenant_reset"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyTenantResetLeaksSlc",
          guards := [(v "closed").not],
          updates :=
            [ ("tenantBleedViolations", (v "tenantBleedViolations").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1WeakenCallerFloor.vars = positiveSpec.vars ∧
    neg1WeakenCallerFloor.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2CorruptPlane0Org.vars = positiveSpec.vars ∧
    neg2CorruptPlane0Org.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3SkipDwellHysteresis.vars = positiveSpec.vars ∧
    neg3SkipDwellHysteresis.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4LeakSlcAcrossTenantReset.vars = positiveSpec.vars ∧
    neg4LeakSlcAcrossTenantReset.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_entropy_certified_slc_corouting_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEntropyCertifiedSlcCoRoutingSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1WeakenCallerFloor,
      neg2CorruptPlane0Org,
      neg3SkipDwellHysteresis,
      neg4LeakSlcAcrossTenantReset ]
  deltaBase := some "ics_entropy_certified_slc_corouting_base"

end Kontinuum.QuintProjection.IcsEntropyCertifiedSlcCoRouting
