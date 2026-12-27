;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for:
;;;   1. Zero-GC `SRFI-226` One-Shot Micro-Quantum Preemption (`PMQE-1a`, `PMQE-1b`, `PMQE-F1a`, `PMQE-F1b`),
;;;   2. Wait-Free Orthogonal Epistemic Causal STM (`OESTM`, `SECC-1a`, `SECC-1b`, `SECC-F1a`),
;;;   3. Epoch-Fenced `SRFI-226` Single-Flight Coalescer & Linear Exact-Once DMA Custody (`SECC-2a`, `SECC-2b`),
;;;   4. Open-Ended 4D Strict Pareto Quiescent `LeanPoo.FFI` Governor & Plane-0 Holographic Evolution (`PMQE-2..3`, `HCPA-1..3`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/holographic-corouting-evolution
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/runtime/edvm/holographic-evolution
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/oestm-single-flight
        :tao3k/kontinuum/runtime/edvm/micro-quantum-pareto-governor
        :tao3k/kontinuum/runtime/edvm/silicon-channel
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-micro-quantum-oestm-and-holographic-pbt-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (bitwise-and (+ (* s 1103515245) 12345) #x3fffffff))

(def edvm-micro-quantum-oestm-and-holographic-pbt-test
  (test-suite "EDVM Zero-GC SRFI-226 Micro-Quantum, Wait-Free OESTM, Single-Flight, and 4D Pareto Holographic Evolution"

    (test-case "Sealed BeyondTransformerScopeType validates unified runtime exports"
      (check (element? BeyondTransformerScopeType (.@ BeyondTransformer core exports)) => #t))

    (test-case "PMQE-1 PBT: Randomized Zero-GC SRFI-226 one-shot micro-quantum schedules preserve 0-ULP hydration, 0 copied bytes, and strict HoL dominance"
      (reset-micro-quantum-pareto-metrics!)
      (let lp ((trial 0) (st 20261227))
        (when (fx< trial 48)
          (let* ((s1      (%lcg st))
                 (s2      (%lcg s1))
                 (s3      (%lcg s2))
                 (q-cap   (fx+ 100 (fxmodulo s1 300)))
                 (sw-us   (fx+ 2 (fxmodulo s2 8)))
                 (slo-us  (fx+ q-cap (fx+ sw-us (fxmodulo s3 120))))
                 (tot-us  (fx* q-cap (fx+ 3 (fxmodulo s1 6))))
                 (off-us  (fxmodulo s2 (fx+ q-cap 1)))
                 (vlen    (fx+ 32 (fxmodulo s3 192)))
                 (src     (make-f32vector vlen 0.0))
                 (dst     (make-f32vector vlen -99.0))
                 (cfg     (make-micro-quantum-config q-cap sw-us 42000 slo-us))
                 (dec-cnt 0)
                 (partial-seen? #f))
            (let ilp ((i 0))
              (when (fx< i vlen)
                (f32vector-set! src i (fl* 0.25 (exact->inexact (fx+ i trial))))
                (ilp (fx+ i 1))))
            (let ((rcpt (run-preemptive-micro-quantum-schedule!
                          cfg src dst tot-us off-us
                          (lambda ()
                            (set! dec-cnt (fx+ dec-cnt 1))
                            ;; Decode executes at first quantum yield while tail remains unhydrated (-99.0)
                            (when (fl= (f32vector-ref dst (fx- vlen 1)) -99.0)
                              (set! partial-seen? #t))))))
              (check (micro-quantum-receipt-hydration-exact-0ulp? rcpt) => #t)
              (check (micro-quantum-receipt-dst-pinned-eq? rcpt) => #t)
              (check (micro-quantum-receipt-preempt-copied-bytes rcpt) => 0)
              (check (fx>= (micro-quantum-receipt-continuation-yields rcpt) 2) => #t)
              (check dec-cnt => 1)
              (check partial-seen? => #t)
              (check (micro-quantum-receipt-meets-interactive-slo? rcpt) => #t)
              (check (micro-quantum-receipt-dominates-monolithic-and-copy? rcpt) => #t))
            (lp (fx+ trial 1) s3))))
      (let ((m (micro-quantum-pareto-metrics)))
        (check (cdr (assq 'mq-copied-tensor-bytes m)) => 0)
        (check (cdr (assq 'mq-interactive-decodes m)) => 48)))

    (test-case "SECC-1 PBT: Orthogonal OESTM transactions commute pointwise with 0 aborts (refuting blind LWW clobber), while overlapping cones fail closed"
      (reset-oestm-single-flight-metrics!)
      (let lp ((trial 0) (st 99117733))
        (when (fx< trial 50)
          (let* ((s1   (%lcg st))
                 (s2   (%lcg s1))
                 ;; Partition vertices & rank coordinates into disjoint even/odd sets
                 (ra   (list (fx* 2 (fxmodulo s1 6)) (fx* 2 (fxmodulo s2 6))))
                 (da   (list (fx+ 12 (fx* 2 (fxmodulo s1 5)))))
                 (ka   (list (fx* 2 (fxmodulo s1 4))))
                 (va   (fx+ 1 (fxmodulo s1 19)))
                 (rb   (list (fx+ 1 (fx* 2 (fxmodulo s2 6)))))
                 (db   (list (fx+ 13 (fx* 2 (fxmodulo s2 5)))))
                 (kb   (list (fx+ 1 (fx* 2 (fxmodulo s2 4)))))
                 (vb   (fx+ 1 (fxmodulo s2 23)))
                 (b1   (oestm-bank-create 32 16))
                 (b2   (oestm-bank-create 32 16))
                 ;; Both snapshot at base-epoch 0 concurrently
                 (tx1a (oestm-make-tx b1 ra da ka va))
                 (tx1b (oestm-make-tx b1 rb db kb vb))
                 (tx2a (oestm-make-tx b2 ra da ka va))
                 (tx2b (oestm-make-tx b2 rb db kb vb)))
            (check (oestm-orthogonal-admissible? tx1a tx1b) => #t)
            (let ((r1a (oestm-commit-tx! b1 tx1a))
                  (r1b (oestm-commit-tx! b1 tx1b))
                  (r2b (oestm-commit-tx! b2 tx2b))
                  (r2a (oestm-commit-tx! b2 tx2a)))
              (check (oestm-commit-verdict-committed? r1a) => #t)
              (check (oestm-commit-verdict-committed? r1b) => #t)
              (check (oestm-commit-verdict-concurrent-merged r1b) => 1)
              (check (oestm-commit-verdict-committed? r2b) => #t)
              (check (oestm-commit-verdict-committed? r2a) => #t)
              ;; Pointwise commutativity: T_B(T_A(S)) == T_A(T_B(S)), both updates preserved (no LWW clobber!)
              (let ((sn1 (oestm-bank-snapshot b1))
                    (sn2 (oestm-bank-snapshot b2)))
                (check (oestm-snapshots-equal? sn1 sn2) => #t)
                (check (oestm-vertex-defeated? sn1 (car da)) => #t)
                (check (oestm-vertex-defeated? sn1 (car db)) => #t)
                (check (= (oestm-rank-weight-ref sn1 (car ka)) va) => #t)
                (check (= (oestm-rank-weight-ref sn1 (car kb)) vb) => #t)))
            (lp (fx+ trial 1) s2))))
      ;; Adversarial causal-cone read/defeat & rank-basis conflicts fail closed
      (let* ((b      (oestm-bank-create 16 8))
             (tx-ok  (oestm-make-tx b '(1) '(5) '(0) 9))
             (tx-rw  (oestm-make-tx b '(5) '(7) '(1) 4))
             (tx-rk  (oestm-make-tx b '(2) '(8) '(0) 3)))
        (check (oestm-commit-verdict-committed? (oestm-commit-tx! b tx-ok)) => #t)
        (let ((vrw (oestm-commit-tx! b tx-rw))
              (vrk (oestm-commit-tx! b tx-rk)))
          (check (oestm-commit-verdict-committed? vrw) => #f)
          (check (oestm-commit-verdict-reason vrw) => 'causal-or-subspace-conflict)
          (check (oestm-commit-verdict-committed? vrk) => #f)
          (check (oestm-commit-verdict-reason vrk) => 'causal-or-subspace-conflict))))

    (test-case "SECC-2 PBT: Epoch-fenced SRFI-226 single-flight coalesces K continuations with exact-once linear DMA release and zero cross-epoch aliasing"
      (let* ((pool     (linear-dma-pool-create 4))
             (k-ep1    (make-epistemic-promise-key #x1234 1 3 #x99))
             (k-ep2    (make-epistemic-promise-key #x1234 2 3 #x99)) ;; bumped plasticity-epoch
             (ep1-runs 0)
             (ep2-runs 0)
             (reqs     (list (make-single-flight-request 'a0 k-ep1 32768 (lambda () (set! ep1-runs (fx+ ep1-runs 1)) 'v-ep1))
                             (make-single-flight-request 'a1 k-ep1 32768 (lambda () (set! ep1-runs (fx+ ep1-runs 1)) 'v-ep1-dup))
                             (make-single-flight-request 'a2 k-ep1 32768 (lambda () (set! ep1-runs (fx+ ep1-runs 1)) 'v-ep1-dup))
                             (make-single-flight-request 'a3 k-ep1 32768 (lambda () (set! ep1-runs (fx+ ep1-runs 1)) 'v-ep1-dup))
                             (make-single-flight-request 'b0 k-ep2 32768 (lambda () (set! ep2-runs (fx+ ep2-runs 1)) 'v-ep2))
                             (make-single-flight-request 'b1 k-ep2 32768 (lambda () (set! ep2-runs (fx+ ep2-runs 1)) 'v-ep2-dup))))
             (rcpt     (single-flight-run-batch-srfi226! pool reqs))
             (res      (single-flight-batch-receipt-agent-results rcpt)))
        (check ep1-runs => 1)
        (check ep2-runs => 1)
        (check (single-flight-batch-receipt-leader-waves rcpt) => 2)
        (check (single-flight-batch-receipt-coalesced-followers rcpt) => 4)
        (check (single-flight-batch-receipt-saved-compute-bytes rcpt) => (fx* 4 32768))
        (check (single-flight-batch-receipt-linear-dma-leases rcpt) => 2)
        (check (single-flight-batch-receipt-linear-dma-releases rcpt) => 2)
        (check (single-flight-batch-receipt-double-free-faults rcpt) => 0)
        (check (single-flight-batch-receipt-cross-epoch-alias-faults rcpt) => 0)
        (check (cdr (assq 'a3 res)) => 'v-ep1)
        (check (cdr (assq 'b1 res)) => 'v-ep2)
        ;; Adversarial explicit double-release probe detected fail-closed
        (check (linear-dma-release-slot! pool 0) => #f)
        (check (linear-dma-pool-double-frees pool) => 1)))

    (test-case "PMQE-2..3 & HCPA-1..3: Open 4D Pareto quiescent LeanPoo.FFI evolution & Plane-0 holographic co-routing reject TOCTOU, mid-wave tearing, zombie DMA, and regressions"
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((env    (make-evolution-envelope 500 67108864 50000 105))
                   (floor  (make-evolution-cost-vector #t 50 4194304 4000 5))
                   (v0     (make-evolution-cost-vector #t 320 33554432 25000 80))
                   (v-reg  (make-evolution-cost-vector #t 200 33554432 25000 90)) ;; risk regresses 80 -> 90!
                   (v1     (make-evolution-cost-vector #t 240 25165824 20000 72))
                   (v2     (next-step-toward-shannon-floor floor v1))
                   (c3-h   (leanpoo-make-c3-graph
                             '(("BaseProto")
                               ("MicroQuantumMixin" "BaseProto")
                               ("HolographicCoroutingMixin" "BaseProto")
                               ("OestmSingleFlightMixin" "BaseProto")
                               ("OpenEdvmNode" "MicroQuantumMixin" "HolographicCoroutingMixin" "OestmSingleFlightMixin"))))
                   (obl-h  (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                   (gov    (pareto-governor-create env 'gen0 v0 #b11111))
                   (rec1   "edvm:open-node:gen1")
                   (dig1   (leanpoo-ffi-hash128-hex rec1))
                   (rec2   "edvm:open-node:gen2")
                   (dig2   (leanpoo-ffi-hash128-hex rec2)))
              ;; Irreflexivity & constructive open extensibility (`PMQE-2a`, `PMQE-2b`)
              (check (pareto-strictly-better? v0 v0) => #f)
              (check (pareto-headroom-above-floor? floor v1) => #t)
              (check (pareto-strictly-better? v2 v1) => #t)
              (check (pareto-strictly-better? v2 v0) => #t)
              ;; Reject single-axis risk regression (`PMQE-F2a`), TOCTOU, IPC marshaling, and mid-wave tearing
              (check (pareto-evolution-verdict-reason
                       (pareto-governor-propose-evolution!
                         gov 'reg v-reg rec1 (leanpoo-ffi-hash128-hex rec1) c3-h "OpenEdvmNode" obl-h #b01000 #b01000 0))
                     => 'pareto-or-envelope-rejected)
              (check (pareto-evolution-verdict-reason
                       (pareto-governor-propose-evolution!
                         gov 'toctou v1 rec1 "bad-digest" c3-h "OpenEdvmNode" obl-h #b01000 #b01000 0))
                     => 'toctou-or-ipc-rejected)
              (check (pareto-evolution-verdict-reason
                       (pareto-governor-propose-evolution!
                         gov 'ipc-tax v1 rec1 dig1 c3-h "OpenEdvmNode" obl-h #b01000 #b01000 64))
                     => 'toctou-or-ipc-rejected)
              (pareto-governor-enter-wave! gov)
              (check (pareto-evolution-verdict-reason
                       (pareto-governor-propose-evolution!
                         gov 'midwave v1 rec1 dig1 c3-h "OpenEdvmNode" obl-h #b01000 #b01000 0))
                     => 'midwave-non-quiescent-rejected)
              (pareto-governor-exit-wave! gov)
              ;; Quiescent multi-step open Pareto evolution chain (`gen0 -> gen1 -> gen2`) with `1/5` closePending
              (let ((ok1 (pareto-governor-propose-evolution!
                           gov 'gen1 v1 rec1 dig1 c3-h "OpenEdvmNode" obl-h #b01000 #b01000 0))
                    (ok2 (pareto-governor-propose-evolution!
                           gov 'gen2 v2 rec2 dig2 c3-h "OpenEdvmNode" obl-h #b10000 #b10000 0)))
                (check (pareto-evolution-verdict-admitted? ok1) => #t)
                (check (pareto-evolution-verdict-pending-mask ok1) => #b01000)
                (check (pareto-evolution-verdict-cert-mask ok1) => #b11111)
                (check (pareto-evolution-verdict-admitted? ok2) => #t)
                (check (pareto-evolution-verdict-generation ok2) => 2))))))

    (test-case "SIL-1..2: Cross-Silicon Shannon Channel POO Mixin (Apple UMA, NVIDIA Hopper, Ascend DaVinci) & 2-Bank Ping-Pong SRAM"
      (for-each
        (lambda (chan-proto)
          ;; Inherits Std.Contracts Shannon First Law + ThermodynamicContinuumMixin!
          (check (engine-contract-admissible? chan-proto 'edvm-audit) => #t)
          (check (.call chan-proto entropy-stratum 39322 #t 400) => 'ultra-calm)
          ;; Decode narrow batch m=1 -> asymmetric vector/AMX; wide batch m=32 -> matrix/Cube
          (let ((v-small (.call chan-proto route-compute-channel 1))
                (v-wide  (.call chan-proto route-compute-channel 32))
                (pp-ok   (.call chan-proto plan-pingpong-superwave 6 4096 8192 4096)))
            (check (silicon-channel-verdict-compute-channel v-small) => 'asymmetric-vector-or-amx)
            (check (silicon-channel-verdict-compute-channel v-wide) => 'ping-pong-matrix-or-cube)
            (check (pingpong-sram-plan-admissible-zero-hbm? pp-ok) => #t)
            (check (pingpong-sram-plan-superwave-hbm-bytes pp-ok) => 0)
            (check (fl> (pingpong-sram-plan-shannon-channel-gain pp-ok) 1.0) => #t)))
        (list AppleUmaChannelProto. NvidiaHopperChannelProto. AscendDavinciChannelProto.))))))
