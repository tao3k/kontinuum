// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Context Package #66 (Wave-14, ADR-0200):
//   Staged `:std/encoding/json` Wire Codec, Live L2-to-L0 Closed-Loop
//   Self-Distillation, Bounded PackStore Auto-Seal & Coupled TurnConfigFence.

package StagedWireCodecAndAutoSealProtocols {
  private import ScalarValues::*;

  part def StagedJsonWireCodec {
    attribute usesStdEncodingJson : Boolean;
    attribute rawJsonLiteralsCount : Integer;
    attribute perRequestHashAllocs : Integer;
    attribute failClosedBoundsCheck : Boolean;
    attribute zeroGcScratchSupported : Boolean;
    attribute sseFramesEmitted : Integer;
  }

  part def LiveL2DistillAndAutoSealLoop {
    attribute requiresSpecComplete : Boolean;
    attribute requiresStopFinishReason : Boolean;
    attribute excludesToolCalls : Boolean;
    attribute kThreshold : Integer;
    attribute autoSealEveryN : Integer;
    attribute pendingPromotions : Integer;
    attribute autoSealsTriggered : Integer;
    attribute coldRestartSlabGen : Integer;
  }

  part def CoupledTurnConfigGovernance {
    attribute runtimeConfigGen : Integer;
    attribute turnFenceLiveGen : Integer;
    attribute shortCircuitEnabled : Boolean;
    attribute projModeDfa : Boolean;
    attribute rollbackRestoresMode : Boolean;
  }

  part def WaveFourteenServingClosure {
    part codec : StagedJsonWireCodec;
    part distillLoop : LiveL2DistillAndAutoSealLoop;
    part configGov : CoupledTurnConfigGovernance;
    attribute sealedRoutesCount : Integer;
    attribute newFfiSymbols : Integer;
  }

  calc def AuditWaveFourteenSafety {
    in codec : StagedJsonWireCodec;
    in distill : LiveL2DistillAndAutoSealLoop;
    in gov : CoupledTurnConfigGovernance;
    in routes : Integer;
    in newFfi : Integer;
    return ok : Boolean =
      codec.usesStdEncodingJson and
      codec.rawJsonLiteralsCount == 0 and
      codec.perRequestHashAllocs == 0 and
      codec.failClosedBoundsCheck and
      codec.zeroGcScratchSupported and
      codec.sseFramesEmitted == 3 and
      distill.requiresSpecComplete and
      distill.requiresStopFinishReason and
      distill.excludesToolCalls and
      distill.kThreshold >= 3 and
      distill.autoSealEveryN >= 1 and
      distill.pendingPromotions < distill.autoSealEveryN and
      distill.autoSealsTriggered >= 1 and
      distill.coldRestartSlabGen >= 1 and
      gov.runtimeConfigGen >= 1 and
      gov.turnFenceLiveGen >= gov.runtimeConfigGen and
      gov.shortCircuitEnabled == gov.projModeDfa and
      gov.rollbackRestoresMode and
      routes == 5 and
      newFfi == 0;
  }

  // Witness 1: Nominal Staged Wire Codec + Auto-Seal + Coupled TurnConfigFence (PASS).
  part w14Nominal : WaveFourteenServingClosure {
    part :>> codec {
      attribute :>> usesStdEncodingJson = true;
      attribute :>> rawJsonLiteralsCount = 0;
      attribute :>> perRequestHashAllocs = 0;
      attribute :>> failClosedBoundsCheck = true;
      attribute :>> zeroGcScratchSupported = true;
      attribute :>> sseFramesEmitted = 3;
    }
    part :>> distillLoop {
      attribute :>> requiresSpecComplete = true;
      attribute :>> requiresStopFinishReason = true;
      attribute :>> excludesToolCalls = true;
      attribute :>> kThreshold = 3;
      attribute :>> autoSealEveryN = 8;
      attribute :>> pendingPromotions = 0;
      attribute :>> autoSealsTriggered = 1;
      attribute :>> coldRestartSlabGen = 1;
    }
    part :>> configGov {
      attribute :>> runtimeConfigGen = 2;
      attribute :>> turnFenceLiveGen = 3;
      attribute :>> shortCircuitEnabled = true;
      attribute :>> projModeDfa = true;
      attribute :>> rollbackRestoresMode = true;
    }
    attribute :>> sealedRoutesCount = 5;
    attribute :>> newFfiSymbols = 0;
  }

  // Witness 2: Rejects raw hardcoded JSON string literals (FAIL).
  part w14RejectRawJson : StagedJsonWireCodec {
    attribute :>> usesStdEncodingJson = false;
    attribute :>> rawJsonLiteralsCount = 12;
    attribute :>> perRequestHashAllocs = 0;
    attribute :>> failClosedBoundsCheck = true;
    attribute :>> zeroGcScratchSupported = true;
    attribute :>> sseFramesEmitted = 3;
  }

  // Witness 3: Rejects per-request 6-hash allocation regression (FAIL).
  part w14RejectHashAlloc : StagedJsonWireCodec {
    attribute :>> usesStdEncodingJson = true;
    attribute :>> rawJsonLiteralsCount = 0;
    attribute :>> perRequestHashAllocs = 6;
    attribute :>> failClosedBoundsCheck = true;
    attribute :>> zeroGcScratchSupported = false;
    attribute :>> sseFramesEmitted = 3;
  }

  // Witness 4: Rejects auto-seal starvation where pending >= cadence (FAIL).
  part w14RejectSealStarvation : LiveL2DistillAndAutoSealLoop {
    attribute :>> requiresSpecComplete = true;
    attribute :>> requiresStopFinishReason = true;
    attribute :>> excludesToolCalls = true;
    attribute :>> kThreshold = 3;
    attribute :>> autoSealEveryN = 2;
    attribute :>> pendingPromotions = 2;
    attribute :>> autoSealsTriggered = 0;
    attribute :>> coldRestartSlabGen = 0;
  }

  // Witness 5: Rejects split-brain config between Runtime.config & TurnConfigFence (FAIL).
  part w14RejectConfigSplit : CoupledTurnConfigGovernance {
    attribute :>> runtimeConfigGen = 3;
    attribute :>> turnFenceLiveGen = 1;
    attribute :>> shortCircuitEnabled = false;
    attribute :>> projModeDfa = true;
    attribute :>> rollbackRestoresMode = false;
  }
}
