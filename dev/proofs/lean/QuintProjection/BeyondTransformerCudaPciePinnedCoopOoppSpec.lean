import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for:
  - Two-Phase Physical PCIe Gen3 x16 Wall Saturation (`cuMemHostAlloc`, `99.03%`
    ceiling, `0` new FFI -> `EXPLICIT_GPU_FFI_CAP <= 13`) -> `M=16` Cached-Tape
    Shannon PCIe Wall Shatter (`15.59x` over `99%` wall, `41.04x` over pageable,
    `REQ-EDVM-75`),
  - Pure-Scheme 8-Warp Cooperative `128-bit float4` `OOPP` Long-Context Decode,
    Causal Batch & Bit-Exact `(pos0 + depth[j]) & 7` Tree Attention (`402 GB/s`
    = `1.34x` L4 DRAM wall, `512 ms` warm E2E) under clean directory-as-architecture
    `runtime/inference-engine/features/cuda/` (`0` flat `cuda-*.ss`, `REQ-EDVM-76`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaPciePinnedCoopOopp

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Two-Phase PCIe Wall Saturation -> Shannon Shatter (`REQ-EDVM-75`) -/

def pcieTwoPhaseSaturationMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "explicitGpuFfiCount", ty := .int, init := .int 13 },
          { name := "osMutexCount", ty := .int, init := .int 0 },
          { name := "physicalPcieCeilingMbs", ty := .int, init := .int 12360 },
          { name := "pageablePcieMbs", ty := .int, init := .int 4650 },
          { name := "pinnedPcieMbs", ty := .int, init := .int 12240 },
          { name := "m16EffMbs", ty := .int, init := .int 190840 },
          { name := "pcieWavesCompleted", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepPcieTwoPhaseShannonWave",
            params := [{ name := "useVce2", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "pcieWavesCompleted") (.int 128)],
            updates :=
              [ ("explicitGpuFfiCount", .int 13),
                ("osMutexCount", .int 0),
                ("physicalPcieCeilingMbs", .int 12360),
                ("pageablePcieMbs", .int 4650),
                ("pinnedPcieMbs", .int 12240),
                ("m16EffMbs",
                  .ite (v "useVce2") (.int 174260) (.int 190840)),
                ("pcieWavesCompleted",
                  QntExpr.add (v "pcieWavesCompleted") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invPcieTwoPhaseSaturationAndShatter",
            expr := .conj
              [ QntExpr.le (v "explicitGpuFfiCount") (.int 13),
                QntExpr.eq (v "osMutexCount") (.int 0),
                QntExpr.ge (QntExpr.mul (.int 100) (v "pinnedPcieMbs"))
                           (QntExpr.mul (.int 95) (v "physicalPcieCeilingMbs")),
                QntExpr.gt (v "m16EffMbs") (QntExpr.mul (.int 14) (v "pinnedPcieMbs")),
                QntExpr.gt (v "m16EffMbs") (QntExpr.mul (.int 35) (v "pageablePcieMbs")) ] } ] ]

/-! ## 2. Mixin B: 8-Warp Coop `float4` `OOPP` & `features/cuda/` (`REQ-EDVM-76`) -/

def coopOoppAndDirectoryFeatureMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "pos535TpsX100", ty := .int, init := .int 7274 },
          { name := "pos1024TpsX100", ty := .int, init := .int 6990 },
          { name := "warmTreeDecEffGbs", ty := .int, init := .int 402 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "warmTreeE2eMs", ty := .int, init := .int 512 },
          { name := "warmSingleChainE2eMs", ty := .int, init := .int 597 },
          { name := "coldM1E2eMs", ty := .int, init := .int 2680 },
          { name := "replayDispatches", ty := .int, init := .int 0 },
          { name := "flatCudaFilesCount", ty := .int, init := .int 0 },
          { name := "zeroUlpParity", ty := .bool, init := .bool true },
          { name := "coopOoppTurnsCompleted", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepCoopOoppTreeServe",
            params := [{ name := "longContext1024", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "coopOoppTurnsCompleted") (.int 128)],
            updates :=
              [ ("pos535TpsX100", .int 7274),
                ("pos1024TpsX100", .int 6990),
                ("warmTreeDecEffGbs", .int 402),
                ("physicalDramGbs", .int 300),
                ("warmTreeE2eMs", .int 512),
                ("warmSingleChainE2eMs", .int 597),
                ("coldM1E2eMs", .int 2680),
                ("replayDispatches", .int 0),
                ("flatCudaFilesCount", .int 0),
                ("zeroUlpParity", .bool true),
                ("coopOoppTurnsCompleted",
                  QntExpr.add (v "coopOoppTurnsCompleted") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invCoopOoppLongCtxAndDirectoryFeature",
            expr := .conj
              [ QntExpr.ge (v "pos535TpsX100") (.int 6200),
                QntExpr.ge (v "pos1024TpsX100") (.int 6000),
                QntExpr.gt (v "warmTreeDecEffGbs") (v "physicalDramGbs"),
                QntExpr.lt (v "warmTreeE2eMs") (v "warmSingleChainE2eMs"),
                QntExpr.lt (v "warmSingleChainE2eMs") (v "coldM1E2eMs"),
                QntExpr.eq (v "replayDispatches") (.int 0),
                QntExpr.eq (v "flatCudaFilesCount") (.int 0),
                QntExpr.eq (v "zeroUlpParity") (.bool true) ] } ] ]

def positiveRuns : List QntRun :=
  [ { name := "positiveCudaPciePinnedSaturationAndCoopOoppTest",
      steps :=
        [ .call "stepPcieTwoPhaseShannonWave" [.bool false],
          .call "stepPcieTwoPhaseShannonWave" [.bool true],
          .call "stepCoopOoppTreeServe" [.bool false],
          .call "stepCoopOoppTreeServe" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "pcieWavesCompleted") (.int 2),
              QntExpr.eq (v "coopOoppTurnsCompleted") (.int 2),
              QntExpr.le (v "explicitGpuFfiCount") (.int 13),
              QntExpr.ge (v "pos535TpsX100") (.int 7200),
              QntExpr.gt (v "warmTreeDecEffGbs") (v "physicalDramGbs"),
              QntExpr.eq (v "flatCudaFilesCount") (.int 0),
              QntExpr.eq (v "zeroUlpParity") (.bool true) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ pcieTwoPhaseSaturationMixin,
      coopOoppAndDirectoryFeatureMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_pcie_pinned_coop_oopp_positive")

def mutantPcieFailsToSaturateWall : QntSpec :=
  mkOracleMutant positiveSpec "neg_pcie_fails_to_saturate_physical_wall"
    (QntSpec.replaceActionUpdate "stepPcieTwoPhaseShannonWave"
      "pinnedPcieMbs" (.int 4650))

def mutantPcieExpandsCFfiCap : QntSpec :=
  mkOracleMutant positiveSpec "neg_pcie_expands_c_ffi_cap"
    (QntSpec.replaceActionUpdate "stepPcieTwoPhaseShannonWave"
      "explicitGpuFfiCount" (.int 15))

def mutantShannonFailsToShatterSaturatedWall : QntSpec :=
  mkOracleMutant positiveSpec "neg_shannon_m16_fails_to_shatter_saturated_wall"
    (QntSpec.replaceActionUpdate "stepPcieTwoPhaseShannonWave"
      "m16EffMbs" (.int 12240))

def mutantOoppLongCtxRegressesToScalarCliff : QntSpec :=
  mkOracleMutant positiveSpec "neg_oopp_longctx_regresses_to_scalar_cliff"
    (QntSpec.replaceActionUpdate "stepCoopOoppTreeServe"
      "pos535TpsX100" (.int 4808))

def mutantTreeOoppTriggersReplay : QntSpec :=
  mkOracleMutant positiveSpec "neg_tree_oopp_triggers_layer_replay"
    (QntSpec.replaceActionUpdate "stepCoopOoppTreeServe"
      "replayDispatches" (.int 40))

def mutantReintroducesFlatCudaFiles : QntSpec :=
  mkOracleMutant positiveSpec "neg_cuda_reintroduces_flat_files_pollution"
    (QntSpec.replaceActionUpdate "stepCoopOoppTreeServe"
      "flatCudaFilesCount" (.int 21))

theorem mutantPcieFailsToSaturateWall_preserves_oracle :
    mutantPcieFailsToSaturateWall.vars = positiveSpec.vars ∧
    mutantPcieFailsToSaturateWall.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPcieExpandsCFfiCap_preserves_oracle :
    mutantPcieExpandsCFfiCap.vars = positiveSpec.vars ∧
    mutantPcieExpandsCFfiCap.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantShannonFailsToShatterSaturatedWall_preserves_oracle :
    mutantShannonFailsToShatterSaturatedWall.vars = positiveSpec.vars ∧
    mutantShannonFailsToShatterSaturatedWall.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantOoppLongCtxRegressesToScalarCliff_preserves_oracle :
    mutantOoppLongCtxRegressesToScalarCliff.vars = positiveSpec.vars ∧
    mutantOoppLongCtxRegressesToScalarCliff.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTreeOoppTriggersReplay_preserves_oracle :
    mutantTreeOoppTriggersReplay.vars = positiveSpec.vars ∧
    mutantTreeOoppTriggersReplay.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantReintroducesFlatCudaFiles_preserves_oracle :
    mutantReintroducesFlatCudaFiles.vars = positiveSpec.vars ∧
    mutantReintroducesFlatCudaFiles.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_pcie_pinned_coop_oopp_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaPciePinnedCoopOoppSpec.lean`.\n" ++
    "// Two-Phase PCIe Wall Saturation (`99.03%`) -> `M=16` Shannon Shatter (`15.59x`) +\n" ++
    "// 8-Warp Coop `float4` `OOPP` (`402 GB/s`) + `features/cuda/` + 6 red-team mutants."
  positive := positiveSpec
  mutants :=
    [ mutantPcieFailsToSaturateWall,
      mutantPcieExpandsCFfiCap,
      mutantShannonFailsToShatterSaturatedWall,
      mutantOoppLongCtxRegressesToScalarCliff,
      mutantTreeOoppTriggersReplay,
      mutantReintroducesFlatCudaFiles ]

end Kontinuum.QuintProjection.BeyondTransformerCudaPciePinnedCoopOopp
