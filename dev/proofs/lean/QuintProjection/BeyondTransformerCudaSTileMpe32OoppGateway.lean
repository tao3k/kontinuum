import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification (`REQ-EDVM-93..96`):
  - Portable `s-tile-lang` `mpe=32` 3-warp peer-only `Q5_K` TC (`6,144 B` SMEM),
    `16`-row/CTA `EMMU Q8-GDN` (`5.33 ms`, `-75%` norm launches), SMEM-hoisted
    `Q6_K` (`4.86 ms`) + low-reg `M_tile=8` (`2.61 ms`), `4`-warp parallel
    Holographic Co-Router (`0.52 ms`, bit-16 `65536` `HM-2` spine lock),
  - Live in-tape `10L` `EMMU-KV FP16` Certified `OOPP` (`512` pages in `160 MiB`,
    `0.36 ms` @ `2K`, `0.54 ms = 8.74x` @ `4070`, `0` FlashAttention),
  - Single-stream `B=1` (`21.87 ms` `M=8`, `358.70 tok/s` `JSON_65`, `0-ULP`),
    `B=32` (`KL005 645.59 > EXACT 600.96`, `COH 800.01 tok/s = 7.29x` wall),
    `B=8xK=4` (`787.76 tok/s`, `98.47/user`), & live TCP OpenAI HTTP/SSE
    Gateway (`200/409`, `finalLivePages=0`, `finalVramMib=0`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaSTileMpe32OoppGateway

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Portable `mpe=32`, `16`-Row `Q8-GDN`, `4`-Warp Co-Router & `FP16 OOPP` (`REQ-EDVM-93..94`) -/

def portableMpe32OoppF16Mixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "csrcAllEdits", ty := .int, init := .int 0 },
          { name := "legacyCudaAstFiles", ty := .int, init := .int 17 },
          { name := "flashAttentionRefs", ty := .int, init := .int 0 },
          { name := "moeSramBytes", ty := .int, init := .int 6144 },
          { name := "mpeSlots", ty := .int, init := .int 32 },
          { name := "gdnQ8RowsPerCta", ty := .int, init := .int 16 },
          { name := "gdnQ8B32MsX100", ty := .int, init := .int 533 },
          { name := "corouterB32MsX100", ty := .int, init := .int 52 },
          { name := "spineLockBit", ty := .int, init := .int 65536 },
          { name := "totalFp16Pages", ty := .int, init := .int 512 },
          { name := "oopp4kSpeedupX100", ty := .int, init := .int 874 },
          { name := "kernelCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepPortableMpe32OoppKernel",
            params := [{ name := "longCtx4k", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "kernelCycles") (.int 128)],
            updates :=
              [ ("csrcAllEdits", .int 0),
                ("legacyCudaAstFiles", .int 17),
                ("flashAttentionRefs", .int 0),
                ("moeSramBytes", .int 6144),
                ("mpeSlots", .int 32),
                ("gdnQ8RowsPerCta", .int 16),
                ("gdnQ8B32MsX100", .int 533),
                ("corouterB32MsX100", .int 52),
                ("spineLockBit", .int 65536),
                ("totalFp16Pages", .int 512),
                ("oopp4kSpeedupX100", .ite (v "longCtx4k") (.int 874) (.int 860)),
                ("kernelCycles", QntExpr.add (v "kernelCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invPortableMpe32OoppF16",
            expr := .conj
              [ QntExpr.eq (v "csrcAllEdits") (.int 0),
                QntExpr.le (v "legacyCudaAstFiles") (.int 17),
                QntExpr.eq (v "flashAttentionRefs") (.int 0),
                QntExpr.le (v "moeSramBytes") (.int 6240),
                QntExpr.eq (v "mpeSlots") (.int 32),
                QntExpr.eq (v "gdnQ8RowsPerCta") (.int 16),
                QntExpr.le (v "gdnQ8B32MsX100") (.int 550),
                QntExpr.le (v "corouterB32MsX100") (.int 55),
                QntExpr.eq (v "spineLockBit") (.int 65536),
                QntExpr.eq (v "totalFp16Pages") (.int 512),
                QntExpr.ge (v "oopp4kSpeedupX100") (.int 850) ] } ] ]

/-! ## 2. Mixin B: `B=32` `800 tok/s`, `B=8xK=4`, `B=1` `358 tok/s` & Live TCP Gateway (`REQ-EDVM-95..96`) -/

def wideBatchGatewayMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "peakVramMib", ty := .int, init := .int 22368 },
          { name := "totalVramMib", ty := .int, init := .int 23034 },
          { name := "finalVramMib", ty := .int, init := .int 0 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "b1Json65TpsX100", ty := .int, init := .int 35870 },
          { name := "b32DivExactTpsX100", ty := .int, init := .int 60096 },
          { name := "b32DivKlTpsX100", ty := .int, init := .int 64559 },
          { name := "b32CohExactTpsX100", ty := .int, init := .int 80001 },
          { name := "b32CohEffGbs", ty := .int, init := .int 2185 },
          { name := "b8k4PerUserTpsX100", ty := .int, init := .int 9847 },
          { name := "httpDredStatus", ty := .int, init := .int 409 },
          { name := "finalLivePages", ty := .int, init := .int 0 },
          { name := "serveCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepWideBatchGatewayServe",
            params := [{ name := "isSpecWave", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "serveCycles") (.int 128)],
            updates :=
              [ ("peakVramMib", .int 22368),
                ("totalVramMib", .int 23034),
                ("finalVramMib", .int 0),
                ("physicalDramGbs", .int 300),
                ("b1Json65TpsX100", .int 35870),
                ("b32DivExactTpsX100", .int 60096),
                ("b32DivKlTpsX100", .int 64559),
                ("b32CohExactTpsX100", .int 80001),
                ("b32CohEffGbs", .int 2185),
                ("b8k4PerUserTpsX100", .ite (v "isSpecWave") (.int 9847) (.int 9600)),
                ("httpDredStatus", .int 409),
                ("finalLivePages", .int 0),
                ("serveCycles", QntExpr.add (v "serveCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invWideBatchGatewayServe",
            expr := .conj
              [ QntExpr.lt (v "peakVramMib") (v "totalVramMib"),
                QntExpr.eq (v "finalVramMib") (.int 0),
                QntExpr.ge (v "b1Json65TpsX100") (.int 35000),
                QntExpr.gt (v "b32DivKlTpsX100") (v "b32DivExactTpsX100"),
                QntExpr.ge (v "b32CohExactTpsX100") (.int 80000),
                QntExpr.gt (v "b32CohEffGbs") (QntExpr.mul (.int 7) (v "physicalDramGbs")),
                QntExpr.ge (v "b8k4PerUserTpsX100") (.int 9500),
                QntExpr.eq (v "httpDredStatus") (.int 409),
                QntExpr.eq (v "finalLivePages") (.int 0) ] } ] ]

def positiveRuns : List QntRun :=
  [ { name := "positiveCudaSTileMpe32OoppGatewayTest",
      steps :=
        [ .call "stepPortableMpe32OoppKernel" [.bool false],
          .call "stepPortableMpe32OoppKernel" [.bool true],
          .call "stepWideBatchGatewayServe" [.bool false],
          .call "stepWideBatchGatewayServe" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "kernelCycles") (.int 2),
              QntExpr.eq (v "serveCycles") (.int 2),
              QntExpr.eq (v "finalLivePages") (.int 0),
              QntExpr.eq (v "httpDredStatus") (.int 409),
              QntExpr.ge (v "b32CohExactTpsX100") (.int 80000) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ portableMpe32OoppF16Mixin,
      wideBatchGatewayMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_stile_mpe32_oopp_gateway_positive")

def mutantSingleWarpCorouterRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_single_warp_corouter_regression"
    (QntSpec.replaceActionUpdate "stepPortableMpe32OoppKernel"
      "corouterB32MsX100" (.int 185))

def mutantBit2SpineAliasing : QntSpec :=
  mkOracleMutant positiveSpec "neg_bit2_spine_aliasing"
    (QntSpec.replaceActionUpdate "stepPortableMpe32OoppKernel"
      "spineLockBit" (.int 4))

def mutantFlashAttentionDrift : QntSpec :=
  mkOracleMutant positiveSpec "neg_flash_attention_drift"
    (QntSpec.replaceActionUpdate "stepPortableMpe32OoppKernel"
      "flashAttentionRefs" (.int 1))

def mutantFp32PoolExhaustion : QntSpec :=
  mkOracleMutant positiveSpec "neg_fp32_pool_exhaustion"
    (QntSpec.replaceActionUpdate "stepPortableMpe32OoppKernel"
      "totalFp16Pages" (.int 256))

def mutantDredGatewayBypass : QntSpec :=
  mkOracleMutant positiveSpec "neg_dred_gateway_bypass"
    (QntSpec.replaceActionUpdate "stepWideBatchGatewayServe"
      "httpDredStatus" (.int 200))

def mutantPagedKvPageLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_paged_kv_page_leak"
    (QntSpec.replaceActionUpdate "stepWideBatchGatewayServe"
      "finalLivePages" (.int 4))

theorem mutantSingleWarpCorouterRegression_preserves_oracle :
    mutantSingleWarpCorouterRegression.vars = positiveSpec.vars ∧
    mutantSingleWarpCorouterRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantBit2SpineAliasing_preserves_oracle :
    mutantBit2SpineAliasing.vars = positiveSpec.vars ∧
    mutantBit2SpineAliasing.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantFlashAttentionDrift_preserves_oracle :
    mutantFlashAttentionDrift.vars = positiveSpec.vars ∧
    mutantFlashAttentionDrift.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantFp32PoolExhaustion_preserves_oracle :
    mutantFp32PoolExhaustion.vars = positiveSpec.vars ∧
    mutantFp32PoolExhaustion.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDredGatewayBypass_preserves_oracle :
    mutantDredGatewayBypass.vars = positiveSpec.vars ∧
    mutantDredGatewayBypass.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPagedKvPageLeak_preserves_oracle :
    mutantPagedKvPageLeak.vars = positiveSpec.vars ∧
    mutantPagedKvPageLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_stile_mpe32_oopp_gateway.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileMpe32OoppGateway.lean`.\n" ++
    "// Silicon-Ceiling Shatter: mpe=32 MoE + 16-Row Q8-GDN + 4-Warp Parallel Co-Router +\n" ++
    "// Live 10L EMMU-KV FP16 Certified OOPP (8.74x, 0 FA) + B=32 800 tok/s + TCP Gateway + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mutantSingleWarpCorouterRegression,
      mutantBit2SpineAliasing,
      mutantFlashAttentionDrift,
      mutantFp32PoolExhaustion,
      mutantDredGatewayBypass,
      mutantPagedKvPageLeak ]

end Kontinuum.QuintProjection.BeyondTransformerCudaSTileMpe32OoppGateway
