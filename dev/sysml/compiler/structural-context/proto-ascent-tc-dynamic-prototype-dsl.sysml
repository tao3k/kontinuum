package ProtoAscentTCDynamicPrototypeDSL {
    private import ScalarValues::*;

    requirement def ReqPATC1_BloomSlotShapeSlab {
        doc /* REQ-PATC-1: 16-bit slot-symbol interning + 60-bit Slot-Presence Bloom Mask
             * over flat u64vector slab guarantees 0% false negatives on fxand pre-filter
             * and zero-migration row polymorphism across dynamic JSON prototype extensions. */
    }

    requirement def ReqPATC2_SplitMerkleFourStateDecay {
        doc /* REQ-PATC-2: Split-Merkle causal footprint evaluation classifies every evidence
             * entity into SEALED_LIVE, SUSPECT_DRIFT, STALE_REPLAYABLE, or DELTA_WITNESS,
             * turning re-verification reversals into rank-3 negative-gradient culprit anchors. */
    }

    requirement def ReqPATC3_DualDecayEpistemicPhysics {
        doc /* REQ-PATC-3: StateEvidenceProto decays instantaneously upon footprint collision,
             * whereas ProtocolPrototype survives code edits and monotonically accrues credence_bp
             * across successful verified replays. */
    }

    requirement def ReqPATC4_HomoiconicDualSurfaceDSL {
        doc /* REQ-PATC-4: Scheme S-expression rules and JSON dsl/proto-causal-rule-v1 objects
             * form a 1:1 lossless bijection and compile into pure-Scheme combinator closures. */
    }

    requirement def ReqPATC5_FourGateStaticMetaCompiler {
        doc /* REQ-PATC-5: Dynamic rule admission enforces 4 static gates: (1) sensor/* head
             * write-prohibition, (2) stratified negation acyclicity, (3) bounded Lyapunov
             * termination witness, and (4) historical Lineage ProofCert zero-regression replay. */
    }

    requirement def ReqPATC6_ProbationaryRuleQuarantineGC {
        doc /* REQ-PATC-6: LLM-authored rules enter quarantined; graduation requires independent
             * rank-3 CLI positive confirmation with 0 false prunings; expired or refuted rules
             * undergo 0-byte active excision. */
    }

    requirement def ReqPATC7_TerminalProtocolDistillation {
        doc /* REQ-PATC-7: Verified user terminal invocations distill into durable ProtocolPrototypes
             * powering zero-LLM CLI re-probes on SUSPECT_DRIFT / STALE_REPLAYABLE evidence. */
    }

    part def InternedSlotShapeSlab {
        attribute slotTableCapacity : Integer;
        attribute bloomMaskBits : Integer;
        attribute activeEntities : Integer;
        attribute dynamicSlotsInterned : Integer;
    }

    part def SplitMerkleFootprintEngine {
        attribute currentEpoch : Integer;
        attribute sealedLiveCount : Integer;
        attribute suspectDriftCount : Integer;
        attribute staleReplayableCount : Integer;
        attribute deltaWitnessCount : Integer;
    }

    part def FourGateRuleMetaCompiler {
        attribute sensorWriteBlocked : Boolean;
        attribute negationStratified : Boolean;
        attribute lyapunovWitnessValid : Boolean;
        attribute lineageReplayZeroRegression : Boolean;
    }

    part def ProbationaryRuleRegistry {
        attribute quarantinedRules : Integer;
        attribute graduatedRules : Integer;
        attribute gcExcisedRules : Integer;
        attribute activeResidualBytesOnExcised : Integer;
    }

    requirement reqPATC1 : ReqPATC1_BloomSlotShapeSlab;
    requirement reqPATC2 : ReqPATC2_SplitMerkleFourStateDecay;
    requirement reqPATC3 : ReqPATC3_DualDecayEpistemicPhysics;
    requirement reqPATC4 : ReqPATC4_HomoiconicDualSurfaceDSL;
    requirement reqPATC5 : ReqPATC5_FourGateStaticMetaCompiler;
    requirement reqPATC6 : ReqPATC6_ProbationaryRuleQuarantineGC;
    requirement reqPATC7 : ReqPATC7_TerminalProtocolDistillation;

    part def ProtoAscentTCEngine {
        part slab : InternedSlotShapeSlab;
        part footprint : SplitMerkleFootprintEngine;
        part compiler : FourGateRuleMetaCompiler;
        part registry : ProbationaryRuleRegistry;

        satisfy reqPATC1 by slab;
        satisfy reqPATC2 by footprint;
        satisfy reqPATC3 by footprint;
        satisfy reqPATC4 by compiler;
        satisfy reqPATC5 by compiler;
        satisfy reqPATC6 by registry;
        satisfy reqPATC7 by slab;
    }
}
