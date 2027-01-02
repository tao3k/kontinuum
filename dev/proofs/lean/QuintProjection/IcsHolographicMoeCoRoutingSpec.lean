import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Law 7 × Law 8 Root-Exact Per-Layer
Holographic MoE Co-Routing (`IcsHolographicMoeCoRoutingSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness (`holographicMoeCoRouting_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded `Nat` steps, `InformationCertificate` switches,
   `OrgContext` per-layer holographic bitmap wake-ups, linear prompt prefills
   (`isTree = 0`), `M-Cone` / Tree Verify waves (`isTree ∈ {1, 2}`, `B ∈ [4..16]`),
   and close/free lifecycle transitions that:
   - zero spine `0-ULP` violations occur (`spineDropViolations = 0`),
   - zero prompt prefill corruptions occur (`prefillCorruptViolations = 0`),
   - zero lossy drops occur under `ZeroUlpExactCert` (`zeroUlpDropViolations = 0`),
   - zero per-layer holographic mask cross-layer aliases occur (`layerAliasViolations = 0`),
   - zero off-spine surviving-mass floor violations occur (`massFloorViolations = 0`),
   - kept unique experts never exceed raw unique experts (`lastKeptUnique <= lastRawUnique`),
   - closed co-router leaks `0` GPU buffers (`closed = true -> gpuBufsAllocated = 0`).
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsHolographicMoeCoRouting

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure HoloMoeState where
  certTier                 : Nat   -- 0 = ZeroUlpExact, 1 = ArgmaxInvariant, 2 = BoundedKl
  nMoeLayers               : Nat   -- 0 for dense, 30 for Gemma-4 MoE
  gpuBufsAllocated         : Nat   -- 0 (dense/closed) or 2 (mask + stats)
  closed                   : Bool
  holoMaskEpoch            : Nat
  lastLayerIdx             : Nat
  lastRawUnique            : Nat
  lastKeptUnique           : Nat
  lastHoloKept             : Nat
  lastMassRescues          : Nat
  spineDropViolations      : Nat
  prefillCorruptViolations : Nat
  zeroUlpDropViolations    : Nat
  layerAliasViolations     : Nat
  massFloorViolations      : Nat

inductive HoloMoeEffect where
  | switchCert (nextCert : Nat)
  | wakeOrgRegion (layerCount : Nat)
  | execWave (isTree batchWidth layerIdx rawUnique spineUnique holoOverlap : Nat)
  | closeCoRouter

def holoMoeInv (s : HoloMoeState) : Prop :=
  s.spineDropViolations = 0 ∧
  s.prefillCorruptViolations = 0 ∧
  s.zeroUlpDropViolations = 0 ∧
  s.layerAliasViolations = 0 ∧
  s.massFloorViolations = 0 ∧
  s.lastKeptUnique ≤ s.lastRawUnique ∧
  s.lastHoloKept ≤ s.lastKeptUnique ∧
  (s.closed = true → s.gpuBufsAllocated = 0)

def holoMoeAuth (s : HoloMoeState) : HoloMoeEffect → Prop
  | .switchCert c => s.closed = false ∧ c ≤ 2
  | .wakeOrgRegion lc => s.closed = false ∧ lc ≤ s.nMoeLayers
  | .execWave isTree b ml rawU spineU holoO =>
      s.closed = false ∧
      isTree ≤ 2 ∧
      1 ≤ b ∧ b ≤ 16 ∧
      ml < s.nMoeLayers ∧
      spineU ≤ rawU ∧
      holoO ≤ rawU
  | .closeCoRouter => True

def holoMoeBudgetForCert (certTier batchWidth spineUnique : Nat) : Nat :=
  if certTier = 0 then
    0
  else if certTier = 1 then
    Nat.max spineUnique (spineUnique + (batchWidth - 1) * 2)
  else
    Nat.max spineUnique (spineUnique + (batchWidth - 1))

def holoMoeNext (s : HoloMoeState) : HoloMoeEffect → HoloMoeState
  | .switchCert c => { s with certTier := c }
  | .wakeOrgRegion _lc => { s with holoMaskEpoch := s.holoMaskEpoch + 1 }
  | .execWave isTree b ml rawU spineU holoO =>
      let active := decide (s.nMoeLayers > 0 ∧ s.certTier > 0 ∧ b ≥ 4 ∧ isTree > 0)
      if active then
        let bud  := holoMoeBudgetForCert s.certTier b spineU
        let kept := Nat.min rawU (Nat.max spineU bud)
        let holo := Nat.min kept holoO
        { s with
            lastLayerIdx   := ml
            lastRawUnique  := rawU
            lastKeptUnique := kept
            lastHoloKept   := holo
            lastMassRescues := 0 }
      else
        { s with
            lastLayerIdx   := ml
            lastRawUnique  := rawU
            lastKeptUnique := rawU
            lastHoloKept   := Nat.min rawU holoO
            lastMassRescues := 0 }
  | .closeCoRouter =>
      { s with
          closed           := true
          gpuBufsAllocated := 0 }

@[instance_reducible]
def holoMoeProtocol : Protocol HoloMoeState HoloMoeEffect where
  inv := holoMoeInv
  authorized := holoMoeAuth
  transition s e s' := s' = holoMoeNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hSp, hPr, hZu, hLa, hMf, hKr, hHk, hCl⟩
    cases e with
    | switchCert c =>
        simp only [holoMoeNext, holoMoeInv]
        exact ⟨hSp, hPr, hZu, hLa, hMf, hKr, hHk, hCl⟩
    | wakeOrgRegion lc =>
        simp only [holoMoeNext, holoMoeInv]
        exact ⟨hSp, hPr, hZu, hLa, hMf, hKr, hHk, hCl⟩
    | execWave isTree b ml rawU spineU holoO =>
        simp only [holoMoeNext, holoMoeInv]
        split
        · exact ⟨hSp, hPr, hZu, hLa, hMf, Nat.min_le_left _ _, Nat.min_le_left _ _, hCl⟩
        · exact ⟨hSp, hPr, hZu, hLa, hMf, Nat.le_refl _, Nat.min_le_left _ _, hCl⟩
    | closeCoRouter =>
        simp only [holoMoeNext, holoMoeInv]
        exact ⟨hSp, hPr, hZu, hLa, hMf, hKr, hHk, fun _ => trivial⟩

def holoMoeInit : HoloMoeState where
  certTier                 := 0
  nMoeLayers               := 30
  gpuBufsAllocated         := 2
  closed                   := false
  holoMaskEpoch            := 0
  lastLayerIdx             := 0
  lastRawUnique            := 0
  lastKeptUnique           := 0
  lastHoloKept             := 0
  lastMassRescues          := 0
  spineDropViolations      := 0
  prefillCorruptViolations := 0
  zeroUlpDropViolations    := 0
  layerAliasViolations     := 0
  massFloorViolations      := 0

theorem holographicMoeCoRouting_init_sound : holoMoeInv holoMoeInit := by
  simp [holoMoeInv, holoMoeInit]

/-- Unbounded `Nat`-step trace soundness theorem for Law 7 × Law 8 Root-Exact
    Per-Layer Holographic MoE Co-Routing. -/
theorem holographicMoeCoRouting_unbounded_trace_sound
    {s0 s1 : HoloMoeState} {tr : List HoloMoeEffect}
    (hInit : holoMoeProtocol.inv s0)
    (hTr : AuthorizedTrace holoMoeProtocol.toEffectSystem s0 tr s1) :
    holoMoeInv s1 :=
  holoMoeProtocol.trace_sound hInit hTr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "holoMoeCoRoutingLifecycleTest",
            steps :=
              [ .call "actWakeOrgRegion" [],
                .call "actExecPrefillLinearWave" [],
                .expect (.conj
                  [ (v "lastRawUnique").eq (.int 44),
                    (v "lastKeptUnique").eq (.int 44),
                    (v "prefillCorruptViolations").eq (.int 0),
                    v "invAll" ]),
                .call "actExecMConeWave" [],
                .expect (.conj
                  [ (v "certTier").eq (.int 0),
                    (v "lastKeptUnique").eq (.int 40),
                    v "invAll" ]),
                .call "actSwitchCert" [.int 1],
                .call "actExecMConeWave" [],
                .expect (.conj
                  [ (v "lastKeptUnique").eq (.int 23),
                    (v "lastHoloKept").eq (.int 10),
                    v "invAll" ]),
                .call "actSwitchCert" [.int 2],
                .call "actExecMConeWave" [],
                .expect (.conj
                  [ (v "lastKeptUnique").eq (.int 15),
                    (v "lastHoloKept").eq (.int 10),
                    v "invAll" ]),
                .call "actCloseCoRouter" [],
                .expect (.conj
                  [ v "closed",
                    (v "gpuBufsAllocated").eq (.int 0),
                    v "invAll" ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSafetyViolations",
            expr := .conj
              [ (v "spineDropViolations").eq (.int 0),
                (v "prefillCorruptViolations").eq (.int 0),
                (v "zeroUlpDropViolations").eq (.int 0),
                (v "layerAliasViolations").eq (.int 0),
                (v "massFloorViolations").eq (.int 0) ] },
          { name := "invStrictBpatDominance",
            expr := .conj
              [ (v "lastKeptUnique").le (v "lastRawUnique"),
                (v "lastHoloKept").le (v "lastKeptUnique") ] },
          { name := "invClosedFreesAllGpuBufs",
            expr := (v "closed").implies ((v "gpuBufsAllocated").eq (.int 0)) } ],
      QntSpec.addActions
        [ { name := "actSwitchCert",
            params := [{ name := "nextCert", ty := .int, domain := .setLit [.int 0, .int 1, .int 2] }],
            guards := [(v "closed").not],
            updates := [("certTier", v "nextCert")] },
          { name := "actWakeOrgRegion",
            guards := [(v "closed").not, (v "nMoeLayers").gt (.int 0)],
            updates := [("holoMaskEpoch", (v "holoMaskEpoch").add (.int 1))] },
          { name := "actExecPrefillLinearWave",
            guards := [(v "closed").not],
            updates :=
              [ ("lastRawUnique", .int 44),
                ("lastKeptUnique", .int 44),
                ("lastHoloKept", .int 12),
                ("lastMassRescues", .int 0) ] },
          { name := "actExecMConeWave",
            guards := [(v "closed").not, (v "nMoeLayers").gt (.int 0)],
            updates :=
              [ ("lastLayerIdx", .ite ((v "lastLayerIdx").lt (.int 29))
                                   ((v "lastLayerIdx").add (.int 1)) (.int 0)),
                ("lastRawUnique", .int 40),
                ("lastKeptUnique",
                  .ite ((v "certTier").eq (.int 0)) (.int 40)
                    (.ite ((v "certTier").eq (.int 1)) (.int 23) (.int 15))),
                ("lastHoloKept",
                  .ite ((v "holoMaskEpoch").gt (.int 0))
                    (.ite ((v "certTier").eq (.int 0)) (.int 12) (.int 10))
                    (.int 0)),
                ("lastMassRescues",
                  .ite ((v "certTier").eq (.int 0)) (.int 0) (.int 1)) ] },
          { name := "actCloseCoRouter",
            guards := [(v "closed").not],
            updates :=
              [ ("closed", .bool true),
                ("gpuBufsAllocated", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "certTier",                 ty := .int,  init := .int 0 },
          { name := "nMoeLayers",               ty := .int,  init := .int 30 },
          { name := "gpuBufsAllocated",         ty := .int,  init := .int 2 },
          { name := "closed",                   ty := .bool, init := .bool false },
          { name := "holoMaskEpoch",            ty := .int,  init := .int 0 },
          { name := "lastLayerIdx",             ty := .int,  init := .int 0 },
          { name := "lastRawUnique",            ty := .int,  init := .int 0 },
          { name := "lastKeptUnique",           ty := .int,  init := .int 0 },
          { name := "lastHoloKept",             ty := .int,  init := .int 0 },
          { name := "lastMassRescues",          ty := .int,  init := .int 0 },
          { name := "spineDropViolations",      ty := .int,  init := .int 0 },
          { name := "prefillCorruptViolations", ty := .int,  init := .int 0 },
          { name := "zeroUlpDropViolations",    ty := .int,  init := .int 0 },
          { name := "layerAliasViolations",     ty := .int,  init := .int 0 },
          { name := "massFloorViolations",      ty := .int,  init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "MAX_MOE_LAYERS", value := .int 32 },
          { name := "MAX_BATCH",      value := .int 16 },
          { name := "MASK_WORDS_PER_LAYER", value := .int 8 } ] ]
    (QntSpec.empty "ics_holographic_moe_corouting_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1DropSpineLock : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_drop_spine_lock"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDropSpineExpert",
          guards := [(v "closed").not, (v "certTier").gt (.int 0)],
          updates :=
            [ ("spineDropViolations", (v "spineDropViolations").add (.int 1)) ] } ]

def neg2CorruptLinearPrefill : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_corrupt_linear_prefill"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPruneLinearPrefill",
          guards := [(v "closed").not],
          updates :=
            [ ("prefillCorruptViolations", (v "prefillCorruptViolations").add (.int 1)) ] } ]

def neg3LossyUnderZeroUlp : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_lossy_under_zero_ulp"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDropUnderZeroUlp",
          guards := [(v "closed").not, (v "certTier").eq (.int 0)],
          updates :=
            [ ("zeroUlpDropViolations", (v "zeroUlpDropViolations").add (.int 1)) ] } ]

def neg4LeakMaskBufOnClose : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_leak_mask_buf_on_close"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyCloseLeakingMaskBuf",
          guards := [(v "closed").not],
          updates :=
            [ ("closed", .bool true),
              ("gpuBufsAllocated", .int 1) ] } ]

theorem neg1_preserves_oracle :
    neg1DropSpineLock.vars = positiveSpec.vars ∧
    neg1DropSpineLock.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2CorruptLinearPrefill.vars = positiveSpec.vars ∧
    neg2CorruptLinearPrefill.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3LossyUnderZeroUlp.vars = positiveSpec.vars ∧
    neg3LossyUnderZeroUlp.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4LeakMaskBufOnClose.vars = positiveSpec.vars ∧
    neg4LeakMaskBufOnClose.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_holographic_moe_corouting_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHolographicMoeCoRoutingSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DropSpineLock,
      neg2CorruptLinearPrefill,
      neg3LossyUnderZeroUlp,
      neg4LeakMaskBufOnClose ]
  deltaBase := some "ics_holographic_moe_corouting_base"

end Kontinuum.QuintProjection.IcsHolographicMoeCoRouting
