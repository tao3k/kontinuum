;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Case:
;;; Zero-Legacy Residency-Adaptive Dispatch, Cut-Replay, Tier-3 NVMe Hydration,
;;; Multi-Choice Fanout, Context-Shield & Bounded Tape-Cache Governance
;;; (`REQ-DELC-50`, `RT-153..RT-159`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :std/test
        :std/sync/atomic
        :std/net/http/server
        (only-in :clan/poo/object .@ .o .+ .call)
        :tao3k/kontinuum/std/lease/dispatch-residency-governor
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/policy
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/multi-choice
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/server/wire/agent-context-shield
        :tao3k/kontinuum/reasoning/temporal-causality/store)

(export dispatch-residency-governor-test)

(defstruct drg-mock-resp (begun? written? last-status last-body) transparent: #t)

(defmethod {write! drg-mock-resp}
  (lambda (self status _headers body)
    (set! (drg-mock-resp-written? self) #t)
    (set! (drg-mock-resp-last-status self) status)
    (set! (drg-mock-resp-last-body self) body)
    (void)))

(defmethod {begin! drg-mock-resp}
  (lambda (self status _headers)
    (set! (drg-mock-resp-begun? self) #t)
    (set! (drg-mock-resp-last-status self) status)
    (error "drg-mock-resp: begin! must not be invoked on fail-closed 503 deny")))

(defmethod {redirect! drg-mock-resp}
  (lambda (_self _url _headers) (void)))

(defmethod {upgrade! drg-mock-resp}
  (lambda (_self _headers) (error "drg-mock-resp: upgrade! unused")))

(defmethod {proxy! drg-mock-resp}
  (lambda (_self) (error "drg-mock-resp: proxy! unused")))

(def (%make-drg-tripped-breaker)
  (let ((cb (make-residency-circuit-breaker 16384 display-hz: 60)))
    (circuit-breaker-force-trip! cb 'redteam-drg-test)
    cb))

(def (%make-drg-server-state)
  (make-server-state
    "test-drg-model" #f #f '#() #f #f #f #f (radix-create 'mock-arena 8)
    8 256 64 (* 2 1024 1024) 16 64
    (make-hash-table) (make-hash-table)
    (create-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'drg-q) #f '()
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

(def (%make-drg-mock-gen-req (rid : :string) (spec-w : :fixnum))
  (make-gen-req
    rid '#(1 2 3 4) 4 987654321 "prod"
    16 #f '() (parse-sampling-params (hash)) '() #f #f 0 1 0 #f #f
    (make-atomic-fxbox 0)
    #f #f #f #f #f -1 -1 '() 0 0 0 '() #f 0 #f #f 0.0 987654321 4 '() #f
    spec-w 1 0 #f #f
    0 0 0 0 0 2000 0 0 0.0 0 14695981039346656037
    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
    '() 0 (make-atomic-fxbox 0) (make-mutex 'drg-finv) '() 0
    (make-completion-fifo-gate 'drg-ev) #f '() #f
    (default-kv-scope) ""
    0 #f #f
    #f))

(def dispatch-residency-governor-test
  (test-suite "Zero-Legacy Residency-Adaptive Dispatch, Cut-Replay, Tier-3 Hydration, Fanout & Shield Closure (REQ-DELC-50)"

    (test-case "RT-159: Pure-Scheme POO + CLOS-MOP DispatchResidencyGovernor C4 precedence & lock-free telemetry"
      (let ((gov (make-dispatch-residency-governor)))
        (check (dispatch-residency-governor? gov) => #t)
        (check (dispatch-residency-governor? #f) => #f)
        (check (.@ (.@ gov policy) policy-name) => 'dispatch-residency-adaptive-c4)
        ;; Zero-GPU bypass always dominates even under breaker OPEN & critical pressure.
        (check (.call gov classify-mode #t #f 3) => 'zero-gpu-bypass)
        (check (.call gov classify-mode #f #f 0) => 'fail-closed-deny)
        (check (.call gov classify-mode #f #t 3) => 'fail-closed-deny)
        (check (.call gov classify-mode #f #t 2) => 'conservative-replay)
        (check (.call gov classify-mode #f #t 1) => 'pressure-contracted)
        (check (.call gov classify-mode #f #t 0) => 'adaptive-pareto)
        ;; Monotonic pure residency bounds.
        (check (dispatch-residency-disk-prefetch-limit #t 0) => 2)
        (check (dispatch-residency-disk-prefetch-limit #t 1) => 1)
        (check (dispatch-residency-disk-prefetch-limit #t 2) => 0)
        (check (dispatch-residency-disk-prefetch-limit #f 0) => 0)
        (check (dispatch-residency-adaptive-spec-cap 8 #t 0) => 8)
        (check (dispatch-residency-adaptive-spec-cap 8 #t 1) => 4)
        (check (dispatch-residency-adaptive-spec-cap 8 #t 2) => 0)
        (check (dispatch-residency-fanout-width-cap 8 #t 0) => 8)
        (check (dispatch-residency-fanout-width-cap 8 #t 1) => 4)
        (check (dispatch-residency-fanout-width-cap 8 #t 2) => 1)
        (check (dispatch-residency-fanout-width-cap 8 #t 3) => 0)
        (check (dispatch-residency-shield-ttl-ms 9999999999 #f #t #t 0) => 3600000)
        (check (dispatch-residency-shield-ttl-ms 9999999999 #f #t #t 1) => 300000)
        (check (dispatch-residency-shield-ttl-ms 9999999999 #f #t #t 2) => 60000)
        (check (dispatch-residency-shield-ttl-ms 9999999999 #f #t #f 0) => 15000)
        (.call gov record-replay-deny!)
        (.call gov record-disk-hydrate-skip!)
        (.call gov record-mode-spec-collapse!)
        (.call gov record-fanout-deny!)
        (.call gov record-shield-pin-demotion!)
        (.call gov record-shield-ttl-clamp!)
        (.call gov record-tape-eviction!)
        (.call gov record-policy-adapt!)
        (let ((tel (.call gov telemetry-alist)))
          (check (cdr (assq 'replay-denials tel)) => 1)
          (check (cdr (assq 'disk-hydrate-skips tel)) => 1)
          (check (cdr (assq 'mode-spec-collapses tel)) => 1)
          (check (cdr (assq 'fanout-denials tel)) => 1)
          (check (cdr (assq 'shield-pin-demotions tel)) => 1)
          (check (cdr (assq 'shield-ttl-clamps tel)) => 1)
          (check (cdr (assq 'tape-evictions tel)) => 1)
          (check (cdr (assq 'policy-adapts tel)) => 1))))

    (test-case "RT-153: replay-checkpoint-prefix! fails closed with 0 GPU batches under tripped ResidencyWaveGuard"
      (let* ((st (%make-drg-server-state))
             (req (%make-drg-mock-gen-req "drg-replay-1" 4))
             (old-cb (residency-wave-guard-circuit-breaker))
             (cb (%make-drg-tripped-breaker))
             (before-denials (hash-ref (online-solver-metrics) "replay_pressure_denials" 0)))
        (try
          (residency-wave-guard-attach-circuit-breaker! cb)
          ;; Must fail closed BEFORE touching s.arena or s.engine!
          (check (replay-checkpoint-prefix! st req) => #f)
          (check (gen-req-seq req) => #f)
          (check (fx> (hash-ref (online-solver-metrics) "replay_pressure_denials" 0)
                      before-denials)
                 => #t)
          (finally
            (residency-wave-guard-attach-circuit-breaker! old-cb)))))

    (test-case "RT-154: Tier-3 NVMe->HBM hydration gates enforce uniform floor pressure across all entrypoints"
      (check (dispatch-residency-disk-hydrate-admissible? #t 0) => #t)
      (check (dispatch-residency-disk-hydrate-admissible? #t 1) => #t)
      (check (dispatch-residency-disk-hydrate-admissible? #t 2) => #f)
      (check (dispatch-residency-disk-hydrate-admissible? #f 0) => #f)
      (let ((st (%make-drg-server-state)))
        (try
          (kv-disk-set-floor-pressure-fn! (lambda () 2))
          (check (kv-disk-prefetch-pending-reqs! st (lambda (_g) "scope")) => 0)
          (check (kv-disk-prefetch-prefix-async! "r1" #f 16 '#(1 2 3 4) 4 "scope") => #f)
          (let-values (((s1 n1 _m1) (kv-disk-restore-prefix! #f 16 '#(1 2 3 4) 4 "scope")))
            (check s1 => #f)
            (check n1 => 0))
          (let-values (((s2 n2 _m2) (kv-disk-hydrate-cartridge! #f 16 (make-u32vector 4 1) 4 "scope")))
            (check s2 => #f)
            (check n2 => 0))
          (finally
            (kv-disk-set-floor-pressure-fn! #f)))))

    (test-case "RT-155: mode-selector select-wave-plan! collapses to zero-spec (w_r=0, pre-staged=#f) under tripped breaker"
      (let* ((st (%make-drg-server-state))
             (r1 (%make-drg-mock-gen-req "drg-ms-1" 4))
             (r2 (%make-drg-mock-gen-req "drg-ms-2" +mode-auto+))
             (old-cb (residency-wave-guard-circuit-breaker))
             (cb (%make-drg-tripped-breaker)))
        (reset-mode-selector-stats!)
        (try
          (residency-wave-guard-attach-circuit-breaker! cb)
          (let ((plan (select-wave-plan! st (list r1 r2))))
            (check (wave-plan-mode plan) => 'm1)
            (check (wave-plan-use-spec? plan) => #f)
            (check (wave-plan-pre-staged? plan) => #f)
            (check (wave-plan-w-vec plan) => '#(0 0))
            (check (wave-plan-total-rows plan) => 2)
            (check (hash-ref (mode-selector-metrics) "pressure_collapses" 0) => 1))
          (finally
            (residency-wave-guard-attach-circuit-breaker! old-cb)))))

    (test-case "RT-156: multi-choice submit-and-serve-multi! fails closed with pre-SSE HTTP 503 and 0 enqueued siblings"
      (let* ((st (%make-drg-server-state))
             (resp (make-drg-mock-resp #f #f #f #f))
             (old-cb (residency-wave-guard-circuit-breaker))
             (cb (%make-drg-tripped-breaker))
             (before-denials (hash-ref (multi-choice-metrics) "pressure_denials" 0)))
        (try
          (residency-wave-guard-attach-circuit-breaker! cb)
          (submit-and-serve-multi!
            st resp #t "drg-mc-503" "hello world" 16 #t 4
            #f #f #f #f #f "prod" 0 0 0 #f #f #f #f #f #f '() #f
            (parse-sampling-params (hash)) 0 #f)
          (check (drg-mock-resp-begun? resp) => #f)
          (check (drg-mock-resp-written? resp) => #t)
          (check (drg-mock-resp-last-status resp) => Service-Unavailable)
          (check (atomic-fxbox-ref (server-state-queued-reqs st) (memory-order acquire)) => 0)
          (check (fx> (hash-ref (multi-choice-metrics) "pressure_denials" 0) before-denials) => #t)
          (finally
            (residency-wave-guard-attach-circuit-breaker! old-cb)))))

    (test-case "RT-157: agent-context-shield clamps hostile TTL & demotes cartridge pin under tripped breaker"
      (let* ((old-cb (residency-wave-guard-circuit-breaker))
             (cb (%make-drg-tripped-breaker))
             (scope (default-kv-scope))
             (msgs (list (hash ("role" "system") ("content" "You are a deterministic verifier."))
                         (hash ("role" "user") ("content" "Verify residency gate."))))
             (obj (hash ("kv_cartridge" (hash ("id" "cart-hot") ("pin" #t) ("ttl_ms" 9999999999))))))
        (reset-agent-shield-metrics!)
        (try
          (residency-wave-guard-attach-circuit-breaker! cb)
          (let-values (((_p _rcpt eff-ttl)
                        (compile-agent-shield-request! obj msgs #f "qwen" scope #f #f)))
            (check (fx<= eff-ttl +drg-ttl-cap-critical-ms+) => #t)
            (check (fx>= eff-ttl +drg-min-shield-ttl-ms+) => #t)
            (let ((m (agent-shield-metrics)))
              (check (hash-ref m "cartridge_pin_demotions" 0) => 1)
              (check (hash-ref m "ttl_pressure_clamps" 0) => 1)
              (check (hash-ref m "cartridge_pin_requests" 0) => 0)))
          (finally
            (residency-wave-guard-attach-circuit-breaker! old-cb)))))

    (test-case "RT-158: graph-dispatch-encoder adapts POO DispatchPolicy & bounds compiled tape cache"
      (let* ((small-pol (.+ DispatchPolicy. (.o tape-cache-max-entries: 3)))
             (enc (new-graph-tape-encoder
                    0
                    (lambda (_i _u) 0)
                    (lambda (_l _n _sk _ht _tt _hb _b64) 0)
                    (lambda (_u nd _m) nd)
                    (lambda (ws)
                      (u32vector-set! ws 0 0)
                      (u32vector-set! ws 1 0)
                      (u32vector-set! ws 2 0)
                      (u32vector-set! ws 3 0)
                      0)
                    small-pol)))
        ;; Submit 5 distinct batch sizes into a capacity-3 tape cache -> strictly bounded <= 3!
        (for-each (lambda (b) (graph-tape-submit-range! enc 0 0 b 0 0 0)) '(1 2 3 4 5))
        (let ((st (graph-tape-cache-stats enc)))
          (check (fx<= (.@ st cached-tapes) 3) => #t))
        ;; Residency pressure adaptation contracts wide-batch ceilings & invalidates cached tapes!
        (let ((adapted (graph-tape-adapt-residency! enc DispatchPolicy. #t 2)))
          (check (fx<= (.@ adapted lm-spec-max-batch) 8) => #t)
          (check (fx<= (.@ adapted mv8-max-batch) 4) => #t)
          (check (fx<= (.@ adapted gdn-readonly-max-b) 2) => #t)
          (check (.@ (graph-tape-cache-stats enc) cached-tapes) => 0))))))
