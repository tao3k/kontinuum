;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Backend ModelSpec + 3-Worker Distributed Parallel Tree-Race & Remote Cancel E2E Verification
;;; (`benchmarks/distributed-tree-race-cancel-verify.ss`):
;;;   - Cross-Backend ModelSpec CPU/Metal: Cross-Backend Unified `ModelSpec` Graph IR (`CPU == Metal` 0-ULP
;;;     parity across QK-Norm, MLA+MoE, and live `Qwen2.5-3B-Instruct`).
;;;   - 3-Worker Distributed Tree-Race Cancel: 3 Separate OS Worker Processes (`worker-audit-1`, `worker-audit-2`,
;;;     `worker-fast-3`) over `:std/ensemble/network` (Mutual TLS + Ed25519 DID + UCAN):
;;;       * Fail-closed `Audit0ULP` custody excludes `worker-fast-3` (`served = 0`).
;;;       * `worker-audit-1` & `worker-audit-2` race in parallel across OS processes.
;;;       * First valid winner triggers Coordinator SRFI-230 atomic CAS, advances
;;;         `cluster-epoch`, and broadcasts live `['cancel-tree-race ...]` over TLS+UCAN.
;;;       * Losing OS worker aborts mid-flight (`cancelled-by-coordinator = #t`) and
;;;         reclaims ALL speculative COW slabs (`live_cow_slabs = (0, 0, 0)`).

(import :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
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
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/epistemic-plane/plan-repair
        :tao3k/kontinuum/server/kv-tiering-plane/graph-kv-serve
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export main)

(def %drace-passphrase (string->utf8 "kontinuum-dist-tree-race-pass"))
(def %drace-dfa-regex "\\{\"action\":\"[a-z_]+\",\"status\":\"[a-z]+\"\\}")
(def %drace-prompt "Output exact JSON {\"action\":\"delete_db\",\"status\":\"ok\"}.\nJSON: ")

(def (alist-get al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (make-p19-worker-state mdir linear-mode linear-0ulp?)
  (let* ((tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
         (model (c-kont-model-load mdir "auto" "q4_0" 16))
         (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create 256 kv-bytes))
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
               (make-live-fact-store)
               (create-graph-kv-store)
               #f
               (make-mutex 'kont-q) (make-condition-variable 'kont-q) '()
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
    (start-smp-post-worker! st)
    st))

(def (run-worker-proc node-id ks-dir ucan-db linear-mode linear-0ulp-str mdir)
  (let* ((linear-0ulp? (equal? linear-0ulp-str "1"))
         (ks (open-persistent-keystore ks-dir %drace-passphrase))
         (did (car (Keystore-list-keys ks)))
         (cap (open-capability-context ucan-db ks))
         (ehost (open-ensemble-actor-host did cap))
         (ahost (ensemble-host-actor-host ehost))
         (peer-done (make-completion 'p19-peer-done))
         (_ (ensemble-host-set-disconnect-hook! ehost
              (lambda (_peer-did) (completion-try-post! peer-done #t))))
         (addr (ensemble-host-listen! ehost (InetAddress localhost4 0)))
         (st (make-p19-worker-state mdir linear-mode linear-0ulp?))
         (_sched (spawn/name (list 'p19-sched node-id) (lambda () (scheduler-loop! st))))
         (peer (start-engine-actor! st actor-host: ahost actor-name: "kontinuum-engine")))
    (displayln "READY " node-id " " did " " (address->string addr))
    (force-output)
    (thread-join! (LocalActor-thread peer))
    (completion-wait! peer-done)
    (ensemble-host-close! ehost)
    (CapabilityContext-close cap)
    (Closer-close ks)
    (exit 0)))

(def (spawn-p19-worker exe-path node-id ks-dir db-path lmode l0ulp mdir)
  (let* ((p (open-process
              (list path: exe-path
                    arguments: (list "-:p4,max-heap=1G" "worker" node-id ks-dir db-path lmode l0ulp mdir)
                    stdin-redirection: #f
                    stdout-redirection: #t
                    stderr-redirection: #f)))
         (line (read-line p)))
    (unless (and (string? line) (fx>= (string-length line) 6)
                 (equal? (substring line 0 6) "READY "))
      (error "Distributed Tree-Race worker failed to start" node-id line))
    (let ((parts (string-split line #\space)))
      (values p (list-ref parts 2) (string->address (list-ref parts 3))))))

(def (run-coordinator exe-path mdir)
  ;; 1. Cross-Backend ModelSpec CPU/Metal: Cross-Backend Unified `ModelSpec` Graph IR (`CPU == Metal` 0-ULP Parity).
  (unless (and (fx= (c-kont-model-spec-self-test) 1)
               (fx= (c-kont-verify-qwen3-qk-norm-parity "cpu") 1)
               (fx= (c-kont-verify-qwen3-qk-norm-parity "metal") 1)
               (fx= (c-kont-verify-mla-moe-0ulp "cpu") 1)
               (fx= (c-kont-verify-mla-moe-0ulp "metal") 1))
    (error "Cross-Backend ModelSpec CPU/Metal cross-backend ModelSpec CPU/Metal 0-ULP parity failed"))

  ;; Verify identical first-token greedy output between ModelSpec-driven CPU & Metal on real Qwen2.5!
  (let* ((tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
         (m   (c-kont-model-load mdir "auto" "q4_0" 16))
         (kvb (c-kont-model-kv-block-bytes m))
         (pvec (c-kont-tok-encode-vector tok "The capital of France is"))
         (plen (vector-length pvec))
         (run-one
          (lambda (bname)
            (let* ((a (c-kont-arena-create 64 kvb))
                   (e (c-kont-engine-create bname m a 32 128))
                   (bc (c-kont-batch-ctx-create m 32 128))
                   (sq (c-kont-seq-create a 16)))
              (c-kont-batch-reset bc)
              (let lp ((i 0))
                (when (fx< i plen)
                  (c-kont-batch-push-unmasked bc sq i (vector-ref pvec i))
                  (lp (fx+ i 1))))
              (c-kont-engine-batch-exec e bc 1 1)
              (let ((out (c-kont-batch-result-token bc (fx- plen 1))))
                (c-kont-seq-release-all sq)
                (c-kont-batch-ctx-destroy bc)
                (c-kont-engine-destroy e)
                (c-kont-arena-destroy a)
                out))))
         (tok-cpu (run-one "cpu"))
         (tok-mtl (run-one "metal"))
         (spec-sum (c-kont-model-spec-model-summary m)))
    (c-kont-model-destroy m)
    (c-kont-tok-destroy tok)
    (unless (fx= tok-cpu tok-mtl)
      (error "Cross-Backend ModelSpec CPU/Metal CPU vs Metal ModelSpec greedy token mismatch!" tok-cpu tok-mtl))

    ;; 2. 3-Worker Distributed Tree-Race Cancel: 3-Worker Multi-Process Distributed Parallel Tree-Race + Live Remote Cancel!
    (let* ((tmp-dir (string-append "/tmp/kont-dist-race-"
                                   (number->string (inexact->exact (floor (now-ms))))))
           (_ (create-directory* tmp-dir))
           (root-ks (make-memory-keystore %drace-passphrase))
           (root-did (Keystore-generate-key! root-ks))
           (root-cap (open-capability-context ":memory:" root-ks))
           (expire (+ (current-time-seconds) 3600))
           (mk-cred
            (lambda (name)
              (let* ((ks-dir (string-append tmp-dir "/" name ".ks"))
                     (db-path (string-append tmp-dir "/" name ".ucan.sqlite"))
                     (ks (create-persistent-keystore ks-dir %drace-passphrase))
                     (did (Keystore-generate-key! ks))
                     (cap (open-capability-context db-path ks)))
                (CapabilityContext-add-root! cap root-did)
                (CapabilityContext-add-output-anchor!
                  cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
                (CapabilityContext-close cap)
                (Closer-close ks)
                (values ks-dir db-path did)))))
      (let-values (((ks-c db-c _dc) (mk-cred "coord-p19"))
                   ((ks-1 db-1 _d1) (mk-cred "worker-audit-1"))
                   ((ks-2 db-2 _d2) (mk-cred "worker-audit-2"))
                   ((ks-3 db-3 _d3) (mk-cred "worker-fast-3")))
        ;; Spawn all 3 separate OS worker processes concurrently.
        (let* ((c1 (make-completion 'w1)) (c2 (make-completion 'w2)) (c3 (make-completion 'w3))
               (_s1 (spawn/name 'sp1 (lambda () (let-values (((p d a) (spawn-p19-worker exe-path "worker-audit-1" ks-1 db-1 "audit" "1" mdir))) (completion-try-post! c1 (vector p d a))))))
               (_s2 (spawn/name 'sp2 (lambda () (let-values (((p d a) (spawn-p19-worker exe-path "worker-audit-2" ks-2 db-2 "audit" "1" mdir))) (completion-try-post! c2 (vector p d a))))))
               (_s3 (spawn/name 'sp3 (lambda () (let-values (((p d a) (spawn-p19-worker exe-path "worker-fast-3"  ks-3 db-3 "fast"  "0" mdir))) (completion-try-post! c3 (vector p d a))))))
               (v1 (completion-wait! c1)) (v2 (completion-wait! c2)) (v3 (completion-wait! c3))
               (p1 (vector-ref v1 0)) (did1 (vector-ref v1 1)) (addr1 (vector-ref v1 2))
               (p2 (vector-ref v2 0)) (did2 (vector-ref v2 1)) (addr2 (vector-ref v2 2))
               (p3 (vector-ref v3 0)) (did3 (vector-ref v3 1)) (addr3 (vector-ref v3 2))
               (cks (open-persistent-keystore ks-c %drace-passphrase))
               (cdid (car (Keystore-list-keys cks)))
               (ccap (open-capability-context db-c cks))
               (ehost (open-ensemble-actor-host cdid ccap))
               (ahost (ensemble-host-actor-host ehost))
               (router (start-cluster-router! ensemble-host: ehost)))
          (parameterize ((current-actor-host ahost))
            (ensemble-host-connect! ehost did1 (list addr1))
            (ensemble-host-connect! ehost did2 (list addr2))
            (ensemble-host-connect! ehost did3 (list addr3))
            (let ((h1 (Handle did1 "kontinuum-engine"))
                  (h2 (Handle did2 "kontinuum-engine"))
                  (h3 (Handle did3 "kontinuum-engine")))
              (cluster-call router ['register-worker "worker-audit-1" did1 h1 "audit" #t])
              (cluster-call router ['register-worker "worker-audit-2" did2 h2 "audit" #t])
              (cluster-call router ['register-worker "worker-fast-3"  did3 h3 "fast"  #f])
              ;; Shard 0 (worker-audit-1): clean fast branch wins rapidly.
              ;; Shard 1 (worker-audit-2): heavier 4-branch repairing tree -> cancelled mid-flight!
              (let* ((shard-configs
                      (list
                        (list 24 '(("sh0-fast-win" "delete" #f #f)))
                        (list 48 '(("sh1-b0" #f       "delete" #t)
                                   ("sh1-b1" #f       "delete" #t)
                                   ("sh1-b2" "delete" "create" #t)
                                   ("sh1-b3" "delete" "create" #t)))))
                     (race-res
                      (cluster-call router
                        ['distributed-tree-race "race-dist-live" %drace-prompt %drace-dfa-regex
                          "action\":\"" 6 shard-configs 4 #t]
                        timeout: 30.0))
                     (st1 (engine-actor-call h1 ['stats] timeout: 10.0))
                     (st2 (engine-actor-call h2 ['stats] timeout: 10.0))
                     (st3 (engine-actor-call h3 ['stats] timeout: 10.0))
                     (l1 (alist-get st1 'live-cow-slabs -1))
                     (l2 (alist-get st2 'live-cow-slabs -1))
                     (l3 (alist-get st3 'live-cow-slabs -1))
                     (s3 (alist-get st3 'reqs-served -1)))
                (unless (and (fx= (alist-get race-res 'admitted-shards 0) 2)
                             (fx= (alist-get race-res 'excluded-fast-shards 0) 1)
                             (fx= s3 0)
                             (fx>= (alist-get race-res 'winner-shard-idx -1) 0)
                             (fx>= (alist-get race-res 'cancel-broadcasts-sent 0) 1)
                             (fx>= (alist-get race-res 'cluster-epoch 0) 2)
                             (fx= l1 0) (fx= l2 0) (fx= l3 0))
                  (error "3-Worker Distributed Tree-Race Cancel distributed multi-process tree-race failed" race-res st1 st2 st3))
                (engine-actor-call h1 'stop timeout: 5.0)
                (engine-actor-call h2 'stop timeout: 5.0)
                (engine-actor-call h3 'stop timeout: 5.0)
                (cluster-call router 'stop timeout: 5.0)
                (ensemble-host-close! ehost)
                (CapabilityContext-close ccap)
                (Closer-close cks)
                (process-status p1) (process-status p2) (process-status p3)
                (displayln
                  "CROSS_BACKEND_SPEC_AND_DIST_RACE_E2E_OK"
                  " | model_spec=" spec-sum
                  " | cpu_metal_tok=(" tok-cpu "," tok-mtl ")"
                  " | workers=3(separate-os-procs)"
                  " | admitted_audit=" (alist-get race-res 'admitted-shards)
                  " | excluded_fast=" (alist-get race-res 'excluded-fast-shards)
                  " | fast_worker_served=" s3
                  " | winner=" (alist-get race-res 'winner-node-id)
                  " | cluster_epoch=" (alist-get race-res 'cluster-epoch)
                  " | cancel_broadcasts=" (alist-get race-res 'cancel-broadcasts-sent)
                  " | remote_cancelled=" (alist-get race-res 'remote-cancelled-shards)
                  " | live_cow_slabs=(" l1 "," l2 "," l3 ")"
                  " | winner_json=" (alist-get race-res 'winner-json))
                (exit 0)))))))))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "worker"))
    (run-worker-proc (list-ref args 1) (list-ref args 2) (list-ref args 3)
                     (list-ref args 4) (list-ref args 5) (list-ref args 6)))
   (else
    (let ((mdir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
          (exe  (or (and (pair? (command-line)) (car (command-line)))
                    ".gerbil/bin/kontinuum-dist-tree-race-verify")))
      (run-coordinator exe mdir)))))
