-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace VisionEditions

/-- An owner declares a deterministic observation of the complete selected
input under a fixed preprocessing, model and arithmetic contract. -/
theorem sameObservation {Page View Answer : Type}
    (project : Page → View) (encode : View → Answer) {old fresh : Page}
    (covered : project old = project fresh) :
    encode (project old) = encode (project fresh) :=
  congrArg encode covered

/-- Two equal attention logits give weights 1/2 and 1/2. The first token's
query, key and value may all remain fixed as the second value changes. -/
def uniformAttention (a b : Rat) : Rat := (a + b) / 2

example : uniformAttention 1 3 = 2 ∧ uniformAttention 1 5 = 3 := by decide +kernel

theorem localTokenInsufficient :
    ¬ ∃ f : Rat → Rat, ∀ a b, f a = uniformAttention a b := by
  rintro ⟨f, h⟩
  have eq := (h 1 3).symm.trans (h 1 5)
  exact (by decide +kernel : uniformAttention 1 3 ≠ uniformAttention 1 5) eq

/-- A reader asks for a function of named independent view reports. A
complete certificate for the requested views permits arbitrary late fusion. -/
theorem sameRequestedReport {Id View Answer : Type} (ids : List Id)
    (before after : Id → View) (read : List View → Answer)
    (h : ∀ i ∈ ids, before i = after i) :
    read (ids.map before) = read (ids.map after) := by
  apply congrArg read
  exact List.map_congr_left h

/-- The owner answers one immutable lookup. An unresolved lookup cannot
initiate a device transition. Multiple readers use the same numeric key. -/
inductive Lookup (α : Type) where
  | pending
  | missing
  | ready (value : α)

def nativeDemand : Lookup α → Bool
  | .missing => true
  | _ => false

def reusable : Lookup α → Option α
  | .ready v => some v
  | _ => none

theorem reuseAvoidsNative (entry : Lookup α) (v : α) (hit : reusable entry = some v) :
    nativeDemand entry = false := by
  cases entry <;> simp_all [reusable, nativeDemand]

structure Request where
  owner : Nat
  grant : Nat
  edition : Nat
  deriving DecidableEq

def deliver (r live : Request) (value : α) : Option α :=
  if r = live then some value else none

theorem revoked {r live : Request} (changed : r ≠ live) (value : α) :
    deliver r live value = none := by simp [deliver, changed]

/-- Shared costs include rendering and staging. Even free inference cannot
reach a tenfold improvement when shared work consumes over a tenth. -/
theorem sharedCeiling (shared direct candidate : Nat) (h : direct < 9 * shared) :
    shared + direct < 10 * (shared + candidate) := by omega

end VisionEditions
