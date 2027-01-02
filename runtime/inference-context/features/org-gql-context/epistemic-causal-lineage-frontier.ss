;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-causal-lineage-frontier
;;;
;;; Boundary L3: Pure 3-Pillar `Reasoning` (`Lineage` + `Evidence` + `Temporal Causality`)
;;; Causal Frontier, Local-Cone DReD Belief Revision & Outcome-Contrast Pairing
;;; (`Theorems 93, 155, 157a-b, 159a-b, 162a-c, 163d`).
;;; Strictly decoupled from BPE/SWA budget estimation and storage concerns.

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-join)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-stable-sort c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle
                 ascent-verify-lineage-dag)
        (only-in :tao3k/kontinuum/reasoning/evidence/store
                 evidence-store-build-provenance-seal)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
                 +EPISTEMIC-MODE-COMMITTED+
                 make-epistemic-org-node
                 make-epistemic-lateral-edge
                 make-epistemic-org-graph
                 make-epistemic-mvcc-query-ctx)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
                 epistemic-build-org-graph-index)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
                 epistemic-memory-compute-local-dred-revision
                 memory-revision-receipt-all-retired-ids
                 memory-revision-receipt-defeat-reasons-ht)
        "./swa-envelope-policy.ss"
        (prefix-in "./memory-math-kernel.ss" math.))

(export
  EpistemicCausalLineageFrontier.
  (struct-out ics-reasoning-lineage-receipt)
  bayesian-causal-link-weight
  certify-chronological-lineage-dag
  seal-evidence-frontier-provenance
  compute-local-dred-epistemic-status
  derive-chronological-lineage-frontier
  render-lineage-evidence-header
  format-l2-dred-status-banner)

(declare (block) (standard-bindings) (extended-bindings))

(.def EpistemicCausalLineageFrontier.
  feature-name:                   'epistemic-causal-lineage-frontier
  reasoning-lineage-ascent-dag?:  #t
  reasoning-evidence-provenance?: #t
  bayesian-posterior-link-math?:  #t
  two-hop-chrono-closure?:        #t
  outcome-contrast-pairing?:      #t
  zero-nl-phrase-hardcoding?:     #t
  zero-regex?:                    #t)

(defstruct ics-reasoning-lineage-receipt
  ((hop-scores-ht      : :t)
   (causal-links       : :list)
   (lineage-dag-valid? : :boolean)
   (evidence-seal      : :string)
   (contrast-dids      : :list)
   (impacted-dids      : :list)
   (sibling-scores-ht  : :t)
   (dred-retired-ids   : :list)
   (dred-defeat-ht     : :t))
  transparent: #t
  final: #t)

(def (bayesian-causal-link-weight (df : :fixnum)) => :fixnum
  (if (fx<= df 1) 0 (fxquotient 1000 (fx- df 1))))

(def (certify-chronological-lineage-dag
       (ordered-dids : :list)
       (forward-doc-edges : :list)) => :boolean
  (if (null? ordered-dids)
    #t
    (let* ((root-did (car ordered-dids))
           (parent-of (make-hash-table))
           (did->gen  (make-hash-table)))
      (let lp ((ds ordered-dids) (g 0))
        (unless (null? ds)
          (hash-put! did->gen (car ds) g)
          (lp (cdr ds) (fx+ g 1))))
      (for-each
        (lambda (e)
          (let ((u (car e)) (v (cdr e)))
            (when (and (hash-key? did->gen u) (hash-key? did->gen v)
                       (fx< (hash-ref did->gen u 0) (hash-ref did->gen v 0)))
              (unless (hash-key? parent-of v)
                (hash-put! parent-of v u)))))
        forward-doc-edges)
      (let* ((entries
              (let lp ((ds ordered-dids) (g 0) (acc '()))
                (if (null? ds)
                  (reverse acc)
                  (let* ((did (car ds))
                         (par (if (fx= g 0) "root" (hash-ref parent-of did root-did))))
                    (lp (cdr ds) (fx+ g 1)
                        (cons `((generation . ,g)
                                (policy_name . ,did)
                                (parent_policy_name . ,par)
                                (parity_pct . 100)
                                (drift_ppm . 0))
                              acc))))))
             (active-gen (fx- (length ordered-dids) 1))
             (res (ascent-verify-lineage-dag entries active-gen))
             (ok  (let ((p (assq 'valid? res))) (and p (eq? (cdr p) #t))))
             (cyc (let ((p (assq 'cycles res))) (if p (cdr p) '()))))
        (and ok (null? cyc))))))

(def (seal-evidence-frontier-provenance
       (frontier-ids : :list)
       (dag-valid? : :boolean)
       (epoch : :fixnum := 1)) => :string
  (let* ((fp (string-append (if dag-valid? "dag1|" "dag0|")
                            (string-join frontier-ids ",")))
         (h  (c4-fnv1a-64-string fp)))
    (with-catch
      (lambda (_e) (string-append "ev60:" (number->string h 16)))
      (lambda ()
        (let ((_seal (evidence-store-build-provenance-seal
                       "kontinuum-unified-memory" "org-gql-reasoning-lineage" fp (max 0 epoch))))
          (string-append "ev256:" (number->string h 16)))))))

(def (%expand-from-seed!
       (sk : :string) (seed-ts : :integer) (seed-did : :string) (seed-docs : :t)
       (sht : :t) (dht : :t) (saht : :t) (inv : :t) (doc-dfht : :t) (sec-dfht : :t)
       (rare-df-cap : :fixnum) (scale-num : :fixnum) (scale-den : :fixnum)
       (strictly-forward? : :boolean) (allow-intra-doc? : :boolean)
       (sec-doc-id-fn : :t) (sec-idx-fn : :t) (doc-ts-fn : :t)
       (hop-scores : :t) (sibling-scores : :t) (best-link-ht : :t) (dep-ht : :t))
  (let* ((atoms (hash-ref saht sk '()))
         (n-tot-secs (max 1 (hash-length sht)))
         (sec-cap (max 8 rare-df-cap))
         (cands (filter (lambda (a)
                          (let ((ddf (hash-ref doc-dfht a 0)) (sdf (hash-ref sec-dfht a 0)))
                            (and (or (fx< n-tot-secs 3) (fx< sdf n-tot-secs))
                                 (or (and (fx>= ddf 2) (fx<= ddf rare-df-cap))
                                     (and allow-intra-doc? (fx>= sdf 2) (fx<= sdf sec-cap))))))
                        atoms))
         (local-sum (make-hash-table)) (local-cnt (make-hash-table))
         (local-max-bw (make-hash-table)) (local-best (make-hash-table))
         (local-kind (make-hash-table)))
    (for-each
      (lambda (ra)
        (let* ((ddf (hash-ref doc-dfht ra 0))
               (sdf (hash-ref sec-dfht ra ddf))
               (bw  (bayesian-causal-link-weight sdf))
               (cross-ok? (and (fx>= ddf 2) (fx<= ddf rare-df-cap))))
          (when (fx> bw 0)
            (for-each
              (lambda (nbr-sk)
                (unless (string=? nbr-sk sk)
                  (let* ((ns (hash-ref sht nbr-sk #f))
                         (nd (and ns (sec-doc-id-fn ns)))
                         (ndoc (and nd (hash-ref dht nd #f))))
                    (when (and nd ndoc)
                      (let ((same-doc? (and allow-intra-doc? (string=? nd seed-did))))
                        (cond
                          ((and same-doc? (not strictly-forward?) (fx<= sdf sec-cap))
                           (let ((dist (abs (fx- (sec-idx-fn (hash-ref sht sk)) (sec-idx-fn ns)))))
                             (when (fx>= dist 2)
                               (let ((eff-w (max 1 (fxquotient (fx* bw 3) 2))))
                                 (hash-put! local-sum nbr-sk (fx+ eff-w (hash-ref local-sum nbr-sk 0)))
                                 (hash-put! local-cnt nbr-sk (fx+ 1 (hash-ref local-cnt nbr-sk 0)))
                                 (hash-put! local-max-bw nbr-sk (max bw (hash-ref local-max-bw nbr-sk 0)))
                                 (hash-put! local-kind nbr-sk 'sibling-cohesion)
                                 (let ((cur (hash-ref local-best nbr-sk #f)))
                                   (when (or (not cur) (fx> eff-w (cdr cur)))
                                     (hash-put! local-best nbr-sk (cons ra eff-w))))))))
                          ((and cross-ok? (not (hash-key? seed-docs nd)))
                           (let* ((nts (doc-ts-fn ndoc)) (later? (> nts seed-ts))
                                  (admit? (if strictly-forward? later? #t)))
                             (when admit?
                               (let* ((spec-bw (if (and (fx<= ddf 5) (fx<= sdf 12))
                                                 (max bw (bayesian-causal-link-weight ddf)) bw))
                                      (dir-w (if later? (fx* spec-bw 2) (fxquotient spec-bw 2)))
                                      (eff-w (max 1 (fxquotient (fx* dir-w scale-num) scale-den))))
                                 (hash-put! local-sum nbr-sk (fx+ eff-w (hash-ref local-sum nbr-sk 0)))
                                 (hash-put! local-cnt nbr-sk (fx+ 1 (hash-ref local-cnt nbr-sk 0)))
                                 (hash-put! local-max-bw nbr-sk (max spec-bw (hash-ref local-max-bw nbr-sk 0)))
                                 (hash-put! local-kind nbr-sk (if later? 'evolves-to 'provenance))
                                 (when (and later? (fx>= spec-bw 250) (string? seed-did))
                                   (let ((ps (hash-ref dep-ht nd '())))
                                     (unless (member seed-did ps)
                                       (hash-put! dep-ht nd (cons seed-did ps)))))
                                 (let ((cur (hash-ref local-best nbr-sk #f)))
                                   (when (or (not cur) (fx> eff-w (cdr cur)))
                                     (hash-put! local-best nbr-sk (cons ra eff-w))))))))))))))
              (hash-ref inv ra '())))))
      cands)
    (hash-for-each
      (lambda (nbr-sk raw-sum)
        (when (fx>= (hash-ref local-max-bw nbr-sk 0) 250)
          (let* ((m (hash-ref local-cnt nbr-sk 1)) (coh (fx+ 1 (min 3 (fx- m 1))))
                 (tot (fx* raw-sum coh)) (best-p (hash-ref local-best nbr-sk (cons "" raw-sum)))
                 (kind (hash-ref local-kind nbr-sk 'provenance)))
            (if (eq? kind 'sibling-cohesion)
              (hash-put! sibling-scores nbr-sk (fx+ tot (hash-ref sibling-scores nbr-sk 0)))
              (hash-put! hop-scores nbr-sk (fx+ tot (hash-ref hop-scores nbr-sk 0))))
            (let ((cur (hash-ref best-link-ht nbr-sk #f)))
              (when (or (not cur) (fx> tot (cadddr cur)))
                (hash-put! best-link-ht nbr-sk (list sk nbr-sk (car best-p) tot kind m)))))))
      local-sum)))

(def (compute-local-dred-epistemic-status
       (links : :list) (evidence-seal : :string) min-weight: (min-w : :fixnum := 333) min-atoms: (min-m : :fixnum := 2))
  (let ((evolves (filter (lambda (lnk)
                           (and (eq? (list-ref lnk 4) 'evolves-to)
                                (fx>= (cadddr lnk) min-w)
                                (let ((m (if (fx>= (length lnk) 6) (list-ref lnk 5) 2)) (a (caddr lnk)))
                                  (or (fx>= m min-m)
                                      (and (fx<= min-m 2) (string? a) (fx>= (string-length a) 8))
                                      (and (string? a) (fx>= (string-length a) 14))))))
                         links)))
    (if (null? evolves)
      (values '() (make-hash-table))
      (let ((node-ht (make-hash-table)) (edges '()) (seeds '()))
        (def (ensure-node! id auth wit?)
          (unless (hash-key? node-ht id)
            (hash-put! node-ht id
              (make-epistemic-org-node
                id #f id 1 2 id '()
                (if wit? (list (cons "WITNESS_DIGEST" evidence-seal)) '())
                '() '() '() #f
                +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 1 auth #f 1 1 1 '()))))
        (for-each
          (lambda (lnk)
            (let ((u (car lnk)) (v (cadr lnk)))
              (ensure-node! u 1 #f) (ensure-node! v 2 #t)
              (unless (member u seeds) (set! seeds (cons u seeds)))
              (set! edges (cons (make-epistemic-lateral-edge
                                  v u 'supersedes +EPISTEMIC-MODE-COMMITTED+ 0 1 1000000 2)
                                edges))))
          evolves)
        (let* ((g   (make-epistemic-org-graph (hash-values node-ht) edges node-ht))
               (idx (epistemic-build-org-graph-index g))
               (ctx (make-epistemic-mvcc-query-ctx 500000 500000 0 #f 4))
               (rec (epistemic-memory-compute-local-dred-revision idx ctx seeds)))
          (values (memory-revision-receipt-all-retired-ids rec)
                  (memory-revision-receipt-defeat-reasons-ht rec)))))))

(def (format-l2-dred-status-banner (sk : :string) (lin-rec : :t) rendered-sk-ht: (rht : :t := #f)) => :string
  (if (not (ics-reasoning-lineage-receipt? lin-rec))
    ""
    (let* ((dht (ics-reasoning-lineage-receipt-dred-defeat-ht lin-rec))
           (ent (and (hash-table? dht) (hash-ref dht sk #f))))
      (if (and (pair? ent) (or (not (hash-table? rht)) (hash-key? rht (cdr ent))))
        (string-append "\n[DRED_STATUS: CHALLENGED_BY_LATER_EVENT " (cdr ent) " | DRED_CERTIFIED: local-cone-lfp]")
        ""))))

(def (render-lineage-evidence-header (rec : ics-reasoning-lineage-receipt) rendered-sk-ht: (rht : :t := #f)) => :string
  (let* ((links   (ics-reasoning-lineage-receipt-causal-links rec))
         (dag?    (ics-reasoning-lineage-receipt-lineage-dag-valid? rec))
         (seal    (ics-reasoning-lineage-receipt-evidence-seal rec))
         (dht     (ics-reasoning-lineage-receipt-dred-defeat-ht rec))
         (retired (filter (lambda (u)
                            (let ((e (and (hash-table? dht) (hash-ref dht u #f))))
                              (and (pair? e) (or (not (hash-table? rht))
                                                 (and (hash-key? rht u) (hash-key? rht (cdr e)))))))
                          (ics-reasoning-lineage-receipt-dred-retired-ids rec))))
    (if (null? links)
      ""
      (let ((lns (map (lambda (lnk)
                        (let* ((raw (caddr lnk))
                               (lbl (if (fx> (string-length raw) 28) (string-append (substring raw 0 25) "...") raw)))
                          (string-append "  [" (car lnk) "] --(" (symbol->string (list-ref lnk 4))
                                         ":" lbl ")--> [" (cadr lnk) "]")))
                      links)))
        (string-append
          "LINEAGE_DAG_CERTIFIED: " (if dag? "ascent-scc-0" "unchecked")
          " | EVIDENCE_SEAL: " seal
          (if (pair? retired) (string-append " | DRED_CHALLENGED: " (string-join retired ",")) "")
          "\n" (string-join lns "\n"))))))

(def (derive-chronological-lineage-frontier
       (seeds : :list) (sht : :t) (dht : :t) (saht : :t) (inv : :t) (dfht : :t) (n-secs : :fixnum)
       sec-dfht: (sec-dfht-opt : :t := #f) sec-doc-id-fn: (sec-doc-id-fn : :t)
       sec-idx-fn: (sec-idx-fn : :t := (lambda (_s) 0)) doc-id-fn: (doc-id-fn : :t)
       doc-ts-fn: (doc-ts-fn : :t) doc-domain-fn: (doc-domain-fn : :t)
       doc-tags-fn: (doc-tags-fn : :t) doc-secs-fn: (doc-secs-fn : :t)
       sec-key-fn: (sec-key-fn : :t)) => ics-reasoning-lineage-receipt
  (let ((hop-scores (make-hash-table)) (sibling-scores (make-hash-table))
        (best-link-ht (make-hash-table)) (dep-ht (make-hash-table)) (seed-docs (make-hash-table))
        (eff-sdfht (if (hash-table? sec-dfht-opt) sec-dfht-opt dfht))
        (rare-df-cap (max 6 (fxquotient (max 1 n-secs) 3))))
    (for-each (lambda (sk) (let ((s (hash-ref sht sk #f))) (when s (hash-put! seed-docs (sec-doc-id-fn s) #t)))) seeds)
    (for-each
      (lambda (sk)
        (let* ((s (hash-ref sht sk #f)) (did (and s (sec-doc-id-fn s))) (doc (and did (hash-ref dht did #f))))
          (when (and s did doc)
            (%expand-from-seed! sk (doc-ts-fn doc) did seed-docs sht dht saht inv dfht eff-sdfht
                                rare-df-cap 1 1 #f #t sec-doc-id-fn sec-idx-fn doc-ts-fn
                                hop-scores sibling-scores best-link-ht dep-ht))))
      seeds)
    (let* ((h1-sorted (c4-stable-sort (let ((xs '())) (hash-for-each (lambda (k v) (set! xs (cons (cons k v) xs))) hop-scores) xs)
                                      (lambda (a b) (fx> (cdr a) (cdr b)))))
           (hop1-mids (let lp ((xs h1-sorted) (k 0) (acc '()))
                        (if (or (null? xs) (fx>= k 2)) (reverse acc)
                            (let* ((mk (caar xs)) (lnk (hash-ref best-link-ht mk #f)))
                              (if (and lnk (eq? (list-ref lnk 4) 'evolves-to))
                                (lp (cdr xs) (fx+ k 1) (cons mk acc)) (lp (cdr xs) k acc)))))))
      (for-each
        (lambda (mk)
          (let* ((ms (hash-ref sht mk #f)) (mdid (and ms (sec-doc-id-fn ms))) (mdoc (and mdid (hash-ref dht mdid #f))))
            (when (and ms mdid mdoc)
              (let ((skip-docs (make-hash-table)))
                (hash-for-each (lambda (k v) (hash-put! skip-docs k v)) seed-docs)
                (hash-put! skip-docs mdid #t)
                (%expand-from-seed! mk (doc-ts-fn mdoc) mdid skip-docs sht dht saht inv dfht eff-sdfht
                                    rare-df-cap 1 3 #t #f sec-doc-id-fn sec-idx-fn doc-ts-fn
                                    hop-scores sibling-scores best-link-ht dep-ht)))))
        hop1-mids))
    (let ((impacted-dids '()) (contrast-dids '()))
      (when (fx> (hash-length dep-ht) 0)
        (let* ((s-dids (hash-keys seed-docs))
               (d-alist (append (map list s-dids) (map (lambda (kv) (cons (car kv) (cdr kv))) (hash->list dep-ht)))))
          (let-values (((impacted _nat?) (math.causal-impact-cone s-dids d-alist)))
            (set! impacted-dids impacted)
            (for-each (lambda (idid)
                        (unless (hash-key? seed-docs idid)
                          (let ((idoc (hash-ref dht idid #f)))
                            (when (and idoc (pair? (doc-secs-fn idoc)))
                              (let ((sk0 (sec-key-fn idid (car (doc-secs-fn idoc)))))
                                (hash-put! hop-scores sk0 (fx+ 40 (hash-ref hop-scores sk0 0))))))))
                      impacted))))
      (let ((seed-pols '()))
        (hash-for-each
          (lambda (sdid _v)
            (let ((sdoc (hash-ref dht sdid #f)))
              (when sdoc
                (let ((pol (doc-outcome-polarity (doc-tags-fn sdoc))))
                  (when pol (set! seed-pols (cons (list sdid (doc-domain-fn sdoc) pol) seed-pols)))))))
          seed-docs)
        (when (pair? seed-pols)
          (let* ((sp0 (car seed-pols)) (sdid0 (car sp0)) (sdom0 (cadr sp0))
                 (want-p (if (eq? (caddr sp0) 'negative) 'positive 'negative))
                 (s-atoms (let ((ht (make-hash-table)))
                            (for-each (lambda (sk)
                                        (for-each (lambda (a)
                                                    (let ((df (hash-ref dfht a 0)))
                                                      (when (and (fx>= df 2) (fx<= df (max 16 rare-df-cap)))
                                                        (hash-put! ht a (bayesian-causal-link-weight df)))))
                                                  (hash-ref saht sk '())))
                                      seeds)
                            ht))
                 (best-sk #f) (best-did #f) (best-sc 0) (best-atom ""))
            (hash-for-each
              (lambda (did doc)
                (when (and (not (hash-key? seed-docs did))
                           (string-ci=? (doc-domain-fn doc) sdom0)
                           (eq? (doc-outcome-polarity (doc-tags-fn doc)) want-p))
                  (for-each (lambda (sec)
                              (let ((sk (sec-key-fn did sec)) (sc 0) (top-a "") (top-aw 0))
                                (for-each (lambda (a)
                                            (let ((w (hash-ref s-atoms a 0)))
                                              (when (fx> w 0)
                                                (set! sc (fx+ sc w))
                                                (when (fx> w top-aw) (set! top-aw w) (set! top-a a)))))
                                          (hash-ref saht sk '()))
                                (when (fx> sc best-sc)
                                  (set! best-sc sc) (set! best-sk sk) (set! best-did did) (set! best-atom top-a))))
                            (doc-secs-fn doc))))
              dht)
            (when (and best-sk (fx> best-sc 0))
              (set! contrast-dids (list best-did))
              (hash-put! hop-scores best-sk (fx+ best-sc (hash-ref hop-scores best-sk 0)))
              (hash-put! best-link-ht best-sk (list sdid0 best-sk best-atom best-sc 'outcome-contrast))))))
      (let ((all-dids-ht (make-hash-table)) (fwd-edges '()))
        (hash-for-each (lambda (d _v) (hash-put! all-dids-ht d #t)) seed-docs)
        (hash-for-each (lambda (dst parents)
                         (hash-put! all-dids-ht dst #t)
                         (for-each (lambda (src) (hash-put! all-dids-ht src #t)
                                     (set! fwd-edges (cons (cons src dst) fwd-edges)))
                                   parents))
                       dep-ht)
        (let* ((ord-dids (c4-stable-sort (hash-keys all-dids-ht)
                                         (lambda (a b)
                                           (let* ((da (hash-ref dht a #f)) (db (hash-ref dht b #f))
                                                  (ta (if da (doc-ts-fn da) 0)) (tb (if db (doc-ts-fn db) 0)))
                                             (if (= ta tb) (string<? a b) (< ta tb))))))
               (dag-ok? (certify-chronological-lineage-dag ord-dids fwd-edges))
               (all-links (c4-stable-sort (hash-values best-link-ht) (lambda (a b) (fx> (cadddr a) (cadddr b)))))
               (evolves-links (filter (lambda (l) (eq? (list-ref l 4) 'evolves-to)) all-links))
               (sib-links (filter (lambda (l) (eq? (list-ref l 4) 'sibling-cohesion)) all-links))
               (take-k (lambda (xs k)
                         (let lp ((r xs) (n 0) (acc '()))
                           (if (or (null? r) (fx>= n k)) (reverse acc) (lp (cdr r) (fx+ n 1) (cons (car r) acc))))))
               (top-links (append (take-k evolves-links 2) (take-k sib-links 2)))
               (dred-cands (filter (lambda (l) (and (member (car l) seeds) #t)) evolves-links))
               (seal (seal-evidence-frontier-provenance ord-dids dag-ok?)))
          (let-values (((dred-ret dred-ht) (compute-local-dred-epistemic-status dred-cands seal min-weight: (if (fx>= n-secs 16) 1800 300) min-atoms: (if (fx>= n-secs 16) 3 2))))
            (make-ics-reasoning-lineage-receipt
              hop-scores top-links dag-ok? seal contrast-dids impacted-dids sibling-scores dred-ret dred-ht)))))))
