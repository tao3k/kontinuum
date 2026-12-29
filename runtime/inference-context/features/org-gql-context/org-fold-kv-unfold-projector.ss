;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector
;;; Boundary L4/L5: Prefix-Conserving Stratum-0/1/2 EMUU-KV Projector, Atomic Block Packer & GQL Unfold Exporter.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms epistemic-estimate-calibrated-bpe-tokens epistemic-truncate-to-calibrated-bpe)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
                 epistemic-verify-closed-world-premise closed-world-premise-receipt-verdict closed-world-premise-receipt-missing-witnesses)
        "./org-fold-atomic-store.ss" "./org-fold-lineage-router.ss"
        (only-in "./open-ontology-gql-contract.ss" ascent-ontology-spec? make-base-ascent-ontology-spec render-ascent-ontology-spec-babel-block make-org-table-spec format-org-table)
        (only-in "./abductive-multiwave-gql-controller.ss" ics-extract-aria-ast-role-inventory ics-render-aria-ast-role-inventory)
        "./counterfactual-gotcha-consolidator.ss" "./star-causal-org-kv-projector.ss"
        (only-in "./symbolic-dred-proof-projector.ss" ics-symbolic-dred-redact-secrets)
        (prefix-in "./memory-math-kernel.ss" math.)
        (prefix-in "./swa-envelope-policy.ss" swa.)
        (prefix-in "./epistemic-causal-lineage-frontier.ss" lin.))

(export OrgFoldKvUnfoldProjector. ics-unified-org-fold-query ics-unified-org-fold-store->unfold-records)
(declare (block) (standard-bindings) (extended-bindings))
(.def OrgFoldKvUnfoldProjector.
  feature-name: 'org-fold-kv-unfold-projector emuu-kv-prefix-conserving?: #t
  atomic-verbatim-block-conserved?: #t swa-dual-turn-calibrated?: #t zero-nl-phrase-hardcoding?: #t zero-regex?: #t)

(def (%build-l0-corpus-directory (st : ics-unified-org-fold-store) (max-bpe : :fixnum))
  (let* ((cht (ics-unified-org-fold-store-l0-atlas-cache st))
         (cached (and (hash-table? cht) (hash-ref cht max-bpe #f))))
    (if (pair? cached)
      (values (car cached) (cadr cached) (caddr cached))
      (let* ((docs (c4-stable-sort (ics-unified-org-fold-store-documents st)
                     (lambda (a b)
                       (let ((ta (ics-org-fold-document-timestamp a)) (tb (ics-org-fold-document-timestamp b)))
                         (if (= ta tb) (string<? (ics-org-fold-document-doc-id a) (ics-org-fold-document-doc-id b)) (< ta tb))))))
             (rows '()) (used 18) (cov (make-hash-table)) (n-docs (max 1 (length docs))) (topic-k (if (fx<= n-docs 32) 4 0))
             (saht (ics-unified-org-fold-store-sec-atoms-ht st)) (ddht (ics-unified-org-fold-store-doc-df-table st)))
        (for-each
          (lambda (d)
            (when (fx< used max-bpe)
              (let* ((did (ics-org-fold-document-doc-id d)) (dom (org-fold-clip-str (ics-org-fold-document-domain d) 14))
                     (out-s (let ((ol (swa.doc-outcome-label (ics-org-fold-document-tags d))))
                              (cond ((org-fold-ci-contains? ol "fail") "FAIL")
                                    ((org-fold-ci-contains? ol "succ") "PASS")
                                    (else (org-fold-clip-str (ics-org-fold-document-date-str d) 10)))))
                     (sum-s (if (fx> topic-k 0)
                              (let ((ta (swa.compute-doc-shannon-topic-atoms
                                          (map (lambda (s) (org-fold-sec-key did (ics-org-fold-section-sec-idx s)))
                                               (ics-org-fold-document-sections d)) saht ddht n-docs max-atoms: topic-k)))
                                (if (pair? ta) (string-join ta ",") (org-fold-clip-str (ics-org-fold-document-title d) 34)))
                              (org-fold-clip-str (ics-org-fold-document-title d) 36)))
                     (r    (list did dom out-s sum-s))
                     (rbpe (max 5 (epistemic-estimate-calibrated-bpe-tokens (string-join r " | ")))))
                (when (fx<= (fx+ used rbpe) max-bpe)
                  (set! rows (cons r rows)) (set! used (fx+ used rbpe)) (hash-put! cov did #t)))))
          docs)
        (let* ((tbl-txt (if (pair? rows)
                          (string-trim (format-org-table
                            (make-org-table-spec
                              headers: '("doc_id" "env" "status" "summary")
                              rows: (reverse rows)
                              name: "l0_corpus_directory")))
                          ""))
               (act-used (if (fx> (string-length tbl-txt) 0) (fx+ 38 (epistemic-estimate-calibrated-bpe-tokens tbl-txt)) 0))
               (secs (if (fx> (string-length tbl-txt) 0)
                       (list (make-ics-star-causal-section-input
                               "l0_folded_corpus_directory" "FOLDED L0 CORPUS DIRECTORY (GQL UNFOLDABLE)" tbl-txt 10 '())) '())))
          (when (hash-table? cht) (hash-put! cht max-bpe (list secs cov act-used)))
          (values secs cov act-used))))))

(def (%clean-anchor-title (anc : :string) (dstr : :string)) => :string
  (if (or (fx= (string-length anc) 0) (string=? anc dstr)) ""
    (let* ((n (string-length anc)) (q1 (let lp ((i 0)) (cond ((fx>= i n) #f) ((char=? (string-ref anc i) #\') (fx+ i 1)) (else (lp (fx+ i 1))))))
           (q2 (and q1 (let lp2 ((j q1)) (cond ((fx>= j n) #f) ((char=? (string-ref anc j) #\') j) (else (lp2 (fx+ j 1)))))))
           (r0 (if (and q1 q2 (fx> q2 q1)) (substring anc q1 q2) anc)) (rn (string-length r0))
           (rw (let lp3 ((k 0)) (cond ((fx> (fx+ k 3) rn) r0) ((string=? (substring r0 k (fx+ k 3)) " | ") (substring r0 0 k)) (else (lp3 (fx+ k 1)))))))
      (org-fold-clip-str (string-trim rw) 14))))

(def (%render-doc-l1-outline (doc : ics-org-fold-document)) => :string
  (let* ((did (ics-org-fold-document-doc-id doc)) (dstr (org-fold-clip-str (ics-org-fold-document-date-str doc) 10))
         (secs (ics-org-fold-document-sections doc))
         (hdr (string-append "id='" did "' (" dstr ") " (org-fold-clip-str (ics-org-fold-document-title doc) 54)))
         (runs0 (let lp ((xs secs) (cur-t #f) (s0 0) (s1 0) (acc '()))
                  (if (null? xs)
                    (reverse (if cur-t (cons (list s0 s1 cur-t) acc) acc))
                    (let* ((sec (car xs)) (idx (ics-org-fold-section-sec-idx sec))
                           (pt (%clean-anchor-title (ics-org-fold-section-anchor sec) (ics-org-fold-document-date-str doc)))
                           (lbl (if (fx> (string-length pt) 0) pt (org-fold-clip-str (ics-org-fold-section-heading sec) 20))))
                      (cond ((not cur-t) (lp (cdr xs) lbl idx idx acc))
                            ((string=? lbl cur-t) (lp (cdr xs) cur-t s0 idx acc))
                            (else (lp (cdr xs) lbl idx idx (cons (list s0 s1 cur-t) acc))))))))
         ;; Deduplicate repeated tab bounce-backs when `> 5` runs so late modules (e.g. `s28..40:[Problems]`) are never chopped:
         (runs (if (fx<= (length runs0) 5) runs0
                 (let ((seen-l (make-hash-table)))
                   (filter (lambda (r) (and (not (hash-key? seen-l (caddr r))) (begin (hash-put! seen-l (caddr r) #t) #t))) runs0))))
         (flow (string-join (map (lambda (r)
                                   (string-append "s" (number->string (car r))
                                                  (if (fx> (cadr r) (car r)) (string-append ".." (number->string (cadr r))) "")
                                                  ":[" (caddr r) "]"))
                                 runs) "->")))
    (if (fx> (string-length flow) 0) (string-append hdr "\n  FLOW: " flow) hdr)))

(def (%select-l2-section-body
       (doc : ics-org-fold-document) (sec : ics-org-fold-section)
       (idf-ht : :t) (phrases : :list) (max-bpe : :fixnum)
       dred-banner: (dred-ban : :string := "") next-sec: (nxt-sec : :t := #f)) => :string
  (let* ((did   (ics-org-fold-document-doc-id doc))
         (idx   (ics-org-fold-section-sec-idx sec))
         (hd    (ics-org-fold-section-heading sec))
         (dstr  (ics-org-fold-document-date-str doc))
         (anc   (ics-org-fold-section-anchor sec))
         (nt    (ics-org-fold-section-note sec))
         (blks  (org-fold-group-atomic-blocks (ics-org-fold-section-lines sec)))
         (app   (ics-org-fold-section-appeared sec))
         (out-l (swa.doc-outcome-label (ics-org-fold-document-tags doc)))
         (show-anc? (and (fx> (string-length anc) 0) (not (string=? anc dstr))))
         (nxt-ln (if (ics-org-fold-section? nxt-sec)
                   (let* ((na  (%clean-anchor-title (ics-org-fold-section-anchor nxt-sec) dstr))
                          (nap (ics-org-fold-section-appeared nxt-sec))
                          (nhd (ics-org-fold-section-heading nxt-sec)))
                     (if (or (fx> (string-length na) 0) (pair? nap))
                       (string-append "\nNEXT_STATE: " (org-fold-clip-str nhd 26)
                                      (if (fx> (string-length na) 0) (string-append " -> [" na "]") "")
                                      (if (pair? nap) (string-append " +" (org-fold-clip-str (car nap) 36)) ""))
                       ""))
                   ""))
         (anc-s  (%clean-anchor-title anc dstr))
         (meta-h (string-append
                   "[id='" did "#" (number->string idx) "' | " (org-fold-clip-str hd 32)
                   (if (fx> (string-length anc-s) 0) (string-append " | " anc-s) "")
                   (if (fx> (string-length out-l) 0) (string-append " | " out-l) "") "]"
                   dred-ban nxt-ln
                   (if (fx> (string-length nt) 0) (string-append "\nNOTE: " (org-fold-clip-str nt 125)) "")))
         (meta-c (let-values (((mh _r _f) (epistemic-truncate-to-calibrated-bpe meta-h (max 54 (fxquotient (fx* max-bpe 34) 100))))) mh))
         (aria-b (max 112 (min 260 (fxquotient (fx* max-bpe 68) 100))))
         (aria-txt (if (and (fx>= max-bpe 96) (pair? (ics-org-fold-section-lines sec)))
                     (let ((inv (ics-extract-aria-ast-role-inventory (ics-org-fold-section-lines sec))))
                       (if (pair? inv)
                         (ics-render-aria-ast-role-inventory inv max-bpe: aria-b idf-ht: idf-ht phrases: phrases)
                         ""))
                     ""))
         (hdr   (if (fx> (string-length aria-txt) 0) (string-append meta-c "\n" aria-txt) meta-c))
         (full-raw (string-append
                     hdr
                     (if (pair? app) (string-append "\n+DIFF: " (string-join app " ; ")) "")
                     (if (pair? blks) (string-append "\n" (string-join blks "\n")) ""))))
    (if (fx<= (epistemic-estimate-calibrated-bpe-tokens full-raw) max-bpe)
      full-raw
      (let* ((vec  (list->vector blks))
             (n    (vector-length vec))
             (sc   (make-vector n 0))
             (keep (make-vector n #f)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (let ((blk (vector-ref vec i)) (s 0))
            (for-each (lambda (ph) (when (org-fold-ci-contains? blk ph) (set! s (fx+ s 120)))) phrases)
            (let ((seen (make-hash-table)))
              (for-each
                (lambda (w)
                  (when (and (hash-key? idf-ht w) (not (hash-key? seen w)))
                    (hash-put! seen w #t)
                    (set! s (fx+ s (hash-ref idf-ht w 16)))))
                (epistemic-extract-multilingual-atoms blk)))
            (vector-set! sc i s)))
        (let* ((ord  (c4-stable-sort
                       (let lp ((i 0) (acc '()))
                         (if (fx>= i n) acc (lp (fx+ i 1) (cons (cons i (vector-ref sc i)) acc))))
                       (lambda (a b) (fx> (cdr a) (cdr b)))))
               (used (epistemic-estimate-calibrated-bpe-tokens hdr))
               (app-txt (if (pair? app)
                          (let ((s-app (map cdr (c4-stable-sort
                                                  (map (lambda (ln)
                                                         (let ((s 0))
                                                           (for-each (lambda (w) (set! s (fx+ s (hash-ref idf-ht w 0))))
                                                                     (epistemic-extract-multilingual-atoms ln))
                                                           (cons s ln))) app)
                                                  (lambda (a b) (fx> (car a) (car b)))))))
                            (let-values (((at _rb ab)
                                          (epistemic-truncate-to-calibrated-bpe
                                            (string-join s-app " ; ")
                                            (max 32 (fxquotient (fx* max-bpe 30) 100)))))
                              (set! used (fx+ used ab)) at))
                          "")))
          (for-each
            (lambda (pr)
              (when (fx< used max-bpe)
                (let* ((i (car pr)) (lo (max 0 (fx- i 1))) (hi (min (fx- n 1) (fx+ i 1))))
                  (for-each (lambda (j)
                              (when (and (not (vector-ref keep j)) (fx< used max-bpe))
                                (let ((lb (max 2 (epistemic-estimate-calibrated-bpe-tokens (vector-ref vec j)))))
                                  (when (fx<= (fx+ used lb) max-bpe) (vector-set! keep j #t) (set! used (fx+ used lb))))))
                            (cons i (filter (lambda (x) (not (fx= x i))) (let rng ((k lo) (a '())) (if (fx> k hi) (reverse a) (rng (fx+ k 1) (cons k a))))))))))
            ord)
          (let ((chosen '()))
            (do ((i 0 (fx+ i 1))) ((fx>= i n)) (when (vector-ref keep i) (set! chosen (cons (vector-ref vec i) chosen))))
            (when (and (null? chosen) (pair? ord) (fx> n 0))
              (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe (vector-ref vec (car (car ord))) (max 24 (fx- max-bpe used)))))
                (set! chosen (list cl))))
            (let ((assembled (string-append hdr (if (fx> (string-length app-txt) 0) (string-append "\n+DIFF: " app-txt) "")
                                            (if (pair? chosen) (string-append "\n" (string-join (reverse chosen) "\n")) ""))))
              (let-values (((clipped _rb _fb) (epistemic-truncate-to-calibrated-bpe assembled max-bpe))) clipped))))))))

(def (ics-unified-org-fold-query
       (st : ics-unified-org-fold-store) (question : :string)
       ctx-budget: (budget : :integer := 2800) top-docs: (top-d : :fixnum := 4) top-secs: (top-s : :fixnum := 6)
       l0-cap-bpe: (l0-cap : :fixnum := 620) stratum2-cap-bpe: (s2-cap : :fixnum := 1350)
       swa-tail-cap-bpe: (swa-cap : :t := #f) dred-ctx-opt: (dred-ctx : :t := #f)
       ontology-spec-opt: (ont-opt : :t := #f) scrub-secrets: (secrets : :list := '()))
  (let* ((eff-bud (max 1400 (min (:- budget :fixnum) 8000)))
         (ont-txt (render-ascent-ontology-spec-babel-block
                    (if (ascent-ontology-spec? ont-opt) ont-opt (make-base-ascent-ontology-spec))
                    block-name: "active_ascent_dusa_ontology" compact?: #t))
         (ont-bpe (fx+ 42 (epistemic-estimate-calibrated-bpe-tokens ont-txt)))
         (eff-l0  (max 160 (min l0-cap (max 180 (fx- eff-bud (fx+ s2-cap ont-bpe 200))))))
         (eff-s2  (max s2-cap (fx- eff-bud (fx+ eff-l0 ont-bpe 240))))
         (dht  (ics-unified-org-fold-store-doc-by-id st))
         (sht  (ics-unified-org-fold-store-section-by-key st))
         (dfht (ics-unified-org-fold-store-df-table st)))
    (let-values (((ranked-docs ranked-secs idf-ht phrases ancs lin-rec)
                  (org-fold-route-with-lineage st question top-docs: top-d top-secs: top-s expand-1hop?: #t)))
      (let-values (((l0-secs _l0-cov l0-used) (%build-l0-corpus-directory st eff-l0)))
        (let* ((ret-dids (map car ranked-docs))
               (chron-docs
                (c4-stable-sort
                  (filter ics-org-fold-document? (map (lambda (did) (hash-ref dht did #f)) ret-dids))
                  (lambda (a b)
                    (let ((ta (ics-org-fold-document-timestamp a)) (tb (ics-org-fold-document-timestamp b)))
                      (if (= ta tb) (string<? (ics-org-fold-document-doc-id a) (ics-org-fold-document-doc-id b)) (< ta tb))))))
               (cw-reqs (filter (lambda (a)
                                  (not (let has-ph? ((i 0))
                                         (and (fx< i (string-length a))
                                              (let ((c (string-ref a i)))
                                                (or (char=? c #\{) (char=? c #\}) (char=? c #\_)
                                                    (has-ph? (fx+ i 1))))))))
                                ancs))
               (cw-obs  (filter (lambda (a) (fx> (hash-ref dfht a 0) 0)) cw-reqs))
               (cw-rec  (epistemic-verify-closed-world-premise
                          '("unified_org_fold") cw-reqs
                          (if (fx> (hash-length dfht) 0) '("unified_org_fold") '())
                          cw-obs))
               (cw-secs (if (and (eq? (closed-world-premise-receipt-verdict cw-rec) 'premise-refuted)
                                 (pair? (closed-world-premise-receipt-missing-witnesses cw-rec)))
                          (list (make-ics-star-causal-section-input
                                  "closed_world_premise_audit" "CLOSED-WORLD PREMISE VERIFICATION"
                                  (string-trim (format-org-table
                                    (make-org-table-spec
                                      headers: '("proof_kind" "scope" "verdict" "absent_premises")
                                      rows: (list (list "WHY_NOT_NONMEMBERSHIP" "unified_org_fold" "REFUTED_FALSE_PREMISE"
                                                        (string-join (closed-world-premise-receipt-missing-witnesses cw-rec) ", ")))
                                      results-for: "closed_ast_whynot")))
                                  900 '())) '()))
               (swa-mode? (and (fixnum? swa-cap) (fx> swa-cap 0)))
               (scored-ds
                (filter (lambda (t) (and (car t) (cadr t)))
                        (map (lambda (pr)
                               (let* ((sec (hash-ref sht (car pr) #f))
                                      (doc (and sec (hash-ref dht (ics-org-fold-section-doc-id sec) #f))))
                                 (list doc sec (max 1 (cdr pr)))))
                             ranked-secs)))
               (chron-secs (map (lambda (t) (cons (car t) (cadr t))) scored-ds))
               (d-s1   (if (and (pair? dred-ctx) (string? (car dred-ctx))) (string-trim (car dred-ctx)) ""))
               (d-s2   (cond ((and (pair? dred-ctx) (string? (cdr dred-ctx))) (string-trim (cdr dred-ctx)))
                             ((string? dred-ctx) (string-trim dred-ctx))
                             (else "")))
               (d-s2-b (if (fx> (string-length d-s2) 0) (min 150 (epistemic-estimate-calibrated-bpe-tokens d-s2)) 0))
               (cw-b   (if (pair? cw-secs) 48 0))
               (got-rec  (ics-consolidate-counterfactual-gotchas st question ranked-secs idf-ht max-witnesses: 2))
               (got-txt  (ics-render-counterfactual-gotcha-section
                           (ics-gotcha-consolidation-receipt-admitted-contrasts got-rec)
                           max-bpe: (if swa-mode? 140 165)))
               (got-b    (if (fx> (string-length got-txt) 0) (fx+ 42 (epistemic-estimate-calibrated-bpe-tokens got-txt)) 0))
               (got-secs (if (fx> (string-length got-txt) 0)
                           (list (make-ics-star-causal-section-input
                                   "counterfactual_gotcha_rules" "COUNTERFACTUAL GOTCHA & FAILURE-TO-SUCCESS CONTRASTS" got-txt 35 '())) '()))
               (var-bud (if swa-mode?
                          (let* ((samp (map (lambda (t) (string-join (ics-org-fold-section-lines (cadr t)) "\n")) scored-ds))
                                 (cal-s2 (swa.epistemic-swa-calibrate-bpe-budget swa-cap samp)))
                            (let-values (((s2c _l1 _l2 _uc) (swa.epistemic-compute-swa-dual-turn-budgets cal-s2)))
                              (max 460 (fx- (min cal-s2 s2c) (fx+ (fxquotient d-s2-b 2) (fxquotient got-b 2))))))
                          (max 560 (fx- eff-bud (fx+ l0-used ont-bpe got-b cw-b d-s2-b 290)))))
               (l1-bud  (if swa-mode? (min 190 (fxquotient (fx* var-bud 25) 100)) (min 340 (fxquotient (fx* var-bud 27) 100))))
               (l2-bud  (max (if swa-mode? 380 480) (fx- var-bud l1-bud)))
               (n-docs  (max 1 (length chron-docs)))
               (rk-map  (let ((h (make-hash-table)))
                          (let lp ((ds ret-dids) (i 0))
                            (unless (null? ds) (hash-put! h (car ds) i) (lp (cdr ds) (fx+ i 1))))
                          h))
               (l1-secs
                (let ((blocks '()) (base-l1 (max (if swa-mode? 36 52) (fxquotient l1-bud n-docs))))
                  (for-each (lambda (d)
                              (let* ((rk (hash-ref rk-map (ics-org-fold-document-doc-id d) n-docs))
                                     (dl1 (if (fx< rk 2) (fxquotient (fx* base-l1 5) 4) (max 32 (fxquotient (fx* base-l1 3) 4)))))
                                (let-values (((ot _rb _fb) (epistemic-truncate-to-calibrated-bpe (%render-doc-l1-outline d) dl1)))
                                  (set! blocks (cons ot blocks))))) chron-docs)
                  (if (pair? blocks)
                    (list (make-ics-star-causal-section-input
                            "l1_matched_outlines" "L1 STRUCTURAL OUTLINES (CHRONOLOGICAL, GQL UNFOLDABLE)"
                            (string-join (reverse blocks) "\n---\n") 50 '())) '())))
               (rendered-sk-ht
                (let ((h (make-hash-table)))
                  (for-each (lambda (t) (hash-put! h (org-fold-sec-key (ics-org-fold-document-doc-id (car t))
                                                                       (ics-org-fold-section-sec-idx (cadr t))) #t)) scored-ds) h))
               (lin-hdr (if (lin.ics-reasoning-lineage-receipt? lin-rec)
                          (lin.render-lineage-evidence-header lin-rec rendered-sk-ht: rendered-sk-ht) ""))
               (lin-bpe (if (fx> (string-length lin-hdr) 0) (min 64 (epistemic-estimate-calibrated-bpe-tokens lin-hdr)) 0))
               (l2-eff  (max (if swa-mode? 360 440) (fx- l2-bud (fx+ lin-bpe (fx* 8 (max 1 (length scored-ds)))))))
               (l2-secs
                (let* ((n-sd   (max 1 (length scored-ds)))
                       (fl-tgt (max 28 (min 64 (fxquotient l2-eff (fx* 3 n-sd)))))
                       (max-sc (let lp ((xs scored-ds) (m 1)) (if (null? xs) m (lp (cdr xs) (max m (caddr (car xs)))))))
                       (sq-wts (let lp ((xs scored-ds) (rk 0) (acc '()))
                                 (if (null? xs) (reverse acc)
                                   (let* ((s  (max 1 (fxquotient (fx* 1000 (caddr (car xs))) max-sc)))
                                          (sq (max 1 (fxquotient (fx* s s) 100)))
                                          (wt (if (fx= rk 0) (fxquotient (fx* sq 3) 2) sq)))
                                     (lp (cdr xs) (fx+ rk 1) (cons wt acc)))))))
                  (let-values (((allocs _wf-fl _wf-tot) (math.waterfill-allocate-budget l2-eff sq-wts floor-target: fl-tgt)))
                    (let* ((rendered
                            (map (lambda (t share)
                                   (let* ((doc (car t)) (sec (cadr t)) (did (ics-org-fold-document-doc-id doc))
                                          (idx (ics-org-fold-section-sec-idx sec)) (sk (org-fold-sec-key did idx))
                                          (nxt (hash-ref sht (org-fold-sec-key did (fx+ idx 1)) #f))
                                          (ban (lin.format-l2-dred-status-banner sk lin-rec rendered-sk-ht: rendered-sk-ht)))
                                     (list doc sec (%select-l2-section-body doc sec idf-ht phrases (max 64 share) dred-banner: ban next-sec: nxt))))
                                 scored-ds allocs))
                           (chron-rendered
                            (c4-stable-sort rendered
                              (lambda (a b)
                                (let ((ta (ics-org-fold-document-timestamp (car a))) (tb (ics-org-fold-document-timestamp (car b))))
                                  (if (= ta tb) (fx< (ics-org-fold-section-sec-idx (cadr a)) (ics-org-fold-section-sec-idx (cadr b))) (< ta tb)))))))
                      (if (pair? chron-rendered)
                        (let ((l2-body (if (fx> (string-length lin-hdr) 0)
                                         (string-append lin-hdr "\n---\n" (string-join (map caddr chron-rendered) "\n---\n"))
                                         (string-join (map caddr chron-rendered) "\n---\n"))))
                          (list (make-ics-star-causal-section-input
                                  "l2_matched_evidence" "L2 LOSSLESS EVIDENCE LEAVES (CHRONOLOGICAL + CAUSAL LINEAGE)" l2-body 200 '()))) '())))))
               (ont-sec   (list (make-ics-star-causal-section-input
                                  "stratum1_ascent_dusa_ontology" "ASCENT & DUSA FINITE-CHOICE ONTOLOGY" ont-txt 12 '())))
               (s1-secs   (append l0-secs ont-sec
                                  (if (fx> (string-length d-s1) 0)
                                    (list (make-ics-star-causal-section-input
                                            "stratum1_three_plane_ledger" "THREE-PLANE EPISTEMIC STATE LEDGER" d-s1 15 '())) '())))
               (dred-secs (if (fx> (string-length d-s2) 0)
                            (list (make-ics-star-causal-section-input
                                    "dred_epistemic_overlay" "SYMBOLIC PROOF-AST CERTIFICATES (AUTHORITATIVE CURRENT STATE)" d-s2 20 '())) '()))
               (anc-body  (string-append
                            "UNIFIED_ORG_FOLD: entries=" (number->string (length (ics-unified-org-fold-store-documents st)))
                            " sections=" (number->string (ics-unified-org-fold-store-total-sections st))
                            "\nLossless 3-Level Org-Fold Memory (L0 Directory -> L1 Outlines -> L2 Exact Leaves). "
                            "Stratum-0/1 is query-invariant for EMUU-KV prefix reuse; to unfold any id/doc_id emit a #+BEGIN_SRC gql block: "
                            "MATCH (n:Entity {id: '<id>'}) RETURN n;"))
               (raw-org   (ics-project-star-causal-org-context
                            "anchor_unified_org_fold_memory" "KONTINUUM UNIFIED LOSSLESS ORG-FOLD ANCHOR"
                            anc-body (append l1-secs dred-secs cw-secs got-secs l2-secs)
                            canonical-prefix-levels: (if (pair? s1-secs) (list (cons 1 s1-secs)) '())
                            tenant-domain: "kontinuum-unified-org-fold" verify-track: "measure-conserving-splice"))
               (scrubbed  (if (pair? secrets) (ics-symbolic-dred-redact-secrets raw-org secrets) raw-org)))
          (let-values (((trunc raw-t fin-t) (epistemic-truncate-to-calibrated-bpe scrubbed eff-bud)))
            (values trunc ret-dids
                    (list (cons 'context-tokens raw-t) (cons 'truncated-tokens fin-t) (cons 'l0-prefix-tokens l0-used)
                          (cons 'matched-docs (length chron-docs)) (cons 'matched-sections (length chron-secs)) (cons 'oopp-comp-1-count 0)
                          (cons 'lineage-dag-valid? (and (lin.ics-reasoning-lineage-receipt? lin-rec) (lin.ics-reasoning-lineage-receipt-lineage-dag-valid? lin-rec)))
                          (cons 'evidence-seal (if (lin.ics-reasoning-lineage-receipt? lin-rec) (lin.ics-reasoning-lineage-receipt-evidence-seal lin-rec) ""))
                          (cons 'unified-org-fold? #t)))))))))

(def (ics-unified-org-fold-store->unfold-records
       (st : ics-unified-org-fold-store) tenant: (default-tenant : :string := "tenant_primary") extra-records: (extras : :list := '()))
  (let ((rows '()) (edges '()) (dht (ics-unified-org-fold-store-doc-by-id st)) (sht (ics-unified-org-fold-store-section-by-key st)))
    (for-each
      (lambda (did)
        (let ((doc (hash-ref dht did #f)))
          (when (ics-org-fold-document? doc)
            (let ((ten (if (fx> (string-length (ics-org-fold-document-tenant doc)) 0) (ics-org-fold-document-tenant doc) default-tenant)))
              (set! rows (cons (list "L1_OUTLINE" did (%render-doc-l1-outline doc) (ics-org-fold-document-domain doc) ten did) rows))
              (for-each
                (lambda (sec)
                  (let* ((idx (ics-org-fold-section-sec-idx sec)) (sk (org-fold-sec-key did idx))
                         (nxt1 (hash-ref sht (org-fold-sec-key did (fx+ idx 1)) #f))
                         (nxt2 (hash-ref sht (org-fold-sec-key did (fx+ idx 2)) #f))
                         (papp (append (if (ics-org-fold-section? nxt1) (ics-org-fold-section-appeared nxt1) '())
                                       (if (ics-org-fold-section? nxt2) (ics-org-fold-section-appeared nxt2) '())))
                         (val (string-append "heading=" (ics-org-fold-section-heading sec)
                                (if (fx> (string-length (ics-org-fold-section-anchor sec)) 0) (string-append " anchor=" (ics-org-fold-section-anchor sec)) "")
                                (if (fx> (string-length (ics-org-fold-section-note sec)) 0) (string-append " note=" (ics-org-fold-section-note sec)) "")
                                (if (pair? (ics-org-fold-section-appeared sec)) (string-append "\nAPPEARED:\n" (string-join (ics-org-fold-section-appeared sec) "\n")) "")
                                (if (pair? papp) (string-append "\nNEXT_STEP_APPEARED:\n" (string-join papp "\n")) "")
                                (if (pair? (ics-org-fold-section-lines sec)) (string-append "\nFULL_L2_CONTENT:\n" (string-join (ics-org-fold-section-lines sec) "\n")) ""))))
                    (set! rows (cons (list "L2_SECTION" sk val (ics-org-fold-document-domain doc) ten did) rows))
                    (set! edges (cons (cons sk did) edges))
                    (when (fx> idx 0) (set! edges (cons (cons sk (org-fold-sec-key did (fx- idx 1))) edges)))))
                (ics-org-fold-document-sections doc))))))
      (c4-stable-sort (hash-keys dht) string<?))
    (values (append (reverse rows) extras) '() (reverse edges))))
