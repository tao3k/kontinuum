;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Tests.Server.DecisionHeadAdapterSyncLifecyclePbt
;;; Feature:   Declarative `Std.Testing` verification suite (PBT + O(1)
;;;            complexity + hot-path benchmark + tracked CLOS-MOP & pipeline
;;;            audit) for modular `Server.http-plane` Decision-Head adapter
;;;            native `:std/sync/atomic` counters, exact-once CAS policy sync,
;;;            native `:std/sync/mutex-guard` lifecycle, fault-isolated
;;;            exact-once teardown, fail-closed request/bounds firewall, and
;;;            120Hz VSync chat slice pacing.

(import :std/test
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/server/http-plane/decision-head-adapter)

(export decision-head-adapter-sync-lifecycle-spec-test
        decision-head-adapter-sync-lifecycle-pbt-test)

(def (make-pure-decision-head-runtime (max-sessions : :fixnum := 4))
  (let* ((dc   (epistemic-decision-collapse-create))
         (proj (active-serve-fact-projection-mode 'dfa-constrained))
         (thk  (and (active-serve-enable-thinking? #t) #t)))
    (make-live-decision-head-runtime
      "/tmp/pure-dh" "pure-dh-model" #f #f #f
      (make-completion-fifo-gate 'pure-dh-test-mu)
      max-sessions (make-hash-table) '()
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      dc
      (make-atomic-fxbox (decision-head-runtime-policy-state-encode proj thk))
      (gensym 'pure-dh-obs)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      0 0 (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(define-algorithm-spec DecisionHeadAdapterSyncLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: DecisionHeadAdapterEngine.)
  (feature: 'decision-head-adapter-sync-lifecycle)

  (properties
    (property "vsync-chat-slice-clamp-always-in-pareto-envelope" (spec)
      (trials: 80)
      (seed: 701)
      ((raw-us (gen-fixnum-range -500 10000)))
      (let ((clamped (decision-head-clamp-vsync-chat-slice-us raw-us)))
        (and (fx>= clamped 800)
             (fx<= clamped 1500)
             (cond
               ((fx< raw-us 800)  (fx= clamped 800))
               ((fx> raw-us 1500) (fx= clamped 1500))
               (else              (fx= clamped raw-us))))))

    (property "score-bounds-firewall-exact-predicate" (spec)
      (trials: 80)
      (seed: 702)
      ((best-idx (gen-fixnum-range -3 12))
       (opt-cnt  (gen-fixnum-range -1 12))
       (prob-cnt (gen-fixnum-range -1 12)))
      (let ((ok? (decision-head-score-bounds-valid? best-idx opt-cnt prob-cnt))
            (exp (and (fx> opt-cnt 0)
                      (fx>= best-idx 0)
                      (fx< best-idx opt-cnt)
                      (fx< best-idx prob-cnt))))
        (eq? ok? exp)))

    (property "policy-state-encode-is-injective-on-canonical-modes" (spec)
      (trials: 60)
      (seed: 703)
      ((m-a (gen-fixnum-range 0 2))
       (m-b (gen-fixnum-range 0 2))
       (t-a (gen-fixnum-range 0 1))
       (t-b (gen-fixnum-range 0 1)))
      (let* ((syms (vector 'dfa-constrained 'epistemic-graph 'unconstrained))
             (sa   (vector-ref syms m-a))
             (sb   (vector-ref syms m-b))
             (ta   (fx= t-a 1))
             (tb   (fx= t-b 1))
             (ca   (decision-head-runtime-policy-state-encode sa ta))
             (cb   (decision-head-runtime-policy-state-encode sb tb)))
        (eq? (fx= ca cb) (and (eq? sa sb) (eq? ta tb)))))

    (property "request-validation-accepts-valid-and-rejects-out-of-range-thresholds" (spec)
      (trials: 60)
      (seed: 704)
      ((conf-bp (gen-fixnum-range -2000 12000))
       (seal-bp (gen-fixnum-range -2000 12000)))
      (let* ((c-val (/ (exact->inexact conf-bp) 10000.0))
             (s-val (/ (exact->inexact seal-bp) 10000.0))
             (dreq  (hash ("state" "ctx")
                          ("question" "choose")
                          ("options" '("yes" "no"))
                          ("min_confidence" c-val)
                          ("seal_threshold" s-val)))
             (err   (decision-head-validate-request dreq))
             (ok-exp (and (fx>= conf-bp 0) (fx<= conf-bp 10000)
                          (fx>= seal-bp 0) (fx<= seal-bp 10000))))
        (eq? (not err) ok-exp)))

    (property "atomic-fast-hit-and-slow-eval-conserve-total-request-count" (spec)
      (trials: 50)
      (seed: 705)
      ((n-fast (gen-fixnum-range 0 20))
       (n-slow (gen-fixnum-range 0 20))
       (n-rej  (gen-fixnum-range 0 20)))
      (let ((rt (make-pure-decision-head-runtime 4)))
        (let lp ((i 0))
          (when (fx< i n-fast)
            (decision-head-runtime-record-fast-hit! rt 0.125)
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i n-slow)
            (decision-head-runtime-record-slow-eval! rt 1.2 1.8)
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i n-rej)
            (decision-head-runtime-record-rejection! rt)
            (lp (fx+ i 1))))
        (and (fx= (live-decision-head-runtime-req-count rt) (fx+ n-fast n-slow))
             (fx= (live-decision-head-runtime-rejected-count rt) n-rej)))))

  (complexity
    (law "firewall-and-vsync-clamp-are-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (cons n (hash ("state" "anchor-state")
                      ("question" "select action")
                      ("options" '("approve" "reject"))
                      ("min_confidence" 0.85)
                      ("seal_threshold" 0.90))))
      (op: (fx _sz)
        (let ((n (car fx)) (dreq (cdr fx)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i 128)
              acc
              (let ((c (decision-head-clamp-vsync-chat-slice-us (fxmodulo (fx+ n i) 3000)))
                    (v (if (decision-head-validate-request dreq) 0 1)))
                (lp (fx+ i 1) (fx+ acc (fx+ c v))))))))))

  (benchmarks
    (benchmark "decision-head-firewall-and-clamp-hot-path" (spec)
      (iters: 3000)
      (warmup: 200)
      (samples: 3)
      (setup: ()
        (hash ("state" "anchor-state")
              ("question" "select action")
              ("options" '("approve" "reject"))
              ("min_confidence" 0.85)))
      (op: (dreq)
        (and (not (decision-head-validate-request dreq))
             (decision-head-score-bounds-valid? 0 2 2)
             (fx<= (decision-head-clamp-vsync-chat-slice-us 1800) 1500))))))

(define-algorithm-test-suite decision-head-adapter-sync-lifecycle-spec-test
  "DecisionHeadAdapterSyncLifecycleSpec"
  DecisionHeadAdapterSyncLifecycleSpec.)

(def decision-head-adapter-sync-lifecycle-pbt-test
  (test-suite "DecisionHeadAdapterSyncLifecycle"
    (test-case "fail-closed-firewall-rejects-nan-inf-empty-options-and-bad-state"
      (check (string? (decision-head-validate-request "not-a-hash")) => #t)
      (check (string? (decision-head-validate-request
                        (hash ("state" 42) ("question" "q") ("options" '("a"))))) => #t)
      (check (string? (decision-head-validate-request
                        (hash ("state" "s") ("question" "q") ("options" '())))) => #t)
      (check (string? (decision-head-validate-request
                        (hash ("state" "s") ("question" "q") ("options" '(""))))) => #t)
      (check (string? (decision-head-validate-request
                        (hash ("state" "s") ("question" "q") ("options" '("a"))
                              ("min_confidence" +nan.0)))) => #t)
      (check (string? (decision-head-validate-request
                        (hash ("state" "s") ("question" "q") ("options" '("a"))
                              ("min_confidence" +inf.0)))) => #t)
      (check (string? (decision-head-validate-request
                        (hash ("state" "s") ("question" "q") ("options" '("a"))
                              ("seal_threshold" 1.5)))) => #t)
      (check (decision-head-validate-request
               (hash ("state" (hash ("anchor" "a") ("delta" "d")))
                     ("question" "q")
                     ("options" '("a" "b"))
                     ("min_confidence" 0.75)
                     ("seal_threshold" 0.90))) => #f))

    (test-case "cas-policy-sync-bumps-epoch-exact-once-per-transition"
      (let* ((rt  (make-pure-decision-head-runtime 4))
             (dc  (live-decision-head-runtime-collapse-slab rt))
             (ep0 (epistemic-decision-collapse-policy-epoch dc)))
        ;; Same state -> zero bump
        (check (decision-head-runtime-sync-policy-epoch! rt) => #f)
        (check (epistemic-decision-collapse-policy-epoch dc) => ep0)
        ;; Force stale policy code to simulate a single transition observed twice
        (atomic-fxbox-set! (live-decision-head-runtime-policy-state-box rt) 0 'release)
        (check (decision-head-runtime-sync-policy-epoch! rt) => #t)
        (check (epistemic-decision-collapse-policy-epoch dc) => (fx+ ep0 1))
        ;; Second call observes updated atomic code -> zero double-bump
        (check (decision-head-runtime-sync-policy-epoch! rt) => #f)
        (check (epistemic-decision-collapse-policy-epoch dc) => (fx+ ep0 1))))

    (test-case "fault-isolated-shutdown-and-closed-guards"
      (let ((rt (make-pure-decision-head-runtime 4)))
        (check (live-decision-head-runtime-closed? rt) => #f)
        ;; Shutting down runtime with #f head/sess must complete cleanly & idempotently
        (live-decision-head-runtime-shutdown! rt)
        (check (live-decision-head-runtime-closed? rt) => #t)
        (live-decision-head-runtime-shutdown! rt)
        (check (live-decision-head-runtime-closed? rt) => #t)
        ;; Fact fences return 0 after shutdown
        (check (live-decision-head-retract-facts! rt '("fact-a")) => 0)
        (check (live-decision-head-reverify-facts! rt '("fact-a") #t) => 0)
        (check (live-decision-head-commit-fact-change! rt '("fact-a")) => 0)
        ;; Wire-ring fast path returns miss after shutdown
        (let-values (((hit? slot-idx _buf len)
                      (try-encode-decision-head-l0-wire-into-ring!
                        rt "r1" "m" #t
                        (hash ("state" "s") ("question" "q") ("options" '("a"))))))
          (check hit? => #f)
          (check slot-idx => -1)
          (check len => -1))
        ;; Evaluate, persist, hydrate all fail closed on closed runtime
        (check (with-catch (lambda (_e) 'closed-err)
                 (lambda ()
                   (evaluate-live-decision-head-request!
                     rt "r2" "m" #t
                     (hash ("state" "s") ("question" "q") ("options" '("a"))))))
               => 'closed-err)
        (check (with-catch (lambda (_e) 'closed-err)
                 (lambda () (live-decision-head-persist-l0! rt "/tmp")))
               => 'closed-err)
        (check (with-catch (lambda (_e) 'closed-err)
                 (lambda () (live-decision-head-hydrate-l0! rt "/tmp")))
               => 'closed-err)))

    (test-case "tracked-clos-mop-and-composed-serving-pipeline"
      (let* ((valid-dreq (hash ("state" "s") ("question" "q") ("options" '("a" "b"))
                               ("min_confidence" 0.8)))
             (bad-dreq   (hash ("state" "s") ("question" "q") ("options" '())))
             (caps       (engine-capabilities DecisionHeadAdapterEngine.))
             (spec-pb    (engine-specialize DecisionHeadAdapterEngine. EpistemicServingRegime.))
             (spec-cn    (engine-specialize DecisionHeadAdapterEngine. ColdNoveltyServingRegime.))
             (out-ok     (.call DecisionHeadServingPipeline. run
                                (list (cons 'decision-request valid-dreq)
                                      (cons 'score-bounds '(1 2 2))
                                      (cons 'raw-slice-us 2500))))
             (out-bad    (.call DecisionHeadServingPipeline. run
                                (list (cons 'decision-request bad-dreq)
                                      (cons 'score-bounds '(0 2 2))
                                      (cons 'raw-slice-us 1000)))))
        (check (engine-contract-admissible? DecisionHeadAdapterEngine.
                                            (list (cons 'decision-request valid-dreq)
                                                  (cons 'score-bounds '(0 2 2))
                                                  (cons 'raw-slice-us 1200))) => #t)
        (check (engine-contract-admissible? DecisionHeadAdapterEngine.
                                            (list (cons 'decision-request bad-dreq))) => #f)
        (check (and (memq 'native-atomic-lockfree-counters caps) #t) => #t)
        (check (and (memq 'exact-once-cas-policy-epoch-sync caps) #t) => #t)
        (check (cdr (assq 'native-sync-convergence? spec-pb)) => #t)
        (check (cdr (assq 'vsync-max-slice-us spec-cn)) => 1500)
        (check (pipeline-outcome-status out-ok) => 'completed)
        (check (cdr (assq 'vsync-chat-slice-us (pipeline-outcome-value out-ok))) => 1500)
        (check (pipeline-outcome-status out-bad) => 'rejected)))))
