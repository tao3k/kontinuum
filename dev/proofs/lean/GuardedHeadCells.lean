-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import GreedyScoreReturn
import TokenPieceMask
import RankedHeadReceipt

namespace Kontinuum.GuardedHeadCells
open GreedyScoreReturn TokenPieceMask

/-- The admitted semantic fragment has two whole-class guards. Facts may change
    arbitrarily. The lexical start, bytes, transitions and classification stay
    bound to the cut. The branch still computes its own successor checkpoint. -/
def classAt (s : Snapshot P C) (tag : P → Nat → Bool) (t : Nat) : Option Bool :=
  ((s.bytes t).bind (advance s.step s.start)).map (fun q => tag q t)

def guarded (s : Snapshot P C) (tag : P → Nat → Bool) (enabled : Bool → Bool)
    (post : P → Nat → D) : Snapshot P D :=
  ⟨s.bytes,s.start,s.step,fun q t => if enabled (tag q t) then some (post q t) else none⟩

theorem syntax_mask (s : Snapshot P C) (tag : P → Nat → Bool) (enabled : Bool → Bool)
    (post : P → Nat → D) (t : Nat) :
    (successor (guarded s tag enabled post) t).isSome = (classAt s tag t).any enabled := by
  cases h : s.bytes t with
  | none => simp [successor,guarded,classAt,h]
  | some bs =>
    cases h' : advance s.step s.start bs with
    | none => simp [successor,guarded,classAt,h,h']
    | some q => cases g : enabled (tag q t) <;> simp [successor,guarded,classAt,h,h',g]

def part (cls : Nat → Option Bool) (side : Bool) (ids : List Nat) :=
  ids.filter (fun t => cls t == some side)

def keep (yes : Bool) (ids : List Nat) := if yes then ids else []

theorem class_cover (cls : Nat → Option Bool) (g : Bool → Bool) (ids : List Nat) :
    (keep (g false) (part cls false ids) ++ keep (g true) (part cls true ids)).Perm
      (ids.filter (fun t => (cls t).any g)) := by
  let allowed := fun t => (cls t).any g
  let left := fun t => cls t == some false
  have halves := List.filter_append_perm left (ids.filter allowed)
  have piece (side : Bool) :
      ((ids.filter allowed).filter (if side then (fun t => !(left t)) else left)) =
      keep (g side) (part cls side ids) := by
    rw [List.filter_filter]
    cases h : g side with
    | true =>
      simp only [keep,ite_true,part]
      apply List.filter_congr
      intro t _
      cases e : cls t with
      | none => cases side <;> simp [allowed,left,e]
      | some b => cases side <;> cases b <;> simp_all [allowed,left]
    | false =>
      simp only [keep,Bool.false_eq_true,ite_false]
      apply List.filter_eq_nil_iff.mpr
      intro t _
      cases e : cls t with
      | none => cases side <;> simp [allowed,left,e]
      | some b => cases side <;> cases b <;> simp_all [allowed,left]
  rw [← piece false,← piece true]
  exact halves

inductive Image
  | poison
  | left (i : Nat)
  | right (j : Nat)
  | both (i j : Nat) (leftWins : Bool)
  deriving Repr, DecidableEq

def Fits (n m : Nat) : Image → Prop
  | .poison => True
  | .left i => i<n
  | .right j => j<m
  | .both i j _ => i<n ∧ j<m

def states (n m : Nat) := 1+n+m+2*(n*m)

def pack (n m : Nat) : Image → Nat
  | .poison => 0
  | .left i => 1+i
  | .right j => 1+n+j
  | .both i j leftWins => 1+n+m+(if leftWins then n*m else 0)+(m*i+j)

def read (n m code : Nat) : Option Image :=
  if code ≥ states n m then none else if code=0 then some .poison
  else if code ≤ n then some (.left (code-1))
  else if code ≤ n+m then some (.right (code-1-n))
  else
    let d := code-(1+n+m)
    let wins := decide (n*m ≤ d)
    let k := if wins then d-n*m else d
    some (.both (k/m) (k%m) wins)

theorem codec (n m : Nat) (s : Image) (bound : Fits n m s) :
    pack n m s < states n m ∧ read n m (pack n m s) = some s := by
  cases s with
  | poison => simp [pack,states,read] <;> omega
  | left i =>
    change i<n at bound
    have lo : 1+i ≤ n := by omega
    have cap : 1+i < states n m := by unfold states; omega
    simp [pack,read,cap, Nat.not_le_of_lt cap,lo]
  | right j =>
    change j<m at bound
    have lo : ¬ (1+n+j ≤ n) := by omega
    have hi : 1+n+j ≤ n+m := by omega
    have cap : 1+n+j < states n m := by unfold states; omega
    simp [pack,read,cap,Nat.not_le_of_lt cap,lo,hi] <;> omega
  | both i j wins =>
    obtain ⟨bi,bj⟩ := bound
    have below := Nat.mul_le_mul_left m (Nat.succ_le_of_lt bi)
    rw [Nat.mul_succ,Nat.mul_comm m n] at below
    have ordinal : m*i+j < n*m := by omega
    have div : (m*i+j)/m=i := by simp [Nat.mul_add_div (by omega : 0<m), Nat.div_eq_of_lt bj]
    have rem : (m*i+j)%m=j := by simp [Nat.add_mod,Nat.mod_eq_of_lt bj]
    cases wins <;> simp only [pack,Bool.false_eq_true,ite_false,ite_true,Nat.add_zero] <;> constructor
    all_goals first | (unfold states; omega) | skip
    all_goals
      unfold read
      rw [ite_eq_right (by unfold states; omega), ite_eq_right (by omega),
        ite_eq_right (by omega), ite_eq_right (by omega)]
    · simp [Nat.not_le_of_lt ordinal,div,rem]
    · rw [show 1+n+m+n*m+(m*i+j)-(1+n+m) = n*m+(m*i+j) by omega]
      simp [div,rem]

def capture (xs ys : List Nat) (w : Nat → Word) : Result → Result → Image
  | .token x,.token y => .both (xs.idxOf x) (ys.idxOf y)
      (decide (numeric (w x)>numeric (w y) ∨ (numeric (w x)=numeric (w y) ∧ x<y)))
  | .token x,_ => .left (xs.idxOf x)
  | _,.token y => .right (ys.idxOf y)
  | _,_ => .poison

def top (ids : List Nat) (v : Nat) (w : Nat → Word) :=
  StructuredBatch.Greedy.maximum (ids.map (key v (fun _ => true) w))

def fromKeys (xs ys : List Nat) (a b : Nat) : Image :=
  match unpack a,unpack b with
  | .token x,.token y => .both (xs.idxOf x) (ys.idxOf y) (decide (a>b))
  | .token x,_ => .left (xs.idxOf x)
  | _,.token y => .right (ys.idxOf y)
  | _,_ => .poison

theorem physical_capture (xs ys : List Nat) (v : Nat) (w : Nat → Word) (fit : v≤2147483648) :
    fromKeys xs ys (top xs v w) (top ys v w) =
      capture xs ys w (serial v (fun _ => true) w xs) (serial v (fun _ => true) w ys) := by
  have one (ids : List Nat) : unpack (top ids v w) = serial v (fun _ => true) w ids := by
    simpa [lanes,StructuredBatch.Greedy.maximum,top] using
      packed fit (fun _ => true) w ids [ids] (by simp)
  obtain ⟨validX,kx⟩ := reduction_key fit (fun _ => true) w xs
  obtain ⟨validY,ky⟩ := reduction_key fit (fun _ => true) w ys
  change _ = top xs v w at kx
  change _ = top ys v w at ky
  unfold fromKeys
  rw [one xs,one ys]
  cases x : serial v (fun _ => true) w xs <;> cases y : serial v (fun _ => true) w ys <;> try rfl
  rename_i i j
  rw [x] at validX kx
  rw [y] at validY ky
  have ord := StructuredBatch.Greedy.order 2147483648 (rank (w i)) i (rank (w j)) j validX.1 validY.1
  simp only [← kx,← ky,encode,capture,ord,(rank_order (w j) (w i) validY.2 validX.2).1,
    (rank_order (w i) (w j) validX.2 validY.2).2]

def observe (xs ys : List Nat) (s : Image) (l r : Bool) : Result :=
  let localId := fun (ids : List Nat) (i : Nat) => (ids[i]?.map Result.token).getD .invalidScore
  match l,r,s with
  | false,false,_ => .empty
  | true,false,.left i | true,false,.both i _ _ => localId xs i
  | false,true,.right j | false,true,.both _ j _ => localId ys j
  | true,true,.both i j wins => if wins then localId xs i else localId ys j
  | _,_,_ => .invalidScore

def MemberResult (xs : List Nat) (r : Result) :=
  r = .invalidScore ∨ ∃ t ∈ xs, r = .token t

private theorem classified (v : Nat) (w : Nat → Word) (xs : List Nat) (bounded : ∀ t ∈ xs, t<v) :
    match serial v (fun _ => true) w xs with
    | .empty => xs=[]
    | .invalidScore => True
    | .token i => i ∈ xs := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    specialize ih (fun t ht => bounded t (List.mem_cons_of_mem x ht))
    have bx := bounded x List.mem_cons_self
    change (match choose w (leaf v (fun _ => true) w x) (serial v (fun _ => true) w xs) with
      | .empty => x::xs=[] | .invalidScore => True | .token i => i ∈ x::xs)
    by_cases good : magnitude (w x) ≤ 2139095040 <;>
      cases h : serial v (fun _ => true) w xs <;>
      simp [leaf,bx,good,choose,h] at ih ⊢
    split <;> grind

theorem group_result (v : Nat) (w : Nat → Word) (xs : List Nat) (live : xs ≠ [])
    (bounded : ∀ t ∈ xs, t<v) : MemberResult xs (serial v (fun _ => true) w xs) := by
  have h := classified v w xs bounded
  cases e : serial v (fun _ => true) w xs <;> simp_all [MemberResult]

private theorem capture_correct (xs ys : List Nat) (w : Nat → Word) (a b : Result)
    (ha : MemberResult xs a) (hb : MemberResult ys b) (l r : Bool) :
    let s := capture xs ys w a b
    Fits xs.length ys.length s ∧ observe xs ys s l r =
      choose w (if l then a else .empty) (if r then b else .empty) := by
  rcases ha with rfl | ⟨i,hi,rfl⟩ <;> rcases hb with rfl | ⟨j,hj,rfl⟩ <;>
    cases l <;> cases r <;>
    simp [capture,Fits,observe,choose,List.idxOf_lt_length_of_mem, *]

/-- A single physical return word answers every fact valuation at this cut. -/
theorem word_result (v : Nat) (w : Nat → Word) (xs ys : List Nat)
    (width : v≤2147483648) (lx : xs≠[]) (ly : ys≠[])
    (bx : ∀ t ∈ xs, t<v) (by' : ∀ t ∈ ys, t<v) (l r : Bool) :
    let s := capture xs ys w (serial v (fun _ => true) w xs) (serial v (fun _ => true) w ys)
    pack xs.length ys.length s < states xs.length ys.length ∧
      (read xs.length ys.length (pack xs.length ys.length s)).map (fun z => observe xs ys z l r) =
      some (serial v (fun _ => true) w (keep l xs ++ keep r ys)) := by
  dsimp only
  obtain ⟨fits,eq⟩ := capture_correct xs ys w _ _ (group_result v w xs lx bx) (group_result v w ys ly by') l r
  obtain ⟨small,back⟩ := codec _ _ _ fits
  rw [back,Option.map_some,eq,serial_append width]
  cases l <;> cases r <;> simpa [keep,serial] using small

example : states 16 16 = 545 ∧ states 32767 32767 ≤ 2147483648 ∧
    2147483648 < states 32768 32768 := by decide

/-- Competing fixed-width format. Each zero digit denotes a poisoned
    group. The extra bit designates the joint winner only if both are clean. -/
def digits : Image → Nat × Nat × Nat
  | .poison => (0,0,0)
  | .left i => (i+1,0,0)
  | .right j => (0,j+1,0)
  | .both i j wins => (i+1,j+1,if wins then 1 else 0)

def fixedPack (u v : Nat) (s : Image) :=
  let (a,b,d) := digits s
  a+u*(b+v*d)

def fromDigits (n m a b d : Nat) : Option Image :=
  if a>n ∨ b>m ∨ d>1 ∨ (d=1 ∧ (a=0 ∨ b=0)) then none
  else match a,b with
  | 0,0 => some .poison
  | i+1,0 => some (.left i)
  | 0,j+1 => some (.right j)
  | i+1,j+1 => some (.both i j (decide (d=1)))

def fixedRead (n m u v word : Nat) :=
  fromDigits n m (word%u) ((word/u)%v) (word/u/v)

private theorem radix (digit stride rest : Nat) (bound : digit<stride) :
    (digit+stride*rest)%stride=digit ∧ (digit+stride*rest)/stride=rest := by
  rw [Nat.add_comm]
  simp [Nat.add_mod,Nat.mod_eq_of_lt bound,Nat.mul_add_div (by omega : 0<stride),Nat.div_eq_of_lt bound]

private theorem digitLimit {digit stride rest limit : Nat} (d : digit<stride) (r : rest<limit) :
    digit+stride*rest < stride*limit := by
  have h := Nat.mul_le_mul_left stride (Nat.succ_le_of_lt r)
  rw [Nat.mul_succ] at h
  omega

theorem fixed_codec (n m u v : Nat) (s : Image) (legal : Fits n m s) (left : n<u) (right : m<v) :
    fixedPack u v s < u*(v*2) ∧ fixedRead n m u v (fixedPack u v s) = some s := by
  obtain ⟨a,b,d,eq⟩ : ∃ a b d, digits s=(a,b,d) :=
    ⟨(digits s).1,(digits s).2.1,(digits s).2.2,rfl⟩
  have ok : a<u ∧ b<v ∧ d<2 ∧ fromDigits n m a b d=some s := by
    cases s with
    | poison => simp [digits] at eq; obtain ⟨rfl,rfl,rfl⟩ := eq; simp [fromDigits]; omega
    | left i => simp [digits] at eq; obtain ⟨rfl,rfl,rfl⟩ := eq
                simp [Fits] at legal; simp [fromDigits]; omega
    | right j => simp [digits] at eq; obtain ⟨rfl,rfl,rfl⟩ := eq
                 simp [Fits] at legal; simp [fromDigits]; omega
    | both i j wins =>
      obtain ⟨hi,hj⟩ := legal
      cases wins <;> simp [digits] at eq <;> obtain ⟨rfl,rfl,rfl⟩ := eq <;>
        simp [fromDigits,show i+1≤n by omega,show j+1≤m by omega] <;> omega
  obtain ⟨da,db,dd,back⟩ := ok
  obtain ⟨aMod,aDiv⟩ := radix a u (b+v*d) da
  obtain ⟨bMod,bDiv⟩ := radix b v d db
  simp [fixedPack,eq,fixedRead,aMod,aDiv,bMod,bDiv,back,digitLimit da (digitLimit db dd)]

example : 32*(32*2)=2048 ∧ states 16384 32768=1073790977 ∧
    32768*(65536*2)>2147483648 := by decide

def compiled (s : Snapshot P C) (tag : P → Nat → Bool) (v : Nat) (side : Bool) :=
  part (classAt s tag) side (List.range v)

/-- The same stored output serves a loaded client with arbitrary new guard
    bits. Its actual worker mask must come from the admitted terminal law. -/
theorem loaded_guard {h} (p : MaskedHead.Profile h) (producer client : MaskedHead.Row h)
    (legal : MaskedHead.legal p = true) (loaded : MaskedHead.Loaded p client)
    (same : SharedProjection.SameOperands p producer client) (width : p.rows≤2147483648)
    (s : Snapshot P C) (tag : P → Nat → Bool) (g : Bool → Bool) (post : P → Nat → D)
    (worker : ∀ t, t<p.rows → client.allowed t = (successor (guarded s tag g post) t).isSome)
    (nonempty : ∀ side, compiled s tag p.rows side ≠ []) :
    let xs := compiled s tag p.rows false
    let ys := compiled s tag p.rows true
    let w := MaskedHead.physicalWord p producer
    let z := fromKeys xs ys (top xs p.rows w) (top ys p.rows w)
    (read xs.length ys.length (pack xs.length ys.length z)).map (fun receipt =>
      observe xs ys receipt (g false) (g true)) =
      some (serial p.rows (MaskedHead.eligible p client) (MaskedHead.logicalWord p client) (List.range p.rows)) := by
  dsimp only
  let xs := compiled s tag p.rows false
  let ys := compiled s tag p.rows true
  let active := keep (g false) xs ++ keep (g true) ys
  have inRange (b : Bool) (t : Nat) (mem : t ∈ compiled s tag p.rows b) : t<p.rows :=
    List.mem_range.mp (List.mem_filter.mp mem).1
  have workerIds : ((List.range p.rows).filter (fun t => (classAt s tag t).any g)) =
      (List.range p.rows).filter (MaskedHead.eligible p client) := by
    apply List.filter_congr
    intro t ht
    have bound := List.mem_range.mp ht
    simp [MaskedHead.eligible,bound,worker t bound,syntax_mask]
  have partition : active.Perm client.candidates := by
    have cover := class_cover (classAt s tag) g (List.range p.rows)
    rw [workerIds] at cover
    exact cover.trans loaded.exactIds.symm
  let w := MaskedHead.physicalWord p producer
  rw [physical_capture _ _ _ _ width]
  have answer := (word_result p.rows w xs ys width (nonempty false) (nonempty true)
    (inRange false) (inRange true) (g false) (g true)).2
  apply answer.trans
  apply congrArg some
  rw [← packed width (fun _ => true) w active [active] (by simp),
    ← from_projection p client legal loaded width [active] (by simpa using partition)]
  apply congrArg unpack
  unfold lanes
  simp only [List.map_cons,List.map_nil,StructuredBatch.Greedy.maximum,Nat.max_zero]
  apply congrArg StructuredBatch.Greedy.maximum
  apply List.map_congr_left
  intro t ht
  have bound := List.mem_range.mp (List.mem_filter.mp (loaded.exactIds.mem_iff.mp (partition.mem_iff.mp ht))).1
  have equal := SharedProjection.original_score p producer client same t bound
  by_cases good : magnitude (MaskedHead.physicalWord p client t) ≤ 2139095040 <;>
    simp [key,leaf,encode,w,bound,equal,good]

#print axioms syntax_mask
#print axioms class_cover
#print axioms word_result
#print axioms fixed_codec
#print axioms loaded_guard

/-- Two lanes partition the original ID pass. Count logical weight
    coordinates of the loaded reduction, including the losing case in which
    a single guard becomes known before any score is demanded. -/
theorem projection_tradeoff {h} (p : MaskedHead.Profile h) (legal : MaskedHead.legal p = true)
    (xs ys : List Nat) :
    (MaskedHead.weightReads p.sparse (xs++ys)).length = (xs.length+ys.length)*h ∧
    (MaskedHead.weightReads p.sparse (xs++ys)).length -
      (MaskedHead.weightReads p.sparse xs).length = ys.length*h := by
  simp [MaskedHead.projection_work p legal,Nat.add_mul]

/-- When either group may still be enabled, any unread original score
    in the union can change the reference answer at the same cut. -/
theorem necessary_read (v : Nat) (xs ys : List Nat) (t : Nat) (existsId : t ∈ xs++ys) (within : t<v) :
    ∃ a b : Nat → Word, (∀ i, i≠t → a i=b i) ∧
      serial v (fun _ => true) a (xs++ys) ≠ serial v (fun _ => true) b (xs++ys) := by
  exact ⟨_,_,unread_eligible v (fun _ => true) (xs++ys) t existsId within rfl⟩

#print axioms projection_tradeoff
#print axioms necessary_read

/-- One explicitly charged 32-ID dictionary, seven common words, one
    retained word, and twelve further words for B's protected work. This
    fixture has a writable KV tail and fixed allocations for the two rows. -/
theorem parked_peer (frames : Nat → List UInt8) (initial : Nat) (size : (frames 0).length ≤ 12) :
    let svc := RankedHeadReceipt.gated frames 39 4 2 1 52 (fun _ => 12)
    (∃ t e, svc.grantAt StructuredStreamRenewal.ReservedExample.profile
        ActorServiceClock.unit initial 0 = some t ∧
      svc.frame StructuredStreamRenewal.ReservedExample.profile
        ActorServiceClock.unit 0 t = some e ∧ e.flushed ≤ initial+236) ∧
    52 < RankedHeadReceipt.highWater 39 4 2 2 12 := by
  dsimp only
  have progress := RankedHeadReceipt.protected_cuts frames initial 1 39 4 2 1 52 (fun _ => 12)
    (by
      intro k hk
      have first : k=0 := by omega
      simpa [first] using size)
    (by intro _ _; decide)
  exact ⟨by simpa using progress 0 (by decide),by decide⟩

#print axioms parked_peer
end Kontinuum.GuardedHeadCells
