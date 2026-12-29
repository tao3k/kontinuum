;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-fold-kv-unfold-projector
;;;
;;; Boundary L4/L5: Prefix-Conserving Stratum-0/1/2 `EMUU-KV` Context Projector,
;;; Indivisible Atomic AST Block Packer (`Theorem 164d` — zero first-newline quote
;;; clipping!), SWA Dual-Turn Tail Envelope (`Theorem 163a-b`), and Lossless ISO GQL
;;; Unfold Record Exporter.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-extract-multilingual-atoms
                 epistemic-estimate-calibrated-bpe-tokens
                 epistemic-truncate-to-calibrated-bpe)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-closed-world-premise-verifier
                 epistemic-verify-closed-world-premise
                 closed-world-premise-receipt-verdict
                 closed-world-premise-receipt-missing-witnesses)
        "./org-fold-atomic-store.ss"
        "./org-fold-lineage-router.ss"
        "./star-causal-org-kv-projector.ss"
        "./epistemic-dred-org-renderer.ss"
        (prefix-in "./memory-math-kernel.ss" math.)
        (prefix-in "./swa-envelope-policy.ss" swa.)
        (prefix-in "./epistemic-causal-lineage-frontier.ss" lin.))

(export
  OrgFoldKvUnfoldProjector.
  ics-unified-org-fold-query
  ics-unified-org-fold-store->unfold-records)

(declare (block) (standard-bindings) (extended-bindings))

(.def OrgFoldKvUnfoldProjector.
  feature-name:                    'org-fold-kv-unfold-projector
  emuu-kv-prefix-conserving?:      #t
  atomic-verbatim-block-conserved?: #t
  swa-dual-turn-calibrated?:       #t
  zero-nl-phrase-hardcoding?:      #t
  zero-regex?:                     #t)

(def (%build-l0-corpus-directory (st : ics-unified-org-fold-store) (max-bpe : :fixnum))
  (let* ((cht (ics-unified-org-fold-store-l0-atlas-cache st))
         (cached (and (hash-table? cht) (hash-ref cht max-bpe #f))))
    (if (pair? cached)
      (values (car cached) (cadr cached) (caddr cached))
      (let* ((docs (c4-stable-sort (ics-unified-org-fold-store-documents st)
                     (lambda (a b)
                       (let ((ta (ics-org-fold-document-timestamp a)) (tb (ics-org-fold-document-timestamp b)))
                         (if (= ta tb) (string<? (ics-org-fold-document-doc-id a) (ics-org-fold-document-doc-id b)) (< ta tb))))))
             (lines '()) (used 0) (cov (make-hash-table)) (n-docs (max 1 (length docs)))
             (topic-k (if (fx<= n-docs 32) 5 0))
             (saht (ics-unified-org-fold-store-sec-atoms-ht st))
             (ddht (ics-unified-org-fold-store-doc-df-table st)))
        (for-each
          (lambda (d)
            (when (fx< used max-bpe)
              (let* ((did (ics-org-fold-document-doc-id d)) (dstr (ics-org-fold-document-date-str d))
                     (nsecs (length (ics-org-fold-document-sections d)))
                     (t-atms (if (fx> topic-k 0)
                               (swa.compute-doc-shannon-topic-atoms
                                 (map (lambda (s) (org-fold-sec-key did (ics-org-fold-section-sec-idx s)))
                                      (ics-org-fold-document-sections d))
                                 saht ddht n-docs max-atoms: topic-k) '()))
                     (ln (if (fx> topic-k 0)
                           (string-append "- [" did " | " (org-fold-clip-str dstr 10) " | s=" (number->string nsecs) "] "
                             (if (pair? t-atms) (string-append "topics: " (string-join t-atms ", "))
                                 (org-fold-clip-str (ics-org-fold-document-title d) 48)))
                           (let* ((tags (ics-org-fold-document-tags d))
                                  (tstr (if (pair? tags) (string-append " :" (string-join tags ":") ":") "")))
                             (string-append "- [" did " | " (ics-org-fold-document-domain d) " | " dstr
                                            " | s=" (number->string nsecs) "]" tstr " "
                                            (org-fold-clip-str (ics-org-fold-document-title d) 80)))))
                     (lbpe (max 4 (epistemic-estimate-calibrated-bpe-tokens ln))))
                (when (fx<= (fx+ used lbpe) max-bpe)
                  (set! lines (cons ln lines)) (set! used (fx+ used lbpe)) (hash-put! cov did #t)))))
          docs)
        (let ((secs (if (pair? lines)
                      (list (make-ics-star-causal-section-input
                              "l0_folded_corpus_directory" "FOLDED L0 CORPUS DIRECTORY (GQL UNFOLDABLE)"
                              (string-join (reverse lines) "\n") 10 '())) '())))
          (when (hash-table? cht) (hash-put! cht max-bpe (list secs cov used)))
          (values secs cov used))))))

(def (%render-doc-l1-outline (doc : ics-org-fold-document)) => :string
  (let ((did (ics-org-fold-document-doc-id doc)) (tags (ics-org-fold-document-tags doc)) (out '()))
    (set! out
      (cons (string-append "GQL_HANDLE: id='" did "' doc_id='" did "' traj_id='" did "' ("
                           (ics-org-fold-document-date-str doc)
                           (if (pair? tags) (string-append ", " (string-join tags ",")) "")
                           ") " (org-fold-clip-str (ics-org-fold-document-title doc) 84))
            out))
    (for-each
      (lambda (sec)
        (let* ((idx (ics-org-fold-section-sec-idx sec)) (hd (ics-org-fold-section-heading sec))
               (napp (length (ics-org-fold-section-appeared sec))) (ndis (length (ics-org-fold-section-disappeared sec))))
          (set! out
            (cons (string-append "  s" (number->string idx) ": "
                                 (if (fx> (string-length hd) 0) (org-fold-clip-str hd 52) "entry")
                                 (if (or (fx> napp 0) (fx> ndis 0))
                                   (string-append " (+" (number->string napp) "/-" (number->string ndis) ")") ""))
                  out))))
      (ics-org-fold-document-sections doc))
    (string-join (reverse out) "\n")))

;;; Theorem 164d + Theorem 151c: Packs indivisible atomic quote/fence AST blocks
;;; (`org-fold-group-atomic-blocks`) so multi-line stack traces / verbatim logs
;;; NEVER suffer first-newline clipping!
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
                   (let* ((na  (ics-org-fold-section-anchor nxt-sec))
                          (nap (ics-org-fold-section-appeared nxt-sec))
                          (nhd (ics-org-fold-section-heading nxt-sec))
                          (use-na? (and (fx> (string-length na) 0) (not (string=? na dstr)))))
                     (if (or use-na? (pair? nap))
                       (string-append "\nNEXT_STATE: " (org-fold-clip-str nhd 32)
                                      (if use-na? (string-append " | " (org-fold-clip-str na 44)) "")
                                      (if (pair? nap) (string-append " | +" (org-fold-clip-str (car nap) 48)) ""))
                       ""))
                   ""))
         (hdr   (string-append
                  "[id='" did "#" (number->string idx) "' | " dstr " | " (org-fold-clip-str hd 44)
                  (if show-anc? (string-append " | " (org-fold-clip-str anc 44)) "")
                  (if (fx> (string-length out-l) 0) (string-append " | " out-l) "") "]"
                  dred-ban nxt-ln
                  (if (fx> (string-length nt) 0) (string-append "\nNOTE: " (org-fold-clip-str nt 88)) "")))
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
                (epistemic-extract-multilingual-atoms blk min-len: 3)))
            (vector-set! sc i s)))
        (let* ((ord  (c4-stable-sort
                       (let lp ((i 0) (acc '()))
                         (if (fx>= i n) acc (lp (fx+ i 1) (cons (cons i (vector-ref sc i)) acc))))
                       (lambda (a b) (fx> (cdr a) (cdr b)))))
               (used (epistemic-estimate-calibrated-bpe-tokens hdr))
               (app-txt (if (pair? app)
                          (let-values (((at _rb ab)
                                        (epistemic-truncate-to-calibrated-bpe
                                          (string-join (map (lambda (x) (string-append "+ " x)) app) "\n")
                                          (max 32 (fxquotient max-bpe 4)))))
                            (set! used (fx+ used ab)) at)
                          "")))
          (for-each
            (lambda (pr)
              (when (fx< used max-bpe)
                (let* ((i  (car pr))
                       (lo (max 0 (fx- i 1)))
                       (hi (min (fx- n 1) (fx+ i 1))))
                  ;; Always try the anchor atomic block `i` FIRST so oversized neighbors
                  ;; never consume budget before the matched verbatim block itself!
                  (for-each
                    (lambda (j)
                      (when (and (not (vector-ref keep j)) (fx< used max-bpe))
                        (let ((lb (max 2 (epistemic-estimate-calibrated-bpe-tokens (vector-ref vec j)))))
                          (when (fx<= (fx+ used lb) max-bpe)
                            (vector-set! keep j #t)
                            (set! used (fx+ used lb))))))
                    (cons i (filter (lambda (x) (not (fx= x i)))
                                    (let rng ((k lo) (a '()))
                                      (if (fx> k hi) (reverse a) (rng (fx+ k 1) (cons k a))))))))))
            ord)
          (let ((chosen '()))
            (do ((i 0 (fx+ i 1))) ((fx>= i n))
              (when (vector-ref keep i) (set! chosen (cons (vector-ref vec i) chosen))))
            (when (and (null? chosen) (pair? ord) (fx> n 0))
              (let* ((best-blk (vector-ref vec (car (car ord))))
                     (rem-cap  (max 24 (fx- max-bpe used))))
                (let-values (((cl _rb _fb) (epistemic-truncate-to-calibrated-bpe best-blk rem-cap)))
                  (set! chosen (list cl)))))
            (let ((assembled
                   (string-append
                     hdr
                     (if (fx> (string-length app-txt) 0) (string-append "\n+DIFF:\n" app-txt) "")
                     (if (pair? chosen) (string-append "\n" (string-join (reverse chosen) "\n")) ""))))
              (let-values (((clipped _rb _fb) (epistemic-truncate-to-calibrated-bpe assembled max-bpe)))
                clipped))))))))

(def (ics-unified-org-fold-query
       (st : ics-unified-org-fold-store) (question : :string)
       ctx-budget:       (budget : :integer := 2800)
       top-docs:         (top-d : :fixnum := 4)
       top-secs:         (top-s : :fixnum := 6)
       l0-cap-bpe:       (l0-cap : :fixnum := 620)
       stratum2-cap-bpe: (s2-cap : :fixnum := 1350)
       swa-tail-cap-bpe: (swa-cap : :t := #f)
       dred-ctx-opt:     (dred-ctx : :t := #f)
       scrub-secrets:    (secrets : :list := '()))
  (let* ((eff-bud (max 1400 (min (:- budget :fixnum) 8000)))
         (eff-l0  (min l0-cap (max 280 (fx- eff-bud (fx+ s2-cap 200)))))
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
                                  (and (fx>= (string-length a) 4)
                                       (not (let has-ph? ((i 0))
                                              (and (fx< i (string-length a))
                                                   (let ((c (string-ref a i)))
                                                     (or (char=? c #\{) (char=? c #\}) (char=? c #\_)
                                                         (has-ph? (fx+ i 1)))))))))
                                ancs))
               (cw-obs  (filter (lambda (a) (fx> (hash-ref dfht a 0) 0)) cw-reqs))
               (cw-rec  (epistemic-verify-closed-world-premise
                          '("unified_org_fold") cw-reqs
                          (if (fx> (hash-length dfht) 0) '("unified_org_fold") '())
                          cw-obs))
               (cw-secs (if (and (eq? (closed-world-premise-receipt-verdict cw-rec) 'premise-refuted)
                                 (pair? (closed-world-premise-receipt-missing-witnesses cw-rec)))
                          (list (make-ics-star-causal-section-input
                                  "closed_world_premise_audit"
                                  "CLOSED-WORLD PREMISE VERIFICATION"
                                  (string-append "VERDICT: premise-refuted\nABSENT_QUERY_ATOMS_IN_ENTIRE_CORPUS: "
                                                 (string-join (closed-world-premise-receipt-missing-witnesses cw-rec) ", "))
                                  900 '()))
                          '()))
               (swa-mode? (and (fixnum? swa-cap) (fx> swa-cap 0)))
               (scored-ds
                (filter (lambda (t) (and (car t) (cadr t)))
                        (map (lambda (pr)
                               (let* ((sec (hash-ref sht (car pr) #f))
                                      (doc (and sec (hash-ref dht (ics-org-fold-section-doc-id sec) #f))))
                                 (list doc sec (max 1 (cdr pr)))))
                             ranked-secs)))
               (chron-secs (map (lambda (t) (cons (car t) (cadr t))) scored-ds))
               (var-bud (if swa-mode?
                          (let* ((samp (map (lambda (t) (string-join (ics-org-fold-section-lines (cadr t)) "\n")) scored-ds))
                                 (cal-s2 (swa.epistemic-swa-calibrate-bpe-budget swa-cap samp)))
                            (let-values (((s2c _l1 _l2 _uc) (swa.epistemic-compute-swa-dual-turn-budgets cal-s2)))
                              (min cal-s2 s2c)))
                          (max 760 (fx- (min s2-cap (max 840 (fx- eff-bud (fx+ l0-used 120)))) 64))))
               (l1-bud  (if swa-mode? (min 130 (fxquotient (fx* var-bud 18) 100)) (min 220 (fxquotient (fx* var-bud 20) 100))))
               (l2-bud  (max (if swa-mode? 420 560) (fx- var-bud l1-bud)))
               (n-docs  (max 1 (length chron-docs)))
               (per-l1  (max (if swa-mode? 32 48) (fxquotient l1-bud n-docs)))
               (l1-secs
                (let ((blocks '()))
                  (for-each (lambda (d)
                              (let-values (((ot _rb _fb) (epistemic-truncate-to-calibrated-bpe (%render-doc-l1-outline d) per-l1)))
                                (set! blocks (cons ot blocks))))
                            chron-docs)
                  (if (pair? blocks)
                    (list (make-ics-star-causal-section-input
                            "l1_matched_outlines" "L1 STRUCTURAL OUTLINES (CHRONOLOGICAL, GQL UNFOLDABLE)"
                            (string-join (reverse blocks) "\n---\n") 50 '()))
                    '())))
               (rendered-sk-ht
                (let ((h (make-hash-table)))
                  (for-each (lambda (t) (hash-put! h (org-fold-sec-key (ics-org-fold-document-doc-id (car t))
                                                                       (ics-org-fold-section-sec-idx (cadr t))) #t))
                            scored-ds)
                  h))
               (lin-hdr (if (lin.ics-reasoning-lineage-receipt? lin-rec)
                          (lin.render-lineage-evidence-header lin-rec rendered-sk-ht: rendered-sk-ht) ""))
               (lin-bpe (if (fx> (string-length lin-hdr) 0) (min 64 (epistemic-estimate-calibrated-bpe-tokens lin-hdr)) 0))
               (l2-eff  (max (if swa-mode? 380 460) (fx- l2-bud lin-bpe)))
               (l2-secs
                (let* ((n-sd   (max 1 (length scored-ds)))
                       ;; Prevent `N * floor >= l2-eff` uniform-crumb collapse: keep floor <= l2-eff / (3*N)
                       ;; so high-confidence Rank-1/2 evidence retains >= 35-45% quadratic waterfill share!
                       (fl-tgt (max 28 (min 72 (fxquotient l2-eff (fx* 3 n-sd)))))
                       (sq-wts (let lp ((xs scored-ds) (rk 0) (acc '()))
                                 (if (null? xs)
                                   (reverse acc)
                                   (let* ((s  (min 1000 (max 1 (caddr (car xs)))))
                                          (sq (max 1 (fxquotient (fx* s s) 100)))
                                          ;; Rank-0 direct anchor boost prevents 7 filler tails from clipping verbatim blocks
                                          (wt (if (fx= rk 0) (fx* sq 3) sq)))
                                     (lp (cdr xs) (fx+ rk 1) (cons wt acc)))))))
                  (let-values (((allocs _wf-fl _wf-tot)
                                (math.waterfill-allocate-budget l2-eff sq-wts floor-target: fl-tgt)))
                    (let* ((rendered
                            (map (lambda (t share)
                                   (let* ((doc (car t)) (sec (cadr t))
                                          (did (ics-org-fold-document-doc-id doc))
                                          (idx (ics-org-fold-section-sec-idx sec))
                                          (sk  (org-fold-sec-key did idx))
                                          (nxt (hash-ref sht (org-fold-sec-key did (fx+ idx 1)) #f))
                                          (ban (lin.format-l2-dred-status-banner sk lin-rec rendered-sk-ht: rendered-sk-ht)))
                                     (list doc sec (%select-l2-section-body doc sec idf-ht phrases (max 64 share)
                                                                            dred-banner: ban next-sec: nxt))))
                                 scored-ds allocs))
                           (chron-rendered
                            (c4-stable-sort rendered
                              (lambda (a b)
                                (let ((ta (ics-org-fold-document-timestamp (car a)))
                                      (tb (ics-org-fold-document-timestamp (car b))))
                                  (if (= ta tb)
                                    (fx< (ics-org-fold-section-sec-idx (cadr a)) (ics-org-fold-section-sec-idx (cadr b)))
                                    (< ta tb)))))))
                      (if (pair? chron-rendered)
                        (let ((l2-body (if (fx> (string-length lin-hdr) 0)
                                         (string-append lin-hdr "\n---\n" (string-join (map caddr chron-rendered) "\n---\n"))
                                         (string-join (map caddr chron-rendered) "\n---\n"))))
                          (list (make-ics-star-causal-section-input
                                  "l2_matched_evidence" "L2 LOSSLESS EVIDENCE LEAVES (CHRONOLOGICAL + CAUSAL LINEAGE)" l2-body 200 '())))
                        '())))))
               (dred-secs (if (and (string? dred-ctx) (fx> (string-length (string-trim dred-ctx)) 0))
                            (list (make-ics-star-causal-section-input
                                    "dred_epistemic_overlay" "ASCENT 4-STRATUM DReD MATERIALIZED EPISTEMIC OVERLAY" dred-ctx 20 '())) '()))
               (anc-body  (string-append
                            "UNIFIED_ORG_FOLD: entries=" (number->string (length (ics-unified-org-fold-store-documents st)))
                            " sections=" (number->string (ics-unified-org-fold-store-total-sections st))
                            "\nLossless 3-Level Org-Fold Memory (L0 Directory -> L1 Outlines -> L2 Exact Leaves). "
                            "Stratum-0/1 is query-invariant for EMUU-KV prefix reuse; to unfold any id/doc_id emit a #+BEGIN_SRC gql block: "
                            "MATCH (n:Entity {id: '<id>'}) RETURN n;"))
               (raw-org   (ics-project-star-causal-org-context
                            "anchor_unified_org_fold_memory" "KONTINUUM UNIFIED LOSSLESS ORG-FOLD ANCHOR"
                            anc-body (append dred-secs l1-secs l2-secs cw-secs)
                            canonical-prefix-levels: (if (pair? l0-secs) (list (cons 1 l0-secs)) '())
                            tenant-domain: "kontinuum-unified-org-fold" verify-track: "measure-conserving-splice"))
               (scrubbed  (if (pair? secrets) (ics-blind-dred-redact-text raw-org secrets) raw-org)))
          (let-values (((trunc raw-t fin-t) (epistemic-truncate-to-calibrated-bpe scrubbed eff-bud)))
            (values trunc ret-dids
                    (list (cons 'context-tokens raw-t) (cons 'truncated-tokens fin-t) (cons 'l0-prefix-tokens l0-used)
                          (cons 'matched-docs (length chron-docs)) (cons 'matched-sections (length chron-secs))
                          (cons 'oopp-comp-1-count 0)
                          (cons 'lineage-dag-valid? (and (lin.ics-reasoning-lineage-receipt? lin-rec)
                                                         (lin.ics-reasoning-lineage-receipt-lineage-dag-valid? lin-rec)))
                          (cons 'evidence-seal (if (lin.ics-reasoning-lineage-receipt? lin-rec)
                                                 (lin.ics-reasoning-lineage-receipt-evidence-seal lin-rec) ""))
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
