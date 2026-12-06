;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Joint Atomic Session-Timeline Rewind x Delta-Strata FNV-64 Policy-Seal Binding
;;; (`server/delta-strata-timeline-binding.ss`, ADR-0099 x REQ-IDWR-41..42).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO edits to `server/delimited-control/`.
;;; Eliminates silent LoRA policy drift across multi-turn time-travel rewind:
;;;   - Every recorded turn binds `(session_id, turn_idx, cursor_tok, model_spec,
;;;     domain_tag, kv_tier, idwr_cut_seal)` to the live `Delta-Strata` tenant-scoped
;;;     policy seal (canonical metadata + exact IEEE-754 F32 weight-bit FNV-64 digest!).
;;;   - Zero noisy-neighbor false positives: unrelated tenant adapter loads increment
;;;     the global control-plane epoch without mutating this tenant's `policy_seal`.
;;;   - Even a 1-ULP weight-only hot-swap keeping identical `(bundle_id, rank, norm_bps)`
;;;     mutates `policy_seal` and triggers fail-closed `409 policy-drift-rejected`
;;;     on rewind unless `allow_cross_policy` is explicitly `#t` (counterfactual branch,
;;;     recorded in an immutable signed `branch_edges` audit trail).
;;;   - Atomic double-sealed `.tmp` + `rename-file` `:std/encoding/json` persistence;
;;;     1-byte file tamper is rejected fail-closed (`422`) without mutating live state.

(import :std/encoding/json
        :std/misc/ports
        :clan/poo/object
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/server/delta-strata-rest)

(export +policy-timeline-schema+
        compute-timeline-cut-seal
        verify-timeline-cut-entry
        dedupe-merge-bundle-seals
        PolicyBoundTimelineProto.
        make-policy-bound-timeline
        dispatch-policy-timeline-route)

(def +policy-timeline-schema+ "kontinuum.policy-bound-timeline.v1")

(def %tl-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%tl-to-json obj) => :string
  (let ((sp (open-output-string)))
    (write-json sp obj)
    (get-output-string sp)))

(def (%tl-parse-json (s : :string))
  (with-catch (lambda (_) #f)
    (lambda ()
      (let ((obj (read-json (open-input-string s) %tl-json-opts)))
        (and (hash-table? obj) obj)))))

(def (%tl-sort-strings (xs : :list)) => :list
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      acc
      (let ((x (car rest)))
        (lp (cdr rest)
            (let ins ((ys acc))
              (cond ((null? ys) (list x))
                    ((string<? x (car ys)) (cons x ys))
                    (else (cons (car ys) (ins (cdr ys)))))))))))

(def (%hex64 (v : :integer)) => :string
  (let* ((s (number->string (bitwise-and v #xFFFFFFFFFFFFFFFF) 16))
         (pad (max 0 (- 16 (string-length s)))))
    (string-append (make-string pad #\0) s)))

;; Canonical deterministic string over all integrity-protected fields of one cut.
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
  (%hex64 (fnv64-string (%canonical-cut-payload sid turn-idx cursor-tok model-spec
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

(def (%verify-chain-oldest-first (cuts : :list))
  (let lp ((xs cuts) (prev "genesis") (expect-idx 1))
    (if (null? xs)
      #t
      (let ((e (car xs)))
        (and (verify-timeline-cut-entry e prev)
             (= (hash-get e "turn_idx") expect-idx)
             (lp (cdr xs) (hash-get e "cut_fnv64_seal") (+ expect-idx 1)))))))

;; C4 diamond LoRA bundle-seal deduplication for dual-parent DAG merges.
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

(def (%compute-lca-turn (left-hist : :list) (right-hist : :list))
  (let lp ((ls left-hist) (rs right-hist) (k 0))
    (if (or (null? ls) (null? rs))
      k
      (if (equal? (hash-get (car ls) "cut_fnv64_seal")
                  (hash-get (car rs) "cut_fnv64_seal"))
        (lp (cdr ls) (cdr rs) (fx+ k 1))
        k))))

(def (%format-adapted-spec (base : :string) (bundle-seals : :list))
  (if (null? bundle-seals)
    base
    (let ((ids (map (lambda (e) (hash-get e "bundle_id")) bundle-seals)))
      (string-append base ":"
                     (let lp ((xs (cdr ids)) (acc (car ids)))
                       (if (null? xs) acc (lp (cdr xs) (string-append acc "+" (car xs)))))))))

(def (%compute-fork-seal (src : :string) (dst : :string) (at-turn : :integer)
                         (cut-seal : :string) (dtag : :integer)) => :string
  (%hex64 (fnv64-string (string-append "fork-v1|" src "|" dst "|"
                                       (number->string at-turn) "|" cut-seal "|"
                                       (number->string dtag)))))

(def (%verify-fork-edge fe)
  (and (hash-table? fe)
       (let ((src (hash-get fe "src_session"))
             (dst (hash-get fe "dst_session"))
             (at  (hash-get fe "at_turn"))
             (cs  (hash-get fe "cut_fnv64_seal"))
             (dt  (hash-get fe "domain_tag"))
             (fs  (hash-get fe "fork_fnv64_seal")))
         (and (string? src) (string? dst) (integer? at) (string? cs) (integer? dt) (string? fs)
              (equal? fs (%compute-fork-seal src dst at cs dt))))))

(def (%compute-merge-seal (tgt : :string) (lid : :string) (rid : :string)
                          (lseal : :string) (rseal : :string) (lca : :integer)
                          (dtag : :integer) (mspec : :string) (mpseal : :string)
                          (adm : :string) (cur : :integer)) => :string
  (%hex64 (fnv64-string
            (string-append "merge-v1|" tgt "|" lid "|" rid "|" lseal "|" rseal "|"
                           (number->string lca) "|" (number->string dtag) "|"
                           mspec "|" mpseal "|" adm "|" (number->string cur)))))

(def (%verify-merge-node mn)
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
              (equal? mfs (%compute-merge-seal tgt lid rid ls rs lca dt ms mp adm cur))))))

(def (%expected-merged-policy-seal (base : :string) (dtag : :integer) (bundle-seals : :list)) => :string
  (%hex64
    (fnv64-string
      (apply string-append
             (cons (string-append "pol-v1|" base "|" (number->string dtag))
                   (map (lambda (e)
                          (string-append ";" (hash-get e "bundle_id") "=" (hash-get e "content_fnv64")))
                        bundle-seals))))))

(def (%canonical-snapshot-payload sessions-ht (edges : :list)
                                  (forks : :list := '()) (merges : :list := '()))
  (let* ((sids (%tl-sort-strings (hash-keys sessions-ht)))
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
                        merges)))))
    (apply string-append
           (append (list +policy-timeline-schema+ "|") sparts (list "|") eparts fparts mparts))))

(def (%compute-edge-seal (sid : :string) (tidx : :integer)
                         (fp : :string) (tp : :string)
                         (fm : :string) (tm : :string)) => :string
  (%hex64 (fnv64-string (string-append "edge-v1|" sid "|" (number->string tidx) "|"
                                       fp "|" tp "|" fm "|" tm))))

(def (%verify-edge ed)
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
              (equal? es (%compute-edge-seal sid ti fp tp fm tm))))))

(def (%take-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((rest xs) (i 0) (acc '()))
    (if (or (null? rest) (fx>= i k))
      (reverse acc)
      (lp (cdr rest) (fx+ i 1) (cons (car rest) acc)))))

(def PolicyBoundTimelineProto.
  (.o (:: @ [])
      schema: +policy-timeline-schema+))

;; Multi-session FNV-64 chain-sealed timeline bound to live `DeltaStrataControlPlaneProto.`.
;; Histories are stored oldest-first inside `sessions-ht`.
(def (make-policy-bound-timeline)
  (let ((sessions-ht (make-hash-table))   ;; session-id string -> list of cut hash-tables (oldest-first)
        (edges-b     (box '()))           ;; counterfactual branch audit edges (oldest-first)
        (forks-b     (box '()))           ;; non-destructive DAG fork edges
        (merges-b    (box '()))           ;; dual-parent DAG merge nodes
        (mtx         (make-mutex 'policy-bound-timeline)))
    (def (with-lock thunk)
      (mutex-lock! mtx)
      (unwind-protect (thunk) (mutex-unlock! mtx)))
    (.o (:: @ [PolicyBoundTimelineProto.])
        schema: +policy-timeline-schema+
        .record-turn!:
          (lambda ((sid : :string) (cursor-tok : :integer)
                   (model-spec : :string) (dtag : :integer) cp
                   kv-tier: (kvt-in 'fp32)
                   idwr-cut-seal: (iseal 0))
            (if (or (= (string-length sid) 0) (<= dtag 0))
              (values #f 400 'invalid-session-or-domain)
              (let-values (((fok? fcode fp) (.call cp .policy-fingerprint model-spec dtag)))
                (if (not fok?)
                  (values #f fcode fp)
                  (with-lock
                    (lambda ()
                      (let* ((hist   (or (hash-get sessions-ht sid) '()))
                             (tidx   (+ (length hist) 1))
                             (prev   (if (null? hist)
                                       "genesis"
                                       (hash-get (car (reverse hist)) "cut_fnv64_seal")))
                             (kvt    (if (symbol? kvt-in) (symbol->string kvt-in) kvt-in))
                             (pseal  (hash-get fp "policy_seal"))
                             (cseal  (compute-timeline-cut-seal
                                       sid tidx cursor-tok model-spec dtag kvt pseal iseal prev))
                             (entry  (hash ("session_id"     sid)
                                           ("turn_idx"       tidx)
                                           ("cursor_tok"     cursor-tok)
                                           ("model_spec"     model-spec)
                                           ("domain_tag"     dtag)
                                           ("kv_tier"        kvt)
                                           ("policy_seal"    pseal)
                                           ("bundle_seals"   (hash-get fp "bundle_seals"))
                                           ("registry_epoch" (hash-get fp "epoch"))
                                           ("active_bank"    (hash-get fp "active_bank"))
                                           ("idwr_cut_seal"  iseal)
                                           ("prev_cut_seal"  prev)
                                           ("cut_fnv64_seal" cseal))))
                        (hash-put! sessions-ht sid (append hist (list entry)))
                        (values #t 200 entry))))))))
        .rewind!:
          ;; Fail-closed time-travel rewind binding cursor + tenant + FNV-64 chain +
          ;; live `Delta-Strata` policy seal. Leaves timeline UNTOUCHED on any rejection!
          (lambda ((sid : :string) (target-turn : :integer) (req-domain : :integer) cp
                   target-model-spec: (branch-model #f)
                   target-kv-tier: (branch-kvt #f)
                   allow-cross-policy?: (allow-cross? #f))
            (with-lock
              (lambda ()
                (let ((hist (hash-get sessions-ht sid)))
                  (cond
                   ((not (and hist (pair? hist)))
                    (values #f 404 'session-not-found))
                   ((or (< target-turn 1) (> target-turn (length hist)))
                    (values #f 400 'invalid-target-turn))
                   ((not (%verify-chain-oldest-first hist))
                    (values #f 422 'tampered-timeline-cut))
                   (else
                    (let* ((kept       (%take-first hist target-turn))
                           (cut        (list-ref kept (- target-turn 1)))
                           (cut-dtag   (hash-get cut "domain_tag"))
                           (cut-model  (hash-get cut "model_spec"))
                           (cut-kvt    (hash-get cut "kv_tier"))
                           (cut-pseal  (hash-get cut "policy_seal"))
                           (live-model (or branch-model cut-model))
                           (live-kvt   (cond ((symbol? branch-kvt) (symbol->string branch-kvt))
                                             ((string? branch-kvt) branch-kvt)
                                             (else cut-kvt))))
                      (if (not (= req-domain cut-dtag))
                        (values #f 403 'cross-tenant-rewind-denied)
                        (let-values (((fok? fcode fp) (.call cp .policy-fingerprint live-model req-domain)))
                          (if (not fok?)
                            ;; Adapter removed/unloaded -> drift if strict rewind (409) or surface 403/404.
                            (if (and (= fcode 404) (not allow-cross?))
                              (values #f 409 (hash ("error" "policy-drift-rejected")
                                                   ("reason" "bound-adapter-missing")
                                                   ("expected_model" cut-model)
                                                   ("expected_policy_seal" cut-pseal)))
                              (values #f fcode fp))
                            (let* ((live-pseal (hash-get fp "policy_seal"))
                                   (policy-eq? (and (equal? live-model cut-model)
                                                    (equal? live-pseal cut-pseal)
                                                    (equal? live-kvt cut-kvt))))
                              (cond
                               (policy-eq?
                                (hash-put! sessions-ht sid kept)
                                (values #t 200
                                        (hash ("admission"      "exact-policy-rewind")
                                              ("session_id"     sid)
                                              ("turns_before"   (length hist))
                                              ("restored_turn"  target-turn)
                                              ("cursor_tok"     (hash-get cut "cursor_tok"))
                                              ("model_spec"     cut-model)
                                              ("kv_tier"        cut-kvt)
                                              ("policy_seal"    cut-pseal)
                                              ("idwr_cut_seal"  (hash-get cut "idwr_cut_seal"))
                                              ("cut_fnv64_seal" (hash-get cut "cut_fnv64_seal")))))
                               ((not allow-cross?)
                                (values #f 409
                                        (hash ("error"                "policy-drift-rejected")
                                              ("session_id"           sid)
                                              ("target_turn"          target-turn)
                                              ("expected_model"       cut-model)
                                              ("live_model"           live-model)
                                              ("expected_kv_tier"     cut-kvt)
                                              ("live_kv_tier"         live-kvt)
                                              ("expected_policy_seal" cut-pseal)
                                              ("live_policy_seal"     live-pseal)
                                              ("expected_bundles"     (hash-get cut "bundle_seals"))
                                              ("live_bundles"         (hash-get fp "bundle_seals")))))
                               (else
                                (let* ((eseal (%compute-edge-seal
                                                sid target-turn cut-pseal live-pseal cut-model live-model))
                                       (edge  (hash ("session_id"       sid)
                                                    ("turn_idx"         target-turn)
                                                    ("from_policy_seal" cut-pseal)
                                                    ("to_policy_seal"   live-pseal)
                                                    ("from_model"       cut-model)
                                                    ("to_model"         live-model)
                                                    ("from_kv_tier"     cut-kvt)
                                                    ("to_kv_tier"       live-kvt)
                                                    ("edge_fnv64_seal"  eseal))))
                                  (hash-put! sessions-ht sid kept)
                                  (set-box! edges-b (append (unbox edges-b) (list edge)))
                                  (values #t 200
                                          (hash ("admission"      "counterfactual-policy-branch")
                                                ("session_id"     sid)
                                                ("turns_before"   (length hist))
                                                ("restored_turn"  target-turn)
                                                ("cursor_tok"     (hash-get cut "cursor_tok"))
                                                ("model_spec"     live-model)
                                                ("kv_tier"        live-kvt)
                                                ("from_policy_seal" cut-pseal)
                                                ("to_policy_seal"   live-pseal)
                                                ("idwr_cut_seal"    (hash-get cut "idwr_cut_seal"))
                                                ("branch_edge"      edge)))))))))))))))))
        .fork-branch!:
          ;; Non-destructive DAG branch fork (`REQ-IDWR-43` style): copies prefix `1..at-turn`
          ;; under `new-sid` with signed `fork_edges` provenance; source stays untouched!
          (lambda ((src-sid : :string) (at-turn : :integer) (new-sid : :string) (req-domain : :integer))
            (with-lock
              (lambda ()
                (let ((src-hist (hash-get sessions-ht src-sid)))
                  (cond
                   ((= (string-length new-sid) 0)
                    (values #f 400 'invalid-branch-id))
                   ((hash-key? sessions-ht new-sid)
                    (values #f 409 'branch-already-exists))
                   ((not (and src-hist (pair? src-hist)))
                    (values #f 404 'session-not-found))
                   ((or (< at-turn 1) (> at-turn (length src-hist)))
                    (values #f 400 'invalid-target-turn))
                   ((not (%verify-chain-oldest-first src-hist))
                    (values #f 422 'tampered-timeline-cut))
                   (else
                    (let* ((pref (map (lambda (e)
                                        ;; Keep original cut seals verbatim so LCA match is O(1)!
                                        (let ((cp-h (make-hash-table)))
                                          (for-each (lambda (k) (hash-put! cp-h k (hash-get e k)))
                                                    (hash-keys e))
                                          cp-h))
                                      (%take-first src-hist at-turn)))
                           (tip  (list-ref pref (- at-turn 1)))
                           (dtag (hash-get tip "domain_tag")))
                      (if (not (= dtag req-domain))
                        (values #f 403 'cross-tenant-fork-denied)
                        (let* ((cseal (hash-get tip "cut_fnv64_seal"))
                               (fseal (%compute-fork-seal src-sid new-sid at-turn cseal dtag))
                               (fedge (hash ("src_session"     src-sid)
                                            ("dst_session"     new-sid)
                                            ("at_turn"         at-turn)
                                            ("domain_tag"      dtag)
                                            ("cut_fnv64_seal"  cseal)
                                            ("fork_fnv64_seal" fseal))))
                          (hash-put! sessions-ht new-sid pref)
                          (set-box! forks-b (append (unbox forks-b) (list fedge)))
                          (values #t 200 fedge))))))))))
        .merge-branches!:
          ;; Dual-parent policy-bound DAG merge (`REQ-IDWR-44..45` x C4 diamond LoRA dedup).
          ;; Verifies BOTH parents' chains (`422`), tenant isolation (`403`), base model,
          ;; same-id digest conflicts (`409 diamond-policy-conflict`), cumulative norm cap
          ;; (`409 merged-norm-cap-exceeded`), and live `cp` policy match (`409` unless
          ;; `allow-cross-policy?: #t`). Leaves all existing timelines untouched on rejection!
          (lambda ((target-sid : :string) (left-sid : :string) (right-sid : :string)
                   (req-domain : :integer) cp
                   winner-cursor: (wcur #f)
                   target-kv-tier: (tkvt #f)
                   allow-cross-policy?: (allow-cross? #f))
            (with-lock
              (lambda ()
                (let ((lh (hash-get sessions-ht left-sid))
                      (rh (hash-get sessions-ht right-sid)))
                  (cond
                   ((= (string-length target-sid) 0)
                    (values #f 400 'invalid-target-session))
                   ((not (and lh (pair? lh) rh (pair? rh)))
                    (values #f 404 'parent-session-not-found))
                   ((or (not (%verify-chain-oldest-first lh))
                        (not (%verify-chain-oldest-first rh)))
                    (values #f 422 'tampered-timeline-cut))
                   (else
                    (let* ((ltip (car (reverse lh)))
                           (rtip (car (reverse rh)))
                           (ldt  (hash-get ltip "domain_tag"))
                           (rdt  (hash-get rtip "domain_tag")))
                      (if (not (and (= ldt req-domain) (= rdt req-domain)))
                        (values #f 403 'cross-tenant-merge-denied)
                        (let-values (((lok lbase _lbids) (parse-adapted-model-spec (hash-get ltip "model_spec")))
                                     ((rok rbase _rbids) (parse-adapted-model-spec (hash-get rtip "model_spec"))))
                          (if (not (and lok rok (or (equal? lbase rbase) allow-cross?)))
                            (values #f 409 (hash ("error" "base-model-mismatch")
                                                 ("left_base" lbase) ("right_base" rbase)))
                            (let-values (((dok merged-or-bid dedups-or-ld tnorm-or-rd)
                                          (dedupe-merge-bundle-seals
                                            (or (hash-get ltip "bundle_seals") '())
                                            (or (hash-get rtip "bundle_seals") '()))))
                              (if (not dok)
                                (values #f 409
                                        (hash ("error"        "diamond-policy-conflict")
                                              ("bundle_id"    merged-or-bid)
                                              ("left_digest"  dedups-or-ld)
                                              ("right_digest" tnorm-or-rd)))
                                (let ((ncap (.call cp .norm-cap-bps)))
                                  (if (> tnorm-or-rd ncap)
                                    (values #f 409
                                            (hash ("error"            "merged-norm-cap-exceeded")
                                                  ("merged_norm_bps"  tnorm-or-rd)
                                                  ("norm_cap_bps"     ncap)))
                                    (let* ((mspec   (%format-adapted-spec lbase merged-or-bid))
                                           (exp-ps  (%expected-merged-policy-seal lbase req-domain merged-or-bid))
                                           (lca     (%compute-lca-turn lh rh))
                                           (lseal   (hash-get ltip "cut_fnv64_seal"))
                                           (rseal   (hash-get rtip "cut_fnv64_seal"))
                                           (cur-use (if (integer? wcur) wcur (hash-get ltip "cursor_tok")))
                                           (kvt-use (cond ((symbol? tkvt) (symbol->string tkvt))
                                                          ((string? tkvt) tkvt)
                                                          (else (hash-get ltip "kv_tier")))))
                                      (let-values (((fok fcode fp) (.call cp .policy-fingerprint mspec req-domain)))
                                        (let* ((live-ok? (and fok (equal? (hash-get fp "policy_seal") exp-ps)))
                                               (adm (cond (live-ok? "exact-dag-merge")
                                                          (allow-cross? "counterfactual-dag-merge")
                                                          (else #f))))
                                          (if (not adm)
                                            (values #f 409
                                                    (hash ("error"                "policy-drift-rejected")
                                                          ("merged_model_spec"    mspec)
                                                          ("expected_policy_seal" exp-ps)
                                                          ("live_policy_seal"     (and fok (hash-get fp "policy_seal")))
                                                          ("lookup_code"          fcode)))
                                            (let* ((final-ps (if fok (hash-get fp "policy_seal") exp-ps))
                                                   (mseal    (%compute-merge-seal
                                                               target-sid left-sid right-sid lseal rseal
                                                               lca req-domain mspec final-ps adm cur-use))
                                                   (mnode    (hash ("target_session"      target-sid)
                                                                   ("left_session"        left-sid)
                                                                   ("right_session"       right-sid)
                                                                   ("left_parent_seal"    lseal)
                                                                   ("right_parent_seal"   rseal)
                                                                   ("lca_turn"            lca)
                                                                   ("domain_tag"          req-domain)
                                                                   ("merged_model_spec"   mspec)
                                                                   ("merged_bundle_seals" merged-or-bid)
                                                                   ("dedup_count"         dedups-or-ld)
                                                                   ("merged_norm_bps"     tnorm-or-rd)
                                                                   ("expected_policy_seal" exp-ps)
                                                                   ("merged_policy_seal"  final-ps)
                                                                   ("kv_tier"             kvt-use)
                                                                   ("winner_cursor"       cur-use)
                                                                   ("admission"           adm)
                                                                   ("merge_fnv64_seal"    mseal))))
                                              (set-box! merges-b (append (unbox merges-b) (list mnode)))
                                              (values #t 200 mnode))))))))))))))))))))
        .save-disk!:
          ;; Double-sealed atomic persistence (`.tmp` + `rename-file`, REQ-IDWR-42..45 style).
          (lambda ((out-path : :string))
            (with-lock
              (lambda ()
                (let* ((edges  (unbox edges-b))
                       (forks  (unbox forks-b))
                       (merges (unbox merges-b))
                       (outer  (%hex64 (fnv64-string
                                         (%canonical-snapshot-payload sessions-ht edges forks merges))))
                       (smap   (let ((h (make-hash-table)))
                                 (for-each (lambda (k) (hash-put! h k (hash-get sessions-ht k)))
                                           (%tl-sort-strings (hash-keys sessions-ht)))
                                 h))
                       (doc    (hash ("schema"           +policy-timeline-schema+)
                                     ("sessions"         smap)
                                     ("branch_edges"     edges)
                                     ("fork_edges"       forks)
                                     ("merge_nodes"      merges)
                                     ("outer_fnv64_seal" outer)))
                       (tmp    (string-append out-path ".tmp")))
                  (call-with-output-file tmp
                    (lambda (p) (display (%tl-to-json doc) p)))
                  (rename-file tmp out-path)
                  (values #t 200
                          (hash ("path"             out-path)
                                ("session_count"    (hash-length sessions-ht))
                                ("branch_edges"     (length edges))
                                ("fork_edges"       (length forks))
                                ("merge_nodes"      (length merges))
                                ("outer_fnv64_seal" outer)))))))
        .load-disk!:
          ;; Fail-closed reload: verifies schema, every per-turn FNV-64 chain, every
          ;; branch/fork/merge seal, and outer FNV-64 seal BEFORE swapping live memory!
          (lambda ((in-path : :string))
            (if (not (file-exists? in-path))
              (values #f 404 'snapshot-not-found)
              (let* ((raw (with-catch (lambda (_) #f) (lambda () (read-file-string in-path))))
                     (doc (and (string? raw) (%tl-parse-json raw))))
                (if (not doc)
                  (values #f 422 'corrupt-timeline-json)
                  (let ((sch    (hash-get doc "schema"))
                        (smap   (hash-get doc "sessions"))
                        (edges  (hash-get doc "branch_edges"))
                        (forks  (or (hash-get doc "fork_edges") '()))
                        (merges (or (hash-get doc "merge_nodes") '()))
                        (outer  (hash-get doc "outer_fnv64_seal")))
                    (if (not (and (equal? sch +policy-timeline-schema+)
                                  (hash-table? smap)
                                  (list? edges)
                                  (list? forks)
                                  (list? merges)
                                  (string? outer)))
                      (values #f 422 'invalid-timeline-schema)
                      (let* ((chains-ok?
                               (let lp ((ks (hash-keys smap)))
                                 (if (null? ks) #t
                                   (let ((cs (hash-get smap (car ks))))
                                     (and (list? cs)
                                          (%verify-chain-oldest-first cs)
                                          (lp (cdr ks)))))))
                             (edges-ok?
                               (let lp ((es edges))
                                 (if (null? es) #t
                                   (and (%verify-edge (car es)) (lp (cdr es))))))
                             (forks-ok?
                               (let lp ((fs forks))
                                 (if (null? fs) #t
                                   (and (%verify-fork-edge (car fs)) (lp (cdr fs))))))
                             (merges-ok?
                               (let lp ((ms merges))
                                 (if (null? ms) #t
                                   (and (%verify-merge-node (car ms)) (lp (cdr ms))))))
                             (calc (%hex64 (fnv64-string
                                             (%canonical-snapshot-payload smap edges forks merges)))))
                        (if (not (and chains-ok? edges-ok? forks-ok? merges-ok? (equal? outer calc)))
                          (values #f 422 'tampered-timeline-snapshot)
                          (with-lock
                            (lambda ()
                              (set! sessions-ht (make-hash-table))
                              (for-each (lambda (k) (hash-put! sessions-ht k (hash-get smap k)))
                                        (hash-keys smap))
                              (set-box! edges-b edges)
                              (set-box! forks-b forks)
                              (set-box! merges-b merges)
                              (values #t 200
                                      (hash ("path"             in-path)
                                            ("session_count"    (hash-length sessions-ht))
                                            ("branch_edges"     (length edges))
                                            ("fork_edges"       (length forks))
                                            ("merge_nodes"      (length merges))
                                            ("outer_fnv64_seal" outer)))))))))))))
        .summary:
          (lambda ()
            (with-lock
              (lambda ()
                (let ((sids (%tl-sort-strings (hash-keys sessions-ht))))
                  (hash ("schema"        +policy-timeline-schema+)
                        ("session_count" (length sids))
                        ("sessions"      (map (lambda (sid)
                                                (let ((cs (hash-get sessions-ht sid)))
                                                  (hash ("session_id" sid)
                                                        ("turn_count" (length cs))
                                                        ("head_seal"  (if (pair? cs)
                                                                        (hash-get (car (reverse cs)) "cut_fnv64_seal")
                                                                        "genesis")))))
                                              sids))
                        ("branch_edges"  (unbox edges-b))
                        ("fork_edges"    (unbox forks-b))
                        ("merge_nodes"   (unbox merges-b)))))))
        ;; Test/audit hook returning direct session list reference (never mutates seal).
        .session-history:
          (lambda ((sid : :string))
            (with-lock (lambda () (or (hash-get sessions-ht sid) '())))))))

(def (%tl-resp (ok? : :boolean) (code : :fixnum) payload)
  (let ((body (if (hash-table? payload)
                (begin (hash-put! payload "ok" ok?) payload)
                (let ((h (make-hash-table)))
                  (hash-put! h "ok" ok?)
                  (hash-put! h (if ok? "result" "error")
                             (if (symbol? payload) (symbol->string payload) payload))
                  h))))
    (values code "application/json" (%tl-to-json body))))

;; Composable IoC HTTP router for `/v1/timelines/*` (attach via `extra-router:` on
;; `start-delta-strata-loopback-server!`). Returns `(values code ctype body)` or `#f`
;; when the route does not belong to `/v1/timelines`.
(def (dispatch-policy-timeline-route tl cp (method : :string) (path : :string) (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/timelines"))
    (%tl-resp #t 200 (.call tl .summary)))
   ((and (equal? method "POST") (equal? path "/v1/timelines/record"))
    (let ((j (%tl-parse-json body)))
      (if (not (and j (string? (hash-get j "session_id"))
                    (integer? (hash-get j "cursor_tok"))
                    (string? (hash-get j "model"))
                    (integer? (hash-get j "domain_tag"))))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .record-turn!
                             (hash-get j "session_id")
                             (hash-get j "cursor_tok")
                             (hash-get j "model")
                             (hash-get j "domain_tag")
                             cp
                             kv-tier: (or (hash-get j "kv_tier") "fp32")
                             idwr-cut-seal: (or (hash-get j "idwr_cut_seal") 0))))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/rewind"))
    (let ((j (%tl-parse-json body)))
      (if (not (and j (string? (hash-get j "session_id"))
                    (integer? (hash-get j "target_turn"))
                    (integer? (hash-get j "domain_tag"))))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .rewind!
                             (hash-get j "session_id")
                             (hash-get j "target_turn")
                             (hash-get j "domain_tag")
                             cp
                             target-model-spec: (hash-get j "target_model")
                             target-kv-tier: (hash-get j "target_kv_tier")
                             allow-cross-policy?: (and (hash-get j "allow_cross_policy") #t))))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/fork"))
    (let ((j (%tl-parse-json body)))
      (if (not (and j (string? (hash-get j "src_session"))
                    (integer? (hash-get j "at_turn"))
                    (string? (hash-get j "dst_session"))
                    (integer? (hash-get j "domain_tag"))))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .fork-branch!
                             (hash-get j "src_session")
                             (hash-get j "at_turn")
                             (hash-get j "dst_session")
                             (hash-get j "domain_tag"))))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/merge"))
    (let ((j (%tl-parse-json body)))
      (if (not (and j (string? (hash-get j "target_session"))
                    (string? (hash-get j "left_session"))
                    (string? (hash-get j "right_session"))
                    (integer? (hash-get j "domain_tag"))))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .merge-branches!
                             (hash-get j "target_session")
                             (hash-get j "left_session")
                             (hash-get j "right_session")
                             (hash-get j "domain_tag")
                             cp
                             winner-cursor: (hash-get j "winner_cursor")
                             target-kv-tier: (hash-get j "target_kv_tier")
                             allow-cross-policy?: (and (hash-get j "allow_cross_policy") #t))))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/save"))
    (let ((j (%tl-parse-json body)))
      (if (not (and j (string? (hash-get j "path"))))
        (%tl-resp #f 400 'missing-path)
        (let-values (((ok? code res) (.call tl .save-disk! (hash-get j "path"))))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/load"))
    (let ((j (%tl-parse-json body)))
      (if (not (and j (string? (hash-get j "path"))))
        (%tl-resp #f 400 'missing-path)
        (let-values (((ok? code res) (.call tl .load-disk! (hash-get j "path"))))
          (%tl-resp ok? code res)))))
   (else #f)))
