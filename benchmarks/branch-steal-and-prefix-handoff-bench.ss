;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Benchmark for Round 10:
;;;   - Lever H15: 8-thread wait-free 64-bit atomic lease CAS race (exact single-winner
;;;     exclusion) + live 2-node Lane-0 mTLS Bit-30 opcode-13 (96-byte) steal+result RPC.
;;;   - Lever H14b: Live 3-node mTLS prefix-affinity routing (`64 MiB` / `256` blks /
;;;     `128K` context analog) before and after bi-temporal zone retraction failover.

(import :std/actor
        :std/net/address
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
        :tao3k/kontinuum/runtime/residency/features/offheap-session/merkle-kv-prefix
        :tao3k/kontinuum/runtime/residency/features/offheap-session/branch-steal-mesh)

(export main)

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))
(def (%gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))
(def (%al al k (d 0)) (let ((p (assq k al))) (if p (cdr p) d)))

(def (%bench-h15-cas)
  (let* ((n 1024)
         (rounds 5)
         (tbl (open-branch-lease-table! n))
         (r32 (make-u8vector 32 #x33))
         (tot-wins 0)
         (tot-attempts (* rounds 8 n))
         (tot-ns 0)
         (gc0 (%gc-count)))
    (dynamic-wind void
      (lambda ()
        (do ((rd 0 (fx+ rd 1))) ((fx= rd rounds))
          (do ((i 0 (fx+ i 1))) ((fx= i n))
            (branch-lease-park! tbl i (+ (* rd n) i) 1 100 0 64 r32))
          (let* ((wins (make-atomic-fxbox 0))
                 (go-b (make-atomic-fxbox 0))
                 (ths (let lp ((t 0) (acc '()))
                        (if (fx= t 8) acc
                            (let ((thief? (fx< t 4)))
                              (lp (fx+ t 1)
                                  (cons (spawn/name (list 'bs-bench t)
                                          (lambda ()
                                            (let sp ()
                                              (when (fx= (atomic-fxbox-ref go-b (memory-order acquire)) 0)
                                                (thread-yield!) (sp)))
                                            (do ((i 0 (fx+ i 1))) ((fx= i n))
                                              (if thief?
                                                (let-values (((rc _w _b _k _m _c _r)
                                                              (branch-lease-try-steal! tbl i 1 #xffffffffffff)))
                                                  (when (fx= rc +bs-st-ok+)
                                                    (atomic-fxbox-fetch-add! wins 1 (memory-order relaxed))))
                                                (let-values (((rc _w) (branch-lease-try-local-resume! tbl i 1)))
                                                  (when (fx= rc +bs-st-ok+)
                                                    (atomic-fxbox-fetch-add! wins 1 (memory-order relaxed))))))))
                                        acc))))))
                 (t0 (%now-ns)))
            (atomic-fxbox-set! go-b 1 (memory-order release))
            (for-each thread-join! ths)
            (set! tot-ns (+ tot-ns (- (%now-ns) t0)))
            (let ((w (atomic-fxbox-ref wins (memory-order acquire))))
              (unless (fx= w n) (error "CAS race invariant broken" w n))
              (set! tot-wins (+ tot-wins w)))
            ;; Abort remaining non-terminal states so next round parks fresh slots cleanly
            (do ((i 0 (fx+ i 1))) ((fx= i n))
              (branch-lease-cancel-race! tbl i 2)))))
      (lambda ()
        (let ((pins (%al (branch-lease-stats tbl) 'local-qsbr-pins -1))
              (gcd (- (%gc-count) gc0))
              (kops (/ (* (exact->inexact tot-attempts) 1e6) (exact->inexact (max 1 tot-ns)))))
          (close-branch-lease-table! tbl)
          (for-each display
            (list "BENCH_H15_CAS_RACE_8T slots=" (* rounds n)
                  " winners=" tot-wins
                  " attempts=" tot-attempts
                  " kops_s=" (/ (round (* kops 10.0)) 10.0)
                  " pins=" pins " gc=" gcd "\n"))
          (force-output))))))

(def (%bench-h15-and-h14b-mtls)
  (let* ((pass (string->utf8 "kont-bench-r10"))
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
         (n 256)
         (z (make-u32vector n 0))
         (d (make-u64vector n 0))
         (k (make-u64vector n 100)))
    (do ((i 0 (fx+ i 1))) ((fx= i n))
      (u32vector-set! z i (if (fx< i 40) 0 5))
      (u64vector-set! d i (bitwise-and (* (+ i 1) #x9e3779b97f4a7c15) #xffffffffffffffff)))
    (let* ((chain (merkle-kv-compute-chain #x123456789abcdef0 4 z d count: n))
           (root (merkle-kv-chain-root chain n))
           (idx-a (new-merkle-kv-index))
           (idx-b (new-merkle-kv-index))
           (idx-c (new-merkle-kv-index))
           (victim #f) (pa #f) (pb #f) (pc #f))
      (merkle-kv-register-chain! idx-b "full" chain z k count: 256)
      (merkle-kv-register-chain! idx-c "p192" chain z k count: 192)
      (let-values (((_cd chost) (mk))
                   ((da ha) (mk))
                   ((db hb) (mk))
                   ((dc hc) (mk)))
        (dynamic-wind void
          (lambda ()
            (let ((aa (ensemble-host-listen! ha (InetAddress localhost4 0)))
                  (ab (ensemble-host-listen! hb (InetAddress localhost4 0)))
                  (ac (ensemble-host-listen! hc (InetAddress localhost4 0))))
              (set! victim (spawn-branch-steal-actor! hb actor-name: "bs/v" n-slots: 256))
              (set! pa (spawn-merkle-kv-probe-actor! ha idx-a actor-name: "kv/p"))
              (set! pb (spawn-merkle-kv-probe-actor! hb idx-b actor-name: "kv/p"))
              (set! pc (spawn-merkle-kv-probe-actor! hc idx-c actor-name: "kv/p"))
              (ensemble-host-connect! chost da (list aa))
              (ensemble-host-connect! chost db (list ab))
              (ensemble-host-connect! chost dc (list ac))

              ;; H15 live 96B steal + result roundtrip (150 iterations)
              (let ((nit 150))
                (do ((i 0 (fx+ i 1))) ((fx= i nit))
                  (victim-park-branch! victim i (+ 5000 i) 1 200 0 n root))
                ;; Warmup 5
                (let ((t0 (%now-ns)))
                  (do ((i 0 (fx+ i 1))) ((fx= i nit))
                    (let-values (((st l) (steal-branch-from-peer! chost db i actor-name: "bs/v")))
                      (unless (fx= st +bs-st-ok+) (error "steal failed" st))
                      (unless (fx= (report-stolen-branch-result! chost db l i #xfeed actor-name: "bs/v")
                                   +bs-st-ok+)
                        (error "report failed"))))
                  (let* ((dt-ns (max 1 (- (%now-ns) t0)))
                         (us-pair (/ (exact->inexact dt-ns) (* 1000.0 nit)))
                         (us-1rtt (/ us-pair 2.0)))
                    (for-each display
                      (list "BENCH_H15_STEAL_96B_MTLS pairs=" nit
                            " wire_b=96 wire_cut_vs_64mb_x=699051"
                            " steal_result_us=" (/ (round (* us-pair 10.0)) 10.0)
                            " per_rpc_us=" (/ (round (* us-1rtt 10.0)) 10.0)
                            " pins=" (victim-local-qsbr-pins victim) "\n"))
                    (force-output))))

              ;; H14b 3-node prefix-affinity routing (before & after zone-5 retraction)
              (let ((run-route
                     (lambda (label iters)
                       (merkle-kv-probe-best-peer! chost (list da db dc) chain default-actor: "kv/p"
                                                   prompt-tokens: 131072 resolve-partial?: #t)
                       (let ((t1 (%now-ns)) (lstart 0) (lmiss 0) (lwb 0) (lrtts 0))
                         (do ((i 0 (fx+ i 1))) ((fx= i iters))
                           (let-values (((_w _s st ms wb rtts)
                                         (merkle-kv-probe-best-peer!
                                           chost (list da db dc) chain default-actor: "kv/p"
                                           prompt-tokens: 131072 resolve-partial?: #t)))
                             (set! lstart st) (set! lmiss ms) (set! lwb wb) (set! lrtts rtts)))
                         (let* ((us (/ (exact->inexact (- (%now-ns) t1)) (* 1000.0 iters)))
                                (saved-mb (/ (* (exact->inexact lstart) 262144.0) 1048576.0)))
                           (for-each display
                             (list "BENCH_H14B_PREFIX_AFFINITY_3NODE case=" label
                                   " match=" lstart "/256 miss=" lmiss
                                   " saved_mb=" (/ (round (* saved-mb 10.0)) 10.0)
                                   " total_wire_b=" lwb " total_rtts=" lrtts
                                   " route_us=" (/ (round (* us 10.0)) 10.0) "\n"))
                           (force-output))))))
                (run-route "b_full_256" 40)
                (merkle-kv-retract-zones! idx-b (arithmetic-shift 1 5))
                (run-route "failover_c_192" 40))))
          (lambda ()
            (when victim (stop-branch-steal-actor! victim))
            (when pa (stop-merkle-kv-probe-actor! pa))
            (when pb (stop-merkle-kv-probe-actor! pb))
            (when pc (stop-merkle-kv-probe-actor! pc))
            (with-catch void (lambda () (ensemble-host-close! chost)))
            (with-catch void (lambda () (ensemble-host-close! ha)))
            (with-catch void (lambda () (ensemble-host-close! hb)))
            (with-catch void (lambda () (ensemble-host-close! hc)))))))))

(def (main . _args)
  (%bench-h15-cas)
  (%bench-h15-and-h14b-mtls))
