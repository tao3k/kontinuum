#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme S-Expression Contract x LLM Redundancy Consolidation &
;;; Formal Conservation Engine (`dev/docs-settlement-plan.ss`).
;;;
;;; Two-phase neuro-symbolic S-expression contract loop (< 520L, zero mutexes):
;;;   Phase A (Parallel Symbolic AST Extraction -> S-Expression Work Orders):
;;;     Scans Org ASTs across Gambit SMP cores (`-:pN`), evaluates all 9
;;;     `:org-contract` S-expression contracts + `property-schema-registry.json`,
;;;     classifies live vs. dead code/proof links, and clusters redundant docs
;;;     into `(consolidation-work-order ...)` S-expressions with explicit
;;;     `(must-preserve ...)` and `(must-excise ...)` sets.
;;;   Phase B (LLM Synthesis -> Fail-Closed Conservation Verification):
;;;     `verify-consolidation-conservation!` mechanically verifies that an
;;;     LLM-consolidated target `.org` document passes 100% of target contracts,
;;;     preserves 100% of `(must-preserve (sysml-reqs ...))` and
;;;     `(must-preserve (live-proof-links ...))`, and carries over ZERO dead links.

(import (only-in :clan/poo/object .o .ref)
        (only-in :std/list/list any filter)
        (only-in :std/misc/ports read-file-string)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/doc-ast
                 org-doc-field-basic)
        :tao3k/kontinuum/dev/docs-contract-helpers
        :tao3k/kontinuum/dev/verify-docs-contracts)

(export extract-org-settlement-facts
        classify-consolidation-cluster
        plan-docs-consolidation
        evaluate-consolidation-conservation
        verify-consolidation-conservation!
        main)

(def (%collect-org-files-in-dirs dirs)
  (let ((seen (make-hash-table)) (out '()))
    (def (walk p)
      (when (file-exists? p)
        (case (file-info-type (file-info p #f))
          ((directory)
           (unless (string=? (path-strip-directory p) "contracts")
             (for-each (lambda (n) (walk (path-expand n p)))
                       (list-sort string<? (directory-files p)))))
          ((regular)
           (when (and (equal? (path-extension p) ".org") (not (hash-get seen p)))
             (hash-put! seen p #t)
             (set! out (cons p out))))
          (else (void)))))
    (for-each walk dirs)
    (reverse out)))

(def (%proof-repo-path? (repo-rel : :string)) => :boolean
  (or (docs-str-prefix? "dev/proofs/" repo-rel)
      (docs-str-suffix? ".lean" repo-rel)
      (docs-str-suffix? ".qnt" repo-rel)))

(def (%code-or-test-repo-path? (repo-rel : :string)) => :boolean
  (and (not (docs-str-prefix? "docs/" repo-rel))
       (not (%proof-repo-path? repo-rel))))

;; ---------------------------------------------------------------------------
;; Phase A.1: Per-Document Symbolic AST & Cross-Asset Fact Extraction
;; ---------------------------------------------------------------------------

(def (extract-org-settlement-facts
      (doc-path : :string)
      (source-text : :string)
      contract-defs: (contract-defs #f)
      schema-registry: (schema-registry #f)
      allowed-cli-flags: (allowed-cli-flags #f)
      sysml-pkgs: (sysml-pkgs #f)
      sysml-reqs: (sysml-reqs #f)
      repo-root: (repo-root ".")
      contracts-dir: (contracts-dir "docs/contracts")
      max-settled-lines: (max-settled-lines 600)
      file-cache: (file-cache #f))
  (let* ((fcache (or file-cache (make-hash-table)))
         (ev (evaluate-single-org-document
               doc-path source-text
               contract-defs: contract-defs
               schema-registry: schema-registry
               allowed-cli-flags: allowed-cli-flags
               repo-root: repo-root
               contracts-dir: contracts-dir
               strict-settlement?: #f
               max-settled-lines: max-settled-lines
               file-cache: fcache))
         (ctx (.ref ev 'ctx))
         (rprops (.ref ev 'root-props))
         (prop-ref (lambda (k)
                     (let ((p (assoc (string-upcase k) rprops)))
                       (if p (string-copy (cdr p)) ""))))
         (cruft  (detect-process-cruft-signals source-text max-settled-lines))
         (nlines (docs-count-lines source-text))
         (doc-pkgs '()) (doc-reqs '()) (invalid-sysml '())
         (live-proofs '()) (live-code '()) (dead-links '()))
    (for-each
      (lambda (rec)
        (when (equal? (.ref rec 'kind) "node-property")
          (let ((k (string-upcase (docs-str-trim (or (org-doc-field-basic rec "key") ""))))
                (v (docs-str-trim (or (org-doc-field-basic rec "value") ""))))
            (cond
              ((and (string=? k "SYSML_PACKAGE") (not (string=? v "")))
               (if (or (not sysml-pkgs) (hash-get sysml-pkgs v))
                 (set! doc-pkgs (cons v doc-pkgs))
                 (set! invalid-sysml (cons (string-append "sysml.unresolved-package:" v) invalid-sysml))))
              ((and (string=? k "SYSML_REQ") (not (string=? v "")))
               (if (or (not sysml-reqs) (hash-get sysml-reqs v))
                 (set! doc-reqs (cons v doc-reqs))
                 (set! invalid-sysml (cons (string-append "sysml.unresolved-req:" v) invalid-sysml))))))))
      (.ref ctx 'records))
    (let ((base-dir (path-directory (path-expand doc-path repo-root))))
      (for-each
        (lambda (raw)
          (let* ((sep (docs-str-contains raw "::"))
                 (rel (if sep (substring raw 0 sep) raw))
                 (anchor (if sep (substring raw (fx+ sep 2) (string-length raw)) #f)))
            (if (docs-str-prefix? "/" rel)
              (set! dead-links (cons raw dead-links))
              (let ((tgt (let ((p1 (path-expand rel base-dir)))
                           (if (file-exists? p1) p1 (path-expand rel repo-root)))))
                (if (not (file-exists? tgt))
                  (set! dead-links (cons raw dead-links))
                  (let* ((repo-rel (docs-repo-relative-path tgt repo-root))
                         (anchor-ok?
                          (if (and anchor (not (string=? anchor "")))
                            (let ((content (or (hash-get fcache tgt)
                                               (let ((s (read-file-string tgt)))
                                                 (hash-put! fcache tgt s)
                                                 s))))
                              (anchor-present-in-target-text? content anchor))
                            #t)))
                    (if (not anchor-ok?)
                      (set! dead-links (cons raw dead-links))
                      (let ((canonical (if (and anchor (not (string=? anchor "")))
                                         (string-append repo-rel "::" anchor)
                                         repo-rel)))
                        (cond
                          ((%proof-repo-path? repo-rel)
                           (set! live-proofs (cons repo-rel live-proofs)))
                          ((%code-or-test-repo-path? repo-rel)
                           (set! live-code (cons canonical live-code))))))))))))
        (docs-extract-file-links-in-text source-text)))
    `(doc-settlement-facts
       (path ,(docs-repo-relative-path doc-path repo-root))
       (id ,(prop-ref "ID"))
       (artifact-kind ,(prop-ref "ARTIFACT_KIND"))
       (property-schema ,(prop-ref "PROPERTY_SCHEMA"))
       (sdd-status ,(prop-ref "SDD_STATUS"))
       (line-count ,nlines)
       (sysml-packages ,(docs-dedup-sorted-strings doc-pkgs))
       (sysml-reqs ,(docs-dedup-sorted-strings doc-reqs))
       (live-proof-links ,(docs-dedup-sorted-strings live-proofs))
       (live-code-anchors ,(docs-dedup-sorted-strings live-code))
       (dead-file-links ,(docs-dedup-sorted-strings dead-links))
       (process-cruft ,cruft)
       (contract-failures ,(docs-dedup-sorted-strings (append (.ref ev 'failures) invalid-sysml))))))

(def (%fact-get facts key)
  (let ((cell (assq key (cdr facts))))
    (and cell (cadr cell))))

;; ---------------------------------------------------------------------------
;; Phase A.2: Johnny.Decimal Audience Stratification (10-19 / 20-29 / 40-49 / ADRs)
;; ---------------------------------------------------------------------------

(def (classify-consolidation-cluster facts)
  (let* ((p (%fact-get facts 'path))
         (base (path-strip-extension (path-strip-directory p)))
         (low (string-downcase base))
         (akind (or (%fact-get facts 'artifact-kind) ""))
         (cruft (or (%fact-get facts 'process-cruft) '()))
         (dead  (or (%fact-get facts 'dead-file-links) '()))
         (fails (or (%fact-get facts 'contract-failures) '())))
    (cond
      ((or (docs-str-prefix? "docs/templates/" p)
           (string=? p "docs/README.org")
           (docs-str-prefix? "docs/00-09-rfcs/" p))
       (values (string-append "keep:" p)
               (if (and (null? fails) (null? cruft) (null? dead)) 'settled-ok 'repair-in-place)
               (string-copy p)
               (if (docs-str-prefix? "docs/00-09-rfcs/" p) "kontinuum.rfc.v1" "kontinuum.document-root.v1")
               (cond ((docs-str-prefix? "docs/00-09-rfcs/" p) "kontinuum.sdd.rfc.v1")
                     ((docs-str-prefix? "docs/templates/" p) "kontinuum.sdd.template.v1")
                     (else "kontinuum.sdd.index.v1"))))

      ((or (docs-str-contains low "serve-boot-config")
           (docs-str-contains low "workstation")
           (docs-str-contains low "cli-serve")
           (docs-str-contains low "multi-node-deploy")
           (string=? akind "user-guide"))
       (values "user-guide:11.01-apple-silicon-workstation-bundle"
               'promote-to-user-guide
               "docs/10-19-users/11.01-apple-silicon-workstation-bundle.org"
               "kontinuum.user-guide.v1"
               "kontinuum.sdd.user-guide.v1"))

      ((or (docs-str-contains low "poo-tile-operator")
           (docs-str-contains low "fused-tile-op-blueprint")
           (docs-str-contains low "declarative-tile-crucible")
           (docs-str-contains low "poo-mop-coding-style")
           (string=? akind "contrib-guide"))
       (let ((sub (cond
                    ((docs-str-contains low "poo-mop-coding-style")
                     (list "contrib:22.01-poo-composite-operators-and-strata"
                           "docs/20-29-contributing/22.01-poo-composite-operators-and-strata.org"))
                    ((docs-str-contains low "declarative-tile-crucible")
                     (list "contrib:23.01-tile-ir-primitives-and-wave-schedule"
                           "docs/20-29-contributing/23.01-tile-ir-primitives-and-wave-schedule.org"))
                    (else
                     (list "contrib:22.01-poo-composite-operators-and-strata"
                           "docs/20-29-contributing/22.01-poo-composite-operators-and-strata.org")))))
         (values (car sub) 'promote-to-contrib-guide (cadr sub)
                 "kontinuum.contrib-guide.v1" "kontinuum.sdd.contrib-guide.v1")))

      ((docs-str-prefix? "docs/designs/" p)
       (let ((family
              (cond
                ((or (docs-str-contains low "vpt") (docs-str-contains low "metal-window")
                     (docs-str-contains low "expert-vm") (docs-str-contains low "expert-bundle")
                     (docs-str-contains low "residency-mesh"))
                 "41.02-emmu-gpu-vpt-and-expert-residency-mesh")
                ((or (docs-str-contains low "megawave") (docs-str-contains low "superwave")
                     (docs-str-contains low "wave-packer") (docs-str-contains low "ephemeral-wave")
                     (docs-str-contains low "tdp-paced"))
                 "41.04-emmu-wave-scheduler-and-hetero-pipeline")
                ((or (docs-str-contains low "gdn") (docs-str-contains low "oopp")
                     (docs-str-contains low "super32") (docs-str-contains low "epistemic-attn")
                     (docs-str-contains low "exfold") (docs-str-contains low "convergence")
                     (docs-str-contains low "graded-k") (docs-str-contains low "active-shared")
                     (docs-str-contains low "stratified-compression"))
                 "41.05-emmu-super32-attention-gdn-and-compaction")
                ((docs-str-prefix? "epistemic-mmu" low) "41.01-emmu-core-ontology-cartridge-and-packstore")
                ((docs-str-prefix? "idwr" low) "42.01-idwr-inline-decision-wave-router")
                ((docs-str-prefix? "delc" low) "42.02-delc-epistemic-graph-backbone")
                ((or (docs-str-prefix? "m7-" low) (docs-str-prefix? "h21-" low)
                     (docs-str-contains low "spsc") (docs-str-contains low "triple-overlap"))
                 "42.03-single-host-silicon-concurrency")
                ((or (docs-str-contains low "shannon") (docs-str-contains low "bpat")
                     (docs-str-contains low "weaver-marlin"))
                 "42.04-shannon-entropy-and-open-tuning")
                ((or (docs-str-contains low "qwen") (docs-str-contains low "gemma")
                     (docs-str-contains low "model"))
                 "42.05-model-family-execution-profiles")
                (else
                 (string-append "43.00-"
                                (let ((dash (docs-str-index-char low #\- 0)))
                                  (if dash
                                    (let ((d2 (docs-str-index-char low #\- (fx+ dash 1))))
                                      (if d2 (substring low 0 d2) (substring low 0 dash)))
                                    low)))))))
         (values (string-append "settled-spec:" family)
                 'merge-to-settled-spec
                 (string-append "docs/40-49-specs/" family ".org")
                 "kontinuum.settled-spec.v1"
                 "kontinuum.sdd.settled-spec.v1")))

      ((docs-str-prefix? "docs/architecture/" p)
       (if (and (null? fails) (null? cruft) (null? dead))
         (values (string-append "arch-ok:" p) 'settled-ok (string-copy p)
                 "kontinuum.arch-spec.v1" "kontinuum.sdd.architecture.v1")
         (values (string-append "arch-settle:" p) 'repair-in-place (string-copy p)
                 "kontinuum.arch-spec.v1" "kontinuum.sdd.architecture.v1")))

      ((docs-str-prefix? "docs/adrs/" p)
       (cond
         ((or (docs-str-contains low "wave-") (docs-str-contains low "phase-")
              (docs-str-contains low "cleanup") (docs-str-contains low "burndown")
              (pair? cruft))
          (values "adr-process-cruft-retirement" 'retire-or-distill-process-adr
                  "docs/adrs/" "kontinuum.adr-strict.v1" "kontinuum.sdd.adr.v1"))
         ((and (null? fails) (null? dead))
          (values (string-append "adr-ok:" p) 'settled-ok (string-copy p)
                  "kontinuum.adr.v1" "kontinuum.sdd.adr.v1"))
         (else
          (values "adr-metadata-schema-backfill" 'repair-in-place
                  "docs/adrs/" "kontinuum.adr.v1" "kontinuum.sdd.adr.v1"))))

      (else
       (values (string-append "misc:" p) 'repair-in-place (string-copy p)
               "kontinuum.document-root.v1" "kontinuum.sdd.architecture.v1")))))

;; ---------------------------------------------------------------------------
;; Phase A.3: Disjoint-Slice SMP Parallel Consolidation Planner (Zero Mutexes!)
;; ---------------------------------------------------------------------------

(def (%slice-vector-items vec lo hi)
  (let lp ((i (fx- hi 1)) (acc '()))
    (if (fx< i lo) acc (lp (fx- i 1) (cons (vector-ref vec i) acc)))))

(def (%parallel-extract-facts files defs reg fls sysml-pkgs sysml-reqs repo-root contracts-dir max-lines)
  (let* ((vec (list->vector files))
         (n   (vector-length vec))
         (workers (max 1 (min n (##current-vm-processor-count))))
         (chunk (quotient (fx+ n (fx- workers 1)) workers)))
    (if (fx<= workers 1)
      (let ((fcache (make-hash-table)))
        (map (lambda (fp)
               (extract-org-settlement-facts
                 fp (read-file-string fp)
                 contract-defs: defs schema-registry: reg allowed-cli-flags: fls
                 sysml-pkgs: sysml-pkgs sysml-reqs: sysml-reqs
                 repo-root: repo-root contracts-dir: contracts-dir
                 max-settled-lines: max-lines file-cache: fcache))
             files))
      (let ((threads
             (let mk ((w 0) (acc '()))
               (if (fx>= w workers)
                 (reverse acc)
                 (let ((lo (fx* w chunk))
                       (hi (min n (fx* (fx+ w 1) chunk))))
                   (if (fx>= lo hi)
                     (reverse acc)
                     (let ((sub (%slice-vector-items vec lo hi)))
                       (mk (fx+ w 1)
                           (cons (thread-start!
                                   (make-thread
                                     (lambda ()
                                       (let ((local-cache (make-hash-table)))
                                         (map (lambda (fp)
                                                (extract-org-settlement-facts
                                                  fp (read-file-string fp)
                                                  contract-defs: defs schema-registry: reg
                                                  allowed-cli-flags: fls
                                                  sysml-pkgs: sysml-pkgs sysml-reqs: sysml-reqs
                                                  repo-root: repo-root contracts-dir: contracts-dir
                                                  max-settled-lines: max-lines
                                                  file-cache: local-cache))
                                              sub)))))
                                 acc)))))))))
        (apply append (map thread-join! threads))))))

(def (plan-docs-consolidation
      (dirs '("docs"))
      repo-root: (repo-root ".")
      contracts-dir: (contracts-dir "docs/contracts")
      max-settled-lines: (max-settled-lines 600))
  (let* ((defs (load-kontinuum-contract-definitions contracts-dir))
         (reg  (load-property-schema-registry contracts-dir))
         (fls  (load-allowed-cli-flags repo-root))
         (files (%collect-org-files-in-dirs dirs)))
    (let-values (((sysml-pkgs sysml-reqs _nsys) (index-sysml-symbols repo-root)))
      (let ((ordered-facts
             (%parallel-extract-facts files defs reg fls sysml-pkgs sysml-reqs
                                      repo-root contracts-dir max-settled-lines))
            (clusters (make-hash-table))
            (cluster-order '()))
        (for-each
          (lambda (facts)
            (let-values (((cid action tgt-path tgt-contract tgt-schema)
                          (classify-consolidation-cluster facts)))
              (let ((existing (hash-get clusters cid)))
                (if existing
                  (hash-put! clusters cid
                             (list action tgt-path tgt-contract tgt-schema
                                   (cons facts (list-ref existing 4))))
                  (begin
                    (set! cluster-order (cons cid cluster-order))
                    (hash-put! clusters cid
                               (list action tgt-path tgt-contract tgt-schema (list facts))))))))
          ordered-facts)
        (let ((work-orders
               (map
                 (lambda (cid)
                   (let* ((entry (hash-ref clusters cid))
                          (action (list-ref entry 0))
                          (tgt-path (string-copy (list-ref entry 1)))
                          (tgt-contract (string-copy (list-ref entry 2)))
                          (tgt-schema (string-copy (list-ref entry 3)))
                          (f-list (reverse (list-ref entry 4)))
                          (srcs (map (lambda (f) (string-copy (%fact-get f 'path))) f-list))
                          (tot-lines (let lp ((xs f-list) (s 0))
                                       (if (null? xs) s (lp (cdr xs) (fx+ s (%fact-get (car xs) 'line-count))))))
                          (pkgs (docs-dedup-sorted-strings
                                  (apply append (map (lambda (f) (%fact-get f 'sysml-packages)) f-list))))
                          (reqs (docs-dedup-sorted-strings
                                  (apply append (map (lambda (f) (%fact-get f 'sysml-reqs)) f-list))))
                          (proofs (docs-dedup-sorted-strings
                                    (apply append (map (lambda (f) (%fact-get f 'live-proof-links)) f-list))))
                          (anchors (docs-dedup-sorted-strings
                                     (apply append (map (lambda (f) (%fact-get f 'live-code-anchors)) f-list))))
                          (cruft (docs-dedup-sorted-strings
                                   (apply append (map (lambda (f) (%fact-get f 'process-cruft)) f-list))))
                          (dead (docs-dedup-sorted-strings
                                  (apply append (map (lambda (f) (%fact-get f 'dead-file-links)) f-list))))
                          (defects (docs-dedup-sorted-strings
                                     (apply append (map (lambda (f) (%fact-get f 'contract-failures)) f-list)))))
                     `(consolidation-work-order
                        (order-id ,(string-copy cid))
                        (action ,action)
                        (target-path ,tgt-path)
                        (target-contract ,tgt-contract)
                        (target-property-schema ,tgt-schema)
                        (source-count ,(length srcs))
                        (source-total-lines ,tot-lines)
                        (max-target-lines ,max-settled-lines)
                        (sources ,srcs)
                        (must-preserve
                          (sysml-packages ,pkgs)
                          (sysml-reqs ,reqs)
                          (live-proof-links ,proofs)
                          (live-code-anchors ,anchors))
                        (must-excise
                          (process-cruft ,cruft)
                          (dead-file-links ,dead)
                          (contract-defects ,defects)))))
                 (reverse cluster-order))))
          `(consolidation-plan
             (total-scanned-files ,(length files))
             (total-work-orders ,(length work-orders))
             (work-orders ,work-orders)))))))

;; ---------------------------------------------------------------------------
;; Phase B: Post-LLM Fail-Closed Conservation & Contract Verifier
;; ---------------------------------------------------------------------------

(def (%wo-field wo key)
  (let ((cell (assq key (cdr wo))))
    (and cell (cadr cell))))

(def (%wo-sublist wo section subkey)
  (let ((sec (assq section (cdr wo))))
    (if (not sec)
      '()
      (let ((sub (assq subkey (cdr sec))))
        (if sub (cadr sub) '())))))

(def (evaluate-consolidation-conservation
      work-order
      (consolidated-path : :string)
      (consolidated-text : :string)
      repo-root: (repo-root ".")
      contracts-dir: (contracts-dir "docs/contracts"))
  (unless (and (pair? work-order) (eq? (car work-order) 'consolidation-work-order))
    (error "Expected (consolidation-work-order ...) S-expression" work-order))
  (let* ((max-lines  (or (%wo-field work-order 'max-target-lines) 600))
         (tgt-schema (%wo-field work-order 'target-property-schema))
         (req-must   (%wo-sublist work-order 'must-preserve 'sysml-reqs))
         (proof-must (%wo-sublist work-order 'must-preserve 'live-proof-links))
         (pkg-must   (%wo-sublist work-order 'must-preserve 'sysml-packages))
         (defs (load-kontinuum-contract-definitions contracts-dir))
         (reg  (load-property-schema-registry contracts-dir))
         (fls  (load-allowed-cli-flags repo-root))
         (fcache (make-hash-table)))
    (let-values (((sysml-pkgs sysml-reqs _nsys) (index-sysml-symbols repo-root)))
      (let* ((ev (evaluate-single-org-document
                   consolidated-path consolidated-text
                   contract-defs: defs schema-registry: reg allowed-cli-flags: fls
                   repo-root: repo-root contracts-dir: contracts-dir
                   strict-settlement?: #t max-settled-lines: max-lines file-cache: fcache))
             (facts (extract-org-settlement-facts
                      consolidated-path consolidated-text
                      contract-defs: defs schema-registry: reg allowed-cli-flags: fls
                      sysml-pkgs: sysml-pkgs sysml-reqs: sysml-reqs
                      repo-root: repo-root contracts-dir: contracts-dir
                      max-settled-lines: max-lines file-cache: fcache))
             (actual-schema (or (%fact-get facts 'property-schema) ""))
             (actual-reqs   (or (%fact-get facts 'sysml-reqs) '()))
             (actual-pkgs   (or (%fact-get facts 'sysml-packages) '()))
             (actual-proofs (or (%fact-get facts 'live-proof-links) '()))
             (actual-dead   (or (%fact-get facts 'dead-file-links) '()))
             (errs '()))
        (when (and (string? tgt-schema) (not (string=? tgt-schema ""))
                   (not (string=? actual-schema tgt-schema)))
          (set! errs (cons (string-append "conservation.property-schema-mismatch:expected="
                                          tgt-schema ",actual=" actual-schema)
                           errs)))
        (for-each
          (lambda (rid)
            (unless (or (member rid actual-reqs)
                        (and (member tgt-schema '("kontinuum.sdd.user-guide.v1" "kontinuum.sdd.contrib-guide.v1"))
                             (docs-str-contains consolidated-text rid)))
              (set! errs (cons (string-append "conservation.dropped-sysml-req:" rid) errs))))
          req-must)
        (when (and (pair? pkg-must)
                   (equal? tgt-schema "kontinuum.sdd.settled-spec.v1")
                   (not (any (lambda (pk) (or (member pk actual-pkgs) (docs-str-contains consolidated-text pk)))
                             pkg-must)))
          (set! errs (cons "conservation.dropped-all-source-sysml-packages" errs)))
        (for-each
          (lambda (pl)
            (let ((bname (path-strip-directory pl)))
              (unless (or (member pl actual-proofs)
                          (docs-str-contains consolidated-text pl)
                          (docs-str-contains consolidated-text bname))
                (set! errs (cons (string-append "conservation.dropped-proof-link:" pl) errs)))))
          proof-must)
        (for-each
          (lambda (dl) (set! errs (cons (string-append "conservation.dead-file-link:" dl) errs)))
          actual-dead)
        (let ((all-failures (docs-dedup-sorted-strings (append (.ref ev 'failures) (reverse errs)))))
          (.o bind-these: #f
              passed?: (null? all-failures)
              failures: all-failures
              preserved-reqs: actual-reqs
              preserved-proofs: actual-proofs
              line-count: (%fact-get facts 'line-count)))))))

(def (verify-consolidation-conservation!
      work-order
      (consolidated-path : :string)
      (consolidated-text : :string)
      repo-root: (repo-root ".")
      contracts-dir: (contracts-dir "docs/contracts"))
  (let ((res (evaluate-consolidation-conservation
               work-order consolidated-path consolidated-text
               repo-root: repo-root contracts-dir: contracts-dir)))
    (unless (.ref res 'passed?)
      (displayln "CONSOLIDATION_CONSERVATION_FAIL " consolidated-path)
      (for-each (lambda (m) (displayln "  - " m)) (.ref res 'failures))
      (error "verify-consolidation-conservation! failed" consolidated-path (.ref res 'failures)))
    res))

;; ---------------------------------------------------------------------------
;; CLI Entrypoint
;; ---------------------------------------------------------------------------

(def (main . args)
  (let ((mode 'summary) (action-filter #f) (limit 0)
        (order-file #f) (target-doc #f) (dirs '()))
    (let lp ((xs args))
      (unless (null? xs)
        (let ((a (car xs)))
          (cond
            ((string=? a "--summary")     (set! mode 'summary)   (lp (cdr xs)))
            ((string=? a "--emit-sexp")   (set! mode 'emit-sexp) (lp (cdr xs)))
            ((string=? a "--action")      (set! action-filter (string->symbol (cadr xs))) (lp (cddr xs)))
            ((string=? a "--limit")       (set! limit (or (string->number (cadr xs)) 0)) (lp (cddr xs)))
            ((string=? a "--verify-order")
             (set! mode 'verify-order) (set! order-file (cadr xs)) (set! target-doc (caddr xs)) (lp (cdddr xs)))
            (else (set! dirs (cons a dirs)) (lp (cdr xs)))))))
    (case mode
      ((verify-order)
       (let* ((wo (call-with-input-file order-file read))
              (txt (read-file-string target-doc))
              (res (verify-consolidation-conservation! wo target-doc txt)))
         (displayln "CONSOLIDATION_CONSERVATION_OK file=" target-doc
                    " lines=" (.ref res 'line-count)
                    " preserved_reqs=" (length (.ref res 'preserved-reqs))
                    " preserved_proofs=" (length (.ref res 'preserved-proofs)))))
      (else
       (let* ((scan-dirs (if (null? dirs)
                           '("docs")
                           (reverse dirs)))
              (plan (plan-docs-consolidation scan-dirs))
              (wos  (cadr (assq 'work-orders (cdr plan))))
              (filtered (if action-filter
                          (filter (lambda (w) (eq? (%wo-field w 'action) action-filter)) wos)
                          wos))
              (sliced (if (and (fx> limit 0) (fx> (length filtered) limit))
                        (let take-n ((xs filtered) (k limit) (acc '()))
                          (if (or (fx<= k 0) (null? xs)) (reverse acc)
                              (take-n (cdr xs) (fx- k 1) (cons (car xs) acc))))
                        filtered)))
         (if (eq? mode 'emit-sexp)
           (begin
             (write `(consolidation-plan
                       (total-scanned-files ,(cadr (assq 'total-scanned-files (cdr plan))))
                       (matched-work-orders ,(length sliced))
                       (work-orders ,sliced)))
             (newline))
           (let ((by-act (make-hash-table-eq))
                 (merge-src-files 0) (merge-clusters 0) (merge-lines 0)
                 (tot-reqs 0) (tot-proofs 0) (tot-dead 0))
             (for-each
               (lambda (w)
                 (let ((act (%wo-field w 'action))
                       (sc  (%wo-field w 'source-count))
                       (sl  (%wo-field w 'source-total-lines))
                       (rqs (%wo-sublist w 'must-preserve 'sysml-reqs))
                       (pfs (%wo-sublist w 'must-preserve 'live-proof-links))
                       (dls (%wo-sublist w 'must-excise 'dead-file-links)))
                   (hash-put! by-act act (fx+ (or (hash-get by-act act) 0) sc))
                   (set! tot-reqs (fx+ tot-reqs (length rqs)))
                   (set! tot-proofs (fx+ tot-proofs (length pfs)))
                   (set! tot-dead (fx+ tot-dead (length dls)))
                   (when (memq act '(merge-to-settled-spec promote-to-user-guide promote-to-contrib-guide))
                     (set! merge-clusters (fx+ merge-clusters 1))
                     (set! merge-src-files (fx+ merge-src-files sc))
                     (set! merge-lines (fx+ merge-lines sl)))))
               filtered)
             (displayln "DOCS_SETTLEMENT_PLAN_OK scanned_files=" (cadr (assq 'total-scanned-files (cdr plan)))
                        " work_orders=" (length filtered))
             (for-each
               (lambda (act)
                 (let ((cnt (or (hash-get by-act act) 0)))
                   (when (fx> cnt 0)
                     (displayln "  ACTION " act " source_docs=" cnt))))
               '(settled-ok promote-to-user-guide promote-to-contrib-guide
                 merge-to-settled-spec repair-in-place retire-or-distill-process-adr))
             (displayln "  CONSOLIDATION_RATIO source_docs=" merge-src-files
                        " -> target_settled_fixtures=" merge-clusters
                        " (source_lines=" merge-lines ")")
             (displayln "  CONSERVATION_INVARIANT sysml_reqs_to_preserve=" tot-reqs
                        " live_proofs_to_preserve=" tot-proofs
                        " dead_links_to_excise=" tot-dead))))))))
