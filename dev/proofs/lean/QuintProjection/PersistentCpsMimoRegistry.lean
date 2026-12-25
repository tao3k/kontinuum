import QuintProjection.RegistryBase
import QuintProjection.GlobalSpinlockFreeLeaseSpec
import QuintProjection.PrewarmEgraphAutoLockSpec
import QuintProjection.Fp16GgufSuper32Spec
import QuintProjection.PersistentMegakernelLoweringSpec
import QuintProjection.ActuatorUnifiedPlaneSpec
import QuintProjection.PersistentCpsMimoBase
import QuintProjection.PersistentCpsMimoAdversarialSpec
import QuintProjection.ZeroRawBoxAtomicMopSpec
import QuintProjection.A1A5CrucibleDagRaiiSpec
import QuintProjection.PersistentCpsMimoP0ClosureSpec
import QuintProjection.PersistentCpsMimoP1ClosureSpec
import QuintProjection.DecisionHeadDiMopSpec

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` family registry for `persistent-cps-mimo-trace-jit/` (17 managed
specs: all 11 core/adversarial/helper suites + 6 negative-mutant closure suites).
-/

namespace Kontinuum.QuintProjection.PersistentCpsMimoRegistry

open LeanPoo.Quint

def targets : List LazyVerifyTarget :=
  [ mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/global_spinlock_free_lease_seqlock_negative_mutants.qnt"
      "global_spinlock_free_lease_seqlock_positive"
      (fun _ => GlobalSpinlockFreeLease.artifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock.qnt"
      "prewarm_egraph_autolock"
      (fun _ => PrewarmEgraphAutoLock.mainArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/prewarm_egraph_autolock_adversarial.qnt"
      "prewarm_egraph_autolock_adversarial"
      (fun _ => PrewarmEgraphAutoLock.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/fp16_gguf_super32.qnt"
      "fp16_gguf_super32"
      (fun _ => Fp16GgufSuper32.mainArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/fp16_gguf_super32_adversarial.qnt"
      "fp16_gguf_super32_adversarial"
      (fun _ => Fp16GgufSuper32.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_megakernel_lowering.qnt"
      "persistent_megakernel_lowering"
      (fun _ => PersistentMegakernelLowering.mainArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_megakernel_lowering_adversarial.qnt"
      "persistent_megakernel_lowering_adversarial"
      (fun _ => PersistentMegakernelLowering.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/actuator_unified_plane.qnt"
      "actuator_unified_plane"
      (fun _ => ActuatorUnifiedPlane.mainArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/actuator_unified_plane_adversarial.qnt"
      "actuator_unified_plane_adversarial"
      (fun _ => ActuatorUnifiedPlane.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_helpers.qnt"
      "persistent_cps_mimo_helpers"
      (fun _ => PersistentCpsMimo.helpersArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt"
      "persistent_cps_mimo_trace_jit"
      (fun _ => PersistentCpsMimo.mainArtifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit_adversarial.qnt"
      "persistent_cps_mimo_trace_jit_adversarial"
      (fun _ => PersistentCpsMimoAdversarial.artifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/zero_raw_box_and_atomic_mop_negative_mutants.qnt"
      "zero_raw_box_positive"
      (fun _ => ZeroRawBoxAtomicMop.artifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/a1_a5_crucible_dag_raii_decode_mount_negative_mutants.qnt"
      "a1_a5_positive"
      (fun _ => A1A5CrucibleDagRaii.artifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit_p0_closure_negative_mutants.qnt"
      "p0_closure_positive"
      (fun _ => PersistentCpsMimoP0Closure.artifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit_p1_closure_negative_mutants.qnt"
      "p1_closure_positive"
      (fun _ => PersistentCpsMimoP1Closure.artifact),
    mkTarget
      "dev/proofs/quint/persistent-cps-mimo-trace-jit/decision_head_closure_and_di_mop_negative_mutants.qnt"
      "decision_head_di_mop_positive"
      (fun _ => DecisionHeadDiMop.artifact) ]

end Kontinuum.QuintProjection.PersistentCpsMimoRegistry
