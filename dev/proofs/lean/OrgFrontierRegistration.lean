-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import OrgEditRetentionFrontier

namespace Kontinuum.OrgFrontierRegistration
open OrgEditRetentionFrontier StructuralContextReads

/-- Specification of immutable source identities. The genesis binds the
    registry incarnation and full source. Subsequent identities bind the
    parent, publication and body. Serving reads the active control paths
    from this same source. Notifications are optional hints. -/
inductive Root where
  | install (incarnation : Nat) (paths : List Path)
  | append (parent : Root) (publication : Nat) (path : Path)
  | replace (parent : Root) (publication : Nat) (paths : List Path)
  deriving DecidableEq

def Root.active : Root → List Path
  | .install _ paths | .replace _ _ paths => paths
  | .append parent _ path => parent.active ++ [path]

structure Entry where
  publication : Nat
  path : Path

/-- Reference lookup in the *effective* root's sealed descriptor, accessed
    by target identity. The store may no longer retain its payload. -/
def entryAt (target : Root) (retained : Bool) : Option Entry :=
  match target, retained with
  | .append _ pub p, true => some ⟨pub,p⟩
  | _, _ => none

def activate (current expected : Root) (e : Entry) :=
  if expected=current then Root.append expected e.publication e.path else current

theorem activation_binds_delta (base : Root) (e : Entry) :
    (activate base base e).active = base.active ++ [e.path] ∧
    entryAt (activate base base e) true = some e := by cases e; simp [activate,Root.active,entryAt]

structure Built (r : Root) where
  postings : Index
  early : Bool
  postsExact : postings = supportIndex (registrations r.active)
  earlyExact : early = r.active.any (fun p => earlyPublish p.2)

/-- Rebuild enumerates the authoritative program at r, including negative
    information about alternatives. The certificate cannot be minted by
    tagging a mailbox-derived subset with r's version. -/
def rebuild (r : Root) : Built r :=
  ⟨supportIndex (registrations r.active), r.active.any (fun p => earlyPublish p.2), rfl, rfl⟩

def extend {base : Root} (old : Built base) (e : Entry) :
    Built (.append base e.publication e.path) where
  postings := appendPosting old.postings e.path
  early := old.early || earlyPublish e.path.2
  postsExact := by rw [old.postsExact]; exact appendPosting_exact ..
  earlyExact := by simp [Root.active,old.earlyExact,List.any_append]

/-- Fast path over a validated base. An entry may come from a hint or a
    point lookup. Reconstruct its child identity before allowing the patch;
    neither a matching sequence number nor the absence of a hint suffices. -/
def catchUp {base : Root} (old : Built base) (target : Root) (entry : Option Entry) :
    Option (Built target) :=
  if hit : base=target then some (hit ▸ old) else do
    let e ← entry
    if link : Root.append base e.publication e.path = target then
      some (link ▸ extend old e) else none

theorem can_patch_iff {base : Root} (old : Built base) (target : Root) (entry : Option Entry) :
    (catchUp old target entry).isSome = true ↔
    base=target ∨ ∃ e, entry=some e ∧ Root.append base e.publication e.path=target := by
  by_cases same : base=target
  · simp [catchUp,same]
  · cases entry with
    | none => simp [catchUp,same]
    | some e =>
      by_cases link : Root.append base e.publication e.path=target <;> simp [catchUp,same,link]

structure Cut where
  paths : Root
  content : Nat
  receiptFor : Nat
  scope : Nat  -- immutable binding for issuer, grant, plan and donor generations
  deriving DecidableEq

def frontier (cut : Cut) (cache : Built cut.paths) :=
  members cache.postings (decide (cut.content=cut.receiptFor) || cache.early)

/-- Sampling and eviction may be separated by a publication. place is the
    conditional eviction at the serialization point shared with activation. -/
def place (sample live : Cut) (cache : Built sample.paths) :=
  if sample=live then some (frontier sample cache) else none

theorem eviction_exact (sample live : Cut) (cache : Built sample.paths)
    (out : List Nat) (ok : place sample live cache = some out) (q : Nat) :
    q ∈ out ↔ ∃ ops, (q,ops) ∈ live.paths.active ∧
      runsFirst (decide (live.content=live.receiptFor) ||
        live.paths.active.any (fun p => earlyPublish p.2)) ops = true := by
  by_cases h : sample=live
  · subst live
    simp [place] at ok
    rw [← ok,frontier,cache.postsExact,cache.earlyExact]
    exact compiled_first_reads ..
  · simp [place,h] at ok

/-- An independently possible timeout with no pre-read publication adds
    precisely one disjunct. Every other family's first-read answer survives,
    even with several alternative paths already registered for that family. -/
theorem timeout_local (c : Cut) (base : Built c.paths) (pub who q : Nat) :
    let e : Entry := ⟨pub,(who,[.readKV])⟩
    let updated : Cut := {c with paths := .append c.paths pub e.path}
    q ∈ frontier updated (extend base e) ↔ q=who ∨ q ∈ frontier c base := by
  let e : Entry := ⟨pub,(who,[.readKV])⟩
  let next : Cut := {c with paths := .append c.paths pub e.path}
  change q ∈ frontier next (extend base e) ↔ q=who ∨ q ∈ frontier c base
  rw [eviction_exact next next (extend base e) _ (by simp [place]),
      eviction_exact c c base _ (by simp [place])]
  dsimp only [next,e]
  simp only [Root.active,List.any_append,List.any_cons,List.any_nil,earlyPublish,
    Bool.or_false,List.mem_append,List.mem_singleton,Prod.mk.injEq]
  constructor
  · rintro ⟨ops, member | added, ran⟩
    · exact Or.inr ⟨ops,member,ran⟩
    · exact Or.inl added.1
  · rintro (rfl | ⟨ops,member,ran⟩)
    · exact ⟨[.readKV],Or.inr ⟨rfl,rfl⟩,rfl⟩
    · exact ⟨ops,Or.inl member,ran⟩

private def paths : List Path :=
  [(0,[.readKV,.publishManifest]),(1,[.readKV,.publishManifest])] ++
    (List.range 12).map (fun i => (i+2,[Op.awaitManifest,.readKV]))
private def original := Root.install 5 paths
private def timeout (who : Nat) : Entry := ⟨1,(who,[.readKV])⟩
private def active8 := activate original original (timeout 8)
private def cut (r : Root) : Cut := ⟨r,2,1,7⟩
private def actual (r : Root) := frontier (cut r) (rebuild r)

#guard (actual original).mergeSort == [0,1]
#guard (actual active8).mergeSort == [0,1,8]
#guard ((catchUp (rebuild original) active8 (entryAt active8 true)).map
    (fun b => (frontier (cut active8) b).mergeSort)) == some [0,1,8]
#guard (catchUp (rebuild original) active8 (entryAt active8 false)).isNone
#guard (catchUp (rebuild original) active8 (some (timeout 9))).isNone
#guard (catchUp (rebuild original) (.append active8 2 (timeout 9).path)
    (some (timeout 8))).isNone
#guard (catchUp (rebuild active8) active8 (some (timeout 8))).isSome
#guard (place (cut original) (cut active8) (rebuild original)).isNone
#guard (catchUp (rebuild (.install 5 (paths.drop 1))) active8 (some (timeout 8))).isNone
#guard (catchUp (rebuild original) (.replace original 1 ((timeout 8).path::paths))
    (some (timeout 8))).isNone

/-- A partial inventory missing the Parser path cannot be relabelled as
    the original authoritative root, even before the timeout is appended. -/
theorem partial_base_cannot_be_stamped (cache : Built original) :
    cache.postings ≠ supportIndex (registrations (paths.drop 1)) := by
  rw [cache.postsExact]
  intro same
  have present : 0 ∈ members (supportIndex (registrations original.active)) false :=
    (compiled_first_reads ..).mpr ⟨[.readKV,.publishManifest],by simp [original,Root.active,paths],rfl⟩
  rw [same, compiled_first_reads] at present
  obtain ⟨ops,h,_⟩ := present
  simp [paths] at h

/-- With content=2, receipt=1 and identical empty inboxes, a local-only
    observer cannot answer even the membership query for peer 8 exactly
    both before and after the effective path publication. -/
theorem silent_activation_indistinguishable (include8 : Bool) :
    ¬ ((include8 = true ↔ 8 ∈ actual original) ∧ (include8 = true ↔ 8 ∈ actual active8)) := by
  intro ⟨old,new⟩
  have absent : 8 ∉ actual original := by
    change 8 ∉ members (supportIndex (registrations paths)) false
    rw [compiled_first_reads]
    rintro ⟨ops,member,canRun⟩
    simp [paths] at member
    obtain ⟨_,_,_,rfl⟩ := member
    contradiction
  have present : 8 ∈ actual active8 := by
    change 8 ∈ members (supportIndex (registrations active8.active)) false
    rw [compiled_first_reads]
    exact ⟨[.readKV],by simp [active8,activate,Root.active,timeout],rfl⟩
  exact absent (old.mp (new.mpr present))

namespace Cost
open ContinuationRetentionChoice

theorem three_page_work (a b c : Nat) (budget : a+b+c ≤ 5) :
    89 ≤ cursorRows a + cursorRows b + cursorRows c ∧
    35 ≤ max (cursorRows a) (max (cursorRows b) (cursorRows c)) := by
  unfold cursorRows; omega

#guard (cursorRows 2,cursorRows 2,cursorRows 1) == (27,27,35)

/-- Price the *additional* lifecycle cost against the strongest matched
    baseline. A sealed append is charged even if every notification is lost
    or no eligible eviction follows. Counters can include failed attempts. -/
structure Bill where
  bootstrap : Nat
  sealAndRetain : Nat
  rootReads : Nat
  compileAndIndex : Nat
  proofAndFence : Nat
  missAndRebuild : Nat

def Bill.total (b : Bill) :=
  b.bootstrap+b.sealAndRetain+b.rootReads+b.compileAndIndex+b.proofAndFence+b.missAndRebuild

/-- Counters cover the observation interval, including changes that serve
    zero cuts. Retention is charged by entry-time. Rebuilds count traversed
    alternatives. The common per-path price is an explicit slice model. -/
structure Traffic where
  initialPaths : Nat
  sealedAppends : Nat
  entryTime : Nat
  checkedRecords : Nat
  appliedAppends : Nat
  adoptedOrRejected : Nat
  rebuiltPaths : Nat

structure Prices where
  lowerAndPost : Nat
  publishRecord : Nat
  retain : Nat
  probe : Nat
  verifyAndFence : Nat

def account (t : Traffic) (p : Prices) (otherCost : Nat) : Bill :=
  ⟨t.initialPaths*p.lowerAndPost, t.sealedAppends*p.publishRecord+t.entryTime*p.retain,
   t.checkedRecords*p.probe, t.appliedAppends*p.lowerAndPost,
   t.adoptedOrRejected*p.verifyAndFence, t.rebuiltPaths*p.lowerAndPost+otherCost⟩

#guard paths.length==14 && active8.active.length==15 &&
  (registrations active8.active).length==15

theorem warm_vs_rebuild (perPath extra : Nat) :
    perPath+extra < 15*perPath ↔ extra < 14*perPath := by omega
theorem single_cold_build (perPath extra : Nat) :
    15*perPath ≤ 14*perPath+perPath+extra := by omega

/-- Common scale 21: 843 for a 14-way uninformed cut, 623 for three
    equally likely known families, 903 for an escaped zero-private peer. -/
theorem maintenance_pays (bill : Bill) (good escape hedge row : Nat) :
    21*bill.total + (623*good+903*escape+843*hedge)*row < (843*(good+escape+hedge))*row ↔
      21*bill.total+60*(escape*row) < 220*(good*row) := by
  simp only [Nat.add_mul,Nat.mul_add,Nat.mul_assoc]; omega

theorem same_information (u v w extra row : Nat) (a : u≤39) (b : v≤39) (c : w≤39) :
    3*extra + 89*row < ((43-u)+(43-v)+(43-w))*row ↔
      3*extra+(u+v+w)*row < 40*row := by
  have eq : ((43-u)+(43-v)+(43-w))+(u+v+w)=129 := by omega
  have h := congrArg (· * row) eq
  simp only [Nat.add_mul] at h ⊢; omega

end Cost
end Kontinuum.OrgFrontierRegistration
