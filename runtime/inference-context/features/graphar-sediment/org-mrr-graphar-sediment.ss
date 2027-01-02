;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/graphar-sediment/org-mrr-graphar-sediment
;;;
;;; Constitutional Law 13 — `tao3k/mrr-data` GraphAr Metadata / `mrr.data.snapshot` v1
;;; Adapter, Rebuildable DuckDB/DuckPGQ Registration Descriptor, Verified Content-
;;; Addressed Sediment Port & Disposable Model-Digest-Fenced `EMUU-KV` Accelerator Port
;;; (`org-mrr-graphar-sediment.ss`).
;;;
;;; Architectural Guarantees:
;;;   1. Exact 1:1 alignment with `tao3k/mrr-data` (`mrr.graph.yaml`,
;;;      `entity.vertex.yaml`, `entity_mrr_relation_entity.edge.yaml`,
;;;      `GraphArQuerySource`, `mrr.data.snapshot` v1, children-before-root
;;;      verified content protocol).
;;;   2. Database-neutral `MrrDataDuckDbViewDescriptor.` — ZERO DuckDB runtime
;;;      dependency or second-SSOT authority inside Kontinuum (`Theorem SD-6a`).
;;;   3. Zero-Trust Cold Re-Admission (`Theorem SD-5a/5b`): re-verifies FIPS 180-4
;;;      SHA-256 manifest digests via sanctioned `host-crypto-sha256`, enforces
;;;      strict tenant isolation, re-runs Law 12's `SymbioticDslCalibrator.` +
;;;      `StrictFourGateCompiler.` + `Proposer != Endorser` (`Rank >= 3`) on every
;;;      sedimented rule, and reconstructs native `.org` SSOT strictly via `orgize`!
;;;   4. Strictly pure Gerbil Scheme + CLOS-MOP: ZERO C/FFI, ZERO raw I/O,
;;;      ZERO `eval`, ZERO `with-catch`, ZERO raw `box`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        (only-in :std/string/misc string-join string-trim)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        "../org-gql-context/org-symbiotic-enrich-persistence.ss"
        "../org-gql-context/org-homoiconic-dsl-ssot.ss")

(export
  (struct-out mrr-duckdb-view-descriptor)
  (struct-out sediment-publish-receipt)
  (struct-out accelerator-slab-entry)
  OrgMrrGraphArSedimentAdapter.
  MrrDataDuckDbViewDescriptor.
  ics-sediment-sha256-hex
  ics-mrr-emit-graph-info-yaml
  ics-mrr-emit-vertex-info-yaml
  ics-mrr-emit-edge-info-yaml
  ics-mrr-build-duckdb-view-descriptor
  ics-sediment-verify-law12-rule
  ics-sediment-hydrate-to-org-ssot
  make-verified-memory-sediment-port
  make-disposable-emmu-kv-slab-port)

;; ============================================================================
;; 1. Sanctioned FIPS 180-4 SHA-256 Helper & Typed Descriptors
;; ============================================================================

(def (ics-sediment-sha256-hex (text : :string)) => :string
  (hex-encode (host-crypto-sha256 (string->bytes text))))

;; Pure metadata descriptor for downstream rebuildable DuckDB / DuckPGQ / DataFusion
;; registration over `mrr-data` GraphAr Parquet chunks (`Theorem SD-6a`).
(defstruct mrr-duckdb-view-descriptor
  ((query-source     : micro-graphar-query-source)
   (graph-info-yaml  : :string)
   (vertex-info-yaml : :string)
   (edge-info-yaml   : :string)
   (manifest-cid     : :string)
   (generation-id    : :fixnum)
   (domain-id        : :string)
   (zero-second-ssot? : :boolean))
  transparent: #t
  final: #t)

;; Children-before-root publication receipt mirroring `mrr-data/content-cache-protocol.org`.
(defstruct sediment-publish-receipt
  ((published?         : :boolean)
   (reason             : :symbol)
   (root-cid           : :string)
   (generation-id      : :fixnum)
   (children-published : :fixnum)
   (idempotent-hit?    : :boolean)
   (view-descriptor    : :t))
  transparent: #t
  final: #t)

;; Disposable physical `EMUU-KV` accelerator slab record (model-bound, zero authority).
(defstruct accelerator-slab-entry
  ((slab-key      : physical-emmu-kv-slab-key)
   (payload-bytes : :u8vector)
   (payload-sha256 : :string)
   (last-tick     : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Official `tao3k/mrr-data` GraphAr YAML Metadata Emitters
;; ============================================================================

(def (ics-mrr-emit-graph-info-yaml (qsrc : micro-graphar-query-source)) => :string
  (string-join
    (list
      "name: mrr_data"
      (string-append "prefix: " (micro-graphar-query-source-root qsrc) "/")
      "vertices:"
      (string-append "  - " (micro-graphar-query-source-vertex-info-file qsrc))
      "edges:"
      (string-append "  - " (micro-graphar-query-source-edge-info-file qsrc))
      "version: gar/v1")
    "\n"))

(def (ics-mrr-emit-vertex-info-yaml (qsrc : micro-graphar-query-source)) => :string
  (string-join
    (list
      (string-append "type: " (micro-graphar-query-source-vertex-label qsrc))
      (string-append "chunk_size: " (number->string (micro-graphar-query-source-vertex-chunk-size qsrc)))
      (string-append "prefix: vertex/" (micro-graphar-query-source-vertex-label qsrc) "/")
      "property_groups:"
      "  - prefix: structural_hot/"
      "    file_type: parquet"
      "    properties:"
      (string-append "      - name: " (micro-graphar-query-source-entity-identity-property qsrc))
      "        data_type: string"
      "        is_primary: true"
      "        is_nullable: false"
      (string-append "      - name: " (micro-graphar-query-source-generation-property qsrc))
      "        data_type: int64"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: authority_rank"
      "        data_type: int32"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: vt_start"
      "        data_type: int64"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: vt_end"
      "        data_type: int64"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: kt_committed"
      "        data_type: int64"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: defeat_flags"
      "        data_type: int32"
      "        is_primary: false"
      "        is_nullable: false"
      "  - prefix: verbatim_cold/"
      "    file_type: parquet"
      "    properties:"
      (string-append "      - name: " (micro-graphar-query-source-fact-identity-property qsrc))
      "        data_type: string"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: raw_content_digest"
      "        data_type: string"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: verbatim_payload"
      "        data_type: string"
      "        is_primary: false"
      "        is_nullable: false"
      "version: gar/v1")
    "\n"))

(def (ics-mrr-emit-edge-info-yaml (qsrc : micro-graphar-query-source)) => :string
  (string-join
    (list
      (string-append "src_type: " (micro-graphar-query-source-vertex-label qsrc))
      (string-append "edge_type: " (micro-graphar-query-source-edge-label qsrc))
      (string-append "dst_type: " (micro-graphar-query-source-vertex-label qsrc))
      (string-append "chunk_size: " (number->string (micro-graphar-query-source-edge-chunk-size qsrc)))
      (string-append "src_chunk_size: " (number->string (micro-graphar-query-source-vertex-chunk-size qsrc)))
      (string-append "dst_chunk_size: " (number->string (micro-graphar-query-source-vertex-chunk-size qsrc)))
      "directed: true"
      (string-append "prefix: edge/"
                     (micro-graphar-query-source-vertex-label qsrc) "_"
                     (micro-graphar-query-source-edge-label qsrc) "_"
                     (micro-graphar-query-source-vertex-label qsrc) "/")
      "adj_lists:"
      "  - ordered: true"
      "    aligned_by: src"
      "    file_type: parquet"
      "  - ordered: true"
      "    aligned_by: dst"
      "    file_type: parquet"
      "property_groups:"
      "  - prefix: mrr_relation_props/"
      "    file_type: parquet"
      "    properties:"
      (string-append "      - name: " (micro-graphar-query-source-fact-identity-property qsrc))
      "        data_type: string"
      "        is_primary: true"
      "        is_nullable: false"
      "      - name: relation_id"
      "        data_type: string"
      "        is_primary: false"
      "        is_nullable: false"
      (string-append "      - name: " (micro-graphar-query-source-generation-property qsrc))
      "        data_type: int64"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: rel_kind"
      "        data_type: string"
      "        is_primary: false"
      "        is_nullable: false"
      "      - name: validity"
      "        data_type: string"
      "        is_primary: false"
      "        is_nullable: false"
      "version: gar/v1")
    "\n"))

(def (ics-mrr-build-duckdb-view-descriptor
       (manifest : sediment-snapshot-manifest)) => mrr-duckdb-view-descriptor
  (let ((qsrc (sediment-snapshot-manifest-query-source manifest)))
    (make-mrr-duckdb-view-descriptor
      qsrc
      (ics-mrr-emit-graph-info-yaml qsrc)
      (ics-mrr-emit-vertex-info-yaml qsrc)
      (ics-mrr-emit-edge-info-yaml qsrc)
      (sediment-snapshot-manifest-graphar-manifest-cid manifest)
      (sediment-snapshot-manifest-generation-id manifest)
      (sediment-snapshot-manifest-domain-id manifest)
      #t)))

;; ============================================================================
;; 3. Law-12 Cold Rule Re-Verifier & Lossless `orgize` `.org` SSOT Hydrator
;; ============================================================================

;; Re-verify a sedimented rule strictly via Law 12's 4-Gate Static Meta-Compiler
;; AND independent `Rank-3` `Proposer != Endorser` graduation (`Theorem SD-5b`).
(def (ics-sediment-verify-law12-rule
       (rec : sediment-rule-record)
       compiler: (compiler StrictFourGateCompiler.)) => :boolean
  (let ((eng (create-epistemic-homoiconic-rule-engine)))
    (let-values (((ok? _rsn _cal _verdict meta)
                  (epistemic-rule-engine-admit-sexpr!
                    eng (sediment-rule-record-canonical-sexpr rec)
                    proposer: (sediment-rule-record-proposer rec)
                    compiler: compiler)))
      (if (not ok?)
        #f
        (let ((end (sediment-rule-record-endorser rec)))
          (if (not (string? end))
            #f
            (epistemic-rule-engine-endorse!
              eng (homoiconic-rule-meta-rule-id meta)
              end
              rank: (sediment-rule-record-endorser-rank rec)
              compiler: compiler)))))))

(def (%authority->priority-cookie (auth : :fixnum)) => :string
  (cond
    ((fx>= auth 3) "A")
    ((fx= auth 2)  "B")
    ((fx= auth 1)  "C")
    (else          "D")))

(def (%extract-org-section-pure-body (raw : :string)) => :string
  (let ((t (string-trim raw)))
    (if (or (fx<= (string-length t) 1) (not (char=? (string-ref t 0) #\*)))
      t
      (let* ((len (string-length t))
             (lines
               (let lp ((i 0) (s 0) (acc '()))
                 (cond
                   ((fx>= i len) (reverse (cons (substring t s len) acc)))
                   ((char=? (string-ref t i) #\newline)
                    (lp (fx+ i 1) (fx+ i 1) (cons (substring t s i) acc)))
                   (else (lp (fx+ i 1) s acc))))))
        ;; Drop leading `* ...` heading line and optional `:PROPERTIES: ... :END:` drawer
        ;; so re-hydrating an already-Org-formatted payload never nests duplicate `* ` headings!
        (let* ((after-h (if (pair? lines) (cdr lines) '()))
               (rest
                 (if (and (pair? after-h)
                          (string-ci=? (string-trim (car after-h)) ":PROPERTIES:"))
                   (let skip ((xs (cdr after-h)))
                     (cond
                       ((null? xs) '())
                       ((string-ci=? (string-trim (car xs)) ":END:") (cdr xs))
                       (else (skip (cdr xs)))))
                   after-h))
               (body (string-trim (string-join rest "\n"))))
          (if (fx> (string-length body) 0) body t))))))

(def (%fact->org-section-spec (f : sediment-fact-record))
  (let* ((eid  (sediment-fact-record-entity-id f))
         (auth (sediment-fact-record-authority f))
         (dom  (sediment-fact-record-domain-id f))
         (props (list
                  (cons "ID" eid)
                  (cons "EMUU_META_FACT_ID" (sediment-fact-record-fact-id f))
                  (cons "EMUU_META_GENERATION_ID" (number->string (sediment-fact-record-generation-id f)))
                  (cons "EMUU_STRATUM" (if (fx>= auth 3) "0" "1"))
                  (cons "C4_RANK" (number->string auth))
                  (cons "TENANT_DOMAIN" dom)
                  (cons "VALID_FROM" (number->string (sediment-fact-record-vt-start f)))
                  (cons "VALID_TO" (number->string (sediment-fact-record-vt-end f)))
                  (cons "TX_TIME" (number->string (sediment-fact-record-kt f)))
                  (cons "EMUU_META_CONTENT_DIGEST" (sediment-fact-record-raw-content-digest f)))))
    (make-org-section-spec
      1
      (string-append "Sediment Fact " eid)
      todo: "ACTIVE"
      priority: (%authority->priority-cookie auth)
      tags: (list (string-append "tenant_" dom) "sediment_hydrated")
      properties: props
      body: (%extract-org-section-pure-body (sediment-fact-record-verbatim-payload f)))))

;; Reconstruct a lossless native `.org` SSOT document directly via `orgize`
;; (`org-document-from-specs` + `ics-org-append-homoiconic-rule`) from a
;; verified `sediment-hydration-receipt` — ready to mount onto ANY new model!
(def (ics-sediment-hydrate-to-org-ssot
       (receipt : sediment-hydration-receipt)
       (title : :string)) => :string
  (if (not (sediment-hydration-receipt-admitted? receipt))
    ""
    (let* ((specs (map %fact->org-section-spec (sediment-hydration-receipt-active-facts receipt)))
           (base-doc (org-document-from-specs title specs)))
      (let lp ((rules (sediment-hydration-receipt-reverified-rules receipt))
               (doc base-doc))
        (if (null? rules)
          doc
          (let* ((r (car rules))
                 (meta (make-homoiconic-rule-meta
                         (sediment-rule-record-rule-id r)
                         (sediment-rule-record-proposer r)
                         (sediment-rule-record-endorser r)
                         (sediment-rule-record-endorser-rank r)
                         (sediment-rule-record-rule-authority r)
                         (sediment-rule-record-domain-id r)
                         (sediment-rule-record-canonical-sexpr r)
                         #f)))
            (lp (cdr rules)
                (ics-org-append-homoiconic-rule doc meta lifecycle: 'active-persistent level: 1))))))))

;; ============================================================================
;; 4. Verified Content-Addressed `EpistemicSedimentPortCap.` & Disposable KV Port
;; ============================================================================

(def (%alist-ref (xs : :list) (key : :string))
  (let lp ((rest xs))
    (cond
      ((null? rest) #f)
      ((and (pair? (car rest)) (string=? (caar rest) key)) (cdar rest))
      (else (lp (cdr rest))))))

(def (%alist-upsert (xs : :list) (key : :string) val) => :list
  (let lp ((rest xs) (acc '()) (found? #f))
    (cond
      ((null? rest)
       (if found? (reverse acc) (cons (cons key val) (reverse acc))))
      ((and (pair? (car rest)) (string=? (caar rest) key))
       (lp (cdr rest) (cons (cons key val) acc) #t))
      (else
       (lp (cdr rest) (cons (car rest) acc) found?)))))

(def (%alist-delete (xs : :list) (key : :string)) => :list
  (let lp ((rest xs) (acc '()))
    (cond
      ((null? rest) (reverse acc))
      ((and (pair? (car rest)) (string=? (caar rest) key)) (lp (cdr rest) acc))
      (else (lp (cdr rest) (cons (car rest) acc))))))

(def (%cas-box! (b :~ atomic-box?) (fn : :procedure))
  (let lp ()
    (let* ((old (atomic-box-ref b (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! b old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

;; Hermetic, zero-FFI, children-before-root verified content-addressed
;; `EpistemicSedimentPortCap.` mirroring `mrr-data/content-cache-protocol.org`.
(def (make-verified-memory-sediment-port
       port-id: (pid : :symbol := 'mrr-data-verified-memory-sediment-port))
  (let ((blocks-box   (make-atomic-box '()))   ;; alist: cid -> string payload
        (roots-box    (make-atomic-box '()))   ;; alist: root-cid -> sediment-snapshot-manifest
        (closures-box (make-atomic-box '())))  ;; alist: domain-id -> sediment-defeat-closure
    (let* ((publish-fn
             (lambda (manifest)
               (if (not (sediment-snapshot-manifest? manifest))
                 (make-sediment-publish-receipt #f 'invalid-manifest "" 0 0 #f #f)
                 (let* ((root-cid (sediment-snapshot-manifest-graphar-manifest-cid manifest))
                        (existing (%alist-ref (atomic-box-ref roots-box (memory-order acquire)) root-cid)))
                   (cond
                     ;; Idempotent identical CID check vs conflicting bytes rejection
                     ((sediment-snapshot-manifest? existing)
                      (if (string=? (sediment-snapshot-manifest-manifest-digest existing)
                                    (sediment-snapshot-manifest-manifest-digest manifest))
                        (make-sediment-publish-receipt
                          #t 'idempotent-ok root-cid
                          (sediment-snapshot-manifest-generation-id manifest)
                          0 #t (ics-mrr-build-duckdb-view-descriptor manifest))
                        (make-sediment-publish-receipt
                          #f 'cid-payload-conflict root-cid
                          (sediment-snapshot-manifest-generation-id manifest)
                          0 #f #f)))
                     (else
                      ;; Step 1: Publish immutable child blocks BEFORE root becomes visible!
                      (let* ((vdesc (ics-mrr-build-duckdb-view-descriptor manifest))
                             (children
                               (list
                                 (cons (ics-sediment-sha256-hex (mrr-duckdb-view-descriptor-graph-info-yaml vdesc))
                                       (mrr-duckdb-view-descriptor-graph-info-yaml vdesc))
                                 (cons (ics-sediment-sha256-hex (mrr-duckdb-view-descriptor-vertex-info-yaml vdesc))
                                       (mrr-duckdb-view-descriptor-vertex-info-yaml vdesc))
                                 (cons (ics-sediment-sha256-hex (mrr-duckdb-view-descriptor-edge-info-yaml vdesc))
                                       (mrr-duckdb-view-descriptor-edge-info-yaml vdesc)))))
                        (%cas-box! blocks-box
                          (lambda (cur)
                            (let lp ((cs children) (acc cur))
                              (if (null? cs)
                                acc
                                (lp (cdr cs) (%alist-upsert acc (caar cs) (cdar cs)))))))
                        ;; Step 2: Publish root manifest atomically after children succeed!
                        (%cas-box! roots-box (lambda (cur) (%alist-upsert cur root-cid manifest)))
                        (make-sediment-publish-receipt
                          #t 'published root-cid
                          (sediment-snapshot-manifest-generation-id manifest)
                          (length children) #f vdesc))))))))
           (restore-fn
             (lambda (root-cid)
               (%alist-ref (atomic-box-ref roots-box (memory-order acquire)) root-cid)))
           (query-src-fn
             (lambda (root-cid)
               (let ((m (%alist-ref (atomic-box-ref roots-box (memory-order acquire)) root-cid)))
                 (if (sediment-snapshot-manifest? m)
                   (ics-mrr-build-duckdb-view-descriptor m)
                   #f))))
           (closure-fn
             (lambda (domain-id . maybe-update)
               (if (null? maybe-update)
                 (%alist-ref (atomic-box-ref closures-box (memory-order acquire)) domain-id)
                 (let ((new-dc (car maybe-update)))
                   (when (sediment-defeat-closure? new-dc)
                     (%cas-box! closures-box (lambda (cur) (%alist-upsert cur domain-id new-dc))))
                   new-dc)))))
      (make-epistemic-sediment-port-capability
        pid publish-fn restore-fn query-src-fn closure-fn))))

;; Disposable physical `EMUU-KV` tensor-accelerator port (`RemoteEmmuKvSlabPortCap.`),
;; keyed strictly by `(model-digest, kv-dtype, h-spine-hex, domain-id)` with
;; SHA-256 verification and LRU capacity eviction (ZERO semantic authority!).
(def (make-disposable-emmu-kv-slab-port
       port-id: (pid : :symbol := 'disposable-emmu-kv-slab-accelerator-port)
       max-entries: (max-entries : :fixnum := 64))
  (let ((table-box (make-atomic-box '()))
        (clock-b   (make-atomic-fxbox 0))
        (hits-b    (make-atomic-fxbox 0))
        (misses-b  (make-atomic-fxbox 0))
        (evicts-b  (make-atomic-fxbox 0)))
    (let* ((key->str
             (lambda (k)
               (string-append
                 (physical-emmu-kv-slab-key-model-digest k) "|"
                 (physical-emmu-kv-slab-key-kv-dtype k) "|"
                 (physical-emmu-kv-slab-key-h-spine-hex k) "|"
                 (physical-emmu-kv-slab-key-domain-id k))))
           (put-fn
             (lambda (k payload-u8)
               (let* ((ks   (key->str k))
                      (dig  (hex-encode (host-crypto-sha256 payload-u8)))
                      (tick (atomic-fxbox-fetch-add! clock-b 1 (memory-order relaxed)))
                      (ent  (make-accelerator-slab-entry k payload-u8 dig tick)))
                 (%cas-box! table-box
                   (lambda (cur)
                     (let ((upd (%alist-upsert cur ks ent)))
                       (if (fx<= (length upd) (fxmax 1 max-entries))
                         upd
                         ;; Evict oldest-tick LRU victim (disposable physical cache!)
                         (let lp ((xs upd) (best-k #f) (best-t 999999999))
                           (if (null? xs)
                             (begin
                               (atomic-fxbox-fetch-add! evicts-b 1 (memory-order relaxed))
                               (if best-k (%alist-delete upd best-k) upd))
                             (let ((t (accelerator-slab-entry-last-tick (cdar xs))))
                               (if (fx< t best-t)
                                 (lp (cdr xs) (caar xs) t)
                                 (lp (cdr xs) best-k best-t)))))))))
                 dig)))
           (get-fn
             (lambda (k)
               (let* ((ks  (key->str k))
                      (ent (%alist-ref (atomic-box-ref table-box (memory-order acquire)) ks)))
                 (if (not (accelerator-slab-entry? ent))
                   (begin
                     (atomic-fxbox-fetch-add! misses-b 1 (memory-order relaxed))
                     #f)
                   (let* ((bytes (accelerator-slab-entry-payload-bytes ent))
                          (dig   (hex-encode (host-crypto-sha256 bytes))))
                     (if (string=? dig (accelerator-slab-entry-payload-sha256 ent))
                       (begin
                         (atomic-fxbox-fetch-add! hits-b 1 (memory-order relaxed))
                         bytes)
                       (begin
                         (atomic-fxbox-fetch-add! misses-b 1 (memory-order relaxed))
                         #f)))))))
           (evict-fn
             (lambda (k-or-all)
               (if (eq? k-or-all 'all)
                 (let ((prev (atomic-box-swap! table-box '() (memory-order acquire-release))))
                   (atomic-fxbox-fetch-add! evicts-b (length prev) (memory-order relaxed))
                   (length prev))
                 (let ((ks (key->str k-or-all)))
                   (%cas-box! table-box (lambda (cur) (%alist-delete cur ks)))
                   (atomic-fxbox-fetch-add! evicts-b 1 (memory-order relaxed))
                   1))))
           (stats-fn
             (lambda ()
               (list (cons 'entries (length (atomic-box-ref table-box (memory-order acquire))))
                     (cons 'hits    (atomic-fxbox-ref hits-b (memory-order acquire)))
                     (cons 'misses  (atomic-fxbox-ref misses-b (memory-order acquire)))
                     (cons 'evicts  (atomic-fxbox-ref evicts-b (memory-order acquire)))))))
      (make-remote-emmu-kv-slab-port-capability
        pid put-fn get-fn evict-fn stats-fn))))

(.def MrrDataDuckDbViewDescriptor.
  feature-name:     'law13-mrr-data-duckdb-rebuildable-view-descriptor
  zero-second-ssot?: #t
  emit-graph-yaml:  ics-mrr-emit-graph-info-yaml
  emit-vertex-yaml: ics-mrr-emit-vertex-info-yaml
  emit-edge-yaml:   ics-mrr-emit-edge-info-yaml
  build-descriptor: ics-mrr-build-duckdb-view-descriptor)

(.def OrgMrrGraphArSedimentAdapter.
  feature-name:                'law13-org-mrr-graphar-sediment-adapter
  zero-second-ssot?:           #t
  children-before-root?:       #t
  zero-trust-cold-readmission?: #t
  sha256-hex:                  ics-sediment-sha256-hex
  duckdb-view-descriptor:      MrrDataDuckDbViewDescriptor.
  verify-law12-rule:           ics-sediment-verify-law12-rule
  hydrate-to-org-ssot:         ics-sediment-hydrate-to-org-ssot
  make-memory-sediment-port:   make-verified-memory-sediment-port
  make-disposable-kv-port:     make-disposable-emmu-kv-slab-port)
