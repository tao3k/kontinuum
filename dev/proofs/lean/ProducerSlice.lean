-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import GreedyScoreReturn
import StructuredStreamRenewal

namespace Kontinuum.ProducerSlice
open MaskedHead

/-- The rule table belongs to one normalized graph and its exact loaded
    numerical and weight binding. A rule computes only the SSA result.
    Entries offered for eliminating a producer must also be effect-free. -/
abbrev Rules (V : Type) := Node → Option (List V → V)
abbrev Env (V : Type) := Nat → V

/-- Both branch evaluators implement the registered pure rules, even if
    their other nodes read private state or have different outcomes. -/
structure Branch (V : Type) (rules : Rules V) where
  input : Env V
  compute : Node → Env V → V
  pureLaw : ∀ n op ports env, rules n = some op → n.reads = some ports →
    compute n env = op (ports.map env)

def write (env : Env V) (id : Nat) (v : V) : Env V :=
  fun port => if port = id then v else env port

def runNodes (step : Node → Env V → V) (env : Env V) (nodes : List Node) :=
  nodes.foldl (fun e n => write e n.id (step n e)) env

/-- Agree only on declared, frozen graph inputs. Unknown, effectful and
    incomplete nodes stop the propagation at their own output. -/
def transfer (rules : Rules V) (known : Env Bool) (n : Node) : Env Bool :=
  write known n.id ((rules n).isSome && (n.reads.map (fun ports => ports.all known)).getD false)

def check (g : UseGraph) (rules : Rules V) (matched : Env Bool) (port : Nat) :=
  (g.before.foldl (transfer rules) (fun i => g.inputs.contains i && matched i)) port

private theorem transfer_sound (rules : Rules V) (a b : Branch V rules)
    (nodes : List Node) (ea eb : Env V) (known : Env Bool)
    (agree : ∀ i, known i = true → ea i = eb i) :
    ∀ i, (nodes.foldl (transfer rules) known) i = true →
      runNodes a.compute ea nodes i = runNodes b.compute eb nodes i := by
  induction nodes generalizing ea eb known with
  | nil => exact agree
  | cons n ns ih =>
    apply ih
    intro i ok
    by_cases eq : i = n.id
    · subst i
      cases hr : rules n with
      | none => simp [transfer,write,hr] at ok
      | some op =>
        cases hp : n.reads with
        | none => simp [transfer,write,hr,hp] at ok
        | some ports =>
          have allPorts : ports.all known = true := by simpa [transfer,write,hr,hp] using ok
          have args : ports.map ea = ports.map eb :=
            List.map_congr_left fun j mem => agree j (List.all_eq_true.mp allPorts j mem)
          simp [write,a.pureLaw n op ports ea hr hp,b.pureLaw n op ports eb hr hp,args]
    · have earlier := agree i (by simpa [transfer,write,eq] using ok)
      simpa [write,eq] using earlier

/-- A revision names an immutable value at this input port within this
    load and protection domain. Missing receipts never match, including
    when both are missing. The loader/actor owns the lifetime premise. -/
def matched [DecidableEq K] (left right : Env (Option K)) (port : Nat) :=
  (left port).isSome && decide (left port = right port)

def Bound (env : Env V) (revisions : Env (Option K)) (resolve : Nat → K → Option V) :=
  ∀ port k, revisions port = some k → resolve port k = some (env port)

private theorem receipts_agree [DecidableEq K] (g : UseGraph) (ea eb : Env V)
    (left right : Env (Option K)) (resolve : Nat → K → Option V)
    (la : Bound ea left resolve) (lb : Bound eb right resolve) :
    ∀ i, (g.inputs.contains i && matched left right i) = true → ea i = eb i := by
  intro i valid
  have m := (Bool.and_eq_true_iff.mp valid).2
  cases h : left i with
  | none => simp [matched,h] at m
  | some k =>
    have r : right i = some k := by simpa [matched,h,eq_comm] using m
    exact Option.some.inj ((la i k h).symm.trans (lb i k r))

theorem checked_value [DecidableEq K] (g : UseGraph) (rules : Rules V) (a b : Branch V rules)
    (left right : Env (Option K)) (resolve : Nat → K → Option V)
    (la : Bound a.input left resolve) (lb : Bound b.input right resolve)
    (port : Nat) (ok : check g rules (matched left right) port = true) :
    runNodes a.compute a.input g.before port = runNodes b.compute b.input g.before port := by
  exact transfer_sound rules a b g.before _ _ _ (receipts_agree g _ _ left right resolve la lb) port ok

/-- State visible to a later SSA value must also be an explicit operand.
    The frame tracks this branch's writes and other observable effects. -/
structure Effects (V S : Type) (rules : Rules V) where
  update : Node → Env V → S → S
  pureFrame : ∀ n, (rules n).isSome = true → ∀ env state, update n env state = state

def independent (b : Branch V rules) (effects : Effects V S rules)
    (env : Env V) (state : S) : List Node → Env V × S
  | [] => (env,state)
  | n :: ns => independent b effects (write env n.id (b.compute n env)) (effects.update n env state) ns

def borrowNode (selected knownAfter : Env Bool) (n : Node) := selected n.id && knownAfter n.id

/-- The selected pure nodes can borrow the representative's actual value.
    Every other client node performs its own computation and frame update. -/
def shared (a b : Branch V rules) (effects : Effects V S rules) (selectNode : Nat → Bool)
    (known : Env Bool) (ea eb : Env V) (state : S) : List Node → Env V × S
  | [] => (eb,state)
  | n :: ns =>
    let k := transfer rules known n
    let av := a.compute n ea
    let borrow := borrowNode selectNode k n
    shared a b effects selectNode k (write ea n.id av)
      (write eb n.id (if borrow then av else b.compute n eb))
      (if borrow then state else effects.update n eb state) ns

private theorem preserve (a b : Branch V rules) (effects : Effects V S rules)
    (selectNode : Nat → Bool) (ns : List Node) (known : Env Bool) (ea eb : Env V) (state : S)
    (agree : ∀ i, known i = true → ea i = eb i) :
    shared a b effects selectNode known ea eb state ns = independent b effects eb state ns := by
  induction ns generalizing ea eb known state with
  | nil => rfl
  | cons n rest ih =>
    have step := transfer_sound rules a b [n] ea eb known agree
    simp only [List.foldl_cons,List.foldl_nil,runNodes] at step
    by_cases yes : (selectNode n.id && transfer rules known n n.id) = true
    · simp only [shared,independent,borrowNode,yes,ite_true]
      have stable := (Bool.and_eq_true_iff.mp yes).2
      have value := step n.id stable
      simp [write] at value
      have pureOp : (rules n).isSome = true := (Bool.and_eq_true_iff.mp (by
        simpa [transfer,write] using stable)).1
      simpa only [value,effects.pureFrame n pureOp eb state] using ih _ _ _ state step
    · have off : (selectNode n.id && transfer rules known n n.id) = false := by simpa using yes
      simp only [shared,independent,borrowNode,off,Bool.false_eq_true,ite_false]
      exact ih _ _ _ _ step

theorem shared_prefix [DecidableEq K] (g : UseGraph) (a b : Branch V rules)
    (left right : Env (Option K)) (resolve : Nat → K → Option V)
    (la : Bound a.input left resolve) (lb : Bound b.input right resolve)
    (effects : Effects V S rules) (selectNode : Nat → Bool) (state : S) :
    shared a b effects selectNode (fun i => g.inputs.contains i && matched left right i)
      a.input b.input state g.before = independent b effects b.input state g.before :=
  preserve a b effects selectNode _ _ _ _ state (receipts_agree g _ _ left right resolve la lb)

open GreedyScoreReturn GreedyScoreReturn.SharedProjection

/-- Compose the dataflow check directly with the original signed per-row
    result, for any loaded profile and any bound weight values. The branch
    adapter connects its reference SSA output to the row's actual operand. -/
theorem shared_row [DecidableEq K] (p : Profile h) (rules : Rules V) (a b : Branch V rules)
    (left right : Env (Option K)) (resolve : Nat → K → Option V)
    (la : Bound a.input left resolve) (lb : Bound b.input right resolve)
    (ok : check p.graph rules (matched left right) (operand p) = true)
    (tensor : V → Fin h → MaskedHead.Word) (producer client : Row h)
    (pa : producer.input (operand p) = tensor (runNodes a.compute a.input p.graph.before (operand p)))
    (pb : client.input (operand p) = tensor (runNodes b.compute b.input p.graph.before (operand p)))
    (binding : producer.binding = client.binding) (math : producer.math = client.math)
    (weights : ∀ x, x < p.rows*h → producer.physical x = client.physical x)
    (legal : MaskedHead.legal p = true) (loaded : Loaded p client) (fits : p.rows ≤ 2^31)
    (ids : List Nat) (demand : ∀ t ∈ client.candidates, t ∈ ids)
    (groups : List (List Nat)) (partition : groups.flatten.Perm client.candidates) :
    readRow (materialize ids (physicalWord p producer)) p.rows groups =
      some (wire (serial p.rows (eligible p client) (logicalWord p client) (List.range p.rows))) := by
  have hidden := checked_value p.graph rules a b left right resolve la lb _ ok
  exact row_refines p producer client legal loaded
    ⟨binding,math,pa.trans ((congrArg tensor hidden).trans pb.symm),weights⟩ fits ids demand groups partition

#print axioms shared_row
#print axioms shared_prefix

namespace Budget
open ActorServiceClock LineageAttention.Admission

/-- Each instruction is scoped to the concrete single-command lowering.
    The head tariff covers the residual work after these occurrences. -/
inductive Role | representative | client | borrow | solo deriving DecidableEq
structure Job where
  port : Nat
  role : Role
  deriving DecidableEq

def pairJobs (rules : Rules V) (selected known : Env Bool) : List Node → List Job
  | [] => []
  | n :: ns =>
    let k := transfer rules known n
    ⟨n.id,.representative⟩ :: ⟨n.id,if borrowNode selected k n then .borrow else .client⟩ ::
      pairJobs rules selected k ns

def soloJobs (ns : List Node) : List Job := ns.map fun n => ⟨n.id,.solo⟩

/-- Consume the issued tape in order. Client work and its frame update
    run only on a client instruction. The borrow uses the value produced
    by the immediately preceding representative instruction. -/
def executePair (a b : Branch V rules) (effects : Effects V S rules)
    (ea eb : Env V) (state : S) : List Node → List Job → Option (Env V × S)
  | [], [] => some (eb,state)
  | n :: ns, leadJob :: peerJob :: rest =>
    if leadJob ≠ ⟨n.id,.representative⟩ ∨ peerJob.port ≠ n.id then none else
    let av := a.compute n ea
    let nextA := write ea n.id av
    match peerJob.role with
    | .borrow => executePair a b effects nextA (write eb n.id av) state ns rest
    | .client => executePair a b effects nextA (write eb n.id (b.compute n eb)) (effects.update n eb state) ns rest
    | _ => none
  | _, _ => none

theorem issued_pair (a b : Branch V rules) (effects : Effects V S rules) (selected : Env Bool)
    (ns : List Node) (known : Env Bool) (ea eb : Env V) (state : S) :
    executePair a b effects ea eb state ns (pairJobs rules selected known ns) =
      some (shared a b effects selected known ea eb state ns) := by
  induction ns generalizing known ea eb state with
  | nil => rfl
  | cons n ns ih =>
    cases h : borrowNode selected (transfer rules known n) n <;>
      simp [pairJobs,executePair,shared,h,ih]

structure Price where
  pack : Nat
  gpu : Nat
  deriving DecidableEq
def plus (a b : Price) : Price := ⟨a.pack+b.pack,a.gpu+b.gpu⟩
def Within (a b : Price) := a.pack ≤ b.pack ∧ a.gpu ≤ b.gpu

/-- No implicit zero price. The empty tape denotes a held, complete cut
    when all remaining private effects are covered by the head. -/
def quote (lookup : Job → Option Price) : List Job → Option Price
  | [] => some ⟨0,0⟩
  | j :: js => do return plus (← lookup j) (← quote lookup js)

def spent (actual : Job → Price) : List Job → Price
  | [] => ⟨0,0⟩
  | j :: js => plus (actual j) (spent actual js)

theorem quoted_work (lookup : Job → Option Price) (actual : Job → Price)
    (qualified : ∀ j p, lookup j = some p → Within (actual j) p)
    (js : List Job) (p : Price) (ok : quote lookup js = some p) : Within (spent actual js) p := by
  induction js generalizing p with
  | nil => cases Option.some.inj ok; exact ⟨Nat.le_refl _,Nat.le_refl _⟩
  | cons j js ih =>
    cases h : lookup j with
    | none => simp [quote,h] at ok
    | some cost =>
      cases t : quote lookup js with
      | none => simp [quote,h,t] at ok
      | some tail =>
        simp [quote,h,t] at ok
        subst p
        have one := qualified j cost h
        have rest := ih tail t
        exact ⟨Nat.add_le_add one.1 rest.1,Nat.add_le_add one.2 rest.2⟩

def includeWork (r : Route) (p : Price) : Route :=
  {r with pack := r.pack+p.pack, device := r.device+p.gpu}

/-- For the admitted two-phase route, preparation can overlap an older
    device command. New GPU work consumes both kinds of residual slack. -/
theorem slack_exact (g : Gates) (r : Route) (wake due : Nat) (p : Price) :
    finish g (includeWork r p) wake ≤ due ↔ finish g r wake ≤ due ∧
      p.pack+p.gpu ≤ due-(max wake g.slotFree+g.actorLag+r.pack+r.device+r.adopt) ∧
      p.gpu ≤ due-(g.deviceFree+r.device+r.adopt) := by
  simp only [finish,includeWork]; omega

def charged (cost : Costs) (p : Price) : Costs :=
  {cost with pack := cost.pack+p.pack, gpu := cost.gpu+p.gpu}

/-- The grant covers either a fresh grouped tape or an independently
    admitted solo tape. Old tickets, callback and review use the existing
    protected actor calendar through the sealed token position. -/
theorem quoted_seal (c : Clock) (reserve wake due : Nat) (old budget : Occupancy)
    (occupied : old.Within budget) (head cap : Costs) (bounded : head.Within cap)
    (lookup : Job → Option Price) (actual : Job → Price)
    (qualified : ∀ j p, lookup j = some p → Within (actual j) p)
    (js : List Job) (p : Price) (priced : quote lookup js = some p)
    (fit : finish (gates c (upperFrontier c.gap reserve budget))
      (includeWork (route c cap) p) wake ≤ due) :
    sealedAt c (frontier c reserve old) (charged head (spent actual js)) wake ≤ due := by
  have work := quoted_work lookup actual qualified js p priced
  obtain ⟨pack,gpu,notice,credit,review⟩ := bounded
  have costs : (charged head (spent actual js)).Within (charged cap p) :=
    ⟨Nat.add_le_add pack work.1,Nat.add_le_add gpu work.2,notice,credit,review⟩
  have first := prior_costs_bound_frontier c reserve occupied
  have second := frontier_for_every_clock c reserve budget
  have queue : (frontier c reserve old).Within (upperFrontier c.gap reserve budget) :=
    ⟨Nat.le_trans first.1 second.1,Nat.le_trans first.2.1 second.2.1,Nat.le_trans first.2.2 second.2.2⟩
  exact Nat.le_trans (actual_seals_by_budget c queue costs (Nat.le_refl wake))
    (Nat.le_trans (calendar_refines_admission c _ (charged cap p) wake) fit)

/-- Use the very decisions in the semantic evaluator to cost the grant. -/
theorem producer_grant [DecidableEq K] (g : UseGraph) (a b : Branch V rules)
    (left right : Env (Option K)) (resolve : Nat → K → Option V)
    (la : Bound a.input left resolve) (lb : Bound b.input right resolve)
    (effects : Effects V S rules) (selectNode : Nat → Bool) (state : S)
    (c : Clock) (reserve wake due : Nat) (old budget : Occupancy) (occupied : old.Within budget)
    (head cap : Costs) (bounded : head.Within cap) (lookup : Job → Option Price) (actual : Job → Price)
    (qualified : ∀ j p, lookup j = some p → Within (actual j) p) (p : Price) :
    let known := fun i => g.inputs.contains i && matched left right i
    let jobs := pairJobs rules selectNode known g.before
    quote lookup jobs = some p →
    finish (gates c (upperFrontier c.gap reserve budget)) (includeWork (route c cap) p) wake ≤ due →
    executePair a b effects a.input b.input state g.before jobs = some (independent b effects b.input state g.before) ∧
    sealedAt c (frontier c reserve old) (charged head (spent actual jobs)) wake ≤ due := by
  intro known jobs priced fit
  exact ⟨(issued_pair a b effects selectNode g.before known a.input b.input state).trans
      (congrArg some (shared_prefix g a b left right resolve la lb effects selectNode state)),
    quoted_seal c reserve wake due old budget occupied head cap bounded lookup actual qualified jobs p priced fit⟩

#print axioms producer_grant
#print axioms slack_exact

open StructuredStreamRenewal

/-- Reserve the original writer's own byte and flush allowance when the
    deadline is for a local SSE cut. A permanently blocked peer needs no
    writer hypothesis. The review/serialization boundary binds the frame
    bytes to this cut on the protected branch. -/
theorem priced_flush (c : Clock) (reserve wake due : Nat) (old budget : Occupancy)
    (occupied : old.Within budget) (head cap : Costs) (bounded : head.Within cap)
    (lookup : Job → Option Price) (actual : Job → Price)
    (qualified : ∀ j p, lookup j = some p → Within (actual j) p)
    (js : List Job) (p : Price) (priced : quote lookup js = some p)
    (service : Service) (cut : Nat) (frame : List UInt8) (io : WriterBudget)
    (fit : finish (gates c (upperFrontier c.gap reserve budget))
      (includeWork (route c cap) p) wake + io.wall c ≤ due) :
    let sealed := sealedAt c (frontier c reserve old) (charged head (spent actual js)) wake
    let writer := service.writerAt cut sealed
    writer.frame = frame → writer.Fits io → ∃ visit, writer.firstFlush io = some visit ∧
      writerEnd c sealed visit ≤ due ∧ (StructuredBatch.Delivery.trace frame writer.bytes visit).accepted = frame := by
  intro sealed writer authorized progress
  have sealedBy : sealed ≤ due-io.wall c :=
    quoted_seal c reserve wake _ old budget occupied head cap bounded lookup actual qualified js p priced (by omega)
  obtain ⟨i,flushed,wall,bytes,_⟩ := writer_deadline writer io c sealed progress
  exact ⟨i,flushed,by omega,by simpa only [authorized] using bytes⟩

#print axioms priced_flush
end Budget
end Kontinuum.ProducerSlice
