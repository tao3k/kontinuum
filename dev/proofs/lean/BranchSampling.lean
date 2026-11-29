-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.BranchSampling
open LeanPoo.Functional.ComponentPublication

/-- Ordered token IDs and exact, post-mask integer masses. Zero mass includes
    masked IDs. Each physical shard preserves the canonical order of its slice. -/
abbrev Bin := Nat × Nat
def total : List Bin → Nat
  | [] => 0
  | (_,m) :: xs => m + total xs
def pick : List Bin → Nat → Option Nat
  | [],_ => none
  | (t,m) :: xs,u => if u < m then some t else pick xs (u-m)

theorem pick_append (xs ys : List Bin) (u : Nat) :
    pick (xs ++ ys) u = if u < total xs then pick xs u else pick ys (u-total xs) := by
  induction xs generalizing u with
  | nil => simp [total]
  | cons x xs ih =>
    rcases x with ⟨t,m⟩
    simp only [List.cons_append,pick,total,ih]
    repeat' split
    all_goals first | rfl | omega | (congr 1 <;> omega)

theorem mass_interval (before after : List Bin) (id m offset : Nat) (within : offset < m) :
    pick (before ++ (id,m) :: after) (total before + offset) = some id := by
  simp [pick_append,pick,within,show ¬ total before + offset < total before by omega]

theorem pick_exists (xs : List Bin) (u : Nat) (inside : u < total xs) : ∃ t, pick xs u = some t := by
  induction xs generalizing u with
  | nil => simp [total] at inside
  | cons x xs ih =>
    rcases x with ⟨t,m⟩
    simp only [total] at inside
    by_cases h : u < m
    · exact ⟨t,by simp [pick,h]⟩
    · simpa [pick,h] using ih (u-m) (by omega)

/-- Only the selected payload is opened. Earlier shards contribute one
    stored sum apiece. Empty shards consume neither mass nor a draw. -/
def bySummary (read : Nat → List Bin) : Nat → List Nat → Nat → Option Nat
  | _,[],_ => none
  | base,m :: sums,u =>
    if u < m then pick (read base) u else bySummary read (base+1) sums (u-m)

theorem sharded_pick (parts : List (List Bin)) (read : Nat → List Bin) (base u : Nat)
    (bound : ∀ i xs, parts[i]? = some xs → read (base+i) = xs) :
    bySummary read base (parts.map total) u = pick parts.flatten u := by
  induction parts generalizing base u with
  | nil => rfl
  | cons xs more ih =>
    have first := bound 0 xs rfl
    simp only [Nat.add_zero] at first
    simp only [List.map_cons,bySummary,List.flatten_cons,pick_append,first]
    split
    · rfl
    · apply ih
      intro i ys h
      simpa [Nat.add_assoc,Nat.add_comm,Nat.add_left_comm] using bound (i+1) ys h

private theorem total_append (xs ys : List Bin) : total (xs++ys) = total xs + total ys := by
  induction xs with
  | nil => simp [total]
  | cons x xs ih => simp [total,ih,Nat.add_assoc]

theorem summary_total (parts : List (List Bin)) : (parts.map total).sum = total parts.flatten := by
  induction parts with
  | nil => rfl
  | cons xs more ih => simp [total_append,ih]

/-- A word ranges over [0,R). Only complete blocks of M consecutive words
    are used. Each residue has exactly one representative in each such block. -/
theorem residue_blocks (R M w t : Nat) (pos : 0 < M) (within : t < M) :
    w < R/M*M ∧ w%M = t ↔ ∃ q, q < R/M ∧ w = q*M+t := by
  constructor
  · rintro ⟨bound,rfl⟩
    exact ⟨w/M,(Nat.div_lt_iff_lt_mul pos).2 bound, by
      simpa [Nat.mul_comm] using (Nat.div_add_mod w M).symm⟩
  · rintro ⟨q,h,rfl⟩
    have upper := Nat.mul_le_mul_right M (Nat.succ_le_of_lt h)
    rw [Nat.succ_mul] at upper
    exact ⟨by omega,by simp [Nat.add_mod,Nat.mod_eq_of_lt within]⟩

inductive Draw | pending (cursor : Nat) | ready (index cursor : Nat) deriving DecidableEq

/-- A turn examines at most fuel words from the private stream. A pending
    cursor is scratch owned by this attempt. No actor checkpoint changes. -/
def draw (R M : Nat) (word : Nat → Fin R) : Nat → Nat → Draw
  | start,0 => .pending start
  | start,fuel+1 =>
    if (word start).val < R/M*M then .ready ((word start).val%M) (start+1)
    else draw R M word (start+1) fuel

theorem draw_quanta (R M : Nat) (word : Nat → Fin R) (start first more : Nat) :
    draw R M word start (first+more) =
      match draw R M word start first with
      | .pending cursor => draw R M word cursor more
      | .ready u cursor => .ready u cursor := by
  induction first generalizing start with
  | zero => simp [draw]
  | succ n ih =>
    simp only [Nat.succ_add,draw]
    split <;> first | rfl | exact ih _

theorem ready_bounds (R M : Nat) (word : Nat → Fin R) (start fuel u finish : Nat)
    (ok : draw R M word start fuel = .ready u finish) :
    start < finish ∧ finish ≤ start+fuel ∧ u < M := by
  induction fuel generalizing start with
  | zero => simp [draw] at ok
  | succ n ih =>
    simp only [draw] at ok
    split at ok
    · rename_i accepts
      have pos : 0 < M := by
        cases M with
        | zero => simp at accepts
        | succ m => omega
      cases ok
      exact ⟨by omega,by omega,Nat.mod_lt _ pos⟩
    · obtain ⟨a,b,c⟩ := ih _ ok
      exact ⟨by omega,by omega,c⟩

theorem rejected_prefix (R M : Nat) (word : Nat → Fin R) (start n : Nat)
    (rejects : ∀ i < n, R/M*M ≤ (word (start+i)).val) :
    draw R M word start n = .pending (start+n) := by
  induction n generalizing start with
  | zero => simp [draw]
  | succ n ih =>
    have skip := rejects 0 (Nat.zero_lt_succ _)
    simp only [Nat.add_zero] at skip
    simp only [draw,show ¬ (word start).val < R/M*M from Nat.not_lt.mpr skip,reduceIte]
    rw [ih]
    · congr 1; omega
    · intro i hi
      simpa [Nat.add_assoc,Nat.add_comm,Nat.add_left_comm] using rejects (i+1) (by omega)

theorem first_accept (R M : Nat) (word : Nat → Fin R) (start n : Nat)
    (rejects : ∀ i < n, R/M*M ≤ (word (start+i)).val) (hit : (word (start+n)).val < R/M*M) :
    draw R M word start (n+1) = .ready ((word (start+n)).val%M) (start+n+1) := by
  rw [draw_quanta R M word start n 1,rejected_prefix _ _ _ _ _ rejects]
  simp [draw,hit]

theorem single_candidate (id m R : Nat) (word : Nat → Fin R) (start fuel u finish : Nat)
    (done : draw R m word start fuel = .ready u finish) :
    pick [(id,m)] u = some id ∧ start < finish := by
  obtain ⟨adv,_,within⟩ := ready_bounds _ _ _ _ _ _ _ done
  exact ⟨by simp [pick,within],adv⟩

/-- Exactly when the total divides the word range can the coalescer bound
    this draw for *every* tape without a further generator-specific law.
    One word then suffices. Otherwise even an arbitrarily large budget can
    be exhausted by a tape consisting entirely of an excess word. -/
theorem uniform_draw_budget (R M : Nat) (nonempty : 0 < R) :
    (∃ fuel, ∀ (word : Nat → Fin R) (start : Nat),
      ∃ u finish, draw R M word start fuel = .ready u finish) ↔ R%M = 0 := by
  have blocks : R/M*M + R%M = R := by simpa [Nat.mul_comm] using Nat.div_add_mod R M
  constructor
  · rintro ⟨fuel,guarantee⟩
    by_cases exactRange : R%M = 0
    · exact exactRange
    · let worst : Nat → Fin R := fun _ => ⟨R-1,by omega⟩
      have miss := rejected_prefix R M worst 0 fuel (by intro i _; dsimp [worst]; omega)
      obtain ⟨u,finish,hit⟩ := guarantee worst 0
      rw [miss] at hit
      contradiction
  · intro exactRange
    refine ⟨1,fun word start => ⟨(word start).val%M,start+1,?_⟩⟩
    have included : (word start).val < R/M*M := by
      rw [show R/M*M = R by omega]
      exact (word start).isLt
    simp [draw,included]

/-- The actor stores its stage and cut together with the RNG counter.
    'wait' binds the original plan, branch incarnation, attempt and sampled
    position. 'stream' identifies the replayable word source and policy. -/
structure Point where
  stream : Nat
  cursor : Nat
  parser : Nat
  trace : List Nat
  deriving DecidableEq
structure Branch where
  wait : Nat
  live : Point
  sealed : Point
  deriving DecidableEq

structure Frozen where
  owner : Branch
  parts : List (List Bin)
  sums : List Nat
  exactSums : sums = parts.map total
  fuel : Nat

def Frozen.choose (r : Frozen) := bySummary (fun i => r.parts[i]?.getD []) 0 r.sums
theorem Frozen.choose_exact (r : Frozen) : r.choose = pick r.parts.flatten := by
  funext u
  unfold Frozen.choose
  rw [r.exactSums]
  apply sharded_pick
  intro i xs h
  simp [h]

inductive Outcome | unsupported | pending (cursor : Nat) | chosen (id cursor : Nat)
  deriving DecidableEq

def evaluate (choose : Nat → Option Nat) (M R : Nat) (words : Nat → Nat → Fin R) (r : Frozen) :=
  if M = 0 ∨ R < M then Outcome.unsupported else
    match draw R M (words r.owner.live.stream) r.owner.live.cursor r.fuel with
    | .pending c => .pending c
    | .ready u c => match choose u with | none => .unsupported | some t => .chosen t c

/-- Lookup after a pack, split or permutation uses only the frozen row's
    own stream. The returned owner, token and end counter (or pending cursor)
    are the serial result for its canonically ordered mass vector. -/
theorem row_in_any_pack (R : Nat) (words : Nat → Nat → Fin R) (rows : List Frozen)
    (i : Nat) (r : Frozen) (bound : rows[i]? = some r) :
    (rows.map (fun x => (x.owner,evaluate x.choose x.sums.sum R words x)))[i]? =
    some (r.owner,evaluate (pick r.parts.flatten) (total r.parts.flatten) R words r) := by
  simp only [List.getElem?_map,bound,Option.map_some]
  rw [r.choose_exact,r.exactSums,summary_total]

def publish (issued current : Branch) (id nextWait parser finish : Nat) (atCut reviewed : Bool) :=
  let advanced := {issued.live with cursor := finish, parser := parser, trace := issued.live.trace ++ [id]}
  install issued current
    ⟨nextWait,advanced,if atCut then advanced else issued.sealed⟩ reviewed
def rollback (s : Branch) (freshWait : Nat) : Branch := ⟨freshWait,s.sealed,s.sealed⟩

theorem staged_replay (issued : Branch) (id nextWait parser finish freshWait : Nat) :
    rollback (publish issued issued id nextWait parser finish false true).head freshWait =
      rollback issued freshWait := by simp [rollback,publish,install]
theorem stale_receipt (issued current : Branch) (id nextWait parser finish : Nat) (cut ok : Bool)
    (changed : current ≠ issued) :
    publish issued current id nextWait parser finish cut ok = ⟨current,false⟩ := by
  exact stale _ _ _ _ changed

theorem restored_wait_rejects (issued current : Branch) (fresh id nextWait parser finish : Nat)
    (renewed : fresh ≠ issued.wait) :
    publish issued (rollback current fresh) id nextWait parser finish true true = ⟨rollback current fresh,false⟩ :=
  stale_receipt _ _ _ _ _ _ _ _ (fun eq => renewed (congrArg Branch.wait eq))

/-- A qualified provider returns the first accepted private draw, including
    all rejected words in its end counter. The sealed head and token refine
    the same attempt evaluated serially with any split of its worker budget. -/
theorem sealed_sample (r : Frozen) (R : Nat) (word : Nat → Fin R) (first more u finish nextWait parser : Nat)
    (ok : draw R r.sums.sum word r.owner.live.cursor (first+more) = .ready u finish) :
    (match draw R r.sums.sum word r.owner.live.cursor first with
     | .pending cursor => draw R r.sums.sum word cursor more
     | .ready index c => .ready index c) = .ready u finish ∧
    r.owner.live.cursor < finish ∧ ∃ id, r.choose u = some id ∧ pick r.parts.flatten u = some id ∧
    (publish r.owner r.owner id nextWait parser finish true true).head.sealed =
      {r.owner.live with cursor := finish, parser := parser, trace := r.owner.live.trace ++ [id]} := by
  obtain ⟨advanced,_,within⟩ := ready_bounds _ _ _ _ _ _ _ ok
  rw [r.exactSums,summary_total] at within
  obtain ⟨id,chosen⟩ := pick_exists _ _ within
  exact ⟨(draw_quanta ..).symm.trans ok,advanced,id,(congrFun r.choose_exact u).trans chosen,chosen,
    by simp [publish,install]⟩

/-- Peers, ordinal, masses and mask can all change after every adopted ID. -/
structure Placement (owner : Branch) where
  row : Frozen
  current : row.owner = owner
  pack : List Frozen
  ordinal : Nat
  placed : pack[ordinal]? = some row

inductive Stop | horizon | unavailable | unsupported | suspended (cursor : Nat) | rejected
  deriving DecidableEq

def trajectory (fetch : Branch → Option (Branch × Outcome))
    (review : Branch → Nat → Option (Nat × Bool)) : Nat → Branch → Branch × Stop
  | 0,b => (b,.horizon)
  | n+1,b =>
    match fetch b with
    | none => (b,.unavailable)
    | some (owner,out) =>
      if owner ≠ b then (b,.unavailable) else
        match out with
        | .unsupported => (b,.unsupported)
        | .pending c => (b,.suspended c)
        | .chosen id finish =>
          match review b id with
          | none => (rollback b (b.wait+1),.rejected)
          | some (parser,cut) =>
            trajectory fetch review n (publish b b id (b.wait+1) parser finish cut true).head

/-- Compare any number of dependent sampled steps, including early yield or
    rejection. The admitted provider builds the next distribution from the
    branch that actually received the preceding parser/token/RNG update. -/
theorem trajectory_in_any_pack (R : Nat) (words : Nat → Nat → Fin R)
    (locate : (b : Branch) → Placement b) (review : Branch → Nat → Option (Nat × Bool))
    (horizon : Nat) (initial : Branch) :
    trajectory (fun b =>
      let p := locate b
      (p.pack.map (fun x => (x.owner,evaluate x.choose x.sums.sum R words x)))[p.ordinal]?)
      review horizon initial =
    trajectory (fun b =>
      let r := (locate b).row
      some (b,evaluate (pick r.parts.flatten) (total r.parts.flatten) R words r))
      review horizon initial := by
  congr 1
  funext b
  simpa only [(locate b).current] using row_in_any_pack R words _ _ _ (locate b).placed

end Kontinuum.BranchSampling
