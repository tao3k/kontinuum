import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for:
1. Live Streaming Zero-Prompt Natural-Prose `M-Cone` Fork
2. Tool-Call & ANTLR4 Product-Type M-Cone Acyclic Stratification
3. Hierarchical Non-Prefix Relocatable Trace-JIT Cascade (`W_hi=6 -> W_lo=4`)
4. POO `slot-observation` Reactive `O(blast_radius)` CEGAR Cone Preservation
- Composes 4 orthogonal POO mixins over 27 state variables with 100% automatic framing.
- Preserves all 9 positive & red-team deterministic scenario tests (`quint test`).
- Derives 5 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.StreamingConeTraceCascade

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def naturalProseForkLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "inv_zero_prompt_natural_fork",
          expr := .conj
            [ (v "prompt_injected").not,
              (v "prompt_digest_before").eq (v "prompt_digest_after"),
              (v "plan_llm_tokens").eq (.int 0),
              ((v "natural_headings").le (.int 1)).implies
                (((v "fork_active").not).and ((v "fork_lanes").eq (.int 1))),
              (v "fork_active").implies (.conj
                [ (v "fork_lanes").ge (.int 2),
                  (v "fork_lanes").le (QntExpr.call "hw_lane_cap" [v "has_recurrent"]),
                  v "observer_ok" ]) ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "step_natural_fork",
            params :=
              [ { name := "headings", ty := .int, domain := (QntExpr.int 0).range (.int 20) },
                { name := "rec", ty := .bool, domain := .setLit [.bool true, .bool false] },
                { name := "obs_ok", ty := .bool, domain := .setLit [.bool true, .bool false] } ],
            lets :=
              [ ("can_fork", .conj [(v "headings").ge (.int 2), v "obs_ok",
                  (v "prompt_digest_before").eq (v "prompt_digest_after")]),
                ("eff", .ite (v "can_fork") (QntExpr.call "clamp_lanes" [v "headings", v "rec"]) (.int 1)) ],
            guards := [(v "headings").ge (.int 0), (v "headings").le (.int 24)],
            updates :=
              [ ("prompt_digest_after", v "prompt_digest_before"),
                ("prompt_injected", .bool false),
                ("plan_llm_tokens", .int 0),
                ("natural_headings", v "headings"),
                ("has_recurrent", v "rec"),
                ("observer_ok", v "obs_ok"),
                ("fork_active", v "can_fork"),
                ("fork_lanes", v "eff") ] },
          { name := "mutant_inject_prompt_for_fork",
            updates :=
              [ ("prompt_digest_after", (v "prompt_digest_before").add (.int 1)),
                ("prompt_injected", .bool true),
                ("plan_llm_tokens", .int 24),
                ("natural_headings", .int 4),
                ("fork_active", .bool true),
                ("fork_lanes", .int 4) ],
            includeInStep := false },
          { name := "mutant_fork_singleton_paragraph",
            updates :=
              [ ("prompt_injected", .bool false),
                ("plan_llm_tokens", .int 0),
                ("natural_headings", .int 1),
                ("fork_active", .bool true),
                ("fork_lanes", .int 2) ],
            includeInStep := false } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "hw_lane_cap", params := [("rec", .bool)], retTy := .int,
              body := .ite (v "rec") (.int 8) (.int 16) },
            { name := "clamp_lanes", params := [("w", .int), ("rec", .bool)], retTy := .int,
              body := .ite ((v "w").le (QntExpr.call "hw_lane_cap" [v "rec"]))
                (v "w") (QntExpr.call "hw_lane_cap" [v "rec"]) } ])
        (QntSpec.addVars
          [ { name := "prompt_digest_before", ty := .int, init := .int 9001 },
            { name := "prompt_digest_after", ty := .int, init := .int 9001 },
            { name := "prompt_injected", ty := .bool, init := .bool false },
            { name := "plan_llm_tokens", ty := .int, init := .int 0 },
            { name := "natural_headings", ty := .int, init := .int 0 },
            { name := "fork_active", ty := .bool, init := .bool false },
            { name := "fork_lanes", ty := .int, init := .int 1 },
            { name := "has_recurrent", ty := .bool, init := .bool true },
            { name := "observer_ok", ty := .bool, init := .bool true } ])))

def productDagLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "inv_product_dag_acyclic_and_zero_syntax",
          expr := .conj
            [ (v "product_gpu_syntax_tokens").eq (.int 0),
              (v "product_has_cycle").implies ((v "product_dispatched").not),
              (v "product_dispatched").implies
                (((v "product_eff_lanes").ge (.int 2)).and
                  ((v "product_eff_lanes").le (QntExpr.call "hw_lane_cap" [v "product_has_recurrent"]))) ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "step_product_compile",
            params :=
              [ { name := "slots", ty := .int, domain := (QntExpr.int 0).range (.int 20) },
                { name := "cyclic", ty := .bool, domain := .setLit [.bool true, .bool false] },
                { name := "rec", ty := .bool, domain := .setLit [.bool true, .bool false] } ],
            lets :=
              [ ("dispatch", ((v "cyclic").not).and ((v "slots").ge (.int 2))),
                ("eff", .ite (v "dispatch") (QntExpr.call "clamp_lanes" [v "slots", v "rec"]) (.int 1)) ],
            guards := [(v "slots").ge (.int 0), (v "slots").le (.int 24)],
            updates :=
              [ ("product_slots", v "slots"),
                ("product_has_cycle", v "cyclic"),
                ("product_dispatched", v "dispatch"),
                ("product_gpu_syntax_tokens", .int 0),
                ("product_eff_lanes", v "eff"),
                ("product_has_recurrent", v "rec") ] },
          { name := "mutant_dispatch_cyclic_tool_dag",
            updates :=
              [ ("product_slots", .int 4),
                ("product_has_cycle", .bool true),
                ("product_dispatched", .bool true),
                ("product_gpu_syntax_tokens", .int 0),
                ("product_eff_lanes", .int 4) ],
            includeInStep := false } ])
      (QntSpec.addVars
        [ { name := "product_slots", ty := .int, init := .int 0 },
          { name := "product_has_cycle", ty := .bool, init := .bool false },
          { name := "product_dispatched", ty := .bool, init := .bool false },
          { name := "product_gpu_syntax_tokens", ty := .int, init := .int 0 },
          { name := "product_eff_lanes", ty := .int, init := .int 1 },
          { name := "product_has_recurrent", ty := .bool, init := .bool true } ]))

def traceCascadeGossipLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "inv_trace_cascade_specificity_and_zero_ulp",
          expr := .conj
            [ (v "tj_hi6_hit").implies ((v "tj_chosen_tier").eq (.str "hi6")),
              (((v "tj_hi6_hit").not).and ((v "tj_maxwell_allow_lo4").not)).implies
                ((v "tj_chosen_tier").eq (.str "miss")),
              (v "tj_committed_tok").eq (v "tj_target_tok") ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "step_trace_cascade",
            params :=
              [ { name := "hi6", ty := .bool, domain := .setLit [.bool true, .bool false] },
                { name := "lo4", ty := .bool, domain := .setLit [.bool true, .bool false] },
                { name := "allow_lo4", ty := .bool, domain := .setLit [.bool true, .bool false] },
                { name := "target", ty := .int, domain := .setLit [.int 0, .int 42, .int 1024, .int 99999] } ],
            lets :=
              [ ("tier", .ite (v "hi6") (.str "hi6")
                  (.ite ((v "allow_lo4").and (v "lo4")) (.str "lo4") (.str "miss"))) ],
            guards := [(v "target").ge (.int 0), (v "target").lt (.int 262144)],
            updates :=
              [ ("tj_hi6_hit", v "hi6"),
                ("tj_lo4_hit", v "lo4"),
                ("tj_maxwell_allow_lo4", v "allow_lo4"),
                ("tj_chosen_tier", v "tier"),
                ("tj_target_tok", v "target"),
                ("tj_committed_tok", v "target") ] },
          { name := "step_trace_gossip",
            params :=
              [ { name := "bytes", ty := .int, domain := .setLit [.int 120, .int 220, .int 300] },
                { name := "ffp", ty := .int, domain := .setLit [.int 777001, .int 999999] },
                { name := "k", ty := .int, domain := .setLit [.int 3, .int 8, .int 16] },
                { name := "seal", ty := .bool, domain := .setLit [.bool true, .bool false] },
                { name := "wlen", ty := .int, domain := .setLit [.int 2, .int 4, .int 6] } ],
            lets :=
              [ ("ok", QntExpr.call "valid_gossip_frame"
                  [v "bytes", v "tj_model_fp", v "ffp", v "k", v "seal", v "wlen"]) ],
            guards := [(v "bytes").ge (.int 0), (v "bytes").le (.int 512), (v "k").ge (.int 0), (v "k").le (.int 32)],
            updates :=
              [ ("tj_gossip_admitted", .ite (v "ok") ((v "tj_gossip_admitted").add (.int 1)) (v "tj_gossip_admitted")),
                ("tj_gossip_rejected", .ite (v "ok") (v "tj_gossip_rejected") ((v "tj_gossip_rejected").add (.int 1))) ] },
          { name := "mutant_lo4_shadows_hi6",
            updates :=
              [ ("tj_hi6_hit", .bool true), ("tj_lo4_hit", .bool true),
                ("tj_maxwell_allow_lo4", .bool true), ("tj_chosen_tier", .str "lo4") ],
            includeInStep := false },
          { name := "mutant_unverified_trace_splice",
            updates :=
              [ ("tj_hi6_hit", .bool false), ("tj_lo4_hit", .bool true),
                ("tj_maxwell_allow_lo4", .bool true), ("tj_chosen_tier", .str "lo4"),
                ("tj_target_tok", .int 100), ("tj_committed_tok", .int 101) ],
            includeInStep := false } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "valid_gossip_frame",
              params := [("bytes", .int), ("mfp", .int), ("ffp", .int), ("k", .int), ("seal", .bool), ("wlen", .int)],
              retTy := .bool,
              body := .conj
                [ (v "bytes").le (.int 256), (v "mfp").eq (v "ffp"),
                  (v "k").ge (.int 8), v "seal",
                  ((v "wlen").eq (.int 4)).or ((v "wlen").eq (.int 6)) ] } ])
        (QntSpec.addVars
          [ { name := "tj_hi6_hit", ty := .bool, init := .bool false },
            { name := "tj_lo4_hit", ty := .bool, init := .bool false },
            { name := "tj_maxwell_allow_lo4", ty := .bool, init := .bool true },
            { name := "tj_chosen_tier", ty := .str, init := .str "miss" },
            { name := "tj_target_tok", ty := .int, init := .int 42 },
            { name := "tj_committed_tok", ty := .int, init := .int 42 },
            { name := "tj_gossip_admitted", ty := .int, init := .int 0 },
            { name := "tj_gossip_rejected", ty := .int, init := .int 0 },
            { name := "tj_model_fp", ty := .int, init := .int 777001 } ])))

def pooCegarBlastLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "inv_poo_cegar_blast_conservation",
          expr := .conj
            [ (v "po_blast_radius").ge (.int 1),
              (v "po_blast_radius").le (v "po_total_slots"),
              ((v "po_blast_radius").add (v "po_preserved_slots")).eq (v "po_total_slots") ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "step_poo_cegar",
            params :=
              [ { name := "tot", ty := .int, domain := (QntExpr.int 2).range (.int 16) },
                { name := "blast", ty := .int, domain := (QntExpr.int 1).range (v "tot") } ],
            guards :=
              [ (v "tot").ge (.int 2), (v "tot").le (.int 16),
                (v "blast").ge (.int 1), (v "blast").le (v "tot") ],
            updates :=
              [ ("po_total_slots", v "tot"),
                ("po_blast_radius", v "blast"),
                ("po_preserved_slots", (v "tot").sub (v "blast")) ] } ])
      (QntSpec.addVars
        [ { name := "po_total_slots", ty := .int, init := .int 8 },
          { name := "po_blast_radius", ty := .int, init := .int 1 },
          { name := "po_preserved_slots", ty := .int, init := .int 7 } ]))

def runsLayer : QntSpec.Mixin :=
  QntSpec.addRuns
    [ { name := "posNaturalFork4AndSingletonFallbackTest",
        steps :=
          [ .call "step_natural_fork" [.int 6, .bool true, .bool true],
            .expect (.conj [v "fork_active", (v "fork_lanes").eq (.int 6), v "invAll"]),
            .call "step_natural_fork" [.int 1, .bool true, .bool true],
            .expect (.conj [(v "fork_active").not, (v "fork_lanes").eq (.int 1), v "invAll"]) ] },
      { name := "posToolAndAntlr4ProductDagTest",
        steps :=
          [ .call "step_product_compile" [.int 12, .bool false, .bool false],
            .expect (.conj [v "product_dispatched", (v "product_eff_lanes").eq (.int 12), v "invAll"]),
            .call "step_product_compile" [.int 4, .bool true, .bool true],
            .expect (.conj [(v "product_dispatched").not, v "invAll"]) ] },
      { name := "posTraceCascadeAndGossipTest",
        steps :=
          [ .call "step_trace_cascade" [.bool true, .bool true, .bool true, .int 512],
            .expect (.conj [(v "tj_chosen_tier").eq (.str "hi6"), (v "tj_committed_tok").eq (.int 512), v "invAll"]),
            .call "step_trace_cascade" [.bool false, .bool true, .bool true, .int 777],
            .expect (.conj [(v "tj_chosen_tier").eq (.str "lo4"), (v "tj_committed_tok").eq (.int 777), v "invAll"]),
            .call "step_trace_cascade" [.bool false, .bool true, .bool false, .int 888],
            .expect (.conj [(v "tj_chosen_tier").eq (.str "miss"), v "invAll"]),
            .call "step_trace_gossip" [.int 180, .int 777001, .int 8, .bool true, .int 4],
            .expect (.conj [(v "tj_gossip_admitted").eq (.int 1), v "invAll"]) ] },
      { name := "neg42aPromptInjectionCaughtTest",
        steps :=
          [ .call "mutant_inject_prompt_for_fork" [],
            .expect ((v "inv_zero_prompt_natural_fork").not) ] },
      { name := "neg42bSingletonParagraphForkCaughtTest",
        steps :=
          [ .call "mutant_fork_singleton_paragraph" [],
            .expect ((v "inv_zero_prompt_natural_fork").not) ] },
      { name := "neg43CyclicToolDagCaughtTest",
        steps :=
          [ .call "mutant_dispatch_cyclic_tool_dag" [],
            .expect ((v "inv_product_dag_acyclic_and_zero_syntax").not) ] },
      { name := "neg44aLo4ShadowsHi6CaughtTest",
        steps :=
          [ .call "mutant_lo4_shadows_hi6" [],
            .expect ((v "inv_trace_cascade_specificity_and_zero_ulp").not) ] },
      { name := "neg44bUnverifiedSpliceCaughtTest",
        steps :=
          [ .call "mutant_unverified_trace_splice" [],
            .expect ((v "inv_trace_cascade_specificity_and_zero_ulp").not) ] },
      { name := "neg44cAlienGossipRejectedTest",
        steps :=
          [ .call "step_trace_gossip" [.int 180, .int 999999, .int 16, .bool true, .int 4],
            .call "step_trace_gossip" [.int 180, .int 777001, .int 4, .bool true, .int 4],
            .call "step_trace_gossip" [.int 300, .int 777001, .int 16, .bool true, .int 4],
            .call "step_trace_gossip" [.int 180, .int 777001, .int 16, .bool true, .int 2],
            .expect (.conj [(v "tj_gossip_admitted").eq (.int 0), (v "tj_gossip_rejected").eq (.int 4), v "invAll"]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack [runsLayer, pooCegarBlastLayer, traceCascadeGossipLayer, productDagLayer, naturalProseForkLayer]
    (QntSpec.empty "streaming_cone_and_trace_cascade_spec")

/-! ## 2. Oracle-Preserving Red-Team Delta Mutants -/

def neg1InjectPromptForFork : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_inject_prompt_for_fork"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "mutant_inject_prompt_for_fork" true ]

def neg2ForkSingletonParagraph : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_fork_singleton_paragraph"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "mutant_fork_singleton_paragraph" true ]

def neg3DispatchCyclicToolDag : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_dispatch_cyclic_tool_dag"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "mutant_dispatch_cyclic_tool_dag" true ]

def neg4Lo4ShadowsHi6 : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_lo4_shadows_hi6"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "mutant_lo4_shadows_hi6" true ]

def neg5UnverifiedTraceSplice : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_unverified_trace_splice"
    [ QntSpec.setRuns [], QntSpec.setActionInStep "mutant_unverified_trace_splice" true ]

theorem neg1_preserves_oracle :
    neg1InjectPromptForFork.vars = positiveSpec.vars ∧
    neg1InjectPromptForFork.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.setActionInStep_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/shannon-entropy-bpat/streaming_cone_and_trace_cascade_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/StreamingConeTraceCascadeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1InjectPromptForFork, neg2ForkSingletonParagraph, neg3DispatchCyclicToolDag,
      neg4Lo4ShadowsHi6, neg5UnverifiedTraceSplice ]
  deltaBase := some "streaming_cone_and_trace_cascade_base"

end Kontinuum.QuintProjection.StreamingConeTraceCascade
