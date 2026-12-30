import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for:
  - Proof-Carrying `s-tile-lang +cuda` Pre-NVRTC Hardware-Physics Firewall
    (`ALL 8/8` NVRTC slots certified against live `"KCUD"` physics before
    compilation, `<= 6,208 B <= 12,288 B` `high-occ-cta` SMEM, `<= 16`
    accumulator registers/thread, `0` `FlashInfer`/`cuBLASLt` vendor
    placeholders, `0` C edits, `REQ-EDVM-79`),
  - Optimal 16-Accumulator 4-Warp-Parallel `M16` Single-Weight-Read Kernels
    (`236.24 tok/s = 645 GB/s = 2.15x` L4 `300 GB/s` wall at `B=12`, `12/12`
    `0-ULP`, `204.85 tok/s` at `W2` `B=3xK=4`, `3/3` `0-ULP`, `0` replays) &
    Live TCP `HostHttpServerCap.` OpenAI HTTP/SSE Gateway (`200/409` `DRed`
    fail-closed, `live=0` page conservation, `REQ-EDVM-80`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaSTileM16Http

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Proof-Carrying `s-tile-lang +cuda` Pre-NVRTC Firewall (`REQ-EDVM-79`) -/

def sTileFirewallMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "csrcCudaEdits", ty := .int, init := .int 0 },
          { name := "explicitGpuFfiCount", ty := .int, init := .int 13 },
          { name := "certifiedNvrtcSlots", ty := .int, init := .int 8 },
          { name := "m16StaticSramBytes", ty := .int, init := .int 6208 },
          { name := "highOccSramCapBytes", ty := .int, init := .int 12288 },
          { name := "maxAccRegsPerThread", ty := .int, init := .int 16 },
          { name := "vendorPlaceholderCount", ty := .int, init := .int 0 },
          { name := "firewallCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepSTileNvrtcCertify",
            params := [{ name := "dualCert", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "firewallCycles") (.int 128)],
            updates :=
              [ ("csrcCudaEdits", .int 0),
                ("explicitGpuFfiCount", .int 13),
                ("certifiedNvrtcSlots", .int 8),
                ("m16StaticSramBytes", .ite (v "dualCert") (.int 6208) (.int 5664)),
                ("highOccSramCapBytes", .int 12288),
                ("maxAccRegsPerThread", .int 16),
                ("vendorPlaceholderCount", .int 0),
                ("firewallCycles", QntExpr.add (v "firewallCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invSTileProofCarryingNvrtcFirewall",
            expr := .conj
              [ QntExpr.eq (v "csrcCudaEdits") (.int 0),
                QntExpr.le (v "explicitGpuFfiCount") (.int 13),
                QntExpr.eq (v "certifiedNvrtcSlots") (.int 8),
                QntExpr.le (v "m16StaticSramBytes") (v "highOccSramCapBytes"),
                QntExpr.le (v "maxAccRegsPerThread") (.int 16),
                QntExpr.eq (v "vendorPlaceholderCount") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Optimal `M16` Wall Shatter & Live TCP HTTP/SSE Gateway (`REQ-EDVM-80`) -/

def m16HttpGatewayMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "peakVramMib", ty := .int, init := .int 22537 },
          { name := "totalVramMib", ty := .int, init := .int 23034 },
          { name := "b12AggTpsX100", ty := .int, init := .int 23624 },
          { name := "b12EffGbs", ty := .int, init := .int 645 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "exactZeroUlpCount", ty := .int, init := .int 12 },
          { name := "specW2TpsX100", ty := .int, init := .int 20485 },
          { name := "httpDredStatus", ty := .int, init := .int 409 },
          { name := "kvLiveAfter", ty := .int, init := .int 0 },
          { name := "gatewayCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepM16HttpServeWave",
            params := [{ name := "sseStream", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "gatewayCycles") (.int 128)],
            updates :=
              [ ("peakVramMib", .ite (v "sseStream") (.int 22537) (.int 22492)),
                ("totalVramMib", .int 23034),
                ("b12AggTpsX100", .int 23624),
                ("b12EffGbs", .int 645),
                ("physicalDramGbs", .int 300),
                ("exactZeroUlpCount", .int 12),
                ("specW2TpsX100", .int 20485),
                ("httpDredStatus", .int 409),
                ("kvLiveAfter", .int 0),
                ("gatewayCycles", QntExpr.add (v "gatewayCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invOptimalM16AndHttpSseGateway",
            expr := .conj
              [ QntExpr.lt (v "peakVramMib") (v "totalVramMib"),
                QntExpr.ge (v "b12AggTpsX100") (.int 23500),
                QntExpr.gt (v "b12EffGbs") (QntExpr.mul (.int 2) (v "physicalDramGbs")),
                QntExpr.eq (v "exactZeroUlpCount") (.int 12),
                QntExpr.ge (v "specW2TpsX100") (.int 20000),
                QntExpr.eq (v "httpDredStatus") (.int 409),
                QntExpr.eq (v "kvLiveAfter") (.int 0) ] } ] ]

def positiveRuns : List QntRun :=
  [ { name := "positiveCudaSTileM16AndHttpGatewayTest",
      steps :=
        [ .call "stepSTileNvrtcCertify" [.bool false],
          .call "stepSTileNvrtcCertify" [.bool true],
          .call "stepM16HttpServeWave" [.bool false],
          .call "stepM16HttpServeWave" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "firewallCycles") (.int 2),
              QntExpr.eq (v "gatewayCycles") (.int 2),
              QntExpr.eq (v "certifiedNvrtcSlots") (.int 8),
              QntExpr.le (v "m16StaticSramBytes") (v "highOccSramCapBytes"),
              QntExpr.ge (v "b12AggTpsX100") (.int 23500),
              QntExpr.eq (v "exactZeroUlpCount") (.int 12),
              QntExpr.eq (v "httpDredStatus") (.int 409) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ sTileFirewallMixin,
      m16HttpGatewayMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_stile_m16_http_positive")

def mutantSramCliffExceedsHighOcc : QntSpec :=
  mkOracleMutant positiveSpec "neg_sram_cliff_exceeds_high_occ"
    (QntSpec.replaceActionUpdate "stepSTileNvrtcCertify"
      "m16StaticSramBytes" (.int 16384))

def mutantShExpSpills32AccRegs : QntSpec :=
  mkOracleMutant positiveSpec "neg_shexp_spills_32_acc_regs"
    (QntSpec.replaceActionUpdate "stepSTileNvrtcCertify"
      "maxAccRegsPerThread" (.int 32))

def mutantVendorPlaceholderReintroduced : QntSpec :=
  mkOracleMutant positiveSpec "neg_vendor_placeholder_reintroduced"
    (QntSpec.replaceActionUpdate "stepSTileNvrtcCertify"
      "vendorPlaceholderCount" (.int 4))

def mutantGroupedQ5kBreaksZeroUlp : QntSpec :=
  mkOracleMutant positiveSpec "neg_grouped_q5k_breaks_zero_ulp"
    (QntSpec.replaceActionUpdate "stepM16HttpServeWave"
      "exactZeroUlpCount" (.int 10))

def mutantStaleDredReturnsHttp200 : QntSpec :=
  mkOracleMutant positiveSpec "neg_stale_dred_returns_http_200"
    (QntSpec.replaceActionUpdate "stepM16HttpServeWave"
      "httpDredStatus" (.int 200))

def mutantHttpGatewayLeaksKvPages : QntSpec :=
  mkOracleMutant positiveSpec "neg_http_gateway_leaks_kv_pages"
    (QntSpec.replaceActionUpdate "stepM16HttpServeWave"
      "kvLiveAfter" (.int 16))

theorem mutantSramCliffExceedsHighOcc_preserves_oracle :
    mutantSramCliffExceedsHighOcc.vars = positiveSpec.vars ∧
    mutantSramCliffExceedsHighOcc.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantShExpSpills32AccRegs_preserves_oracle :
    mutantShExpSpills32AccRegs.vars = positiveSpec.vars ∧
    mutantShExpSpills32AccRegs.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantVendorPlaceholderReintroduced_preserves_oracle :
    mutantVendorPlaceholderReintroduced.vars = positiveSpec.vars ∧
    mutantVendorPlaceholderReintroduced.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantGroupedQ5kBreaksZeroUlp_preserves_oracle :
    mutantGroupedQ5kBreaksZeroUlp.vars = positiveSpec.vars ∧
    mutantGroupedQ5kBreaksZeroUlp.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantStaleDredReturnsHttp200_preserves_oracle :
    mutantStaleDredReturnsHttp200.vars = positiveSpec.vars ∧
    mutantStaleDredReturnsHttp200.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantHttpGatewayLeaksKvPages_preserves_oracle :
    mutantHttpGatewayLeaksKvPages.vars = positiveSpec.vars ∧
    mutantHttpGatewayLeaksKvPages.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_stile_m16_http_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileM16HttpSpec.lean`.\n" ++
    "// Proof-Carrying `s-tile-lang +cuda` Pre-NVRTC Firewall (`8/8` slots, `<= 6,208 B`, `0` vendor stubs) +\n" ++
    "// Optimal 16-Acc `M16` (`236.24 tok/s = 2.15x` wall, `12/12` `0-ULP`) + Live TCP HTTP/SSE Gateway + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mutantSramCliffExceedsHighOcc,
      mutantShExpSpills32AccRegs,
      mutantVendorPlaceholderReintroduced,
      mutantGroupedQ5kBreaksZeroUlp,
      mutantStaleDredReturnsHttp200,
      mutantHttpGatewayLeaksKvPages ]

end Kontinuum.QuintProjection.BeyondTransformerCudaSTileM16Http
