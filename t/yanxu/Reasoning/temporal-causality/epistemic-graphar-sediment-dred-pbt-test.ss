;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure `Reasoning.temporal-causality` Property-Based Test Suite for
;;; Constitutional Laws 13 & 14 (`epistemic-micro-graphar`,
;;; `epistemic-sediment-lifecycle`, `epistemic-worklist-dred`,
;;; `epistemic-micro-graphar-codec`) with ZERO `runtime/*` or external parser deps.

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec)

(export epistemic-graphar-sediment-dred-pbt-test)

(def (%sha256-hex (s : :string)) => :string
  (let* ((bs (string->bytes s))
         (n  (u8vector-length bs)))
    (let lp ((i 0) (h1 #x811c9dc5) (h2 #x9e3779b9))
      (if (fx>= i n)
        (string-append (number->string h1 16) "-" (number->string h2 16) "-" (number->string n 16))
        (let ((b (u8vector-ref bs i)))
          (lp (fx+ i 1)
              (fxand (fx* (fxxor h1 b) 16777619) #xFFFFFFF)
              (fxand (fx+ (fx* h2 31) (fx+ b i)) #xFFFFFFF)))))))

(def (%sorted-strs (xs : :list)) => :list
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      acc
      (let ins ((x (car rem)) (ys acc))
        (cond
          ((null? ys) (lp (cdr rem) (list x)))
          ((string<=? x (car ys)) (lp (cdr rem) (cons x ys)))
          (else
           (lp (cdr rem)
               (let ins2 ((y (car ys)) (rest (cdr ys)))
                 (cond
                   ((null? rest) (list y x))
                   ((string<=? x (car rest)) (cons y (cons x rest)))
                   (else (cons y (ins2 (car rest) (cdr rest)))))))))))))

(def (%mk-node id stratum auth vt-start vt-end tx-time tenant props (tags '()))
  (make-epistemic-org-node
    id #f id 1 stratum id tags props '() '() '() #f
    'committed 0 vt-start vt-end tx-time auth tenant 64 32 16 '()))

(def (%mk-edge src dst rel vt-start vt-end tx-time)
  (make-epistemic-lateral-edge src dst rel 'committed 0 vt-start vt-end tx-time))

(def (%mk-graph nodes edges)
  (let ((ht (make-hash-table)))
    (for-each (lambda (n) (hash-put! ht (epistemic-org-node-id n) n)) nodes)
    (make-epistemic-org-graph nodes edges ht)))

(def (%build-law13-graph)
  (let* ((n0 (%mk-node "charter-thermal-core" 0 3 1 99999 1 "orbital_a"
                       '(("CONTENT_DIGEST" . "dig-charter")) '("invariant")))
         (n1 (%mk-node "work-legacy-valve" 1 2 1 99999 1 "orbital_a"
                       '(("CONTENT_DIGEST" . "dig-valve")) '("workaround")))
         (n2 (%mk-node "tactic-pump-clamp" 1 1 1 99999 2 "orbital_a"
                       '(("CONTENT_DIGEST" . "dig-pump")) '("tactic")))
         (n3 (%mk-node "chatter-log" 2 0 1 99999 2 "orbital_a"
                       '(("CONTENT_DIGEST" . "dig-chatter")) '("chatter")))
         (e1 (%mk-edge "work-legacy-valve" "charter-thermal-core" 'supports 1 99999 1))
         (e2 (%mk-edge "work-legacy-valve" "tactic-pump-clamp" 'depends-on 1 99999 2)))
    (%mk-graph (list n0 n1 n2 n3) (list e1 e2))))

(def (%build-law14-graph)
  (let* ((t0 202601010000) (t1 202601050000) (t9 209912312359)
         (nodes
           (list
             (%mk-node "inv-pump-limit" 0 3 t0 t9 t0 "plant-alpha" '() '("invariant"))
             (%mk-node "bug-valve-1" 1 2 t0 t9 t0 "plant-alpha" '() '("bug"))
             (%mk-node "bug-valve-2" 1 2 t0 t9 t0 "plant-alpha" '() '("bug"))
             (%mk-node "fix-valve-1" 1 3 t1 t9 t1 "plant-alpha"
                       '(("WITNESS_DIGEST" . "sha256:fix1")) '("fix"))
             (%mk-node "work-single" 1 1 t0 t9 t0 "plant-alpha" '() '("workaround"))
             (%mk-node "work-dual" 1 1 t0 t9 t0 "plant-alpha" '() '("workaround"))
             (%mk-node "dep-multi-blocked" 1 1 t0 t9 t0 "plant-alpha" '() '("tactic"))
             (%mk-node "dep-multi-ok" 1 1 t0 t9 t0 "plant-alpha" '() '("tactic"))
             (%mk-node "zombie-a" 1 1 t0 t9 t0 "plant-alpha" '() '("zombie"))
             (%mk-node "zombie-b" 1 1 t0 t9 t0 "plant-alpha" '() '("zombie"))
             (%mk-node "rogue-low-auth" 1 0 t1 t9 t1 "plant-alpha" '() '("rogue"))))
         (edges
           (list
             (%mk-edge "fix-valve-1" "bug-valve-1" 'resolves t1 t9 t1)
             (%mk-edge "bug-valve-1" "work-single" 'mitigates t0 t9 t0)
             (%mk-edge "bug-valve-1" "work-dual" 'mitigates t0 t9 t0)
             (%mk-edge "bug-valve-2" "work-dual" 'mitigates t0 t9 t0)
             (%mk-edge "inv-pump-limit" "dep-multi-blocked" 'depends-on t0 t9 t0)
             (%mk-edge "inv-pump-limit" "dep-multi-blocked" 'after t0 t9 t0)
             (%mk-edge "bug-valve-1" "dep-multi-blocked" 'depends-on t0 t9 t0)
             (%mk-edge "inv-pump-limit" "dep-multi-ok" 'depends-on t0 t9 t0)
             (%mk-edge "inv-pump-limit" "dep-multi-ok" 'after t0 t9 t0)
             (%mk-edge "zombie-b" "zombie-a" 'depends-on t0 t9 t0)
             (%mk-edge "zombie-a" "zombie-b" 'depends-on t0 t9 t0)
             (%mk-edge "rogue-low-auth" "inv-pump-limit" 'invalidates t1 t9 t1)
             (%mk-edge "inv-pump-limit" "rogue-low-auth" 'contradicts t1 t9 t1))))
    (%mk-graph nodes edges)))

(def epistemic-graphar-sediment-dred-pbt-test
  (test-suite "Constitutional Laws 13-14: Micro-GraphAr, Sediment Lifecycle, Worklist DRed & KONTGAR1 Codec"

    (test-case "Law 13 Micro-GraphAr: Repartition invariance, CSR/CSC duality & zero-cold-touch telemetry"
      (let* ((idx (epistemic-build-org-graph-index (%build-law13-graph)))
             (p-ht (make-hash-table))
             (d-ht (make-hash-table)))
        (hash-put! p-ht "charter-thermal-core" "Radiator loop ceiling 420 kPa.")
        (hash-put! p-ht "work-legacy-valve" "Manual +14 kPa offset before patch.")
        (hash-put! p-ht "tactic-pump-clamp" "Clamp secondary pump when offset active.")
        (hash-put! p-ht "chatter-log" "Sure, checking right away!")
        (hash-put! d-ht "charter-thermal-core" "dig-charter")
        (hash-put! d-ht "work-legacy-valve" "dig-valve")
        (hash-put! d-ht "tactic-pump-clamp" "dig-pump")
        (hash-put! d-ht "chatter-log" "dig-chatter")
        (let* ((p1 (micro-graphar-compile-index idx generation-id: 1 domain-id: "orbital_a"
                     vertex-chunk-size: +GRAPHAR-VERTEX-CHUNK-SIZE+
                     edge-chunk-size: +GRAPHAR-EDGE-CHUNK-SIZE+
                     payload-by-id: p-ht digest-by-id: d-ht))
               (p2 (micro-graphar-compile-index idx generation-id: 1 domain-id: "orbital_a"
                     vertex-chunk-size: 2 edge-chunk-size: 2
                     payload-by-id: p-ht digest-by-id: d-ht)))
          (check (micro-graphar-verify-repartition-invariance p1 p2) => #t)
          (check (micro-graphar-vertex-index-vertex-count (micro-graphar-projection-vertex-index p1)) => 4)
          (check (micro-graphar-code->rel (micro-graphar-rel->code 'depends-on)) => 'depends-on)
          (check (micro-graphar-code->rel (micro-graphar-rel->code 'mitigates)) => 'mitigates)
          (let* ((fwd (micro-graphar-csr-reach-entities p1 '("work-legacy-valve") max-hops: 2))
                 (cone (micro-graphar-dred-cone-entities p1 '("work-legacy-valve") max-hops: 4)))
            (check (pair? (member "charter-thermal-core" fwd)) => #t)
            (check (pair? (member "tactic-pump-clamp" cone)) => #t))
          (let-values (((cr cb) (micro-graphar-cold-touch-telemetry p1)))
            (check cr => 0)
            (check cb => 0))
          (let ((cell (micro-graphar-read-cold-verbatim p1 "charter-thermal-core")))
            (check (micro-graphar-cold-cell? cell) => #t)
            (let-values (((cr cb) (micro-graphar-cold-touch-telemetry p1)))
              (check cr => 1)
              (check (fx> cb 0) => #t))))))

    (test-case "Law 13 Sediment Lifecycle: Anti-TTL 3650d, Anti-Zombie DefeatClosure, Zero-Trust & Parity"
      (let* ((idx (epistemic-build-org-graph-index (%build-law13-graph)))
             (p-ht (make-hash-table))
             (d-ht (make-hash-table)))
        (hash-put! p-ht "charter-thermal-core" "Radiator loop ceiling 420 kPa.")
        (hash-put! p-ht "work-legacy-valve" "Manual +14 kPa offset before patch.")
        (hash-put! p-ht "tactic-pump-clamp" "Clamp secondary pump.")
        (hash-put! p-ht "chatter-log" "Chatter.")
        (hash-put! d-ht "charter-thermal-core" "dig-charter")
        (hash-put! d-ht "work-legacy-valve" "dig-valve")
        (hash-put! d-ht "tactic-pump-clamp" "dig-pump")
        (hash-put! d-ht "chatter-log" "dig-chatter")
        (let* ((proj (micro-graphar-compile-index idx generation-id: 1 domain-id: "orbital_a"
                       payload-by-id: p-ht digest-by-id: d-ht))
               (good-rule (make-sediment-rule-record
                            "retire-valve" "llm/openjev" "rank3/director" 3 3 "orbital_a"
                            'active-persistent "(proto-rule (id \"retire-valve\"))"))
               (self-rule (make-sediment-rule-record
                            "self-endorse" "llm/openjev" "llm/openjev" 3 3 "orbital_a"
                            'active-persistent "(proto-rule (id \"self-endorse\"))"))
               (man (sediment-build-snapshot-manifest
                      proj %sha256-hex
                      root-path: "/var/sediment/orbital_a"
                      domain-id: "orbital_a"
                      created-kt: 1
                      chatter-ids: '("chatter-log")
                      rules: (list good-rule self-rule)))
               (dc0 (sediment-advance-defeat-closure
                      #f 2 '() '("work-legacy-valve")
                      '(("work-legacy-valve" . "patch-day15")) 15))
               (dc1 (sediment-advance-defeat-closure
                      dc0 5 '() '("tactic-pump-clamp")
                      '(("tactic-pump-clamp" . "patch-day25")) 25))
               (dc  (sediment-advance-defeat-closure dc1 3 '() '() '() 10))
               (hr (sediment-hydrate-zero-trust
                     man "orbital_a" %sha256-hex
                     defeat-closure: dc
                     simulated-age-days: 3650))
               (act-eids (map sediment-fact-record-entity-id
                              (sediment-hydration-receipt-active-facts hr))))
          (check (sediment-defeat-closure-latest-generation-id dc1) => 5)
          (check (sediment-defeat-closure-updated-kt dc1) => 25)
          (check (sediment-defeat-closure-latest-generation-id dc) => 5)
          (check (sediment-defeat-closure-updated-kt dc) => 25)
          (check (sediment-hydration-receipt-admitted? hr) => #t)
          (check (pair? (member "charter-thermal-core" act-eids)) => #t)
          (check (member "work-legacy-valve" act-eids) => #f)
          (check (member "tactic-pump-clamp" act-eids) => #f)
          (check (member "chatter-log" act-eids) => #f)
          (check (sediment-hydration-receipt-zombies-blocked hr) => 2)
          (check (sediment-hydration-receipt-rules-reverified hr) => 1)
          (check (sediment-hydration-receipt-rules-rejected hr) => 1)
          ;; Bi-temporal AS OF read-only audit still finds Day-1 workaround
          (let ((hist (sediment-query-bitemporal-as-of man "orbital_a" 1 1)))
            (check (pair? (member "work-legacy-valve" (map sediment-fact-record-entity-id hist))) => #t))
          ;; Foreign tenant & tampered digest both fail closed
          (let ((for-hr (sediment-hydrate-zero-trust man "orbital_b" %sha256-hex defeat-closure: dc)))
            (check (sediment-hydration-receipt-admitted? for-hr) => #f))
          (let ((bad-hr (sediment-hydrate-zero-trust man "orbital_a" (lambda (_) "deadbeef") defeat-closure: dc)))
            (check (sediment-hydration-receipt-admitted? bad-hr) => #f))
          ;; View rebuild parity, footprint bound & model-bound slab key fence
          (check (sediment-verify-view-rebuild-parity man "orbital_a" %sha256-hex defeat-closure: dc) => #t)
          (check (sediment-active-footprint-bounded? 4 8) => #t)
          (check (sediment-active-footprint-bounded? 9 8) => #f)
          (let ((k1 (make-physical-emmu-kv-slab-key "openjev-4b" "q4_0" "aa" "orbital_a")))
            (check (sediment-slab-key-matches-model? k1 "openjev-4b" "orbital_a") => #t)
            (check (sediment-slab-key-matches-model? k1 "gemma-4-26b" "orbital_a") => #f)))))

    (test-case "Law 14 Worklist DRed & KONTGAR1 Codec: Exact Kleene LFP, cycles, multi-edge & selective cold decode"
      (let* ((idx (epistemic-build-org-graph-index (%build-law14-graph)))
             (p-ht (make-hash-table)))
        (for-each (lambda (id) (hash-put! p-ht id (string-append "payload-for-" id)))
                  '("inv-pump-limit" "bug-valve-1" "bug-valve-2" "fix-valve-1"
                    "work-single" "work-dual" "dep-multi-blocked" "dep-multi-ok"
                    "zombie-a" "zombie-b" "rogue-low-auth"))
        (let* ((proj (micro-graphar-compile-index idx generation-id: 1 domain-id: "plant-alpha"
                       payload-by-id: p-ht))
               (ctx (make-epistemic-mvcc-query-ctx 202601100000 202601100000 0 "plant-alpha" 0))
               (ext-d '(("rogue-low-auth" 2 rule-retired "rule-1")))
               (ref-r (epistemic-memory-compute-dred-revision idx ctx external-defeats: ext-d)))
          (micro-graphar-reset-cold-telemetry! proj)
          ;; `+GRAPHAR-FLAG-WITNESSED+` MUST be set ONLY on nodes with `WITNESS_DIGEST` / `EVIDENCE_ID`
          (let* ((vidx  (micro-graphar-projection-vertex-index proj))
                 (flags (micro-graphar-hot-columns-flags-col (micro-graphar-projection-hot-cols proj)))
                 (v-fix (micro-graphar-entity->vid vidx "fix-valve-1"))
                 (v-bug (micro-graphar-entity->vid vidx "bug-valve-1")))
            (check (not (fx= (fxand (u32vector-ref flags v-fix) +GRAPHAR-FLAG-WITNESSED+) 0)) => #t)
            (check (fx= (fxand (u32vector-ref flags v-bug) +GRAPHAR-FLAG-WITNESSED+) 0) => #t))
          ;; Extra edges in `proj` beyond `idx` MUST honor `kt <= q-kt` bitemporal visibility!
          (let* ((g-base (epistemic-org-graph-index-graph idx))
                 (extra-e (%mk-edge "fix-valve-1" "dep-multi-ok" 'resolves 202601010000 209912312359 202601200000))
                 (idx-ext (epistemic-build-org-graph-index
                            (%mk-graph (epistemic-org-graph-nodes g-base)
                                       (append (epistemic-org-graph-edges g-base) (list extra-e)))))
                 (proj-ext (micro-graphar-compile-index idx-ext generation-id: 2 domain-id: "plant-alpha"
                             payload-by-id: p-ht))
                 (ctx-before (make-epistemic-mvcc-query-ctx 202601100000 202601100000 0 "plant-alpha" 0))
                 (ctx-after  (make-epistemic-mvcc-query-ctx 202601250000 202601250000 0 "plant-alpha" 0)))
            (let-values (((r-bef _t1) (epistemic-worklist-dred-compute proj-ext idx ctx-before))
                         ((r-aft _t2) (epistemic-worklist-dred-compute proj-ext idx ctx-after)))
              (check (and (member "dep-multi-ok" (memory-revision-receipt-grounded-visible-ids r-bef)) #t) => #t)
              (check (member "dep-multi-ok" (memory-revision-receipt-grounded-visible-ids r-aft)) => #f)))
          (let-values (((wl-r tel) (epistemic-worklist-dred-compute proj idx ctx external-defeats: ext-d)))
            (check (%sorted-strs (memory-revision-receipt-grounded-visible-ids wl-r))
                   => (%sorted-strs (memory-revision-receipt-grounded-visible-ids ref-r)))
            (check (%sorted-strs (memory-revision-receipt-direct-defeated-ids wl-r))
                   => (%sorted-strs (memory-revision-receipt-direct-defeated-ids ref-r)))
            (check (%sorted-strs (memory-revision-receipt-transitive-stale-ids wl-r))
                   => (%sorted-strs (memory-revision-receipt-transitive-stale-ids ref-r)))
            (check (%sorted-strs (memory-revision-receipt-rederived-preserved-ids wl-r))
                   => (%sorted-strs (memory-revision-receipt-rederived-preserved-ids ref-r)))
            (check (and (member "work-dual" (memory-revision-receipt-rederived-preserved-ids wl-r)) #t) => #t)
            (check (member "zombie-a" (memory-revision-receipt-grounded-visible-ids wl-r)) => #f)
            (check (member "zombie-b" (memory-revision-receipt-grounded-visible-ids wl-r)) => #f)
            (check (member "work-single" (memory-revision-receipt-grounded-visible-ids wl-r)) => #f)
            (check (and (member "work-dual" (memory-revision-receipt-grounded-visible-ids wl-r)) #t) => #t)
            (check (member "dep-multi-blocked" (memory-revision-receipt-grounded-visible-ids wl-r)) => #f)
            (check (and (member "dep-multi-ok" (memory-revision-receipt-grounded-visible-ids wl-r)) #t) => #t)
            (check (<= (worklist-dred-telemetry-csr-edges-relaxed tel)
                       (worklist-dred-telemetry-edge-count tel)) => #t)
            (check (worklist-dred-telemetry-cold-reads-touched tel) => 0)
            (check (worklist-dred-telemetry-cold-bytes-touched tel) => 0))
          ;; Higher-authority `contradicts` edge shadows lower-authority target
          (let-values (((_pars shadows _pairs)
                        (epistemic-worklist-dred-causal-parents-and-shadows
                          proj "inv-pump-limit" 202601100000 202601100000)))
            (check (and (member "rogue-low-auth" shadows) #t) => #t))
          ;; KONTGAR1 binary encode/decode + standalone worklist DRed + selective cold decode
          (let* ((hot-b (micro-graphar-encode-hot-chunk proj))
                 (csr-b (micro-graphar-encode-csr-chunk proj))
                 (csc-b (micro-graphar-encode-csc-chunk proj))
                 (cold-b (micro-graphar-encode-cold-chunk proj))
                 (dec (micro-graphar-decode-hot-csr-csc hot-b csr-b csc-b domain-id: "plant-alpha")))
            (check (micro-graphar-projection? dec) => #t)
            ;; Edge authority bytes in KONTGAR1 CSR metadata must not saturate to 255
            (let ((e0 (vector-ref (micro-graphar-projection-edges-vec dec) 0)))
              (check (fx<= (micro-graphar-edge-record-authority e0) 3) => #t))
            (let-values (((st-r st-tel)
                          (epistemic-worklist-dred-compute-standalone dec 202601100000 202601100000)))
              (check (worklist-dred-telemetry-cold-reads-touched st-tel) => 0)
              (check (and (member "inv-pump-limit" (memory-revision-receipt-grounded-visible-ids st-r)) #t) => #t)
              (check (member "zombie-a" (memory-revision-receipt-grounded-visible-ids st-r)) => #f)
              (check (member "work-single" (memory-revision-receipt-grounded-visible-ids st-r)) => #f))
            (let* ((vidx (micro-graphar-projection-vertex-index dec))
                   (v0 (micro-graphar-entity->vid vidx "inv-pump-limit")))
              (let-values (((sel cnt dbytes) (micro-graphar-decode-cold-selective cold-b vidx (list v0)))
                           ((all acnt abytes) (micro-graphar-decode-cold-all cold-b vidx)))
                (check cnt => 1)
                (check (> acnt 5) => #t)
                (check (< dbytes abytes) => #t)
                (check (string=? (caar sel) "inv-pump-limit") => #t)))
            ;; Tampered magic byte rejected fail-closed
            (let ((bad (u8vector-copy hot-b)))
              (u8vector-set! bad 0 0)
              (check (micro-graphar-decode-hot-csr-csc bad csr-b csc-b domain-id: "plant-alpha") => #f))))))))
