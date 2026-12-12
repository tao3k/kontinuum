/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Pure Core Lean 4 Safety Proofs for Plane-1 Canonical json-proto Codec
  Promotion, Cross-Island Reserved-Namespace Isolation, REQ-IDWR-95 Cluster
  Router CLI Convergence & Platform/Inference Profile L1 JSON Migration
  (ADR-0138, REQ-JPROTO-6..10).

  Conventions:
    - Pure Lean 4 core (no Mathlib), compiles under `-DwarningAsError=true`.
    - Exactly 30 public theorems, 0 private theorems, 0 incomplete proofs.
    - Strictly ZERO ASCII digits in every theorem name.
-/

namespace Kontinuum.JsonProtoProfilesAndNamespaces

def locCeiling : Nat := 800
def soleExeSlots : Nat := 1

-- Reserved namespace cardinalities
def nsMicrokernel : Nat := 6
def nsEmmu : Nat := 1
def nsIdwrCore : Nat := 3
def nsIdwrStdExtra : Nat := 4
def nsIdwrTotal : Nat := nsIdwrCore + nsIdwrStdExtra
def nsTotal : Nat := nsMicrokernel + nsEmmu + nsIdwrTotal
def nsCrossIslandPairs : Nat :=
  nsMicrokernel * nsEmmu + nsMicrokernel * nsIdwrTotal + nsEmmu * nsIdwrTotal

-- Standalone REQ-IDWR-95 cluster router surface
def routerControlEntries : Nat := 3
def routerProxyProbeEntries : Nat := 8
def routerManifestEntries : Nat := routerControlEntries + routerProxyProbeEntries
def routerPostCount : Nat := 2
def routerGetCount : Nat := 9
def routerDeleteCount : Nat := 1
def routerLiveCount : Nat := routerPostCount + routerGetCount + routerDeleteCount
def routerOrderConstraints : Nat := 2

-- Unified single-binary CLI flags
def cliRuntimeModes : Nat := 5
def cliServeFlags : Nat := 9
def cliMeshFlags : Nat := 17
def cliRouterFlags : Nat := 5
def cliTotalFlags : Nat := cliServeFlags + cliMeshFlags + cliRouterFlags

-- Plane-1 CUDA & OpenJev-4B L1 JSON-proto cardinalities
def cudaAdaJsonRules : Nat := 11
def cudaHopperJsonRules : Nat := 11
def cudaGenesisRule : Nat := 1
def cudaSharedStagedSpecs : Nat := 11
def cudaHwInheritedSlots : Nat := 2
def cudaHwOverriddenSlots : Nat := 7

def openjevRouterBaseSlots : Nat := 15
def openjevRouterEnsembleOverrides : Nat := 2
def openjevModelBaseSlots : Nat := 24
def openjevQuantOverrides : Nat := 2

-- Canonical L1 JSON prototype inventory tracked by scan-json-proto!
def manifestJsonCount : Nat := 10
def cudaSpecJsonCount : Nat := 2
def openjevSpecJsonCount : Nat := 5
def totalJsonProtoCount : Nat := manifestJsonCount + cudaSpecJsonCount + openjevSpecJsonCount

-- Mount plane ranks (Profiles < Runtime < Server)
inductive MountPlane where
  | profiles
  | runtime
  | server
  deriving DecidableEq, Repr

def planeRank : MountPlane → Nat
  | MountPlane.profiles => 1
  | MountPlane.runtime  => 2
  | MountPlane.server   => 3

def legalImport (importer imported : MountPlane) : Bool :=
  decide (planeRank imported ≤ planeRank importer)

-- Extension gate precedence
inductive ExtError where
  | ok
  | schemaError
  | prefixCollision
  | reservedNamespace
  | duplicatePrefix
  | orderViolated
  deriving DecidableEq, Repr

def evalExtensionGate (schemaOk disjoint nsIsolated dupFree orderOk : Bool) : ExtError :=
  if !schemaOk then ExtError.schemaError
  else if !disjoint then ExtError.prefixCollision
  else if !nsIsolated then ExtError.reservedNamespace
  else if !dupFree then ExtError.duplicatePrefix
  else if !orderOk then ExtError.orderViolated
  else ExtError.ok

-- Nested partial POO record overlay model
def composeSlot (child parent : Option Nat) : Option Nat :=
  match child with
  | some v => some v
  | none   => parent

def strictPrefixItem (segLen embeddedSlashes : Nat) : Bool :=
  decide (segLen > 0) && decide (embeddedSlashes = 0)

def adminAuthFailClosed (tokenLen bearerLen matchesToken : Bool) : Bool :=
  tokenLen && bearerLen && matchesToken

def symbolDecodeOk (strLen : Nat) (inAllowed : Bool) : Bool :=
  decide (strLen > 0) && inAllowed

def layerHygieneOk
    (profImpRt rtImpSrv execDig jsonDig topSrv topBin exeSlots maxLoc cTouched idwrTouched : Nat) : Bool :=
  decide (profImpRt = 0) &&
  decide (rtImpSrv = 0) &&
  decide (execDig = 0) &&
  decide (jsonDig = 0) &&
  decide (topSrv = 0) &&
  decide (topBin = 0) &&
  decide (exeSlots = soleExeSlots) &&
  decide (maxLoc > 0) &&
  decide (maxLoc < locCeiling) &&
  decide (cTouched = 0) &&
  decide (idwrTouched = 0)

-- 1..5: Reserved-namespace cardinality & isolation theorems
theorem idwrReservedNamespacesEqualsSeven :
    nsIdwrTotal = 7 := by rfl

theorem totalReservedNamespacesEqualsFourteen :
    nsTotal = 14 := by rfl

theorem crossIslandNamespacePairsEqualsFiftyFive :
    nsCrossIslandPairs = 55 := by rfl

theorem extensionGateRejectsUnusedForeignSubpath :
    evalExtensionGate true true false true true = ExtError.reservedNamespace := by rfl

theorem extensionGatePrefersConcreteCollisionOverNamespace :
    evalExtensionGate true false false true true = ExtError.prefixCollision := by rfl

-- 6..9: Extension gate completeness & precedence theorems
theorem extensionGateOkImpliesAllFivePredicates :
    ∀ s d n u o,
      evalExtensionGate s d n u o = ExtError.ok →
      s = true ∧ d = true ∧ n = true ∧ u = true ∧ o = true := by
  intro s d n u o h
  cases s <;> cases d <;> cases n <;> cases u <;> cases o <;> simp [evalExtensionGate] at h
  exact ⟨rfl, rfl, rfl, rfl, rfl⟩

theorem extensionGateSchemaErrorHighestPriority :
    ∀ d n u o,
      evalExtensionGate false d n u o = ExtError.schemaError := by
  intro d n u o
  rfl

theorem extensionGateRejectsDuplicateWhenNamespacesIsolated :
    ∀ o, evalExtensionGate true true true false o = ExtError.duplicatePrefix := by
  intro o
  rfl

theorem extensionGateRejectsOrderViolationLast :
    evalExtensionGate true true true true false = ExtError.orderViolated := by rfl

-- 10..13: Mount-plane layering DAG theorems (Plane-1 codec promotion)
theorem profilesCannotImportRuntime :
    legalImport MountPlane.profiles MountPlane.runtime = false := by decide

theorem profilesCannotImportServer :
    legalImport MountPlane.profiles MountPlane.server = false := by decide

theorem runtimeCannotImportServer :
    legalImport MountPlane.runtime MountPlane.server = false := by decide

theorem runtimeAndServerMayImportProfiles :
    legalImport MountPlane.runtime MountPlane.profiles = true ∧
    legalImport MountPlane.server MountPlane.profiles = true ∧
    legalImport MountPlane.profiles MountPlane.profiles = true := by decide

-- 14..18: Standalone cluster-router surface & unified CLI theorems
theorem clusterRouterManifestEqualsEleven :
    routerManifestEntries = 11 := by rfl

theorem clusterRouterLiveEqualsTwelve :
    routerLiveCount = 12 := by rfl

theorem clusterRouterConservesDualMethodItemRoute :
    routerLiveCount = routerManifestEntries + 1 := by rfl

theorem clusterRouterOrderConstraintsEqualsTwo :
    routerOrderConstraints = 2 := by rfl

theorem unifiedCliTotalFlagsEqualsThirtyOne :
    cliTotalFlags = 31 ∧ cliRuntimeModes = 5 := by decide

-- 19..21: Strict prefix-item (Audit F24) & fail-closed admin auth (Audit F25)
theorem strictPrefixItemRejectsEmpty :
    ∀ s, strictPrefixItem 0 s = false := by
  intro s
  simp [strictPrefixItem]

theorem strictPrefixItemRejectsTraversalSlash :
    ∀ len s, s > 0 → strictPrefixItem len s = false := by
  intro len s h
  have hne : s ≠ 0 := Nat.ne_of_gt h
  simp [strictPrefixItem, hne]

theorem failClosedAdminRejectsEmptySecret :
    ∀ b m, adminAuthFailClosed false b m = false := by
  intro b m
  rfl

-- 22..26: Plane-1 CUDA & OpenJev POO inheritance theorems
theorem cudaAdaEffectiveRulesEqualsTwelve :
    cudaAdaJsonRules + cudaGenesisRule = 12 := by rfl

theorem cudaHopperEffectiveRulesEqualsTwelve :
    cudaHopperJsonRules + cudaGenesisRule = 12 := by rfl

theorem cudaHardwareSlotPartitionEqualsNine :
    cudaHwInheritedSlots + cudaHwOverriddenSlots = 9 := by rfl

theorem openjevQuantVariantInheritsTwentyTwoSlots :
    openjevModelBaseSlots - openjevQuantOverrides = 22 := by rfl

theorem nestedProtoComposeAssociative :
    ∀ a b c, composeSlot a (composeSlot b c) = composeSlot (composeSlot a b) c := by
  intro a b c
  cases a <;> rfl

-- 27..30: Symbol codec, JSON inventory & standing zero-digit hygiene
theorem symbolCodecRejectsEmptyString :
    ∀ ok, symbolDecodeOk 0 ok = false := by
  intro ok
  simp [symbolDecodeOk]

theorem totalCanonicalJsonPrototypesEqualsSeventeen :
    totalJsonProtoCount = 17 := by rfl

theorem jsonProtoDeltaOverPriorPhaseIsNine :
    totalJsonProtoCount - 8 = 9 := by rfl

theorem hygieneGateRejectsUpwardProfileImport :
    ∀ k, k > 0 → layerHygieneOk k 0 0 0 0 0 1 797 0 0 = false := by
  intro k h
  have hne : k ≠ 0 := Nat.ne_of_gt h
  simp [layerHygieneOk, hne]

end Kontinuum.JsonProtoProfilesAndNamespaces
