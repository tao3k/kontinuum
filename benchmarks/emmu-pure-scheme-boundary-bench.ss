;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0153:
;;;   Pure Gerbil-Scheme Distributed EMMU Control & Compute Plane vs Prior
;;;   FFI-Marshaled C11 Baseline (`Runtime.emmu +scheme-pure-boundary`).

(import :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory)

(def (%now-us)
  (inexact->exact (round (* (time->seconds (current-time)) 1000000.0))))

(def (%fmt2 x)
  (let* ((scaled (inexact->exact (round (* x 100.0))))
         (whole (quotient scaled 100))
         (frac  (abs (remainder scaled 100))))
    (string-append (number->string whole) "."
                   (if (< frac 10) "0" "")
                   (number->string frac))))

(def (run-bench)
  (displayln "=== ADR-0153 Apple Silicon M2 Pro Pure Gerbil-Scheme De-C Benchmark ===")
  (let ((iters 10000)
        (seal-iters 4000))

    ;; [0] Pure Scheme Cluster Quorum + Circuit + 2PC + Lost-ACK Replay (10000x, zero FFI)
    (let* ((t0 (%now-us))
           (ok (let lp ((i 0) (acc 0))
                 (if (= i iters) acc
                     (let-values (((q _qs _ql _qr _qn) (cluster-quorum-evaluate-lease-pure 42 3 2 0 #f i (+ i 1) 999 15000))
                                  ((c _cs _cn _cr _cf _cp) (cluster-quorum-step-circuit-pure 'closed 0 2 0 5000 1000 #f 'success))
                                  ((p _ps _pn _pi _pr) (cluster-quorum-step-tx-phase-pure 42 'idle 'prepare #t #t 11 22 11 22 1 1))
                                  ((m _ms _mn _mi _mr) (cluster-quorum-step-tx-phase-pure 42 'prepared 'commit #t #t 11 22 11 22 1 1))
                                  ((r _rs _rn _ri _rr) (cluster-quorum-step-tx-phase-pure 42 'committed 'commit #t #t 11 22 11 22 1 1)))
                       (lp (+ i 1) (if (and q c p m r) (+ acc 1) acc))))))
           (dt (max 1 (- (%now-us) t0))))
      (displayln "[0] Pure Scheme Quorum+Circuit+2PC+Replay (" iters "x, 0 FFI): "
                 (%fmt2 (/ (* 1.0 dt) iters)) " us/cycle (admitted=" ok ")"))

    ;; [1] Pure Scheme BatchEvac + SplitBrain + StreamReattach (10000x, zero FFI)
    (let* ((t0 (%now-us))
           (ok (let lp ((i 0) (acc 0))
                 (if (= i iters) acc
                     (let-values (((p1 _s1 _e1 _a1 _d1 _c1) (federated-reconciler-plan-batch-evac-pure 4096 12 4 2 1 1 8))
                                  ((p2 _s2 _o2 _q2 _t2 _ep2) (federated-reconciler-reconcile-split-brain-pure 4096 5 2 2 3 9 2 #f))
                                  ((p3 _s3 _r3 _n3 _rc3) (federated-reconciler-validate-stream-reattach-pure 4096 4096 #t #f 5 5 2 2 2 0 7)))
                       (lp (+ i 1) (if (and p1 p2 p3) (+ acc 1) acc))))))
           (dt (max 1 (- (%now-us) t0))))
      (displayln "[1] Pure Scheme BatchEvac+SplitBrain+Reattach (" iters "x, 0 FFI): "
                 (%fmt2 (/ (* 1.0 dt) iters)) " us/cycle (admitted=" ok ")"))

    ;; [2] Pure Scheme AffinityScore + SlaEvac + Rebalance (10000x, zero FFI)
    (let* ((t0 (%now-us))
           (ok (let lp ((i 0) (acc 0))
                 (if (= i iters) acc
                     (let-values (((p1 _s1 _d1 _sc1 _pb1 _r1) (topology-governor-score-affinity-pure 42 9 10 16 4 1 4 #t #f #f 6000 4000))
                                  ((p2 _s2 _c2 _i2 _b2 _df2 _r2) (topology-governor-admit-sla-evac-pure 42 2 2 4 2 2 4 2))
                                  ((p3 _s3 _a3 _sk3 _pm3 _r3) (topology-governor-eval-rebalance-pure 42 (+ i 2) (+ i 1) 8500 2500 2000 20000 10000 5000 4 10 #t)))
                       (lp (+ i 1) (if (and p1 p2 p3) (+ acc 1) acc))))))
           (dt (max 1 (- (%now-us) t0))))
      (displayln "[2] Pure Scheme Affinity+SlaEvac+Rebalance (" iters "x, 0 FFI): "
                 (%fmt2 (/ (* 1.0 dt) iters)) " us/cycle (admitted=" ok ")"))

    ;; [3] Gerbil Stdlib :std/crypto/digest Topology Seal + Constant-Time Verify (4000x, zero custom C)
    (let* ((t0 (%now-us))
           (ok (let lp ((i 0) (acc 0))
                 (if (= i seal-iters) acc
                     (let* ((s (topology-governor-compute-seal 42 (+ i 1) 8500 2500 8 "bench-cluster"))
                            (v (topology-governor-verify-seal 42 (+ i 1) 8500 2500 8 "bench-cluster" s)))
                       (lp (+ i 1) (if v (+ acc 1) acc))))))
           (dt (max 1 (- (%now-us) t0))))
      (displayln "[3] Gerbil :std/crypto/digest Topology Seal+Verify (" seal-iters "x, 0 custom C): "
                 (%fmt2 (/ (* 1.0 dt) seal-iters)) " us/pair (verified=" ok ")"))

    ;; [4] Gerbil Stdlib :std/crypto/digest Bloom Gossip Seal + Verify (4000x, zero custom C)
    (let* ((b1 (emmu-bloom-insert-prefix +fbi-empty-bloom-hex+ #x11223344 #x55667788))
           (t0 (%now-us))
           (ok (let lp ((i 0) (acc 0))
                 (if (= i seal-iters) acc
                     (let* ((s (compute-emmu-gossip-seal "bench-cluster" "node-a" 42 (+ i 1) 1 60000 1000 b1))
                            (v (verify-emmu-gossip-seal? "bench-cluster" "node-a" 42 (+ i 1) 1 60000 1000 b1 s)))
                       (lp (+ i 1) (if v (+ acc 1) acc))))))
           (dt (max 1 (- (%now-us) t0))))
      (displayln "[4] Gerbil :std/crypto/digest Gossip Seal+Verify (" seal-iters "x, 0 custom C): "
                 (%fmt2 (/ (* 1.0 dt) seal-iters)) " us/pair (verified=" ok ")")))

  (displayln "BENCH_ADR0153_PURE_SCHEME_BOUNDARY_OK"))

(run-bench)
