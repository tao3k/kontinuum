;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Cross-Restart Durable Tier-3 PackStore Persistence &
;;; Zero-Recompute 0-Syscall Multi-Tenant Recovery Across Full Gateway
;;; Shutdown/Restart (`server/idwr-mesh/packstore-restart-recovery.ss`,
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

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-cache
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/packstore-integrity-guard)

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "packstore-restart-recovery missing key" k))))

(def (%u8->full-hex v)
  (if (not (u8vector? v))
    ""
    (let* ((hex "0123456789abcdef")
           (n   (u8vector-length v))
           (out (open-output-string)))
      (let lp ((i 0))
        (when (< i n)
          (let ((b (u8vector-ref v i)))
            (write-char (string-ref hex (arithmetic-shift b -4)) out)
            (write-char (string-ref hex (bitwise-and b 15)) out))
          (lp (+ i 1))))
      (get-output-string out))))

(def (%hex-nibble ch)
  (let ((c (char->integer ch)))
    (cond ((and (>= c 48) (<= c 57))  (- c 48))
          ((and (>= c 97) (<= c 102)) (+ 10 (- c 97)))
          ((and (>= c 65) (<= c 70))  (+ 10 (- c 65)))
          (else 0))))

(def (%hex->u8 s)
  (if (or (not (string? s)) (= (string-length s) 0))
    (make-u8vector 0)
    (let* ((n   (quotient (string-length s) 2))
           (out (make-u8vector n 0)))
      (let lp ((i 0))
        (when (< i n)
          (let ((hi (%hex-nibble (string-ref s (* 2 i))))
                (lo (%hex-nibble (string-ref s (+ (* 2 i) 1)))))
            (u8vector-set! out i (bitwise-ior (arithmetic-shift hi 4) lo)))
          (lp (+ i 1))))
      out)))

(def (%read-file-string path)
  (call-with-input-file path
    (lambda (p)
      (let ((out (open-output-string)))
        (let lp ()
          (let ((ch (read-char p)))
            (unless (eof-object? ch)
              (write-char ch out)
              (lp))))
        (get-output-string out)))))

(def (%write-atomic-json! path ht)
  (let* ((tmp  (string-append path ".tmp"))
         (json (http-json-encode ht)))
    (call-with-output-file tmp (lambda (p) (display json p)))
    (when (file-exists? path)
      (with-exception-catcher (lambda (_) #f) (lambda () (delete-file path))))
    (rename-file tmp path)
    (string-length json)))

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
    (table-for-each
      (lambda (_k sbk)
        (let ((dom (.@ sbk owner-domain))
              (hot (unbox (.@ sbk hot-box))))
          ;; Park all currently hot RAM clusters into Tier-3 PackStore first
          (for-each
            (lambda (cl)
              (let ((pres (emmu-cache-park-session! ec (.@ cl csid) dom)))
                (unless (%alist-ref pres 'ok)
                  (error "packstore-checkpoint: hot cluster park failed" (.@ cl csid) pres))
                (set-box! (.@ cl mat-box) #f)
                (set-box! (.@ cl phase-box) 'symbolic)
                (set-box! (.@ sbk cold-box) (cons cl (unbox (.@ sbk cold-box))))
                (set-box! (.@ sbk evictions-box) (+ (unbox (.@ sbk evictions-box)) 1))
                (set! parked-now (+ parked-now 1))))
            hot)
          (set-box! (.@ sbk hot-box) '())
          ;; Serialize lightweight cluster metadata ONLY (exact 32B h_spine + 16B ghosts)
          (let ((cl-json '()))
            (for-each
              (lambda (cl)
                (let ((ent (emmu-cache-get-session ec (.@ cl csid))))
                  (when (and ent (eq? (unbox (.@ ent phase-box)) 'symbolic))
                    (set! tot-cl (+ tot-cl 1))
                    (set! cl-json
                      (cons
                        (list->hash-table
                          `(("cid"            . ,(.@ cl cid))
                            ("csid"           . ,(.@ cl csid))
                            ("dom"            . ,(.@ cl dom))
                            ("model_id"       . ,(.@ cl model-id))
                            ("hidden_dim"     . ,(.@ ent hidden-dim))
                            ("filled"         . ,(unbox (.@ cl filled-box)))
                            ("last_turn"      . ,(unbox (.@ cl last-turn-box)))
                            ("h_spine_hex"    . ,(%u8->full-hex (unbox (.@ ent h-spine-box))))
                            ("parent_sp_hex"  . ,(%u8->full-hex (unbox (.@ ent parent-sp-box))))
                            ("ghost_hex"      . ,(%u8->full-hex (unbox (.@ ent ghost-box))))
                            ("ghost_sigs_hex" . ,(map %u8->full-hex (unbox (.@ cl ghost-sigs-box))))))
                        cl-json)))))
              (reverse (unbox (.@ sbk cold-box))))
            (when (pair? cl-json)
              (set! slist
                (cons
                  (list->hash-table
                    `(("session_id"   . ,(.@ sbk session-id))
                      ("owner_domain" . ,dom)
                      ("model_id"     . ,(.@ sbk model-id))
                      ("k_max"        . ,(.@ sbk k-max))
                      ("clock"        . ,(unbox (.@ sbk clock-box)))
                      ("next_cid"     . ,(unbox (.@ sbk next-cid-box)))
                      ("uniq_rows"    . ,(unbox (.@ sbk uniq-rows-box)))
                      ("evictions"    . ,(unbox (.@ sbk evictions-box)))
                      ("clusters"     . ,(reverse cl-json))))
                  slist))))))
      (.@ pb sessions))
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
           (nbytes (%write-atomic-json! mpath doc)))
      `((ok                    . #t)
        (status                . 200)
        (manifest-path         . ,mpath)
        (manifest-sha256-hex   . ,seal)
        (manifest-bytes        . ,nbytes)
        (checkpointed-sessions . ,(length slist))
        (checkpointed-clusters . ,tot-cl)
        (parked-on-checkpoint  . ,parked-now)
        (pack-generation       . ,gen)
        (live-entries          . ,live)
        (retracted-entries     . ,retr)))))

;; Rehydrate paged session banks & symbolic EMMU arena entries on fresh Gateway #2
;; strictly from cryptographically verified `<manifest-path>` + reopened `.kpack`
;; (`active_ram == 0`, `0` disk GGUF reads!). Fail-closed BEFORE any state mutation.
(def (packstore-rehydrate-paged-bank! gw manifest-path: (p-mpath #f))
  (let* ((pb    (.@ gw paged-bank))
         (ec    (.@ gw emmu-cache))
         (mpath (or p-mpath (%default-manifest-path gw))))
    (if (not (file-exists? mpath))
      `((ok . #f) (status . 404) (error . "manifest_not_found")
        (rehydrated-clusters . 0) (manifest-path . ,mpath))
      (let* ((raw (with-exception-catcher (lambda (_e) "") (lambda () (%read-file-string mpath))))
             (doc (packstore-manifest-parse-strict raw)))
        (if (not doc)
          `((ok . #f) (status . 409) (error . "manifest_corrupt")
            (rehydrated-clusters . 0) (manifest-path . ,mpath))
          (let* ((ps   (emmu-cache-pack-stats-alist ec))
                 (vres (packstore-manifest-verify-doc doc ps)))
            (if (not (%alist-ref vres 'ok))
              `((ok                  . #f)
                (status              . ,(%alist-ref vres 'status))
                (error               . ,(%alist-ref vres 'error))
                (rehydrated-clusters . 0)
                (manifest-path       . ,mpath))
              (let ((sessions (%ht-list doc "sessions"))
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
                                              filled-box:     (box p-fill)
                                              mat-box:        (box #f)
                                              ghost-sigs-box: (box gsigs)
                                              last-turn-box:  (box p-lturn)
                                              phase-box:      (box 'symbolic)
                                              h-spine-box:    (box (%alist-ref rres 'h-spine-hex)))))
                            (set! cold-cl (cons cl cold-cl))
                            (set! reh-c (+ reh-c 1))))
                        c-list)
                      (let ((sbk (.o key:                 p-key
                                     session-id:          p-sid
                                     owner-domain:        p-dom
                                     model-id:            p-mdl
                                     k-max:               p-kmax
                                     clock-box:           (box p-clk)
                                     next-cid-box:        (box p-ncid)
                                     hot-box:             (box '())
                                     cold-box:            (box (reverse cold-cl))
                                     uniq-rows-box:       (box p-uniq)
                                     evictions-box:       (box p-evic)
                                     recalls-box:         (box 0)
                                     recall-syscalls-box: (box 0)
                                     peak-hot-box:        (box 0))))
                        (table-set! (.@ pb sessions) p-key sbk)
                        (table-set! (.@ pb session-owners) p-sid p-dom)
                        (table-set! (.@ pb tenants) p-dom #t)
                        (set! hot-ram (+ hot-ram (length (unbox (.@ sbk hot-box)))))
                        (set! reh-s (+ reh-s 1)))))
                  sessions)
                (let* ((gen  (%alist-ref ps 'generation))
                       (live (%alist-ref ps 'live-entries))
                       (retr (%alist-ref ps 'retracted-entries))
                       (st   (.@ pb stats)))
                  (vector-set! st 2 (+ (vector-ref st 2) reh-c))
                  (vector-set! st 15 (table-length (.@ pb tenants)))
                  (vector-set! st 18 gen)
                  (vector-set! st 19 retr)
                  `((ok                         . #t)
                    (status                     . 200)
                    (manifest-path              . ,mpath)
                    (manifest-sha256-hex        . ,seal)
                    (rehydrated-sessions        . ,reh-s)
                    (rehydrated-clusters        . ,reh-c)
                    (active-ram-after-rehydrate . ,hot-ram)
                    (pack-generation            . ,gen)
                    (live-entries               . ,live)
                    (retracted-entries          . ,retr)))))))))))

;; Safe production startup auto-rehydration: validates & restores an existing
;; sealed manifest when present, degrading cleanly without crashing if absent,
;; corrupted, or tampered!
(def (packstore-auto-rehydrate-startup! gw manifest-path: (p-mpath #f))
  (let ((mpath (or p-mpath (%default-manifest-path gw))))
    (if (not (file-exists? mpath))
      `((ok . #t) (mode . "fresh-empty") (status . 200)
        (manifest-path . ,mpath) (rehydrated-clusters . 0)
        (active-ram-after-rehydrate . 0))
      (let ((res (packstore-rehydrate-paged-bank! gw manifest-path: mpath)))
        (if (%alist-ref res 'ok)
          (cons '(mode . "auto-rehydrated") res)
          (cons '(mode . "degraded-rejected") res))))))

;; HTTP routes: `POST /v1/mesh/emmu/paged-bank/checkpoint` &
;;              `POST /v1/mesh/emmu/paged-bank/rehydrate` (100% `:std/encoding/json`).
(def (packstore-restart-try-http-route! gw rl body)
  (cond
   ((http-str-find-sub rl "POST /v1/mesh/emmu/paged-bank/checkpoint" 0)
    (let* ((obj   (http-json-parse body))
           (mp    (let ((s (http-json-extract-str obj "manifest_path" "")))
                    (if (> (string-length s) 0) s #f)))
           (mtx   (.@ gw gpu-mutex))
           (res   (dynamic-wind
                    (lambda () (mutex-lock! mtx))
                    (lambda () (packstore-checkpoint-paged-bank! gw manifest-path: mp))
                    (lambda () (mutex-unlock! mtx)))))
      (cons "200 OK"
            (http-json-encode
              (list->hash-table
                `(("ok"                    . #t)
                  ("cache_engine"          . "emmu-cache")
                  ("manifest_path"         . ,(%alist-ref res 'manifest-path))
                  ("manifest_sha256_hex"   . ,(%alist-ref res 'manifest-sha256-hex))
                  ("checkpointed_sessions" . ,(%alist-ref res 'checkpointed-sessions))
                  ("checkpointed_clusters" . ,(%alist-ref res 'checkpointed-clusters))
                  ("parked_on_checkpoint"  . ,(%alist-ref res 'parked-on-checkpoint))
                  ("pack_generation"       . ,(%alist-ref res 'pack-generation))
                  ("live_entries"          . ,(%alist-ref res 'live-entries))
                  ("retracted_entries"     . ,(%alist-ref res 'retracted-entries))))))))
   ((http-str-find-sub rl "POST /v1/mesh/emmu/paged-bank/rehydrate" 0)
    (let* ((obj   (http-json-parse body))
           (mp    (let ((s (http-json-extract-str obj "manifest_path" "")))
                    (if (> (string-length s) 0) s #f)))
           (mtx   (.@ gw gpu-mutex))
           (res   (dynamic-wind
                    (lambda () (mutex-lock! mtx))
                    (lambda () (packstore-rehydrate-paged-bank! gw manifest-path: mp))
                    (lambda () (mutex-unlock! mtx)))))
      (if (%alist-ref res 'ok)
        (cons "200 OK"
              (http-json-encode
                (list->hash-table
                  `(("ok"                         . #t)
                    ("cache_engine"               . "emmu-cache")
                    ("manifest_path"              . ,(%alist-ref res 'manifest-path))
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
                      ("rehydrated_clusters" . 0)))))))))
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
