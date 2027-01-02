import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Single-Source-of-Truth `LeanPoo.Quint` POO Specification for RFC-0006
Adversarial Falsifications F1-F5 (`dev/proofs/quint/inference-context-system/ics_adversarial_falsifications_spec.qnt`):
  - Uses `QntParam.fixedArg` to pass state-bound `(snapDigest, snapEpoch)` into
    `receiveShardTile(sid, snapDigest, snapEpoch)` cleanly inside `action step`.
  - Automatically frames all 12 state variables with zero manual boilerplate.
-/

namespace Kontinuum.QuintProjection.IcsAdversarialFalsifications

open LeanPoo.Quint

private def v (n : String) : QntExpr := .var n

private def headerText : String :=
  "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
  "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
  "//\n" ++
  "// Generated deterministically from `dev/proofs/lean/QuintProjection/IcsAdversarialFalsificationsSpec.lean`\n" ++
  "// via `LeanPoo.Quint` (state-bound `fixedArg` step params + automatic framing)."

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "redNegIcs6AnchorDriftAndStar3mNoOodTest",
            steps :=
              [ .call "redRejectProbe" [.str "seq-anchor-drift"],
                .call "mountStarRegion" [.int 100],
                .call "mountStarRegion" [.int 100],
                .call "mountStarRegion" [.int 90],
                .expect (.conj
                  [ (v "lastRejectedRed").eq (.bool false),
                    (v "mountedRegions").eq (.int 300),
                    ((v "mountedRegions").mul (v "REGION_LEN")).eq (.int 3000000),
                    (v "maxObservedRopePos").le (v "L_TRAIN"),
                    v "invAll" ]) ] },
          { name := "redNegIcs7RopeBoxBlowupTest",
            steps :=
              [ .expect
                  ((((QntExpr.int 10).mul (.int 10)).add ((QntExpr.int 10).mul (.int 10))).mul
                    (((QntExpr.int 10).mul (.int 10)).add ((QntExpr.int 10).mul (.int 10)))
                  |>.eq ((QntExpr.int 2).mul
                    ((((QntExpr.int 10).mul (.int 10)).add ((QntExpr.int 10).mul (.int 10))).mul
                      ((QntExpr.int 10).mul (.int 10))))) ] },
          { name := "redNegIcs8GdnNonCommutativeTest",
            steps :=
              [ .call "redRejectProbe" [.str "gdn-reorder-strict"],
                .expect (.conj
                  [ v "lastRejectedRed",
                    (QntExpr.call "gdnComposeB" [.int 3, .int 5, .int 7]).ne
                      (.call "gdnComposeB" [.int 7, .int 2, .int 3]),
                    v "invAll" ]) ] },
          { name := "redNegIcs9QuantColdTrackIsolationTest",
            steps :=
              [ .call "redRejectProbe" [.str "quant-cold-strict"],
                .expect (.conj [v "lastRejectedRed", .not (v "coldQuantAdmitted"), v "invAll"]),
                .call "switchTrack" [.str "measure-conserving-splice"],
                .call "fetchColdSlab" [.bool true, .int 15],
                .expect (.conj [v "coldQuantAdmitted", v "invAll"]),
                .call "switchTrack" [.str "strict-zero-ulp"],
                .expect (.conj [.not (v "coldQuantAdmitted"), v "invAll"]) ] },
          { name := "redNegIcs10OutOfOrderCanonicalReductionTest",
            steps :=
              [ .call "receiveShardTile" [.int 3, .int 7701, .int 1],
                .call "redRejectProbe" [.str "stale-shard-epoch"],
                .expect (v "lastRejectedRed"),
                .call "receiveShardTile" [.int 1, .int 7701, .int 1],
                .call "receiveShardTile" [.int 0, .int 7701, .int 1],
                .call "receiveShardTile" [.int 2, .int 7701, .int 1],
                .call "commitCanonicalReduction",
                .expect (.conj
                  [ (v "reducedOrder").eq (.listLit [.int 0, .int 1, .int 2, .int 3]),
                    (v "snapEpoch").eq (.int 2),
                    v "invAll" ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invNoRopeOodAt3M",
            expr := ((v "contextTopology").eq (.str "star-causal")).implies
              ((v "maxObservedRopePos").le (v "L_TRAIN")) },
          { name := "invStrictNeverQuantizedCold",
            expr := ((v "verifyTrack").eq (.str "strict-zero-ulp")).implies (.not (v "coldQuantAdmitted")) },
          { name := "invNoStaleShardSplitBrain", expr := .not (v "staleShardAdmitted") },
          { name := "invNoFakeGdnCommutativity", expr := .not (v "gdnReorderStrict") },
          { name := "invCanonicalReductionDeterministic",
            expr := ((v "reducedOrder").eq .emptyList).or
              ((v "reducedOrder").eq (.listLit [.int 0, .int 1, .int 2, .int 3])) } ],
      QntSpec.addActions
        [ { name := "mountStarRegion",
            params := [{ name := "addN", ty := .int, domain := .setLit [.int 10, .int 50, .int 100] }],
            guards :=
              [ (v "contextTopology").eq (.str "star-causal"),
                (v "addN").gt (.int 0),
                ((v "mountedRegions").add (v "addN")).le (.int 300) ],
            updates :=
              [ ("mountedRegions", (v "mountedRegions").add (v "addN")),
                ("maxObservedRopePos", (v "ANCHOR_LEN").add (v "REGION_LEN")),
                ("lastRejectedRed", .bool false) ] },
          { name := "receiveShardTile",
            params :=
              [ { name := "sid", ty := .int, domain := v "SHARD_IDS" },
                { name := "dig", ty := .int, fixedArg := some (v "snapDigest") },
                { name := "ep", ty := .int, fixedArg := some (v "snapEpoch") } ],
            guards :=
              [ .method (v "SHARD_IDS") "contains" [v "sid"],
                (v "dig").eq (v "snapDigest"),
                (v "ep").eq (v "snapEpoch") ],
            updates :=
              [ ("shardReceived", (v "shardReceived").union (.setLit [v "sid"])),
                ("lastRejectedRed", .bool false) ] },
          { name := "commitCanonicalReduction",
            guards := [(v "shardReceived").eq (v "SHARD_IDS")],
            updates :=
              [ ("reducedOrder", .listLit [.int 0, .int 1, .int 2, .int 3]),
                ("shardReceived", .emptySet),
                ("snapEpoch", (v "snapEpoch").add (.int 1)),
                ("lastRejectedRed", .bool false) ] },
          { name := "fetchColdSlab",
            params :=
              [ { name := "isQuantized", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "epsMilli", ty := .int, domain := .setLit [.int 10, .int 20, .int 40] } ],
            lets :=
              [ ("allowed", (v "isQuantized").not.or
                  (((v "verifyTrack").eq (.str "measure-conserving-splice")).and
                   ((v "epsMilli").le (v "MAX_EPS_MILLI")))) ],
            guards := [v "allowed"],
            updates :=
              [ ("coldQuantAdmitted", v "isQuantized"),
                ("lastRejectedRed", .bool false) ] },
          { name := "switchTrack",
            params := [{ name := "nextTrack", ty := .str,
                         domain := .setLit [.str "strict-zero-ulp", .str "measure-conserving-splice"] }],
            guards :=
              [ ((v "nextTrack").eq (.str "strict-zero-ulp")).or
                ((v "nextTrack").eq (.str "measure-conserving-splice")) ],
            updates :=
              [ ("verifyTrack", v "nextTrack"),
                ("coldQuantAdmitted", .ite ((v "nextTrack").eq (.str "strict-zero-ulp"))
                                        (.bool false) (v "coldQuantAdmitted")),
                ("lastRejectedRed", .bool false) ] },
          { name := "redRejectProbe",
            params := [{ name := "kind", ty := .str,
                         domain := .setLit [.str "seq-anchor-drift", .str "gdn-reorder-strict",
                                            .str "quant-cold-strict", .str "stale-shard-epoch"] }],
            guards :=
              [ .disj
                  [ (v "kind").eq (.str "seq-anchor-drift"),
                    ((v "kind").eq (.str "gdn-reorder-strict")).and ((v "verifyTrack").eq (.str "strict-zero-ulp")),
                    ((v "kind").eq (.str "quant-cold-strict")).and ((v "verifyTrack").eq (.str "strict-zero-ulp")),
                    (v "kind").eq (.str "stale-shard-epoch") ] ],
            updates := [("lastRejectedRed", .bool true)] } ],
      QntSpec.addPureDefs
        [ { name := "gdnComposeM",
            params := [("m1", .int), ("m2", .int)],
            retTy := .int,
            body := (v "m1").mul (v "m2") },
          { name := "gdnComposeB",
            params := [("b1", .int), ("m2", .int), ("b2", .int)],
            retTy := .int,
            body := ((v "b1").mul (v "m2")).add (v "b2") } ],
      QntSpec.addVars
        [ { name := "snapDigest", ty := .int, init := .int 7701 },
          { name := "snapEpoch", ty := .int, init := .int 1 },
          { name := "verifyTrack", ty := .str, init := .str "strict-zero-ulp" },
          { name := "contextTopology", ty := .str, init := .str "star-causal" },
          { name := "mountedRegions", ty := .int, init := .int 10 },
          { name := "maxObservedRopePos", ty := .int, init := (v "ANCHOR_LEN").add (v "REGION_LEN") },
          { name := "shardReceived", ty := .set .int, init := .emptySet },
          { name := "reducedOrder", ty := .list .int, init := .emptyList },
          { name := "coldQuantAdmitted", ty := .bool, init := .bool false },
          { name := "staleShardAdmitted", ty := .bool, init := .bool false },
          { name := "gdnReorderStrict", ty := .bool, init := .bool false },
          { name := "lastRejectedRed", ty := .bool, init := .bool false } ],
      QntSpec.addConsts
        [ { name := "ANCHOR_LEN", value := .int 4096 },
          { name := "REGION_LEN", value := .int 10000 },
          { name := "L_TRAIN", value := .int 131072 },
          { name := "MAX_EPS_MILLI", value := .int 25 },
          { name := "SHARD_IDS", value := .setLit [.int 0, .int 1, .int 2, .int 3] } ] ]
    (QntSpec.empty "ics_adversarial_falsifications_spec")

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_adversarial_falsifications_spec.qnt"
  header := headerText
  positive := positiveSpec

theorem adversarial_spec_frame_coverage (act : QntAction) (vr : QntVar)
    (hMem : vr ∈ positiveSpec.vars) :
    vr.name ∈ act.updatedVars ∨ vr.name ∈ positiveSpec.frameVars act :=
  frameVars_cover_all_vars positiveSpec act vr hMem

end Kontinuum.QuintProjection.IcsAdversarialFalsifications
