// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerStratumGraphWireSafety {
  requirement def ServerStratumGraphWireSafetyReq {
    doc /* Server stratum-graph wire compiler enforces bounded <= 256 context_graph
           nodes, O(1) 3-format wire LUT validation, duplicate node-ID rejection,
           single-pass wire serialization, and 0% DReD defeat bleed. */
  }
  part def ServerStratumGraphWire {
    attribute sourceModule = "server/http-plane/features/delimited-gateway/stratum-graph-wire.ss";
    attribute quintSpec = "dev/proofs/quint/server_stratum_graph_wire_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/CoreEngineRedTeamAndPillar35Safety.lean";
    attribute maxNodes = 256;
  }
}
