-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Safety Proofs for ADR-0148:
--   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
--   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
--   Evacuation (`Runtime.emmu +manifest-converged-topology`).
--
-- Zero digits in file name and all Lean identifiers.

namespace KontinuumEmmuTopologyGovernor

def maxScoreBps : Nat := 10000
def maxPeers : Nat := 16
def maxBatch : Nat := 64
def maxCapPerPeer : Nat := 16
def maxMigrations : Nat := 32
def capsAll : Nat := 31

inductive AffinityDecision where
  | eligible
  | unavailable
  | rejected
  deriving DecidableEq, Repr

inductive RebalanceAction where
  | noop
  | rebalance
  | cooldown
  | reject
  deriving DecidableEq, Repr

structure AffinityResult where
  admitted : Bool
  httpStatus : Nat
  decision : AffinityDecision
  scoreBps : Nat
  prefixBps : Nat
  headroomBps : Nat
  policyBits : Nat
  deriving DecidableEq, Repr

structure SlaEvacResult where
  admitted : Bool
  httpStatus : Nat
  criticalAdmitted : Nat
  interactiveAdmitted : Nat
  batchAdmitted : Nat
  totalDeferred : Nat
  policyBits : Nat
  deriving DecidableEq, Repr

structure RebalanceResult where
  admitted : Bool
  httpStatus : Nat
  action : RebalanceAction
  skewBps : Nat
  plannedMigrations : Nat
  policyBits : Nat
  deriving DecidableEq, Repr

def scorePrefixAffinityPeer
    (tenantDomain sharedPrefix totalPrefix freeKv minKv
     activeSessions maxSessions : Nat)
    (peerHealthy peerDraining circuitOpen : Bool)
    (affinityWeight headroomWeight : Nat) : AffinityResult :=
  if tenantDomain = 0 then
    { admitted := false, httpStatus := 403, decision := .rejected,
      scoreBps := 0, prefixBps := 0, headroomBps := 0, policyBits := 0 }
  else if totalPrefix = 0 ∨ sharedPrefix > totalPrefix ∨
          maxSessions = 0 ∨ activeSessions > maxSessions ∨
          minKv = 0 ∨ affinityWeight > maxScoreBps ∨
          headroomWeight > maxScoreBps ∨
          affinityWeight + headroomWeight ≠ maxScoreBps then
    { admitted := false, httpStatus := 400, decision := .rejected,
      scoreBps := 0, prefixBps := 0, headroomBps := 0, policyBits := 0 }
  else if peerHealthy = false ∨ peerDraining = true ∨ circuitOpen = true ∨
          freeKv < minKv ∨ activeSessions ≥ maxSessions then
    { admitted := false, httpStatus := 503, decision := .unavailable,
      scoreBps := 0, prefixBps := 0, headroomBps := 0, policyBits := 0 }
  else
    let pBps := (sharedPrefix * maxScoreBps) / totalPrefix
    let freeSlots := maxSessions - activeSessions
    let hBps := (freeSlots * maxScoreBps) / maxSessions
    let score := (pBps * affinityWeight + hBps * headroomWeight) / maxScoreBps
    { admitted := true, httpStatus := 200, decision := .eligible,
      scoreBps := score, prefixBps := pBps, headroomBps := hBps, policyBits := 0 }

def admitSlaEvacuation
    (tenantDomain critReq interReq batchReq
     healthyPeers totalPeers capPerPeer reservedCrit : Nat) : SlaEvacResult :=
  if tenantDomain = 0 then
    { admitted := false, httpStatus := 403, criticalAdmitted := 0,
      interactiveAdmitted := 0, batchAdmitted := 0, totalDeferred := 0, policyBits := 0 }
  else
    let totalReq := critReq + interReq + batchReq
    if totalReq = 0 ∨ totalReq > maxBatch ∨
       totalPeers = 0 ∨ totalPeers > maxPeers ∨
       healthyPeers > totalPeers ∨
       capPerPeer = 0 ∨ capPerPeer > maxCapPerPeer then
      { admitted := false, httpStatus := 400, criticalAdmitted := 0,
        interactiveAdmitted := 0, batchAdmitted := 0, totalDeferred := 0, policyBits := 0 }
    else if healthyPeers = 0 then
      { admitted := false, httpStatus := 503, criticalAdmitted := 0,
        interactiveAdmitted := 0, batchAdmitted := 0, totalDeferred := totalReq, policyBits := 0 }
    else
      let totalCap := healthyPeers * capPerPeer
      let effReserved := if reservedCrit ≤ totalCap then reservedCrit else totalCap
      let critAdm := if critReq ≤ totalCap then critReq else totalCap
      let critFloor := if critAdm ≥ effReserved then critAdm else effReserved
      let nonCritCap := totalCap - critFloor
      let interAdm := if interReq ≤ nonCritCap then interReq else nonCritCap
      let batchAdm := if batchReq ≤ nonCritCap - interAdm then batchReq else nonCritCap - interAdm
      let totalAdm := critAdm + interAdm + batchAdm
      { admitted := true, httpStatus := 200, criticalAdmitted := critAdm,
        interactiveAdmitted := interAdm, batchAdmitted := batchAdm,
        totalDeferred := totalReq - totalAdm, policyBits := 0 }

def evaluateTopologyRebalance
    (tenantDomain topologyEpoch lastAppliedEpoch
     maxLoad minLoad skewThreshold
     nowMs lastRebalanceMs cooldownMs
     maxMigrationsPerWave eligibleSessions : Nat)
    (sealOk : Bool) : RebalanceResult :=
  if tenantDomain = 0 then
    { admitted := false, httpStatus := 403, action := .reject,
      skewBps := 0, plannedMigrations := 0, policyBits := 0 }
  else if sealOk = false then
    { admitted := false, httpStatus := 422, action := .reject,
      skewBps := 0, plannedMigrations := 0, policyBits := 0 }
  else if topologyEpoch ≤ lastAppliedEpoch then
    { admitted := false, httpStatus := 409, action := .reject,
      skewBps := 0, plannedMigrations := 0, policyBits := 0 }
  else if maxLoad > maxScoreBps ∨ minLoad > maxScoreBps ∨
          minLoad > maxLoad ∨ skewThreshold = 0 ∨ skewThreshold > maxScoreBps ∨
          maxMigrationsPerWave = 0 ∨ maxMigrationsPerWave > maxMigrations ∨
          nowMs < lastRebalanceMs then
    { admitted := false, httpStatus := 400, action := .reject,
      skewBps := 0, plannedMigrations := 0, policyBits := 0 }
  else
    let skew := maxLoad - minLoad
    let elapsed := nowMs - lastRebalanceMs
    if skew < skewThreshold then
      { admitted := true, httpStatus := 200, action := .noop,
        skewBps := skew, plannedMigrations := 0, policyBits := 0 }
    else if elapsed < cooldownMs then
      { admitted := true, httpStatus := 200, action := .cooldown,
        skewBps := skew, plannedMigrations := 0, policyBits := 0 }
    else
      { admitted := true, httpStatus := 200, action := .rebalance,
        skewBps := skew, plannedMigrations := Nat.min eligibleSessions maxMigrationsPerWave,
        policyBits := 0 }

-- =========================================================================
-- Part A: Prefix-Affinity Scoring Safety Theorems (1..8)
-- =========================================================================

theorem affinityZeroTenantForbidden
    (sp tp fk mk act mx : Nat) (h d c : Bool) (aw hw : Nat) :
    let r := scorePrefixAffinityPeer 0 sp tp fk mk act mx h d c aw hw
    r.admitted = false ∧ r.httpStatus = 403 ∧ r.decision = .rejected := by
  simp [scorePrefixAffinityPeer]

theorem affinityBadWeightSumRejected
    (td sp tp fk mk act mx aw hw : Nat) (h d c : Bool)
    (htd : td > 0) (hwSum : aw + hw ≠ maxScoreBps) :
    let r := scorePrefixAffinityPeer td sp tp fk mk act mx h d c aw hw
    r.admitted = false ∧ r.httpStatus = 400 := by
  have htdNe : td ≠ 0 := by omega
  simp [scorePrefixAffinityPeer, htdNe, hwSum]

theorem affinityDrainingPeerUnavailable
    (td sp tp fk mk act mx aw hw : Nat) (h c : Bool)
    (htd : td > 0) (htp : tp > 0) (hsp : sp ≤ tp)
    (hmx : mx > 0) (hact : act ≤ mx) (hmk : mk > 0)
    (haw : aw ≤ maxScoreBps) (hhw : hw ≤ maxScoreBps) (hsum : aw + hw = maxScoreBps) :
    let r := scorePrefixAffinityPeer td sp tp fk mk act mx h true c aw hw
    r.admitted = false ∧ r.httpStatus = 503 ∧ r.decision = .unavailable := by
  have h1 : ¬ (td = 0) := by omega
  have h2 : ¬ (tp = 0 ∨ sp > tp ∨ mx = 0 ∨ act > mx ∨ mk = 0 ∨ aw > maxScoreBps ∨ hw > maxScoreBps ∨ aw + hw ≠ maxScoreBps) := by omega
  simp [scorePrefixAffinityPeer, h1, h2]

theorem affinityOpenCircuitUnavailable
    (td sp tp fk mk act mx aw hw : Nat) (h d : Bool)
    (htd : td > 0) (htp : tp > 0) (hsp : sp ≤ tp)
    (hmx : mx > 0) (hact : act ≤ mx) (hmk : mk > 0)
    (haw : aw ≤ maxScoreBps) (hhw : hw ≤ maxScoreBps) (hsum : aw + hw = maxScoreBps) :
    let r := scorePrefixAffinityPeer td sp tp fk mk act mx h d true aw hw
    r.admitted = false ∧ r.httpStatus = 503 ∧ r.decision = .unavailable := by
  have h1 : ¬ (td = 0) := by omega
  have h2 : ¬ (tp = 0 ∨ sp > tp ∨ mx = 0 ∨ act > mx ∨ mk = 0 ∨ aw > maxScoreBps ∨ hw > maxScoreBps ∨ aw + hw ≠ maxScoreBps) := by omega
  simp [scorePrefixAffinityPeer, h1, h2]

theorem affinityKvUnderflowUnavailable
    (td sp tp fk mk act mx aw hw : Nat) (h d c : Bool)
    (htd : td > 0) (htp : tp > 0) (hsp : sp ≤ tp)
    (hmx : mx > 0) (hact : act ≤ mx) (hmk : mk > 0)
    (haw : aw ≤ maxScoreBps) (hhw : hw ≤ maxScoreBps) (hsum : aw + hw = maxScoreBps)
    (hkv : fk < mk) :
    let r := scorePrefixAffinityPeer td sp tp fk mk act mx h d c aw hw
    r.admitted = false ∧ r.httpStatus = 503 := by
  have h1 : ¬ (td = 0) := by omega
  have h2 : ¬ (tp = 0 ∨ sp > tp ∨ mx = 0 ∨ act > mx ∨ mk = 0 ∨ aw > maxScoreBps ∨ hw > maxScoreBps ∨ aw + hw ≠ maxScoreBps) := by omega
  simp [scorePrefixAffinityPeer, h1, h2, hkv]

theorem affinityScoreAlwaysBounded
    (td sp tp fk mk act mx aw hw : Nat) (h d c : Bool) :
    (scorePrefixAffinityPeer td sp tp fk mk act mx h d c aw hw).scoreBps ≤ maxScoreBps := by
  unfold scorePrefixAffinityPeer
  split
  · simp [maxScoreBps]
  · split
    · simp [maxScoreBps]
    · split
      · simp [maxScoreBps]
      · rename_i _ hbad _
        have htp : tp > 0 := by omega
        have hsp : sp ≤ tp := by omega
        have hmx : mx > 0 := by omega
        have hsum : aw + hw = maxScoreBps := by omega
        have hpLe : (sp * maxScoreBps) / tp ≤ maxScoreBps := by
          apply Nat.div_le_of_le_mul
          have h1 : sp * maxScoreBps ≤ tp * maxScoreBps := Nat.mul_le_mul_right maxScoreBps hsp
          omega
        have hhLe : ((mx - act) * maxScoreBps) / mx ≤ maxScoreBps := by
          apply Nat.div_le_of_le_mul
          have hfs : mx - act ≤ mx := Nat.sub_le mx act
          have h1 : (mx - act) * maxScoreBps ≤ mx * maxScoreBps := Nat.mul_le_mul_right maxScoreBps hfs
          omega
        dsimp
        apply Nat.div_le_of_le_mul
        have h1 : ((sp * maxScoreBps) / tp) * aw ≤ maxScoreBps * aw := Nat.mul_le_mul_right aw hpLe
        have h2 : (((mx - act) * maxScoreBps) / mx) * hw ≤ maxScoreBps * hw := Nat.mul_le_mul_right hw hhLe
        have h3 : maxScoreBps * aw + maxScoreBps * hw = maxScoreBps * (aw + hw) :=
          (Nat.mul_add maxScoreBps aw hw).symm
        rw [hsum] at h3
        omega

theorem affinityMonotoneInSharedPrefix
    (td spLo spHi tp fk mk act mx aw hw : Nat)
    (htd : td > 0) (htp : tp > 0) (hle : spLo ≤ spHi) (hhi : spHi ≤ tp)
    (hmx : mx > 0) (hact : act < mx) (hmk : mk > 0) (hkv : mk ≤ fk)
    (hsum : aw + hw = maxScoreBps) :
    (scorePrefixAffinityPeer td spLo tp fk mk act mx true false false aw hw).scoreBps ≤
    (scorePrefixAffinityPeer td spHi tp fk mk act mx true false false aw hw).scoreBps := by
  unfold scorePrefixAffinityPeer
  have h1 : ¬ (td = 0) := by omega
  have h2Lo : ¬ (tp = 0 ∨ spLo > tp ∨ mx = 0 ∨ act > mx ∨ mk = 0 ∨ aw > maxScoreBps ∨ hw > maxScoreBps ∨ aw + hw ≠ maxScoreBps) := by omega
  have h2Hi : ¬ (tp = 0 ∨ spHi > tp ∨ mx = 0 ∨ act > mx ∨ mk = 0 ∨ aw > maxScoreBps ∨ hw > maxScoreBps ∨ aw + hw ≠ maxScoreBps) := by omega
  have h3 : ¬ (true = false ∨ false = true ∨ false = true ∨ fk < mk ∨ act ≥ mx) := by simp; omega
  simp only [h1, h2Lo, h2Hi, h3, ↓reduceIte]
  apply Nat.div_le_div_right
  apply Nat.add_le_add_right
  apply Nat.mul_le_mul_right
  apply Nat.div_le_div_right
  exact Nat.mul_le_mul_right maxScoreBps hle

theorem affinityZeroPolicyBits
    (td sp tp fk mk act mx aw hw : Nat) (h d c : Bool) :
    (scorePrefixAffinityPeer td sp tp fk mk act mx h d c aw hw).policyBits = 0 := by
  unfold scorePrefixAffinityPeer
  split
  · rfl
  · split
    · rfl
    · split
      · rfl
      · rfl

-- =========================================================================
-- Part B: Strict 3-Tier SLA Evacuation Safety Theorems (9..16)
-- =========================================================================

theorem slaZeroTenantForbidden
    (cr ir br hp tp cp rv : Nat) :
    let r := admitSlaEvacuation 0 cr ir br hp tp cp rv
    r.admitted = false ∧ r.httpStatus = 403 := by
  simp [admitSlaEvacuation]

theorem slaZeroHealthyDefersAll
    (td cr ir br tp cp rv : Nat)
    (htd : td > 0) (htrLo : cr + ir + br > 0) (htrHi : cr + ir + br ≤ maxBatch)
    (htpLo : tp > 0) (htpHi : tp ≤ maxPeers)
    (hcpLo : cp > 0) (hcpHi : cp ≤ maxCapPerPeer) :
    let r := admitSlaEvacuation td cr ir br 0 tp cp rv
    r.admitted = false ∧ r.httpStatus = 503 ∧ r.totalDeferred = cr + ir + br := by
  unfold admitSlaEvacuation
  have h1 : ¬ (td = 0) := by omega
  have h2 : ¬ (cr + ir + br = 0 ∨ cr + ir + br > maxBatch ∨ tp = 0 ∨ tp > maxPeers ∨ 0 > tp ∨ cp = 0 ∨ cp > maxCapPerPeer) := by omega
  simp only [h1, h2, ↓reduceIte]
  simp

private theorem iteMinLeLeft (a b : Nat) : (if a ≤ b then a else b) ≤ a := by
  split <;> omega

private theorem iteMinLeRight (a b : Nat) : (if a ≤ b then a else b) ≤ b := by
  split <;> omega

private theorem iteMaxGeLeft (a b : Nat) : a ≤ (if a ≥ b then a else b) := by
  split <;> omega

private theorem iteMaxGeRight (a b : Nat) : b ≤ (if a ≥ b then a else b) := by
  split <;> omega

theorem slaExactConservation
    (td cr ir br hp tp cp rv : Nat)
    (htd : td > 0) (htrLo : cr + ir + br > 0) (htrHi : cr + ir + br ≤ maxBatch)
    (htpLo : tp > 0) (htpHi : tp ≤ maxPeers) (hhp : hp ≤ tp)
    (hcpLo : cp > 0) (hcpHi : cp ≤ maxCapPerPeer) :
    let r := admitSlaEvacuation td cr ir br hp tp cp rv
    r.criticalAdmitted + r.interactiveAdmitted + r.batchAdmitted + r.totalDeferred =
      cr + ir + br := by
  unfold admitSlaEvacuation
  have h1 : ¬ (td = 0) := by omega
  have h2 : ¬ (cr + ir + br = 0 ∨ cr + ir + br > maxBatch ∨ tp = 0 ∨ tp > maxPeers ∨ hp > tp ∨ cp = 0 ∨ cp > maxCapPerPeer) := by omega
  simp only [h1, h2, ↓reduceIte]
  split
  · simp
  · dsimp
    have hc := iteMinLeLeft cr (hp * cp)
    have hi := iteMinLeLeft ir (hp * cp - (if (if cr ≤ hp * cp then cr else hp * cp) ≥ (if rv ≤ hp * cp then rv else hp * cp) then (if cr ≤ hp * cp then cr else hp * cp) else (if rv ≤ hp * cp then rv else hp * cp)))
    have hb := iteMinLeLeft br ((hp * cp - (if (if cr ≤ hp * cp then cr else hp * cp) ≥ (if rv ≤ hp * cp then rv else hp * cp) then (if cr ≤ hp * cp then cr else hp * cp) else (if rv ≤ hp * cp then rv else hp * cp))) - (if ir ≤ (hp * cp - (if (if cr ≤ hp * cp then cr else hp * cp) ≥ (if rv ≤ hp * cp then rv else hp * cp) then (if cr ≤ hp * cp then cr else hp * cp) else (if rv ≤ hp * cp then rv else hp * cp))) then ir else (hp * cp - (if (if cr ≤ hp * cp then cr else hp * cp) ≥ (if rv ≤ hp * cp then rv else hp * cp) then (if cr ≤ hp * cp then cr else hp * cp) else (if rv ≤ hp * cp then rv else hp * cp)))))
    omega

theorem slaNeverOvercommitsCapacity
    (td cr ir br hp tp cp rv : Nat) :
    let r := admitSlaEvacuation td cr ir br hp tp cp rv
    r.criticalAdmitted + r.interactiveAdmitted + r.batchAdmitted ≤ hp * cp := by
  unfold admitSlaEvacuation
  split
  · simp
  · dsimp
    split
    · simp
    · split
      · simp
      · dsimp
        let totalCap := hp * cp
        let effRes := if rv ≤ totalCap then rv else totalCap
        let critAdm := if cr ≤ totalCap then cr else totalCap
        let critFloor := if critAdm ≥ effRes then critAdm else effRes
        let nonCrit := totalCap - critFloor
        let interAdm := if ir ≤ nonCrit then ir else nonCrit
        let batchAdm := if br ≤ nonCrit - interAdm then br else nonCrit - interAdm
        have h1 : critAdm ≤ totalCap := iteMinLeRight cr totalCap
        have h2 : critAdm ≤ critFloor := iteMaxGeLeft critAdm effRes
        have h3 : interAdm ≤ nonCrit := iteMinLeRight ir nonCrit
        have h4 : batchAdm ≤ nonCrit - interAdm := iteMinLeRight br (nonCrit - interAdm)
        show critAdm + interAdm + batchAdm ≤ totalCap
        omega

theorem slaCriticalReservationShield
    (td cr ir br hp tp cp rv : Nat) :
    let r := admitSlaEvacuation td cr ir br hp tp cp rv
    r.interactiveAdmitted + r.batchAdmitted ≤ hp * cp - (if rv ≤ hp * cp then rv else hp * cp) := by
  unfold admitSlaEvacuation
  split
  · simp
  · dsimp
    split
    · simp
    · split
      · simp
      · dsimp
        let totalCap := hp * cp
        let effRes := if rv ≤ totalCap then rv else totalCap
        let critAdm := if cr ≤ totalCap then cr else totalCap
        let critFloor := if critAdm ≥ effRes then critAdm else effRes
        let nonCrit := totalCap - critFloor
        let interAdm := if ir ≤ nonCrit then ir else nonCrit
        let batchAdm := if br ≤ nonCrit - interAdm then br else nonCrit - interAdm
        have h1 : effRes ≤ critFloor := iteMaxGeRight critAdm effRes
        have h2 : interAdm ≤ nonCrit := iteMinLeRight ir nonCrit
        have h3 : batchAdm ≤ nonCrit - interAdm := iteMinLeRight br (nonCrit - interAdm)
        show interAdm + batchAdm ≤ totalCap - effRes
        omega

theorem slaInteractiveNeverStarvesCritical
    (td cr ir br hp tp cp rv : Nat)
    (hInter : (admitSlaEvacuation td cr ir br hp tp cp rv).interactiveAdmitted > 0) :
    (admitSlaEvacuation td cr ir br hp tp cp rv).criticalAdmitted = cr := by
  unfold admitSlaEvacuation at hInter ⊢
  split at hInter
  · simp at hInter
  · dsimp at hInter ⊢
    split at hInter
    · simp at hInter
    · split at hInter
      · simp at hInter
      · dsimp at hInter ⊢
        rename_i h1 h2 h3
        simp only [h1, h2, h3, ↓reduceIte]
        let totalCap := hp * cp
        let effRes := if rv ≤ totalCap then rv else totalCap
        let critAdm := if cr ≤ totalCap then cr else totalCap
        let critFloor := if critAdm ≥ effRes then critAdm else effRes
        let nonCrit := totalCap - critFloor
        let interAdm := if ir ≤ nonCrit then ir else nonCrit
        have hInterPos : interAdm > 0 := hInter
        have hge : critAdm ≤ critFloor := iteMaxGeLeft critAdm effRes
        have hpos : interAdm ≤ nonCrit := iteMinLeRight ir nonCrit
        have hlt : critAdm < totalCap := by omega
        show critAdm = cr
        change (if cr ≤ totalCap then cr else totalCap) = cr
        split
        · rfl
        · exfalso
          have hEq : critAdm = totalCap := by
            change (if cr ≤ totalCap then cr else totalCap) = totalCap
            split <;> omega
          omega

theorem slaBatchNeverStarvesHigherTiers
    (td cr ir br hp tp cp rv : Nat)
    (hBatch : (admitSlaEvacuation td cr ir br hp tp cp rv).batchAdmitted > 0) :
    let r := admitSlaEvacuation td cr ir br hp tp cp rv
    r.criticalAdmitted = cr ∧ r.interactiveAdmitted = ir := by
  unfold admitSlaEvacuation at hBatch ⊢
  split at hBatch
  · simp at hBatch
  · dsimp at hBatch ⊢
    split at hBatch
    · simp at hBatch
    · split at hBatch
      · simp at hBatch
      · dsimp at hBatch ⊢
        rename_i h1 h2 h3
        simp only [h1, h2, h3, ↓reduceIte]
        let totalCap := hp * cp
        let effRes := if rv ≤ totalCap then rv else totalCap
        let critAdm := if cr ≤ totalCap then cr else totalCap
        let critFloor := if critAdm ≥ effRes then critAdm else effRes
        let nonCrit := totalCap - critFloor
        let interAdm := if ir ≤ nonCrit then ir else nonCrit
        let batchAdm := if br ≤ nonCrit - interAdm then br else nonCrit - interAdm
        have hBatchPos : batchAdm > 0 := hBatch
        have hge : critAdm ≤ critFloor := iteMaxGeLeft critAdm effRes
        have hbLe : batchAdm ≤ nonCrit - interAdm := iteMinLeRight br (nonCrit - interAdm)
        have hltInter : interAdm < nonCrit := by omega
        have hltCrit : critAdm < totalCap := by omega
        show critAdm = cr ∧ interAdm = ir
        constructor
        · change (if cr ≤ totalCap then cr else totalCap) = cr
          split
          · rfl
          · exfalso
            have hEq : critAdm = totalCap := by
              change (if cr ≤ totalCap then cr else totalCap) = totalCap
              split <;> omega
            omega
        · change (if ir ≤ nonCrit then ir else nonCrit) = ir
          split
          · rfl
          · exfalso
            have hEq : interAdm = nonCrit := by
              change (if ir ≤ nonCrit then ir else nonCrit) = nonCrit
              split <;> omega
            omega

theorem slaZeroPolicyBits
    (td cr ir br hp tp cp rv : Nat) :
    (admitSlaEvacuation td cr ir br hp tp cp rv).policyBits = 0 := by
  unfold admitSlaEvacuation
  split
  · rfl
  · dsimp
    split
    · rfl
    · split
      · rfl
      · rfl

-- =========================================================================
-- Part C: Hysteresis Topology Rebalance Safety Theorems (17..24)
-- =========================================================================

theorem rebalanceZeroTenantForbidden
    (ep le maxL minL sk nowM lastM cd maxM elig : Nat) (sealOk : Bool) :
    let r := evaluateTopologyRebalance 0 ep le maxL minL sk nowM lastM cd maxM elig sealOk
    r.admitted = false ∧ r.httpStatus = 403 ∧ r.action = .reject := by
  simp [evaluateTopologyRebalance]

theorem rebalanceTamperedSealRejected
    (td ep le maxL minL sk nowM lastM cd maxM elig : Nat) (htd : td > 0) :
    let r := evaluateTopologyRebalance td ep le maxL minL sk nowM lastM cd maxM elig false
    r.admitted = false ∧ r.httpStatus = 422 ∧ r.action = .reject := by
  have h1 : ¬ (td = 0) := by omega
  simp [evaluateTopologyRebalance, h1]

theorem rebalanceStaleEpochRejected
    (td ep le maxL minL sk nowM lastM cd maxM elig : Nat)
    (htd : td > 0) (hstale : ep ≤ le) :
    let r := evaluateTopologyRebalance td ep le maxL minL sk nowM lastM cd maxM elig true
    r.admitted = false ∧ r.httpStatus = 409 ∧ r.action = .reject := by
  have h1 : ¬ (td = 0) := by omega
  simp [evaluateTopologyRebalance, h1, hstale]

theorem rebalanceBelowSkewIsNoop
    (td ep le maxL minL sk nowM lastM cd maxM elig : Nat)
    (htd : td > 0) (hep : ep > le)
    (hmax : maxL ≤ maxScoreBps) (hmin : minL ≤ maxL)
    (hskLo : sk > 0) (hskHi : sk ≤ maxScoreBps)
    (hmmLo : maxM > 0) (hmmHi : maxM ≤ maxMigrations)
    (hnow : lastM ≤ nowM) (hbelow : maxL - minL < sk) :
    let r := evaluateTopologyRebalance td ep le maxL minL sk nowM lastM cd maxM elig true
    r.admitted = true ∧ r.httpStatus = 200 ∧ r.action = .noop ∧ r.plannedMigrations = 0 := by
  have h1 : ¬ (td = 0) := by omega
  have h2 : ¬ (ep ≤ le) := by omega
  have h3 : ¬ (maxL > maxScoreBps ∨ minL > maxScoreBps ∨ minL > maxL ∨ sk = 0 ∨ sk > maxScoreBps ∨ maxM = 0 ∨ maxM > maxMigrations ∨ nowM < lastM) := by omega
  simp [evaluateTopologyRebalance, h1, h2, h3, hbelow]

theorem rebalanceInsideCooldownSuppressed
    (td ep le maxL minL sk nowM lastM cd maxM elig : Nat)
    (htd : td > 0) (hep : ep > le)
    (hmax : maxL ≤ maxScoreBps) (hmin : minL ≤ maxL)
    (hskLo : sk > 0) (hskHi : sk ≤ maxScoreBps)
    (hmmLo : maxM > 0) (hmmHi : maxM ≤ maxMigrations)
    (hnow : lastM ≤ nowM) (hskew : sk ≤ maxL - minL) (hcd : nowM - lastM < cd) :
    let r := evaluateTopologyRebalance td ep le maxL minL sk nowM lastM cd maxM elig true
    r.admitted = true ∧ r.httpStatus = 200 ∧ r.action = .cooldown ∧ r.plannedMigrations = 0 := by
  have h1 : ¬ (td = 0) := by omega
  have h2 : ¬ (ep ≤ le) := by omega
  have h3 : ¬ (maxL > maxScoreBps ∨ minL > maxScoreBps ∨ minL > maxL ∨ sk = 0 ∨ sk > maxScoreBps ∨ maxM = 0 ∨ maxM > maxMigrations ∨ nowM < lastM) := by omega
  have h4 : ¬ (maxL - minL < sk) := by omega
  simp [evaluateTopologyRebalance, h1, h2, h3, h4, hcd]

theorem rebalanceMigrationsStrictlyBounded
    (td ep le maxL minL sk nowM lastM cd maxM elig : Nat) (sealOk : Bool) :
    let r := evaluateTopologyRebalance td ep le maxL minL sk nowM lastM cd maxM elig sealOk
    r.plannedMigrations ≤ maxM ∧ r.plannedMigrations ≤ elig ∧ r.plannedMigrations ≤ maxMigrations := by
  unfold evaluateTopologyRebalance
  split
  · simp
  · split
    · simp
    · split
      · simp
      · split
        · simp
        · dsimp
          rename_i _ _ _ hbad
          have hmmHi : maxM ≤ maxMigrations := by omega
          split
          · simp
          · split
            · simp
            · dsimp
              refine ⟨Nat.min_le_right elig maxM, Nat.min_le_left elig maxM, ?_⟩
              exact Nat.le_trans (Nat.min_le_right elig maxM) hmmHi

theorem rebalanceZeroPolicyBits
    (td ep le maxL minL sk nowM lastM cd maxM elig : Nat) (sealOk : Bool) :
    (evaluateTopologyRebalance td ep le maxL minL sk nowM lastM cd maxM elig sealOk).policyBits = 0 := by
  unfold evaluateTopologyRebalance
  split
  · rfl
  · split
    · rfl
    · split
      · rfl
      · split
        · rfl
        · dsimp
          split
          · rfl
          · split
            · rfl
            · rfl

theorem topologyGovernorCapsAllEqualThirtyOne :
    capsAll = 31 ∧ maxScoreBps = 10000 ∧ maxBatch = 64 := by
  decide

end KontinuumEmmuTopologyGovernor
