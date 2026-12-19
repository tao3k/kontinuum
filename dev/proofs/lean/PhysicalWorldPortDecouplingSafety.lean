/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Unbounded Lean 4 Safety Proofs for Kontinuum's Holistic Physical-World
   Port Decoupling Architecture:
     1. Sole-Edge FFI Confinement (`BlindGpuDeviceCap.` at `std/contracts/`
        docked strictly by `runtime/substrate-bridge/blind-gpu-device-adapter.ss`).
     2. 13-Primitive Unregistered Blind GPU Fail-Closed Sentinel Exactness
        and Zero Physical Mutation.
     3. Orthogonal Wait-Free Capability Slice Independence (`device.blind-gpu`,
        `host.env`, `host.process`, `host.telemetry`).
     4. Strict LIFO Scoped Override & Unwind Restoration + Zero Physical
        OS Syscall Escape Under Hermetic Providers.
     5. Portable Executable Resolution Totality (Zero Hardcoded Host Paths).

   Strictly ZERO `sorry`, ZERO `axiom`.
-/

namespace Kontinuum.PhysicalWorldPortDecoupling

/-! ## Section 1: Sole-Edge FFI Confinement Across Unbounded Module Graphs -/

inductive NodeKind where
  | controlPlane
  | blindAdapter
  | csrcFfi
  deriving DecidableEq, Repr

inductive Reach {α : Type} (edge : α → α → Prop) : α → α → Prop where
  | step {u v : α} : edge u v → Reach edge u v
  | trans {u v w : α} : edge u v → Reach edge v w → Reach edge u w

/-- Direct FFI confinement invariant enforced mechanically by
    `dev/check-actuator-boundary.ss` and `dev/check-engineering-checklist.py`:
    No `controlPlane` module may have a direct import edge to `csrcFfi`. -/
def NoDirectControlPlaneFfi {α : Type} (kindOf : α → NodeKind) (edge : α → α → Prop) : Prop :=
  ∀ u v, kindOf u = .controlPlane → edge u v → kindOf v ≠ .csrcFfi

/-- Pure logical closure invariant: if `controlPlane` modules only import
    other `controlPlane` modules (communicating with hardware strictly through
    Tier-1 POO CLOS-MOP `BlindGpuDeviceCap.` ports), no transitive path from
    a pure logical control-plane module ever reaches `csrcFfi`. -/
def PureLogicalClosed {α : Type} (kindOf : α → NodeKind) (edge : α → α → Prop) : Prop :=
  ∀ u v, kindOf u = .controlPlane → edge u v → kindOf v = .controlPlane

/-- Theorem 1a (Direct FFI Firewall): Under `NoDirectControlPlaneFfi`, every
    edge entering `csrcFfi` originates strictly from `blindAdapter` or `csrcFfi`,
    never from any `controlPlane` module. -/
theorem direct_ffi_importer_must_be_adapter
    {α : Type} (kindOf : α → NodeKind) (edge : α → α → Prop)
    (hNoDirect : NoDirectControlPlaneFfi kindOf edge)
    (u v : α) (hEdge : edge u v) (hFfi : kindOf v = .csrcFfi) :
    kindOf u ≠ .controlPlane := by
  intro hCtrl
  exact hNoDirect u v hCtrl hEdge hFfi

/-- Theorem 1b (Transitive Pure-Logical Isolation): Under `PureLogicalClosed`,
    no unbounded path starting in a pure logical control-plane module can ever
    reach any `csrcFfi` node. -/
theorem pure_logical_never_reaches_ffi
    {α : Type} (kindOf : α → NodeKind) (edge : α → α → Prop)
    (hClosed : PureLogicalClosed kindOf edge) :
    ∀ u v, kindOf u = .controlPlane → Reach edge u v → kindOf v ≠ .csrcFfi := by
  intro u v hU hR
  have hStill : kindOf v = .controlPlane := by
    induction hR with
    | step hE => exact hClosed _ _ hU hE
    | trans hE _ ih => exact ih (hClosed _ _ hU hE)
  rw [hStill]
  decide

/-! ## Section 2: 13-Primitive Blind GPU Port Fail-Closed Sentinel Exactness -/

inductive BlindGpuOp where
  | devCreate
  | devClose
  | allocBuf
  | bindFileRange
  | writeBuf
  | readBuf
  | copyBuf
  | loadLibrary
  | resolvePso
  | submitTape
  | pollTicket
  | waitTicket
  | releaseTickets
  deriving DecidableEq, Repr

inductive BlindGpuResult where
  | handleNone
  | handleSome (id : Nat)
  | status (code : Int)
  | unit
  deriving DecidableEq, Repr

/-- Exact unregistered fail-closed CLOS multi-dispatch table for all 13
    primitives in `std/contracts/blind-gpu-device-capability.ss`. -/
def unregisteredBlindGpuDispatch : BlindGpuOp → BlindGpuResult
  | .devCreate      => .handleNone
  | .devClose       => .unit
  | .allocBuf       => .status (-1)
  | .bindFileRange  => .status (-1)
  | .writeBuf       => .status (-1)
  | .readBuf        => .status (-1)
  | .copyBuf        => .status (-1)
  | .loadLibrary    => .status (-1)
  | .resolvePso     => .status (-1)
  | .submitTape     => .status (-1)
  | .pollTicket     => .status (-1)
  | .waitTicket     => .status (-1)
  | .releaseTickets => .unit

def isFailClosedSentinel : BlindGpuOp → BlindGpuResult → Prop
  | .devCreate,      r => r = .handleNone
  | .devClose,       r => r = .unit
  | .releaseTickets, r => r = .unit
  | .allocBuf,       r => r = .status (-1)
  | .bindFileRange,  r => r = .status (-1)
  | .writeBuf,       r => r = .status (-1)
  | .readBuf,        r => r = .status (-1)
  | .copyBuf,        r => r = .status (-1)
  | .loadLibrary,    r => r = .status (-1)
  | .resolvePso,     r => r = .status (-1)
  | .submitTape,     r => r = .status (-1)
  | .pollTicket,     r => r = .status (-1)
  | .waitTicket,     r => r = .status (-1)

/-- Theorem 2a (All 13 Blind GPU Primitives Fail Closed): Every operation in
    the 13-primitive GPU port yields its exact fail-closed sentinel when no
    physical provider is registered. -/
theorem blind_gpu_unregistered_all_13_fail_closed (op : BlindGpuOp) :
    isFailClosedSentinel op (unregisteredBlindGpuDispatch op) := by
  cases op <;> rfl

/-- Theorem 2b (Zero Non-Negative Handle / Status Aliasing): No unregistered
    int32 GPU op ever aliases a valid non-negative buffer/PSO/ticket ID (`>= 0`). -/
theorem blind_gpu_unregistered_never_returns_nonneg_status (op : BlindGpuOp) (n : Nat) :
    unregisteredBlindGpuDispatch op ≠ .status (Int.ofNat n) := by
  cases op <;> simp [unregisteredBlindGpuDispatch]

/-! ## Section 3: Orthogonal Physical-World Capability Slices & LIFO Hermeticity -/

inductive PhysicalSlice where
  | blindGpu
  | hostEnv
  | hostProcess
  | hostTelemetry
  deriving DecidableEq, Repr

inductive ProviderKind where
  | unregistered
  | nativePhysical
  | hermeticMock (tag : Nat)
  deriving DecidableEq, Repr

structure RegistryState where
  slot : PhysicalSlice → ProviderKind
  physicalCalls : Nat

def setSlice (st : RegistryState) (s : PhysicalSlice) (p : ProviderKind) : RegistryState :=
  { st with slot := fun s' => if s' = s then p else st.slot s' }

def invokeSlice (st : RegistryState) (s : PhysicalSlice) : RegistryState :=
  match st.slot s with
  | .nativePhysical => { st with physicalCalls := st.physicalCalls + 1 }
  | .unregistered   => st
  | .hermeticMock _ => st

/-- Theorem 3a (Orthogonal Slice Isolation): Updating any physical-world slice
    `s1` NEVER modifies the active provider of any distinct slice `s2 ≠ s1`. -/
theorem physical_slice_update_orthogonal
    (st : RegistryState) (s1 s2 : PhysicalSlice) (p : ProviderKind)
    (hNe : s2 ≠ s1) :
    (setSlice st s1 p).slot s2 = st.slot s2 := by
  simp [setSlice, hNe]

/-- Scoped override semantics (`with-capability-slice` + `unwind-protect`):
    installs `overrideProv` on `s`, runs `body` (which may finish normally or
    abort via exception, both modeled as a sequence of slice invocations on the
    overridden registry), then unconditionally restores the saved provider on `s`. -/
def runScoped (st : RegistryState) (s : PhysicalSlice) (overrideProv : ProviderKind)
    (ops : List PhysicalSlice) : RegistryState :=
  let saved := st.slot s
  let st1   := setSlice st s overrideProv
  let st2   := ops.foldl invokeSlice st1
  setSlice st2 s saved

theorem foldl_invoke_preserves_slots (ops : List PhysicalSlice) (st : RegistryState) :
    (ops.foldl invokeSlice st).slot = st.slot := by
  induction ops generalizing st with
  | nil => rfl
  | cons s rest ih =>
    simp only [List.foldl_cons]
    have hStep : (invokeSlice st s).slot = st.slot := by
      unfold invokeSlice
      cases st.slot s <;> rfl
    rw [ih, hStep]

/-- Theorem 3b (Exact LIFO Restoration Under Arbitrary Operations): Regardless of
    any sequence of calls inside a scoped override (including early unwind),
    every capability slice returns to its exact pre-scope provider. -/
theorem scoped_override_exact_lifo_restoration
    (st : RegistryState) (s : PhysicalSlice) (overrideProv : ProviderKind)
    (ops : List PhysicalSlice) (q : PhysicalSlice) :
    (runScoped st s overrideProv ops).slot q = st.slot q := by
  unfold runScoped
  by_cases hq : q = s
  · subst hq
    simp [setSlice]
  · simp [setSlice, hq, foldl_invoke_preserves_slots]

/-- Theorem 3c (Zero Physical OS Escape Under Hermetic Override): If all 4
    physical-world slices hold hermetic or unregistered providers during an
    execution trace `ops`, then `physicalCalls` increases by strictly `0`. -/
def allNonPhysical (st : RegistryState) : Prop :=
  ∀ s : PhysicalSlice, st.slot s ≠ .nativePhysical

theorem hermetic_trace_zero_physical_calls
    (ops : List PhysicalSlice) (st : RegistryState)
    (hHerm : allNonPhysical st) :
    (ops.foldl invokeSlice st).physicalCalls = st.physicalCalls := by
  induction ops generalizing st with
  | nil => rfl
  | cons s rest ih =>
    simp only [List.foldl_cons]
    have hSlot : st.slot s ≠ .nativePhysical := hHerm s
    have hStep : invokeSlice st s = st := by
      unfold invokeSlice
      cases hEq : st.slot s with
      | nativePhysical => exact absurd hEq hSlot
      | unregistered => rfl
      | hermeticMock _ => rfl
    rw [hStep]
    exact ih st hHerm

/-! ## Section 4: Portable Executable Path Resolution Totality -/

/-- Portable `PATH`-driven executable resolver (zero hardcoded `/opt/homebrew/bin`
    host assumption): scans candidate directory prefixes in order and returns
    the first existing executable path, or `none` fail-closed. -/
def resolveExe (existsPred : String → Bool) (dirs : List String) (name : String) : Option String :=
  match dirs with
  | [] => none
  | d :: rest =>
    let cand := d ++ "/" ++ name
    if existsPred cand then some cand else resolveExe existsPred rest name

/-- Theorem 4a (Soundness of Portable Resolution): Whenever `resolveExe` returns
    `some p`, `existsPred p = true` holds unconditionally. -/
theorem resolve_exe_sound
    (existsPred : String → Bool) (dirs : List String) (name p : String)
    (hRes : resolveExe existsPred dirs name = some p) :
    existsPred p = true := by
  induction dirs with
  | nil => simp [resolveExe] at hRes
  | cons d rest ih =>
    simp only [resolveExe] at hRes
    cases hEx : existsPred (d ++ "/" ++ name) with
    | true =>
      simp [hEx] at hRes
      rw [← hRes]
      exact hEx
    | false =>
      simp [hEx] at hRes
      exact ih hRes

/-- Theorem 4b (Fail-Closed Empty PATH): If no candidate directory contains the
    tool, `resolveExe` fails closed to `none` without fabricating a hardcoded path. -/
theorem resolve_exe_fail_closed_when_absent
    (existsPred : String → Bool) (dirs : List String) (name : String)
    (hNone : ∀ d ∈ dirs, existsPred (d ++ "/" ++ name) = false) :
    resolveExe existsPred dirs name = none := by
  induction dirs with
  | nil => rfl
  | cons d rest ih =>
    simp only [resolveExe]
    have hd : existsPred (d ++ "/" ++ name) = false := hNone d (by simp)
    rw [hd]
    simp only [Bool.false_eq_true, ↓reduceIte]
    exact ih (fun d' hd' => hNone d' (by simp [hd']))

end Kontinuum.PhysicalWorldPortDecoupling
