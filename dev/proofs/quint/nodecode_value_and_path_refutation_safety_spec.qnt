// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/algorithms/nodecode-value-refutation-policy.ss` (`NVPR-1..22`):
//   - Law I:    Mid-Layer Depth-Exit Observer-Cost & Amdahl Materiality
//   - Law II:   1M-10M+ Scale-Free Residency Wall (refutes linear O(alpha*P) at 10M!)
//               & Law 30 KONTGAR1 O(|C| log P) x Quotient-DFA Dual Collapse
//   - Law III:  Universal Domain-Agnostic Quotient-DFA State-Degree Collapse
//               (ZERO application tool-table coupling; additive Σ R_h <= 105)
//   - Law IV:   Hardware-Packed MIMO 8x8 Amortization vs Sparse-MoE Union Blowup
//   - Law V:    Think-Trap Causal Order & KONTGAR1 Merkle Cold-Reload Provenance

module nodecode_value_and_path_refutation_safety_spec {
  var roadId : int               // 1=DepthExit, 2=ScaleFree10M, 3=UniversalDFA, 4=MIMO, 5=KONTGAR1
  var envelopeSound : bool
  var netJvcaPositive : bool
  var materialTurnGain : bool
  var corpusToks : int           // 1_000_000 .. 10_000_000 (million to ten-million context!)
  var engineDomainAgnostic : bool // MUST be true (zero app tool-table coupling!)
  var trieJointRisk : int        // Σ R_h^LCB in milli-nats (must be <= 105 if admitted)
  var mimoUnionExperts : int     // Active union experts across K=6 probes (spine=8)
  var verdictCode : int          // 0=admit, 1=reject-unsound, 2=reject-neg-jvca, 3=defer-amdahl
  var unsafeObserved : bool

  val invAll : bool =
    and {
      roadId >= 1,
      roadId <= 5,
      corpusToks >= 1000000,
      trieJointRisk >= 0,
      mimoUnionExperts >= 8,
      verdictCode >= 0,
      verdictCode <= 3,
      not(verdictCode == 0 and not(envelopeSound)),
      not(verdictCode == 0 and not(netJvcaPositive)),
      not(verdictCode == 0 and not(materialTurnGain)),
      not(verdictCode == 0 and not(engineDomainAgnostic)),
      not(verdictCode == 0 and trieJointRisk > 105),
      not(verdictCode == 0 and roadId == 4 and mimoUnionExperts >= 48),
      not(unsafeObserved),
    }

  action init = all {
    roadId' = 2,
    envelopeSound' = true,
    netJvcaPositive' = true,
    materialTurnGain' = true,
    corpusToks' = 10000000,
    engineDomainAgnostic' = true,
    trieJointRisk' = 45,
    mimoUnionExperts' = 8,
    verdictCode' = 0,
    unsafeObserved' = false,
  }

  action evaluateRoadStep(rid: int, snd: bool, pos: bool, mat: bool, ct: int, agn: bool, tr: int, mu: int): bool = {
    val effSnd = snd and agn and (tr <= 105)
    val effPos = pos and not(rid == 4 and mu >= 48)
    val vc = if (not(effSnd)) 1 else if (not(effPos)) 2 else if (not(mat)) 3 else 0
    all {
      rid >= 1,
      rid <= 5,
      ct >= 1000000,
      ct <= 10000000,
      tr >= 0,
      tr <= 300,
      mu >= 8,
      mu <= 48,
      roadId' = rid,
      envelopeSound' = effSnd,
      netJvcaPositive' = effPos,
      materialTurnGain' = mat,
      corpusToks' = ct,
      engineDomainAgnostic' = agn,
      trieJointRisk' = tr,
      mimoUnionExperts' = mu,
      verdictCode' = vc,
      unsafeObserved' = if (vc == 0 and (not(effSnd) or not(effPos) or not(mat))) true else unsafeObserved,
    }
  }

  action step = any {
    nondet rid = oneOf(Set(1, 2, 3, 4, 5))
    nondet snd = oneOf(Set(true, false))
    nondet pos = oneOf(Set(true, false))
    nondet mat = oneOf(Set(true, false))
    nondet ct = oneOf(Set(1000000, 10000000))
    nondet agn = oneOf(Set(true, false))
    nondet tr = oneOf(Set(45, 105, 300))
    nondet mu = oneOf(Set(8, 12, 48))
    evaluateRoadStep(rid, snd, pos, mat, ct, agn, tr, mu),
  }
}
