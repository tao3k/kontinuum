;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Incremental O(k log N) WitnessTree Dirty-Cone Leaf Patching & Fail-Closed
;;; Cross-PID Snapshot Diff for Policy-Bound Delta-Strata Timelines
;;; (`server/delta-strata/incremental-witness.ss`, ADR-0099 x REQ-IDWR-55..56).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines; ZERO edits to `server/delimited-control/`.
;;; Built directly on Gerbil's `:std/algorithm/{graph,witness}`:
;;;   1. `patch-policy-timeline-witness-dirty-cone`: validates every invalidated seed
;;;      key against the live audited `CompactGraph` (`400` fail-closed on unknown/empty
;;;      seed, `422` on tampered base audit), computes the minimal transitive dirty cone
;;;      via `compact-graph-dirty-cone`, invokes `digest-updater` ONLY on the `k` dirty
;;;      nodes (`N - k` clean nodes untouched!), splices those exact leaves onto `wt-pre`
;;;      via `O(k log N)` structural-sharing `witness-tree-update`, and asserts
;;;      `(witness-tree-diff wt-pre wt-patched)` matches the exact changed ordinals.
;;;   2. `diff-policy-timeline-snapshots`: cross-PID diff accepting any combination of
;;;      live `PolicyBoundTimelineProto.` objects or double-sealed on-disk snapshot JSON
;;;      paths (loaded into an ephemeral timeline via `.load-disk!` without mutating
;;;      live state; `404`/`422` fail-closed on missing or 1-byte tampered files). Uses
;;;      `O(k log N)` `witness-tree-diff` when key vectors align, and exact canonical
;;;      `(added, removed, modified, unchanged)` key-set diff when sizes diverge.
;;;   3. `dispatch-policy-incremental-proof-route`: composable read-only IoC HTTP route
;;;      `POST /v1/timelines/diff-snapshots`.

(import (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :std/algorithm/graph
        :std/algorithm/witness
        :std/misc/ports
        (only-in :clan/poo/object .call)
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle fnv64-string)
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/policy-timeline/timeline
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/residency/features/policy-proof-audit/audit)

(export make-snapshot-audit-cache
        snapshot-audit-cache-stats
        snapshot-audit-cache-clear!
        patch-policy-timeline-witness-dirty-cone
        diff-policy-timeline-snapshots
        dispatch-policy-incremental-proof-route)

;; Tamper-immune, mutex-guarded, FIFO-bounded content-addressed cache for verified
;; on-disk timeline snapshot audits. Keys are computed from raw file bytes
;; `(path | byte_len | fnv64(raw_bytes) | domain_filter)` — NEVER from unverified JSON
;; header fields — so even a 1-byte body tamper with an unchanged `outer_fnv64_seal`
;; forces a cache miss and goes straight through fail-closed `.load-disk!` (`422`).
;; Failed loads/audits are NEVER cached.
(defstruct snapshot-audit-cache-rec
  (mtx max-entries entries-ht order-b hits-b misses-b evictions-b)
  final: #t)

(def (make-snapshot-audit-cache max-entries: (max-e 64))
  (unless (and (fixnum? max-e) (fx>= max-e 1))
    (error "make-snapshot-audit-cache: max-entries must be >= 1" max-e))
  (make-snapshot-audit-cache-rec
    (make-completion-fifo-gate 'snapshot-audit-cache)
    max-e
    (make-hash-table)
    (box '())
    (box 0)
    (box 0)
    (box 0)))

(def (%with-cache-lock (c : snapshot-audit-cache-rec) thunk)
  (with-completion-fifo-gate (snapshot-audit-cache-rec-mtx c) (thunk)))

(def (snapshot-audit-cache-stats (c : snapshot-audit-cache-rec))
  (%with-cache-lock c
    (lambda ()
      (hash ("entries"     (hash-length (snapshot-audit-cache-rec-entries-ht c)))
            ("max_entries" (snapshot-audit-cache-rec-max-entries c))
            ("hits"        (unbox (snapshot-audit-cache-rec-hits-b c)))
            ("misses"      (unbox (snapshot-audit-cache-rec-misses-b c)))
            ("evictions"   (unbox (snapshot-audit-cache-rec-evictions-b c)))))))

(def (snapshot-audit-cache-clear! (c : snapshot-audit-cache-rec))
  (%with-cache-lock c
    (lambda ()
      (let ((ht (snapshot-audit-cache-rec-entries-ht c)))
        (for-each (lambda (k) (hash-remove! ht k)) (hash-keys ht)))
      (set-box! (snapshot-audit-cache-rec-order-b c) '()))))

(def (%snapshot-content-cache-key (path : :string) (raw : :string) dtag-filter) => :string
  (string-append path "|"
                 (number->string (string-length raw)) "|"
                 (tl-hex64 (fnv64-string raw)) "|"
                 (if dtag-filter (number->string dtag-filter) "all")))

(def (%cache-lookup (c : snapshot-audit-cache-rec) (key : :string))
  (%with-cache-lock c
    (lambda ()
      (let ((v (hash-get (snapshot-audit-cache-rec-entries-ht c) key)))
        (if v
          (let ((hb (snapshot-audit-cache-rec-hits-b c)))
            (set-box! hb (fx+ (unbox hb) 1))
            v)
          (let ((mb (snapshot-audit-cache-rec-misses-b c)))
            (set-box! mb (fx+ (unbox mb) 1))
            #f))))))

(def (%cache-insert! (c : snapshot-audit-cache-rec) (key : :string) val)
  (%with-cache-lock c
    (lambda ()
      (let* ((ht  (snapshot-audit-cache-rec-entries-ht c))
             (ob  (snapshot-audit-cache-rec-order-b c))
             (cap (snapshot-audit-cache-rec-max-entries c)))
        (unless (hash-key? ht key)
          (let ev-lp ((ord (unbox ob)))
            (if (and (fx>= (hash-length ht) cap) (pair? ord))
              (begin
                (hash-remove! ht (car ord))
                (let ((eb (snapshot-audit-cache-rec-evictions-b c)))
                  (set-box! eb (fx+ (unbox eb) 1)))
                (ev-lp (cdr ord)))
              (set-box! ob (append ord (list key))))))
        (hash-put! ht key val)))))

(def (%sort-fixnums-asc (xs : :list))
  (let* ((v (list->vector xs))
         (n (vector-length v)))
    (let lp ((i 1))
      (when (fx< i n)
        (let ((cur (vector-ref v i)))
          (let sh ((j (fx- i 1)))
            (if (and (fx>= j 0) (fx> (vector-ref v j) cur))
              (begin
                (vector-set! v (fx+ j 1) (vector-ref v j))
                (sh (fx- j 1)))
              (vector-set! v (fx+ j 1) cur))))
        (lp (fx+ i 1))))
    (vector->list v)))

(def (%dedup-sorted-fixnums (xs : :list))
  (let ((s (%sort-fixnums-asc xs)))
    (let lp ((rest s) (prev #f) (acc '()))
      (cond ((null? rest) (reverse acc))
            ((and prev (fx= (car rest) prev)) (lp (cdr rest) prev acc))
            (else (lp (cdr rest) (car rest) (cons (car rest) acc)))))))

(def (%vectors-equal? (a : :vector) (b : :vector))
  (let ((n (vector-length a)))
    (and (fx= n (vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((equal? (vector-ref a i) (vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

;; Incremental `O(k log N)` `WitnessTree` dirty-cone leaf patcher (`REQ-IDWR-56` parity).
;; `digest-updater`: `(lambda (node-key old-digest) -> new-digest-string)`.
;; Never visits or re-hashes clean nodes (`reverified_calls = k`, `skipped_clean_calls = N - k`).
(def (patch-policy-timeline-witness-dirty-cone audit-pre
                                               (seed-keys : :list)
                                               (digest-updater : :procedure)
                                               verify-against-rebuild?: (verify-full? #f))
  (cond
   ((or (not (hash-table? audit-pre))
        (not (eq? (hash-get audit-pre "chain_valid") #t))
        (not (WitnessTree? (hash-get audit-pre "witness_tree")))
        (not (vector? (hash-get audit-pre "node_keys")))
        (not (vector? (hash-get audit-pre "node_digests"))))
    (values #f 422 (hash ("error" "invalid-or-tampered-base-audit"))))
   ((null? seed-keys)
    (values #f 400 (hash ("error" "empty-dirty-seed-keys"))))
   (else
    (let* ((g        (hash-get audit-pre "compact_graph"))
           (wt-pre   (hash-get audit-pre "witness_tree"))
           (pre-root (hash-get audit-pre "witness_root_digest"))
           (nkeys    (hash-get audit-pre "node_keys"))
           (ndigs    (hash-get audit-pre "node_digests"))
           (n        (compact-graph-node-count g))
           (bad-seed (let lp ((ks seed-keys))
                       (cond ((null? ks) #f)
                             ((not (string? (car ks))) (car ks))
                             ((not (compact-graph-ordinal g (car ks) #f)) (car ks))
                             (else (lp (cdr ks)))))))
      (if bad-seed
        (values #f 400 (hash ("error"    "unknown-dirty-seed-key")
                             ("bad_seed" (if (string? bad-seed) bad-seed "non-string"))))
        (let* ((dirty-keys (tl-sort-strings (compact-graph-dirty-cone g seed-keys)))
               (dirty-ords (%dedup-sorted-fixnums
                             (map (lambda (k) (compact-graph-ordinal g k #f)) dirty-keys)))
               (dirty-set  (let ((h (make-hash-table-eq)))
                             (for-each (lambda (o) (hash-put! h o #t)) dirty-ords)
                             h))
               (clean-ords (let lp ((i 0) (acc '()))
                             (cond ((fx>= i n) (reverse acc))
                                   ((hash-key? dirty-set i) (lp (fx+ i 1) acc))
                                   (else (lp (fx+ i 1) (cons i acc))))))
               (clean-keys (tl-sort-strings (map (lambda (o) (vector-ref nkeys o)) clean-ords)))
               (updates-rev '())
               (changed-rev '())
               (new-digs   (let ((v (make-vector n "")))
                             (let cp ((i 0))
                               (when (fx< i n)
                                 (vector-set! v i (vector-ref ndigs i))
                                 (cp (fx+ i 1))))
                             v)))
          ;; Invoke `digest-updater` strictly on the `k` dirty ordinals (`N - k` skipped!).
          (for-each
            (lambda (ord)
              (let* ((k     (vector-ref nkeys ord))
                     (old-d (vector-ref ndigs ord))
                     (raw-d (digest-updater k old-d))
                     (new-d (if (string? raw-d) raw-d (fnv64-witness-mix old-d raw-d))))
                (vector-set! new-digs ord new-d)
                (set! updates-rev (cons (cons ord new-d) updates-rev))
                (unless (equal? new-d old-d)
                  (set! changed-rev (cons ord changed-rev)))))
            dirty-ords)
          (let* ((updates    (reverse updates-rev))
                 (changed    (reverse changed-rev))
                 (wt-patched (witness-tree-update wt-pre updates))
                 (post-root  (or (witness-tree-root-digest wt-patched) "empty"))
                 (wdiff      (witness-tree-diff wt-pre wt-patched))
                 (exact-ok?  (equal? wdiff changed))
                 (all-dirty-changed? (equal? wdiff dirty-ords))
                 (rebuild-ok?
                   (if verify-full?
                     (let* ((wt-full (make-witness-tree new-digs combine: fnv64-witness-mix))
                            (rf      (or (witness-tree-root-digest wt-full) "empty")))
                       (equal? post-root rf))
                     #t))
                 (k-cnt      (length dirty-ords))
                 (c-cnt      (length clean-ords))
                 (rep        (hash ("total_nodes"           n)
                                   ("seed_count"            (length seed-keys))
                                   ("dirty_count"           k-cnt)
                                   ("clean_count"           c-cnt)
                                   ("reverified_calls"      k-cnt)
                                   ("skipped_clean_calls"   c-cnt)
                                   ("dirty_ordinals"        dirty-ords)
                                   ("dirty_keys"            dirty-keys)
                                   ("clean_keys"            clean-keys)
                                   ("changed_ordinals"      changed)
                                   ("witness_diff_ordinals" wdiff)
                                   ("exact_diff_match"      exact-ok?)
                                   ("all_dirty_changed"     all-dirty-changed?)
                                   ("rebuild_parity_ok"     rebuild-ok?)
                                   ("pre_root_digest"       pre-root)
                                   ("patched_root_digest"   post-root)
                                   ("node_keys"             nkeys)
                                   ("node_digests"          new-digs)
                                   ("patched_witness_tree"  wt-patched))))
            (if (and exact-ok? rebuild-ok?)
              (values #t 200 rep)
              (begin
                (hash-put! rep "error" "witness-patch-verification-mismatch")
                (values #f 500 rep))))))))))

(def (%load-and-audit-snapshot-disk (src : :string) (label : :string) dtag-filter)
  (let ((ephem (make-policy-bound-timeline)))
    (let-values (((lok? lcode lres) (.call ephem .load-disk! src)))
      (if (not lok?)
        (values #f lcode (hash ("error" (if (symbol? lres) (symbol->string lres) "snapshot-load-failed"))
                               ("side"  label)
                               ("path"  src)) #f)
        (let-values (((aok? acode arep)
                      (audit-policy-timeline-merkle-dag ephem domain-tag: dtag-filter)))
          (if aok?
            (values #t 200 arep #f)
            (values #f acode (hash ("error" (or (hash-get arep "error") "invalid-snapshot-dag"))
                                   ("side"  label)
                                   ("path"  src)) #f)))))))

(def (%resolve-policy-timeline-source src label dtag-filter audit-cache)
  (cond
   ((string? src)
    (cond
     ((fx= (string-length src) 0)
      (values #f 400 (hash ("error" "empty-snapshot-path") ("side" label)) #f))
     ((snapshot-audit-cache-rec? audit-cache)
      (if (not (file-exists? src))
        (values #f 404 (hash ("error" "snapshot-not-found") ("side" label) ("path" src)) #f)
        (let ((raw (with-catch (lambda (_) #f) (lambda () (read-file-string src)))))
          (if (not (string? raw))
            (values #f 422 (hash ("error" "snapshot-read-failed") ("side" label) ("path" src)) #f)
            (let* ((ckey   (%snapshot-content-cache-key src raw dtag-filter))
                   (cached (%cache-lookup audit-cache ckey)))
              (if cached
                (values #t 200 cached #t)
                (let-values (((ok? code rep _hit)
                              (%load-and-audit-snapshot-disk src label dtag-filter)))
                  ;; Re-hash guard against concurrent on-disk rewrite while auditing.
                  (when ok?
                    (let ((raw2 (with-catch (lambda (_) #f) (lambda () (read-file-string src)))))
                      (when (and (string? raw2) (string=? raw raw2))
                        (%cache-insert! audit-cache ckey rep))))
                  (values ok? code rep #f))))))))
     (else
      (%load-and-audit-snapshot-disk src label dtag-filter))))
   ((not src)
    (values #f 400 (hash ("error" "missing-timeline-source") ("side" label)) #f))
   (else
    (let-values (((aok? acode arep)
                  (audit-policy-timeline-merkle-dag src domain-tag: dtag-filter)))
      (if aok?
        (values #t 200 arep #f)
        (values #f acode (hash ("error" (or (hash-get arep "error") "invalid-live-timeline-dag"))
                               ("side"  label)) #f))))))

;; Fail-closed cross-PID `WitnessTree` snapshot diff (`REQ-IDWR-55` parity).
;; `src-left` / `src-right` may each be a live `PolicyBoundTimelineProto.` OR a double-sealed
;; on-disk snapshot JSON path (loaded into an isolated ephemeral timeline; never mutates live
;; state; missing -> `404`, tampered -> `422`). Optional `audit-cache:` enables raw-content
;; FNV-64 caching (strictly immune to 1-byte tamper with unchanged JSON outer seal).
(def (diff-policy-timeline-snapshots src-left src-right
                                     domain-tag: (dtag-filter #f)
                                     audit-cache: (audit-cache #f))
  (if (and dtag-filter (not (and (integer? dtag-filter) (exact? dtag-filter) (> dtag-filter 0) (<= dtag-filter +rc-max-u32+))))
    (values #f 400 (hash ("error" "invalid-domain-tag")))
    (let-values (((lok? lcode l-aud l-hit?)
                  (%resolve-policy-timeline-source src-left "left" dtag-filter audit-cache)))
      (if (not lok?)
        (values #f lcode l-aud)
        (let-values (((rok? rcode r-aud r-hit?)
                      (%resolve-policy-timeline-source src-right "right" dtag-filter audit-cache)))
          (if (not rok?)
            (values #f rcode r-aud)
            (let* ((lk     (hash-get l-aud "node_keys"))
                   (rk     (hash-get r-aud "node_keys"))
                   (ld     (hash-get l-aud "node_digests"))
                   (rd     (hash-get r-aud "node_digests"))
                   (ln     (vector-length lk))
                   (rn     (vector-length rk))
                   (lroot  (hash-get l-aud "witness_root_digest"))
                   (rroot  (hash-get r-aud "witness_root_digest"))
                   (align? (%vectors-equal? lk rk)))
              (if align?
                (let* ((ords (witness-tree-diff (hash-get l-aud "witness_tree")
                                                (hash-get r-aud "witness_tree")))
                       (dks  (map (lambda (i) (vector-ref lk i)) ords))
                       (dcnt (length ords))
                       (rep  (hash ("domain_filter"     (or dtag-filter "all"))
                                   ("left_node_count"   ln)
                                   ("right_node_count"  rn)
                                   ("left_root_digest"  lroot)
                                   ("right_root_digest" rroot)
                                   ("fast_witness_diff" #t)
                                   ("identical"         (fx= dcnt 0))
                                   ("diff_count"        dcnt)
                                   ("diff_ordinals"     ords)
                                   ("diff_keys"         dks)
                                   ("added_keys"        '())
                                   ("removed_keys"      '())
                                   ("modified_keys"     (tl-sort-strings dks))
                                   ("unchanged_count"   (fx- ln dcnt)))))
                  (when (snapshot-audit-cache-rec? audit-cache)
                    (hash-put! rep "cache_hit_left" l-hit?)
                    (hash-put! rep "cache_hit_right" r-hit?))
                  (values #t 200 rep))
                (let ((lmap (make-hash-table))
                      (rmap (make-hash-table))
                      (added '()) (removed '()) (modified '()) (unchanged 0))
                  (let lp ((i 0))
                    (when (fx< i ln)
                      (hash-put! lmap (vector-ref lk i) (vector-ref ld i))
                      (lp (fx+ i 1))))
                  (let lp ((i 0))
                    (when (fx< i rn)
                      (hash-put! rmap (vector-ref rk i) (vector-ref rd i))
                      (lp (fx+ i 1))))
                  (for-each (lambda (k)
                              (let ((rv (hash-get rmap k)))
                                (cond ((not rv) (set! removed (cons k removed)))
                                      ((equal? (hash-get lmap k) rv)
                                       (set! unchanged (fx+ unchanged 1)))
                                      (else (set! modified (cons k modified))))))
                            (hash-keys lmap))
                  (for-each (lambda (k)
                              (unless (hash-key? lmap k)
                                (set! added (cons k added))))
                            (hash-keys rmap))
                  (let* ((as (tl-sort-strings added))
                         (rs (tl-sort-strings removed))
                         (ms (tl-sort-strings modified))
                         (dc (fx+ (length as) (fx+ (length rs) (length ms))))
                         (rep (hash ("domain_filter"     (or dtag-filter "all"))
                                    ("left_node_count"   ln)
                                    ("right_node_count"  rn)
                                    ("left_root_digest"  lroot)
                                    ("right_root_digest" rroot)
                                    ("fast_witness_diff" #f)
                                    ("identical"         (fx= dc 0))
                                    ("diff_count"        dc)
                                    ("diff_ordinals"     '())
                                    ("diff_keys"         (tl-sort-strings (append as rs ms)))
                                    ("added_keys"        as)
                                    ("removed_keys"      rs)
                                    ("modified_keys"     ms)
                                    ("unchanged_count"   unchanged))))
                    (when (snapshot-audit-cache-rec? audit-cache)
                      (hash-put! rep "cache_hit_left" l-hit?)
                      (hash-put! rep "cache_hit_right" r-hit?))
                    (values #t 200 rep)))))))))))

(def (%inc-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((out (hash-copy ht)))
    (hash-put! out "ok" ok?)
    (values code "application/json" (tl-to-json out))))

;; Composable read-only IoC HTTP route: `POST /v1/timelines/diff-snapshots`.
;; Accepts `{"left_path": "...", "right_path": "...", "domain_tag": 101}` (or `"live"` for `tl`).
(def (dispatch-policy-incremental-proof-route tl (method : :string) (path : :string) (body : :string)
                                              audit-cache: (audit-cache #f))
  (cond
   ((and (equal? method "POST") (equal? path "/v1/timelines/diff-snapshots"))
    (let ((j (tl-parse-json body)))
      (if (not j)
        (%inc-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let* ((lp (rc-opt-string j "left_path" 'invalid))
               (rp (rc-opt-string j "right_path" 'invalid))
               (dt (rc-opt-exact-int j "domain_tag" #f 1 +rc-max-u32+)))
          (if (or (rc-any-invalid? (list lp rp dt))
                  (fx= (string-length lp) 0)
                  (fx= (string-length rp) 0))
            (%inc-json-resp #f 400 (hash ("error" "invalid-diff-snapshots-parameter")))
            (let ((sl (if (equal? lp "live") tl lp))
                  (sr (if (equal? rp "live") tl rp)))
              (let-values (((ok? code rep)
                            (diff-policy-timeline-snapshots
                              sl sr domain-tag: dt audit-cache: audit-cache)))
                (%inc-json-resp ok? code rep))))))))
   (else #f)))
