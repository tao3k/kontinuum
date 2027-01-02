// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package FusedTileOpAbstraction {
    private import ScalarValues::*;

    enum def ResidencyTier {
        enum hotGpu;
        enum warmUma;
        enum coldBitplane;
        enum packStore;
    }

    enum def PortOwnership {
        enum readOnly;
        enum dpsOut;
        enum cowState;
    }

    enum def ExecutionTrack {
        enum vendorBlasPrimitive;
        enum portableTileAst;
    }

    item def TensorPortSlot {
        doc /* Explicit port-slot descriptor separating immutable blueprint topology from physical EMMU-KV buffer bindings. */
        attribute residencyTier : ResidencyTier;
        attribute ownership : PortOwnership;
        attribute alignmentBytes : Integer;
        attribute byteOffset : Integer;
        attribute byteLength : Integer;
        attribute exclusiveLeaseHeld : Boolean;
    }

    item def FusedTileOpBlueprint {
        doc /* Pure compile-time POO blueprint composed across five orthogonal axes: Prologue x QuantCodec x ContractionCore x Epilogue x Schedule/Precision. */
        attribute identityPrologue : Boolean;
        attribute denseUnquantized : Boolean;
        attribute linearStoreEpilogue : Boolean;
        attribute epilogueTransformCount : Integer;
        attribute baseSramBytes : Integer;
        attribute prologueSramBytes : Integer;
        attribute liveMmaTiles : Integer;
        attribute hasPooRuntimeDependency : Boolean;
    }

    calc def RangesDisjoint {
        in offA : Integer; in lenA : Integer;
        in offB : Integer; in lenB : Integer;
        return : Boolean;
        lenA >= 0 and lenB >= 0 and
            (offA + lenA <= offB or offB + lenB <= offA)
    }

    calc def PortResidencyNoSilentMigration {
        doc /* Direct producer-to-consumer fusion requires identical residency tiers; any cross-tier edge MUST emit an explicit EMMU migration effect. */
        in producerTier : ResidencyTier;
        in consumerTier : ResidencyTier;
        in explicitMigrationEmitted : Boolean;
        return : Boolean;
        (producerTier == consumerTier) or explicitMigrationEmitted
    }

    calc def DpsAliasingSound {
        doc /* An in-place DPS output write is sound iff it holds an exclusive lease, positive aligned bounds, and is byte-disjoint from every live read-only or uncloned CoW state port. */
        in item dst : TensorPortSlot;
        in item src : TensorPortSlot;
        return : Boolean;
        dst.ownership == PortOwnership::dpsOut and
            dst.exclusiveLeaseHeld and
            dst.alignmentBytes > 0 and
            dst.byteLength > 0 and
            (dst.byteOffset % dst.alignmentBytes == 0) and
            RangesDisjoint(dst.byteOffset, dst.byteLength, src.byteOffset, src.byteLength)
    }

    calc def DualTrackBackendRoute {
        doc /* Standard dense unquantized linear store with identity prologue and zero extra transforms may route to thin vendor BLAS; all fused or quantized operators route to portable Tile AST synthesis. */
        in item bp : FusedTileOpBlueprint;
        return : ExecutionTrack;
        if bp.identityPrologue and bp.denseUnquantized and
           bp.linearStoreEpilogue and bp.epilogueTransformCount == 0
            ? ExecutionTrack::vendorBlasPrimitive
            else ExecutionTrack::portableTileAst
    }

    calc def FusionBlueprintAdmissible {
        doc /* Four-layer admission invariant: bounded SRAM including prologue staging, bounded live MMA accumulators, zero runtime POO escape, and valid port residency contract. */
        in item bp : FusedTileOpBlueprint;
        in maxSramBytes : Integer;
        in maxLiveMmas : Integer;
        in portsSound : Boolean;
        return : Boolean;
        bp.baseSramBytes >= 0 and
            bp.prologueSramBytes >= 0 and
            (bp.baseSramBytes + bp.prologueSramBytes) <= maxSramBytes and
            bp.liveMmaTiles >= 0 and
            bp.liveMmaTiles <= maxLiveMmas and
            not bp.hasPooRuntimeDependency and
            portsSound
    }

    calc def ClosDispatchGenerationFresh {
        doc /* A generation-checked CLOS dispatch cache serves a cached method iff its cached generation equals the live generic-function generation; any downstream `.defmethod` bump forces immediate cache refresh. */
        in cachedGeneration : Integer;
        in liveGenericGeneration : Integer;
        in refreshTriggered : Boolean;
        return : Boolean;
        (cachedGeneration == liveGenericGeneration) or refreshTriggered
    }

    calc def ContractAndGuardConjunction {
        doc /* Fail-closed `contract-and` method combination admits fusion iff every matched guard (residency equality, SRAM/MMA headroom, and CoW state boundary) holds simultaneously. */
        in tierMatchOk : Boolean;
        in sramMmaOk : Boolean;
        in cowBoundaryOk : Boolean;
        return : Boolean;
        tierMatchOk and sramMmaOk and cowBoundaryOk
    }

    calc def StructuredAstPortBijection {
        doc /* Every Prologue buffer argument emitted into the 5-backend portable kernel signature (e.g., inv_rms, norm_w, cos_tab, sin_tab, idx_map) MUST be co-derived from the POO fixed-point `port-slots` ledger, guaranteeing zero ghost buffers outside EMMU-KV residency accounting. */
        in prologueArgsDeclaredInPorts : Boolean;
        in kernelAstValid : Boolean;
        in coreZeroPrologueBranching : Boolean;
        return : Boolean;
        prologueArgsDeclaredInPorts and kernelAstValid and coreZeroPrologueBranching
    }

    calc def TileLayoutBankConflictFree {
        doc /* Affine FP16 SRAM layout `(rows, cols, pad)` is 8-byte aligned and free of 32-bank (128B) row conflicts iff `stride = cols + pad`, `8 | (stride * 2)`, and `128` does not divide `stride * 2`. */
        in rows : Integer; in cols : Integer; in pad : Integer;
        return : Boolean;
        rows > 0 and cols > 0 and pad >= 0 and
            (((cols + pad) * 2) % 8 == 0) and
            (((cols + pad) * 2) % 128 != 0)
    }

    calc def CoopStagePartitionBijective {
        doc /* Cooperative global-to-SRAM staging over `(threads, rows, cols, vecElems)` is bijective and in-bounds iff `vecElems | cols`, `tRow = cols / vecElems > 0`, and `tRow | threads`. */
        in threads : Integer; in rows : Integer; in cols : Integer; in vecElems : Integer;
        return : Boolean;
        threads > 0 and rows > 0 and cols > 0 and vecElems > 0 and
            (cols % vecElems == 0) and
            (threads % (cols / vecElems) == 0)
    }

    calc def MmaWarpGridExactPartition {
        doc /* Subgroup MMA warp grid `(bm, bn, mmaM, mmaN, warpsM, warpsN, tilesM, tilesN)` partitions the output tile with zero overlap and complete coverage iff `bm == mmaM * tilesM * warpsM` and `bn == mmaN * tilesN * warpsN`. */
        in bm : Integer; in bn : Integer;
        in mmaM : Integer; in mmaN : Integer;
        in warpsM : Integer; in warpsN : Integer;
        in tilesM : Integer; in tilesN : Integer;
        return : Boolean;
        mmaM > 0 and mmaN > 0 and warpsM > 0 and warpsN > 0 and
            tilesM > 0 and tilesN > 0 and
            bm == mmaM * tilesM * warpsM and
            bn == mmaN * tilesN * warpsN
    }

    requirement def SingleAuthorityFusedTileOpAbstraction {
        doc /* Fused tile operators in `kernel/tile-pipeline/` MUST separate pure compile-time POO blueprints (`Prologue x QuantCodec x ContractionCore x Epilogue x Schedule/Precision`) and compile-time CLOS-MOP multi-dispatch (`op-fusion-admissible?`, `fuse-op-pair`, `select-execution-track`, `plan-tier-migration` via generation-checked `clos-gen-cache`) from zero-POO / zero-MOP compiled execution plans (`CompiledTileOpPlan` / `TileOpPlanIface`) and explicit EMMU-KV leased buffers (`readOnly`, `dpsOut`, `cowState`). Silent cross-tier migration, overlapping DPS writes, stale CLOS caches, and hot-path POO/MOP lookups are mechanically forbidden. */
    }
}
