;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Unit Tests for Phase 17 (`Theorems 159a, 159b, 160, 161`):
;;;   - Theorem 159a: Org-Tree Intra-Document Sibling Cohesion (`doc_df=1, sec_df=2`)
;;;     recovers baseline <-> conditional sibling turns while preserving `SCC = 0`.
;;;   - Theorem 159b: Real `Reasoning.temporal-causality` Local-Cone DReD (`EpistemicMemoryBeliefReviser.`)
;;;     tags earlier superseded roots `CHALLENGED_BY_LATER_EVENT` without dropping verbatim text.
;;;   - Theorem 160: Zero-Leak ISO GQL Dispatch catches bare unfenced `MATCH ... RETURN`
;;;     statements natively via `parse-gql` (zero regex).
;;;   - Theorem 161: Query-Invariant Shannon-IDF L0 Topic Atlas emits identical Stratum-1
;;;     prefix across queries and commutes under arbitrary bijective vocabulary renaming.

(import :std/test
        (only-in :std/string/misc string-contains)
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/reasoning-lineage-evidence-memory
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/unified-org-fold-memory
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/interactive-gql-unfold-controller)

(export org-tree-cohesion-dred-shannon-l0-test)

(def (mk-doc did dom ts sec-pairs)
  (let ((secs (let lp ((xs sec-pairs) (i 0) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let ((p (car xs)))
                    (lp (cdr xs) (fx+ i 1)
                        (cons (make-ics-org-fold-section
                                did i (car p) "" (list (cdr p)) '() '() "")
                              acc)))))))
    (make-ics-org-fold-document
      did did ts (string-append "2025-01-" (number->string (+ 10 ts)))
      "tenant_alpha" dom '() secs 128)))

(def org-tree-cohesion-dred-shannon-l0-test
  (test-suite "Org-Tree Cohesion, Local-Cone DReD, Zero-Leak Bare GQL & Shannon L0 Atlas (Thm 159-161)"

    (test-case "Theorem 159a: Intra-document Org sibling cohesion recovers baseline <-> conditional rule on BEFORE"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st
          (mk-doc "doc_intro" "personal_life" 10
                  '(("turn_0" . "I go to Crysthene Pool for workouts because of my swimming routine.")
                    ("turn_1" . "Unrelated filler chat about afternoon clouds and coffee.")
                    ("turn_2" . "If my exercise routine changes, I will work out at Velthari Studio."))))
        (ics-unified-org-fold-ingest-document!
          st
          (mk-doc "doc_filler" "personal_life" 11
                  '(("turn_0" . "General filler session about weather and afternoon tea."))))
        (let-values (((ctx _dids _meta)
                      (ics-unified-org-fold-query st "Where do I work out?" top-docs: 4 top-secs: 6)))
          (check (and (string-contains ctx "Velthari Studio") #t) => #t)
          (check (and (string-contains ctx "Crysthene Pool") #t) => #t))))

    (test-case "Theorem 159b: Real Reasoning.temporal-causality Local-Cone DReD tags earlier challenged root losslessly"
      (let ((st (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st
          (mk-doc "doc_base" "software_project" 10
                  '(("turn_0" . "Our project structure is single-app with /src and /lib depending on Synthari framework.")
                    ("turn_1" . "Unrelated static verbatim log: ErrorCode-99182-XYZ."))))
        (ics-unified-org-fold-ingest-document!
          st
          (mk-doc "doc_change" "software_project" 20
                  '(("turn_0" . "Update: we migrated our Synthari framework to Velnor."))))
        ;; Contested fact -> Local-Cone DReD certifies CHALLENGED_BY_LATER_EVENT while preserving verbatim text!
        (let-values (((ctx _dids meta)
                      (ics-unified-org-fold-query st "What is our project structure?" top-docs: 4 top-secs: 6)))
          (check (cdr (assq 'lineage-dag-valid? meta)) => #t)
          (check (and (string-contains ctx "single-app with /src and /lib") #t) => #t)
          (check (and (string-contains ctx "Velnor") #t) => #t)
          (check (and (string-contains ctx "CHALLENGED_BY_LATER_EVENT") #t) => #t)
          (check (and (string-contains ctx "DRED_CERTIFIED: local-cone-lfp") #t) => #t))
        ;; Static uncontested fact -> stays grounded (NO false CHALLENGED_BY_LATER_EVENT on verbatim log!)
        (let-values (((ctx2 _dids2 _meta2)
                      (ics-unified-org-fold-query st "Recite ErrorCode-99182-XYZ" top-docs: 4 top-secs: 6)))
          (check (and (string-contains ctx2 "ErrorCode-99182-XYZ") #t) => #t)
          (check (not (string-contains ctx2 "CHALLENGED_BY_LATER_EVENT")) => #t))))

    (test-case "Theorem 160: Zero-Leak ISO GQL dispatch catches bare unfenced MATCH ... RETURN via parse-gql"
      (let-values (((k1 p1 _e1)
                    (ics-inspect-gql-unfold-turn
                      "MATCH (n:Entity {id: 'c605a94c#0'}) RETURN n;")))
        (check k1 => 'valid-unfold)
        (check (and (string-contains p1 "#+BEGIN_SRC gql") #t) => #t)
        (check (and (string-contains p1 "c605a94c#0") #t) => #t))
      (let-values (((k2 _p2 _e2)
                    (ics-inspect-gql-unfold-turn
                      "MATCH (n:Entity {id: 'broken_missing_brace') RETURN n;")))
        (check k2 => 'invalid-gql-block))
      (let-values (((k3 _p3 _e3)
                    (ics-inspect-gql-unfold-turn
                      "The answer is Velthari Studio.")))
        (check k3 => 'no-unfold)))

    (test-case "Theorem 161: Query-invariant Shannon-IDF L0 Topic Atlas + bijective equivariance"
      (let ((st1 (make-fresh-unified-org-fold-store))
            (st2 (make-fresh-unified-org-fold-store)))
        (ics-unified-org-fold-ingest-document!
          st1 (mk-doc "ep_a" "domain_x" 1 '(("s0" . "common chatter zyvanta sedan pottery"))))
        (ics-unified-org-fold-ingest-document!
          st1 (mk-doc "ep_b" "domain_x" 2 '(("s0" . "common chatter therwyn compact climbing"))))
        (ics-unified-org-fold-ingest-document!
          st1 (mk-doc "ep_c" "domain_x" 3 '(("s0" . "common chatter xylorim scooter"))))
        ;; Bijective vocabulary renaming: zyvanta->qalpha, sedan->qbeta, pottery->qgamma, ...
        (ics-unified-org-fold-ingest-document!
          st2 (mk-doc "ep_a" "domain_x" 1 '(("s0" . "common chatter qalpha qbeta qgamma"))))
        (ics-unified-org-fold-ingest-document!
          st2 (mk-doc "ep_b" "domain_x" 2 '(("s0" . "common chatter qdelta qepsilon qzeta"))))
        (ics-unified-org-fold-ingest-document!
          st2 (mk-doc "ep_c" "domain_x" 3 '(("s0" . "common chatter qeta qtheta"))))
        (let-values (((c1 _d1 m1) (ics-unified-org-fold-query st1 "Question alpha?" top-docs: 2 top-secs: 4)))
          (let-values (((c2 _d2 m2) (ics-unified-org-fold-query st1 "Completely different beta?" top-docs: 2 top-secs: 4)))
            (check (cdr (assq 'l0-prefix-tokens m1)) => (cdr (assq 'l0-prefix-tokens m2)))
            (check (and (string-contains c1 "topics:") #t) => #t)
            (check (and (string-contains c1 "zyvanta") #t) => #t)
            (check (and (string-contains c1 "therwyn") #t) => #t)
            (check (and (string-contains c1 "xylorim") #t) => #t)))
        (let-values (((cr _dr _mr) (ics-unified-org-fold-query st2 "Any query" top-docs: 2 top-secs: 4)))
          (check (and (string-contains cr "qalpha") #t) => #t)
          (check (and (string-contains cr "qdelta") #t) => #t)
          (check (and (string-contains cr "qeta") #t) => #t))))))
