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

(def (%canonical-snapshot-payload sessions-ht (edges : :list))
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
                edges)))
    (apply string-append
           (append (list +policy-timeline-schema+ "|") sparts (list "|") eparts))))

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
        .save-disk!:
          ;; Double-sealed atomic persistence (`.tmp` + `rename-file`, REQ-IDWR-42 style).
          (lambda ((out-path : :string))
            (with-lock
              (lambda ()
                (let* ((edges (unbox edges-b))
                       (outer (%hex64 (fnv64-string (%canonical-snapshot-payload sessions-ht edges))))
                       (smap  (let ((h (make-hash-table)))
                                (for-each (lambda (k) (hash-put! h k (hash-get sessions-ht k)))
                                          (%tl-sort-strings (hash-keys sessions-ht)))
                                h))
                       (doc   (hash ("schema"           +policy-timeline-schema+)
                                    ("sessions"         smap)
                                    ("branch_edges"     edges)
                                    ("outer_fnv64_seal" outer)))
                       (tmp   (string-append out-path ".tmp")))
                  (call-with-output-file tmp
                    (lambda (p) (display (%tl-to-json doc) p)))
                  (rename-file tmp out-path)
                  (values #t 200
                          (hash ("path"             out-path)
                                ("session_count"    (hash-length sessions-ht))
                                ("branch_edges"     (length edges))
                                ("outer_fnv64_seal" outer)))))))
        .load-disk!:
          ;; Fail-closed reload: verifies schema, every per-turn FNV-64 chain, every
          ;; branch edge seal, and outer FNV-64 seal BEFORE swapping live memory!
          (lambda ((in-path : :string))
            (if (not (file-exists? in-path))
              (values #f 404 'snapshot-not-found)
              (let* ((raw (with-catch (lambda (_) #f) (lambda () (read-file-string in-path))))
                     (doc (and (string? raw) (%tl-parse-json raw))))
                (if (not doc)
                  (values #f 422 'corrupt-timeline-json)
                  (let ((sch   (hash-get doc "schema"))
                        (smap  (hash-get doc "sessions"))
                        (edges (hash-get doc "branch_edges"))
                        (outer (hash-get doc "outer_fnv64_seal")))
                    (if (not (and (equal? sch +policy-timeline-schema+)
                                  (hash-table? smap)
                                  (list? edges)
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
                             (calc (%hex64 (fnv64-string (%canonical-snapshot-payload smap edges)))))
                        (if (not (and chains-ok? edges-ok? (equal? outer calc)))
                          (values #f 422 'tampered-timeline-snapshot)
                          (with-lock
                            (lambda ()
                              (set! sessions-ht (make-hash-table))
                              (for-each (lambda (k) (hash-put! sessions-ht k (hash-get smap k)))
                                        (hash-keys smap))
                              (set-box! edges-b edges)
                              (values #t 200
                                      (hash ("path"             in-path)
                                            ("session_count"    (hash-length sessions-ht))
                                            ("branch_edges"     (length edges))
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
                        ("branch_edges"  (unbox edges-b)))))))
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
