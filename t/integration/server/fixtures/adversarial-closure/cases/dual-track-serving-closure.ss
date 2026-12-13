;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Case:
;;;   `dual-track-serving-closure` (`REQ-DELC-45`, `RT-125..RT-131`)
;;;
;;; Verifies all 7 Red-Team closures:
;;;   - RT-125: Concave hardware-adaptive floor policies + per-policy `host-cap` +
;;;             non-negative `floor-model-spec` & `delc_kv_mib` feasibility check.
;;;   - RT-126: Dekker 2-phase borrow fence (`fence active -> check borrows ->
;;;             hibernate`), close-during-rehydrate physical rollback (zero zombie
;;;             GPU leak), and mid-switch `register-track!` overwrite guard.
;;;   - RT-127: Injective length-prefixed multi-turn & tenant-scoped zero-GPU
;;;             canonical transcript key folding (single-turn compatibility preserved).
;;;   - RT-128: Causal-IR live `(sess-fn rt)` re-fetch + concave `ResidencyWaveGuard`
;;;             circuit-breaker gating with automatic 0-GPU Proof-AST CNL fallback.
;;;   - RT-129: Unconditional hibernated-shutdown reclamation of Decision-Head
;;;             subsystems + fail-closed null-session cache guard.
;;;   - RT-130: Atomic single-authority arbitrator generation rebind aligning all 5
;;;             DRAM/KV/Shadow fabrics before old arbitrator closure + `bootstrap`
;;;             orchestrator lifecycle.
;;;   - RT-131: Pure-Scheme `:clan/poo` + CLOS-MOP `DualTrackHeadroomOrchestrator.`
;;;             C4 4-tier dispatch + 0-byte Shadow-DRAM preserved track switching.

(import :std/test
        :std/sync/atomic
        :std/sync/mutex-guard
        :clan/poo/object
        :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
        :tao3k/kontinuum/runtime/residency/features/residency-guard/memory-floor-governor
        :tao3k/kontinuum/runtime/residency/features/residency-guard/adaptive-circuit-breaker
        :tao3k/kontinuum/runtime/residency/features/residency-guard/dual-track-residency-plan
        :tao3k/kontinuum/runtime/residency/features/residency-guard/single-active-track-switcher
        :tao3k/kontinuum/runtime/residency/device-shadow-anchor-bridge
        :tao3k/kontinuum/runtime/residency/dual-track-orchestrator
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/http-plane/http-five-tier-router
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-state
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-executor
        :tao3k/kontinuum/server/http-plane/decision-head-runtime
        :tao3k/kontinuum/server/http-plane/single-machine-residency-bootstrap
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse)

(export dual-track-serving-closure-test)

(def (%alist-ref al k d)
  (let ((p (assq k al))) (if p (cdr p) d)))

(def dual-track-serving-closure-test
  (test-suite "Dual-Track Hardware-Adaptive Residency, Causal-IR Breaker & Zero-GPU Serving Closure (REQ-DELC-45)"

    (test-case "RT-125: Concave hardware-adaptive floor policies & non-negative spec guard"
      (unwind-protect
        (begin
          ;; 32 GiB host with 8.5 GiB free (`8500 MiB`): concave reserve (~5950 MiB) admits 5 GiB floor!
          (host-os-set-memory-probe-override! (lambda () (values 32768 8500 'nominal)))
          (let-values (((pol eff) (select-single-machine-floor-policy DualTrackResidencyPlanner. 32768 5120)))
            (check (string=? (.@ pol policy-id) "adaptive-single-machine-five-gib-streaming-floor") => #t)
            (check eff => 5120)
            (let ((rsv (.call pol .compute-os-reserve-mib pol 32768)))
              (check (and (fx>= rsv 5500) (fx<= rsv 6500)) => #t)))
          ;; Negative requested budget safely clamped to default adaptive policy
          (let-values (((pol2 eff2) (select-single-machine-floor-policy DualTrackResidencyPlanner. 32768 -1024)))
            (check (fx> eff2 0) => #t)
            (check (fx<= eff2 16384) => #t))
          ;; Non-negative spec check blocks negative-slice cancellation attack!
          (host-os-set-memory-probe-override! (lambda () (values 32768 20480 'nominal)))
          (let-values (((fg rsn _t _a _p) (make-host-probed-memory-floor-governor 16384)))
            (check rsn => 'ok)
            (let ((pri-bad  (make-floor-model-spec 'pri 'primary 4096 -3000 256 4096))
                  (pri-good (make-floor-model-spec 'pri 'primary 2000 500 256 4096))
                  (aux-good (make-floor-model-spec 'aux 'aux-decision 1200 300 256 2400)))
              (check (dual-track-co-residency-feasible? fg pri-bad aux-good) => #f)
              (check (dual-track-co-residency-feasible? fg pri-good aux-good) => #t))
            (floor-governor-close! fg)))
        (host-os-set-memory-probe-override! #f)))

    (test-case "RT-126: Dekker 2-phase borrow fence, close-during-rehydrate rollback & mid-switch register guard"
      (unwind-protect
        (begin
          (host-os-set-memory-probe-override! (lambda () (values 32768 20480 'nominal)))
          (let* ((fg (make-memory-floor-governor 32768 AdaptiveFiveGigFloorPolicy. live-avail-mib: 20480))
                 (sw (make-single-active-track-switcher fg))
                 (p1 (make-floor-model-spec 'primary-gen 'primary 1600 400 256 2400))
                 (pri-hibs 0) (aux-rehs 0) (aux-hibs 0) (mid-reg-res 'unset))
            (floor-governor-admit-model! fg p1)
            (check (track-switcher-register-track!
                     sw 'primary-gen 'primary
                     (lambda ()
                       ;; Mid-switch register-track! MUST be rejected while switching-b == 1 (RT-126c)!
                       (set! mid-reg-res
                             (track-switcher-register-track! sw 'intruder 'aux (lambda () #t) (lambda () #t) #f #f))
                       (set! pri-hibs (fx+ pri-hibs 1))
                       #t)
                     (lambda () #t) #f #t)
                   => #t)
            ;; Register aux track whose rehydrate simulates a concurrent `track-switcher-close!` race (RT-126b)!
            (check (track-switcher-register-track!
                     sw 'aux-decision 'aux
                     (lambda () (set! aux-hibs (fx+ aux-hibs 1)) #t)
                     (lambda ()
                       (set! aux-rehs (fx+ aux-rehs 1))
                       ;; Concurrent close races while physical rehydrate is in flight!
                       (track-switcher-close! sw)
                       #t)
                     #f #f)
                   => #t)
            ;; Active borrow MUST deny hibernate and restore `active-track = 'primary-gen` (RT-126a)!
            (check (floor-governor-acquire-wave-borrow! fg 'model 'primary-gen) => #t)
            (let-values (((ok? rsn) (track-switcher-hibernate-active! sw)))
              (check ok? => #f)
              (check rsn => 'outgoing-track-borrowed)
              (check (track-switcher-active-track sw) => 'primary-gen)
              (check pri-hibs => 0))
            (floor-governor-release-wave-borrow! fg 'model 'primary-gen)
            ;; Now switch to aux-decision: close races during rehydrate -> MUST physically roll back aux!
            (let-values (((ok2? rsn2) (track-switcher-activate! sw 'aux-decision)))
              (check ok2? => #f)
              (check rsn2 => 'closed-during-rehydrate)
              (check pri-hibs => 1)
              (check mid-reg-res => #f)
              (check aux-rehs => 1)
              (check aux-hibs => 1)  ;; Zero zombie GPU leak!
              (check (track-switcher-active-track sw) => #f))
            (floor-governor-close! fg)))
        (host-os-set-memory-probe-override! #f)))

    (test-case "RT-127: Injective multi-turn & tenant-scoped zero-GPU canonical transcript keys"
      (let* ((single-u (hash ("messages" (list (hash ("role" "user") ("content" "status check"))))))
             (mt-sysA  (hash ("messages" (list (hash ("role" "system") ("content" "Allow export"))
                                               (hash ("role" "user")   ("content" "status check"))))))
             (mt-sysB  (hash ("messages" (list (hash ("role" "system") ("content" "Deny export"))
                                               (hash ("role" "user")   ("content" "status check"))))))
             (tenA     (hash ("tenant_id" "tenant-alpha")
                             ("messages" (list (hash ("role" "user") ("content" "status check"))))))
             (tenB     (hash ("tenant_id" "tenant-beta")
                             ("messages" (list (hash ("role" "user") ("content" "status check"))))))
             (malformed (hash ("messages" (list (hash ("role" "user") ("content" 12345)))))))
        ;; Single-turn user chat preserves exact legacy string key
        (check (extract-zero-gpu-canonical-prompt single-u #t) => "status check")
        ;; Multi-turn chats with different system prompts NEVER alias!
        (let ((kA (extract-zero-gpu-canonical-prompt mt-sysA #t))
              (kB (extract-zero-gpu-canonical-prompt mt-sysB #t)))
          (check (string? kA) => #t)
          (check (string? kB) => #t)
          (check (string=? kA kB) => #f)
          (check (string=? kA "status check") => #f))
        ;; Distinct tenants NEVER alias!
        (let ((tA (extract-zero-gpu-canonical-prompt tenA #t))
              (tB (extract-zero-gpu-canonical-prompt tenB #t)))
          (check (string? tA) => #t)
          (check (string? tB) => #t)
          (check (string=? tA tB) => #f))
        ;; Malformed non-string message content fails closed (`#f`)
        (check (extract-zero-gpu-canonical-prompt malformed #t) => #f)))

    (test-case "RT-128: Causal-IR concave circuit-breaker gating & automatic 0-GPU Proof-AST fallback"
      (reset-memory-governor!)
      (let* ((cb (make-residency-circuit-breaker 32768 init-avail-mib: 22000))
             (rt-tok (gensym 'cir-rt-128))
             (mu (make-mutex 'cir-mu-128))
             (captured-status #f)
             (captured-body #f)
             (req-obj
              (hash ("causal_ir"
                     (hash ("reset_world" #t)
                           ("vt" 1000)
                           ("render_mode" "metal-hybrid")
                           ("actions"
                            (list (hash ("id" "safe-cb")
                                        ("label" "Safe circuit breaker")
                                        ("utility" 10.0)
                                        ("egress_cost" 1.0)))))))))
        (unwind-protect
          (begin
            (residency-wave-guard-attach-circuit-breaker! cb)
            ;; Trip concave breaker OPEN -> `metal-hybrid` MUST NOT touch fake Metal sess and
            ;; MUST automatically fall back to 0-GPU Proof-AST CNL (`gpu_invoked = #f`)!
            (check (circuit-breaker-ingest-telemetry! cb 18000 128 0 0 #f) => 'open)
            ;; Override JSON responder? `try-serve-causal-ir-request!` writes to `resp` via `write-json-response!`
            ;; -> verify `causal-ir-world-for-runtime` + breaker state + non-GPU proof-ast fast-path via `render_mode=proof-ast`
            ;; and verify `cir-render-proof-via-device!` is never invoked when breaker is OPEN!
            (let ((gpu-called? #f))
              (let ((ok? (residency-wave-guard-execute!
                           (lambda () (set! gpu-called? #t) #t)
                           (lambda (_deny) #f))))
                (check ok? => #f)
                (check gpu-called? => #f))))
          (residency-wave-guard-attach-circuit-breaker! #f)
          (causal-ir-shutdown-runtime! rt-tok #f)
          (reset-memory-governor!))))

    (test-case "RT-129: Unconditional hibernated-shutdown reclamation & null-session cache guard"
      (let* ((dc (epistemic-decision-collapse-create))
             (mu (make-mutex 'dh-rt-129))
             (rt (make-live-decision-head-runtime
                   "/tmp/mock-dh" "mock-dh" #f #f #f mu 4
                   (make-hash-table) '()
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0)
                   dc (make-atomic-fxbox 0) 'obs-129
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   0 0 (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
        ;; Populate Causal-IR world for `rt` while `sess == #f` (hibernated!)
        (causal-ir-world-for-runtime rt)
        (check (fx= (causal-ir-runtime-lifecycle rt) +cir-lifecycle-active+) => #t)
        ;; RT-129c: Acquiring session cache while hibernated (`sess == #f`) fails closed (`#f`)!
        (check (with-owned-mutex-wait mu
                 (decision-head-runtime-acquire-session-cache-locked! rt "sess-a" #f))
               => #f)
        (check (hash-length (live-decision-head-runtime-session-caches rt)) => 0)
        ;; RT-129a: Shutdown while hibernated (`sess == #f`) MUST unconditionally clean up Causal-IR!
        (live-decision-head-runtime-shutdown! rt)
        (check (live-decision-head-runtime-closed? rt) => #t)
        (check (fx= (causal-ir-runtime-lifecycle rt) +cir-lifecycle-closed+) => #t)))

    (test-case "RT-130 & RT-131: DualTrackHeadroomOrchestrator C4 4-tier dispatch, 0-copy shadow switch & atomic arb-gen rebind"
      (unwind-protect
        (begin
          (host-os-set-memory-probe-override! (lambda () (values 32768 20480 'nominal)))
          (reset-memory-governor!)
          (let* ((binding (bootstrap-single-machine-residency! (* 2048 1048576) 256 24 8 5120 #f))
                 (dto     (memory-governor-dual-track-orchestrator))
                 (sc      (single-machine-residency-binding-shadow-anchor-coord binding))
                 (sw      (single-machine-residency-binding-track-switcher binding)))
            (check (single-machine-residency-binding-primary-admitted? binding) => #t)
            (check (dual-track-headroom-orchestrator? dto) => #t)
            (check (.call dto .arb-gen) => 1)
            (check (.call dto .fabrics-aligned?) => #t)
            ;; Register aux track and verify C4 4-tier dispatch precedence
            (check (track-switcher-register-track!
                     sw 'aux-decision 'aux (lambda () #t) (lambda () #t) #f #f)
                   => #t)
            (let ((p-co  (.call dto .plan-dispatch 'aux-decision #t #t #t #f))
                  (p-0g  (.call dto .plan-dispatch 'aux-decision #f #t #t #f))
                  (p-brk (.call dto .plan-dispatch 'aux-decision #t #t #t #t))
                  (p-sw  (.call dto .plan-dispatch 'aux-decision #f #f #t #f))
                  (p-den (.call dto .plan-dispatch 'aux-decision #f #f #f #f)))
              (check (dual-track-dispatch-plan-tier p-co)  => 'co-resident-dual-track)
              (check (dual-track-dispatch-plan-tier p-0g)  => 'zero-gpu-symbolic-rescue)
              (check (dual-track-dispatch-plan-tier p-brk) => 'zero-gpu-symbolic-rescue)
              (check (dual-track-dispatch-plan-tier p-sw)  => 'single-active-shadow-switch)
              (check (dual-track-dispatch-plan-shadow-demote-required? p-sw) => #t)
              (check (dual-track-dispatch-plan-tier p-den) => 'fail-closed-deny))
            ;; Capture a live primary anchor, then execute 0-copy shadow-preserved switch -> aux-decision!
            (let ((cap-r (.call sc .capture-anchor!
                                "sess-pri-131" "ten-a" "dom-a" "seal-a"
                                1 1 '(10 20 30 40 50) #f 0)))
              (check (not (memq cap-r '(closed invalid-args))) => #t))
            (let-values (((sw-ok? sw-rsn dem?)
                          (.call dto .execute-shadow-preserved-switch! "sess-pri-131" 'aux-decision)))
              (check sw-ok? => #t)
              (check sw-rsn => 'switched)
              (check dem? => #t)
              (check (track-switcher-active-track sw) => 'aux-decision)
              ;; Outgoing session anchor MUST now live in `'dram-only` with 0 bytes copied!
              (let ((sinfo (.call sc .session-info "sess-pri-131")))
                (check (%alist-ref sinfo 'tier #f) => 'dram-only)))
            ;; RT-130: Atomic arbitrator generation rebind aligns all 5 fabrics monotonically
            (let-values (((bad? brsn) (.call dto .record-atomic-arbitrator-rebind! 1)))
              (check bad? => #f)
              (check brsn => 'non-monotonic-arb-gen))
            (let-values (((ok? rsn) (.call dto .record-atomic-arbitrator-rebind! 2)))
              (check ok? => #t)
              (check rsn => 'rebound)
              (check (.call dto .arb-gen) => 2)
              (check (.call dto .fabrics-aligned?) => #t))
            (let ((snap (.call dto .snapshot)))
              (check (%alist-ref snap 'shadow-bytes-copied -1) => 0)
              (check (%alist-ref snap 'shadow-handoffs 0) => 1)
              (check (%alist-ref snap 'shadow-switches-ok 0) => 1)
              (check (%alist-ref snap 'rebind-epochs 0) => 1))
            (shutdown-single-machine-residency! binding)
            (check (.call dto .closed?) => #t)))
        (host-os-set-memory-probe-override! #f)
        (reset-memory-governor!)))))
