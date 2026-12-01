-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal invariants for strict one-shot AuthorizedEffectToken mediation
-- (nonce fence, execution-root linearity, revocation-epoch binding, and
-- indeterminate observation nonce consumption) and multi-provider exchange
-- join soundness (Theorems 128-132).

namespace Kontinuum.StrictEffectMediationAndExchangeJoin

inductive MediationOutcome where
  | committed
  | indeterminate
  | rejected
  deriving DecidableEq, Repr

inductive MediationCode where
  | rootCommitted
  | observationUnavailable
  | executionRootFork
  | tokenReuse
  | staleRevocationEpoch
  | validationFailed
  deriving DecidableEq, Repr

structure MediationState where
  executionRoot   : Nat
  sequence        : Nat
  consumedNonces  : List Nat
  revocationEpoch : Nat
  deriving DecidableEq, Repr

structure EffectToken where
  nonce           : Nat
  revocationEpoch : Nat
  validBinding    : Bool
  deriving DecidableEq, Repr

structure MediationResult where
  nextState : MediationState
  accepted  : Bool
  outcome   : MediationOutcome
  code      : MediationCode
  deriving DecidableEq, Repr

def strictMediate
    (st : MediationState)
    (tok : EffectToken)
    (expectedRoot : Nat)
    (liveRevocationEpoch : Nat)
    (observation : Option Nat) : MediationResult :=
  if expectedRoot != st.executionRoot then
    { nextState := st, accepted := false, outcome := .rejected, code := .executionRootFork }
  else if tok.nonce ∈ st.consumedNonces then
    { nextState := st, accepted := false, outcome := .rejected, code := .tokenReuse }
  else if st.revocationEpoch != liveRevocationEpoch || tok.revocationEpoch != liveRevocationEpoch then
    { nextState := st, accepted := false, outcome := .rejected, code := .staleRevocationEpoch }
  else if !tok.validBinding then
    { nextState := st, accepted := false, outcome := .rejected, code := .validationFailed }
  else
    match observation with
    | none =>
        { nextState := { st with sequence := st.sequence + 1, consumedNonces := tok.nonce :: st.consumedNonces }
        , accepted := true
        , outcome := .indeterminate
        , code := .observationUnavailable }
    | some obsRoot =>
        { nextState := { st with executionRoot := obsRoot, sequence := st.sequence + 1, consumedNonces := tok.nonce :: st.consumedNonces }
        , accepted := true
        , outcome := .committed
        , code := .rootCommitted }

/-- Theorem 128: Reusing an already-consumed token nonce is rejected without mutating state. -/
theorem strict_mediation_forbids_token_reuse
    (st : MediationState) (tok : EffectToken)
    (liveRev : Nat) (obs : Option Nat)
    (hSpent : tok.nonce ∈ st.consumedNonces) :
    let res := strictMediate st tok st.executionRoot liveRev obs
    res.accepted = false ∧ res.code = .tokenReuse ∧ res.nextState = st := by
  simp [strictMediate, hSpent]

/-- Theorem 129: Forking from a mismatched execution root is rejected without mutating state. -/
theorem strict_mediation_forbids_execution_root_fork
    (st : MediationState) (tok : EffectToken)
    (expectedRoot liveRev : Nat) (obs : Option Nat)
    (hFork : expectedRoot ≠ st.executionRoot) :
    let res := strictMediate st tok expectedRoot liveRev obs
    res.accepted = false ∧ res.code = .executionRootFork ∧ res.nextState = st := by
  simp [strictMediate, hFork]

/-- Theorem 130: Consuming a token under a stale revocation epoch is rejected without mutating state. -/
theorem strict_mediation_forbids_stale_revocation_epoch
    (st : MediationState) (tok : EffectToken)
    (liveRev : Nat) (obs : Option Nat)
    (hFresh : tok.nonce ∉ st.consumedNonces)
    (hStale : tok.revocationEpoch ≠ liveRev) :
    let res := strictMediate st tok st.executionRoot liveRev obs
    res.accepted = false ∧ res.code = .staleRevocationEpoch ∧ res.nextState = st := by
  simp [strictMediate, hFresh, hStale]

/-- Theorem 131: An indeterminate observation still fences the nonce while keeping executionRoot fixed. -/
theorem indeterminate_observation_still_consumes_nonce
    (st : MediationState) (tok : EffectToken)
    (hFresh : tok.nonce ∉ st.consumedNonces)
    (hRev : tok.revocationEpoch = st.revocationEpoch)
    (hBind : tok.validBinding = true) :
    let res := strictMediate st tok st.executionRoot st.revocationEpoch none
    res.outcome = .indeterminate ∧
    res.nextState.executionRoot = st.executionRoot ∧
    tok.nonce ∈ res.nextState.consumedNonces := by
  simp [strictMediate, hFresh, hRev, hBind]

structure ExchangeJoinInput where
  hasSameGenConflict : Bool
  allRequiredComplete : Bool
  deriving DecidableEq, Repr

def joinProviderReceipts (inp : ExchangeJoinInput) : Bool :=
  (!inp.hasSameGenConflict) && inp.allRequiredComplete

/-- Theorem 132: Provider exchange publishes iff there is no same-generation conflict and all required providers completed. -/
theorem provider_exchange_join_rejects_conflict_or_missing (inp : ExchangeJoinInput) :
    joinProviderReceipts inp = true ↔
      (inp.hasSameGenConflict = false ∧ inp.allRequiredComplete = true) := by
  simp [joinProviderReceipts, Bool.and_eq_true]

end Kontinuum.StrictEffectMediationAndExchangeJoin
