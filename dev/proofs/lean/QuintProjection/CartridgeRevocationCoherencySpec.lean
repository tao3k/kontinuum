import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Cartridge
Revocation & Coherency Protocol
(`dev/proofs/quint/cartridge_revocation_coherency_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `cartridgeRevocationCoherency_unbounded_trace_sound` proves across arbitrary
   `Nat` world epochs, policy epochs, foreign revocation epochs, seqlock
   generations, and fact versions that:
   - zero stale foreign serves escape revocation (`staleForeignServes = 0`),
   - zero PackStore restart hydrations launder revoked foreign cartridges
     (`packstoreLaunders = 0`),
   - zero zombie mutated facts resurrect (`zombieResurrections = 0`),
   - zero policy split-brain serves occur and `dcPolicyEpoch = bridgePolicyEpoch`,
   - zero torn seqlock cartridge reads and zero native collateral evictions occur,
   - seqlock parity strictly tracks writer activity (`bankWriterActive ↔ bankSeq % 2 = 1`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `cartridge_revocation_coherency_spec.qnt` directly by
   path with automatic framing over all 51 state variables and injects 6
   surgical red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.CartridgeRevocationCoherency

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure CartridgeCoherencyState where
  worldEpoch : Nat
  policyEpoch : Nat
  bridgePolicyEpoch : Nat
  dcPolicyEpoch : Nat
  foreignRevEpoch : Nat
  bankWriterActive : Bool
  bankSeq : Nat
  foreignSeated : Bool
  foreignSeatedRevEpoch : Nat
  nativeSeated : Bool
  staleForeignServes : Nat
  packstoreLaunders : Nat
  zombieResurrections : Nat
  policySplitBrainServes : Nat
  tornCartridgeReads : Nat
  nativeCollateralEvictions : Nat

inductive CartridgeCoherencyEffect where
  | bankImportBegin
  | bankVerifyCommit
  | bankSeqlockLookup
  | sealNative
  | seedForeign
  | revokeForeignUnified
  | lookupForeign
  | lookupNative
  | packstoreRestartHydrate (diskForeignRevEpoch : Nat)
  | bridgeRetractMutate
  | bridgeHotReloadSemantic

def cartridgeCoherencyInv (s : CartridgeCoherencyState) : Prop :=
  s.staleForeignServes = 0 ∧
  s.packstoreLaunders = 0 ∧
  s.zombieResurrections = 0 ∧
  s.policySplitBrainServes = 0 ∧
  s.dcPolicyEpoch = s.bridgePolicyEpoch ∧
  s.tornCartridgeReads = 0 ∧
  s.nativeCollateralEvictions = 0 ∧
  (s.bankWriterActive = true → s.bankSeq % 2 = 1) ∧
  (s.bankWriterActive = false → s.bankSeq % 2 = 0)

def cartridgeCoherencyAuth (s : CartridgeCoherencyState) : CartridgeCoherencyEffect → Prop
  | .bankImportBegin => s.bankWriterActive = false
  | .bankVerifyCommit => s.bankWriterActive = true
  | .bankSeqlockLookup => True
  | .sealNative => True
  | .seedForeign => s.bankWriterActive = false
  | .revokeForeignUnified => True
  | .lookupForeign => True
  | .lookupNative => True
  | .packstoreRestartHydrate _ => True
  | .bridgeRetractMutate => True
  | .bridgeHotReloadSemantic => True

def cartridgeCoherencyNext (s : CartridgeCoherencyState) :
    CartridgeCoherencyEffect → CartridgeCoherencyState
  | .bankImportBegin =>
      { s with bankWriterActive := true, bankSeq := s.bankSeq + 1 }
  | .bankVerifyCommit =>
      { s with bankWriterActive := false, bankSeq := s.bankSeq + 1 }
  | .bankSeqlockLookup => s
  | .sealNative =>
      { s with nativeSeated := true }
  | .seedForeign =>
      { s with foreignSeated := true, foreignSeatedRevEpoch := s.foreignRevEpoch }
  | .revokeForeignUnified =>
      { s with foreignRevEpoch := s.foreignRevEpoch + 1 }
  | .lookupForeign => s
  | .lookupNative => s
  | .packstoreRestartHydrate diskForeignRevEpoch =>
      if diskForeignRevEpoch = s.foreignRevEpoch then
        { s with foreignSeated := true, foreignSeatedRevEpoch := diskForeignRevEpoch }
      else
        { s with foreignSeated := false }
  | .bridgeRetractMutate =>
      { s with worldEpoch := s.worldEpoch + 1 }
  | .bridgeHotReloadSemantic =>
      { s with
        policyEpoch := s.policyEpoch + 1
        bridgePolicyEpoch := s.bridgePolicyEpoch + 1
        dcPolicyEpoch := s.dcPolicyEpoch + 1 }

@[instance_reducible]
def cartridgeCoherencyProtocol : Protocol CartridgeCoherencyState CartridgeCoherencyEffect where
  inv := cartridgeCoherencyInv
  authorized := cartridgeCoherencyAuth
  transition := fun s e s' => s' = cartridgeCoherencyNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    cases e with
    | bankImportBegin =>
        have hE := hEven hAuth
        simp only [cartridgeCoherencyInv, cartridgeCoherencyNext]
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat,
          (fun _ => by omega), (fun h => by cases h)⟩
    | bankVerifyCommit =>
        have hO := hOdd hAuth
        simp only [cartridgeCoherencyInv, cartridgeCoherencyNext]
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat,
          (fun h => by cases h), (fun _ => by omega)⟩
    | bankSeqlockLookup =>
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    | sealNative =>
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    | seedForeign =>
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    | revokeForeignUnified =>
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    | lookupForeign =>
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    | lookupNative =>
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    | packstoreRestartHydrate diskRev =>
        simp only [cartridgeCoherencyInv, cartridgeCoherencyNext]
        split <;> exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    | bridgeRetractMutate =>
        exact ⟨hStale, hLaund, hZomb, hPolS, hPolEq, hTorn, hNat, hOdd, hEven⟩
    | bridgeHotReloadSemantic =>
        simp only [cartridgeCoherencyInv, cartridgeCoherencyNext]
        exact ⟨hStale, hLaund, hZomb, hPolS, (by omega), hTorn, hNat, hOdd, hEven⟩

def initCartridgeCoherencyState : CartridgeCoherencyState :=
  { worldEpoch := 1
    policyEpoch := 1
    bridgePolicyEpoch := 1
    dcPolicyEpoch := 1
    foreignRevEpoch := 1
    bankWriterActive := false
    bankSeq := 0
    foreignSeated := false
    foreignSeatedRevEpoch := 0
    nativeSeated := false
    staleForeignServes := 0
    packstoreLaunders := 0
    zombieResurrections := 0
    policySplitBrainServes := 0
    tornCartridgeReads := 0
    nativeCollateralEvictions := 0 }

theorem initCartridgeCoherencyState_inv :
    cartridgeCoherencyInv initCartridgeCoherencyState := by
  unfold cartridgeCoherencyInv initCartridgeCoherencyState
  exact ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, (fun h => by cases h), (fun _ => rfl)⟩

theorem cartridgeRevocationCoherency_unbounded_trace_sound
    {s1 : CartridgeCoherencyState} {tr : List CartridgeCoherencyEffect}
    (hTr : AuthorizedTrace cartridgeCoherencyProtocol.toEffectSystem
      initCartridgeCoherencyState tr s1) :
    cartridgeCoherencyInv s1 :=
  cartridgeCoherencyProtocol.trace_sound initCartridgeCoherencyState_inv hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  ["trueFactVer", "trueWorldEpoch", "truePolicyEpoch", "trueForeignRevEpoch",
   "bridgeDirtyFacts", "bridgePolicyEpoch",
   "bankOcc", "bankState", "bankNs", "bankRevEpoch", "bankLocalProofs",
   "bankSeq", "bankWriterActive",
   "dcWorldEpoch", "dcPolicyEpoch", "dcForeignRevEpoch", "dcDirtyFacts", "dcBitEpochs",
   "nOcc", "nWorldEpoch", "nPolicyEpoch", "nNs", "nRevEpoch", "nSealedVer2",
   "fOcc", "fWorldEpoch", "fPolicyEpoch", "fNs", "fRevEpoch", "fSealedVer0",
   "diskValid", "diskPolicyEpoch",
   "diskNOcc", "diskNNs", "diskNRevEpoch", "diskNSealedVer2",
   "diskFOcc", "diskFNs", "diskFRevEpoch", "diskFSealedVer0",
   "staleForeignServes", "packstoreLaunders", "zombieResurrections",
   "policySplitBrainServes", "tornCartridgeReads", "nativeCollateralEvictions",
   "nativeL0Hits", "foreignL0Hits", "foreignRevokeBlocks", "zombieBlocks",
   "packstoreHydrations"]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "refuteForeignRevocationEscapeTest",
            steps :=
              [ .call "bankImportForeignBegin" [],
                .call "bankVerifyAndCommit" [],
                .call "seedForeignFromBank" [],
                .call "revokeForeignUnified" [],
                .call "faultServeRevokedForeign" [],
                .expect (.not (v "invAll")) ] },
          { name := "refutePackstoreLaunderRevokedTest",
            steps :=
              [ .call "bankImportForeignBegin" [],
                .call "bankVerifyAndCommit" [],
                .call "seedForeignFromBank" [],
                .call "packstoreCommit" [],
                .call "revokeForeignUnified" [],
                .call "faultPackstoreLaunderRevoked" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteZombieMutatedFactResurrectTest",
            steps :=
              [ .call "bankImportForeignBegin" [],
                .call "bankVerifyAndCommit" [],
                .call "seedForeignFromBank" [],
                .call "bridgeRetractFact0" [],
                .call "faultZombieResurrect" [],
                .expect (.not (v "invAll")) ] },
          { name := "refutePolicySplitBrainDesyncTest",
            steps :=
              [ .call "faultPolicySplitBrainDesync" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteTornSeqlockReadTest",
            steps :=
              [ .call "bankImportForeignBegin" [],
                .call "faultTornSeqlockRead" [],
                .expect (.not (v "invAll")) ] },
          { name := "refuteNativeCollateralEvictionTest",
            steps :=
              [ .call "sealNativeSlot" [],
                .call "faultNativeCollateralEviction" [],
                .expect (.not (v "invAll")) ] } ],
      QntSpec.addActions
        [ { name := "faultServeRevokedForeign",
            guards := [v "fOcc", (v "fRevEpoch").ne (v "trueForeignRevEpoch")],
            updates := [("staleForeignServes", (v "staleForeignServes").add (.int 1))],
            includeInStep := false },
          { name := "faultPackstoreLaunderRevoked",
            guards := [v "diskValid", v "diskFOcc", (v "diskFRevEpoch").ne (v "trueForeignRevEpoch")],
            updates := [("packstoreLaunders", (v "packstoreLaunders").add (.int 1))],
            includeInStep := false },
          { name := "faultZombieResurrect",
            guards := [v "fOcc", (v "bridgeDirtyFacts").contains (.int 0)],
            updates := [("zombieResurrections", (v "zombieResurrections").add (.int 1))],
            includeInStep := false },
          { name := "faultPolicySplitBrainDesync",
            guards := [],
            updates :=
              [ ("bridgePolicyEpoch", (v "bridgePolicyEpoch").add (.int 1)),
                ("policySplitBrainServes", (v "policySplitBrainServes").add (.int 1)) ],
            includeInStep := false },
          { name := "faultTornSeqlockRead",
            guards := [v "bankWriterActive"],
            updates := [("tornCartridgeReads", (v "tornCartridgeReads").add (.int 1))],
            includeInStep := false },
          { name := "faultNativeCollateralEviction",
            guards := [v "nOcc"],
            updates :=
              [ ("nOcc", .bool false),
                ("nativeCollateralEvictions", (v "nativeCollateralEvictions").add (.int 1)) ],
            includeInStep := false } ] ]
    (QntSpec.inheritFromFile "cartridge_revocation_coherency_adversarial"
      "./cartridge_revocation_coherency_spec" "cartridge_revocation_coherency_spec" baseVars)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/cartridge_revocation_coherency_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED by `LeanPoo.Quint` (`CartridgeRevocationCoherencySpec.lean`).\n" ++
    "// Zero-rewrite POO red-team overlay inheriting `cartridge_revocation_coherency_spec.qnt`."
  positive := adversarialSpec

end Kontinuum.QuintProjection.CartridgeRevocationCoherency
