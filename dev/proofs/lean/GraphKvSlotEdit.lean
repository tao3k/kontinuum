-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import C4ContextPrefix
import InheritedGraphQuery
import LeanPoo.Functional.RecursiveRevision

namespace Kontinuum.GraphKvSlotEdit
open LeanPoo LeanPoo.Object LeanPoo.Functional

/-- Recompiling the edited schema and revising a validated plan give the same
plan, including declarations. This is the existing LeanPoo edit operation. -/
theorem revise_eq_compile (p : Plan K V) (name : String)
    (update : Declaration K V → Declaration K V) :
    p.reviseDeclaration name update =
      (p.schema.reviseDeclaration name update >>= fun s => Object.compile s p.root) := by
  unfold Plan.reviseDeclaration
  split
  next err h => rw [h]; rfl
  next revised h =>
    conv => rhs; rw [h]
    have graphEq : revised.graph = p.schema.graph := by
      unfold Schema.reviseDeclaration at h
      split at h <;> cases h
      rfl
    have ok : revised.preparation.get.at p.root = .ok p.precedence :=
      (revised.preparation.get.at_eq p.root).trans (graphEq ▸ p.valid)
    simp only [Bind.bind, Except.bind]
    unfold Object.compile
    split
    next err eqErr => rw [ok] at eqErr; contradiction
    next prec eqPrec =>
      have same := Except.ok.inj (ok.symm.trans eqPrec)
      cases same
      rfl

-- IDs are receiver-qualified. 0 A.width, 1 A.mask, 2 B.width, 3 B.mask,
-- 4 stable header, 5 and 6 an optional feedback policy that consumes B.mask.
private def reads (feedback : Bool) (reader target : Fin 7) : Bool :=
  match reader.val, target.val with
  | 1, 0 | 3, 2 | 5, 6 | 6, 3 => true
  | 6, 5 => feedback
  | _, _ => false

private def propagation (feedbackAfter editWidth : Bool) := do
  let old ← StrongComponents.discover (reads true)
  let next ← StrongComponents.discover (reads feedbackAfter)
  let seed := StrongComponents.revisionSeed old next (fun i => editWidth && i == 2)
  return ((next.members 5).map Fin.val,
    ((List.finRange 7).filter (next.dirty seed)).map Fin.val)

#guard propagation true true == some ([5,6], [2,3,5,6])
-- Removing only the back edge splits the SCC. No edited body is needed.
#guard propagation false false == some ([5], [5,6])

-- Both edits change the definition at receiver slot 2, with identical
-- edges. Reuse the checked topology across publications and compare its
-- impact with fresh discovery. The dirty facts belong to each edit.
private def widthEditImpact := do
  let index ← StrongComponents.discover (reads true)
  let seed := StrongComponents.revisionSeed index index (fun key => key == 2)
  return ((index.members 5).map Fin.val,
    ((List.finRange 7).filter seed).map Fin.val,
    ((List.finRange 7).filter (index.dirty seed)).map Fin.val)

#guard widthEditImpact == some ([5,6], [2], [2,3,5,6])
#guard (widthEditImpact.map (fun (scc,_,dirty) => (scc,dirty))) == propagation true true

-- A cached value is selected only for a requested, clean key. The example
-- reads no policy value, so no feedback evaluator or convergence assumption
-- is required. The error callback makes accidental forcing observable.
private def requestCell (demanded : Bool) (dirty : Fin 7 → Bool)
    (old : Fin 7 → Nat) (rebuild : Fin 7 → Except String Nat) (key : Fin 7) :
    Except String (Option Nat) :=
  if demanded then (RecursiveRevision.select dirty old rebuild key).map some else .ok none

private def demandCases := do
  let some (_, invalid) := propagation true true | throw "incomplete graph"
  let dirty := fun (k : Fin 7) => invalid.contains k.val
  let old := fun (k : Fin 7) => if k == 4 then 7 else 9
  let fail := fun (_ : Fin 7) => Except.error (α := Nat) "forced"
  let header ← requestCell true dirty old fail 4
  let deferred ← requestCell false dirty old fail 5
  return (header, deferred, (requestCell true dirty old fail 5).toOption)

#guard demandCases.toOption == some (some 7, none, none)

structure Edit where
  version : Nat
  width : Nat
  deriving DecidableEq

private def before : Edit := ⟨1,8⟩
private def after : Edit := ⟨2,9⟩
private def base := InheritedGraphQuery.Witness.schema
private def update (e : Edit) (d : Declaration String (fun _ => Nat)) :=
  d.withValue "width" e.width

-- Count distinct node resolutions in a cold per-root traversal. Gerbil's
-- multiple-parent merge applies only to B in this ancestry.
private def resolutions (root : String) := Id.run do
  let g := base.graph
  let nodes := C4.LinearizeState.reachable g (C4.LinearizeState.nodeIndex g) root
  let multi := nodes.filter fun n => ((g.findNode? n).map
    (fun decl => decide ((C4.LinearizeState.parents decl).length > 1))).getD false
  return (nodes.length, multi)
#guard resolutions "B" == (5, ["B"]) && resolutions "A" == (5, ["A"])

-- Compact-canonical, ASCII payloads, no supersedes, no task suffix. The width
-- declaration and the published payload both come from the same edit record.
private def segmentTail (e : Edit) (name : String) : String :=
  let version := if name == "N" then e.version else 1
  let payload := match name with
    | "O" => "header=7; mask=self.width+1"
    | "M" => "width=4"
    | "N" => "width=" ++ toString e.width
    | _ => name.toLower
  "v" ++ toString version ++ "] " ++ payload ++ "\n"

private def segment (e : Edit) (name : String) : String :=
  "[" ++ name ++ "@" ++ segmentTail e name

private abbrev SegmentStore := List (String × String)
private def remember (ids : List String) : SegmentStore := ids.map fun n => (n, segment before n)

-- Warm rows are already scoped to this renderer, root publication and read
-- bindings. The only changed wire dependency in the fixture belongs to N.
private def renderWarm (cache : SegmentStore) (ids : List String) : String × List String := Id.run do
  let mut body := ""
  let mut misses := []
  for n in ids do
    let hit := if n == "N" then none else cache.lookup n
    if let some s := hit then body := body ++ s
    else
      body := body ++ segment after n
      misses := n :: misses
  return (body, misses.reverse)

private def wire (e : Edit) (ids : List String) := String.join (ids.map (segment e))

-- A whole-input toy vocabulary. A pair can straddle a cached byte boundary.
-- The ordinary character IDs below are ASCII; the two fused IDs are distinct.
private def flush (pendingV : Bool) : List Nat := if pendingV then ['v'.toNat] else []

private def scan (pendingV : Bool) : List Char → List Nat × Bool
  | [] => ([],pendingV)
  | c :: rest =>
    let emitted := if pendingV && c == '1' then [256]
      else if pendingV && c == '2' then [257]
      else flush pendingV ++ (if c == 'v' then [] else [c.toNat])
    let next := scan (c == 'v') rest
    (emitted ++ next.1, next.2)

private theorem scan_append (a b : List Char) (p : Bool) :
    scan p (a ++ b) =
      let start := scan p a
      let tail := scan start.2 b
      (start.1 ++ tail.1, tail.2) := by
  induction a generalizing p with
  | nil => simp [scan]
  | cons c rest ih => simp [scan, ih, List.append_assoc]

def encode (bytes : List Char) :=
  let (ids,p) := scan false bytes
  ids ++ flush p

def ancestorBytes := (wire before ["O","P","S"]).toList
def bStem := "[N@".toList
def bRest (e : Edit) := (segmentTail e "N" ++ segment e "B").toList

theorem b_wire_slices (e : Edit) :
    (wire e ["O","P","S","N","B"]).toList = ancestorBytes ++ bStem ++ bRest e := by
  simp [wire, ancestorBytes, bStem, bRest, segment, segmentTail, String.join,
    List.append_assoc, String.toList_append]
private def cachedScan := scan false ancestorBytes
private def ancestorTokens := cachedScan.1 ++ flush cachedScan.2

/-- A sealed scanner state works against every possible suffix. -/
def sealedEnd (pre : List Char) := !(scan false pre).2

theorem encode_sealed (pre rest : List Char) (sealedCut : (scan false pre).2 = false) :
    encode (pre ++ rest) = encode pre ++ encode rest := by
  simp [encode, scan_append, sealedCut, flush, List.append_assoc]

theorem encode_at_cut {pre : List Char} (closed : sealedEnd pre = true) (rest : List Char) :
    encode (pre ++ rest) = encode pre ++ encode rest :=
  encode_sealed pre rest (by simpa [sealedEnd] using closed)

/-- The first token from a sealed cursor needs at most two ASCII characters
in this vocabulary. It does not encode the rest of the input. -/
def peekToken : List Char → Option Nat
  | [] => none
  | c :: cs => some (if c == 'v' && cs.head? == some '1' then 256
      else if c == 'v' && cs.head? == some '2' then 257 else c.toNat)

theorem peekToken_exact (cs : List Char) : peekToken cs = (encode cs).head? := by
  cases cs with
  | nil => rfl
  | cons c rest =>
    by_cases v : c = 'v'
    · subst c
      cases rest with
      | nil => rfl
      | cons d ds =>
        by_cases h : d = '1' <;> by_cases j : d = '2' <;>
          simp_all [peekToken, encode, scan, flush]
    · simp [peekToken, encode, scan, flush, v]

private def tokenizeWarm (bytes : List Char) : List Nat :=
  if bytes.take ancestorBytes.length = ancestorBytes ∧ cachedScan.2 = false then
    ancestorTokens ++ encode (bytes.drop ancestorBytes.length)
  else encode bytes

/-- The same full-wire class fixture, parameterized by publication. The
incremental relation model consumes immutable observations from this adapter. -/
structure ClassObservation where
  order : List String
  mask : Option Nat
  tokens : List Nat
  deriving BEq

def observePublication (root : String) (edits : List Edit) : Except C4.Error ClassObservation := do
  let old ← Object.compile base root
  let plan ← edits.foldlM (fun p e => p.reviseDeclaration "N" (update e)) old
  let e := edits.getLast?.getD before
  let order := plan.precedence.reverse
  return ⟨order, plan.memoize.read "mask", tokenizeWarm (wire e order).toList⟩

theorem warm_tokenizer_exact (bytes : List Char) : tokenizeWarm bytes = encode bytes := by
  unfold tokenizeWarm
  split
  next hit =>
    change encode ancestorBytes ++ encode (bytes.drop ancestorBytes.length) = _
    rw [← encode_sealed _ _ hit.2]
    exact congrArg encode ((congrArg (· ++ bytes.drop ancestorBytes.length) hit.1).symm.trans
      (List.take_append_drop ancestorBytes.length bytes))
  next => rfl

#guard ancestorBytes.length == 53 && ancestorTokens.length == 50 && !(scan false ancestorBytes).2

def lcp [DecidableEq α] : List α → List α → Nat
  | x :: xs, y :: ys => if x = y then (lcp xs ys).succ else 0
  | _, _ => 0

theorem common_take [DecidableEq α] (stored wanted : List α) (k : Nat)
    (le : k ≤ lcp stored wanted) : stored.take k = wanted.take k := by
  induction k generalizing stored wanted with
  | zero => simp
  | succ k ih =>
    cases stored with
    | nil => simp [lcp] at le
    | cons x xs =>
      cases wanted with
      | nil => simp [lcp] at le
      | cons y ys =>
        by_cases eq : x = y
        · subst y
          simp [lcp] at le
          simp [ih xs ys le]
        · simp [lcp, eq] at le

-- Returned state at *each* input position, including tokens whose IDs
-- recur after the edit. This exposes invalid reuse of a later old page.
def trail (step : S → T → S) (s : S) : List T → List S
  | [] => []
  | x :: xs => step s x :: trail step (step s x) xs

theorem trail_append (step : S → T → S) (s : S) (a b : List T) :
    trail step s (a ++ b) = trail step s a ++ trail step (a.foldl step s) b := by
  induction a generalizing s with
  | nil => simp [trail]
  | cons x xs ih => simp [trail, ih]

-- Physical storage, access and binding checks are performed by the owner.
-- Accepted evidence permits reading the donor only up to its live extent.
structure LiveCut where
  scope : Nat
  policy : Nat
  revision : Nat
  causalCut : Nat
  ownerEpoch : Nat
  deriving DecidableEq, BEq

structure Event where
  id : Nat
  rank : Nat
  parents : List Nat

/-- Finite causal-cut witness. Parent links come from the source. The rank
certifies their acyclicity and need only order linked events. -/
def closedEvents (rows : List Event) : Bool :=
  (rows.map Event.id).eraseDups.length == rows.length && rows.all fun r =>
    r.parents.all fun p => rows.any fun prior => prior.id == p && prior.rank < r.rank

/-- Demand an actual path in the source-supplied cut. Two known, chronologically
ordered publications alone cannot qualify a reuse decision. -/
def supportedBy (rows : List Event) (earlier : Nat) : Nat → Nat → Bool
  | 0, _ => false
  | fuel+1, later =>
    rows.any fun r => r.id == later &&
      (r.id == earlier || r.parents.any (supportedBy rows earlier fuel))

#guard closedEvents [⟨10,0,[]⟩, ⟨11,1,[10]⟩]
#guard !closedEvents [⟨11,1,[10]⟩]
#guard !closedEvents [⟨10,0,[11]⟩, ⟨11,1,[10]⟩]

structure Donor where
  tokens : List Nat
  liveExtent : Nat
  backing : Nat
  generation : Nat

structure Offer where
  observed : LiveCut
  backing : Nat
  generation : Nat
  complete : Bool

-- One branch of a finite choice. The cut names the *current request*:
-- an old B can be a live authorized donor for a fresh request after recheck.
def usable (offer : Offer) (now : LiveCut) (d : Donor) (boundAndPinned : Bool)
    (wanted : List Nat) : Nat :=
  if offer.complete && offer.observed == now && offer.backing == d.backing &&
     offer.generation == d.generation && boundAndPinned then
    min (lcp d.tokens wanted) (min d.liveExtent (wanted.length - 1))
  else 0

theorem usable_le (offer : Offer) (now : LiveCut) (d : Donor) (live : Bool) (wanted : List Nat) :
    usable offer now d live wanted ≤ lcp d.tokens wanted := by
  unfold usable
  split
  · exact Nat.min_le_left ..
  · exact Nat.zero_le _

theorem chosen_trace_exact (step : S → Nat → S) (initial : S) (offer : Offer)
    (now : LiveCut) (d : Donor) (live : Bool) (wanted : List Nat) :
    let k := usable offer now d live wanted
    trail step initial (d.tokens.take k) ++
      trail step ((d.tokens.take k).foldl step initial) (wanted.drop k) =
      trail step initial wanted := by
  dsimp only
  rw [common_take _ _ _ (usable_le ..), ← trail_append, List.take_append_drop]

private def oldCut : LiveCut := ⟨1,1,1,10,1⟩
private def current : LiveCut := ⟨1,1,2,11,1⟩
private def resident (s : String) (id : Nat) : Donor :=
  let ts := encode s.toList
  ⟨ts, ts.length, id, 1⟩
private def offerAt (head : LiveCut) (d : Donor) : Offer := ⟨head, d.backing, d.generation, true⟩

structure Receipt where
  order : List String
  maskBefore : Option Nat
  maskFull : Option Nat
  maskWarm : Option Nat
  bytesEqual : Bool
  tokensEqual : Bool
  renderMisses : List String
  byteCut : Nat
  positions : Nat
  fromB : Nat
  fromA : Nat
  fromStale : Nat
  fromRecycled : Nat
  deriving BEq, Repr

-- Optional mask suffix is a separate, typed caller. The full-node endpoint
-- observes node bytes only. Model a cold replay and a warmed edit independently.
private def walk (root : String) (askMask : Bool) : Except C4.Error Receipt := do
  let oldB ← Object.compile base "B"
  let oldA ← Object.compile base "A"
  let old ← Object.compile base root
  let freshSchema ← base.reviseDeclaration "N" (update after)
  let full ← Object.compile freshSchema root
  let warm ← old.reviseDeclaration "N" (update after)
  let oldObject := old.memoize
  let fullObject := full.memoize
  let warmObject := warm.memoize
  let observe := fun (obj : Memoized String (fun _ => Nat)) =>
    if askMask then obj.read "mask" else none
  let suffix := fun (v : Option Nat) => (v.map (fun n => "mask=" ++ toString n ++ "\n")).getD ""
  let oldValue := observe oldObject
  let fullValue := observe fullObject
  let warmValue := if askMask then Id.run do
    let key : Fin 7 := if root == "A" then 1 else 3
    let affected := (propagation true true).map Prod.snd
    let dirty := fun (i : Fin 7) => (affected.map (·.contains i.val)).getD true
    -- Only this demanded slot is queried on the current receiver.
    let picked : Except Unit (Option Nat) := RecursiveRevision.select dirty
      (fun _ => oldValue) (fun _ => .ok (warmObject.read "mask")) key
    return picked.toOption.join
    else none
  let oldBody := wire before old.precedence.reverse ++ suffix oldValue
  let expected := wire after full.precedence.reverse ++ suffix fullValue
  let (reused, misses) := renderWarm (remember old.precedence.reverse) warm.precedence.reverse
  let obtained := reused ++ suffix warmValue
  let tokens := tokenizeWarm obtained.toList
  let b := resident (wire before oldB.precedence.reverse ++ suffix (observe oldB.memoize)) 11
  let a := resident (wire before oldA.precedence.reverse ++ suffix (observe oldA.memoize)) 12
  return ⟨warm.precedence.reverse, oldValue, fullValue, warmValue,
    obtained == expected, tokens == encode expected.toList, misses,
    lcp oldBody.toList obtained.toList, tokens.length,
    usable (offerAt current b) current b true tokens, usable (offerAt current a) current a true tokens,
    usable (offerAt oldCut b) current b true tokens,
    usable (offerAt current b) current { b with generation := 2 } true tokens⟩

#guard (walk "B" false).toOption == some ⟨["O","P","S","N","B"], none,none,none,
  true,true,["N"],57,72,53,51,0,0⟩
#guard (walk "A" false).toOption == some ⟨["O","P","S","M","A"], none,none,none,
  true,true,[],77,72,51,71,0,0⟩
#guard (walk "B" true).toOption == some ⟨["O","P","S","N","B"], some 9,some 10,some 10,
  true,true,["N"],57,80,53,51,0,0⟩

-- Retain read-only whole pages, detach a still-shared partial tail on its
-- first write and allocate the later pages. This scopes counts to a fork
-- with both owners live, dense causal KV, and a new suffix to evaluate.
structure PageWork where
  shared : List Nat
  tail : Option (Nat × Nat)
  fresh : List Nat
  evalPositions : List Nat
  deriving BEq, Repr

def pageWork (width cut total : Nat) : Option PageWork := do
  guard (width > 0 && cut < total)
  let whole := cut / width
  let residue := cut % width
  let firstFresh := whole + (if residue == 0 then 0 else 1)
  let pages := (total + width - 1) / width
  return ⟨List.range whole, if residue == 0 then none else some (whole,residue),
    (List.range (pages-firstFresh)).map (firstFresh + ·), (List.range (total-cut)).map (cut + ·)⟩

private def bPages (w : Nat) := do
  let row ← (walk "B" false).toOption
  pageWork w row.fromB row.positions

#guard bPages 8 == some ⟨[0,1,2,3,4,5], some (6,5), [7,8], (List.range 19).map (53 + ·)⟩
#guard pageWork 8 48 72 == some ⟨[0,1,2,3,4,5], none, [6,7,8], (List.range 24).map (48 + ·)⟩

-- Same final token and identical last B wire block do not justify a later
-- cached page. A causal state retaining its input history separates the rows.
private def oldAndNew := Id.run do
  let ids := ["O","P","S","N","B"]
  let a := encode (wire before ids).toList
  let b := encode (wire after ids).toList
  let history := fun (past : List Nat) (token : Nat) => token :: past
  return (a.drop 64 == b.drop 64,
    (trail history [] a).drop 64 == (trail history [] b).drop 64)
#guard oldAndNew == (true, false)

/-- Ground outcomes for the one bounded choice, in fixed order:
0 replay, 1 sibling A, 2 old B. Only currently eligible positive cuts are offered. -/
def donorIds (fromA fromB : Nat) : List Nat :=
  [0] ++ (if fromA > 0 then [1] else []) ++ (if fromB > 0 then [2] else [])

def fixtureChoices (events : List Event) (keepB : Bool) : Except C4.Error (List Nat) := do
  let row ← walk "B" false
  let cutComplete := closedEvents events &&
    supportedBy events oldCut.causalCut events.length current.causalCut
  return donorIds (if cutComplete then row.fromA else 0)
    (if cutComplete && keepB then row.fromB else 0)

def editEvents : List Event := [⟨10,0,[]⟩, ⟨11,1,[10]⟩]
#guard (fixtureChoices editEvents true).toOption == some [0,1,2]
#guard (fixtureChoices editEvents false).toOption == some [0,1]
#guard (fixtureChoices [⟨11,1,[10]⟩] true).toOption == some [0]
#guard (fixtureChoices [⟨10,0,[]⟩,⟨11,1,[]⟩] true).toOption == some [0]
#guard (fixtureChoices [⟨10,0,[11]⟩,⟨11,1,[10]⟩] true).toOption == some [0]

-- Capacity permits one whole nine-page donor. Same retention cost, fixed
-- pair of next-request types, and the same point-time eligibility for each.
def retentionScores (a b : Nat) : Except C4.Error (Nat × Nat) := do
  let nextA ← walk "A" false
  let nextB ← walk "B" false
  return (nextA.fromA*a + nextB.fromA*b, nextA.fromB*a + nextB.fromB*b)

#guard (retentionScores 1 1).toOption == some (122,104)
#guard (retentionScores 1 10).toOption == some (581,581)
#guard (retentionScores 1 11).toOption == some (632,634)

theorem preferOldB (a b : Nat) :
    71*a + 51*b < 51*a + 53*b ↔ 10*a < b := by omega

end Kontinuum.GraphKvSlotEdit
