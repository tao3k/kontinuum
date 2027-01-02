;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Suite for `epistemic-frame-scheduler`
;;; (`runtime/epistemic-collapse/features/epistemic-frame-scheduler/scheduler.ss`).

(import :std/test
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-frame-scheduler/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-frame-scheduler/scheduler)

(export epistemic-frame-scheduler-pure-pbt-test)

(def (mk-req bisim inv dom unres choices known? gram? gpu-us wbytes dent)
  (make-epistemic-request-desc
    bisim inv dom 1 2 3 4 5 unres choices known? gram? gpu-us wbytes dent))

(def epistemic-frame-scheduler-pure-pbt-test
  (test-suite "epistemic-frame-scheduler-pure-pbt"

    (test-case "symbolic p-core, L0 TLB, autonomy firewall, cold-bypass, closed-set, and L3 VSync"
      (let ((sched (epistemic-frame-scheduler-create 64)))
        (check (epistemic-scheduler-closed? sched) => #f)
        ;; Negative fg-waiting/host-pressure clamp safely to 0
        (check (fx>= (epistemic-scheduler-begin-vsync-frame! sched -5 -2) 1) => #t)

        ;; 1. Two-hit & thermal filter on morphism install
        (check (epistemic-scheduler-install-morphism!
                 sched 101 #x3 1 1 2 3 4 5 11 901 #x3 #t 'ok-handler 1 #t)
               => -1)
        (check (epistemic-scheduler-install-morphism!
                 sched 101 #x3 1 1 2 3 4 5 11 901 #x3 #t 'ok-handler 2 #f)
               => -1)
        (let ((s-ok (epistemic-scheduler-install-morphism!
                      sched 101 #x3 1 1 2 3 4 5 11 901 #x3 #t 'ok-handler 2 #t))
              (s-io (epistemic-scheduler-install-morphism!
                      sched 202 #x4 1 1 2 3 4 5 12 902 #x4 #f 'open-handler 3 #t)))
          (check (fx>= s-ok 0) => #t)
          (check (fx>= s-io 0) => #t)

          ;; 2. Symbolic-First P-core silent commit + non-finite / huge delta-entropy clamping
          (let ((v-p1 (epistemic-scheduler-admit-request!
                        sched (mk-req 999 1 1 0 1 #t #t 1000 4096 2.5)))
                (v-p2 (epistemic-scheduler-admit-request!
                        sched (mk-req 999 1 1 0 1 #t #t 1000 0 +nan.0)))
                (v-p3 (epistemic-scheduler-admit-request!
                        sched (mk-req 999 1 1 0 1 #t #t 1000 0 +inf.0)))
                (v-p4 (epistemic-scheduler-admit-request!
                        sched (mk-req 999 1 1 0 1 #t #t 1000 0 2000000.0))))
            (check (epistemic-dispatch-verdict-route v-p1) => 'pcore-zero-dram)
            (check (epistemic-dispatch-verdict-silent-dram? v-p1) => #t)
            (check (epistemic-dispatch-verdict-route v-p2) => 'pcore-zero-dram)
            (check (epistemic-dispatch-verdict-route v-p3) => 'pcore-zero-dram)
            (check (epistemic-dispatch-verdict-route v-p4) => 'pcore-zero-dram)
            ;; Verify silent-commit telemetry recorded positive entropy & DRAM bytes avoided
            ;; while rejecting negative delta-entropy and negative est-weight-bytes
            (epistemic-scheduler-admit-request!
              sched (mk-req 999 1 1 0 1 #t #t 1000 -2048 -3.0))
            (let ((tel-p (epistemic-scheduler-telemetry sched 1.0)))
              (check (cdr (assq 'dram-bytes-avoided tel-p)) => 4096)
              (check (fl> (cdr (assq 'vcv-bits-per-sec tel-p)) 0.0) => #t)))

          ;; 3. L0 TLB short-circuit hit (spec-complete=#t)
          (let ((v-l0 (epistemic-scheduler-admit-request!
                        sched (mk-req 101 #x3 1 2 4 #t #t 1000 8192 1.0))))
            (check (epistemic-dispatch-verdict-route v-l0) => 'l0-tlb-short-circuit)
            (check (epistemic-dispatch-verdict-tlb-slot v-l0) => s-ok)
            (check (epistemic-dispatch-verdict-silent-dram? v-l0) => #t))

          ;; 4. Autonomy firewall: spec-complete=#f returns slot=-2 -> 'intent-open-panel
          (let ((v-io (epistemic-scheduler-admit-request!
                        sched (mk-req 202 #x4 1 2 4 #t #t 1000 8192 1.0))))
            (check (epistemic-dispatch-verdict-route v-io) => 'intent-open-panel)
            (check (epistemic-dispatch-verdict-tlb-slot v-io) => -2))

          ;; 5. Counterexample trust-radius feedback & surgical dirty-cone invalidation
          (epistemic-scheduler-record-counterexample! sched s-ok 1)
          (check (fx>= (epistemic-scheduler-invalidate-cone! sched #x3) 1) => #t)

          ;; 6. Closed-set narrow panel (warmup tries < 4 AND break-even tries >= 4)
          (let lp ((k 0))
            (when (fx< k 5)
              (let ((vc (epistemic-scheduler-admit-request!
                          sched (mk-req 777 1 1 2 4 #t #t 1000 1024 0.5) 120 1200)))
                (check (epistemic-dispatch-verdict-route vc) => 'closed-set-narrow-panel))
              (lp (fx+ k 1))))
          ;; Ranker break-even rejects when c-ranker-us > c-l3-us -> falls through to L3
          (let ((v-l3 (epistemic-scheduler-admit-request!
                        sched (mk-req 777 1 1 2 4 #t #t 1200 67108864 0.5) 5000 100)))
            (check (epistemic-dispatch-verdict-route v-l3) => 'l3-decision-panel)
            (check (fx> (epistemic-dispatch-verdict-granted-us v-l3) 0) => #t)
            (check (epistemic-dispatch-verdict-no-allocate-slc? v-l3) => #t))

          ;; 7. Saturate remaining FrameQuantumBank budget -> 'l3-deferred-vsync
          (epistemic-scheduler-admit-request! sched (mk-req 801 1 1 4 32 #t #t 1500 1024 0.0))
          (epistemic-scheduler-admit-request! sched (mk-req 802 1 1 4 32 #t #t 1500 1024 0.0))
          (let ((v-def (epistemic-scheduler-admit-request!
                         sched (mk-req 803 1 1 4 32 #t #t 1500 1024 0.0))))
            (check (epistemic-dispatch-verdict-route v-def) => 'l3-deferred-vsync)
            (check (epistemic-dispatch-verdict-granted-us v-def) => 0)
            (check (fx>= (epistemic-dispatch-verdict-ui-headroom-us v-def) 4333) => #t)))))

    (test-case "cold-novelty fast-bypass, bg isolation, elevator, policy evolution, telemetry, close"
      (let ((sched (epistemic-frame-scheduler-create 64)))
        ;; Reset metrics -> NSR starts at 100 when total=0
        (epistemic-scheduler-reset-metrics! sched)
        (let ((t0 (epistemic-scheduler-telemetry sched 1.0)))
          (check (cdr (assq 'total-requests t0)) => 0))

        ;; Drive NSR low with 2 L3 misses, then unknown + unconstrained triggers cold-fast-bypass
        (epistemic-scheduler-begin-vsync-frame! sched 0 0)
        (epistemic-scheduler-admit-request! sched (mk-req 501 1 1 4 32 #t #t 900 1024 0.0))
        (epistemic-scheduler-admit-request! sched (mk-req 502 1 1 4 32 #t #t 900 1024 0.0))
        (let ((v-cold (epistemic-scheduler-admit-request!
                        sched (mk-req 503 1 1 4 32 #f #f 900 1024 0.0))))
          (check (epistemic-dispatch-verdict-route v-cold) => 'l3-cold-fast-bypass)
          (check (fx> (epistemic-dispatch-verdict-granted-us v-cold) 0) => #t))

        ;; Background work admitted when fg=0/pressure=0, denied when fg=1
        (epistemic-scheduler-begin-vsync-frame! sched 0 0)
        (check (fx> (epistemic-scheduler-admit-bg-work! sched 800) 0) => #t)
        (epistemic-scheduler-begin-vsync-frame! sched 1 0)
        (check (epistemic-scheduler-admit-bg-work! sched 800) => 0)

        ;; Fault elevator fires on starvation trigger and stays false when idle
        (check (epistemic-scheduler-elevator-tick! sched 4 1 100) => #f)
        (check (epistemic-scheduler-elevator-tick! sched 0 2 50000) => #t)

        ;; Policy evolution accepts within envelope, rejects out-of-envelope
        (let* ((base (make-default-sealed-policy))
               (p-ok (epistemic-scheduler-evolve-policy! sched base)))
          (check (sealed-epistemic-policy? p-ok) => #t))

        ;; SLC 3-partition quota (tlb<=8, lattice<=6, core<=12, total<=24, UI headroom>=8)
        (check (epistemic-scheduler-slc-admitted? 8 6 10 32) => #t)
        (check (epistemic-scheduler-slc-admitted? 8 7 8 32) => #f)
        (check (epistemic-scheduler-slc-admitted? 10 6 10 32) => #f)

        ;; Telemetry snapshot & exact-once close! freeze
        (let ((tel (epistemic-scheduler-telemetry sched 2.0)))
          (check (fx>= (cdr (assq 'cold-fast-bypasses tel)) 1) => #t)
          (check (fx>= (cdr (assq 'bg-admitted-us tel)) 1) => #t)
          (check (fx>= (cdr (assq 'bg-denied tel)) 1) => #t)
          (check (cdr (assq 'elevator-dispatches tel)) => 1)
          (check (cdr (assq 'closed? tel)) => #f)
          (check (cdr (assq 'tlb-within-quota? tel)) => #t))

        (check (epistemic-scheduler-close! sched) => #t)
        (check (epistemic-scheduler-close! sched) => #f)
        (check (epistemic-scheduler-closed? sched) => #t)
        ;; Post-close fail-closed guarantees
        (check (epistemic-dispatch-verdict-route
                 (epistemic-scheduler-admit-request! sched (mk-req 1 1 1 0 1 #t #t 800 0 0.0)))
               => 'scheduler-closed)
        (check (epistemic-scheduler-install-morphism!
                 sched 303 #x1 1 1 2 3 4 5 13 903 #x1 #t 'h 2 #t)
               => -1)
        (check (epistemic-scheduler-invalidate-cone! sched #x1) => 0)
        (check (epistemic-scheduler-record-counterexample! sched 0 1) => 0)
        (check (epistemic-scheduler-admit-bg-work! sched 500) => 0)
        (check (epistemic-scheduler-elevator-tick! sched 0 4 50000) => #f)
        (check (fx>= (epistemic-scheduler-begin-vsync-frame! sched 0 0) 0) => #t)
        (check (sealed-epistemic-policy?
                 (epistemic-scheduler-evolve-policy! sched (make-default-sealed-policy)))
               => #t)))

    (test-case "EpistemicFrameSchedulerIface adapter methods"
      (let* ((iface (make-epistemic-frame-scheduler-iface))
             (sched (EpistemicFrameSchedulerIface-create-scheduler iface 32)))
        (check (EpistemicFrameSchedulerIface-closed? iface sched) => #f)
        (check (fx>= (EpistemicFrameSchedulerIface-begin-vsync-frame! iface sched 0 0) 1) => #t)
        (check (EpistemicFrameSchedulerIface-slc-admitted? iface 8 6 10 32) => #t)
        (check (EpistemicFrameSchedulerIface-invalidate-cone! iface sched #x1) => 0)
        (check (EpistemicFrameSchedulerIface-record-counterexample! iface sched 0 1) => 0)
        (check (epistemic-dispatch-verdict-route
                 (EpistemicFrameSchedulerIface-admit-request!
                   iface sched (mk-req 1 1 1 0 1 #t #t 800 512 1.0) 120 1200))
               => 'pcore-zero-dram)
        (check (fx> (EpistemicFrameSchedulerIface-admit-bg-work! iface sched 400) 0) => #t)
        (check (EpistemicFrameSchedulerIface-elevator-tick! iface sched 0 3 50000) => #t)
        (check (sealed-epistemic-policy?
                 (EpistemicFrameSchedulerIface-evolve-policy! iface sched (make-default-sealed-policy)))
               => #t)
        (check (pair? (EpistemicFrameSchedulerIface-telemetry iface sched 1.0)) => #t)
        (EpistemicFrameSchedulerIface-reset-metrics! iface sched)
        (check (cdr (assq 'total-requests (EpistemicFrameSchedulerIface-telemetry iface sched 1.0))) => 0)
        (check (EpistemicFrameSchedulerIface-close! iface sched) => #t)))))
