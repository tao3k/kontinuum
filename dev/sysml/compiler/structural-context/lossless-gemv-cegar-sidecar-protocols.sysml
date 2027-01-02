// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0157 (52nd Session Package):
//   Corrected Tier-0 Scheme Foundation vs 5-Cap `metal-objc-gpu` Native Sidecar
//   + Lossless (`0-ULP`) `c-ast` High-Bandwidth `Q6_K`/`IQ4_XS` `1-pass` `M1/M2/M4/M8`
//   GEMV + Cross-Op `<= 16 KiB` Router Epilogue Fusion + Cauchy-Schwarz Spherical Cone
//   `LM-Head` Pruning + Online `CEGAR` Zero-Recompute Surgical Refinement.

package KontinuumLosslessGemvCegarSidecarProtocols {
    private import ScalarValues::*;

    requirement def ReqSidecarPurityAndLosslessGemvCegar {
        doc /* Enforce the corrected Tier-0 Scheme foundation architecture:
             *   1. Zero per-component FFI added; zero C-to-AST conversions; zero C
             *      domain/operator semantics; strictly 5 generic `metal-objc-gpu`
             *      native capabilities (`compile-pso`, `buf-alloc`, `buf-xfer`,
             *      `cb-dispatch-batch`, `release`) inside 4 native sidecar domains.
             *   2. 100% of c-ast synthesis, Q6_K/IQ4_XS alignment, M1..M8 batching,
             *      <=16 KiB Router epilogue fusion, Cauchy-Schwarz cone pruning, and
             *      CEGAR surgical continuation orchestration live in pure Scheme.
             *   3. Strictly 0-ULP bit-exact parity (`maxUlpDrift == 0`), 0 false cone
             *      prunes, 0 B MAP_ANON on cold zero-copy tensors, and 0L prefix recomp. */
        attribute schemeOwnsCastAndBatch : Integer = 1;
        attribute genericMetalCapCount : Integer = 5;
        attribute perComponentFfiAdded : Integer = 0;
        attribute cToAstConversions : Integer = 0;
        attribute cDomainSemantics : Integer = 0;
        attribute sidecarDomainCount : Integer = 4;
        attribute qSixKSoaBytes : Integer = 224;
        attribute iqFourXsSoaBytes : Integer = 144;
        attribute coldAnonBytes : Integer = 0;
        attribute routerEpilogueSramBytes : Integer = 9248;
        attribute maxRouterSramLimit : Integer = 16384;
        attribute maxUlpDrift : Integer = 0;
        attribute falseConePrunes : Integer = 0;
        attribute cegarPrefixRecompLayers : Integer = 0;
    }

    part def TierZeroSchemeCastEngine {
        attribute ownsCastSynthesis : Boolean = true;
        attribute ownsBatchAndCoalescing : Boolean = true;
        attribute ownsConePruningAndCegar : Boolean = true;
        attribute cToAstConversionLayers : Integer = 0;
    }

    part def MetalObjcFiveCapSidecar {
        attribute domainId : Integer = 3;
        attribute genericCapCount : Integer = 5;
        attribute domainSemanticsCount : Integer = 0;
        attribute newMetalFilesAdded : Integer = 0;
        attribute metalDirFileCount : Integer = 68;
    }

    calc def SidecarPurityAdmitted {
        in schemeOwns : Integer;
        in metalCaps : Integer;
        in perCompFfi : Integer;
        in cToAst : Integer;
        in cDomainSem : Integer;
        in sidecarDomains : Integer;
        return ok : Boolean =
            (schemeOwns == 1) and
            (metalCaps == 5) and
            (perCompFfi == 0) and
            (cToAst == 0) and
            (cDomainSem == 0) and
            (sidecarDomains == 4);
    }

    calc def LosslessGemvCegarAdmitted {
        in q6kSoaB : Integer;
        in iq4SoaB : Integer;
        in coldAnonB : Integer;
        in epilogueSramB : Integer;
        in maxUlp : Integer;
        in falsePrunes : Integer;
        in cegarPrefixRecomp : Integer;
        in uniqueReads : Integer;
        in rawPairs : Integer;
        return ok : Boolean =
            (q6kSoaB == 224) and
            (iq4SoaB == 144) and
            (coldAnonB == 0) and
            (epilogueSramB <= 16384) and
            (maxUlp == 0) and
            (falsePrunes == 0) and
            (cegarPrefixRecomp == 0) and
            (uniqueReads >= 1) and
            (uniqueReads <= rawPairs);
    }

    calc def Audit {
        return ok : Boolean =
            // Positive witnesses (Sidecar purity + Lossless GEMV x CEGAR)
            SidecarPurityAdmitted(1, 5, 0, 0, 0, 4) and
            LosslessGemvCegarAdmitted(224, 144, 0, 9248, 0, 0, 0, 22, 64) and
            // Negative witnesses: reject per-component FFI proliferation
            (not SidecarPurityAdmitted(1, 5, 1, 0, 0, 4)) and
            // Negative witnesses: reject C-to-AST conversion
            (not SidecarPurityAdmitted(1, 5, 0, 1, 0, 4)) and
            // Negative witnesses: reject C domain/operator semantics in sidecar
            (not SidecarPurityAdmitted(1, 5, 0, 0, 1, 4)) and
            // Negative witnesses: reject Scheme losing c-ast/batch ownership
            (not SidecarPurityAdmitted(0, 5, 0, 0, 0, 4)) and
            // Negative witnesses: reject extra ad-hoc Metal cap proliferation
            (not SidecarPurityAdmitted(1, 16, 0, 0, 0, 4)) and
            // Negative witnesses: reject cold-tier MAP_ANON blowup
            (not LosslessGemvCegarAdmitted(224, 144, 4096, 9248, 0, 0, 0, 22, 64)) and
            // Negative witnesses: reject >16 KiB TG SRAM router epilogue overflow
            (not LosslessGemvCegarAdmitted(224, 144, 0, 20480, 0, 0, 0, 22, 64)) and
            // Negative witnesses: reject any ULP drift (> 0)
            (not LosslessGemvCegarAdmitted(224, 144, 0, 9248, 1, 0, 0, 22, 64)) and
            // Negative witnesses: reject any Cauchy-Schwarz false cone prune
            (not LosslessGemvCegarAdmitted(224, 144, 0, 9248, 0, 1, 0, 22, 64)) and
            // Negative witnesses: reject any CEGAR prefix recomputation
            (not LosslessGemvCegarAdmitted(224, 144, 0, 9248, 0, 0, 24, 22, 64));
    }
}
