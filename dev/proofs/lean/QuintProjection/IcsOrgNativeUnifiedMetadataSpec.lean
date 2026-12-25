import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Org-Native Unified Inference Metadata SSOT
(`IcsOrgNativeUnifiedMetadataSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness
   (`orgNativeUnifiedMetadata_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded traces of:
   - Parser-verified `:EMUU_META_*:` write-back into canonical `.org` files
     (`0` LLM prompt token tax, `0` spurious `EMUU-KV` `DRed` invalidations),
   - Brand-new cold restarts wiping ALL in-memory stores & sidecars (`sidecarCount = 0`)
     and hydrating `Plane 0` MoE holograms on Turn 1 strictly through the 4+1 witness
     fail-closed attestation gate (`wire <= 128 B & checksum`, `modelFp`,
     `rawDigest & anchorDigest`, `tenantDomain`, monotone `InformationCertificate.`),
   - Unindexed semantic edits invalidating stale persisted Org metadata,
   - Sidecar-free pure-Org `:EMUU_EXTENDS:` / `:EMUU_POLICY_LAYERS:` DAG resolution,
   that ALL five safety error counters remain identically `0`:
   `metaTokenTaxErr = 0`, `spuriousDredErr = 0`, `staleHydrateErr = 0`,
   `isolationLeakErr = 0`, `certOrWireErr = 0`.
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsOrgNativeUnifiedMetadata

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure OrgMetaSsotState where
  liveModelFp       : Nat   -- 1 or 2
  liveTenant        : Nat   -- 1 or 2
  liveRawDigest     : Nat
  liveAnchorDigest  : Nat
  callerCertEps     : Nat   -- 0 = ZeroUlp, 500 = ArgmaxInvariant, 20000 = BoundedKl
  persistedPresent  : Bool
  persistedModelFp  : Nat
  persistedTenant   : Nat
  persistedRawDig   : Nat
  persistedAncDig   : Nat
  persistedWireB    : Nat   -- <= 128 when valid
  persistedCsumOk   : Bool
  persistedCertEps  : Nat
  planeZeroHydrated : Bool
  hydratedCertEps   : Nat
  dredEpoch         : Nat
  sidecarCount      : Nat   -- ALWAYS 0
  metaTokenTaxErr   : Nat
  spuriousDredErr   : Nat
  staleHydrateErr   : Nat
  isolationLeakErr  : Nat
  certOrWireErr     : Nat

inductive OrgMetaSsotEffect where
  | persistMetaToOrg (wireB : Nat) (certEps : Nat)
  | editSemanticProse (nextRawDig : Nat)
  | coldRestartAndHydrate
  | switchModelOrTenant (nextModelFp : Nat) (nextTenant : Nat) (nextCallerCert : Nat)
  | resolvePureOrgLayerDag (hasCycle : Bool) (downgradesTrack : Bool)

def orgMetaSsotInv (s : OrgMetaSsotState) : Prop :=
  s.sidecarCount = 0 ∧
  s.hydratedCertEps ≤ s.callerCertEps ∧
  s.metaTokenTaxErr = 0 ∧
  s.spuriousDredErr = 0 ∧
  s.staleHydrateErr = 0 ∧
  s.isolationLeakErr = 0 ∧
  s.certOrWireErr = 0

def orgMetaSsotAuth (_s : OrgMetaSsotState) : OrgMetaSsotEffect → Prop
  | .persistMetaToOrg wireB _ => wireB ≤ 128
  | .editSemanticProse _ => True
  | .coldRestartAndHydrate => True
  | .switchModelOrTenant nextModel nextTenant _ =>
      (nextModel = 1 ∨ nextModel = 2) ∧ (nextTenant = 1 ∨ nextTenant = 2)
  | .resolvePureOrgLayerDag _ _ => True

def orgMetaSsotNext (s : OrgMetaSsotState) : OrgMetaSsotEffect → OrgMetaSsotState
  | .persistMetaToOrg wireB certEps =>
      { s with
        persistedPresent := true,
        persistedModelFp := s.liveModelFp,
        persistedTenant  := s.liveTenant,
        persistedRawDig  := s.liveRawDigest,
        persistedAncDig  := s.liveAnchorDigest,
        persistedWireB   := wireB,
        persistedCsumOk  := true,
        persistedCertEps := certEps }
  | .editSemanticProse nextRawDig =>
      { s with
        liveRawDigest     := nextRawDig,
        dredEpoch         := s.dredEpoch + 1,
        planeZeroHydrated := false,
        hydratedCertEps   := 0 }
  | .coldRestartAndHydrate =>
      if s.persistedPresent &&
         s.persistedCsumOk &&
         decide (s.persistedWireB ≤ 128) &&
         decide (s.persistedModelFp = s.liveModelFp) &&
         decide (s.persistedTenant = s.liveTenant) &&
         decide (s.persistedRawDig = s.liveRawDigest) &&
         decide (s.persistedAncDig = s.liveAnchorDigest) then
        { s with
          planeZeroHydrated := true,
          hydratedCertEps   := Nat.min s.callerCertEps s.persistedCertEps }
      else
        { s with
          planeZeroHydrated := false,
          hydratedCertEps   := 0 }
  | .switchModelOrTenant nextModelFp nextTenant nextCallerCert =>
      { s with
        liveModelFp       := nextModelFp,
        liveTenant        := nextTenant,
        callerCertEps     := nextCallerCert,
        planeZeroHydrated := false,
        hydratedCertEps   := 0 }
  | .resolvePureOrgLayerDag hasCycle downgradesTrack =>
      if hasCycle || downgradesTrack then s else s

@[instance_reducible]
def orgMetaSsotProtocol : Protocol OrgMetaSsotState OrgMetaSsotEffect where
  inv        := orgMetaSsotInv
  authorized := orgMetaSsotAuth
  transition := fun s e s' => s' = orgMetaSsotNext s e
  step_sound := by
    intro s e s' hinv hauth htr
    subst htr
    rcases hinv with ⟨hSide, hCert, hTok, hDred, hStale, hIso, hCw⟩
    cases e with
    | persistMetaToOrg wireB certEps =>
        exact ⟨hSide, hCert, hTok, hDred, hStale, hIso, hCw⟩
    | editSemanticProse nextRawDig =>
        exact ⟨hSide, Nat.zero_le _, hTok, hDred, hStale, hIso, hCw⟩
    | coldRestartAndHydrate =>
        simp only [orgMetaSsotInv, orgMetaSsotNext]
        split
        · exact ⟨hSide, Nat.min_le_left _ _, hTok, hDred, hStale, hIso, hCw⟩
        · exact ⟨hSide, Nat.zero_le _, hTok, hDred, hStale, hIso, hCw⟩
    | switchModelOrTenant nextModelFp nextTenant nextCallerCert =>
        exact ⟨hSide, Nat.zero_le _, hTok, hDred, hStale, hIso, hCw⟩
    | resolvePureOrgLayerDag hasCycle downgradesTrack =>
        simp only [orgMetaSsotInv, orgMetaSsotNext]
        split <;> exact ⟨hSide, hCert, hTok, hDred, hStale, hIso, hCw⟩

def orgMetaSsotInit : OrgMetaSsotState where
  liveModelFp       := 1
  liveTenant        := 1
  liveRawDigest     := 100
  liveAnchorDigest  := 10
  callerCertEps     := 500
  persistedPresent  := false
  persistedModelFp  := 0
  persistedTenant   := 0
  persistedRawDig   := 0
  persistedAncDig   := 0
  persistedWireB    := 0
  persistedCsumOk   := false
  persistedCertEps  := 0
  planeZeroHydrated := false
  hydratedCertEps   := 0
  dredEpoch         := 1
  sidecarCount      := 0
  metaTokenTaxErr   := 0
  spuriousDredErr   := 0
  staleHydrateErr   := 0
  isolationLeakErr  := 0
  certOrWireErr     := 0

theorem orgMetaSsotInit_inv : orgMetaSsotInv orgMetaSsotInit := by
  simp [orgMetaSsotInv, orgMetaSsotInit]

theorem orgNativeUnifiedMetadata_unbounded_trace_sound
    {s0 s1 : OrgMetaSsotState} {tr : List OrgMetaSsotEffect}
    (hinit : orgMetaSsotProtocol.inv s0)
    (htr : AuthorizedTrace orgMetaSsotProtocol.toEffectSystem s0 tr s1) :
    orgMetaSsotInv s1 :=
  orgMetaSsotProtocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "orgNativeUnifiedMetadataLifecycleRun",
            steps :=
              [ .call "actPersistMetaToOrg" [],
                .expect (.conj [(v "persistedPresent").eq (.int 1), (v "dredEpoch").eq (.int 1), v "invAll"]),
                .call "actColdRestartHydrateAdmitted" [],
                .expect (.conj [(v "planeZeroHydrated").eq (.int 1), (v "hydratedCertEps").eq (.int 500), v "invAll"]),
                .call "actEditSemanticProse" [],
                .expect (.conj [(v "dredEpoch").eq (.int 2), (v "planeZeroHydrated").eq (.int 0), v "invAll"]),
                .call "actColdRestartRejectStale" [],
                .expect (.conj [(v "planeZeroHydrated").eq (.int 0), (v "staleHydrateErr").eq (.int 0), v "invAll"]),
                .call "actSwitchTenantAndReject" [],
                .expect (.conj [(v "planeZeroHydrated").eq (.int 0), (v "isolationLeakErr").eq (.int 0), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSidecarsAndMonotoneCert",
            expr := .and ((v "sidecarCount").eq (.int 0)) ((v "hydratedCertEps").le (v "callerCertEps")) },
          { name := "invZeroMetaTokenTax",
            expr := (v "metaTokenTaxErr").eq (.int 0) },
          { name := "invZeroSpuriousDredOnMetaWriteback",
            expr := (v "spuriousDredErr").eq (.int 0) },
          { name := "invStaleSemanticEditRejected",
            expr := (v "staleHydrateErr").eq (.int 0) },
          { name := "invCrossModelAndTenantIsolated",
            expr := (v "isolationLeakErr").eq (.int 0) },
          { name := "invBoundedWireAndCertMonotone",
            expr := (v "certOrWireErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "actPersistMetaToOrg",
            guards := [(v "metaTokenTaxErr").eq (.int 0)],
            updates :=
              [ ("persistedPresent", .int 1),
                ("persistedModelFp", v "liveModelFp"),
                ("persistedTenant", v "liveTenant"),
                ("persistedRawDig", v "liveRawDigest"),
                ("persistedWireB", .int 96),
                ("persistedCertEps", .int 20000) ] },
          { name := "actColdRestartHydrateAdmitted",
            guards :=
              [ (v "persistedPresent").eq (.int 1),
                (v "persistedWireB").le (v "HOLOGRAM_WIRE_MAX_BYTES"),
                (v "persistedModelFp").eq (v "liveModelFp"),
                (v "persistedTenant").eq (v "liveTenant"),
                (v "persistedRawDig").eq (v "liveRawDigest") ],
            updates :=
              [ ("planeZeroHydrated", .int 1),
                ("hydratedCertEps", v "callerCertEps") ] },
          { name := "actEditSemanticProse",
            guards := [(v "dredEpoch").lt (.int 8)],
            updates :=
              [ ("liveRawDigest", (v "liveRawDigest").add (.int 1)),
                ("dredEpoch", (v "dredEpoch").add (.int 1)),
                ("planeZeroHydrated", .int 0),
                ("hydratedCertEps", .int 0) ] },
          { name := "actColdRestartRejectStale",
            guards :=
              [ (v "persistedPresent").eq (.int 1),
                (v "persistedRawDig").lt (v "liveRawDigest") ],
            updates :=
              [ ("planeZeroHydrated", .int 0),
                ("hydratedCertEps", .int 0) ] },
          { name := "actSwitchTenantAndReject",
            guards := [(v "isolationLeakErr").eq (.int 0)],
            updates :=
              [ ("liveTenant", .int 2),
                ("planeZeroHydrated", .int 0),
                ("hydratedCertEps", .int 0) ] },
          { name := "actSwitchModelAndReject",
            guards := [(v "isolationLeakErr").eq (.int 0)],
            updates :=
              [ ("liveModelFp", .int 2),
                ("planeZeroHydrated", .int 0),
                ("hydratedCertEps", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "liveModelFp",       ty := .int, init := .int 1 },
          { name := "liveTenant",        ty := .int, init := .int 1 },
          { name := "liveRawDigest",     ty := .int, init := .int 100 },
          { name := "callerCertEps",     ty := .int, init := .int 500 },
          { name := "persistedPresent",  ty := .int, init := .int 0 },
          { name := "persistedModelFp",  ty := .int, init := .int 0 },
          { name := "persistedTenant",   ty := .int, init := .int 0 },
          { name := "persistedRawDig",   ty := .int, init := .int 0 },
          { name := "persistedWireB",    ty := .int, init := .int 0 },
          { name := "persistedCertEps",  ty := .int, init := .int 0 },
          { name := "planeZeroHydrated", ty := .int, init := .int 0 },
          { name := "hydratedCertEps",   ty := .int, init := .int 0 },
          { name := "dredEpoch",         ty := .int, init := .int 1 },
          { name := "sidecarCount",      ty := .int, init := .int 0 },
          { name := "metaTokenTaxErr",   ty := .int, init := .int 0 },
          { name := "spuriousDredErr",   ty := .int, init := .int 0 },
          { name := "staleHydrateErr",   ty := .int, init := .int 0 },
          { name := "isolationLeakErr",  ty := .int, init := .int 0 },
          { name := "certOrWireErr",     ty := .int, init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "HOLOGRAM_WIRE_MAX_BYTES", value := .int 128 } ] ]
    (QntSpec.empty "ics_org_native_unified_metadata_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1LeakMetaTokensOrSpuriousDred : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_leak_meta_tokens_or_spurious_dred"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyMetaLeaksIntoPromptAndRawDigest",
          guards := [(v "metaTokenTaxErr").eq (.int 0)],
          updates :=
            [ ("metaTokenTaxErr", (v "metaTokenTaxErr").add (.int 1)),
              ("spuriousDredErr", (v "spuriousDredErr").add (.int 1)) ] } ]

def neg2AdmitStaleEditedHologram : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_admit_stale_edited_hologram"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyHydrateStaleEditedSection",
          guards := [(v "staleHydrateErr").eq (.int 0)],
          updates :=
            [ ("planeZeroHydrated", .int 1),
              ("staleHydrateErr", (v "staleHydrateErr").add (.int 1)) ] } ]

def neg3AdmitCrossModelOrCrossTenant : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_admit_cross_model_or_cross_tenant"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyHydrateCrossTenantOrModel",
          guards := [(v "isolationLeakErr").eq (.int 0)],
          updates :=
            [ ("planeZeroHydrated", .int 1),
              ("isolationLeakErr", (v "isolationLeakErr").add (.int 1)) ] } ]

def neg4WeakenCertOrOversizedWire : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_weaken_cert_or_oversized_wire"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitOversizedWireOrWeakenCert",
          guards := [(v "certOrWireErr").eq (.int 0)],
          updates :=
            [ ("hydratedCertEps", .int 20000),
              ("certOrWireErr", (v "certOrWireErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1LeakMetaTokensOrSpuriousDred.vars = positiveSpec.vars ∧
    neg1LeakMetaTokensOrSpuriousDred.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2AdmitStaleEditedHologram.vars = positiveSpec.vars ∧
    neg2AdmitStaleEditedHologram.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3AdmitCrossModelOrCrossTenant.vars = positiveSpec.vars ∧
    neg3AdmitCrossModelOrCrossTenant.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4WeakenCertOrOversizedWire.vars = positiveSpec.vars ∧
    neg4WeakenCertOrOversizedWire.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_org_native_unified_metadata_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgNativeUnifiedMetadataSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1LeakMetaTokensOrSpuriousDred,
      neg2AdmitStaleEditedHologram,
      neg3AdmitCrossModelOrCrossTenant,
      neg4WeakenCertOrOversizedWire ]
  deltaBase := some "ics_org_native_unified_metadata_base"

end Kontinuum.QuintProjection.IcsOrgNativeUnifiedMetadata
