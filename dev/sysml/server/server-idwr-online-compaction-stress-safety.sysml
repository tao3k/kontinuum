// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerIdwrOnlineCompactionStressSafety {
  requirement def ServerIdwrOnlineCompactionStressSafetyReq {
    doc /* IDWR online DRed retraction and Tier-3 PackStore generational
           compaction harness enforces strict TCP port range (1..65535), exact
           u32 metric admission, zero cross-tenant leaks, and pre-interned
           4-prompt dual-tenant corpora. */
  }
  part def OnlineCompactionStress {
    attribute sourceModule = "server/http-plane/features/cluster-gateway/online-compaction-stress.ss";
    attribute quintSpec = "dev/proofs/quint/server_idwr_online_compaction_stress_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/LineagePrefixGeometry.lean";
    attribute tenantCorpusCount = 4;
  }
}
