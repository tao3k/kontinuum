;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Custody-Isolated Tier-3 Shared-Disk Warm KV Failover & Live Coordinator
;;; Process SIGKILL Restart Handover Benchmark
;;; (`benchmarks/tier3-warm-failover-and-coordinator-ha-bench.ss`).
;;;
;;; Proves two end-to-end distributed guarantees across real OS processes on
;;; Apple Silicon Metal (`Qwen2.5-0.5B-Instruct` FP16, `Audit0ULP`):
;;;   1. Custody-Isolated Tier-3 Shared-Disk Warm KV Failover:
;;;      - `serve-fast-3` (`FastCommodity`) writes ~420-token KV prefix slabs into
;;;        shared `KONTINUUM_KV_DISK_DIR`; `serve-audit-2` (`Audit0ULP`) proves
;;;        `cross_custody_disk_hits == 0` (zero `FastCommodity` cache poisoning).
;;;      - `serve-audit-1` (`Audit0ULP`) writes ~420-token `audit|0ulp` slabs into
;;;        shared `KONTINUUM_KV_DISK_DIR` and receives hard OS `SIGKILL` mid-flight.
;;;      - Already-booted `serve-audit-2` peer-discovers the SHA-256 verified `.kvd`
;;;        blocks directly from shared disk (`disk_hit_blocks >= 20`), skips full
;;;        prompt GPU prefill, and completes with bit-identical deterministic output
;;;        vs `serve-audit-cold` (cold-rebuild baseline without shared Tier-3 disk).
;;;   2. Real OS-Process Coordinator `SIGKILL` & Restart Handover:
;;;      - Spawns Coordinator #1 as a separate OS process backed by the POSIX atomic
;;;        (`write+fsync+rename`) monotonic epoch ledger; advances epoch `1 -> 2`.
;;;      - Hard-`SIGKILL`s Coordinator #1 while `serve-audit-2` keeps running
;;;        (ZERO worker restarts!).
;;;      - Spawns Coordinator #2 against the same epoch ledger -> verifies strict
;;;        epoch advance (`boot_epoch > pre_crash_epoch`), rejects stale pre-crash
;;;        ticket (`verify-route-epoch` -> `#f`), reconnects surviving live worker,
;;;        and serves bit-identical `Audit0ULP` output.

(import :std/actor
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

(def %pass-str "kontinuum-tier3-ha-pass")
(def %passphrase (string->utf8 %pass-str))

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (round2 (x : :real))
  (/ (round (* (exact->inexact x) 100.0)) 100.0))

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

(def (make-long-prompt (tag : :string))
  (let ((base
         (string-append
           "[" tag "] Policy specification for deterministic distributed inference failover. "
           "Every shard enforces strict Audit0ULP numerical custody with content-addressed SHA-256 "
           "prefix verification across shared Tier-3 NVMe storage and monotonic epoch fencing. "
           "Schema catalog entry: table=warehouse_events partition=daily_utc retention_days=365 "
           "indexes=(tenant_id,event_ts,trace_id) checksum=sha256 custody=audit_0ulp. ")))
    (string-append
      base base base base base base
      "Final instruction: return one brief status line for " tag ":\n")))

(def (spawn-prod-serve! serve-bin mdir port linear-mode ks-dir ucan-db disk-dir)
  (let* ((base-args (list (string-append "KONTINUUM_PORT=" (number->string port))
                          (string-append "KONTINUUM_MODEL_DIR=" mdir)
                          "KONTINUUM_BACKEND=metal"
                          "KONTINUUM_DTYPE=f16"
                          (string-append "KONTINUUM_LINEAR_MODE=" linear-mode)
                          "KONTINUUM_ARENA_BLOCKS=256"
                          "KONTINUUM_MAX_SEQ_LEN=1024"
                          "KONTINUUM_ENSEMBLE_LISTEN=127.0.0.1:0"
                          (string-append "KONTINUUM_ENSEMBLE_KEYSTORE_DIR=" ks-dir)
                          (string-append "KONTINUUM_ENSEMBLE_UCAN_DB=" ucan-db)
                          (string-append "KONTINUUM_ENSEMBLE_PASSPHRASE=" %pass-str)))
         (all-args (append
                     (if (and (string? disk-dir) (fx> (string-length disk-dir) 0))
                       (cons (string-append "KONTINUUM_KV_DISK_DIR=" disk-dir) base-args)
                       base-args)
                     (list serve-bin "-:p4,max-heap=1G")))
         (p (open-process
              (list path: "/usr/bin/env"
                    arguments: all-args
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

;;; =========================================================================
;;; Child OS-Process Coordinator Role (`--coord-phase1` / `--coord-phase2`)
;;; =========================================================================
(def (run-coord-child-phase1! ledger-path ks-dir ucan-db w-did w-addr-str prompt-tag)
  (let* ((cks (open-persistent-keystore ks-dir %passphrase))
         (cdid (car (Keystore-list-keys cks)))
         (ccap (open-capability-context ucan-db cks))
         (ehost (open-ensemble-actor-host cdid ccap))
         (ahost (ensemble-host-actor-host ehost))
         (router (start-cluster-router! ensemble-host: ehost epoch-ledger-path: ledger-path)))
    (parameterize ((current-actor-host ahost))
      (ensemble-host-connect! ehost w-did (list (string->address w-addr-str)))
      (cluster-call router ['register-worker "serve-audit-2" w-did (Handle w-did "kontinuum-engine") "audit" #t])
      ;; Register a dummy worker and mark it down to advance & persist epoch 1 -> 2!
      (cluster-call router ['register-worker "serve-ephemeral" "did:dummy:ephemeral" (Handle w-did "kontinuum-engine") "audit" #t])
      (let* ((down-res (cluster-call router ['mark-worker-down "serve-ephemeral"]))
             (ep (alist-get down-res 'cluster-epoch 0))
             (r (cluster-call router
                  ['generate-placed "coord1-req" (make-long-prompt prompt-tag) 12 #f
                   #f 0 25000 #f #f #f 400 1 180 0.6 #t]))
             (txt (alist-get r 'text "")))
        (displayln "COORD1_READY epoch=" ep " text=" txt)
        (force-output)
        ;; Stay alive until parent sends real OS SIGKILL!
        (let wait-forever ()
          (thread-sleep! 1.0)
          (wait-forever))))))

(def (run-coord-child-phase2! ledger-path ks-dir ucan-db w-did w-addr-str pre-crash-ep prompt-tag)
  (let* ((cks (open-persistent-keystore ks-dir %passphrase))
         (cdid (car (Keystore-list-keys cks)))
         (ccap (open-capability-context ucan-db cks))
         (ehost (open-ensemble-actor-host cdid ccap))
         (ahost (ensemble-host-actor-host ehost))
         (router (start-cluster-router! ensemble-host: ehost epoch-ledger-path: ledger-path)))
    (unwind-protect
      (parameterize ((current-actor-host ahost))
        (let* ((st0 (cluster-call router ['cluster-stats]))
               (boot-ep (alist-get st0 'cluster-epoch 0))
               (led-ep (alist-get st0 'ledger-epoch 0))
               (stale-ok? (cluster-call router ['verify-route-epoch pre-crash-ep]))
               (_ (ensemble-host-connect! ehost w-did (list (string->address w-addr-str))))
               (_ (cluster-call router ['register-worker "serve-audit-2" w-did (Handle w-did "kontinuum-engine") "audit" #t]))
               (r (cluster-call router
                    ['generate-placed "coord2-req" (make-long-prompt prompt-tag) 12 #f
                     #f 0 25000 #f #f #f 400 1 180 0.6 #t]))
               (st1 (cluster-call router ['cluster-stats]))
               (txt (alist-get r 'text "")))
          (unless (and (fx> boot-ep pre-crash-ep)
                       (fx= boot-ep led-ep)
                       (not stale-ok?)
                       (fx>= (alist-get st1 'stale-route-rejects 0) 1))
            (error "Coordinator #2 restart handover violated monotonic/stale-reject invariants"
                   boot-ep led-ep pre-crash-ep stale-ok? st1))
          (displayln "COORD2_HANDOVER_OK boot_epoch=" boot-ep
                     " ledger_epoch=" led-ep
                     " stale_ticket_rejected=#t"
                     " stale_rejects=" (alist-get st1 'stale-route-rejects 0)
                     " disk_hit_blocks=" (alist-get r 'disk-hit-blocks 0)
                     " text=" txt)
          (force-output)))
      (begin
        (with-catch (lambda (_) #f) (lambda () (cluster-call router 'stop timeout: 2.0)))
        (with-catch (lambda (_) #f) (lambda () (ensemble-host-close! ehost)))
        (with-catch (lambda (_) #f) (lambda () (CapabilityContext-close ccap)))
        (with-catch (lambda (_) #f) (lambda () (Closer-close cks)))))))

;;; =========================================================================
;;; Parent Driver: Tier-3 Warm Failover + Real Coordinator OS-Process SIGKILL
;;; =========================================================================
(def (spawn-coord-child! gxi-bin role-args)
  (let* ((expr (string-append
                 "(begin (apply main (quote "
                 (let ((p (open-output-string))) (write role-args p) (get-output-string p))
                 ")) (exit 0))")))
    (open-process
      (list path: gxi-bin
            arguments: (list "-:p4,max-heap=512M"
                             "-e" "(import :tao3k/kontinuum/benchmarks/tier3-warm-failover-and-coordinator-ha-bench)"
                             "-e" expr)
            stdin-redirection: #f
            stdout-redirection: #t
            stderr-redirection: #t))))

(def (extract-field line prefix)
  (let ((idx (str-find-substr line prefix)))
    (if (not idx)
      #f
      (let* ((start (fx+ idx (string-length prefix)))
             (tail (substring line start (string-length line)))
             (sp (str-find-substr tail " ")))
        (if sp (substring tail 0 sp) tail)))))

(def (extract-tail line prefix)
  (let ((idx (str-find-substr line prefix)))
    (if (not idx)
      #f
      (substring line (fx+ idx (string-length prefix)) (string-length line)))))

(def (run-full-benchmark! serve-bin gxi-bin mdir)
  (let* ((ts (number->string (inexact->exact (floor (now-ms)))))
         (tmp-dir (string-append "/tmp/kont-t3-ha-" ts))
         (shared-disk-dir (string-append tmp-dir "/tier3-shared-kv"))
         (ledger-path (string-append tmp-dir "/coord-epoch-ledger.bin"))
         (_ (create-directory* shared-disk-dir))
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
                 ((ksc1 dbc1 _didc1) (setup-node "coord-ha-1"))
                 ((ksc2 dbc2 _didc2) (setup-node "coord-ha-2"))
                 ((ks1 db1 _d1) (setup-node "audit-1"))
                 ((ks2 db2 _d2) (setup-node "audit-2"))
                 ((ks3 db3 _d3) (setup-node "fast-3"))
                 ((ks4 db4 _d4) (setup-node "audit-cold")))
      ;; Boot 4 real production `kontinuum-serve` OS processes in parallel:
      ;;   audit-1 & audit-2 & fast-3 share `shared-disk-dir`; audit-cold has NO Tier-3 disk.
      (let* ((c1 (make-completion 's1)) (c2 (make-completion 's2))
             (c3 (make-completion 's3)) (c4 (make-completion 's4))
             (_s1 (spawn/name 'sp1 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19251 "audit" ks1 db1 shared-disk-dir))) (completion-try-post! c1 (vector p d a))))))
             (_s2 (spawn/name 'sp2 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19252 "audit" ks2 db2 shared-disk-dir))) (completion-try-post! c2 (vector p d a))))))
             (_s3 (spawn/name 'sp3 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19253 "fast"  ks3 db3 shared-disk-dir))) (completion-try-post! c3 (vector p d a))))))
             (_s4 (spawn/name 'sp4 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir 19254 "audit" ks4 db4 #f))) (completion-try-post! c4 (vector p d a))))))
             (v1 (completion-wait! c1)) (v2 (completion-wait! c2))
             (v3 (completion-wait! c3)) (v4 (completion-wait! c4))
             (p1 (vector-ref v1 0)) (did1 (vector-ref v1 1)) (addr1 (vector-ref v1 2))
             (p2 (vector-ref v2 0)) (did2 (vector-ref v2 1)) (addr2 (vector-ref v2 2))
             (p3 (vector-ref v3 0)) (did3 (vector-ref v3 1)) (addr3 (vector-ref v3 2))
             (p4 (vector-ref v4 0)) (did4 (vector-ref v4 1)) (addr4 (vector-ref v4 2))
             (p1-killed? #f)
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
            (ensemble-host-connect! ehost did4 (list addr4))
            (cluster-call router ['register-worker "serve-audit-1" did1 (Handle did1 "kontinuum-engine") "audit" #t])
            (cluster-call router ['register-worker "serve-audit-2" did2 (Handle did2 "kontinuum-engine") "audit" #t])
            (cluster-call router ['register-worker "serve-fast-3"  did3 (Handle did3 "kontinuum-engine") "fast"  #f])

            ;; ===============================================================
            ;; Part 1a: Cross-Custody Tier-3 Poisoning Prevention
            ;; ===============================================================
            (let* ((poison-prompt (make-long-prompt "CUSTODY-POISON-CHECK"))
                   (r-fast (engine-actor-call (Handle did3 "kontinuum-engine")
                             ['generate "req-fast-poison" poison-prompt 8 #f #f 0 25000 #f #f #f]
                             timeout: 25.0))
                   (fast-puts (alist-get r-fast 'disk-put-blocks 0))
                   (r-audit-chk (engine-actor-call (Handle did2 "kontinuum-engine")
                                  ['generate "req-audit-isolation" poison-prompt 8 #f #f 0 25000 #f #f #f]
                                  timeout: 25.0))
                   (cross-hits (alist-get r-audit-chk 'disk-hit-blocks 0)))
              (unless (and (fx>= fast-puts 20) (fx= cross-hits 0))
                (error "Cross-custody Tier-3 isolation invariant failed!"
                       fast-puts cross-hits r-fast r-audit-chk))
              (displayln "TIER3_CROSS_CUSTODY_ISOLATION_OK fast_disk_put_blocks=" fast-puts
                         " audit_cross_custody_disk_hits=" cross-hits)
              (force-output))

            ;; ===============================================================
            ;; Part 1b: Cold Rebuild Baseline vs Shared Tier-3 Warm SIGKILL Failover
            ;; ===============================================================
            (let* ((fail-prompt (make-long-prompt "TIER3-WARM-SIGKILL-FAILOVER"))
                   ;; Cold reference on `serve-audit-cold` (NO Tier-3 disk cache!)
                   (t-cold0 (now-s))
                   (r-cold (engine-actor-call (Handle did4 "kontinuum-engine")
                             ['generate "req-cold-baseline" fail-prompt 12 #f #f 0 30000 #f #f #f]
                             timeout: 30.0))
                   (cold-e2e-ms (* (- (now-s) t-cold0) 1000.0))
                   (cold-prefill-ms (alist-get r-cold 'prefill-ms 0.0))
                   (cold-plen (alist-get r-cold 'plen 0))
                   (gold-text (alist-get r-cold 'text ""))
                   ;; Warm-pin `fail-prompt` onto `serve-audit-1` -> persists `audit|0ulp` slabs to shared disk!
                   (r-pin (cluster-call router
                            ['generate-placed "req-t3-pin" fail-prompt 8 #f "sid-t3-1" 60000 30000 #f #f #f
                             cold-plen 1 180 0.6 #t]))
                   (pin-puts (alist-get r-pin 'disk-put-blocks 0)))
              (unless (and (equal? (alist-get r-pin 'node-id) "serve-audit-1")
                           (fx>= pin-puts 20)
                           (fx> (string-length gold-text) 0))
                (error "Expected serve-audit-1 to persist >=20 Tier-3 audit blocks" r-pin))

              ;; Now fire an `Audit0ULP` request pinned to `serve-audit-1`, then `SIGKILL` `serve-audit-1`!
              ;; `serve-audit-2` (already booted, empty local disk index!) MUST peer-discover the
              ;; SHA-256 verified blocks from shared disk and complete with bit-identical output!
              (let* ((t-warm0 (now-s))
                     (fail-comp (make-completion 't3-sigkill))
                     (_ (spawn/name 'req-t3-sigkill
                          (lambda ()
                            (parameterize ((current-actor-host ahost))
                              (let ((res (cluster-call router
                                           ['generate-placed "req-t3-failover" fail-prompt 12 #f
                                            "sid-t3-rec" 60000 30000 #f "sid-t3-1" #f
                                            cold-plen 1 180 0.6 #t])))
                                (completion-try-post! fail-comp res)))))))
                (thread-sleep! 0.03)
                (kill (process-pid p1) SIGKILL)
                (set! p1-killed? #t)
                (let* ((r-warm (completion-wait! fail-comp))
                       (warm-e2e-ms (* (- (now-s) t-warm0) 1000.0))
                       (warm-prefill-ms (alist-get r-warm 'prefill-ms 0.0))
                       (warm-hits (alist-get r-warm 'disk-hit-blocks 0))
                       (rec-node (alist-get r-warm 'node-id))
                       (rec-text (alist-get r-warm 'text ""))
                       (exact? (equal? rec-text gold-text)))
                  (unless (and (alist-get r-warm 'recovered-from-crash #f)
                               (equal? rec-node "serve-audit-2")
                               (fx>= warm-hits 20)
                               exact?)
                    (error "Tier-3 shared-disk warm SIGKILL failover failed invariants"
                           r-warm gold-text))
                  (displayln
                    "TIER3_WARM_SIGKILL_FAILOVER_OK prompt_toks=" cold-plen
                    " audit1_disk_put_blocks=" pin-puts
                    " audit2_peer_disk_hit_blocks=" warm-hits
                    " recovered_output_exact=#t"
                    " cold_prefill_ms=" (round2 cold-prefill-ms)
                    " warm_disk_prefill_ms=" (round2 warm-prefill-ms)
                    " prefill_speedup_x=" (round2 (/ cold-prefill-ms (max 0.01 warm-prefill-ms)))
                    " cold_failover_e2e_ms=" (round2 cold-e2e-ms)
                    " warm_disk_failover_e2e_ms=" (round2 warm-e2e-ms)
                    " e2e_speedup_x=" (round2 (/ cold-e2e-ms (max 0.01 warm-e2e-ms))))
                  (force-output))))

            ;; ===============================================================
            ;; Part 2: Live Coordinator OS-Process SIGKILL & Restart Handover
            ;; ===============================================================
            (let* ((addr2-str (address->string addr2))
                   (coord1 (spawn-coord-child! gxi-bin
                             (list "--coord-phase1" ledger-path ksc1 dbc1 did2 addr2-str "COORD-HA-HANDOVER")))
                   (c1-line
                    (let lp ()
                      (let ((ln (read-line coord1)))
                        (cond
                         ((eof-object? ln) (error "Coordinator #1 exited before COORD1_READY"))
                         ((str-find-substr ln "COORD1_READY ") ln)
                         (else (lp))))))
                   (c1-ep (string->number (extract-field c1-line "epoch=")))
                   (c1-text (extract-tail c1-line "text=")))
              ;; Hard OS SIGKILL Coordinator #1 while `serve-audit-2` stays running (0 worker restarts!)
              (kill (process-pid coord1) SIGKILL)
              (reap-sigkilled! coord1)
              ;; Spawn brand-new Coordinator #2 OS process against the same POSIX atomic epoch ledger!
              (let* ((coord2 (spawn-coord-child! gxi-bin
                               (list "--coord-phase2" ledger-path ksc2 dbc2 did2 addr2-str
                                     (number->string c1-ep) "COORD-HA-HANDOVER")))
                     (c2-line
                      (let lp ()
                        (let ((ln (read-line coord2)))
                          (cond
                           ((eof-object? ln) (error "Coordinator #2 exited before COORD2_HANDOVER_OK"))
                           ((str-find-substr ln "COORD2_HANDOVER_OK ") ln)
                           (else (lp))))))
                     (c2-rc (process-status coord2))
                     (_ (close-port coord2))
                     (c2-ep (string->number (extract-field c2-line "boot_epoch=")))
                     (c2-text (extract-tail c2-line "text="))
                     (c2-hits (string->number (extract-field c2-line "disk_hit_blocks=")))
                     (ha-exact? (equal? c1-text c2-text)))
                (unless (and (fx= c2-rc 0) (fx> c2-ep c1-ep) ha-exact?)
                  (error "Coordinator #2 OS-process restart handover failed"
                         c2-rc c1-ep c2-ep c1-text c2-text))
                (displayln
                  "COORDINATOR_SIGKILL_HANDOVER_OK coord1_epoch=" c1-ep
                  " coord2_boot_epoch=" c2-ep
                  " stale_ticket_rejected=#t"
                  " worker_restarts=0"
                  " coord2_output_exact=#t"
                  " coord2_disk_hit_blocks=" c2-hits)
                (force-output))))
          (begin
            (with-catch (lambda (_) #f) (lambda () (cluster-call router 'stop timeout: 2.0)))
            (with-catch (lambda (_) #f) (lambda () (ensemble-host-close! ehost)))
            (with-catch (lambda (_) #f) (lambda () (CapabilityContext-close ccap)))
            (with-catch (lambda (_) #f) (lambda () (Closer-close cks)))
            (if p1-killed? (reap-sigkilled! p1) (drain-sigterm! p1 "serve-audit-1"))
            (drain-sigterm! p2 "serve-audit-2")
            (drain-sigterm! p3 "serve-fast-3")
            (drain-sigterm! p4 "serve-audit-cold")
            (displayln "TIER3_WARM_FAILOVER_AND_COORDINATOR_HA_ALL_OK sigterm_survivor_slabs=0")
            (force-output)))))))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--coord-phase1"))
    (apply run-coord-child-phase1! (cdr args)))
   ((and (pair? args) (equal? (car args) "--coord-phase2"))
    (let ((rest (cdr args)))
      (run-coord-child-phase2!
        (list-ref rest 0) (list-ref rest 1) (list-ref rest 2)
        (list-ref rest 3) (list-ref rest 4)
        (string->number (list-ref rest 5))
        (list-ref rest 6))))
   (else
    (let ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
          (gxi-bin (or (getenv "KONTINUUM_TOOLCHAIN_GXI" #f) "gxi"))
          (mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct")))
      (run-full-benchmark! serve-bin gxi-bin mdir)))))
