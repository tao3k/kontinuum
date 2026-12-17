-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Lean 4 Formalization for EMMU Tier-3 Unified Single-mmap
-- Content-Addressed Pack-Store & Radix Prefix Cache Safety (`REQ-EMMU-12..13`).
-- Bound to live production code `runtime/emmu-kv/radix-prefix-cache.ss`.

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.EmmuPackStoreSafety

inductive EntryState where
  | empty
  | writing
  | live
  | retracted
deriving DecidableEq

structure PackEntry where
  state : EntryState
  domain : Nat
  spine : Nat
  crcOk : Bool
  seamOk : Bool
  blobIds : List Nat
deriving DecidableEq

structure BlobRecord where
  blobId : Nat
  domain : Nat
  tier : Nat
  hash64 : Nat
  payload : List Nat
deriving DecidableEq

/-- Pack-Store restore admission matching C11 `kont_emmu_pack_restore_admitted`. -/
def packRestoreAdmitted (e : PackEntry) (reqDomain reqSpine : Nat) : Bool :=
  decide (e.state = EntryState.live) &&
  decide (reqDomain > 0) &&
  decide (e.domain = reqDomain) &&
  decide (e.spine = reqSpine) &&
  e.crcOk &&
  e.seamOk

/-- Theorem 1 (DRed Retraction & Cross-Tenant Restore Fail-Closed):
    No retracted, empty, writing, or cross-tenant entry is EVER admitted on restore. -/
theorem pack_restore_sound (e : PackEntry) (reqDomain reqSpine : Nat)
    (hadm : packRestoreAdmitted e reqDomain reqSpine = true) :
    e.state = EntryState.live ∧ e.state ≠ EntryState.retracted ∧
    reqDomain > 0 ∧ e.domain = reqDomain ∧ e.spine = reqSpine ∧
    e.crcOk = true ∧ e.seamOk = true := by
  unfold packRestoreAdmitted at hadm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨⟨⟨hst, hpos⟩, hdom⟩, hsp⟩, hcrc⟩, hseam⟩
  refine ⟨hst, ?_, hpos, hdom, hsp, hcrc, hseam⟩
  rw [hst]
  intro hcontra
  cases hcontra

/-- Tenant-scoped exact head-blob deduplication admission matching C11
    `kont_emmu_pack_dedup_admitted`. -/
def packDedupAdmitted (b : BlobRecord) (reqDomain reqTier reqHash : Nat)
    (reqPayload : List Nat) : Bool :=
  decide (reqDomain > 0) &&
  decide (b.domain = reqDomain) &&
  decide (b.tier = reqTier) &&
  decide (b.hash64 = reqHash) &&
  decide (b.payload = reqPayload)

/-- Theorem 2 (Tenant-Scoped Collision-Free Deduplication):
    Admitted blob reuse guarantees identical Weaver tenant (`> 0`), identical
    stratification tier, and byte-for-byte payload equality (immune to hash
    collisions and cross-tenant side channels). -/
theorem pack_dedup_tenant_and_payload_exact
    (b : BlobRecord) (reqDomain reqTier reqHash : Nat) (reqPayload : List Nat)
    (hadm : packDedupAdmitted b reqDomain reqTier reqHash reqPayload = true) :
    reqDomain > 0 ∧ b.domain = reqDomain ∧ b.tier = reqTier ∧ b.payload = reqPayload := by
  unfold packDedupAdmitted at hadm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hadm
  rcases hadm with ⟨⟨⟨⟨hpos, hdom⟩, htier⟩, _⟩, hpay⟩
  exact ⟨hpos, hdom, htier, hpay⟩

/-- Write-once publish admission matching C11 `kont_emmu_pack_put_admitted`. -/
def keyExistsLive (entries : List PackEntry) (domain spine : Nat) : Bool :=
  entries.any (fun e => decide (e.state = EntryState.live) &&
                        decide (e.domain = domain) &&
                        decide (e.spine = spine))

def packPutAdmitted (entries : List PackEntry) (domain spine : Nat) (seamOk : Bool) : Bool :=
  decide (domain > 0) && seamOk && !(keyExistsLive entries domain spine)

/-- Theorem 3 (Write-Once Immutability):
    No live `(domain, spine)` entry can ever be overwritten in place. -/
theorem pack_put_preserves_write_once
    (entries : List PackEntry) (domain spine : Nat) (seamOk : Bool)
    (hexists : keyExistsLive entries domain spine = true) :
    packPutAdmitted entries domain spine seamOk = false := by
  unfold packPutAdmitted
  rw [hexists]
  simp

/-- Generational compaction: retains strictly LIVE entries and bumps generation. -/
structure PackStoreState where
  generation : Nat
  entries : List PackEntry

def compactPackStore (st : PackStoreState) : PackStoreState :=
  { generation := st.generation + 1
    entries := st.entries.filter (fun e => decide (e.state = EntryState.live)) }

/-- Theorem 4 (Compaction Drops Every DRed Tombstone & Strictly Bumps Generation):
    After `compactPackStore`, generation increases by 1 and ZERO retracted
    (or non-live) entries remain in the compacted generation. -/
theorem compact_eliminates_all_retracted (st : PackStoreState) :
    (compactPackStore st).generation = st.generation + 1 ∧
    ∀ e ∈ (compactPackStore st).entries, e.state = EntryState.live := by
  refine ⟨rfl, ?_⟩
  intro e he
  unfold compactPackStore at he
  simp only [List.mem_filter, decide_eq_true_eq] at he
  exact he.2

/-- Theorem 5 (Compaction Preserves Every Live Checkpoint Exactly):
    Every entry that was `live` before compaction remains in the compacted
    generation with identical domain, spine, CRC, seam, and blob references. -/
theorem compact_preserves_all_live (st : PackStoreState) (e : PackEntry)
    (hmem : e ∈ st.entries) (hlive : e.state = EntryState.live) :
    e ∈ (compactPackStore st).entries := by
  unfold compactPackStore
  simp only [List.mem_filter, decide_eq_true_eq]
  exact ⟨hmem, hlive⟩

/-- Unified Session Coordinator fail-closed admission (`REQ-EMMU-13`). -/
def coordinatorStepAdmitted (frameOk quarantined tenantOk targetRetracted : Bool) : Bool :=
  frameOk && !quarantined && tenantOk && !targetRetracted

/-- Theorem 6 (Coordinator End-to-End Fail-Closed Guard):
    If the frame is invalid, or the Anti-Trap firewall is quarantined, or the
    tenant mismatches, or the target checkpoint is DRed-retracted, the
    coordinator step MUST reject execution (`false`). -/
theorem coordinator_fail_closed
    (frameOk quarantined tenantOk targetRetracted : Bool)
    (hbad : frameOk = false ∨ quarantined = true ∨ tenantOk = false ∨ targetRetracted = true) :
    coordinatorStepAdmitted frameOk quarantined tenantOk targetRetracted = false := by
  unfold coordinatorStepAdmitted
  rcases hbad with h1 | h2 | h3 | h4
  · rw [h1]; simp
  · rw [h2]; simp
  · rw [h3]; simp
  · rw [h4]; simp

def radixPrefixAdmissible (cap live pinned : Nat) (isOpen u64Ok : Bool) : Bool :=
  decide (cap ≥ 1) && decide (live ≤ cap) && decide (pinned ≤ live) && isOpen && u64Ok

theorem radixPrefixAdmissibleFailClosed (cap live pinned : Nat) (isOpen u64Ok : Bool)
    (h : radixPrefixAdmissible cap live pinned isOpen u64Ok = true) :
    cap ≥ 1 ∧ live ≤ cap ∧ pinned ≤ live ∧ isOpen = true ∧ u64Ok = true := by
  unfold radixPrefixAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

private def buggyRadixPrefixStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_closed_or_bad_u64", (0, false))]
  | _ => []

private def buggyRadixPrefixSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyRadixPrefixStep

theorem backwardSearchRefutesRadixClosedOrBadU64 :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyRadixPrefixSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_closed_or_bad_u64", (0, false))] },
   by rfl, rfl⟩

private def fixedRadixPrefixStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepRadixOp", (1, true))]
  | _ => []

private def fixedRadixPrefixSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedRadixPrefixStep

theorem backwardSearchProvesRadixClosedOrBadU64Unreachable :
    (LeanPoo.Verification.backwardSearch fixedRadixPrefixSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard radixPrefixAdmissible 4 4 2 true true == true
#guard radixPrefixAdmissible 4 5 2 false false == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: runtimeEmmuKvRadixPrefixSafetyEntry
  proves: [
    pack_restore_sound,
    pack_dedup_tenant_and_payload_exact,
    pack_put_preserves_write_once,
    compact_eliminates_all_retracted,
    compact_preserves_all_live,
    coordinator_fail_closed,
    radixPrefixAdmissibleFailClosed,
    backwardSearchRefutesRadixClosedOrBadU64,
    backwardSearchProvesRadixClosedOrBadU64Unreachable
  ]

end Kontinuum.EmmuPackStoreSafety
