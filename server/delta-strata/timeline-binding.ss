;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Joint Atomic Session-Timeline Rewind x Delta-Strata FNV-64 Policy-Seal Binding
;;; (`server/delta-strata/timeline-binding.ss`, ADR-0099 x REQ-IDWR-41..42).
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

(import :std/misc/ports
        :clan/poo/object
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/delta-strata/rest
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export +policy-timeline-schema+
        compute-timeline-cut-seal
        verify-timeline-cut-entry
        dedupe-merge-bundle-seals
        PolicyBoundTimelineProto.
        make-policy-bound-timeline
        dispatch-policy-timeline-route)

(def %tl-atomic-seq-mu (make-mutex 'timeline-atomic-write-seq))
(def %tl-atomic-seq 0)

(def (%tl-write-atomic-string! (out-path : :string) (payload : :string))
  (let* ((seq (begin
                (mutex-lock! %tl-atomic-seq-mu)
                (try
                  (set! %tl-atomic-seq (fx+ %tl-atomic-seq 1))
                  %tl-atomic-seq
                  (finally (mutex-unlock! %tl-atomic-seq-mu)))))
         (tmp (string-append out-path ".tl." (number->string (##os-getpid)) "."
                             (number->string seq) ".tmp"))
         (renamed? #f))
    (try
      (call-with-output-file (list path: tmp create: 'maybe truncate: #t)
        (lambda (p)
          (display payload p)
          (force-output p)))
      (rename-file tmp out-path)
      (set! renamed? #t)
      (finally
        (unless renamed?
          (with-catch void (lambda () (when (file-exists? tmp) (delete-file tmp)))))))))

(def (%copy-cut-hash e)
  (let ((cp-h (make-hash-table)))
    (for-each (lambda (k) (hash-put! cp-h k (hash-get e k))) (hash-keys e))
    cp-h))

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
        (prunes-b    (box '()))           ;; sealed failed-branch policy prune audit edges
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
                   ((not (verify-chain-oldest-first hist))
                    (values #f 422 'tampered-timeline-cut))
                   (else
                    (let* ((kept       (tl-take-first hist target-turn))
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
                                (let* ((eseal (compute-edge-seal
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
                   ((not (verify-chain-oldest-first src-hist))
                    (values #f 422 'tampered-timeline-cut))
                   (else
                    (let* ((pref (map (lambda (e)
                                        ;; Keep original cut seals verbatim so LCA match is O(1)!
                                        (let ((cp-h (make-hash-table)))
                                          (for-each (lambda (k) (hash-put! cp-h k (hash-get e k)))
                                                    (hash-keys e))
                                          cp-h))
                                      (tl-take-first src-hist at-turn)))
                           (tip  (list-ref pref (- at-turn 1)))
                           (dtag (hash-get tip "domain_tag")))
                      (if (not (= dtag req-domain))
                        (values #f 403 'cross-tenant-fork-denied)
                        (let* ((cseal (hash-get tip "cut_fnv64_seal"))
                               (fseal (compute-fork-seal src-sid new-sid at-turn cseal dtag))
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
                   allow-cross-policy?: (allow-cross? #f)
                   materialize?: (mat? #f))
            (with-lock
              (lambda ()
                (let ((lh (hash-get sessions-ht left-sid))
                      (rh (hash-get sessions-ht right-sid)))
                  (cond
                   ((= (string-length target-sid) 0)
                    (values #f 400 'invalid-target-session))
                   ((and mat? (hash-key? sessions-ht target-sid))
                    (values #f 409 'target-session-already-exists))
                   ((not (and lh (pair? lh) rh (pair? rh)))
                    (values #f 404 'parent-session-not-found))
                   ((or (not (verify-chain-oldest-first lh))
                        (not (verify-chain-oldest-first rh)))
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
                                    (let* ((mspec   (format-adapted-spec lbase merged-or-bid))
                                           (exp-ps  (expected-merged-policy-seal lbase req-domain merged-or-bid))
                                           (lca     (compute-lca-turn lh rh))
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
                                                   (mseal    (compute-merge-seal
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
                                                                   ("materialized"        (and mat? #t))
                                                                   ("merge_fnv64_seal"    mseal))))
                                              (when mat?
                                                ;; Materialize live continuable session `target-sid`:
                                                ;; copy shared `1..lca` prefix verbatim + append Turn `lca + 1`.
                                                (let* ((pref   (map %copy-cut-hash (tl-take-first lh lca)))
                                                       (tidx   (+ lca 1))
                                                       (prev   (if (> lca 0)
                                                                 (hash-get (car (reverse pref)) "cut_fnv64_seal")
                                                                 "genesis"))
                                                       (miseal (fnv64-string mseal))
                                                       (cseal  (compute-timeline-cut-seal
                                                                 target-sid tidx cur-use mspec req-domain
                                                                 kvt-use final-ps miseal prev))
                                                       (mcut   (hash ("session_id"         target-sid)
                                                                     ("turn_idx"           tidx)
                                                                     ("cursor_tok"         cur-use)
                                                                     ("model_spec"         mspec)
                                                                     ("domain_tag"         req-domain)
                                                                     ("kv_tier"            kvt-use)
                                                                     ("policy_seal"        final-ps)
                                                                     ("bundle_seals"       merged-or-bid)
                                                                     ("registry_epoch"     (if fok (hash-get fp "epoch") (.call cp .current-epoch)))
                                                                     ("active_bank"        (if fok (hash-get fp "active_bank") 0))
                                                                     ("idwr_cut_seal"      miseal)
                                                                     ("prev_cut_seal"      prev)
                                                                     ("cut_fnv64_seal"     cseal)
                                                                     ("merge_fnv64_seal"   mseal)
                                                                     ("left_parent_seal"   lseal)
                                                                     ("right_parent_seal"  rseal))))
                                                  (hash-put! sessions-ht target-sid (append pref (list mcut)))
                                                  (hash-put! mnode "materialized_turn" tidx)
                                                  (hash-put! mnode "materialized_cut_seal" cseal)))
                                              (set-box! merges-b (append (unbox merges-b) (list mnode)))
                                              (values #t 200 mnode))))))))))))))))))))
        .record-prune-edge!:
          ;; Record an immutable FNV-64 sealed audit edge when a single-survivor merge
          ;; isolates the verified winner from a failed branch's degraded LoRA policy.
          (lambda ((target-sid : :string) (winner-sid : :string) (pruned-sid : :string)
                   (at-turn : :integer) (dtag : :integer)
                   (kept-model : :string) (kept-pseal : :string)
                   (pruned-model : :string) (pruned-pseal : :string)
                   reason: (rsn "failed-branch-verification"))
            (if (or (= (string-length target-sid) 0)
                    (= (string-length winner-sid) 0)
                    (= (string-length pruned-sid) 0)
                    (< at-turn 1) (<= dtag 0)
                    (not (string? rsn)) (= (string-length rsn) 0))
              (values #f 400 'invalid-prune-edge-fields)
              (with-lock
                (lambda ()
                  (let* ((pseal (compute-prune-seal
                                  target-sid winner-sid pruned-sid at-turn dtag
                                  kept-model kept-pseal pruned-model pruned-pseal rsn))
                         (edge  (hash ("target_session"     target-sid)
                                      ("winner_session"     winner-sid)
                                      ("pruned_session"     pruned-sid)
                                      ("at_turn"            at-turn)
                                      ("domain_tag"         dtag)
                                      ("kept_model_spec"    kept-model)
                                      ("kept_policy_seal"   kept-pseal)
                                      ("pruned_model_spec"  pruned-model)
                                      ("pruned_policy_seal" pruned-pseal)
                                      ("reason"             rsn)
                                      ("prune_fnv64_seal"   pseal))))
                    (set-box! prunes-b (append (unbox prunes-b) (list edge)))
                    (values #t 200 edge))))))
        .save-disk!:
          ;; Whole-document canonical-JSON double-sealed PID+seq atomic persistence (ADR-0181, REQ-JPROTO-103).
          (lambda ((out-path : :string))
            (with-lock
              (lambda ()
                (let* ((edges  (unbox edges-b))
                       (forks  (unbox forks-b))
                       (merges (unbox merges-b))
                       (prunes (unbox prunes-b))
                       (outer  (tl-hex64 (fnv64-string
                                         (canonical-snapshot-payload
                                           sessions-ht edges forks merges prunes))))
                       (smap   (let ((h (make-hash-table)))
                                 (for-each (lambda (k) (hash-put! h k (hash-get sessions-ht k)))
                                           (tl-sort-strings (hash-keys sessions-ht)))
                                 h))
                       (doc    (hash ("schema"           +policy-timeline-schema+)
                                     ("sessions"         smap)
                                     ("branch_edges"     edges)
                                     ("fork_edges"       forks)
                                     ("merge_nodes"      merges)
                                     ("prune_edges"      prunes)
                                     ("outer_fnv64_seal" outer)))
                       (fseal  (compute-full-snapshot-seal doc)))
                  (hash-put! doc "full_doc_fnv64_seal" fseal)
                  (%tl-write-atomic-string! out-path (tl-canonical-json doc))
                  (values #t 200
                          (hash ("path"                out-path)
                                ("session_count"       (hash-length sessions-ht))
                                ("branch_edges"        (length edges))
                                ("fork_edges"          (length forks))
                                ("merge_nodes"         (length merges))
                                ("prune_edges"         (length prunes))
                                ("outer_fnv64_seal"    outer)
                                ("full_doc_fnv64_seal" fseal)))))))
        .load-disk!:
          ;; Fail-closed reload: enforces exact top-level key set, canonical raw-byte parity,
          ;; whole-document `full_doc_fnv64_seal`, per-turn FNV-64 chain, every branch/fork/
          ;; merge/prune seal, and `outer_fnv64_seal` BEFORE swapping live memory!
          (lambda ((in-path : :string))
            (if (not (file-exists? in-path))
              (values #f 404 'snapshot-not-found)
              (let* ((raw (with-catch (lambda (_) #f) (lambda () (read-file-string in-path))))
                     (doc (and (string? raw) (tl-parse-json raw))))
                (if (not doc)
                  (values #f 422 'corrupt-timeline-json)
                  (if (not (verify-snapshot-top-keys doc))
                    (values #f 422 'invalid-timeline-schema)
                    (let ((sch    (hash-get doc "schema"))
                          (smap   (hash-get doc "sessions"))
                          (edges  (hash-get doc "branch_edges"))
                          (forks  (hash-get doc "fork_edges"))
                          (merges (hash-get doc "merge_nodes"))
                          (prunes (hash-get doc "prune_edges"))
                          (outer  (hash-get doc "outer_fnv64_seal"))
                          (fseal  (hash-get doc "full_doc_fnv64_seal")))
                      (if (not (and (equal? sch +policy-timeline-schema+)
                                    (hash-table? smap)
                                    (list? edges)
                                    (list? forks)
                                    (list? merges)
                                    (list? prunes)
                                    (string? outer)
                                    (string? fseal)))
                        (values #f 422 'invalid-timeline-schema)
                        (let* ((chains-ok?
                                 (let lp ((ks (hash-keys smap)))
                                   (if (null? ks) #t
                                     (let ((cs (hash-get smap (car ks))))
                                       (and (list? cs)
                                            (verify-chain-oldest-first cs)
                                            (lp (cdr ks)))))))
                               (edges-ok?
                                 (let lp ((es edges))
                                   (if (null? es) #t
                                     (and (verify-edge (car es)) (lp (cdr es))))))
                               (forks-ok?
                                 (let lp ((fs forks))
                                   (if (null? fs) #t
                                     (and (verify-fork-edge (car fs)) (lp (cdr fs))))))
                               (merges-ok?
                                 (let lp ((ms merges))
                                   (if (null? ms) #t
                                     (and (verify-merge-node (car ms)) (lp (cdr ms))))))
                               (prunes-ok?
                                 (let lp ((ps prunes))
                                   (if (null? ps) #t
                                     (and (verify-prune-edge (car ps)) (lp (cdr ps))))))
                               (calc  (tl-hex64 (fnv64-string
                                                (canonical-snapshot-payload
                                                  smap edges forks merges prunes))))
                               (fcalc (compute-full-snapshot-seal doc))
                               (raw-ok? (string=? raw (tl-canonical-json doc))))
                          (if (not (and chains-ok? edges-ok? forks-ok? merges-ok? prunes-ok?
                                        (equal? outer calc)
                                        (equal? fseal fcalc)
                                        raw-ok?))
                            (values #f 422 'tampered-timeline-snapshot)
                            (with-lock
                              (lambda ()
                                (set! sessions-ht (make-hash-table))
                                (for-each (lambda (k) (hash-put! sessions-ht k (hash-get smap k)))
                                          (hash-keys smap))
                                (set-box! edges-b edges)
                                (set-box! forks-b forks)
                                (set-box! merges-b merges)
                                (set-box! prunes-b prunes)
                                (values #t 200
                                        (hash ("path"                in-path)
                                              ("session_count"       (hash-length sessions-ht))
                                              ("branch_edges"        (length edges))
                                              ("fork_edges"          (length forks))
                                              ("merge_nodes"         (length merges))
                                              ("prune_edges"         (length prunes))
                                              ("outer_fnv64_seal"    outer)
                                              ("full_doc_fnv64_seal" fseal))))))))))))))
        .summary:
          (lambda ()
            (with-lock
              (lambda ()
                (let ((sids (tl-sort-strings (hash-keys sessions-ht))))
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
                        ("merge_nodes"   (unbox merges-b))
                        ("prune_edges"   (unbox prunes-b)))))))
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
    (values code "application/json" (tl-to-json body))))

;; Composable IoC HTTP router for `/v1/timelines/*` (attach via `extra-router:` on
;; `start-delta-strata-loopback-server!`). Returns `(values code ctype body)` or `#f`
;; when the route does not belong to `/v1/timelines`.
(def (dispatch-policy-timeline-route tl cp (method : :string) (path : :string) (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/timelines"))
    (%tl-resp #t 200 (.call tl .summary)))
   ((and (equal? method "POST") (equal? path "/v1/timelines/record"))
    (let* ((j    (tl-parse-json body))
           (sid  (rc-opt-string j "session_id" 'invalid))
           (ctok (rc-opt-exact-int j "cursor_tok" 'invalid 0 +rc-max-u32+))
           (mdl  (rc-opt-string j "model" 'invalid))
           (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
           (kvt  (rc-opt-string j "kv_tier" "fp32"))
           (cut  (rc-opt-exact-int j "idwr_cut_seal" 0 0 +rc-max-u64+)))
      (if (rc-any-invalid? (list sid ctok mdl dtag kvt cut))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .record-turn! sid ctok mdl dtag cp
                             kv-tier: kvt
                             idwr-cut-seal: cut)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/rewind"))
    (let* ((j     (tl-parse-json body))
           (sid   (rc-opt-string j "session_id" 'invalid))
           (tturn (rc-opt-exact-int j "target_turn" 'invalid 0 +rc-max-u32+))
           (dtag  (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
           (tmdl  (rc-opt-string j "target_model" #f))
           (tkvt  (rc-opt-string j "target_kv_tier" #f))
           (xpol? (rc-opt-bool j "allow_cross_policy" #f)))
      (if (rc-any-invalid? (list sid tturn dtag tmdl tkvt xpol?))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .rewind! sid tturn dtag cp
                             target-model-spec: tmdl
                             target-kv-tier: tkvt
                             allow-cross-policy?: xpol?)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/fork"))
    (let* ((j    (tl-parse-json body))
           (ss   (rc-opt-string j "src_session" 'invalid))
           (at   (rc-opt-exact-int j "at_turn" 'invalid 0 +rc-max-u32+))
           (ds   (rc-opt-string j "dst_session" 'invalid))
           (dtag (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+)))
      (if (rc-any-invalid? (list ss at ds dtag))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res) (.call tl .fork-branch! ss at ds dtag)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/merge"))
    (let* ((j     (tl-parse-json body))
           (ts    (rc-opt-string j "target_session" 'invalid))
           (ls    (rc-opt-string j "left_session" 'invalid))
           (rs    (rc-opt-string j "right_session" 'invalid))
           (dtag  (rc-opt-exact-int j "domain_tag" 'invalid (- +rc-max-u64+) +rc-max-u64+))
           (wcur  (rc-opt-exact-int j "winner_cursor" #f 0 +rc-max-u32+))
           (tkvt  (rc-opt-string j "target_kv_tier" #f))
           (xpol? (rc-opt-bool j "allow_cross_policy" #f))
           (mat?  (rc-opt-bool j "materialize" #f)))
      (if (rc-any-invalid? (list ts ls rs dtag wcur tkvt xpol? mat?))
        (%tl-resp #f 400 'missing-required-fields)
        (let-values (((ok? code res)
                      (.call tl .merge-branches! ts ls rs dtag cp
                             winner-cursor: wcur
                             target-kv-tier: tkvt
                             allow-cross-policy?: xpol?
                             materialize?: mat?)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/save"))
    (let* ((j   (tl-parse-json body))
           (dir (rc-opt-string j "path" 'invalid)))
      (if (eq? dir 'invalid)
        (%tl-resp #f 400 'missing-path)
        (let-values (((ok? code res) (.call tl .save-disk! dir)))
          (%tl-resp ok? code res)))))
   ((and (equal? method "POST") (equal? path "/v1/timelines/load"))
    (let* ((j   (tl-parse-json body))
           (dir (rc-opt-string j "path" 'invalid)))
      (if (eq? dir 'invalid)
        (%tl-resp #f 400 'missing-path)
        (let-values (((ok? code res) (.call tl .load-disk! dir)))
          (%tl-resp ok? code res)))))
   (else #f)))
