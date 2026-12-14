import LeanPoo.Quint.Emit
import LeanPoo.Quint.Runner
import QuintProjection.UnifiedAtomicIcsSpec
import QuintProjection.GlobalSpinlockFreeLeaseSpec
import QuintProjection.ZeroWindLeaseHttpTiersSpec
import QuintProjection.IcsLiteratureCounterattackSpec
import QuintProjection.IcsAdversarialFalsificationsSpec
import QuintProjection.IcsStructuralKvPyramidalSpec
import QuintProjection.IcsCausalBranchingMvccSpec
import QuintProjection.IcsScaleFreeOrgGqlJumpSpec
import QuintProjection.IcsOrgContractEmmuKvLayerSpec
import QuintProjection.IcsSiliconEmmuKvSlabSpec
import QuintProjection.AspMarlinTurnOverlaySpec
import QuintProjection.CstR0GrammarCatalogSpec
import QuintProjection.PrunerCegarMoeLookaheadSpec
import QuintProjection.BankedGdnPoolSafeQuotientSpec
import QuintProjection.DflashBlockDiffusionTreeSpec
import QuintProjection.EntropyGateLazyTapeSpec
import QuintProjection.LiveForkReuseQuotientTraceSpec
import QuintProjection.MimoBankedGdnQueueSpec
import QuintProjection.Q4GpuMmaSplitKDualProjSpec
import QuintProjection.SchemaMconeMoeCausalSpec
import QuintProjection.StreamingConeTraceCascadeSpec
import QuintProjection.BitemporalCausalIrSpec
import QuintProjection.ThoughtGraphAstBase
import QuintProjection.ThoughtGraphAstAdversarialSpec

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Single-Source-of-Truth `LeanPoo.Quint` Lazy Artifact & Verification Driver for
Kontinuum:
- `--list [--only <substr>]`: list managed `.qnt` specs without forcing thunks.
- `--emit [rootDir] [--only <substr>]`: mtime-preserving deterministic emission.
- `--check [rootDir] [--only <substr>]`: zero-byte drift verification.
- `--print <relPath|moduleName>`: print one rendered `.qnt` artifact.
- `--verify [--fast | --test | --sim | --tlc | --apalache | --mutants | --all]
  [--only <substr>] [--workers N] [--root <dir>] [--cache-dir <dir>]`:
  parallel, content-addressed cached verification via `LeanPoo.Quint.Runner`.
-/

namespace Kontinuum.QuintProjection

open LeanPoo.Quint

private def mkTarget (relPath moduleName : String) (art : Unit → QntArtifact)
    (maxSteps : Nat := 10) (supportsTlc : Bool := false) : LazyVerifyTarget where
  relPath := relPath
  moduleName := moduleName
  maxSteps := maxSteps
  supportsTlc := supportsTlc
  artifact := Thunk.mk art

def allTargets : List LazyVerifyTarget :=
  [ mkTarget
      "dev/proofs/quint/inference-context-system/ics_unified_atomic_stores_negative_mutants.qnt"
      "ics_unified_atomic_stores_positive"
      (fun _ => UnifiedAtomicIcs.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/global_spinlock_free_lease_seqlock_negative_mutants.qnt"
      "global_spinlock_free_lease_seqlock_positive"
      (fun _ => GlobalSpinlockFreeLease.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/zero-wind-lease-http-tiers/zero_wind_lease_http_tiers.qnt"
      "zero_wind_lease_http_tiers"
      (fun _ => ZeroWindLeaseHttpTiers.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/inference-context-system/ics_literature_counterattack_spec.qnt"
      "ics_literature_counterattack_spec"
      (fun _ => IcsLiteratureCounterattack.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/inference-context-system/ics_adversarial_falsifications_spec.qnt"
      "ics_adversarial_falsifications_spec"
      (fun _ => IcsAdversarialFalsifications.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/inference-context-system/ics_structural_kv_hit_and_pyramidal_residency.qnt"
      "ics_structural_kv_hit_and_pyramidal_residency"
      (fun _ => IcsStructuralKvPyramidal.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/inference-context-system/ics_causal_branching_mvcc_and_parser_spec.qnt"
      "ics_causal_branching_mvcc_and_parser_spec"
      (fun _ => IcsCausalBranchingMvcc.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/inference-context-system/ics_scale_free_org_gql_jump_spec.qnt"
      "ics_scale_free_org_gql_jump_spec"
      (fun _ => IcsScaleFreeOrgGqlJump.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/inference-context-system/ics_org_contract_emmu_kv_layer_spec.qnt"
      "ics_org_contract_emmu_kv_layer_spec"
      (fun _ => IcsOrgContractEmmuKvLayer.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/inference-context-system/ics_silicon_emmu_kv_slab_spec.qnt"
      "ics_silicon_emmu_kv_slab_spec"
      (fun _ => IcsSiliconEmmuKvSlab.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/post-bandwidth-prose-moe/asp_marlin_turn_overlay_spec.qnt"
      "asp_marlin_turn_overlay_spec"
      (fun _ => AspMarlinTurnOverlay.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/post-bandwidth-prose-moe/cst_r0_and_grammar_catalog_spec.qnt"
      "cst_r0_and_grammar_catalog_spec"
      (fun _ => CstR0GrammarCatalog.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/post-bandwidth-prose-moe/pruner_cegar_moe_lookahead_spec.qnt"
      "pruner_cegar_moe_lookahead_spec"
      (fun _ => PrunerCegarMoeLookahead.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt"
      "banked_gdn_pool_and_safe_quotient_spec"
      (fun _ => BankedGdnPoolSafeQuotient.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/dflash_block_diffusion_and_tree_spec.qnt"
      "dflash_block_diffusion_and_tree_spec"
      (fun _ => DflashBlockDiffusionTree.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/entropy_gate_and_lazy_tape_spec.qnt"
      "entropy_gate_and_lazy_tape_spec"
      (fun _ => EntropyGateLazyTape.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/live_fork_reuse_and_quotient_trace_spec.qnt"
      "live_fork_reuse_and_quotient_trace_spec"
      (fun _ => LiveForkReuseQuotientTrace.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/mimo_banked_gdn_and_queue_spec.qnt"
      "mimo_banked_gdn_and_queue_spec"
      (fun _ => MimoBankedGdnQueue.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/q4gpu_mma_splitk_and_dual_proj_spec.qnt"
      "q4gpu_mma_splitk_and_dual_proj_spec"
      (fun _ => Q4GpuMmaSplitKDualProj.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/schema_mcone_and_moe_causal_spec.qnt"
      "schema_mcone_and_moe_causal_spec"
      (fun _ => SchemaMconeMoeCausal.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/streaming_cone_and_trace_cascade_spec.qnt"
      "streaming_cone_and_trace_cascade_spec"
      (fun _ => StreamingConeTraceCascade.artifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_algebra.qnt"
      "bitemporal_causal_ir_algebra"
      (fun _ => BitemporalCausalIr.algebraArtifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_spec.qnt"
      "bitemporal_causal_ir_spec"
      (fun _ => BitemporalCausalIr.specArtifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_tests.qnt"
      "bitemporal_causal_ir_tests"
      (fun _ => BitemporalCausalIr.testsArtifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_constants.qnt"
      "thought_graph_ast_constants"
      (fun _ => ThoughtGraphAst.constantsArtifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_ascent_cegar.qnt"
      "thought_graph_ast_ascent_cegar"
      (fun _ => ThoughtGraphAst.mainArtifact)
      (supportsTlc := false),
    mkTarget
      "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_ascent_cegar_adversarial.qnt"
      "thought_graph_ast_ascent_cegar_adversarial"
      (fun _ => ThoughtGraphAstAdversarial.artifact)
      (supportsTlc := false) ]

def allLazyArtifacts : List LazyQntArtifact :=
  allTargets.map fun t =>
    { relPath := t.relPath
      moduleName := t.moduleName
      artifact := t.artifact }

end Kontinuum.QuintProjection

def main (args : List String) : IO UInt32 :=
  match args with
  | "--verify" :: rest =>
      LeanPoo.Quint.runVerifyCli Kontinuum.QuintProjection.allTargets rest
  | _ =>
      LeanPoo.Quint.runLazyCli Kontinuum.QuintProjection.allLazyArtifacts args
