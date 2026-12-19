-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import GraphKvSlotEdit
import SharedOrgSubtreeMove
import Std.Data.TreeMap.Slice

namespace Kontinuum.SharedOrgDocumentOrder
open GraphKvSlotEdit

/-- Four disjoint ownership intervals in preorder after projection into one
    governed query. Moving right exchanges the moved and crossed intervals.
    Use the reverse cut pair for a leftward move. -/
structure Splice where
  leading : List Nat
  moved : List Nat
  crossed : List Nat
  trailing : List Nat

def Splice.before (s : Splice) (permit : Bool) :=
  s.leading ++ ((if permit then s.moved else []) ++ (s.crossed ++ s.trailing))
def Splice.after (s : Splice) (permit : Bool) :=
  s.leading ++ (s.crossed ++ ((if permit then s.moved else []) ++ s.trailing))

/-- Count of identical leading occurrences before the first change.
    None means all limits can retain their full ordered answer. -/
def threshold (leading moved crossed : Nat) (was now : Bool) : Option Nat :=
  if moved = 0 then none else
    match was, now with
    | false, false => none
    | true, true => if crossed = 0 then none else some leading
    | true, false => some leading
    | false, true => some (leading + crossed)

def preserved (cut : Option Nat) (limit : Nat) : Prop :=
  match cut with
  | none => True
  | some n => limit ≤ n

private theorem split_heads {a b : List Nat} (apart : a.head? ≠ b.head?)
    (front : List Nat) (k : Nat) :
    (front ++ a).take k = (front ++ b).take k ↔ k ≤ front.length := by
  rw [List.take_append, List.take_append, List.append_cancel_left_eq]
  cases h : k - front.length with
  | zero => simp; omega
  | succ n =>
    have hk : ¬ k ≤ front.length := by omega
    cases a <;> cases b <;> simp_all

private theorem remove_chunk (front tail : List Nat) (x : Nat) (xs : List Nat)
    (apart : x ∉ tail) (k : Nat) :
    (front ++ ((x::xs) ++ tail)).take k = (front ++ tail).take k ↔ k ≤ front.length := by
  apply split_heads
  cases tail <;> simp_all

theorem threshold_exact (s : Splice) (was now : Bool) (k : Nat)
    (unique : ∀ x ∈ s.moved, x ∉ s.crossed ++ s.trailing) :
    (s.before was).take k = (s.after now).take k ↔
      preserved (threshold s.leading.length s.moved.length s.crossed.length was now) k := by
  rcases s with ⟨l,x,m,r⟩
  cases x with
  | nil => cases was <;> cases now <;> simp [Splice.before,Splice.after,threshold,preserved]
  | cons v vs =>
    have diff : v ∉ m ++ r := unique v (by simp)
    cases was <;> cases now
    · simp [Splice.before,Splice.after,threshold,preserved]
    · have hr : v ∉ r := fun h => diff (List.mem_append_right m h)
      simpa [Splice.before,Splice.after,threshold,preserved,List.append_assoc]
        using (eq_comm (a := ((l ++ m) ++ r).take k) (b := ((l ++ m) ++ ((v::vs) ++ r)).take k)).trans
          (remove_chunk (l ++ m) r v vs hr k)
    · simpa [Splice.before,Splice.after,threshold,preserved] using remove_chunk l (m++r) v vs diff k
    · cases m with
      | nil => simp [Splice.before,Splice.after,threshold,preserved]
      | cons w ws =>
        have vw : v ≠ w := fun e => diff (by simp [e])
        simpa [Splice.before,Splice.after,threshold,preserved] using
          split_heads (a := (v::vs) ++ ((w::ws) ++ r)) (b := (w::ws) ++ ((v::vs) ++ r))
            (by simp [vw]) l k

open SharedOrgSubtreeMove (MoveCut Scope)
def scopeGate (cut : MoveCut) : Scope → Bool
  | .outer id => cut.allowed && cut.parents.contains id
  | .inner _ => cut.allowed

def orderCandidate (old fresh : MoveCut) (q : Scope) :=
  match q with
  | .outer _ => scopeGate old q || scopeGate fresh q
  | .inner _ => old.allowed != fresh.allowed

/-- Probe the union of permitted external ancestor postings. Order inside the
    moved subtree itself has no external crossed band. Its live directory
    is needed only when the inherited gate flips. -/
theorem outside_postings_unchanged (old fresh : MoveCut) (q : Scope) (s : Splice) (k : Nat)
    (innerView : ∀ id, q = .inner id → s.crossed = [])
    (unique : ∀ x ∈ s.moved, x ∉ s.crossed ++ s.trailing)
    (skip : orderCandidate old fresh q = false) :
    (s.before (scopeGate old q)).take k = (s.after (scopeGate fresh q)).take k := by
  apply (threshold_exact _ _ _ _ unique).2
  cases q with
  | outer id =>
    change (scopeGate old (.outer id) || scopeGate fresh (.outer id)) = false at skip
    cases ho : scopeGate old (.outer id) <;> cases hf : scopeGate fresh (.outer id) <;>
      simp_all [threshold,preserved]
  | inner id =>
    have empty := innerView id rfl
    cases ho : old.allowed <;> cases hf : fresh.allowed <;>
      simp_all [orderCandidate,scopeGate,threshold,preserved]

/-- The consumer owns one ordered map per identical bound query/view. Each
    key is a limit, the value holds the subscribers sharing that limit. -/
def changedBuckets (subs : Std.TreeMap Nat (List Nat)) : Option Nat → List (Nat × List Nat)
  | none => []
  | some n => subs[n<...*].toList

theorem notifications_exact (subs : Std.TreeMap Nat (List Nat)) (s : Splice)
    (was now : Bool) (k : Nat) (peers : List Nat)
    (unique : ∀ x ∈ s.moved, x ∉ s.crossed ++ s.trailing) :
    (k,peers) ∈ changedBuckets subs (threshold s.leading.length s.moved.length s.crossed.length was now) ↔
    (k,peers) ∈ subs.toList ∧ (s.before was).take k ≠ (s.after now).take k := by
  rw [ne_eq, threshold_exact s was now k unique]
  cases h : threshold s.leading.length s.moved.length s.crossed.length was now with
  | none => simp [changedBuckets,preserved]
  | some n => simp [changedBuckets,preserved, List.mem_filter, Nat.compare_eq_gt]

/-- Immutable per-projection counts. A leaf already reflects local rights
    and the WAITING predicate. An ancestor gate can suppress a whole leaf. -/
inductive Fragment where
  | leaf (count : Nat) (rows : List Nat)
  | branch (count : Nat) (left right : Fragment)

def Fragment.count : Fragment → Nat
  | .leaf n _ | .branch n _ _ => n
def Fragment.rows : Fragment → List Nat
  | .leaf _ xs => xs
  | .branch _ a b => a.rows ++ b.rows
def Fragment.Valid : Fragment → Prop
  | .leaf n xs => n = xs.length
  | .branch n a b => n = a.count + b.count ∧ a.Valid ∧ b.Valid
def Fragment.join (a b : Fragment) := Fragment.branch (a.count + b.count) a b

theorem Fragment.join_valid (a b : Fragment) (ha : a.Valid) (hb : b.Valid) :
    (a.join b).Valid := ⟨rfl,ha,hb⟩

theorem Fragment.measure_exact (f : Fragment) (h : f.Valid) : f.count = f.rows.length := by
  induction f with
  | leaf => exact h
  | branch n a b ia ib =>
    exact h.1.trans (by simp [ia h.2.1, ib h.2.2, Fragment.rows])

def Fragment.takeRows (k : Nat) : Fragment → List Nat
  | .leaf _ xs => xs.take k
  | .branch _ a b => if k ≤ a.count then a.takeRows k else a.rows ++ b.takeRows (k-a.count)

theorem Fragment.take_exact (f : Fragment) (h : f.Valid) (k : Nat) :
    f.takeRows k = f.rows.take k := by
  induction f generalizing k with
  | leaf => rfl
  | branch n a b ia ib =>
    have ha := a.measure_exact h.2.1
    simp only [Fragment.takeRows, Fragment.rows]
    split
    next hk => rw [List.take_append_of_le_length (ha ▸ hk), ia h.2.1]
    next hk =>
      rw [List.take_append, List.take_of_length_le (by omega : a.rows.length ≤ k), ib h.2.2,ha]

/-- The tokenizer owner attests an unchanged, already resident token span.
    Check only residual streams to extend the common history. -/
theorem lcp_after_anchor [DecidableEq α] (anchor a b : List α) :
    lcp (anchor ++ a) (anchor ++ b) = anchor.length + lcp a b := by
  induction anchor with
  | nil => simp
  | cons t ts ih => simp [lcp,ih]; omega

theorem sealed_anchor (bytes a b : List Char) (sealedCut : sealedEnd bytes = true) :
    lcp (encode (bytes ++ a)) (encode (bytes ++ b)) =
      (encode bytes).length + lcp (encode a) (encode b) := by
  rw [encode_at_cut sealedCut, encode_at_cut sealedCut, lcp_after_anchor]

def prompt (header footer : List Char) (emit : Nat → List Char) (view : List Nat) :=
  header ++ view.flatMap emit ++ footer

private theorem prompt_split (h f : List Char) (emit : Nat → List Char) (v : List Nat) (n : Nat) :
    prompt h f emit v = (h ++ (v.take n).flatMap emit) ++ ((v.drop n).flatMap emit ++ f) := by
  have parts := congrArg (List.flatMap emit) (List.take_append_drop n v)
  simpa only [prompt,List.flatMap_append,List.append_assoc] using
    congrArg (fun rows => h ++ rows ++ f) parts.symm

/-- From a clean occurrence cut, derive the byte anchor in both whole
    prompts and compare only the token tails. Rendering and tokenization must
    use the same bound functions. A cached suffix cursor addresses each tail. -/
theorem splice_token_cut (s : Splice) (was now : Bool) (k n : Nat) (hn : n ≤ k)
    (unique : ∀ x ∈ s.moved, x ∉ s.crossed ++ s.trailing)
    (clean : preserved (threshold s.leading.length s.moved.length s.crossed.length was now) n)
    (h f : List Char) (emit : Nat → List Char) :
    let old := (s.before was).take k
    let fresh := (s.after now).take k
    let bytes := h ++ (old.take n).flatMap emit
    sealedEnd bytes = true →
    lcp (encode (prompt h f emit old)) (encode (prompt h f emit fresh)) =
      (encode bytes).length + lcp (encode ((old.drop n).flatMap emit ++ f))
                                (encode ((fresh.drop n).flatMap emit ++ f)) := by
  dsimp only
  intro seam
  have same : ((s.before was).take k).take n = ((s.after now).take k).take n := by
    simpa only [List.take_take, Nat.min_eq_left hn] using
      ((threshold_exact s was now n unique).2 clean)
  rw [prompt_split h f emit ((s.before was).take k) n,
      prompt_split h f emit ((s.after now).take k) n, ← same]
  exact sealed_anchor _ _ _ seam

/-- Uses the original offer's custody and live extent, including the ABI's
    pending-input clamp. Full-prefix reference comparisons appear only on the
    specification side of this equation. -/
theorem reuse_donor (anchor oldTail newTail : List Nat) (offer : Offer)
    (now : LiveCut) (d : Donor) (live : Bool)
    (stored : d.tokens = anchor ++ oldTail)
    (bound : offer.complete && offer.observed == now && offer.backing == d.backing &&
      offer.generation == d.generation && live) :
    usable offer now d live (anchor ++ newTail) =
      min (anchor.length + lcp oldTail newTail)
        (min d.liveExtent ((anchor.length + newTail.length) - 1)) := by
  simp only [usable, bound, ite_true, stored, lcp_after_anchor, List.length_append]

private def fixture : Splice := ⟨[4],[0,5,3],[1,6],[2]⟩
private def header := List.replicate 48 'H'
private def emit : Nat → List Char
  | 4 => "R004|".toList
  | n => ("R:" ++ toString n).toList
private def wire (view : List Nat) := encode (header ++ view.flatMap emit ++ "END".toList)
private def oldWire := wire ((fixture.before true).take 2)
private def newWire := wire ((fixture.after true).take 2)

#guard (fixture.before true).take 2 == [4,0] && (fixture.after true).take 2 == [4,1]
#guard sealedEnd (header ++ emit 4) && (encode (header ++ emit 4)).length == 53
#guard oldWire.length == 59 && newWire.length == 59 && lcp oldWire newWire == 55
#guard lcp (oldWire.drop 53) (newWire.drop 53) == 2
#guard oldWire.take 56 != newWire.take 56 && oldWire.drop 56 == newWire.drop 56
#guard pageWork 8 55 59 == some ⟨[0,1,2,3,4,5],some (6,7),[7],[55,56,57,58]⟩
#guard (pageWork 8 48 59).map (·.evalPositions.length) == some 11
#guard encode "v1".toList == [256] && encode "v2".toList == [257] && !(sealedEnd "v".toList)

namespace UpstreamLookup

/- Source observations for a fresh dense text request, ordinary logits, one
   authorized donor, all eligible keys resident from position zero. Width is
   the configured effective match unit. These are abstractions of the pinned
   paths; the upstream Python programs are outside the Lean checker.

   vLLM c5cd1ed2d526c29a7aa179348c014bc1c1f0bd89:
   vllm/v1/core/kv_cache_coordinator.py:525-555, 625-651, 855-881;
   single_type_kv_cache_manager.py:925-963. A unitary coordinator aligns to its
   block size. Hybrid groups can admit sub-block hits and require their own
   reconciled cutoff and possibly a private copy.

   SGLang 2800baa29705614c459de217df489b11d13da70b:
   python/sglang/srt/mem_cache/radix_cache.py:148-152,179-218,405-420,543-547;
   managers/schedule_batch.py:1251-1270. Ordinary radix match rounds down to
   page size, including size one. An unfinished request can own a partial page
   absent from the shared tree. A session label alone cannot elect that donor.

   Published observations, with their own populations and metrics:
   https://vllm.ai/blog/2025-01-27-v1-alpha-release §3: in the team's zero-hit
   run, enabling V1 APC reduced throughput by less than 1%.
   https://arxiv.org/pdf/2312.07104 §6 / Fig. 13: 50–99% cached-prompt-token
   hit rates; achieved rates averaged 96% of the offline optimal hit rate.
   Neither observation is a parameter of the remaining-row theorem below. -/

inductive Path where
  | vllmUnitary (block : Nat)
  | sglangRadix (page : Nat)
  | vllmHybrid (resolvedHit : Option Nat)
  | qualifiedLiveCursor

def eligible (length common resident : Nat) := min common (min resident (length - 1))
def aligned (cut grain : Nat) := (cut / grain) * grain

/-- Some 0 is a known miss on this path. None denotes a missing or
    inconsistent path qualification. The hybrid hit is the actual reconciled
    hit, not a prediction from the physical block size. -/
def lookup (path : Path) (length common resident : Nat) (canRead : Bool) : Option Nat :=
  let cap := eligible length common resident
  if !canRead then some 0 else
    match path with
    | .vllmUnitary g | .sglangRadix g => if g = 0 then none else some (aligned cap g)
    | .vllmHybrid hit => hit.bind fun n => if n ≤ cap then some n else none
    | .qualifiedLiveCursor => some cap

/-- Count target prefill rows. All three cuts are counts from position zero. -/
theorem rows_exact (length cap grain : Nat) (legal : cap ≤ length) :
    length - aligned cap grain = (length - cap) + cap % grain := by
  have decomp := Nat.mod_add_div cap grain
  rw [Nat.mul_comm grain (cap / grain)] at decomp
  unfold aligned
  omega

theorem tenfold_iff (length cap grain : Nat) (legal : cap ≤ length) :
    10 * (length - cap) ≤ length - aligned cap grain ↔
      9 * (length - cap) ≤ cap % grain := by
  rw [rows_exact length cap grain legal]
  omega

/-- For positive prompts retaining a pending input, recovering just the
    unaligned tail cannot deliver tenfold fewer rows at grains one to nine. -/
theorem small_grain_ceiling (length cap grain : Nat) (pending : cap < length)
    (pos : 0 < grain) (small : grain ≤ 9) :
    length - aligned cap grain < 10 * (length - cap) := by
  have rem := Nat.mod_lt cap pos
  rw [rows_exact length cap grain (by omega)]
  omega

theorem token_grain_ties (length common resident : Nat) (readable : Bool) :
    lookup (.sglangRadix 1) length common resident readable =
      lookup .qualifiedLiveCursor length common resident readable := by
  simp [lookup,aligned]

/-- If resident donors differ, a tenfold row claim must account for an
    upstream cut small enough to leave ten copies of the remaining work. -/
theorem required_eviction_gap (length exactHit upstreamHit : Nat) (legal : upstreamHit ≤ length) :
    10 * (length - exactHit) ≤ length - upstreamHit ↔
      upstreamHit + 10 * (length - exactHit) ≤ length := by omega

theorem fixture_tenfold_cut (hit : Nat) (legal : hit ≤ newWire.length) :
    10 * (newWire.length - lcp oldWire newWire) ≤ newWire.length - hit ↔ hit ≤ 19 := by
  have common : lcp oldWire newWire = 55 := by decide
  have total : newWire.length = 59 := by decide
  rw [required_eviction_gap _ _ _ legal, total, common]
  omega

private def fixtureRows (path : Path) (extent := 59) (readable := true) :=
  (lookup path newWire.length (lcp oldWire newWire) extent readable).map (newWire.length - ·)

#guard fixtureRows (.vllmUnitary 8) == some 11 && fixtureRows (.sglangRadix 8) == some 11
#guard fixtureRows (.sglangRadix 1) == some 4 && fixtureRows .qualifiedLiveCursor == some 4
#guard fixtureRows .qualifiedLiveCursor 48 == some 11 && fixtureRows .qualifiedLiveCursor 0 == some 59
#guard fixtureRows (.vllmHybrid none) == none && fixtureRows (.vllmHybrid (some 56)) == none
#guard fixtureRows (.vllmUnitary 8) 59 false == some 59
#guard fixtureRows (.vllmUnitary 8) 16 == some 43 && fixtureRows (.vllmUnitary 8) 24 == some 35
#guard lookup (.vllmUnitary 8) 56 56 56 true == some 48
#guard lookup (.sglangRadix 1) 56 56 56 true == some 55

end UpstreamLookup
end Kontinuum.SharedOrgDocumentOrder
