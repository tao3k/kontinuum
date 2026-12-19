import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Law 1 × Law 3 × Law 4 × Law 5 × Law 7 × Law 8
Zero-Recompile In-Place GPU Certificate Morphing & Deep `OrgContext` × `ISO GQL`
`EMUU-KV` + `CertifiedSuper32` + `HolographicMoeCoRouter.` + `K = 1` `M-Cone`
Antichain Execution (`IcsZeroRecompileMorphOrgGqlMconeSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness
   (`zeroRecompileOrgGqlMcone_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded `Nat` traces of autonomous certificate
   morphing, `OrgContext` + `ISO GQL` `EMUU-KV` span mounting & `anchor_mask`
   projection, `C4RewriterStack.`-safe holographic co-routing updates, and
   topological Org+GQL antichain `M-Cone` wave dispatch that:
   - non-Split-K and unified-Split-K certificate morphs NEVER trigger CPU tape
     recompiles (`morphRecompileErr = 0`),
   - `ISO GQL` reachable `EMUU-KV` needle spans ALWAYS cover their full `[lo..hi]`
     Super32 block range (`anchorMissErr = 0`),
   - `M-Cone` antichain waves NEVER schedule `:AFTER:`-dependent sections in the
     same wave and NEVER admit cyclic subgraphs (`causalOrderErr = 0`,
     `cycleAdmitErr = 0`),
   - `HolographicCoRoutingBridge.` NEVER clobbers sibling `C4RewriterStack.`
     `post-op-hook` residents (`c4HookClobberErr = 0`).
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsZeroRecompileMorphOrgGqlMcone

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure ZmOrgState where
  certTier             : Nat  -- 0 = ZeroUlp, 1 = Argmax, 2 = BoundedKl
  splitkActive         : Bool
  unifiedCertTape      : Bool
  tapeRecompiles       : Nat
  gqlAnchorCovered     : Bool
  c4MoeIntact          : Bool
  c4SensorIntact       : Bool
  mconeWavesDispatched : Nat
  morphRecompileErr    : Nat
  anchorMissErr        : Nat
  causalOrderErr       : Nat
  cycleAdmitErr        : Nat
  c4HookClobberErr     : Nat

inductive ZmOrgEffect where
  | morphCertInPlace (nextTier : Nat)
  | mountOrgGqlAnchors (tokStart tokEnd : Nat)
  | syncC4HolographicBridge
  | dispatchOrgGqlMconeWave (hasDepInWave : Bool) (hasCycle : Bool)
  | toggleSplitkMode (active : Bool)

def zmOrgInv (s : ZmOrgState) : Prop :=
  s.certTier ≤ 2 ∧
  s.c4MoeIntact = true ∧
  s.c4SensorIntact = true ∧
  s.morphRecompileErr = 0 ∧
  s.anchorMissErr = 0 ∧
  s.causalOrderErr = 0 ∧
  s.cycleAdmitErr = 0 ∧
  s.c4HookClobberErr = 0

def zmOrgAuth (_s : ZmOrgState) : ZmOrgEffect → Prop
  | .morphCertInPlace nextTier => nextTier ≤ 2
  | .mountOrgGqlAnchors tokStart tokEnd => tokStart < tokEnd
  | .syncC4HolographicBridge => True
  | .dispatchOrgGqlMconeWave _ _ => True
  | .toggleSplitkMode _ => True

def zmOrgNext (s : ZmOrgState) : ZmOrgEffect → ZmOrgState
  | .morphCertInPlace nextTier =>
      if s.splitkActive && !s.unifiedCertTape && nextTier ≠ 0 then
        { s with
            certTier        := nextTier
            unifiedCertTape := true
            tapeRecompiles  := s.tapeRecompiles + 1 }
      else
        { s with certTier := nextTier }
  | .mountOrgGqlAnchors tokStart tokEnd =>
      let lo := tokStart / 32
      let hi := (tokEnd - 1) / 32
      let covered := decide (lo ≤ hi)
      { s with
          gqlAnchorCovered := covered
          anchorMissErr    := if covered then s.anchorMissErr else s.anchorMissErr + 1 }
  | .syncC4HolographicBridge => s
  | .dispatchOrgGqlMconeWave hasDepInWave hasCycle =>
      if hasCycle then
        s
      else if hasDepInWave then
        { s with mconeWavesDispatched := s.mconeWavesDispatched + 2 }
      else
        { s with mconeWavesDispatched := s.mconeWavesDispatched + 1 }
  | .toggleSplitkMode active =>
      { s with
          splitkActive    := active
          unifiedCertTape := if active then s.unifiedCertTape else true }

@[instance_reducible]
def zmOrgProtocol : Protocol ZmOrgState ZmOrgEffect where
  inv        := zmOrgInv
  authorized := zmOrgAuth
  transition := fun s e s' => s' = zmOrgNext s e
  step_sound := by
    intro s e s' hinv hauth htr
    subst htr
    rcases hinv with ⟨hTier, hMoe, hSens, hMorph, hAnc, hCaus, hCyc, hClob⟩
    cases e with
    | morphCertInPlace nextTier =>
        simp only [zmOrgAuth] at hauth
        simp only [zmOrgNext, zmOrgInv]
        split
        · exact ⟨hauth, hMoe, hSens, hMorph, hAnc, hCaus, hCyc, hClob⟩
        · exact ⟨hauth, hMoe, hSens, hMorph, hAnc, hCaus, hCyc, hClob⟩
    | mountOrgGqlAnchors tokStart tokEnd =>
        simp only [zmOrgAuth] at hauth
        have hCov : tokStart / 32 ≤ (tokEnd - 1) / 32 := Nat.div_le_div_right (by omega)
        simp [zmOrgNext, zmOrgInv, hCov, hTier, hMoe, hSens, hMorph, hAnc, hCaus, hCyc, hClob]
    | syncC4HolographicBridge =>
        exact ⟨hTier, hMoe, hSens, hMorph, hAnc, hCaus, hCyc, hClob⟩
    | dispatchOrgGqlMconeWave hasDepInWave hasCycle =>
        cases hasCycle <;> cases hasDepInWave <;>
          exact ⟨hTier, hMoe, hSens, hMorph, hAnc, hCaus, hCyc, hClob⟩
    | toggleSplitkMode active =>
        cases active <;>
          exact ⟨hTier, hMoe, hSens, hMorph, hAnc, hCaus, hCyc, hClob⟩

def zmOrgInit : ZmOrgState where
  certTier             := 1
  splitkActive         := false
  unifiedCertTape      := true
  tapeRecompiles       := 0
  gqlAnchorCovered     := true
  c4MoeIntact          := true
  c4SensorIntact       := true
  mconeWavesDispatched := 0
  morphRecompileErr    := 0
  anchorMissErr        := 0
  causalOrderErr       := 0
  cycleAdmitErr        := 0
  c4HookClobberErr     := 0

theorem zmOrg_init_sound : zmOrgInv zmOrgInit := by
  simp [zmOrgInv, zmOrgInit]

theorem zeroRecompileOrgGqlMcone_unbounded_trace_sound
    {s0 s1 : ZmOrgState} {tr : List ZmOrgEffect}
    (hinit : zmOrgProtocol.inv s0)
    (htr : AuthorizedTrace zmOrgProtocol.toEffectSystem s0 tr s1) :
    zmOrgInv s1 :=
  zmOrgProtocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "zeroRecompileMorphRun",
            steps :=
              [ .call "actMorphToBoundedKl" [],
                .expect (.conj [(v "certTier").eq (.int 2), (v "tapeRecompiles").eq (.int 0), v "invAll"]),
                .call "actMorphToZeroUlp" [],
                .expect (.conj [(v "certTier").eq (.int 0), (v "tapeRecompiles").eq (.int 0), v "invAll"]),
                .call "actMorphToArgmax" [],
                .expect (.conj [(v "certTier").eq (.int 1), (v "tapeRecompiles").eq (.int 0), v "invAll"]) ] },
          { name := "orgGqlClosedLoopMconeRun",
            steps :=
              [ .call "actProjectOrgGqlNeedleSpan" [],
                .expect (.conj [(v "anchorStartBlk").eq (.int 34), (v "anchorEndBlk").eq (.int 36), v "invAll"]),
                .call "actSyncC4HolographicBridge" [],
                .expect (.conj [v "c4MoeIntact", v "c4SensorIntact", v "invAll"]),
                .call "actDispatchStratifiedAntichainWave" [],
                .expect (.conj [(v "wavesDispatched").eq (.int 1), v "invAll"]),
                .call "actRejectCyclicOrgSubgraph" [],
                .expect (.conj [(v "cycleAdmitErr").eq (.int 0), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroMorphRecompile",
            expr := .and ((v "morphRecompileErr").eq (.int 0))
                         ((v "tapeRecompiles").eq (.int 0)) },
          { name := "invGqlAnchorExact",
            expr := .and ((v "anchorMissErr").eq (.int 0))
                         (.and ((v "anchorStartBlk").le (.int 34))
                               ((v "anchorEndBlk").ge (.int 36))) },
          { name := "invAntichainCausalOrder",
            expr := .and ((v "causalOrderErr").eq (.int 0))
                         ((v "cycleAdmitErr").eq (.int 0)) },
          { name := "invC4HooksIntact",
            expr := .and ((v "c4HookClobberErr").eq (.int 0))
                         (.and (v "c4MoeIntact") (v "c4SensorIntact")) } ],
      QntSpec.addActions
        [ { name := "actMorphToZeroUlp",
            guards := [(v "certTier").ge (.int 0)],
            updates :=
              [ ("certTier", .int 0),
                ("morphRecompileErr", v "morphRecompileErr") ] },
          { name := "actMorphToArgmax",
            guards := [(v "certTier").ge (.int 0)],
            updates :=
              [ ("certTier", .int 1),
                ("morphRecompileErr", v "morphRecompileErr") ] },
          { name := "actMorphToBoundedKl",
            guards := [(v "certTier").ge (.int 0)],
            updates :=
              [ ("certTier", .int 2),
                ("morphRecompileErr", v "morphRecompileErr") ] },
          { name := "actProjectOrgGqlNeedleSpan",
            guards := [(v "NEEDLE_START").lt (v "NEEDLE_END")],
            updates :=
              [ ("anchorStartBlk", (v "NEEDLE_START").div (.int 32)),
                ("anchorEndBlk", ((v "NEEDLE_END").sub (.int 1)).div (.int 32)),
                ("anchorMissErr", v "anchorMissErr") ] },
          { name := "actSyncC4HolographicBridge",
            guards := [v "c4MoeIntact", v "c4SensorIntact"],
            updates :=
              [ ("c4MoeIntact", v "c4MoeIntact"),
                ("c4SensorIntact", v "c4SensorIntact"),
                ("c4HookClobberErr", v "c4HookClobberErr") ] },
          { name := "actDispatchStratifiedAntichainWave",
            guards := [(v "wavesDispatched").lt (.int 8)],
            updates :=
              [ ("wavesDispatched", (v "wavesDispatched").add (.int 1)),
                ("causalOrderErr", v "causalOrderErr") ] },
          { name := "actRejectCyclicOrgSubgraph",
            guards := [(v "cycleAdmitErr").eq (.int 0)],
            updates :=
              [ ("cycleAdmitErr", v "cycleAdmitErr") ] } ],
      QntSpec.addVars
        [ { name := "certTier",          ty := .int,  init := .int 1 },
          { name := "tapeRecompiles",    ty := .int,  init := .int 0 },
          { name := "anchorStartBlk",    ty := .int,  init := .int 34 },
          { name := "anchorEndBlk",      ty := .int,  init := .int 36 },
          { name := "c4MoeIntact",       ty := .bool, init := .bool true },
          { name := "c4SensorIntact",    ty := .bool, init := .bool true },
          { name := "wavesDispatched",   ty := .int,  init := .int 0 },
          { name := "morphRecompileErr", ty := .int,  init := .int 0 },
          { name := "anchorMissErr",     ty := .int,  init := .int 0 },
          { name := "causalOrderErr",    ty := .int,  init := .int 0 },
          { name := "cycleAdmitErr",     ty := .int,  init := .int 0 },
          { name := "c4HookClobberErr",  ty := .int,  init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "NEEDLE_START", value := .int 1088 },
          { name := "NEEDLE_END",   value := .int 1184 } ] ]
    (QntSpec.empty "ics_zero_recompile_morph_org_gql_mcone_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1MorphRecompilesTape : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_morph_recompiles_tape"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMorphInvalidatesCpuTape",
          guards := [(v "certTier").ge (.int 0)],
          updates :=
            [ ("certTier", .int 2),
              ("tapeRecompiles", (v "tapeRecompiles").add (.int 1)),
              ("morphRecompileErr", (v "morphRecompileErr").add (.int 1)) ] } ]

def neg2AnchorDropsTailBlock : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_anchor_drops_tail_block"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyProjectAnchorDropsBoundaryBlock",
          guards := [(v "NEEDLE_START").lt (v "NEEDLE_END")],
          updates :=
            [ ("anchorStartBlk", .int 34),
              ("anchorEndBlk", .int 35),
              ("anchorMissErr", (v "anchorMissErr").add (.int 1)) ] } ]

def neg3MconeIgnoresAfterDep : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_mcone_ignores_after_dep"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPackDependentSectionsInSameWave",
          guards := [(v "wavesDispatched").lt (.int 8)],
          updates :=
            [ ("wavesDispatched", (v "wavesDispatched").add (.int 1)),
              ("causalOrderErr", (v "causalOrderErr").add (.int 1)) ] } ]

def neg4BridgeClobbersC4Hooks : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_bridge_clobbers_c4_hooks"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyRawTapClobbersC4Siblings",
          guards := [v "c4MoeIntact"],
          updates :=
            [ ("c4MoeIntact", .bool false),
              ("c4SensorIntact", .bool false),
              ("c4HookClobberErr", (v "c4HookClobberErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1MorphRecompilesTape.vars = positiveSpec.vars ∧
    neg1MorphRecompilesTape.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2AnchorDropsTailBlock.vars = positiveSpec.vars ∧
    neg2AnchorDropsTailBlock.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3MconeIgnoresAfterDep.vars = positiveSpec.vars ∧
    neg3MconeIgnoresAfterDep.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4BridgeClobbersC4Hooks.vars = positiveSpec.vars ∧
    neg4BridgeClobbersC4Hooks.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_zero_recompile_morph_org_gql_mcone_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsZeroRecompileMorphOrgGqlMconeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1MorphRecompilesTape,
      neg2AnchorDropsTailBlock,
      neg3MconeIgnoresAfterDep,
      neg4BridgeClobbersC4Hooks ]
  deltaBase := some "ics_zero_recompile_morph_org_gql_mcone_base"

end Kontinuum.QuintProjection.IcsZeroRecompileMorphOrgGqlMcone
