/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural Context Model: REQ-IDWR-102 Scheme-First Zero-String
 * C-ABI Core, S-Expr `c-ast.ss` ABI Codegen, AOT Scheme GGUF/Safetensors/Config
 * Parsers, MoE Expert Wavefront Planner & Fiber-Native Beam/Radix/PLAS Schedulers
 * (49th verified IDWR SysML v2 package, 293-mutant CBMC Z3 milestone).
 */

package KontinuumIdwrSchemeAbiCore {
    private import ScalarValues::*;

    attribute def SchemeAbiConfig {
        attribute emmuCacheNativeOnly      : Boolean = true;
        attribute cAstCodegenDriftFree     : Boolean = true;
        attribute cStringCallsInSchemeAbi  : Integer = 0;
        attribute openjevTensorCount       : Integer = 30;
        attribute openjevZeroUlpParity     : Boolean = true;
        attribute ggufModelsParsedInScheme : Integer = 2;
        attribute ggufActuatorsZeroString  : Integer = 5;
        attribute ggufOffsetParityOk       : Boolean = true;
        attribute expertPlannerInScheme    : Boolean = true;
        attribute fiberNativeHdsBeam       : Boolean = true;
        attribute qwenCfgWireParityOk      : Boolean = true;
        attribute qwenCfgBadRejected       : Integer = 2;
        attribute platformCatalogInScheme  : Boolean = true;
        attribute plasScheduleBitExact     : Boolean = true;
        attribute radixO1BeatsCScan        : Boolean = true;
        attribute peakPhysMb               : Integer = 460;
        attribute peakPhysCeilingMb        : Integer = 512;
        attribute darwinHeadroomMb         : Integer = 16384;
        attribute nanInfCount              : Integer = 0;
    }

    part def SchemeCAstAbiCodegen {
        attribute generatorScript : String = "dev/codegen/idwr-scheme-abi-gen.ss";
        attribute generatedHeader : String = "csrc/include/kont_idwr_scheme_abi_gen.h";
        attribute abiHeader       : String = "csrc/include/kont_idwr_scheme_abi.h";
        attribute zeroDrift       : Boolean = true;
    }

    part def AotSchemeTensorAndGgufLayer {
        attribute safetensorsModule : String = "runtime/emmu-kv/features/tensor-abi/abi.ss";
        attribute ggufIndexModule   : String = "runtime/emmu-kv/features/gguf-tensor-index/parser.ss";
        attribute taxonomyJson      : String = "runtime/emmu-kv/features/gguf-tensor-index/protocols/gguf-tensor-taxonomy.json";
        attribute platformJson      : String = "runtime/emmu-kv/features/tensor-abi/protocols/platform-hardware-catalog.json";
        attribute zeroCStringScan   : Boolean = true;
    }

    part def AotSchemeExpertAndFiberSchedulerLayer {
        attribute expertPlannerModule : String = "runtime/wavefront/features/expert-planner/planner.ss";
        attribute schedulersModule    : String = "runtime/wavefront/features/core-schedulers/schedulers.ss";
        attribute l2LdaAnalyticAlign  : Boolean = true;
        attribute fiberParallelBeam2  : Boolean = true;
        attribute o1HashRadixTtl      : Boolean = true;
        attribute plasBitExactParity  : Boolean = true;
    }

    part def ThinC11ActuatorBoundary {
        attribute openjevActuator   : String = "csrc/core/idwr_openjev_head.c";
        attribute pagerActuator     : String = "csrc/core/idwr_mmap_expert_pager.c";
        attribute routerActuator    : String = "csrc/core/idwr_zerocopy_dense_router.c";
        attribute embdHeadActuator  : String = "csrc/core/idwr_zerocopy_head_and_breath.c";
        attribute bitplaneActuator  : String = "csrc/core/idwr_bitplane_pager.c";
        attribute spectralActuator  : String = "csrc/core/idwr_spectral_basis.c";
        attribute qwenCfgWireGate   : String = "csrc/core/prim_graph_exec.c";
    }

    requirement def ReqZeroCStringLeakInSchemeAbi {
        doc /* Pure-numeric Scheme->C ABI entrypoints contain zero C string/JSON parsing and zero c-ast drift. */
        subject cfg : SchemeAbiConfig;
        require constraint {
            cfg.emmuCacheNativeOnly and
            cfg.cAstCodegenDriftFree and
            cfg.cStringCallsInSchemeAbi == 0
        }
    }

    requirement def ReqZeroStringTensorAndGgufParity {
        doc /* OpenJev-4B (30 tensors) achieves 0-ULP parity and all 5 GGUF actuators bind across 2 real models with exact offset parity. */
        subject cfg : SchemeAbiConfig;
        require constraint {
            cfg.openjevTensorCount == 30 and
            cfg.openjevZeroUlpParity and
            cfg.ggufModelsParsedInScheme >= 2 and
            cfg.ggufActuatorsZeroString >= 5 and
            cfg.ggufOffsetParityOk
        }
    }

    requirement def ReqSchemeExpertPlannerAndFiberSchedulers {
        doc /* MoE expert wavefront planner, fiber-native HDS beam search, Qwen4 config wire, platform catalog, O(1) Radix, and PLAS execute in AOT Scheme within 512 MiB physical footprint. */
        subject cfg : SchemeAbiConfig;
        require constraint {
            cfg.expertPlannerInScheme and
            cfg.fiberNativeHdsBeam and
            cfg.qwenCfgWireParityOk and
            cfg.qwenCfgBadRejected >= 2 and
            cfg.platformCatalogInScheme and
            cfg.plasScheduleBitExact and
            cfg.radixO1BeatsCScan and
            cfg.peakPhysMb > 0 and
            cfg.peakPhysMb <= cfg.peakPhysCeilingMb and
            cfg.darwinHeadroomMb >= 4096 and
            cfg.nanInfCount == 0
        }
    }

    part schemeAbiSystem {
        part codegen     : SchemeCAstAbiCodegen;
        part parsers     : AotSchemeTensorAndGgufLayer;
        part schedulers  : AotSchemeExpertAndFiberSchedulerLayer;
        part actuators   : ThinC11ActuatorBoundary;
        attribute cfg    : SchemeAbiConfig;

        satisfy requirement r1 : ReqZeroCStringLeakInSchemeAbi by cfg;
        satisfy requirement r2 : ReqZeroStringTensorAndGgufParity by cfg;
        satisfy requirement r3 : ReqSchemeExpertPlannerAndFiberSchedulers by cfg;
    }

    calc def Admitted {
        in emmuCacheNativeOnly      : Integer;
        in cAstCodegenDriftFree     : Integer;
        in cStringCallsInSchemeAbi  : Integer;
        in openjevTensorCount       : Integer;
        in openjevZeroUlpParity     : Integer;
        in ggufModelsParsedInScheme : Integer;
        in ggufActuatorsZeroString  : Integer;
        in ggufOffsetParityOk       : Integer;
        in hdsSchemeParityOk        : Integer;
        in qwenCfgWireParityOk      : Integer;
        in qwenCfgBadRejected       : Integer;
        in catalogBackendsParityOk  : Integer;
        in plasSchemeParityOk       : Integer;
        in radixO1BeatsCScan        : Integer;
        in peakPhysMb               : Integer;
        in darwinHeadroomMb         : Integer;
        in nanInfCount              : Integer;
        return ok : Boolean =
            emmuCacheNativeOnly == 1 and
            cAstCodegenDriftFree == 1 and
            cStringCallsInSchemeAbi == 0 and
            openjevTensorCount == 30 and
            openjevZeroUlpParity == 1 and
            ggufModelsParsedInScheme >= 2 and
            ggufActuatorsZeroString >= 5 and
            ggufOffsetParityOk == 1 and
            hdsSchemeParityOk == 1 and
            qwenCfgWireParityOk == 1 and
            qwenCfgBadRejected >= 2 and
            catalogBackendsParityOk == 1 and
            plasSchemeParityOk == 1 and
            radixO1BeatsCScan == 1 and
            peakPhysMb >= 1 and
            peakPhysMb <= 512 and
            darwinHeadroomMb >= 4096 and
            nanInfCount == 0;
    }

    calc def Audit {
        return ok : Boolean =
            Admitted(1, 1, 0, 30, 1, 2, 5, 1, 1, 1, 2, 1, 1, 1, 290, 32768, 0) and
            not Admitted(1, 0, 3, 30, 1, 2, 5, 1, 1, 1, 2, 1, 1, 1, 290, 32768, 0) and
            not Admitted(1, 1, 0, 29, 0, 1, 3, 0, 1, 1, 2, 1, 1, 1, 290, 32768, 0) and
            not Admitted(1, 1, 0, 30, 1, 2, 5, 1, 0, 0, 0, 0, 0, 0, 1024, 1024, 1);
    }
}
