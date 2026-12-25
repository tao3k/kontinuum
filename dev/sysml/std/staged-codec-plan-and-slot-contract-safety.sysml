// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StagedCodecPlanAndSlotContractSafety {
  part def StagedCodecTypesContract {
    attribute sourceModule = "std/codec/types.ss";
    attribute quintSpec = "dev/proofs/quint/staged_codec_plan_and_slot_contract_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/ActorFastRpcAndShmArenaSafety.lean";
    attribute slotKindStr = 0;
    attribute slotKindFx = 1;
    attribute slotKindBool = 2;
  }

  requirement def StagedCodecPlanStructuralReq {
    doc /* StagedJsonPlanType and NonDefaultCodecSymbol must enforce non-empty non-default codec IDs, unique non-empty slot names, slice count equal to holes + 1, in-bounds hole slot indices with matching kind codes, and exact min-bytes byte-sum. */
  }
}
