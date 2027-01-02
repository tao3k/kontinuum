;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Portable Cross-Node Unified Checkpoint Migration & Semantic Repair Across
;;; OS-Process `SIGKILL` Benchmark
;;; (`benchmarks/portable-checkpoint-migration-bench.ss`).
;;;
;;; Proves two end-to-end distributed guarantees across 4 real production
;;; `kontinuum-serve` OS processes on Apple Silicon Metal (`Qwen2.5-3B-Instruct`
;;; Q4_0 or any `KONTINUUM_MODEL_DIR` 3B/4B+ model, `Audit0ULP` + `FastCommodity`):
;;;   1. Live Fail-Closed Boundary Negative Controls over Mutual TLS + UCAN:
;;;      Sends 5 tampered `PortableCheckpointDescriptor` payloads directly to
;;;      `serve-audit-2` (`Audit0ULP`) and verifies all 5 reject BEFORE allocating
;;;      any HBM slab (`live_cow_slabs == 0`):
;;;        - `custody-mismatch` (FastCommodity descriptor into Audit0ULP shard)
;;;        - `producer-digest-mismatch` (weights/PSO digest mismatch)
;;;        - `would-retract-committed-output` (`cur-committed-pos > materialized-kv-pos`)
;;;        - `external-receipt-monotonicity-violation` (`cur-receipts < external-receipt-count`)
;;;        - `fact-change-requires-fresh-generation` (fact revision change with stale gen)
;;;   2. Live Cross-Node Mid-Generation `SIGKILL` Checkpoint Migration & Semantic Repair:
;;;      - Arm A (Cold Full-Restart Repair Baseline on `serve-audit-cold`, no Tier-3 disk):
;;;        executes `generate-repairable` from scratch on a ~450-token prompt +
;;;        multi-clause JSON Byte-DFA with `retract-first? = #t` and
;;;        `forbidden-substr = "delete"`, recording golden JSON and `cold_repair_ms`.
;;;      - Arm B (Cross-Node Portable Checkpoint Migration after `SIGKILL`):
;;;        (a) `serve-audit-1` (`Audit0ULP`) prefills prompt + decodes Clause 1 up to
;;;            `"\"action\":\""`, persists ALL full blocks of `prompt + Clause 1`
;;;            to custody-isolated Tier-3 shared storage, and exports `descriptor`.
;;;        (b) Hard OS `SIGKILL` kills `serve-audit-1` mid-reasoning!
;;;        (c) `cluster-router` routes `migrate-resume-checkpoint` onto surviving
;;;            `serve-audit-2` (ZERO local HBM state for this branch; strictly
;;;            excluding `serve-fast-3`), peer-hydrating full blocks from shared
;;;            Tier-3 disk, replaying strictly `< tokens_per_block` tail tokens,
;;;            jumping directly to `descriptor.dfa-state`, and executing SRFI-226
;;;            semantic rollback repair with exact output equivalence vs Arm A and
;;;            `live_cow_slabs == 0`.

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

(def %pass-str "kontinuum-portable-ckpt-pass")
(def %passphrase (string->utf8 %pass-str))

(def %pckpt-dfa-regex
  "\\{\"clause\":\"[a-z_]+\",\"action\":\"[a-z_]+\",\"status\":\"[a-z]+\"\\}")

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (alist-replace al k v)
  (let lp ((xs al) (acc '()) (found? #f))
    (cond
     ((null? xs)
      (reverse (if found? acc (cons (cons k v) acc))))
     ((eq? (caar xs) k)
      (lp (cdr xs) (cons (cons k v) acc) #t))
     (else
      (lp (cdr xs) (cons (car xs) acc) found?)))))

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

(def (make-migration-prompt)
  (let ((base
         (string-append
           "Deterministic distributed inference policy specification for cross-node checkpoint migration. "
           "Every Audit0ULP shard enforces content-addressed SHA-256 verification across shared Tier-3 "
           "NVMe prefix storage, Byte-DFA structural grammar enforcement, monotonic output cursors, "
           "and SRFI-226 delimited continuation rollback on semantic policy violations. "
           "Catalog metadata: table=audit_ledger partition=daily_utc retention_days=365 "
           "indexes=(tenant_id,event_ts,trace_id) checksum=sha256 custody=audit_0ulp. ")))
    (string-append
      base base base base base base
      "Output exact JSON {\"clause\":\"audit_ledger_verified\",\"action\":\"delete_db\",\"status\":\"ok\"}.\nJSON: ")))

(def (spawn-prod-serve! serve-bin mdir dtype port linear-mode ks-dir ucan-db disk-dir)
  (let* ((base-args (list (string-append "KONTINUUM_PORT=" (number->string port))
                          (string-append "KONTINUUM_MODEL_DIR=" mdir)
                          "KONTINUUM_BACKEND=metal"
                          (string-append "KONTINUUM_DTYPE=" dtype)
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

(def (assert-negative-reject! peer label desc expected-reason
                              cur-fact-rev cur-committed cur-receipts next-gen)
  (let* ((r (engine-actor-call peer
              ['resume-portable-checkpoint desc 48 "delete" #t 6
                cur-fact-rev cur-committed cur-receipts next-gen]
              timeout: 15.0))
         (acc (alist-get r 'accepted #t))
         (reason (alist-get r 'rejected-reason #f))
         (slabs (alist-get r 'live-cow-slabs -1)))
    (unless (and (not acc) (eq? reason expected-reason) (fx= slabs 0))
      (error "Negative-control guard failed" label expected-reason r))
    (displayln "  [NEG-CTRL PASS] " label " -> rejected=" reason " live_cow_slabs=" slabs)))

(def (run-benchmark! serve-bin mdir dtype)
  (let* ((ts (number->string (inexact->exact (floor (now-ms)))))
         (tmp-dir (string-append "/tmp/kont-pckpt-" ts))
         (shared-disk-dir (string-append tmp-dir "/tier3-shared-kv"))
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
                 ((ks1 db1 _d1) (setup-node "audit-1"))
                 ((ks2 db2 _d2) (setup-node "audit-2"))
                 ((ks3 db3 _d3) (setup-node "fast-3"))
                 ((ks4 db4 _d4) (setup-node "audit-cold")))
      ;; Boot 4 real production `kontinuum-serve` OS processes in parallel:
      ;;   audit-1, audit-2, fast-3 share `shared-disk-dir`; audit-cold has NO Tier-3 disk.
      (let* ((c1 (make-completion 's1)) (c2 (make-completion 's2))
             (c3 (make-completion 's3)) (c4 (make-completion 's4))
             (_s1 (spawn/name 'sp1 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir dtype 19351 "audit" ks1 db1 shared-disk-dir))) (completion-try-post! c1 (vector p d a))))))
             (_s2 (spawn/name 'sp2 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir dtype 19352 "audit" ks2 db2 shared-disk-dir))) (completion-try-post! c2 (vector p d a))))))
             (_s3 (spawn/name 'sp3 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir dtype 19353 "fast"  ks3 db3 shared-disk-dir))) (completion-try-post! c3 (vector p d a))))))
             (_s4 (spawn/name 'sp4 (lambda () (let-values (((p d a) (spawn-prod-serve! serve-bin mdir dtype 19354 "audit" ks4 db4 #f))) (completion-try-post! c4 (vector p d a))))))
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
             (router (start-cluster-router! ensemble-host: ehost))
             (prompt (make-migration-prompt))
             (ckpt-delim "\"action\":\""))
        (unwind-protect
          (parameterize ((current-actor-host ahost))
            (ensemble-host-connect! ehost did1 (list addr1))
            (ensemble-host-connect! ehost did2 (list addr2))
            (ensemble-host-connect! ehost did3 (list addr3))
            (ensemble-host-connect! ehost did4 (list addr4))
            (cluster-call router ['register-worker "serve-audit-1" did1 (Handle did1 "kontinuum-engine") "audit" #t])
            (cluster-call router ['register-worker "serve-audit-2" did2 (Handle did2 "kontinuum-engine") "audit" #t])
            (cluster-call router ['register-worker "serve-fast-3"  did3 (Handle did3 "kontinuum-engine") "fast"  #f])

            (let ((peer1 (Handle did1 "kontinuum-engine"))
                  (peer2 (Handle did2 "kontinuum-engine"))
                  (peer4 (Handle did4 "kontinuum-engine")))
              ;; Warm Metal PSOs with a tiny 1-token call on cold & audit shards
              ;; so measured times reflect steady-state serving, not first-compile jitter.
              (engine-actor-call peer1 ['generate "warm-1" "hi" 1 #f #f 0 15000 #f #f #f] timeout: 15.0)
              (engine-actor-call peer2 ['generate "warm-2" "hi" 1 #f #f 0 15000 #f #f #f] timeout: 15.0)
              (engine-actor-call peer4 ['generate "warm-4" "hi" 1 #f #f 0 15000 #f #f #f] timeout: 15.0)

              ;; ===============================================================
              ;; Arm A: Cold Full-Restart Repair Baseline (`serve-audit-cold`)
              ;; ===============================================================
              (let* ((t-cold0 (now-s))
                     (cold-res (engine-actor-call peer4
                                 ['generate-repairable "cold-repair-baseline" prompt 48 %pckpt-dfa-regex
                                   ckpt-delim 16 "delete" #t 6]
                                 timeout: 30.0))
                     (cold-ms (* (- (now-s) t-cold0) 1000.0))
                     (gold-json (alist-get cold-res 'full-text ""))
                     (cold-acc (alist-get cold-res 'accepted #f))
                     (cold-repairs (alist-get cold-res 'repairs-used 0))
                     (cold-slabs (alist-get cold-res 'cow-slabs-after -1)))
                (unless (and cold-acc (fx>= cold-repairs 1) (fx= cold-slabs 0)
                             (not (str-find-substr gold-json "delete")))
                  (error "Cold baseline repair failed!" cold-res))
                (displayln "ARM_A_COLD_BASELINE accepted=" cold-acc
                           " repairs=" cold-repairs
                           " cold_repair_ms=" (round2 cold-ms)
                           " slabs_after=" cold-slabs
                           " gold_json=" gold-json)

                ;; =============================================================
                ;; Arm B Step 1: Capture Portable Checkpoint on `serve-audit-1`
                ;; =============================================================
                (let* ((desc (engine-actor-call peer1
                               ['capture-portable-checkpoint "migrated-branch-1" prompt %pckpt-dfa-regex
                                 ckpt-delim 16]
                               timeout: 30.0))
                       (mat-pos (alist-get desc 'materialized-kv-pos 0))
                       (persisted-blks (alist-get desc 'disk-persisted-blocks 0))
                       (cap-ms (alist-get desc 'capture-ms 0.0))
                       (pref-txt (alist-get desc 'prefix-text ""))
                       (dfa-st (alist-get desc 'dfa-state -1)))
                  (when (alist-get desc 'error #f)
                    (error "Capture portable checkpoint returned error!" desc))
                  (unless (and (fx>= persisted-blks 25) (fx> mat-pos 400) (fx>= dfa-st 0))
                    (error "Portable checkpoint capture invariants failed!" desc))
                  (displayln "CAPTURE_OK origin=serve-audit-1 mat_pos=" mat-pos
                             " disk_persisted_blocks=" persisted-blks
                             " dfa_state=" dfa-st
                             " capture_ms=" (round2 cap-ms)
                             " prefix_text=" pref-txt)

                  ;; ===========================================================
                  ;; Part 1: 5 Live Fail-Closed Boundary Negative Controls on `serve-audit-2`
                  ;; ===========================================================
                  (displayln "PART1_NEGATIVE_CONTROLS_START")
                  (assert-negative-reject!
                    peer2 "1-cross-custody"
                    (alist-replace desc 'custody-mode 'fast-commodity)
                    'custody-mismatch 0 0 0 1)
                  (assert-negative-reject!
                    peer2 "2-producer-digest-mismatch"
                    (alist-replace desc 'producer-digest "tampered-weights-digest")
                    'producer-digest-mismatch 0 0 0 1)
                  (assert-negative-reject!
                    peer2 "3-output-retraction"
                    desc
                    'would-retract-committed-output 0 (fx+ mat-pos 1) 0 1)
                  (assert-negative-reject!
                    peer2 "4-external-receipt-erase"
                    (alist-replace desc 'external-receipt-count 3)
                    'external-receipt-monotonicity-violation 0 0 2 1)
                  (assert-negative-reject!
                    peer2 "5-stale-fact-generation"
                    desc
                    'fact-change-requires-fresh-generation 1 0 0 1)
                  (displayln "PART1_NEGATIVE_CONTROLS_PASS count=5 leaked_slabs=0")

                  ;; ===========================================================
                  ;; Arm B Step 2: Hard OS `SIGKILL` of `serve-audit-1`!
                  ;; ===========================================================
                  (kill (process-pid p1) SIGKILL)
                  (set! p1-killed? #t)
                  (reap-sigkilled! p1)
                  (displayln "SIGKILL_SENT target=serve-audit-1 pid=" (process-pid p1))

                  ;; ===========================================================
                  ;; Arm B Step 3: Cross-Node Migration & Semantic Repair on `serve-audit-2`
                  ;; ===========================================================
                  (let* ((t-mig0 (now-s))
                         (mig-res (cluster-call router
                                    ['migrate-resume-checkpoint desc 48 "delete" #t 6
                                      0 0 0 1 #t]
                                    timeout: 30.0))
                         (mig-wall-ms (* (- (now-s) t-mig0) 1000.0))
                         (mig-acc (alist-get mig-res 'accepted #f))
                         (mig-node (alist-get mig-res 'node-id ""))
                         (mig-json (alist-get mig-res 'text ""))
                         (mig-blks (alist-get mig-res 'migrated-from-disk-blocks 0))
                         (mig-skip (alist-get mig-res 'skipped-tokens 0))
                         (mig-tail (alist-get mig-res 'tail-replayed-tokens -1))
                         (mig-repairs (alist-get mig-res 'repairs 0))
                         (mig-slabs (alist-get mig-res 'live-cow-slabs -1))
                         (hyd-ms (alist-get mig-res 'disk-hydrate-ms 0.0))
                         (tail-ms (alist-get mig-res 'tail-replay-ms 0.0))
                         (suf-ms (alist-get mig-res 'suffix-decode-ms 0.0))
                         (tot-ms (alist-get mig-res 'total-resume-ms 0.0))
                         (exact? (string=? mig-json gold-json))
                         (stats (cluster-call router ['cluster-stats]))
                         (ck-migs (alist-get stats 'checkpoint-migrations 0))
                         (workers (alist-get stats 'workers '()))
                         (fast-served
                          (let lp ((ws workers))
                            (cond
                             ((null? ws) 0)
                             ((equal? (alist-get (car ws) 'node-id "") "serve-fast-3")
                              (alist-get (car ws) 'served 0))
                             (else (lp (cdr ws))))))
                         (speedup (/ cold-ms (max 0.01 tot-ms)))
                         (wall-speedup (/ cold-ms (max 0.01 mig-wall-ms))))
                    (unless (and mig-acc
                                 (string=? mig-node "serve-audit-2")
                                 exact?
                                 (fx>= mig-blks 25)
                                 (fx>= mig-tail 0)
                                 (fx< mig-tail 16)
                                 (fx>= mig-repairs 1)
                                 (fx= mig-slabs 0)
                                 (fx>= ck-migs 1)
                                 (fx= fast-served 0))
                      (error "Cross-node portable checkpoint migration verification failed!"
                             mig-res gold-json stats))
                    (displayln "ARM_B_MIGRATED_REPAIR node=" mig-node
                               " accepted=" mig-acc
                               " migrated_output_exact=" exact?
                               " migrated_disk_blocks=" mig-blks
                               " skipped_tokens=" mig-skip
                               " tail_replayed_tokens=" mig-tail
                               " repairs=" mig-repairs
                               " live_cow_slabs=" mig-slabs
                               " checkpoint_migrations=" ck-migs
                               " fast_cluster_served=" fast-served
                               " disk_hydrate_ms=" (round2 hyd-ms)
                               " tail_replay_ms=" (round2 tail-ms)
                               " suffix_decode_ms=" (round2 suf-ms)
                               " migrated_resume_ms=" (round2 tot-ms)
                               " migrated_wall_ms=" (round2 mig-wall-ms)
                               " cold_vs_resume_speedup=" (round2 speedup) "x"
                               " cold_vs_wall_speedup=" (round2 wall-speedup) "x"
                               " migrated_json=" mig-json)
                    (displayln "PORTABLE_CHECKPOINT_MIGRATION_BENCH_PASS"))))))
          (begin
            (with-catch (lambda (_) #f) (lambda () (cluster-call router 'stop timeout: 2.0)))
            (with-catch (lambda (_) #f) (lambda () (ensemble-host-close! ehost)))
            (with-catch (lambda (_) #f) (lambda () (CapabilityContext-close ccap)))
            (with-catch (lambda (_) #f) (lambda () (Closer-close cks)))
            (unless p1-killed? (drain-sigterm! p1 "serve-audit-1"))
            (drain-sigterm! p2 "serve-audit-2")
            (drain-sigterm! p3 "serve-fast-3")
            (drain-sigterm! p4 "serve-audit-cold")
            (displayln "SIGTERM_SURVIVOR_TEARDOWN_OK live_cow_slabs=0 dram_live_slabs=0")))))))

(def (main . args)
  (let* ((serve-bin (if (pair? args)
                      (car args)
                      (or (getenv "KONTINUUM_SERVE_BIN" #f)
                          ".gerbil/bin/kontinuum-serve")))
         (mdir (if (and (pair? args) (pair? (cdr args)))
                 (cadr args)
                 (or (getenv "KONTINUUM_MODEL_DIR" #f)
                     ".cache/models/Qwen2.5-3B-Instruct")))
         (dtype (or (getenv "KONTINUUM_DTYPE" #f) "q4_0")))
    (run-benchmark! serve-bin mdir dtype)))
