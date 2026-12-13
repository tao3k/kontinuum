;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Benchmark for Round 11:
;;;   - Lever H17: Single-Flight Continuation Forest compute elimination across
;;;     N = 1, 8, 16, 32, 64 concurrent Actor-Fanout callers sharing a deterministic
;;;     `<think>` subtree (exact `executions == 1` vs `N` naive executions!),
;;;     plus wait-free `ConcurrentTable` warm memo lookup latency (`ns`) and
;;;     live cross-node Bit-30 opcode-14 (64B) mTLS coalescing.
;;;   - Lever H16a: Live host transport ABI probe + driver selection latency.

(import :std/actor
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
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/request-cascade/single-flight-forest)

(export main)

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))
(def (%gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))

;; Deterministic 30-bit masked work kernel simulating a real `<think>` subtree
;; (~0.8-1.5 ms CPU work, zero fixnum overflow, zero thread-sleep!).
(def (%synth-think-subtree (iters : :fixnum) (seed : :fixnum)) => :fixnum
  (let lp ((i 0) (v (fxand seed #x3fffffff)))
    (if (fx>= i iters)
      v
      (lp (fx+ i 1)
          (fxand (fxxor (fx+ (fx* v 33) 17) (fxarithmetic-shift v -7)) #x3fffffff)))))

(def (%bench-h17-fanin (n : :fixnum) (work-iters : :fixnum))
  (let* ((f (new-single-flight-forest max-memo: 128))
         (zr (make-u8vector 32 #x55))
         (k32 (single-flight-compute-key zr #x1234 #x5678 4 fact-kt: 100))
         (execs (make-atomic-fxbox 0))
         (go-b (make-atomic-fxbox 0))
         ;; Single-flight: N concurrent callers hitting 1 key
         (t0 (%now-ns))
         (ths (let lp ((i 0) (acc '()))
                (if (fx= i n) acc
                    (lp (fx+ i 1)
                        (cons (spawn/name (list 'sf-b i)
                                (lambda ()
                                  (let sp ()
                                    (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                      (thread-yield!) (sp)))
                                  (let-values (((_r v) (single-flight-run! f k32 1 100
                                                         (lambda ()
                                                           (atomic-fxbox-fetch-add! execs 1 (memory-order relaxed))
                                                           (%synth-think-subtree work-iters 99)))))
                                    v)))
                              acc))))))
    (atomic-fxbox-set! go-b 1 (memory-order release))
    (for-each thread-join! ths)
    (let* ((sf-us (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1000.0))
           (ex (atomic-fxbox-ref execs (memory-order acquire)))
           ;; Compare vs naive un-coalesced N executions across N concurrent threads
           (go2 (make-atomic-fxbox 0))
           (t1 (%now-ns))
           (ths2 (let lp ((i 0) (acc '()))
                   (if (fx= i n) acc
                       (lp (fx+ i 1)
                           (cons (spawn/name (list 'sf-naive i)
                                   (lambda ()
                                     (let sp ()
                                       (when (fx= (atomic-fxbox-ref go2 (memory-order acquire)) 0)
                                         (thread-yield!) (sp)))
                                     (%synth-think-subtree work-iters 99)))
                                 acc))))))
      (atomic-fxbox-set! go2 1 (memory-order release))
      (for-each thread-join! ths2)
      (let* ((naive-us (/ (exact->inexact (max 1 (- (%now-ns) t1))) 1000.0))
             (wall-x (/ naive-us (max 1.0 sf-us)))
             (work-x (/ (exact->inexact n) (exact->inexact (max 1 ex)))))
        (for-each display
          (list "BENCH_H17_FOREST_FANIN n=" n
                " sf_execs=" ex " naive_execs=" n
                " compute_cut_x=" (/ (round (* work-x 10.0)) 10.0)
                " sf_us=" (/ (round (* sf-us 10.0)) 10.0)
                " naive_us=" (/ (round (* naive-us 10.0)) 10.0)
                " wall_speedup_x=" (/ (round (* wall-x 100.0)) 100.0) "\n"))
        (force-output)))))

(def (%bench-h17-memo-and-key)
  (let* ((f (new-single-flight-forest))
         (zr (make-u8vector 32 #x77))
         (k32 (single-flight-compute-key zr 1 2 4 fact-kt: 100))
         (out (make-u8vector 32))
         (kiters 5000)
         (miters 20000))
    (single-flight-run! f k32 1 100 (lambda () 4242))
    (let ((gc0 (%gc-count)) (t0 (%now-ns)))
      (do ((i 0 (fx+ i 1))) ((fx= i kiters))
        (single-flight-compute-key zr 1 2 4 fact-kt: 100 out-u8: out))
      (let ((key-ns (/ (exact->inexact (- (%now-ns) t0)) (exact->inexact kiters)))
            (kgc (- (%gc-count) gc0)))
        (let ((gc1 (%gc-count)) (t1 (%now-ns)))
          (do ((i 0 (fx+ i 1))) ((fx= i miters))
            (single-flight-lookup-memo f k32))
          (let ((memo-ns (/ (exact->inexact (- (%now-ns) t1)) (exact->inexact miters)))
                (mgc (- (%gc-count) gc1)))
            (for-each display
              (list "BENCH_H17_FASTPATH key_sha256_ns=" (/ (round (* key-ns 10.0)) 10.0)
                    " key_gc=" kgc
                    " memo_lookup_ns=" (/ (round (* memo-ns 10.0)) 10.0)
                    " memo_gc=" mgc "\n"))
            (force-output)))))))

(def (%bench-h17-remote-64b)
  (let* ((pass (string->utf8 "kont-bench-r11"))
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
         (k32 (single-flight-compute-key (make-u8vector 32 #xaa) 7 8 4 fact-kt: 10))
         (sfa #f))
    (let-values (((_cd chost) (mk)) ((sd shost) (mk)))
      (dynamic-wind void
        (lambda ()
          (let ((saddr (ensemble-host-listen! shost (InetAddress localhost4 0))))
            (set! sfa (spawn-single-flight-actor! shost actor-name: "sf/j"))
            (ensemble-host-connect! chost sd (list saddr))
            ;; Warm remote memo once
            (remote-flight-join! chost sd k32 1 10 actor-name: "sf/j")
            (remote-flight-publish! chost sd k32 1 10 555 #xdeadbeef actor-name: "sf/j")
            (let ((nit 200) (t0 (%now-ns)))
              (do ((i 0 (fx+ i 1))) ((fx= i nit))
                (let-values (((st _rv _rd) (remote-flight-join! chost sd k32 1 10 actor-name: "sf/j")))
                  (unless (fx= st +sf-wire-hit+) (error "expected remote memo hit" st))))
              (let ((us (/ (exact->inexact (- (%now-ns) t0)) (* 1000.0 nit))))
                (for-each display
                  (list "BENCH_H17_REMOTE_JOIN_64B_MTLS hits=" nit
                        " wire_b=64 hit_us=" (/ (round (* us 10.0)) 10.0)
                        " host_driver="
                        (offheap-transport-driver-name
                          (offheap-select-transport-driver #f #t (offheap-probe-transport-caps) #t 262144 1))
                        "\n"))
                (force-output)))))
        (lambda ()
          (when sfa (stop-single-flight-actor! sfa))
          (with-catch void (lambda () (ensemble-host-close! chost)))
          (with-catch void (lambda () (ensemble-host-close! shost))))))))

(def (main . _args)
  (for-each (lambda (n) (%bench-h17-fanin n 40000)) '(1 8 16 32 64))
  (%bench-h17-memo-and-key)
  (%bench-h17-remote-64b))
