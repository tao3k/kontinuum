;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Process Distributed Gerbil Ensemble Cluster E2E Verification
;;; (`benchmarks/distributed-cluster-e2e-verify.ss`, `KontinuumDistributedActorCluster`):
;;;   Spawns TWO completely separate OS worker processes (`worker-a`: `audit` 0-ULP;
;;;   `worker-b`: `fast` commodity) + a Coordinator process connected exclusively
;;;   over native `:std/ensemble/network` (Ed25519 DID + UCAN capability chains +
;;;   Mutual TLS + full-duplex binary DAG `:std/actor/serde` `Envelope` streams).
;;;   Zero HTTP, zero JSON, zero shared memory, zero `thread-sleep!`.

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
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export main)

(def %cluster-passphrase (string->utf8 "kontinuum-dist-cluster-e2e-pass"))

(def (make-worker-server-state mdir linear-mode linear-0ulp?)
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
               (if linear-0ulp? "metal-0ulp-native" "metal-mps-bareptr")
               linear-0ulp?
               (if linear-0ulp? 1 0)
               '() '() (make-atomic-fxbox 0)
               (car wake-pair) (cdr wake-pair) #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (start-fanout-post-worker! st)
    st))

(def (run-worker-process node-id ks-dir ucan-db linear-mode linear-0ulp-str mdir)
  (let* ((linear-0ulp? (equal? linear-0ulp-str "1"))
         (ks (open-persistent-keystore ks-dir %cluster-passphrase))
         (did (car (Keystore-list-keys ks)))
         (cap (open-capability-context ucan-db ks))
         (ehost (open-ensemble-actor-host did cap))
         (ahost (ensemble-host-actor-host ehost))
         (peer-done (make-completion 'peer-done))
         (_ (ensemble-host-set-disconnect-hook! ehost
              (lambda (_peer-did) (completion-try-post! peer-done #t))))
         (addr (ensemble-host-listen! ehost (InetAddress localhost4 0)))
         (st (make-worker-server-state mdir linear-mode linear-0ulp?))
         (_sched (spawn/name (list 'kont-sched node-id) (lambda () (scheduler-loop! st))))
         (peer (start-engine-actor! st actor-host: ahost actor-name: "kontinuum-engine")))
    (displayln "READY " node-id " " did " " (address->string addr))
    (force-output)
    (thread-join! (LocalActor-thread peer))
    (completion-wait! peer-done)
    (ensemble-host-close! ehost)
    (CapabilityContext-close cap)
    (Closer-close ks)
    (exit 0)))

(def (provision-node-credentials! root-cap root-did base-dir name expire)
  (let* ((ks-dir (string-append base-dir "/" name ".ks"))
         (db-path (string-append base-dir "/" name ".ucan.sqlite"))
         (ks (create-persistent-keystore ks-dir %cluster-passphrase))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context db-path ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (CapabilityContext-close cap)
    (Closer-close ks)
    (values ks-dir db-path did)))

(def (spawn-worker-proc exe-path node-id ks-dir db-path linear-mode linear-0ulp-str mdir)
  (let* ((p (open-process
              (list path: exe-path
                    arguments: (list "-:p4,max-heap=1G"
                                     "worker" node-id ks-dir db-path
                                     linear-mode linear-0ulp-str mdir)
                    stdin-redirection: #f
                    stdout-redirection: #t
                    stderr-redirection: #f)))
         (line (read-line p)))
    (unless (and (string? line)
                 (fx>= (string-length line) 6)
                 (equal? (substring line 0 6) "READY "))
      (error "worker failed to report READY" node-id line))
    (let ((parts (string-split line #\space)))
      (values p (list-ref parts 2) (string->address (list-ref parts 3))))))

(def (run-coordinator-e2e exe-path)
  (let* ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
         (tmp-dir (string-append "/tmp/kont-cluster-e2e-"
                                 (number->string (inexact->exact (round (* (##current-time-point) 1000.0))))))
         (_ (create-directory tmp-dir))
         (root-ks (make-memory-keystore %cluster-passphrase))
         (root-did (Keystore-generate-key! root-ks))
         (root-cap (open-capability-context ":memory:" root-ks))
         (expire (+ (current-time-seconds) 3600)))
    (unwind-protect
      (let-values (((ks-c db-c did-c) (provision-node-credentials! root-cap root-did tmp-dir "coord" expire))
                   ((ks-a db-a did-a) (provision-node-credentials! root-cap root-did tmp-dir "worker-a" expire))
                   ((ks-b db-b did-b) (provision-node-credentials! root-cap root-did tmp-dir "worker-b" expire)))
        (let* ((c-a (make-completion 'spawn-a))
               (c-b (make-completion 'spawn-b))
               (_sa (spawn/name 'spawn-wa
                      (lambda ()
                        (with-catch
                         (lambda (e) (completion-try-error! c-a e))
                         (lambda ()
                           (let-values (((p d a) (spawn-worker-proc exe-path "worker-a" ks-a db-a "audit" "1" mdir)))
                             (completion-try-post! c-a (vector p d a))))))))
               (_sb (spawn/name 'spawn-wb
                      (lambda ()
                        (with-catch
                         (lambda (e) (completion-try-error! c-b e))
                         (lambda ()
                           (let-values (((p d a) (spawn-worker-proc exe-path "worker-b" ks-b db-b "fast" "0" mdir)))
                             (completion-try-post! c-b (vector p d a))))))))
               (va (completion-wait! c-a))
               (vb (completion-wait! c-b))
               (proc-a (vector-ref va 0)) (r-did-a (vector-ref va 1)) (addr-a (vector-ref va 2))
               (proc-b (vector-ref vb 0)) (r-did-b (vector-ref vb 1)) (addr-b (vector-ref vb 2))
               (coord-ks (open-persistent-keystore ks-c %cluster-passphrase))
               (coord-cap (open-capability-context db-c coord-ks))
               (ehost (open-ensemble-actor-host did-c coord-cap))
               (ahost (ensemble-host-actor-host ehost)))
          (unless (and (equal? did-a r-did-a) (equal? did-b r-did-b))
            (error "worker DID mismatch" did-a r-did-a did-b r-did-b))
          (unwind-protect
            (parameterize ((current-actor-host ahost))
              (ensemble-host-connect! ehost did-a (list addr-a))
              (ensemble-host-connect! ehost did-b (list addr-b))
              (let* ((h-a (Handle did-a "kontinuum-engine"))
                     (h-b (Handle did-b "kontinuum-engine"))
                     (ha (engine-actor-call h-a ['health]))
                     (hb (engine-actor-call h-b ['health]))
                     (t-rtt0 (##current-time-point))
                     (_warm (let lp ((i 0))
                              (when (fx< i 5)
                                (engine-actor-call h-a ['health])
                                (engine-actor-call h-b ['health])
                                (lp (fx+ i 1)))))
                     (rpc-rtt-us (* (/ (- (##current-time-point) t-rtt0) 10.0) 1e6))
                     (router (start-cluster-router! ensemble-host: ehost)))
                (unless (and (equal? (cdr (assq 'linear-mode ha)) "audit")
                             (eq? (cdr (assq 'batch-invariant-0ulp ha)) #t)
                             (equal? (cdr (assq 'linear-mode hb)) "fast")
                             (eq? (cdr (assq 'batch-invariant-0ulp hb)) #f))
                  (error "unexpected remote worker health" ha hb))
                (cluster-call router ['register-worker "worker-a" did-a h-a "audit" #t])
                (cluster-call router ['register-worker "worker-b" did-b h-b "fast" #f])
                (let* ((pin-a (cluster-call router ['generate "pin-a" "The capital of France is" 1 #f "sess-audit" 60000 30000 #f #f #f #t]))
                       (pin-b (cluster-call router ['generate "pin-b" "The capital of France is" 1 #f "sess-fast"  60000 30000 #f #f #f #f]))
                       (_ (unless (and (equal? (cdr (assq 'node-id pin-a)) "worker-a")
                                       (equal? (cdr (assq 'node-id pin-b)) "worker-b"))
                            (error "expected balanced shard pinning" pin-a pin-b)))
                       (fanout-res
                        (cluster-fanout-branches!
                          router '((tenant . "kontinuum-cluster") (phase . "16"))
                          (list
                            ['generate "br-a1" "The capital of France is" 8 #f #f #f 30000 #f "sess-audit" #f #t]
                            ['generate "br-b1" "The capital of France is" 8 #f #f #f 30000 #f "sess-fast"  #f #f]
                            ['generate "br-a2" "The capital of France is" 8 #f #f #f 30000 #f "sess-audit" #f #t]
                            ['generate "br-b2" "The capital of France is" 8 #f #f #f 30000 #f "sess-fast"  #f #f])
                          actor-host: ahost))
                       (ra1 (list-ref fanout-res 0))
                       (rb1 (list-ref fanout-res 1))
                       (ra2 (list-ref fanout-res 2))
                       (rb2 (list-ref fanout-res 3))
                       (txt-a (cdr (assq 'text ra1)))
                       (txt-b (cdr (assq 'text rb1)))
                       (t-rel0 (##current-time-point))
                       (rel-res (cluster-call router ['release-sessions '("sess-audit" "sess-fast")]))
                       (reclaim-us (* (- (##current-time-point) t-rel0) 1e6))
                       (stale-ok? (cluster-call router ['verify-route-epoch 1]))
                       (st-a (engine-actor-call h-a ['stats]))
                       (st-b (engine-actor-call h-b ['stats])))
                  (unless (and (equal? (cdr (assq 'node-id ra1)) "worker-a")
                               (eq? (cdr (assq 'affinity-hit ra1)) #t)
                               (equal? (cdr (assq 'node-id rb1)) "worker-b")
                               (eq? (cdr (assq 'affinity-hit rb1)) #t)
                               (equal? (cdr (assq 'node-id ra2)) "worker-a")
                               (eq? (cdr (assq 'affinity-hit ra2)) #t)
                               (equal? (cdr (assq 'node-id rb2)) "worker-b")
                               (eq? (cdr (assq 'affinity-hit rb2)) #t)
                               (fx> (string-length txt-a) 0)
                               (equal? txt-a txt-b)
                               (equal? txt-a (cdr (assq 'text ra2)))
                               (equal? txt-a (cdr (assq 'text rb2)))
                               (fx>= (cdr (assq 'ttl-hits st-a)) 2)
                               (fx>= (cdr (assq 'ttl-hits st-b)) 2)
                               (fx= (cdr (assq 'reclaimed rel-res)) 2)
                               (eq? stale-ok? #f)
                               (fx= (cdr (assq 'live-cow-slabs st-a)) 0)
                               (fx= (cdr (assq 'live-cow-slabs st-b)) 0))
                    (error "cluster affinity/parity/reclaim assertion failed"
                           fanout-res rel-res stale-ok? st-a st-b))
                  (engine-actor-call h-a 'stop)
                  (ensemble-host-disconnect-peer! ehost did-a)
                  (process-status proc-a)
                  (cluster-call router ['mark-worker-down "worker-a"])
                  (let* ((audit-rej (cluster-call router ['generate "audit-after-down" "The capital of France is" 4 #f #f #f 30000 #f #f #f #t]))
                         (fast-fo   (cluster-call router ['generate "fast-failover"    "The capital of France is" 8 #f #f #f 30000 #f #f #f #f]))
                         (cstats    (cluster-call router ['cluster-stats]))
                         (estats    (ensemble-host-stats ehost))
                         (st-b2     (engine-actor-call h-b ['stats])))
                    (unless (and (eq? (cdr (assq 'error audit-rej)) 'audit-0ulp-fail-closed)
                                 (equal? (cdr (assq 'node-id fast-fo)) "worker-b")
                                 (equal? (cdr (assq 'text fast-fo)) txt-a)
                                 (fx>= (cdr (assq 'audit-rejects cstats)) 1)
                                 (fx>= (cdr (assq 'failover-events cstats)) 1)
                                 (fx>= (cdr (assq 'stale-route-rejects cstats)) 1)
                                 (fx= (cdr (assq 'live-cow-slabs st-b2)) 0)
                                 (fx> (cdr (assq 'frames-sent estats)) 0)
                                 (fx> (cdr (assq 'frames-recv estats)) 0))
                      (error "fail-closed audit / failover assertion failed"
                             audit-rej fast-fo cstats estats st-b2))
                    (displayln "DISTRIBUTED_CLUSTER_E2E_OK"
                               " | workers=2(separate-os-procs)"
                               " | transport=std-ensemble-tls-ucan-binary"
                               " | rpc_rtt_us=" (inexact->exact (round rpc-rtt-us))
                               " | affinity_hits=" (cdr (assq 'affinity-hits cstats))
                               " | remote_ttl_hits=(" (cdr (assq 'ttl-hits st-a)) "," (cdr (assq 'ttl-hits st-b)) ")"
                               " | parity=EXACT"
                               " | reclaim_us=" (inexact->exact (round reclaim-us))
                               " | audit_fail_closed=OK"
                               " | failover=OK"
                               " | stale_epoch_rejected=OK"
                               " | live_cow_slabs=(0,0)"
                               " | frames=(" (cdr (assq 'frames-sent estats)) "/" (cdr (assq 'frames-recv estats)) ")"
                               " | out=" txt-a)
                    (engine-actor-call h-b 'stop)
                    (ensemble-host-disconnect-peer! ehost did-b)
                    (process-status proc-b)
                    (cluster-call router 'stop)))))
            (begin
              (ensemble-host-close! ehost)
              (CapabilityContext-close coord-cap)
              (Closer-close coord-ks)))))
      (begin
        (with-catch void (lambda () (CapabilityContext-close root-cap)))
        (with-catch void (lambda () (Closer-close root-ks)))
        (with-catch void (lambda () (shell-command (string-append "rm -rf " tmp-dir))))))
    (exit 0)))

(def (main . args)
  (if (and (pair? args) (equal? (car args) "worker"))
    (apply run-worker-process (cdr args))
    (run-coordinator-e2e (car (command-line)))))
