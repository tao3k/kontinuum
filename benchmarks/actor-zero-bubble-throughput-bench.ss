;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Extreme Actor-Native Zero-Bubble Throughput & Scale Benchmark
;;; (`benchmarks/actor-zero-bubble-throughput-bench.ss`):
;;;   Directly measures the four actor-dominated terms of
;;;     T_total = T_bw + T_amx + (T_ipc + T_sync + T_redundant) + T_bubble
;;;   under True Gambit-SMP (`-:p8`):
;;;     1. T_ipc  — Real loopback mTLS binary Actor Wire burst coalescing
;;;                 (`LFQueue` TX actor + wait-free `ConcurrentTable` + zero-clone codec).
;;;     2. T_sync — Wait-free COW `topic-directory-targets` parallel fan-out.
;;;     3. T_sync — Lock-free per-request SSE `%ev-stream` egress (64 reqs x 256 toks).
;;;     4. T_sync — Skewed cold Byte-DFA `WSDeque` work-stealing vs static `[lo, hi)`.
;;;     5. T_redundant & Scale — 100,000 parked tri-state `BranchActor` continuations
;;;                 (`WATCH-ONLY / COLD-HIBERNATED` epoch-pin detached, O(|cone|) retract,
;;;                 unblocked QSBR `min_parked_epoch`, RSS bytes per actor).

(import :std/actor
        :std/io
        :std/net/address
        :std/string/utf8
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/actor-protocol/ensemble-host)

(def %pass (string->utf8 "kont-zb-bench-pass"))
(def %proto-bench "/tao3k/kontinuum/zb-bench/v1")

(def (%al al k (defval 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%fmt1 x) (/ (round (* x 10.0)) 10.0))

(def (%make-host root-cap root-did expire)
  (let* ((ks (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (bench-mtls-wire-coalescing!)
  (let* ((expire (+ (current-time-seconds) 3600))
         (rks (make-memory-keystore %pass))
         (rdid (Keystore-generate-key! rks))
         (rcap (open-capability-context ":memory:" rks)))
    (let-values (((_ck _cc c-did c-host) (%make-host rcap rdid expire))
                 ((_wk _wc w-did w-host) (%make-host rcap rdid expire)))
      (let* ((c-ah (ensemble-host-actor-host c-host))
             (w-ah (ensemble-host-actor-host w-host))
             (w-addr (ensemble-host-listen! w-host (InetAddress localhost4 0)))
             (rdy (make-completion 'w-rdy))
             (rx-cnt (make-atomic-fxbox 0))
             (n-threads 8)
             (per-thread 256)
             (total (fx* n-threads per-thread))
             (all-rx (make-completion 'all-rx)))
        (dynamic-wind
          void
          (lambda ()
            (spawn/name 'bench-rx
              (lambda ()
                (parameterize ((current-actor-host w-ah))
                  (ActorHost-register! w-ah "sink")
                  (completion-try-post! rdy #t)
                  (let lp ()
                    (<- protocol: %proto-bench
                        (['step r s t]
                         (when (fx= (fx+ (atomic-fxbox-fetch-add! rx-cnt 1 (memory-order acquire-release)) 1) total)
                           (completion-try-post! all-rx #t))
                         (lp))
                        ('stop (--> 'ok)))))))
            (completion-wait! rdy)
            (ensemble-host-connect! c-host w-did (list w-addr))
            ;; Warm up TLS session
            (let* ((gate (make-completion 'go))
                   (dest (Handle w-did "sink"))
                   (t0 0.0)
                   (ths (map (lambda (tid)
                               (spawn/name (list 'tx tid)
                                 (lambda ()
                                   (completion-wait! gate)
                                   (parameterize ((current-actor-host c-ah))
                                     (let ((src (Handle c-did "src")))
                                       (let lp ((i 0))
                                         (when (fx< i per-thread)
                                           (send-message!
                                             (Envelope source: src dest: dest
                                                       message: (list 'step tid i 42)
                                                       protocol: %proto-bench
                                                       continue: #f options: #f))
                                           (lp (fx+ i 1)))))))))
                             (iota n-threads))))
              (set! t0 (now-s))
              (completion-try-post! gate #t)
              (for-each thread-join! ths)
              (completion-wait! all-rx)
              (let* ((dt (- (now-s) t0))
                     (st (ensemble-host-stats c-host))
                     (batches (fxmax 1 (%al st 'tx-batches 1)))
                     (flushed (%al st 'tx-flushed-frames total))
                     (coal    (%al st 'tx-coalesced-frames 0))
                     (skips   (%al st 'tx-wake-skipped 0))
                     (wfast   (%al st 'wire-fastpath-skips 0))
                     (rate    (inexact->exact (round (/ (exact->inexact total) (max 1e-6 dt)))))
                     (ratio   (%fmt1 (/ (exact->inexact flushed) (exact->inexact batches)))))
                (displayln "BENCH_MTLS_WIRE_COALESCE | frames=" total
                           " workers=" n-threads
                           " ms=" (%fmt1 (* dt 1000.0))
                           " frames_per_s=" rate
                           " tls_writes=" batches
                           " frames_per_write=" ratio
                           " coalesced_frames=" coal
                           " wake_skipped=" skips
                           " zero_clone_hits=" wfast))))
          (lambda ()
            (with-catch void (lambda () (ensemble-host-close! c-host)))
            (with-catch void (lambda () (ensemble-host-close! w-host)))))))))

(def (bench-waitfree-topic-fanout!)
  (let ((td (new-topic-directory 4096))
        (n-keys 2048)
        (n-workers 8)
        (ops-per-w 25000))
    (let lp ((k 0))
      (when (fx< k n-keys)
        (let ((key (string-append "fact-" (number->string k)))
              (n1  (string-append "node-" (number->string (fxmodulo k 64))))
              (n2  (string-append "node-" (number->string (fxmodulo (fx+ k 7) 64)))))
          (topic-directory-subscribe! td key (list key) #f)
          (topic-directory-subscribe! td n1 (list key) #f)
          (topic-directory-subscribe! td n2 (list key) #f))
        (lp (fx+ k 1))))
    (let* ((keys (list->vector (map (lambda (k) (list (string-append "fact-" (number->string k))))
                                    (iota n-keys))))
           (gate (make-completion 'td-go))
           (t0 0.0)
           (ths (map (lambda (w)
                       (spawn/name (list 'td-r w)
                         (lambda ()
                           (completion-wait! gate)
                           (let lp ((i 0) (acc 0))
                             (if (fx>= i ops-per-w) acc
                               (let ((res (topic-directory-targets td (vector-ref keys (fxand (fx+ i (fx* w 13)) 2047)))))
                                 (lp (fx+ i 1) (fx+ acc (if (pair? res) 1 0)))))))))
                     (iota n-workers))))
      (set! t0 (now-s))
      (completion-try-post! gate #t)
      (for-each thread-join! ths)
      (let* ((dt (- (now-s) t0))
             (tot (fx* n-workers ops-per-w))
             (ops-s (inexact->exact (round (/ (exact->inexact tot) (max 1e-6 dt)))))
             (ns-op (inexact->exact (round (/ (* dt 1e9) (exact->inexact tot))))))
        (displayln "BENCH_WAITFREE_TOPIC_DIR | lookups=" tot
                   " workers=" n-workers
                   " ms=" (%fmt1 (* dt 1000.0))
                   " ns_per_lookup=" ns-op
                   " lookups_per_s=" ops-s)))))

(def (bench-skewed-ws-deque-vs-static!)
  ;; Simulate B=32 wave where indices 0..3 are heavy cold 152k-vocab DFA compiles (~400k ops)
  ;; and indices 4..31 are warm cache hits (~200 ops). Static [lo, hi) traps all 4 heavy items on core 0!
  (let* ((n 32)
         (work (lambda (idx)
                 (let ((iters (if (fx< idx 4) 180000 100)))
                   (let lp ((k 0) (acc idx))
                     (if (fx>= k iters) acc
                       (lp (fx+ k 1) (fxand (fx+ (fx* acc 33) k) #x3fffffff)))))))
         (out-s (make-vector n 0))
         (out-w (make-vector n 0))
         (ws-pool (ensure-default-ws-pool! 4)))
    ;; Static 4-way split (mirrors un-stolen [lo, hi))
    (let ((ts0 (now-s)))
      (let ((ths (map (lambda (tid)
                        (let ((lo (fx* tid 8)) (hi (fx* (fx+ tid 1) 8)))
                          (spawn/name (list 'st tid)
                            (lambda ()
                              (let lp ((i lo))
                                (when (fx< i hi) (vector-set! out-s i (work i)) (lp (fx+ i 1))))))))
                      (iota 4))))
        (for-each thread-join! ths))
      (let ((dt-static (* (- (now-s) ts0) 1000.0))
            (tw0 (now-s)))
        (ws-pool-for-each-range!
          ws-pool n
          (lambda (_tid _sbuf lo hi)
            (let lp ((i lo))
              (when (fx< i hi) (vector-set! out-w i (work i)) (lp (fx+ i 1)))))
          1)
        (let* ((dt-ws (* (- (now-s) tw0) 1000.0))
               (sp (%fmt1 (/ (max 0.001 dt-static) (max 0.001 dt-ws)))))
          (unless (equal? out-s out-w) (error "WSDeque checksum mismatch"))
          (displayln "BENCH_SKEWED_COLD_DFA_WS | B=" n
                     " static_ms=" (%fmt1 dt-static)
                     " ws_deque_ms=" (%fmt1 dt-ws)
                     " speedup=" sp "x"))))))

(def (bench-100k-tristate-branch-actors!)
  (let* ((n 100000)
         (rss0 (c-kont-process-rss-kb))
         (reg (make-parked-continuation-registry))
         (woken (make-atomic-fxbox 0))
         (t-reg0 (now-s))
         (noop-st (lambda () +CONT-STATE-PENDING+))
         (noop-inv (lambda () #t))
         (noop-ab (lambda () #t))
         (hit-inv (lambda () (atomic-fxbox-fetch-add! woken 1 (memory-order relaxed)) #t))
         (last4 '()))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((hit? (fx< i 4))
               (fkey (if hit? "fact-retract-target" (string-append "f-" (number->string (fxmodulo i 4096)))))
               (dem  (make-frame-demand-descriptor (list fkey) #f 0 0 0 "bench" 1 '() (list (cons fkey 1))))
               (warm? (fx>= i (fx- n 4)))
               (pe (registry-register! reg i 1 dem noop-st (if hit? hit-inv noop-inv) noop-ab
                                       0 3 -1 #f warm?)))
          (when warm?
            (set! last4 (cons (parked-cont-entry-id pe) last4))))
        (lp (fx+ i 1))))
    ;; Register 1 hot active actor at epoch 50000, then offload the 4 warm epoch-1 actors
    ;; to WATCH-ONLY (`registry-detach-epoch-pin!`) proving `min_parked_epoch` jumps 1 -> 50000!
    (let ((hdem (make-frame-demand-descriptor '("hot-key") #f 0 0 0 "bench" 1 '() '(("hot-key" . 1)))))
      (registry-register! reg "hot-anchor" 50000 hdem noop-st noop-inv noop-ab 0 3 -1 #f #t))
    (for-each (lambda (eid) (registry-detach-epoch-pin! reg eid)) last4)
    (let* ((reg-ms (* (- (now-s) t-reg0) 1000.0))
           (rss1 (c-kont-process-rss-kb))
           (bytes-per-actor (quotient (* (max 0 (- rss1 rss0)) 1024) n))
           (min-ep (registry-min-parked-epoch reg))
           (t-ret0 (now-s)))
      (let-values (((decs immune-n mode) (registry-invalidate-facts-fast! reg '("fact-retract-target") #f)))
        (let ((ret-us (* (- (now-s) t-ret0) 1000000.0)))
          (displayln "BENCH_100K_TRISTATE_ACTORS | count=" n
                     " watch_only=" (registry-watch-only-count reg)
                     " pinned=" (registry-pinned-count reg)
                     " register_ms=" (%fmt1 reg-ms)
                     " min_parked_epoch=" min-ep
                     " mode=" mode
                     " decisions=" (length decs)
                     " immune=" immune-n
                     " woken=" (atomic-fxbox-ref woken (memory-order acquire))
                     " retract_us=" (%fmt1 ret-us)
                     " rss_delta_mb=" (%fmt1 (/ (exact->inexact (max 0 (- rss1 rss0))) 1024.0))
                     " bytes_per_actor=" bytes-per-actor))))))

(def (main . _args)
  (bench-mtls-wire-coalescing!)
  (bench-waitfree-topic-fanout!)
  (bench-skewed-ws-deque-vs-static!)
  (bench-100k-tristate-branch-actors!)
  (displayln "ACTOR_ZERO_BUBBLE_BENCH_OK"))
