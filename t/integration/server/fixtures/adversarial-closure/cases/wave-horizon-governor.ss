;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Case:
;;; Zero-Legacy Speculative, Prefill, Shadow-DRAM & Causal-Dispatch
;;; Wave-Horizon Governance (`REQ-DELC-49`, `RT-146..RT-152`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :std/test
        :std/sync/atomic
        :std/net/http/server
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/scheduler-plane/causal-dispatch
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/offload
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-core
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-coalesced
        :tao3k/kontinuum/server/wire/spec-decode-step
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/reasoning/evidence/store)

(export wave-horizon-governor-test)

(defstruct wh-mock-resp (begun? written? last-status last-body) transparent: #t)

(defmethod {write! wh-mock-resp}
  (lambda (self status _headers body)
    (set! (wh-mock-resp-written? self) #t)
    (set! (wh-mock-resp-last-status self) status)
    (set! (wh-mock-resp-last-body self) body)
    (void)))

(defmethod {begin! wh-mock-resp}
  (lambda (self status _headers)
    (set! (wh-mock-resp-begun? self) #t)
    (set! (wh-mock-resp-last-status self) status)
    (error "wh-mock-resp: begin! must not be invoked on pre-SSE 503 deny")))

(defmethod {redirect! wh-mock-resp}
  (lambda (_self _url _headers) (void)))

(defmethod {upgrade! wh-mock-resp}
  (lambda (_self _headers) (error "wh-mock-resp: upgrade! unused")))

(defmethod {proxy! wh-mock-resp}
  (lambda (_self) (error "wh-mock-resp: proxy! unused")))

(def (%make-tripped-breaker)
  (let ((cb (make-residency-circuit-breaker 16384 display-hz: 60)))
    (circuit-breaker-force-trip! cb 'redteam-test)
    cb))

(def (%make-wh-server-state)
  (make-server-state
    "test-wh-model" #f #f '#() #f #f #f #f (radix-create 'mock-arena 8)
    8 256 64 (* 2 1024 1024) 16 64
    (make-hash-table) (make-hash-table)
    (create-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'wh-q) #f '()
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

(def wave-horizon-governor-test
  (test-suite "Zero-Legacy Speculative, Prefill, Shadow-DRAM & Causal Wave-Horizon Closure (REQ-DELC-49)"

    (test-case "RT-152: Pure-Scheme POO + CLOS-MOP WaveHorizonGovernor C4 precedence & lock-free telemetry"
      (let ((gov (make-wave-horizon-governor)))
        (check (wave-horizon-governor? gov) => #t)
        (check (wave-horizon-governor? #f) => #f)
        (check (.@ (.@ gov policy) policy-name) => 'wave-horizon-adaptive-c4)
        ;; Tier-0 causal bypass is strictly immune even under breaker OPEN (pressure=3, gpu-admit=#f).
        (check (.call gov classify-mode #t #f #f 3) => 'zero-gpu-causal-bypass)
        (check (.call gov classify-mode #t #f #t 3) => 'zero-gpu-causal-bypass)
        ;; Under critical pressure/breaker OPEN: shadow-reclaim dominates fail-closed-deny.
        (check (.call gov classify-mode #f #f #t 3) => 'shadow-zero-copy-reclaim)
        (check (.call gov classify-mode #f #f #f 3) => 'fail-closed-deny)
        ;; Under elevated warn pressure: conservative-no-spec-wave (zero speculative amplification).
        (check (.call gov classify-mode #f #t #f 1) => 'conservative-no-spec-wave)
        ;; Healthy nominal admitted: full-adaptive-spec-wave.
        (check (.call gov classify-mode #f #t #f 0) => 'full-adaptive-spec-wave)
        ;; Lock-free SRFI-230 atomic observation & counter monotonicity.
        (.call gov observe-vsync-cap-us! 4000)
        (.call gov observe-pressure-level! 2)
        (.call gov record-pressure-collapse!)
        (.call gov record-causal-gpu-deny!)
        (.call gov record-shadow-first-redrop!)
        (.call gov record-prefill-pressure-clamp!)
        (.call gov record-spec-vsync-clamp!)
        (let ((snap (.call gov metrics-snapshot)))
          (check (hash-get snap "vsync_cap_us") => 4000)
          (check (hash-get snap "pressure_level") => 2)
          (check (hash-get snap "pressure_collapses") => 1)
          (check (hash-get snap "causal_gpu_denies") => 1)
          (check (hash-get snap "shadow_first_redrops") => 1)
          (check (hash-get snap "prefill_pressure_clamps") => 1)
          (check (hash-get snap "spec_vsync_clamps") => 1))))

    (test-case "RT-147: AMX-lattice hardware-proportional SSM row cap eradicates 4700/5400 MiB cliffs"
      ;; Exact reference compatibility with smooth AMX tile lattice {4, 8, 12, 16, 24, 32}.
      (check (compute-solo-lineage-cap #t 4608 16) => 11)
      (check (compute-solo-lineage-cap #t 5120 16) => 15)
      (check (compute-solo-lineage-cap #t 0 32) => 15)
      (check (compute-solo-lineage-cap #f 4608 16) => 15)
      ;; Under critical pressure / breaker OPEN (level >= 2), solo speculation collapses to 0!
      (check (compute-solo-lineage-cap #t 5120 16 3) => 0)
      (check (compute-solo-lineage-cap #f 8192 32 2) => 0)
      ;; Coalesced chunk limit scales smoothly across unified memory tiers and collapses under pressure.
      (let-values (((_k1 r1) (compute-coalesced-chunk-limit 4 4 #t #t 5 4608 256 0 0))
                   ((_k2 r2) (compute-coalesced-chunk-limit 4 4 #t #t 5 5120 256 0 0))
                   ((_k3 r3) (compute-coalesced-chunk-limit 4 4 #t #t 5 7680 256 0 0))
                   ((_k4 r4) (compute-coalesced-chunk-limit 4 4 #t #t 5 10240 256 0 0))
                   ((_k5 r5) (compute-coalesced-chunk-limit 4 4 #t #t 5 10240 256 0 3)))
        (check r1 => 12)
        (check r2 => 16)
        (check r3 => 24)
        (check r4 => 32)
        (check r5 => 2)))

    (test-case "RT-148: Live VSync & pressure-coupled speculative tree bounds collapse under breaker"
      ;; Default 120Hz (8000 us) nominal preserves 16-node / 1500 us envelope.
      (let-values (((eb0 ew0) (spec-vsync-clamped-dimensions 2 8 16)))
        (check eb0 => 2)
        (check (<= (* eb0 ew0) 16) => #t)
        (check (<= (spec-estimate-verify-slice-us (* eb0 ew0)) 1500) => #t))
      ;; Tightened live VSync cap (4000 us) contracts tree width smoothly below 16 nodes.
      (let-values (((eb1 ew1) (spec-vsync-clamped-dimensions 2 8 16 4000 0)))
        (check eb1 => 2)
        (check (<= (* eb1 ew1) 4) => #t)
        (check (<= (spec-estimate-verify-slice-us (* eb1 ew1)) 750) => #t))
      ;; Under breaker OPEN / critical pressure (level >= 2), tree width collapses to 0!
      (let-values (((eb2 ew2) (spec-vsync-clamped-dimensions 4 6 16 8000 3)))
        (check eb2 => 4)
        (check ew2 => 0)))

    (test-case "RT-149: Pressure-contracted prefill chunk cap & proportional SSM pin/pool predicates"
      ;; Nominal widens cleanly to raw-hard-cap; warn halves; critical collapses to min-chunk (never 256!).
      (check (wave-horizon-prefill-chunk-cap 256 32 0 8000) => 256)
      (check (wave-horizon-prefill-chunk-cap 256 32 1 8000) => 128)
      (check (wave-horizon-prefill-chunk-cap 256 32 3 8000) => 32)
      (check (wave-horizon-prefill-chunk-cap 256 32 0 4000) => 128)
      ;; Proportional SSM pin admissibility denies pinning under critical pressure regardless of headroom.
      (check (wave-horizon-ssm-pin-admissible? 4096 75 3) => #f)
      (check (wave-horizon-ssm-pin-admissible? 120 75 0) => #t)
      (check (wave-horizon-ssm-pin-admissible? 90 75 0) => #f)
      ;; Utilization-based tight SSM pool predicate replaces hardcoded `cap <= 7`.
      (check (wave-horizon-tight-ssm-pool? 16 12 0) => #t)
      (check (wave-horizon-tight-ssm-pool? 16 4 0) => #f)
      (check (wave-horizon-tight-ssm-pool? 16 4 1) => #t))

    (test-case "RT-150: Hardware-proportional Shadow-DRAM cap & Zero-Copy Shadow-First reclaim priority"
      ;; Eradicates static 2048 MiB cliff: scales with host budget & strictly bounded by floor cap.
      (let ((c-small (wave-horizon-dram-cap-bytes 0 4608 (* 256 1048576)))
            (c-large (wave-horizon-dram-cap-bytes 0 16384 (* 2048 1048576)))
            (c-floor (wave-horizon-dram-cap-bytes (* 512 1048576) 16384 (* 2048 1048576))))
        (check (< c-small c-large) => #t)
        (check (<= c-floor (* 512 1048576)) => #t))
      ;; Clean retained shadow ALWAYS precedes synchronous HBM->DRAM memcpy!
      (check (wave-horizon-select-reclaim-tier #t #t) => 'zero-copy-shadow-redrop)
      (check (wave-horizon-select-reclaim-tier #t #f) => 'zero-copy-shadow-redrop)
      (check (wave-horizon-select-reclaim-tier #f #t) => 'hbm-to-dram-offload)
      (check (wave-horizon-select-reclaim-tier #f #f) => 'hard-evict))

    (test-case "RT-146 & RT-151: Live breaker-OPEN causal-dispatch pre-SSE 503 + zero caller-ctx mutation + spec-batch collapse"
      (let* ((old-cb (residency-wave-guard-circuit-breaker))
             (tripped (%make-tripped-breaker)))
        (try
          (begin
            (residency-wave-guard-attach-circuit-breaker! tripped)
            (let-values (((admit? lvl _vcap) (residency-wave-guard-horizon-state)))
              (check admit? => #f)
              (check (>= lvl 2) => #t))
            ;; RT-151: dispatch-decode-wave! collapses directly to `stage-decode-fn` under breaker OPEN!
            (let ((staged #f)
                  (st (%make-wh-server-state))
                  (c0 (spec-batch-pressure-collapses-count)))
              (dispatch-decode-wave!
                st '(dummy-req) #f '(dummy-req) 2
                (lambda (_st _r _sym) (error "finish-fn should not run on collapsed stage"))
                (lambda (rs) (set! staged rs)))
              (check staged => '(dummy-req))
              (check (fx> (spec-batch-pressure-collapses-count) c0) => #t))
            ;; RT-146: serve-causal-req! under breaker OPEN with Tier-0 miss:
            ;;   1. NEVER calls begin! (pre-SSE 503 firewall)
            ;;   2. Returns HTTP 503 via write!
            ;;   3. NEVER mutates caller's causal-ctx hash table!
            (let* ((ev-store (create-evidence-store))
                   (st (%make-wh-server-state))
                   (mock (make-wh-mock-resp #f #f 0 #f))
                   (resp (ResponseHandler mock))
                   (hits (make-atomic-fxbox 0))
                   (ep   (hash ("epoch_id" "ep-1")
                               ("producer_digest" (hash ("model_id" "m1") ("weights_sha256" "abc")
                                                        ("runtime_version" "1") ("producer_key" "1:0:1:16")))))
                   (caller-ctx (hash ("goal_id" "goal-rt146-miss")
                                     ("domain" "residency"))))
              (serve-causal-req!
                st resp ev-store hits ep caller-ctx
                #t #t "req-rt146" "prompt" 16
                #f #f 60000 #f #f #f "1:0:1:16"
                #f '() 0 1 0 #f #t
                #f #f #f #f "cdig-1")
              (check (wh-mock-resp-begun? mock) => #f)
              (check (wh-mock-resp-written? mock) => #t)
              (check (eq? (wh-mock-resp-last-status mock) Service-Unavailable) => #t)
              ;; Caller's causal-ctx was NOT mutated in place!
              (check (hash-get caller-ctx "producer_digest") => #f)
              (check (hash-get caller-ctx "contract_digest") => #f)))
          (finally
            (residency-wave-guard-attach-circuit-breaker! old-cb)))))))
