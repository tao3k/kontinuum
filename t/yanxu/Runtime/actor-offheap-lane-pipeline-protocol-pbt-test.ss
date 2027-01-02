;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/t/yanxu/Runtime/actor-offheap-lane-pipeline-protocol-pbt-test`
;;; Feature:   ActorOffheapLanePipelineProtocol
;;;
;;; Fast zero-GPU declarative PBT, O(1) complexity, microbenchmark, and
;;; adversarial multi-Actor verification suite for:
;;;   - Repo-wide zero-condvar offheap TCP striped transport
;;;     (`runtime/emmu-kv/offheap-tcp-wire.ss`,
;;;      `runtime/emmu-kv/offheap-tcp-server.ss`,
;;;      `runtime/emmu-kv/offheap-tcp-lane.ss`) with persistent native
;;;     `spawn-actor` RX & TX lanes, lock-free packed admission, and 4-step
;;;     Drain-Before-Stop close.
;;;   - Native `spawn-actor` serving-plane pipelines
;;;     (`server/scheduler-plane/dual-slot-pipeline.ss`,
;;;      `server/scheduler-plane/pareto-kdt-governor.ss`,
;;;      `runtime/emmu-kv/features/kv-tiering-projection/moe-strata-cache.ss`).

(import :std/test
        :gerbil/runtime/thread
        :std/os/pid
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/actor
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/std/lease/shm-slab-engine
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-wire
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-server
        :tao3k/kontinuum/runtime/emmu-kv/offheap-tcp-lane
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache)

(export actor-offheap-lane-pipeline-protocol-spec-pbt-test
        actor-offheap-lane-pipeline-protocol-adversarial-test)

(def *naolp-seq* (make-atomic-fxbox 0))
(def *naolp-cleanup* '())

(def (%naolp-ring-path tag)
  (let ((n (atomic-fxbox-fetch-add! *naolp-seq* 1 (memory-order relaxed))))
    (string-append "/tmp/kont-naolp-" tag "-"
                   (number->string (getpid)) "-"
                   (number->string n) ".shm")))

(def (%naolp-key (seed : :fixnum))
  (let ((k (make-u8vector 32 0)))
    (let lp ((i 0))
      (when (fx< i 32)
        (u8vector-set! k i (fxand (fx+ seed (fx* i 17)) #xff))
        (lp (fx+ i 1))))
    k))

(def (%naolp-al al key default)
  (let ((p (assq key al)))
    (if p (cdr p) default)))

(def (%naolp-cleanup-all!)
  (for-each
    (lambda (rec)
      (let ((cli   (vector-ref rec 0))
            (srv   (vector-ref rec 1))
            (sring (vector-ref rec 2))
            (dring (vector-ref rec 3)))
        (when cli   (with-catch void (lambda () (close-tcp-data-client! cli))))
        (when srv   (with-catch void (lambda () (close-tcp-data-server! srv))))
        (when sring (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t))))
        (when dring (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t))))))
    *naolp-cleanup*)
  (set! *naolp-cleanup* '()))

(define-algorithm-spec ActorOffheapLanePipelineSpec. [AlgorithmVerificationSpec.]
  (engine: OffheapTcpLaneEngine.)
  (feature: 'emmu-kv-offheap-tcp-lane)
  (properties
    (property "persistent-tx-rx-actor-striped-aead-roundtrip-exact" (spec)
      (trials: 6)
      (seed: 78001)
      ((lanes (gen-fixnum-range 1 4))
       (n-slabs (gen-fixnum-range 2 8)))
      (let* ((sp (%naolp-ring-path "rt-src"))
             (dp (%naolp-ring-path "rt-dst"))
             (key (%naolp-key (fx+ 11 lanes)))
             (sring (open-shm-slab-ring! sp region-id: 301 n-slots: 16 slot-bytes: 4096 create?: #t))
             (dring (open-shm-slab-ring! dp region-id: 302 n-slots: 16 slot-bytes: 4096 create?: #t))
             (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" lanes key #t #t #t))
             (cli (connect-tcp-data-client! (shm-slab-ring-ptr sring) (tcp-server-ports srv) "127.0.0.1" key #t #t)))
        (unwind-protect
          (let* ((u64 (shm-ring-fill-seal-batch! sring n-slabs 7 4096 stream-id: 9 audit-0ulp?: #t))
                 (sent (tcp-client-send-batch! cli n-slabs u64 9 +shm-unpin-recycle+))
                 (fl-ok (tcp-client-flush! cli 5000))
                 (rx-ok (tcp-server-wait-recv! srv n-slabs 5000))
                 (cs (tcp-client-stats cli))
                 (ss (tcp-server-stats srv)))
            (and (fx= sent n-slabs)
                 fl-ok
                 rx-ok
                 (fx= (tcp-client-in-flight cli) 0)
                 (fx= (%naolp-al cs 'sent-slabs -1) n-slabs)
                 (fx= (%naolp-al cs 'unpinned-slabs -1) n-slabs)
                 (fx= (%naolp-al cs 'tx-errors -1) 0)
                 (fx= (%naolp-al ss 'recv-slabs -1) n-slabs)
                 (fx= (%naolp-al ss 'auth-failures -1) 0)
                 (fx= (%naolp-al ss 'digest-failures -1) 0)
                 (fx= (%naolp-al ss 'io-errors -1) 0)))
          (begin
            (with-catch void (lambda () (close-tcp-data-client! cli)))
            (with-catch void (lambda () (close-tcp-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))

    (property "packed-admission-drain-before-stop-rejects-post-close" (spec)
      (trials: 6)
      (seed: 78002)
      ((lanes (gen-fixnum-range 1 4)))
      (let* ((sp (%naolp-ring-path "cls-src"))
             (dp (%naolp-ring-path "cls-dst"))
             (key (%naolp-key (fx+ 53 lanes)))
             (sring (open-shm-slab-ring! sp region-id: 303 n-slots: 8 slot-bytes: 4096 create?: #t))
             (dring (open-shm-slab-ring! dp region-id: 304 n-slots: 8 slot-bytes: 4096 create?: #t))
             (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" lanes key #t #t #t))
             (cli (connect-tcp-data-client! (shm-slab-ring-ptr sring) (tcp-server-ports srv) "127.0.0.1" key #t #t)))
        (unwind-protect
          (let ((u64 (shm-ring-fill-seal-batch! sring 2 13 4096 stream-id: 4 audit-0ulp?: #t)))
            (close-tcp-data-client! cli)
            (close-tcp-data-client! cli)
            (close-tcp-data-server! srv)
            (close-tcp-data-server! srv)
            (let ((post-send (tcp-client-send-batch! cli 2 u64 4 +shm-unpin-recycle+))
                  (post-fl   (tcp-client-flush! cli 50))
                  (post-wait (tcp-server-wait-recv! srv 1 50)))
              (and (tcp-data-client-closed? cli)
                   (tcp-data-server-closed? srv)
                   (fx= (tcp-client-in-flight cli) 0)
                   (fx= post-send 0)
                   (not post-fl)
                   (not post-wait))))
          (begin
            (with-catch void (lambda () (close-tcp-data-client! cli)))
            (with-catch void (lambda () (close-tcp-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))

    (property "dual-slot-direct-reply-pair-gather-alternates-disjoint-slots" (spec)
      (trials: 8)
      (seed: 78003)
      ((n-steps (gen-fixnum-range 1 12)))
      (let ((p (start-dual-slot-actors! (create-dual-slot-pipeline))))
        (unwind-protect
          (let ((res (dual-slot-run-overlapped-waves!
                       p n-steps
                       (lambda (slot idx) (cons slot idx))
                       (lambda (slot payload) (list 'gpu slot (car payload) (cdr payload)))
                       (lambda (slot out) (cons slot out)))))
            (and (fx= (length res) n-steps)
                 (fx= (dual-slot-pipeline-slot-state p 0) +SLOT-IDLE+)
                 (fx= (dual-slot-pipeline-slot-state p 1) +SLOT-IDLE+)
                 (fx= (dual-slot-pipeline-gpu-owner p) -1)
                 (let chk ((xs res) (k 0))
                   (if (null? xs)
                     #t
                     (let ((r (car xs))
                           (exp-s (fxand k 1)))
                       (and (fx= (car r) exp-s)
                            (eq? (cadr r) 'gpu)
                            (fx= (caddr r) exp-s)
                            (fx= (cadddr r) exp-s)
                            (fx= (car (cddddr r)) k)
                            (chk (cdr xs) (fx+ k 1))))))))
          (begin
            (dual-slot-pipeline-close! p)
            (stop-dual-slot-actors! p))))))

  (complexity
    (law "zero-condvar-client-and-server-stats-O1" (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (let* ((sp (%naolp-ring-path "cplx-src"))
               (dp (%naolp-ring-path "cplx-dst"))
               (key (%naolp-key 71))
               (sring (open-shm-slab-ring! sp region-id: 305 n-slots: 4 slot-bytes: 4096 create?: #t))
               (dring (open-shm-slab-ring! dp region-id: 306 n-slots: 4 slot-bytes: 4096 create?: #t))
               (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" 2 key #t #t #t))
               (cli (connect-tcp-data-client! (shm-slab-ring-ptr sring) (tcp-server-ports srv) "127.0.0.1" key #t #t)))
          (set! *naolp-cleanup* (cons (vector cli srv sring dring) *naolp-cleanup*))
          (let lp ((i 0))
            (when (fx< i n)
              (let retry ()
                (let* ((cur  (:- (struct-atomic-ref tcp-data-server srv recv-slabs relaxed) :fixnum))
                       (prev (:- (struct-atomic-cas! tcp-data-server srv recv-slabs cur (fx+ cur 1) relaxed) :fixnum)))
                  (unless (fx= prev cur) (retry))))
              (lp (fx+ i 1))))
          (cons srv cli)))
      (op: (pair _n)
        (let ((srv (car pair))
              (cli (cdr pair)))
          (let lp ((k 0) (acc 0))
            (if (fx>= k 200)
              acc
              (let ((ss (tcp-server-stats srv))
                    (cs (tcp-client-stats cli)))
                (lp (fx+ k 1)
                    (fx+ acc
                         (%naolp-al ss 'recv-slabs 0)
                         (%naolp-al cs 'in-flight 0))))))))))

  (benchmarks
    (benchmark "persistent-actor-four-lane-aead-batch-hot" (spec)
      (iters: 12)
      (warmup: 3)
      (samples: 3)
      (setup: ()
        (let* ((sp (%naolp-ring-path "bench-src"))
               (dp (%naolp-ring-path "bench-dst"))
               (key (%naolp-key 91))
               (sring (open-shm-slab-ring! sp region-id: 307 n-slots: 8 slot-bytes: 16384 create?: #t))
               (dring (open-shm-slab-ring! dp region-id: 308 n-slots: 8 slot-bytes: 16384 create?: #t))
               (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" 4 key #t #t #t))
               (cli (connect-tcp-data-client! (shm-slab-ring-ptr sring) (tcp-server-ports srv) "127.0.0.1" key #t #t)))
          (set! *naolp-cleanup* (cons (vector cli srv sring dring) *naolp-cleanup*))
          (vector sring srv cli (box 0))))
      (op: (env)
        (let* ((sring (vector-ref env 0))
               (srv   (vector-ref env 1))
               (cli   (vector-ref env 2))
               (tot-b (vector-ref env 3))
               (u64   (shm-ring-fill-seal-batch! sring 4 29 16384 stream-id: 6 audit-0ulp?: #t)))
          (tcp-client-send-batch! cli 4 u64 6 +shm-unpin-recycle+)
          (tcp-client-flush! cli 5000)
          (set-box! tot-b (fx+ (unbox tot-b) 4))
          (tcp-server-wait-recv! srv (unbox tot-b) 5000))))

    (benchmark "dual-slot-direct-reply-pair-gather-overlapped-steps" (spec)
      (iters: 30)
      (warmup: 5)
      (samples: 3)
      (setup: ()
        (start-dual-slot-actors! (create-dual-slot-pipeline)))
      (op: (p)
        (dual-slot-run-overlapped-waves!
          p 8
          (lambda (_s idx) idx)
          (lambda (_s v) (fx+ v 1))
          (lambda (_s v) v))))))

(define-algorithm-test-suite actor-offheap-lane-pipeline-protocol-spec-pbt-test
  "Native Actor Off-Heap Lane & Serving-Plane Pipeline PBT/Complexity/Bench Suite"
  ActorOffheapLanePipelineSpec.)

(def actor-offheap-lane-pipeline-protocol-adversarial-test
  (test-suite "Native Actor Off-Heap Lane & Serving-Plane Adversarial Multi-Actor Suite"

    (test-case "multi-waiter zero-condvar RX broadcast & close wakes all concurrent waiters"
      (let* ((dp (%naolp-ring-path "adv-rx-dst"))
             (key (%naolp-key 101))
             (dring (open-shm-slab-ring! dp region-id: 309 n-slots: 4 slot-bytes: 4096 create?: #t))
             (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" 2 key #t #t #t)))
        (unwind-protect
          (let* ((c1 (make-completion 'w1))
                 (c2 (make-completion 'w2))
                 (t1 (spawn-actor
                       (lambda ()
                         (actor-local-state)
                         (completion-try-post! c1 (tcp-server-wait-recv! srv 5 5000)))
                       '() 'adv-rx-w1 #f))
                 (t2 (spawn-actor
                       (lambda ()
                         (actor-local-state)
                         (completion-try-post! c2 (tcp-server-wait-recv! srv 5 5000)))
                       '() 'adv-rx-w2 #f)))
            (thread-yield!)
            (close-tcp-data-server! srv)
            (check (completion-wait! c1) => #f)
            (check (completion-wait! c2) => #f)
            (thread-join! t1 2.0)
            (thread-join! t2 2.0))
          (begin
            (with-catch void (lambda () (close-tcp-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))

    (test-case "concurrent client batches racing Drain-Before-Stop close never deadlock or leak pins"
      (let* ((sp (%naolp-ring-path "adv-tx-src"))
             (dp (%naolp-ring-path "adv-tx-dst"))
             (key (%naolp-key 109))
             (sring (open-shm-slab-ring! sp region-id: 310 n-slots: 32 slot-bytes: 4096 create?: #t))
             (dring (open-shm-slab-ring! dp region-id: 311 n-slots: 32 slot-bytes: 4096 create?: #t))
             (srv (open-tcp-data-server! (shm-slab-ring-ptr dring) "127.0.0.1" 4 key #t #t #t))
             (cli (connect-tcp-data-client! (shm-slab-ring-ptr sring) (tcp-server-ports srv) "127.0.0.1" key #t #t)))
        (unwind-protect
          (let* ((u64 (shm-ring-fill-seal-batch! sring 8 31 4096 stream-id: 12 audit-0ulp?: #t))
                 (done-b (make-completion 'adv-tx-senders))
                 (rem (make-atomic-fxbox 4))
                 (senders
                  (let lp ((i 0) (acc '()))
                    (if (fx>= i 4)
                      acc
                      (lp (fx+ i 1)
                          (cons
                            (spawn-actor
                              (lambda ()
                                (actor-local-state)
                                (let blp ((k 0))
                                  (when (fx< k 6)
                                    (tcp-client-send-batch! cli 4 u64 12 +shm-unpin-only+)
                                    (blp (fx+ k 1))))
                                (when (fx<= (atomic-fxbox-fetch-add! rem -1 (memory-order acquire-release)) 1)
                                  (completion-try-post! done-b #t)))
                              '() (list 'adv-tx-sender i) #f)
                            acc))))))
            (thread-yield!)
            (close-tcp-data-client! cli)
            (completion-wait! done-b)
            (for-each (lambda (th) (thread-join! th 2.0)) senders)
            (check (tcp-data-client-closed? cli) => #t)
            (check (tcp-client-in-flight cli) => 0)
            (check (%naolp-al (shm-ring-stats sring) 'total-pins -1) => 0))
          (begin
            (with-catch void (lambda () (close-tcp-data-client! cli)))
            (with-catch void (lambda () (close-tcp-data-server! srv)))
            (with-catch void (lambda () (close-shm-slab-ring! sring unlink?: #t)))
            (with-catch void (lambda () (close-shm-slab-ring! dring unlink?: #t)))))))

    (test-case "native spawn-actor Pareto-KDT governor & MoE lookahead direct thread-send-fast! notify"
      (let* ((init-segs (vector (create-kdt-segment 206 8192 #t 1400)
                                (create-kdt-segment 206 8192 #t 2800)))
             (ktbl (start-pareto-kdt-governor! (create-pareto-kdt-table "metal" init-segs #t))))
        (unwind-protect
          (begin
            (check (governor-calibrate-segment! ktbl 0 207 4096 #t 120) => #t)
            (check (vector? (governor-snapshot ktbl)) => #t))
          (stop-pareto-kdt-governor! ktbl)))
      (let* ((mtbl (create-moe-strata-table 4 8 4096 32768 65536))
             (peer (spawn-moe-lookahead-actor! mtbl)))
        (unwind-protect
          (begin
            (moe-lookahead-prefetch-notify! peer 0 (vector 0 1))
            (let ((c (moe-lookahead-prefetch-async peer 1 (vector 2 3))))
              (check (fixnum? (completion-wait! c)) => #t)))
          (stop-moe-lookahead-actor! peer)))
      (%naolp-cleanup-all!))))
