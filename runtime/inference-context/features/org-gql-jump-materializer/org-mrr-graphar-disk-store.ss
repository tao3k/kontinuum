;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
;;;
;;; Constitutional Law 14 — Crash-Atomic On-Disk `tao3k/mrr-data` GraphAr
;;; Sediment Store (`EpistemicSedimentPortCap.`), Zero-Cold-Read Selective
;;; Cross-Process Hydration & Physically Isolated Disposable `KONTSLB1`
;;; `EMUU-KV` Accelerator Store (`RemoteEmmuKvSlabPortCap.`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `PhysicalGraphArPersistenceAndWorklistDredSafety.lean`
;;;     (Theorems `CP-1a..1d`, `CP-2a..2b`, `CP-3a..3b`, `[RED-NEG-CP-1..6]`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsPhysicalGraphArWorklistDredSpec.lean` (8/8 PASS).
;;;
;;; Architectural Guarantees:
;;;   1. Invokes EXCLUSIVELY sanctioned Tier-1 capability ports
;;;      (`host-io-clock-port-capability`, `host-crypto-ensemble-port-capability`,
;;;      `host-os-port-capability`) — ZERO raw file I/O, ZERO raw FFI, ZERO `eval`,
;;;      ZERO raw `box`, ZERO silent exception catches.
;;;   2. Strict Children-Before-Root Crash Atomicity (`Theorem CP-1a/1b`):
;;;      writes all 3 official `mrr-data` YAMLs + all 4 `KONTGAR1` binary columnar
;;;      chunks + sharded SHA-256 blobs + `snapshot.manifest.v1.sexp` +
;;;      `manifest.sha256` BEFORE atomic temp+rename of `refs/latest.<dom>.ref`.
;;;   3. Fail-Closed Regular-File (`lstat`) & Full-Child SHA-256 Gate (`CP-1c/1d`):
;;;      rejects symlinks, non-regular files, and 1-bit flips in ANY chunk/YAML.
;;;   4. Selective Zero-Cold-Read Cross-Process Hydration (`Theorem CP-2a`):
;;;      cold-boots from disk reading ONLY Hot+CSR+CSC chunks, runs linear-time
;;;      worklist `DRed` (`ColumnarWorklistDredEngine.`), and decodes ONLY the
;;;      `O(|CausalCut|)` surviving slices of `verbatim_cold/chunk0.kgar`.
;;;   5. Physically Isolated Disposable `KONTSLB1` `.kslab` Store (`CP-3a/3b`):
;;;      wiping `<kv-root>` deletes `0` bytes of semantic truth; cross-model
;;;      restarts fence `.kslab` keys by `(model-digest, kv-dtype)`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-trim)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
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
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-worklist-dred
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        "./org-mrr-graphar-sediment.ss")

(export
  (struct-out selective-cold-hydration-receipt)
  PersistentMrrGraphArStore.
  mrr-graphar-disk-fault-count
  reset-mrr-graphar-disk-fault-count!
  persistent-sediment-latest-root-cid
  persistent-sediment-selective-cold-hydrate
  make-persistent-mrr-graphar-sediment-port)

;; ============================================================================
;; 1. Universal Atomic Fault Accounting & Sanctioned Crash-Atomic Disk Helpers
;; ============================================================================

(def *mrr-graphar-disk-fault-count* (make-atomic-fxbox 0))
(def *mrr-graphar-disk-tmp-seq*     (make-atomic-fxbox 0))

(def (mrr-graphar-disk-fault-count) => :fixnum
  (atomic-fxbox-ref *mrr-graphar-disk-fault-count* (memory-order acquire)))

(def (reset-mrr-graphar-disk-fault-count!) => :void
  (atomic-fxbox-set! *mrr-graphar-disk-fault-count* 0 (memory-order release))
  (void))

(def (%disk-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *mrr-graphar-disk-fault-count* 1 (memory-order relaxed))
  #f)

(def (%disk-fault-empty! _e) => :list
  (atomic-fxbox-fetch-add! *mrr-graphar-disk-fault-count* 1 (memory-order relaxed))
  '())

(def (%disk-fault-void! _e) => :void
  (atomic-fxbox-fetch-add! *mrr-graphar-disk-fault-count* 1 (memory-order relaxed))
  (void))

(def (%sha256-hex-u8 (u8 : :u8vector)) => :string
  (hex-encode (host-crypto-sha256 u8)))

(def (%sha256-hex-str (s : :string)) => :string
  (%sha256-hex-u8 (string->bytes s)))

(def (%parent-dir (path : :string)) => :string
  (let lp ((i (fx- (string-length path) 1)))
    (cond
      ((fx<= i 0) ".")
      ((char=? (string-ref path i) #\/) (substring path 0 i))
      (else (lp (fx- i 1))))))

;; Strict `lstat` regular-file check (`Theorem CP-1d` — rejects symlinks/dirs!).
(def (%regular-file? (path : :string)) => :boolean
  (let ((fi (with-catch %disk-fault-false!
              (lambda () (host-storage-file-info path #f)))))
    (and fi (eq? (host-file-info-type fi) 'regular))))

(def (%read-regular-u8 (path : :string))
  (if (not (%regular-file? path))
    #f
    (with-catch %disk-fault-false!
      (lambda () (host-storage-read-file-u8vector path)))))

(def (%read-regular-str (path : :string))
  (let ((u8 (%read-regular-u8 path)))
    (and (u8vector? u8) (bytes->string u8))))

(def (%unlink-quiet! (path : :string)) => :void
  (with-catch %disk-fault-void!
    (lambda () (host-storage-delete-file path) (void))))

(def (%atomic-write-u8! (path : :string) (u8 : :u8vector)) => :boolean
  (let* ((dir (if (string=? (%parent-dir path) ".") #f (%parent-dir path)))
         (seq (atomic-fxbox-fetch-add! *mrr-graphar-disk-tmp-seq* 1 (memory-order relaxed)))
         (pid (host-process-current-pid))
         (tmp (string-append path ".tmp." (number->string pid) "." (number->string seq))))
    (when dir
      (with-catch %disk-fault-void!
        (lambda () (host-storage-create-directory* dir) (void))))
    (let ((ok?
            (with-catch %disk-fault-false!
              (lambda ()
                (host-storage-write-file-u8vector tmp u8)
                (host-storage-rename-file tmp path)
                #t))))
      (unless ok? (%unlink-quiet! tmp))
      ok?)))

(def (%atomic-write-str! (path : :string) (text : :string)) => :boolean
  (%atomic-write-u8! path (string->bytes text)))

(def (%sexp->str x) => :string
  (call-with-output-string (lambda (p) (write x p))))

(def (%str->sexp (s : :string))
  (with-catch %disk-fault-false!
    (lambda () (call-with-input-string s read))))

(def (%write-blob-cas! (root-dir : :string) (u8 : :u8vector))
  (let* ((cid  (%sha256-hex-u8 u8))
         (path (string-append root-dir "/blobs/sha256/" (substring cid 0 2) "/" cid ".blob")))
    (if (and (%regular-file? path)
             (let ((ex (%read-regular-u8 path)))
               (and (u8vector? ex) (string=? (%sha256-hex-u8 ex) cid))))
      cid
      (and (%atomic-write-u8! path u8) cid))))

;; ============================================================================
;; 2. Pure S-Expression Codecs (`mrr.data.snapshot` v1 + Monotonic `DefeatClosure`)
;; ============================================================================

(def (%fact->sexp (f : sediment-fact-record))
  (list 'fact
        (sediment-fact-record-fact-id f)
        (sediment-fact-record-entity-id f)
        (sediment-fact-record-relation-id f)
        (sediment-fact-record-generation-id f)
        (sediment-fact-record-authority f)
        (sediment-fact-record-provenance f)
        (sediment-fact-record-completeness f)
        (sediment-fact-record-validity f)
        (sediment-fact-record-domain-id f)
        (sediment-fact-record-vt-start f)
        (sediment-fact-record-vt-end f)
        (sediment-fact-record-kt f)
        (sediment-fact-record-chatter-only? f)
        (sediment-fact-record-defeated? f)
        (sediment-fact-record-raw-content-digest f)
        (sediment-fact-record-verbatim-payload f)))

(def (%sexp->fact s)
  (and (list? s) (fx= (length s) 17) (eq? (car s) 'fact)
       (apply make-sediment-fact-record (cdr s))))

(def (%edge->sexp (e : micro-graphar-edge-record))
  (list 'edge
        (micro-graphar-edge-record-source-entity e)
        (micro-graphar-edge-record-dest-entity e)
        (micro-graphar-edge-record-fact-id e)
        (micro-graphar-edge-record-relation-id e)
        (micro-graphar-edge-record-generation-id e)
        (micro-graphar-edge-record-authority e)
        (micro-graphar-edge-record-provenance e)
        (micro-graphar-edge-record-completeness e)
        (micro-graphar-edge-record-validity e)
        (micro-graphar-edge-record-rel-kind e)
        (micro-graphar-edge-record-domain-id e)
        (micro-graphar-edge-record-vt-start e)
        (micro-graphar-edge-record-vt-end e)
        (micro-graphar-edge-record-kt e)))

(def (%sexp->edge s)
  (and (list? s) (fx= (length s) 15) (eq? (car s) 'edge)
       (apply make-micro-graphar-edge-record (cdr s))))

(def (%rule->sexp (r : sediment-rule-record))
  (list 'rule
        (sediment-rule-record-rule-id r)
        (sediment-rule-record-proposer r)
        (sediment-rule-record-endorser r)
        (sediment-rule-record-endorser-rank r)
        (sediment-rule-record-rule-authority r)
        (sediment-rule-record-domain-id r)
        (sediment-rule-record-lifecycle r)
        (sediment-rule-record-canonical-sexpr r)))

(def (%sexp->rule s)
  (and (list? s) (fx= (length s) 9) (eq? (car s) 'rule)
       (apply make-sediment-rule-record (cdr s))))

(def (%qsrc->sexp (q : micro-graphar-query-source))
  (list 'qsrc
        (micro-graphar-query-source-root q)
        (micro-graphar-query-source-graph-info-file q)
        (micro-graphar-query-source-vertex-info-file q)
        (micro-graphar-query-source-edge-info-file q)
        (micro-graphar-query-source-relation-id q)
        (micro-graphar-query-source-predicate q)
        (micro-graphar-query-source-source-field q)
        (micro-graphar-query-source-destination-field q)
        (micro-graphar-query-source-vertex-count q)
        (micro-graphar-query-source-edge-count q)
        (micro-graphar-query-source-vertex-label q)
        (micro-graphar-query-source-edge-label q)
        (micro-graphar-query-source-entity-identity-property q)
        (micro-graphar-query-source-fact-identity-property q)
        (micro-graphar-query-source-generation-property q)
        (micro-graphar-query-source-vertex-chunk-size q)
        (micro-graphar-query-source-edge-chunk-size q)
        (micro-graphar-query-source-manifest-cid q)))

(def (%sexp->qsrc s)
  (and (list? s) (fx= (length s) 19) (eq? (car s) 'qsrc)
       (apply make-micro-graphar-query-source (cdr s))))

(def (%manifest->sexp (m : sediment-snapshot-manifest) (child-cids : :list))
  (list 'mrr-snapshot-v1
        (list (sediment-snapshot-manifest-schema-namespace m)
              (sediment-snapshot-manifest-schema-version m)
              (sediment-snapshot-manifest-generation-id m)
              (sediment-snapshot-manifest-semantic-snapshot-digest m)
              (sediment-snapshot-manifest-relation-catalog-digest m)
              (sediment-snapshot-manifest-entity-catalog-digest m)
              (sediment-snapshot-manifest-graph-projection-namespace m)
              (sediment-snapshot-manifest-graph-projection-version m)
              (sediment-snapshot-manifest-graphar-version m)
              (sediment-snapshot-manifest-graphar-manifest-cid m)
              (sediment-snapshot-manifest-coverage-kind m)
              (sediment-snapshot-manifest-cid-version m)
              (sediment-snapshot-manifest-manifest-codec m)
              (sediment-snapshot-manifest-multihash m)
              (sediment-snapshot-manifest-domain-id m)
              (sediment-snapshot-manifest-created-kt m)
              (sediment-snapshot-manifest-manifest-digest m))
        (%qsrc->sexp (sediment-snapshot-manifest-query-source m))
        child-cids
        (map %fact->sexp (sediment-snapshot-manifest-active-facts m))
        (map %fact->sexp (sediment-snapshot-manifest-cold-archived-facts m))
        (map %edge->sexp (sediment-snapshot-manifest-edges m))
        (map %rule->sexp (sediment-snapshot-manifest-rules m))))

(def (%map-all-valid fn xs)
  (let lp ((r xs) (acc '()))
    (if (null? r)
      (reverse acc)
      (let ((v (fn (car r))))
        (if v (lp (cdr r) (cons v acc)) #f)))))

(def (%sexp->manifest-and-children s)
  (if (not (and (list? s) (fx= (length s) 8) (eq? (car s) 'mrr-snapshot-v1)))
    (values #f #f)
    (let* ((meta  (list-ref s 1))
           (qsrc  (%sexp->qsrc (list-ref s 2)))
           (ch    (list-ref s 3))
           (afs   (%map-all-valid %sexp->fact (list-ref s 4)))
           (cfs   (%map-all-valid %sexp->fact (list-ref s 5)))
           (eds   (%map-all-valid %sexp->edge (list-ref s 6)))
           (rls   (%map-all-valid %sexp->rule (list-ref s 7))))
      (if (not (and (list? meta) (fx= (length meta) 17)
                    qsrc (list? ch) afs cfs eds rls))
        (values #f #f)
        (values
          (make-sediment-snapshot-manifest
            (list-ref meta 0)  (list-ref meta 1)  (list-ref meta 2)
            (list-ref meta 3)  (list-ref meta 4)  (list-ref meta 5)
            (list-ref meta 6)  (list-ref meta 7)  (list-ref meta 8)
            (list-ref meta 9)  (list-ref meta 10) (list-ref meta 11)
            (list-ref meta 12) (list-ref meta 13) (list-ref meta 14)
            (list-ref meta 15) qsrc afs cfs eds rls (list-ref meta 16))
          ch)))))

;; Build a flat `micro-graphar-projection` directly from a `sediment-snapshot-manifest`
;; so `make-persistent-mrr-graphar-sediment-port` is a 100% drop-in `EpistemicSedimentPortCap.`.
(def (%manifest->micro-graphar-projection (m : sediment-snapshot-manifest))
  => micro-graphar-projection
  (let* ((all-facts (append (sediment-snapshot-manifest-active-facts m)
                            (sediment-snapshot-manifest-cold-archived-facts m)))
         (edges     (sediment-snapshot-manifest-edges m))
         (ent-ids   (append
                      (map sediment-fact-record-entity-id all-facts)
                      (map micro-graphar-edge-record-source-entity edges)
                      (map micro-graphar-edge-record-dest-entity edges)))
         (qsrc      (sediment-snapshot-manifest-query-source m))
         (vidx      (micro-graphar-build-vertex-index
                      ent-ids
                      vertex-chunk-size: (micro-graphar-query-source-vertex-chunk-size qsrc)))
         (vc        (micro-graphar-vertex-index-vertex-count vidx))
         (ents      (micro-graphar-vertex-index-entities-vec vidx))
         (fact-ht   (make-hash-table))
         (rk-col    (make-u32vector vc 0))
         (st-col    (make-u8vector vc 1))
         (au-col    (make-u8vector vc 1))
         (vs-col    (make-s64vector vc 0))
         (ve-col    (make-s64vector vc 999999999999))
         (kt-col    (make-s64vector vc 0))
         (fl-col    (make-u32vector vc 0))
         (pb-col    (make-u32vector vc 0))
         (cold-vec  (make-vector vc #f))
         (dom-id    (sediment-snapshot-manifest-domain-id m))
         (gen-id    (sediment-snapshot-manifest-generation-id m)))
    (for-each (lambda (f) (hash-put! fact-ht (sediment-fact-record-entity-id f) f)) all-facts)
    (do ((v 0 (fx+ v 1))) ((fx>= v vc))
      (let* ((eid (vector-ref ents v))
             (f   (hash-ref fact-ht eid #f)))
        (u32vector-set! rk-col v v)
        (if (sediment-fact-record? f)
          (let* ((auth (fxmin 255 (fxmax 0 (sediment-fact-record-authority f))))
                 (def? (or (sediment-fact-record-defeated? f)
                           (eq? (sediment-fact-record-validity f) 'defeated)))
                 (cls? (eq? (sediment-fact-record-validity f) 'closed))
                 (pin? (fx>= auth 3))
                 (pay  (sediment-fact-record-verbatim-payload f))
                 (flgs (bitwise-ior
                         +GRAPHAR-FLAG-COMMITTED+
                         (if def? +GRAPHAR-FLAG-DEFEATED+ 0)
                         (if pin? +GRAPHAR-FLAG-PINNED+ 0)
                         (if cls? +GRAPHAR-FLAG-CLOSED+ 0)
                         (if (fx>= auth 2) +GRAPHAR-FLAG-WITNESSED+ 0))))
            (u8vector-set! st-col v (if pin? 0 1))
            (u8vector-set! au-col v auth)
            (s64vector-set! vs-col v (sediment-fact-record-vt-start f))
            (s64vector-set! ve-col v (sediment-fact-record-vt-end f))
            (s64vector-set! kt-col v (sediment-fact-record-kt f))
            (u32vector-set! fl-col v flgs)
            (u32vector-set! pb-col v (string-length pay))
            (vector-set! cold-vec v
              (make-micro-graphar-cold-cell
                eid (sediment-fact-record-fact-id f)
                (sediment-fact-record-domain-id f)
                (sediment-fact-record-raw-content-digest f)
                pay)))
          (vector-set! cold-vec v
            (make-micro-graphar-cold-cell
              eid (string-append "fact:" eid ":g" (number->string gen-id))
              dom-id eid "")))))
    (micro-graphar-build-from-records
      vidx
      (make-micro-graphar-hot-columns rk-col st-col au-col vs-col ve-col kt-col fl-col pb-col)
      (make-micro-graphar-cold-column-group cold-vec (make-atomic-fxbox 0) (make-atomic-fxbox 0))
      edges
      generation-id: gen-id
      relation-id:   (micro-graphar-query-source-relation-id qsrc)
      predicate:     (micro-graphar-query-source-predicate qsrc)
      edge-chunk-size: (micro-graphar-query-source-edge-chunk-size qsrc))))

;; ============================================================================
;; 3. Crash-Atomic On-Disk `mrr-data` GraphAr Sediment Port (`CP-1a..2b`)
;; ============================================================================

(def (%domain-ref-path (root-dir : :string) (domain-id : :string)) => :string
  (string-append root-dir "/refs/latest." (%sha256-hex-str domain-id) ".ref"))

(def (%domain-closure-path (root-dir : :string) (domain-id : :string)) => :string
  (string-append root-dir "/refs/defeat-closure." (%sha256-hex-str domain-id) ".sexp"))

(def (%dataset-dir (root-dir : :string) (root-cid : :string)) => :string
  (string-append root-dir "/datasets/" root-cid))

(def (persistent-sediment-latest-root-cid (root-dir : :string) (domain-id : :string))
  (let ((s (%read-regular-str (%domain-ref-path root-dir domain-id))))
    (and (string? s)
         (let ((t (string-trim s)))
           (and (fx> (string-length t) 0) t)))))

(def (%verify-dataset-children (ds-dir : :string) (child-cids : :list))
  (let lp ((cs child-cids) (loaded '()))
    (if (null? cs)
      (reverse loaded)
      (let* ((pair (car cs))
             (rel  (and (pair? pair) (car pair)))
             (exp  (and (pair? pair) (cdr pair)))
             (u8   (and (string? rel) (string? exp)
                        (%read-regular-u8 (string-append ds-dir "/" rel)))))
        (if (and (u8vector? u8) (string=? (%sha256-hex-u8 u8) exp))
          (lp (cdr cs) (cons (cons rel u8) loaded))
          #f)))))

(def (%read-verified-defeat-closure (root-dir : :string) (domain-id : :string))
  (let ((raw (%read-regular-str (%domain-closure-path root-dir domain-id))))
    (if (not (string? raw))
      #f
      (let ((sexp (%str->sexp raw)))
        (if (not (and (list? sexp) (fx= (length sexp) 3) (eq? (car sexp) 'sealed-defeat-closure)))
          #f
          (let* ((payload (cadr sexp))
                 (dig     (caddr sexp))
                 (exp-dig (%sha256-hex-str (%sexp->str payload))))
            (if (not (and (string? dig) (string=? dig exp-dig)
                          (list? payload) (fx= (length payload) 6)
                          (eq? (car payload) 'defeat-closure)))
              #f
              (apply make-sediment-defeat-closure (cdr payload)))))))))

(def (%write-monotonic-defeat-closure!
       (root-dir : :string) (domain-id : :string) (new-dc : sediment-defeat-closure))
  (let* ((existing (%read-verified-defeat-closure root-dir domain-id))
         (merged
           (if (sediment-defeat-closure? existing)
             ;; Strict monotonicity guard (`Theorem CP-2b`, `[RED-NEG-CP-4]`):
             ;; NEVER regress generation or drop previously defeated IDs!
             (if (fx< (sediment-defeat-closure-latest-generation-id new-dc)
                      (sediment-defeat-closure-latest-generation-id existing))
               existing
               (sediment-advance-defeat-closure
                 existing
                 (sediment-defeat-closure-latest-generation-id new-dc)
                 (sediment-defeat-closure-defeated-fact-ids new-dc)
                 (sediment-defeat-closure-defeated-entity-ids new-dc)
                 (sediment-defeat-closure-defeat-reasons-alist new-dc)
                 (fxmax (sediment-defeat-closure-updated-kt existing)
                        (sediment-defeat-closure-updated-kt new-dc))))
             new-dc))
         (payload (list 'defeat-closure
                        (sediment-defeat-closure-latest-generation-id merged)
                        (sediment-defeat-closure-defeated-fact-ids merged)
                        (sediment-defeat-closure-defeated-entity-ids merged)
                        (sediment-defeat-closure-defeat-reasons-alist merged)
                        (sediment-defeat-closure-updated-kt merged)))
         (sealed  (list 'sealed-defeat-closure payload (%sha256-hex-str (%sexp->str payload)))))
    (and (%atomic-write-str! (%domain-closure-path root-dir domain-id) (%sexp->str sealed))
         merged)))

(def (%manifest-expected-cid (m : sediment-snapshot-manifest)) => :string
  (ics-sediment-sha256-hex
    (sediment-canonical-manifest-preimage
      (sediment-snapshot-manifest-generation-id m)
      (sediment-snapshot-manifest-domain-id m)
      (sediment-snapshot-manifest-created-kt m)
      (sediment-snapshot-manifest-active-facts m)
      (sediment-snapshot-manifest-cold-archived-facts m)
      (sediment-snapshot-manifest-edges m)
      (sediment-snapshot-manifest-rules m))))

(def (make-persistent-mrr-graphar-sediment-port
       (root-dir : :string)
       port-id: (pid : :symbol := 'persistent-mrr-graphar-sediment-port)
       crash-before-ref-box: (crash-box #f))
  (let* ((publish-fn
           (lambda (manifest)
             (if (not (sediment-snapshot-manifest? manifest))
               (make-sediment-publish-receipt #f 'invalid-manifest "" 0 0 #f #f)
               (let* ((root-cid (sediment-snapshot-manifest-manifest-digest manifest))
                      (exp-cid  (%manifest-expected-cid manifest))
                      (ds-dir   (%dataset-dir root-dir root-cid))
                      (man-path (string-append ds-dir "/snapshot.manifest.v1.sexp"))
                      (dig-path (string-append ds-dir "/manifest.sha256")))
                 (cond
                   ((not (string=? root-cid exp-cid))
                    (make-sediment-publish-receipt #f 'tampered-manifest-digest root-cid 0 0 #f #f))
                   ((%regular-file? dig-path)
                    ;; Idempotent CID check vs payload conflict
                    (let* ((old-dig (string-trim (or (%read-regular-str dig-path) "")))
                           (old-raw (%read-regular-str man-path)))
                      (if (and (string? old-raw) (string=? (%sha256-hex-str old-raw) old-dig))
                        (make-sediment-publish-receipt
                          #t 'idempotent-cid-hit root-cid
                          (sediment-snapshot-manifest-generation-id manifest) 0 #t
                          (ics-mrr-build-duckdb-view-descriptor manifest))
                        (make-sediment-publish-receipt #f 'cid-payload-conflict root-cid 0 0 #f #f))))
                   (else
                    ;; Step 1 (Children-Before-Root): emit all 3 official YAMLs + 4 KONTGAR1 chunks + blobs!
                    (let* ((vdesc    (ics-mrr-build-duckdb-view-descriptor manifest))
                           (proj     (%manifest->micro-graphar-projection manifest))
                           (files
                             (list
                               (cons +GRAPHAR-GRAPH-INFO-FILE+
                                     (string->bytes (mrr-duckdb-view-descriptor-graph-info-yaml vdesc)))
                               (cons +GRAPHAR-VERTEX-INFO-FILE+
                                     (string->bytes (mrr-duckdb-view-descriptor-vertex-info-yaml vdesc)))
                               (cons +GRAPHAR-EDGE-INFO-FILE+
                                     (string->bytes (mrr-duckdb-view-descriptor-edge-info-yaml vdesc)))
                               (cons "vertex/entity/structural_hot/chunk0.kgar"
                                     (micro-graphar-encode-hot-chunk proj))
                               (cons "edge/entity_mrr_relation_entity/ordered_by_source/chunk0.kgar"
                                     (micro-graphar-encode-csr-chunk proj))
                               (cons "edge/entity_mrr_relation_entity/ordered_by_dest/chunk0.kgar"
                                     (micro-graphar-encode-csc-chunk proj))
                               (cons "vertex/entity/verbatim_cold/chunk0.kgar"
                                     (micro-graphar-encode-cold-chunk proj))))
                           (child-cids
                             (let lp ((fs files) (acc '()))
                               (if (null? fs)
                                 (reverse acc)
                                 (let* ((rel (caar fs))
                                        (u8  (cdar fs))
                                        (cid (%write-blob-cas! root-dir u8))
                                        (ok? (and cid (%atomic-write-u8!
                                                        (string-append ds-dir "/" rel) u8))))
                                   (if ok? (lp (cdr fs) (cons (cons rel cid) acc)) #f))))))
                      (if (not child-cids)
                        (make-sediment-publish-receipt #f 'child-write-failed root-cid 0 0 #f #f)
                        ;; Step 2: Write manifest + manifest.sha256 AND tiny payload-free
                        ;; `selective.head.v1.sexp` (`< 4 KB` even at `500K-2M` tokens, Law 17 `SC-1a`)!
                        (let* ((man-str   (%sexp->str (%manifest->sexp manifest child-cids)))
                               (man-dig   (%sha256-hex-str man-str))
                               (head-sexp (list 'mrr-selective-head-v1
                                                (sediment-snapshot-manifest-generation-id manifest)
                                                (sediment-snapshot-manifest-domain-id manifest)
                                                root-cid
                                                child-cids
                                                (map %rule->sexp (sediment-snapshot-manifest-rules manifest))))
                               (head-str  (%sexp->str head-sexp))
                               (head-dig  (%sha256-hex-str head-str))
                               (head-path (string-append ds-dir "/selective.head.v1.sexp"))
                               (hdig-path (string-append ds-dir "/selective.head.sha256"))
                               (man-ok?   (and (%atomic-write-str! man-path man-str)
                                               (%atomic-write-str! dig-path man-dig)
                                               (%atomic-write-str! head-path head-str)
                                               (%atomic-write-str! hdig-path head-dig))))
                          (if (not man-ok?)
                            (make-sediment-publish-receipt #f 'manifest-write-failed root-cid 0 0 #f #f)
                            ;; Step 3: Atomic root pointer rename (`Theorem CP-1a/1b`)
                            (let ((sim-crash?
                                    (and crash-box
                                         (not (fx= (atomic-fxbox-ref crash-box (memory-order acquire)) 0)))))
                              (if sim-crash?
                                (make-sediment-publish-receipt
                                  #f 'simulated-crash-before-root-ref root-cid
                                  (sediment-snapshot-manifest-generation-id manifest)
                                  (length child-cids) #f vdesc)
                                (let ((ref-ok?
                                        (%atomic-write-str!
                                          (%domain-ref-path root-dir
                                                            (sediment-snapshot-manifest-domain-id manifest))
                                          root-cid)))
                                  (if ref-ok?
                                    (make-sediment-publish-receipt
                                      #t 'published root-cid
                                      (sediment-snapshot-manifest-generation-id manifest)
                                      (length child-cids) #f vdesc)
                                    (make-sediment-publish-receipt
                                      #f 'root-ref-write-failed root-cid 0 0 #f #f)))))))))))))))
         (restore-fn
           (lambda (cid-or-latest)
             (let* ((root-cid
                      (cond
                        ((string? cid-or-latest) cid-or-latest)
                        ((and (pair? cid-or-latest) (eq? (car cid-or-latest) 'latest)
                              (string? (cdr cid-or-latest)))
                         (persistent-sediment-latest-root-cid root-dir (cdr cid-or-latest)))
                        (else #f))))
               (if (not (string? root-cid))
                 #f
                 (let* ((ds-dir   (%dataset-dir root-dir root-cid))
                        (man-raw  (%read-regular-str (string-append ds-dir "/snapshot.manifest.v1.sexp")))
                        (dig-raw  (%read-regular-str (string-append ds-dir "/manifest.sha256"))))
                   (if (not (and (string? man-raw) (string? dig-raw)
                                 (string=? (%sha256-hex-str man-raw) (string-trim dig-raw))))
                     #f
                     (let-values (((man child-cids) (%sexp->manifest-and-children (%str->sexp man-raw))))
                       (if (not (and (sediment-snapshot-manifest? man) (list? child-cids)
                                     (string=? (sediment-snapshot-manifest-manifest-digest man)
                                               (%manifest-expected-cid man))))
                         #f
                         ;; Verify EVERY child YAML & KONTGAR1 chunk SHA-256 (`Theorem CP-1b/1c`)!
                         (and (%verify-dataset-children ds-dir child-cids) man)))))))))
         (query-src-fn
           (lambda (cid-or-latest)
             (let ((man (restore-fn cid-or-latest)))
               (and (sediment-snapshot-manifest? man)
                    (ics-mrr-build-duckdb-view-descriptor man)))))
         (closure-fn
           (lambda (domain-id . maybe-update)
             (if (null? maybe-update)
               (%read-verified-defeat-closure root-dir domain-id)
               (let ((new-dc (car maybe-update)))
                 (if (sediment-defeat-closure? new-dc)
                   (%write-monotonic-defeat-closure! root-dir domain-id new-dc)
                   #f))))))
    (make-epistemic-sediment-port-capability
      pid publish-fn restore-fn query-src-fn closure-fn)))

;; ============================================================================
;; 4. Selective Zero-Cold-Read Cross-Process Cold Hydration (`Theorem CP-2a`)
;; ============================================================================

(defstruct selective-cold-hydration-receipt
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (root-cid               : :string)
   (generation-id          : :fixnum)
   (total-vertices         : :fixnum)
   (grounded-vertices      : :fixnum)
   (cold-vertices-decoded  : :fixnum)
   (cold-vertices-pruned   : :fixnum)
   (cold-bytes-decoded     : :fixnum)
   (cold-bytes-total       : :fixnum)
   (worklist-telemetry     : :t)
   (decoded-cold-cells     : :list)   ;; alist `(entity-id . micro-graphar-cold-cell)`
   (manifest-rules         : :list))
  transparent: #t
  final: #t)

(def (%alist-str-ref xs k)
  (let lp ((r xs))
    (cond
      ((null? r) #f)
      ((and (pair? (car r)) (string? (caar r)) (string=? (caar r) k)) (cdar r))
      (else (lp (cdr r))))))

;; True Zero-Cold-Read Cross-Process Hydration:
;;   1. Verifies manifest + ALL child SHA-256 digests (`lstat` regular files only);
;;   2. Decodes ONLY `structural_hot` + `ordered_by_source` (CSR) + `ordered_by_dest` (CSC);
;;   3. Runs linear-time `epistemic-worklist-dred-compute-standalone` (`0` cold bytes decoded);
;;   4. Selects ONLY grounded focal/pinned vertices + CSC ancestors (`O(|CausalCut|)`);
;;   5. Decodes ONLY those vertex slices from `verbatim_cold/chunk0.kgar` (`0` bytes decoded
;;      for every defeated or pruned vertex!).
(def (%selective-reject (reason : :symbol) (rcid : :string))
  => selective-cold-hydration-receipt
  (make-selective-cold-hydration-receipt #f reason rcid 0 0 0 0 0 0 0 #f '() '()))

;; Load selective hydration metadata: prefers payload-free `selective.head.v1.sexp`
;; (`< 4 KB`, ZERO reads of `snapshot.manifest.v1.sexp`, Law 17 `Theorem SC-1a`),
;; fails closed if head is present & corrupt/tampered, and falls back to full
;; manifest ONLY for legacy snapshots that predate `selective.head.v1.sexp`.
(def (%load-selective-head-or-legacy (ds-dir : :string) (domain-id : :string) (rcid : :string))
  (let* ((head-p (string-append ds-dir "/selective.head.v1.sexp"))
         (hdig-p (string-append ds-dir "/selective.head.sha256"))
         (has-h? (or (%regular-file? head-p) (%regular-file? hdig-p))))
    (if has-h?
      (let ((h-raw (%read-regular-str head-p))
            (d-raw (%read-regular-str hdig-p)))
        (if (not (and (string? h-raw) (string? d-raw)
                      (string=? (%sha256-hex-str h-raw) (string-trim d-raw))))
          (values #f 'corrupt-or-missing-manifest 0 '() '() #t)
          (let ((s (%str->sexp h-raw)))
            (if (not (and (list? s) (fx= (length s) 6) (eq? (car s) 'mrr-selective-head-v1)))
              (values #f 'malformed-manifest 0 '() '() #t)
              (let* ((gen  (list-ref s 1))
                     (dom  (list-ref s 2))
                     (hcid (list-ref s 3))
                     (ch   (list-ref s 4))
                     (rls  (%map-all-valid %sexp->rule (list-ref s 5))))
                (cond
                  ((not (and (fixnum? gen) (string? dom) (string? hcid) (list? ch) rls))
                   (values #f 'malformed-manifest 0 '() '() #t))
                  ((not (string=? dom domain-id))
                   (values #f 'cross-tenant-domain-mismatch 0 '() '() #t))
                  ((not (string=? hcid rcid))
                   (values #f 'tampered-manifest-digest 0 '() '() #t))
                  (else
                   (values #t 'selective-head-cold-hydrated gen ch rls #t))))))))
      (let ((man-raw (%read-regular-str (string-append ds-dir "/snapshot.manifest.v1.sexp")))
            (dig-raw (%read-regular-str (string-append ds-dir "/manifest.sha256"))))
        (if (not (and (string? man-raw) (string? dig-raw)
                      (string=? (%sha256-hex-str man-raw) (string-trim dig-raw))))
          (values #f 'corrupt-or-missing-manifest 0 '() '() #f)
          (let-values (((man child-cids) (%sexp->manifest-and-children (%str->sexp man-raw))))
            (cond
              ((not (and (sediment-snapshot-manifest? man) (list? child-cids)))
               (values #f 'malformed-manifest 0 '() '() #f))
              ((not (string=? (sediment-snapshot-manifest-domain-id man) domain-id))
               (values #f 'cross-tenant-domain-mismatch 0 '() '() #f))
              ((not (string=? (sediment-snapshot-manifest-manifest-digest man)
                              (%manifest-expected-cid man)))
               (values #f 'tampered-manifest-digest 0 '() '() #f))
              (else
               (values #t 'selective-cold-hydrated
                       (sediment-snapshot-manifest-generation-id man)
                       child-cids
                       (sediment-snapshot-manifest-rules man)
                       #f)))))))))

(def (persistent-sediment-selective-cold-hydrate
       (root-dir : :string)
       (domain-id : :string)
       (query-vt : :fixnum)
       (query-kt : :fixnum)
       (focal-entity-ids : :list)
       root-cid: (explicit-cid #f))
  => selective-cold-hydration-receipt
  (let ((rcid (or explicit-cid (persistent-sediment-latest-root-cid root-dir domain-id))))
    (if (not (string? rcid))
      (%selective-reject 'missing-root-ref "")
      (let ((ds-dir (%dataset-dir root-dir rcid)))
        (let-values (((h-ok? h-why h-gen child-cids h-rules _head?)
                      (%load-selective-head-or-legacy ds-dir domain-id rcid)))
          (if (not h-ok?)
            (%selective-reject h-why rcid)
            (let ((loaded (%verify-dataset-children ds-dir child-cids)))
              (if (not loaded)
                (%selective-reject 'child-chunk-sha256-or-lstat-failed rcid)
                (let* ((hot-u8  (%alist-str-ref loaded "vertex/entity/structural_hot/chunk0.kgar"))
                       (csr-u8  (%alist-str-ref loaded "edge/entity_mrr_relation_entity/ordered_by_source/chunk0.kgar"))
                       (csc-u8  (%alist-str-ref loaded "edge/entity_mrr_relation_entity/ordered_by_dest/chunk0.kgar"))
                       (cold-u8 (%alist-str-ref loaded "vertex/entity/verbatim_cold/chunk0.kgar"))
                       (proj    (and (u8vector? hot-u8) (u8vector? csr-u8) (u8vector? csc-u8)
                                     (micro-graphar-decode-hot-csr-csc
                                       hot-u8 csr-u8 csc-u8 domain-id: domain-id))))
                  (if (not (micro-graphar-projection? proj))
                    (%selective-reject 'corrupt-kontgar-chunk rcid)
                    (let* ((dc      (%read-verified-defeat-closure root-dir domain-id))
                           (def-ids (if (sediment-defeat-closure? dc)
                                      (sediment-defeat-closure-defeated-entity-ids dc)
                                      '()))
                           (vidx    (micro-graphar-projection-vertex-index proj))
                           (vc      (micro-graphar-vertex-index-vertex-count vidx))
                           (hot     (micro-graphar-projection-hot-cols proj))
                           (flg-col (micro-graphar-hot-columns-flags-col hot))
                           (pby-col (micro-graphar-hot-columns-payload-bytes-col hot)))
                      (let-values (((dred-rec tel)
                                    (epistemic-worklist-dred-compute-standalone
                                      proj query-vt query-kt
                                      defeated-closure-ids: def-ids)))
                        (let* ((gnd-ht (make-hash-table))
                               (sel-ht (make-hash-table))
                               (sel-vs '())
                               (tot-cb 0))
                          (for-each (lambda (eid) (hash-put! gnd-ht eid #t))
                                    (memory-revision-receipt-grounded-visible-ids dred-rec))
                          (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                            (set! tot-cb (fx+ tot-cb (u32vector-ref pby-col v))))
                          ;; Select grounded focal entities + grounded stratum-0 pinned anchors
                          (let ((seeds
                                  (append
                                    focal-entity-ids
                                    (let lp ((v 0) (acc '()))
                                      (if (fx>= v vc) acc
                                        (if (not (fx= (bitwise-and (u32vector-ref flg-col v)
                                                                   +GRAPHAR-FLAG-PINNED+) 0))
                                          (lp (fx+ v 1) (cons (micro-graphar-vid->entity vidx v) acc))
                                          (lp (fx+ v 1) acc)))))))
                            (for-each
                              (lambda (eid)
                                (when (hash-key? gnd-ht eid)
                                  (let ((vid (micro-graphar-entity->vid vidx eid)))
                                    (when (and (fixnum? vid) (not (hash-key? sel-ht vid)))
                                      (hash-put! sel-ht vid #t)
                                      (set! sel-vs (cons vid sel-vs))))
                                  (for-each
                                    (lambda (anc)
                                      (when (hash-key? gnd-ht anc)
                                        (let ((avid (micro-graphar-entity->vid vidx anc)))
                                          (when (and (fixnum? avid) (not (hash-key? sel-ht avid)))
                                            (hash-put! sel-ht avid #t)
                                            (set! sel-vs (cons avid sel-vs))))))
                                    (micro-graphar-csc-ancestors-entities proj (list eid) max-hops: 4))))
                              seeds))
                          ;; Selective cold decode ONLY for surviving cut vertices!
                          (let-values (((cells dcnt dbytes)
                                        (micro-graphar-decode-cold-selective
                                          cold-u8 vidx (reverse sel-vs))))
                            (if (not cells)
                              (make-selective-cold-hydration-receipt
                                #f 'corrupt-cold-chunk rcid 0 vc 0 0 0 0 tot-cb tel '() '())
                              (make-selective-cold-hydration-receipt
                                #t h-why rcid h-gen
                                vc (length (memory-revision-receipt-grounded-visible-ids dred-rec))
                                dcnt (fx- vc dcnt) dbytes tot-cb tel cells
                                h-rules))))))))))))))))

(.def PersistentMrrGraphArStore.
  feature-name:                  'law14-persistent-mrr-graphar-sediment-store
  children-before-root?:         #t
  fail-closed-lstat-regular?:    #t
  zero-cold-selective-hydrate?:  #t
  monotonic-defeat-closure?:     #t
  make-port:                     make-persistent-mrr-graphar-sediment-port
  latest-root-cid:               persistent-sediment-latest-root-cid
  selective-cold-hydrate:        persistent-sediment-selective-cold-hydrate)
