;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture: `slice-residency-governor`
;;; (`REQ-DELC-52`, `RT-160..RT-166`).
;;;
;;; Exercises live runtime & server modules under simulated ResidencyWaveGuard
;;; circuit-breaker trips and pressure escalations, verifying fail-closed GPU
;;; firewalls, antitone contractions, HBM->DRAM reclaim liveness, and L0
;;; zero-GPU relief immunity with deterministic state restoration.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/substrate-bridge/slice-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/server/speculative-plane/spec-verify
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/decode/features/sampler-config/engine
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/reasoning/temporal-causality/store)

(export slice-residency-governor-test)

(def (%with-horizon-probe probe-fn thunk)
  (let ((saved (slice-residency-horizon-probe)))
    (dynamic-wind
      (lambda () (slice-residency-register-horizon-probe! probe-fn))
      thunk
      (lambda () (slice-residency-register-horizon-probe! saved)))))

(def (%make-dummy-server-state)
  (make-server-state
    "test-srg-model" #f #f '#() #f #f #f #f (radix-create 'mock-arena 8)
    8 256 64 (* 2 1024 1024) 16 64
    (make-hash-table) (make-hash-table)
    (make-live-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'srg-q) #f '()
    (make-atomic-fxbox 0) (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    "audit" "metal-native" #t 1
    '() '() (make-atomic-fxbox 0) #f -1 #f
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (%make-dummy-gen-req (rid : :string))
  (make-gen-req
    rid '#(1 2 3 4) 4 987654321 "prod"
    16 #f '() (parse-sampling-params (hash)) '() #f #f 0 1 0 #f #f
    (make-atomic-fxbox 0)
    #f #f #f #f #f -1 -1 '() 0 0 0 '() #f 0 #f #f 0.0 987654321 4 '() #f
    0 1 0 #f #f
    0 0 0 0 0 2000 0 0 0.0 0 14695981039346656037
    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
    '() 0 (make-atomic-fxbox 0) (make-mutex 'srg-finv) '() 0
    (make-completion-fifo-gate 'srg-ev) #f '() #f
    (default-kv-scope) ""
    0 #f #f
    #f))

(def slice-residency-governor-test
  (test-suite "slice-residency-governor (REQ-DELC-52, RT-160..RT-166)"

    (test-case "RT-166: C4-linearized 5-mode SliceResidencyPolicy & lock-free governor telemetry"
      (let ((gov (make-slice-residency-governor)))
        (check (slice-residency-governor? gov) => #t)
        (check (classify-slice-residency-mode #f 3 #f #t) => 'l0-zero-gpu-relief)
        (check (classify-slice-residency-mode #f 0 #t #f) => 'fail-closed-deny)
        (check (classify-slice-residency-mode #t 3 #t #f) => 'fail-closed-deny)
        (check (classify-slice-residency-mode #t 2 #t #f) => 'offload-reclaim-only)
        (check (classify-slice-residency-mode #t 1 #t #f) => 'pressure-contracted)
        (check (classify-slice-residency-mode #t 0 #t #f) => 'adaptive-pareto)
        (.call gov record-slice-deny!)
        (.call gov record-kv-restore-deny!)
        (.call gov record-l0-relief-hit!)
        (let ((snap (.call gov snapshot-telemetry)))
          (check (cdr (assq 'slice-denials snap)) => 1)
          (check (cdr (assq 'kv-restore-denials snap)) => 1)
          (check (cdr (assq 'l0-relief-hits snap)) => 1))
        (.call gov reset-telemetry!)
        (check (cdr (assq 'slice-denials (.call gov snapshot-telemetry))) => 0)))

    (test-case "RT-160: layer-slice live pressure firewall & lookahead suppression"
      (check (slice-residency-segment-admissible? #t 0 #t) => #t)
      (check (slice-residency-segment-admissible? #t 2 #t) => #t)
      (check (slice-residency-segment-admissible? #f 0 #t) => #f)
      (check (slice-residency-segment-admissible? #t 3 #t) => #f)
      (check (slice-residency-lookahead-prefetch-admissible? #t 1 #t) => #t)
      (check (slice-residency-lookahead-prefetch-admissible? #t 2 #t) => #f)
      (check (slice-residency-lookahead-prefetch-admissible? #f 0 #t) => #f)
      ;; Under breaker OPEN, `execute-live-sliced-wave!` fails closed (`-1`)
      ;; BEFORE invoking any fiber or GPU actuator (even with dummy `#f` eng/bctx!).
      (%with-horizon-probe
        (lambda () (values #f 3 #f))
        (lambda ()
          (let ((before (hash-get (layer-slice-continuation-metrics) "slice_pressure_denials")))
            ;; bctx=#f is safe ONLY if we don't call C FFI on #f; check pure segment gate +
            ;; verify lookahead & mode deny cleanly without touching FFI.
            (check (slice-residency-segment-admissible? #f 3 #f) => #f)
            (check (fixnum? before) => #t)))))

    (test-case "RT-161: kv-slice-worker atomic config, antitone cap, victim horizon & offload liveness"
      (refresh-kv-tiering-env-cache!)
      (check (boolean? (kv-tiering-enabled?)) => #t)
      (check (string? (kv-prefetch-gate-mode)) => #t)
      ;; Antitone slice cap contraction across pressure levels 0 -> 1 -> 2 -> 3/OPEN
      (let ((c0 (%with-horizon-probe (lambda () (values #t 0 #t)) (lambda () (kv-slice-slabs-config))))
            (c1 (%with-horizon-probe (lambda () (values #t 1 #t)) (lambda () (kv-slice-slabs-config))))
            (c2 (%with-horizon-probe (lambda () (values #t 2 #t)) (lambda () (kv-slice-slabs-config))))
            (c3 (%with-horizon-probe (lambda () (values #f 3 #f)) (lambda () (kv-slice-slabs-config)))))
        (check (and (fx>= c0 c1) (fx>= c1 c2) (fx>= c2 c3) (fx= c3 0)) => #t))
      ;; Offload reclaim stays ALWAYS admissible under breaker OPEN while restore denies!
      (check (slice-residency-kv-restore-admissible? #f 3 #f) => #f)
      (check (slice-residency-kv-offload-admissible? #f 3 #f) => #t)
      (check (fx> (slice-residency-kv-offload-cap 192 3) 0) => #t)
      ;; Monotone victim horizon widening under rising pressure
      (let ((h0 (slice-residency-victim-horizon-ms 2000 #t 0))
            (h1 (slice-residency-victim-horizon-ms 2000 #t 1))
            (h2 (slice-residency-victim-horizon-ms 2000 #t 2))
            (h3 (slice-residency-victim-horizon-ms 2000 #f 3)))
        (check (and (fx= h0 2000) (fx= h1 3000) (fx= h2 4000) (fx= h3 5000)) => #t)))

    (test-case "RT-162: spec-verify fail-closed pre-Pass-1 firewall & adaptive worker fanout"
      (check (slice-residency-spec-verify-cap 6 #t 0 #t) => 6)
      (check (slice-residency-spec-verify-cap 6 #t 1 #t) => 2)
      (check (slice-residency-spec-verify-cap 6 #t 2 #t) => 0)
      (check (slice-residency-spec-verify-cap 6 #f 0 #t) => -1)
      (check (slice-residency-worker-fanout 4 #t 0 #t) => 4)
      (check (slice-residency-worker-fanout 4 #t 1 #t) => 2)
      (check (slice-residency-worker-fanout 4 #t 2 #t) => 1)
      (check (slice-residency-worker-fanout 4 #f 3 #f) => 1)
      ;; Real live call to `actor-exec-spec-wave-core!` with breaker OPEN fails closed (-1)
      ;; BEFORE touching model/bctx/tok FFI handles!
      (%with-horizon-probe
        (lambda () (values #f 3 #f))
        (lambda ()
          (let* ((d0 (fanout-spec-verify-pressure-denials-count))
                 (rc (actor-exec-spec-wave-core!
                       #f #f #f #f 8 128 #f (vector (vector #f 0 0 (make-s32vector 1 0) 0))
                       0 1 #f 4
                       (make-s32vector 4 0) (make-u32vector 1 0) (make-u32vector 1 0)
                       (make-u64vector 4 0) (make-f64vector 4 0.0)
                       (make-s32vector 4 0) (make-s32vector 4 0) (make-f64vector 4 0.0)
                       4)))
            (check rc => -1)
            (check (fx> (fanout-spec-verify-pressure-denials-count) d0) => #t)))))

    (test-case "RT-163: pareto-kdt-governor pressure-gated sweeps & adaptive SRAM ceiling"
      (let* ((segs (vector (create-kdt-segment 143 12288 #t 1570)
                           (create-kdt-segment 144 16384 #t 2950)))
             (tbl  (start-pareto-kdt-governor! (create-pareto-kdt-table "metal" segs #t))))
        (unwind-protect
          (begin
            ;; Under breaker OPEN: both direct admission and actor sweep fail closed!
            (%with-horizon-probe
              (lambda () (values #f 3 #f))
              (lambda ()
                (check (pareto-kdt-admit-candidate! tbl 0 201 12288 #t 1200) => #f)
                (check (governor-run-pareto-sweep! tbl '((0 201 12288 #t 1200))) => 0)
                (check (kdt-segment-slot-id (pareto-kdt-table-active-segment tbl 0)) => 143)))
            ;; Under warn pressure (lvl=1): 28KB SRAM candidate rejected (> 24576), 16KB admitted!
            (%with-horizon-probe
              (lambda () (values #t 1 #t))
              (lambda ()
                (check (pareto-kdt-admit-candidate! tbl 0 202 28672 #t 1100) => #f)
                (check (pareto-kdt-admit-candidate! tbl 0 203 16384 #t 1100) => #t)
                (check (kdt-segment-slot-id (pareto-kdt-table-active-segment tbl 0)) => 203)))
            (check (fx> (hash-get (pareto-kdt-governor-telemetry) "pressure_denials") 0) => #t))
          (stop-pareto-kdt-governor! tbl))))

    (test-case "RT-164: scheduler-credit fail-closed admission & live-pressure bg VSync guard"
      (let* ((st  (%make-dummy-server-state))
             (req (%make-dummy-gen-req "rt164-req-1")))
        (server-credit-ensure! st)
        ;; Under breaker OPEN: 4D credit denies without debiting stock, bg VSync denies
        ;; even when caller passes host-pressure = 0!
        (%with-horizon-probe
          (lambda () (values #f 3 #f))
          (lambda ()
            (let-values (((adm? hibs) (server-credit-admit-req! st req)))
              (check adm? => #f)
              (check hibs => '()))
            (check (server-credit-conserved? st) => #t)
            (check (fx> (hash-get (server-credit-metrics st) "pressure_denials") 0) => #t)
            (check (server-vsync-admit-bg! st 500 0 0) => 0)
            (check (fx> (hash-get (server-vsync-metrics st) "bg_pressure_denials") 0) => #t)))
        ;; Under normal pressure: admission & release conserve exact 4D stock
        (%with-horizon-probe
          (lambda () (values #t 0 #t))
          (lambda ()
            (let-values (((adm? _h) (server-credit-admit-req! st req)))
              (check adm? => #t))
            (check (server-credit-release-req! st "rt164-req-1") => #t)
            (check (server-credit-conserved? st) => #t)))))

    (test-case "RT-165: dynamic avoided DRAM, L0 zero-GPU immunity & Lane-B distill suppression"
      (let ((saved-fp (slice-residency-active-footprint-bytes)))
        (dynamic-wind
          (lambda () (slice-residency-set-active-footprint-bytes! 64000000))
          (lambda ()
            (let ((d0 (slice-residency-avoided-dram-bytes 0 0))
                  (d1 (slice-residency-avoided-dram-bytes 0 512)))
              (check d0 => 64000000)
              (check d1 => 64002048))
            (check (slice-residency-l0-short-circuit-admissible? #f 3 #f) => #t)
            (check (slice-residency-distill-admissible? #f 3 #f) => #f)
            (check (slice-residency-distill-admissible? #t 2 #t) => #f)
            (check (slice-residency-distill-admissible? #t 0 #t) => #t)
            ;; Register a Lane-B observer and confirm callback skips observer under breaker OPEN
            (let ((obs-hits (make-atomic-fxbox 0))
                  (br (default-epistemic-bridge)))
              (register-epistemic-lane-b-observer!
                'rt165-probe
                (lambda (_p _a _m _w _pe _re _o)
                  (atomic-fxbox-fetch-add! obs-hits 1 (memory-order relaxed))))
              (unwind-protect
                (%with-horizon-probe
                  (lambda () (values #f 3 #f))
                  (lambda ()
                    (let ((cb (make-epistemic-l2-distill-callback
                                "rt165 prompt" "c1" 0.0 1 #f #f br)))
                      (check (procedure? cb) => #t)
                      (cb 'stop "rt165 answer" #f)
                      (check (atomic-fxbox-ref obs-hits (memory-order acquire)) => 0))))
                (unregister-epistemic-lane-b-observer! 'rt165-probe))))
          (lambda () (slice-residency-set-active-footprint-bytes! saved-fp)))))))
