;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout `Delta-KV` P/D Handoff, 4D `Stock` Credit Backpressure,
;;; `COLD-HIBERNATED` Tier Offload & `TimeoutHomeTakeover` Benchmark
;;; (`benchmarks/pd-credit-takeover-bench.ss`, ADR-0073 §3.9 Laws 2 & 6 / `REQ-ANIP-2/6/7`).

(import :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/concurrency/credit-stock)

(export main)

(def (%now-us) => :flonum
  (fl* (time->seconds (current-time)) 1000000.0))

(def (%fmt1 (x : :flonum)) => :string
  (let* ((scaled (inexact->exact (round (fl* x 10.0))))
         (whole  (quotient scaled 10))
         (frac   (abs (remainder scaled 10))))
    (string-append (number->string whole) "." (number->string frac))))

(def (%mk-hashes (n : :fixnum)) => :list
  (let lp ((i 0) (acc '()))
    => :list
    (if (fx>= i n) (reverse acc)
      (lp (fx+ i 1) (cons (string-append "kvblk-" (number->string i)) acc)))))

(def (%bench-delta-kv (total-blks : :fixnum) (warm-blks : :fixnum) (iters : :fixnum))
  (let* ((src (%mk-hashes total-blks))
         (warm (%mk-hashes warm-blks))
         (bpb 65536)
         (t0 (%now-us))
         (last-p (compute-delta-kv-plan src warm bpb)))
    (let lp ((i 1))
      (when (fx< i iters)
        (set! last-p (compute-delta-kv-plan src warm bpb))
        (lp (fx+ i 1))))
    (let* ((dt (fl- (%now-us) t0))
           (us-op (fl/ dt (exact->inexact iters)))
           (tot-kb (quotient (fx* total-blks bpb) 1024))
           (sent-kb (quotient (delta-kv-plan-bytes-to-stream last-p) 1024))
           (saved-pct (fl* (fl- 1.0 (delta-kv-plan-transfer-ratio last-p)) 100.0)))
      (display (string-append
                 "DELTA-KV L=" (number->string total-blks)
                 " warm=" (number->string warm-blks)
                 " | plan=" (%fmt1 us-op) "us"
                 " | stream=" (number->string sent-kb) "/" (number->string tot-kb) "KB"
                 " | bw_saved=" (%fmt1 saved-pct) "%\n")))))

(def (%bench-credit-fanout (workers : :fixnum) (iters-per-w : :fixnum))
  (let* ((lg (new-credit-ledger 32))
         (cap (make-stock-4d 32768 131072 128 8192))
         (need (make-stock-4d 128 512 1 16)))
    (credit-ledger-set-capacity! lg "node-0" cap)
    (let* ((t0 (%now-us))
           (ths
            (let mk ((w 0) (acc '()))
              (if (fx>= w workers) acc
                (let ((th (make-thread
                            (lambda ()
                              (let lp ((i 0))
                                (when (fx< i iters-per-w)
                                  (let-values (((ls _) (credit-lease-acquire!
                                                         lg "node-0" "b" need auto-hibernate?: #f)))
                                    (when ls (credit-lease-release! lg ls)))
                                  (lp (fx+ i 1))))))))
                  (thread-start! th)
                  (mk (fx+ w 1) (cons th acc)))))))
      (for-each thread-join! ths)
      (let* ((dt (fl- (%now-us) t0))
             (total-ops (fx* workers iters-per-w))
             (ops-s (fl/ (fl* (exact->inexact total-ops) 1000000.0) (flmax 1.0 dt)))
             (us-op (fl/ dt (exact->inexact total-ops))))
        (display (string-append
                   "CREDIT-4D W=" (number->string workers)
                   " ops=" (number->string total-ops)
                   " | " (%fmt1 us-op) "us/op"
                   " | " (number->string (inexact->exact (round ops-s))) " ops/s"
                   " | conserved=" (if (credit-ledger-all-conserved? lg) "true" "false") "\n"))))))

(def (%bench-hibernation (n-waiters : :fixnum))
  (let* ((lg (new-credit-ledger 32))
         (reg (make-parked-continuation-registry))
         (cap (make-stock-4d (fx* (fx+ n-waiters 4) 16) (fx* n-waiters 128) (fx+ n-waiters 2) (fx* n-waiters 8)))
         (leases '())
         (cids '()))
    (credit-ledger-set-capacity! lg "gpu-0" cap)
    ;; Park `n-waiters` low-priority WARM-PINNED actors at epoch 10..10+n-1, plus 1 active at epoch 5000.
    (let lp ((i 0))
      (when (fx< i n-waiters)
        (let* ((k (string-append "FACT-" (number->string i)))
               (dem (make-frame-demand-descriptor (list k) #f 0 0 0 "b" 1 '() (list (cons k 1))))
               (st (make-fx-counter +CONT-STATE-PENDING+))
               (e (registry-register! reg 'bw (fx+ 10 i) dem
                    (lambda () (fx-counter-ref st)) (lambda () #t) (lambda () #t)))
               (cid (parked-cont-entry-id e)))
          (let-values (((ls _) (credit-lease-acquire!
                                 lg "gpu-0" k (make-stock-4d 16 128 1 8)
                                 priority: 1 hibernatable?: #t cont-id: cid reg: reg)))
            (set! leases (cons ls leases))
            (set! cids (cons cid cids))))
        (lp (fx+ i 1))))
    (let* ((ehi (registry-register! reg 'hi 5000
                  (make-frame-demand-descriptor '("KEEP") #f 0 0 0 "b" 1 '() '(("KEEP" . 1)))
                  (lambda () +CONT-STATE-PENDING+) (lambda () #t) (lambda () #t)))
           (ep-before (registry-min-parked-epoch reg))
           (t0 (%now-us)))
      (let-values (((lhi hids)
                    (credit-lease-acquire!
                      lg "gpu-0" "urgent" (make-stock-4d 32 (fx* n-waiters 128) n-waiters (fx* n-waiters 8))
                      priority: 50 auto-hibernate?: #t)))
        (let* ((dt (fl- (%now-us) t0))
               (ep-after (registry-min-parked-epoch reg))
               (kept (let klp ((i 0) (c 0))
                       (if (fx>= i n-waiters) c
                         (klp (fx+ i 1)
                              (if (registry-watches-fact? reg (string-append "FACT-" (number->string i)))
                                (fx+ c 1) c))))))
          (when lhi (credit-lease-release! lg lhi))
          (for-each (lambda (ls) (when ls (credit-lease-release! lg ls))) leases)
          (for-each (lambda (id) (registry-unregister! reg id)) cids)
          (registry-unregister! reg (parked-cont-entry-id ehi))
          (display (string-append
                     "HIBERNATION N=" (number->string n-waiters)
                     " | offload+admit=" (%fmt1 dt) "us"
                     " | hibernated=" (number->string (length hids))
                     " | min_epoch=" (number->string ep-before) "->" (number->string ep-after)
                     " | watches_kept=" (number->string kept) "/" (number->string n-waiters)
                     " | conserved=" (if (credit-ledger-all-conserved? lg) "true" "false") "\n")))))))

(def (%bench-takeover (n-flights : :fixnum))
  (let* ((tr (new-takeover-tracker 256))
         (waiters
          (let mk ((i 0) (acc '()))
            (if (fx>= i n-flights) acc
              (let* ((fid (string-append "fl-" (number->string i)))
                     (th (make-thread (lambda () (thread-receive 2.0 #f)))))
                (thread-start! th)
                (flight-register! tr fid "dead-node" 1 '((schema . pd-ckpt-v1)))
                (flight-register-waiter! tr fid th)
                (mk (fx+ i 1) (cons th acc)))))))
    (let ((t0 (%now-us)))
      (let-values (((claimed _skip)
                    (flight-claim-node-disconnect! tr "dead-node" (lambda (_) "survivor-1") 2)))
        (let ((dt (fl- (%now-us) t0)))
          (for-each thread-join! waiters)
          ;; Late replies from dead-node MUST all fail (0 split-brain).
          (let ((late-ok
                 (let lp ((i 0) (c 0))
                   (if (fx>= i n-flights) c
                     (lp (fx+ i 1)
                         (if (flight-try-complete! tr (string-append "fl-" (number->string i)) "dead-node")
                           (fx+ c 1) c))))))
            (display (string-append
                       "TAKEOVER N=" (number->string n-flights)
                       " | total=" (%fmt1 dt) "us ("
                       (%fmt1 (fl/ dt (exact->inexact n-flights))) "us/flight)"
                       " | claimed=" (number->string (length claimed))
                       " | split_brain=" (number->string late-ok) "\n"))))))))

(def (main . _args)
  (display (string-append "NATIVE_CREDIT_STOCK_CONCURRENT_TABLE_VERIFIED="
                          (number->string +NATIVE-CREDIT-STOCK-CONCURRENT-TABLE+) "\n"))
  (%bench-delta-kv 64 0 2000)
  (%bench-delta-kv 64 48 2000)
  (%bench-delta-kv 64 60 2000)
  (%bench-delta-kv 64 64 2000)
  (%bench-credit-fanout 8 2000)
  (%bench-hibernation 128)
  (%bench-takeover 64)
  (display "PD_CREDIT_TAKEOVER_BENCH_OK\n")
  (force-output))
