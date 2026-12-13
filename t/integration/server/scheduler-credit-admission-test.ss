;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Single-Node Scheduler 4D `Stock` Credit Admission, `COLD-HIBERNATED`
;;; Tier Offload, `/metrics` Telemetry & Real `engine-actor` P/D Execution Test
;;; (`t/integration/server/scheduler-credit-admission-test.ss`, `REQ-ANIP-1/2/6/7`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/actor
        :std/os/pid
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/runtime/decode/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/server/scheduler-plane/scheduler-core
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(export scheduler-credit-admission-test)

(def (%al al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%mk-demand (keys : :list)) => frame-demand-descriptor
  (make-frame-demand-descriptor
    keys #f 0 0 0 "sched-cred" 1 '()
    (map (lambda (k) (cons k 2)) keys)))

(def (%mk-stub-fns)
  (let ((st (make-fx-counter +CONT-STATE-PENDING+))
        (dt (make-fx-counter 0)))
    (values (lambda () (fx-counter-ref st))
            (lambda ()
              (if (fx= (fx-counter-ref st) +CONT-STATE-PENDING+)
                (begin (fx-counter-set! dt 1) #t) #f))
            (lambda ()
              (fx= (fx-counter-cas! st +CONT-STATE-PENDING+ +CONT-STATE-ABORTED+)
                   +CONT-STATE-PENDING+))
            dt)))

(def (%mk-live-cpu-env (arena-blocks : :fixnum := 32) (max-batch : :fixnum := 4))
  (let* ((tok-path (string-append "/tmp/kont-cred-tok-" (number->string (getpid)) "-"
                                  (number->string (inexact->exact (floor (* (now-s) 1000000)))) ".json"))
         (_ (call-with-output-file tok-path
              (lambda (op)
                (display
                  (string-append
                    "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
                    "\"model\":{\"type\":\"BPE\",\"vocab\":{"
                    "\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7"
                    "},\"merges\":[]}}")
                  op))))
         (tok (c-kont-tok-load tok-path))
         (_ (when (file-exists? tok-path) (delete-file tok-path)))
         (vsz (c-kont-tok-vocab-size tok))
         (m (c-kont-model-create 2 64 4 2 vsz 64 4 9401))
         (kv-b (c-kont-model-kv-block-bytes m))
         (arena (emmu-arena-create arena-blocks kv-b))
         (eng (c-kont-engine-create "cpu" m arena max-batch 64))
         (bctx (c-kont-batch-ctx-create m max-batch 64))
         (bctx-pf (c-kont-batch-ctx-create m max-batch 64))
         (radix (radix-create arena arena-blocks))
         (digit-tbl (build-digit-token-table tok vsz))
         (st (make-server-state
               "synth-credit-cpu" m tok digit-tbl arena eng bctx bctx-pf radix
               max-batch 64 arena-blocks kv-b 4 32
               (make-hash-table) (make-hash-table)
               (make-live-fact-store) (create-graph-kv-store) #f
               (make-completion-fifo-gate 'cred-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               "audit" "cpu-scalar" #t 1
               '() '() (make-atomic-fxbox 0) #f -1 #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st m tok arena eng bctx bctx-pf radix)))

(def (%destroy-live-cpu-env! m tok arena eng bctx bctx-pf radix)
  (radix-destroy! radix)
  (c-kont-batch-ctx-destroy bctx-pf)
  (c-kont-batch-ctx-destroy bctx)
  (c-kont-engine-destroy eng)
  (emmu-arena-destroy! arena)
  (c-kont-model-destroy m)
  (c-kont-tok-destroy tok))

(def (%mk-req (st : server-state) (id : :string) (prompt : :string) (prio : :fixnum := 0))
  (let-values (((req _plen)
                (build-gen-req st id prompt 2 #f #f #f #f 5000 #f #f "1:0:1:4"
                               0 1 0 #f #f #f #f '() #f prio (default-kv-scope "1:0:1:4") #f)))
    req))

(def scheduler-credit-admission-test
  (test-suite "Live Scheduler 4D Stock Credit Admission, Metrics & EngineActor P/D"

    ;; ------------------------------------------------------------------------
    (test-case "1. Descriptor exec-mode classification & tight 4D credit defer/release"
      (check (pd-descriptor-exec-mode '((schema . pd-ckpt-v1)) 'prefill) => 'descriptor-hash)
      (check (pd-descriptor-exec-mode '((prompt . "abc")) 'prefill) => 'live-generate)
      (check (pd-descriptor-exec-mode '((prompt . "abc") (dfa-regex . "[a-z]+")) 'prefill) => 'portable-checkpoint)
      (check (pd-descriptor-exec-mode '((schema . pd-ckpt-v1)) 'decode) => 'descriptor-hash)
      (check (pd-descriptor-exec-mode '((prompt . "abc")) 'decode) => 'live-generate)
      (check (pd-descriptor-exec-mode '((portable-desc . ((schema . x)))) 'decode) => 'portable-checkpoint)

      (let-values (((st m tok arena eng bctx bctx-pf radix) (%mk-live-cpu-env 32 4)))
        (unwind-protect
          (begin
            ;; Default auto-derived capacity fits any single valid request & conserves.
            (let ((cap (server-credit-default-capacity st)))
              (check (stock-4d-batch-slots cap) => 4)
              (check (stock-4d-kv-pages cap) => 32))
            ;; Configure tight 2-slot cap: 3rd request must defer (zero OOM!).
            (check (server-credit-configure! st (make-stock-4d 16 16 2 8)) => #t)
            (let ((r1 (%mk-req st "c-1" "abcd"))
                  (r2 (%mk-req st "c-2" "abcd"))
                  (r3 (%mk-req st "c-3" "abcd")))
              (let-values (((ok1 _h1) (server-credit-admit-req! st r1))
                           ((ok2 _h2) (server-credit-admit-req! st r2))
                           ((ok3 _h3) (server-credit-admit-req! st r3)))
                (check ok1 => #t)
                (check ok2 => #t)
                (check ok3 => #f)
                (check (server-credit-conserved? st) => #t))
              ;; Idempotent release restores capacity for r3.
              (check (server-credit-release-req! st "c-1") => #t)
              (check (server-credit-release-req! st "c-1") => #f)
              (let-values (((ok3b _h3b) (server-credit-admit-req! st r3)))
                (check ok3b => #t))
              (check (server-credit-release-req! st "c-2") => #t)
              (check (server-credit-release-req! st "c-3") => #t)
              (let ((cm (server-credit-metrics st)))
                (check (hash-ref cm "conserved" #f) => #t)
                (check (hash-ref cm "admitted" 0) => 3)
                (check (hash-ref cm "deferred" 0) => 1)
                (check (hash-ref cm "released" 0) => 3)
                (check (hash-ref (hash-ref cm "leased") "batch_slots") => 0))))
          (%destroy-live-cpu-env! m tok arena eng bctx bctx-pf radix))))

    ;; ------------------------------------------------------------------------
    (test-case "2. Overload COLD-HIBERNATED offload detaches QSBR pin & keeps inverted watch"
      (let-values (((st m tok arena eng bctx bctx-pf radix) (%mk-live-cpu-env 32 4)))
        (unwind-protect
          (let ((reg (make-parked-continuation-registry)))
            (check (server-credit-configure! st (make-stock-4d 64 16 2 16)) => #t)
            (let-values (((sf1 if1 af1 dt1) (%mk-stub-fns))
                         ((sf2 if2 af2 _dt2) (%mk-stub-fns))
                         ((sf3 if3 af3 _dt3) (%mk-stub-fns)))
              (let* ((e1 (registry-register! reg 'pw1 10 (%mk-demand '("FACT-SCHED-A")) sf1 if1 af1))
                     (e2 (registry-register! reg 'pw2 11 (%mk-demand '("FACT-SCHED-B")) sf2 if2 af2))
                     (e3 (registry-register! reg 'ank 50 (%mk-demand '("FACT-ANCHOR")) sf3 if3 af3))
                     (id1 (parked-cont-entry-id e1))
                     (id2 (parked-cont-entry-id e2))
                     (id3 (parked-cont-entry-id e3)))
                (check (registry-min-parked-epoch reg) => 10)
                (server-credit-register-parked! st "pw1" '(2 8 1 8) priority: 1 cont-id: id1 reg: reg)
                (server-credit-register-parked! st "pw2" '(2 8 1 8) priority: 2 cont-id: id2 reg: reg)
                ;; Incoming request needs (1, 1+, 1, 2): offloads lowest-prio pw1 to COLD-HIBERNATED!
                (let ((rhi (%mk-req st "hi-1" "abcdefg" 20)))
                  (let-values (((ok? hibs) (server-credit-admit-req! st rhi)))
                    (check ok? => #t)
                    (check (length hibs) => 1)
                    (check (registry-min-parked-epoch reg) => 11)
                    (check (registry-watches-fact? reg "FACT-SCHED-A") => #t)
                    (let-values (((decs imm _m) (registry-invalidate-facts-fast! reg '("FACT-SCHED-A"))))
                      (check (length decs) => 1)
                      (check (fx-counter-ref dt1) => 1)
                      (check imm => 2))
                    (check (server-credit-release-req! st "hi-1") => #t)
                    (check (server-credit-rehydrate-parked! st id1 60) => #t)
                    (check (server-credit-release-parked! st id1) => #t)
                    (check (server-credit-release-parked! st id2) => #t)
                    (check (server-credit-conserved? st) => #t)
                    (let ((cm (server-credit-metrics st)))
                      (check (hash-ref cm "hibernations" 0) => 1)
                      (check (hash-ref cm "rehydrations" 0) => 1))))
                (registry-unregister! reg id1)
                (registry-unregister! reg id2)
                (registry-unregister! reg id3))))
          (%destroy-live-cpu-env! m tok arena eng bctx bctx-pf radix))))

    ;; ------------------------------------------------------------------------
    (test-case "3. Live scheduler-loop! + start-engine-actor! real P/D handoff & /metrics JSON"
      (let-values (((st m tok arena eng bctx bctx-pf radix) (%mk-live-cpu-env 32 4)))
        (let ((prev-shut (server-shutting-down?))
              (sched-th #f)
              (peer #f)
              (router #f))
          (unwind-protect
            (begin
              (reset-server-shutdown!)
              (set! sched-th (spawn/name 'test-cred-sched (lambda () (scheduler-loop! st))))
              (set! peer (start-engine-actor! st))
              ;; A. Descriptor-hash fast path returns real live arena/kt/credit telemetry.
              (let ((rp (engine-actor-call peer ['pd-prefill "dh-1" '("b0" "b1") '((schema . pd-ckpt-v1))])))
                (check (%al rp 'status) => 'prefilled)
                (check (%al rp 'exec-mode) => 'descriptor-hash)
                (check (%al rp 'arena-capacity) => 32)
                (check (%al rp 'credit-conserved) => #t))
              ;; B. Full cluster router P/D handoff in live-generate mode through real scheduler-loop!
              (set! router (start-cluster-router!))
              (cluster-call router ['register-worker "local-cpu" "did:local" peer "audit" #t])
              (cluster-call router ['set-worker-role "local-cpu" 'hybrid])
              (let ((hres (dispatch-pd-handoff!
                            ;; Test via direct live engine-actor call (real scheduler admission + finish-req!).
                            (let ((cs (make-cluster-state
                                        #f #f #f (make-mutex 'tc) '() (make-hash-table)
                                        (make-atomic-fxbox 1)
                                        (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                        (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                        (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                        (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                        (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
                              (cluster-state-workers-set! cs
                                (list (make-cluster-worker
                                        "cpu0" "did:cpu0" peer "audit" #t
                                        (make-atomic-fxbox 1) (make-atomic-fxbox 1)
                                        (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                        (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
                              cs)
                            "live-pd-1" '("b0" "b1" "b2") '(2 4 1 3) '(2 4 1 3) 2
                            require-0ulp?: #t
                            extra-desc: '((prompt . "abcd") (timeout-ms . 10000)))))
                (check (%al hres 'status) => 'ok)
                (check (%al (%al hres 'prefill-reply) 'exec-mode) => 'live-generate)
                (check (%al (%al hres 'decode-reply) 'exec-mode) => 'live-generate)
                (check (%al hres 'all-conserved) => #t))
              ;; C. Verify GET /metrics payload contains credit_stock & actor_ingress & zero leaked slabs!
              (let* ((mp (build-metrics-payload st))
                     (cs (hash-ref mp "credit_stock" #f))
                     (ai (hash-ref mp "actor_ingress" #f)))
                (check (hash-table? cs) => #t)
                (check (hash-ref cs "conserved" #f) => #t)
                (check (>= (hash-ref cs "admitted" 0) 2) => #t)
                (check (= (hash-ref cs "admitted" 0) (hash-ref cs "released" -1)) => #t)
                (check (hash-ref (hash-ref cs "leased") "batch_slots" -1) => 0)
                (check (hash-table? ai) => #t)
                (check (hash-ref ai "enabled" #f) => #t)
                (check (emmu-arena-live-blocks arena) => 0)))
            (begin
              (when router (with-catch void (lambda () (cluster-call router 'stop timeout: 2.0))))
              (when peer (with-catch void (lambda () (engine-actor-call peer 'stop timeout: 2.0))))
              (request-server-shutdown! st)
              (when sched-th (with-catch void (lambda () (thread-join! sched-th 3.0))))
              (unless prev-shut (reset-server-shutdown!))
              (%destroy-live-cpu-env! m tok arena eng bctx bctx-pf radix))))))

    ;; ------------------------------------------------------------------------
    (test-case "4. 8-thread Actor-Fanout concurrent scheduler-credit conservation stress"
      (let-values (((st m tok arena eng bctx bctx-pf radix) (%mk-live-cpu-env 32 8)))
        (unwind-protect
          (let ((bad (make-fx-counter 0)))
            (let ((ths
                   (let mk ((t 0) (acc '()))
                     (if (fx>= t 8) acc
                       (let ((tid t))
                         (mk (fx+ t 1)
                             (cons (spawn/name (list 'sc-fanout tid)
                                     (lambda ()
                                       (let lp ((i 0))
                                         (when (fx< i 50)
                                           (let* ((rid (string-append "t" (number->string tid) "-" (number->string i)))
                                                  (req (%mk-req st rid "abcd" (fxmodulo i 4))))
                                             (let-values (((ok? _h) (server-credit-admit-req! st req)))
                                               (unless (server-credit-conserved? st)
                                                 (fx-counter-add! bad 1))
                                               (when ok?
                                                 (server-credit-release-req! st rid)
                                                 (server-credit-release-req! st rid))))
                                           (lp (fx+ i 1))))))
                                   acc)))))))
              (for-each thread-join! ths))
            (check (fx-counter-ref bad) => 0)
            (check (server-credit-conserved? st) => #t)
            (check (hash-ref (hash-ref (server-credit-metrics st) "leased") "batch_slots" -1) => 0))
          (%destroy-live-cpu-env! m tok arena eng bctx bctx-pf radix))))))
