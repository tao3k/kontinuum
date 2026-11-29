-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import EngineRefinement
import RankedPrompt
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.PromptAdmission
open LeanPoo.Functional.ComponentPublication

/-- Input bytes and preprocessing policy are immutable for this invocation.
    The policy covers templates, special tokens and the empty-input convention. -/
structure Job where
  model : EngineRefinement.Binding
  policy : Nat
  row : Nat
  incarnation : Nat
  lease : Nat
  input : List UInt8
  deriving DecidableEq

/-- The service feeds the last prompt ID to the first decode step. -/
structure Prompt where
  prefill : List Nat
  last : Nat
  deriving DecidableEq

def Prompt.ids (p : Prompt) := p.prefill ++ [p.last]

inductive Head where
  | encoding (job : Job)
  | ready (owner : Job) (value : Prompt)
  | closed
  deriving DecidableEq

/-- A reference can decline malformed, empty or unsupported input. A provider
    qualifies its complete results at this boundary, once per supported policy.
    Reference evaluation is an obligation, not a second production encode. -/
structure Provider where
  reference : EngineRefinement.Binding → Nat → List UInt8 → Option (List Nat)
  completed : Job → Option Prompt
  sound : ∀ j p, completed j = some p →
    reference j.model j.policy j.input = some p.ids

/-- before/after are complete canonical unit outputs. Only the one already
    segmented ordinary chunk may be split inside its merge pass. -/
structure RankedSegment where
  rules : List RankedPrompt.Rule
  valid : RankedPrompt.ordered rules
  common : List Nat
  suffix : List Nat
  before : List Nat
  afterTokens : List Nat

def RankedSegment.ids (s : RankedSegment) : List Nat :=
  let cut := RankedPrompt.capture s.rules s.common
  s.before ++ (cut.ids ++ RankedPrompt.finish s.rules cut.held s.suffix) ++ s.afterTokens

theorem RankedSegment.native_restart (s : RankedSegment) (seed replay : List Nat)
    (silent : (RankedPrompt.capture s.rules seed).ids = [])
    (same : (RankedPrompt.capture s.rules seed).held = (RankedPrompt.capture s.rules s.common).held)
    (shortRun : RankedPrompt.Runs s.rules (seed ++ s.suffix) replay) :
    s.ids = s.before ++ ((RankedPrompt.capture s.rules s.common).ids ++ replay) ++ s.afterTokens := by
  simp only [RankedSegment.ids,RankedPrompt.fork_refines s.rules s.valid seed s.suffix shortRun,silent,same,List.nil_append]

/-- The loader/segmenter must bind the whole request to the reference's
    ordinary chunk and specials. The rank proof supplies the canonical-ID
    equality to the normal LeanPoo actor and first-decode handoff. -/
def rankedProvider (ref : EngineRefinement.Binding → Nat → List UInt8 → Option (List Nat))
    (freeze : Job → Option (RankedSegment × Prompt))
    (whole : ∀ j s p, freeze j = some (s,p) → p.ids = s.ids)
    (segment : ∀ j (s : RankedSegment) p, freeze j = some (s,p) → ∃ ids,
      RankedPrompt.Runs s.rules (s.common ++ s.suffix) ids ∧
      ref j.model j.policy j.input = some (s.before ++ ids ++ s.afterTokens)) : Provider where
  reference := ref
  completed := fun j => (freeze j).map Prod.snd
  sound := by
    intro j p ok
    cases h : freeze j with
    | none => simp [h] at ok
    | some pair =>
      obtain ⟨s,q⟩ := pair
      have eq : q = p := by simpa [h] using ok
      subst q
      obtain ⟨ids,run,binding⟩ := segment j s p h
      rw [binding,whole j s p h,RankedSegment.ids,RankedPrompt.fork_refines s.rules s.valid _ _ run]

def adopt (db : Provider) (origin : Job) (current : Head) : Result Head :=
  match db.completed origin with
  | none => ⟨current, false⟩
  | some p => install (.encoding origin) current (.ready origin p) true

theorem accepted_prompt (db : Provider) (j : Job) (s : Head)
    (ok : (adopt db j s).accepted = true) :
    ∃ p, s = .encoding j ∧ (adopt db j s).head = .ready j p ∧
      db.reference j.model j.policy j.input = some p.ids := by
  cases h : db.completed j with
  | none => simp [adopt,h] at ok
  | some p =>
    rw [adopt,h] at ok ⊢
    obtain ⟨head, owner, _⟩ := accepted _ _ _ _ ok
    exact ⟨p,owner,head,db.sound j p h⟩

theorem late_or_duplicate (db : Provider) (j : Job) (s : Head) (h : s ≠ .encoding j) :
    adopt db j s = ⟨s,false⟩ := by
  unfold adopt
  split
  · rfl
  · exact stale _ _ _ _ h

def run {State : Type} (step : Nat → State → Nat → State) (pos : Nat) (s : State) :
    List Nat → State
  | [] => s
  | id :: tail => run step (pos+1) (step pos s id) tail

theorem run_append {State : Type} (f : Nat → State → Nat → State)
    (xs ys : List Nat) (pos : Nat) (s : State) :
    run f pos s (xs ++ ys) = run f (pos + xs.length) (run f pos s xs) ys := by
  induction xs generalizing pos s with
  | nil => simp [run]
  | cons x xs ih =>
    simpa [run,Nat.add_assoc,Nat.add_comm,Nat.add_left_comm] using (ih (pos+1) (f pos s x))

/-- Local per-token refinement is supplied by the admitted plan. The relation
    can observe native KV or recurrent state and the logits of the last step. -/
theorem run_related {R N : Type} (refStep : Nat → R → Nat → R) (exe : Nat → N → Nat → N)
    (rel : R → N → Prop)
    (law : ∀ pos r n id, rel r n → rel (refStep pos r id) (exe pos n id))
    (ids : List Nat) (pos : Nat) (r : R) (n : N) (start : rel r n) :
    rel (run refStep pos r ids) (run exe pos n ids) := by
  induction ids generalizing pos r n with
  | nil => exact start
  | cons id ids ih => exact ih _ _ _ (law pos r n id start)

/-- A checked prefix may already be resident. The remaining prefill and first
    decode feed exactly the canonical sequence, at the reference positions. -/
theorem prompt_to_first_decode {R N : Type} (db : Provider) (j : Job) (s : Head)
    (ok : (adopt db j s).accepted = true)
    (refStep : Nat → R → Nat → R) (exe : Nat → N → Nat → N) (rel : R → N → Prop)
    (law : ∀ pos r n id, rel r n → rel (refStep pos r id) (exe pos n id)) :
    ∃ p, (adopt db j s).head = .ready j p ∧
      db.reference j.model j.policy j.input = some p.ids ∧
      ∀ cached todo r n, p.prefill = cached ++ todo →
        rel (run refStep 0 r cached) n →
        rel (run refStep 0 r p.ids)
          (exe p.prefill.length (run exe cached.length n todo) p.last) := by
  obtain ⟨p,_,head,canonical⟩ := accepted_prompt db j s ok
  refine ⟨p,head,canonical,?_⟩
  intro cached todo r n splitPrefix start
  rw [Prompt.ids,run_append,splitPrefix,run_append]
  simp only [Nat.zero_add,run,List.length_append]
  exact law _ _ _ _ (run_related refStep exe rel law todo _ _ _ start)

open EngineRefinement

/-- Region choices may depend on input position and token. All choices are
    checked under the binding of this request. -/
structure TokenRoute {W O E R N : Type} [DecidableEq O] (db : Registry W O E R N) (b : Binding) where
  schedule : List O
  regions : List (Region O E)
  plan : Plan O E
  admitted : admit db ⟨b,schedule⟩ regions = some plan

theorem admitted_prompt_observation {W O E R N : Type} [DecidableEq O]
    (db : Registry W O E R N) (tokenizer : Provider) (j : Job) (s : Head)
    (ok : (adopt tokenizer j s).accepted = true) (w : W) (loaded : db.loaded j.model w)
    (route : Nat → Nat → TokenRoute db j.model)
    (refArg : Nat → R → Nat → R) (nativeArg : Nat → N → Nat → N)
    (operand : ∀ pos r n id, db.related j.model w r n →
      db.related j.model w (refArg pos r id) (nativeArg pos n id))
    (refStep : Nat → R → Nat → R)
    (lowering : ∀ pos r id, refStep pos r id =
      (route pos id).schedule.foldl (db.reference j.model w) (refArg pos r id)) :
    let exe := fun pos n id => (route pos id).plan.regions.foldl
      (fun a region => db.execute j.model w a region.entry) (nativeArg pos n id)
    ∃ p, (adopt tokenizer j s).head = .ready j p ∧
      tokenizer.reference j.model j.policy j.input = some p.ids ∧
      ∀ cached todo r n, p.prefill = cached ++ todo →
        db.related j.model w (run refStep 0 r cached) n →
        db.observeReference j.model w (run refStep 0 r p.ids) =
          db.observeNative j.model w (exe p.prefill.length (run exe cached.length n todo) p.last) := by
  intro exe
  have step : ∀ pos r n id, db.related j.model w r n →
      db.related j.model w (refStep pos r id) (exe pos n id) := by
    intro pos r n id start
    rw [lowering]
    exact (accepted_plan_refines db ⟨j.model,(route pos id).schedule⟩ _
      (route pos id).plan (route pos id).admitted w loaded _ _ (operand pos r n id start)).2
  obtain ⟨p, head, canonical, aligned⟩ :=
    prompt_to_first_decode tokenizer j s ok refStep exe (db.related j.model w) step
  exact ⟨p,head,canonical,fun cached todo r n splitPrefix start =>
    db.observeLaw _ _ _ _ (aligned cached todo r n splitPrefix start)⟩

#print axioms admitted_prompt_observation
#print axioms prompt_to_first_decode
#print axioms late_or_duplicate
end Kontinuum.PromptAdmission
