// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerStratumAgentShieldSafety {
  requirement def CompilerStratumAgentShieldSafetyReq {
    doc /* Pure C4 coding-agent compaction and dynamic-header shield enforces
           pre-computed volatile XML tag extraction, Schwartzian canonical tool
           sorting, 4-stratum partitioning, and monotonic receipt offsets. */
  }
  part def StratumAgentShield {
    attribute sourceModule = "compiler/stratum-graph-kv/agent-shield.ss";
    attribute quintSpec = "dev/proofs/quint/compiler_stratum_agent_shield_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/GraphKvConditionalResume.lean";
    attribute volatileTagCount = 7;
  }
}
