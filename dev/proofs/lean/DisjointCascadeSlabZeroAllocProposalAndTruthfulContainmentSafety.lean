/-
  Disjoint Cascade Worker Slab Ownership, Zero-Allocation Speculative Proposal
  Contracts, and Truthful Fail-Closed Byzantine Transport Containment.

  Unbounded formal proofs verified with zero incomplete placeholders and zero
  custom axioms under `lean -DwarningAsError=true`.
-/

namespace DisjointCascadeSlabZeroAllocProposalAndTruthfulContainmentSafety

/-! ### Plane 1: Disjoint Cascade Worker Slab Ownership -/

inductive SlabHandle where
  | fanoutPoolSlot (workerId : Nat)
  | callerPrivateSlab (ownerId : Nat)
  deriving DecidableEq, Repr

/-- Legacy single-request entry point always aliased fanout pool slot 0. -/
def legacySingleRequestSlab : SlabHandle :=
  SlabHandle.fanoutPoolSlot 0

def slabsDisjoint (a b : SlabHandle) : Prop :=
  a ≠ b

theorem explicit_private_slab_disjoint_from_fanout_worker0 (ownerId : Nat) :
    slabsDisjoint (SlabHandle.callerPrivateSlab ownerId) (SlabHandle.fanoutPoolSlot 0) := by
  intro h
  cases h

theorem explicit_private_slab_disjoint_from_any_fanout_worker (ownerId wid : Nat) :
    slabsDisjoint (SlabHandle.callerPrivateSlab ownerId) (SlabHandle.fanoutPoolSlot wid) := by
  intro h
  cases h

theorem distinct_private_slabs_never_collide (id1 id2 : Nat) (hne : id1 ≠ id2) :
    slabsDisjoint (SlabHandle.callerPrivateSlab id1) (SlabHandle.callerPrivateSlab id2) := by
  intro h
  injection h with hid
  exact hne hid

theorem fanout_workers_mutually_disjoint (w1 w2 : Nat) (hne : w1 ≠ w2) :
    slabsDisjoint (SlabHandle.fanoutPoolSlot w1) (SlabHandle.fanoutPoolSlot w2) := by
  intro h
  injection h with hw
  exact hne hw

/-- Negative witness: legacy slab-0 entry point collides with fanout worker 0. -/
theorem legacy_slab0_aliases_fanout_worker0 :
    ¬ slabsDisjoint legacySingleRequestSlab (SlabHandle.fanoutPoolSlot 0) := by
  intro h
  exact h rfl

def slabCollisionCount (s1 s2 : SlabHandle) : Nat :=
  if s1 = s2 then 1 else 0

theorem caller_private_and_fanout_zero_collisions (ownerId wid : Nat) :
    slabCollisionCount (SlabHandle.callerPrivateSlab ownerId) (SlabHandle.fanoutPoolSlot wid) = 0 := by
  simp [slabCollisionCount]

/-! ### Plane 2: Zero-Allocation Single-Authority Speculative Proposal Contracts -/

inductive ProposalSurface where
  | intoBuffer (bufCap : Nat)
  | legacyConsListWrapper
  deriving DecidableEq, Repr

structure ProposalOutcome where
  written : Nat
  consCellsAllocated : Nat
  deriving DecidableEq, Repr

def runProposal (surf : ProposalSurface) (maxK avail : Nat) : ProposalOutcome :=
  match surf with
  | ProposalSurface.intoBuffer bufCap =>
      { written := Nat.min (Nat.min maxK bufCap) avail
        consCellsAllocated := 0 }
  | ProposalSurface.legacyConsListWrapper =>
      let w := Nat.min (Nat.min maxK 32) avail
      { written := w
        consCellsAllocated := w }

theorem into_buffer_zero_cons_allocation (bufCap maxK avail : Nat) :
    (runProposal (ProposalSurface.intoBuffer bufCap) maxK avail).consCellsAllocated = 0 := by
  rfl

theorem into_buffer_respects_caller_capacity (bufCap maxK avail : Nat) :
    (runProposal (ProposalSurface.intoBuffer bufCap) maxK avail).written ≤ bufCap := by
  simp [runProposal]
  omega

theorem into_buffer_respects_max_k (bufCap maxK avail : Nat) :
    (runProposal (ProposalSurface.intoBuffer bufCap) maxK avail).written ≤ maxK := by
  simp [runProposal]
  omega

theorem into_buffer_respects_available_tokens (bufCap maxK avail : Nat) :
    (runProposal (ProposalSurface.intoBuffer bufCap) maxK avail).written ≤ avail := by
  simp [runProposal]
  omega

theorem into_buffer_zero_max_k_returns_zero (bufCap avail : Nat) :
    (runProposal (ProposalSurface.intoBuffer bufCap) 0 avail).written = 0 := by
  simp [runProposal]

theorem into_buffer_zero_cap_returns_zero (maxK avail : Nat) :
    (runProposal (ProposalSurface.intoBuffer 0) maxK avail).written = 0 := by
  simp [runProposal]

/-- Unlike legacy wrapper clamped at 32, caller-supplied `bufCap >= maxK` preserves full `maxK`. -/
theorem into_buffer_no_silent_clamp_32 (bufCap maxK avail : Nat)
    (hcap : maxK ≤ bufCap) (hav : maxK ≤ avail) :
    (runProposal (ProposalSurface.intoBuffer bufCap) maxK avail).written = maxK := by
  simp [runProposal, Nat.min_eq_left hcap, Nat.min_eq_left hav]

/-- Negative witness: nonempty draft through legacy list wrapper allocates positive cons cells. -/
theorem legacy_cons_wrapper_allocates_on_nonempty (maxK avail : Nat)
    (hk : 0 < maxK) (ha : 0 < avail) :
    0 < (runProposal ProposalSurface.legacyConsListWrapper maxK avail).consCellsAllocated := by
  simp [runProposal]
  omega

/-! ### Plane 3: Truthful Fail-Closed Byzantine Transport Containment -/

inductive EvolutionEngine where
  | speculativeMesh
  | epochQuorumConsensus
  | federationMetaGovernance
  deriving DecidableEq, Repr

inductive PeerLinkState where
  | activeConnected
  | alreadyDisconnected
  | transportFaulted (errCode : Nat)
  deriving DecidableEq, Repr

inductive DisconnectResult where
  | disconnectedOk
  | raisedFault (errCode : Nat)
  deriving DecidableEq, Repr

/-- Matches `ensemble-host-disconnect-peer!`: idempotent on already-dropped peer, fault only on broken transport. -/
def evalTransportDisconnect (link : PeerLinkState) : DisconnectResult :=
  match link with
  | PeerLinkState.activeConnected => DisconnectResult.disconnectedOk
  | PeerLinkState.alreadyDisconnected => DisconnectResult.disconnectedOk
  | PeerLinkState.transportFaulted code => DisconnectResult.raisedFault code

structure ContainmentReport where
  engine : EvolutionEngine
  ledgerPenalized : Bool
  didRevoked : Bool
  mtlsDisconnected : Bool
  byzantineContained : Bool
  deriving DecidableEq, Repr

inductive ContainmentExecution where
  | emitted (report : ContainmentReport)
  | failedClosed (engine : EvolutionEngine) (errCode : Nat)
  deriving DecidableEq, Repr

/-- Fail-closed containment: propagates transport faults without falsifying report flags. -/
def executeFailClosedContainment (eng : EvolutionEngine) (link : PeerLinkState) :
    ContainmentExecution :=
  match evalTransportDisconnect link with
  | DisconnectResult.disconnectedOk =>
      ContainmentExecution.emitted
        { engine := eng
          ledgerPenalized := true
          didRevoked := true
          mtlsDisconnected := true
          byzantineContained := true }
  | DisconnectResult.raisedFault code =>
      ContainmentExecution.failedClosed eng code

/-- Legacy silent-swallow containment (`with-catch void` / `(catch (_e) #f)`): always lies `#t`. -/
def executeLegacySilentSwallowContainment (eng : EvolutionEngine) (_link : PeerLinkState) :
    ContainmentExecution :=
  ContainmentExecution.emitted
    { engine := eng
      ledgerPenalized := true
      didRevoked := true
      mtlsDisconnected := true
      byzantineContained := true }

def reportIsTruthful (link : PeerLinkState) (exec : ContainmentExecution) : Prop :=
  match exec with
  | ContainmentExecution.emitted rep =>
      (rep.mtlsDisconnected = true → evalTransportDisconnect link = DisconnectResult.disconnectedOk) ∧
      (rep.byzantineContained = true → evalTransportDisconnect link = DisconnectResult.disconnectedOk)
  | ContainmentExecution.failedClosed _ _ =>
      True

theorem fail_closed_containment_always_truthful (eng : EvolutionEngine) (link : PeerLinkState) :
    reportIsTruthful link (executeFailClosedContainment eng link) := by
  cases link with
  | activeConnected =>
      simp [executeFailClosedContainment, evalTransportDisconnect, reportIsTruthful]
  | alreadyDisconnected =>
      simp [executeFailClosedContainment, evalTransportDisconnect, reportIsTruthful]
  | transportFaulted code =>
      simp [executeFailClosedContainment, evalTransportDisconnect, reportIsTruthful]

theorem transport_fault_fails_closed_never_emits_report
    (eng : EvolutionEngine) (code : Nat) :
    executeFailClosedContainment eng (PeerLinkState.transportFaulted code) =
      ContainmentExecution.failedClosed eng code := by
  rfl

theorem already_disconnected_peer_succeeds_idempotently (eng : EvolutionEngine) :
    ∃ rep,
      executeFailClosedContainment eng PeerLinkState.alreadyDisconnected =
        ContainmentExecution.emitted rep ∧
      rep.mtlsDisconnected = true ∧
      rep.byzantineContained = true := by
  refine ⟨{ engine := eng
            ledgerPenalized := true
            didRevoked := true
            mtlsDisconnected := true
            byzantineContained := true }, rfl, rfl, rfl⟩

/-- Negative witness: silent-swallow wrapper falsifies `mtlsDisconnected` and `byzantineContained` on fault. -/
theorem legacy_silent_swallow_violates_truthfulness
    (eng : EvolutionEngine) (code : Nat) :
    ¬ reportIsTruthful (PeerLinkState.transportFaulted code)
        (executeLegacySilentSwallowContainment eng (PeerLinkState.transportFaulted code)) := by
  intro h
  simp [executeLegacySilentSwallowContainment, evalTransportDisconnect, reportIsTruthful] at h

theorem all_three_engines_fail_closed_uniformly (code : Nat) :
    executeFailClosedContainment EvolutionEngine.speculativeMesh (PeerLinkState.transportFaulted code) =
      ContainmentExecution.failedClosed EvolutionEngine.speculativeMesh code ∧
    executeFailClosedContainment EvolutionEngine.epochQuorumConsensus (PeerLinkState.transportFaulted code) =
      ContainmentExecution.failedClosed EvolutionEngine.epochQuorumConsensus code ∧
    executeFailClosedContainment EvolutionEngine.federationMetaGovernance (PeerLinkState.transportFaulted code) =
      ContainmentExecution.failedClosed EvolutionEngine.federationMetaGovernance code := by
  exact ⟨rfl, rfl, rfl⟩

/-! ### Section 4: Composite Closure Safety Theorem -/

theorem composite_closure_safety
    (ownerId wid bufCap maxK avail : Nat)
    (eng : EvolutionEngine) (link : PeerLinkState) :
    slabCollisionCount (SlabHandle.callerPrivateSlab ownerId) (SlabHandle.fanoutPoolSlot wid) = 0 ∧
    (runProposal (ProposalSurface.intoBuffer bufCap) maxK avail).consCellsAllocated = 0 ∧
    (runProposal (ProposalSurface.intoBuffer bufCap) maxK avail).written ≤ bufCap ∧
    reportIsTruthful link (executeFailClosedContainment eng link) := by
  refine ⟨caller_private_and_fanout_zero_collisions ownerId wid,
          into_buffer_zero_cons_allocation bufCap maxK avail,
          into_buffer_respects_caller_capacity bufCap maxK avail,
          fail_closed_containment_always_truthful eng link⟩

end DisjointCascadeSlabZeroAllocProposalAndTruthfulContainmentSafety
