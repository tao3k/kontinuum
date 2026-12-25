-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationRetentionChoice
import LeanPoo.Object.Indexed
import ComponentClosure

namespace Kontinuum.OrgEditRetentionFrontier
open LeanPoo LeanPoo.Object StructuralContextReads
namespace Org

abbrev Values := fun (_ : String) => Nat
private def project (rev : Nat) : Declaration String Values :=
  Declaration.empty.withValue "CONTENT_REV" rev
private def leaf : Declaration String Values := Declaration.empty
private def schema (rev : Nat) : Schema String Values where
  graph := ⟨[⟨"Project",[],false⟩, ⟨"OrgView",[["Project"]],false⟩]⟩
  declaration
    | "Project" => some (project rev)
    | "OrgView" => some leaf
    | _ => none
private def plan (rev : Nat) : Plan String Values :=
  ⟨schema rev, "OrgView", ["OrgView","Project"], by
    change C4.linearize (schema 0).graph _ = _
    have found : (C4.linearize (schema 0).graph "OrgView").toOption =
        some ["OrgView","Project"] := by native_decide
    cases e : C4.linearize (schema 0).graph "OrgView" <;> simp_all [Except.toOption]⟩

/-- One retained leaf index, one revised declaration index. The alignment
    field of LeanPOO's IndexedPlan checks both against the full C4 order. -/
private def leafIndex := IndexedLayer.ofDeclaration leaf
private def patched (rev : Nat) : IndexedPlan String Values :=
  ⟨plan rev, [some (IndexedLayer.ofDeclaration (project rev)), some leafIndex], rfl⟩

def contentRev (rev : Nat) := (patched rev).resolve "CONTENT_REV" (fun _ => none)

theorem edit_matches_cold (before after : Nat) :
    ((plan before).reviseDeclaration "Project" (fun _ => project after)).map
      (fun p => p.precedence) = .ok (plan after).precedence ∧
    contentRev after = (plan after).resolve "CONTENT_REV" (fun _ => none) ∧
    contentRev after = some after := by
  refine ⟨rfl, (patched after).resolve_sound _ _, ?_⟩
  rw [contentRev, IndexedPlan.resolve_sound]
  rfl

theorem installed_edit_value (before after : Nat) :
    ((plan before).reviseDeclaration "Project" (fun _ => project after)).map
      (fun p => p.resolve "CONTENT_REV" (fun _ => none)) = .ok (contentRev after) := by
  rw [(edit_matches_cold before after).2.2]; rfl

end Org

/-- One row per grounded alternative. false is independently possible
    before any KV read; true requires a current manifest. A peer may have
    both kinds of support. Identities already include the governed scope. -/
abbrev Registration := Nat × Bool
private def postingRows (regs : List Registration) :=
  regs.map fun (q,b) => (q,[if b then 1 else 0])
def supportIndex (regs : List Registration) := indexRows (postingRows regs)
private def keys (manifestPossible : Bool) : List Nat :=
  if manifestPossible then [0,1] else [0]
def members (idx : Index) (manifestPossible : Bool) :=
  affected idx (keys manifestPossible)

inductive Fact where
  | manifest
  | read (q : Nat)
  deriving DecidableEq

private def rule (row : Registration) : Ascent.ComponentClosure.Rule Fact :=
  ⟨if row.2 then [.manifest] else [], .read row.1⟩
private def seed (possible : Bool) : Fact → Prop
  | .manifest => possible = true
  | .read _ => False
private def meaning (rows : List Registration) (possible : Bool) : Fact → Prop
  | .manifest => possible = true
  | .read q => ∃ b, (q,b) ∈ rows ∧ (b = true → possible = true)

/-- ASCENT's full ground rule semantics, stopped before any preceding KV
    read. A manifest emitted *after* a first read cannot seed this cut. -/
private theorem sound (rows : List Registration) (p : Bool) {f : Fact}
    (d : Ascent.ComponentClosure.Derivable (rows.map rule) (seed p) f) : meaning rows p f := by
  induction d with
  | @seed f h => cases f with
    | manifest => exact h
    | read q => exact False.elim h
  | fire r hr _ ih =>
    obtain ⟨⟨q,b⟩, member, rfl⟩ := List.mem_map.mp hr
    refine ⟨b,member,?_⟩
    rintro rfl
    exact ih Fact.manifest (by simp [rule])

private theorem read_iff (rows : List Registration) (p : Bool) (q : Nat) :
    Ascent.ComponentClosure.Derivable (rows.map rule) (seed p) (.read q) ↔
      meaning rows p (.read q) := by
  refine ⟨sound rows p, ?_⟩
  rintro ⟨b,member,ok⟩
  apply Ascent.ComponentClosure.Derivable.fire (rule (q,b)) (List.mem_map_of_mem member)
  intro f hf
  cases b with
  | false => simp [rule] at hf
  | true =>
    have eq : f = .manifest := by simpa [rule] using hf
    subst f; exact .seed (ok rfl)

theorem indexed_frontier_exact (rows : List Registration) (p : Bool) (q : Nat) :
    q ∈ members (supportIndex rows) p ↔
      Ascent.ComponentClosure.Derivable (rows.map rule) (seed p) (.read q) := by
  rw [read_iff, members, supportIndex, affected_iff]
  constructor
  · rintro ⟨k,hk,_,hr,rfl,hdep⟩
    obtain ⟨⟨q,b⟩,member,rfl⟩ := List.mem_map.mp hr
    refine ⟨b,member,?_⟩
    rintro rfl
    have eq : k=1 := by simpa using hdep
    subst k; cases p <;> simp_all [keys]
  · rintro ⟨b,member,ok⟩
    refine ⟨if b then 1 else 0, ?_, _, List.mem_map_of_mem (f := fun (row : Registration) =>
      (row.1,[if row.2 then 1 else 0])) member, rfl, by simp⟩
    cases b <;> cases p <;> simp_all [keys]

/-- The factorized relation stores the gate once. The registrations and
    absent-alternative bucket were compiled at the previous complete cut.
    Relation IDs 0,1,2 are the resolved content revision, receipt revision
    and external pre-read publication route. 3 is manifest possibility;
    4 is the frontier view; 5 and 6 are its two posting roots. -/
private def reads : List (Nat × List Nat) := [(3,[0,1,2]), (4,[3,5,6])]
private def reverseReads := indexRows reads
private def possible (revision : Option Nat) (receipt : Nat) (external : Bool) :=
  match revision with
  | some n => decide (n=receipt) || external
  | none => true  -- unresolved C4 input cannot exclude a reader
structure View where
  gate : Bool
  postings : Index

/-- Trace counts the relation bodies actually entered. Nothing traverses
    the twelve gated memberships on the edit. Checking the two witness IDs
    at adoption and building the cold index are charged separately. -/
def repairContent (idx : Index) (prior : View) (revision : Option Nat)
    (receipt : Nat) (external : Bool) : View × List Nat :=
  let fresh := possible revision receipt external
  if !(affected idx [0]).contains 3 then (prior,[])
  else if fresh = prior.gate then (prior,[3])
  else if !(affected idx [3]).contains 4 then (prior,[3])
  else (⟨fresh,prior.postings⟩,[3,4])

private theorem source_edge : (affected reverseReads [0]).contains 3 = true :=
  List.contains_iff_mem.mpr ((affected_iff reads [0] 3).mpr
    ⟨0,by decide,(3,[0,1,2]),by decide,rfl,by decide⟩)
private theorem gate_edge : (affected reverseReads [3]).contains 4 = true :=
  List.contains_iff_mem.mpr ((affected_iff reads [3] 4).mpr
    ⟨3,by decide,(4,[3,5,6]),by decide,rfl,by decide⟩)

theorem warm_eq_full (rows : List Registration) (before after receipt : Nat)
    (external : Bool) (q : Nat) :
    let prior : View := ⟨possible (Org.contentRev before) receipt external,supportIndex rows⟩
    let out := (repairContent reverseReads prior (Org.contentRev after) receipt external).1
    q ∈ members out.postings out.gate ↔ Ascent.ComponentClosure.Derivable
      (rows.map rule) (seed (decide (after=receipt) || external)) (.read q) := by
  simp only [(Org.edit_matches_cold before before).2.2, (Org.edit_matches_cold before after).2.2,
    repairContent,source_edge,gate_edge,Bool.not_true,Bool.false_eq_true,↓reduceIte,possible]
  by_cases h : (decide (after=receipt) || external) = (decide (before=receipt) || external)
  · simpa only [h,↓reduceIte] using indexed_frontier_exact rows (decide (before=receipt) || external) q
  · simpa only [h,↓reduceIte] using indexed_frontier_exact rows (decide (after=receipt) || external) q

inductive Op where
  | localWork | awaitManifest | readKV | publishManifest
  deriving DecidableEq
abbrev Path := Nat × List Op

/-- Compile the prefix up to the first KV read in each alternative.
    A publish before a wait satisfies that wait for this path. -/
def requirement : List Op → Option Bool
  | [] => none
  | .readKV :: _ => some false
  | .localWork :: rest => requirement rest
  | .awaitManifest :: rest => (requirement rest).map (fun _ => true)
  | .publishManifest :: rest => (requirement rest).map (fun _ => false)

def runsFirst (ready : Bool) : List Op → Bool
  | [] => false
  | .readKV :: _ => true
  | .localWork :: rest => runsFirst ready rest
  | .awaitManifest :: rest => ready && runsFirst ready rest
  | .publishManifest :: rest => runsFirst true rest

theorem requirement_exact (ops : List Op) (ready : Bool) :
    runsFirst ready ops = (requirement ops).any (fun needs => !needs || ready) := by
  induction ops generalizing ready with
  | nil => rfl
  | cons op rest ih =>
    cases op <;> simp only [runsFirst,requirement,ih]
    all_goals cases h : requirement rest with
    | none => cases ready <;> rfl
    | some b => cases b <;> cases ready <;> rfl

/-- No earlier read or gate waiting on itself can justify a new manifest.
    Closed-world inventory includes external publishers as paths as well. -/
def earlyPublish : List Op → Bool
  | .publishManifest :: _ => true
  | .localWork :: rest => earlyPublish rest
  | _ => false

theorem early_publish_iff (ops : List Op) :
    earlyPublish ops = true ↔ ∃ n tail, ops = List.replicate n Op.localWork ++ .publishManifest :: tail := by
  induction ops with
  | nil =>
    constructor
    · intro impossible; contradiction
    · rintro ⟨n,tail,h⟩; cases n <;> simp at h
  | cons op rest ih =>
    constructor
    · intro h
      cases op with
      | publishManifest => exact ⟨0,rest,rfl⟩
      | localWork =>
        obtain ⟨n,t,eq⟩ := ih.mp h
        exact ⟨n+1,t,by simp [List.replicate_succ,eq]⟩
      | awaitManifest | readKV => contradiction
    · rintro ⟨n,t,eq⟩
      cases n with
      | zero => simp at eq; simp [eq.1,earlyPublish]
      | succ n =>
        simp [List.replicate_succ] at eq
        simpa [eq.1,earlyPublish] using ih.mpr ⟨n,t,eq.2⟩

def registrations (paths : List Path) : List Registration :=
  paths.filterMap fun (q,ops) => (requirement ops).map (fun b => (q,b))

theorem compiled_first_reads (paths : List Path) (ready : Bool) (q : Nat) :
    q ∈ members (supportIndex (registrations paths)) ready ↔
      ∃ ops, (q,ops) ∈ paths ∧ runsFirst ready ops = true := by
  rw [indexed_frontier_exact,read_iff]
  change (∃ b, (q,b) ∈ registrations paths ∧ (b=true → ready=true)) ↔ _
  constructor
  · rintro ⟨b,h,ok⟩
    obtain ⟨⟨k,ops⟩,mem,found⟩ := List.mem_filterMap.mp h
    cases hr : requirement ops with
    | none => simp [hr] at found
    | some b' =>
      simp [hr] at found
      obtain ⟨rfl,rfl⟩ := found
      exact ⟨ops,mem,by rw [requirement_exact,hr]; cases b' <;> cases ready <;> simp_all⟩
  · rintro ⟨ops,mem,ok⟩
    rw [requirement_exact] at ok
    cases hr : requirement ops with
    | none => simp [hr] at ok
    | some b =>
      exact ⟨b,List.mem_filterMap.mpr ⟨(q,ops),mem,by simp [hr]⟩,
        by cases b <;> cases ready <;> simp_all⟩

theorem edited_paths_exact (paths : List Path) (before after receipt q : Nat) :
    let external := paths.any (fun p => earlyPublish p.2)
    let rows := registrations paths
    let prior : View := ⟨possible (Org.contentRev before) receipt external,supportIndex rows⟩
    let out := (repairContent reverseReads prior (Org.contentRev after) receipt external).1
    q ∈ members out.postings out.gate ↔
      ∃ ops, (q,ops) ∈ paths ∧ runsFirst (decide (after=receipt) || external) ops = true := by
  dsimp only
  exact (warm_eq_full ..).trans ((indexed_frontier_exact ..).symm.trans (compiled_first_reads ..))

private def indexPath : List Op := [.localWork,.readKV,.publishManifest]
private def queryPath : List Op := [.awaitManifest,.readKV]
private def plans : List Path :=
  [(0,indexPath),(1,indexPath)] ++ (List.range 12).map (fun i => (i+2,queryPath))
private def peers := registrations plans
private def independent := plans.any (fun path => earlyPublish path.2)
private def warmView : View := ⟨possible (Org.contentRev 1) 1 independent,supportIndex peers⟩
private def edited := repairContent reverseReads warmView (Org.contentRev 2) 1 independent

-- Registration discovers the two producers. A source-only edit retracts
-- twelve independent first reads even though only two relation bodies run.
#guard (members warmView.postings warmView.gate).length == 14
#guard edited.2 == [3,4] && members edited.1.postings edited.1.gate == [1,0]
#guard (repairContent reverseReads edited.1 (Org.contentRev 3) 1 false).2 == [3]
#guard !(independent) && (members (supportIndex (registrations ((8,[.readKV])::plans))) false).length == 3
#guard (members (supportIndex peers) (possible (Org.contentRev 2) 1
    (((99,[Op.localWork,.publishManifest])::plans).any (fun p => earlyPublish p.2)))).length == 14
#guard (members (supportIndex peers) (possible none 1 false)).length == 14
-- A global possibility bit is insufficient for mutually exclusive choices.
-- One one-shot peer may publish OR wait then read. From a stale manifest
-- neither isolated choice reads first; combining their effects invents one.
#guard !([[Op.publishManifest],queryPath].any (runsFirst false)) &&
    (members (supportIndex (registrations [(8,[.publishManifest]),(8,queryPath)])) true).contains 8
-- Losing the negative/read dependency produces an incorrect old frontier.
#guard (repairContent (indexRows [(4,[3,5,6])]) warmView (Org.contentRev 2) 1 false).1.gate

namespace Cost

/-- All quantities are additive costs in the same chosen resource unit.
    Prices are parameters. The cold build includes coverage and absence
    registration. The gate flip reads two reverse buckets and emits two
    distinct member witnesses. Unchanged-root checks use bound identities. -/
structure Tariff where
  coldIndex : Nat
  c4LayerPatch : Nat
  c4ResolvedRead : Nat
  reverseProbe : Nat
  gateEval : Nat
  viewRebind : Nat
  supportLookup : Nat
  witness : Nat
  publishDeliver : Nat
  ownerAdopt : Nat

def changedEdit (c : Tariff) :=
  c.c4LayerPatch + c.c4ResolvedRead + 2*c.reverseProbe + c.gateEval +
    c.viewRebind + c.supportLookup + 2*c.witness + c.publishDeliver

def total (c : Tariff) (coldBuilds edits ownerChecks extraWork : Nat) :=
  coldBuilds*c.coldIndex + edits*changedEdit c + ownerChecks*c.ownerAdopt + extraWork

theorem before_cut (build queue adopt buildBound queueBound adoptBound remaining : Nat)
    (b : build ≤ buildBound) (q : queue ≤ queueBound) (a : adopt ≤ adoptBound)
    (slack : buildBound+queueBound+adoptBound < remaining) :
    build+queue+adopt < remaining := by omega

/-- Total includes paid attempts even when a certificate arrives too late.
    Wins, misses and hedges are counted on the matched workload. Label
    rotations hide the pair from the 14-family baseline. On an adverse
    post-adoption switch the target retains only the common sixteen rows. -/
theorem episode_gain (wins misses hedges totalProof row : Nat) :
    14*totalProof + (322*wins+602*misses+562*hedges)*row <
      (562*(wins+misses+hedges))*row ↔
    7*totalProof+20*(misses*row) < 120*(wins*row) := by
  simp only [Nat.add_mul,Nat.mul_add,Nat.mul_assoc]; omega

theorem reuse_pays (c : Tariff) (builds edits k extra row : Nat) :
    14*total c builds edits k extra + 322*k*row < 562*k*row ↔
      7*(builds*c.coldIndex+edits*changedEdit c+k*c.ownerAdopt+extra) < 120*(k*row) := by
  simpa [total,Nat.mul_assoc] using episode_gain k 0 0 (total c builds edits k extra) row

/-- Same baseline information may already favor the two actual families.
    u and v are useful private rows on those paths. Give that comparator a
    full token-level allocation, with the same common root and uniform pair. -/
theorem gain_against_placement (u v proofCost row : Nat)
    (au : u ≤ 39) (bv : v ≤ 39) :
    2*proofCost+46*row < ((43-u)+(43-v))*row ↔
    2*proofCost+(u+v)*row < 40*row := by
  have eq : ((43-u)+(43-v))+(u+v)=86 := by omega
  have combined := congrArg (· * row) eq
  simp only [Nat.add_mul] at combined ⊢
  omega

-- Reuse one proof for k separately eligible pressure cuts with the same
-- support and fresh owner checks. The rates below are hypothetical units.
#guard !(7*(30+1) < 120*1) && 7*(30+2) < 120*2
#guard !(7*120 < 120*7) && 7*119 < 120*7

end Cost

/-- Adding one legal alternative updates just its posting. Fragment order
    agrees even with a full build; the original guarded support is retained. -/
def appendPosting (idx : Index) (path : Path) :=
  match requirement path.2 with
  | none => idx
  | some b => add idx path.1 (if b then 1 else 0)

theorem appendPosting_exact (paths : List Path) (p : Path) :
    appendPosting (supportIndex (registrations paths)) p =
      supportIndex (registrations (paths ++ [p])) := by
  rcases p with ⟨q,ops⟩
  cases h : requirement ops <;>
    simp [appendPosting,registrations,supportIndex,postingRows,indexRows,register,h,
      List.foldl_append]

end Kontinuum.OrgEditRetentionFrontier
