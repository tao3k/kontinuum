;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority DecodeEngine Speculative Draft Coordinator & Borrow-Fenced
;;; Resource Lifecycle Verification Suite (`(decode +speculative-draft)`).

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-draft-engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/speculative-draft/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/speculative-draft/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/features/speculative-draft/interface
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/draft-provider
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade)

(export speculative-draft-single-authority-core-spec-test
        speculative-draft-single-authority-convergence-pbt-test)

(define-algorithm-spec SpeculativeDraftCoordinatorSpec. [AlgorithmVerificationSpec.]
  (engine: SpeculativeDraftCoordinator.)
  (feature: 'speculative-draft)
  (properties
    (property "adaptive-window-step-always-bounded-within-cap-and-cooldown"
      (spec)
      (trials: 200)
      (seed: 11213)
      ((max-w   (gen-fixnum-range -4 24))
       (probe-w (gen-fixnum-range -2 8))
       (cd-max  (gen-fixnum-range -2 8))
       (cd      (gen-fixnum-range -3 12))
       (acc-bp  (gen-fixnum-range -500 12000))
       (cost-bp (gen-fixnum-range -500 12000))
       (exited  (gen-fixnum-range 0 1)))
      (let-values (((w next-cd)
                    (spec-draft-adaptive-window-step
                      max-w probe-w cd-max cd acc-bp cost-bp (= exited 1))))
        (let ((eff-max-w  (max 0 max-w))
              (eff-cd-max (max 1 cd-max)))
          (and (>= w 0) (<= w eff-max-w)
               (>= next-cd 0) (<= next-cd eff-cd-max)))))

    (property "adaptive-branch-k-bounded-and-monotone-in-confidence"
      (spec)
      (trials: 160)
      (seed: 11239)
      ((max-b (gen-fixnum-range 0 6))
       (p-lo  (gen-fixnum-range 0 29))
       (p-mid (gen-fixnum-range 30 54))
       (p-hi  (gen-fixnum-range 55 100)))
      (let ((k-lo  (spec-draft-adaptive-topk-branch-k max-b (/ (exact->inexact p-lo) 100.0)))
            (k-mid (spec-draft-adaptive-topk-branch-k max-b (/ (exact->inexact p-mid) 100.0)))
            (k-hi  (spec-draft-adaptive-topk-branch-k max-b (/ (exact->inexact p-hi) 100.0)))
            (k-nan (spec-draft-adaptive-topk-branch-k max-b +nan.0)))
        (and (= k-hi 1)
             (= k-nan 1)
             (>= k-lo k-mid)
             (>= k-mid k-hi)
             (<= k-lo (max 1 max-b)))))

    (property "cost-bp-and-ewma-remain-strictly-finite-and-clamped"
      (spec)
      (trials: 160)
      (seed: 11243)
      ((d-ms (gen-fixnum-range 1 500))
       (t-ms (gen-fixnum-range 1 500)))
      (let* ((df  (/ (exact->inexact d-ms) 10.0))
             (tf  (/ (exact->inexact t-ms) 10.0))
             (cbp (spec-draft-compute-cost-bp df tf))
             (ew  (spec-draft-update-ewma-ms df tf 0.3)))
        (and (>= cbp +spec-draft-min-cost-bp+)
             (<= cbp +spec-draft-max-cost-bp+)
             (finite? ew)
             (> ew 0.0))))

    (property "exact-once-coordinator-close-rejects-post-close-ops"
      (spec)
      (trials: 80)
      (seed: 11251)
      ((tok (gen-fixnum-range 1 1000)))
      (let* ((coord (create-speculative-draft-coordinator))
             (prov  (make-draft-provider 'pbt-endog 'endogenous
                      (lambda (_st _rq _cp _mw _mb _f) (values 0 0))))
             (g1    (spec-draft-register-endogenous-provider! coord prov))
             (c1    (spec-draft-coordinator-close! coord))
             (c2    (spec-draft-coordinator-close! coord))
             (g2    (spec-draft-register-endogenous-provider! coord prov))
             (hk?   (spec-draft-register-lookahead-hook! coord (lambda (_f _d _p) (void)))))
        (and (> g1 0)
             c1
             (not c2)
             (= g2 0)
             (not hk?)
             (not (spec-draft-active-endogenous-provider coord))
             (spec-draft-coordinator-closed? coord)
             (begin
               (spec-draft-observe-verified-token! coord tok #t #t)
               #t)))))

  (complexity
    (complexity-law "coordinator-wait-free-provider-and-adaptive-policy-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let ((coord (create-speculative-draft-coordinator))
              (prov  (make-draft-provider 'bench-endog 'endogenous
                       (lambda (_st _rq _cp _mw _mb _f) (values 0 0)))))
          (let lp ((i 0))
            (when (< i n)
              (spec-draft-observe-verified-token! coord (+ 10 i) #t #f)
              (lp (+ i 1))))
          (spec-draft-register-endogenous-provider! coord prov)
          coord))
      (op: (coord _n)
        (let ((p (spec-draft-active-endogenous-provider coord)))
          (let-values (((w _cd) (spec-draft-adaptive-window-step 8 2 4 0 7200 2200 #f)))
            (if (and p (> w 0)) w 0))))
      (samples: 5)
      (max-slope: 0.40)))
  (benchmarks
    (benchmark "coordinator-wait-free-dispatch-and-window-hot-path"
      (spec)
      (iters: 4000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (let ((coord (create-speculative-draft-coordinator))
              (prov  (make-draft-provider 'bench-endog 'endogenous
                       (lambda (_st _rq _cp _mw _mb _f) (values 0 0)))))
          (spec-draft-register-endogenous-provider! coord prov)
          coord))
      (op: (coord)
        (let ((p (spec-draft-active-endogenous-provider coord)))
          (spec-draft-vsync-width-cap (if p 12 4) 90))))))

(define-algorithm-test-suite speculative-draft-single-authority-core-spec-test
  "Single-Authority SpeculativeDraftCoordinator Core PBT, O-const & Microsecond Benchmark"
  SpeculativeDraftCoordinatorSpec.)

(def speculative-draft-single-authority-convergence-pbt-test
  (test-suite "Single-Authority DecodeEngine Speculative Draft Coordinator Convergence"

    (test-case "Yuanxu Feature (decode +speculative-draft) contract and tracked CLOS-MOP specialization"
      (let* ((refined (EnableDecodeSpeculativeDraft (.o)))
             (sd      (.@ refined speculative-draft))
             (caps    (engine-capabilities SpeculativeDraftCoordinator.))
             (cold    (engine-specialize SpeculativeDraftCoordinator. ColdNoveltyServingRegime.))
             (recurr  (engine-specialize SpeculativeDraftCoordinator. RecurrentBarrierServingRegime.)))
        (check (element? DecodeSpeculativeDraftFeatureContract refined) => #t)
        (check (eq? (.@ sd draft-coordinator) SpeculativeDraftCoordinator.) => #t)
        (check (eq? (.@ Feature contract) DecodeSpeculativeDraftFeatureContract) => #t)
        (check (engine-contract-admissible?
                 SpeculativeDraftCoordinator.
                 '((coordinator-open? . #t) (max-window . 16) (cooldown-max . 4)))
               => #t)
        (check (engine-contract-admissible?
                 SpeculativeDraftCoordinator.
                 '((coordinator-open? . #f) (max-window . 16) (cooldown-max . 4)))
               => #f)
        (check (and (memq 'borrow-fenced-resource-drain caps) #t) => #t)
        (check (and (memq 'generation-fenced-provider-registry caps) #t) => #t)
        (check (cdr (assq 'strategy cold)) => 'linear-direct-cold-novelty-bypass)
        (check (cdr (assq 'strategy recurr)) => 'multi-branch-tree-with-l2-ranker-and-salvage)
        (check (> (cdr (assq 'max-branch-k recurr)) (cdr (assq 'max-branch-k cold))) => #t)
        (check (> (cdr (assq 'max-draft-width recurr)) (cdr (assq 'max-draft-width cold))) => #t)))

    (test-case "Borrow-fenced spec-lease-slot drains inflight borrows before exact-once destroy"
      (let* ((slot        (create-spec-lease-slot 'drain-test-slot))
             (in-borrow   (make-completion 'in-borrow))
             (release-go  (make-completion 'release-go))
             (swap-done   (make-completion 'swap-done))
             (in-use-b    (make-atomic-fxbox 0))
             (uaf-b       (make-atomic-fxbox 0))
             (destroy-cnt (make-atomic-fxbox 0))
             (destroy-fn  (lambda (_res)
                            (when (> (atomic-fxbox-ref in-use-b (memory-order acquire)) 0)
                              (atomic-fxbox-fetch-add! uaf-b 1 (memory-order acquire-release)))
                            (atomic-fxbox-fetch-add! destroy-cnt 1 (memory-order acquire-release))))
             (g1 (spec-lease-slot-swap! slot 'gen-one destroy-fn)))
        (check g1 => 1)
        (check (spec-lease-slot-active? slot) => #t)
        ;; Thread A enters borrow and blocks until released.
        (let ((t-borrow
               (spawn
                 (lambda ()
                   (spec-lease-slot-with-borrow
                     slot
                     (lambda (res)
                       (atomic-fxbox-fetch-add! in-use-b 1 (memory-order acquire-release))
                       (completion-try-post! in-borrow #t)
                       (completion-wait! release-go)
                       (atomic-fxbox-fetch-add! in-use-b -1 (memory-order acquire-release))
                       res)
                     (lambda () 'missed)))))
              (t-swap #f))
          (completion-wait! in-borrow)
          ;; Thread B swaps in gen-two while Thread A still holds gen-one borrow.
          (set! t-swap
            (spawn
              (lambda ()
                (let ((g2 (spec-lease-slot-swap! slot 'gen-two destroy-fn)))
                  (completion-try-post! swap-done g2)
                  g2))))
          ;; Yield briefly: gen-one MUST NOT be destroyed while Thread A is inside borrow!
          (thread-yield!)
          (check (atomic-fxbox-ref destroy-cnt (memory-order acquire)) => 0)
          (check (atomic-fxbox-ref uaf-b (memory-order acquire)) => 0)
          ;; Release Thread A -> swap finishes draining and destroys gen-one exact-once!
          (completion-try-post! release-go #t)
          (check (thread-join! t-borrow) => 'gen-one)
          (check (thread-join! t-swap) => 2)
          (check (atomic-fxbox-ref destroy-cnt (memory-order acquire)) => 1)
          (check (atomic-fxbox-ref uaf-b (memory-order acquire)) => 0)
          ;; Exact-once permanent close destroys gen-two exact-once and rejects post-close swaps!
          (check (spec-lease-slot-close! slot) => #t)
          (check (spec-lease-slot-close! slot) => #f)
          (check (atomic-fxbox-ref destroy-cnt (memory-order acquire)) => 2)
          (check (spec-lease-slot-swap! slot 'gen-three destroy-fn) => 0)
          ;; Rejected post-close resource is cleaned up immediately (total destroys = 3, zero leak).
          (check (atomic-fxbox-ref destroy-cnt (memory-order acquire)) => 3)
          (check (atomic-fxbox-ref uaf-b (memory-order acquire)) => 0))))

    (test-case "Generation-fenced provider registry, finite guards, and unwind-safe scratch pool"
      (let* ((coord (create-speculative-draft-coordinator))
             (p1    (make-draft-provider 'endog-one 'endogenous (lambda (_s _r _c _w _b _f) (values 0 0))))
             (p2    (make-draft-provider 'endog-two 'endogenous (lambda (_s _r _c _w _b _f) (values 0 0))))
             (g1    (spec-draft-register-endogenous-provider! coord p1))
             (g2    (spec-draft-register-endogenous-provider! coord p2)))
        (check (> g2 g1) => #t)
        ;; Stale generation unregister MUST be a no-op!
        (check (spec-draft-unregister-endogenous-provider! coord g1) => #f)
        (check (eq? (spec-draft-active-endogenous-provider coord) p2) => #t)
        ;; Matching generation unregister clears cleanly!
        (check (spec-draft-unregister-endogenous-provider! coord g2) => #t)
        (check (spec-draft-active-endogenous-provider coord) => #f)
        ;; Non-finite flonum EWMA & cost-bp & confidence guards fail closed without crashing!
        (check (spec-draft-adaptive-topk-branch-k 4 +nan.0) => 1)
        (check (spec-draft-adaptive-topk-branch-k 4 +inf.0) => 1)
        (check (spec-draft-adaptive-topk-branch-k 4 -inf.0) => 1)
        (check (spec-draft-compute-cost-bp +nan.0 30.0) => +spec-draft-max-cost-bp+)
        (check (spec-draft-compute-cost-bp 5.0 +inf.0) => +spec-draft-max-cost-bp+)
        (check (spec-draft-compute-cost-bp -1.0 30.0) => +spec-draft-max-cost-bp+)
        (check (spec-draft-update-ewma-ms 12.0 +nan.0 0.3) => 12.0)
        (check (spec-draft-update-ewma-ms 12.0 +inf.0 0.3) => 12.0)
        (check (spec-draft-update-ewma-ms 12.0 -4.0 0.3) => 12.0)
        ;; Unwind-safe scratch pool releases slot cleanly when body throws!
        (check (spec-draft-scratch-active-count coord) => 0)
        (with-catch
          (lambda (_e) (void))
          (lambda ()
            (spec-draft-with-scratch-slot
              coord
              (lambda (_sc _bt _bl)
                (check (spec-draft-scratch-active-count coord) => 1)
                (error "intentional-scratch-abort")))))
        (check (spec-draft-scratch-active-count coord) => 0)))

    (test-case "Actor-Fanout concurrent lease-slot borrow/swap/clear and live memo-cascade stress"
      (let* ((slot        (create-spec-lease-slot 'fanout-stress-slot))
             (uaf-b       (make-atomic-fxbox 0))
             (dbl-b       (make-atomic-fxbox 0))
             (created-b   (make-atomic-fxbox 0))
             (destroyed-b (make-atomic-fxbox 0))
             (stop-b      (make-atomic-fxbox 0))
             (errs        (make-vector 6 #f))
             (make-res    (lambda ()
                            (atomic-fxbox-fetch-add! created-b 1 (memory-order acquire-release))
                            (vector (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
             (destroy-res (lambda (rv)
                            (when (> (atomic-fxbox-ref (vector-ref rv 0) (memory-order acquire)) 0)
                              (atomic-fxbox-fetch-add! uaf-b 1 (memory-order acquire-release)))
                            (when (> (atomic-fxbox-fetch-add! (vector-ref rv 1) 1 (memory-order acquire-release)) 0)
                              (atomic-fxbox-fetch-add! dbl-b 1 (memory-order acquire-release)))
                            (atomic-fxbox-fetch-add! destroyed-b 1 (memory-order acquire-release)))))
        (spec-lease-slot-swap! slot (make-res) destroy-res)
        (let ((threads
               (list
                 ;; Thread 0: rapid concurrent swaps and clears
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 0 e))
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 120)
                             (if (= (modulo i 5) 0)
                               (spec-lease-slot-clear! slot)
                               (spec-lease-slot-swap! slot (make-res) destroy-res))
                             (lp (+ i 1))))
                         (atomic-fxbox-set! stop-b 1 (memory-order release))))))
                 ;; Threads 1..3: concurrent readers borrowing and checking destroyed flag
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 1 e))
                       (lambda ()
                         (let lp ()
                           (when (= (atomic-fxbox-ref stop-b (memory-order acquire)) 0)
                             (spec-lease-slot-with-borrow
                               slot
                               (lambda (rv)
                                 (atomic-fxbox-fetch-add! (vector-ref rv 0) 1 (memory-order acquire-release))
                                 (when (> (atomic-fxbox-ref (vector-ref rv 1) (memory-order acquire)) 0)
                                   (atomic-fxbox-fetch-add! uaf-b 1 (memory-order acquire-release)))
                                 (atomic-fxbox-fetch-add! (vector-ref rv 0) -1 (memory-order acquire-release)))
                               void)
                             (lp)))))))
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 2 e))
                       (lambda ()
                         (let lp ()
                           (when (= (atomic-fxbox-ref stop-b (memory-order acquire)) 0)
                             (spec-lease-slot-ensure-borrow!
                               slot make-res destroy-res
                               (lambda (rv)
                                 (atomic-fxbox-fetch-add! (vector-ref rv 0) 1 (memory-order acquire-release))
                                 (when (> (atomic-fxbox-ref (vector-ref rv 1) (memory-order acquire)) 0)
                                   (atomic-fxbox-fetch-add! uaf-b 1 (memory-order acquire-release)))
                                 (atomic-fxbox-fetch-add! (vector-ref rv 0) -1 (memory-order acquire-release)))
                               void)
                             (lp)))))))
                 ;; Thread 4: concurrent live spec-wave-cascade record + reset + disjoint private-slab propose stress!
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 3 e))
                       (lambda ()
                         (let ((hist (s32vector 10 20 30 40 50 60 70 80))
                               (out  (make-s32vector 8 0))
                               (slab (create-cascade-worker-slab -1)))
                           (let lp ((i 0))
                             (when (< i 80)
                               (spec-cascade-record-committed! 991234 0 hist 8)
                               (spec-cascade-propose-drafts-with-slab!
                                 slab "fanout-c" #f #f 0 #f -1 40 2 4 0 hist 4 #f 991234 0 out)
                               (when (= (modulo i 17) 0)
                                 (reset-spec-memo-index!))
                               (lp (+ i 1)))))))))
                 ;; Thread 5: concurrent spec-wave-cascade fan-out wave (pool slabs 0..W-1) + draft-provider telemetry parity
                 (spawn
                   (lambda ()
                     (with-catch
                       (lambda (e) (vector-set! errs 4 e))
                       (lambda ()
                         (let* ((hist (s32vector 10 20 30 40 50 60 70 80))
                                (jobs (vector (vector "fan-0" #f -1 40 4 0 hist 4)
                                              (vector "fan-1" #f -1 40 4 0 hist 4)
                                              (vector "fan-2" #f -1 40 4 0 hist 4)
                                              (vector "fan-3" #f -1 40 4 0 hist 4)))
                                (flat (make-s32vector 32 0))
                                (lens (make-s32vector 4 0)))
                           (let lp ((i 0))
                             (when (< i 80)
                               (spec-cascade-record-committed! 991234 0 hist 8)
                               (spec-cascade-propose-wave-fanout!
                                 jobs #f #f 0 2 #f 991234 0 flat lens 8 2)
                               (draft-provider-telemetry)
                               (lp (+ i 1))))))))))))
          (for-each thread-join! threads))
        (spec-lease-slot-close! slot)
        (reset-spec-memo-index!)
        (let chk ((i 0))
          (when (< i 6)
            (check (vector-ref errs i) => #f)
            (chk (+ i 1))))
        (check (atomic-fxbox-ref uaf-b (memory-order acquire)) => 0)
        (check (atomic-fxbox-ref dbl-b (memory-order acquire)) => 0)
        ;; Every created resource MUST be destroyed exact-once (zero swap leaks!).
        (check (atomic-fxbox-ref destroyed-b (memory-order acquire))
               => (atomic-fxbox-ref created-b (memory-order acquire)))))))
