// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Adversarial Architecture Contract:
//   Thought-Graph-AST (`:gerbil-parser` Public Surface: `LanguageLoader.`,
//   `ThoughtGraphUnparserPolicy.`, Zero-CST `fold-graph`, Multi-Hop Transitive
//   `graph-query-lineage?`, UTF-8 Byte-Exact `apply-span-edits/verified`,
//   60-Bit Conformal `ASCENT` CEGAR Closed Loop, Ternary `WY-Fold` with
//   `Short-Conv1D` Ring Restoration, & Double-Barrier `think-trap` / `L2->L0` Gate)
//   + `Super32` Exact Outward Interval Pruning + Huawei Ascend DaVinci Ping-Pong
//   `UB -> Dense Cube` Asymmetric `J/VCA` Lowering + `4B -> 26B` `<= 2 KB`
//   Proof-Carrying Certified Lemma Capsule & Tier-C `2 * eps_hw` Margin Firewall.

package KontinuumThoughtGraphAstSuper32AscendPacking {
    private import ScalarValues::*;

    requirement <'REQ-TGASA-1'> ThoughtGraphAstCoarseSpineAndDisjointHoleRefineReq {
        doc /* Deep `<think>` execution MAY compile a `:gerbil-parser` LR(1)
             * `ThoughtGraphAST` skeleton (`H_spine` interfaces + typed holes
             * `h_i` + explicit dependency edges) at `< 50 us` CPU-GPU overlapped
             * latency (`0` prose preamble tax), projecting solved lemmas via
             * zero-CST `fold-graph` directly into 60-bit epoch-fenced `ASCENT`
             * conformal facts, launching concurrent `M-Cone` hole refinements
             * ONLY across pairwise disjoint cones (`Indep(h_i, h_j)`), condensing
             * certified subgoals via ternary `WY-Fold` (`S_c, R_c^conv, T_c^emuu`),
             * gating `</think>` closure & `L0` graduation on BOTH `think-trap`
             * Triple-Barrier and `ASCENT` Conformal Risk, and preserving clean
             * prefix + causally-orthogonal suffix via 6-Guard Incremental CST `R0`. */
    }

    requirement <'REQ-TGASA-2'> Super32OutwardIntervalZeroFalseNegativeAndMu2Req {
        doc /* Attention pruning over AST-scoped KV frames SHALL use directed
             * outward-rounded FP16 `[K_min, K_max]` interval upper bounds
             * (`0` false negatives on antithetic `+S / -S` symbolic guard pairs,
             * preserving 100% sink and local window blocks) paired with
             * Axiom I+ post-softcap second-order log-mass `mu_C^(2)` on
             * condensed `H_dirty` spans. */
    }

    requirement <'REQ-TGASA-3'> AscendPingPongUbDenseCubePackingAndJvcaKneeReq {
        doc /* On Huawei Ascend DaVinci (`Cube / Vector / 256 KiB UB`), narrow
             * decode waves below the `J/VCA` wakeup-amortization knee
             * (`effQueryRows < 16`, `cubePowerMw > activeThermalCapMw`, or
             * `not cubeBeatsVectorOnBothUjAndUs`) SHALL route to `Vector/UB`;
             * waves above the knee (`effQueryRows >= 16` with `WY-Fold` L1-spine
             * residency and `cubeBeatsVectorOnBothUjAndUs`) SHALL gather surviving
             * `Super32` / `H_spine` spans into contiguous `16x16`-aligned dense
             * tiles inside 2-bank Ping-Pong UB (`cubeReadBank != vectorWriteBank`,
             * `ubTotalKiB <= 256`, `activePowerMw <= 35000`). */
    }

    requirement <'REQ-TGASA-4'> CrossModel2KbCertifiedLemmaCapsuleAndTierCMarginReq {
        doc /* Cross-session and heterogeneous cross-model (`4B -> 26B`) reasoning
             * migration SHALL serialize ONLY proof-carrying Certified Lemma Capsules
             * `(X_lemma, F_ASCENT*)` strictly `<= 2048` bytes and `<= 1024` IB bits
             * (zero raw KV tensors, zero dirty CoT leakage), independently verified
             * on the target via keyed 60-bit MAC, spec digest, lineage epoch,
             * Open-World `CompletenessWitness`, `!OOD`, target `ASCENT` `R^LCB <= tau_cert`,
             * and Tier-C cross-silicon margin `minMarginMilli > 2 * eps_hw` for
             * zero-re-reasoning bypass (falling back to 1-wave tie-reanchor audit
             * whenever `0 <= minMarginMilli <= 2 * eps_hw`). */
    }

    requirement <'REQ-TGASA-5'> DecodeEngineTransducerAbPackstoreAndCoalescedSpeculativeVerifyReq {
        doc /* Inside `Runtime.Decode`, the per-step non-blocking epistemic decode
             * transducer SHALL trap clause boundaries in O(1) via `defregion-plan`
             * (`0` mid-token CST/Datalog overhead, `'r1-hard-certified` forced prefix),
             * persist Certified Lemma Capsules across crash-atomic alternating A/B
             * `PackStore` superblocks with Castagnoli `CRC32C` torn-write fallback
             * and 9-gate re-verification (`0` persisted closure pointers), and coalesce
             * `4B -> 26B` speculative draft capsules into 3 queues: `0` target KV touch
             * on rejected slots, `<= 1` batched `PingPong-UB-Packed-Cube` re-anchor wave
             * across all Tier-C tie-band slots, and `0` `26B` `<think>` waves on clear slots. */
    }

    requirement <'REQ-TGASA-6'> VsyncFrameBankTwoTierCowAndFwhtSharedCapsulePoolReq {
        doc /* Under 120Hz host co-existence (`8333 us` frame, `fg + bg <= 4000 us`,
             * `uiHeadroomUs >= 4333 us`), active foreground waves SHALL execute inside
             * `[800, 1500] us` micro-quanta (or `0 us` on 5-lane FWHT shared A/B capsule
             * L0 hit with `d_FWHT <= trustRadius <= 16` and `specComplete`), background
             * speculative batches SHALL receive `0 us` whenever foreground waits or host
             * pressure is non-zero, parked SRFI-226 continuations SHALL stay within
             * `<= 4` slots and `<= 1024 KiB`, subgoal explorations with `depth > 16`
             * SHALL promote to Tier-2 CoW scratch slabs capping Tier-1 SLC `<= 24576 KiB`,
             * and counterexamples at distance `delta >= 1` SHALL shrink `trustRadius`
             * monotonically below `delta` while blocking `intent-open` silent commits. */
    }

    requirement <'REQ-TGASA-7'> SuperByzantineCrossSiliconTierCCapsuleCrdtMeshReq {
        doc /* Distributed and heterogeneous cross-silicon (`Ascend FP16 <-> GPU BF16 <-> UMA`)
             * capsule gossip SHALL ignore 100% of `peerVotes` (`0` consensus rounds), clamp
             * E-core verification strictly to `<= 500 us/frame` (`fg + verify <= 4000 us`,
             * `vsyncHeadroomUs >= 4333 us`), enforce capability confinement and monotonic
             * 44-bit revocation epochs, avoid false slashing on honest cross-silicon FP16
             * reduction drift (`logitDriftMilli <= twoEpsHwMilli`), and merge bitsets via
             * associative/commutative/idempotent `still` CRDT join. */
    }

    requirement <'REQ-TGASA-8'> UnifiedDecodeEngineFourTierLifecycleAndSpinExcisionReq {
        doc /* Inside `EpistemicDecodeOrchestrator.` (`epistemic-decode-run!`),
             * `SpanOracleIface` checkpoints SHALL advance strictly on committed
             * causal tokens (`lookaheadMutatesOracle == false`), intermediate
             * coalesced `sync-prefix-fn` chunks SHALL execute with `runLmhead == 0`,
             * 60-bit Conformal `ASCENT` fixpoint SHALL inject Tier-0 `"</think>\n\n"`
             * excising 100% of post-convergence spin waves (`spinWavesEmitted == 0`),
             * `intent-open` Tier-L0 hits SHALL be blocked by the Autonomy Firewall,
             * and coupled 44-bit mesh epoch + FWHT causal-cone revocation SHALL leave
             * zero stale Tier-L0 hits (`staleL0HitsAfterRevoke == 0`). */
    }

    requirement <'REQ-TGASA-9'> ZeroCopyCxlRdmaCapsuleDescriptorRingReq {
        doc /* Intra-rack CXL 3.0 coherent shared-memory and cross-rack RoCEv2
             * one-sided `RDMA_WRITE_WITH_IMM` capsule rings SHALL stage exact
             * `376 B` binary descriptors (`64 B` header + `276 B` inline capsule
             * + `32 B` `RFC-5869 HKDF-SHA256` AEAD tag + `4 B` `CRC32C`) inside
             * `512 B` (`4 x 128 B` cache-line) immortal `StillByteRingSlab.` slots
             * with `0` user-space bounce copies and `0 B` movable-heap allocation,
             * committing payload + MAC + CRC32C before release-fenced wraparound
             * phase-bit flip, gating RoCEv2 TX by pre-posted RQ credits (`0` RNR
             * overrun drops), enforcing MAC replay & tenant burn-lease firewalls,
             * and draining all in-flight slots on quiescent close with `0` orphans
             * and `0` post-close Use-After-Free accesses (`vsyncHeadroomUs >= 4333`). */
    }

    part def ThoughtGraphAstEpisodeContract {
        attribute lrCheckpointLatencyUs : Integer;
        attribute spineAcyclicAndTyped : Boolean;
        attribute parallelHolesDisjoint : Boolean;
        attribute utf8ByteExactSpanEdits : Boolean;
        attribute transitiveDagLineageChecked : Boolean;
        attribute foldGraphEpochFencedAscentBridge : Boolean;
        attribute ternaryConvRingRestoredOnWyFold : Boolean;
        attribute doubleBarrierTrapAndConformalL0Gate : Boolean;
        attribute culpritRepairPreservesCleanPrefixSuffixR0 : Boolean;
        attribute sixGuardMarlinCstReceiptValid : Boolean;
    }

    part def Super32Axiom1KernelContract {
        attribute outwardDirectedFp16Rounding : Boolean;
        attribute sinkAndLocalBlocksPinned : Boolean;
        attribute heuristicMeanPoolDropAllowed : Boolean;
        attribute postSoftcapSecondOrderCumulant : Boolean;
    }

    part def AscendUbCubePackingContract {
        attribute effQueryRows : Integer;
        attribute routedToCube : Boolean;
        attribute ubSurvivorsPackedDense16x16 : Boolean;
        attribute cubeBeatsVectorOnBothUjAndUs : Boolean;
        attribute cubeReadBank : Integer;
        attribute vectorWriteBank : Integer;
        attribute ubUsedKiB : Integer;
        attribute activePowerMw : Integer;
        attribute thermalCapMw : Integer;
    }

    part def CrossModelLemmaCapsuleContract {
        attribute byteSize : Integer;
        attribute ibUpperBits : Integer;
        attribute keyedMacVerified : Boolean;
        attribute specDigestMatched : Boolean;
        attribute lineageEpochMatched : Boolean;
        attribute completenessAndNoOod : Boolean;
        attribute targetAscentRiskMilli : Integer;
        attribute tauCertMilli : Integer;
        attribute minMarginMilli : Integer;
        attribute twoEpsHwMilli : Integer;
        attribute zeroReReasoningBypass : Boolean;
    }

    calc def ThoughtGraphAstAdmitted {
        in g : ThoughtGraphAstEpisodeContract;
        return ok : Boolean =
            (g.lrCheckpointLatencyUs <= 50) and
            g.spineAcyclicAndTyped and
            g.parallelHolesDisjoint and
            g.utf8ByteExactSpanEdits and
            g.transitiveDagLineageChecked and
            g.foldGraphEpochFencedAscentBridge and
            g.ternaryConvRingRestoredOnWyFold and
            g.doubleBarrierTrapAndConformalL0Gate and
            ((not g.culpritRepairPreservesCleanPrefixSuffixR0) or
             g.sixGuardMarlinCstReceiptValid);
    }

    calc def Super32Axiom1Admitted {
        in s : Super32Axiom1KernelContract;
        return ok : Boolean =
            s.outwardDirectedFp16Rounding and
            s.sinkAndLocalBlocksPinned and
            (not s.heuristicMeanPoolDropAllowed) and
            s.postSoftcapSecondOrderCumulant;
    }

    calc def AscendUbCubeAdmitted {
        in a : AscendUbCubePackingContract;
        return ok : Boolean =
            (a.ubUsedKiB <= 256) and
            (a.activePowerMw <= a.thermalCapMw) and
            (a.thermalCapMw <= 35000) and
            (a.cubeReadBank != a.vectorWriteBank) and
            ((not a.routedToCube) or
             ((a.effQueryRows >= 16) and
              a.ubSurvivorsPackedDense16x16 and
              a.cubeBeatsVectorOnBothUjAndUs));
    }

    calc def CrossModelCapsuleAdmitted {
        in c : CrossModelLemmaCapsuleContract;
        return ok : Boolean =
            (c.byteSize > 0) and
            (c.byteSize <= 2048) and
            (c.ibUpperBits <= 1024) and
            c.keyedMacVerified and
            c.specDigestMatched and
            c.lineageEpochMatched and
            c.completenessAndNoOod and
            (c.targetAscentRiskMilli <= c.tauCertMilli) and
            (c.minMarginMilli >= 0) and
            ((not c.zeroReReasoningBypass) or
             (c.minMarginMilli > c.twoEpsHwMilli));
    }

    part def EngineTransducerPackstoreSpecBatchContract {
        attribute nonBlockingClauseBoundaryTrap : Boolean;
        attribute abSuperblockCrc32cFallbackVerified : Boolean;
        attribute zeroPersistedClosurePointers : Boolean;
        attribute rejectedSlotsTouchZeroTargetKv : Boolean;
        attribute tieBandVerifyWaves : Integer;
        attribute clearSlotsReReasoningWaves : Integer;
    }

    calc def EngineTransducerPackstoreSpecBatchAdmitted {
        in e : EngineTransducerPackstoreSpecBatchContract;
        return ok : Boolean =
            e.nonBlockingClauseBoundaryTrap and
            e.abSuperblockCrc32cFallbackVerified and
            e.zeroPersistedClosurePointers and
            e.rejectedSlotsTouchZeroTargetKv and
            (e.tieBandVerifyWaves >= 0) and
            (e.tieBandVerifyWaves <= 1) and
            (e.clearSlotsReReasoningWaves == 0);
    }

    part def VsyncFrameBatchFwhtPoolContract {
        attribute sliceDurationUs : Integer;
        attribute fgPlusBgFrameUs : Integer;
        attribute uiHeadroomUs : Integer;
        attribute bgGrantedUnderFgOrPressureUs : Integer;
        attribute parkedSrfi226Slots : Integer;
        attribute parkedArenaKiB : Integer;
        attribute tier1SlcKiB : Integer;
        attribute exploreDepth : Integer;
        attribute promotedToCowScratch : Boolean;
        attribute fwhtTrustRadius : Integer;
        attribute intentOpenSilentCommitAllowed : Boolean;
    }

    calc def VsyncFrameBatchFwhtPoolAdmitted {
        in v : VsyncFrameBatchFwhtPoolContract;
        return ok : Boolean =
            ((v.sliceDurationUs == 0) or
             ((v.sliceDurationUs >= 800) and (v.sliceDurationUs <= 1500))) and
            (v.fgPlusBgFrameUs <= 4000) and
            (v.uiHeadroomUs >= 4333) and
            (v.bgGrantedUnderFgOrPressureUs == 0) and
            (v.parkedSrfi226Slots <= 4) and
            (v.parkedArenaKiB <= 1024) and
            (v.tier1SlcKiB <= 24576) and
            ((v.exploreDepth <= 16) or v.promotedToCowScratch) and
            (v.fwhtTrustRadius >= 0) and
            (v.fwhtTrustRadius <= 16) and
            (not v.intentOpenSilentCommitAllowed);
    }

    part def SuperByzantineCapsuleMeshContract {
        attribute peerVotesIgnored : Boolean;
        attribute frameVerifyUs : Integer;
        attribute fgPlusVerifyUs : Integer;
        attribute vsyncHeadroomUs : Integer;
        attribute capConfinedAndEpochFresh : Boolean;
        attribute logitDriftMilli : Integer;
        attribute twoEpsHwMilli : Integer;
        attribute honestTieSlashed : Boolean;
        attribute consensusRttRounds : Integer;
    }

    calc def SuperByzantineCapsuleMeshAdmitted {
        in m : SuperByzantineCapsuleMeshContract;
        return ok : Boolean =
            m.peerVotesIgnored and
            (m.frameVerifyUs >= 0) and
            (m.frameVerifyUs <= 500) and
            (m.fgPlusVerifyUs <= 4000) and
            (m.vsyncHeadroomUs >= 4333) and
            m.capConfinedAndEpochFresh and
            (m.logitDriftMilli >= 0) and
            (m.logitDriftMilli <= m.twoEpsHwMilli) and
            (not m.honestTieSlashed) and
            (m.consensusRttRounds == 0);
    }

    part def UnifiedDecodeEngineLifecycleContract {
        attribute lookaheadMutatesSpanOracle : Boolean;
        attribute intermediateSyncRunsLmHead : Boolean;
        attribute postConvergenceSpinWavesEmitted : Integer;
        attribute abPackstoreFallbackVerified : Boolean;
        attribute intentOpenTierL0TokensEmitted : Integer;
        attribute staleTierL0HitsAfterEpochConeRevoke : Integer;
        attribute vsyncDroppedFrames : Integer;
        attribute peakTier1SlcKiB : Integer;
    }

    calc def UnifiedDecodeEngineLifecycleAdmitted {
        in u : UnifiedDecodeEngineLifecycleContract;
        return ok : Boolean =
            (not u.lookaheadMutatesSpanOracle) and
            (not u.intermediateSyncRunsLmHead) and
            (u.postConvergenceSpinWavesEmitted == 0) and
            u.abPackstoreFallbackVerified and
            (u.intentOpenTierL0TokensEmitted == 0) and
            (u.staleTierL0HitsAfterEpochConeRevoke == 0) and
            (u.vsyncDroppedFrames == 0) and
            (u.peakTier1SlcKiB <= 24576);
    }

    part def ZeroCopyCxlRdmaCapsuleRingContract {
        attribute wireDescriptorBytes : Integer;
        attribute stillSlotStrideBytes : Integer;
        attribute userspaceBounceCopies : Integer;
        attribute movableHeapBytesPerPkt : Integer;
        attribute phaseBitWraparoundFenceVerified : Boolean;
        attribute crc32cAndHkdfMacVerified : Boolean;
        attribute rqCreditsRemaining : Integer;
        attribute rnrOverrunDrops : Integer;
        attribute replayAndBurnLeaseEnforced : Boolean;
        attribute orphanInFlightAfterClose : Integer;
        attribute postCloseUafAccesses : Integer;
        attribute vsyncHeadroomUs : Integer;
    }

    calc def ZeroCopyCxlRdmaCapsuleRingAdmitted {
        in r : ZeroCopyCxlRdmaCapsuleRingContract;
        return ok : Boolean =
            (r.wireDescriptorBytes == 376) and
            (r.stillSlotStrideBytes == 512) and
            (r.userspaceBounceCopies == 0) and
            (r.movableHeapBytesPerPkt == 0) and
            r.phaseBitWraparoundFenceVerified and
            r.crc32cAndHkdfMacVerified and
            (r.rqCreditsRemaining >= 0) and
            (r.rnrOverrunDrops == 0) and
            r.replayAndBurnLeaseEnforced and
            (r.orphanInFlightAfterClose == 0) and
            (r.postCloseUafAccesses == 0) and
            (r.vsyncHeadroomUs >= 4333);
    }

    // --- Positive Admitted Witnesses (6) ---

    part admittedThoughtGraphAstParallelRepair : ThoughtGraphAstEpisodeContract {
        attribute :>> lrCheckpointLatencyUs = 38;
        attribute :>> spineAcyclicAndTyped = true;
        attribute :>> parallelHolesDisjoint = true;
        attribute :>> utf8ByteExactSpanEdits = true;
        attribute :>> transitiveDagLineageChecked = true;
        attribute :>> foldGraphEpochFencedAscentBridge = true;
        attribute :>> ternaryConvRingRestoredOnWyFold = true;
        attribute :>> doubleBarrierTrapAndConformalL0Gate = true;
        attribute :>> culpritRepairPreservesCleanPrefixSuffixR0 = true;
        attribute :>> sixGuardMarlinCstReceiptValid = true;
    }

    part admittedSuper32ExactIntervalAndMu2 : Super32Axiom1KernelContract {
        attribute :>> outwardDirectedFp16Rounding = true;
        attribute :>> sinkAndLocalBlocksPinned = true;
        attribute :>> heuristicMeanPoolDropAllowed = false;
        attribute :>> postSoftcapSecondOrderCumulant = true;
    }

    part admittedAscendNarrowDecodeOnVector : AscendUbCubePackingContract {
        attribute :>> effQueryRows = 16;
        attribute :>> routedToCube = false;
        attribute :>> ubSurvivorsPackedDense16x16 = false;
        attribute :>> cubeBeatsVectorOnBothUjAndUs = false;
        attribute :>> cubeReadBank = 0;
        attribute :>> vectorWriteBank = 1;
        attribute :>> ubUsedKiB = 152;
        attribute :>> activePowerMw = 9500;
        attribute :>> thermalCapMw = 35000;
    }

    part admittedAscendMconeWaveOnPingPongPackedCube : AscendUbCubePackingContract {
        attribute :>> effQueryRows = 48;
        attribute :>> routedToCube = true;
        attribute :>> ubSurvivorsPackedDense16x16 = true;
        attribute :>> cubeBeatsVectorOnBothUjAndUs = true;
        attribute :>> cubeReadBank = 1;
        attribute :>> vectorWriteBank = 0;
        attribute :>> ubUsedKiB = 152;
        attribute :>> activePowerMw = 31000;
        attribute :>> thermalCapMw = 35000;
    }

    part admittedCrossModel4BTo26BZeroReReasoningCapsule : CrossModelLemmaCapsuleContract {
        attribute :>> byteSize = 220;
        attribute :>> ibUpperBits = 192;
        attribute :>> keyedMacVerified = true;
        attribute :>> specDigestMatched = true;
        attribute :>> lineageEpochMatched = true;
        attribute :>> completenessAndNoOod = true;
        attribute :>> targetAscentRiskMilli = 42;
        attribute :>> tauCertMilli = 105;
        attribute :>> minMarginMilli = 52;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> zeroReReasoningBypass = true;
    }

    part admittedCrossModelTierCTieReanchorCapsule : CrossModelLemmaCapsuleContract {
        attribute :>> byteSize = 251;
        attribute :>> ibUpperBits = 256;
        attribute :>> keyedMacVerified = true;
        attribute :>> specDigestMatched = true;
        attribute :>> lineageEpochMatched = true;
        attribute :>> completenessAndNoOod = true;
        attribute :>> targetAscentRiskMilli = 42;
        attribute :>> tauCertMilli = 105;
        attribute :>> minMarginMilli = 18;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> zeroReReasoningBypass = false;
    }

    part admittedEngineTransducerAbPackstoreWarmL0 : EngineTransducerPackstoreSpecBatchContract {
        attribute :>> nonBlockingClauseBoundaryTrap = true;
        attribute :>> abSuperblockCrc32cFallbackVerified = true;
        attribute :>> zeroPersistedClosurePointers = true;
        attribute :>> rejectedSlotsTouchZeroTargetKv = true;
        attribute :>> tieBandVerifyWaves = 0;
        attribute :>> clearSlotsReReasoningWaves = 0;
    }

    part admittedCoalesced4BTo26BSpeculativeVerifyBatch : EngineTransducerPackstoreSpecBatchContract {
        attribute :>> nonBlockingClauseBoundaryTrap = true;
        attribute :>> abSuperblockCrc32cFallbackVerified = true;
        attribute :>> zeroPersistedClosurePointers = true;
        attribute :>> rejectedSlotsTouchZeroTargetKv = true;
        attribute :>> tieBandVerifyWaves = 1;
        attribute :>> clearSlotsReReasoningWaves = 0;
    }

    part admittedVsyncTwoTierCowPreemptiveFrameSlice : VsyncFrameBatchFwhtPoolContract {
        attribute :>> sliceDurationUs = 1200;
        attribute :>> fgPlusBgFrameUs = 3600;
        attribute :>> uiHeadroomUs = 4733;
        attribute :>> bgGrantedUnderFgOrPressureUs = 0;
        attribute :>> parkedSrfi226Slots = 3;
        attribute :>> parkedArenaKiB = 384;
        attribute :>> tier1SlcKiB = 23552;
        attribute :>> exploreDepth = 36;
        attribute :>> promotedToCowScratch = true;
        attribute :>> fwhtTrustRadius = 16;
        attribute :>> intentOpenSilentCommitAllowed = false;
    }

    part admittedFwhtSharedCapsuleL0ZeroGpuHit : VsyncFrameBatchFwhtPoolContract {
        attribute :>> sliceDurationUs = 0;
        attribute :>> fgPlusBgFrameUs = 1100;
        attribute :>> uiHeadroomUs = 7233;
        attribute :>> bgGrantedUnderFgOrPressureUs = 0;
        attribute :>> parkedSrfi226Slots = 0;
        attribute :>> parkedArenaKiB = 0;
        attribute :>> tier1SlcKiB = 15360;
        attribute :>> exploreDepth = 0;
        attribute :>> promotedToCowScratch = false;
        attribute :>> fwhtTrustRadius = 7;
        attribute :>> intentOpenSilentCommitAllowed = false;
    }

    part admittedSuperByzantineClearCrossSiliconL0Seed : SuperByzantineCapsuleMeshContract {
        attribute :>> peerVotesIgnored = true;
        attribute :>> frameVerifyUs = 40;
        attribute :>> fgPlusVerifyUs = 1240;
        attribute :>> vsyncHeadroomUs = 7093;
        attribute :>> capConfinedAndEpochFresh = true;
        attribute :>> logitDriftMilli = 14;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> honestTieSlashed = false;
        attribute :>> consensusRttRounds = 0;
    }

    part admittedSuperByzantineHonestTieBandNonSlashedReanchor : SuperByzantineCapsuleMeshContract {
        attribute :>> peerVotesIgnored = true;
        attribute :>> frameVerifyUs = 500;
        attribute :>> fgPlusVerifyUs = 1700;
        attribute :>> vsyncHeadroomUs = 6633;
        attribute :>> capConfinedAndEpochFresh = true;
        attribute :>> logitDriftMilli = 19;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> honestTieSlashed = false;
        attribute :>> consensusRttRounds = 0;
    }

    part admittedUnifiedColdTurnR1LazySyncAndSpinExcision : UnifiedDecodeEngineLifecycleContract {
        attribute :>> lookaheadMutatesSpanOracle = false;
        attribute :>> intermediateSyncRunsLmHead = false;
        attribute :>> postConvergenceSpinWavesEmitted = 0;
        attribute :>> abPackstoreFallbackVerified = true;
        attribute :>> intentOpenTierL0TokensEmitted = 0;
        attribute :>> staleTierL0HitsAfterEpochConeRevoke = 0;
        attribute :>> vsyncDroppedFrames = 0;
        attribute :>> peakTier1SlcKiB = 23552;
    }

    part admittedUnifiedWarmCrossSiliconFwhtL0ZeroGpuTurn : UnifiedDecodeEngineLifecycleContract {
        attribute :>> lookaheadMutatesSpanOracle = false;
        attribute :>> intermediateSyncRunsLmHead = false;
        attribute :>> postConvergenceSpinWavesEmitted = 0;
        attribute :>> abPackstoreFallbackVerified = true;
        attribute :>> intentOpenTierL0TokensEmitted = 0;
        attribute :>> staleTierL0HitsAfterEpochConeRevoke = 0;
        attribute :>> vsyncDroppedFrames = 0;
        attribute :>> peakTier1SlcKiB = 15360;
    }

    // --- Rejected Red-Team Adversarial Negative Mutants (17) ---

    part rejectedOverlappingParallelThoughtHoles : ThoughtGraphAstEpisodeContract {
        attribute :>> lrCheckpointLatencyUs = 35;
        attribute :>> spineAcyclicAndTyped = true;
        attribute :>> parallelHolesDisjoint = false;
        attribute :>> utf8ByteExactSpanEdits = true;
        attribute :>> transitiveDagLineageChecked = true;
        attribute :>> foldGraphEpochFencedAscentBridge = true;
        attribute :>> ternaryConvRingRestoredOnWyFold = true;
        attribute :>> doubleBarrierTrapAndConformalL0Gate = true;
        attribute :>> culpritRepairPreservesCleanPrefixSuffixR0 = false;
        attribute :>> sixGuardMarlinCstReceiptValid = true;
    }

    part rejectedStaleUnfencedSuffixR0Splice : ThoughtGraphAstEpisodeContract {
        attribute :>> lrCheckpointLatencyUs = 35;
        attribute :>> spineAcyclicAndTyped = true;
        attribute :>> parallelHolesDisjoint = true;
        attribute :>> utf8ByteExactSpanEdits = true;
        attribute :>> transitiveDagLineageChecked = true;
        attribute :>> foldGraphEpochFencedAscentBridge = true;
        attribute :>> ternaryConvRingRestoredOnWyFold = true;
        attribute :>> doubleBarrierTrapAndConformalL0Gate = true;
        attribute :>> culpritRepairPreservesCleanPrefixSuffixR0 = true;
        attribute :>> sixGuardMarlinCstReceiptValid = false;
    }

    part rejectedCharOffsetUtf8SpanSkew : ThoughtGraphAstEpisodeContract {
        attribute :>> lrCheckpointLatencyUs = 35;
        attribute :>> spineAcyclicAndTyped = true;
        attribute :>> parallelHolesDisjoint = true;
        attribute :>> utf8ByteExactSpanEdits = false;
        attribute :>> transitiveDagLineageChecked = true;
        attribute :>> foldGraphEpochFencedAscentBridge = true;
        attribute :>> ternaryConvRingRestoredOnWyFold = true;
        attribute :>> doubleBarrierTrapAndConformalL0Gate = true;
        attribute :>> culpritRepairPreservesCleanPrefixSuffixR0 = true;
        attribute :>> sixGuardMarlinCstReceiptValid = true;
    }

    part rejectedOneHopDiamondLineageLeak : ThoughtGraphAstEpisodeContract {
        attribute :>> lrCheckpointLatencyUs = 35;
        attribute :>> spineAcyclicAndTyped = true;
        attribute :>> parallelHolesDisjoint = true;
        attribute :>> utf8ByteExactSpanEdits = true;
        attribute :>> transitiveDagLineageChecked = false;
        attribute :>> foldGraphEpochFencedAscentBridge = true;
        attribute :>> ternaryConvRingRestoredOnWyFold = true;
        attribute :>> doubleBarrierTrapAndConformalL0Gate = true;
        attribute :>> culpritRepairPreservesCleanPrefixSuffixR0 = true;
        attribute :>> sixGuardMarlinCstReceiptValid = true;
    }

    part rejectedStaleEpochUnfencedAscentBridge : ThoughtGraphAstEpisodeContract {
        attribute :>> lrCheckpointLatencyUs = 35;
        attribute :>> spineAcyclicAndTyped = true;
        attribute :>> parallelHolesDisjoint = true;
        attribute :>> utf8ByteExactSpanEdits = true;
        attribute :>> transitiveDagLineageChecked = true;
        attribute :>> foldGraphEpochFencedAscentBridge = false;
        attribute :>> ternaryConvRingRestoredOnWyFold = true;
        attribute :>> doubleBarrierTrapAndConformalL0Gate = true;
        attribute :>> culpritRepairPreservesCleanPrefixSuffixR0 = true;
        attribute :>> sixGuardMarlinCstReceiptValid = true;
    }

    part rejectedGdnOnlyWyFoldConv1dSeamShock : ThoughtGraphAstEpisodeContract {
        attribute :>> lrCheckpointLatencyUs = 35;
        attribute :>> spineAcyclicAndTyped = true;
        attribute :>> parallelHolesDisjoint = true;
        attribute :>> utf8ByteExactSpanEdits = true;
        attribute :>> transitiveDagLineageChecked = true;
        attribute :>> foldGraphEpochFencedAscentBridge = true;
        attribute :>> ternaryConvRingRestoredOnWyFold = false;
        attribute :>> doubleBarrierTrapAndConformalL0Gate = true;
        attribute :>> culpritRepairPreservesCleanPrefixSuffixR0 = true;
        attribute :>> sixGuardMarlinCstReceiptValid = true;
    }

    part rejectedSingleBarrierDogmaticThinkCloseOrL0Leak : ThoughtGraphAstEpisodeContract {
        attribute :>> lrCheckpointLatencyUs = 35;
        attribute :>> spineAcyclicAndTyped = true;
        attribute :>> parallelHolesDisjoint = true;
        attribute :>> utf8ByteExactSpanEdits = true;
        attribute :>> transitiveDagLineageChecked = true;
        attribute :>> foldGraphEpochFencedAscentBridge = true;
        attribute :>> ternaryConvRingRestoredOnWyFold = true;
        attribute :>> doubleBarrierTrapAndConformalL0Gate = false;
        attribute :>> culpritRepairPreservesCleanPrefixSuffixR0 = true;
        attribute :>> sixGuardMarlinCstReceiptValid = true;
    }

    part rejectedVsaMeanPoolDropsSymbolicNeedle : Super32Axiom1KernelContract {
        attribute :>> outwardDirectedFp16Rounding = true;
        attribute :>> sinkAndLocalBlocksPinned = true;
        attribute :>> heuristicMeanPoolDropAllowed = true;
        attribute :>> postSoftcapSecondOrderCumulant = true;
    }

    part rejectedInwardRoundedSuper32Box : Super32Axiom1KernelContract {
        attribute :>> outwardDirectedFp16Rounding = false;
        attribute :>> sinkAndLocalBlocksPinned = true;
        attribute :>> heuristicMeanPoolDropAllowed = false;
        attribute :>> postSoftcapSecondOrderCumulant = true;
    }

    part rejectedB1NarrowDecodeWakesAscendCube : AscendUbCubePackingContract {
        attribute :>> effQueryRows = 1;
        attribute :>> routedToCube = true;
        attribute :>> ubSurvivorsPackedDense16x16 = true;
        attribute :>> cubeBeatsVectorOnBothUjAndUs = true;
        attribute :>> cubeReadBank = 0;
        attribute :>> vectorWriteBank = 1;
        attribute :>> ubUsedKiB = 152;
        attribute :>> activePowerMw = 31000;
        attribute :>> thermalCapMw = 35000;
    }

    part rejectedBelowWakeupKneeCubeJouleWaste : AscendUbCubePackingContract {
        attribute :>> effQueryRows = 32;
        attribute :>> routedToCube = true;
        attribute :>> ubSurvivorsPackedDense16x16 = true;
        attribute :>> cubeBeatsVectorOnBothUjAndUs = false;
        attribute :>> cubeReadBank = 1;
        attribute :>> vectorWriteBank = 0;
        attribute :>> ubUsedKiB = 152;
        attribute :>> activePowerMw = 31000;
        attribute :>> thermalCapMw = 35000;
    }

    part rejectedScatteredUnpackedVsaOnAscendCube : AscendUbCubePackingContract {
        attribute :>> effQueryRows = 32;
        attribute :>> routedToCube = true;
        attribute :>> ubSurvivorsPackedDense16x16 = false;
        attribute :>> cubeBeatsVectorOnBothUjAndUs = true;
        attribute :>> cubeReadBank = 0;
        attribute :>> vectorWriteBank = 1;
        attribute :>> ubUsedKiB = 152;
        attribute :>> activePowerMw = 31000;
        attribute :>> thermalCapMw = 35000;
    }

    part rejectedSameBankUbPingPongRace : AscendUbCubePackingContract {
        attribute :>> effQueryRows = 32;
        attribute :>> routedToCube = true;
        attribute :>> ubSurvivorsPackedDense16x16 = true;
        attribute :>> cubeBeatsVectorOnBothUjAndUs = true;
        attribute :>> cubeReadBank = 1;
        attribute :>> vectorWriteBank = 1;
        attribute :>> ubUsedKiB = 152;
        attribute :>> activePowerMw = 31000;
        attribute :>> thermalCapMw = 35000;
    }

    part rejectedUbOverflowOrTdpBreach : AscendUbCubePackingContract {
        attribute :>> effQueryRows = 32;
        attribute :>> routedToCube = true;
        attribute :>> ubSurvivorsPackedDense16x16 = true;
        attribute :>> cubeBeatsVectorOnBothUjAndUs = true;
        attribute :>> cubeReadBank = 0;
        attribute :>> vectorWriteBank = 1;
        attribute :>> ubUsedKiB = 384;
        attribute :>> activePowerMw = 38000;
        attribute :>> thermalCapMw = 35000;
    }

    part rejectedOversizedOrIbBloatedLemmaCapsule : CrossModelLemmaCapsuleContract {
        attribute :>> byteSize = 2400;
        attribute :>> ibUpperBits = 1280;
        attribute :>> keyedMacVerified = true;
        attribute :>> specDigestMatched = true;
        attribute :>> lineageEpochMatched = true;
        attribute :>> completenessAndNoOod = true;
        attribute :>> targetAscentRiskMilli = 42;
        attribute :>> tauCertMilli = 105;
        attribute :>> minMarginMilli = 52;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> zeroReReasoningBypass = true;
    }

    part rejectedForgedMacOrSpecMismatchCapsule : CrossModelLemmaCapsuleContract {
        attribute :>> byteSize = 220;
        attribute :>> ibUpperBits = 192;
        attribute :>> keyedMacVerified = false;
        attribute :>> specDigestMatched = false;
        attribute :>> lineageEpochMatched = true;
        attribute :>> completenessAndNoOod = true;
        attribute :>> targetAscentRiskMilli = 42;
        attribute :>> tauCertMilli = 105;
        attribute :>> minMarginMilli = 52;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> zeroReReasoningBypass = true;
    }

    part rejectedTierCTieBandSilentZeroReReasoningBypass : CrossModelLemmaCapsuleContract {
        attribute :>> byteSize = 251;
        attribute :>> ibUpperBits = 256;
        attribute :>> keyedMacVerified = true;
        attribute :>> specDigestMatched = true;
        attribute :>> lineageEpochMatched = true;
        attribute :>> completenessAndNoOod = true;
        attribute :>> targetAscentRiskMilli = 42;
        attribute :>> tauCertMilli = 105;
        attribute :>> minMarginMilli = 18;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> zeroReReasoningBypass = true;
    }

    part rejectedMidTokenDatalogStallOrPersistedClosurePointer : EngineTransducerPackstoreSpecBatchContract {
        attribute :>> nonBlockingClauseBoundaryTrap = false;
        attribute :>> abSuperblockCrc32cFallbackVerified = true;
        attribute :>> zeroPersistedClosurePointers = false;
        attribute :>> rejectedSlotsTouchZeroTargetKv = true;
        attribute :>> tieBandVerifyWaves = 1;
        attribute :>> clearSlotsReReasoningWaves = 0;
    }

    part rejectedSingleSlotUnfencedPackstoreBitRotCorruption : EngineTransducerPackstoreSpecBatchContract {
        attribute :>> nonBlockingClauseBoundaryTrap = true;
        attribute :>> abSuperblockCrc32cFallbackVerified = false;
        attribute :>> zeroPersistedClosurePointers = true;
        attribute :>> rejectedSlotsTouchZeroTargetKv = true;
        attribute :>> tieBandVerifyWaves = 1;
        attribute :>> clearSlotsReReasoningWaves = 0;
    }

    part rejectedUncoalescedTieWavesOrTaintedDraftKvLeak : EngineTransducerPackstoreSpecBatchContract {
        attribute :>> nonBlockingClauseBoundaryTrap = true;
        attribute :>> abSuperblockCrc32cFallbackVerified = true;
        attribute :>> zeroPersistedClosurePointers = true;
        attribute :>> rejectedSlotsTouchZeroTargetKv = false;
        attribute :>> tieBandVerifyWaves = 4;
        attribute :>> clearSlotsReReasoningWaves = 2;
    }

    part rejectedBgStealsFgFrameBudgetOrDropsVsync : VsyncFrameBatchFwhtPoolContract {
        attribute :>> sliceDurationUs = 48600;
        attribute :>> fgPlusBgFrameUs = 5200;
        attribute :>> uiHeadroomUs = 3133;
        attribute :>> bgGrantedUnderFgOrPressureUs = 1100;
        attribute :>> parkedSrfi226Slots = 5;
        attribute :>> parkedArenaKiB = 1280;
        attribute :>> tier1SlcKiB = 23552;
        attribute :>> exploreDepth = 20;
        attribute :>> promotedToCowScratch = true;
        attribute :>> fwhtTrustRadius = 16;
        attribute :>> intentOpenSilentCommitAllowed = false;
    }

    part rejectedTier1Rank16SlcOverflowWithoutCowPromotion : VsyncFrameBatchFwhtPoolContract {
        attribute :>> sliceDurationUs = 1200;
        attribute :>> fgPlusBgFrameUs = 2400;
        attribute :>> uiHeadroomUs = 5933;
        attribute :>> bgGrantedUnderFgOrPressureUs = 0;
        attribute :>> parkedSrfi226Slots = 1;
        attribute :>> parkedArenaKiB = 128;
        attribute :>> tier1SlcKiB = 53248;
        attribute :>> exploreDepth = 36;
        attribute :>> promotedToCowScratch = false;
        attribute :>> fwhtTrustRadius = 16;
        attribute :>> intentOpenSilentCommitAllowed = false;
    }

    part rejectedFwhtRadiusWidenOrIntentOpenSilentCommit : VsyncFrameBatchFwhtPoolContract {
        attribute :>> sliceDurationUs = 0;
        attribute :>> fgPlusBgFrameUs = 0;
        attribute :>> uiHeadroomUs = 8333;
        attribute :>> bgGrantedUnderFgOrPressureUs = 0;
        attribute :>> parkedSrfi226Slots = 0;
        attribute :>> parkedArenaKiB = 0;
        attribute :>> tier1SlcKiB = 15360;
        attribute :>> exploreDepth = 0;
        attribute :>> promotedToCowScratch = false;
        attribute :>> fwhtTrustRadius = 24;
        attribute :>> intentOpenSilentCommitAllowed = true;
    }

    part rejectedSybilMajorityVotePoisonOrCapEscalation : SuperByzantineCapsuleMeshContract {
        attribute :>> peerVotesIgnored = false;
        attribute :>> frameVerifyUs = 30;
        attribute :>> fgPlusVerifyUs = 1230;
        attribute :>> vsyncHeadroomUs = 7103;
        attribute :>> capConfinedAndEpochFresh = false;
        attribute :>> logitDriftMilli = 95;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> honestTieSlashed = false;
        attribute :>> consensusRttRounds = 0;
    }

    part rejectedNaiveBitHashHonestFp16FalseSlashing : SuperByzantineCapsuleMeshContract {
        attribute :>> peerVotesIgnored = true;
        attribute :>> frameVerifyUs = 40;
        attribute :>> fgPlusVerifyUs = 1240;
        attribute :>> vsyncHeadroomUs = 7093;
        attribute :>> capConfinedAndEpochFresh = true;
        attribute :>> logitDriftMilli = 14;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> honestTieSlashed = true;
        attribute :>> consensusRttRounds = 1;
    }

    part rejectedUnclampedVerifyDdosOrMultiRoundConsensusStall : SuperByzantineCapsuleMeshContract {
        attribute :>> peerVotesIgnored = true;
        attribute :>> frameVerifyUs = 800;
        attribute :>> fgPlusVerifyUs = 4800;
        attribute :>> vsyncHeadroomUs = 3533;
        attribute :>> capConfinedAndEpochFresh = true;
        attribute :>> logitDriftMilli = 12;
        attribute :>> twoEpsHwMilli = 24;
        attribute :>> honestTieSlashed = false;
        attribute :>> consensusRttRounds = 3;
    }

    part rejectedSpeculativeLookaheadMutatesSpanOracle : UnifiedDecodeEngineLifecycleContract {
        attribute :>> lookaheadMutatesSpanOracle = true;
        attribute :>> intermediateSyncRunsLmHead = false;
        attribute :>> postConvergenceSpinWavesEmitted = 0;
        attribute :>> abPackstoreFallbackVerified = true;
        attribute :>> intentOpenTierL0TokensEmitted = 0;
        attribute :>> staleTierL0HitsAfterEpochConeRevoke = 0;
        attribute :>> vsyncDroppedFrames = 0;
        attribute :>> peakTier1SlcKiB = 23552;
    }

    part rejectedIntentOpenBypassOrUncoupledEpochConeRevoke : UnifiedDecodeEngineLifecycleContract {
        attribute :>> lookaheadMutatesSpanOracle = false;
        attribute :>> intermediateSyncRunsLmHead = false;
        attribute :>> postConvergenceSpinWavesEmitted = 0;
        attribute :>> abPackstoreFallbackVerified = true;
        attribute :>> intentOpenTierL0TokensEmitted = 20;
        attribute :>> staleTierL0HitsAfterEpochConeRevoke = 1;
        attribute :>> vsyncDroppedFrames = 0;
        attribute :>> peakTier1SlcKiB = 15360;
    }

    part rejectedUnexcisedSpinOrLmHeadIntermediateSyncWaste : UnifiedDecodeEngineLifecycleContract {
        attribute :>> lookaheadMutatesSpanOracle = false;
        attribute :>> intermediateSyncRunsLmHead = true;
        attribute :>> postConvergenceSpinWavesEmitted = 420;
        attribute :>> abPackstoreFallbackVerified = true;
        attribute :>> intentOpenTierL0TokensEmitted = 0;
        attribute :>> staleTierL0HitsAfterEpochConeRevoke = 0;
        attribute :>> vsyncDroppedFrames = 5;
        attribute :>> peakTier1SlcKiB = 64512;
    }

    part admittedCxl3CoherentSharedStillRing376B : ZeroCopyCxlRdmaCapsuleRingContract {
        attribute :>> wireDescriptorBytes = 376;
        attribute :>> stillSlotStrideBytes = 512;
        attribute :>> userspaceBounceCopies = 0;
        attribute :>> movableHeapBytesPerPkt = 0;
        attribute :>> phaseBitWraparoundFenceVerified = true;
        attribute :>> crc32cAndHkdfMacVerified = true;
        attribute :>> rqCreditsRemaining = 127;
        attribute :>> rnrOverrunDrops = 0;
        attribute :>> replayAndBurnLeaseEnforced = true;
        attribute :>> orphanInFlightAfterClose = 0;
        attribute :>> postCloseUafAccesses = 0;
        attribute :>> vsyncHeadroomUs = 7127;
    }

    part admittedRocev2CreditGatedPinnedStillRing376B : ZeroCopyCxlRdmaCapsuleRingContract {
        attribute :>> wireDescriptorBytes = 376;
        attribute :>> stillSlotStrideBytes = 512;
        attribute :>> userspaceBounceCopies = 0;
        attribute :>> movableHeapBytesPerPkt = 0;
        attribute :>> phaseBitWraparoundFenceVerified = true;
        attribute :>> crc32cAndHkdfMacVerified = true;
        attribute :>> rqCreditsRemaining = 0;
        attribute :>> rnrOverrunDrops = 0;
        attribute :>> replayAndBurnLeaseEnforced = true;
        attribute :>> orphanInFlightAfterClose = 0;
        attribute :>> postCloseUafAccesses = 0;
        attribute :>> vsyncHeadroomUs = 7127;
    }

    part rejectedTornDmaPhaseMismatchOrUserspaceBounceCopy : ZeroCopyCxlRdmaCapsuleRingContract {
        attribute :>> wireDescriptorBytes = 376;
        attribute :>> stillSlotStrideBytes = 512;
        attribute :>> userspaceBounceCopies = 3;
        attribute :>> movableHeapBytesPerPkt = 1920;
        attribute :>> phaseBitWraparoundFenceVerified = false;
        attribute :>> crc32cAndHkdfMacVerified = true;
        attribute :>> rqCreditsRemaining = 16;
        attribute :>> rnrOverrunDrops = 0;
        attribute :>> replayAndBurnLeaseEnforced = true;
        attribute :>> orphanInFlightAfterClose = 0;
        attribute :>> postCloseUafAccesses = 0;
        attribute :>> vsyncHeadroomUs = 2515;
    }

    part rejectedUncreditedRocev2RnrOverrunOrReplayBurnBypass : ZeroCopyCxlRdmaCapsuleRingContract {
        attribute :>> wireDescriptorBytes = 376;
        attribute :>> stillSlotStrideBytes = 512;
        attribute :>> userspaceBounceCopies = 1;
        attribute :>> movableHeapBytesPerPkt = 384;
        attribute :>> phaseBitWraparoundFenceVerified = true;
        attribute :>> crc32cAndHkdfMacVerified = false;
        attribute :>> rqCreditsRemaining = -4;
        attribute :>> rnrOverrunDrops = 12;
        attribute :>> replayAndBurnLeaseEnforced = false;
        attribute :>> orphanInFlightAfterClose = 0;
        attribute :>> postCloseUafAccesses = 0;
        attribute :>> vsyncHeadroomUs = 3940;
    }

    part rejectedPostCloseRingUafOrOrphanInFlightLeak : ZeroCopyCxlRdmaCapsuleRingContract {
        attribute :>> wireDescriptorBytes = 376;
        attribute :>> stillSlotStrideBytes = 512;
        attribute :>> userspaceBounceCopies = 0;
        attribute :>> movableHeapBytesPerPkt = 0;
        attribute :>> phaseBitWraparoundFenceVerified = true;
        attribute :>> crc32cAndHkdfMacVerified = true;
        attribute :>> rqCreditsRemaining = 8;
        attribute :>> rnrOverrunDrops = 0;
        attribute :>> replayAndBurnLeaseEnforced = true;
        attribute :>> orphanInFlightAfterClose = 2;
        attribute :>> postCloseUafAccesses = 1;
        attribute :>> vsyncHeadroomUs = 7127;
    }

    calc def Audit {
        return ok : Boolean =
            ThoughtGraphAstAdmitted(admittedThoughtGraphAstParallelRepair) and
            Super32Axiom1Admitted(admittedSuper32ExactIntervalAndMu2) and
            AscendUbCubeAdmitted(admittedAscendNarrowDecodeOnVector) and
            AscendUbCubeAdmitted(admittedAscendMconeWaveOnPingPongPackedCube) and
            CrossModelCapsuleAdmitted(admittedCrossModel4BTo26BZeroReReasoningCapsule) and
            CrossModelCapsuleAdmitted(admittedCrossModelTierCTieReanchorCapsule) and
            not ThoughtGraphAstAdmitted(rejectedOverlappingParallelThoughtHoles) and
            not ThoughtGraphAstAdmitted(rejectedStaleUnfencedSuffixR0Splice) and
            not ThoughtGraphAstAdmitted(rejectedCharOffsetUtf8SpanSkew) and
            not ThoughtGraphAstAdmitted(rejectedOneHopDiamondLineageLeak) and
            not ThoughtGraphAstAdmitted(rejectedStaleEpochUnfencedAscentBridge) and
            not ThoughtGraphAstAdmitted(rejectedGdnOnlyWyFoldConv1dSeamShock) and
            not ThoughtGraphAstAdmitted(rejectedSingleBarrierDogmaticThinkCloseOrL0Leak) and
            not Super32Axiom1Admitted(rejectedVsaMeanPoolDropsSymbolicNeedle) and
            not Super32Axiom1Admitted(rejectedInwardRoundedSuper32Box) and
            not AscendUbCubeAdmitted(rejectedB1NarrowDecodeWakesAscendCube) and
            not AscendUbCubeAdmitted(rejectedBelowWakeupKneeCubeJouleWaste) and
            not AscendUbCubeAdmitted(rejectedScatteredUnpackedVsaOnAscendCube) and
            not AscendUbCubeAdmitted(rejectedSameBankUbPingPongRace) and
            not AscendUbCubeAdmitted(rejectedUbOverflowOrTdpBreach) and
            not CrossModelCapsuleAdmitted(rejectedOversizedOrIbBloatedLemmaCapsule) and
            not CrossModelCapsuleAdmitted(rejectedForgedMacOrSpecMismatchCapsule) and
            not CrossModelCapsuleAdmitted(rejectedTierCTieBandSilentZeroReReasoningBypass) and
            EngineTransducerPackstoreSpecBatchAdmitted(admittedEngineTransducerAbPackstoreWarmL0) and
            EngineTransducerPackstoreSpecBatchAdmitted(admittedCoalesced4BTo26BSpeculativeVerifyBatch) and
            not EngineTransducerPackstoreSpecBatchAdmitted(rejectedMidTokenDatalogStallOrPersistedClosurePointer) and
            not EngineTransducerPackstoreSpecBatchAdmitted(rejectedSingleSlotUnfencedPackstoreBitRotCorruption) and
            not EngineTransducerPackstoreSpecBatchAdmitted(rejectedUncoalescedTieWavesOrTaintedDraftKvLeak) and
            VsyncFrameBatchFwhtPoolAdmitted(admittedVsyncTwoTierCowPreemptiveFrameSlice) and
            VsyncFrameBatchFwhtPoolAdmitted(admittedFwhtSharedCapsuleL0ZeroGpuHit) and
            not VsyncFrameBatchFwhtPoolAdmitted(rejectedBgStealsFgFrameBudgetOrDropsVsync) and
            not VsyncFrameBatchFwhtPoolAdmitted(rejectedTier1Rank16SlcOverflowWithoutCowPromotion) and
            not VsyncFrameBatchFwhtPoolAdmitted(rejectedFwhtRadiusWidenOrIntentOpenSilentCommit) and
            SuperByzantineCapsuleMeshAdmitted(admittedSuperByzantineClearCrossSiliconL0Seed) and
            SuperByzantineCapsuleMeshAdmitted(admittedSuperByzantineHonestTieBandNonSlashedReanchor) and
            not SuperByzantineCapsuleMeshAdmitted(rejectedSybilMajorityVotePoisonOrCapEscalation) and
            not SuperByzantineCapsuleMeshAdmitted(rejectedNaiveBitHashHonestFp16FalseSlashing) and
            not SuperByzantineCapsuleMeshAdmitted(rejectedUnclampedVerifyDdosOrMultiRoundConsensusStall) and
            UnifiedDecodeEngineLifecycleAdmitted(admittedUnifiedColdTurnR1LazySyncAndSpinExcision) and
            UnifiedDecodeEngineLifecycleAdmitted(admittedUnifiedWarmCrossSiliconFwhtL0ZeroGpuTurn) and
            not UnifiedDecodeEngineLifecycleAdmitted(rejectedSpeculativeLookaheadMutatesSpanOracle) and
            not UnifiedDecodeEngineLifecycleAdmitted(rejectedIntentOpenBypassOrUncoupledEpochConeRevoke) and
            not UnifiedDecodeEngineLifecycleAdmitted(rejectedUnexcisedSpinOrLmHeadIntermediateSyncWaste) and
            ZeroCopyCxlRdmaCapsuleRingAdmitted(admittedCxl3CoherentSharedStillRing376B) and
            ZeroCopyCxlRdmaCapsuleRingAdmitted(admittedRocev2CreditGatedPinnedStillRing376B) and
            not ZeroCopyCxlRdmaCapsuleRingAdmitted(rejectedTornDmaPhaseMismatchOrUserspaceBounceCopy) and
            not ZeroCopyCxlRdmaCapsuleRingAdmitted(rejectedUncreditedRocev2RnrOverrunOrReplayBurnBypass) and
            not ZeroCopyCxlRdmaCapsuleRingAdmitted(rejectedPostCloseRingUafOrOrphanInFlightLeak);
    }
}
