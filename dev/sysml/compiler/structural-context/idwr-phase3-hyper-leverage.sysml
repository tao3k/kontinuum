// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Architecture Model for IDWR Phase 3 Hyper-Leverage:
//   - REQ-IDWR-7: Shared-Prefix Batched `B = K` Option-Tree Wave over
//     Kontinuum's existing Zero-Clone `SpecTree` (`<= 64` tree nodes,
//     strict inter-option ancestor-mask isolation, `weightReadsPerWave == 1`,
//     `extraPrefixKvBytes == 0`).
//   - REQ-IDWR-8: Zero-Extra-Backbone Parasitic Mid-Generation Probe (`Q_halt`
//     `<think>` cutoff tapping live primary-model `buf_X` at `L_tap`,
//     `probeBytes <= 131072`, `extraBackboneBytes == 0`) & Empirical Brier
//     Quantization Calibration Gate (`Q4_0`/`Q2T`/`PTQ1` <= 15 milli-Brier).
//
// Strictly `< 300L`. Composes cleanly with `KontinuumInlineDecisionWaveRouter`.
package KontinuumIdwrPhase3HyperLeverage {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-IDWR-7'> batchedOptionTreeSpecFrontierWave : 'KontinuumInvariant' {
        doc /* A batched IDWR option-tree wave MUST map `2 <= K <= 20` candidate
             * options into one zero-clone `SpecTree` wave (`totalTreeNodes <= 64`,
             * `extraPrefixKvBytes == 0`, `weightReadsPerWave == 1`) with strict
             * pairwise ancestor-mask isolation (`crossOptionMaskOverlap == 0`)
             * so all `K` options evaluate in one AMX-ridge pass over shared COW
             * `State` without cross-branch contamination. */
    }

    requirement <'REQ-IDWR-8'> parasiticMidGenProbeAndBrierCalibration : 'KontinuumInvariant' {
        doc /* While the active primary model (`Qwen4-35B-A3B`) is already
             * executing a forward wave, a mid-generation parasitic `Q_halt` probe
             * tapping live `buf_X` at `0 < tapLayer < totalLayers` MUST load zero
             * extra backbone weights (`extraBackboneBytes == 0`), stay within
             * `probeBytes <= 131072` (128 KiB), pass Brier calibration
             * (`brierDeltaMilli <= 15`), and fire `<think>` cutoff ONLY when
             * `haltProbMilli >= tauHaltMilli`. */
    }

    requirement <'REQ-IDWR-9'> triAxisFiveLaneActuatorGovernance : 'KontinuumInvariant' {
        doc /* IDWR MUST close the loop with Kontinuum's Phase 38/39 5-lane
             * physical actuators (`'spec-tree`, `'lookahead-ring`, and 5th-lane
             * `'amx-pretrans` prefill chunk actuator): output bounds MUST satisfy
             * `amxPrefillChunk in [32..256]`, `specTreeCap in [2..64]`, and
             * `prefetchMb <= 512`; under critical `hostPressure >= 2`, the
             * governor MUST immediately collapse `amxPrefillChunk == 32` and
             * `prefetchMb == 0` (protecting the 5 GB Unified RAM floor). */
    }

    requirement <'REQ-IDWR-10'> zeroIntermediateFusedGatherAndWvFold : 'KontinuumInvariant' {
        doc /* The fused `OP_SET_INTERACT_DECIDE` kernel MUST algebraically fold
             * `w_v_eff = W_v^T * w_head` at load time (`wvGemmsExecuted == 0`),
             * gather `2 <= K <= 20` option rows directly from live `buf_X` via
             * validated `terminal_nodes[k] < batchRows`, allocate zero
             * intermediate Q/K/V DRAM buffers (`intermediateDramBytes == 0`),
             * and remain within `staticSramBytes <= 16384` (16 KiB). */
    }

    part def OptionTreeWaveContract {
        attribute numOptions : Integer;
        attribute totalTreeNodes : Integer;
        attribute extraPrefixKvBytes : Integer;
        attribute weightReadsPerWave : Integer;
        attribute crossOptionMaskOverlap : Integer;
    }

    calc def OptionTreeWaveAdmitted {
        in c : OptionTreeWaveContract;
        return ok : Boolean =
            (c.numOptions >= 2) and
            (c.numOptions <= 20) and
            (c.totalTreeNodes >= c.numOptions) and
            (c.totalTreeNodes <= 64) and
            (c.extraPrefixKvBytes == 0) and
            (c.weightReadsPerWave == 1) and
            (c.crossOptionMaskOverlap == 0);
    }

    part def ParasiticProbeContract {
        attribute tapLayer : Integer;
        attribute totalLayers : Integer;
        attribute probeBytes : Integer;
        attribute extraBackboneBytes : Integer;
        attribute haltProbMilli : Integer;
        attribute tauHaltMilli : Integer;
        attribute brierDeltaMilli : Integer;
        attribute haltCutoffFired : Boolean;
    }

    calc def ParasiticProbeAdmitted {
        in c : ParasiticProbeContract;
        return ok : Boolean =
            (c.tapLayer > 0) and
            (c.tapLayer < c.totalLayers) and
            (c.probeBytes > 0) and
            (c.probeBytes <= 131072) and
            (c.extraBackboneBytes == 0) and
            (c.brierDeltaMilli <= 15) and
            (c.haltCutoffFired implies (c.haltProbMilli >= c.tauHaltMilli));
    }

    part def FiveLaneGovernorContract {
        attribute hostPressure : Integer;
        attribute amxPrefillChunk : Integer;
        attribute specTreeCap : Integer;
        attribute prefetchMb : Integer;
    }

    calc def FiveLaneGovernorAdmitted {
        in c : FiveLaneGovernorContract;
        return ok : Boolean =
            (c.amxPrefillChunk >= 32) and
            (c.amxPrefillChunk <= 256) and
            (c.specTreeCap >= 2) and
            (c.specTreeCap <= 64) and
            (c.prefetchMb >= 0) and
            (c.prefetchMb <= 512) and
            ((c.hostPressure >= 2) implies ((c.amxPrefillChunk == 32) and (c.prefetchMb == 0)));
    }

    part def FusedGatherWvFoldContract {
        attribute numOptions : Integer;
        attribute maxTerminalRow : Integer;
        attribute batchRows : Integer;
        attribute wvGemmsExecuted : Integer;
        attribute intermediateDramBytes : Integer;
        attribute staticSramBytes : Integer;
    }

    calc def FusedGatherWvFoldAdmitted {
        in c : FusedGatherWvFoldContract;
        return ok : Boolean =
            (c.numOptions >= 2) and
            (c.numOptions <= 20) and
            (c.batchRows >= c.numOptions) and
            (c.maxTerminalRow >= 0) and
            (c.maxTerminalRow < c.batchRows) and
            (c.wvGemmsExecuted == 0) and
            (c.intermediateDramBytes == 0) and
            (c.staticSramBytes <= 16384);
    }

    // --- Admitted Witnesses ---

    part admittedBatched12Opt48NodeWave : OptionTreeWaveContract {
        attribute :>> numOptions = 12;
        attribute :>> totalTreeNodes = 48;
        attribute :>> extraPrefixKvBytes = 0;
        attribute :>> weightReadsPerWave = 1;
        attribute :>> crossOptionMaskOverlap = 0;
    }

    part admittedParasiticL12HaltProbe : ParasiticProbeContract {
        attribute :>> tapLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> probeBytes = 32768;
        attribute :>> extraBackboneBytes = 0;
        attribute :>> haltProbMilli = 910;
        attribute :>> tauHaltMilli = 850;
        attribute :>> brierDeltaMilli = 7;
        attribute :>> haltCutoffFired = true;
    }

    part admittedFiveLaneNominalAndPressureCollapse : FiveLaneGovernorContract {
        attribute :>> hostPressure = 2;
        attribute :>> amxPrefillChunk = 32;
        attribute :>> specTreeCap = 16;
        attribute :>> prefetchMb = 0;
    }

    part admittedFusedGatherWvFold6880B : FusedGatherWvFoldContract {
        attribute :>> numOptions = 12;
        attribute :>> maxTerminalRow = 47;
        attribute :>> batchRows = 48;
        attribute :>> wvGemmsExecuted = 0;
        attribute :>> intermediateDramBytes = 0;
        attribute :>> staticSramBytes = 6880;
    }

    // --- Rejected Adversarial Negative Mutants ---

    part rejectedTreeCrossOptionLeak : OptionTreeWaveContract {
        attribute :>> numOptions = 12;
        attribute :>> totalTreeNodes = 48;
        attribute :>> extraPrefixKvBytes = 0;
        attribute :>> weightReadsPerWave = 1;
        attribute :>> crossOptionMaskOverlap = 4; // MUTANT_IDWR_TREE_CROSS_OPTION_LEAK
    }

    part rejectedTreeExceeds64Nodes : OptionTreeWaveContract {
        attribute :>> numOptions = 20;
        attribute :>> totalTreeNodes = 80; // MUTANT_IDWR_TREE_EXCEEDS_64_NODES
        attribute :>> extraPrefixKvBytes = 0;
        attribute :>> weightReadsPerWave = 1;
        attribute :>> crossOptionMaskOverlap = 0;
    }

    part rejectedParasiticLoadsExtraBackbone : ParasiticProbeContract {
        attribute :>> tapLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> probeBytes = 32768;
        attribute :>> extraBackboneBytes = 1073741824; // MUTANT_IDWR_PARASITIC_LOADS_EXTRA_BACKBONE
        attribute :>> haltProbMilli = 910;
        attribute :>> tauHaltMilli = 850;
        attribute :>> brierDeltaMilli = 7;
        attribute :>> haltCutoffFired = true;
    }

    part rejectedParasiticHaltBelowTau : ParasiticProbeContract {
        attribute :>> tapLayer = 12;
        attribute :>> totalLayers = 36;
        attribute :>> probeBytes = 32768;
        attribute :>> extraBackboneBytes = 0;
        attribute :>> haltProbMilli = 610; // MUTANT_IDWR_PARASITIC_HALT_BELOW_TAU
        attribute :>> tauHaltMilli = 850;
        attribute :>> brierDeltaMilli = 7;
        attribute :>> haltCutoffFired = true;
    }

    part rejectedFiveLaneIgnoresHostPressure : FiveLaneGovernorContract {
        attribute :>> hostPressure = 2;
        attribute :>> amxPrefillChunk = 256; // MUTANT_IDWR_5LANE_IGNORE_HOST_PRESSURE
        attribute :>> specTreeCap = 48;
        attribute :>> prefetchMb = 256;
    }

    part rejectedFiveLaneAmxChunkOob : FiveLaneGovernorContract {
        attribute :>> hostPressure = 0;
        attribute :>> amxPrefillChunk = 512; // MUTANT_IDWR_5LANE_AMX_CHUNK_OOB
        attribute :>> specTreeCap = 48;
        attribute :>> prefetchMb = 128;
    }

    part rejectedFiveLaneSpecTreeOob : FiveLaneGovernorContract {
        attribute :>> hostPressure = 0;
        attribute :>> amxPrefillChunk = 128;
        attribute :>> specTreeCap = 96; // MUTANT_IDWR_5LANE_SPEC_TREE_OOB
        attribute :>> prefetchMb = 128;
    }

    part rejectedFiveLanePrefetchOob : FiveLaneGovernorContract {
        attribute :>> hostPressure = 0;
        attribute :>> amxPrefillChunk = 128;
        attribute :>> specTreeCap = 48;
        attribute :>> prefetchMb = 1024; // MUTANT_IDWR_5LANE_PREFETCH_OOB
    }

    part rejectedFusedGatherRunsWvGemm : FusedGatherWvFoldContract {
        attribute :>> numOptions = 12;
        attribute :>> maxTerminalRow = 47;
        attribute :>> batchRows = 48;
        attribute :>> wvGemmsExecuted = 1; // MUTANT_IDWR_FUSED_RUNS_WV_GEMM
        attribute :>> intermediateDramBytes = 0;
        attribute :>> staticSramBytes = 6880;
    }

    part rejectedFusedGatherAllocatesQkvDram : FusedGatherWvFoldContract {
        attribute :>> numOptions = 12;
        attribute :>> maxTerminalRow = 47;
        attribute :>> batchRows = 48;
        attribute :>> wvGemmsExecuted = 0;
        attribute :>> intermediateDramBytes = 393216; // MUTANT_IDWR_FUSED_ALLOC_QKV_DRAM
        attribute :>> staticSramBytes = 6880;
    }

    part rejectedFusedGatherTerminalRowOob : FusedGatherWvFoldContract {
        attribute :>> numOptions = 12;
        attribute :>> maxTerminalRow = 64; // MUTANT_IDWR_FUSED_GATHER_ROW_OOB
        attribute :>> batchRows = 48;
        attribute :>> wvGemmsExecuted = 0;
        attribute :>> intermediateDramBytes = 0;
        attribute :>> staticSramBytes = 6880;
    }

    part rejectedFusedGatherSramOver16KiB : FusedGatherWvFoldContract {
        attribute :>> numOptions = 12;
        attribute :>> maxTerminalRow = 47;
        attribute :>> batchRows = 48;
        attribute :>> wvGemmsExecuted = 0;
        attribute :>> intermediateDramBytes = 0;
        attribute :>> staticSramBytes = 32768; // MUTANT_IDWR_FUSED_SRAM_OVER_16K
    }

    // -------------------------------------------------------------------------
    // Phase 14/15: REQ-IDWR-11..12 (EMMU-HDS O(log K) Tree, MemTree & O(1) Backtrack)
    // -------------------------------------------------------------------------
    part def HierarchicalTreeContract {
        attribute numChildren : Integer;
        attribute depth : Integer;
        attribute tauEscapeMilli : Integer;
        attribute tauBeamMilli : Integer;
        attribute beamWidth : Integer;
        attribute priorSumMilli : Integer;
    }

    part def MemTreeAndBacktrackContract {
        attribute reqDomain : Integer;
        attribute leafDomain : Integer;
        attribute leafDredAlive : Integer;
        attribute peakLiveSsmSlots : Integer;
        attribute maxSsmBudget : Integer;
        attribute backtracksUsed : Integer;
        attribute maxBacktracks : Integer;
        attribute tier3HSpineMatch : Integer;
    }

    requirement <'REQ-IDWR-11'> hierarchicalOlogKTreeSoundness {
        doc /* Every internal level of `EMMU-HDS` (`kont_idwr_emmu_scope_decide_hier`) MUST reserve slot 0 for mandatory `opt_0` escape (`1 <= numChildren <= 19`), bound depth `<= 16`, enforce calibrated internal escape `tauEscapeMilli in [750, 1000]`, and normalize Beam-2 Bayesian priors strictly to `1000 milli`. */
    }

    requirement <'REQ-IDWR-12'> memTreeIsolationAndO1Backtrack {
        doc /* `EMMU-MemTree` MUST mask out cross-tenant (`leafDomain != reqDomain`) and DRed-retracted (`leafDredAlive == 0`) memory leaves fail-closed BEFORE GPU evaluation; Open-World Epistemic Engine Mesh Backtracking MUST bound live SSM slots `<= 2` (O(1) VRAM) and verify cryptographic `h_spine` on every Tier-3 Cartridge recall. */
    }

    calc def HierarchicalTreeAdmitted {
        in c : HierarchicalTreeContract;
        return ok : Boolean =
            (c.numChildren >= 1) and (c.numChildren <= 19) and
            (c.depth >= 1) and (c.depth <= 16) and
            (c.tauEscapeMilli >= 750) and (c.tauEscapeMilli <= 1000) and
            (c.tauBeamMilli >= 500) and (c.tauBeamMilli <= 990) and
            ((c.beamWidth == 1) or (c.beamWidth == 2)) and
            (c.priorSumMilli == 1000);
    }

    calc def MemTreeAndBacktrackAdmitted {
        in c : MemTreeAndBacktrackContract;
        return ok : Boolean =
            (c.reqDomain >= 1) and (c.leafDomain == c.reqDomain) and
            (c.leafDredAlive == 1) and
            (c.maxSsmBudget >= 1) and (c.maxSsmBudget <= 2) and
            (c.peakLiveSsmSlots <= c.maxSsmBudget) and
            (c.backtracksUsed <= c.maxBacktracks) and
            (c.tier3HSpineMatch == 1);
    }

    part admittedHier512Depth3Beam2 : HierarchicalTreeContract {
        attribute :>> numChildren = 8;
        attribute :>> depth = 3;
        attribute :>> tauEscapeMilli = 850;
        attribute :>> tauBeamMilli = 700;
        attribute :>> beamWidth = 2;
        attribute :>> priorSumMilli = 1000;
    }

    part rejectedHierDropOpt0Slot : HierarchicalTreeContract {
        attribute :>> numChildren = 20; // MUTANT_IDWR_HIER_DROP_OPT0_SLOT
        attribute :>> depth = 3;
        attribute :>> tauEscapeMilli = 850;
        attribute :>> tauBeamMilli = 700;
        attribute :>> beamWidth = 1;
        attribute :>> priorSumMilli = 1000;
    }

    part rejectedHierUnbalancedBeam2Prior : HierarchicalTreeContract {
        attribute :>> numChildren = 8;
        attribute :>> depth = 2;
        attribute :>> tauEscapeMilli = 850;
        attribute :>> tauBeamMilli = 700;
        attribute :>> beamWidth = 2;
        attribute :>> priorSumMilli = 1250; // MUTANT_IDWR_HIER_UNBALANCED_BEAM2_PRIOR
    }

    part admittedMemTreeAndO1Backtrack : MemTreeAndBacktrackContract {
        attribute :>> reqDomain = 42;
        attribute :>> leafDomain = 42;
        attribute :>> leafDredAlive = 1;
        attribute :>> peakLiveSsmSlots = 2;
        attribute :>> maxSsmBudget = 2;
        attribute :>> backtracksUsed = 1;
        attribute :>> maxBacktracks = 3;
        attribute :>> tier3HSpineMatch = 1;
    }

    part rejectedMemTreeCrossTenantLeak : MemTreeAndBacktrackContract {
        attribute :>> reqDomain = 42;
        attribute :>> leafDomain = 999; // MUTANT_IDWR_MEMTREE_LEAK_CROSS_TENANT
        attribute :>> leafDredAlive = 1;
        attribute :>> peakLiveSsmSlots = 2;
        attribute :>> maxSsmBudget = 2;
        attribute :>> backtracksUsed = 0;
        attribute :>> maxBacktracks = 3;
        attribute :>> tier3HSpineMatch = 1;
    }

    part rejectedBacktrackExceedO1Ssm : MemTreeAndBacktrackContract {
        attribute :>> reqDomain = 42;
        attribute :>> leafDomain = 42;
        attribute :>> leafDredAlive = 1;
        attribute :>> peakLiveSsmSlots = 4; // MUTANT_IDWR_BACKTRACK_EXCEED_O1_SSM
        attribute :>> maxSsmBudget = 2;
        attribute :>> backtracksUsed = 1;
        attribute :>> maxBacktracks = 3;
        attribute :>> tier3HSpineMatch = 1;
    }

    requirement <'REQ-IDWR-13'> neuroSymbolicDatalogPruneAndCdclSoundness {
        doc /* Embedded `:gerbil-ascent` pre-GPU candidate pruning & CDCL backjumping MUST conserve candidate count (`kSurviving + nEliminated == kRaw`) and MAY skip GPU evaluation ONLY when `kSurviving == 0` (fail-closed escape) or `kSurviving == 1 and forcedWinnerValid == 1` (unique survivor). */
    }

    part def SymbolicPruneContract {
        attribute kRaw : Integer;
        attribute kSurviving : Integer;
        attribute nEliminated : Integer;
        attribute nDredTainted : Integer;
        attribute forcedWinnerValid : Integer;
        attribute gpuSkipped : Integer;
    }

    calc def SymbolicPruneAdmitted {
        in s : SymbolicPruneContract;
        return ok : Boolean =
            s.kRaw >= 1 and s.kRaw <= 20 and
            s.kSurviving >= 0 and s.nEliminated >= 0 and
            (s.kSurviving + s.nEliminated == s.kRaw) and
            (s.forcedWinnerValid == 0 or s.forcedWinnerValid == 1) and
            (s.gpuSkipped == 0 or s.gpuSkipped == 1) and
            (s.kSurviving != 0 or s.forcedWinnerValid == 0) and
            (s.kSurviving < 2 or s.forcedWinnerValid == 0) and
            (s.gpuSkipped == 0 or (s.kSurviving == 0 or (s.kSurviving == 1 and s.forcedWinnerValid == 1)));
    }

    part admittedSymbolicPruneUniqueZeroGpu : SymbolicPruneContract {
        attribute :>> kRaw = 4;
        attribute :>> kSurviving = 1;
        attribute :>> nEliminated = 3;
        attribute :>> nDredTainted = 2;
        attribute :>> forcedWinnerValid = 1;
        attribute :>> gpuSkipped = 1;
    }

    part rejectedSymbolicPruneSkipGpuAmbiguous : SymbolicPruneContract {
        attribute :>> kRaw = 4;
        attribute :>> kSurviving = 2;
        attribute :>> nEliminated = 2;
        attribute :>> nDredTainted = 0;
        attribute :>> forcedWinnerValid = 0;
        attribute :>> gpuSkipped = 1; // MUTANT_IDWR_PRUNE_SKIP_GPU_WHILE_AMBIGUOUS
    }

    part rejectedSymbolicPruneDropConservation : SymbolicPruneContract {
        attribute :>> kRaw = 4;
        attribute :>> kSurviving = 2;
        attribute :>> nEliminated = 1; // MUTANT_IDWR_PRUNE_DROP_CANDIDATE_CONSERVATION
        attribute :>> nDredTainted = 0;
        attribute :>> forcedWinnerValid = 0;
        attribute :>> gpuSkipped = 0;
    }

    requirement <'REQ-IDWR-14'> trueFanoutDeterministicFanoutAndNestedAmbO1Vram {
        doc /* Actor-Fanout multi-core parallel engine fan-out MUST merge results in deterministic roster order (`orderedMerge == 1`) with 0-ULP parity; nested first-class Scheme `epistemic-amb` continuation backtracking MUST bound live GPU SSM slots `<= 2` (O(1) VRAM) at arbitrary nesting depth and verify cryptographic `h_spine` on every Tier-3 Cartridge rewind. */
    }

    part def FanoutAmbContract {
        attribute nWorkers : Integer;
        attribute orderedMerge : Integer;
        attribute ambDepth : Integer;
        attribute liveSsmSlots : Integer;
        attribute maxSsmBudget : Integer;
        attribute cartSpineVerified : Integer;
    }

    calc def FanoutAmbAdmitted {
        in a : FanoutAmbContract;
        return ok : Boolean =
            a.nWorkers >= 1 and a.nWorkers <= 64 and
            a.orderedMerge == 1 and
            a.ambDepth >= 1 and a.ambDepth <= 32 and
            a.maxSsmBudget >= 1 and a.maxSsmBudget <= 2 and
            a.liveSsmSlots <= a.maxSsmBudget and
            a.cartSpineVerified == 1;
    }

    part admittedFanout4CoreNestedAmb : FanoutAmbContract {
        attribute :>> nWorkers = 4;
        attribute :>> orderedMerge = 1;
        attribute :>> ambDepth = 2;
        attribute :>> liveSsmSlots = 2;
        attribute :>> maxSsmBudget = 2;
        attribute :>> cartSpineVerified = 1;
    }

    part rejectedFanoutUnorderedParallelMerge : FanoutAmbContract {
        attribute :>> nWorkers = 4;
        attribute :>> orderedMerge = 0; // MUTANT_IDWR_FANOUT_UNORDERED_PARALLEL_MERGE
        attribute :>> ambDepth = 2;
        attribute :>> liveSsmSlots = 2;
        attribute :>> maxSsmBudget = 2;
        attribute :>> cartSpineVerified = 1;
    }

    part rejectedAmbExceedO1SsmDepth : FanoutAmbContract {
        attribute :>> nWorkers = 4;
        attribute :>> orderedMerge = 1;
        attribute :>> ambDepth = 3;
        attribute :>> liveSsmSlots = 3; // MUTANT_IDWR_AMB_EXCEED_O1_SSM_DEPTH
        attribute :>> maxSsmBudget = 2;
        attribute :>> cartSpineVerified = 1;
    }

    requirement <'REQ-IDWR-15'> actorMailboxCoalescingAndTenantIsolation {
        doc /* Actor-Fanout `idwr-mesh-actor` mailbox coalescing onto `EMMU Multi-Fork` MUST strictly batch ONLY same-scope, same-tenant-domain requests (`sameScope == 1 and sameDomain == 1`), bound batch width `batchM <= maxBatchM <= 16`, and conserve 1:1 replies (`replyCount == batchM`). */
    }

    part def ActorCoalesceContract {
        attribute batchM : Integer;
        attribute sameScope : Integer;
        attribute sameDomain : Integer;
        attribute maxBatchM : Integer;
        attribute replyCount : Integer;
    }

    calc def ActorCoalesceAdmitted {
        in c : ActorCoalesceContract;
        return ok : Boolean =
            c.maxBatchM >= 1 and c.maxBatchM <= 16 and
            c.batchM >= 1 and c.batchM <= c.maxBatchM and
            c.sameScope == 1 and
            c.sameDomain == 1 and
            c.replyCount == c.batchM;
    }

    part admittedActorCoalesce4SameTenant : ActorCoalesceContract {
        attribute :>> batchM = 4;
        attribute :>> sameScope = 1;
        attribute :>> sameDomain = 1;
        attribute :>> maxBatchM = 8;
        attribute :>> replyCount = 4;
    }

    part rejectedActorCoalesceCrossTenant : ActorCoalesceContract {
        attribute :>> batchM = 4;
        attribute :>> sameScope = 1;
        attribute :>> sameDomain = 0; // MUTANT_IDWR_ACTOR_COALESCE_CROSS_TENANT
        attribute :>> maxBatchM = 8;
        attribute :>> replyCount = 4;
    }

    part rejectedActorDropCoalescedReply : ActorCoalesceContract {
        attribute :>> batchM = 4;
        attribute :>> sameScope = 1;
        attribute :>> sameDomain = 1;
        attribute :>> maxBatchM = 8;
        attribute :>> replyCount = 3; // MUTANT_IDWR_ACTOR_DROP_COALESCED_REPLY
    }

    requirement <'REQ-IDWR-16'> multiOracleFormalConsensusAndMemTreeConsolidation {
        doc /* Self-learning `EMMU-MemTree` episodic consolidation MUST require unanimous formal multi-oracle consensus (`allPassed == 1` across `clang` + `cbmc --z3` + `sysml`), strict same-tenant isolation (`reqDomain == targetDomain`), cryptographic integrity sealing (`digestSealed == 1`), and atomic persistence (`atomicCommit == 1`). */
    }

    part def MultiOracleConsolidateContract {
        attribute nOracles : Integer;
        attribute allPassed : Integer;
        attribute reqDomain : Integer;
        attribute targetDomain : Integer;
        attribute digestSealed : Integer;
        attribute atomicCommit : Integer;
    }

    calc def MultiOracleConsolidateAdmitted {
        in m : MultiOracleConsolidateContract;
        return ok : Boolean =
            m.nOracles >= 1 and m.nOracles <= 16 and
            m.allPassed == 1 and
            m.reqDomain > 0 and m.targetDomain > 0 and
            m.reqDomain == m.targetDomain and
            m.digestSealed == 1 and
            m.atomicCommit == 1;
    }

    part admittedMultiOracleClangCbmcConsolidate : MultiOracleConsolidateContract {
        attribute :>> nOracles = 2;
        attribute :>> allPassed = 1;
        attribute :>> reqDomain = 42;
        attribute :>> targetDomain = 42;
        attribute :>> digestSealed = 1;
        attribute :>> atomicCommit = 1;
    }

    part rejectedConsolidateUnverifiedPatch : MultiOracleConsolidateContract {
        attribute :>> nOracles = 2;
        attribute :>> allPassed = 0; // MUTANT_IDWR_CONSOLIDATE_UNVERIFIED_PATCH
        attribute :>> reqDomain = 42;
        attribute :>> targetDomain = 42;
        attribute :>> digestSealed = 1;
        attribute :>> atomicCommit = 1;
    }

    part rejectedConsolidateCrossTenantMem : MultiOracleConsolidateContract {
        attribute :>> nOracles = 2;
        attribute :>> allPassed = 1;
        attribute :>> reqDomain = 42;
        attribute :>> targetDomain = 999; // MUTANT_IDWR_CONSOLIDATE_CROSS_TENANT_MEM
        attribute :>> digestSealed = 1;
        attribute :>> atomicCommit = 1;
    }

    requirement def <'REQ-IDWR-17'> TriPlaneAtomicRewindSoundness {
        doc /* Tri-plane epistemic-amb transactions MUST keep Neural PackStore (zero-syscall non-retracted), multi-file Disk Workspace (exact commit/rollback digests), and Symbolic CDCL clauses (monotone) strictly coherent. */
    }

    part def TriPlaneTxContract {
        attribute txCommitted : Integer;
        attribute allOraclesPassed : Integer;
        attribute packRestoreSyscalls : Integer;
        attribute packDomainMatched : Integer;
        attribute packRetracted : Integer;
        attribute filesMutated : Integer;
        attribute filesDigestExact : Integer;
        attribute cdclClausesBefore : Integer;
        attribute cdclClausesAfter : Integer;
    }

    calc def TriPlaneTxAdmitted {
        in tx : TriPlaneTxContract;
        return ok : Boolean =
            tx.filesMutated >= 1 and tx.filesMutated <= 64 and
            tx.packDomainMatched == 1 and
            tx.packRetracted == 0 and
            tx.cdclClausesAfter >= tx.cdclClausesBefore and
            tx.filesDigestExact == tx.filesMutated and
            ((tx.txCommitted == 1 and tx.allOraclesPassed == 1) or
             (tx.txCommitted == 0 and tx.packRestoreSyscalls == 0));
    }

    part admittedTriPlaneAtomicRollback : TriPlaneTxContract {
        attribute :>> txCommitted = 0;
        attribute :>> allOraclesPassed = 0;
        attribute :>> packRestoreSyscalls = 0;
        attribute :>> packDomainMatched = 1;
        attribute :>> packRetracted = 0;
        attribute :>> filesMutated = 3;
        attribute :>> filesDigestExact = 3;
        attribute :>> cdclClausesBefore = 1;
        attribute :>> cdclClausesAfter = 2;
    }

    part rejectedTxSplitBrainRollback : TriPlaneTxContract {
        attribute :>> txCommitted = 0;
        attribute :>> allOraclesPassed = 0;
        attribute :>> packRestoreSyscalls = 0;
        attribute :>> packDomainMatched = 1;
        attribute :>> packRetracted = 0;
        attribute :>> filesMutated = 3;
        attribute :>> filesDigestExact = 2; // MUTANT_IDWR_TX_SPLIT_BRAIN_ROLLBACK
        attribute :>> cdclClausesBefore = 1;
        attribute :>> cdclClausesAfter = 2;
    }

    part rejectedTxPackRetractedRewind : TriPlaneTxContract {
        attribute :>> txCommitted = 0;
        attribute :>> allOraclesPassed = 0;
        attribute :>> packRestoreSyscalls = 0;
        attribute :>> packDomainMatched = 1;
        attribute :>> packRetracted = 1; // MUTANT_IDWR_TX_PACK_RETRACTED_REWIND
        attribute :>> filesMutated = 3;
        attribute :>> filesDigestExact = 3;
        attribute :>> cdclClausesBefore = 1;
        attribute :>> cdclClausesAfter = 2;
    }

    requirement def <'REQ-IDWR-18'> ResidencyAndNestedCoEvoSoundness {
        doc /* Multi-model residency MUST stay within Metal working-set bounds (5 GB OS floor) and nested depth-2+ spec-code savepoints MUST unwind cleanly without leaking files or frames. */
    }

    part def ResidencyNestedCoEvoContract {
        attribute metalWorkingSetMb : Integer;
        attribute osFloorMb : Integer;
        attribute activeResidentMb : Integer;
        attribute nestedDepth : Integer;
        attribute savepointDepthAfter : Integer;
        attribute crossLayerFilesExact : Integer;
        attribute crossLayerFilesMutated : Integer;
        attribute remoteRpcIsolated : Integer;
    }

    calc def ResidencyNestedCoEvoAdmitted {
        in c : ResidencyNestedCoEvoContract;
        return ok : Boolean =
            c.metalWorkingSetMb >= 4096 and c.osFloorMb >= 5120 and
            c.remoteRpcIsolated >= 0 and c.remoteRpcIsolated <= 1 and
            c.activeResidentMb >= 1 and c.activeResidentMb <= c.metalWorkingSetMb and
            c.nestedDepth >= 1 and c.nestedDepth <= 8 and
            c.savepointDepthAfter < c.nestedDepth and
            c.crossLayerFilesMutated >= 1 and c.crossLayerFilesMutated <= 64 and
            c.crossLayerFilesExact == c.crossLayerFilesMutated;
    }

    part admitted32GbCoResidentNestedCoEvo : ResidencyNestedCoEvoContract {
        attribute :>> metalWorkingSetMb = 25559;
        attribute :>> osFloorMb = 5120;
        attribute :>> activeResidentMb = 16764;
        attribute :>> nestedDepth = 2;
        attribute :>> savepointDepthAfter = 0;
        attribute :>> crossLayerFilesExact = 3;
        attribute :>> crossLayerFilesMutated = 3;
        attribute :>> remoteRpcIsolated = 1;
    }

    part rejectedResidencyOverflow32Gb : ResidencyNestedCoEvoContract {
        attribute :>> metalWorkingSetMb = 25559;
        attribute :>> osFloorMb = 5120;
        attribute :>> activeResidentMb = 34044; // MUTANT_IDWR_RESIDENCY_OVERFLOW_WORKING_SET
        attribute :>> nestedDepth = 2;
        attribute :>> savepointDepthAfter = 0;
        attribute :>> crossLayerFilesExact = 3;
        attribute :>> crossLayerFilesMutated = 3;
        attribute :>> remoteRpcIsolated = 0;
    }

    part rejectedNestedSavepointLeak : ResidencyNestedCoEvoContract {
        attribute :>> metalWorkingSetMb = 25559;
        attribute :>> osFloorMb = 5120;
        attribute :>> activeResidentMb = 16764;
        attribute :>> nestedDepth = 2;
        attribute :>> savepointDepthAfter = 2; // MUTANT_IDWR_NESTED_SAVEPOINT_LEAK
        attribute :>> crossLayerFilesExact = 2;
        attribute :>> crossLayerFilesMutated = 3;
        attribute :>> remoteRpcIsolated = 1;
    }

    calc def Audit {
        return ok : Boolean =
            OptionTreeWaveAdmitted(admittedBatched12Opt48NodeWave) and
            ParasiticProbeAdmitted(admittedParasiticL12HaltProbe) and
            FiveLaneGovernorAdmitted(admittedFiveLaneNominalAndPressureCollapse) and
            FusedGatherWvFoldAdmitted(admittedFusedGatherWvFold6880B) and
            HierarchicalTreeAdmitted(admittedHier512Depth3Beam2) and
            MemTreeAndBacktrackAdmitted(admittedMemTreeAndO1Backtrack) and
            SymbolicPruneAdmitted(admittedSymbolicPruneUniqueZeroGpu) and
            FanoutAmbAdmitted(admittedFanout4CoreNestedAmb) and
            ActorCoalesceAdmitted(admittedActorCoalesce4SameTenant) and
            MultiOracleConsolidateAdmitted(admittedMultiOracleClangCbmcConsolidate) and
            TriPlaneTxAdmitted(admittedTriPlaneAtomicRollback) and
            ResidencyNestedCoEvoAdmitted(admitted32GbCoResidentNestedCoEvo) and
            not OptionTreeWaveAdmitted(rejectedTreeCrossOptionLeak) and
            not OptionTreeWaveAdmitted(rejectedTreeExceeds64Nodes) and
            not ParasiticProbeAdmitted(rejectedParasiticLoadsExtraBackbone) and
            not ParasiticProbeAdmitted(rejectedParasiticHaltBelowTau) and
            not FiveLaneGovernorAdmitted(rejectedFiveLaneIgnoresHostPressure) and
            not FiveLaneGovernorAdmitted(rejectedFiveLaneAmxChunkOob) and
            not FiveLaneGovernorAdmitted(rejectedFiveLaneSpecTreeOob) and
            not FiveLaneGovernorAdmitted(rejectedFiveLanePrefetchOob) and
            not FusedGatherWvFoldAdmitted(rejectedFusedGatherRunsWvGemm) and
            not FusedGatherWvFoldAdmitted(rejectedFusedGatherAllocatesQkvDram) and
            not FusedGatherWvFoldAdmitted(rejectedFusedGatherTerminalRowOob) and
            not FusedGatherWvFoldAdmitted(rejectedFusedGatherSramOver16KiB) and
            not HierarchicalTreeAdmitted(rejectedHierDropOpt0Slot) and
            not HierarchicalTreeAdmitted(rejectedHierUnbalancedBeam2Prior) and
            not MemTreeAndBacktrackAdmitted(rejectedMemTreeCrossTenantLeak) and
            not MemTreeAndBacktrackAdmitted(rejectedBacktrackExceedO1Ssm) and
            not SymbolicPruneAdmitted(rejectedSymbolicPruneSkipGpuAmbiguous) and
            not SymbolicPruneAdmitted(rejectedSymbolicPruneDropConservation) and
            not FanoutAmbAdmitted(rejectedFanoutUnorderedParallelMerge) and
            not FanoutAmbAdmitted(rejectedAmbExceedO1SsmDepth) and
            not ActorCoalesceAdmitted(rejectedActorCoalesceCrossTenant) and
            not ActorCoalesceAdmitted(rejectedActorDropCoalescedReply) and
            not MultiOracleConsolidateAdmitted(rejectedConsolidateUnverifiedPatch) and
            not MultiOracleConsolidateAdmitted(rejectedConsolidateCrossTenantMem) and
            not TriPlaneTxAdmitted(rejectedTxSplitBrainRollback) and
            not TriPlaneTxAdmitted(rejectedTxPackRetractedRewind) and
            not ResidencyNestedCoEvoAdmitted(rejectedResidencyOverflow32Gb) and
            not ResidencyNestedCoEvoAdmitted(rejectedNestedSavepointLeak);
    }
}
