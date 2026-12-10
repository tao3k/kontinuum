;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Case:
;;; Post-Bandwidth Zero-Legacy Wave Pacing, Pressure-Rescue Convergence &
;;; Hardware-Adaptive Shedding (`REQ-DELC-48`, `RT-139..RT-145`).

(import :std/test
        :std/sync/atomic
        :std/net/http/server
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/residency/post-bandwidth-wave-arbiter
        :tao3k/kontinuum/server/scheduler-plane/scheduler-admission
        :tao3k/kontinuum/server/epistemic-plane/vsync-wave-guard
        :tao3k/kontinuum/server/http-plane/decision-head-adapter
        :tao3k/kontinuum/server/idwr-mesh/paged-multiturn-bank)

(export post-bandwidth-zero-legacy-test)

(defstruct mock-resp-handler (begun? written? last-status) transparent: #t)

(defmethod {write! mock-resp-handler}
  (lambda (self status _headers _body)
    (set! (mock-resp-handler-written? self) #t)
    (set! (mock-resp-handler-last-status self) status)
    (void)))

(defmethod {begin! mock-resp-handler}
  (lambda (self status _headers)
    (set! (mock-resp-handler-begun? self) #t)
    (set! (mock-resp-handler-last-status self) status)
    (error "mock-resp-handler: begin! must not be invoked on pre-SSE deny or zero-gpu miss")))

(defmethod {redirect! mock-resp-handler}
  (lambda (_self _url _headers) (void)))

(defmethod {upgrade! mock-resp-handler}
  (lambda (_self _headers) (error "mock-resp-handler: upgrade! unused")))

(defmethod {proxy! mock-resp-handler}
  (lambda (_self) (error "mock-resp-handler: proxy! unused")))

(def post-bandwidth-zero-legacy-test
  (test-suite "Post-Bandwidth Zero-Legacy Wave Pacing & Pressure-Rescue Closure (REQ-DELC-48)"

    (test-case "RT-139 & RT-145: Breaker denial plan sheds KV, latches drain exit, and adapts VSync threshold"
      (let ((arb (make-post-bandwidth-wave-arbiter)))
        (check (post-bandwidth-wave-arbiter? arb) => #t)
        (check (.@ PostBandwidthArbiterPolicy. policy-family) => 'post-bandwidth-zero-legacy)
        (check (.@ PostBandwidthArbiterPolicy. policy-name) => 'post-bandwidth-zero-legacy-c4)
        ;; Critical deny with active work -> shed KV + preempt level 3 + force drain lock exit
        (let-values (((shed? plvl force-drain?)
                      (post-bandwidth-arbiter-denial-plan 'residency-pressure-critical 3 8000)))
          (check shed? => #t)
          (check plvl => 3)
          (check force-drain? => #t))
        ;; Hibernated track with active work -> shed KV + preempt level 2 + force drain lock exit
        (let-values (((shed? plvl force-drain?)
                      (post-bandwidth-arbiter-denial-plan 'track-hibernated-or-switching 2 8000)))
          (check shed? => #t)
          (check plvl => 2)
          (check force-drain? => #t))
        ;; VSync exhaustion -> no KV shed, preempt 0, force drain lock exit
        (let-values (((shed? plvl force-drain?)
                      (post-bandwidth-arbiter-denial-plan 'vsync-frame-exhausted 2 8000)))
          (check shed? => #f)
          (check plvl => 0)
          (check force-drain? => #t))
        ;; Single-shot deny-drain latch exits skip-q-lock? hot-spin exactly once
        (check (.call arb consume-deny-drain-latch!) => #f)
        (.call arb record-breaker-shed!)
        (check (.call arb consume-deny-drain-latch!) => #t)
        (check (.call arb consume-deny-drain-latch!) => #f)
        ;; Hardware-adaptive VSync pressure threshold replaces legacy static 3000 us
        (check (post-bandwidth-arbiter-vsync-pressure-threshold-us 4000) => 2000)
        (check (post-bandwidth-arbiter-vsync-pressure-threshold-us 2000) => 1500)
        (check (post-bandwidth-arbiter-vsync-pressure-threshold-us 12000) => 6000)
        (check (post-bandwidth-arbiter-vsync-pressure-flag 2500 4000 0) => 1)
        (check (post-bandwidth-arbiter-vsync-pressure-flag 2500 12000 0) => 0)
        (check (post-bandwidth-arbiter-vsync-pressure-flag 500 12000 2) => 1)
        (.call arb observe-vsync-cap-us! 4000)
        (check (.call arb last-vsync-cap-us) => 4000)))

    (test-case "RT-140: VSync admission deferral and hardware-adaptive coalesce target"
      (let ((g (vsync-pre-wave-guard-create)))
        (vsync-pre-wave-begin-frame! g 1 0)
        ;; Exhaust 4000 us frame quantum with 3 x 1500 us admissions (3rd/4th must deny)
        (let-values (((ok1 _g1 _y1 _n1) (vsync-pre-wave-admit! g 1500 1500 #t)))
          (check ok1 => #t))
        (let-values (((ok2 _g2 _y2 _n2) (vsync-pre-wave-admit! g 1500 1500 #t)))
          (check ok2 => #t))
        (let-values (((ok3 _g3 _y3 _n3) (vsync-pre-wave-admit! g 1500 1500 #t)))
          (check ok3 => #f))
        ;; Closed VSync guard always fails closed
        (check (vsync-pre-wave-close! g) => #t)
        (let-values (((ok4 _g4 _y4 _n4) (vsync-pre-wave-admit! g 800 800 #t)))
          (check ok4 => #f))
        ;; Pressure-adaptive coalesce collapses to 1 on critical / breaker open
        (check (compute-idle-coalesce-target 16000 8 0 #f) => 4)
        (check (compute-idle-coalesce-target 4500 8 0 #f) => 2)
        (check (compute-idle-coalesce-target 16000 8 2 #f) => 2)
        (check (compute-idle-coalesce-target 16000 8 3 #f) => 1)
        (check (compute-idle-coalesce-target 16000 8 0 #t) => 1)))

    (test-case "RT-141 & RT-142: 5-mode zero-GPU dominance, unified GPU gate, and pre-SSE zero-GPU firewall"
      (let ((arb (make-post-bandwidth-wave-arbiter)))
        ;; Zero-GPU rescue unconditionally dominates even under critical saturation & breaker OPEN
        (check (.call arb classify #t #f #f #f 3) => 'zero-gpu-rescue)
        (check (.call arb classify #t #f #f #t 3) => 'zero-gpu-rescue)
        ;; Denied GPU with active work -> shed & preempt; without active work -> fail-closed 503
        (check (.call arb classify #f #f #t #t 3) => 'shadow-dram-shed-and-preempt)
        (check (.call arb classify #f #f #t #f 3) => 'fail-closed-503)
        ;; Admitted GPU with exhausted VSync -> defer & yield; with VSync -> paced wave
        (check (.call arb classify #f #t #f #t 0) => 'vsync-defer-and-yield)
        (check (.call arb classify #f #t #t #t 0) => 'hardware-adaptive-paced-wave)
        ;; Unified GPU admission conjunction
        (check (post-bandwidth-arbiter-gpu-admissible? #t #t #f) => #t)
        (check (post-bandwidth-arbiter-gpu-admissible? #t #t #t) => #f)
        (check (post-bandwidth-arbiter-gpu-admissible? #t #f #f) => #f)
        (check (post-bandwidth-arbiter-gpu-admissible? #f #t #f) => #f)
        ;; RT-142: zero-gpu-only? mode returns #f cleanly without touching resp/SSE on miss/unmounted
        (let ((dreq-obj (hash ("decision_request" (hash ("question" "route") ("options" '("A" "B"))))))
              (mr1 (make-mock-resp-handler #f #f #f))
              (mr2 (make-mock-resp-handler #f #f #f)))
          (check (try-serve-decision-head-request! mr1 #t #t "req-0gpu" "test-model" dreq-obj #f #f #t) => #f)
          (check (mock-resp-handler-begun? mr1) => #f)
          (check (mock-resp-handler-written? mr1) => #f)
          (check (try-serve-decision-head-request! mr2 #t #t "req-400" "test-model" dreq-obj #f #f #f) => #t)
          (check (mock-resp-handler-begun? mr2) => #f)
          (check (mock-resp-handler-written? mr2) => #t))))

    (test-case "RT-143: PagedMultiturnBank SRFI-230 atomic telemetry & dynamic pressure K_max clamping"
      (let* ((pb (open-paged-multiturn-bank!))
             (st (.@ pb stats)))
        (check (vector? st) => #t)
        (check (vector-length st) => 20)
        ;; Every telemetry counter slot is a wait-free SRFI-230 AtomicFxBox
        (check (atomic-fxbox? (vector-ref st 0)) => #t)
        (check (atomic-fxbox? (vector-ref st 1)) => #t)
        (check (atomic-fxbox? (vector-ref st 19)) => #t)
        (let ((al (paged-multiturn-telemetry-alist pb)))
          (check (cdr (assq 'pm-chat-turns al)) => 0)
          (check (cdr (assq 'pm-k-max-cap al)) => 2))
        ;; Pressure-clamped effective K_max shrinks 2/4 -> 1 on warn/critical/breaker-open
        (check (post-bandwidth-arbiter-effective-k-max 2 0 #f) => 2)
        (check (post-bandwidth-arbiter-effective-k-max 4 0 #f) => 4)
        (check (post-bandwidth-arbiter-effective-k-max 4 2 #f) => 1)
        (check (post-bandwidth-arbiter-effective-k-max 2 3 #f) => 1)
        (check (post-bandwidth-arbiter-effective-k-max 2 0 #t) => 1)))

    (test-case "RT-144: Plain-decode bounds firewall rejects OOB pos/token and tracks telemetry"
      (let ((arb (make-post-bandwidth-wave-arbiter)))
        (check (scheduler-decode-step-bounds-valid? 8 8 7 4096 42 151936) => #t)
        ;; pos == max-seq-len MUST be rejected
        (check (scheduler-decode-step-bounds-valid? 8 8 4096 4096 42 151936) => #f)
        ;; Negative or OOB in-tok MUST be rejected
        (check (scheduler-decode-step-bounds-valid? 8 8 7 4096 -1 151936) => #f)
        (check (scheduler-decode-step-bounds-valid? 8 8 7 4096 151936 151936) => #f)
        ;; plen > pvec-len MUST be rejected
        (check (scheduler-decode-step-bounds-valid? 9 8 7 4096 42 151936) => #f)
        (.call arb record-oob-plain-reject!)
        (.call arb record-zero-gpu-rescue!)
        (.call arb record-vsync-deferral!)
        (.call arb record-sse-precheck-deny!)
        (.call arb record-k-max-clamp!)
        (.call arb record-fail-closed-503!)
        (let ((tel (.call arb telemetry)))
          (check (cdr (assq 'oob-plain-rejects tel)) => 1)
          (check (cdr (assq 'zero-gpu-rescues tel)) => 1)
          (check (cdr (assq 'vsync-deferrals tel)) => 1)
          (check (cdr (assq 'sse-precheck-denies tel)) => 1)
          (check (cdr (assq 'k-max-clamps tel)) => 1)
          (check (cdr (assq 'fail-closed-503s tel)) => 1))))))
