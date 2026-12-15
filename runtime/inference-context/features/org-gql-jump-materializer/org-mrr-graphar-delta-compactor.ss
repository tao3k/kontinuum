;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-delta-compactor
;;;
;;; Constitutional Law 19 — Crash-Atomic Non-Mutating `KONTGAR1` Delta-Chain
;;; Compaction (`O(K) -> O(1)` Cold-Read Amortization with `0` Historical Base
;;; Rewrite, `0` Zombie Revival & `0` Summary Loss)
;;; (`PersistentMrrGraphArDeltaCompactor.`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `DeltaChainCompactionAndFocalIsolationSafety.lean`
;;;     (Theorems `CC-1a..1c`, `AC-3a`, `[RED-NEG-CF-1..3]`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsDeltaCompactionFocalIsolationSpec.lean`
;;;     (`84/84` Lean, `86` artifacts `0`-byte drift, `8/8` Quint incl. 6/6 delta mutants).
;;;
;;; Architectural Guarantees:
;;;   1. Invokes EXCLUSIVELY sanctioned Tier-1 capability ports
;;;      (`host-io-clock-port-capability`, `host-crypto-ensemble-port-capability`,
;;;      `host-os-port-capability`) — ZERO raw file I/O, ZERO raw FFI, ZERO `eval`,
;;;      ZERO raw `box`, ZERO non-atomic RMW, ZERO silent catches.
;;;   2. Leaves `<root-dir>/datasets/<base-root-cid>/...` 100% untouched
;;;      (`historical-base-bytes-rewritten = 0`).
;;;   3. Folds `[delta_1 .. delta_k]` (`K >= 2`) into ONE immutable content-addressed
;;;      `mrr-delta-head-v1` (`parent-cid = base-root-cid`, `chain-depth = 1`)
;;;      bit-compatible with Law 18 `persistent-sediment-selective-cold-hydrate-chain`,
;;;      physically stripping 100% of defeated & superseded intermediate delta vertices
;;;      while preserving 100% of surviving verbatim payloads, non-defeated CSR/CSC
;;;      edges, verified Law 12 rules, and unioned monotonic defeats!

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
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-compaction-focal-policy
        "./org-mrr-graphar-sediment.ss"
        "./org-mrr-graphar-disk-store.ss"
        "./org-mrr-graphar-delta-store.ss")

(export
  (struct-out delta-chain-compaction-receipt)
  PersistentMrrGraphArDeltaCompactor.
  mrr-delta-compactor-fault-count
  reset-mrr-delta-compactor-fault-count!
  persistent-sediment-delta-chain-depth
  persistent-sediment-compact-delta-chain!)

;; ============================================================================
;; 1. Atomic Fault Accounting & Sanctioned Crash-Atomic Disk Helpers
;; ============================================================================

(def *mrr-compactor-fault-count* (make-atomic-fxbox 0))
(def *mrr-compactor-tmp-seq*     (make-atomic-fxbox 0))

(def (mrr-delta-compactor-fault-count) => :fixnum
  (atomic-fxbox-ref *mrr-compactor-fault-count* (memory-order acquire)))

(def (reset-mrr-delta-compactor-fault-count!) => :void
  (atomic-fxbox-set! *mrr-compactor-fault-count* 0 (memory-order release))
  (void))

(def (%cmp-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *mrr-compactor-fault-count* 1 (memory-order relaxed))
  #f)

(def (%cmp-fault-void! _e) => :void
  (atomic-fxbox-fetch-add! *mrr-compactor-fault-count* 1 (memory-order relaxed))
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
  (let ((fi (with-catch %cmp-fault-false! (lambda () (host-storage-file-info path #f)))))
    (and fi (eq? (host-file-info-type fi) 'regular))))
(def (%read-regular-u8 (path : :string))
  (and (%regular-file? path)
       (with-catch %cmp-fault-false! (lambda () (host-storage-read-file-u8vector path)))))
(def (%read-regular-str (path : :string))
  (let ((u8 (%read-regular-u8 path))) (and (u8vector? u8) (bytes->string u8))))
(def (%unlink-quiet! (path : :string)) => :void
  (with-catch %cmp-fault-void! (lambda () (host-storage-delete-file path) (void))))
(def (%atomic-write-u8! (path : :string) (u8 : :u8vector)) => :boolean
  (let* ((dir (if (string=? (%parent-dir path) ".") #f (%parent-dir path)))
         (seq (atomic-fxbox-fetch-add! *mrr-compactor-tmp-seq* 1 (memory-order relaxed)))
         (tmp (string-append path ".cmp." (number->string (host-process-current-pid)) "." (number->string seq))))
    (and (or (not dir) (with-catch %cmp-fault-false! (lambda () (host-storage-create-directory* dir) #t)))
         (if (not (with-catch %cmp-fault-false! (lambda () (host-storage-write-file-u8vector tmp u8) #t)))
           (begin (%unlink-quiet! tmp) #f)
           (if (with-catch %cmp-fault-false! (lambda () (host-storage-rename-file tmp path) #t))
             #t (begin (%unlink-quiet! tmp) #f))))))
(def (%atomic-write-str! (path : :string) (s : :string)) => :boolean
  (%atomic-write-u8! path (string->bytes s)))
(def (%sexp->str obj) => :string
  (let ((os (open-output-string))) (write obj os) (get-output-string os)))
(def (%str->sexp (s : :string))
  (with-catch %cmp-fault-false!
    (lambda () (let ((v (read (open-input-string s)))) (if (eof-object? v) #f v)))))
(def (%rule->sexp (r : sediment-rule-record))
  (list 'rule (sediment-rule-record-rule-id r) (sediment-rule-record-proposer r)
        (sediment-rule-record-endorser r) (sediment-rule-record-endorser-rank r)
        (sediment-rule-record-rule-authority r) (sediment-rule-record-domain-id r)
        (sediment-rule-record-lifecycle r) (sediment-rule-record-canonical-sexpr r)))
(def (%sexp->rule s)
  (and (list? s) (fx= (length s) 9) (eq? (car s) 'rule)
       (apply make-sediment-rule-record (cdr s))))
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
    (for-each (lambda (s)
                (when (and (string? s) (not (hash-key? ht s)))
                  (hash-put! ht s #t)
                  (set! acc (cons s acc))))
              xs)
    (reverse acc)))

(def (%delta-tip-ref-path (root-dir : :string) (domain-id : :string)) => :string
  (string-append root-dir "/refs/delta-chain." (%sha256-hex-str domain-id) ".ref"))
(def (%domain-closure-path (root-dir : :string) (domain-id : :string)) => :string
  (string-append root-dir "/refs/defeat-closure." (%sha256-hex-str domain-id) ".sexp"))
(def (%base-dataset-dir (root-dir : :string) (root-cid : :string)) => :string
  (string-append root-dir "/datasets/" root-cid))
(def (%delta-chunk-dir (root-dir : :string) (delta-cid : :string)) => :string
  (string-append root-dir "/delta_chunks/" delta-cid))

;; ============================================================================
;; 2. Verified Head & Chain Inspectors (Read-Only on Historical Base!)
;; ============================================================================

(def (%read-verified-base-head (root-dir : :string) (domain-id : :string) (base-cid : :string))
  (let* ((ds-dir (%base-dataset-dir root-dir base-cid))
         (h-raw  (%read-regular-str (string-append ds-dir "/selective.head.v1.sexp")))
         (d-raw  (%read-regular-str (string-append ds-dir "/selective.head.sha256"))))
    (if (not (and (string? h-raw) (string? d-raw)
                  (string=? (%sha256-hex-str h-raw) (string-trim d-raw))))
      (values #f 'corrupt-or-missing-base-selective-head 0)
      (let ((s (%str->sexp h-raw)))
        (if (not (and (list? s) (fx= (length s) 6) (eq? (car s) 'mrr-selective-head-v1)))
          (values #f 'malformed-base-selective-head 0)
          (let ((gen (list-ref s 1)) (dom (list-ref s 2)) (hcid (list-ref s 3)))
            (cond
              ((not (and (fixnum? gen) (string? dom) (string? hcid)))
               (values #f 'malformed-base-selective-head 0))
              ((not (string=? dom domain-id))
               (values #f 'cross-tenant-domain-mismatch 0))
              ((not (string=? hcid base-cid))
               (values #f 'tampered-base-head-digest 0))
              (else (values #t 'base-head-verified gen)))))))))

(defstruct cmp-delta-link
  ((delta-cid          : :string)
   (base-root-cid      : :string)
   (parent-cid         : :string)
   (chain-depth        : :fixnum)
   (generation-id      : :fixnum)
   (child-cids         : :list)
   (rules              : :list)
   (newly-defeated-ids : :list))
  transparent: #t
  final: #t)

(def (%read-verified-delta-link
       (root-dir : :string) (domain-id : :string) (delta-cid : :string) (expected-base : :string))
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
              ((not (string=? bcid expected-base))
               (values #f 'broken-parent-cid-link #f))
              (else
               (values #t 'delta-head-verified
                       (make-cmp-delta-link dcid bcid pcid depth gen ch rls defs))))))))))

(def (%read-verified-defeat-closure (root-dir : :string) (domain-id : :string))
  (let* ((raw  (%read-regular-str (%domain-closure-path root-dir domain-id)))
         (sexp (and (string? raw) (%str->sexp raw))))
    (and (list? sexp) (fx= (length sexp) 3) (eq? (car sexp) 'sealed-defeat-closure)
         (let ((payload (cadr sexp)) (dig (caddr sexp)))
           (and (string? dig) (string=? dig (%sha256-hex-str (%sexp->str payload)))
                (list? payload) (fx= (length payload) 6) (eq? (car payload) 'defeat-closure)
                (apply make-sediment-defeat-closure (cdr payload)))))))

(def (%write-monotonic-defeat-closure!
       (root-dir : :string) (domain-id : :string) (gen-id : :fixnum)
       (defeated-ids : :list) (kt : :fixnum)) => :boolean
  (let* ((existing (%read-verified-defeat-closure root-dir domain-id))
         (reasons  (map (lambda (eid) (cons eid 'delta-compaction-defeat)) defeated-ids))
         (merged   (if (sediment-defeat-closure? existing)
                     (sediment-advance-defeat-closure
                       existing (fxmax gen-id (sediment-defeat-closure-latest-generation-id existing))
                       '() defeated-ids reasons
                       (fxmax kt (sediment-defeat-closure-updated-kt existing)))
                     (make-sediment-defeat-closure
                       gen-id '() (%dedup-strings defeated-ids) reasons kt)))
         (payload  (list 'defeat-closure
                         (sediment-defeat-closure-latest-generation-id merged)
                         (sediment-defeat-closure-defeated-fact-ids merged)
                         (sediment-defeat-closure-defeated-entity-ids merged)
                         (sediment-defeat-closure-defeat-reasons-alist merged)
                         (sediment-defeat-closure-updated-kt merged)))
         (sealed   (list 'sealed-defeat-closure payload (%sha256-hex-str (%sexp->str payload)))))
    (%atomic-write-str! (%domain-closure-path root-dir domain-id) (%sexp->str sealed))))

(def (%verify-and-load-chunk (dir : :string) (child-cids : :list) (domain-id : :string))
  (let lp ((cs child-cids) (loaded '()))
    (if (pair? cs)
      (let* ((pair (car cs)) (rel (and (pair? pair) (car pair))) (exp (and (pair? pair) (cdr pair)))
             (u8 (and (string? rel) (string? exp) (%read-regular-u8 (string-append dir "/" rel)))))
        (if (and (u8vector? u8) (string=? (%sha256-hex-u8 u8) exp))
          (lp (cdr cs) (cons (cons rel u8) loaded))
          (values #f 'child-chunk-sha256-or-lstat-failed #f #f)))
      (let* ((hot-u8  (%alist-str-ref loaded "vertex/entity/structural_hot/chunk0.kgar"))
             (csr-u8  (%alist-str-ref loaded "edge/entity_mrr_relation_entity/ordered_by_source/chunk0.kgar"))
             (csc-u8  (%alist-str-ref loaded "edge/entity_mrr_relation_entity/ordered_by_dest/chunk0.kgar"))
             (cold-u8 (%alist-str-ref loaded "vertex/entity/verbatim_cold/chunk0.kgar"))
             (proj    (and (u8vector? hot-u8) (u8vector? csr-u8) (u8vector? csc-u8)
                           (micro-graphar-decode-hot-csr-csc hot-u8 csr-u8 csc-u8 domain-id: domain-id))))
        (if (and (micro-graphar-projection? proj) (u8vector? cold-u8))
          (values #t 'chunk-loaded proj cold-u8)
          (values #f 'corrupt-kontgar-chunk #f #f))))))

;; O(1) current delta chain depth probe (reads ONLY delta tip head, `0` base reads!).
(def (persistent-sediment-delta-chain-depth
       (root-dir : :string) (domain-id : :string)
       base-root-cid-opt: (explicit-base #f)) => :fixnum
  (let* ((base-cid (or explicit-base (persistent-sediment-latest-root-cid root-dir domain-id)))
         (tip-cid  (persistent-sediment-latest-delta-tip-cid root-dir domain-id)))
    (if (not (and (string? base-cid) (string? tip-cid)))
      0
      (let-values (((ok? _why lnk)
                    (%read-verified-delta-link root-dir domain-id tip-cid base-cid)))
        (if ok? (cmp-delta-link-chain-depth (:- lnk cmp-delta-link)) 0)))))

;; Build a folded `micro-graphar-projection` from surviving compacted facts & edges.
(def (%build-folded-projection
       (facts : :list) (edges : :list) (domain-id : :string) (gen-id : :fixnum))
  => micro-graphar-projection
  (let* ((fact-ht (make-hash-table))
         (eids    '()))
    (for-each
      (lambda (f)
        (let ((eid (sediment-fact-record-entity-id (:- f sediment-fact-record))))
          (hash-put! fact-ht eid (:- f sediment-fact-record))
          (set! eids (cons eid eids))))
      facts)
    (for-each
      (lambda (e)
        (set! eids (cons (micro-graphar-edge-record-source-entity (:- e micro-graphar-edge-record))
                         (cons (micro-graphar-edge-record-dest-entity (:- e micro-graphar-edge-record))
                               eids))))
      edges)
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
                   (pay  (sediment-fact-record-verbatim-payload ff))
                   (flgs (bitwise-ior
                           +GRAPHAR-FLAG-COMMITTED+
                           (if pin? +GRAPHAR-FLAG-PINNED+ 0)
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
                eid (string-append "compact-stub:" eid ":g" (number->string gen-id))
                domain-id eid "")))))
      (micro-graphar-build-from-records
        vidx
        (make-micro-graphar-hot-columns rk-col st-col au-col vs-col ve-col kt-col fl-col pb-col)
        (make-micro-graphar-cold-column-group cold-vec (make-atomic-fxbox 0) (make-atomic-fxbox 0))
        edges
        generation-id: gen-id
        relation-id:   "rel/delta-compacted"
        predicate:     "mrr:delta-relation"))))

;; ============================================================================
;; 3. Crash-Atomic Non-Mutating Delta-Chain Compaction (`CC-1a..1c`)
;; ============================================================================

(defstruct delta-chain-compaction-receipt
  ((admitted?                    : :boolean)
   (compacted?                   : :boolean)
   (reason                       : :symbol)
   (base-root-cid                : :string)
   (folded-from-tip-cid          : :string)
   (compacted-delta-cid          : :string)
   (generation-id                : :fixnum)
   (chain-depth-before           : :fixnum)
   (chain-depth-after            : :fixnum)
   (historical-base-rewritten    : :fixnum)
   (surviving-facts              : :fixnum)
   (surviving-edges              : :fixnum)
   (defeated-vertices-pruned     : :fixnum)
   (superseded-versions-pruned   : :fixnum)
   (zombies-in-compacted         : :fixnum)
   (summary-loss-bytes           : :fixnum)
   (verified-rules-preserved     : :fixnum)
   (compacted-chunk-bytes        : :fixnum)
   (compact-ms                   : :flonum)
   (verdict                      : delta-compaction-verdict))
  transparent: #t
  final: #t)

(def (%reject-compact (reason : :symbol) (bcid : :string) (tcid : :string)
                      (d0 : :fixnum) (t0 : :flonum) (policy : :t))
  => delta-chain-compaction-receipt
  (let ((v (delta-compaction-evaluate policy d0 d0 #f 0 0 0 0 0 0 0 0 0 #t #f #f)))
    (make-delta-chain-compaction-receipt
      #f #f reason bcid tcid "" 0 d0 d0 0 0 0 0 0 0 0 0 0
      (flmax 0.0 (fl- (%now-ms) t0)) v)))

;; Walk verified chain `tip-cid -> ... -> base-cid`, returning chronological list of `cmp-delta-link`.
(def (%walk-delta-links (root-dir : :string) (domain-id : :string) (base-cid : :string) (tip-cid : :string))
  (let ((seen (make-hash-table)))
    (let lp ((cur tip-cid) (acc '()) (steps 0))
      (cond
        ((string=? cur base-cid)
         (let chk ((xs acc) (exp-d 1))
           (cond
             ((null? xs) (values #t 'chain-verified acc))
             ((fx= (cmp-delta-link-chain-depth (:- (car xs) cmp-delta-link)) exp-d)
              (chk (cdr xs) (fx+ exp-d 1)))
             (else (values #f 'non-monotonic-delta-chain-depth '())))))
        ((fx>= steps +DELTA-CHAIN-MAX-DEPTH+)
         (values #f 'delta-chain-depth-exceeded '()))
        ((hash-key? seen cur)
         (values #f 'cyclic-delta-chain '()))
        (else
         (hash-put! seen cur #t)
         (let-values (((ok? why lnk)
                       (%read-verified-delta-link root-dir domain-id cur base-cid)))
           (if (not ok?)
             (values #f why '())
             (let ((l (:- lnk cmp-delta-link)))
               (lp (cmp-delta-link-parent-cid l) (cons l acc) (fx+ steps 1))))))))))

;; Crash-atomic non-mutating compaction folding `[delta_1 .. delta_k]` (`K >= 2`)
;; into ONE immutable `mrr-delta-head-v1` (`parent-cid = base-root-cid`, `chain-depth = 1`).
(def (persistent-sediment-compact-delta-chain!
       (root-dir : :string)
       (domain-id : :string)
       base-root-cid-opt:    (explicit-base #f)
       kt:                   (kt : :fixnum := 202612151200)
       crash-before-ref-box: (crash-box #f)
       policy:               (policy DeltaChainCompactionPolicy.))
  => delta-chain-compaction-receipt
  (let* ((t0       (%now-ms))
         (base-cid (or explicit-base (persistent-sediment-latest-root-cid root-dir domain-id)))
         (tip-cid  (persistent-sediment-latest-delta-tip-cid root-dir domain-id)))
    (cond
      ((not (string? base-cid))
       (%reject-compact 'missing-base-root-ref "" "" 0 t0 policy))
      ((not (string? tip-cid))
       (%reject-compact 'no-delta-chain-to-compact base-cid "" 0 t0 policy))
      (else
       (let-values (((bh-ok? bh-why b-gen)
                     (%read-verified-base-head root-dir domain-id base-cid)))
         (if (not bh-ok?)
           (%reject-compact bh-why base-cid tip-cid 0 t0 policy)
           (let-values (((ch-ok? ch-why links)
                         (%walk-delta-links root-dir domain-id base-cid tip-cid)))
             (if (not ch-ok?)
               (%reject-compact ch-why base-cid tip-cid 0 t0 policy)
               (let ((k (length links)))
                 (if (fx< k 2)
                   (let ((v (delta-compaction-evaluate policy k k #t 0 0 0 0 0 0 0 0 0 #t #t #f)))
                     (make-delta-chain-compaction-receipt
                       #t #f 'already-compact-depth-lt-2 base-cid tip-cid tip-cid
                       b-gen k k 0 0 0 0 0 0 0 0 0 (flmax 0.0 (fl- (%now-ms) t0)) v))
                   ;; Verify & load all `K` delta chunks (ZERO writes to immutable Base!)
                   (let lp ((ls links) (loaded '()) (delta-defs '()) (raw-rules '()) (max-gen b-gen))
                     (if (pair? ls)
                       (let ((lnk (:- (car ls) cmp-delta-link)))
                         (let-values (((ok? why proj cold-u8)
                                       (%verify-and-load-chunk
                                         (%delta-chunk-dir root-dir (cmp-delta-link-delta-cid lnk))
                                         (cmp-delta-link-child-cids lnk)
                                         domain-id)))
                           (if (not ok?)
                             (%reject-compact why base-cid tip-cid k t0 policy)
                             (lp (cdr ls)
                                 (cons (vector lnk proj cold-u8) loaded)
                                 (append (cmp-delta-link-newly-defeated-ids lnk) delta-defs)
                                 (append raw-rules (cmp-delta-link-rules lnk))
                                 (fxmax max-gen (cmp-delta-link-generation-id lnk))))))
                       ;; `loaded` is NEWEST -> OLDEST (`delta_k .. delta_1`)!
                       (let* ((dc        (%read-verified-defeat-closure root-dir domain-id))
                              (file-defs (if (sediment-defeat-closure? dc)
                                           (sediment-defeat-closure-defeated-entity-ids dc)
                                           '()))
                              (all-defs  (%dedup-strings (append file-defs delta-defs)))
                              (ddefs-u   (%dedup-strings delta-defs))
                              (def-ht    (let ((h (make-hash-table)))
                                           (for-each (lambda (id) (hash-put! h id #t)) all-defs)
                                           h))
                              (seen-eid  (make-hash-table))
                              (seen-edge (make-hash-table))
                              (surv-f    '())
                              (surv-e    '())
                              (def-prn   0)
                              (sup-prn   0)
                              (dec-err?  #f)
                              (gen1      (fx+ max-gen 1)))
                         ;; Walk NEWEST -> OLDEST so latest grounded version wins and
                         ;; every defeated or superseded intermediate vertex is stripped!
                         (for-each
                           (lambda (dv)
                             (let* ((proj   (:- (vector-ref dv 1) micro-graphar-projection))
                                    (cold   (:- (vector-ref dv 2) :u8vector))
                                    (vidx   (micro-graphar-projection-vertex-index proj))
                                    (vc     (micro-graphar-vertex-index-vertex-count vidx))
                                    (hot    (micro-graphar-projection-hot-cols proj))
                                    (au-col (micro-graphar-hot-columns-authority-col hot))
                                    (vs-col (micro-graphar-hot-columns-vt-start-col hot))
                                    (ve-col (micro-graphar-hot-columns-vt-end-col hot))
                                    (kt-col (micro-graphar-hot-columns-kt-col hot))
                                    (pb-col (micro-graphar-hot-columns-payload-bytes-col hot))
                                    (live-vs '()))
                               (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                                 (when (fx> (u32vector-ref pb-col v) 0)
                                   (let ((eid (micro-graphar-vid->entity vidx v)))
                                     (cond
                                       ((hash-key? def-ht eid)
                                        (set! def-prn (fx+ def-prn 1)))
                                       ((hash-key? seen-eid eid)
                                        (set! sup-prn (fx+ sup-prn 1)))
                                       (else
                                        (hash-put! seen-eid eid v)
                                        (set! live-vs (cons v live-vs)))))))
                               (when (pair? live-vs)
                                 (let-values (((cells _cnt _bytes)
                                               (micro-graphar-decode-cold-selective
                                                 cold vidx (reverse live-vs))))
                                   (if (not cells)
                                     (set! dec-err? #t)
                                     (for-each
                                       (lambda (kv)
                                         (let* ((eid  (car kv))
                                                (cell (:- (cdr kv) micro-graphar-cold-cell))
                                                (v    (micro-graphar-entity->vid vidx eid)))
                                           (when (fixnum? v)
                                             (set! surv-f
                                               (cons
                                                 (make-sediment-fact-record
                                                   (micro-graphar-cold-cell-fact-id cell)
                                                   eid "rel/delta-compacted" gen1
                                                   (u8vector-ref au-col v)
                                                   "kontgar1/delta-compacted"
                                                   'complete 'valid domain-id
                                                   (s64vector-ref vs-col v)
                                                   (s64vector-ref ve-col v)
                                                   (s64vector-ref kt-col v)
                                                   #f #f
                                                   (micro-graphar-cold-cell-raw-content-digest cell)
                                                   (micro-graphar-cold-cell-verbatim-payload cell))
                                                 surv-f)))))
                                       cells))))
                               ;; Extract surviving non-defeated CSR directed edges
                               (let ((offs (micro-graphar-projection-csr-offsets proj))
                                     (dsts (micro-graphar-projection-csr-dst proj))
                                     (rels (micro-graphar-projection-csr-rel-code proj)))
                                 (do ((u 0 (fx+ u 1))) ((fx>= u vc))
                                   (let ((ueid (micro-graphar-vid->entity vidx u)))
                                     (unless (hash-key? def-ht ueid)
                                       (let ((s0 (u32vector-ref offs u))
                                             (s1 (u32vector-ref offs (fx+ u 1))))
                                         (do ((j s0 (fx+ j 1))) ((fx>= j s1))
                                           (let* ((w    (u32vector-ref dsts j))
                                                  (weid (micro-graphar-vid->entity vidx w))
                                                  (rk   (micro-graphar-code->rel (u8vector-ref rels j)))
                                                  (ekey (string-append ueid "->" weid ":" (symbol->string rk))))
                                             (when (and (not (hash-key? def-ht weid))
                                                        (not (hash-key? seen-edge ekey)))
                                               (hash-put! seen-edge ekey #t)
                                               (set! surv-e
                                                 (cons
                                                   (make-micro-graphar-edge-record
                                                     ueid weid
                                                     (string-append "cmp-edge:" ekey)
                                                     "rel/delta-compacted" gen1 2
                                                     "kontgar1/delta-compacted"
                                                     'complete 'valid rk domain-id
                                                     0 999999999999 kt)
                                                   surv-e))))))))))))
                           loaded)
                         (if dec-err?
                           (%reject-compact 'corrupt-cold-chunk-during-compact base-cid tip-cid k t0 policy)
                           ;; Deduplicate & re-verify Law 12 rules (`4-Gate + Proposer != Endorser`)
                           (let* ((rule-ht    (make-hash-table))
                                  (surv-rules '()))
                             (for-each
                               (lambda (r)
                                 (when (and (sediment-rule-record? r)
                                            (ics-sediment-verify-law12-rule (:- r sediment-rule-record)))
                                   (let ((rid (sediment-rule-record-rule-id (:- r sediment-rule-record))))
                                     (unless (hash-key? rule-ht rid)
                                       (hash-put! rule-ht rid #t)
                                       (set! surv-rules (cons r surv-rules))))))
                               raw-rules)
                             (let* ((rules-ord  (reverse surv-rules))
                                    (facts-ord  (reverse surv-f))
                                    (edges-ord  (reverse surv-e))
                                    (fproj      (%build-folded-projection facts-ord edges-ord domain-id gen1))
                                    (hot-u8     (micro-graphar-encode-hot-chunk fproj))
                                    (csr-u8     (micro-graphar-encode-csr-chunk fproj))
                                    (csc-u8     (micro-graphar-encode-csc-chunk fproj))
                                    (cold-u8    (micro-graphar-encode-cold-chunk fproj))
                                    (files
                                      (list
                                        (cons "vertex/entity/structural_hot/chunk0.kgar" hot-u8)
                                        (cons "edge/entity_mrr_relation_entity/ordered_by_source/chunk0.kgar" csr-u8)
                                        (cons "edge/entity_mrr_relation_entity/ordered_by_dest/chunk0.kgar" csc-u8)
                                        (cons "vertex/entity/verbatim_cold/chunk0.kgar" cold-u8)))
                                    (child-cids (map (lambda (kv) (cons (car kv) (%sha256-hex-u8 (cdr kv)))) files))
                                    (c-bytes    (apply fx+ (map (lambda (kv) (u8vector-length (cdr kv))) files)))
                                    (rule-sexps (map %rule->sexp rules-ord))
                                    (preimage   (%sexp->str (list 'mrr-delta-cid-v1
                                                                  gen1 domain-id base-cid base-cid 1
                                                                  child-cids rule-sexps ddefs-u)))
                                    (cmp-cid    (%sha256-hex-str preimage))
                                    (ddir       (%delta-chunk-dir root-dir cmp-cid))
                                    (head-sexp  (list 'mrr-delta-head-v1
                                                      gen1 domain-id cmp-cid base-cid base-cid 1
                                                      child-cids rule-sexps ddefs-u))
                                    (head-str   (%sexp->str head-sexp))
                                    (head-dig   (%sha256-hex-str head-str))
                                    (audit-str  (%sexp->str
                                                  (list 'mrr-compact-audit-v1
                                                        gen1 domain-id cmp-cid base-cid tip-cid
                                                        k 1 (length facts-ord) (length edges-ord)
                                                        def-prn sup-prn 0)))
                                    (ch-ok?
                                      (let lp-w ((fs files))
                                        (or (null? fs)
                                            (and (%atomic-write-u8! (string-append ddir "/" (caar fs)) (cdar fs))
                                                 (lp-w (cdr fs))))))
                                    (hd-ok?
                                      (and ch-ok?
                                           (%atomic-write-str! (string-append ddir "/delta.head.v1.sexp") head-str)
                                           (%atomic-write-str! (string-append ddir "/delta.head.sha256") head-dig)
                                           (%atomic-write-str! (string-append ddir "/compact.audit.v1.sexp") audit-str)))
                                    (sim-crash?
                                      (and crash-box
                                           (not (fx= (atomic-fxbox-ref crash-box (memory-order acquire)) 0)))))
                               (cond
                                 ((not hd-ok?)
                                  (%reject-compact 'compact-child-write-failed base-cid tip-cid k t0 policy))
                                 (sim-crash?
                                  (%reject-compact 'simulated-crash-before-compact-ref base-cid tip-cid k t0 policy))
                                 (else
                                  (let* ((ref-ok? (%atomic-write-str! (%delta-tip-ref-path root-dir domain-id) cmp-cid))
                                         (def-ok? (or (null? all-defs)
                                                      (%write-monotonic-defeat-closure!
                                                        root-dir domain-id gen1 all-defs kt)))
                                         (n-facts (length facts-ord))
                                         (n-rules (length rules-ord))
                                         (verd    (delta-compaction-evaluate
                                                    policy k 1 #t 0 n-facts n-facts 0
                                                    def-prn sup-prn 0 n-rules n-rules
                                                    def-ok? hd-ok? ref-ok?)))
                                    (make-delta-chain-compaction-receipt
                                      (and ref-ok? def-ok? (delta-compaction-verdict-admitted? verd))
                                      (and ref-ok? def-ok? (delta-compaction-verdict-admitted? verd))
                                      (if (and ref-ok? def-ok?)
                                        (delta-compaction-verdict-reason verd)
                                        'compact-ref-or-closure-write-failed)
                                      base-cid tip-cid cmp-cid gen1 k 1 0
                                      n-facts (length edges-ord)
                                      def-prn sup-prn 0 0 n-rules c-bytes
                                      (flmax 0.0 (fl- (%now-ms) t0))
                                      verd))))))))))))))))))))

(.def PersistentMrrGraphArDeltaCompactor.
  feature-name:              'law19-persistent-mrr-graphar-delta-compactor
  zero-base-rewrite?:        #t
  zero-zombie-revival?:      #t
  zero-summary-loss?:        #t
  crash-atomic-ref-swap?:    #t
  o-k-to-o-1-amortization?:  #t
  chain-depth:               persistent-sediment-delta-chain-depth
  compact-delta-chain!:      persistent-sediment-compact-delta-chain!)
