import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Native `EMUU-KV`
Non-Prefix Structural Slab Reuse (`emmu-direct-arena` Plane-A Seqlock + DRed +
1-CB Metal Blit + `EpistemicChatIcsEmmuKv`):
- Plane-A seqlock `domain-tag` tenant fence + DRed bit-1 invalidation +
  thermodynamic phase transitions (`free`/`plasma`/`liquid`/`crystalline`).
- Model-blind slab blit bounds & SWA circular-ring safety.
- Mode 2 C4-canonical mount commutativity (`0-ULP` on pure Attn, fail-closed on GDN).
- Bounded UMA residency & zero-leak pinned-slot refusal on eviction.
- Automatic 22-variable framing + 4 kernel-checked oracle-preserving red-team
  delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.IcsSiliconEmmuKvSlab

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Prototype -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "mode2PureAttnReorderSavesPrefillTest",
            steps :=
              [ .call "actPublishEmmuSlot" [.int 1],
                .call "actPublishEmmuSlot" [.int 2],
                .call "actMountEmmuSlot" [.int 2, .bool true, .int 2, .int 20],
                .call "actMountEmmuSlot" [.int 1, .bool true, .int 2, .int 20],
                .expect (.conj [(v "lastRejected").not, (v "prefillSavedToks").eq (.int 320), v "invAll"]) ] },
          { name := "neg96SwaOverflowCaughtTest",
            steps :=
              [ .call "actPublishEmmuSlot" [.int 1],
                .reps 7 (.call "actMountEmmuSlot" [.int 1, .bool true, .int 1, .int 20]),
                .expect (.conj [v "lastRejected", (v "mountedPos").le (v "SWA_WIN"), v "invAll"]) ] },
          { name := "neg97StrictGdnReorderCaughtTest",
            steps :=
              [ .call "actSwitchModelMode" [.bool true],
                .call "actPublishEmmuSlot" [.int 1],
                .call "actMountEmmuSlot" [.int 1, .bool true, .int 1, .int 20],
                .expect (.conj [v "lastRejected", (v "prefillSavedToks").eq (.int 0), v "invAll"]) ] },
          { name := "mode1aGdnSingleBranchRestoreOkTest",
            steps :=
              [ .call "actSwitchModelMode" [.bool true],
                .call "actPublishEmmuSlot" [.int 1],
                .call "actMountEmmuSlot" [.int 1, .bool false, .int 1, .int 20],
                .expect (.conj [(v "lastRejected").not, (v "prefillSavedToks").eq (.int 160), v "invAll"]) ] },
          { name := "neg98CrossDomainAndDredCaughtTest",
            steps :=
              [ .call "actPublishEmmuSlot" [.int 3],
                .call "actMountEmmuSlot" [.int 3, .bool false, .int 1, .int 20],
                .expect (v "lastRejected"),
                .call "actPublishEmmuSlot" [.int 1],
                .call "actDredInvalidate" [.int 1],
                .call "actMountEmmuSlot" [.int 1, .bool false, .int 1, .int 20],
                .expect (.conj [v "lastRejected", (v "prefillSavedToks").eq (.int 0), v "invAll"]) ] },
          { name := "neg99PinnedEvictCaughtAndZeroLeakTest",
            steps :=
              [ .call "actPublishEmmuSlot" [.int 1],
                .call "actMountEmmuSlot" [.int 1, .bool false, .int 1, .int 20],
                .call "actEvictEmmuSlot" [.int 1],
                .expect ((v "lastRejected").and ((v "liveSlots").contains (.int 1))),
                .call "actUnpinTurn" [],
                .call "actEvictEmmuSlot" [.int 1],
                .expect (.conj [(v "lastRejected").not, (v "usedSlabMb").eq (.int 0), v "invAll"]) ] },
          { name := "neg101MaxwellSlowBlitCaughtTest",
            steps :=
              [ .call "actPublishEmmuSlot" [.int 1],
                .call "actMountEmmuSlot" [.int 1, .bool false, .int 25, .int 20],
                .expect (.conj [v "lastRejected", (v "prefillSavedToks").eq (.int 0), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invUmaBudgetBounded",
            expr := ((v "usedSlabMb").ge (.int 0)).and ((v "usedSlabMb").le (v "MAX_SLAB_MB")) },
          { name := "invMountedInBounds",
            expr := ((v "mountedPos").le (v "KV_CAP")).and ((v "hasGdn").or ((v "mountedPos").le (v "SWA_WIN"))) },
          { name := "invPinnedSubsetOfLive",
            expr := .method (v "pinnedSlots") "subseteq" [v "liveSlots"] },
          { name := "invPinnedNeverDred",
            expr := ((v "pinnedSlots").intersect (v "dredInvalidSlots")).eq .emptySet },
          { name := "invZeroViolations",
            expr := .conj
              [ (v "oobBlitAttempts").eq (.int 0),
                (v "crossDomainLeaks").eq (.int 0),
                (v "dredGhostHits").eq (.int 0),
                (v "strictGdnCorrupt").eq (.int 0),
                (v "pinnedEvictCount").eq (.int 0),
                (v "maxwellRegress").eq (.int 0) ] },
          { name := "invExactLiveBytes",
            expr := ((v "liveSlots").eq .emptySet).implies ((v "usedSlabMb").eq (.int 0)) } ],
      QntSpec.addActions
        [ { name := "actPublishEmmuSlot",
            params := [{ name := "sid", ty := .int, domain := v "SLOTS" }],
            guards := [(v "SLOTS").contains (v "sid"), ((v "liveSlots").contains (v "sid")).not],
            postGuardLets :=
              [ ("sz", (v "slotSizeMb").get (v "sid")),
                ("admit", ((v "usedSlabMb").add (v "sz")).le (v "MAX_SLAB_MB")) ],
            updates :=
              [ ("liveSlots", .ite (v "admit") ((v "liveSlots").union (.setLit [v "sid"])) (v "liveSlots")),
                ("dredInvalidSlots", .ite (v "admit")
                  ((v "dredInvalidSlots").exclude (.setLit [v "sid"])) (v "dredInvalidSlots")),
                ("slotThermoPhase", .ite (v "admit")
                  ((v "slotThermoPhase").set (v "sid") (.str "plasma")) (v "slotThermoPhase")),
                ("usedSlabMb", .ite (v "admit") ((v "usedSlabMb").add (v "sz")) (v "usedSlabMb")),
                ("lastRejected", (v "admit").not) ] },
          { name := "actDredInvalidate",
            params := [{ name := "sid", ty := .int, domain := v "SLOTS" }],
            guards :=
              [ (v "SLOTS").contains (v "sid"),
                (v "liveSlots").contains (v "sid"),
                ((v "pinnedSlots").contains (v "sid")).not ],
            updates :=
              [ ("dredInvalidSlots", (v "dredInvalidSlots").union (.setLit [v "sid"])),
                ("slotThermoPhase", (v "slotThermoPhase").set (v "sid") (.str "crystalline")),
                ("lastRejected", .bool false) ] },
          { name := "actMountEmmuSlot",
            params :=
              [ { name := "sid", ty := .int, domain := v "SLOTS" },
                { name := "isReorder", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "tBlit", ty := .int, domain := .setLit [.int 1, .int 5, .int 25] },
                { name := "tPrefill", ty := .int, fixedArg := some (.int 20) } ],
            guards := [(v "SLOTS").contains (v "sid"), (v "liveSlots").contains (v "sid")],
            postGuardLets :=
              [ ("len", (v "slotTokLen").get (v "sid")),
                ("nextPos", (v "mountedPos").add (v "len")),
                ("pcoreOk", .conj
                  [ ((v "dredInvalidSlots").contains (v "sid")).not,
                    ((v "slotDomainTag").get (v "sid")).eq (v "activeDomainTag"),
                    ((v "slotAnchor").get (v "sid")).eq (v "activeAnchor") ]),
                ("boundsOk", ((v "nextPos").le (v "KV_CAP")).and
                  (.ite (v "hasGdn") (.bool true) ((v "nextPos").le (v "SWA_WIN")))),
                ("gdnOk", (((v "isReorder").not).or ((v "hasGdn").not)).or
                  ((v "verifyTrack").eq (.str "measure-conserving-splice"))),
                ("maxwellOk", (v "tBlit").lt (v "tPrefill")),
                ("admit", .conj [v "pcoreOk", v "boundsOk", v "gdnOk", v "maxwellOk"]) ],
            updates :=
              [ ("mountedPos", .ite (v "admit") (v "nextPos") (v "mountedPos")),
                ("pinnedSlots", .ite (v "admit") ((v "pinnedSlots").union (.setLit [v "sid"])) (v "pinnedSlots")),
                ("prefillSavedToks", .ite (v "admit")
                  ((v "prefillSavedToks").add (v "len")) (v "prefillSavedToks")),
                ("lastRejected", (v "admit").not) ] },
          { name := "actUnpinTurn",
            updates :=
              [ ("pinnedSlots", .emptySet),
                ("mountedPos", v "ANCHOR_LEN"),
                ("lastRejected", .bool false) ] },
          { name := "actEvictEmmuSlot",
            params := [{ name := "sid", ty := .int, domain := v "SLOTS" }],
            guards := [(v "SLOTS").contains (v "sid"), (v "liveSlots").contains (v "sid")],
            postGuardLets :=
              [ ("sz", (v "slotSizeMb").get (v "sid")),
                ("canEvict", (((v "pinnedSlots").contains (v "sid")).not).and ((v "usedSlabMb").ge (v "sz"))) ],
            updates :=
              [ ("liveSlots", .ite (v "canEvict") ((v "liveSlots").exclude (.setLit [v "sid"])) (v "liveSlots")),
                ("dredInvalidSlots", .ite (v "canEvict")
                  ((v "dredInvalidSlots").exclude (.setLit [v "sid"])) (v "dredInvalidSlots")),
                ("slotThermoPhase", .ite (v "canEvict")
                  ((v "slotThermoPhase").set (v "sid") (.str "free")) (v "slotThermoPhase")),
                ("usedSlabMb", .ite (v "canEvict") ((v "usedSlabMb").sub (v "sz")) (v "usedSlabMb")),
                ("lastRejected", (v "canEvict").not) ] },
          { name := "actSwitchModelMode",
            params := [{ name := "nextGdn", ty := .bool, domain := .setLit [.bool false, .bool true] }],
            guards := [(v "pinnedSlots").eq .emptySet],
            updates :=
              [ ("hasGdn", v "nextGdn"),
                ("mountedPos", v "ANCHOR_LEN"),
                ("lastRejected", .bool false) ] } ],
      QntSpec.addVars
        [ { name := "hasGdn", ty := .bool, init := .bool false },
          { name := "verifyTrack", ty := .str, init := .str "strict-bit-zero-ulp" },
          { name := "activeDomainTag", ty := .int, init := .int 101 },
          { name := "activeAnchor", ty := .int, init := .int 7001 },
          { name := "usedSlabMb", ty := .int, init := .int 0 },
          { name := "liveSlots", ty := .set .int, init := .emptySet },
          { name := "dredInvalidSlots", ty := .set .int, init := .emptySet },
          { name := "pinnedSlots", ty := .set .int, init := .emptySet },
          { name := "slotDomainTag", ty := .map .int .int,
            init := .mapLit [(.int 1, .int 101), (.int 2, .int 101), (.int 3, .int 202)] },
          { name := "slotAnchor", ty := .map .int .int,
            init := .mapLit [(.int 1, .int 7001), (.int 2, .int 7001), (.int 3, .int 7001)] },
          { name := "slotThermoPhase", ty := .map .int .str,
            init := .mapLit [(.int 1, .str "free"), (.int 2, .str "free"), (.int 3, .str "free")] },
          { name := "slotSizeMb", ty := .map .int .int,
            init := .mapLit [(.int 1, .int 32), (.int 2, .int 32), (.int 3, .int 32)] },
          { name := "slotTokLen", ty := .map .int .int,
            init := .mapLit [(.int 1, .int 160), (.int 2, .int 160), (.int 3, .int 160)] },
          { name := "mountedPos", ty := .int, init := v "ANCHOR_LEN" },
          { name := "prefillSavedToks", ty := .int, init := .int 0 },
          { name := "oobBlitAttempts", ty := .int, init := .int 0 },
          { name := "crossDomainLeaks", ty := .int, init := .int 0 },
          { name := "dredGhostHits", ty := .int, init := .int 0 },
          { name := "strictGdnCorrupt", ty := .int, init := .int 0 },
          { name := "pinnedEvictCount", ty := .int, init := .int 0 },
          { name := "maxwellRegress", ty := .int, init := .int 0 },
          { name := "lastRejected", ty := .bool, init := .bool false } ],
      QntSpec.addConsts
        [ { name := "KV_CAP", value := .int 3072 },
          { name := "SWA_WIN", value := .int 1024 },
          { name := "MAX_SLAB_MB", value := .int 256 },
          { name := "ANCHOR_LEN", value := .int 48 },
          { name := "SLOTS", value := .setLit [.int 1, .int 2, .int 3] } ] ]
    (QntSpec.empty "ics_silicon_emmu_kv_slab_spec")

/-! ## 2. Four Red-Team Negative Mutants (Oracle-Preserving Delta Inheritance) -/

def neg1EvictPinnedSlab : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_evict_pinned_slab"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyEvictPinned",
          params := [{ name := "sid", ty := .int, domain := v "SLOTS" }],
          guards := [(v "pinnedSlots").contains (v "sid")],
          updates :=
            [ ("liveSlots", (v "liveSlots").exclude (.setLit [v "sid"])),
              ("pinnedEvictCount", (v "pinnedEvictCount").add (.int 1)) ] } ]

def neg2DredInvalidatePinned : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_dred_invalidate_pinned"
    [ QntSpec.setRuns [], QntSpec.dropActionGuard "actDredInvalidate" 2 ]

def neg3CrossDomainMount : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_cross_domain_mount"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyCrossDomainMount",
          params := [{ name := "sid", ty := .int, domain := v "SLOTS" }],
          guards :=
            [ (v "liveSlots").contains (v "sid"),
              ((v "slotDomainTag").get (v "sid")).ne (v "activeDomainTag") ],
          updates := [("crossDomainLeaks", (v "crossDomainLeaks").add (.int 1))] } ]

def neg4SwaOverflowBlit : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_swa_overflow_blit"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySwaOverflowMount",
          guards := [(v "hasGdn").not],
          updates :=
            [ ("mountedPos", (v "SWA_WIN").add (.int 160)),
              ("oobBlitAttempts", (v "oobBlitAttempts").add (.int 1)) ] } ]

theorem neg2_preserves_oracle :
    neg2DredInvalidatePinned.vars = positiveSpec.vars ∧
    neg2DredInvalidatePinned.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.dropActionGuard_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_silicon_emmu_kv_slab_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsSiliconEmmuKvSlabSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1EvictPinnedSlab, neg2DredInvalidatePinned, neg3CrossDomainMount, neg4SwaOverflowBlit]
  deltaBase := some "ics_silicon_emmu_kv_slab_base"

end Kontinuum.QuintProjection.IcsSiliconEmmuKvSlab
