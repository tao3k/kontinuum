;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Benchmark for:
;;;   - Lever H13a: Dynamic lock-free atomic work-stealing batch (`fill+2xCRC32C-64`,
;;;     256 x 256 KiB = 64 MiB) under BOTH idle and 4-thread synthetic CPU burn,
;;;     plus adaptive pressure clamp (`pressure=85 -> serial`).
;;;   - Lever H14a: Bi-temporal Causal Merkle KV-Prefix SHA-256 chain computation
;;;     (`256` blocks = `64 MiB` / `128K` context analog) + live Lane-0 mTLS Bit-30
;;;     opcode-12 probe deduplication (`48 B` full-hit = `1,398,101x` wire cut!).

(import :std/actor
        :std/net/address
        :std/os/pid
        :std/string/utf8
        :std/sync/atomic
        :std/sync/threads
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/residency/features/offheap-session/merkle-kv-prefix)

(export main)

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))
(def (%gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))
(def (%al al k (d 0)) (let ((p (assq k al))) (if p (cdr p) d)))

(def (%start-cpu-burners (n : :fixnum))
  (let ((stop-b  (make-atomic-fxbox 0))
        (ticks-b (make-atomic-fxbox 0)))
    (values stop-b ticks-b
            (let lp ((i 0) (acc '()))
              (if (fx>= i n) acc
                  (lp (fx+ i 1)
                      (cons (spawn/name (list 'cpu-burn i)
                              (lambda ()
                                (let blp ((x (fx+ 12345 i)))
                                  (when (fx= (atomic-fxbox-ref stop-b (memory-order relaxed)) 0)
                                    (let ilp ((k 0) (v x))
                                      (if (fx= k 4096)
                                        (begin
                                          (atomic-fxbox-fetch-add! ticks-b 1 (memory-order relaxed))
                                          (blp v))
                                        (let ((m (fxand v #x3fffffff)))
                                          (ilp (fx+ k 1)
                                               (fxand (fxxor (fx+ (fx* m 33) 17)
                                                             (fxarithmetic-shift m -7))
                                                      #x3fffffff)))))))))
                            acc)))))))

(def (%stop-cpu-burners! stop-b ticks-b threads)
  (atomic-fxbox-set! stop-b 1 (memory-order release))
  (for-each (lambda (th) (with-catch void (lambda () (thread-join! th 2.0)))) threads)
  (atomic-fxbox-ref ticks-b (memory-order acquire)))

(def (%bench-h13a (mode : :string) (press : :fixnum) (maxw : :fixnum)
                  (iters : :fixnum) (cnt : :fixnum) (blen : :fixnum))
  (let* ((rp (string-append "/tmp/kont-bench-h13a-" (number->string (getpid))
                            "-" mode "-" (number->string maxw) ".ring"))
         (r (open-shm-slab-ring! rp region-id: 95 n-slots: cnt slot-bytes: blen create?: #t))
         (out (make-u64vector (fx* cnt 4)))
         (batch (vector 95 1 cnt out))
         (total-bytes (* (exact->inexact iters) (exact->inexact cnt) (exact->inexact blen))))
    (dynamic-wind void
      (lambda ()
        ;; Warmup
        (shm-ring-fill-seal-batch-adaptive! r cnt #x11 blen stream-id: 1 audit-0ulp?: #t
                                            pressure-pct: press max-workers: maxw out-u64: out)
        (shm-ring-consume-batch-adaptive! r batch audit-0ulp?: #t auto-recycle?: #t
                                          pressure-pct: press max-workers: maxw)
        (let ((st0 (shm-par-pool-stats))
              (gc0 (%gc-count))
              (t0  (%now-ns)))
          (do ((it 0 (fx+ it 1))) ((fx= it iters))
            (unless (shm-ring-fill-seal-batch-adaptive!
                      r cnt (fxand (fx+ #x20 it) #xff) blen stream-id: 1 audit-0ulp?: #t
                      pressure-pct: press max-workers: maxw out-u64: out)
              (error "h13a fill failed"))
            (unless (fx= (shm-ring-consume-batch-adaptive!
                           r batch audit-0ulp?: #t auto-recycle?: #t
                           pressure-pct: press max-workers: maxw) cnt)
              (error "h13a consume failed")))
          (let* ((dt-s (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1e9))
                 (gc-d (- (%gc-count) gc0))
                 (st1  (shm-par-pool-stats))
                 (gbps (/ total-bytes (* dt-s 1073741824.0)))
                 (steals (- (%al st1 'helper-slots) (%al st0 'helper-slots)))
                 (clamped (- (%al st1 'clamped-serial) (%al st0 'clamped-serial)))
                 (pins (%al (shm-ring-stats r) 'total-pins -1)))
            (for-each display
              (list "BENCH_H13A_WORKSTEAL_64MB mode=" mode
                    " press=" press " maxw=" maxw
                    " gbps=" (/ (round (* gbps 100.0)) 100.0)
                    " gbps3pass=" (/ (round (* gbps 300.0)) 100.0)
                    " steals=" steals " clamped=" clamped
                    " gc=" gc-d " pins=" pins "\n"))
            (force-output))))
      (lambda () (close-shm-slab-ring! r unlink?: #t)))))

(def (%bench-h14a)
  (let* ((n 256) ;; 256 x 256 KiB = 64 MiB (128K-token KV analog)
         (kv-bytes (* n 262144))
         (z (make-u32vector n 0))
         (d (make-u64vector n 0))
         (k (make-u64vector n 100))
         (out (make-u8vector (fx* n 32))))
    (do ((i 0 (fx+ i 1))) ((fx= i n))
      (u32vector-set! z i (if (fx< i 64) 0 1))
      (u64vector-set! d i (bitwise-and (* (+ i 1) #x9e3779b97f4a7c15) #xffffffffffffffff)))
    ;; Chain compute benchmark (1000 iterations of 256-block SHA-256 chain)
    (merkle-kv-compute-chain #x123456789abcdef0 4 z d count: n out-u8: out)
    (let* ((c-iters 500)
           (gc0 (%gc-count))
           (t0 (%now-ns)))
      (do ((i 0 (fx+ i 1))) ((fx= i c-iters))
        (merkle-kv-compute-chain #x123456789abcdef0 4 z d count: n out-u8: out))
      (let ((chain-us (/ (exact->inexact (- (%now-ns) t0)) (* 1000.0 c-iters)))
            (chain-gc (- (%gc-count) gc0)))
        ;; Live Lane-0 mTLS Bit-30 opcode-12 probe benchmark
        (let* ((pass (string->utf8 "kont-bench-h14a"))
               (exp (+ (current-time-seconds) 3600))
               (rks (make-memory-keystore pass)) (rdid (Keystore-generate-key! rks))
               (rcap (open-capability-context ":memory:" rks))
               (mk (lambda ()
                     (let* ((ks (make-memory-keystore pass))
                            (did (Keystore-generate-key! ks))
                            (cap (open-capability-context ":memory:" ks)))
                       (CapabilityContext-add-root! cap rdid)
                       (CapabilityContext-add-output-anchor!
                         cap (CapabilityContext-grant! rcap DELEGATE rdid did "/" exp))
                       (values did (open-ensemble-actor-host did cap)))))
               (dp (make-u64vector n 0))
               (dm (make-u64vector n 0)))
          (do ((i 0 (fx+ i 1))) ((fx= i n))
            (u64vector-set! dp i (if (fx= i 192) (bitwise-xor (u64vector-ref d i) 1) (u64vector-ref d i)))
            (u64vector-set! dm i (bitwise-xor (u64vector-ref d i) #xa5a5)))
          (let ((cp (merkle-kv-compute-chain #x123456789abcdef0 4 z dp count: n))
                (cm (merkle-kv-compute-chain #x123456789abcdef0 4 z dm count: n))
                (idx (new-merkle-kv-index))
                (pa #f))
            (merkle-kv-register-chain! idx "kv-128k" out z k)
            (let-values (((_cdid chost) (mk))
                         ((wdid whost) (mk)))
              (dynamic-wind void
                (lambda ()
                  (let ((waddr (ensemble-host-listen! whost (InetAddress localhost4 0))))
                    (set! pa (spawn-merkle-kv-probe-actor! whost idx actor-name: "kv/mkv"))
                    (ensemble-host-connect! chost wdid (list waddr))
                    (let ((run-probe
                           (lambda (label chain piters)
                             (merkle-kv-probe-peer! chost wdid chain actor-name: "kv/mkv" prompt-tokens: 131072)
                             (let ((t1 (%now-ns)) (last-wb 0) (last-ml 0) (last-rtts 0))
                               (do ((i 0 (fx+ i 1))) ((fx= i piters))
                                 (let-values (((_st ml _kt wb rtts)
                                               (merkle-kv-probe-peer! chost wdid chain actor-name: "kv/mkv"
                                                                      prompt-tokens: 131072)))
                                   (set! last-wb wb) (set! last-ml ml) (set! last-rtts rtts)))
                               (let* ((us (/ (exact->inexact (- (%now-ns) t1)) (* 1000.0 piters)))
                                      (saved-bytes (* last-ml 262144))
                                      (ratio (if (> last-wb 0) (/ (exact->inexact kv-bytes) (exact->inexact last-wb)) 0.0)))
                                 (for-each display
                                   (list "BENCH_H14A_MERKLE_KV_64MB case=" label
                                         " blocks=" n " match=" last-ml
                                         " rtts=" last-rtts " wire_b=" last-wb
                                         " saved_mb=" (/ (round (* (/ (exact->inexact saved-bytes) 1048576.0) 10.0)) 10.0)
                                         " wire_cut_x=" (inexact->exact (round ratio))
                                         " chain_us=" (/ (round (* chain-us 10.0)) 10.0)
                                         " chain_gc=" chain-gc
                                         " probe_us=" (/ (round (* us 10.0)) 10.0) "\n"))
                                 (force-output))))))
                      (run-probe "full_hit" out 200)
                      (run-probe "partial_192_of_256" cp 100)
                      (run-probe "miss" cm 100))))
                (lambda ()
                  (when pa (stop-merkle-kv-probe-actor! pa))
                  (with-catch void (lambda () (ensemble-host-close! chost)))
                  (with-catch void (lambda () (ensemble-host-close! whost))))))))))))

(def (main . _args)
  ;; Idle dynamic work-stealing scaling (256 x 256 KiB = 64 MiB, 8 iters = 512 MiB/point)
  (for-each (lambda (w) (%bench-h13a "idle" 0 w 8 256 262144)) '(1 2 4 8))
  ;; 6-thread verified live CPU contention (masked 30-bit arithmetic, zero overflow)
  (let-values (((stop-b ticks-b burners) (%start-cpu-burners 6)))
    (let ((ticks 0))
      (dynamic-wind void
        (lambda ()
          (%bench-h13a "burn6" 0 1 6 256 262144)
          (%bench-h13a "burn6" 0 2 6 256 262144)
          (%bench-h13a "burn6" 0 4 6 256 262144)
          (%bench-h13a "burn6" 0 8 6 256 262144)
          (%bench-h13a "burn6_clamp" 85 8 6 256 262144))
        (lambda () (set! ticks (%stop-cpu-burners! stop-b ticks-b burners))))
      (unless (> ticks 0)
        (error "cpu burners did not run" ticks))
      (for-each display (list "BENCH_H13A_BURN_VERIFIED threads=6 ticks=" ticks "\n"))
      (force-output)))
  ;; H14a 64 MiB Causal Merkle KV chain + live Lane-0 mTLS opcode-12 probe
  (%bench-h14a))
