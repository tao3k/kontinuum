;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; High-Concurrency One-Shot Wave, Organic Queue-Saturation State Placement,
;;; and Lost-KV Failed-Branch Failover Verification
;;; (`benchmarks/concurrent-placement-and-crash-recovery-bench.ss`).
;;;
;;; Exercises three live capabilities on Apple Silicon Metal (`Audit0ULP`):
;;;   1. Concurrent Multi-Fiber fan-out One-Shot vs Multi-Shot Suspend-Wake Waves
;;;      (`W in {16, 64, 256}` concurrent fibers x `250` suspend/resumes on native `-O`
;;;      compiled driver), quantifying host control-plane scaling under concurrency.
;;;   2. Organic In-Flight Queue-Saturation Placement across 3 real production
;;;      `kontinuum-serve` OS processes (`serve-audit-1`, `serve-audit-2`,
;;;      `serve-fast-3` over Mutual TLS + Ed25519 DID + UCAN) with ZERO manual
;;;      `set-worker-queue-hint` overrides: concurrent in-flight GPU work on
;;;      `serve-audit-1` organically triggers `spilled-from-affinity=#t` onto
;;;      idle `serve-audit-2` while excluding `serve-fast-3`.
;;;   3. Live Lost-KV Failed-Branch Recovery under OS `SIGKILL` of the KV-owning
;;;      shard (`serve-audit-1`): peer-disconnect wake-up advances `cluster-epoch`,
;;;      purges stale affinity, automatically rebuilds the failed branch on healthy
;;;      `serve-audit-2` with bit-identical deterministic output, then proves
;;;      fail-closed exhaustion (`audit-0ulp-fail-closed`) when `serve-audit-2`
;;;      is also killed leaving only `serve-fast-3`.

(import :std/actor
        :std/control
        :std/io
        :std/net/address
        :std/os/signal
        :std/string/utf8
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/keystore/persistent
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :std/ensemble/network
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export main)

(def %pass-str "kontinuum-concurrent-failover-pass")
(def %passphrase (string->utf8 %pass-str))

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (round2 (x : :real))
  (/ (round (* (exact->inexact x) 100.0)) 100.0))

(def (round1 (x : :real))
  (/ (round (* (exact->inexact x) 10.0)) 10.0))

(def (str-find-substr (hay : :string) (needle : :string))
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let ((lim (fx- hlen nlen)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond
               ((fx= j nlen) i)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1)))))))))))

;;; =========================================================================
;;; Part 1: GC-Isolated ABBA Concurrent Multi-Fiber fan-out One-Shot Waves
;;;   Calls `(##gc)` before every timed arm and runs paired ABBA trials (3
;;;   trials per width, taking median) to eliminate cross-arm GC carryover.
;;; =========================================================================
(def (median3 a b c)
  (car (cdr (list-sort < (list a b c)))))

(def (bench-concurrent-oneshot-waves!)
  (let ((rounds-per-fiber 100)
        (widths '(16 64 256)))
    (displayln "CONCURRENT_ONESHOT_WAVE_HEADER driver=compiled_O gc_isolated=true protocol=ABBA_median3 rounds_per_fiber=" rounds-per-fiber)
    (force-output)
    (for-each
      (lambda ((W :- :fixnum))
        (let* ((total-ops (fx* W rounds-per-fiber))
               (run-wave
                (lambda (oneshot?)
                  (##gc)
                  (let* ((t0 (now-s))
                         (comps (make-vector W #f)))
                    (let sp ((w 0 :- :fixnum))
                      (when (fx< w W)
                        (let ((c (make-completion (list 'wave w)))
                              (tag (make-continuation-prompt-tag (list 'kont-wave w))))
                          (vector-set! comps w c)
                          (spawn/name (list 'kont-wave-fiber w)
                            (lambda ()
                              (let lp ((r 0 :- :fixnum) (acc 0 :- :fixnum))
                                (if (fx>= r rounds-per-fiber)
                                  (completion-try-post! c acc)
                                  (let* ((kbox #f)
                                         (_ (call-with-continuation-prompt
                                              (lambda ()
                                                (fx+ 1
                                                     (if oneshot?
                                                       (call-with-one-shot-composable-continuation
                                                         (lambda (k) (set! kbox k) (abort-current-continuation tag 0))
                                                         tag)
                                                       (call-with-composable-continuation
                                                         (lambda (k) (set! kbox k) (abort-current-continuation tag 0))
                                                         tag))))
                                              tag
                                              values))
                                         (v (call-with-continuation-prompt (lambda () (kbox r)) tag values)))
                                    (lp (fx+ r 1) (fx+ acc v))))))))
                        (sp (fx+ w 1))))
                    (let join ((w 0 :- :fixnum) (sum 0 :- :fixnum))
                      (if (fx>= w W)
                        (values (* (- (now-s) t0) 1000.0) sum)
                        (join (fx+ w 1) (fx+ sum (completion-wait! (vector-ref comps w))))))))))
          ;; Warmup once per width
          (let-values (((_w1 _s1) (run-wave #t))
                       ((_w2 _s2) (run-wave #f)))
            ;; ABBA-ordered 3 paired GC-isolated trials: (os, ms), (ms, os), (os, ms)
            (let-values (((os1 s1) (run-wave #t))
                         ((ms1 s2) (run-wave #f))
                         ((ms2 s3) (run-wave #f))
                         ((os2 s4) (run-wave #t))
                         ((os3 s5) (run-wave #t))
                         ((ms3 s6) (run-wave #f)))
              (unless (and (fx= s1 s2) (fx= s2 s3) (fx= s3 s4) (fx= s4 s5) (fx= s5 s6))
                (error "Concurrent wave checksum mismatch" W s1 s2 s3 s4 s5 s6))
              (let* ((os-med (median3 os1 os2 os3))
                     (ms-med (median3 ms1 ms2 ms3))
                     (os-ops-s (/ (exact->inexact total-ops) (max 1e-6 (/ os-med 1000.0))))
                     (ms-ops-s (/ (exact->inexact total-ops) (max 1e-6 (/ ms-med 1000.0)))))
                (displayln
                  "CONCURRENT_WAVE fibers=" W
                  " total_ops=" total-ops
                  " oneshot_med_ms=" (round2 os-med)
                  " multishot_med_ms=" (round2 ms-med)
                  " oneshot_kops_s=" (round1 (/ os-ops-s 1000.0))
                  " multishot_kops_s=" (round1 (/ ms-ops-s 1000.0))
                  " speedup_x=" (round2 (/ ms-med (max 0.001 os-med))))
                (force-output))))))
      widths)))

;;; =========================================================================
;;; Parts 2 & 3: Live 3-Production-Serve Organic Saturation & SIGKILL Recovery
;;; =========================================================================
(def (spawn-prod-serve! serve-bin mdir port linear-mode ks-dir ucan-db)
  (let ((p (open-process
             (list path: "/usr/bin/env"
                   arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                                    (string-append "KONTINUUM_MODEL_DIR=" mdir)
                                    "KONTINUUM_BACKEND=metal"
                                    "KONTINUUM_DTYPE=f16"
                                    (string-append "KONTINUUM_LINEAR_MODE=" linear-mode)
                                    "KONTINUUM_ARENA_BLOCKS=256"
                                    "KONTINUUM_MAX_SEQ_LEN=512"
                                    "KONTINUUM_ENSEMBLE_LISTEN=127.0.0.1:0"
                                    (string-append "KONTINUUM_ENSEMBLE_KEYSTORE_DIR=" ks-dir)
                                    (string-append "KONTINUUM_ENSEMBLE_UCAN_DB=" ucan-db)
                                    (string-append "KONTINUUM_ENSEMBLE_PASSPHRASE=" %pass-str)
                                    serve-bin "-:p4,max-heap=1G")
                   stdin-redirection: #f
                   stdout-redirection: #t
                   stderr-redirection: #t))))
    (let lp ()
      (let ((line (read-line p)))
        (cond
         ((eof-object? line) (error "Production serve exited before READY" port linear-mode))
         ((str-find-substr line "READY on http://")
          (let ((ei (str-find-substr line " | Ensemble: ")))
            (unless ei (error "READY line missing Ensemble banner" line))
            (let* ((tail (substring line (fx+ ei 13) (string-length line)))
                   (at (str-find-substr tail " @ ")))
              (unless at (error "Malformed Ensemble banner" tail))
              (values p (substring tail 0 at)
                      (string->address (substring tail (fx+ at 3) (string-length tail)))))))
         (else (lp)))))))

(def (drain-sigterm! proc label)
  (kill (process-pid proc) SIGTERM)
  (let lp ((saw-ok? #f))
    (let ((line (read-line proc)))
      (cond
       ((eof-object? line)
        (let ((rc (process-status proc)))
          (close-port proc)
          (unless (and saw-ok? (fx= rc 0))
            (error "Missing SHUTDOWN_OK live_cow_slabs=0" label saw-ok? rc))))
       (else
        (lp (or saw-ok?
                (and (str-find-substr line "SHUTDOWN_OK live_cow_slabs=0 dram_live_slabs=0") #t))))))))

(def (reap-sigkilled! proc)
  (with-catch (lambda (_) #f) (lambda () (process-status proc)))
  (with-catch (lambda (_) #f) (lambda () (close-port proc))))

(def (run-organic-placement-and-crash-recovery! serve-bin mdir)
  (let* ((tmp-dir (string-append "/tmp/kont-organic-crash-" (number->string (inexact->exact (floor (now-ms))))))
         (_ (create-directory* tmp-dir))
         (root-ks (make-memory-keystore %passphrase))
         (root-did (Keystore-generate-key! root-ks))
         (root-cap (open-capability-context ":memory:" root-ks))
         (expire (+ (current-time-seconds) 3600))
         (setup-node
          (lambda (nm)
            (let* ((ks-dir (string-append tmp-dir "/" nm ".ks"))
                   (uc-db  (string-append tmp-dir "/" nm ".ucan.sqlite"))
                   (ks (create-persistent-keystore ks-dir %passphrase))
                   (did (Keystore-generate-key! ks))
                   (cap (open-capability-context uc-db ks)))
              (CapabilityContext-add-root! cap root-did)
              (CapabilityContext-add-output-anchor!
                cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
              (CapabilityContext-close cap)
              (Closer-close ks)
              (values ks-dir uc-db did)))))
    (let-values (((ksc dbc _didc) (setup-node "coord"))
                 ((ks1 db1 _d1) (setup-node "audit-1"))
                 ((ks2 db2 _d2) (setup-node "audit-2"))
                 ((ks3 db3 _d3) (setup-node "fast-3")))
      (let* ((c1 (make-completion 'p1)) (c2 (make-completion 'p2)) (c3 (make-completion 'p3))
             (_s1 (spawn/name 'sp1 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19241 "audit" ks1 db1))) (completion-try-post! c1 (vector p d a))))))
             (_s2 (spawn/name 'sp2 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19242 "audit" ks2 db2))) (completion-try-post! c2 (vector p d a))))))
             (_s3 (spawn/name 'sp3 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19243 "fast"  ks3 db3))) (completion-try-post! c3 (vector p d a))))))
             (v1 (completion-wait! c1)) (v2 (completion-wait! c2)) (v3 (completion-wait! c3))
             (p1 (vector-ref v1 0)) (did1 (vector-ref v1 1)) (addr1 (vector-ref v1 2))
             (p2 (vector-ref v2 0)) (did2 (vector-ref v2 1)) (addr2 (vector-ref v2 2))
             (p3 (vector-ref v3 0)) (did3 (vector-ref v3 1)) (addr3 (vector-ref v3 2))
             (p1-killed? #f)
             (p2-killed? #f)
             (cks (open-persistent-keystore ksc %passphrase))
             (cdid (car (Keystore-list-keys cks)))
             (ccap (open-capability-context dbc cks))
             (ehost (open-ensemble-actor-host cdid ccap))
             (ahost (ensemble-host-actor-host ehost))
             (router (start-cluster-router! ensemble-host: ehost)))
        (unwind-protect
          (parameterize ((current-actor-host ahost))
            (ensemble-host-connect! ehost did1 (list addr1))
            (ensemble-host-connect! ehost did2 (list addr2))
            (ensemble-host-connect! ehost did3 (list addr3))
            (cluster-call router ['register-worker "serve-audit-1" did1 (Handle did1 "kontinuum-engine") "audit" #t])
            (cluster-call router ['register-worker "serve-audit-2" did2 (Handle did2 "kontinuum-engine") "audit" #t])
            (cluster-call router ['register-worker "serve-fast-3"  did3 (Handle did3 "kontinuum-engine") "fast"  #f])

            (let* ((long-prompt
                    (string-append
                      "System policy: keep deterministic 0-ULP JSON analytics outputs across distributed failover. "
                      "Cluster inventory: analytics_a, analytics_b, analytics_c, warehouse_primary, replica_west. "
                      "Audit ledger: record schema migrations, verify rollback isolation, and avoid destructive drops. "
                      "Return one concise SQL maintenance summary for warehouse_primary:\n"))
                   ;; Step 2a: Cold pin session `sid-organic-1` on `serve-audit-1` (ZERO queue hints!)
                   (r-pin (cluster-call router
                            ['generate-placed "req-pin" long-prompt 8 #f "sid-organic-1" 60000 20000 #f #f #f
                             120 1 180 0.6 #t]))
                   (pin-node (alist-get r-pin 'node-id))
                   (golden-text (alist-get r-pin 'text)))
              (unless (and (equal? pin-node "serve-audit-1") (string? golden-text) (fx> (string-length golden-text) 0))
                (error "Expected initial pin on serve-audit-1 with non-empty text" r-pin))

              ;; Step 2b: Organic in-flight queue saturation (ZERO manual `set-worker-queue-hint`!).
              ;; Launch 3 simultaneous `generate-placed` RPCs referencing `parent-sid="sid-organic-1"`
              ;; with 24 generated tokens so Request 1 occupies `serve-audit-1` (`inflight=1 -> 180ms > 72ms`),
              ;; causing concurrent Request 2 to organically spill onto idle `serve-audit-2`!
              (let* ((w-comps (vector (make-completion 'org-0) (make-completion 'org-1) (make-completion 'org-2)))
                     (t-wave0 (now-s)))
                (let lp ((i 0 :- :fixnum))
                  (when (fx< i 3)
                    (let ((idx i)
                          (comp (vector-ref w-comps i)))
                      (spawn/name (list 'organic-req idx)
                        (lambda ()
                          (parameterize ((current-actor-host ahost))
                            (let ((res (cluster-call router
                                         ['generate-placed
                                          (string-append "req-org-" (number->string idx))
                                          (string-append long-prompt "Request #" (number->string idx) ":")
                                          20 #f #f 0 25000 #f "sid-organic-1" #f
                                          120 1 180 0.6 #t])))
                              (completion-try-post! comp res))))))
                    (lp (fx+ i 1))))
                (let* ((org-results (list (completion-wait! (vector-ref w-comps 0))
                                          (completion-wait! (vector-ref w-comps 1))
                                          (completion-wait! (vector-ref w-comps 2))))
                       (wave-ms (* (- (now-s) t-wave0) 1000.0))
                       (hit-n (length (filter (lambda (r) (alist-get r 'affinity-hit #f)) org-results)))
                       (spill-n (length (filter (lambda (r) (alist-get r 'spilled-from-affinity #f)) org-results)))
                       (nodes (map (lambda (r) (alist-get r 'node-id)) org-results))
                       (any-fast? (let lp ((ns nodes))
                                    (and (pair? ns) (or (equal? (car ns) "serve-fast-3") (lp (cdr ns)))))))
                  (unless (and (fx>= hit-n 1) (fx>= spill-n 1) (not any-fast?))
                    (error "Organic queue-saturation spill failed invariant" org-results))
                  (displayln
                    "ORGANIC_INFLIGHT_PLACEMENT_OK manual_queue_hint=0 wave_reqs=3"
                    " warm_hits=" hit-n
                    " organic_spills=" spill-n
                    " wave_ms=" (round2 wave-ms)
                    " fast_excluded=#t"
                    " nodes=" nodes)))

              ;; Step 3a: Capture golden 0-ULP reference output for the exact crash-test prompt
              ;; while `serve-audit-1` is healthy (different session so `sid-organic-1` remains pinned).
              (let* ((crash-prompt (string-append long-prompt "Checkpoint action:"))
                     (r-gold (cluster-call router
                               ['generate-placed "req-gold" crash-prompt 16 #f #f 0 25000 #f "sid-organic-1" #f
                                120 1 180 0.6 #t]))
                     (gold-text (alist-get r-gold 'text))
                     (pre-stats (cluster-call router ['cluster-stats]))
                     (epoch-before (alist-get pre-stats 'cluster-epoch 0)))
                (unless (and (string? gold-text) (fx> (string-length gold-text) 0))
                  (error "Golden crash-recovery reference failed" r-gold))

                ;; Step 3b: Fire an `Audit0ULP` request pinned to KV-owner `serve-audit-1`
                ;; (`parent-sid = "sid-organic-1"`), then `SIGKILL` `serve-audit-1` MID-FLIGHT!
                ;; Verify automatic failed-branch lost-KV recovery onto `serve-audit-2` with
                ;; BIT-IDENTICAL 0-ULP deterministic output!
                (let* ((t-fail0 (now-s))
                       (fail-comp (make-completion 'sigkill-failover))
                       (_ (spawn/name 'req-during-sigkill
                            (lambda ()
                              (parameterize ((current-actor-host ahost))
                                (let ((res (cluster-call router
                                             ['generate-placed "req-lost-kv" crash-prompt 16 #f
                                              "sid-recovered-1" 60000 25000 #f "sid-organic-1" #f
                                              120 1 180 0.6 #t])))
                                  (completion-try-post! fail-comp res)))))))
                  ;; Wait 40ms so RPC is dispatched onto `serve-audit-1`, then hard-SIGKILL KV owner!
                  (thread-sleep! 0.04)
                  (kill (process-pid p1) SIGKILL)
                  (set! p1-killed? #t)
                  (let* ((r-rec (completion-wait! fail-comp))
                         (rec-ms (* (- (now-s) t-fail0) 1000.0))
                         (rec-node (alist-get r-rec 'node-id))
                         (rec-ok? (alist-get r-rec 'recovered-from-crash #f))
                         (rec-from (alist-get r-rec 'failed-over-from #f))
                         (rec-rebuilt? (alist-get r-rec 'kv-rebuilt-on-failover #f))
                         (rec-text (alist-get r-rec 'text))
                         (rec-epoch (alist-get r-rec 'cluster-epoch 0))
                         (exact-match? (equal? rec-text gold-text)))
                    (unless (and rec-ok?
                                 (equal? rec-from "serve-audit-1")
                                 (equal? rec-node "serve-audit-2")
                                 rec-rebuilt?
                                 exact-match?
                                 (fx> rec-epoch epoch-before))
                      (error "Lost-KV failed-branch SIGKILL recovery violated invariants"
                             r-rec gold-text epoch-before))

                    ;; Step 3c: Fail-closed exhaustion — `SIGKILL` surviving `serve-audit-2` as well,
                    ;; leaving ONLY `serve-fast-3` (`FastCommodity`). An `Audit0ULP` request MUST fail closed!
                    (kill (process-pid p2) SIGKILL)
                    (set! p2-killed? #t)
                    (let* ((r-exhaust (cluster-call router
                                        ['generate-placed "req-exhaust" crash-prompt 8 #f
                                         #f 0 10000 #f #f #f 120 1 180 0.6 #t]))
                           (exh-err (alist-get r-exhaust 'error #f))
                           (post-stats (cluster-call router ['cluster-stats]))
                           (fast-served
                            (let lp ((ws (alist-get post-stats 'workers '())))
                              (cond
                               ((null? ws) -1)
                               ((equal? (alist-get (car ws) 'node-id) "serve-fast-3")
                                (alist-get (car ws) 'served 0))
                               (else (lp (cdr ws)))))))
                      (unless (and (eq? exh-err 'audit-0ulp-fail-closed)
                                   (fx= fast-served 0)
                                   (fx>= (alist-get post-stats 'lost-kv-recoveries 0) 1))
                        (error "Fail-closed Audit0ULP exhaustion invariant violated"
                               r-exhaust post-stats))
                      (displayln
                        "LOST_KV_SIGKILL_RECOVERY_OK killed_kv_owner=" rec-from
                        " recovery_node=" rec-node
                        " kv_rebuilt=#t"
                        " recovered_output_exact=#t"
                        " recovery_ms=" (round2 rec-ms)
                        " epoch_before=" epoch-before
                        " epoch_after=" rec-epoch
                        " lost_kv_recoveries=" (alist-get post-stats 'lost-kv-recoveries 0)
                        " exhaustion_error=" exh-err
                        " fast_cluster_served=" fast-served)))))))
          (begin
            (with-catch (lambda (_) #f) (lambda () (cluster-call router 'stop timeout: 2.0)))
            (with-catch (lambda (_) #f) (lambda () (ensemble-host-close! ehost)))
            (with-catch (lambda (_) #f) (lambda () (CapabilityContext-close ccap)))
            (with-catch (lambda (_) #f) (lambda () (Closer-close cks)))
            (if p1-killed? (reap-sigkilled! p1) (drain-sigterm! p1 "serve-audit-1"))
            (if p2-killed? (reap-sigkilled! p2) (drain-sigterm! p2 "serve-audit-2"))
            (drain-sigterm! p3 "serve-fast-3")
            (displayln "CONCURRENT_PLACEMENT_AND_CRASH_RECOVERY_OK sigterm_survivor_slabs=0")))))))

(def (main . _args)
  (let ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
        (mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct")))
    (bench-concurrent-oneshot-waves!)
    (run-organic-placement-and-crash-recovery! serve-bin mdir)))
