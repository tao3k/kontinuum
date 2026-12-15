;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical FNV-64 Sealing & Diamond LoRA Dedup for Policy-Bound DAG Timelines
;;; (`runtime/emmu-kv/features/dag-sealing/sealing.ss`).
;;;
;;; Pure, stateless EMMU-KV runtime cryptographic seal definitions, diamond
;;; deduplication, LCA calculation, and canonical JSON snapshot serialization.

(import :std/encoding/json
        "./types.ss"
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops u64->hex16)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector) :std/sync/atomic)

(export +policy-timeline-schema+
        tl-to-json
        tl-canonical-json
        tl-parse-json
        tl-sort-strings
        tl-hex64
        tl-take-first
        compute-timeline-cut-seal
        verify-timeline-cut-entry
        verify-chain-oldest-first
        dedupe-merge-bundle-seals
        compute-lca-turn
        format-adapted-spec
        compute-edge-seal
        verify-edge
        compute-fork-seal
        verify-fork-edge
        compute-merge-seal
        verify-merge-node
        compute-prune-seal
        verify-prune-edge
        expected-merged-policy-seal
        canonical-snapshot-payload
        compute-full-snapshot-seal
        verify-snapshot-top-keys
        make-dag-sealing-iface dag-sealing-sealing-fault-count reset-dag-sealing-sealing-fault-count!)
(def *dag-sealing-sealing-fault-count* (make-atomic-fxbox 0)) (def (dag-sealing-sealing-fault-count) => :fixnum (atomic-fxbox-ref *dag-sealing-sealing-fault-count* (memory-order acquire))) (def (reset-dag-sealing-sealing-fault-count!) => :void (atomic-fxbox-set! *dag-sealing-sealing-fault-count* 0 (memory-order release)) (void)) (def (%dag-sealing-sealing-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *dag-sealing-sealing-fault-count* 1 (memory-order relaxed)) #f)

(def +policy-timeline-schema+ "kontinuum.policy-bound-timeline.v1")

(def %tl-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (tl-to-json obj) => :string
  (let ((sp (open-output-string)))
    (write-json sp obj)
    (get-output-string sp)))

;; Recursive deterministic sorted-key canonical JSON serializer.
;; Eliminates hash-iteration-order nondeterminism and guarantees every byte of an
;; on-disk timeline snapshot is covered by `full_doc_fnv64_seal`.
(def (%write-canonical-json sp obj)
  (cond
   ((hash-table? obj)
    (display "{" sp)
    (let lp ((ks (tl-sort-strings (hash-keys obj))) (first? #t))
      (unless (null? ks)
        (unless first? (display "," sp))
        (let ((k (car ks)))
          (write-json sp k)
          (display ":" sp)
          (%write-canonical-json sp (hash-get obj k)))
        (lp (cdr ks) #f)))
    (display "}" sp))
   ((list? obj)
    (display "[" sp)
    (let lp ((xs obj) (first? #t))
      (unless (null? xs)
        (unless first? (display "," sp))
        (%write-canonical-json sp (car xs))
        (lp (cdr xs) #f)))
    (display "]" sp))
   ((vector? obj)
    (display "[" sp)
    (let ((n (vector-length obj)))
      (let lp ((i 0))
        (when (fx< i n)
          (when (fx> i 0) (display "," sp))
          (%write-canonical-json sp (vector-ref obj i))
          (lp (fx+ i 1)))))
    (display "]" sp))
   (else
    (write-json sp obj))))

(def (tl-canonical-json obj) => :string
  (let ((sp (open-output-string)))
    (%write-canonical-json sp obj)
    (get-output-string sp)))

(def (tl-parse-json (s : :string))
  (with-catch %dag-sealing-sealing-record-fault-false!
    (lambda ()
      (let ((obj (read-json (open-input-string s) %tl-json-opts)))
        (and (hash-table? obj) obj)))))

(def (tl-sort-strings (xs : :list))
  (list-sort string<? xs))

(def (tl-hex64 (v : :integer)) => :string
  (u64->hex16 v))

(def (fnv64-string (s : :string)) => :integer
  (:- (fnv64-u8vector (string->bytes s)) :integer))

(def (tl-take-first (xs : :list) (k : :fixnum))
  (let lp ((rest xs) (i 0) (acc '()))
    (if (or (null? rest) (fx>= i k))
      (reverse acc)
      (lp (cdr rest) (fx+ i 1) (cons (car rest) acc)))))

(def (%canonical-cut-payload (e-sid : :string) (turn-idx : :integer) (cursor-tok : :integer)
                             (model-spec : :string) (domain-tag : :integer)
                             (kv-tier : :string) (policy-seal : :string)
                             (idwr-seal : :integer) (prev-seal : :string)) => :string
  (string-append
    "cut-v1|" e-sid "|"
    (number->string turn-idx) "|"
    (number->string cursor-tok) "|"
    model-spec "|"
    (number->string domain-tag) "|"
    kv-tier "|"
    policy-seal "|"
    (number->string idwr-seal) "|"
    prev-seal))

(def (compute-timeline-cut-seal (sid : :string) (turn-idx : :integer) (cursor-tok : :integer)
                                (model-spec : :string) (domain-tag : :integer)
                                (kv-tier : :string) (policy-seal : :string)
                                (idwr-seal : :integer) (prev-seal : :string)) => :string
  (tl-hex64 (fnv64-string (%canonical-cut-payload sid turn-idx cursor-tok model-spec
                                                  domain-tag kv-tier policy-seal
                                                  idwr-seal prev-seal))))

(def (verify-timeline-cut-entry ent expected-prev-seal)
  (and (hash-table? ent)
       (let ((sid   (hash-get ent "session_id"))
             (tidx  (hash-get ent "turn_idx"))
             (ctok  (hash-get ent "cursor_tok"))
             (mspec (hash-get ent "model_spec"))
             (dtag  (hash-get ent "domain_tag"))
             (kvt   (hash-get ent "kv_tier"))
             (pseal (hash-get ent "policy_seal"))
             (iseal (hash-get ent "idwr_cut_seal"))
             (prev  (hash-get ent "prev_cut_seal"))
             (cseal (hash-get ent "cut_fnv64_seal")))
         (and (string? sid) (integer? tidx) (integer? ctok)
              (string? mspec) (integer? dtag) (string? kvt)
              (string? pseal) (integer? iseal) (string? prev) (string? cseal)
              (or (not expected-prev-seal) (equal? prev expected-prev-seal))
              (equal? cseal
                      (compute-timeline-cut-seal sid tidx ctok mspec dtag kvt pseal iseal prev))))))

(def (verify-chain-oldest-first (cuts : :list))
  (let lp ((xs cuts) (prev "genesis") (expect-idx 1))
    (if (null? xs)
      #t
      (let ((e (car xs)))
        (and (verify-timeline-cut-entry e prev)
             (= (hash-get e "turn_idx") expect-idx)
             (lp (cdr xs) (hash-get e "cut_fnv64_seal") (+ expect-idx 1)))))))

;; Diamond LoRA bundle-seal deduplication for dual-parent DAG merges.
;; Returns `(values #t merged-seals dedup-count total-norm-bps)` or
;; `(values #f conflict-bundle-id left-digest right-digest)` on same-id digest mismatch!
(def (dedupe-merge-bundle-seals (left-seals : :list) (right-seals : :list))
  (let ((seen (make-hash-table)))
    (let lp ((xs (append left-seals right-seals)) (acc '()) (dedups 0) (tnorm 0))
      (if (null? xs)
        (values #t (reverse acc) dedups tnorm)
        (let* ((e   (car xs))
               (bid (hash-get e "bundle_id"))
               (dig (hash-get e "content_fnv64"))
               (nb  (or (hash-get e "total_norm_bps") 0))
               (old (hash-get seen bid)))
          (cond
           ((not old)
            (hash-put! seen bid dig)
            (lp (cdr xs) (cons e acc) dedups (+ tnorm nb)))
           ((equal? old dig)
            (lp (cdr xs) acc (+ dedups 1) tnorm))
           (else
            (values #f bid old dig))))))))

(def (compute-lca-turn (left-hist : :list) (right-hist : :list))
  (let lp ((ls left-hist) (rs right-hist) (k 0))
    (if (or (null? ls) (null? rs))
      k
      (if (equal? (hash-get (car ls) "cut_fnv64_seal")
                  (hash-get (car rs) "cut_fnv64_seal"))
        (lp (cdr ls) (cdr rs) (fx+ k 1))
        k))))

(def (format-adapted-spec (base : :string) (bundle-seals : :list))
  (if (null? bundle-seals)
    base
    (let ((ids (map (lambda (e) (hash-get e "bundle_id")) bundle-seals)))
      (string-append base ":"
                     (let lp ((xs (cdr ids)) (acc (car ids)))
                       (if (null? xs) acc (lp (cdr xs) (string-append acc "+" (car xs)))))))))

(def (compute-edge-seal (sid : :string) (tidx : :integer)
                        (fp : :string) (tp : :string)
                        (fm : :string) (tm : :string)) => :string
  (tl-hex64 (fnv64-string (string-append "edge-v1|" sid "|" (number->string tidx) "|"
                                         fp "|" tp "|" fm "|" tm))))

(def (verify-edge ed)
  (and (hash-table? ed)
       (let ((sid (hash-get ed "session_id"))
             (ti  (hash-get ed "turn_idx"))
             (fp  (hash-get ed "from_policy_seal"))
             (tp  (hash-get ed "to_policy_seal"))
             (fm  (hash-get ed "from_model"))
             (tm  (hash-get ed "to_model"))
             (es  (hash-get ed "edge_fnv64_seal")))
         (and (string? sid) (integer? ti) (string? fp) (string? tp)
              (string? fm) (string? tm) (string? es)
              (equal? es (compute-edge-seal sid ti fp tp fm tm))))))

(def (compute-fork-seal (src : :string) (dst : :string) (at-turn : :integer)
                        (cut-seal : :string) (dtag : :integer)) => :string
  (tl-hex64 (fnv64-string (string-append "fork-v1|" src "|" dst "|"
                                         (number->string at-turn) "|" cut-seal "|"
                                         (number->string dtag)))))

(def (verify-fork-edge fe)
  (and (hash-table? fe)
       (let ((src (hash-get fe "src_session"))
             (dst (hash-get fe "dst_session"))
             (at  (hash-get fe "at_turn"))
             (cs  (hash-get fe "cut_fnv64_seal"))
             (dt  (hash-get fe "domain_tag"))
             (fs  (hash-get fe "fork_fnv64_seal")))
         (and (string? src) (string? dst) (integer? at) (string? cs) (integer? dt) (string? fs)
              (equal? fs (compute-fork-seal src dst at cs dt))))))

(def (compute-merge-seal (tgt : :string) (lid : :string) (rid : :string)
                         (lseal : :string) (rseal : :string) (lca : :integer)
                         (dtag : :integer) (mspec : :string) (mpseal : :string)
                         (adm : :string) (cur : :integer)) => :string
  (tl-hex64 (fnv64-string
              (string-append "merge-v1|" tgt "|" lid "|" rid "|" lseal "|" rseal "|"
                             (number->string lca) "|" (number->string dtag) "|"
                             mspec "|" mpseal "|" adm "|" (number->string cur)))))

(def (verify-merge-node mn)
  (and (hash-table? mn)
       (let ((tgt (hash-get mn "target_session"))
             (lid (hash-get mn "left_session"))
             (rid (hash-get mn "right_session"))
             (ls  (hash-get mn "left_parent_seal"))
             (rs  (hash-get mn "right_parent_seal"))
             (lca (hash-get mn "lca_turn"))
             (dt  (hash-get mn "domain_tag"))
             (ms  (hash-get mn "merged_model_spec"))
             (mp  (hash-get mn "merged_policy_seal"))
             (adm (hash-get mn "admission"))
             (cur (hash-get mn "winner_cursor"))
             (mfs (hash-get mn "merge_fnv64_seal")))
         (and (string? tgt) (string? lid) (string? rid) (string? ls) (string? rs)
              (integer? lca) (integer? dt) (string? ms) (string? mp)
              (string? adm) (integer? cur) (string? mfs)
              (equal? mfs (compute-merge-seal tgt lid rid ls rs lca dt ms mp adm cur))))))

(def (compute-prune-seal (tgt : :string) (win : :string) (prn : :string)
                         (at-turn : :integer) (dtag : :integer)
                         (kms : :string) (kps : :string)
                         (pms : :string) (pps : :string)
                         (reason : :string)) => :string
  (tl-hex64 (fnv64-string
              (string-append "prune-v1|" tgt "|" win "|" prn "|"
                             (number->string at-turn) "|" (number->string dtag) "|"
                             kms "|" kps "|" pms "|" pps "|" reason))))

(def (verify-prune-edge pe)
  (and (hash-table? pe)
       (let ((tgt (hash-get pe "target_session"))
             (win (hash-get pe "winner_session"))
             (prn (hash-get pe "pruned_session"))
             (at  (hash-get pe "at_turn"))
             (dt  (hash-get pe "domain_tag"))
             (kms (hash-get pe "kept_model_spec"))
             (kps (hash-get pe "kept_policy_seal"))
             (pms (hash-get pe "pruned_model_spec"))
             (pps (hash-get pe "pruned_policy_seal"))
             (rsn (hash-get pe "reason"))
             (pfs (hash-get pe "prune_fnv64_seal")))
         (and (string? tgt) (string? win) (string? prn)
              (integer? at) (integer? dt)
              (string? kms) (string? kps)
              (string? pms) (string? pps)
              (string? rsn) (string? pfs)
              (equal? pfs (compute-prune-seal tgt win prn at dt kms kps pms pps rsn))))))

(def (expected-merged-policy-seal (base : :string) (dtag : :integer) (bundle-seals : :list)) => :string
  (tl-hex64
    (fnv64-string
      (apply string-append
             (cons (string-append "pol-v1|" base "|" (number->string dtag))
                   (map (lambda (e)
                          (string-append ";" (hash-get e "bundle_id") "=" (hash-get e "content_fnv64")))
                        bundle-seals))))))

(def (canonical-snapshot-payload sessions-ht (edges : :list)
                                 (forks : :list := '()) (merges : :list := '())
                                 (prunes : :list := '()))
  (let* ((sids (tl-sort-strings (hash-keys sessions-ht)))
         (sparts
           (map (lambda (sid)
                  (let ((cuts (or (hash-get sessions-ht sid) '())))
                    (apply string-append
                           (cons (string-append "S:" sid "=")
                                 (map (lambda (e)
                                        (string-append (or (hash-get e "cut_fnv64_seal") "") ","))
                                      cuts)))))
                sids))
         (eparts
           (map (lambda (ed)
                  (string-append
                    "E:" (or (hash-get ed "session_id") "") "|"
                    (number->string (or (hash-get ed "turn_idx") 0)) "|"
                    (or (hash-get ed "from_policy_seal") "") "|"
                    (or (hash-get ed "to_policy_seal") "") "|"
                    (or (hash-get ed "from_model") "") "|"
                    (or (hash-get ed "to_model") "") "|"
                    (or (hash-get ed "edge_fnv64_seal") "") ";"))
                edges))
         (fparts
           (if (null? forks)
             '()
             (cons "|F:"
                   (map (lambda (fe)
                          (string-append (or (hash-get fe "fork_fnv64_seal") "") ";"))
                        forks))))
         (mparts
           (if (null? merges)
             '()
             (cons "|M:"
                   (map (lambda (mn)
                          (string-append (or (hash-get mn "merge_fnv64_seal") "") ";"))
                        merges))))
         (pparts
           (if (null? prunes)
             '()
             (cons "|P:"
                   (map (lambda (pe)
                          (string-append (or (hash-get pe "prune_fnv64_seal") "") ";"))
                        prunes)))))
    (apply string-append
           (append (list +policy-timeline-schema+ "|") sparts (list "|") eparts fparts mparts pparts))))

(def %snapshot-required-keys
  '("schema" "sessions" "branch_edges" "fork_edges" "merge_nodes"
    "prune_edges" "outer_fnv64_seal" "full_doc_fnv64_seal"))

;; Reject any missing or unknown top-level key in a persisted timeline snapshot
;; (prevents key-rename tampering such as `"merge_nodes"` -> `"merge_nodas"`).
(def (verify-snapshot-top-keys doc) => :boolean
  (if (and (hash-table? doc)
           (let ((ks (hash-keys doc)))
             (and (fx= (length ks) (length %snapshot-required-keys))
                  (let lp ((req %snapshot-required-keys))
                    (cond ((null? req) #t)
                          ((hash-key? doc (car req)) (lp (cdr req)))
                          (else #f))))))
    #t
    #f))

;; Whole-document canonical JSON FNV-64 seal covering every nested field
;; (including `bundle_seals`, `registry_epoch`, `active_bank`, `from_kv_tier`,
;; `to_kv_tier`, and all top-level keys except `"full_doc_fnv64_seal"`).
(def (compute-full-snapshot-seal doc) => :string
  (let ((clean (make-hash-table)))
    (for-each
      (lambda (k)
        (unless (equal? k "full_doc_fnv64_seal")
          (hash-put! clean k (hash-get doc k))))
      (hash-keys doc))
    (tl-hex64 (fnv64-string (string-append "snap-full-v1|" (tl-canonical-json clean))))))

(defstruct dag-sealing-adapter () final: #t)

(defmethod {canonical-json dag-sealing-adapter}
  (lambda (_self val) (tl-canonical-json val)))
(defmethod {hex64 dag-sealing-adapter}
  (lambda (_self x) (tl-hex64 x)))
(defmethod {compute-timeline-cut-seal dag-sealing-adapter}
  (lambda (_self sid turn-idx cursor-tok model-spec domain-tag kv-tier policy-seal idwr-seal prev-seal)
    (compute-timeline-cut-seal sid turn-idx cursor-tok model-spec domain-tag kv-tier policy-seal idwr-seal prev-seal)))
(defmethod {verify-timeline-cut-entry dag-sealing-adapter}
  (lambda (_self ent expected-prev-seal)
    (verify-timeline-cut-entry ent expected-prev-seal)))
(defmethod {verify-chain-oldest-first dag-sealing-adapter}
  (lambda (_self cuts)
    (verify-chain-oldest-first cuts)))
(defmethod {dedupe-merge-bundle-seals dag-sealing-adapter}
  (lambda (_self left-seals right-seals)
    (dedupe-merge-bundle-seals left-seals right-seals)))
(defmethod {compute-lca-turn dag-sealing-adapter}
  (lambda (_self left-hist right-hist)
    (compute-lca-turn left-hist right-hist)))
(defmethod {compute-edge-seal dag-sealing-adapter}
  (lambda (_self sid tidx fp tp fm tm)
    (compute-edge-seal sid tidx fp tp fm tm)))
(defmethod {verify-edge dag-sealing-adapter}
  (lambda (_self ed)
    (verify-edge ed)))
(defmethod {compute-fork-seal dag-sealing-adapter}
  (lambda (_self src dst at-turn cut-seal dtag)
    (compute-fork-seal src dst at-turn cut-seal dtag)))
(defmethod {verify-fork-edge dag-sealing-adapter}
  (lambda (_self fe)
    (verify-fork-edge fe)))
(defmethod {compute-merge-seal dag-sealing-adapter}
  (lambda (_self tgt lid rid lseal rseal lca dtag mspec mpseal adm cur)
    (compute-merge-seal tgt lid rid lseal rseal lca dtag mspec mpseal adm cur)))
(defmethod {verify-merge-node dag-sealing-adapter}
  (lambda (_self mn)
    (verify-merge-node mn)))
(defmethod {compute-prune-seal dag-sealing-adapter}
  (lambda (_self tgt win prn at-turn dtag kms kps pms pps reason)
    (compute-prune-seal tgt win prn at-turn dtag kms kps pms pps reason)))
(defmethod {verify-prune-edge dag-sealing-adapter}
  (lambda (_self pe)
    (verify-prune-edge pe)))

(def (make-dag-sealing-iface)
  (DagSealingIface (make-dag-sealing-adapter)))
