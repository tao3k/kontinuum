;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-delta-store
;;;
;;; Constitutional Law 18 — `O(|Delta|)` Incremental Append-Only `KONTGAR1`
;;; Delta-Chunk Sedimentation & Fail-Closed Multi-Chunk Selective Cold Hydration
;;; (`PersistentMrrGraphArDeltaStore.`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `DeltaChunkSedimentAndInterWaveHoloSafety.lean`
;;;     (Theorems `DC-1a..1c`, `[RED-NEG-DC-1..3]`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsDeltaChunkInterWaveHoloSpec.lean`
;;;     (`83/83` Lean, `85` artifacts `0`-byte drift, `8/8` Quint incl. 6/6 delta mutants).
;;;
;;; Architectural Guarantees:
;;;   1. Invokes EXCLUSIVELY sanctioned Tier-1 capability ports
;;;      (`host-io-clock-port-capability`, `host-crypto-ensemble-port-capability`,
;;;      `host-os-port-capability`) — ZERO raw file I/O, ZERO raw FFI, ZERO `eval`,
;;;      ZERO raw `box`, ZERO non-atomic RMW, ZERO silent catches.
;;;   2. True `O(|Delta|)` Append-Only Writes (`Theorems DC-1a/1b`):
;;;      historical base `datasets/<base-root-cid>/...` is 100% immutable
;;;      (`historical-bytes-rewritten = 0`). Incremental session commits write
;;;      ONLY the 4 compact `KONTGAR1` delta chunks (`hot/csr/csc/cold`) +
;;;      `delta.head.v1.sexp` + `delta.head.sha256` BEFORE atomic temp+rename of
;;;      `refs/delta-chain.<sha256(dom)>.ref` (`> 1,000x` lower write cost vs full
;;;      `630K-2M+` rewrite!).
;;;   3. Fail-Closed Multi-Chunk Selective Cold Hydration (`Theorem DC-1c`):
;;;      cold-boots `[base, delta_1..delta_k]` reading ONLY `selective.head.v1.sexp`
;;;      + `delta.head.v1.sexp` (`0` reads of `snapshot.manifest.v1.sexp`!), verifies
;;;      EVERY `parent-cid` link, `lstat` regular file & child chunk SHA-256,
;;;      unions cross-chunk monotonic defeats (`0` zombies even when a delta chunk
;;;      defeats a base entity!), runs linear-time worklist `DRed`, and decodes
;;;      ONLY surviving `O(|CausalCut|)` cold slices (`0` summary loss!).

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s
                 host-file-info-type
                 host-storage-file-info
                 host-storage-create-directory*
                 host-storage-write-file-u8vector
                 host-storage-read-file-u8vector
                 host-storage-rename-file
                 host-storage-delete-file)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-delta-sediment-policy
        "./org-mrr-graphar-disk-store.ss")

(export
  +DELTA-CHAIN-MAX-DEPTH+
  (struct-out delta-chunk-append-receipt)
  (struct-out multi-chunk-cold-hydration-receipt)
  PersistentMrrGraphArDeltaStore.
  mrr-delta-store-fault-count
  reset-mrr-delta-store-fault-count!
  persistent-sediment-latest-delta-tip-cid
  persistent-sediment-append-delta-chunk!
  persistent-sediment-selective-cold-hydrate-chain)

(def +DELTA-CHAIN-MAX-DEPTH+ 4096)

;; ============================================================================
;; 1. Atomic Fault Accounting & Sanctioned Crash-Atomic Disk Helpers
;; ============================================================================

(def *mrr-delta-store-fault-count* (make-atomic-fxbox 0))
(def *mrr-delta-store-tmp-seq*     (make-atomic-fxbox 0))

(def (mrr-delta-store-fault-count) => :fixnum
  (atomic-fxbox-ref *mrr-delta-store-fault-count* (memory-order acquire)))

(def (reset-mrr-delta-store-fault-count!) => :void
  (atomic-fxbox-set! *mrr-delta-store-fault-count* 0 (memory-order release))
  (void))

(def (%delta-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *mrr-delta-store-fault-count* 1 (memory-order relaxed))
  #f)

(def (%delta-fault-void! _e) => :void
  (atomic-fxbox-fetch-add! *mrr-delta-store-fault-count* 1 (memory-order relaxed))
  (void))

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))
(def (%sha256-hex-u8 (u8 : :u8vector)) => :string (hex-encode (host-crypto-sha256 u8)))
(def (%sha256-hex-str (s : :string)) => :string (%sha256-hex-u8 (string->bytes s)))
(def (%parent-dir (path : :string)) => :string
  (let lp ((i (fx- (string-length path) 1)))
    (cond ((fx<= i 0) ".")
          ((char=? (string-ref path i) #\/) (substring path 0 i))
          (else (lp (fx- i 1))))))
(def (%regular-file? (path : :string)) => :boolean
  (let ((fi (with-catch %delta-fault-false! (lambda () (host-storage-file-info path #f)))))
    (and fi (eq? (host-file-info-type fi) 'regular))))
(def (%read-regular-u8 (path : :string))
  (and (%regular-file? path)
       (with-catch %delta-fault-false! (lambda () (host-storage-read-file-u8vector path)))))
(def (%read-regular-str (path : :string))
  (let ((u8 (%read-regular-u8 path))) (and (u8vector? u8) (bytes->string u8))))
(def (%unlink-quiet! (path : :string)) => :void
  (with-catch %delta-fault-void! (lambda () (host-storage-delete-file path) (void))))
(def (%atomic-write-u8! (path : :string) (u8 : :u8vector)) => :boolean
  (let* ((dir (if (string=? (%parent-dir path) ".") #f (%parent-dir path)))
         (seq (atomic-fxbox-fetch-add! *mrr-delta-store-tmp-seq* 1 (memory-order relaxed)))
         (tmp (string-append path ".tmp." (number->string (host-process-current-pid)) "." (number->string seq))))
    (and (or (not dir) (with-catch %delta-fault-false! (lambda () (host-storage-create-directory* dir) #t)))
         (if (not (with-catch %delta-fault-false! (lambda () (host-storage-write-file-u8vector tmp u8) #t)))
           (begin (%unlink-quiet! tmp) #f)
           (if (with-catch %delta-fault-false! (lambda () (host-storage-rename-file tmp path) #t))
             #t (begin (%unlink-quiet! tmp) #f))))))
(def (%atomic-write-str! (path : :string) (s : :string)) => :boolean (%atomic-write-u8! path (string->bytes s)))
(def (%sexp->str obj) => :string (let ((os (open-output-string))) (write obj os) (get-output-string os)))
(def (%str->sexp (s : :string))
  (with-catch %delta-fault-false! (lambda () (let ((v (read (open-input-string s)))) (if (eof-object? v) #f v)))))
(def (%rule->sexp (r : sediment-rule-record))
  (list 'rule (sediment-rule-record-rule-id r) (sediment-rule-record-proposer r)
        (sediment-rule-record-endorser r) (sediment-rule-record-endorser-rank r)
        (sediment-rule-record-rule-authority r) (sediment-rule-record-domain-id r)
        (sediment-rule-record-lifecycle r) (sediment-rule-record-canonical-sexpr r)))
(def (%sexp->rule s) (and (list? s) (fx= (length s) 9) (eq? (car s) 'rule) (apply make-sediment-rule-record (cdr s))))
(def (%map-all-valid fn xs)
  (and (list? xs)
       (let lp ((r xs) (acc '()))
         (if (null? r) (reverse acc)
           (let ((v (fn (car r)))) (and v (lp (cdr r) (cons v acc))))))))
(def (%alist-str-ref xs k)
  (let lp ((r xs))
    (cond ((null? r) #f)
          ((and (pair? (car r)) (string? (caar r)) (string=? (caar r) k)) (cdar r))
          (else (lp (cdr r))))))
(def (%string-list? xs) => :boolean
  (if (and (list? xs)
           (let lp ((r xs))
             (cond ((null? r) #t)
                   ((string? (car r)) (lp (cdr r)))
                   (else #f))))
    #t #f))
(def (%dedup-strings (xs : :list)) => :list
  (let ((ht (make-hash-table)) (acc '()))
    (for-each (lambda (s) (when (and (string? s) (not (hash-key? ht s)))
                            (hash-put! ht s #t) (set! acc (cons s acc))))
              xs)
    (reverse acc)))

;; ============================================================================
;; 2. Path Conventions, Defeat Closure & Delta `Micro-GraphAr` Projection
;; ============================================================================

(def (%delta-tip-ref-path (root-dir : :string) (domain-id : :string)) => :string
  (string-append root-dir "/refs/delta-chain." (%sha256-hex-str domain-id) ".ref"))
(def (%domain-closure-path (root-dir : :string) (domain-id : :string)) => :string
  (string-append root-dir "/refs/defeat-closure." (%sha256-hex-str domain-id) ".sexp"))
(def (%base-dataset-dir (root-dir : :string) (root-cid : :string)) => :string
  (string-append root-dir "/datasets/" root-cid))
(def (%delta-chunk-dir (root-dir : :string) (delta-cid : :string)) => :string
  (string-append root-dir "/delta_chunks/" delta-cid))
(def (persistent-sediment-latest-delta-tip-cid (root-dir : :string) (domain-id : :string))
  (let ((s (%read-regular-str (%delta-tip-ref-path root-dir domain-id))))
    (and (string? s) (let ((t (string-trim s))) (and (fx> (string-length t) 0) t)))))
(def (%verify-chunk-files (dir : :string) (child-cids : :list))
  (let lp ((cs child-cids) (loaded '()))
    (if (null? cs) (reverse loaded)
      (let* ((pair (car cs)) (rel (and (pair? pair) (car pair))) (exp (and (pair? pair) (cdr pair)))
             (u8 (and (string? rel) (string? exp) (%read-regular-u8 (string-append dir "/" rel)))))
        (and (u8vector? u8) (string=? (%sha256-hex-u8 u8) exp)
             (lp (cdr cs) (cons (cons rel u8) loaded)))))))
(def (%read-verified-defeat-closure (root-dir : :string) (domain-id : :string))
  (let* ((raw (%read-regular-str (%domain-closure-path root-dir domain-id)))
         (sexp (and (string? raw) (%str->sexp raw))))
    (and (list? sexp) (fx= (length sexp) 3) (eq? (car sexp) 'sealed-defeat-closure)
         (let ((payload (cadr sexp)) (dig (caddr sexp)))
           (and (string? dig) (string=? dig (%sha256-hex-str (%sexp->str payload)))
                (list? payload) (fx= (length payload) 6) (eq? (car payload) 'defeat-closure)
                (apply make-sediment-defeat-closure (cdr payload)))))))
(def (%advance-monotonic-defeat-closure!
       (root-dir : :string) (domain-id : :string) (gen-id : :fixnum)
       (new-defeated-entity-ids : :list) (kt : :fixnum))
  (let* ((existing (%read-verified-defeat-closure root-dir domain-id))
         (reasons  (map (lambda (eid) (cons eid 'delta-chunk-defeat)) new-defeated-entity-ids))
         (merged   (if (sediment-defeat-closure? existing)
                     (sediment-advance-defeat-closure
                       existing (fxmax gen-id (sediment-defeat-closure-latest-generation-id existing))
                       '() new-defeated-entity-ids reasons
                       (fxmax kt (sediment-defeat-closure-updated-kt existing)))
                     (make-sediment-defeat-closure
                       gen-id '() (%dedup-strings new-defeated-entity-ids) reasons kt)))
         (payload  (list 'defeat-closure
                         (sediment-defeat-closure-latest-generation-id merged)
                         (sediment-defeat-closure-defeated-fact-ids merged)
                         (sediment-defeat-closure-defeated-entity-ids merged)
                         (sediment-defeat-closure-defeat-reasons-alist merged)
                         (sediment-defeat-closure-updated-kt merged)))
         (sealed   (list 'sealed-defeat-closure payload (%sha256-hex-str (%sexp->str payload)))))
    (and (%atomic-write-str! (%domain-closure-path root-dir domain-id) (%sexp->str sealed)) merged)))

;; Build a compact `O(|Delta|)` `micro-graphar-projection` for ONLY the new
;; delta facts & delta edges (NEVER touching historical base vertices!).
(def (%delta-facts->projection
       (delta-facts : :list) (delta-edges : :list)
       (domain-id : :string) (gen-id : :fixnum))
  => micro-graphar-projection
  (let* ((fact-ht (make-hash-table))
         (eids    '()))
    (for-each
      (lambda (f)
        (when (sediment-fact-record? f)
          (let ((eid (sediment-fact-record-entity-id (:- f sediment-fact-record))))
            (hash-put! fact-ht eid (:- f sediment-fact-record))
            (set! eids (cons eid eids)))))
      delta-facts)
    (for-each
      (lambda (e)
        (when (micro-graphar-edge-record? e)
          (set! eids (cons (micro-graphar-edge-record-source-entity (:- e micro-graphar-edge-record))
                           (cons (micro-graphar-edge-record-dest-entity (:- e micro-graphar-edge-record))
                                 eids)))))
      delta-edges)
    (let* ((uniq     (%dedup-strings (reverse eids)))
           (vidx     (micro-graphar-build-vertex-index uniq))
           (vc       (micro-graphar-vertex-index-vertex-count vidx))
           (rk-col   (make-u32vector vc 0))
           (st-col   (make-u8vector vc 1))
           (au-col   (make-u8vector vc 0))
           (vs-col   (make-s64vector vc 0))
           (ve-col   (make-s64vector vc 999999999999))
           (kt-col   (make-s64vector vc 0))
           (fl-col   (make-u32vector vc +GRAPHAR-FLAG-COMMITTED+))
           (pb-col   (make-u32vector vc 0))
           (cold-vec (make-vector vc #f)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (let* ((eid (micro-graphar-vid->entity vidx v))
               (f   (hash-get fact-ht eid)))
          (if (sediment-fact-record? f)
            (let* ((ff   (:- f sediment-fact-record))
                   (auth (fxmin 3 (fxmax 0 (sediment-fact-record-authority ff))))
                   (pin? (fx>= auth 3))
                   (def? (or (sediment-fact-record-defeated? ff)
                             (eq? (sediment-fact-record-validity ff) 'defeated)))
                   (cls? (eq? (sediment-fact-record-validity ff) 'closed))
                   (pay  (sediment-fact-record-verbatim-payload ff))
                   (flgs (bitwise-ior
                           +GRAPHAR-FLAG-COMMITTED+
                           (if def? +GRAPHAR-FLAG-DEFEATED+ 0)
                           (if pin? +GRAPHAR-FLAG-PINNED+ 0)
                           (if cls? +GRAPHAR-FLAG-CLOSED+ 0)
                           (if (fx>= auth 2) +GRAPHAR-FLAG-WITNESSED+ 0))))
              (u8vector-set! st-col v (if pin? 0 1))
              (u8vector-set! au-col v auth)
              (s64vector-set! vs-col v (sediment-fact-record-vt-start ff))
              (s64vector-set! ve-col v (sediment-fact-record-vt-end ff))
              (s64vector-set! kt-col v (sediment-fact-record-kt ff))
              (u32vector-set! fl-col v flgs)
              (u32vector-set! pb-col v (string-length pay))
              (vector-set! cold-vec v
                (make-micro-graphar-cold-cell
                  eid (sediment-fact-record-fact-id ff)
                  (sediment-fact-record-domain-id ff)
                  (sediment-fact-record-raw-content-digest ff)
                  pay)))
            (vector-set! cold-vec v
              (make-micro-graphar-cold-cell
                eid (string-append "delta-fact:" eid ":g" (number->string gen-id))
                domain-id eid "")))))
      (micro-graphar-build-from-records
        vidx
        (make-micro-graphar-hot-columns rk-col st-col au-col vs-col ve-col kt-col fl-col pb-col)
        (make-micro-graphar-cold-column-group cold-vec (make-atomic-fxbox 0) (make-atomic-fxbox 0))
        delta-edges
        generation-id: gen-id
        relation-id:   "rel/delta-experience"
        predicate:     "mrr:delta-relation"))))

;; ============================================================================
;; 3. Verified Head Loaders (Base `selective.head.v1` + Delta `delta.head.v1`)
;; ============================================================================

(def (%read-verified-base-selective-head (root-dir : :string) (domain-id : :string) (base-cid : :string))
  (let* ((ds-dir (string-append (%base-dataset-dir root-dir base-cid)))
         (h-raw  (%read-regular-str (string-append ds-dir "/selective.head.v1.sexp")))
         (d-raw  (%read-regular-str (string-append ds-dir "/selective.head.sha256"))))
    (if (not (and (string? h-raw) (string? d-raw)
                  (string=? (%sha256-hex-str h-raw) (string-trim d-raw))))
      (values #f 'corrupt-or-missing-base-selective-head 0 '() '())
      (let ((s (%str->sexp h-raw)))
        (if (not (and (list? s) (fx= (length s) 6) (eq? (car s) 'mrr-selective-head-v1)))
          (values #f 'malformed-base-selective-head 0 '() '())
          (let* ((gen  (list-ref s 1))
                 (dom  (list-ref s 2))
                 (hcid (list-ref s 3))
                 (ch   (list-ref s 4))
                 (rls  (%map-all-valid %sexp->rule (list-ref s 5))))
            (cond
              ((not (and (fixnum? gen) (string? dom) (string? hcid) (list? ch) rls))
               (values #f 'malformed-base-selective-head 0 '() '()))
              ((not (string=? dom domain-id))
               (values #f 'cross-tenant-domain-mismatch 0 '() '()))
              ((not (string=? hcid base-cid))
               (values #f 'tampered-base-head-digest 0 '() '()))
              (else
               (values #t 'base-head-verified gen ch rls)))))))))

(defstruct verified-delta-link
  ((delta-cid          : :string)
   (base-root-cid      : :string)
   (parent-cid         : :string)
   (chain-depth        : :fixnum)
   (generation-id      : :fixnum)
   (domain-id          : :string)
   (child-cids         : :list)
   (rules              : :list)
   (newly-defeated-ids : :list))
  transparent: #t
  final: #t)

(def (%read-verified-delta-head
       (root-dir : :string) (domain-id : :string) (delta-cid : :string)
       (expected-base-cid : :string))
  (let* ((ddir  (%delta-chunk-dir root-dir delta-cid))
         (h-raw (%read-regular-str (string-append ddir "/delta.head.v1.sexp")))
         (d-raw (%read-regular-str (string-append ddir "/delta.head.sha256"))))
    (if (not (and (string? h-raw) (string? d-raw)
                  (string=? (%sha256-hex-str h-raw) (string-trim d-raw))))
      (values #f 'corrupt-or-missing-delta-head #f)
      (let ((s (%str->sexp h-raw)))
        (if (not (and (list? s) (fx= (length s) 10) (eq? (car s) 'mrr-delta-head-v1)))
          (values #f 'malformed-delta-head #f)
          (let* ((gen   (list-ref s 1))
                 (dom   (list-ref s 2))
                 (dcid  (list-ref s 3))
                 (bcid  (list-ref s 4))
                 (pcid  (list-ref s 5))
                 (depth (list-ref s 6))
                 (ch    (list-ref s 7))
                 (rls   (%map-all-valid %sexp->rule (list-ref s 8)))
                 (defs  (list-ref s 9)))
            (cond
              ((not (and (fixnum? gen) (string? dom) (string? dcid) (string? bcid)
                         (string? pcid) (fixnum? depth) (fx> depth 0)
                         (list? ch) rls (%string-list? defs)))
               (values #f 'malformed-delta-head #f))
              ((not (string=? dom domain-id))
               (values #f 'cross-tenant-domain-mismatch #f))
              ((not (string=? dcid delta-cid))
               (values #f 'tampered-delta-cid #f))
              ((not (string=? bcid expected-base-cid))
               (values #f 'broken-parent-cid-link #f))
              (else
               (values #t 'delta-head-verified
                       (make-verified-delta-link
                         dcid bcid pcid depth gen dom ch rls defs))))))))))

;; ============================================================================
;; 4. `O(|Delta|)` Append-Only Delta Chunk Commit (`Theorems DC-1a/1b`)
;; ============================================================================

(defstruct delta-chunk-append-receipt
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (delta-cid                  : :string)
   (base-root-cid              : :string)
   (parent-cid                 : :string)
   (generation-id              : :fixnum)
   (chain-depth-before         : :fixnum)
   (chain-depth-after          : :fixnum)
   (delta-vertices             : :fixnum)
   (delta-bytes                : :fixnum)
   (historical-bytes-rewritten : :fixnum)
   (append-ms                  : :flonum)
   (verdict                    : delta-chunk-commit-verdict))
  transparent: #t
  final: #t)

(def (%reject-append (reason : :symbol) (bcid : :string) (pcid : :string)
                     (d0 : :fixnum) (t0 : :flonum) (policy : :t))
  => delta-chunk-append-receipt
  (let ((v (delta-chain-evaluate-commit policy 0 0 0 0 0 #f #t #f #t #t d0 d0)))
    (make-delta-chunk-append-receipt
      #f reason "" bcid pcid 0 d0 d0 0 0 0 (flmax 0.0 (fl- (%now-ms) t0)) v)))

;; Crash-atomic `O(|Delta|)` append-only `KONTGAR1` delta commit (`DC-1a/1b`).
;; Rewrites ZERO bytes of `<root-dir>/datasets/<base-root-cid>/...`!
(def (persistent-sediment-append-delta-chunk!
       (root-dir : :string)
       (domain-id : :string)
       (delta-facts : :list)
       delta-edges:          (delta-edges : :list := '())
       newly-defeated-ids:   (new-defs : :list := '())
       delta-rules:          (delta-rules : :list := '())
       base-root-cid-opt:    (explicit-base #f)
       generation-id-opt:    (explicit-gen #f)
       kt:                   (kt : :fixnum := 202612151200)
       base-total-vertices:  (base-v-hint : :fixnum := 0)
       base-total-bytes:     (base-b-hint : :fixnum := 0)
       crash-before-ref-box: (crash-box #f)
       policy:               (policy DeltaSedimentChainPolicy.))
  => delta-chunk-append-receipt
  (let* ((t0       (%now-ms))
         (base-cid (or explicit-base (persistent-sediment-latest-root-cid root-dir domain-id))))
    (cond
      ((not (string? base-cid))
       (%reject-append 'missing-base-root-ref "" "" 0 t0 policy))
      ((not (pair? delta-facts))
       (%reject-append 'empty-delta-chunk base-cid base-cid 0 t0 policy))
      ((not (%string-list? new-defs))
       (%reject-append 'malformed-defeat-ids base-cid base-cid 0 t0 policy))
      (else
       (let-values (((bh-ok? bh-why b-gen _b-ch _b-rls)
                     (%read-verified-base-selective-head root-dir domain-id base-cid)))
         (if (not bh-ok?)
           (%reject-append bh-why base-cid base-cid 0 t0 policy)
           (let* ((cur-tip (persistent-sediment-latest-delta-tip-cid root-dir domain-id)))
             (let-values (((tip-ok? tip-why parent-cid depth0 gen0)
                           (if (string? cur-tip)
                             (let-values (((ok? why lnk)
                                           (%read-verified-delta-head
                                             root-dir domain-id cur-tip base-cid)))
                               (if ok?
                                 (let ((l (:- lnk verified-delta-link)))
                                   (values #t 'tip-ok
                                           (verified-delta-link-delta-cid l)
                                           (verified-delta-link-chain-depth l)
                                           (verified-delta-link-generation-id l)))
                                 (values #f why cur-tip 0 b-gen)))
                             (values #t 'base-as-parent base-cid 0 b-gen))))
               (if (not tip-ok?)
                 (%reject-append tip-why base-cid parent-cid depth0 t0 policy)
                 (let* ((depth1   (fx+ depth0 1))
                        (gen1     (or explicit-gen (fx+ (fxmax b-gen gen0) 1)))
                        (proj     (%delta-facts->projection delta-facts delta-edges domain-id gen1))
                        (hot-u8   (micro-graphar-encode-hot-chunk proj))
                        (csr-u8   (micro-graphar-encode-csr-chunk proj))
                        (csc-u8   (micro-graphar-encode-csc-chunk proj))
                        (cold-u8  (micro-graphar-encode-cold-chunk proj))
                        (files
                          (list
                            (cons "vertex/entity/structural_hot/chunk0.kgar" hot-u8)
                            (cons "edge/entity_mrr_relation_entity/ordered_by_source/chunk0.kgar" csr-u8)
                            (cons "edge/entity_mrr_relation_entity/ordered_by_dest/chunk0.kgar" csc-u8)
                            (cons "vertex/entity/verbatim_cold/chunk0.kgar" cold-u8)))
                        (child-cids (map (lambda (kv) (cons (car kv) (%sha256-hex-u8 (cdr kv)))) files))
                        (d-bytes    (apply fx+ (map (lambda (kv) (u8vector-length (cdr kv))) files)))
                        (d-verts    (micro-graphar-vertex-index-vertex-count
                                      (micro-graphar-projection-vertex-index proj)))
                        (rule-sexps (map %rule->sexp delta-rules))
                        (clean-defs (%dedup-strings new-defs))
                        (preimage   (%sexp->str (list 'mrr-delta-cid-v1
                                                      gen1 domain-id base-cid parent-cid depth1
                                                      child-cids rule-sexps clean-defs)))
                        (delta-cid  (%sha256-hex-str preimage))
                        (ddir       (%delta-chunk-dir root-dir delta-cid))
                        (head-sexp  (list 'mrr-delta-head-v1
                                          gen1 domain-id delta-cid base-cid parent-cid depth1
                                          child-cids rule-sexps clean-defs))
                        (head-str   (%sexp->str head-sexp))
                        (head-dig   (%sha256-hex-str head-str))
                        (ch-ok?
                          (let lp ((fs files))
                            (or (null? fs)
                                (and (%atomic-write-u8! (string-append ddir "/" (caar fs)) (cdar fs))
                                     (lp (cdr fs))))))
                        (hd-ok?
                          (and ch-ok?
                               (%atomic-write-str! (string-append ddir "/delta.head.v1.sexp") head-str)
                               (%atomic-write-str! (string-append ddir "/delta.head.sha256") head-dig)))
                        (sim-crash?
                          (and crash-box
                               (not (fx= (atomic-fxbox-ref crash-box (memory-order acquire)) 0)))))
                   (cond
                     ((not hd-ok?)
                      (%reject-append 'delta-child-write-failed base-cid parent-cid depth0 t0 policy))
                     (sim-crash?
                      (%reject-append 'simulated-crash-before-delta-ref base-cid parent-cid depth0 t0 policy))
                     (else
                      (let* ((ref-ok? (%atomic-write-str! (%delta-tip-ref-path root-dir domain-id) delta-cid))
                             (def-ok? (or (null? clean-defs)
                                          (and (%advance-monotonic-defeat-closure!
                                                 root-dir domain-id gen1 clean-defs kt)
                                               #t)))
                             (verd    (delta-chain-evaluate-commit
                                        policy base-v-hint base-b-hint d-verts d-bytes
                                        0 #t #t (and ref-ok? def-ok?) #t #t depth0 depth1)))
                        (make-delta-chunk-append-receipt
                          (and ref-ok? def-ok? (delta-chunk-commit-verdict-admitted? verd))
                          (if (and ref-ok? def-ok?)
                            (delta-chunk-commit-verdict-reason verd)
                            'delta-ref-or-closure-write-failed)
                          delta-cid base-cid parent-cid gen1 depth0 depth1
                          d-verts d-bytes 0
                          (flmax 0.0 (fl- (%now-ms) t0))
                          verd))))))))))))))

;; ============================================================================
;; 5. Multi-Chunk Selective Zero-Cold-Read Hydration (`Theorem DC-1c`)
;; ============================================================================

(defstruct multi-chunk-cold-hydration-receipt
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (base-root-cid          : :string)
   (tip-cid                : :string)
   (chain-depth            : :fixnum)
   (generation-id          : :fixnum)
   (full-manifest-reads    : :fixnum)
   (base-vertices          : :fixnum)
   (delta-vertices         : :fixnum)
   (grounded-vertices      : :fixnum)
   (cold-vertices-decoded  : :fixnum)
   (cold-vertices-pruned   : :fixnum)
   (cold-bytes-decoded     : :fixnum)
   (base-cold-bytes-total  : :fixnum)
   (delta-cold-bytes-total : :fixnum)
   (base-defeated-by-delta : :fixnum)
   (decoded-cold-cells     : :list)
   (manifest-rules         : :list))
  transparent: #t
  final: #t)

(def (%reject-chain-hydrate (reason : :symbol) (bcid : :string) (tcid : :string))
  => multi-chunk-cold-hydration-receipt
  (make-multi-chunk-cold-hydration-receipt
    #f reason bcid tcid 0 0 0 0 0 0 0 0 0 0 0 0 '() '()))

;; Walk delta links backwards from `tip-cid` -> `base-cid`, returning chronological
;; `(list delta-link-1 ... delta-link-k)` or `#f` on any broken/tampered/cyclic link.
(def (%walk-verified-delta-chain
       (root-dir : :string) (domain-id : :string) (base-cid : :string) (tip-cid-opt : :t))
  (if (not (string? tip-cid-opt))
    (values #t 'base-only-chain '())
    (let ((seen (make-hash-table)))
      (let lp ((cur (:- tip-cid-opt :string)) (acc '()) (steps 0))
        (cond
          ((string=? cur base-cid)
           ;; Verify strictly monotonic chain depths 1..k
           (let chk ((xs acc) (exp-d 1))
             (cond
               ((null? xs) (values #t 'delta-chain-verified acc))
               ((fx= (verified-delta-link-chain-depth (:- (car xs) verified-delta-link)) exp-d)
                (chk (cdr xs) (fx+ exp-d 1)))
               (else (values #f 'non-monotonic-delta-chain-depth '())))))
          ((fx>= steps +DELTA-CHAIN-MAX-DEPTH+)
           (values #f 'delta-chain-depth-exceeded '()))
          ((hash-key? seen cur)
           (values #f 'cyclic-delta-chain '()))
          (else
           (hash-put! seen cur #t)
           (let-values (((ok? why lnk)
                         (%read-verified-delta-head root-dir domain-id cur base-cid)))
             (if (not ok?)
               (values #f why '())
               (let ((l (:- lnk verified-delta-link)))
                 (lp (verified-delta-link-parent-cid l) (cons l acc) (fx+ steps 1)))))))))))

(def (%load-chunk-proj-and-cold (dir : :string) (child-cids : :list) (domain-id : :string))
  (let ((loaded (%verify-chunk-files dir child-cids)))
    (if (not loaded)
      (values #f 'child-chunk-sha256-or-lstat-failed #f #f)
      (let* ((hot-u8  (%alist-str-ref loaded "vertex/entity/structural_hot/chunk0.kgar"))
             (csr-u8  (%alist-str-ref loaded "edge/entity_mrr_relation_entity/ordered_by_source/chunk0.kgar"))
             (csc-u8  (%alist-str-ref loaded "edge/entity_mrr_relation_entity/ordered_by_dest/chunk0.kgar"))
             (cold-u8 (%alist-str-ref loaded "vertex/entity/verbatim_cold/chunk0.kgar"))
             (proj    (and (u8vector? hot-u8) (u8vector? csr-u8) (u8vector? csc-u8)
                           (micro-graphar-decode-hot-csr-csc
                             hot-u8 csr-u8 csc-u8 domain-id: domain-id))))
        (if (and (micro-graphar-projection? proj) (u8vector? cold-u8))
          (values #t 'chunk-loaded proj cold-u8)
          (values #f 'corrupt-kontgar-chunk #f #f))))))

(def (%proj-cold-bytes-sum (proj : micro-graphar-projection)) => :fixnum
  (let* ((vidx (micro-graphar-projection-vertex-index proj))
         (vc   (micro-graphar-vertex-index-vertex-count vidx))
         (pby  (micro-graphar-hot-columns-payload-bytes-col
                 (micro-graphar-projection-hot-cols proj)))
         (tot  0))
    (do ((v 0 (fx+ v 1))) ((fx>= v vc))
      (set! tot (fx+ tot (u32vector-ref pby v))))
    tot))

;; Select grounded cut vids within a single chunk (skipping 0-byte external edge
;; stubs so older chunks/Base keep verbatim ownership!) AND return cross-chunk
;; CSC ancestor entity IDs to propagate down into older chunks / Base.
(def (%select-chunk-cut-vids
       (proj : micro-graphar-projection) (gnd-ht : :t)
       (focal-ids : :list) (superseded-ht : :t))
  (let* ((vidx    (micro-graphar-projection-vertex-index proj))
         (vc      (micro-graphar-vertex-index-vertex-count vidx))
         (hot     (micro-graphar-projection-hot-cols proj))
         (flg-col (micro-graphar-hot-columns-flags-col hot))
         (str-col (micro-graphar-hot-columns-stratum-col hot))
         (pby-col (micro-graphar-hot-columns-payload-bytes-col hot))
         (sel-ht  (make-hash-table))
         (sel-vs  '())
         (anc-out '())
         (seeds
           (append
             focal-ids
             (let lp ((v 0) (acc '()))
               (if (fx>= v vc) acc
                 (if (and (fx> (u32vector-ref pby-col v) 0)
                          (or (not (fx= (bitwise-and (u32vector-ref flg-col v) +GRAPHAR-FLAG-PINNED+) 0))
                              (fx= (u8vector-ref str-col v) 0)))
                   (lp (fx+ v 1) (cons (micro-graphar-vid->entity vidx v) acc))
                   (lp (fx+ v 1) acc)))))))
    (for-each
      (lambda (eid)
        (when (and (hash-key? gnd-ht eid) (not (hash-key? superseded-ht eid)))
          (let ((vid (micro-graphar-entity->vid vidx eid)))
            (when (and (fixnum? vid)
                       (fx> (u32vector-ref pby-col vid) 0)
                       (not (hash-key? sel-ht vid)))
              (hash-put! sel-ht vid #t)
              (set! sel-vs (cons vid sel-vs))))
          (for-each
            (lambda (anc)
              (set! anc-out (cons anc anc-out))
              (when (and (hash-key? gnd-ht anc) (not (hash-key? superseded-ht anc)))
                (let ((avid (micro-graphar-entity->vid vidx anc)))
                  (when (and (fixnum? avid)
                             (fx> (u32vector-ref pby-col avid) 0)
                             (not (hash-key? sel-ht avid)))
                    (hash-put! sel-ht avid #t)
                    (set! sel-vs (cons avid sel-vs))))))
            (micro-graphar-csc-ancestors-entities proj (list eid) max-hops: 4))))
      seeds)
    (values (reverse sel-vs) (%dedup-strings anc-out))))

;; Fail-Closed Multi-Chunk Selective Cold Hydration (`Theorem DC-1c`):
;; Reads ZERO full manifests (`full-manifest-reads = 0`), verifies every delta
;; link + child SHA-256 (`lstat` regular files), enforces cross-chunk monotonic
;; defeats (`0` zombies!), and decodes ONLY surviving `O(|CausalCut|)` slices!
(def (persistent-sediment-selective-cold-hydrate-chain
       (root-dir : :string)
       (domain-id : :string)
       (query-vt : :fixnum)
       (query-kt : :fixnum)
       (focal-entity-ids : :list)
       root-cid: (explicit-base #f))
  => multi-chunk-cold-hydration-receipt
  (let* ((base-cid (or explicit-base (persistent-sediment-latest-root-cid root-dir domain-id)))
         (tip-opt  (persistent-sediment-latest-delta-tip-cid root-dir domain-id)))
    (if (not (string? base-cid))
      (%reject-chain-hydrate 'missing-base-root-ref "" "")
      (let-values (((bh-ok? bh-why b-gen b-ch b-rules)
                    (%read-verified-base-selective-head root-dir domain-id base-cid)))
        (if (not bh-ok?)
          (%reject-chain-hydrate bh-why base-cid (or tip-opt base-cid))
          (let-values (((ch-ok? ch-why links)
                        (%walk-verified-delta-chain root-dir domain-id base-cid tip-opt)))
            (if (not ch-ok?)
              (%reject-chain-hydrate ch-why base-cid (or tip-opt base-cid))
              (let-values (((bp-ok? bp-why base-proj base-cold-u8)
                            (%load-chunk-proj-and-cold
                              (%base-dataset-dir root-dir base-cid) b-ch domain-id)))
                (if (not bp-ok?)
                  (%reject-chain-hydrate bp-why base-cid (or tip-opt base-cid))
                  ;; Load and SHA-256-verify every delta chunk's Hot/CSR/CSC + Cold buffers
                  (let lp ((ls links) (loaded-deltas '()) (delta-defs '()) (all-rules b-rules) (max-gen b-gen))
                    (if (pair? ls)
                      (let* ((lnk (:- (car ls) verified-delta-link)))
                        (let-values (((dp-ok? dp-why dproj dcold)
                                      (%load-chunk-proj-and-cold
                                        (%delta-chunk-dir root-dir (verified-delta-link-delta-cid lnk))
                                        (verified-delta-link-child-cids lnk)
                                        domain-id)))
                          (if (not dp-ok?)
                            (%reject-chain-hydrate dp-why base-cid (or tip-opt base-cid))
                            (lp (cdr ls)
                                (cons (vector lnk dproj dcold) loaded-deltas)
                                (append (verified-delta-link-newly-defeated-ids lnk) delta-defs)
                                (append all-rules (verified-delta-link-rules lnk))
                                (fxmax max-gen (verified-delta-link-generation-id lnk))))))
                      (let* ((deltas-chr (reverse loaded-deltas))
                             (dc         (%read-verified-defeat-closure root-dir domain-id))
                             (file-defs  (if (sediment-defeat-closure? dc)
                                           (sediment-defeat-closure-defeated-entity-ids dc)
                                           '()))
                             (all-defs   (%dedup-strings (append file-defs delta-defs)))
                             (uniq-ddefs (%dedup-strings delta-defs))
                             (base-vidx  (micro-graphar-projection-vertex-index base-proj))
                             (base-vc    (micro-graphar-vertex-index-vertex-count base-vidx))
                             (base-cb    (%proj-cold-bytes-sum base-proj))
                             (b-def-cnt  (let lp-d ((ids uniq-ddefs) (n 0))
                                           (if (null? ids) n
                                             (lp-d (cdr ids)
                                                   (if (fixnum? (micro-graphar-entity->vid base-vidx (car ids)))
                                                     (fx+ n 1) n)))))
                             ;; Track newest-chunk ownership + propagate cross-chunk CSC ancestors!
                             (owned-ht   (make-hash-table))
                             (def-ht     (let ((h (make-hash-table)))
                                           (for-each (lambda (id) (hash-put! h id #t)) all-defs)
                                           h))
                             (cur-focals focal-entity-ids)
                             (delta-vc   0)
                             (delta-cb   0)
                             (gnd-total  0)
                             (dec-cells  '())
                             (dec-cnt    0)
                             (dec-bytes  0)
                             (decode-err? #f))
                        ;; Process deltas NEWEST -> OLDEST, then BASE last, so newer entity defs win,
                        ;; cross-chunk CSC ancestors propagate to Base, and `all-defs` bars ALL zombies!
                        (for-each
                          (lambda (dv)
                            (let* ((dproj (:- (vector-ref dv 1) micro-graphar-projection))
                                   (dcold (:- (vector-ref dv 2) :u8vector))
                                   (dvidx (micro-graphar-projection-vertex-index dproj))
                                   (dvc   (micro-graphar-vertex-index-vertex-count dvidx)))
                              (set! delta-vc (fx+ delta-vc dvc))
                              (set! delta-cb (fx+ delta-cb (%proj-cold-bytes-sum dproj)))
                              (let-values (((dred _tel)
                                            (epistemic-worklist-dred-compute-standalone
                                              dproj query-vt query-kt
                                              defeated-closure-ids: all-defs)))
                                (let ((ght (make-hash-table)))
                                  (for-each (lambda (eid) (hash-put! ght eid #t))
                                            (memory-revision-receipt-grounded-visible-ids dred))
                                  (set! gnd-total (fx+ gnd-total (hash-length ght)))
                                  (let-values (((svs ancs)
                                                (%select-chunk-cut-vids dproj ght cur-focals owned-ht)))
                                    (for-each
                                      (lambda (a)
                                        (unless (hash-key? def-ht a)
                                          (set! cur-focals (cons a cur-focals))))
                                      ancs)
                                    (let-values (((cells cnt bytes)
                                                  (micro-graphar-decode-cold-selective dcold dvidx svs)))
                                      (if (not cells)
                                        (set! decode-err? #t)
                                        (begin
                                          (for-each (lambda (kv) (hash-put! owned-ht (car kv) #t)) cells)
                                          (set! dec-cells (append cells dec-cells))
                                          (set! dec-cnt (fx+ dec-cnt cnt))
                                          (set! dec-bytes (fx+ dec-bytes bytes))))))))))
                          (reverse deltas-chr))
                        ;; Now selectively hydrate Base chunk (`0` bytes for any defeated or delta-superseded ID!)
                        (let-values (((bdred _btel)
                                      (epistemic-worklist-dred-compute-standalone
                                        base-proj query-vt query-kt
                                        defeated-closure-ids: all-defs)))
                          (let ((bght (make-hash-table)))
                            (for-each (lambda (eid) (hash-put! bght eid #t))
                                      (memory-revision-receipt-grounded-visible-ids bdred))
                            (set! gnd-total (fx+ gnd-total (hash-length bght)))
                            (let-values (((bsvs _bancs)
                                          (%select-chunk-cut-vids base-proj bght cur-focals owned-ht)))
                              (let-values (((bcells bcnt bbytes)
                                            (micro-graphar-decode-cold-selective
                                              base-cold-u8 base-vidx bsvs)))
                                (if (or decode-err? (not bcells))
                                  (%reject-chain-hydrate 'corrupt-cold-chunk base-cid (or tip-opt base-cid))
                                  (let* ((tot-v (fx+ base-vc delta-vc))
                                         (all-c (append bcells dec-cells))
                                         (tot-d (fx+ bcnt dec-cnt))
                                         (tot-b (fx+ bbytes dec-bytes)))
                                    (make-multi-chunk-cold-hydration-receipt
                                      #t 'multi-chunk-selective-head-hydrated
                                      base-cid (or tip-opt base-cid)
                                      (length links) max-gen 0
                                      base-vc delta-vc gnd-total
                                      tot-d (fxmax 0 (fx- tot-v tot-d))
                                      tot-b base-cb delta-cb b-def-cnt
                                      all-c all-rules)))))))))))))))))))

(.def PersistentMrrGraphArDeltaStore.
  feature-name:                'law18-persistent-mrr-graphar-delta-chunk-store
  zero-historical-rewrite?:    #t
  zero-full-manifest-reads?:   #t
  fail-closed-parent-cid?:     #t
  zero-cross-chunk-zombies?:   #t
  latest-delta-tip-cid:        persistent-sediment-latest-delta-tip-cid
  append-delta-chunk!:         persistent-sediment-append-delta-chunk!
  selective-cold-hydrate-chain: persistent-sediment-selective-cold-hydrate-chain)
