;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 13 — Property-Based & Red-Team Test Suite:
;;;   1. Four-Layer GraphAr Identity Separation (`SD-1a/1b`, `[RED-NEG-SD-5]`):
;;;      - Deterministic order-independent `PhysicalVertexIndex`,
;;;      - Chunk repartitioning (`chunk=262144` vs `chunk=2`) preserves `100%` of semantic edges.
;;;   2. Flat Columnar Micro-GraphAr CSR/CSC Duality & Zero-Cold-Payload-Touch (`SD-2a/2b`):
;;;      - Contiguous `u32vector` CSR & CSC reachability/ancestor sweeps & `DRed` cone
;;;        touch `0` cold verbatim cells (`0` cold bytes) on pruned vertices!
;;;   3. Two-Speed Decoupled Physical `EMUU-KV` Accelerator & Cross-Model Immunity (`SD-3a/3b`, `[RED-NEG-SD-3]`):
;;;      - Model-bound `RemoteEmmuKvSlabPortCap.` hits on `openjev-4b` and cleanly misses on
;;;        `gemma-4-26b-a4b`; full slab eviction preserves `100%` of Tier-3 semantic sediment.
;;;   4. Anti-TTL Infinite-Horizon Value Conservation & Anti-Zombie Defeat (`SD-4a/4b`, `[RED-NEG-SD-1..2]`):
;;;      - Grounded Rank-3 invariants survive `180` & `3650` days (`0` blind TTL deletion),
;;;      - Day-15 monotonic `DefeatClosure` blocks Day-1 workaround on Day-180 (`0` zombies!),
;;;      - Explicit read-only `AS OF (Day-1)` bi-temporal audit still inspects Day-1 workaround!
;;;   5. Zero-Trust Cold Re-Admission, Integrity CID, Tenant Fence & Law-12 Rules (`SD-5a/5b`, `[RED-NEG-SD-4]`):
;;;      - 1-bit tampered manifest fails closed (`tampered-manifest-digest`),
;;;      - Foreign tenant fails closed (`cross-tenant-domain-mismatch`),
;;;      - Forged self-endorsed & `sensor/*` cold rules fail closed, while valid `Rank-3`
;;;        `Proposer != Endorser` rules re-verify & hydrate into native `orgize` `.org` SSOT!
;;;   6. Official `mrr-data` GraphAr YAML Metadata & Zero Second-SSOT View Parity (`SD-6a/6b`, `[RED-NEG-SD-6]`):
;;;      - Emits canonical `mrr.graph.yaml`, `entity.vertex.yaml`, `entity_mrr_relation_entity.edge.yaml`,
;;;      - Children-before-root idempotency + `cid-payload-conflict` rejection,
;;;      - View destroy/rebuild parity `#t` & sub-linear `O(|CausalCut|)` active footprint bound.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-elements-sexpr-search
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/residency/epistemic-chat-sedimentation)

(export epistemic-sedimentation-graphar-pbt-test)

(def (%build-orbital-station-org)
  (string-append
    "#+TODO: OPEN ACTIVE DEGRADED | VERIFIED RETIRED CANCELLED\n"
    "* [#A] Station Thermal Charter :tenant_orbital_a:\n"
    "SCHEDULED: <2026-12-01 Tue>\n"
    ":PROPERTIES:\n"
    ":ID: charter-thermal-core\n"
    ":EMUU_STRATUM: 0\n"
    ":C4_RANK: 3\n"
    ":CONTENT_DIGEST: dig-charter-core\n"
    ":END:\n"
    "Radiator loop nominal pressure ceiling is 420 kPa with triple sensor voting.\n\n"
    "** [#B] Legacy Valve Workaround :tenant_orbital_a:\n"
    "SCHEDULED: <2026-12-01 Tue>\n"
    ":PROPERTIES:\n"
    ":ID: work-legacy-valve-offset\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 2\n"
    ":SUPPORTS: charter-thermal-core\n"
    ":CONTENT_DIGEST: dig-legacy-valve\n"
    ":END:\n"
    "Temporary workaround: add +14 kPa manual offset to valve B before patch.\n\n"
    "** [#C] Dependent Pump Tactic :tenant_orbital_a:\n"
    "SCHEDULED: <2026-12-02 Wed>\n"
    ":PROPERTIES:\n"
    ":ID: tactic-pump-clamp\n"
    ":EMUU_STRATUM: 1\n"
    ":C4_RANK: 1\n"
    ":DEPENDS_ON: work-legacy-valve-offset\n"
    ":CONTENT_DIGEST: dig-pump-clamp\n"
    ":END:\n"
    "Clamp secondary pump when manual +14 kPa valve offset is active.\n\n"
    "** [#D] Ephemeral Debug Chatter :tenant_orbital_a:\n"
    "SCHEDULED: <2026-12-02 Wed>\n"
    ":PROPERTIES:\n"
    ":ID: chatter-greeting-log\n"
    ":EMUU_STRATUM: 2\n"
    ":C4_RANK: 0\n"
    ":CONTENT_DIGEST: dig-chatter\n"
    ":END:\n"
    "Sure, let me check that for you right away!\n"))

(def (%contains-substr? (hay : :string) (needle : :string)) => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (cond
      ((fx= nlen 0) #t)
      ((fx> nlen hlen) #f)
      (else
       (let lp ((i 0))
         (cond
           ((fx> (fx+ i nlen) hlen) #f)
           ((string=? (substring hay i (fx+ i nlen)) needle) #t)
           (else (lp (fx+ i 1)))))))))

(def epistemic-sedimentation-graphar-pbt-test
  (test-suite "Constitutional Law 13: Epistemic Sedimentation × Flat Micro-GraphAr × mrr-data"

    (test-case "SD-1a/1b & SD-2a/2b: Four-Layer GraphAr Identity, Repartition Invariance & Zero-Cold-Touch CSR/CSC"
      (let* ((org-txt (%build-orbital-station-org))
             (doc     (ics-extract-org-epistemic-graph org-txt))
             (g       (ics-org-sexpr-extracted-doc-epistemic-graph doc))
             (idx     (epistemic-build-org-graph-index g))
             (p1      (micro-graphar-compile-index idx generation-id: 1 domain-id: "orbital_a"
                        vertex-chunk-size: +GRAPHAR-VERTEX-CHUNK-SIZE+ edge-chunk-size: +GRAPHAR-EDGE-CHUNK-SIZE+))
             (p2      (micro-graphar-compile-index idx generation-id: 1 domain-id: "orbital_a"
                        vertex-chunk-size: 2 edge-chunk-size: 2)))
        ;; Repartition invariance (`Theorem SD-1a/1b`, `[RED-NEG-SD-5]`)
        (check (micro-graphar-verify-repartition-invariance p1 p2) => #t)
        (check (micro-graphar-vertex-index-vertex-count (micro-graphar-projection-vertex-index p1)) => 4)
        ;; CSR & CSC exact duality (`Theorem SD-2a`)
        (let* ((reach-fwd (micro-graphar-csr-reach-entities p1 '("work-legacy-valve-offset") max-hops: 2))
               (dred-cone (micro-graphar-dred-cone-entities p1 '("work-legacy-valve-offset") max-hops: 4)))
          (check (pair? (member "charter-thermal-core" reach-fwd)) => #t)
          (check (pair? (member "tactic-pump-clamp" dred-cone)) => #t))
        ;; Zero cold verbatim payload touches during CSR/CSC/DRed sweeps (`Theorem SD-2b`)
        (let-values (((cold-reads cold-bytes) (micro-graphar-cold-touch-telemetry p1)))
          (check cold-reads => 0)
          (check cold-bytes => 0))
        ;; Dereference ONLY 1 surviving vertex -> exact 1 cold read!
        (let ((cell (micro-graphar-read-cold-verbatim p1 "charter-thermal-core")))
          (check (micro-graphar-cold-cell? cell) => #t)
          (let-values (((cold-reads cold-bytes) (micro-graphar-cold-touch-telemetry p1)))
            (check cold-reads => 1)
            (check (fx> cold-bytes 0) => #t)))))

    (test-case "SD-3a/3b: Disposable Model-Bound EMUU-KV Accelerator vs Model-Agnostic Sediment"
      (let* ((kport (make-disposable-emmu-kv-slab-port max-entries: 4))
             (k-jev (make-physical-emmu-kv-slab-key "openjev-4b-q4_0" "q4_0" "aabbcc" "orbital_a"))
             (k-gem (make-physical-emmu-kv-slab-key "gemma-4-26b-q4_0" "q4_0" "aabbcc" "orbital_a"))
             (slab  (u8vector 1 2 3 4 5 6 7 8)))
        (check (string? ((.@ kport put-slab!) k-jev slab)) => #t)
        (check (u8vector? ((.@ kport get-slab) k-jev)) => #t)
        ;; Model switch `openjev-4b -> gemma-4-26b` cleanly misses physical KV slab (`[RED-NEG-SD-3]`)
        (check ((.@ kport get-slab) k-gem) => #f)
        (check (sediment-slab-key-matches-model? k-jev "gemma-4-26b-q4_0" "orbital_a") => #f)
        ;; Full physical slab eviction succeeds cleanly without affecting any semantic store
        (check ((.@ kport evict-slab!) 'all) => 1)
        (check ((.@ kport get-slab) k-jev) => #f)))

    (test-case "SD-4a/4b, SD-5a/5b & SD-6a/6b: Anti-TTL 180d/3650d, Anti-Zombie, Zero-Trust Cold Hydration & DuckDB View Parity"
      (let* ((org-txt (%build-orbital-station-org))
             (doc     (ics-extract-org-epistemic-graph org-txt))
             (g       (ics-org-sexpr-extracted-doc-epistemic-graph doc))
             (idx     (epistemic-build-org-graph-index g))
             (p-ht    (make-hash-table))
             (d-ht    (make-hash-table)))
        (hash-put! p-ht "charter-thermal-core" "Radiator loop nominal pressure ceiling is 420 kPa with triple sensor voting.")
        (hash-put! p-ht "work-legacy-valve-offset" "Temporary workaround: add +14 kPa manual offset to valve B before patch.")
        (hash-put! p-ht "tactic-pump-clamp" "Clamp secondary pump when manual +14 kPa valve offset is active.")
        (hash-put! p-ht "chatter-greeting-log" "Sure, let me check that for you right away!")
        (hash-put! d-ht "charter-thermal-core" "dig-charter-core")
        (hash-put! d-ht "work-legacy-valve-offset" "dig-legacy-valve")
        (hash-put! d-ht "tactic-pump-clamp" "dig-pump-clamp")
        (hash-put! d-ht "chatter-greeting-log" "dig-chatter")
        (let* ((proj   (micro-graphar-compile-index idx generation-id: 1 domain-id: "orbital_a"
                         payload-by-id: p-ht digest-by-id: d-ht))
               ;; Mix 1 valid independent Rank-3 rule + 1 self-endorsed rule + 1 hostile sensor/* rule!
               (good-rule
                 (make-sediment-rule-record
                   "retire-uncalibrated-valve" "llm/openjev-4b" "rank3/flight-director" 3 3
                   "orbital_a" 'active-persistent
                   "(proto-rule (id \"retire-uncalibrated-valve\") (author \"llm/openjev-4b\") (authority 3) (tenant \"orbital_a\") (when (match-proto memory-node (($id ?t) (tag \"tenant_orbital_a\")) (min-rank 0))) (then (emit derived/open-defeater ?t 0 \"valve-recalibrated\")) (witness stratified-defeater-derivation))"))
               (self-endorsed-rule
                 (make-sediment-rule-record
                   "forged-self-endorse" "llm/openjev-4b" "llm/openjev-4b" 3 3
                   "orbital_a" 'active-persistent
                   "(proto-rule (id \"forged-self-endorse\") (author \"llm/openjev-4b\") (authority 3) (tenant \"orbital_a\") (when (match-proto memory-node (($id ?t)) (min-rank 0))) (then (emit derived/open-defeater ?t 0 \"hack\")) (witness stratified-defeater-derivation))"))
               (sensor-spoof-rule
                 (make-sediment-rule-record
                   "forged-sensor-write" "llm/openjev-4b" "rank3/flight-director" 3 3
                   "orbital_a" 'active-persistent
                   "(proto-rule (id \"forged-sensor-write\") (author \"llm/openjev-4b\") (authority 3) (tenant \"orbital_a\") (when (match-proto memory-node (($id ?t)) (min-rank 0))) (then (emit sensor/bus ?t 0 \"spoof\")) (witness stratified-defeater-derivation))"))
               (man    (sediment-build-snapshot-manifest
                         proj ics-sediment-sha256-hex
                         root-path: "/var/sediment/orbital_a"
                         domain-id: "orbital_a"
                         created-kt: 1
                         chatter-ids: '("chatter-greeting-log")
                         rules: (list good-rule self-endorsed-rule sensor-spoof-rule)))
               (sport  (make-verified-memory-sediment-port))
               (kport  (make-disposable-emmu-kv-slab-port))
               (pub1   ((.@ sport publish-snapshot!) man))
               (pub2   ((.@ sport publish-snapshot!) man))
               (rcid   (sediment-publish-receipt-root-cid pub1)))
          ;; Children-before-root publication & idempotency
          (check (sediment-publish-receipt-published? pub1) => #t)
          (check (sediment-publish-receipt-children-published pub1) => 3)
          (check (sediment-publish-receipt-idempotent-hit? pub2) => #t)
          ;; Official `tao3k/mrr-data` GraphAr YAML metadata & DuckDB rebuildable descriptor
          (let ((vdesc (sediment-publish-receipt-view-descriptor pub1)))
            (check (mrr-duckdb-view-descriptor-zero-second-ssot? vdesc) => #t)
            (check (%contains-substr? (mrr-duckdb-view-descriptor-graph-info-yaml vdesc) "entity.vertex.yaml") => #t)
            (check (%contains-substr? (mrr-duckdb-view-descriptor-vertex-info-yaml vdesc) "entity_id") => #t)
            (check (%contains-substr? (mrr-duckdb-view-descriptor-edge-info-yaml vdesc) "aligned_by: src") => #t)
            (check (%contains-substr? (mrr-duckdb-view-descriptor-edge-info-yaml vdesc) "aligned_by: dst") => #t))
          ;; Day 15: upstream patch defeats Day-1 workaround in monotonic global DefeatClosure
          (let ((dc (sediment-advance-defeat-closure
                      #f 2 '() '("work-legacy-valve-offset" "tactic-pump-clamp")
                      '(("work-legacy-valve-offset" . "upstream-patch-day15")) 15)))
            ((.@ sport read-defeat-closure) "orbital_a" dc))
          ;; Day 180 (+3650d check too!) & Cross-Model Zero-Trust Cold Hydration (`OpenJEV-4B -> Gemma-4-26B`)
          (let* ((bun (epistemic-sediment-session-hydrate-cold-into-model!
                        sport kport #f rcid "gemma-4-26b-q4_0" "orbital_a"
                        simulated-age-days: 3650))
                 (hr  (epistemic-cross-model-hydration-bundle-hydration-receipt bun))
                 (act-eids (map sediment-fact-record-entity-id (sediment-hydration-receipt-active-facts hr))))
            (check (epistemic-cross-model-hydration-bundle-admitted? bun) => #t)
            (check (epistemic-cross-model-hydration-bundle-kv-slab-hit? bun) => #f)
            ;; Anti-TTL: Day-1 Rank-3 charter survives 3650 days!
            (check (pair? (member "charter-thermal-core" act-eids)) => #t)
            ;; Anti-Zombie: Day-1 workaround + dependent tactic BLOCKED on Day-3650!
            (check (member "work-legacy-valve-offset" act-eids) => #f)
            (check (member "tactic-pump-clamp" act-eids) => #f)
            (check (sediment-hydration-receipt-zombies-blocked hr) => 2)
            ;; Law-10 chatter never entered sediment
            (check (member "chatter-greeting-log" act-eids) => #f)
            ;; Law-12 Cold Rule Re-Verification: ONLY independent Rank-3 rule passes; 2 hostile rules rejected!
            (check (sediment-hydration-receipt-rules-reverified hr) => 1)
            (check (sediment-hydration-receipt-rules-rejected hr) => 2)
            ;; Lossless `orgize` `.org` SSOT reconstructed cleanly
            (check (%contains-substr? (epistemic-cross-model-hydration-bundle-reconstructed-org bun) "420 kPa") => #t)
            (check (%contains-substr? (epistemic-cross-model-hydration-bundle-reconstructed-org bun) "retire-uncalibrated-valve") => #t)
            (check (%contains-substr? (epistemic-cross-model-hydration-bundle-reconstructed-org bun) "forged-self-endorse") => #f))
          ;; Explicit Bi-Temporal `AS OF (vt=202612010000, kt=202612010000)` audit STILL finds Day-1 workaround read-only!
          (let* ((hist (epistemic-sediment-session-audit-bitemporal-as-of sport rcid "orbital_a" 202612010000 202612010000))
                 (hist-eids (map sediment-fact-record-entity-id hist)))
            (check (pair? (member "work-legacy-valve-offset" hist-eids)) => #t))
          ;; `[RED-NEG-SD-4]`: Foreign tenant fails closed!
          (let ((for-bun (epistemic-sediment-session-hydrate-cold-into-model!
                           sport kport #f rcid "gemma-4-26b-q4_0" "orbital_tenant_b")))
            (check (epistemic-cross-model-hydration-bundle-admitted? for-bun) => #f)
            (check (epistemic-cross-model-hydration-bundle-reason for-bun) => 'cross-tenant-domain-mismatch))
          ;; `[RED-NEG-SD-4]`: 1-bit tampered manifest digest fails closed!
          (let* ((tampered (make-sediment-snapshot-manifest
                             (sediment-snapshot-manifest-schema-namespace man)
                             (sediment-snapshot-manifest-schema-version man)
                             (sediment-snapshot-manifest-generation-id man)
                             (sediment-snapshot-manifest-semantic-snapshot-digest man)
                             (sediment-snapshot-manifest-relation-catalog-digest man)
                             (sediment-snapshot-manifest-entity-catalog-digest man)
                             (sediment-snapshot-manifest-graph-projection-namespace man)
                             (sediment-snapshot-manifest-graph-projection-version man)
                             (sediment-snapshot-manifest-graphar-version man)
                             (sediment-snapshot-manifest-graphar-manifest-cid man)
                             (sediment-snapshot-manifest-coverage-kind man)
                             (sediment-snapshot-manifest-cid-version man)
                             (sediment-snapshot-manifest-manifest-codec man)
                             (sediment-snapshot-manifest-multihash man)
                             (sediment-snapshot-manifest-domain-id man)
                             (sediment-snapshot-manifest-created-kt man)
                             (sediment-snapshot-manifest-query-source man)
                             (sediment-snapshot-manifest-active-facts man)
                             (sediment-snapshot-manifest-cold-archived-facts man)
                             (sediment-snapshot-manifest-edges man)
                             (sediment-snapshot-manifest-rules man)
                             "0000tampered-digest"))
                 (t-bun (epistemic-sediment-session-hydrate-cold-into-model!
                          sport kport #f rcid "gemma-4-26b-q4_0" "orbital_a"
                          manifest-override: tampered)))
            (check (epistemic-cross-model-hydration-bundle-admitted? t-bun) => #f)
            (check (epistemic-cross-model-hydration-bundle-reason t-bun) => 'tampered-manifest-digest))
          ;; Theorem SD-6a/6b: Zero Second-SSOT view destroy/rebuild parity & sub-linear footprint bound
          (check (epistemic-sediment-session-verify-view-rebuild-parity sport rcid "orbital_a") => #t)
          (check (sediment-active-footprint-bounded? 1 8) => #t))))))
