import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for:
1. Zero-Prompt-Injection Algebraic Product-Type Schema `M-Cone` Compiler
2. Per-Row MoE Causal-Cone Zero-Drop Certification & KV Exactness
3. C4 Rewriter Stack Orthogonality & Single-CB Batched `Super32` Maxwell Gate
4. Two-Tier Inter-Wave `x-depends-on` DAG Context Handoff & Boundary `O(blast_radius)` CEGAR
- Composes 4 orthogonal POO mixins over 27 state variables with 100% automatic framing.
- Preserves all 11 positive & red-team deterministic scenario tests (`quint test`).
- Derives 4 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.SchemaMconeMoeCausal

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def schemaMconeLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "inv_zero_prompt_schema_mcone_bounds",
          expr := .conj
            [ (v "prompt_injected").not,
              (v "plan_tokens").eq (.int 0),
              (v "plan_ms").eq (.int 0),
              (v "extra_weight_bytes").eq (.int 0),
              (v "eff_lanes").ge (.int 1),
              (v "eff_lanes").le (QntExpr.call "hwCap" [v "has_recurrent"]),
              ((v "schema_fields").le (.int 1)).implies ((v "fallback_b1").and ((v "eff_lanes").eq (.int 1))),
              ((v "schema_fields").ge (.int 2)).implies (((v "fallback_b1").not).and ((v "eff_lanes").ge (.int 2))) ] },
        { name := "inv_maxwell_net_gain_honest",
          expr := (v "maxwell_net_gain").implies (.conj
            [ (v "fallback_b1").not, (v "prompt_injected").not,
              (v "plan_ms").eq (.int 0), (v "mcone_ms").lt (v "serial_1d_ms") ]) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "compileAndExecuteSchemaMcone",
            params :=
              [ { name := "rec", ty := .bool, domain := .setLit [.bool true, .bool false] },
                { name := "nFields", ty := .int, domain := .setLit [.int 0, .int 1, .int 2, .int 4, .int 8, .int 12, .int 16, .int 20] },
                { name := "mcMs", ty := .int, domain := .setLit [.int 1200, .int 2690, .int 6600] },
                { name := "ref1dMs", ty := .int, domain := .setLit [.int 10240, .int 22416] },
                { name := "mcToks", ty := .int, fixedArg := some (.int 512) } ],
            lets :=
              [ ("cap", QntExpr.call "hwCap" [v "rec"]),
                ("fb", (v "nFields").le (.int 1)),
                ("lanes", .ite (v "fb") (.int 1) (.ite ((v "nFields").le (v "cap")) (v "nFields") (v "cap"))) ],
            guards :=
              [ (v "nFields").ge (.int 0), (v "nFields").le (.int 24),
                (v "mcMs").ge (.int 0), (v "ref1dMs").ge (.int 1), (v "mcToks").ge (.int 0) ],
            updates :=
              [ ("has_recurrent", v "rec"),
                ("schema_fields", v "nFields"),
                ("fallback_b1", v "fb"),
                ("eff_lanes", v "lanes"),
                ("prompt_injected", .bool false),
                ("plan_tokens", .int 0),
                ("plan_ms", .int 0),
                ("extra_weight_bytes", .int 0),
                ("mcone_ms", v "mcMs"),
                ("serial_1d_ms", v "ref1dMs"),
                ("mcone_toks", v "mcToks"),
                ("maxwell_net_gain", .conj [(v "fb").not, (v "mcMs").lt (v "ref1dMs"), (v "mcToks").gt (.int 0)]),
                ("active_batch", v "lanes"),
                ("super32_intercepted_mcone", .bool false),
                ("pvm_intercepted_mcone", .bool false),
                ("super32_sync_cbs_per_step", .int 0),
                ("super32_tape_invalidated_on_swa_wrap", .bool false) ] },
          { name := "redInjectPromptMetaPlan",
            updates :=
              [ ("has_recurrent", .bool true), ("schema_fields", .int 8), ("eff_lanes", .int 8),
                ("fallback_b1", .bool false), ("prompt_injected", .bool true),
                ("plan_tokens", .int 42), ("plan_ms", .int 1450),
                ("mcone_ms", .int 2690), ("serial_1d_ms", .int 10240),
                ("mcone_toks", .int 512), ("maxwell_net_gain", .bool true), ("active_batch", .int 8) ],
            includeInStep := false },
          { name := "redExceedRecurrentHwCap",
            updates :=
              [ ("has_recurrent", .bool true), ("schema_fields", .int 16), ("eff_lanes", .int 16),
                ("fallback_b1", .bool false), ("mcone_ms", .int 2000), ("serial_1d_ms", .int 10000),
                ("mcone_toks", .int 512), ("maxwell_net_gain", .bool true), ("active_batch", .int 16) ],
            includeInStep := false },
          { name := "redSkipSingletonFallback",
            updates :=
              [ ("has_recurrent", .bool false), ("schema_fields", .int 1), ("eff_lanes", .int 2),
                ("fallback_b1", .bool false), ("mcone_ms", .int 2000), ("serial_1d_ms", .int 1000),
                ("mcone_toks", .int 64), ("maxwell_net_gain", .bool false), ("active_batch", .int 2) ],
            includeInStep := false } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "hwCap", params := [("rec", .bool)], retTy := .int,
              body := .ite (v "rec") (.int 8) (.int 16) } ])
        (QntSpec.addVars
          [ { name := "has_recurrent", ty := .bool, init := .bool true },
            { name := "schema_fields", ty := .int, init := .int 0 },
            { name := "eff_lanes", ty := .int, init := .int 1 },
            { name := "fallback_b1", ty := .bool, init := .bool true },
            { name := "prompt_injected", ty := .bool, init := .bool false },
            { name := "plan_tokens", ty := .int, init := .int 0 },
            { name := "plan_ms", ty := .int, init := .int 0 },
            { name := "extra_weight_bytes", ty := .int, init := .int 0 },
            { name := "mcone_ms", ty := .int, init := .int 0 },
            { name := "serial_1d_ms", ty := .int, init := .int 0 },
            { name := "mcone_toks", ty := .int, init := .int 0 },
            { name := "maxwell_net_gain", ty := .bool, init := .bool false } ])))

def moeCausalConeLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "inv_moe_causal_cone_kv_exact",
          expr := .conj
            [ ((v "drops_row").get (.int 0)).eq (.int 0),
              (v "committed_rows").forall1 "b" (QntExpr.call "coneZeroDrop" [v "drops_row", v "b"]),
              .method (v "committed_rows") "subseteq" [v "kv_exact_rows"] ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "runSafeMoeConfinedWave",
            params :=
              [ { name := "d1", ty := .int, domain := .setLit [.int 0, .int 1, .int 200] },
                { name := "d2", ty := .int, domain := .setLit [.int 0, .int 1, .int 199] },
                { name := "d3", ty := .int, domain := .setLit [.int 0, .int 1, .int 209] } ],
            lets :=
              [ ("dMap", .mapLit [(.int 0, .int 0), (.int 1, v "d1"), (.int 2, v "d2"), (.int 3, v "d3")]),
                ("exactSet", (QntExpr.setLit [.int 0, .int 1, .int 2, .int 3]).filter1 "b"
                  (QntExpr.call "coneZeroDrop" [v "dMap", v "b"])) ],
            guards := [(v "d1").ge (.int 0), (v "d2").ge (.int 0), (v "d3").ge (.int 0)],
            updates :=
              [ ("drops_row", v "dMap"),
                ("kv_exact_rows", v "exactSet"),
                ("committed_rows", v "exactSet") ] },
          { name := "redCommitNonzeroDropRow",
            updates :=
              [ ("drops_row", .mapLit [(.int 0, .int 0), (.int 1, .int 1), (.int 2, .int 0), (.int 3, .int 0)]),
                ("kv_exact_rows", .setLit [.int 0, .int 3]),
                ("committed_rows", .setLit [.int 0, .int 1]) ],
            includeInStep := false },
          { name := "redCommitChildWithAncestorDrop",
            updates :=
              [ ("drops_row", .mapLit [(.int 0, .int 0), (.int 1, .int 1), (.int 2, .int 0), (.int 3, .int 0)]),
                ("kv_exact_rows", .setLit [.int 0, .int 3]),
                ("committed_rows", .setLit [.int 0, .int 2]) ],
            includeInStep := false } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "coneZeroDrop", params := [("d", .map .int .int), ("b", .int)], retTy := .bool,
              body := .ite ((v "b").eq (.int 0)) (((v "d").get (.int 0)).eq (.int 0))
                (.ite ((v "b").eq (.int 1)) ((((v "d").get (.int 0)).eq (.int 0)).and (((v "d").get (.int 1)).eq (.int 0)))
                  (.ite ((v "b").eq (.int 2))
                    (.conj [((v "d").get (.int 0)).eq (.int 0), ((v "d").get (.int 1)).eq (.int 0), ((v "d").get (.int 2)).eq (.int 0)])
                    ((((v "d").get (.int 0)).eq (.int 0)).and (((v "d").get (.int 3)).eq (.int 0))))) } ])
        (QntSpec.addVars
          [ { name := "drops_row", ty := .map .int .int,
              init := .mapLit [(.int 0, .int 0), (.int 1, .int 0), (.int 2, .int 0), (.int 3, .int 0)] },
            { name := "parent_of", ty := .map .int .int,
              init := .mapLit [(.int 0, .int (-1)), (.int 1, .int 0), (.int 2, .int 1), (.int 3, .int 0)] },
            { name := "committed_rows", ty := .set .int, init := .setLit [.int 0] },
            { name := "kv_exact_rows", ty := .set .int, init := .setLit [.int 0] } ])))

def super32SingleCbLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "inv_c4_stack_and_super32_single_cb_gate",
          expr := .conj
            [ ((v "active_batch").ge (.int 2)).implies
                (((v "super32_intercepted_mcone").not).and ((v "pvm_intercepted_mcone").not)),
              (v "super32_sync_cbs_per_step").le (.int 1),
              (v "super32_tape_invalidated_on_swa_wrap").not ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "runSuper32BatchedSync",
            params :=
              [ { name := "seqLen", ty := .int, domain := .setLit [.int 256, .int 512, .int 1024, .int 2048, .int 4096] },
                { name := "minCtx", ty := .int, fixedArg := some (.int 1024) },
                { name := "activeUnwrapped", ty := .int, domain := .setLit [.int 0, .int 5, .int 30] },
                { name := "dirtyLayers", ty := .int, domain := .setLit [.int 0, .int 5, .int 30] } ],
            lets :=
              [ ("syncCbs", .ite (.disj [(v "seqLen").lt (v "minCtx"), (v "dirtyLayers").eq (.int 0),
                  (v "activeUnwrapped").eq (.int 0)]) (.int 0) (.int 1)) ],
            guards :=
              [ (v "seqLen").ge (.int 1), (v "minCtx").ge (.int 1),
                (v "activeUnwrapped").ge (.int 0), (v "dirtyLayers").ge (.int 0) ],
            updates :=
              [ ("active_batch", .int 1),
                ("super32_intercepted_mcone", .bool false),
                ("pvm_intercepted_mcone", .bool false),
                ("super32_sync_cbs_per_step", v "syncCbs"),
                ("super32_tape_invalidated_on_swa_wrap", .bool false) ] },
          { name := "redSuper32PerLayerCbThrash",
            updates :=
              [ ("active_batch", .int 1),
                ("super32_sync_cbs_per_step", .int 30),
                ("super32_tape_invalidated_on_swa_wrap", .bool true) ],
            includeInStep := false } ])
      (QntSpec.addVars
        [ { name := "active_batch", ty := .int, init := .int 1 },
          { name := "super32_intercepted_mcone", ty := .bool, init := .bool false },
          { name := "pvm_intercepted_mcone", ty := .bool, init := .bool false },
          { name := "super32_sync_cbs_per_step", ty := .int, init := .int 0 },
          { name := "super32_tape_invalidated_on_swa_wrap", ty := .bool, init := .bool false } ]))

def interwaveCegarLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "inv_interwave_handoff_and_cegar_blast",
          expr := .conj
            [ .method (v "handoff_injected_deps") "subseteq" [v "wave0_solved"],
              (v "cegar_rewinds").le (v "cegar_max_rewinds"),
              ((v "cegar_recomputed").intersect (v "cegar_preserved")).eq .emptySet,
              ((v "cegar_recomputed").ne .emptySet).implies
                ((((v "cegar_preserved").size).ge (.int 1)).and
                  (((v "cegar_recomputed").size).lt ((v "wave0_solved").size))) ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "runTwoTierWaveAndBoundaryCegar",
            params := [{ name := "culpritOpt", ty := .int, domain := .setLit [.int 0, .int 1, .int 2, .int 3, .int 4] }],
            lets :=
              [ ("allW0", .setLit [.int 1, .int 2, .int 3, .int 4]),
                ("hasCulprit", .conj [(v "culpritOpt").ge (.int 1), (v "culpritOpt").le (.int 4),
                  (v "cegar_rewinds").lt (v "cegar_max_rewinds")]),
                ("recomputed", .ite (v "hasCulprit") (.setLit [v "culpritOpt"]) .emptySet),
                ("preserved", (v "allW0").exclude (v "recomputed")) ],
            guards := [(v "culpritOpt").ge (.int 0), (v "culpritOpt").le (.int 4)],
            updates :=
              [ ("wave0_solved", v "allW0"),
                ("handoff_injected_deps", v "allW0"),
                ("cegar_rewinds", .ite (v "hasCulprit") ((v "cegar_rewinds").add (.int 1)) (v "cegar_rewinds")),
                ("cegar_recomputed", v "recomputed"),
                ("cegar_preserved", v "preserved") ] },
          { name := "redInjectUnsolvedHandoffDep",
            updates :=
              [ ("wave0_solved", .setLit [.int 1, .int 2]),
                ("handoff_injected_deps", .setLit [.int 1, .int 2, .int 3]),
                ("cegar_recomputed", .emptySet),
                ("cegar_preserved", .setLit [.int 1, .int 2]) ],
            includeInStep := false },
          { name := "redDiscardAllOrthogonalHoles",
            updates :=
              [ ("wave0_solved", .setLit [.int 1, .int 2, .int 3, .int 4]),
                ("handoff_injected_deps", .setLit [.int 1, .int 2, .int 3, .int 4]),
                ("cegar_rewinds", .int 1),
                ("cegar_recomputed", .setLit [.int 1, .int 2, .int 3, .int 4]),
                ("cegar_preserved", .emptySet) ],
            includeInStep := false } ])
      (QntSpec.addVars
        [ { name := "wave0_solved", ty := .set .int, init := .emptySet },
          { name := "handoff_injected_deps", ty := .set .int, init := .emptySet },
          { name := "cegar_rewinds", ty := .int, init := .int 0 },
          { name := "cegar_max_rewinds", ty := .int, init := .int 2 },
          { name := "cegar_recomputed", ty := .set .int, init := .emptySet },
          { name := "cegar_preserved", ty := .set .int, init := .emptySet } ]))

def runsLayer : QntSpec.Mixin :=
  QntSpec.addRuns
    [ { name := "pos_openjev_w8_schema_mcone_test",
        steps :=
          [ .call "compileAndExecuteSchemaMcone" [.bool true, .int 8, .int 2690, .int 10240, .int 512],
            .expect (.conj [v "invAll", (v "prompt_injected").not, (v "plan_tokens").eq (.int 0),
              (v "plan_ms").eq (.int 0), (v "eff_lanes").eq (.int 8), v "maxwell_net_gain"]) ] },
      { name := "pos_gemma4_w16_and_singleton_fallback_test",
        steps :=
          [ .call "compileAndExecuteSchemaMcone" [.bool false, .int 16, .int 6600, .int 22416, .int 1024],
            .expect (.conj [v "invAll", (v "eff_lanes").eq (.int 16), v "maxwell_net_gain"]),
            .call "compileAndExecuteSchemaMcone" [.bool false, .int 1, .int 1000, .int 1000, .int 50],
            .expect (.conj [v "invAll", v "fallback_b1", (v "eff_lanes").eq (.int 1)]) ] },
      { name := "pos_moe_causal_cone_and_super32_single_cb_test",
        steps :=
          [ .call "runSafeMoeConfinedWave" [.int 0, .int 200, .int 0],
            .expect (.conj [v "invAll", (v "committed_rows").eq (.setLit [.int 0, .int 1, .int 3])]),
            .call "runSafeMoeConfinedWave" [.int 1, .int 0, .int 0],
            .expect (.conj [v "invAll", (v "committed_rows").eq (.setLit [.int 0, .int 3])]),
            .call "runSuper32BatchedSync" [.int 512, .int 1024, .int 30, .int 30],
            .expect (.conj [v "invAll", (v "super32_sync_cbs_per_step").eq (.int 0)]),
            .call "runSuper32BatchedSync" [.int 2048, .int 1024, .int 5, .int 5],
            .expect (.conj [v "invAll", (v "super32_sync_cbs_per_step").eq (.int 1)]) ] },
      { name := "neg_schema_mcone_prompt_injection_caught",
        steps :=
          [ .call "redInjectPromptMetaPlan" [],
            .expect (.conj [(v "inv_zero_prompt_schema_mcone_bounds").not, (v "inv_maxwell_net_gain_honest").not]) ] },
      { name := "neg_schema_mcone_exceeds_hw_cap_caught",
        steps :=
          [ .call "redExceedRecurrentHwCap" [],
            .expect ((v "inv_zero_prompt_schema_mcone_bounds").not) ] },
      { name := "neg_schema_mcone_skips_b1_fallback_on_singleton_caught",
        steps :=
          [ .call "redSkipSingletonFallback" [],
            .expect ((v "inv_zero_prompt_schema_mcone_bounds").not) ] },
      { name := "neg_moe_commits_nonzero_drop_kv_row_caught",
        steps :=
          [ .call "redCommitNonzeroDropRow" [],
            .expect ((v "inv_moe_causal_cone_kv_exact").not) ] },
      { name := "neg_moe_ignores_ancestor_drop_in_causal_cone_caught",
        steps :=
          [ .call "redCommitChildWithAncestorDrop" [],
            .expect ((v "inv_moe_causal_cone_kv_exact").not) ] },
      { name := "neg_super32_per_layer_cb_thrash_caught",
        steps :=
          [ .call "redSuper32PerLayerCbThrash" [],
            .expect ((v "inv_c4_stack_and_super32_single_cb_gate").not) ] },
      { name := "neg_interwave_handoff_injects_unsolved_dep_caught",
        steps :=
          [ .call "redInjectUnsolvedHandoffDep" [],
            .expect ((v "inv_interwave_handoff_and_cegar_blast").not) ] },
      { name := "neg_boundary_cegar_discards_orthogonal_holes_caught",
        steps :=
          [ .call "redDiscardAllOrthogonalHoles" [],
            .expect ((v "inv_interwave_handoff_and_cegar_blast").not) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack [runsLayer, interwaveCegarLayer, super32SingleCbLayer, moeCausalConeLayer, schemaMconeLayer]
    (QntSpec.empty "schema_mcone_and_moe_causal_spec")

/-! ## 2. Oracle-Preserving Red-Team Delta Mutants -/

def neg1PromptInjectionMcone : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_prompt_injection_mcone"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "redInjectPromptMetaPlan" true ]

def neg2MoeAncestorDropCommit : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_moe_ancestor_drop_commit"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "redCommitChildWithAncestorDrop" true ]

def neg3Super32PerLayerCbThrash : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_super32_per_layer_cb_thrash"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "redSuper32PerLayerCbThrash" true ]

def neg4CegarUnsolvedDepHandoff : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_cegar_unsolved_dep_handoff"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "redInjectUnsolvedHandoffDep" true ]

theorem neg1_preserves_oracle :
    neg1PromptInjectionMcone.vars = positiveSpec.vars ∧
    neg1PromptInjectionMcone.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.setActionInStep_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/shannon-entropy-bpat/schema_mcone_and_moe_causal_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/SchemaMconeMoeCausalSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1PromptInjectionMcone, neg2MoeAncestorDropCommit, neg3Super32PerLayerCbThrash, neg4CegarUnsolvedDepHandoff]
  deltaBase := some "schema_mcone_and_moe_causal_base"

end Kontinuum.QuintProjection.SchemaMconeMoeCausal
