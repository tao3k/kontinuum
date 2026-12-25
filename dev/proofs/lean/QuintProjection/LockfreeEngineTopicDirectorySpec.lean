import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for Lock-Free Engine
Index, Versioned CAS Topic Mirror, and Monotonic Affinity Directory
(`dev/proofs/quint/lockfree_engine_index_and_topic_directory_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `lockfreeDirectory_unbounded_trace_sound` proves across arbitrary `Nat`
   versions, delayed mirror deliveries, node epochs, and finite traces that:
   - zero mutex acquisitions occur (`mutexAcquisitions = 0`),
   - published topic mirror version never overshoots `stateVer` and never accepts
     a stale overwrite (`publishedVer ≤ stateVer`, `topicStaleOverwriteCount = 0`),
   - published affinity mirror version never overshoots `affVer` and incurs zero
     stale overwrites, zero ghost evictions, and zero epoch regressions, and
   - lock-free COW-first / POO-fallback engine index lookups stay coherent.
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `lockfree_engine_index_and_topic_directory_spec.qnt`
   directly by path with automatic framing over all 22 state variables and
   injects 5 surgical red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.LockfreeEngineTopicDirectory

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure LockfreeDirectoryState where
  mutexAcquisitions : Nat
  stateVer : Nat
  publishedVer : Nat
  topicStaleOverwriteCount : Nat
  affVer : Nat
  affPubVer : Nat
  affEpoch : Nat
  affPubEpoch : Nat
  affStaleOverwriteCount : Nat
  affGhostEvictionCount : Nat
  affEpochRegressedCount : Nat
  engineLookupCoherent : Bool

inductive LockfreeDirectoryEffect where
  | casTopicUpdate (publishNow : Bool)
  | deliverTopicMirror (msgVer : Nat)
  | casAffinityUpdate (bumpEpoch publishNow : Bool)
  | deliverAffinityMirror (msgVer msgEpoch : Nat)
  | engineIndexCowOrPooStep

def lockfreeDirInv (s : LockfreeDirectoryState) : Prop :=
  s.mutexAcquisitions = 0 ∧
  s.topicStaleOverwriteCount = 0 ∧
  s.publishedVer ≤ s.stateVer ∧
  s.affStaleOverwriteCount = 0 ∧
  s.affGhostEvictionCount = 0 ∧
  s.affEpochRegressedCount = 0 ∧
  s.affPubVer ≤ s.affVer ∧
  s.affPubEpoch ≤ s.affEpoch ∧
  s.engineLookupCoherent = true

def lockfreeDirAuth (s : LockfreeDirectoryState) : LockfreeDirectoryEffect → Prop
  | .casTopicUpdate _ => True
  | .deliverTopicMirror msgVer => msgVer ≤ s.stateVer
  | .casAffinityUpdate _ _ => True
  | .deliverAffinityMirror msgVer msgEpoch => msgVer ≤ s.affVer ∧ msgEpoch ≤ s.affEpoch
  | .engineIndexCowOrPooStep => True

def lockfreeDirNext (s : LockfreeDirectoryState) :
    LockfreeDirectoryEffect → LockfreeDirectoryState
  | .casTopicUpdate publishNow =>
      let nextVer := s.stateVer + 1
      { s with
          stateVer := nextVer
          publishedVer := if publishNow then nextVer else s.publishedVer }
  | .deliverTopicMirror msgVer =>
      if msgVer > s.publishedVer then
        { s with publishedVer := msgVer }
      else
        s
  | .casAffinityUpdate bumpEpoch publishNow =>
      let nextVer := s.affVer + 1
      let nextEp := if bumpEpoch then s.affEpoch + 1 else s.affEpoch
      { s with
          affVer := nextVer
          affEpoch := nextEp
          affPubVer := if publishNow then nextVer else s.affPubVer
          affPubEpoch := if publishNow then nextEp else s.affPubEpoch }
  | .deliverAffinityMirror msgVer msgEpoch =>
      if msgVer > s.affPubVer then
        { s with
            affPubVer := msgVer
            affPubEpoch := max s.affPubEpoch msgEpoch }
      else
        s
  | .engineIndexCowOrPooStep => s

@[instance_reducible] def lockfreeDirectoryProtocol :
    Protocol LockfreeDirectoryState LockfreeDirectoryEffect where
  inv := lockfreeDirInv
  authorized := lockfreeDirAuth
  transition s e s' := s' = lockfreeDirNext s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, hAPub, hAEp, hCoh⟩
    cases e with
    | casTopicUpdate publishNow =>
        dsimp only [lockfreeDirNext, lockfreeDirInv]
        cases publishNow <;> simp only [Bool.false_eq_true, ↓reduceIte]
        · exact ⟨hMut, hTStale, by omega, hAStale, hAGhost, hAReg, hAPub, hAEp, hCoh⟩
        · exact ⟨hMut, hTStale, by omega, hAStale, hAGhost, hAReg, hAPub, hAEp, hCoh⟩
    | deliverTopicMirror msgVer =>
        dsimp only [lockfreeDirNext, lockfreeDirInv]
        by_cases hGt : msgVer > s.publishedVer
        · simp only [hGt, ↓reduceIte]
          exact ⟨hMut, hTStale, hAuth, hAStale, hAGhost, hAReg, hAPub, hAEp, hCoh⟩
        · simp only [hGt, ↓reduceIte]
          exact ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, hAPub, hAEp, hCoh⟩
    | casAffinityUpdate bumpEpoch publishNow =>
        dsimp only [lockfreeDirNext, lockfreeDirInv]
        cases bumpEpoch <;> cases publishNow <;> simp only [Bool.false_eq_true, ↓reduceIte]
        · exact ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, by omega, by omega, hCoh⟩
        · exact ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, by omega, by omega, hCoh⟩
        · exact ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, by omega, by omega, hCoh⟩
        · exact ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, by omega, by omega, hCoh⟩
    | deliverAffinityMirror msgVer msgEpoch =>
        dsimp only [lockfreeDirNext, lockfreeDirInv]
        rcases hAuth with ⟨hVLe, hELe⟩
        by_cases hGt : msgVer > s.affPubVer
        · simp only [hGt, ↓reduceIte]
          exact ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, hVLe, by omega, hCoh⟩
        · simp only [hGt, ↓reduceIte]
          exact ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, hAPub, hAEp, hCoh⟩
    | engineIndexCowOrPooStep =>
        exact ⟨hMut, hTStale, hTPub, hAStale, hAGhost, hAReg, hAPub, hAEp, hCoh⟩

theorem lockfreeDirectory_unbounded_trace_sound
    {s0 s1 : LockfreeDirectoryState} {tr : List LockfreeDirectoryEffect}
    (hInit : lockfreeDirectoryProtocol.inv s0)
    (hTr : AuthorizedTrace lockfreeDirectoryProtocol.toEffectSystem s0 tr s1) :
    lockfreeDirInv s1 :=
  lockfreeDirectoryProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "stateVer", "activeSubs", "topicHistory", "publishedVer", "publishedSubs",
    "delayedTopicMirrors", "topicStaleOverwriteCount",
    "affVer", "affOwner", "affEpoch", "affHistory", "affPubVer", "affPubOwner",
    "affPubEpoch", "affDelayedMirrors", "affStaleOverwriteCount",
    "affGhostEvictionCount", "affEpochRegressedCount",
    "cowBindings", "pooSlots", "engineLookupCoherent", "mutexAcquisitions" ]

private def faultTopicStaleOverwrite : QntAction :=
  { name := "faultTopicStaleOverwrite"
    guards := []
    updates := [("topicStaleOverwriteCount", .add (v "topicStaleOverwriteCount") (.int 1))]
    includeInStep := false }

private def faultTopicVersionOvershoot : QntAction :=
  { name := "faultTopicVersionOvershoot"
    guards := []
    updates := [("publishedVer", .add (v "stateVer") (.int 1))]
    includeInStep := false }

private def faultAffinityGhostEviction : QntAction :=
  { name := "faultAffinityGhostEviction"
    guards := []
    updates := [("affGhostEvictionCount", .add (v "affGhostEvictionCount") (.int 1))]
    includeInStep := false }

private def faultAffinityEpochRegression : QntAction :=
  { name := "faultAffinityEpochRegression"
    guards := []
    updates := [("affEpochRegressedCount", .add (v "affEpochRegressedCount") (.int 1))]
    includeInStep := false }

private def faultEngineIndexIncoherent : QntAction :=
  { name := "faultEngineIndexIncoherent"
    guards := []
    updates := [("engineLookupCoherent", .bool false)]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultTopicStaleOverwrite,
          faultTopicVersionOvershoot,
          faultAffinityGhostEviction,
          faultAffinityEpochRegression,
          faultEngineIndexIncoherent ],
      QntSpec.addRuns
        [ { name := "lockfreeDirectoryFullInterleaveTest"
            steps :=
              [ .call "casSubscribe" [],
                .call "affinityPut" [],
                .call "affinityAdvanceEpoch" [],
                .call "casUnsubscribe" [],
                .call "lockFreeEngineIndexOp" [],
                .call "affinityEvictNode" [],
                .call "lockFreeEngineIndexOp" [],
                .expect (.conj
                  [ v "invAll",
                    .eq (v "mutexAcquisitions") (.int 0),
                    v "engineLookupCoherent" ]) ] },
          { name := "faultTopicStaleOverwriteRefutedTest"
            steps :=
              [ .call "casSubscribe" [],
                .call "faultTopicStaleOverwrite" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultTopicVersionOvershootRefutedTest"
            steps :=
              [ .call "faultTopicVersionOvershoot" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultAffinityGhostEvictionRefutedTest"
            steps :=
              [ .call "affinityPut" [],
                .call "faultAffinityGhostEviction" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultAffinityEpochRegressionRefutedTest"
            steps :=
              [ .call "affinityAdvanceEpoch" [],
                .call "faultAffinityEpochRegression" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultEngineIndexIncoherentRefutedTest"
            steps :=
              [ .call "lockFreeEngineIndexOp" [],
                .call "faultEngineIndexIncoherent" [],
                .expect (.not (v "invAll")) ] } ] ]
    (QntSpec.inheritFromFile
      "lockfree_engine_index_and_topic_directory_adversarial"
      "./lockfree_engine_index_and_topic_directory_spec"
      "lockfree_engine_index_and_topic_directory_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/lockfree_engine_index_and_topic_directory_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/LockfreeEngineTopicDirectorySpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Lock-Free Engine Index & Topic Directory."
  positive := adversarialSpec

end Kontinuum.QuintProjection.LockfreeEngineTopicDirectory
