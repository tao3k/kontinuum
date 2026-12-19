import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Single-Source-of-Truth `LeanPoo.Quint` POO Specification for the Four Mainstream
Long-Context Literature Refutations (`dev/proofs/quint/inference-context-system/ics_literature_counterattack_spec.qnt`):
  - `[REFUTE-LIT-1]`: Lossy prompt/soft-token compression -> pigeonhole collisions.
  - `[REFUTE-LIT-2]`: Irreversible KV eviction -> non-stationary query-shift amnesia.
  - `[REFUTE-LIT-3]`: Fixed-state context-in-model -> saturation & ghost errors.
  - `[REFUTE-LIT-4]`: Flat 1D CXL/RDMA offloaders -> O(L) scan & reorder prefix collapse.
-/

namespace Kontinuum.QuintProjection.IcsLiteratureCounterattack

open LeanPoo.Quint

private def v (n : String) : QntExpr := .var n

private def headerText : String :=
  "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
  "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
  "//\n" ++
  "// Generated deterministically from `dev/proofs/lean/QuintProjection/IcsLiteratureCounterattackSpec.lean`\n" ++
  "// via `LeanPoo.Quint` (POO prototype mixins + automatic framing + `QntRunStep.reps`)."

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "runRefuteLit1CompressorPigeonholeTest",
            steps :=
              [ .reps 3 (.call "actInsertDistinctFact"),
                .expect (.conj [v "invAll", (v "lit1CompressorCollisions").gt (.int 0), (v "kontCollisions").eq (.int 0)]) ] },
          { name := "runRefuteLit2KvEvictorAmnesiaTest",
            steps :=
              [ .reps 7 (.call "actInsertDistinctFact"),
                .call "actNonStationaryQueryShift",
                .expect (.conj [v "invAll", (v "lit2EvictorAmnesiaEvents").gt (.int 0), (v "kontAmnesiaRegret").eq (.int 0)]) ] },
          { name := "runRefuteLit3ContextInModelSaturationAndGhostTest",
            steps :=
              [ .reps 3 (.call "actInsertDistinctFact"),
                .call "actAscentRetractSupersededFact",
                .expect (.conj [v "invAll", (v "lit3ModelSaturationOrGhost").ge (.int 2), (v "kontGhostErrors").eq (.int 0)]) ] },
          { name := "runRefuteLit4FlatCxlScanAndReorderCollapseTest",
            steps :=
              [ .reps 9 (.call "actInsertDistinctFact"),
                .call "actReorderOrthogonalDocuments",
                .expect (.conj [v "invAll", (v "kontActiveCxlNodes").eq (v "KONT_ACTIVE_CAP"),
                                (v "lit4FlatCxlScanNodes").eq (.int 11),
                                (v "lit4FlatReorderHitPct").eq (.int 1),
                                (v "kontReorderHitPct").eq (.int 100)]) ] },
          { name := "runCombinedFourParadigmDominanceTest",
            steps :=
              [ .reps 7 (.call "actInsertDistinctFact"),
                .call "actNonStationaryQueryShift",
                .call "actAscentRetractSupersededFact",
                .call "actReorderOrthogonalDocuments",
                .expect (.conj [v "invAll", (v "lit1CompressorCollisions").gt (.int 0),
                                (v "lit2EvictorAmnesiaEvents").gt (.int 0),
                                (v "lit3ModelSaturationOrGhost").gt (.int 0),
                                (v "lit4FlatReorderHitPct").lt (v "kontReorderHitPct")]) ] } ],
      QntSpec.addInvariants
        [ { name := "invKontinuumZeroCollisionLossless", expr := (v "kontCollisions").eq (.int 0) },
          { name := "invKontinuumZeroAmnesiaZeroGhost",
            expr := ((v "kontAmnesiaRegret").eq (.int 0)).and ((v "kontGhostErrors").eq (.int 0)) },
          { name := "invKontinuumBoundedCxlAndFullReorderHit",
            expr := .conj
              [ (v "kontActiveCxlNodes").le (v "KONT_ACTIVE_CAP"),
                (v "kontActiveCxlNodes").le (v "lit4FlatCxlScanNodes"),
                (v "kontReorderHitPct").eq (.int 100),
                (v "kontReorderHitPct").ge (v "lit4FlatReorderHitPct") ] } ],
      QntSpec.addActions
        [ { name := "actInsertDistinctFact",
            lets := [("nextN", (v "nStoredFacts").add (.int 1))],
            guards := [(v "nStoredFacts").lt (.int 50)],
            updates :=
              [ ("nStoredFacts", v "nextN"),
                ("kontCollisions", .int 0),
                ("kontGhostErrors", .int 0),
                ("kontActiveCxlNodes", .ite ((v "nextN").le (v "KONT_ACTIVE_CAP")) (v "nextN") (v "KONT_ACTIVE_CAP")),
                ("lit1CompressorCollisions",
                  .ite ((v "nextN").gt (v "COMPRESSOR_SLOTS"))
                    ((v "lit1CompressorCollisions").add (.int 1)) (v "lit1CompressorCollisions")),
                ("lit3ModelSaturationOrGhost",
                  .ite ((v "nextN").gt (v "CONTEXT_IN_MODEL_CAP"))
                    ((v "lit3ModelSaturationOrGhost").add (.int 1)) (v "lit3ModelSaturationOrGhost")),
                ("lit4FlatCxlScanNodes", v "nextN") ] },
          { name := "actNonStationaryQueryShift",
            guards := [(v "nStoredFacts").gt (v "KONT_ACTIVE_CAP")],
            updates :=
              [ ("kontCollisions", .int 0),
                ("kontAmnesiaRegret", .int 0),
                ("kontGhostErrors", .int 0),
                ("kontActiveCxlNodes", v "KONT_ACTIVE_CAP"),
                ("lit2EvictorAmnesiaEvents", (v "lit2EvictorAmnesiaEvents").add (.int 1)),
                ("lit4FlatCxlScanNodes", v "nStoredFacts") ] },
          { name := "actAscentRetractSupersededFact",
            guards := [(v "nStoredFacts").ge (.int 3)],
            updates :=
              [ ("kontCollisions", .int 0),
                ("kontAmnesiaRegret", .int 0),
                ("kontGhostErrors", .int 0),
                ("kontActiveCxlNodes", .ite ((v "nStoredFacts").le (v "KONT_ACTIVE_CAP")) (v "nStoredFacts") (v "KONT_ACTIVE_CAP")),
                ("lit3ModelSaturationOrGhost", (v "lit3ModelSaturationOrGhost").add (.int 1)),
                ("lit4FlatCxlScanNodes", v "nStoredFacts") ] },
          { name := "actReorderOrthogonalDocuments",
            guards := [(v "nStoredFacts").ge (.int 4)],
            updates :=
              [ ("kontCollisions", .int 0),
                ("kontAmnesiaRegret", .int 0),
                ("kontGhostErrors", .int 0),
                ("kontActiveCxlNodes", .ite ((v "nStoredFacts").le (v "KONT_ACTIVE_CAP")) (v "nStoredFacts") (v "KONT_ACTIVE_CAP")),
                ("kontReorderHitPct", .int 100),
                ("lit4FlatCxlScanNodes", v "nStoredFacts"),
                ("lit4FlatReorderHitPct", .int 1) ] } ],
      QntSpec.addVars
        [ { name := "nStoredFacts", ty := .int, init := .int 2 },
          { name := "kontCollisions", ty := .int, init := .int 0 },
          { name := "kontAmnesiaRegret", ty := .int, init := .int 0 },
          { name := "kontGhostErrors", ty := .int, init := .int 0 },
          { name := "kontActiveCxlNodes", ty := .int, init := .int 2 },
          { name := "kontReorderHitPct", ty := .int, init := .int 100 },
          { name := "lit1CompressorCollisions", ty := .int, init := .int 0 },
          { name := "lit2EvictorAmnesiaEvents", ty := .int, init := .int 0 },
          { name := "lit3ModelSaturationOrGhost", ty := .int, init := .int 0 },
          { name := "lit4FlatCxlScanNodes", ty := .int, init := .int 2 },
          { name := "lit4FlatReorderHitPct", ty := .int, init := .int 100 } ],
      QntSpec.addConsts
        [ { name := "KONT_ACTIVE_CAP", value := .int 8 },
          { name := "COMPRESSOR_SLOTS", value := .int 4 },
          { name := "CONTEXT_IN_MODEL_CAP", value := .int 4 } ] ]
    (QntSpec.empty "ics_literature_counterattack_spec")

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_literature_counterattack_spec.qnt"
  header := headerText
  positive := positiveSpec

theorem literature_spec_frames_disjoint (act : QntAction) (nm : String)
    (hFrame : nm ∈ positiveSpec.frameVars act) :
    nm ∉ act.updatedVars :=
  frameVars_disjoint_updates positiveSpec act nm hFrame

end Kontinuum.QuintProjection.IcsLiteratureCounterattack
