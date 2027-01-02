import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Pillar B:
Clean-File Read-Only In-RAM Strided Recovery, Zero-Staging-Bloat Clamping,
and `B=1` Dense Kernel Fusion & Warp-SIMD Argmax (`PB-1..PB-2`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.PhysicalRooflineAndInRamCleanMmap

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

def cleanMmapInRamRecoveryMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "pbStage", ty := .int, init := .int 0 },
          { name := "overRamFileAdmitted", ty := .int, init := .int 0 },
          { name := "pressureOrSwapBypass", ty := .int, init := .int 0 },
          { name := "inRamStagingBloat", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepClassifyCleanMmapInRam",
            params := [],
            guards := [ QntExpr.eq (v "pbStage") (.int 0) ],
            updates :=
              [ ("pbStage", .int 1),
                ("overRamFileAdmitted", .int 0),
                ("pressureOrSwapBypass", .int 0) ] },
          { name := "stepClampInRamStagingToMin",
            params := [],
            guards := [ QntExpr.eq (v "pbStage") (.int 1) ],
            updates :=
              [ ("pbStage", .int 2),
                ("inRamStagingBloat", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroOverRamFileAdmitted",
            expr := QntExpr.eq (v "overRamFileAdmitted") (.int 0) },
          { name := "invZeroPressureOrSwapBypass",
            expr := QntExpr.eq (v "pressureOrSwapBypass") (.int 0) },
          { name := "invZeroInRamStagingBloat",
            expr := QntExpr.eq (v "inRamStagingBloat") (.int 0) } ] ]

def denseB1FusionAndWarpArgmaxMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "fuseStage", ty := .int, init := .int 0 },
          { name := "rmsnormKOverflow", ty := .int, init := .int 0 },
          { name := "liveXnormClobber", ty := .int, init := .int 0 },
          { name := "warpArgmaxTieDrift", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepFuseB1RmsNormGluAndQkv",
            params := [],
            guards := [ QntExpr.eq (v "fuseStage") (.int 0) ],
            updates :=
              [ ("fuseStage", .int 1),
                ("rmsnormKOverflow", .int 0),
                ("liveXnormClobber", .int 0) ] },
          { name := "stepRunWarpSimdLmHeadArgmax",
            params := [],
            guards := [ QntExpr.eq (v "fuseStage") (.int 1) ],
            updates :=
              [ ("fuseStage", .int 2),
                ("warpArgmaxTieDrift", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroRmsNormKOverflow",
            expr := QntExpr.eq (v "rmsnormKOverflow") (.int 0) },
          { name := "invZeroLiveXnormClobber",
            expr := QntExpr.eq (v "liveXnormClobber") (.int 0) },
          { name := "invZeroWarpArgmaxTieDrift",
            expr := QntExpr.eq (v "warpArgmaxTieDrift") (.int 0) } ] ]

def positiveRuns : List QntRun :=
  [ { name := "runPhysicalRooflineAndInRamCleanMmapLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepClassifyCleanMmapInRam" [],
          .call "stepClampInRamStagingToMin" [],
          .call "stepFuseB1RmsNormGluAndQkv" [],
          .call "stepRunWarpSimdLmHeadArgmax" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ cleanMmapInRamRecoveryMixin,
      denseB1FusionAndWarpArgmaxMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "physical_roofline_and_inram_clean_mmap_positive")

def mut1OverRamFileAdmitted : QntSpec :=
  mkOracleMutant positiveSpec "neg_overram_file_admitted"
    (QntSpec.replaceActionUpdate "stepClassifyCleanMmapInRam"
      "overRamFileAdmitted" (.int 1))

def mut2PressureOrSwapBypass : QntSpec :=
  mkOracleMutant positiveSpec "neg_pressure_or_swap_bypass"
    (QntSpec.replaceActionUpdate "stepClassifyCleanMmapInRam"
      "pressureOrSwapBypass" (.int 1))

def mut3InRamStagingBloat : QntSpec :=
  mkOracleMutant positiveSpec "neg_inram_staging_bloat"
    (QntSpec.replaceActionUpdate "stepClampInRamStagingToMin"
      "inRamStagingBloat" (.int 1))

def mut4RmsNormKOverflow : QntSpec :=
  mkOracleMutant positiveSpec "neg_rmsnorm_k_overflow"
    (QntSpec.replaceActionUpdate "stepFuseB1RmsNormGluAndQkv"
      "rmsnormKOverflow" (.int 1))

def mut5LiveXnormClobber : QntSpec :=
  mkOracleMutant positiveSpec "neg_live_xnorm_clobber"
    (QntSpec.replaceActionUpdate "stepFuseB1RmsNormGluAndQkv"
      "liveXnormClobber" (.int 1))

def mut6WarpArgmaxTieDrift : QntSpec :=
  mkOracleMutant positiveSpec "neg_warp_argmax_tie_drift"
    (QntSpec.replaceActionUpdate "stepRunWarpSimdLmHeadArgmax"
      "warpArgmaxTieDrift" (.int 1))

theorem mut1OverRamFileAdmitted_preserves_oracle :
    mut1OverRamFileAdmitted.vars = positiveSpec.vars ∧
    mut1OverRamFileAdmitted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2PressureOrSwapBypass_preserves_oracle :
    mut2PressureOrSwapBypass.vars = positiveSpec.vars ∧
    mut2PressureOrSwapBypass.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3InRamStagingBloat_preserves_oracle :
    mut3InRamStagingBloat.vars = positiveSpec.vars ∧
    mut3InRamStagingBloat.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4RmsNormKOverflow_preserves_oracle :
    mut4RmsNormKOverflow.vars = positiveSpec.vars ∧
    mut4RmsNormKOverflow.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5LiveXnormClobber_preserves_oracle :
    mut5LiveXnormClobber.vars = positiveSpec.vars ∧
    mut5LiveXnormClobber.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6WarpArgmaxTieDrift_preserves_oracle :
    mut6WarpArgmaxTieDrift.vars = positiveSpec.vars ∧
    mut6WarpArgmaxTieDrift.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/physical_roofline_and_inram_clean_mmap_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PhysicalRooflineAndInRamCleanMmapSpec.lean`.\n" ++
    "// POO-unified Pillar B Clean-Mmap In-RAM Recovery + B=1 Fusion & Warp Argmax + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1OverRamFileAdmitted,
      mut2PressureOrSwapBypass,
      mut3InRamStagingBloat,
      mut4RmsNormKOverflow,
      mut5LiveXnormClobber,
      mut6WarpArgmaxTieDrift ]

end Kontinuum.QuintProjection.PhysicalRooflineAndInRamCleanMmap
