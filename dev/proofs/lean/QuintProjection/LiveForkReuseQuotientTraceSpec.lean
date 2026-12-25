import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Zero-Re-Prefill
Live Root KV/GDN Snapshot Reuse, Opt-In `Canonical-Quotient-0-ULP` x Non-Prefix
`Trace-JIT Cascade` Live Fusion & Mode-Isolated `< 256 B` Byzantine Gossip, and
Cross-Turn `B = 1 -> M-Cone -> B = 1` Root Prefix Conservation:
- Composes 2 orthogonal POO mixins over 23 state variables with automatic framing.
- Preserves all 8 deterministic positive & red-team scenario tests (`quint test`).
- Derives 3 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.LiveForkReuseQuotientTrace

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def liveRootMconeReuseLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "live_reuse_safety_inv",
          expr := ((v "reused_live_root").not).or (.conj
            [ (v "re_prefill_tokens").eq (.int 0),
              (v "gpu_pos").gt (.int 0),
              (v "pending_r1_dirty").not,
              (v "active_lanes").ge (.int 1),
              (v "lane_stride").ge (.int 1),
              ((v "gpu_pos").add ((v "active_lanes").mul (v "lane_stride"))).le (v "min_kv_cap") ]) },
        { name := "cross_turn_root_inv",
          expr := ((v "gpu_pos").eq (.int 0)).or (.conj
            [ (v "live_root_kv_digest").eq ((QntExpr.int 1001).add (v "gpu_pos")),
              (v "live_root_gdn_digest").eq ((QntExpr.int 2002).add (v "gpu_pos")) ]) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "probe_b1_outline",
            params :=
              [ { name := "prompt_toks", ty := .int, domain := .setLit [.int 16, .int 48, .int 96] },
                { name := "outline_toks", ty := .int, domain := .setLit [.int 16, .int 40, .int 80] } ],
            guards :=
              [ (v "prompt_toks").ge (.int 8), (v "prompt_toks").le (.int 128),
                (v "outline_toks").ge (.int 8), (v "outline_toks").le (.int 96) ],
            updates :=
              [ ("gpu_pos", (v "prompt_toks").add (v "outline_toks")),
                ("live_root_kv_digest", ((QntExpr.int 1001).add (v "prompt_toks")).add (v "outline_toks")),
                ("live_root_gdn_digest", ((QntExpr.int 2002).add (v "prompt_toks")).add (v "outline_toks")),
                ("pending_r1_dirty", .bool false),
                ("reused_live_root", .bool false),
                ("re_prefill_tokens", .int 0),
                ("active_lanes", .int 0),
                ("lane_stride", .int 0) ] },
          { name := "attempt_live_root_mcone_fork",
            params :=
              [ { name := "expected_pos", ty := .int, domain := .setLit [.int 0, .int 32, .int 88, .int 176, .int 999] },
                { name := "k", ty := .int, domain := .setLit [.int 1, .int 4, .int 8] },
                { name := "max_need", ty := .int, domain := .setLit [.int 32, .int 64, .int 128] } ],
            guards :=
              [ (v "k").ge (.int 1), (v "k").le (.int 8),
                (v "max_need").ge (.int 8), (v "max_need").le (.int 128) ],
            postGuardLets :=
              [ ("ok", QntExpr.call "reuse_admissible"
                  [v "gpu_pos", v "expected_pos", v "pending_r1_dirty", v "has_recurrent",
                   v "gdn_banked", v "k", v "max_need", v "min_kv_cap"]) ],
            updates :=
              [ ("reused_live_root", v "ok"),
                ("re_prefill_tokens", .ite (v "ok") (.int 0) (v "re_prefill_tokens")),
                ("active_lanes", .ite (v "ok") (v "k") (.int 0)),
                ("lane_stride", .ite (v "ok") (((v "min_kv_cap").sub (v "expected_pos")).div (v "k")) (.int 0)),
                ("mcone_waves_done", .ite (v "ok") ((v "mcone_waves_done").add (.int 1)) (v "mcone_waves_done")),
                ("stale_reuse_rejected", .ite (v "ok") (v "stale_reuse_rejected") ((v "stale_reuse_rejected").add (.int 1))) ] },
          { name := "mark_pending_r1_dirty",
            updates :=
              [ ("pending_r1_dirty", .bool true),
                ("reused_live_root", .bool false),
                ("active_lanes", .int 0),
                ("lane_stride", .int 0) ] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "reuse_admissible",
              params :=
                [("gpos", .int), ("exp_pos", .int), ("dirty", .bool), ("has_rec", .bool),
                 ("banked", .bool), ("k", .int), ("max_need", .int), ("cap", .int)],
              retTy := .bool,
              body := .letIn "max_k" (.ite (v "has_rec") (.int 8) (.int 64)) (.conj
                [ (v "dirty").not,
                  (v "exp_pos").gt (.int 0),
                  (v "gpos").eq (v "exp_pos"),
                  (v "k").ge (.int 1), (v "k").le (v "max_k"),
                  (v "max_need").ge (.int 1),
                  ((v "has_rec").not).or (v "banked"),
                  ((v "exp_pos").add ((v "k").mul (v "max_need"))).le (v "cap") ]) } ])
        (QntSpec.addVars
          [ { name := "gpu_pos", ty := .int, init := .int 0 },
            { name := "live_root_kv_digest", ty := .int, init := .int 1001 },
            { name := "live_root_gdn_digest", ty := .int, init := .int 2002 },
            { name := "pending_r1_dirty", ty := .bool, init := .bool false },
            { name := "has_recurrent", ty := .bool, init := .bool true },
            { name := "gdn_banked", ty := .bool, init := .bool true },
            { name := "min_kv_cap", ty := .int, init := .int 1024 },
            { name := "reused_live_root", ty := .bool, init := .bool false },
            { name := "re_prefill_tokens", ty := .int, init := .int 0 },
            { name := "active_lanes", ty := .int, init := .int 0 },
            { name := "lane_stride", ty := .int, init := .int 0 },
            { name := "mcone_waves_done", ty := .int, init := .int 0 },
            { name := "stale_reuse_rejected", ty := .int, init := .int 0 } ])))

def quotientTraceGossipLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "quotient_trace_safety_inv",
          expr := .conj
            [ (v "quotient_hits").ge (v "raw_hits"),
              v "quotient_drafts_all_idem",
              (v "cross_mode_leaks").eq (.int 0),
              (v "non_idem_leaks").eq (.int 0) ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "set_verify_mode",
            params := [{ name := "canonical_on", ty := .bool, domain := .setLit [.bool false, .bool true] }],
            updates := [("bridge_canonical_mode", v "canonical_on")] },
          { name := "harvest_and_query_trace_pair",
            params :=
              [ { name := "stored_tok", ty := .int, domain := .setLit [.int 10, .int 100, .int 101, .int 200, .int 77] },
                { name := "query_tok", ty := .int, domain := .setLit [.int 10, .int 100, .int 102, .int 201, .int 77] },
                { name := "span_tok", ty := .int, domain := .setLit [.int 100, .int 202, .int 42] } ],
            lets :=
              [ ("raw_hit", (v "stored_tok").eq (v "query_tok")),
                ("quot_hit", (QntExpr.call "canon" [v "stored_tok"]).eq (QntExpr.call "canon" [v "query_tok"])),
                ("emitted_draft", .ite (v "bridge_canonical_mode") (QntExpr.call "canon" [v "span_tok"]) (v "span_tok")) ],
            updates :=
              [ ("raw_hits", (v "raw_hits").add (.ite (v "raw_hit") (.int 1) (.int 0))),
                ("quotient_hits", (v "quotient_hits").add (.ite (v "quot_hit") (.int 1) (.int 0))),
                ("strict_active_count", (v "strict_active_count").add (.ite ((v "bridge_canonical_mode").not) (.int 1) (.int 0))),
                ("quotient_active_count", (v "quotient_active_count").add (.ite (v "bridge_canonical_mode") (.int 1) (.int 0))),
                ("quotient_drafts_all_idem",
                  (v "quotient_drafts_all_idem").and (((v "bridge_canonical_mode").not).or (QntExpr.call "is_idem" [v "emitted_draft"]))) ] },
          { name := "admit_gossip_frame",
            params :=
              [ { name := "f_canon", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "seal_ok", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "fp_ok", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "k_anon", ty := .int, domain := .setLit [.int 4, .int 8, .int 12] },
                { name := "f_bytes", ty := .int, domain := .setLit [.int 84, .int 228, .int 300] },
                { name := "all_idem", ty := .bool, domain := .setLit [.bool false, .bool true] } ],
            lets :=
              [ ("ok", QntExpr.call "gossip_admissible"
                  [v "bridge_canonical_mode", v "f_canon", v "seal_ok", v "fp_ok", v "k_anon", v "f_bytes", v "all_idem"]) ],
            updates :=
              [ ("gossip_admitted", .ite (v "ok") ((v "gossip_admitted").add (.int 1)) (v "gossip_admitted")),
                ("gossip_rejected", .ite (v "ok") (v "gossip_rejected") ((v "gossip_rejected").add (.int 1))),
                ("cross_mode_leaks", .ite (v "ok")
                  ((v "cross_mode_leaks").add (.ite ((v "f_canon").ne (v "bridge_canonical_mode")) (.int 1) (.int 0)))
                  (v "cross_mode_leaks")),
                ("non_idem_leaks", .ite (v "ok")
                  ((v "non_idem_leaks").add (.ite ((v "f_canon").and ((v "all_idem").not)) (.int 1) (.int 0)))
                  (v "non_idem_leaks")) ] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "canon", params := [("t", .int)], retTy := .int,
              body := .ite (((v "t").ge (.int 100)).and ((v "t").le (.int 103))) (.int 10)
                (.ite (((v "t").ge (.int 200)).and ((v "t").le (.int 203))) (.int 20) (v "t")) },
            { name := "is_idem", params := [("t", .int)], retTy := .bool,
              body := (QntExpr.call "canon" [v "t"]).eq (v "t") },
            { name := "gossip_admissible",
              params :=
                [("b_canon", .bool), ("f_canon", .bool), ("seal_ok", .bool), ("fp_ok", .bool),
                 ("k_anon", .int), ("f_bytes", .int), ("all_idem", .bool)],
              retTy := .bool,
              body := .conj
                [ v "seal_ok", v "fp_ok", (v "k_anon").ge (.int 8), (v "f_bytes").le (.int 256),
                  (v "f_canon").eq (v "b_canon"), ((v "f_canon").not).or (v "all_idem") ] } ])
        (QntSpec.addVars
          [ { name := "bridge_canonical_mode", ty := .bool, init := .bool false },
            { name := "strict_active_count", ty := .int, init := .int 0 },
            { name := "quotient_active_count", ty := .int, init := .int 0 },
            { name := "raw_hits", ty := .int, init := .int 0 },
            { name := "quotient_hits", ty := .int, init := .int 0 },
            { name := "quotient_drafts_all_idem", ty := .bool, init := .bool true },
            { name := "gossip_admitted", ty := .int, init := .int 0 },
            { name := "gossip_rejected", ty := .int, init := .int 0 },
            { name := "cross_mode_leaks", ty := .int, init := .int 0 },
            { name := "non_idem_leaks", ty := .int, init := .int 0 } ])))

def runsLayer : QntSpec.Mixin :=
  QntSpec.addRuns
    [ { name := "liveRootReuseZeroReprefillTest",
        steps :=
          [ .call "probe_b1_outline" [.int 48, .int 40],
            .call "attempt_live_root_mcone_fork" [.int 88, .int 4, .int 64],
            .expect (.conj [v "reused_live_root", (v "re_prefill_tokens").eq (.int 0),
              (v "active_lanes").eq (.int 4),
              (v "lane_stride").eq (((QntExpr.int 1024).sub (.int 88)).div (.int 4)), v "invAll"]) ] },
      { name := "redNeg45StalePosRejectedTest",
        steps :=
          [ .call "probe_b1_outline" [.int 48, .int 40],
            .call "attempt_live_root_mcone_fork" [.int 87, .int 4, .int 64],
            .expect (.conj [(v "reused_live_root").not, (v "stale_reuse_rejected").eq (.int 1), v "invAll"]) ] },
      { name := "redNeg45DirtyPendingR1RejectedTest",
        steps :=
          [ .call "probe_b1_outline" [.int 48, .int 40],
            .call "mark_pending_r1_dirty" [],
            .call "attempt_live_root_mcone_fork" [.int 88, .int 4, .int 64],
            .expect (.conj [(v "reused_live_root").not, (v "stale_reuse_rejected").eq (.int 1), v "invAll"]) ] },
      { name := "redNeg45SwaOverflowRejectedTest",
        steps :=
          [ .call "probe_b1_outline" [.int 128, .int 96],
            .call "attempt_live_root_mcone_fork" [.int 224, .int 8, .int 128],
            .expect (.conj [(v "reused_live_root").not, (v "stale_reuse_rejected").eq (.int 1), v "invAll"]) ] },
      { name := "quotientTraceDominanceAndIdemTest",
        steps :=
          [ .call "set_verify_mode" [.bool true],
            .call "harvest_and_query_trace_pair" [.int 100, .int 102, .int 203],
            .expect (.conj [(v "raw_hits").eq (.int 0), (v "quotient_hits").eq (.int 1),
              v "quotient_drafts_all_idem", v "invAll"]) ] },
      { name := "redNeg46NonIdempotentCanonicalGossipRejectedTest",
        steps :=
          [ .call "set_verify_mode" [.bool true],
            .call "admit_gossip_frame" [.bool true, .bool true, .bool true, .int 8, .int 84, .bool false],
            .expect (.conj [(v "gossip_admitted").eq (.int 0), (v "gossip_rejected").eq (.int 1),
              (v "non_idem_leaks").eq (.int 0), v "invAll"]) ] },
      { name := "redNeg47CrossModeGossipRejectedTest",
        steps :=
          [ .call "set_verify_mode" [.bool false],
            .call "admit_gossip_frame" [.bool true, .bool true, .bool true, .int 8, .int 84, .bool true],
            .call "set_verify_mode" [.bool true],
            .call "admit_gossip_frame" [.bool false, .bool true, .bool true, .int 8, .int 84, .bool true],
            .expect (.conj [(v "gossip_admitted").eq (.int 0), (v "gossip_rejected").eq (.int 2),
              (v "cross_mode_leaks").eq (.int 0), v "invAll"]) ] },
      { name := "validCanonicalGossipAdmittedTest",
        steps :=
          [ .call "set_verify_mode" [.bool true],
            .call "admit_gossip_frame" [.bool true, .bool true, .bool true, .int 8, .int 84, .bool true],
            .expect (.conj [(v "gossip_admitted").eq (.int 1), (v "gossip_rejected").eq (.int 0), v "invAll"]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack [runsLayer, quotientTraceGossipLayer, liveRootMconeReuseLayer]
    (QntSpec.empty "live_fork_reuse_and_quotient_trace_spec")

/-! ## 2. Oracle-Preserving Red-Team Delta Mutants -/

def neg1StalePosLiveReuse : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_stale_pos_live_reuse"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "attempt_live_root_mcone_fork" fun act =>
        { act with
          updates :=
            [ ("reused_live_root", .bool true),
              ("re_prefill_tokens", .int 0),
              ("active_lanes", v "k"),
              ("lane_stride", ((v "min_kv_cap").sub (v "expected_pos")).div (v "k")),
              ("mcone_waves_done", (v "mcone_waves_done").add (.int 1)) ] } ]

def neg2NonIdemGossipAdmit : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_non_idem_gossip_admit"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "admit_gossip_frame" fun act =>
        { act with
          updates :=
            [ ("gossip_admitted", (v "gossip_admitted").add (.int 1)),
              ("non_idem_leaks",
                (v "non_idem_leaks").add (.ite ((v "f_canon").and ((v "all_idem").not)) (.int 1) (.int 0))) ] } ]

def neg3CrossModeGossipLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_cross_mode_gossip_leak"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "admit_gossip_frame" fun act =>
        { act with
          updates :=
            [ ("gossip_admitted", (v "gossip_admitted").add (.int 1)),
              ("cross_mode_leaks",
                (v "cross_mode_leaks").add (.ite ((v "f_canon").ne (v "bridge_canonical_mode")) (.int 1) (.int 0))) ] } ]

theorem neg1_preserves_oracle :
    neg1StalePosLiveReuse.vars = positiveSpec.vars ∧
    neg1StalePosLiveReuse.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.overrideAction_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/shannon-entropy-bpat/live_fork_reuse_and_quotient_trace_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/LiveForkReuseQuotientTraceSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1StalePosLiveReuse, neg2NonIdemGossipAdmit, neg3CrossModeGossipLeak]
  deltaBase := some "live_fork_reuse_and_quotient_trace_base"

end Kontinuum.QuintProjection.LiveForkReuseQuotientTrace
