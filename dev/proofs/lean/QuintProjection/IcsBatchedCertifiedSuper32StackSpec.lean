import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Unified Batched / Tree / M-Cone
(`B in [1..16]`, `is_tree in {0, 1, 2}`) Law 7 Certified Super32 Attention,
Law 8 `B >= 1` Read-Only `HolographicRouterTap`, and Three-Plane Canonical
`C4RewriterStack` Composition:
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness (`batchedCertifiedStack_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded `Nat` epochs, prefix lengths, batch widths,
   certificate switches, equal-length prompt overwrites, and `PVM` suspends that:
   - zero private-cone leaks occur (`privateConeLeaks = 0`),
   - zero anchor/middle double-counts occur (`doubleCountViolations = 0`),
   - zero equal-length stale-prefix reuses occur (`stalePrefixUses = 0`),
   - zero read-only `HolographicRouterTap` target mutations occur (`tapTargetMutations = 0`),
   - `ZeroUlpExactCert` (`lastWaveCert = 0`) skips `0` blocks (`lastSkippedPerLane = 0`),
   - `M-Cone` (`is_tree = 2`) historical prefix blocks satisfy `effHist * 32 ≤ cbPrefixLen`.
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`emitDeltaSuite` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsBatchedCertifiedSuper32Stack

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure BatchedCertifiedStackState where
  hasCertSuper32        : Bool
  hasHoloTap            : Bool
  pvmSuspended          : Bool
  certTier              : Nat   -- 0 = ZeroUlpExact, 1 = ArgmaxInvariant, 2 = BoundedKl
  lastWaveCert          : Nat
  waveMode              : Nat   -- 0 = LinearBatch, 1 = SpecTree, 2 = MconeCb
  batchWidth            : Nat   -- 1..16
  pos0                  : Nat
  cbPrefixLen           : Nat
  kvWriteEpoch          : Nat
  envEpoch              : Nat
  kvCompactionEpoch     : Nat
  envCompactionEpoch    : Nat
  indexedNKv            : Nat
  envFullRebuilds       : Nat
  lastSkippedPerLane    : Nat
  privateConeLeaks      : Nat
  doubleCountViolations : Nat
  stalePrefixUses       : Nat
  tapTargetMutations    : Nat
  tapCount              : Nat

def effHistBlks (mode pos0 cbP : Nat) : Nat :=
  if mode = 2 then Nat.min (pos0 / 32) (cbP / 32) else pos0 / 32

inductive BatchedCertifiedStackEffect where
  | switchCert (nextCert : Nat)
  | prefillPrompt (newP newMode newB : Nat)
  | runAutoWave (candSkip : Nat)
  | togglePvmSuspend
  | toggleCertLayer (enabled : Bool)

def batchedCertifiedInv (s : BatchedCertifiedStackState) : Prop :=
  s.privateConeLeaks = 0 ∧
  s.doubleCountViolations = 0 ∧
  s.stalePrefixUses = 0 ∧
  s.tapTargetMutations = 0 ∧
  (s.lastWaveCert = 0 → s.lastSkippedPerLane = 0) ∧
  (s.waveMode = 2 → effHistBlks s.waveMode s.pos0 s.cbPrefixLen * 32 ≤ s.cbPrefixLen) ∧
  (s.waveMode ≠ 2 → effHistBlks s.waveMode s.pos0 s.cbPrefixLen * 32 ≤ s.pos0)

def batchedCertifiedAuth (_s : BatchedCertifiedStackState) : BatchedCertifiedStackEffect → Prop
  | .switchCert c => c ≤ 2
  | .prefillPrompt newP newMode newB => newMode ≤ 2 ∧ 1 ≤ newB ∧ newB ≤ 16 ∧ newP ≤ 8192
  | .runAutoWave _ => True
  | .togglePvmSuspend => True
  | .toggleCertLayer _ => True

def batchedCertifiedNext (s : BatchedCertifiedStackState) :
    BatchedCertifiedStackEffect → BatchedCertifiedStackState
  | .switchCert c => { s with certTier := c }
  | .prefillPrompt newP newMode newB =>
      { s with
          pos0 := newP
          cbPrefixLen := newP
          waveMode := newMode
          batchWidth := newB
          kvWriteEpoch := s.kvWriteEpoch + 1 }
  | .runAutoWave candSkip =>
      let eh := effHistBlks s.waveMode s.pos0 s.cbPrefixLen
      let he := eh * 32
      let usesEnv := s.certTier != 0
      let dirty := usesEnv &&
        (s.envEpoch != s.kvWriteEpoch ||
         s.envCompactionEpoch != s.kvCompactionEpoch ||
         s.indexedNKv < he ||
         s.indexedNKv > s.pos0)
      let nextEnvEp := if dirty then s.kvWriteEpoch else s.envEpoch
      let nextEnvCep := if dirty then s.kvCompactionEpoch else s.envCompactionEpoch
      let nextIdx := if dirty then he else s.indexedNKv
      let nextReb := if dirty then s.envFullRebuilds + 1 else s.envFullRebuilds
      let midCap := if eh > 4 then eh - 4 else 0
      let effSkip := if s.hasCertSuper32 && usesEnv then Nat.min candSkip midCap else 0
      let tapAdd := if s.hasHoloTap && s.batchWidth ≥ 1 then 1 else 0
      { s with
          envEpoch := nextEnvEp
          envCompactionEpoch := nextEnvCep
          indexedNKv := nextIdx
          envFullRebuilds := nextReb
          lastWaveCert := s.certTier
          lastSkippedPerLane := effSkip
          tapCount := s.tapCount + tapAdd }
  | .togglePvmSuspend => { s with pvmSuspended := !s.pvmSuspended }
  | .toggleCertLayer enabled => { s with hasCertSuper32 := enabled }

private theorem effHistBlks_le_cbP (pos0 cbP : Nat) :
    effHistBlks 2 pos0 cbP * 32 ≤ cbP := by
  unfold effHistBlks
  simp only [↓reduceIte]
  have h1 : Nat.min (pos0 / 32) (cbP / 32) ≤ cbP / 32 := Nat.min_le_right _ _
  omega

private theorem effHistBlks_le_pos0 (mode pos0 cbP : Nat) (hne : mode ≠ 2) :
    effHistBlks mode pos0 cbP * 32 ≤ pos0 := by
  unfold effHistBlks
  simp only [hne, ↓reduceIte]
  omega

@[instance_reducible] def batchedCertifiedStackProtocol :
    Protocol BatchedCertifiedStackState BatchedCertifiedStackEffect where
  inv := batchedCertifiedInv
  authorized := batchedCertifiedAuth
  transition s e s' := s' = batchedCertifiedNext s e
  step_sound := by
    intro s e s' hInv _hAuth hTr
    subst hTr
    rcases hInv with ⟨hPriv, hDbl, hStale, hTap, hZero, hMc, hLin⟩
    cases e with
    | switchCert c =>
        exact ⟨hPriv, hDbl, hStale, hTap, hZero, hMc, hLin⟩
    | prefillPrompt newP newMode newB =>
        refine ⟨hPriv, hDbl, hStale, hTap, hZero, ?_, ?_⟩
        · intro hm
          subst hm
          exact effHistBlks_le_cbP newP newP
        · intro hne
          exact effHistBlks_le_pos0 newMode newP newP hne
    | runAutoWave candSkip =>
        refine ⟨hPriv, hDbl, hStale, hTap, ?_, hMc, hLin⟩
        intro hc0
        dsimp only [batchedCertifiedNext] at hc0 ⊢
        simp [hc0]
    | togglePvmSuspend =>
        exact ⟨hPriv, hDbl, hStale, hTap, hZero, hMc, hLin⟩
    | toggleCertLayer enabled =>
        exact ⟨hPriv, hDbl, hStale, hTap, hZero, hMc, hLin⟩

theorem batchedCertifiedStack_unbounded_trace_sound
    {s0 s1 : BatchedCertifiedStackState} {tr : List BatchedCertifiedStackEffect}
    (hInit : batchedCertifiedStackProtocol.inv s0)
    (hTr : AuthorizedTrace batchedCertifiedStackProtocol.toEffectSystem s0 tr s1) :
    batchedCertifiedInv s1 :=
  batchedCertifiedStackProtocol.trace_sound hInit hTr

/-! ## 2. Composable `LeanPoo.Quint` POO Specification Prototype -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "blueMconeOneShotEnvelopeAndTapTest",
            steps :=
              [ .call "actSwitchCert" [.int 2],
                .call "actPrefillPrompt" [.int 2560, .int 2, .int 8],
                .call "actRunAutoBatchedWave" [.int 32],
                .call "actRunAutoBatchedWave" [.int 32],
                .call "actRunAutoBatchedWave" [.int 32],
                .expect (.conj
                  [ v "lastAdmitted",
                    (v "envFullRebuilds").eq (.int 1),
                    (v "lastSkippedPerLane").eq (.int 32),
                    (v "tapCount").eq (.int 3),
                    v "invAll" ]) ] },
          { name := "redNegEqualLengthPromptOverwriteGuardTest",
            steps :=
              [ .call "actSwitchCert" [.int 1],
                .call "actPrefillPrompt" [.int 2560, .int 2, .int 8],
                .call "actRunAutoBatchedWave" [.int 16],
                .call "actPrefillPrompt" [.int 2560, .int 2, .int 8],
                .expect (.conj
                  [ ((v "envEpoch").ne (v "kvWriteEpoch")),
                    (v "stalePrefixUses").eq (.int 0),
                    v "invAll" ]),
                .call "actRunAutoBatchedWave" [.int 16],
                .expect (.conj
                  [ (v "envEpoch").eq (v "kvWriteEpoch"),
                    (v "envFullRebuilds").eq (.int 2),
                    v "invAll" ]) ] },
          { name := "redNegZeroUlpContinuityAndPvmSuspendTest",
            steps :=
              [ .call "actPrefillPrompt" [.int 4096, .int 2, .int 16],
                .call "actTogglePvmSuspend" [],
                .call "actRunAutoBatchedWave" [.int 48],
                .expect (.conj
                  [ v "lastAdmitted",
                    (v "envFullRebuilds").eq (.int 0),
                    (v "lastSkippedPerLane").eq (.int 0),
                    v "hasCertSuper32",
                    v "hasHoloTap",
                    v "invAll" ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSafetyViolations",
            expr := .conj
              [ (v "privateConeLeaks").eq (.int 0),
                (v "doubleCountViolations").eq (.int 0),
                (v "stalePrefixUses").eq (.int 0),
                (v "tapTargetMutations").eq (.int 0) ] },
          { name := "invZeroUlpExactNeverSkips",
            expr := ((v "lastWaveCert").eq (.int 0)).implies ((v "lastSkippedPerLane").eq (.int 0)) },
          { name := "invMconeTailDisjointFromPrefix",
            expr := ((v "waveMode").eq (.int 2)).implies
              (((v "lastEffHistBlks").mul (.int 32)).le (v "cbPrefixLen")) },
          { name := "invLinearAndTreeTailDisjoint",
            expr := ((v "waveMode").ne (.int 2)).implies
              (((v "lastEffHistBlks").mul (.int 32)).le (v "pos0")) },
          { name := "invHoloTapPreservedAcrossPvmSuspend",
            expr := (v "rawTapDropped").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "actSwitchCert",
            params := [{ name := "nextCert", ty := .int, domain := .setLit [.int 0, .int 1, .int 2] }],
            updates := [("certTier", v "nextCert")] },
          { name := "actPrefillPrompt",
            params :=
              [ { name := "newP", ty := .int, domain := .setLit [.int 512, .int 1024, .int 2560, .int 4096] },
                { name := "newMode", ty := .int, domain := .setLit [.int 0, .int 1, .int 2] },
                { name := "newB", ty := .int, domain := .setLit [.int 1, .int 4, .int 8, .int 16] } ],
            updates :=
              [ ("pos0", v "newP"),
                ("cbPrefixLen", v "newP"),
                ("waveMode", v "newMode"),
                ("batchWidth", v "newB"),
                ("kvWriteEpoch", (v "kvWriteEpoch").add (.int 1)),
                ("lastEffHistBlks", (v "newP").div (.int 32)) ] },
          { name := "actRunAutoBatchedWave",
            params := [{ name := "candSkip", ty := .int, domain := .setLit [.int 0, .int 8, .int 16, .int 32, .int 48] }],
            postGuardLets :=
              [ ("pBlks", (v "pos0").div (.int 32)),
                ("cbBlks", (v "cbPrefixLen").div (.int 32)),
                ("eh", .ite ((v "waveMode").eq (.int 2))
                  (.ite ((v "pBlks").le (v "cbBlks")) (v "pBlks") (v "cbBlks"))
                  (v "pBlks")),
                ("he", (v "eh").mul (.int 32)),
                ("usesEnv", (v "certTier").ne (.int 0)),
                ("dirty", (v "usesEnv").and
                  (.disj
                    [ (v "envEpoch").ne (v "kvWriteEpoch"),
                      (v "envCompactionEpoch").ne (v "kvCompactionEpoch"),
                      (v "indexedNKv").lt (v "he"),
                      (v "indexedNKv").gt (v "pos0") ])),
                ("nextEnvEp", .ite (v "dirty") (v "kvWriteEpoch") (v "envEpoch")),
                ("nextEnvCep", .ite (v "dirty") (v "kvCompactionEpoch") (v "envCompactionEpoch")),
                ("nextIdx", .ite (v "dirty") (v "he") (v "indexedNKv")),
                ("adm", .conj
                  [ v "hasCertSuper32",
                    (v "batchWidth").ge (.int 1),
                    (v "batchWidth").le (.int 16),
                    ((v "pos0").add (v "batchWidth")).le (v "KV_CAP"),
                    (v "eh").gt ((v "SINK_B").add ((v "LOCAL_B").add (.int 2))) ]),
                ("midCap", .ite ((v "eh").gt ((v "SINK_B").add (v "LOCAL_B")))
                  ((v "eh").sub ((v "SINK_B").add (v "LOCAL_B")))
                  (.int 0)),
                ("effSkip", .ite ((v "adm").and (v "usesEnv"))
                  (.ite ((v "candSkip").le (v "midCap")) (v "candSkip") (v "midCap"))
                  (.int 0)),
                ("tapAdd", .ite ((v "hasHoloTap").and ((v "batchWidth").ge (.int 1))) (.int 1) (.int 0)) ],
            updates :=
              [ ("envEpoch", v "nextEnvEp"),
                ("envCompactionEpoch", v "nextEnvCep"),
                ("indexedNKv", v "nextIdx"),
                ("envFullRebuilds", .ite (v "dirty") ((v "envFullRebuilds").add (.int 1)) (v "envFullRebuilds")),
                ("lastAdmitted", v "adm"),
                ("lastWaveCert", v "certTier"),
                ("lastEffHistBlks", v "eh"),
                ("lastSkippedPerLane", v "effSkip"),
                ("tapCount", (v "tapCount").add (v "tapAdd")) ] },
          { name := "actTogglePvmSuspend",
            updates := [("pvmSuspended", (v "pvmSuspended").not)] },
          { name := "actToggleCertLayer",
            updates := [("hasCertSuper32", (v "hasCertSuper32").not)] },
          { name := "actToggleHoloTap",
            updates := [("hasHoloTap", (v "hasHoloTap").not)] } ],
      QntSpec.addVars
        [ { name := "hasCertSuper32", ty := .bool, init := .bool true },
          { name := "hasHoloTap", ty := .bool, init := .bool true },
          { name := "pvmSuspended", ty := .bool, init := .bool false },
          { name := "certTier", ty := .int, init := .int 0 },
          { name := "lastWaveCert", ty := .int, init := .int 0 },
          { name := "waveMode", ty := .int, init := .int 2 },
          { name := "batchWidth", ty := .int, init := .int 8 },
          { name := "pos0", ty := .int, init := .int 2560 },
          { name := "cbPrefixLen", ty := .int, init := .int 2560 },
          { name := "kvWriteEpoch", ty := .int, init := .int 1 },
          { name := "envEpoch", ty := .int, init := .int 1 },
          { name := "kvCompactionEpoch", ty := .int, init := .int 0 },
          { name := "envCompactionEpoch", ty := .int, init := .int 0 },
          { name := "indexedNKv", ty := .int, init := .int 2560 },
          { name := "envFullRebuilds", ty := .int, init := .int 0 },
          { name := "lastAdmitted", ty := .bool, init := .bool false },
          { name := "lastEffHistBlks", ty := .int, init := .int 80 },
          { name := "lastSkippedPerLane", ty := .int, init := .int 0 },
          { name := "privateConeLeaks", ty := .int, init := .int 0 },
          { name := "doubleCountViolations", ty := .int, init := .int 0 },
          { name := "stalePrefixUses", ty := .int, init := .int 0 },
          { name := "tapTargetMutations", ty := .int, init := .int 0 },
          { name := "rawTapDropped", ty := .int, init := .int 0 },
          { name := "tapCount", ty := .int, init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "KV_CAP", value := .int 8192 },
          { name := "SINK_B", value := .int 2 },
          { name := "LOCAL_B", value := .int 2 } ] ]
    (QntSpec.empty "ics_batched_certified_super32_stack_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1UnclampedMconePrivateLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_unclamped_mcone_private_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyUnclampedMconeHist",
          guards := [(v "waveMode").eq (.int 2)],
          updates :=
            [ ("lastEffHistBlks", ((v "cbPrefixLen").div (.int 32)).add (.int 1)),
              ("privateConeLeaks", (v "privateConeLeaks").add (.int 1)) ] } ]

def neg2EqualLengthStalePrefixReuse : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_equal_length_stale_prefix_reuse"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySkipEpochCheck",
          guards := [(v "envEpoch").ne (v "kvWriteEpoch"), (v "certTier").ne (.int 0)],
          updates := [("stalePrefixUses", (v "stalePrefixUses").add (.int 1))] } ]

def neg3ZeroUlpSkipsBlocks : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_zero_ulp_skips_blocks"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyZeroUlpSkip",
          guards := [(v "certTier").eq (.int 0)],
          updates :=
            [ ("lastWaveCert", .int 0),
              ("lastSkippedPerLane", .int 4) ] } ]

def neg4RawTapDroppedBySync : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_raw_tap_dropped_by_sync"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySyncWipesRawTap",
          guards := [v "hasHoloTap"],
          updates :=
            [ ("hasHoloTap", .bool false),
              ("rawTapDropped", (v "rawTapDropped").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1UnclampedMconePrivateLeak.vars = positiveSpec.vars ∧
    neg1UnclampedMconePrivateLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2EqualLengthStalePrefixReuse.vars = positiveSpec.vars ∧
    neg2EqualLengthStalePrefixReuse.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3ZeroUlpSkipsBlocks.vars = positiveSpec.vars ∧
    neg3ZeroUlpSkipsBlocks.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4RawTapDroppedBySync.vars = positiveSpec.vars ∧
    neg4RawTapDroppedBySync.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_batched_certified_super32_stack_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsBatchedCertifiedSuper32StackSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1UnclampedMconePrivateLeak,
      neg2EqualLengthStalePrefixReuse,
      neg3ZeroUlpSkipsBlocks,
      neg4RawTapDroppedBySync ]
  deltaBase := some "ics_batched_certified_super32_stack_base"

end Kontinuum.QuintProjection.IcsBatchedCertifiedSuper32Stack
