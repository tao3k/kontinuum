;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Cross-Restart Durable Tier-3 PackStore Persistence &
;;; Zero-Recompute 0-Syscall Multi-Tenant Recovery Across Full Gateway
;;; Shutdown/Restart (`server/http-plane/features/cluster-gateway/packstore-restart-recovery.ss`,
;;; `REQ-IDWR-84`, 239-Mutant / 31st Verified IDWR SysML v2 Milestone!).
;;;   Pure Native EMMU Cache + 100% `:std/encoding/json` Metadata Manifest:
;;;     - ZERO tensor weights in JSON (all spectral heads/seams live strictly
;;;       inside the binary Tier-3 Single-mmap `.kpack` file flushed via `msync`).
;;;     - Atomic checkpoint (`tmp -> rename`) parks any remaining hot `liquid`
;;;       clusters into Tier-3 PackStore (`active_ram == 0`) and records exact
;;;       32-byte Split-Merkle `h_spine`, 16-byte Ghost Signatures, and Weaver
;;;       tenant bindings.
;;;     - Fresh Gateway Instance #2 reopens `.kpack` (`fresh-pack?: #f`),
;;;       rehydrates symbolic EMMU arena entries + paged session metadata with
;;;       `active_ram_after_rehydrate == 0` and `0` disk GGUF reads, preserving
;;;       compacted `pack_generation` (`retracted_entries == 0`), Weaver tenant
;;;       403 isolation, and 0-syscall Ghost-Resonance PackStore recall!

(export MeshPackstoreRestartRecovery.
        packstore-checkpoint-paged-bank!
        packstore-rehydrate-paged-bank!
        packstore-auto-rehydrate-startup!
        packstore-restart-try-http-route!
        packstore-restart-contract-admitted?)

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode-safe hex-decode-safe)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-cache/cache
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/runtime/emmu-kv/features/ascent-governance/cluster
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/guard
        :tao3k/kontinuum/runtime/emmu-kv/features/packstore-ab-rotation/rotation
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-file-exists?)
        (only-in :tao3k/kontinuum/std/ops/completion-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-fx-vector-add! atomic-fx-vector-set!))

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "packstore-restart-recovery missing key" k))))

(def (%u8->full-hex v) (hex-encode-safe v))
(def (%hex->u8 s)      (hex-decode-safe s))

(def (%read-file-string path)
  (host-storage-call-with-input-file path
    (lambda (p)
      (let ((out (open-output-string)))
        (let lp ()
          (let ((ch (read-char p)))
            (unless (eof-object? ch)
              (write-char ch out)
              (lp))))
        (get-output-string out)))))

(def (%write-atomic-json! path ht)
  (cluster-write-atomic-file! path (http-json-encode ht) "ps"))

(def (%default-manifest-path gw)
  (string-append (.@ (.@ gw emmu-cache) pack-path) ".manifest.json"))

(def (%ht-int ht key defv)
  (let ((v (and (hash-table? ht) (hash-get ht key))))
    (if (integer? v) v defv)))

(def (%ht-str ht key defv)
  (let ((v (and (hash-table? ht) (hash-get ht key))))
    (if (string? v) v defv)))

(def (%ht-list ht key)
  (let ((v (and (hash-table? ht) (hash-get ht key))))
    (if (list? v) v '())))

(.def (MeshPackstoreRestartRecovery. self)
  cache-engine: 'emmu-cache
  role:         'cross-restart-durable-packstore-checkpoint-and-rehydrate)

;; Park any remaining hot `liquid` clusters into Tier-3 Single-mmap PackStore
;; (`active_ram == 0`) and atomically write `<manifest-path>` via `:std/encoding/json`.
;; ZERO tensor weights are stored in JSON; all matrices live strictly in `.kpack`.
(def (packstore-checkpoint-paged-bank! gw manifest-path: (p-mpath #f))
  (let* ((pb    (.@ gw paged-bank))
         (ec    (.@ gw emmu-cache))
         (mpath (or p-mpath (%default-manifest-path gw)))
         (slist '())
         (tot-cl 0)
         (parked-now 0))
    (let ((sbks (with-completion-fifo-gate (.@ pb bank-gate)
                  (let ((acc '()))
                    (table-for-each (lambda (_k sbk) (set! acc (cons sbk acc))) (.@ pb sessions))
                    acc))))
      (for-each
        (lambda (sbk)
          (let ((dom (.@ sbk owner-domain))
                (hot (atomic-box-swap! (.@ sbk hot-box) '() (memory-order acquire-release))))
            ;; Park all currently hot RAM clusters into Tier-3 PackStore first
            (for-each
              (lambda (cl)
                (let ((pres (emmu-cache-park-session! ec (.@ cl csid) dom)))
                  (unless (%alist-ref pres 'ok)
                    (error "packstore-checkpoint: hot cluster park failed" (.@ cl csid) pres))
                  (atomic-box-set! (.@ cl mat-box) #f)
                  (atomic-box-set! (.@ cl phase-box) 'symbolic)
                  (atomic-box-update! (.@ sbk cold-box) (lambda (cur) (cons cl cur)))
                  (atomic-box-update! (.@ sbk evictions-box) (lambda (cur) (+ cur 1)))
                  (set! parked-now (+ parked-now 1))))
              hot)
            ;; Serialize lightweight cluster metadata ONLY (exact 32B h_spine + 16B ghosts)
            (let ((cl-json '()))
              (for-each
                (lambda (cl)
                  (let ((ent (emmu-cache-get-session ec (.@ cl csid))))
                    (when (and ent (eq? (atomic-box-ref (.@ ent phase-box)) 'symbolic))
                      (set! tot-cl (+ tot-cl 1))
                      (set! cl-json
                        (cons
                          (list->hash-table
                            `(("cid"            . ,(.@ cl cid))
                              ("csid"           . ,(.@ cl csid))
                              ("dom"            . ,(.@ cl dom))
                              ("model_id"       . ,(.@ cl model-id))
                              ("hidden_dim"     . ,(.@ ent hidden-dim))
                              ("filled"         . ,(atomic-box-ref (.@ cl filled-box)))
                              ("last_turn"      . ,(atomic-box-ref (.@ cl last-turn-box)))
                              ("h_spine_hex"    . ,(%u8->full-hex (atomic-box-ref (.@ ent h-spine-box))))
                              ("parent_sp_hex"  . ,(%u8->full-hex (atomic-box-ref (.@ ent parent-sp-box))))
                              ("ghost_hex"      . ,(%u8->full-hex (atomic-box-ref (.@ ent ghost-box))))
                              ("ghost_sigs_hex" . ,(map %u8->full-hex (atomic-box-ref (.@ cl ghost-sigs-box))))))
                          cl-json)))))
                (reverse (atomic-box-ref (.@ sbk cold-box))))
              (when (pair? cl-json)
                (set! slist
                  (cons
                    (list->hash-table
                      `(("session_id"   . ,(.@ sbk session-id))
                        ("owner_domain" . ,dom)
                        ("model_id"     . ,(.@ sbk model-id))
                        ("k_max"        . ,(.@ sbk k-max))
                        ("clock"        . ,(atomic-box-ref (.@ sbk clock-box)))
                        ("next_cid"     . ,(atomic-box-ref (.@ sbk next-cid-box)))
                        ("uniq_rows"    . ,(atomic-box-ref (.@ sbk uniq-rows-box)))
                        ("evictions"    . ,(atomic-box-ref (.@ sbk evictions-box)))
                        ("clusters"     . ,(reverse cl-json))))
                    slist))))))
        sbks))
    (let* ((ps   (emmu-cache-pack-stats-alist ec))
           (gen  (%alist-ref ps 'generation))
           (live (%alist-ref ps 'live-entries))
           (retr (%alist-ref ps 'retracted-entries))
           (doc  (list->hash-table
                   `(("format"                 . "kontinuum-packstore-manifest-v1")
                     ("cache_engine"           . "emmu-cache")
                     ("emmu_cache_native_only" . 1)
                     ("pack_path"              . ,(.@ ec pack-path))
                     ("pack_generation"        . ,gen)
                     ("live_entries"           . ,live)
                     ("retracted_entries"      . ,retr)
                     ("sessions"               . ,(reverse slist)))))
           (seal (packstore-manifest-seal-digest doc))
           (_    (hash-put! doc "manifest_sha256_hex" seal))
           (rot  (packstore-ab-rotate-before-write! mpath ps))
           (nbytes (%write-atomic-json! mpath doc)))
      `((ok                    . #t)
        (status                . 200)
        (manifest-path         . ,mpath)
        (manifest-sha256-hex   . ,seal)
        (manifest-bytes        . ,nbytes)
        (rotated-prev          . ,(%alist-ref rot 'rotated))
        (prev-manifest-path    . ,(%alist-ref rot 'prev-path))
        (prev-seal-hex         . ,(%alist-ref rot 'prev-seal-hex))
        (checkpointed-sessions . ,(length slist))
        (checkpointed-clusters . ,tot-cl)
        (parked-on-checkpoint  . ,parked-now)
        (pack-generation       . ,gen)
        (live-entries          . ,live)
        (retracted-entries     . ,retr)))))

(def (%try-verify-manifest-slot slot-path ps)
  (if (not (host-storage-file-exists? slot-path))
    `((ok . #f) (status . 404) (error . "manifest_not_found") (path . ,slot-path))
    (let* ((raw (or (packstore-ab-read-file-string slot-path) ""))
           (doc (packstore-manifest-parse-strict raw)))
      (if (not doc)
        `((ok . #f) (status . 409) (error . "manifest_corrupt") (path . ,slot-path))
        (let ((vres (packstore-manifest-verify-doc doc ps)))
          (if (%alist-ref vres 'ok)
            `((ok . #t) (status . 200) (doc . ,doc) (vres . ,vres) (path . ,slot-path))
            `((ok . #f) (status . ,(%alist-ref vres 'status))
              (error . ,(%alist-ref vres 'error)) (path . ,slot-path))))))))

(def (%apply-verified-manifest! gw mpath used-path slot-used fallback-used primary-err primary-healed doc vres ps)
  (let ((pb       (.@ gw paged-bank))
        (ec       (.@ gw emmu-cache))
        (sessions (%ht-list doc "sessions"))
        (seal     (%alist-ref vres 'manifest-sha256-hex))
        (reh-s    0)
        (reh-c    0)
        (hot-ram  0))
    (for-each
      (lambda (s-ht)
        (let* ((p-sid   (%ht-str s-ht "session_id" "default-8d-session"))
               (p-dom   (%ht-int s-ht "owner_domain" 1001))
               (p-mdl   (%ht-str s-ht "model_id" "gemma-4-26b-a4b"))
               (p-kmax  (max 2 (min 4 (%ht-int s-ht "k_max" 2))))
               (p-clk   (%ht-int s-ht "clock" 0))
               (p-ncid  (%ht-int s-ht "next_cid" 0))
               (p-uniq  (%ht-int s-ht "uniq_rows" 0))
               (p-evic  (%ht-int s-ht "evictions" 0))
               (p-key   (string-append p-sid "|" p-mdl))
               (c-list  (%ht-list s-ht "clusters"))
               (cold-cl '()))
          (for-each
            (lambda (c-ht)
              (let* ((p-cid   (%ht-int c-ht "cid" 0))
                     (p-csid  (%ht-str c-ht "csid" (string-append p-sid "#pm0")))
                     (p-cdom  (%ht-int c-ht "dom" p-dom))
                     (p-cmdl  (%ht-str c-ht "model_id" p-mdl))
                     (p-hdim  (%ht-int c-ht "hidden_dim" 2816))
                     (p-fill  (%ht-int c-ht "filled" 24))
                     (p-lturn (%ht-int c-ht "last_turn" 1))
                     (hsp32   (%hex->u8 (%ht-str c-ht "h_spine_hex" "")))
                     (psp     (%hex->u8 (%ht-str c-ht "parent_sp_hex" "")))
                     (gh16    (%hex->u8 (%ht-str c-ht "ghost_hex" "")))
                     (gsigs   (map %hex->u8 (%ht-list c-ht "ghost_sigs_hex")))
                     (rres    (emmu-cache-rehydrate-symbolic-entry!
                                ec p-csid p-cdom p-cmdl p-hdim hsp32 psp gh16))
                     (cl      (.o cid:            p-cid
                                  csid:           p-csid
                                  dom:            p-cdom
                                  model-id:       p-cmdl
                                  filled-box:     (make-atomic-box p-fill)
                                  mat-box:        (make-atomic-box #f)
                                  ghost-sigs-box: (make-atomic-box gsigs)
                                  last-turn-box:  (make-atomic-box p-lturn)
                                  phase-box:      (make-atomic-box 'symbolic)
                                  h-spine-box:    (make-atomic-box (%alist-ref rres 'h-spine-hex)))))
                (set! cold-cl (cons cl cold-cl))
                (set! reh-c (+ reh-c 1))))
            c-list)
          (let ((sbk (.o key:                 p-key
                         session-id:          p-sid
                         owner-domain:        p-dom
                         model-id:            p-mdl
                         k-max:               p-kmax
                         clock-box:           (make-atomic-box p-clk)
                         next-cid-box:        (make-atomic-box p-ncid)
                         hot-box:             (make-atomic-box '())
                         cold-box:            (make-atomic-box (reverse cold-cl))
                         uniq-rows-box:       (make-atomic-box p-uniq)
                         evictions-box:       (make-atomic-box p-evic)
                         recalls-box:         (make-atomic-box 0)
                         recall-syscalls-box: (make-atomic-box 0)
                         peak-hot-box:        (make-atomic-box 0))))
            (with-completion-fifo-gate (.@ pb bank-gate)
              (table-set! (.@ pb sessions) p-key sbk)
              (table-set! (.@ pb session-owners) p-sid p-dom)
              (table-set! (.@ pb tenants) p-dom #t))
            (set! hot-ram (+ hot-ram (length (atomic-box-ref (.@ sbk hot-box)))))
            (set! reh-s (+ reh-s 1)))))
      sessions)
    (let* ((gen  (%alist-ref ps 'generation))
           (live (%alist-ref ps 'live-entries))
           (retr (%alist-ref ps 'retracted-entries))
           (n-ten (with-completion-fifo-gate (.@ pb bank-gate)
                    (table-length (.@ pb tenants))))
           (st   (.@ pb stats)))
      (atomic-fx-vector-add! st 2 reh-c)
      (atomic-fx-vector-set! st 15 n-ten)
      (atomic-fx-vector-set! st 18 gen)
      (atomic-fx-vector-set! st 19 retr)
      `((ok                         . #t)
        (status                     . 200)
        (manifest-path              . ,mpath)
        (used-manifest-path         . ,used-path)
        (slot-used                  . ,slot-used)
        (fallback-used              . ,fallback-used)
        (primary-error              . ,primary-err)
        (primary-self-healed        . ,primary-healed)
        (manifest-sha256-hex        . ,seal)
        (rehydrated-sessions        . ,reh-s)
        (rehydrated-clusters        . ,reh-c)
        (active-ram-after-rehydrate . ,hot-ram)
        (pack-generation            . ,gen)
        (live-entries               . ,live)
        (retracted-entries          . ,retr)))))

;; Rehydrate paged session banks & symbolic EMMU arena entries on fresh Gateway #2
;; strictly from cryptographically verified `<manifest-path>` (or Slot B `.prev`
;; when `allow-fallback?: #t`) + reopened `.kpack` (`active_ram == 0`, `0` disk
;; GGUF reads!). Fail-closed BEFORE any state mutation.
(def (packstore-rehydrate-paged-bank! gw manifest-path: (p-mpath #f) allow-fallback?: (p-allow-fb? #f))
  (let* ((ec        (.@ gw emmu-cache))
         (mpath     (or p-mpath (%default-manifest-path gw)))
         (prev-path (packstore-ab-prev-path mpath))
         (ps        (emmu-cache-pack-stats-alist ec))
         (pr        (%try-verify-manifest-slot mpath ps)))
    (cond
     ((%alist-ref pr 'ok)
      (%apply-verified-manifest!
        gw mpath mpath "primary" 0 "" 0
        (%alist-ref pr 'doc) (%alist-ref pr 'vres) ps))
     ((and p-allow-fb? (host-storage-file-exists? prev-path))
      (let ((br (%try-verify-manifest-slot prev-path ps)))
        (if (%alist-ref br 'ok)
          (let ((healed (if (packstore-ab-self-heal-primary! mpath prev-path) 1 0)))
            (%apply-verified-manifest!
              gw mpath prev-path "previous" 1 (%alist-ref pr 'error) healed
              (%alist-ref br 'doc) (%alist-ref br 'vres) ps))
          `((ok                  . #f)
            (status              . 409)
            (error               . "both_slots_rejected")
            (primary-error       . ,(%alist-ref pr 'error))
            (prev-error          . ,(%alist-ref br 'error))
            (rehydrated-clusters . 0)
            (manifest-path       . ,mpath)))))
     (else
      `((ok                  . #f)
        (status              . ,(%alist-ref pr 'status))
        (error               . ,(%alist-ref pr 'error))
        (rehydrated-clusters . 0)
        (manifest-path       . ,mpath))))))

;; Safe production startup auto-rehydration with dual-slot A/B cryptographic
;; fallback: restores `primary` when valid; falls back to verified `.prev` and
;; self-heals `primary` if `primary` is corrupted/tampered; degrades cleanly
;; without crashing if absent or both slots are invalid!
(def (packstore-auto-rehydrate-startup! gw manifest-path: (p-mpath #f))
  (let* ((mpath     (or p-mpath (%default-manifest-path gw)))
         (prev-path (packstore-ab-prev-path mpath)))
    (if (and (not (host-storage-file-exists? mpath)) (not (host-storage-file-exists? prev-path)))
      `((ok . #t) (mode . "fresh-empty") (status . 200)
        (manifest-path . ,mpath) (rehydrated-clusters . 0)
        (active-ram-after-rehydrate . 0) (fallback-used . 0) (primary-self-healed . 0))
      (let ((res (packstore-rehydrate-paged-bank! gw manifest-path: mpath allow-fallback?: #t)))
        (if (%alist-ref res 'ok)
          (let ((mode (if (= (%alist-ref res 'fallback-used) 1)
                        "fallback-rehydrated"
                        "auto-rehydrated")))
            (cons (cons 'mode mode) res))
          (cons '(mode . "degraded-rejected") res))))))

;; HTTP routes: `POST /v1/mesh/emmu/paged-bank/checkpoint` &
;;              `POST /v1/mesh/emmu/paged-bank/rehydrate` (100% `:std/encoding/json`).
(def (packstore-restart-try-http-route! gw rl body)
  (cond
   ((http-rl-match? rl "POST" "/v1/mesh/emmu/paged-bank/checkpoint")
    (let* ((obj   (http-json-parse body))
           (mp    (let ((s (http-json-extract-str obj "manifest_path" "")))
                    (if (> (string-length s) 0) s #f))))
      (if (and mp (not (cluster-safe-fs-path? mp)))
        (cons "400 Bad Request"
              (http-json-encode
                (list->hash-table
                  '(("ok"    . #f)
                    ("error" . "manifest_path_traversal_rejected")))))
        (let ((res (mesh-with-owned-lock (.@ gw gpu-mutex)
                     (lambda () (packstore-checkpoint-paged-bank! gw manifest-path: mp)))))
          (cons "200 OK"
                (http-json-encode
                  (list->hash-table
                    `(("ok"                    . #t)
                      ("cache_engine"          . "emmu-cache")
                      ("manifest_path"         . ,(%alist-ref res 'manifest-path))
                      ("manifest_sha256_hex"   . ,(%alist-ref res 'manifest-sha256-hex))
                      ("rotated_prev"          . ,(if (%alist-ref res 'rotated-prev) 1 0))
                      ("prev_manifest_path"    . ,(%alist-ref res 'prev-manifest-path))
                      ("prev_seal_hex"         . ,(%alist-ref res 'prev-seal-hex))
                      ("checkpointed_sessions" . ,(%alist-ref res 'checkpointed-sessions))
                      ("checkpointed_clusters" . ,(%alist-ref res 'checkpointed-clusters))
                      ("parked_on_checkpoint"  . ,(%alist-ref res 'parked-on-checkpoint))
                      ("pack_generation"       . ,(%alist-ref res 'pack-generation))
                      ("live_entries"          . ,(%alist-ref res 'live-entries))
                      ("retracted_entries"     . ,(%alist-ref res 'retracted-entries))))))))))
   ((http-rl-match? rl "POST" "/v1/mesh/emmu/paged-bank/rehydrate")
    (let* ((obj   (http-json-parse body))
           (mp    (let ((s (http-json-extract-str obj "manifest_path" "")))
                    (if (> (string-length s) 0) s #f)))
           (af?   (let ((v (and (hash-table? obj) (hash-get obj "allow_fallback"))))
                    (or (eq? v #t) (equal? v 1)))))
      (if (and mp (not (cluster-safe-fs-path? mp)))
        (cons "400 Bad Request"
              (http-json-encode
                (list->hash-table
                  '(("ok"                  . #f)
                    ("error"               . "manifest_path_traversal_rejected")
                    ("rehydrated_clusters" . 0)))))
        (let ((res (mesh-with-owned-lock (.@ gw gpu-mutex)
                     (lambda () (packstore-rehydrate-paged-bank! gw manifest-path: mp allow-fallback?: af?)))))
          (if (%alist-ref res 'ok)
            (cons "200 OK"
                  (http-json-encode
                    (list->hash-table
                      `(("ok"                         . #t)
                        ("cache_engine"               . "emmu-cache")
                        ("manifest_path"              . ,(%alist-ref res 'manifest-path))
                        ("slot_used"                  . ,(%alist-ref res 'slot-used))
                        ("fallback_used"              . ,(%alist-ref res 'fallback-used))
                        ("primary_self_healed"        . ,(%alist-ref res 'primary-self-healed))
                        ("manifest_sha256_hex"        . ,(%alist-ref res 'manifest-sha256-hex))
                        ("rehydrated_sessions"        . ,(%alist-ref res 'rehydrated-sessions))
                        ("rehydrated_clusters"        . ,(%alist-ref res 'rehydrated-clusters))
                        ("active_ram_after_rehydrate" . ,(%alist-ref res 'active-ram-after-rehydrate))
                        ("pack_generation"            . ,(%alist-ref res 'pack-generation))
                        ("live_entries"               . ,(%alist-ref res 'live-entries))
                        ("retracted_entries"          . ,(%alist-ref res 'retracted-entries))))))
            (let ((st (%alist-ref res 'status)))
              (cons (if (= st 409) "409 Conflict" "404 Not Found")
                    (http-json-encode
                      (list->hash-table
                        `(("ok"                  . #f)
                          ("error"               . ,(%alist-ref res 'error))
                          ("rehydrated_clusters" . 0)))))))))))
   (else #f)))

;; C11 Formal Contract Admission Wrapper (`REQ-IDWR-84` — 239-Mutant / 31st SysML v2!)
(def (packstore-restart-contract-admitted?
      emmu-native planes-disjoint chk-clusters reh-clusters active-ram-after-reh
      pack-gen-before pack-gen-after retracted-after live-after retracted-recalled-after
      distinct-tenants post-recalls post-recall-sys post-ood-after post-early-exits
      post-403-rejects post-tenant-leaks k-max-cap peak-ram-after disk-reads native-json
      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)
  (let ((v (u32vector emmu-native planes-disjoint chk-clusters reh-clusters active-ram-after-reh
                      pack-gen-before pack-gen-after retracted-after live-after retracted-recalled-after
                      distinct-tenants post-recalls post-recall-sys post-ood-after post-early-exits
                      post-403-rejects post-tenant-leaks k-max-cap peak-ram-after disk-reads native-json
                      distinct-models reloads aux-ram peak-phys peak-mtl darwin-hr nan-inf)))
    (= (c-kont-idwr-packstore-restart-recovery-admitted v) 1)))
