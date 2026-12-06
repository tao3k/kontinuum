/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Specification for ADR-0097:
 *   Out-of-Order Pyramidal & Phase-Disaggregated Prefill (OOPP-1..6) and
 *   Epistemic Next-Gen Attention & Persistent Execution (ATTN-1..4, EXEC-5..7).
 */

package KontinuumOoppAndEpistemicAttention {
    private import ScalarValues::*;

    requirement def ReqOoppPyramidalSpineImmunity {
        doc /* OOPP-1: Protected Spine N tokens are never halted at L_lex; surviving
             * tokens compact into dense tiles with 0 deep KV bytes for halted tokens,
             * and non-prunable recurrent GDN layers preserve full step cadence. */
    }
    requirement def ReqOoppPhaseDisaggregatedMmap {
        doc /* OOPP-2: Prefill (W4A4/MXFP4) and Decode (ptq1/q2t) mmap segments obey
             * strict physical mutual exclusion within budget (zero duplicate RAM). */
    }
    requirement def ReqOoppExFoldTriPathMoe {
        doc /* OOPP-3: ExFold cold-expert scalar folding requires non-protected token,
             * hot target, loss < tau_fold, and fanin < max_fold_fanin; tau_fold == 0
             * enforces exact zero-fold Audit0ULP mode. */
    }
    requirement def ReqOoppStreamingWeaverLease {
        doc /* OOPP-4: Out-of-order streaming prefill halts at current layer slice on
             * cancellation and settles strictly billed <= executed <= lease_quota. */
    }
    requirement def ReqOoppPerHeadSpectralHorizon {
        doc /* OOPP-5: Per-head cumulative log-decay horizon cuts replay strictly <= full
             * history while meeting the ULP truncation threshold. */
    }
    requirement def ReqOoppCrossScaleBridgeKv {
        doc /* OOPP-6: Forward scout UniPrefill retains Super32 recall metadata, and
             * BridgeKV decode suffixes verify at bounded opcode-15 checkpoints. */
    }
    requirement def ReqAttnAnchorFirstFwhtShortCircuit {
        doc /* ATTN-1: Anchor-first Softmax raises m_running monotonically; FWHT
             * conservative upper bound guarantees zero false-negative peak pruning. */
    }
    requirement def ReqAttnIntensionalLcaGqaFold {
        doc /* ATTN-2: Intensional register predicate checks eliminate 2D mask HBM
             * reads; LCA spine + private tail preserves exact visible KV coverage. */
    }
    requirement def ReqAttnHeadRolePhysicalSplit {
        doc /* ATTN-3: Local induction heads use strictly O(sink + window + skeleton)
             * constant KV memory independent of sequence length. */
    }
    requirement def ReqAttnRegisterEpistemicEpilogue {
        doc /* ATTN-4: Zero-HBM SMEM epilogue conserves region attention mass, prunes
             * JTMS support < eps, and trips IDWR alarm on sink collapse. */
    }
    requirement def ReqExecGrammarPrunedSparseLmHead {
        doc /* EXEC-5: Pre-projection DFA/AST pruning preserves exact constrained argmax
             * over V_valid while cutting LM_HEAD rows by (V_total - |V_valid|);
             * continuous latent pondering incurs 0 KV growth. */
    }
    requirement def ReqExecPersistentMegakernelVm {
        doc /* EXEC-6: Persistent Seqlock GPU Megakernel enforces static SM/SG slot
             * reservation sum(slots) <= total_sm and bounded cooperative yield. */
    }
    requirement def ReqExecBilinearCollapseSelfSpec {
        doc /* EXEC-7: Cross-layer ptq1 bilinear collapse materializes 0 intermediate
             * FP16 weight blocks, and shallow early-exit self-spec shares exact vocab. */
    }

    requirement <'REQ-OOPP-1'> reqOopp1 : ReqOoppPyramidalSpineImmunity;
    requirement <'REQ-OOPP-2'> reqOopp2 : ReqOoppPhaseDisaggregatedMmap;
    requirement <'REQ-OOPP-3'> reqOopp3 : ReqOoppExFoldTriPathMoe;
    requirement <'REQ-OOPP-4'> reqOopp4 : ReqOoppStreamingWeaverLease;
    requirement <'REQ-OOPP-5'> reqOopp5 : ReqOoppPerHeadSpectralHorizon;
    requirement <'REQ-OOPP-6'> reqOopp6 : ReqOoppCrossScaleBridgeKv;
    requirement <'REQ-ATTN-1'> reqAttn1 : ReqAttnAnchorFirstFwhtShortCircuit;
    requirement <'REQ-ATTN-2'> reqAttn2 : ReqAttnIntensionalLcaGqaFold;
    requirement <'REQ-ATTN-3'> reqAttn3 : ReqAttnHeadRolePhysicalSplit;
    requirement <'REQ-ATTN-4'> reqAttn4 : ReqAttnRegisterEpistemicEpilogue;
    requirement <'REQ-EXEC-5'> reqExec5 : ReqExecGrammarPrunedSparseLmHead;
    requirement <'REQ-EXEC-6'> reqExec6 : ReqExecPersistentMegakernelVm;
    requirement <'REQ-EXEC-7'> reqExec7 : ReqExecBilinearCollapseSelfSpec;

    // 1. OOPP-1: Protected spine immunity & dense compaction count
    calc def PyramidalHaltAllowed {
        in isProtected : Boolean;
        in layerPrunable : Boolean;
        in deltaNormBps : Integer;
        in tauHaltBps : Integer;
        return halt : Boolean = (not isProtected) and layerPrunable and (deltaNormBps < tauHaltBps);
    }

    // 2. OOPP-2: Phase-disaggregated mmap zero duplicate resident RAM
    calc def PhaseMmapExclusiveSafe {
        in prefillActive : Boolean;
        in decodeActive : Boolean;
        in prefillBytes : Integer;
        in decodeBytes : Integer;
        in budgetBytes : Integer;
        return ok : Boolean =
            (not (prefillActive and decodeActive)) and
            ((if prefillActive ? prefillBytes else 0) +
             (if decodeActive ? decodeBytes else 0)) <= budgetBytes;
    }

    // 3. OOPP-3: Loss-gated ExFold scalar folding with fan-in bound
    calc def ExFoldAdmitted {
        in isProtected : Boolean;
        in targetHot : Boolean;
        in lossBps : Integer;
        in tauFoldBps : Integer;
        in curFanin : Integer;
        in maxFanin : Integer;
        return ok : Boolean =
            (not isProtected) and targetHot and
            (lossBps < tauFoldBps) and (curFanin < maxFanin);
    }

    // 4. OOPP-4: Weaver streaming lease cancellation billing bound
    calc def StreamLeaseSettledSafe {
        in executedSlices : Integer;
        in billedSlices : Integer;
        in leaseQuota : Integer;
        return ok : Boolean =
            billedSlices >= 0 and billedSlices <= executedSlices and executedSlices <= leaseQuota;
    }

    // 5. OOPP-5: Per-head spectral decay horizon bound
    calc def SpectralHorizonSafe {
        in replayTokens : Integer;
        in fullTokens : Integer;
        in cumDecayX1000 : Integer;
        in ulpThreshX1000 : Integer;
        return ok : Boolean =
            replayTokens > 0 and replayTokens <= fullTokens and
            (cumDecayX1000 >= ulpThreshX1000 or replayTokens == fullTokens);
    }

    // 6. OOPP-6: Cross-scale BridgeKV bounded verification checkpoint
    calc def BridgeKvCheckpointSafe {
        in draftTokens : Integer;
        in checkInterval : Integer;
        in super32Retained : Boolean;
        return ok : Boolean =
            super32Retained and checkInterval > 0 and draftTokens <= checkInterval;
    }

    // 7. ATTN-1: Conservative FWHT 1-bit upper-bound short-circuit (zero false negative)
    calc def FwhtShortCircuitZeroFn {
        in sTrueX100 : Integer;
        in sUpperX100 : Integer;
        in mRunningX100 : Integer;
        in thetaUlpX100 : Integer;
        return safe : Boolean =
            (sTrueX100 <= sUpperX100) and
            ((sUpperX100 + thetaUlpX100 < mRunningX100) implies (sTrueX100 + thetaUlpX100 < mRunningX100));
    }

    // 8. ATTN-2: Intensional Dusa predicate conflict absence & LCA coverage
    calc def IntensionalLcaFoldSafe {
        in dfsInQ : Integer;
        in dfsInK : Integer;
        in dfsOutK : Integer;
        in dusaConflict : Boolean;
        in spineBlocks : Integer;
        in tailBlocks : Integer;
        in totalVisible : Integer;
        return ok : Boolean =
            (dfsInK <= dfsInQ and dfsInQ <= dfsOutK) and (not dusaConflict) and
            (spineBlocks + tailBlocks == totalVisible);
    }

    // 9. ATTN-3: Intra-layer head-role physical split strict KV reduction
    calc def HeadRoleSplitMemorySafe {
        in nHeads : Integer;
        in nRetrieval : Integer;
        in seqLen : Integer;
        in localCap : Integer;
        return ok : Boolean =
            nRetrieval > 0 and nRetrieval <= nHeads and localCap > 0 and localCap <= seqLen and
            (nRetrieval * seqLen + (nHeads - nRetrieval) * localCap) <= (nHeads * seqLen);
    }

    // 10. ATTN-4: Zero-HBM SMEM epilogue mass conservation & sink-collapse trap
    calc def RegisterEpilogueSafe {
        in sinkMassBps : Integer;
        in bodyMassBps : Integer;
        in sinkThreshBps : Integer;
        in trapTriggered : Boolean;
        return ok : Boolean =
            (sinkMassBps + bodyMassBps == 10000) and
            ((sinkMassBps > sinkThreshBps) == trapTriggered);
    }

    // 11. EXEC-5: Grammar-pruned sparse LM_HEAD bandwidth reduction & latent 0-KV
    calc def SparseLmHeadAndLatentSafe {
        in vValid : Integer;
        in vTotal : Integer;
        in latentKvDelta : Integer;
        return ok : Boolean =
            vValid > 0 and vValid <= vTotal and latentKvDelta == 0;
    }

    // 12. EXEC-6: Persistent Megakernel VM deadlock-free SM slot reservation
    calc def PersistentVmDeadlockFree {
        in reservedSlots : Integer;
        in totalSms : Integer;
        in yieldSliceUs : Integer;
        in maxYieldUs : Integer;
        return ok : Boolean =
            reservedSlots > 0 and reservedSlots <= totalSms and
            yieldSliceUs > 0 and yieldSliceUs <= maxYieldUs;
    }

    // 13. EXEC-7: Bilinear ptq1 collapse & zero-vocab-mismatch early-exit self-spec
    calc def BilinearAndEarlyExitSafe {
        in fp16MaterializedBytes : Integer;
        in draftVocab : Integer;
        in verifyVocab : Integer;
        in exitLayer : Integer;
        in totalLayers : Integer;
        return ok : Boolean =
            fp16MaterializedBytes == 0 and draftVocab == verifyVocab and
            exitLayer > 0 and exitLayer < totalLayers;
    }

    calc def Audit {
        return passed : Boolean =
            // OOPP-1: Protected spine never halted; prunable saturated token halted; GDN layer protected
            not PyramidalHaltAllowed(true, true, 10, 500) and
            not PyramidalHaltAllowed(false, false, 10, 500) and
            PyramidalHaltAllowed(false, true, 120, 500) and
            not PyramidalHaltAllowed(false, true, 600, 500) and
            // OOPP-2: Phase-disaggregated mmap strict mutual exclusion
            PhaseMmapExclusiveSafe(true, false, 4800, 3200, 5120) and
            PhaseMmapExclusiveSafe(false, true, 4800, 3200, 5120) and
            not PhaseMmapExclusiveSafe(true, true, 4800, 3200, 5120) and
            // OOPP-3: ExFold loss-gate, protected immunity, fan-in cap, and Audit0ULP tau=0
            ExFoldAdmitted(false, true, 40, 150, 1, 4) and
            not ExFoldAdmitted(true, true, 10, 150, 0, 4) and
            not ExFoldAdmitted(false, false, 10, 150, 0, 4) and
            not ExFoldAdmitted(false, true, 200, 150, 0, 4) and
            not ExFoldAdmitted(false, true, 10, 150, 4, 4) and
            not ExFoldAdmitted(false, true, 0, 0, 0, 4) and
            // OOPP-4: Weaver streaming lease cancellation settlement
            StreamLeaseSettledSafe(12, 12, 32) and
            not StreamLeaseSettledSafe(40, 12, 32) and
            // OOPP-5: Per-head spectral decay horizon
            SpectralHorizonSafe(64, 4096, 18500, 16000) and
            not SpectralHorizonSafe(64, 4096, 9000, 16000) and
            // OOPP-6: Cross-scale BridgeKV verification bound
            BridgeKvCheckpointSafe(16, 32, true) and
            not BridgeKvCheckpointSafe(40, 32, true) and
            // ATTN-1: Conservative FWHT 1-bit upper-bound short-circuit (0-FN)
            FwhtShortCircuitZeroFn(120, 350, 2500, 1800) and
            FwhtShortCircuitZeroFn(900, 950, 2500, 1800) and
            // ATTN-2: Intensional predicate & LCA spine/tail exact coverage
            IntensionalLcaFoldSafe(120, 10, 200, false, 90, 10, 100) and
            not IntensionalLcaFoldSafe(120, 10, 200, true, 90, 10, 100) and
            // ATTN-3: 15% retrieval vs 85% local head split KV reduction
            HeadRoleSplitMemorySafe(32, 5, 32768, 196) and
            // ATTN-4: Zero-HBM SMEM epilogue mass conservation & sink-collapse trap
            RegisterEpilogueSafe(8200, 1800, 7500, true) and
            RegisterEpilogueSafe(1200, 8800, 7500, false) and
            // EXEC-5: Grammar-pruned sparse LM_HEAD & 0-KV latent pondering
            SparseLmHeadAndLatentSafe(512, 152064, 0) and
            not SparseLmHeadAndLatentSafe(512, 152064, 16) and
            // EXEC-6: Persistent Megakernel VM deadlock-free SM reservation
            PersistentVmDeadlockFree(16, 19, 250, 1000) and
            not PersistentVmDeadlockFree(24, 19, 250, 1000) and
            // EXEC-7: Bilinear ptq1 collapse & early-exit self-spec parity
            BilinearAndEarlyExitSafe(0, 152064, 152064, 10, 40) and
            not BilinearAndEarlyExitSafe(4096, 152064, 152064, 10, 40);
    }
}
