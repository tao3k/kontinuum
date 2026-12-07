;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Pure HTTP/1.1 Request Parser & Native `:std/encoding/json`
;;; Serializer/Extractor for the Kontinuum IDWR Mesh Pure Native EMMU Cache Gateway
;;; (`server/idwr-mesh/mesh-http-router.ss`, `REQ-IDWR-78`).
;;;   Uses Gerbil's standard `:std/encoding/json` (`string->json`, `json->string`,
;;;   `JSONReadOptions`) — ZERO hand-rolled `string-append` JSON assembly!

(export http-str-find-sub
        http-str-prefix?
        http-str-suffix?
        http-rl-valid-target?
        http-rl-match?
        http-rl-prefix?
        http-rl-query-param-int
        http-json-parse
        http-json-encode
        http-json-escape
        http-json-extract-str
        http-json-extract-last-content
        http-json-extract-int
        http-json-extract-valid-tenant
        http-resolve-tenant-domain
        http-json-extract-bool
        http-read-request
        http-req-bearer-token
        http-req-header
        http-write-json-response
        http-write-text-response
        http-format-mesh-telemetry-json)

(import :std/encoding/json)

(def %json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%alist-ref a k)
  (let ((p (assoc k a))) (if p (cdr p) (error "mesh-http-router missing key" k))))

(def (%str-eq-at? hay off pat)
  (let ((hn (string-length hay)) (pn (string-length pat)))
    (and (fx>= off 0)
         (fx<= (fx+ off pn) hn)
         (let lp ((i 0))
           (cond ((fx>= i pn) #t)
                 ((char=? (string-ref hay (fx+ off i)) (string-ref pat i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (http-str-prefix? pfx s)
  (and (string? pfx) (string? s) (%str-eq-at? s 0 pfx)))

(def (http-str-suffix? sfx s)
  (and (string? sfx) (string? s)
       (%str-eq-at? s (fx- (string-length s) (string-length sfx)) sfx)))

(def (http-str-find-sub hay needle start)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (or (fx= nn 0) (fx< start 0) (fx> (fx+ start nn) hn))
      #f
      (let ((limit (fx- hn nn)))
        (let lp ((i start))
          (cond ((fx> i limit) #f)
                ((%str-eq-at? hay i needle) i)
                (else (lp (fx+ i 1)))))))))

(def (%hex-val ch)
  (let ((cp (char->integer ch)))
    (cond ((and (fx>= cp 48) (fx<= cp 57))  (fx- cp 48))
          ((and (fx>= cp 65) (fx<= cp 70))  (fx- cp 55))
          ((and (fx>= cp 97) (fx<= cp 102)) (fx- cp 87))
          (else #f))))

;; Zero-allocation HTTP/1.1 request-line parser & fail-closed target validator (`F21`/`F23`).
;; Returns `(values meth-end tgt-start path-end tgt-end)` or `(values #f #f #f #f)`.
;; Rejects non-origin targets, control bytes, `\`, `#`, `..` path segments, and
;; malformed or `%00`/`%2e`/`%2f`/`%5c` percent-encoded traversal in the path.
(def (%rl-target-bounds rl)
  (if (not (string? rl))
    (values #f #f #f #f)
    (let ((n (string-length rl)))
      (let find-sp ((i 0))
        (cond
         ((fx>= i n) (values #f #f #f #f))
         ((char=? (string-ref rl i) #\space)
          (let ((ts (fx+ i 1)))
            (if (or (fx= i 0) (fx>= ts n) (not (char=? (string-ref rl ts) #\/)))
              (values #f #f #f #f)
              (let scan ((j ts) (pe #f) (seg-start (fx+ ts 1)))
                (if (or (fx>= j n)
                        (let ((c (string-ref rl j)))
                          (or (char=? c #\space) (char=? c #\return) (char=? c #\newline))))
                  (let* ((path-end (or pe j))
                         (seg-len  (fx- path-end seg-start)))
                    (if (and (not pe) (fx= seg-len 2)
                             (char=? (string-ref rl seg-start) #\.)
                             (char=? (string-ref rl (fx+ seg-start 1)) #\.))
                      (values #f #f #f #f)
                      (values i ts path-end j)))
                  (let* ((c  (string-ref rl j))
                         (cp (char->integer c)))
                    (cond
                     ((or (fx< cp 32) (fx= cp 127) (char=? c #\\) (char=? c #\#))
                      (values #f #f #f #f))
                     ((and (not pe) (char=? c #\?))
                      (if (and (fx= (fx- j seg-start) 2)
                               (char=? (string-ref rl seg-start) #\.)
                               (char=? (string-ref rl (fx+ seg-start 1)) #\.))
                        (values #f #f #f #f)
                        (scan (fx+ j 1) j seg-start)))
                     ((and (not pe) (char=? c #\/))
                      (if (and (fx= (fx- j seg-start) 2)
                               (char=? (string-ref rl seg-start) #\.)
                               (char=? (string-ref rl (fx+ seg-start 1)) #\.))
                        (values #f #f #f #f)
                        (scan (fx+ j 1) #f (fx+ j 1))))
                     ((and (not pe) (char=? c #\%))
                      (let ((h1 (and (fx< (fx+ j 2) n) (%hex-val (string-ref rl (fx+ j 1)))))
                            (h2 (and (fx< (fx+ j 2) n) (%hex-val (string-ref rl (fx+ j 2))))))
                        (if (and h1 h2)
                          (let ((b (fx+ (fx* h1 16) h2)))
                            (if (or (fx= b 0) (fx= b #x2e) (fx= b #x2f) (fx= b #x5c))
                              (values #f #f #f #f)
                              (scan (fx+ j 3) #f seg-start)))
                          (values #f #f #f #f))))
                     (else (scan (fx+ j 1) pe seg-start)))))))))
         (else
          (let ((cp (char->integer (string-ref rl i))))
            (if (and (fx>= cp 65) (fx<= cp 90))
              (find-sp (fx+ i 1))
              (values #f #f #f #f)))))))))

(def (http-rl-valid-target? rl)
  (let-values (((me _ts _pe _te) (%rl-target-bounds rl)))
    (and me #t)))

(def (http-rl-match? rl method exact-path)
  (let-values (((me ts pe _te) (%rl-target-bounds rl)))
    (and me
         (fx= me (string-length method))
         (%str-eq-at? rl 0 method)
         (fx= (fx- pe ts) (string-length exact-path))
         (%str-eq-at? rl ts exact-path))))

(def (http-rl-prefix? rl method path-prefix)
  (let-values (((me ts pe _te) (%rl-target-bounds rl)))
    (and me
         (fx= me (string-length method))
         (%str-eq-at? rl 0 method)
         (fx>= (fx- pe ts) (string-length path-prefix))
         (%str-eq-at? rl ts path-prefix))))

;; Strictly parse an integer query parameter `key=<digits>` after `?` in the request target.
(def (http-rl-query-param-int rl key default-val min-val max-val)
  (let-values (((me _ts pe te) (%rl-target-bounds rl)))
    (if (or (not me) (fx>= (fx+ pe 1) te))
      default-val
      (let ((klen (string-length key))
            (q0   (fx+ pe 1)))
        (let lp ((i q0))
          (cond
           ((fx> (fx+ i klen 1) te) default-val)
           ((and (or (fx= i q0) (char=? (string-ref rl (fx- i 1)) #\&))
                 (%str-eq-at? rl i key)
                 (char=? (string-ref rl (fx+ i klen)) #\=))
            (let ((ds (fx+ i klen 1)))
              (let dig ((j ds) (acc 0))
                (if (and (fx< j te) (char-numeric? (string-ref rl j)))
                  (let ((d (fx- (char->integer (string-ref rl j)) 48)))
                    (dig (fx+ j 1) (if (> acc max-val) acc (+ (* acc 10) d))))
                  (if (and (fx> j ds)
                           (or (fx= j te) (char=? (string-ref rl j) #\&)))
                    (min max-val (max min-val acc))
                    default-val)))))
           (else (lp (fx+ i 1)))))))))

(def (http-json-parse body)
  (with-exception-catcher
    (lambda (_e) (make-hash-table))
    (lambda ()
      (let ((obj (and (string? body)
                      (> (string-length body) 0)
                      (string->json body %json-read-opts))))
        (if (hash-table? obj) obj (make-hash-table))))))

(def (http-json-encode obj)
  (json->string obj))

;; Encode a string via native JSON and strip the surrounding quotes for string helpers.
(def (http-json-escape s)
  (let ((enc (json->string s)))
    (substring enc 1 (- (string-length enc) 1))))

(def (http-json-extract-str body key default-val)
  (let* ((obj (if (hash-table? body) body (http-json-parse body)))
         (v   (hash-get obj key)))
    (if (string? v) v default-val)))

(def (http-json-extract-last-content body default-val)
  (let* ((obj  (if (hash-table? body) body (http-json-parse body)))
         (msgs (hash-get obj "messages")))
    (if (and (pair? msgs))
      (let lp ((xs msgs) (last-c #f))
        (if (null? xs)
          (or last-c (http-json-extract-str obj "prompt" default-val))
          (let* ((m (car xs))
                 (c (and (hash-table? m) (hash-get m "content"))))
            (lp (cdr xs) (if (string? c) c last-c)))))
      (http-json-extract-str obj "prompt" default-val))))

(def (http-json-extract-int body key default-val)
  (let* ((obj (if (hash-table? body) body (http-json-parse body)))
         (v   (hash-get obj key)))
    (cond ((and (integer? v) (finite? v)) (inexact->exact v))
          ((and (number? v) (finite? v))  (inexact->exact (round v)))
          (else default-val))))

;; Strict positive u32 tenant-domain extractor (zero implicit `1001` default; closes `F21`/`F23`).
(def (http-json-extract-valid-tenant body)
  (let* ((obj (if (hash-table? body) body (http-json-parse body))))
    (and (hash-table? obj)
         (hash-key? obj "tenant_domain")
         (let ((v (hash-get obj "tenant_domain")))
           (and (integer? v) (exact? v) (>= v 1) (<= v #xffffffff) v)))))

;; Authenticated fail-closed tenant-domain resolution (`REQ-JPROTO-58`, `ADR-0164`):
;;   - When `"tenant_domain"` is present in `obj`, validate strictly (return `#f` on malformed).
;;   - When omitted, inherit the authenticated `tenant-domain` from `auth` (prevents a scoped
;;     tenant token from falling back to `1001` by omitting `"tenant_domain"`), defaulting to
;;     `1001` only when unauthenticated/admin AND `"tenant_domain"` is absent.
(def (http-resolve-tenant-domain body (auth #f))
  (let ((obj (if (hash-table? body) body (http-json-parse body))))
    (if (and (hash-table? obj) (hash-key? obj "tenant_domain"))
      (http-json-extract-valid-tenant obj)
      (let* ((ap (and (pair? auth) (assoc 'tenant-domain auth)))
             (av (and ap (cdr ap))))
        (if (and (integer? av) (exact? av) (>= av 1) (<= av #xffffffff))
          av
          1001)))))

(def (http-json-extract-bool body key default-val)
  (let* ((obj (if (hash-table? body) body (http-json-parse body)))
         (v   (hash-get obj key)))
    (if (boolean? v) v default-val)))

(def (%trim-header-val s)
  (let* ((n (string-length s))
         (i (let lp ((k 0))
              (if (and (< k n) (let ((c (string-ref s k)))
                                 (or (char=? c #\space) (char=? c #\tab))))
                (lp (+ k 1)) k)))
         (j (let lp ((k n))
              (if (and (> k i) (let ((c (string-ref s (- k 1))))
                                 (or (char=? c #\space) (char=? c #\tab)
                                     (char=? c #\return) (char=? c #\newline))))
                (lp (- k 1)) k))))
    (substring s i j)))

(def (http-req-bearer-token req)
  (if (and (pair? req) (pair? (cdr req)) (pair? (cddr req)))
    (caddr req)
    #f))

(def (http-req-header req name default-val)
  (let ((hdrs (and (pair? req) (pair? (cdr req)) (pair? (cddr req)) (pair? (cdddr req))
                   (cadddr req))))
    (if (pair? hdrs)
      (let ((p (assoc (string-downcase name) hdrs)))
        (if p (cdr p) default-val))
      default-val)))

(def (%split-header-pair h)
  (let ((n (string-length h)))
    (let lp ((i 0))
      (cond ((>= i n) #f)
            ((char=? (string-ref h i) #\:)
             (cons (string-downcase (substring h 0 i))
                   (%trim-header-val (substring h (+ i 1) n))))
            (else (lp (+ i 1)))))))

(def (http-read-request conn)
  (let ((line (read-line conn)))
    (if (eof-object? line)
      #f
      (let* ((n (string-length line))
             (clean (if (and (> n 0) (char=? (string-ref line (- n 1)) #\return))
                      (substring line 0 (- n 1))
                      line))
             (hdrs
               (let lp ((len 0) (bearer #f) (halist '()))
                 (let ((h (read-line conn)))
                   (cond ((eof-object? h) (list len bearer (reverse halist)))
                         ((or (string=? h "") (string=? h "\r")) (list len bearer (reverse halist)))
                         (else
                          (let* ((lo (string-downcase h))
                                 (kv (%split-header-pair h))
                                 (nxt-ha (if kv (cons kv halist) halist)))
                            (cond
                             ((http-str-prefix? "content-length:" lo)
                              (let ((v (let d ((i 15) (a 0))
                                         (if (>= i (string-length lo)) a
                                           (let ((c (string-ref lo i)))
                                             (if (char-numeric? c)
                                               (d (+ i 1) (+ (* a 10) (- (char->integer c) 48)))
                                               (d (+ i 1) a)))))))
                                (lp v bearer nxt-ha)))
                             ((http-str-prefix? "authorization:" lo)
                              (let* ((raw (%trim-header-val (substring h 14 (string-length h))))
                                     (rlo (string-downcase raw))
                                     (tok (if (http-str-prefix? "bearer " rlo)
                                            (let ((t (%trim-header-val (substring raw 7 (string-length raw)))))
                                              (if (> (string-length t) 0) t #f))
                                            #f)))
                                (lp len tok nxt-ha)))
                             (else (lp len bearer nxt-ha)))))))))
             (clen   (car hdrs))
             (bearer (cadr hdrs))
             (halist (caddr hdrs))
             (body (if (> clen 0)
                     (let ((out (open-output-string)))
                       (let r ((got 0))
                         (when (< got clen)
                           (let ((c (read-char conn)))
                             (unless (eof-object? c)
                               (write-char c out)
                               (let ((cp (char->integer c)))
                                 (r (+ got (cond ((< cp #x80) 1)
                                                 ((< cp #x800) 2)
                                                 ((< cp #x10000) 3)
                                                 (else 4)))))))))
                       (get-output-string out))
                     "")))
        (list clean body bearer halist)))))

(def (%format-extra-headers hdrs)
  (if (or (not (pair? hdrs)) (null? hdrs))
    ""
    (let ((out (open-output-string)))
      (for-each
        (lambda (h)
          (when (and (pair? h) (string? (car h)))
            (display (car h) out)
            (display ": " out)
            (display (if (string? (cdr h)) (cdr h) (number->string (cdr h))) out)
            (display "\r\n" out)))
        hdrs)
      (get-output-string out))))

(def (http-write-json-response conn status-str payload extra-headers: (p-extra '()))
  (let* ((json-body (if (string? payload) payload (json->string payload)))
         (byte-len  (u8vector-length (string->utf8 json-body))))
    (display (string-append "HTTP/1.1 " status-str "\r\n"
                            "Content-Type: application/json\r\n"
                            (%format-extra-headers p-extra)
                            "Content-Length: " (number->string byte-len) "\r\n"
                            "Connection: close\r\n\r\n"
                            json-body)
             conn)
    (force-output conn)))

(def (http-write-text-response conn status-str content-type body-str)
  (let ((byte-len (u8vector-length (string->utf8 body-str))))
    (display (string-append "HTTP/1.1 " status-str "\r\n"
                            "Content-Type: " content-type "\r\n"
                            "Content-Length: " (number->string byte-len) "\r\n"
                            "Connection: close\r\n\r\n"
                            body-str)
             conn)
    (force-output conn)))

(def (http-format-mesh-telemetry-json t)
  (json->string
    (list->hash-table
      `(("co_resident_models"            . ,(%alist-ref t 'co-resident-models))
        ("co_resident_gb"                . 42.66)
        ("aux_router_ram_mb"             . 0)
        ("total_requests"                . ,(%alist-ref t 'total-requests))
        ("total_tokens_streamed"         . ,(%alist-ref t 'total-tokens-streamed))
        ("endo_gate_invocations"         . ,(%alist-ref t 'endo-gate-invocations))
        ("endo_early_exits"              . ,(%alist-ref t 'endo-early-exits))
        ("endo_ood_escalations"          . ,(%alist-ref t 'endo-ood-escalations))
        ("model_reload_count"            . ,(%alist-ref t 'model-reload-count))
        ("distinct_models_served"        . ,(%alist-ref t 'distinct-models-served))
        ("peak_phys_mb"                  . ,(%alist-ref t 'peak-phys-mb))
        ("peak_mtl_mb"                   . ,(%alist-ref t 'peak-mtl-mb))
        ("darwin_headroom_mb"            . ,(%alist-ref t 'darwin-headroom-mb))
        ("anon_slab_bytes"               . ,(%alist-ref t 'anon-slab-bytes))
        ("neon_lm_head_used"             . ,(%alist-ref t 'neon-lm-head-used))
        ("total_nan_inf"                 . ,(%alist-ref t 'total-nan-inf))
        ("cache_engine"                  . "emmu-cache")
        ("emmu_cache_native_only"        . ,(%alist-ref t 'emmu-cache-native-only))
        ("emmu_planes_disjoint"          . ,(%alist-ref t 'planes-disjoint))
        ("emmu_publishes"                . ,(%alist-ref t 'emmu-publishes))
        ("emmu_ghost_hits"               . ,(%alist-ref t 'emmu-ghost-hits))
        ("emmu_forks"                    . ,(%alist-ref t 'emmu-forks))
        ("emmu_parks"                    . ,(%alist-ref t 'emmu-parks))
        ("emmu_recalls"                  . ,(%alist-ref t 'emmu-recalls))
        ("emmu_pack_dedup_hits"          . ,(%alist-ref t 'pack-dedup-hits))
        ("emmu_pack_dedup_saved_bytes"   . ,(%alist-ref t 'pack-dedup-saved-bytes))
        ("emmu_pack_restore_syscalls"    . ,(%alist-ref t 'pack-restore-syscalls))
        ("emmu_compacts"                 . ,(%alist-ref t 'pack-compacts))
        ("emmu_pack_generation"          . ,(%alist-ref t 'pack-generation))
        ("emmu_pack_retracted_after"     . ,(%alist-ref t 'pack-retracted-after))
        ("emmu_tenant_rejects"           . ,(%alist-ref t 'tenant-rejects))
        ("emmu_absorbs"                  . ,(%alist-ref t 'emmu-absorbs))
        ("emmu_reject_rollbacks"         . ,(%alist-ref t 'emmu-reject-rollbacks))
        ("emmu_dred_invalidations"       . ,(%alist-ref t 'emmu-dred-invalidations))
        ("emmu_firewall_rollbacks"       . ,(%alist-ref t 'emmu-firewall-rollbacks))
        ("emmu_rollback_restore_syscalls" . ,(%alist-ref t 'emmu-rollback-restore-syscalls))
        ("emmu_s32_neon_parity"          . ,(%alist-ref t 'emmu-s32-neon-parity))
        ("emmu_s32_last_pruned"          . ,(%alist-ref t 'emmu-s32-last-pruned))
        ("emmu_s32_last_sink_local_kept" . ,(%alist-ref t 'emmu-s32-last-sink-local-kept))
        ("emmu_s32_last_iso_excluded"    . ,(%alist-ref t 'emmu-s32-last-iso-excluded))
        ("universal_basis_transfers"     . ,(%alist-ref t 'ub-transfers))
        ("universal_qwen_capture_bps"    . ,(%alist-ref t 'ub-qwen-capture-bps))
        ("universal_gemma_capture_bps"   . ,(%alist-ref t 'ub-gemma-capture-bps))
        ("universal_ood_offset_bps"      . ,(%alist-ref t 'ub-ood-offset-bps))
        ("universal_disk_reads"          . ,(%alist-ref t 'ub-disk-reads))
        ("cross_model_transfer_runs"     . ,(%alist-ref t 'cm-transfer-runs))
        ("cross_model_ood_before"        . ,(%alist-ref t 'cm-gemma-ood-before))
        ("cross_model_ood_after"         . ,(%alist-ref t 'cm-gemma-ood-after))
        ("cross_model_domain_a_retain"   . ,(%alist-ref t 'cm-domain-a-retain-ood))
        ("cross_model_early_exit"        . ,(%alist-ref t 'cm-early-exit-unlocked))
        ("cross_model_rollback_ok"       . ,(%alist-ref t 'cm-rollback-ok))
        ("cross_model_disk_reads"        . ,(%alist-ref t 'cm-disk-gguf-reads))
        ("multicluster_transfer_runs"    . ,(%alist-ref t 'mc-transfer-runs))
        ("multicluster_unique_subwords"  . ,(%alist-ref t 'mc-total-unique-subwords))
        ("multicluster_active_gemma"     . ,(%alist-ref t 'mc-active-clusters-gemma))
        ("multicluster_active_qwen"      . ,(%alist-ref t 'mc-active-clusters-qwen))
        ("multicluster_single_overflow"  . ,(%alist-ref t 'mc-single-overflow-ood))
        ("multicluster_gemma_all3_ood"   . ,(%alist-ref t 'mc-gemma-all3-ood-after))
        ("multicluster_qwen_all3_ood"    . ,(%alist-ref t 'mc-qwen-all3-ood-after))
        ("multicluster_recall_ok"        . ,(%alist-ref t 'mc-cluster-recall-ok))
        ("multicluster_recall_syscalls"  . ,(%alist-ref t 'mc-cluster-recall-syscalls))
        ("paged_bank_chat_turns"         . ,(%alist-ref t 'pm-chat-turns))
        ("paged_bank_k_max"              . ,(%alist-ref t 'pm-k-max-cap))
        ("paged_bank_total_clusters"     . ,(%alist-ref t 'pm-total-clusters))
        ("paged_bank_peak_active_ram"    . ,(%alist-ref t 'pm-peak-active-clusters))
        ("paged_bank_unique_subwords"    . ,(%alist-ref t 'pm-total-unique-subwords))
        ("paged_bank_cold_parked"        . ,(%alist-ref t 'pm-cold-clusters-parked))
        ("paged_bank_revisit_recalled"      . ,(%alist-ref t 'pm-revisit-recalled))
        ("paged_bank_revisit_recalls_total" . ,(%alist-ref t 'pm-revisit-recalls-total))
        ("paged_bank_revisit_syscalls"      . ,(%alist-ref t 'pm-revisit-syscalls))
        ("paged_bank_revisit_ood_after"     . ,(%alist-ref t 'pm-revisit-ood-after))
        ("paged_bank_revisit_early_exit"    . ,(%alist-ref t 'pm-revisit-early-exit))
        ("paged_bank_tenant_rejects"        . ,(%alist-ref t 'pm-tenant-rejects))
        ("paged_bank_distinct_tenants"      . ,(%alist-ref t 'pm-distinct-tenants))
        ("paged_bank_online_compactions"    . ,(%alist-ref t 'pm-online-compactions))
        ("paged_bank_retracted_clusters"    . ,(%alist-ref t 'pm-retracted-clusters))
        ("paged_bank_pack_generation"       . ,(%alist-ref t 'pm-pack-generation))
        ("paged_bank_pack_retracted_after"  . ,(%alist-ref t 'pm-pack-retracted-after))))))
