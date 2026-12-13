;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Extreme Actor-Native Zero-Bubble Throughput & Scale Benchmark
;;; (`benchmarks/actor-zero-bubble-throughput-bench.ss`):
;;;   Directly measures the four actor-dominated terms of
;;;     T_total = T_bw + T_amx + (T_ipc + T_sync + T_redundant) + T_bubble
;;;   under True Gambit-Multicore (`-:p8`):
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
        :std/os/pid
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
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/runtime/concurrency/topic-directory
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane)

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
                     (wst (ensemble-host-stats w-host))
                     (batches (fxmax 1 (%al st 'tx-batches 1)))
                     (flushed (%al st 'tx-flushed-frames total))
                     (coal    (%al st 'tx-coalesced-frames 0))
                     (skips   (%al st 'tx-wake-skipped 0))
                     (wfast   (%al st 'wire-fastpath-skips 0))
                     (rx-rds  (fxmax 1 (%al wst 'rx-reads 1)))
                     (rx-frm  (%al wst 'frames-recv total))
                     (rate    (inexact->exact (round (/ (exact->inexact total) (max 1e-6 dt)))))
                     (ratio   (%fmt1 (/ (exact->inexact flushed) (exact->inexact batches))))
                     (rx-rat  (%fmt1 (/ (exact->inexact rx-frm) (exact->inexact rx-rds)))))
                (displayln "BENCH_MTLS_WIRE_COALESCE | frames=" total
                           " workers=" n-threads
                           " ms=" (%fmt1 (* dt 1000.0))
                           " frames_per_s=" rate
                           " tls_writes=" batches
                           " frames_per_write=" ratio
                           " rx_reads=" rx-rds
                           " frames_per_rx_read=" rx-rat
                           " coalesced_frames=" coal
                           " wake_skipped=" skips
                           " zero_clone_hits=" wfast))))
          (lambda ()
            (with-catch void (lambda () (ensemble-host-close! c-host)))
            (with-catch void (lambda () (ensemble-host-close! w-host)))))))))

(def (bench-raw-kv-slab-mtls!)
  (let* ((expire (+ (current-time-seconds) 3600))
         (rks (make-memory-keystore %pass))
         (rdid (Keystore-generate-key! rks))
         (rcap (open-capability-context ":memory:" rks))
         (n-slabs 64)
         (slab-sz 65536)
         (tot-mb (/ (exact->inexact (fx* n-slabs slab-sz)) 1048576.0))
         (payload (make-u8vector slab-sz #x5a)))
    (let-values (((_ck _cc c-did c-host) (%make-host rcap rdid expire))
                 ((_wk _wc w-did w-host) (%make-host rcap rdid expire)))
      (let* ((c-ah (ensemble-host-actor-host c-host))
             (w-ah (ensemble-host-actor-host w-host))
             (w-addr (ensemble-host-listen! w-host (InetAddress localhost4 0)))
             (raw-rdy (make-completion 'raw-rdy))
             (raw-done (make-completion 'raw-done))
             (raw-zc-done (make-completion 'raw-zc-done))
             (ser-rdy (make-completion 'ser-rdy))
             (ser-done (make-completion 'ser-done)))
        (dynamic-wind
          void
          (lambda ()
            (spawn/name 'bench-raw-sink
              (lambda ()
                (parameterize ((current-actor-host w-ah))
                  (ActorHost-register! w-ah "raw-sink")
                  (completion-try-post! raw-rdy #t)
                  (let lp ((k 0))
                    (let ((m (thread-receive)))
                      (when (raw-slab-message? m)
                        (ensemble-host-recycle-rx-slab! w-host (raw-slab-bytes m)))
                      (cond
                       ((fx= (fx+ k 1) n-slabs)
                        (completion-try-post! raw-done #t)
                        (lp (fx+ k 1)))
                       ((fx= (fx+ k 1) (fx* 2 n-slabs))
                        (completion-try-post! raw-zc-done #t))
                       (else (lp (fx+ k 1)))))))))
            (spawn/name 'bench-ser-sink
              (lambda ()
                (parameterize ((current-actor-host w-ah))
                  (ActorHost-register! w-ah "ser-sink")
                  (completion-try-post! ser-rdy #t)
                  (let lp ((k 0))
                    (<- protocol: %proto-bench
                        (['slab _s _b _bytes]
                         (if (fx= (fx+ k 1) n-slabs)
                           (completion-try-post! ser-done #t)
                           (lp (fx+ k 1)))))))))
            (completion-wait! raw-rdy)
            (completion-wait! ser-rdy)
            (ensemble-host-connect! c-host w-did (list w-addr))
            ;; 1a. Bit-31 zero-serde raw binary KV slab streaming (mutation-safe pre-framed)
            (let ((tr0 (now-s)))
              (let lp ((i 0))
                (when (fx< i n-slabs)
                  (ensemble-host-send-raw-slab! c-host w-did "raw-sink" "kv-delta" 1 i payload)
                  (lp (fx+ i 1))))
              (completion-wait! raw-done)
              (let* ((dt-raw (max 1e-6 (- (now-s) tr0)))
                     (raw-mbs (%fmt1 (/ tot-mb dt-raw)))
                     ;; 1b. Bit-31 single-copy `zero-copy?: #t` (`raw-parts` into reusable TX scratch)
                     (tz0 (now-s)))
                (let lp ((i 0))
                  (when (fx< i n-slabs)
                    (ensemble-host-send-raw-slab! c-host w-did "raw-sink" "kv-delta" 2 i payload
                                                  zero-copy?: #t)
                    (lp (fx+ i 1))))
                (completion-wait! raw-zc-done)
                (let* ((dt-zc (max 1e-6 (- (now-s) tz0)))
                       (zc-mbs (%fmt1 (/ tot-mb dt-zc)))
                       (cst (ensemble-host-stats c-host))
                       (wst (ensemble-host-stats w-host))
                       (raw-rx (%al wst 'rx-reads 0))
                       (raw-dir (%al wst 'rx-raw-direct 0))
                       (tx-scr (%al cst 'tx-scratch-reuses 0))
                       (tx-dir (%al cst 'tx-direct-writes 0))
                       ;; 2. `:std/actor/serde` `marshal-envelope` baseline over same mTLS connection
                       (src (Handle c-did "src"))
                       (dst (Handle w-did "ser-sink"))
                       (ts0 (now-s)))
                  (parameterize ((current-actor-host c-ah))
                    (let lp ((i 0))
                      (when (fx< i n-slabs)
                        (send-message!
                          (Envelope source: src dest: dst
                                    message: (list 'slab 1 i payload)
                                    protocol: %proto-bench
                                    continue: #f options: #f))
                        (lp (fx+ i 1)))))
                  (completion-wait! ser-done)
                  (let* ((dt-ser (max 1e-6 (- (now-s) ts0)))
                         (ser-mbs (%fmt1 (/ tot-mb dt-ser)))
                         (sp (%fmt1 (/ dt-ser dt-raw)))
                         (sp-zc (%fmt1 (/ dt-ser dt-zc))))
                    (displayln "BENCH_RAW_SLAB_MTLS | slabs=" n-slabs
                               " slab_kb=64"
                               " total_mb=" (%fmt1 tot-mb)
                               " raw_ms=" (%fmt1 (* dt-raw 1000.0))
                               " raw_mb_s=" raw-mbs
                               " raw_zc_ms=" (%fmt1 (* dt-zc 1000.0))
                               " raw_zc_mb_s=" zc-mbs
                               " serde_ms=" (%fmt1 (* dt-ser 1000.0))
                               " serde_mb_s=" ser-mbs
                               " speedup=" sp "x"
                               " zc_speedup=" sp-zc "x"
                               " tx_scratch_reuses=" tx-scr
                               " tx_direct_writes=" tx-dir
                               " rx_raw_direct=" raw-dir
                               " raw_rx_reads=" raw-rx))))))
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

(def (bench-tristate-branch-actors! (n : :fixnum) (label : :string))
  (let* ((rss0 (host-process-rss-kb))
         (reg (make-parked-continuation-registry))
         (woken (make-atomic-fxbox 0))
         (fkey-pool (list->vector (map (lambda (k)
                                         (let ((fk (string-append "f-" (number->string k))))
                                           (make-frame-demand-descriptor
                                             (list fk) #f 0 0 0 "bench" 1 '() (list (cons fk 1)))))
                                       (iota 4096))))
         (hit-dem (make-frame-demand-descriptor
                    '("fact-retract-target") #f 0 0 0 "bench" 1 '() '(("fact-retract-target" . 1))))
         (t-reg0 (now-s))
         (noop-st (lambda () +CONT-STATE-PENDING+))
         (noop-inv (lambda () #t))
         (noop-ab (lambda () #t))
         (hit-inv (lambda () (atomic-fxbox-fetch-add! woken 1 (memory-order relaxed)) #t))
         (last4 '()))
    (let lp ((i 0))
      (when (fx< i n)
        (let* ((hit? (fx< i 4))
               (dem  (if hit? hit-dem (vector-ref fkey-pool (fxand i 4095))))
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
           (rss1 (host-process-rss-kb))
           (bytes-per-actor (quotient (* (max 0 (- rss1 rss0)) 1024) n))
           (min-ep (registry-min-parked-epoch reg))
           (t-ret0 (now-s)))
      (let-values (((decs immune-n mode) (registry-invalidate-facts-fast! reg '("fact-retract-target") #f)))
        (let ((ret-us (* (- (now-s) t-ret0) 1000000.0)))
          (displayln label " | count=" n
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

(def (bench-striped-4lane-pooled-kv-slab-mtls!)
  (let* ((expire (+ (current-time-seconds) 3600))
         (rks (make-memory-keystore %pass))
         (rdid (Keystore-generate-key! rks))
         (rcap (open-capability-context ":memory:" rks))
         (lanes 4)
         (n-slabs 256)
         (slab-sz 65536)
         (tot-mb (/ (exact->inexact (fx* n-slabs slab-sz)) 1048576.0))
         (payload (make-u8vector slab-sz #x5a)))
    (let-values (((_ck _cc c-did c-host) (%make-host rcap rdid expire))
                 ((_wk _wc w-did w-host) (%make-host rcap rdid expire)))
      (let* ((w-ah (ensemble-host-actor-host w-host))
             (w-addr (ensemble-host-listen! w-host (InetAddress localhost4 0)))
             (d-addrs (ensemble-host-listen-data! w-host (InetAddress localhost4 0) lanes))
             (rdy (make-completion 's4-rdy))
             (warm-done (make-completion 's4-warm))
             (safe-done (make-completion 's4-safe))
             (zc-done (make-completion 's4-zc)))
        (dynamic-wind
          void
          (lambda ()
            (spawn/name 'bench-s4-sink
              (lambda ()
                (parameterize ((current-actor-host w-ah))
                  (ActorHost-register! w-ah "s4-sink")
                  (completion-try-post! rdy #t)
                  (let lp ((k 0))
                    (let ((m (thread-receive)))
                      (when (raw-slab-message? m)
                        (ensemble-host-recycle-rx-slab! w-host (raw-slab-bytes m)))
                      (let ((k1 (fx+ k 1)))
                        (cond
                         ((fx= k1 n-slabs) (completion-try-post! warm-done #t) (lp k1))
                         ((fx= k1 (fx* 2 n-slabs)) (completion-try-post! safe-done #t) (lp k1))
                         ((fx= k1 (fx* 3 n-slabs)) (completion-try-post! zc-done #t))
                         (else (lp k1)))))))))
            (completion-wait! rdy)
            (ensemble-host-connect! c-host w-did (list w-addr))
            (ensemble-host-connect-data! c-host w-did d-addrs)
            ;; Warm TX/RX lock-free slab pools (16 MiB)
            (let lp ((i 0))
              (when (fx< i n-slabs)
                (ensemble-host-send-raw-slab! c-host w-did "s4-sink" "delta-kv" 1 i payload)
                (lp (fx+ i 1))))
            (completion-wait! warm-done)
            ;; 1. Mutation-safe pooled TX + pooled RX across 4 parallel TLS 1.3 data lanes (0 alloc!)
            (let ((ts0 (now-s)))
              (let lp ((i 0))
                (when (fx< i n-slabs)
                  (ensemble-host-send-raw-slab! c-host w-did "s4-sink" "delta-kv" 2 i payload)
                  (lp (fx+ i 1))))
              (completion-wait! safe-done)
              (let* ((dt-safe (max 1e-6 (- (now-s) ts0)))
                     ;; 2. Zero-copy immutable `raw-parts` TX + pooled RX across 4 parallel TLS 1.3 lanes
                     (tz0 (now-s)))
                (let lp ((i 0))
                  (when (fx< i n-slabs)
                    (ensemble-host-send-raw-slab! c-host w-did "s4-sink" "delta-kv" 3 i payload zero-copy?: #t)
                    (lp (fx+ i 1))))
                (completion-wait! zc-done)
                (let* ((dt-zc (max 1e-6 (- (now-s) tz0)))
                       (cst (ensemble-host-stats c-host))
                       (wst (ensemble-host-stats w-host))
                       (txp (%al cst 'tx-pool '()))
                       (rxp (%al wst 'rx-pool '())))
                  (displayln "BENCH_STRIPED_4LANE_16MB | lanes=" lanes
                             " slabs=" n-slabs
                             " total_mb=" (%fmt1 tot-mb)
                             " safe_pooled_ms=" (%fmt1 (* dt-safe 1000.0))
                             " safe_pooled_mb_s=" (%fmt1 (/ tot-mb dt-safe))
                             " zc_ms=" (%fmt1 (* dt-zc 1000.0))
                             " zc_mb_s=" (%fmt1 (/ tot-mb dt-zc))
                             " data_lane_sends=" (%al cst 'data-lane-sends 0)
                             " tx_pool_hits=" (%al txp 'hits 0)
                             " rx_pool_hits=" (%al rxp 'hits 0)
                             " rx_raw_direct=" (%al wst 'rx-raw-direct 0)
                             " rx_reads=" (%al wst 'rx-reads 0))))))
          (lambda ()
            (with-catch void (lambda () (ensemble-host-close! c-host)))
            (with-catch void (lambda () (ensemble-host-close! w-host)))))))))

(def (bench-fast-rpc-vs-serde-mtls!)
  (let* ((expire (+ (current-time-seconds) 3600))
         (rks (make-memory-keystore %pass))
         (rdid (Keystore-generate-key! rks))
         (rcap (open-capability-context ":memory:" rks))
         (n-frames 4096))
    (let-values (((_ck _cc c-did c-host) (%make-host rcap rdid expire))
                 ((_wk _wc w-did w-host) (%make-host rcap rdid expire)))
      (let* ((c-ah (ensemble-host-actor-host c-host))
             (w-ah (ensemble-host-actor-host w-host))
             (w-addr (ensemble-host-listen! w-host (InetAddress localhost4 0)))
             (rdy (make-completion 'fr-rdy))
             (serde-done (make-completion 'fr-serde))
             (frpc-done (make-completion 'fr-bit30)))
        (dynamic-wind void
          (lambda ()
            (spawn/name 'bench-frpc-sink
              (lambda ()
                (parameterize ((current-actor-host w-ah))
                  (ActorHost-register! w-ah "fr-sink")
                  (completion-try-post! rdy #t)
                  (let lp ((ks 0) (kf 0))
                    (let ((m (thread-receive)))
                      (if (fast-rpc-message? m)
                        (let ((kf1 (fx+ kf 1)))
                          (if (fx= kf1 n-frames) (completion-try-post! frpc-done #t) (lp ks kf1)))
                        (let ((ks1 (fx+ ks 1)))
                          (when (fx= ks1 n-frames) (completion-try-post! serde-done #t))
                          (lp ks1 kf))))))))
            (completion-wait! rdy)
            (ensemble-host-connect! c-host w-did (list w-addr))
            ;; 1. Generic `:std/actor/serde` Envelope burst (4096 frames) in fresh thread
            (let* ((b0 (%al (ensemble-host-stats c-host) 'bytes-sent 0))
                   (ts0 (now-s))
                   (th (spawn/name 'bench-serde-tx
                         (lambda ()
                           (parameterize ((current-actor-host c-ah))
                             (let ((src  (Handle c-did "fr-tx"))
                                   (dest (Handle w-did "fr-sink")))
                               (let lp ((i 0))
                                 (when (fx< i n-frames)
                                   (ActorHost-send! c-ah
                                     (Envelope source: src dest: dest
                                               message: (vector 'step-ping i (fx* i 2) (fx* i 3))
                                               protocol: %proto-bench continue: #f options: #f))
                                   (lp (fx+ i 1))))))))))
              (thread-join! th)
              (completion-wait! serde-done)
              (let* ((dt-serde (max 1e-6 (- (now-s) ts0)))
                     (b-serde (- (%al (ensemble-host-stats c-host) 'bytes-sent 0) b0))
                     ;; 2. Bit-30 Typed Binary Fast-Lane RPC burst (4096 frames)
                     (b1 (%al (ensemble-host-stats c-host) 'bytes-sent 0))
                     (tf0 (now-s)))
                (let lp ((i 0))
                  (when (fx< i n-frames)
                    (ensemble-host-send-fast-rpc!
                      c-host w-did (encode-fast-rpc-step-ping "fr-sink" i (fx* i 2) (fx* i 3)))
                    (lp (fx+ i 1))))
                (completion-wait! frpc-done)
                (let* ((dt-frpc (max 1e-6 (- (now-s) tf0)))
                       (b-frpc (- (%al (ensemble-host-stats c-host) 'bytes-sent 0) b1))
                       (fps-s (/ (exact->inexact n-frames) dt-serde))
                       (fps-f (/ (exact->inexact n-frames) dt-frpc)))
                  (displayln "BENCH_FAST_RPC_VS_SERDE | frames=" n-frames
                             " serde_ms=" (%fmt1 (* dt-serde 1000.0))
                             " serde_fps=" (%fmt1 fps-s)
                             " serde_bytes=" b-serde
                             " bit30_ms=" (%fmt1 (* dt-frpc 1000.0))
                             " bit30_fps=" (%fmt1 fps-f)
                             " bit30_bytes=" b-frpc
                             " speedup_x=" (%fmt1 (/ fps-f (max 1.0 fps-s)))
                             " wire_shrink_x=" (%fmt1 (/ (exact->inexact b-serde) (max 1.0 (exact->inexact b-frpc)))))))))
          (lambda ()
            (with-catch void (lambda () (ensemble-host-close! c-host)))
            (with-catch void (lambda () (ensemble-host-close! w-host)))))))))

(def (bench-same-host-shm-zero-copy-mtls!)
  (let* ((expire (+ (current-time-seconds) 3600))
         (rks (make-memory-keystore %pass))
         (rdid (Keystore-generate-key! rks))
         (rcap (open-capability-context ":memory:" rks))
         (n-slabs 256)
         (slab-sz 262144) ;; 256 KiB page-aligned off-heap slabs -> 64 MiB total!
         (tot-gb (/ (exact->inexact (fx* n-slabs slab-sz)) 1073741824.0))
         (shm-path (string-append "/tmp/kont-shm-bench-" (number->string (getpid)) ".ring"))
         (prod-ring (open-shm-slab-ring! shm-path region-id: 7 n-slots: 256 slot-bytes: slab-sz create?: #t))
         (cons-ring (open-shm-slab-ring! shm-path create?: #f)))
    (let-values (((_ck _cc c-did c-host) (%make-host rcap rdid expire))
                 ((_wk _wc w-did w-host) (%make-host rcap rdid expire)))
      (let* ((w-ah (ensemble-host-actor-host w-host))
             (w-addr (ensemble-host-listen! w-host (InetAddress localhost4 0)))
             (rdy (make-completion 'sh-rdy))
             (d1 (make-completion 'sh-d1))
             (d2 (make-completion 'sh-d2))
             (aud-ok (make-atomic-fxbox 0))
             (scr (make-u64vector 2)))
        (dynamic-wind void
          (lambda ()
            (spawn/name 'bench-shm-sink
              (lambda ()
                (parameterize ((current-actor-host w-ah))
                  (ActorHost-register! w-ah "sh-sink")
                  (completion-try-post! rdy #t)
                  (let lp ((k 0))
                    (let ((m (thread-receive)))
                      (when (and (fast-rpc-message? m)
                                 (fx= (fast-rpc-opcode m) +frpc-op-shm-slab-desc+))
                        (let ((audit? (fx>= k n-slabs)))
                          (let-values (((ok? _v)
                                        (shm-ring-with-pinned-desc
                                          cons-ring (fast-rpc-payload m)
                                          (lambda (_r _sl _ep blen) blen)
                                          audit-0ulp?: audit? auto-recycle?: #t)))
                            (when ok? (atomic-fxbox-fetch-add! aud-ok 1 (memory-order relaxed))))
                          (let ((k1 (fx+ k 1)))
                            (cond
                             ((fx= k1 n-slabs) (completion-try-post! d1 #t) (lp k1))
                             ((fx= k1 (fx* 2 n-slabs)) (completion-try-post! d2 #t))
                             (else (lp k1)))))))))))
            (completion-wait! rdy)
            (ensemble-host-connect! c-host w-did (list w-addr))
            ;; Pre-populate all 256 x 256 KiB pages once (resident off-heap C11/Metal arena pages)
            ;; then recycle so page faults don't distort steady-state zero-copy measurement.
            (let lp ((i 0))
              (when (fx< i n-slabs)
                (shm-ring-publish-pattern! prod-ring #x5a slab-sz stream-id: 0 block-idx: i
                                           audit-0ulp?: #f scratch: scr)
                (lp (fx+ i 1))))
            (shm-ring-reclaim-unpinned! prod-ring)
            ;; 1. Pure off-heap zero-copy handoff (256 x 256 KiB = 64 MiB resident + 40B Bit-30 mTLS desc)
            (let ((b0 (%al (ensemble-host-stats c-host) 'bytes-sent 0))
                  (t0 (now-s)))
              (let lp ((i 0))
                (when (fx< i n-slabs)
                  (let-values (((sl ep) (shm-ring-acquire-write! prod-ring scr)))
                    (shm-ring-seal-raw-and-notify!
                      prod-ring c-host w-did "sh-sink" (:- sl :fixnum) ep slab-sz
                      stream-id: 1 block-idx: i audit-0ulp?: #f scratch: scr))
                  (lp (fx+ i 1))))
              (completion-wait! d1)
              (let* ((dt-zc (max 1e-6 (- (now-s) t0)))
                     (wire-b (- (%al (ensemble-host-stats c-host) 'bytes-sent 0) b0))
                     ;; 2. Full off-heap fill (64 MiB memset) + double C11 FNV-64 Audit0ULP + mTLS desc
                     (t1 (now-s)))
                (let lp ((i 0))
                  (when (fx< i n-slabs)
                    (shm-ring-publish-pattern-and-notify!
                      prod-ring c-host w-did "sh-sink" (fxand i #xff) slab-sz
                      stream-id: 2 block-idx: i audit-0ulp?: #t scratch: scr)
                    (lp (fx+ i 1))))
                (completion-wait! d2)
                (let* ((dt-aud (max 1e-6 (- (now-s) t1)))
                       (st (shm-ring-stats prod-ring)))
                  (displayln "BENCH_SAME_HOST_SHM_64MB | slabs=" n-slabs
                             " slab_kb=" (quotient slab-sz 1024)
                             " hw_crc32c=" (if (shm-ring-digest-hw?) 1 0)
                             " wire_bytes=" wire-b
                             " zc_desc_ms=" (%fmt1 (* dt-zc 1000.0))
                             " zc_eff_gb_s=" (%fmt1 (/ tot-gb dt-zc))
                             " fill_audit0ulp_ms=" (%fmt1 (* dt-aud 1000.0))
                             " fill_audit0ulp_gb_s=" (%fmt1 (/ tot-gb dt-aud))
                             " ok=" (atomic-fxbox-ref aud-ok (memory-order acquire))
                             " recycled=" (%al st 'recycled 0)
                             " pins=" (%al st 'total-pins -1))))))
          (lambda ()
            (with-catch void (lambda () (ensemble-host-close! c-host)))
            (with-catch void (lambda () (ensemble-host-close! w-host)))
            (with-catch void (lambda () (close-shm-slab-ring! cons-ring unlink?: #f)))
            (with-catch void (lambda () (close-shm-slab-ring! prod-ring unlink?: #t)))))))))

(def (%gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))

(def (bench-shm-batch-64mb!)
  (let* ((expire (+ (current-time-seconds) 3600))
         (rks (make-memory-keystore %pass)) (rdid (Keystore-generate-key! rks))
         (rcap (open-capability-context ":memory:" rks))
         (nb 4) (bsz 64) (ns (fx* nb bsz)) (ssz 262144)
         (tgb (/ (exact->inexact (fx* ns ssz)) 1073741824.0))
         (p (string-append "/tmp/kont-shmb-bench-" (number->string (getpid)) ".ring"))
         (pr (open-shm-slab-ring! p region-id: 8 n-slots: ns slot-bytes: ssz create?: #t))
         (cr (open-shm-slab-ring! p create?: #f))
         (u64 (make-u64vector (fx* bsz 4))))
    (let-values (((_ck _cc _cd ch) (%make-host rcap rdid expire))
                 ((_wk _wc wd wh) (%make-host rcap rdid expire)))
      (let* ((wah (ensemble-host-actor-host wh)) (wa (ensemble-host-listen! wh (InetAddress localhost4 0)))
             (rdy (make-completion 'sb-rdy)) (d1 (make-completion 'sb-d1)) (d2 (make-completion 'sb-d2))
             (ok-b (make-atomic-fxbox 0)))
        (dynamic-wind void
          (lambda ()
            (spawn/name 'bench-shmb-sink
              (lambda ()
                (parameterize ((current-actor-host wah))
                  (ActorHost-register! wah "sb-sink") (completion-try-post! rdy #t)
                  (let lp ((k 0))
                    (let ((m (thread-receive)))
                      (when (and (fast-rpc-message? m) (fx= (fast-rpc-opcode m) +frpc-op-shm-slab-desc-batch+))
                        (atomic-fxbox-fetch-add! ok-b
                          (shm-ring-consume-batch! cr (fast-rpc-payload m) audit-0ulp?: (fx>= k nb) auto-recycle?: #t)
                          (memory-order relaxed))
                        (let ((k1 (fx+ k 1)))
                          (cond ((fx= k1 nb) (completion-try-post! d1 #t) (lp k1))
                                ((fx= k1 (fx* 2 nb)) (completion-try-post! d2 #t))
                                (else (lp k1))))))))))
            (completion-wait! rdy) (ensemble-host-connect! ch wd (list wa))
            (do ((b 0 (fx+ b 1))) ((fx= b nb))
              (shm-ring-fill-seal-batch! pr bsz #x5a ssz stream-id: 0 audit-0ulp?: #f out-u64: u64))
            (shm-ring-reclaim-unpinned! pr)
            (let ((b0 (%al (ensemble-host-stats ch) 'bytes-sent 0)) (g0 (%gc-count)) (t0 (now-s)))
              (do ((b 0 (fx+ b 1))) ((fx= b nb))
                (shm-ring-seal-raw-batch-and-notify! pr ch wd "sb-sink" bsz ssz
                  stream-id: 1 base-block-idx: (fx* b bsz) audit-0ulp?: #f out-u64: u64))
              (completion-wait! d1)
              (let* ((dt-zc (max 1e-6 (- (now-s) t0))) (gc-zc (- (%gc-count) g0))
                     (wb (- (%al (ensemble-host-stats ch) 'bytes-sent 0) b0)) (t1 (now-s)))
                (do ((b 0 (fx+ b 1))) ((fx= b nb))
                  (shm-ring-fill-batch-and-notify! pr ch wd "sb-sink" bsz (fx* b 17) ssz
                    stream-id: 2 base-block-idx: (fx* b bsz) audit-0ulp?: #t out-u64: u64))
                (completion-wait! d2)
                (let ((dt-a (max 1e-6 (- (now-s) t1))) (st (shm-ring-stats pr)))
                  (displayln "BENCH_SHM_BATCH_64MB | frames=" nb " batch=" bsz " wire_bytes=" wb
                             " gc_zc=" gc-zc " zc_ms=" (%fmt1 (* dt-zc 1000.0))
                             " zc_eff_gb_s=" (%fmt1 (/ tgb dt-zc))
                             " fill_audit0ulp_ms=" (%fmt1 (* dt-a 1000.0))
                             " fill_audit0ulp_gb_s=" (%fmt1 (/ tgb dt-a))
                             " ok=" (atomic-fxbox-ref ok-b (memory-order acquire))
                             " pins=" (%al st 'total-pins -1))))))
          (lambda ()
            (for-each (lambda (f) (with-catch void f))
              (list (lambda () (ensemble-host-close! ch)) (lambda () (ensemble-host-close! wh))
                    (lambda () (close-shm-slab-ring! cr unlink?: #f))
                    (lambda () (close-shm-slab-ring! pr unlink?: #t))))))))))

(def (bench-offheap-h8-64mb!)
  (let* ((nl 4) (nb 4) (bsz 64) (ns (fx* nb bsz)) (ssz 262144)
         (tgb (/ (exact->inexact (fx* ns ssz)) 1073741824.0))
         (sp (string-append "/tmp/kont-h8s-bench-" (number->string (getpid)) ".ring"))
         (dp (string-append "/tmp/kont-h8d-bench-" (number->string (getpid)) ".ring"))
         (sr (open-shm-slab-ring! sp region-id: 91 n-slots: ns slot-bytes: ssz create?: #t))
         (dr (open-shm-slab-ring! dp region-id: 92 n-slots: ns slot-bytes: ssz create?: #t))
         (key (make-offheap-session-key #x7e))
         (recs (vector-map (lambda (_) (make-u64vector (fx* bsz 4))) (make-vector nb #f))))
    (def (run-mode aead? aud?)
      (let ((srv (open-offheap-data-server! dr lanes: nl key32: key
                                            require-aead?: aead? require-0ulp?: aud? auto-recycle-rx?: #t))
            (cli #f))
        (dynamic-wind void
          (lambda ()
            (set! cli (connect-offheap-data-client! sr (offheap-server-ports srv) key32: key
                                                    use-aead?: aead? compute-0ulp?: aud?))
            (do ((b 0 (fx+ b 1))) ((fx= b nb))
              (shm-ring-acquire-seal-raw-batch! sr bsz ssz stream-id: 1
                base-block-idx: (fx* b bsz) audit-0ulp?: aud? out-u64: (vector-ref recs b)))
            (let ((g0 (%gc-count)) (t0 (now-s)))
              (do ((b 0 (fx+ b 1))) ((fx= b nb))
                (offheap-client-send-batch! cli bsz (vector-ref recs b) stream-id: 1 auto-recycle?: #t))
              (offheap-client-flush! cli timeout-ms: 15000)
              (offheap-server-wait-recv! srv ns timeout-ms: 15000)
              (values (max 1e-6 (- (now-s) t0)) (- (%gc-count) g0) (offheap-server-stats srv))))
          (lambda ()
            (when cli (with-catch void (lambda () (close-offheap-data-client! cli))))
            (with-catch void (lambda () (close-offheap-data-server! srv)))))))
    (dynamic-wind void
      (lambda ()
        (do ((b 0 (fx+ b 1))) ((fx= b nb))
          (shm-ring-fill-seal-batch! sr bsz #x33 ssz audit-0ulp?: #f out-u64: (vector-ref recs b))
          (shm-ring-fill-seal-batch! dr bsz #x00 ssz audit-0ulp?: #f out-u64: (vector-ref recs b)))
        (shm-ring-reclaim-unpinned! sr) (shm-ring-reclaim-unpinned! dr)
        (let-values (((dt-a0 gc-a0 s-a0) (run-mode #t #t))
                     ((dt-ae gc-ae s-ae) (run-mode #t #f))
                     ((dt-rw gc-rw s-rw) (run-mode #f #f)))
          (displayln "BENCH_OFFHEAP_H8_64MB | lanes=" nl " slabs=" ns
                     " aead_0ulp_ms=" (%fmt1 (* dt-a0 1000.0)) " aead_0ulp_gb_s=" (%fmt1 (/ tgb dt-a0))
                     " aead_ms=" (%fmt1 (* dt-ae 1000.0)) " aead_gb_s=" (%fmt1 (/ tgb dt-ae))
                     " raw_ms=" (%fmt1 (* dt-rw 1000.0)) " raw_gb_s=" (%fmt1 (/ tgb dt-rw))
                     " gc=" (+ gc-a0 gc-ae gc-rw)
                     " auth_err=" (+ (%al s-a0 'auth-failures 0) (%al s-ae 'auth-failures 0))
                     " dig_err=" (%al s-a0 'digest-failures 0)
                     " recv_ok=" (and (= (%al s-a0 'recv-slabs 0) ns)
                                      (= (%al s-ae 'recv-slabs 0) ns)
                                      (= (%al s-rw 'recv-slabs 0) ns))
                     " pins=" (+ (%al (shm-ring-stats sr) 'total-pins -1)
                                 (%al (shm-ring-stats dr) 'total-pins -1)))))
      (lambda ()
        (with-catch void (lambda () (close-shm-slab-ring! sr unlink?: #t)))
        (with-catch void (lambda () (close-shm-slab-ring! dr unlink?: #t)))))))

(def (main . _args)
  (let* ((env-n (getenv "KONTINUUM_BENCH_ACTORS" #f))
         (scale-n (or (and env-n (string->number env-n)) 1000000)))
    (bench-mtls-wire-coalescing!)
    (bench-fast-rpc-vs-serde-mtls!)
    (bench-raw-kv-slab-mtls!)
    (bench-striped-4lane-pooled-kv-slab-mtls!)
    (bench-same-host-shm-zero-copy-mtls!)
    (bench-shm-batch-64mb!)
    (bench-offheap-h8-64mb!)
    (bench-waitfree-topic-fanout!)
    (bench-skewed-ws-deque-vs-static!)
    (bench-tristate-branch-actors! 100000 "BENCH_100K_TRISTATE_ACTORS")
    (bench-tristate-branch-actors! scale-n "BENCH_1M_TRISTATE_ACTORS")
    (displayln "ACTOR_ZERO_BUBBLE_BENCH_OK")))
