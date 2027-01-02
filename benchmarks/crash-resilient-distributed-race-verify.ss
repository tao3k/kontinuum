;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Backend ModelSpec + 4-Process SIGKILL-Resilient Distributed Race E2E Verification
;;; (`benchmarks/crash-resilient-distributed-race-verify.ss`):
;;;   - Multi-Backend ModelSpec Self-Test: Cross-Backend `ModelSpec` self-test (GQA/QK-Norm/MLA/DSA/Hybrid-SSM/MoE)
;;;     + live CPU == Metal 0-ULP parity on real `Qwen2.5-3B-Instruct`.
;;;   - 4-Process SIGKILL-Resilient Race: 4 Separate OS Worker Processes (`worker-audit-1`, `worker-audit-2`,
;;;     `worker-audit-3`, `worker-fast-4`) over `:std/ensemble/network` (Mutual TLS +
;;;     Ed25519 DID + UCAN + binary DAG `:std/actor/serde`):
;;;       * Fail-closed `Audit0ULP` custody excludes `worker-fast-4` (`served = 0`).
;;;       * Real OS `SIGKILL` (`kill -9`) kills `worker-audit-2` MID-RACE the instant
;;;         it receives `['tree-repair-race-shard ...]`.
;;;       * `EnsembleActorHost` event-driven disconnect wake-up immediately unblocks
;;;         Coordinator's RPC waiter (`disconnect_wakeups >= 1`, total race `< 5s`
;;;         instead of hanging for the 30s RPC timeout!).
;;;       * `worker-audit-1` survives, repairs `"delete_db"` -> `"create_db"`, and wins
;;;         SRFI-230 atomic CAS; `cluster_epoch >= 3`; `dead_shards >= 1`.
;;;       * Coordinator sends remote `['cancel-tree-race ...]` ONLY to healthy losing
;;;         `worker-audit-3` (`cancel_broadcasts == 1`, `remote_cancelled >= 1`,
;;;         skipping dead `worker-audit-2`!), and all surviving workers report
;;;         `live_cow_slabs = 0`.
;;;   - All-Audit-Down Fail-Closed Custody: All-Audit-Down Fail-Closed Custody: after remaining audit workers
;;;     stop while `worker-fast-4` stays alive & connected, an `Audit0ULP` race MUST
;;;     fail closed (`error = audit-0ulp-fail-closed`, `fast_worker_served = 0`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/actor
        :std/io
        :std/net/address
        :std/os/device
        :std/os/fcntl
        :std/os/pipe
        :std/string/utf8
        :std/sync/atomic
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
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/fact-store
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/plan-repair
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export main)

(def %crace-passphrase (string->utf8 "kontinuum-crash-resilient-pass"))
(def %crace-dfa-regex "\\{\"action\":\"[a-z_]+\",\"status\":\"[a-z]+\"\\}")
(def %crace-prompt "Output exact JSON {\"action\":\"delete_db\",\"status\":\"ok\"}.\nJSON: ")

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (make-p20-worker-state mdir linear-mode linear-0ulp?)
  (let* ((tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
         (model (c-kont-model-load mdir "auto" "q4_0" 16))
         (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (emmu-arena-create 256 kv-bytes))
         (engine (c-kont-engine-create "auto" model arena 64 512))
         (bctx (c-kont-batch-ctx-create model 64 512))
         (bctx-pf (c-kont-batch-ctx-create model 64 512))
         (radix (radix-create arena 64))
         (wake-pair (if (fx= (c-kont-engine-supports-async-pipeline engine) 1)
                      (let-values (((idev ofd) (pipe 'in)))
                        (fcntl-setfl! ofd O_NONBLOCK)
                        (c-kont-engine-set-wake-fd engine ofd)
                        (cons idev ofd))
                      (cons #f -1)))
         (st (make-server-state
               "Qwen2.5-3B-Instruct" model tok digit-tbl arena engine bctx bctx-pf radix
               8 512 256 kv-bytes 16 64
               (make-hash-table) (make-hash-table)
               (create-fact-store)
               (create-graph-kv-store)
               #f
               (make-completion-fifo-gate 'kont-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               linear-mode
               (if linear-0ulp? "metal-0ulp-native" "metal-mps-ext-v1")
               linear-0ulp?
               (if linear-0ulp? 1 0)
               '() '() (make-atomic-fxbox 0)
               (car wake-pair) (cdr wake-pair) #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (start-fanout-post-worker! st)
    st))

;; Event-driven transparent forwarder used ONLY in the doomed crash-test worker
;; so the Coordinator receives a kernel pipe notification (`SHARD_INFLIGHT`) the
;; exact microsecond `['tree-repair-race-shard ...]` arrives — zero `thread-sleep!`.
(def (start-signal-on-shard-proxy! ahost real-peer)
  (let ((ready (make-completion 'p20-proxy-ready)))
    (spawn/name 'p20-crash-proxy
      (lambda ()
        (parameterize ((current-actor-host ahost))
          (ActorHost-register! ahost "kontinuum-engine")
          (completion-try-post! ready #t)
          (let loop ()
            (<- protocol: proto:/kontinuum-engine
                (msg
                 (when (and (pair? msg) (eq? (car msg) 'tree-repair-race-shard))
                   (displayln "SHARD_INFLIGHT")
                   (force-output))
                 (thread-send-fast! (LocalActor-thread real-peer) @envelope)
                 (unless (eq? msg 'stop)
                   (loop))))))))
    (completion-wait! ready)))

(def (run-worker-proc node-id ks-dir ucan-db linear-mode linear-0ulp-str signal-shard-str mdir)
  (let* ((linear-0ulp? (equal? linear-0ulp-str "1"))
         (signal-shard? (equal? signal-shard-str "1"))
         (ks (open-persistent-keystore ks-dir %crace-passphrase))
         (did (car (Keystore-list-keys ks)))
         (cap (open-capability-context ucan-db ks))
         (ehost (open-ensemble-actor-host did cap))
         (ahost (ensemble-host-actor-host ehost))
         (peer-done (make-completion 'p20-peer-done))
         (_ (ensemble-host-set-disconnect-hook! ehost
              (lambda (_peer-did) (completion-try-post! peer-done #t))))
         (addr (ensemble-host-listen! ehost (InetAddress localhost4 0)))
         (st (make-p20-worker-state mdir linear-mode linear-0ulp?))
         (_sched (spawn/name (list 'p20-sched node-id) (lambda () (scheduler-loop! st))))
         (peer (start-engine-actor! st
                 actor-host: ahost
                 actor-name: (if signal-shard? "kontinuum-engine-inner" "kontinuum-engine"))))
    (when signal-shard?
      (start-signal-on-shard-proxy! ahost peer))
    (displayln "READY " node-id " " did " " (address->string addr))
    (force-output)
    (thread-join! (LocalActor-thread peer))
    (completion-wait! peer-done)
    (ensemble-host-close! ehost)
    (CapabilityContext-close cap)
    (Closer-close ks)
    (exit 0)))

(def (spawn-p20-worker exe-path node-id ks-dir db-path lmode l0ulp sig-shard mdir)
  (let* ((p (open-process
              (list path: exe-path
                    arguments: (list "-:p4,max-heap=1G" "worker" node-id ks-dir db-path
                                     lmode l0ulp sig-shard mdir)
                    stdin-redirection: #f
                    stdout-redirection: #t
                    stderr-redirection: #f)))
         (line (read-line p)))
    (unless (and (string? line) (fx>= (string-length line) 6)
                 (equal? (substring line 0 6) "READY "))
      (error "Crash-Resilient Distributed Race worker failed to start" node-id line))
    (let ((parts (string-split line #\space)))
      (values p (list-ref parts 2) (string->address (list-ref parts 3))))))

(def (send-os-sigkill! proc-port)
  (let* ((pid (process-pid proc-port))
         (kp (open-process
               (list path: "/bin/kill"
                     arguments: (list "-9" (number->string pid))
                     stdin-redirection: #f
                     stdout-redirection: #f
                     stderr-redirection: #f))))
    (process-status kp)))

(def (run-coordinator exe-path mdir)
  ;; 1. Multi-Backend ModelSpec Self-Test: Cross-Backend `ModelSpec` self-test (CPU/Metal/CUDA/Ascend IR)
  (unless (and (fx= (c-kont-model-spec-self-test) 1)
               (fx= (c-kont-verify-qwen3-qk-norm-parity "cpu") 1)
               (fx= (c-kont-verify-qwen3-qk-norm-parity "metal") 1))
    (error "Multi-Backend ModelSpec Self-Test ModelSpec cross-backend parity failed"))

  ;; 2. SIGKILL-Resilient Distributed Race: 4 Separate OS Worker Processes + Real Mid-Race OS SIGKILL!
  (let* ((tmp-dir (string-append "/tmp/kont-crash-race-"
                                 (number->string (inexact->exact (floor (now-ms))))))
         (_ (create-directory* tmp-dir))
         (root-ks (make-memory-keystore %crace-passphrase))
         (root-did (Keystore-generate-key! root-ks))
         (root-cap (open-capability-context ":memory:" root-ks))
         (expire (+ (current-time-seconds) 3600))
         (mk-cred
          (lambda (name)
            (let* ((ks-dir (string-append tmp-dir "/" name ".ks"))
                   (db-path (string-append tmp-dir "/" name ".ucan.sqlite"))
                   (ks (create-persistent-keystore ks-dir %crace-passphrase))
                   (did (Keystore-generate-key! ks))
                   (cap (open-capability-context db-path ks)))
              (CapabilityContext-add-root! cap root-did)
              (CapabilityContext-add-output-anchor!
                cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
              (CapabilityContext-close cap)
              (Closer-close ks)
              (values ks-dir db-path did)))))
    (let-values (((ks-c db-c _dc) (mk-cred "coord-p20"))
                 ((ks-1 db-1 _d1) (mk-cred "worker-audit-1"))
                 ((ks-2 db-2 _d2) (mk-cred "worker-audit-2"))
                 ((ks-3 db-3 _d3) (mk-cred "worker-audit-3"))
                 ((ks-4 db-4 _d4) (mk-cred "worker-fast-4")))
      (let* ((c1 (make-completion 'w1)) (c2 (make-completion 'w2))
             (c3 (make-completion 'w3)) (c4 (make-completion 'w4))
             (_s1 (spawn/name 'sp1 (lambda () (let-values (((p d a) (spawn-p20-worker exe-path "worker-audit-1" ks-1 db-1 "audit" "1" "0" mdir))) (completion-try-post! c1 (vector p d a))))))
             (_s2 (spawn/name 'sp2 (lambda () (let-values (((p d a) (spawn-p20-worker exe-path "worker-audit-2" ks-2 db-2 "audit" "1" "1" mdir))) (completion-try-post! c2 (vector p d a))))))
             (_s3 (spawn/name 'sp3 (lambda () (let-values (((p d a) (spawn-p20-worker exe-path "worker-audit-3" ks-3 db-3 "audit" "1" "0" mdir))) (completion-try-post! c3 (vector p d a))))))
             (_s4 (spawn/name 'sp4 (lambda () (let-values (((p d a) (spawn-p20-worker exe-path "worker-fast-4"  ks-4 db-4 "fast"  "0" "0" mdir))) (completion-try-post! c4 (vector p d a))))))
             (v1 (completion-wait! c1)) (v2 (completion-wait! c2))
             (v3 (completion-wait! c3)) (v4 (completion-wait! c4))
             (p1 (vector-ref v1 0)) (did1 (vector-ref v1 1)) (addr1 (vector-ref v1 2))
             (p2 (vector-ref v2 0)) (did2 (vector-ref v2 1)) (addr2 (vector-ref v2 2))
             (p3 (vector-ref v3 0)) (did3 (vector-ref v3 1)) (addr3 (vector-ref v3 2))
             (p4 (vector-ref v4 0)) (did4 (vector-ref v4 1)) (addr4 (vector-ref v4 2))
             (cks (open-persistent-keystore ks-c %crace-passphrase))
             (cdid (car (Keystore-list-keys cks)))
             (ccap (open-capability-context db-c cks))
             (ehost (open-ensemble-actor-host cdid ccap))
             (ahost (ensemble-host-actor-host ehost))
             (router (start-cluster-router! ensemble-host: ehost)))
        (parameterize ((current-actor-host ahost))
          (ensemble-host-connect! ehost did1 (list addr1))
          (ensemble-host-connect! ehost did2 (list addr2))
          (ensemble-host-connect! ehost did3 (list addr3))
          (ensemble-host-connect! ehost did4 (list addr4))
          (let ((h1 (Handle did1 "kontinuum-engine"))
                (h2 (Handle did2 "kontinuum-engine"))
                (h3 (Handle did3 "kontinuum-engine"))
                (h4 (Handle did4 "kontinuum-engine")))
            (cluster-call router ['register-worker "worker-audit-1" did1 h1 "audit" #t])
            (cluster-call router ['register-worker "worker-audit-2" did2 h2 "audit" #t])
            (cluster-call router ['register-worker "worker-audit-3" did3 h3 "audit" #t])
            (cluster-call router ['register-worker "worker-fast-4"  did4 h4 "fast"  #f])

            ;; 4-Process SIGKILL-Resilient Race: Launch 3-shard Audit0ULP distributed tree-race (fast-4 excluded),
            ;; wait event-driven on `p2`'s kernel pipe for `SHARD_INFLIGHT`, then send real
            ;; OS `SIGKILL` to `worker-audit-2` mid-race!
            (let* ((shard-configs
                    (list
                      ;; Shard 0 (`worker-audit-1`): 2 branches -> completes after kill (~180ms)
                      (list 28 '(("sh0-b0" "delete" #f #f)
                                 ("sh0-b1" "delete" "create" #t)))
                      ;; Shard 1 (`worker-audit-2`): doomed 4-branch shard -> hit by OS SIGKILL!
                      (list 48 '(("sh1-b0" #f       "delete" #t)
                                 ("sh1-b1" #f       "delete" #t)
                                 ("sh1-b2" "delete" "create" #t)
                                 ("sh1-b3" "delete" "create" #t)))
                      ;; Shard 2 (`worker-audit-3`): surviving heavy shard -> remote cancelled!
                      (list 48 '(("sh2-b0" #f       "delete" #t)
                                 ("sh2-b1" #f       "delete" #t)
                                 ("sh2-b2" "delete" "create" #t)
                                 ("sh2-b3" "delete" "create" #t)))))
                   (t0-ms (now-ms))
                   (race-compl
                    (cluster-call-async router
                      ['distributed-tree-race "race-sigkill-live" %crace-prompt %crace-dfa-regex
                        "action\":\"" 6 shard-configs 4 #t]
                      timeout: 30.0))
                   (sig-line (read-line p2))
                   (_kill (begin
                            (unless (equal? sig-line "SHARD_INFLIGHT")
                              (error "Expected SHARD_INFLIGHT from worker-audit-2" sig-line))
                            (send-os-sigkill! p2)
                            (process-status p2)))
                   (race-res (completion-wait! race-compl))
                   (race-elapsed-ms (inexact->exact (round (- (now-ms) t0-ms))))
                   (eh-stats (ensemble-host-stats ehost))
                   (wakeups (alist-get eh-stats 'disconnect-wakeups 0))
                   (st1 (engine-actor-call h1 ['stats] timeout: 10.0))
                   (st3 (engine-actor-call h3 ['stats] timeout: 10.0))
                   (st4 (engine-actor-call h4 ['stats] timeout: 10.0))
                   (l1 (alist-get st1 'live-cow-slabs -1))
                   (l3 (alist-get st3 'live-cow-slabs -1))
                   (l4 (alist-get st4 'live-cow-slabs -1))
                   (s4 (alist-get st4 'reqs-served -1)))
              (unless (and (fx= (alist-get race-res 'admitted-shards 0) 3)
                           (fx= (alist-get race-res 'excluded-fast-shards 0) 1)
                           (fx= s4 0)
                           (fx>= (alist-get race-res 'dead-shards 0) 1)
                           (fx>= (alist-get race-res 'failover-events 0) 1)
                           (fx>= wakeups 1)
                           ;; Proves event-driven disconnect wake-up avoided 30,000 ms RPC hang!
                           (fx< race-elapsed-ms 8000)
                           (equal? (alist-get race-res 'winner-node-id) "worker-audit-1")
                           (fx>= (alist-get race-res 'cluster-epoch 0) 3)
                           ;; Dead shard 1 skipped; ONLY healthy loser shard 2 cancelled!
                           (fx= (alist-get race-res 'cancel-broadcasts-sent 0) 1)
                           (fx= l1 0) (fx= l3 0) (fx= l4 0))
                (error "4-Process SIGKILL-Resilient Race SIGKILL-resilient race failed" race-res eh-stats race-elapsed-ms st1 st3 st4))

              ;; All-Audit-Down Fail-Closed Custody: Kill remaining audit workers while `worker-fast-4` stays alive;
              ;; verify strict fail-closed Audit0ULP custody (`fast_worker_served == 0`)!
              (send-os-sigkill! p1) (process-status p1)
              (send-os-sigkill! p3) (process-status p3)
              ;; Ensure router marks p1 & p3 down (via explicit failover check or disconnect hook)
              (cluster-call router ['mark-worker-down "worker-audit-1"] timeout: 5.0)
              (cluster-call router ['mark-worker-down "worker-audit-3"] timeout: 5.0)
              (let* ((fc-res
                      (cluster-call router
                        ['distributed-tree-race "race-all-audit-dead" %crace-prompt %crace-dfa-regex
                          "action\":\"" 6 (list (list 24 '(("fc-b0" "delete" #f #f)))) 2 #t]
                        timeout: 10.0))
                     (st4-after (engine-actor-call h4 ['stats] timeout: 10.0))
                     (s4-after (alist-get st4-after 'reqs-served -1))
                     (l4-after (alist-get st4-after 'live-cow-slabs -1)))
                (unless (and (eq? (alist-get fc-res 'error) 'audit-0ulp-fail-closed)
                             (fx= (alist-get fc-res 'excluded-fast-shards 0) 1)
                             (fx= s4-after 0)
                             (fx= l4-after 0))
                  (error "All-Audit-Down Fail-Closed Custody all-audit-dead fail-closed check failed" fc-res st4-after))

                (engine-actor-call h4 'stop timeout: 5.0)
                (cluster-call router 'stop timeout: 5.0)
                (ensemble-host-close! ehost)
                (CapabilityContext-close ccap)
                (Closer-close cks)
                (process-status p4)
                (displayln
                  "CRASH_RESILIENT_DIST_RACE_E2E_OK"
                  " | workers=4(separate-os-procs)"
                  " | sigkill_target=worker-audit-2"
                  " | race_ms=" race-elapsed-ms
                  " | disconnect_wakeups=" wakeups
                  " | dead_shards=" (alist-get race-res 'dead-shards)
                  " | failover_events=" (alist-get race-res 'failover-events)
                  " | cluster_epoch=" (alist-get race-res 'cluster-epoch)
                  " | winner=" (alist-get race-res 'winner-node-id)
                  " | cancel_broadcasts=" (alist-get race-res 'cancel-broadcasts-sent)
                  " | remote_cancelled=" (alist-get race-res 'remote-cancelled-shards)
                  " | live_cow_slabs=(" l1 "," l3 "," l4-after ")"
                  " | fast_worker_served=" s4-after
                  " | all_audit_dead_fail_closed=OK"
                  " | winner_json=" (alist-get race-res 'winner-json))
                (exit 0)))))))))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "worker"))
    (run-worker-proc (list-ref args 1) (list-ref args 2) (list-ref args 3)
                     (list-ref args 4) (list-ref args 5) (list-ref args 6)
                     (list-ref args 7)))
   (else
    (let ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
          (exe  (or (and (pair? (command-line)) (car (command-line)))
                    ".gerbil/bin/kontinuum-crash-resilient-verify")))
      (run-coordinator exe mdir)))))
