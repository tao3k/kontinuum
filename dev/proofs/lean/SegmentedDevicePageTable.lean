-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SharedPrefixLifetime

namespace Kontinuum.SegmentedDevicePageTable
open ShardTicketPublication (Page)
open SharedPrefixLifetime (Key NativeCommand)

/-- Host identity of the pinned GPU row record. Row ordinal is command-local. -/
structure RowId where
  branch : Nat
  incarnation : Nat
  version : Nat
  deriving DecidableEq

structure Row where
  root : Key
  visible : Nat  -- visible blocks; the original row cursor further bounds token access
  tailPages : List Page
  patch : Option (Nat × Page)

def Row.Valid (v : Row) (base : List Page) : Prop :=
  v.visible ≤ base.length + v.tailPages.length ∧ ∀ j p, v.patch = some (j,p) → j < base.length

/-- Dense oracle builds a row in the logical order of the current Metal ABI. -/
def dense (base : List Page) (v : Row) : List Page :=
  let prefixPages := match v.patch with | none => base | some (j,p) => base.set j p
  (prefixPages ++ v.tailPages).take v.visible

/-- Device address translation shared by KV scatter and each attention path. -/
def resolve (base : List Page) (v : Row) (i : Nat) : Option Page :=
  if i ≥ v.visible then none
  else if i < base.length then SharedPrefixLifetime.lookup base v.patch i
  else v.tailPages[i-base.length]?

theorem dense_equivalence (base : List Page) (v : Row) (i : Nat) (valid : v.Valid base) :
    resolve base v i = (dense base v)[i]? := by
  by_cases visible : i < v.visible
  · by_cases inside : i < base.length
    · cases h : v.patch with
      | none => simp [resolve,dense,visible,inside,h,SharedPrefixLifetime.lookup,List.getElem?_append]
      | some pair =>
        obtain ⟨j,p⟩ := pair
        have same := (SharedPrefixLifetime.fork_and_detach base i j p (valid.2 _ _ h)).2
        simpa [resolve,dense,visible,inside,h,List.getElem?_append] using same
    · cases h : v.patch <;> simp [resolve,dense,visible,Nat.not_le_of_lt visible,inside,h,List.getElem?_append]
  · simp [resolve,dense,visible,Nat.le_of_not_gt visible,List.getElem?_take]

structure Catalog where
  base : Key → Option (List Page)
  row : RowId → Option Row

structure Command where
  ticket : NativeCommand
  root : Key
  order : List RowId

def address (s : Catalog) (c : Command) (ordinal i : Nat) : Option Page := do
  let base ← s.base c.root
  let id ← c.order[ordinal]?
  let v ← s.row id
  if v.root = c.root then resolve base v i else none

/-- A stable ordered batch can also freeze the row handle vector. The command
    header stores at most one changed ordinal. Shadow an old handle before
    dereferencing it. A reordered batch needs a newly qualified binding. -/
structure OrderView where
  template : List RowId
  replacement : Option (Nat × RowId)

def OrderView.expand (o : OrderView) : List RowId :=
  match o.replacement with
  | none => o.template
  | some (j,id) => o.template.set j id

def OrderView.atOrdinal (o : OrderView) (i : Nat) : Option RowId :=
  match o.replacement with
  | some (j,id) => if i = j ∧ i < o.template.length then some id else o.template[i]?
  | none => o.template[i]?

theorem compact_order_exact (o : OrderView) (i : Nat) : o.atOrdinal i = o.expand[i]? := by
  rcases o with ⟨xs,patch⟩
  cases patch with
  | none => rfl
  | some e =>
    obtain ⟨j,id⟩ := e
    by_cases same : i = j <;> by_cases live : i < xs.length <;>
      simp_all [OrderView.atOrdinal,OrderView.expand] <;> grind

theorem compact_command (s : Catalog) (c : Command) (o : OrderView) (i block : Nat)
    (certifiedOrder : c.order = o.expand) :
    (do let base ← s.base c.root
        let id ← o.atOrdinal i
        let v ← s.row id
        if v.root = c.root then resolve base v block else none) = address s c i block := by
  simp only [address,certifiedOrder,compact_order_exact]

/-- A point update to the branch owner's binding induces a single packed
    ordinal edit when this order generation contains each incarnation once.
    The owner can retain the inverse ordinal from the initial packing. -/
theorem branch_edit_is_one_ordinal (order : List (Nat × Nat)) (unique : order.Nodup)
    (active : (Nat × Nat) → RowId) (branch : Nat × Nat) (j i : Nat)
    (located : order[j]? = some branch) (fresh : RowId) :
    (OrderView.mk (order.map active) (some (j,fresh))).atOrdinal i =
      (order.map (fun b => if b = branch then fresh else active b))[i]? := by
  obtain ⟨inside,identity⟩ := List.getElem?_eq_some_iff.mp located
  by_cases here : i = j
  · subst i
    simp [OrderView.atOrdinal,inside,identity]
  · cases atRow : order[i]? with
    | none => simp [OrderView.atOrdinal,here,atRow]
    | some b =>
      have distinct : b ≠ branch := by
        rintro rfl
        exact here ((unique.eq_of_getElem?_eq inside (located.trans atRow.symm)).symm)
      simp [OrderView.atOrdinal,here,atRow,distinct]

theorem packed_address (s : Catalog) (c : Command) (ordinal i : Nat) (id : RowId)
    (v : Row) (base : List Page) (binding : c.order[ordinal]? = some id)
    (record : s.row id = some v) (same : v.root = c.root) (backing : s.base c.root = some base)
    (valid : v.Valid base) : address s c ordinal i = (dense base v)[i]? := by
  simp [address,binding,record,same,backing,dense_equivalence base v i valid]

def Sealed (s : Catalog) (c : Command) : Prop :=
  ∃ base, s.base c.root = some base ∧
    ∀ id ∈ c.order, ∃ v, s.row id = some v ∧ v.root = c.root ∧ v.Valid base

def insert (s : Catalog) (id : RowId) (v : Row) : Catalog :=
  {s with row := fun k => if k = id then some v else s.row k}

/-- Extending the store cannot redirect any ordinal of an already sealed
    command, even if a future batch packs rows in a different order. -/
theorem frozen_command (s : Catalog) (c : Command) (held : Sealed s c)
    (fresh : RowId) (vacant : s.row fresh = none) (v : Row) (ordinal i : Nat) :
    address (insert s fresh v) c ordinal i = address s c ordinal i := by
  obtain ⟨base,back,rows⟩ := held
  cases atRow : c.order[ordinal]? with
  | none => simp [address,insert,back,atRow]
  | some k =>
    obtain ⟨before,found,_,_⟩ := rows k (List.mem_of_getElem? atRow)
    have ne : k ≠ fresh := by rintro rfl; simp [found] at vacant
    simp [address,insert,back,atRow,ne,found]

inductive SourceAccess where
  | readOnly | writing | completedVisible | failed
  deriving DecidableEq

def mayCopy : SourceAccess → Bool
  | .readOnly | .completedVisible => true
  | _ => false

/-- One sparse exception in the sealed prefix; arbitrary existing tail slots
    can be remapped. A second distinct prefix exception requires a new backing
    or a qualified dense fallback. Never discard a previous exception. -/
def detach (base : List Page) (v : Row) (j : Nat) (dst : Page) : Option Row :=
  if j ≥ v.visible then none
  else if j < base.length then
    if v.patch.all (fun e => e.1 == j) then some {v with patch := some (j,dst)} else none
  else if j-base.length < v.tailPages.length then
    some {v with tailPages := v.tailPages.set (j-base.length) dst}
  else none

theorem detach_lookup (base : List Page) (v out : Row) (j i : Nat) (p : Page)
    (done : detach base v j p = some out) :
    resolve base out i = (if i = j then some p else resolve base v i) := by
  unfold detach at done
  split at done
  · contradiction
  next visible =>
    split at done
    next inside =>
      split at done
      next allowed =>
        injection done with eq
        subst out
        cases h : v.patch with
        | none => by_cases same : i = j <;> simp_all [resolve,SharedPrefixLifetime.lookup]
        | some patch =>
          obtain ⟨k,q⟩ := patch
          simp [h] at allowed
          subst k
          by_cases same : i = j <;> simp_all [resolve,SharedPrefixLifetime.lookup]
      next => contradiction
    next outside =>
      split at done
      next fits =>
        injection done with eq
        subst out
        by_cases same : i = j
        · subst i; simp [resolve,visible,outside,fits]
        · by_cases inPrefix : i < base.length
          · simp [resolve,same,inPrefix]
          · have ne : j-base.length ≠ i-base.length := by omega
            simp [resolve,same,inPrefix,ne]
      next => contradiction

theorem detach_valid (base : List Page) (v out : Row) (j : Nat) (p : Page)
    (valid : v.Valid base) (done : detach base v j p = some out) : out.Valid base := by
  unfold detach at done
  split at done
  · contradiction
  · split at done
    next inside =>
      split at done
      · injection done with eq
        subst out
        exact ⟨valid.1, by intro k q e; cases e; exact inside⟩
      · contradiction
    next =>
      split at done
      · injection done with eq
        subst out
        exact ⟨by simpa using valid.1,valid.2⟩
      · contradiction

/-- Pointer publication follows acquisition of content and exclusive fresh
    storage. occupied lists physical slab IDs held by the arena including
    branch, continuation and command pins. Failed checks leave the caller's
    old branch binding and the command slots intact. -/
def cow (s : Catalog) (current expected next : RowId) (j : Nat) (dst : Page)
    (occupied : List Nat) (access : SourceAccess) (copyVisible : Bool) : Option Catalog :=
  if !(mayCopy access && copyVisible) then none else
  match s.row current with
  | none => none
  | some old => match s.base old.root with
    | none => none
    | some base => match resolve base old j with
      | none => none
      | some src =>
        if current ≠ expected ∨ next.branch ≠ current.branch ∨ next.incarnation ≠ current.incarnation ∨
            next.version ≤ current.version ∨ (s.row next).isSome ∨ dst.1 = src.1 ∨ dst.1 ∈ occupied then none
        else (detach base old j dst).map (insert s next)

theorem cow_snapshots (s newer : Catalog) (c : Command) (sealedCmd : Sealed s c)
    (current expected next : RowId) (j i ordinal : Nat) (dst : Page) (pins : List Nat) (access : SourceAccess) (copyVisible : Bool)
    (published : cow s current expected next j dst pins access copyVisible = some newer) :
    address newer c ordinal i = address s c ordinal i ∧
    ∃ base v updated, s.row current = some v ∧ newer.row next = some updated ∧
      s.base v.root = some base ∧ mayCopy access = true ∧
      resolve base updated i = (if i = j then some dst else resolve base v i) := by
  have ready : mayCopy access = true := by
    cases e : mayCopy access <;> simp_all [cow]
  have copied : copyVisible = true := by cases e : copyVisible <;> simp_all [cow]
  cases row : s.row current with
  | none => simp [cow,ready,copied,row] at published
  | some v =>
    cases root : s.base v.root with
    | none => simp [cow,ready,copied,row,root] at published
    | some base =>
      cases old : resolve base v j with
      | none => simp [cow,ready,copied,row,root,old] at published
      | some src =>
        simp [cow,ready,copied,row,root,old] at published
        obtain ⟨⟨_,_,_,_,free,_,_⟩,updated,edit,equal⟩ := published
        subst newer
        exact ⟨frozen_command s c sealedCmd next free updated ordinal i,
          base,v,updated,rfl,by simp [insert],root,ready,detach_lookup _ _ _ _ _ _ edit⟩

theorem unfinished_writer (s : Catalog) (a b c : RowId) (j : Nat) (dst : Page) (pins : List Nat) (copied : Bool) (access : SourceAccess) :
    cow s a b c j dst pins .writing copied = none ∧ cow s a b c j dst pins .failed copied = none ∧
    cow s a b c j dst pins access false = none := by
  simp [cow,mayCopy]

/-- The original command is consumed at most once on its FIFO retirement.
    The visible outcome projection cannot mutate any other occupied slot. -/
def retire (resident : Option Command) (reported : NativeCommand) (fifoHead terminal : Bool) : Option Command :=
  match resident with
  | some c => if reported = c.ticket && fifoHead && terminal then none else some c
  | none => none

theorem old_fence_keeps_new (old current : Command) (different : old.ticket ≠ current.ticket) (head done : Bool) :
    retire (some current) old.ticket head done = some current ∧
    retire (some current) current.ticket true true = none ∧
    retire (retire (some current) current.ticket true true) current.ticket true true = none := by
  simp [retire,different]

/-- Counts in 32-bit GPU ABI words. The host authenticates generations on
    pin; device offsets stay unique for all overlapping command leases. -/
structure Writes where
  baseIds : Nat
  tailIds : Nat
  rowRecords : Nat
  exceptionWords : Nat
  rowHandles : Nat
  groupHeader : Nat
  deriving DecidableEq

def Writes.bytes (w : Writes) := 4*(w.baseIds+w.tailIds+w.rowRecords+w.exceptionWords+w.rowHandles+w.groupHeader)

def segmented (materializedSizes tailWrites : List Nat) (newRows newExceptions : Nat) (groups : List Nat) : Writes :=
  ⟨materializedSizes.sum,tailWrites.sum,3*newRows,2*newExceptions,groups.sum,2*groups.length⟩

/-- Retained immutable backings, qualified by the same key as the descriptor pin.
    Each miss allocates a separate backing. This interval ends at eviction. -/
def fill (k : Key) (size : Nat) (resident : List Key) : List Key × Nat :=
  if k ∈ resident then (resident,0) else (k :: resident,size)

def baseWrites (k : Key) (size : Nat) (resident : List Key) : Nat → Nat
  | 0 => 0
  | n+1 => let (after,words) := fill k size resident
           words + baseWrites k size after n

theorem warm_commands (k : Key) (size n : Nat) (ks : List Key) (hit : k ∈ ks) :
    baseWrites k size ks n = 0 := by
  induction n with
  | zero => rfl
  | succ n ih => simp [baseWrites,fill,hit,ih]

theorem cold_commands (k : Key) (size n : Nat) (ks : List Key) (miss : k ∉ ks) :
    baseWrites k size ks (n+1) = size := by
  simp [baseWrites,fill,miss,warm_commands]

theorem eight_commands (k : Key) :
    4*(8*64*256) = 524288 ∧ 4*(8*64*257) = 526336 ∧
    4*(2*64*257+1) = 131588 ∧
    (4*(baseWrites k 256 [] 8+65+3*65+64+5*8)) = 2480 ∧
    (segmented [baseWrites k 256 [] 8] (List.replicate 65 1) 65 0 (List.replicate 8 64)).bytes = 4176 := by
  rw [cold_commands k 256 7 [] (by simp)]
  decide

end Kontinuum.SegmentedDevicePageTable
