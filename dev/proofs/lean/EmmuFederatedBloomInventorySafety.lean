-- dev/proofs/lean/EmmuFederatedBloomInventorySafety.lean
--
-- Standalone Zero-Import Lean 4 Formal Safety Proofs for Scheme-First
-- Federated EMMU Merkle Prefix Bloom Inventory Gossip,
-- Zero-False-Negative Hot-Prefix Discovery & Bounded Read-Only Replica Prewarm
-- (Runtime.emmu +federated-bloom-inventory).
--
-- Zero imports, zero unproved holes, zero digits in any identifier, -DwarningAsError=true.

namespace EmmuFederatedBloomInventorySafety

def bloomBitCount : Nat := 256
def maxPrefixCount : Nat := 65536
def maxTtlMs : Nat := 3600000
def maxPrewarmBlocks : Nat := 64

def iteMin (a b : Nat) : Nat :=
  if a ≤ b then a else b

theorem iteMinLeLeft (a b : Nat) : iteMin a b ≤ a := by
  unfold iteMin
  split <;> omega

theorem iteMinLeRight (a b : Nat) : iteMin a b ≤ b := by
  unfold iteMin
  split <;> omega

theorem iteMinPos (a b : Nat) (ha : a > 0) (hb : b > 0) : iteMin a b > 0 := by
  unfold iteMin
  split <;> omega

-- ---------------------------------------------------------------------------
-- 1. Pure Deterministic Four-Probe Bloom Bitset Model
-- ---------------------------------------------------------------------------

structure BloomProbes where
  probeA : Nat
  probeB : Nat
  probeC : Nat
  probeD : Nat

def emptyBloom : Nat → Bool := fun _ => false

def bloomInsert (b : Nat → Bool) (p : BloomProbes) : Nat → Bool :=
  fun idx =>
    b idx || idx == p.probeA || idx == p.probeB || idx == p.probeC || idx == p.probeD

def bloomContains (b : Nat → Bool) (p : BloomProbes) : Bool :=
  b p.probeA && b p.probeB && b p.probeC && b p.probeD

def bloomMergeOr (a b : Nat → Bool) : Nat → Bool :=
  fun idx => a idx || b idx

theorem bloomEmptyNeverContains (p : BloomProbes) :
    bloomContains emptyBloom p = false := by
  simp [bloomContains, emptyBloom]

theorem bloomInsertZeroFalseNegative (b : Nat → Bool) (p : BloomProbes) :
    bloomContains (bloomInsert b p) p = true := by
  simp [bloomContains, bloomInsert]

theorem bloomInsertMonotone (b : Nat → Bool) (p q : BloomProbes)
    (h : bloomContains b q = true) :
    bloomContains (bloomInsert b p) q = true := by
  simp [bloomContains, bloomInsert] at h ⊢
  rcases h with ⟨⟨⟨ha, hb⟩, hc⟩, hd⟩
  simp [ha, hb, hc, hd]

theorem bloomMergeOrPreservesLeft (a b : Nat → Bool) (p : BloomProbes)
    (h : bloomContains a p = true) :
    bloomContains (bloomMergeOr a b) p = true := by
  simp [bloomContains, bloomMergeOr] at h ⊢
  rcases h with ⟨⟨⟨ha, hb⟩, hc⟩, hd⟩
  simp [ha, hb, hc, hd]

theorem bloomMergeOrPreservesRight (a b : Nat → Bool) (p : BloomProbes)
    (h : bloomContains b p = true) :
    bloomContains (bloomMergeOr a b) p = true := by
  simp [bloomContains, bloomMergeOr] at h ⊢
  rcases h with ⟨⟨⟨ha, hb⟩, hc⟩, hd⟩
  simp [ha, hb, hc, hd]

theorem bloomMergeOrCommutative (a b : Nat → Bool) (idx : Nat) :
    bloomMergeOr a b idx = bloomMergeOr b a idx := by
  simp [bloomMergeOr, Bool.or_comm]

theorem bloomMergeOrIdempotent (a : Nat → Bool) (idx : Nat) :
    bloomMergeOr a a idx = a idx := by
  simp [bloomMergeOr]

def countBitsUpTo (f : Nat → Bool) : Nat → Nat
  | 0 => 0
  | n + 1 => countBitsUpTo f n + (if f n then 1 else 0)

theorem countBitsMonotone (f g : Nat → Bool)
    (hfg : ∀ i, f i = true → g i = true) :
    ∀ n, countBitsUpTo f n ≤ countBitsUpTo g n := by
  intro n
  induction n with
  | zero => simp [countBitsUpTo]
  | succ k ih =>
    unfold countBitsUpTo
    cases hf : f k
    · cases hg : g k <;> simp <;> omega
    · have hg : g k = true := hfg k hf
      simp [hg]
      omega

theorem countBitsLeLimit (f : Nat → Bool) :
    ∀ n, countBitsUpTo f n ≤ n := by
  intro n
  induction n with
  | zero => simp [countBitsUpTo]
  | succ k ih =>
    unfold countBitsUpTo
    cases f k <;> simp <;> omega

def bloomOverlapCount (a b : Nat → Bool) : Nat :=
  countBitsUpTo (fun i => a i && b i) bloomBitCount

def bloomPopcount (a : Nat → Bool) : Nat :=
  countBitsUpTo a bloomBitCount

def bloomUnionCount (a b : Nat → Bool) : Nat :=
  countBitsUpTo (bloomMergeOr a b) bloomBitCount

theorem bloomOverlapLeLeft (a b : Nat → Bool) :
    bloomOverlapCount a b ≤ bloomPopcount a := by
  apply countBitsMonotone
  intro i hi
  cases ha : a i
  · simp [ha] at hi
  · rfl

theorem bloomOverlapLeRight (a b : Nat → Bool) :
    bloomOverlapCount a b ≤ bloomPopcount b := by
  apply countBitsMonotone
  intro i hi
  cases hb : b i
  · simp [hb] at hi
  · rfl

theorem bloomUnionGeLeft (a b : Nat → Bool) :
    bloomPopcount a ≤ bloomUnionCount a b := by
  apply countBitsMonotone
  intro i hi
  simp [bloomMergeOr, hi]

theorem bloomUnionLeCapacity (a b : Nat → Bool) :
    bloomUnionCount a b ≤ bloomBitCount := by
  exact countBitsLeLimit (bloomMergeOr a b) bloomBitCount

-- ---------------------------------------------------------------------------
-- 2. Gossip Anti-Entropy Admission Safety
-- ---------------------------------------------------------------------------

inductive GossipStatus where
  | admitted
  | zeroTenant
  | invalidBounds
  | tamperedSeal
  | staleEpoch
  | expiredTtl
  deriving DecidableEq

structure GossipDecision where
  httpStatus : Nat
  status : GossipStatus
  admitted : Bool
  nextEpoch : Nat
  policyBits : Nat

def admitGossipDigest
    (tenantDomain inventoryEpoch lastEpoch prefixCount ttlMs sentMs nowMs : Nat)
    (sealOk : Bool) : GossipDecision :=
  if tenantDomain = 0 then
    { httpStatus := 403, status := .zeroTenant, admitted := false, nextEpoch := lastEpoch, policyBits := 0 }
  else if inventoryEpoch = 0 ∨ prefixCount > maxPrefixCount ∨ ttlMs = 0 ∨ ttlMs > maxTtlMs then
    { httpStatus := 400, status := .invalidBounds, admitted := false, nextEpoch := lastEpoch, policyBits := 0 }
  else if sealOk = false then
    { httpStatus := 422, status := .tamperedSeal, admitted := false, nextEpoch := lastEpoch, policyBits := 0 }
  else if inventoryEpoch ≤ lastEpoch then
    { httpStatus := 409, status := .staleEpoch, admitted := false, nextEpoch := lastEpoch, policyBits := 0 }
  else if nowMs > sentMs ∧ nowMs - sentMs > ttlMs then
    { httpStatus := 410, status := .expiredTtl, admitted := false, nextEpoch := lastEpoch, policyBits := 0 }
  else
    { httpStatus := 200, status := .admitted, admitted := true, nextEpoch := inventoryEpoch, policyBits := 0 }

theorem gossipZeroTenantForbidden
    (ep lep pc ttl sms nms : Nat) (sealOk : Bool) :
    let d := admitGossipDigest 0 ep lep pc ttl sms nms sealOk
    d.httpStatus = 403 ∧ d.status = .zeroTenant ∧ d.admitted = false := by
  simp [admitGossipDigest]

theorem gossipTamperedSealRejected
    (td ep lep pc ttl sms nms : Nat)
    (htd : td ≠ 0)
    (hbounds : ¬(ep = 0 ∨ pc > maxPrefixCount ∨ ttl = 0 ∨ ttl > maxTtlMs)) :
    let d := admitGossipDigest td ep lep pc ttl sms nms false
    d.httpStatus = 422 ∧ d.status = .tamperedSeal ∧ d.admitted = false := by
  simp only [admitGossipDigest, htd, hbounds, ↓reduceIte, and_self]

theorem gossipStaleEpochRejected
    (td ep lep pc ttl sms nms : Nat)
    (htd : td ≠ 0)
    (hbounds : ¬(ep = 0 ∨ pc > maxPrefixCount ∨ ttl = 0 ∨ ttl > maxTtlMs))
    (hstale : ep ≤ lep) :
    let d := admitGossipDigest td ep lep pc ttl sms nms true
    d.httpStatus = 409 ∧ d.status = .staleEpoch ∧ d.admitted = false ∧ d.nextEpoch = lep := by
  simp only [admitGossipDigest, htd, hbounds, hstale, Bool.true_eq_false, ↓reduceIte, and_self]

theorem gossipExpiredTtlRejected
    (td ep lep pc ttl sms nms : Nat)
    (htd : td ≠ 0)
    (hbounds : ¬(ep = 0 ∨ pc > maxPrefixCount ∨ ttl = 0 ∨ ttl > maxTtlMs))
    (hfresh : ¬(ep ≤ lep))
    (hexp : nms > sms ∧ nms - sms > ttl) :
    let d := admitGossipDigest td ep lep pc ttl sms nms true
    d.httpStatus = 410 ∧ d.status = .expiredTtl ∧ d.admitted = false := by
  simp only [admitGossipDigest, htd, hbounds, hfresh, hexp, Bool.true_eq_false, ↓reduceIte, and_self]

theorem gossipValidAdmittedStrictEpochIncrease
    (td ep lep pc ttl sms nms : Nat)
    (htd : td ≠ 0)
    (hbounds : ¬(ep = 0 ∨ pc > maxPrefixCount ∨ ttl = 0 ∨ ttl > maxTtlMs))
    (hfresh : ¬(ep ≤ lep))
    (hlive : ¬(nms > sms ∧ nms - sms > ttl)) :
    let d := admitGossipDigest td ep lep pc ttl sms nms true
    d.httpStatus = 200 ∧ d.admitted = true ∧ d.nextEpoch > lep := by
  simp only [admitGossipDigest, htd, hbounds, hfresh, hlive, Bool.true_eq_false, ↓reduceIte]
  exact ⟨trivial, trivial, by omega⟩

theorem gossipPolicyBitsAlwaysZero
    (td ep lep pc ttl sms nms : Nat) (sealOk : Bool) :
    (admitGossipDigest td ep lep pc ttl sms nms sealOk).policyBits = 0 := by
  unfold admitGossipDigest
  split <;> try rfl
  split <;> try rfl
  split <;> try rfl
  split <;> try rfl
  split <;> rfl

-- ---------------------------------------------------------------------------
-- 3. Bounded Read-Only Replica Prewarm Admission Safety
-- ---------------------------------------------------------------------------

inductive PrewarmAction where
  | prewarm
  | skipAlreadyWarm
  | skipCold
  | zeroTenant
  | invalidBounds
  | targetUnavailable
  | reserveHeadroom
  deriving DecidableEq

structure PrewarmDecision where
  httpStatus : Nat
  action : PrewarmAction
  admitted : Bool
  plannedBlocks : Nat
  remainingFreeBlocks : Nat
  policyBits : Nat

def planReplicaPrewarm
    (tenantDomain hitCount hotThreshold requestedBlocks maxBlocks freeKvBlocks minReserveBlocks : Nat)
    (alreadyResident targetDraining targetCircuitOpen : Bool) : PrewarmDecision :=
  if tenantDomain = 0 then
    { httpStatus := 403, action := .zeroTenant, admitted := false,
      plannedBlocks := 0, remainingFreeBlocks := freeKvBlocks, policyBits := 0 }
  else if requestedBlocks = 0 ∨ requestedBlocks > maxPrewarmBlocks ∨
          maxBlocks = 0 ∨ maxBlocks > maxPrewarmBlocks ∨ hotThreshold = 0 then
    { httpStatus := 400, action := .invalidBounds, admitted := false,
      plannedBlocks := 0, remainingFreeBlocks := freeKvBlocks, policyBits := 0 }
  else if targetDraining = true ∨ targetCircuitOpen = true then
    { httpStatus := 503, action := .targetUnavailable, admitted := false,
      plannedBlocks := 0, remainingFreeBlocks := freeKvBlocks, policyBits := 0 }
  else if alreadyResident = true then
    { httpStatus := 200, action := .skipAlreadyWarm, admitted := true,
      plannedBlocks := 0, remainingFreeBlocks := freeKvBlocks, policyBits := 0 }
  else if hitCount < hotThreshold then
    { httpStatus := 200, action := .skipCold, admitted := true,
      plannedBlocks := 0, remainingFreeBlocks := freeKvBlocks, policyBits := 0 }
  else if freeKvBlocks ≤ minReserveBlocks then
    { httpStatus := 503, action := .reserveHeadroom, admitted := false,
      plannedBlocks := 0, remainingFreeBlocks := freeKvBlocks, policyBits := 0 }
  else
    let avail := freeKvBlocks - minReserveBlocks
    let cap := iteMin requestedBlocks maxBlocks
    let planned := iteMin cap avail
    { httpStatus := 200, action := .prewarm, admitted := true,
      plannedBlocks := planned, remainingFreeBlocks := freeKvBlocks - planned, policyBits := 0 }

theorem prewarmZeroTenantForbidden
    (hc ht req mxb free resv : Nat) (res drn cir : Bool) :
    let d := planReplicaPrewarm 0 hc ht req mxb free resv res drn cir
    d.httpStatus = 403 ∧ d.plannedBlocks = 0 ∧ d.admitted = false := by
  simp [planReplicaPrewarm]

theorem prewarmTargetUnavailableRejected
    (td hc ht req mxb free resv : Nat) (res drn cir : Bool)
    (htd : td ≠ 0)
    (hb : ¬(req = 0 ∨ req > maxPrewarmBlocks ∨ mxb = 0 ∨ mxb > maxPrewarmBlocks ∨ ht = 0))
    (hunavail : drn = true ∨ cir = true) :
    let d := planReplicaPrewarm td hc ht req mxb free resv res drn cir
    d.httpStatus = 503 ∧ d.action = .targetUnavailable ∧ d.plannedBlocks = 0 := by
  simp only [planReplicaPrewarm, htd, hb, hunavail, ↓reduceIte, and_self]

theorem prewarmAlreadyWarmSkipsZeroBlocks
    (td hc ht req mxb free resv : Nat)
    (htd : td ≠ 0)
    (hb : ¬(req = 0 ∨ req > maxPrewarmBlocks ∨ mxb = 0 ∨ mxb > maxPrewarmBlocks ∨ ht = 0)) :
    let d := planReplicaPrewarm td hc ht req mxb free resv true false false
    d.httpStatus = 200 ∧ d.action = .skipAlreadyWarm ∧ d.plannedBlocks = 0 := by
  simp only [planReplicaPrewarm, htd, hb, Bool.false_eq_true, or_self, ↓reduceIte, and_self]

theorem prewarmColdPrefixSkipsZeroBlocks
    (td hc ht req mxb free resv : Nat)
    (htd : td ≠ 0)
    (hb : ¬(req = 0 ∨ req > maxPrewarmBlocks ∨ mxb = 0 ∨ mxb > maxPrewarmBlocks ∨ ht = 0))
    (hcold : hc < ht) :
    let d := planReplicaPrewarm td hc ht req mxb free resv false false false
    d.httpStatus = 200 ∧ d.action = .skipCold ∧ d.plannedBlocks = 0 := by
  simp only [planReplicaPrewarm, htd, hb, hcold, Bool.false_eq_true, or_self, ↓reduceIte, and_self]

theorem prewarmReserveBreachRejected
    (td hc ht req mxb free resv : Nat)
    (htd : td ≠ 0)
    (hb : ¬(req = 0 ∨ req > maxPrewarmBlocks ∨ mxb = 0 ∨ mxb > maxPrewarmBlocks ∨ ht = 0))
    (hhot : ¬(hc < ht))
    (hresv : free ≤ resv) :
    let d := planReplicaPrewarm td hc ht req mxb free resv false false false
    d.httpStatus = 503 ∧ d.action = .reserveHeadroom ∧ d.plannedBlocks = 0 := by
  simp only [planReplicaPrewarm, htd, hb, hhot, hresv, Bool.false_eq_true, or_self, ↓reduceIte, and_self]

theorem prewarmAdmittedBoundedAndPreservesReserve
    (td hc ht req mxb free resv : Nat)
    (htd : td ≠ 0)
    (hb : ¬(req = 0 ∨ req > maxPrewarmBlocks ∨ mxb = 0 ∨ mxb > maxPrewarmBlocks ∨ ht = 0))
    (hhot : ¬(hc < ht))
    (hfree : ¬(free ≤ resv)) :
    let d := planReplicaPrewarm td hc ht req mxb free resv false false false
    d.httpStatus = 200 ∧
    d.action = .prewarm ∧
    d.plannedBlocks > 0 ∧
    d.plannedBlocks ≤ req ∧
    d.plannedBlocks ≤ mxb ∧
    d.plannedBlocks ≤ maxPrewarmBlocks ∧
    d.remainingFreeBlocks ≥ resv ∧
    d.plannedBlocks + d.remainingFreeBlocks = free := by
  simp only [planReplicaPrewarm, htd, hb, hhot, hfree, Bool.false_eq_true, or_self, ↓reduceIte]
  have hreqPos : req > 0 := by omega
  have hmxbPos : mxb > 0 := by omega
  have hmxbLe : mxb ≤ maxPrewarmBlocks := by omega
  have havailPos : free - resv > 0 := by omega
  have hcapPos : iteMin req mxb > 0 := iteMinPos req mxb hreqPos hmxbPos
  have hcapLeReq : iteMin req mxb ≤ req := iteMinLeLeft req mxb
  have hcapLeMxb : iteMin req mxb ≤ mxb := iteMinLeRight req mxb
  have hplanPos : iteMin (iteMin req mxb) (free - resv) > 0 :=
    iteMinPos (iteMin req mxb) (free - resv) hcapPos havailPos
  have hplanLeCap : iteMin (iteMin req mxb) (free - resv) ≤ iteMin req mxb :=
    iteMinLeLeft (iteMin req mxb) (free - resv)
  have hplanLeAvail : iteMin (iteMin req mxb) (free - resv) ≤ free - resv :=
    iteMinLeRight (iteMin req mxb) (free - resv)
  exact ⟨trivial, trivial, hplanPos, by omega, by omega, by omega, by omega, by omega⟩

theorem prewarmPolicyBitsAlwaysZero
    (td hc ht req mxb free resv : Nat) (res drn cir : Bool) :
    (planReplicaPrewarm td hc ht req mxb free resv res drn cir).policyBits = 0 := by
  unfold planReplicaPrewarm
  split <;> try rfl
  split <;> try rfl
  split <;> try rfl
  split <;> try rfl
  split <;> try rfl
  split <;> rfl

end EmmuFederatedBloomInventorySafety
