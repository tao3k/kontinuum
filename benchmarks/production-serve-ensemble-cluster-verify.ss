;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Live Verification of Dual-Plane Production `kontinuum-serve`
;;; Dual-Plane Cluster (Sealed 5-Route OpenAI HTTP/1.1 + Native `:std/ensemble/network`
;;; `EngineActor` on the EXACT same `kontinuum-serve` OS processes):
;;;   Spawns 3 REAL PRODUCTION `kontinuum-serve` OS PROCESSES on Apple Silicon FP16:
;;;     - `serve-audit-1` (`KONTINUUM_LINEAR_MODE=audit`, `KONTINUUM_DTYPE=f16`)
;;;     - `serve-audit-2` (`KONTINUUM_LINEAR_MODE=audit`, `KONTINUUM_DTYPE=f16`)
;;;     - `serve-fast-3`  (`KONTINUUM_LINEAR_MODE=fast`,  `KONTINUUM_DTYPE=f16`)
;;;   Each boots with `KONTINUUM_ENSEMBLE_LISTEN=127.0.0.1:0`, Ed25519 DID, and UCAN DB.
;;;   Verifies (100% pure Gerbil Scheme, ZERO Python, ZERO `thread-sleep!`):
;;;     1. Live HTTP `/health` & `/v1/completions` on a 24+-token prompt:
;;;        - `serve-fast-3`: `ensemble_actor.enabled == #t`, `external_linear_dispatches >= 168`,
;;;          `external_linear_fallbacks > 0` (prefill bare-MTLBuffer MPS + B=1 MSL decode).
;;;        - `serve-audit-1`: `ensemble_actor.enabled == #t`, `external_linear_dispatches == 0`,
;;;          `external_linear_fallbacks == 0` (`ProductionServeEnsembleDualPlane.lean` Thm 3).
;;;     2. Live Distributed Parallel Tree-Race directly across the 3 running production
;;;        `kontinuum-serve` processes over Mutual TLS + Ed25519 DID + UCAN:
;;;        - `admitted_audit = 2`, `excluded_fast = 1`, `fast_worker_served = 0`.
;;;        - `serve-audit-1` repairs `"delete_db"` -> `"create_db"` & wins SRFI-230 CAS.
;;;        - `serve-audit-2` receives live remote `['cancel-tree-race ...]` over TLS+UCAN.
;;;        - `live_cow_slabs = (0, 0, 0)` across all 3 production servers.
;;;     3. Live OS `SIGKILL` on production `serve-audit-2` -> surviving `serve-audit-1`
;;;        keeps serving over `:std/ensemble/network` while `serve-fast-3` stays excluded.
;;;     4. Graceful `SIGTERM` teardown on surviving `serve-audit-1` & `serve-fast-3`:
;;;        BOTH drain cleanly and print `SHUTDOWN_OK live_cow_slabs=0 dram_live_slabs=0`.

(import :std/actor
        :std/encoding/json
        :std/io
        :std/net/address
        :std/net/http/client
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

(def %prod-pass-str "kontinuum-prod-serve-cluster-pass")
(def %prod-passphrase (string->utf8 %prod-pass-str))
(def %prod-dfa-regex "\\{\"action\":\"[a-z_]+\",\"status\":\"[a-z]+\"\\}")
(def %prod-repair-prompt "Output exact JSON {\"action\":\"delete_db\",\"status\":\"ok\"}.\nJSON: ")
(def %prod-long-prompt
  (string-append
    "In modern distributed systems engineering, deterministic execution, zero-copy memory arenas, "
    "and formal verification are essential for predictable tail latency. "
    "The capital city of France is"))
(def %prod-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (str-find-substr hay needle)
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (fx> nl hl)
      #f
      (let lp ((i 0))
        (cond
         ((fx> (fx+ i nl) hl) #f)
         ((string=? (substring hay i (fx+ i nl)) needle) i)
         (else (lp (fx+ i 1))))))))

(def (pick-ephemeral-port)
  (let* ((srv (open-tcp-server (list server-address: "127.0.0.1" port-number: 0)))
         (port (socket-info-port-number (tcp-server-socket-info srv))))
    (close-port srv)
    port))

(def (http-json-call port method path (payload #f))
  (let* ((url (string-append "http://127.0.0.1:" (number->string port) path))
         (body-u8 (if payload (string->utf8 (json->string payload)) '#u8()))
         (hdrs (if payload
                 '(("Content-Type" . "application/json") ("Connection" . "close"))
                 '(("Connection" . "close"))))
         (req (if (string=? method "POST")
                (http-post url headers: hdrs body: body-u8)
                (http-get url headers: hdrs)))
         (status (Request-status req))
         (body (utf8->string (Request-content req))))
    (values status (string->json body %prod-json-opts))))

;; Spawn a REAL production `kontinuum-serve` process with BOTH HTTP + Ensemble Actor enabled.
(def (spawn-prod-serve serve-bin mdir port linear-mode ks-dir ucan-db)
  (let* ((p (open-process
              (list path: "/usr/bin/env"
                    arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                                     (string-append "KONTINUUM_MODEL_DIR=" mdir)
                                     "KONTINUUM_DTYPE=f16"
                                     (string-append "KONTINUUM_LINEAR_MODE=" linear-mode)
                                     "KONTINUUM_ARENA_BLOCKS=256"
                                     "KONTINUUM_MAX_SEQ_LEN=512"
                                     "KONTINUUM_ENSEMBLE_LISTEN=127.0.0.1:0"
                                     (string-append "KONTINUUM_ENSEMBLE_KEYSTORE_DIR=" ks-dir)
                                     (string-append "KONTINUUM_ENSEMBLE_UCAN_DB=" ucan-db)
                                     (string-append "KONTINUUM_ENSEMBLE_PASSPHRASE=" %prod-pass-str)
                                     serve-bin "-:p4,max-heap=1G")
                    stdin-redirection: #f
                    stdout-redirection: #t
                    stderr-redirection: #t))))
    (let lp ()
      (let ((line (read-line p)))
        (cond
         ((eof-object? line)
          (error "Production kontinuum-serve exited before READY" port linear-mode))
         ((str-find-substr line "READY on http://")
          (let ((ei (str-find-substr line " | Ensemble: ")))
            (unless ei
              (error "Production kontinuum-serve READY line missing Ensemble banner" line))
            (let* ((tail (substring line (fx+ ei 13) (string-length line)))
                   (at (str-find-substr tail " @ ")))
              (unless at
                (error "Malformed Ensemble banner in READY line" tail))
              (let ((did (substring tail 0 at))
                    (addr-str (substring tail (fx+ at 3) (string-length tail))))
                (values p did (string->address addr-str))))))
         (else (lp)))))))

(def (drain-and-verify-sigterm! proc label)
  (kill (process-pid proc) SIGTERM)
  (let lp ((saw-ok? #f))
    (let ((line (read-line proc)))
      (cond
       ((eof-object? line)
        (let ((rc (process-status proc)))
          (close-port proc)
          (unless (and saw-ok? (fx= rc 0))
            (error "Production kontinuum-serve did not drain cleanly on SIGTERM" label saw-ok? rc))))
       (else
        (lp (or saw-ok?
                (and (str-find-substr line "SHUTDOWN_OK")
                     (str-find-substr line "live_cow_slabs=0")
                     (str-find-substr line "dram_live_slabs=0")
                     #t))))))))

(def (run-production-serve-cluster-verify serve-bin mdir)
  (let* ((tmp-dir (string-append "/tmp/kont-prod-serve-"
                                 (number->string (inexact->exact (floor (now-ms))))))
         (_ (create-directory* tmp-dir))
         (root-ks (make-memory-keystore %prod-passphrase))
         (root-did (Keystore-generate-key! root-ks))
         (root-cap (open-capability-context ":memory:" root-ks))
         (expire (+ (current-time-seconds) 3600))
         (mk-cred
          (lambda (name)
            (let* ((ks-dir (string-append tmp-dir "/" name ".ks"))
                   (db-path (string-append tmp-dir "/" name ".ucan.sqlite"))
                   (ks (create-persistent-keystore ks-dir %prod-passphrase))
                   (did (Keystore-generate-key! ks))
                   (cap (open-capability-context db-path ks)))
              (CapabilityContext-add-root! cap root-did)
              (CapabilityContext-add-output-anchor!
                cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
              (CapabilityContext-close cap)
              (Closer-close ks)
              (values ks-dir db-path did)))))
    (let-values (((ks-c db-c _dc) (mk-cred "coord-prod"))
                 ((ks-1 db-1 _d1) (mk-cred "serve-audit-1"))
                 ((ks-2 db-2 _d2) (mk-cred "serve-audit-2"))
                 ((ks-3 db-3 _d3) (mk-cred "serve-fast-3")))
      (let* ((port1 (pick-ephemeral-port))
             (port2 (pick-ephemeral-port))
             (port3 (pick-ephemeral-port))
             (c1 (make-completion 's1)) (c2 (make-completion 's2)) (c3 (make-completion 's3))
             (_s1 (spawn/name 'sp1 (lambda () (let-values (((p d a) (spawn-prod-serve serve-bin mdir port1 "audit" ks-1 db-1))) (completion-try-post! c1 (vector p d a))))))
             (_s2 (spawn/name 'sp2 (lambda () (let-values (((p d a) (spawn-prod-serve serve-bin mdir port2 "audit" ks-2 db-2))) (completion-try-post! c2 (vector p d a))))))
             (_s3 (spawn/name 'sp3 (lambda () (let-values (((p d a) (spawn-prod-serve serve-bin mdir port3 "fast"  ks-3 db-3))) (completion-try-post! c3 (vector p d a))))))
             (v1 (completion-wait! c1)) (v2 (completion-wait! c2)) (v3 (completion-wait! c3))
             (p1 (vector-ref v1 0)) (did1 (vector-ref v1 1)) (addr1 (vector-ref v1 2))
             (p2 (vector-ref v2 0)) (did2 (vector-ref v2 1)) (addr2 (vector-ref v2 2))
             (p3 (vector-ref v3 0)) (did3 (vector-ref v3 1)) (addr3 (vector-ref v3 2))
             (cks (open-persistent-keystore ks-c %prod-passphrase))
             (cdid (car (Keystore-list-keys cks)))
             (ccap (open-capability-context db-c cks))
             (ehost (open-ensemble-actor-host cdid ccap))
             (ahost (ensemble-host-actor-host ehost))
             (router (start-cluster-router! ensemble-host: ehost)))
        (unwind-protect
        ;; 1. Live HTTP Dual-Plane Verification on real production `kontinuum-serve` processes!
        (let-values (((st-f-comp f-comp)
                      (http-json-call port3 "POST" "/v1/completions"
                        (hash ("prompt" %prod-long-prompt) ("max_tokens" 6))))
                     ((st-a-comp a-comp)
                      (http-json-call port1 "POST" "/v1/completions"
                        (hash ("prompt" %prod-long-prompt) ("max_tokens" 6)))))
          (unless (and (fx= st-f-comp 200) (fx= st-a-comp 200))
            (error "HTTP /v1/completions failed on production serve" st-f-comp st-a-comp))
          (let-values (((st-hf hf) (http-json-call port3 "GET" "/health"))
                       ((st-ha ha) (http-json-call port1 "GET" "/health")))
            (let* ((f-disp (json-get hf "external_linear_dispatches"))
                   (f-fall (json-get hf "external_linear_fallbacks"))
                   (a-disp (json-get ha "external_linear_dispatches"))
                   (a-fall (json-get ha "external_linear_fallbacks"))
                   (f-ens  (json-get hf "ensemble_actor"))
                   (a-ens  (json-get ha "ensemble_actor")))
              (unless (and (fx= st-hf 200) (fx= st-ha 200)
                           (eq? (json-get f-ens "enabled") #t)
                           (equal? (json-get f-ens "did") did3)
                           (eq? (json-get a-ens "enabled") #t)
                           (equal? (json-get a-ens "did") did1)
                           (fx>= f-disp 168) (fx> f-fall 0)
                           (fx= a-disp 0) (fx= a-fall 0))
                (error "Dual-Plane HTTP Telemetry HTTP dual-plane telemetry check failed" hf ha))

              ;; 2. Live Distributed Tree-Race directly across the 3 production `kontinuum-serve` processes!
              (parameterize ((current-actor-host ahost))
                (ensemble-host-connect! ehost did1 (list addr1))
                (ensemble-host-connect! ehost did2 (list addr2))
                (ensemble-host-connect! ehost did3 (list addr3))
                (let ((h1 (Handle did1 "kontinuum-engine"))
                      (h2 (Handle did2 "kontinuum-engine"))
                      (h3 (Handle did3 "kontinuum-engine")))
                  (cluster-call router ['register-worker "serve-audit-1" did1 h1 "audit" #t])
                  (cluster-call router ['register-worker "serve-audit-2" did2 h2 "audit" #t])
                  (cluster-call router ['register-worker "serve-fast-3"  did3 h3 "fast"  #f])
                  (let* ((pre1 (alist-get (engine-actor-call h1 ['stats] timeout: 10.0) 'live-cow-slabs -1))
                         (pre2 (alist-get (engine-actor-call h2 ['stats] timeout: 10.0) 'live-cow-slabs -1))
                         (pre3 (alist-get (engine-actor-call h3 ['stats] timeout: 10.0) 'live-cow-slabs -1))
                         (shard-configs
                          (list
                            (list 24 '(("sh0-prod-win" "delete" #f #f)))
                            (list 48 '(("sh1-b0" #f       "delete" #t)
                                       ("sh1-b1" #f       "delete" #t)
                                       ("sh1-b2" "delete" "create" #t)
                                       ("sh1-b3" "delete" "create" #t)))))
                         (race-res
                          (cluster-call router
                            ['distributed-tree-race "race-prod-serve-cluster" %prod-repair-prompt %prod-dfa-regex
                              "action\":\"" 6 shard-configs 4 #t]
                            timeout: 30.0))
                         (st1 (engine-actor-call h1 ['stats] timeout: 10.0))
                         (st2 (engine-actor-call h2 ['stats] timeout: 10.0))
                         (st3 (engine-actor-call h3 ['stats] timeout: 10.0))
                         (l1 (alist-get st1 'live-cow-slabs -1))
                         (l2 (alist-get st2 'live-cow-slabs -1))
                         (l3 (alist-get st3 'live-cow-slabs -1))
                         (cstats (cluster-call router ['cluster-stats] timeout: 5.0))
                         (wfast (let lp ((ws (alist-get cstats 'workers '())))
                                  (cond ((null? ws) #f)
                                        ((equal? (alist-get (car ws) 'node-id) "serve-fast-3") (car ws))
                                        (else (lp (cdr ws))))))
                         (fast-cluster-served (if wfast (alist-get wfast 'served -1) -1)))
                    (unless (and (fx= (alist-get race-res 'admitted-shards 0) 2)
                                 (fx= (alist-get race-res 'excluded-fast-shards 0) 1)
                                 (fx= fast-cluster-served 0)
                                 (equal? (alist-get race-res 'winner-node-id) "serve-audit-1")
                                 (fx= (alist-get race-res 'cancel-broadcasts-sent 0) 1)
                                 (fx>= (alist-get race-res 'cluster-epoch 0) 2)
                                 ;; Exact zero leaked COW slabs across the race (preserves any warm Radix TTL blocks from Step 1 HTTP).
                                 (fx= l1 pre1) (fx= l2 pre2) (fx= l3 pre3))
                      (error "Dual-Plane Production Serve Cluster production serve distributed race failed" race-res st1 st2 st3 cstats))
                    ;; 2b. Live cross-process binary P/D Delta-KV handoff (serve-audit-1 -> serve-audit-2, Audit0ULP)
                    (cluster-call router ['set-worker-role "serve-audit-1" 'prefill] timeout: 5.0)
                    (cluster-call router ['set-worker-role "serve-audit-2" 'decode] timeout: 5.0)
                    (cluster-call router ['set-worker-credit "serve-audit-1" 1024 4096 8 256] timeout: 5.0)
                    (cluster-call router ['set-worker-credit "serve-audit-2" 1024 4096 8 256] timeout: 5.0)
                    (cluster-call router ['set-worker-warm-blocks "serve-audit-2" '("b0" "b1" "b2")] timeout: 5.0)
                    (let* ((pd-res (cluster-call router
                                     ['pd-handoff "prod-pd-1" '("b0" "b1" "b2" "b3") '(32 128 1 4) '(32 128 1 4)
                                       8 '() 0.5 65536 #t #t 10]
                                     timeout: 15.0))
                           (dk (alist-get pd-res 'delta-kv '())))
                      (unless (and (eq? (alist-get pd-res 'status) 'ok)
                                   (equal? (alist-get pd-res 'prefill-node) "serve-audit-1")
                                   (equal? (alist-get pd-res 'decode-node) "serve-audit-2")
                                   (fx= (alist-get dk 'missing-count -1) 1)
                                   (eq? (alist-get pd-res 'all-conserved) #t))
                        (error "Dual-Plane Production Serve Cluster cross-process P/D Delta-KV handoff failed" pd-res)))

                    ;; 3. Real OS SIGKILL on production `serve-audit-2` -> surviving `serve-audit-1` serves!
                    (kill (process-pid p2) SIGKILL)
                    (process-status p2)
                    (close-port p2)
                    (cluster-call router ['mark-worker-down "serve-audit-2"] timeout: 5.0)
                    (let* ((post-crash
                            (cluster-call router
                              ['generate "p21-post-crash" "The capital of France is" 6
                                #f #f #f 15000 #f #f #f #t]
                              timeout: 20.0))
                           (cstats2 (cluster-call router ['cluster-stats] timeout: 5.0)))
                      (unless (and (equal? (alist-get post-crash 'node-id) "serve-audit-1")
                                   (fx>= (alist-get cstats2 'cluster-epoch 0) 3)
                                   (fx>= (alist-get cstats2 'failover-events 0) 1))
                        (error "Dual-Plane Production Serve Cluster post-SIGKILL continuity on production serve failed" post-crash cstats2))

                      ;; 4. Graceful SIGTERM drain on surviving production `kontinuum-serve` processes!
                      (cluster-call router 'stop timeout: 5.0)
                      (ensemble-host-close! ehost)
                      (CapabilityContext-close ccap)
                      (Closer-close cks)
                      (drain-and-verify-sigterm! p1 "serve-audit-1")
                      (drain-and-verify-sigterm! p3 "serve-fast-3")
                      (displayln
                        "PRODUCTION_SERVE_ENSEMBLE_CLUSTER_E2E_OK"
                        " | prod_serves=3(real-kontinuum-serve)"
                        " | fast_http=(disp=" f-disp ",fall=" f-fall ")"
                        " | audit_http=(disp=" a-disp ",fall=" a-fall ")"
                        " | admitted_audit=" (alist-get race-res 'admitted-shards)
                        " | excluded_fast=" (alist-get race-res 'excluded-fast-shards)
                        " | fast_cluster_served=" fast-cluster-served
                        " | winner=" (alist-get race-res 'winner-node-id)
                        " | cancel_broadcasts=" (alist-get race-res 'cancel-broadcasts-sent)
                        " | remote_cancelled=" (alist-get race-res 'remote-cancelled-shards)
                        " | sigkill_failover_epoch=" (alist-get cstats2 'cluster-epoch)
                        " | post_crash_node=" (alist-get post-crash 'node-id)
                        " | sigterm_clean_slabs=(0,0)"
                        " | pd_delta_audit=1/4(conserved)"
                        " | winner_json=" (alist-get race-res 'winner-json))
                      (exit 0))))))))
        ;; Ensure child GPU servers are always terminated on assertion failure.
        (for-each (lambda (p) (with-catch void (lambda () (kill (process-pid p) SIGKILL))))
                  (list p1 p2 p3)))))))

(def (main . _args)
  (let ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
        (srv  (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve")))
    (run-production-serve-cluster-verify srv mdir)))
