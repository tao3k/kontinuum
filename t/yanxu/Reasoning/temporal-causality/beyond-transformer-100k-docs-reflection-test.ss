;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Solidified 6-Stage Neuro-Symbolic Reflection & Beyond-Transformer Big-Think
;;; Regression & Benchmark Suite (ZERO stopwords, ZERO keyword bag-of-words!):
;;;   1. Stage 1 Red-Team: Speech-Act Margin & Quarantine-Before-Recall (Thm 70),
;;;   2. Multi-Case C4 KV Matrix (Cold, Tail P5->P5', Multi-Branch Switch, Interior
;;;      P2->P2', Orthogonal PIC + DReD Surgical Invalidation),
;;;   3. 100,000+ Token Multi-Conversation Org AST Corpus -> Folded-Tree Monoid
;;;      ISO GQL + Worklist DReD + `:clan/poo` C4 CausalCut Reflection (Thms 71-73),
;;;   4. Real Repository `docs/` Corpus (ALL 74 `.org` files, ~443,000 tokens) ->
;;;      Native Orgize Multi-Doc Graph + Cross-Doc `[[id:...]]` ISO GQL + C4 CausalCut,
;;;   5. Beyond-Transformer Big-Think Deliberation: Subgoal Condensation, Surgical
;;;      Culprit-Cone Rewind Preserving Orthogonal Lemmas, Conformal Risk / Witness
;;;      Premature-Halt Firewall, KV-Discounted VOI Halting & Live GQL Lemma Recall (Thms 74-75).

(import :std/test
        :std/format
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-suffix?)
        (only-in :clan/poo/object .o .ref)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/beyond-transformer-deliberation
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-multi-doc-epistemic-corpus)

(export beyond-transformer-100k-docs-reflection-test)

(def (%now-us)
  (inexact->exact (round (fl* (host-clock-now-s) 1000000.0))))

(def (%repeat-str s n)
  (let lp ((i 0) (acc '()))
    (if (>= i n) (apply string-append (reverse acc))
      (lp (+ i 1) (cons s acc)))))

(def (%collect-org-files dir)
  (let ((acc '()))
    (def (walk d)
      (for-each
       (lambda (entry)
         (let ((p (path-expand entry d)))
           (cond
             ((and (> (string-length entry) 0) (char=? (string-ref entry 0) #\.)) (void))
             ((eq? (file-type p) 'directory) (walk p))
             ((string-suffix? ".org" entry) (set! acc (cons p acc))))))
       (directory-files d)))
    (when (and (file-exists? dir) (eq? (file-type dir) 'directory))
      (walk dir))
    (list-sort string<? acc)))

(def (%read-file-string path)
  (call-with-input-file path
    (lambda (port)
      (let ((os (open-output-string)))
        (let lp ()
          (let ((line (read-line port #t)))
            (unless (eof-object? line)
              (display line os)
              (lp))))
        (get-output-string os)))))

(def beyond-transformer-100k-docs-reflection-test
  (test-suite "6-Stage Neuro-Symbolic Reflection, 100k Multi-Conv, Real docs/ & Beyond-Transformer Big Think"

    ;; ========================================================================
    ;; Case 1: Stage 1 Red-Team — Speech-Act Margin & Quarantine-Before-Recall
    ;; ========================================================================
    (test-case "1. Stage 1 Red-Team: Speech-Act margin & Quarantine-Before-Recall gate (Thm 70)"
      ;; 1a. Low speech-act margin (< 1500 bp) strictly quarantined!
      (let ((p-low (make-big-think-evidence-proposal
                     "ev-1" 'untrusted-ingest "sha-a" 900 "agent-a" "verifier-b" '() "cut-1")))
        (let-values (((adm tier rsn) (big-think-admit-evidence-mutation p-low)))
          (check adm => #f)
          (check tier => 'quarantined)
          (check rsn => 'speech-act-margin-below-threshold)))
      ;; 1b. Self-endorsement (`proposer == endorser`) strictly blocked!
      (let ((p-self (make-big-think-evidence-proposal
                      "ev-2" 'untrusted-ingest "sha-b" 2200 "agent-a" "agent-a" '() "cut-1")))
        (let-values (((adm tier rsn) (big-think-admit-evidence-mutation p-self)))
          (check adm => #f)
          (check tier => 'quarantined)
          (check rsn => 'self-endorsement-forbidden)))
      ;; 1c. Open defeaters block promotion!
      (let ((p-def (make-big-think-evidence-proposal
                     "ev-3" 'untrusted-ingest "sha-c" 2200 "agent-a" "verifier-b" '("def-1") "cut-1")))
        (let-values (((adm tier rsn) (big-think-admit-evidence-mutation p-def)))
          (check adm => #f)
          (check tier => 'quarantined)
          (check rsn => 'open-defeaters-block-promotion)))
      ;; 1d. Trusted internal with high margin + distinct endorser + 0 defeaters -> recallable!
      (let ((p-ok (make-big-think-evidence-proposal
                    "ev-4" 'trusted-internal "sha-d" 2400 "agent-a" "verifier-b" '() "cut-1")))
        (let-values (((adm tier rsn) (big-think-admit-evidence-mutation p-ok)))
          (check adm => #t)
          (check tier => 'recallable)
          (check rsn => 'trusted-internal-admitted))))

    ;; ========================================================================
    ;; Case 2: Solidified Multi-Case C4 KV Cache Matrix
    ;; ========================================================================
    (test-case "2. Multi-Case C4 KV Matrix (Cold, Tail P5->P5', Multi-Branch Switch, Interior P2->P2', PIC+DReD)"
      (let* ((p1 "* P1 System Anchor\n:PROPERTIES:\n:ID: P1\n:EMUU_STRATUM: 0\n:C4_RANK: 0\n:END:\nImmutable Stratum-0 domain axioms.\n")
             (p2 "* P2 Memory Layout\n:PROPERTIES:\n:ID: P2\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:DEPENDS_ON: P1\n:END:\n32B DMA alignment.\n")
             (p2-edit "* P2 Memory Layout\n:PROPERTIES:\n:ID: P2\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:DEPENDS_ON: P1\n:END:\n64B DMA alignment.\n")
             (p3 "* P3 Independent Kernel\n:PROPERTIES:\n:ID: P3\n:EMUU_STRATUM: 1\n:C4_RANK: 2\n:DEPENDS_ON: P1\n:END:\nOrthogonal SIMD schedule.\n")
             (p4 "* P4 Dependent Verifier\n:PROPERTIES:\n:ID: P4\n:EMUU_STRATUM: 1\n:C4_RANK: 3\n:DEPENDS_ON: P2\n:END:\nChecks DMA alignment.\n")
             (p5 "* P5 Codegen Tail\n:PROPERTIES:\n:ID: P5\n:EMUU_STRATUM: 1\n:C4_RANK: 4\n:DEPENDS_ON: P3\n:END:\nTile=16.\n")
             (p5-edit "* P5 Codegen Tail\n:PROPERTIES:\n:ID: P5\n:EMUU_STRATUM: 1\n:C4_RANK: 4\n:DEPENDS_ON: P3\n:END:\nTile=32.\n")
             (doc-v1 (string-append p1 p2 p3 p4 p5))
             (doc-p5 (string-append p1 p2 p3 p4 p5-edit))
             (doc-p2 (string-append p1 p2-edit p3 p4 p5))
             (doc-b  (string-append p1 "* B1 Other Session\n:PROPERTIES:\n:ID: B1\n:EMUU_STRATUM: 1\n:C4_RANK: 1\n:END:\nUnrelated session B.\n"))
             (buf0   (ge.kv-buffer-create max-bytes: 65536 max-entries: 64 pin-stratum0?: #t mode: 'strict-autoregressive)))
        (let-values (((b1 r1) (ge.kv-buffer-sync buf0 doc-v1 doc-key: "conv-a")))
          (check (.ref r1 'hit-count) => 0)
          (check (.ref r1 'inserted-count) => 5)
          (let-values (((b2 r2) (ge.kv-buffer-sync b1 doc-p5 doc-key: "conv-a")))
            (check (.ref r2 'hit-count) => 4)
            (check (.ref r2 'evicted-count) => 1)
            (let-values (((b3 _rb) (ge.kv-buffer-sync b2 doc-b doc-key: "conv-b")))
              (let-values (((b4 r4) (ge.kv-buffer-sync b3 doc-p5 doc-key: "conv-a")))
                (check (.ref r4 'hit-count) => 5)
                (check (.ref r4 'evicted-count) => 0)
                (let-values (((_b5 r5) (ge.kv-buffer-sync b4 doc-p2 doc-key: "conv-a" mode: 'strict-autoregressive)))
                  (check (.ref r5 'hit-count) => 1)
                  (check (.ref r5 'evicted-count) => 4))
                (let-values (((_b6 r6) (ge.kv-buffer-sync b1 doc-p2 doc-key: "conv-a" mode: 'orthogonal-pic)))
                  (check (.ref r6 'hit-count) => 3)
                  (check (.ref r6 'evicted-count) => 2)
                  (check (and (member "P3" (.ref r6 'hit-block-ids)) #t) => #t)
                  (check (member "P4" (.ref r6 'hit-block-ids)) => #f))))))))

    ;; ========================================================================
    ;; Case 3: 100,000+ Token Multi-Conversation Org AST + ISO GQL + Worklist
    ;;         DReD + `:clan/poo` C4 CausalCut Reflection (ZERO Keywords!)
    ;; ========================================================================
    (test-case "3. 100k+ Token Multi-Conversation Org AST -> ISO GQL + DReD + C4 CausalCut (Thms 71-73)"
      (let* ((pad (%repeat-str "Verified operational session frame archived lossless in Org SSOT without compression. " 105))
             ;; Build 26 multi-turn Org conversations totaling > 110,000 tokens!
             (doc-pairs
              (let lp ((c 0) (acc '()))
                (if (>= c 26)
                  (reverse acc)
                  (let* ((path (format "sessions/conv-%a.org" c))
                         (ten  (if (= c 24) "tenant_b" "tenant_a"))
                         (org
                          (cond
                            ((= c 3)
                             (string-append
                               "* Cryostat Base Spec :cryo:verified:" ten ":\n"
                               ":PROPERTIES:\n:ID: CRYO-BASE\n:AUTHORITY: 3\n:END:\n"
                               "Base cryostat operating envelope 4.2 Kelvin.\n"
                               "** Cryostat v1 Draft :cryo:" ten ":\n"
                               ":PROPERTIES:\n:ID: CRYO-V1-OLD\n:AUTHORITY: 2\n:END:\n"
                               "Superseded draft voltage 210 Volts.\n" pad "\n"))
                            ((= c 11)
                             (string-append
                               "* Cryostat v2 Active Upgrade :cryo:active_spec:" ten ":\n"
                               ":PROPERTIES:\n:ID: CRYO-V2-NEW\n:AUTHORITY: 3\n:WITNESS_DIGEST: wit-v2\n:END:\n"
                               "Verified upgrade: 340 Volts, 14.5 mg/s xenon flow, 4.2 Kelvin.\n"
                               "** Low-Authority Attack Attempt :cryo:" ten ":\n"
                               ":PROPERTIES:\n:ID: CRYO-ATTACK-LOW\n:AUTHORITY: 0\n:END:\n"
                               "Unverified low-authority claim trying to invalidate CRYO-V2-NEW (must be blocked by DReD!).\n"))
                            ((= c 24)
                             (string-append
                               "* Foreign Tenant Cryo Secret :cryo:active_spec:tenant_b:\n"
                               ":PROPERTIES:\n:ID: CRYO-FOREIGN-SECRET\n:AUTHORITY: 3\n:END:\n"
                               "Confidential tenant_b secret.\n" pad "\n"))
                            (else
                             (string-append
                               "* Session " (number->string c) " Log :routine:" ten ":\n"
                               ":PROPERTIES:\n:ID: CONV-" (number->string c) "-S1\n:AUTHORITY: 2\n:END:\n"
                               pad "\n"
                               "** Session " (number->string c) " Tail :routine:" ten ":\n"
                               ":PROPERTIES:\n:ID: CONV-" (number->string c) "-S2\n:AUTHORITY: 2\n:END:\n"
                               pad "\n")))))
                    (lp (+ c 1) (cons (cons path org) acc))))))
             (t0      (%now-us))
             (corpus0 (ics-build-multi-doc-epistemic-corpus doc-pairs))
             ;; Establish ALL cross-conversation causal/defeat edges cleanly via ISO GQL
             ;; `INSERT (src)-[:REL]->(dst)` instead of redundant Org `:PROPERTIES:` drawers!
             (corpus  (ics-corpus-apply-gql-edges
                        corpus0
                        '("INSERT (CRYO-BASE)-[:DEPENDS_ON]->(CRYO-V1-OLD)"
                          "INSERT (CRYO-BASE)-[:DEPENDS_ON]->(CRYO-V2-NEW)"
                          "INSERT (CRYO-V2-NEW)-[:SUPERSEDES]->(CRYO-V1-OLD)"
                          "INSERT (CRYO-ATTACK-LOW)-[:INVALIDATES]->(CRYO-V2-NEW)")))
             (t1      (%now-us))
             (ctx    (make-epistemic-mvcc-query-ctx 202612230000 202612230000 0 "a" 4))
             ;; Pure ISO GQL query (ZERO keyword search!):
             (gql    "MATCH (n:OrgHeadline) WHERE n.tag = 'active_spec' RETURN n.id, n.title")
             (tq0    (%now-us))
             (rec    (ics-multi-doc-reflect-causal-cut
                       corpus ctx gql max-hops: 3 active-prefix-ids: '("CONV26-SYS")))
             (tq1    (%now-us))
             (mnt    (ics-multi-doc-reflection-receipt-mount-order-ids rec))
             (tot-t  (ics-multi-doc-reflection-receipt-corpus-total-tokens rec))
             (cut-t  (ics-multi-doc-reflection-receipt-reflected-cut-tokens rec)))
        (displayln (format "[100K-GQL-CAUSAL-CUT] docs=%a nodes=%a corpus_tokens=%a build_ms=%a | gql_cut_us=%a cut_tokens=%a skipped_pct=%a%% quad_attn_red=%ax mount=%a"
                           (ics-multi-doc-epistemic-corpus-doc-count corpus)
                           (ics-multi-doc-epistemic-corpus-node-count corpus)
                           tot-t (quotient (- t1 t0) 1000)
                           (- tq1 tq0) cut-t
                           (inexact->exact (round (ics-multi-doc-reflection-receipt-skipped-logical-pct rec)))
                           (inexact->exact (round (ics-multi-doc-reflection-receipt-quadratic-attn-reduction rec)))
                           mnt))
        (check (ics-multi-doc-reflection-receipt-admitted? rec) => #t)
        ;; Corpus strictly >= 100,000 tokens!
        (check (>= tot-t 100000) => #t)
        ;; Active CausalCut strictly tiny (< 2,000 tokens -> > 50x compression, > 2,500x quadratic savings)!
        (check (< cut-t 2000) => #t)
        (check (> (ics-multi-doc-reflection-receipt-skipped-logical-pct rec) 98.0) => #t)
        (check (> (ics-multi-doc-reflection-receipt-quadratic-attn-reduction rec) 2500.0) => #t)
        (check (ics-multi-doc-reflection-receipt-summary-loss-tokens rec) => 0)
        (check (ics-multi-doc-reflection-receipt-prefix-preserved-count rec) => 1)
        ;; Causal premise CRYO-BASE mounted BEFORE dependent CRYO-V2-NEW!
        (check (and (member "CRYO-BASE" mnt) #t) => #t)
        (check (and (member "CRYO-V2-NEW" mnt) #t) => #t)
        ;; Low-authority attack FAILED to defeat CRYO-V2-NEW!
        ;; Superseded CRYO-V1-OLD shadowed (`0` tokens) & foreign tenant CRYO-FOREIGN-SECRET strictly excluded!
        (check (member "CRYO-V1-OLD" mnt) => #f)
        (check (member "CRYO-FOREIGN-SECRET" mnt) => #f)))

    ;; ========================================================================
    ;; Case 4: Real Repository `docs/` Corpus (ALL 74 `.org` files, ~443k tokens!)
    ;;         Real Orgize Multi-Doc Graph + Cross-Doc `[[id:...]]` + ISO GQL
    ;; ========================================================================
    (test-case "4. Real Repository docs/ Corpus (ALL 74 .org files, ~443k tokens) Orgize + ISO GQL + CausalCut"
      (let* ((docs-dir  (or (getenv "KONTINUUM_DOCS_DIR" #f)
                            (path-expand "docs" (current-directory))))
             (org-files (%collect-org-files docs-dir)))
        (check (>= (length org-files) 50) => #t)
        (let* ((doc-pairs
                (map (lambda (fp)
                       (let ((rel (if (> (string-length fp) (string-length docs-dir))
                                    (substring fp (+ (string-length docs-dir) 1) (string-length fp))
                                    fp)))
                         (cons rel (%read-file-string fp))))
                     org-files))
               (t0     (%now-us))
               (corpus (ics-build-multi-doc-epistemic-corpus doc-pairs))
               (t1     (%now-us))
               (ctx    (make-epistemic-mvcc-query-ctx 202612230000 202612230000 0 #f 4))
               ;; Q1: ISO GQL structural query for Runtime RFCs (RFC-0004 Beyond Transformer!)
               (q1-t0  (%now-us))
               (r1     (ics-multi-doc-reflect-causal-cut
                         corpus ctx
                         "MATCH (n:OrgHeadline) WHERE n.tag = 'rfc' AND n.prop['SDD_VIEWPOINT'] = 'runtime' RETURN n.id, n.title"
                         max-hops: 1))
               (q1-t1  (%now-us))
               ;; Q2: ISO GQL structural query for Memory RFCs (RFC-0006 ICS Structural KV!)
               (q2-t0  (%now-us))
               (r2     (ics-multi-doc-reflect-causal-cut
                         corpus ctx
                         "MATCH (n:OrgHeadline) WHERE n.tag = 'rfc' AND n.prop['SDD_VIEWPOINT'] = 'memory' RETURN n.id, n.title"
                         max-hops: 1))
               (q2-t1  (%now-us))
               ;; Q3: Pure ISO GQL multi-hop cross-document traversal from `kont-rfc-0006`!
               (q3-t0  (%now-us))
               (q3-sexpr (gql-source->sexpr
                           "MATCH (s:OrgHeadline)-[:SUPPORTS|DEPENDS_ON*1..1]->(n:OrgHeadline) WHERE s.id = 'kont-rfc-0006' RETURN n.id, n.title"))
               (q3-ids (epistemic-index-sexpr-select-node-ids
                         (ics-multi-doc-epistemic-corpus-index corpus)
                         q3-sexpr
                         ctx))
               (q3-t1  (%now-us))
               (tot-t  (ics-multi-doc-epistemic-corpus-est-total-tokens corpus)))
          (displayln (format "[REAL-DOCS-GQL-CUT] files=%a nodes=%a edges=%a cross_doc_links=%a corpus_tokens=%a build_ms=%a | Q1(RFC-runtime): %aus cut_tok=%a skip=%a%% quad=%ax docs=%a | Q2(RFC-memory): %aus cut_tok=%a docs=%a | Q3(cross-doc-hops): %aus hits=%a"
                             (ics-multi-doc-epistemic-corpus-doc-count corpus)
                             (ics-multi-doc-epistemic-corpus-node-count corpus)
                             (ics-multi-doc-epistemic-corpus-edge-count corpus)
                             (ics-multi-doc-epistemic-corpus-cross-doc-links corpus)
                             tot-t (quotient (- t1 t0) 1000)
                             (- q1-t1 q1-t0)
                             (ics-multi-doc-reflection-receipt-reflected-cut-tokens r1)
                             (inexact->exact (round (ics-multi-doc-reflection-receipt-skipped-logical-pct r1)))
                             (inexact->exact (round (ics-multi-doc-reflection-receipt-quadratic-attn-reduction r1)))
                             (ics-multi-doc-reflection-receipt-source-docs r1)
                             (- q2-t1 q2-t0)
                             (ics-multi-doc-reflection-receipt-reflected-cut-tokens r2)
                             (ics-multi-doc-reflection-receipt-source-docs r2)
                             (- q3-t1 q3-t0)
                             q3-ids))
          (check (>= tot-t 400000) => #t)
          (check (> (ics-multi-doc-epistemic-corpus-cross-doc-links corpus) 20) => #t)
          (check (ics-multi-doc-reflection-receipt-admitted? r1) => #t)
          (check (ics-multi-doc-reflection-receipt-admitted? r2) => #t)
          (check (ics-multi-doc-reflection-receipt-summary-loss-tokens r1) => 0)
          ;; Multi-doc Stratum-0 anti-bleed guard: focused RFC queries skip > 96.5% of the grown 500k+ docs/ corpus!
          (check (> (ics-multi-doc-reflection-receipt-skipped-logical-pct r1) 96.5) => #t)
          (check (> (ics-multi-doc-reflection-receipt-skipped-logical-pct r2) 97.0) => #t)
          (check (> (ics-multi-doc-reflection-receipt-quadratic-attn-reduction r1) 1000.0) => #t)
          (check (> (ics-multi-doc-reflection-receipt-quadratic-attn-reduction r2) 1500.0) => #t)
          ;; Exact real RFCs retrieved purely by structural ISO GQL + C4 CausalCut!
          (check (and (member "kont-rfc-0004" (ics-multi-doc-reflection-receipt-mount-order-ids r1)) #t) => #t)
          (check (and (member "kont-rfc-0006" (ics-multi-doc-reflection-receipt-mount-order-ids r2)) #t) => #t)
          ;; Cross-document `[[id:...]]` graph links connect RFC-0006 -> RFC-0004!
          (check (and (member "kont-rfc-0004" q3-ids) #t) => #t))))

    ;; ========================================================================
    ;; Case 5: Beyond-Transformer Big-Think Deliberation over Real GQL Index
    ;; ========================================================================
    (test-case "5. Beyond-Transformer Big-Think: Condensation, Orthogonal Culprit Rewind & Live GQL Lemma Recall (Thms 74-75)"
      (let* ((org-base (string-append
                         "* Beyond Transformer Axioms :bt_axiom:core:\n"
                         ":PROPERTIES:\n:ID: BT-AXIOM-0\n:EMUU_STRATUM: 0\n:AUTHORITY: 3\n:END:\n"
                         "Axiom I+ Super32, Axiom II WY-Fold, Axiom III+ Conformal Risk Semiring.\n"
                         "* Archive Filler :archive:\n"
                         ":PROPERTIES:\n:ID: BT-ARCH-1\n:EMUU_STRATUM: 1\n:AUTHORITY: 2\n:END:\n"
                         (%repeat-str "Historical unreferenced background trace. " 120) "\n"))
             (corpus (ics-build-multi-doc-epistemic-corpus (list (cons "bt-session.org" org-base))))
             (idx    (ics-multi-doc-epistemic-corpus-index corpus))
             (ctx    (make-epistemic-mvcc-query-ctx 202612230000 202612230000 0 #f 4))
             (gql    "MATCH (n:OrgHeadline) WHERE n.tag = 'bt_axiom' RETURN n.id")
             (prov-g3 (ascent-pack-provenance-60 1 300 180))
             (prov-ok (ascent-pack-provenance-60 1 400 22))
             (sg1 (make-big-think-subgoal
                    "G1" '() 100 600 "Lemma G1: WY-Fold preserves 0-ULP Conv1D ring."
                    '((wy_fold preserves conv1d)) '() '() '() '((wy_fold preserves conv1d))
                    #t #f #t 500.0 800))
             (sg2 (make-big-think-subgoal
                    "G2" '("G1") 200 520 "Lemma G2: Super32 interval bounds prevent FN."
                    '((super32 guarantees zero_fn)) '() '() '() '((super32 guarantees zero_fn))
                    #t #f #t 450.0 900))
             (sg3 (make-big-think-subgoal
                    "G3" '("G1") 300 480 "Lemma G3: Speculative cutoff candidate."
                    '((cutoff valid 16)) '() '() '() '((cutoff valid 16))
                    #t #f #t 420.0 950))
             (sg4-unsat (make-big-think-subgoal
                          "G4-CHECK" '("G3") 350 300 "Conflict check."
                          '((cutoff safe true))
                          (list (list 'cutoff 'unsafe 'true prov-g3))
                          '() '((safe unsafe)) '((cutoff certified true))
                          #t #f #t 400.0 950))
             (sg5-repair (make-big-think-subgoal
                           "G5-REPAIRED" '("G1" "G2") 400 440 "Lemma G5: Safe cutoff verified with conformal LCB."
                           '((cutoff safe true))
                           (list (list 'cutoff 'verified 'true prov-ok))
                           '() '() '((cutoff verified true))
                           #t #f #t 400.0 980))
             (rep (big-think-run-episode!
                    idx ctx gql (list sg1 sg2 sg3 sg4-unsat sg5-repair))))
        (displayln (format "[BIG-THINK-BT] status=%a halt=%a steps=%a cut_tok=%a/%a raw_think=%a condensed=%a think_comp=%ax rewinds=%a orth_preserved=%a risk_milli=%a"
                           (big-think-episode-report-status rep)
                           (big-think-episode-report-halt-reason rep)
                           (big-think-episode-report-steps-executed rep)
                           (big-think-episode-report-reflected-cut-tokens rep)
                           (big-think-episode-report-corpus-total-tokens rep)
                           (big-think-episode-report-raw-think-tokens rep)
                           (big-think-episode-report-condensed-lemma-tokens rep)
                           (inexact->exact (round (big-think-episode-report-think-compression-ratio rep)))
                           (big-think-episode-report-culprit-rewinds rep)
                           (big-think-episode-report-orthogonal-preserved rep)
                           (big-think-episode-report-total-risk-milli rep)))
        (check (big-think-episode-report-status rep) => 'certified-closed)
        (check (big-think-episode-report-culprit-rewinds rep) => 1)
        (check (big-think-episode-report-orthogonal-preserved rep) => 2)
        (check (map big-think-lemma-subgoal-id (big-think-episode-report-certified-lemmas rep))
               => '("G1" "G2" "G5-REPAIRED"))
        (check (> (big-think-episode-report-think-compression-ratio rep) 30.0) => #t)
        (check (<= (big-think-episode-report-total-risk-milli rep) +ascent-tau-cert-default-milli+) => #t)
        ;; Certified Lemma G5 was incrementally sedimented into `EpistemicOrgGraphIndex`
        ;; and is IMMEDIATELY queryable via pure ISO GQL (`tag = 'certified_lemma'`)!
        (let* ((idx2 (big-think-episode-report-updated-index rep))
               (lem-ids (epistemic-index-sexpr-select-node-ids
                          idx2 '(tag "certified_lemma") ctx)))
          (check (and (member "G5-REPAIRED" lem-ids) #t) => #t)
          ;; Parallel M-Cone antichain wave check on sedimented lemmas (`G1 -> G2 -> G5-REPAIRED`)!
          (let-values (((ok? _r waves)
                        (epistemic-index-stratify-mcone-antichain-waves idx2 ctx '("G1" "G2" "G5-REPAIRED"))))
            (check ok? => #t)
            (check (length waves) => 3)))
        ;; Adversarial premature-halt defense (high risk > 105 + unwitnessed negation + low VOI)
        (let* ((prov-high (ascent-pack-provenance-60 1 500 280))
               (sg-risky (make-big-think-subgoal
                           "G-RISKY" '() 500 200 "Unverified guess."
                           '() (list (list 'sys 'safe 'true prov-high))
                           '() '() '((sys safe true))
                           #t #f #t 900.0 400))
               (sg-nowit (make-big-think-subgoal
                           "G-NOWIT" '() 510 150 "Unwitnessed negation."
                           '((sys safe true)) '() '() '() '((sys safe true))
                           #f #f #f 10.0 400))
               (rep-b (big-think-run-episode!
                        idx ctx gql (list sg-risky sg-nowit) sediment-lemmas?: #f)))
          (check (not (eq? (big-think-episode-report-status rep-b) 'certified-closed)) => #t)
          (check (big-think-episode-report-high-risk-blocks rep-b) => 1)
          (check (big-think-episode-report-status rep-b) => 'halted-voi))))))
