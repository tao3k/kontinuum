-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.PlanStartup

/-- Each identity covers the dependencies read by its stage. A Nat stands
for a collision-free, version-qualified identity. An embedded weight value
is a dependency of the stage that specializes on it. -/
structure Keys where
  semantic : Nat  -- normalized model/tokenizer, state, numeric law, compiler lowering
  rules : Nat     -- candidate set, rules, registry, advertised capabilities
  target : Nat    -- target recipe ABI, layout, driver/build, regime, tuning policy
  deriving DecidableEq, Repr

structure Stages (L A T : Type) where
  graph : Nat → L
  admit : Nat → L → A
  lower : Nat → L → A → T

structure Product (L A T : Type) where
  graph : L
  admitted : A
  recipe : T
  deriving DecidableEq

def cold (s : Stages L A T) (k : Keys) : Product L A T :=
  let g := s.graph k.semantic
  let a := s.admit k.rules g
  ⟨g,a,s.lower k.target g a⟩

inductive Depth | logical | admitted | recipe deriving DecidableEq, Repr
structure Snapshot (L A T : Type) where
  keys : Keys
  data : Product L A T
  depth : Depth

/-- Producer evidence for the committed canonical data, under its original
keys. A logical-only image need carry no evidence for omitted higher levels. -/
def Sound (s : Stages L A T) (v : Snapshot L A T) : Prop :=
  v.data.graph = s.graph v.keys.semantic ∧
  (v.depth ≠ .logical → v.data.admitted = s.admit v.keys.rules v.data.graph) ∧
  (v.depth = .recipe → v.data.recipe = s.lower v.keys.target v.data.graph v.data.admitted)

inductive Work | rebuild | admitAndLower | lowerOnly | bindOnly deriving DecidableEq, Repr

def work (live saved : Keys) (depth : Depth) : Work :=
  if live.semantic ≠ saved.semantic then .rebuild
  else if live.rules ≠ saved.rules ∨ depth = .logical then .admitAndLower
  else if live.target ≠ saved.target ∨ depth ≠ .recipe then .lowerOnly
  else .bindOnly

/-- Called only after integrity and provenance checks. No hit branch calls
the compiler stage whose output it consumes. -/
def restore (s : Stages L A T) (live : Keys) (v : Snapshot L A T) : Product L A T :=
  match work live v.keys v.depth with
  | .rebuild => cold s live
  | .admitAndLower =>
    let a := s.admit live.rules v.data.graph
    ⟨v.data.graph,a,s.lower live.target v.data.graph a⟩
  | .lowerOnly => ⟨v.data.graph,v.data.admitted,s.lower live.target v.data.graph v.data.admitted⟩
  | .bindOnly => v.data

theorem restore_eq_cold (s : Stages L A T) (live : Keys) (v : Snapshot L A T)
    (valid : Sound s v) : restore s live v = cold s live := by
  rcases v with ⟨saved,⟨g,a,t⟩,d⟩
  cases d <;> by_cases hg : live.semantic = saved.semantic <;>
    by_cases hr : live.rules = saved.rules <;> by_cases ht : live.target = saved.target <;>
    simp_all [restore,work,cold,Sound]

/-- A wrapper represents verified provenance binding the decoded payload to
the trusted producer output. An unverified/partial write is a cache miss.
Both carriers hand exactly the same kind of object to this boundary. -/
def start (s : Stages L A T) (k : Keys) (decoded : Option (Subtype (Sound s))) : Product L A T :=
  match decoded with
  | none => cold s k
  | some v => restore s k v.val

theorem start_eq_cold (s : Stages L A T) (k : Keys) (image : Option (Subtype (Sound s))) :
    start s k image = cold s k := by
  cases image with
  | none => rfl
  | some v => exact restore_eq_cold s k v.val v.property

theorem carrier_neutral (s : Stages L A T) (k : Keys) (native graphAr : Option (Subtype (Sound s))) :
    start s k native = start s k graphAr := by
  rw [start_eq_cold,start_eq_cold]

/-- An executable-only handoff need not expose the producer's admission
rows. It can skip all stages on a qualified exact hit. When the target
changes, recompute admission if only the logical graph is reusable. -/
def recipeHandoff (s : Stages L A T) (live saved : Keys) (graph : L) (recipe : T) : T :=
  if live = saved then recipe
  else if live.semantic = saved.semantic then s.lower live.target graph (s.admit live.rules graph)
  else (cold s live).recipe

theorem recipe_only_exact (s : Stages L A T) (live saved : Keys) (g : L) (t : T)
    (logicalOK : g = s.graph saved.semantic) (qualified : t = (cold s saved).recipe) :
    recipeHandoff s live saved g t = (cold s live).recipe := by
  by_cases same : live = saved
  · simp [recipeHandoff,same,qualified]
  · by_cases sem : live.semantic = saved.semantic <;> simp [recipeHandoff,same,sem,logicalOK,cold]

/-- Process incarnation and device incarnation jointly scope local objects.
Resource families include model view, arena, batch, device context/queue,
prepared entry points and submit/retire/commit ownership. -/
inductive Resource | weights | arena | batch | context | entries | owners
  deriving DecidableEq, Repr
structure Domain where
  process : Nat
  device : Nat
  deriving DecidableEq
structure Local where
  domain : Domain
  forRecipe : Nat
  deriving DecidableEq

def Ready (handles : Resource → Local) (here : Domain) (recipe : Nat) :=
  ∀ r, handles r = ⟨here,recipe⟩

theorem foreign_handle_blocks (h : Resource → Local) (here : Domain) (id : Nat)
    (r : Resource) (wrong : (h r).domain ≠ here) : ¬ Ready h here id := by
  intro ok; exact wrong (congrArg Local.domain (ok r))

theorem wrong_recipe_blocks (h : Resource → Local) (here : Domain) (id : Nat)
    (r : Resource) (wrong : (h r).forRecipe ≠ id) : ¬ Ready h here id := by
  intro ok; exact wrong (congrArg Local.forRecipe (ok r))

theorem local_bind_suffices (here : Domain) (id : Nat) :
    Ready (fun _ => ⟨here,id⟩) here id := fun _ => rfl

/-- Common costs (fresh local binding, independent model identity checks)
are included on both sides. A miss pays lookup/rejection then recompiles. -/
structure CachePrice where
  exportOnce : Nat
  read : Nat
  validate : Nat
def hit (p : CachePrice) := p.read+p.validate
def coldTotal (n common compile : Nat) := n*(common+compile)
def cachedTotal (n common : Nat) (p : CachePrice) := p.exportOnce+n*(common+hit p)

theorem crossover (common compile n : Nat) (p : CachePrice) (less : hit p < compile) :
    cachedTotal n common p < coldTotal n common compile ↔
      p.exportOnce/(compile-hit p) + 1 ≤ n := by
  have eq : compile = hit p + (compile-hit p) := by omega
  have h : p.exportOnce / (compile-hit p) < n ↔ p.exportOnce < n*(compile-hit p) :=
    Nat.div_lt_iff_lt_mul (by omega)
  unfold cachedTotal coldTotal
  have total : n*(common+compile) = n*(common+hit p) + n*(compile-hit p) := by
    rw [← Nat.mul_add]; congr 1; omega
  rw [total]
  omega

theorem native_dominates (common n : Nat) (native gar : CachePrice)
    (e : native.exportOnce ≤ gar.exportOnce) (c : hit native ≤ hit gar) :
    cachedTotal n common native ≤ cachedTotal n common gar := by
  exact Nat.add_le_add e (Nat.mul_le_mul_left n (Nat.add_le_add_left c common))

theorem versus_native (common n : Nat) (native gar : CachePrice)
    (higherExport : native.exportOnce ≤ gar.exportOnce) (lowerHit : hit gar < hit native) :
    cachedTotal n common gar < cachedTotal n common native ↔
      (gar.exportOnce-native.exportOnce)/(hit native-hit gar)+1 ≤ n := by
  have convert := crossover common (hit native) n
    (CachePrice.mk (gar.exportOnce-native.exportOnce) gar.read gar.validate) lowerHit
  simp only [cachedTotal,coldTotal,hit] at convert ⊢
  omega

theorem no_payback (common compile n : Nat) (p : CachePrice) (h : compile ≤ hit p) :
    coldTotal n common compile ≤ cachedTotal n common p := by
  have low := Nat.mul_le_mul_left n (Nat.add_le_add_left h common)
  unfold coldTotal cachedTotal; omega

theorem with_misses (compile h m reject : Nat) (p : CachePrice) (good : hit p ≤ compile) :
    p.exportOnce + h*hit p + m*(reject+compile) < (h+m)*compile ↔
    p.exportOnce + m*reject < h*(compile-hit p) := by
  have eq : h*compile = h*hit p+h*(compile-hit p) := by
    rw [← Nat.mul_add]; congr 1; omega
  rw [Nat.add_mul,Nat.mul_add,eq]; omega

end Kontinuum.PlanStartup
