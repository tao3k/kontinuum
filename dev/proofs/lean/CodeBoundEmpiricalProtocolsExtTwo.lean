-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Second Extended Code-Bound Empirical Protocol Suite (`dev/proofs/lean/CodeBoundEmpiricalProtocolsExtTwo.lean`).
--
-- Parallel modular shard of `CodeBoundEmpiricalProtocolsExt.lean` keeping every
-- Lean proof module below 800 LOC and well under single-file elaboration limits.

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.CodeBoundEmpiricalProtocolsExtTwo

open LeanPoo.Functional.EmpiricalRefutation
open LeanPoo.Functional.ObjectContract
open LeanPoo.Object
open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Proof
open Kontinuum.LiveRefutationReceipts

@[instance_reducible] private def conservationBaseSpec : Protocol (Nat × Nat) Bool where
  inv st := st.1 ≤ st.2
  authorized _ _ := True
  transition _ _ st' := st'.1 ≤ st'.2
  step_sound _ _ _ _ _ hTr := hTr

def_code_protocol_suite (Nat × Nat, Bool)
  default_protocol: conservationBaseSpec {
  bind: epistemicAsyncSpillRadixPolicyProtocol entry: epistemicAsyncSpillRadixPolicyEntry
    require_probes: [conformanceProbe "epistemic-async-spill-radix-policy:quint-loader-check",
                     goalAttackProbe "epistemic-async-spill-radix-policy:goal:epistemic-async-spill-radix-corner",
                     goalAttackProbe "epistemic-async-spill-radix-policy:goal:epistemic-async-spill-radix-master-safety",
                     optimizationRefuteProbe "epistemic-async-spill-radix-policy:attack:epistemic-async-spill-radix-policy-naive-gpu-handle-and-stale-fence"]
  bind: continuationCoreProtocol entry: continuationCoreEntry
    require_probes: [conformanceProbe "continuation-core:quint-loader-check",
                     goalAttackProbe "continuation-core:goal:continuation-core-frame-reclamation-corner",
                     goalAttackProbe "continuation-core:goal:continuation-core-frame-master-safety",
                     optimizationRefuteProbe "continuation-core:attack:continuation-core-naive-uncloneable-fork-and-opaque-barrier"]
  bind: draftFederationArbiterProtocol entry: draftFederationArbiterEntry
    require_probes: [conformanceProbe "draft-federation-arbiter:quint-loader-check",
                     goalAttackProbe "draft-federation-arbiter:goal:draft-federation-arbiter-mcone-corner",
                     goalAttackProbe "draft-federation-arbiter:goal:draft-federation-arbiter-master-safety",
                     theoreticalBoundRefuteProbe "draft-federation-arbiter:attack:draft-federation-arbiter-naive-length-only-shadowing"]
  bind: stratumGraphKvCoreProtocol entry: stratumGraphKvCoreEntry
    require_probes: [conformanceProbe "stratum-graph-kv-core:quint-loader-check",
                     goalAttackProbe "stratum-graph-kv-core:goal:stratum-graph-kv-core-rebase-corner",
                     goalAttackProbe "stratum-graph-kv-core:goal:stratum-graph-kv-core-master-safety",
                     algebraicLawRefuteProbe "stratum-graph-kv-core:attack:stratum-graph-kv-core-naive-single-hop-rebase-and-spine-evict"]
}

end Kontinuum.CodeBoundEmpiricalProtocolsExtTwo
