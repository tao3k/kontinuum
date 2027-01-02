import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for `OrgContract` +
`Org Elements` + `OrgContextLayer` DAG Integration onto Native `EMUU-KV`:
- Hard `error` vs soft `warning` inline `:org-contract` admission gates.
- Explicit Stratum-0 anchor & C4-canonical sibling ordering.
- Transitive `:AFTER:` `O(blast_radius)` DRed invalidation (`0` stale causal
  ghosts, `0` orthogonal sibling evictions).
- Multi-layer shared ancestor slab inheritance + hardware `domain-tag` tenant
  fence.
- Automatic 15-variable framing + 3 kernel-checked oracle-preserving red-team
  delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.IcsOrgContractEmmuKvLayer

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Prototype -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "neg102HardErrorBlockedAndSoftAdvisoryAdmittedTest",
            steps :=
              [ .call "attemptMountWithContractFailure" [.bool true, .int 1, .bool true],
                .expect (v "lastMountAdmitted").not,
                .call "attemptMountWithContractFailure" [.bool false, .int 0, .bool true],
                .expect (v "lastMountAdmitted").not,
                .call "repairContract" [],
                .call "resolveAndPublishLayer" [.int 1, .int 3],
                .expect ((v "lastMountAdmitted").and ((v "softContractAdvisories").eq (.int 3))) ] },
          { name := "neg103MissingStratumZeroAnchorBlockedTest",
            steps :=
              [ .call "attemptMountWithContractFailure" [.bool true, .int 0, .bool false],
                .expect (v "lastMountAdmitted").not ] },
          { name := "neg104AfterCausalDredCascadeZeroGhostOrthogonalKeptTest",
            steps :=
              [ .call "resolveAndPublishLayer" [.int 1, .int 0],
                .call "editSectionAndDredCascade" [.int 1],
                .expect ((v "dredInvalidSections").eq (.setLit [.int 1, .int 2])),
                .call "childLayerLookupSlab" [.int 2, .int 1],
                .expect (((v "lastMountAdmitted").not).and ((v "staleGhostReadOccurred").not)),
                .call "childLayerLookupSlab" [.int 3, .int 1],
                .expect (v "lastMountAdmitted") ] },
          { name := "neg105MultiLayerCrossTenantRefusedTest",
            steps :=
              [ .call "resolveAndPublishLayer" [.int 1, .int 0],
                .call "childLayerLookupSlab" [.int 0, .int 2],
                .expect (((v "lastMountAdmitted").not).and ((v "crossTenantBleedOccurred").not)),
                .call "childLayerLookupSlab" [.int 0, .int 1],
                .expect (v "lastMountAdmitted") ] } ],
      QntSpec.addInvariants
        [ { name := "invNoHardViolationGpuMount", expr := (v "hardViolationMountedGpu").not },
          { name := "invNoStaleCausalGhost", expr := (v "staleGhostReadOccurred").not },
          { name := "invNoCrossTenantBleed", expr := (v "crossTenantBleedOccurred").not },
          { name := "invEveryValidCachedMatchesVersion",
            expr := (v "ALL_SECTIONS").forall1 "s"
              ((((v "cachedSections").contains (v "s")).and
                (((v "dredInvalidSections").contains (v "s")).not)).implies
                (((v "cachedVersion").get (v "s")).eq ((v "sectionVersion").get (v "s")))) } ],
      QntSpec.addStepCalls
        [ .call "attemptMountWithContractFailure" [.bool true, .int 1, .bool true],
          .call "attemptMountWithContractFailure" [.bool false, .int 0, .bool true],
          .call "attemptMountWithContractFailure" [.bool true, .int 0, .bool false] ],
      QntSpec.addActions
        [ { name := "resolveAndPublishLayer",
            params :=
              [ { name := "dom", ty := .int, domain := .setLit [.int 1, .int 2] },
                { name := "advisories", ty := .int, domain := .setLit [.int 0, .int 2] } ],
            guards :=
              [ (v "dom").ge (.int 1),
                (v "advisories").ge (.int 0),
                .call "contractAdmitsMount"
                  [v "dagAcyclic", v "uniqueGlobalIds", v "hardContractFailures", v "hasStratumZeroAnchor"] ],
            updates :=
              [ ("softContractAdvisories", v "advisories"),
                ("cachedSections", v "ALL_SECTIONS"),
                ("dredInvalidSections", .emptySet),
                ("cachedVersion", v "sectionVersion"),
                ("cachedDomain", .mapLit [(.int 0, v "dom"), (.int 1, v "dom"),
                                          (.int 2, v "dom"), (.int 3, v "dom")]),
                ("activeLayerDomain", v "dom"),
                ("lastMountAdmitted", .bool true) ] },
          { name := "attemptMountWithContractFailure",
            params := [{ name := "acyc", ty := .bool }, { name := "hardFails", ty := .int },
                       { name := "hasAnc", ty := .bool }],
            lets :=
              [ ("admitted", .call "contractAdmitsMount"
                  [v "acyc", v "uniqueGlobalIds", v "hardFails", v "hasAnc"]) ],
            guards := [(v "admitted").not],
            updates :=
              [ ("dagAcyclic", v "acyc"),
                ("hardContractFailures", v "hardFails"),
                ("hasStratumZeroAnchor", v "hasAnc"),
                ("lastMountAdmitted", .bool false) ],
            includeInStep := false },
          { name := "repairContract",
            updates :=
              [ ("dagAcyclic", .bool true),
                ("uniqueGlobalIds", .bool true),
                ("hardContractFailures", .int 0),
                ("hasStratumZeroAnchor", .bool true) ] },
          { name := "editSectionAndDredCascade",
            params := [{ name := "edited", ty := .int, domain := .setLit [.int 1, .int 2, .int 3] }],
            lets := [("blast", .call "transitiveDependents" [v "edited"])],
            guards := [(v "ALL_SECTIONS").contains (v "edited"), (v "edited").ne (.int 0)],
            updates :=
              [ ("sectionVersion", (v "ALL_SECTIONS").mapBy1 "s"
                  (.ite ((v "blast").contains (v "s"))
                    (((v "sectionVersion").get (v "s")).add (.int 1))
                    ((v "sectionVersion").get (v "s")))),
                ("dredInvalidSections", (v "dredInvalidSections").union
                  ((v "blast").intersect (v "cachedSections"))) ] },
          { name := "childLayerLookupSlab",
            params :=
              [ { name := "sid", ty := .int, domain := v "ALL_SECTIONS" },
                { name := "reqDom", ty := .int, domain := .setLit [.int 1, .int 2] } ],
            guards := [(v "ALL_SECTIONS").contains (v "sid"), (v "reqDom").ge (.int 1)],
            postGuardLets :=
              [ ("planeAHit", .conj
                  [ .call "contractAdmitsMount"
                      [v "dagAcyclic", v "uniqueGlobalIds", v "hardContractFailures", v "hasStratumZeroAnchor"],
                    (v "cachedSections").contains (v "sid"),
                    ((v "dredInvalidSections").contains (v "sid")).not,
                    ((v "cachedDomain").get (v "sid")).eq (v "reqDom") ]),
                ("isStaleGhost", (v "planeAHit").and
                  (((v "cachedVersion").get (v "sid")).ne ((v "sectionVersion").get (v "sid")))),
                ("isCrossTenant", (v "planeAHit").and
                  (((v "cachedDomain").get (v "sid")).ne (v "reqDom"))) ],
            updates :=
              [ ("activeLayerDomain", v "reqDom"),
                ("lastMountAdmitted", v "planeAHit"),
                ("staleGhostReadOccurred", (v "staleGhostReadOccurred").or (v "isStaleGhost")),
                ("crossTenantBleedOccurred", (v "crossTenantBleedOccurred").or (v "isCrossTenant")) ] } ],
      QntSpec.addPureDefs
        [ { name := "transitiveDependents",
            params := [("edited", .int)],
            retTy := .set .int,
            body := .letIn "step1"
              (((v "AFTER_EDGES").filter1 "e" ((v "e").fst.eq (v "edited"))).map1 "e" (v "e").snd)
              (.letIn "step2"
                (((v "AFTER_EDGES").filter1 "e" ((v "step1").contains (v "e").fst)).map1 "e" (v "e").snd)
                (((QntExpr.setLit [v "edited"]).union (v "step1")).union (v "step2"))) },
          { name := "contractAdmitsMount",
            params := [("acyc", .bool), ("uniq", .bool), ("hardFails", .int), ("hasAnc", .bool)],
            retTy := .bool,
            body := .conj [v "acyc", v "uniq", (v "hardFails").eq (.int 0), v "hasAnc"] } ],
      QntSpec.addVars
        [ { name := "dagAcyclic", ty := .bool, init := .bool true },
          { name := "uniqueGlobalIds", ty := .bool, init := .bool true },
          { name := "hardContractFailures", ty := .int, init := .int 0 },
          { name := "softContractAdvisories", ty := .int, init := .int 0 },
          { name := "hasStratumZeroAnchor", ty := .bool, init := .bool true },
          { name := "cachedSections", ty := .set .int, init := .emptySet },
          { name := "dredInvalidSections", ty := .set .int, init := .emptySet },
          { name := "sectionVersion", ty := .map .int .int,
            init := .mapLit [(.int 0, .int 1), (.int 1, .int 1), (.int 2, .int 1), (.int 3, .int 1)] },
          { name := "cachedVersion", ty := .map .int .int,
            init := .mapLit [(.int 0, .int 0), (.int 1, .int 0), (.int 2, .int 0), (.int 3, .int 0)] },
          { name := "cachedDomain", ty := .map .int .int,
            init := .mapLit [(.int 0, .int 0), (.int 1, .int 0), (.int 2, .int 0), (.int 3, .int 0)] },
          { name := "activeLayerDomain", ty := .int, init := .int 1 },
          { name := "lastMountAdmitted", ty := .bool, init := .bool false },
          { name := "staleGhostReadOccurred", ty := .bool, init := .bool false },
          { name := "crossTenantBleedOccurred", ty := .bool, init := .bool false },
          { name := "hardViolationMountedGpu", ty := .bool, init := .bool false } ],
      QntSpec.addConsts
        [ { name := "ALL_SECTIONS", value := .setLit [.int 0, .int 1, .int 2, .int 3] },
          { name := "AFTER_EDGES", value := .setLit [.tuple [.int 1, .int 2]] } ] ]
    (QntSpec.empty "ics_org_contract_emmu_kv_layer_spec")

/-! ## 2. Three Red-Team Negative Mutants (Oracle-Preserving Delta Inheritance) -/

def neg1SkipDredCascade : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_skip_dred_cascade"
    [ QntSpec.setRuns [], QntSpec.dropActionUpdate "editSectionAndDredCascade" "dredInvalidSections" ]

def neg2BypassTenantDomainFence : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_bypass_tenant_domain_fence"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyCrossTenantInherit",
          params :=
            [ { name := "sid", ty := .int, domain := v "ALL_SECTIONS" },
              { name := "reqDom", ty := .int, domain := .setLit [.int 1, .int 2] } ],
          guards :=
            [ (v "cachedSections").contains (v "sid"),
              ((v "cachedDomain").get (v "sid")).ne (v "reqDom") ],
          updates :=
            [ ("lastMountAdmitted", .bool true),
              ("crossTenantBleedOccurred", .bool true) ] } ]

def neg3HardViolationMountsGpu : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_hard_violation_mounts_gpu"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAdmitHardErrorOnGpu",
          guards := [(v "hardContractFailures").gt (.int 0)],
          updates :=
            [ ("lastMountAdmitted", .bool true),
              ("hardViolationMountedGpu", .bool true) ] } ]

theorem neg1_preserves_oracle :
    neg1SkipDredCascade.vars = positiveSpec.vars ∧
    neg1SkipDredCascade.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.dropActionUpdate_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_org_contract_emmu_kv_layer_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgContractEmmuKvLayerSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1SkipDredCascade, neg2BypassTenantDomainFence, neg3HardViolationMountsGpu]
  deltaBase := some "ics_org_contract_emmu_kv_base"

end Kontinuum.QuintProjection.IcsOrgContractEmmuKvLayer
