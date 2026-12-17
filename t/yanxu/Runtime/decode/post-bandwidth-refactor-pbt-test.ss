;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic POO Property-Based, Complexity, Benchmark & Adversarial Suite for
;;; Post-Bandwidth Forced-First Orchestrator & L2 Closed-Set Ranker:
;;;   1. Closed-Set AST/DFA L2 Ranker (`latent-propagator-rank-closed-set`)
;;;   2. VSync Pareto Micro-Quantum Planner (`UnifiedTileEngine.`) & Scheduler
;;;   3. Four-Tier Forced-First Orchestrator (`EpistemicDecodeOrchestrator.`)
;;;      with exact 0-ULP constrained parity, Blue-Team R1/R2 & Ceiling IX gate
;;;   4. Integration with canonical `ShortCircuitEmmu.` (`runtime/emmu-kv/short-circuit-mmu.ss`)
;;;   5. Sealed Local Policy Evolution Envelope (`Runtime.evolution`)

(import :std/test
        (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/runtime/wavefront/continuation-batch
        :tao3k/kontinuum/runtime/epistemic-collapse/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-orchestrator/engine
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop)

(export post-bandwidth-refactor-pbt-test)

(define-algorithm-spec PostBandwidthOrchestratorSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicDecodeOrchestrator.)
  (feature: 'epistemic-decode-orchestrator)
  (zero-ulp?: #t)
  (properties
    (property "vsync-micro-quantum-planner-always-admissible" (_spec)
      (trials: 64) (seed: 701)
      ((req-slice (gen-fixnum-range 50 5000))
       (req-w     (gen-fixnum-range 1 64))
       (depth     (gen-fixnum-range 1 2)))
      (let* ((res (solve-vsync-microquantum-plan
                    UnifiedAmxProfile. 'q4_0-matvec 2 4 4096 4096 req-slice 60 depth req-w #t #t))
             (sl  (cdr (assq 'slice-us res)))
             (tw  (cdr (assq 'tree-width res)))
             (ok? (cdr (assq 'admissible? res)))
             (na? (cdr (assq 'l3-no-allocate? res))))
        (and ok?
             (fx>= sl 800)
             (fx<= sl 1500)
             (fx<= tw 16)
             na?)))
    (property "ceiling-ix-depth-exit-never-flips-argmax-or-breaks-recurrent-sync" (_spec)
      (trials: 64) (seed: 702)
      ((layer (gen-fixnum-range 1 39))
       (z2    (gen-flonum-range -2.0 2.0))
       (bound (gen-flonum-range 0.05 3.0))
       (gap   (gen-flonum-range 0.01 8.0)))
      (let* ((z1      (fl+ z2 gap))
             (ok-nr   (margin-certified-depth-exit-admissible? layer 40 z1 z2 bound #f 24 0 15 1200))
             (ok-rec  (margin-certified-depth-exit-admissible? layer 40 z1 z2 bound #t 24 5 15 1200))
             (strict? (fl> gap (fl* 2.0 bound))))
        (and (eq? ok-nr strict?)
             (if (fx< layer 24)
               (not ok-rec)
               (eq? ok-rec strict?))))))
  (complexity
    (complexity-law "closed-set-l2-ranker-const-time-bounded-candidates" (_spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((st (make-latent-propagator-core 32 512 #f))
              (leg (s32vector 11 22 33 44 55 66 77 88)))
          (latent-propagator-reset! st (list 1 2 3 4 5 6 7 8 11 22 33))
          (cons st leg)))
      (op: (fx _n)
        (latent-propagator-rank-closed-set (car fx) (cdr fx) 8 0.0 7))))
  (benchmarks
    (benchmark "closed-set-l2-ranker-8-candidates-hot" (_spec)
      (iters: 2000) (samples: 5) (max-us-per-op: 15.0)
      (setup: ()
        (let ((st (make-latent-propagator-core 32 512 #f))
              (leg (s32vector 11 22 33 44 55 66 77 88)))
          (latent-propagator-reset! st (list 1 2 3 4 5 6 7 8 11 22 33))
          (cons st leg)))
      (op: (fx)
        (latent-propagator-rank-closed-set (car fx) (cdr fx) 8 0.0 7)))))

(def post-bandwidth-refactor-pbt-test
  (test-suite "Post-Bandwidth Runtime Refactor (Wave-10B)"
    (test-case "1. POO AlgorithmContract compliance & canonical names across Wave-10B planes"
      (check (element? AlgorithmContract EpistemicDecodeOrchestrator.) => #t)
      (check (.@ EpistemicDecodeOrchestrator. feature-name) => 'epistemic-decode-orchestrator)
      (check (.@ EpistemicDecodeOrchestrator. implementation-name)
             => 'four-tier-forced-first-tlb-vsync-decode-orchestrator)
      (check (element? AlgorithmContract ShortCircuitEmmu.) => #t)
      (check (.@ ShortCircuitEmmu. feature-name) => 'short-circuit-emmu)
      (check (.@ VsyncParetoMicroQuantumScheduler. max-inflight-tickets) => 2)
      (check (.@ VsyncParetoMicroQuantumScheduler. no-allocate-slc?) => #t))

    (test-case "2. Hygienic Std.Testing PBT, O(1) complexity & microbenchmark suite"
      (verify-spec-in-test-suite! PostBandwidthOrchestratorSpec.))

    (test-case "3. Closed-Set AST/DFA L2 Ranker returns strictly legal token & respects priors"
      (let* ((st  (make-latent-propagator-core 32 256 #f))
             (leg (s32vector 101 202 303 404)))
        (latent-propagator-reset! st '(7 8 202 7 8 202 7 8))
        (let-values (((bt bs _ss) (latent-propagator-rank-closed-set st leg 4 0.0 42)))
          (check bt => 202)
          (check (fl> bs 0.0) => #t))))

    (test-case "4. Four-Tier Forced-First Orchestrator: exact 0-ULP constrained parity + >=75% NSR"
      ;; Stateful deterministic oracle whose next token depends on the EXACT full causal
      ;; KV history (`hash(pos, prev-tok)`) — any KV desync immediately breaks 0-ULP!
      (let* ((make-stateful-oracle
               (lambda ()
                 (let ((pos 0) (acc-state 17))
                   (let ((advance-one!
                           (lambda (tk)
                             (set! pos (fx+ pos 1))
                             (set! acc-state (fxand (fx+ (fx* acc-state 131) (fx+ tk pos)) #xffff))
                             (fx+ 1000 (fxmodulo acc-state 16)))))
                     (values
                       (make-decode-backend
                         (lambda (tk _t _s) (values (advance-one! tk) 0))
                         (lambda (toks n _t _s out)
                           (let ((p0 (advance-one! (s32vector-ref toks 0))))
                             (s32vector-set! out 0 p0)
                             (values 1 0)))
                         #f #f #f
                         (lambda () pos)
                         (lambda () 2048)
                         '(9999))
                       ;; Coalesced single-wave sync callback: advances exact stateful KV across `n` tokens!
                       (lambda (toks-s32 n _run-lm)
                         (let lp ((i 0) (pred -1))
                           (if (fx>= i n) pred
                             (lp (fx+ i 1) (advance-one! (s32vector-ref toks-s32 i)))))))))))
             ;; Structured JSON/code grammar: every 8 tokens has 6 forced deterministic tokens
             ;; (`|O(C)| = 1`) followed by 2 irreducible bifurcations (`|O(C)| > 1`).
             (forced-span-at
               (lambda (_cur em)
                 (let ((m (fxmodulo em 8)))
                   (if (fx= m 0)
                     (values (list 501 502 503 504 505 506) #f 0 'spec-complete)
                     (values '() (s32vector 1000 1001 1002 1003) 4 'spec-complete)))))
             (max-toks 48)
             ;; Ground truth: token-by-token constrained B=1 (pays 48 neural waves!)
             (ref-toks
               (let-values (((bk _sync) (make-stateful-oracle)))
                 (let ((step (decode-backend-step-fn bk)))
                   (let lp ((cur 42) (em 0) (out '()))
                     (if (fx>= em max-toks)
                       (reverse out)
                       (let-values (((fspan _l _n _c) (forced-span-at cur em)))
                         (if (pair? fspan)
                           (let flp ((xs fspan) (c cur) (e em) (o out))
                             (if (or (null? xs) (fx>= e max-toks))
                               (lp c e o)
                               (begin
                                 ;; Sequential B=1 constrained decode pays 1 GPU step per forced token!
                                 (step c 0.0 0)
                                 (flp (cdr xs) (car xs) (fx+ e 1) (cons (car xs) o)))))
                           (let-values (((nxt _nan) (step cur 0.0 0)))
                             (lp nxt (fx+ em 1) (cons nxt out))))))))))
             ;; Post-Bandwidth Four-Tier Forced-First Orchestrator!
             (pb-out '())
             (pb-tel
               (let-values (((bk sync-fn) (make-stateful-oracle)))
                 (let ((hooks (make-default-epistemic-hooks
                                2200000000 #t #f #f forced-span-at sync-fn #f #f)))
                   (epistemic-decode-run!
                     bk hooks 42 '(1 2 3 42) max-toks 0.0 7
                     (lambda (tk) (set! pb-out (cons tk pb-out))))))))
        ;; 100% bit-exact 0-ULP constrained equivalence!
        (check (reverse pb-out) => ref-toks)
        ;; 36/48 = 75% forced zero-DRAM tokens; total GPU waves slashed from 48 -> 12 (4.0x fewer!)
        (check (epistemic-decode-telemetry-tier0-forced-tokens pb-tel) => 36)
        (check (fl>= (epistemic-decode-telemetry-nsr pb-tel) 0.75) => #t)
        (check (fx<= (fx+ (epistemic-decode-telemetry-l3-neural-waves pb-tel)
                          (epistemic-decode-telemetry-lazy-kv-sync-waves pb-tel)) 12) => #t)
        (check (fl> (epistemic-decode-telemetry-vcv pb-tel) 0.0) => #t)))

    (test-case "5. Blue-Team R1 Cold-Novelty Fast-Bypass & R2 IntentOpen Autonomy Firewall"
      (let* ((slab (epistemic-tlb-slab-create 64))
             (_ (epistemic-tlb-record-observation! slab 111 #t))
             (_ (epistemic-tlb-record-observation! slab 111 #t))
             (_ (epistemic-tlb-install! slab 111 7 1 1 2 3 4 5 10 99 1 #t (lambda (x) x)))
             (pos 0)
             (bk (make-decode-backend
                   (lambda (tk _t _s) (set! pos (fx+ pos 1)) (values (fx+ tk 1) 0))
                   #f #f #f #f (lambda () pos) (lambda () 512) '(9999)))
             ;; R2 test: IntentOpen MUST block L0 silent commit even when TLB matches!
             (io-hooks (make-default-epistemic-hooks
                         2200000000 #f slab
                         (lambda (_c _e) (values 111 7 1 1 2 3 4 5 'intent-open '(88 89)))
                         #f #f #f #f))
             (tel-io (epistemic-decode-run! bk io-hooks 10 '(10) 6 0.0 1 #f)))
        (check (epistemic-decode-telemetry-l0-tlb-tokens tel-io) => 0)
        (check (fx> (epistemic-decode-telemetry-intent-open-blocks tel-io) 0) => #t)
        (check (fx> (epistemic-decode-telemetry-cold-novelty-bypasses tel-io) 0) => #t)))

    (test-case "6. Canonical ShortCircuitEmmu integration: 3-level EVA, residual partition & Fault Elevator"
      (let* ((mmu  (make-short-circuit-emmu-instance "post-bandwidth-test" 64))
             (eva0 (make-eva 777 1 10 #xF (u64vector 1 2 3 4) 1 #f))
             (eva1 (make-eva 888 2 10 #xF (u64vector 5 6 7 8) 4 #f))
             (eva2 (make-eva 777 1 10 #xF (u64vector 1 2 3 4) 1 #t)))
        (.call mmu install-l0! 0 eva0 (lambda (_) 'ok-rule))
        (let-values (((lvl0 sl0 h0) (.call mmu translate eva0))
                     ((lvl1 _s1 _h1) (.call mmu translate eva1))
                     ((lvl2 _s2 _h2) (.call mmu translate eva2)))
          (check (.@ lvl0 level-name) => 'l0-morphism-tlb)
          (check sl0 => 0)
          (check (h0 'arg) => 'ok-rule)
          (check (.@ lvl1 level-name) => 'l1-slc-micro-core)
          (check (.@ lvl2 level-name) => 'l2-epistemic-fault))
        (let ((rp (.call mmu partition-residual 100 90 50.0 10.0 #f))
              (ra (.call mmu partition-residual 100 90 50.0 10.0 #t)))
          (check (.@ rp use-residual?) => #t)
          (check (.@ ra audit-bypass?) => #t)
          (check (.@ ra use-residual?) => #f))
        (.call mmu elevator-enqueue! 'fg-req-1 eva2 #t 100)
        (check (.call mmu elevator-should-dispatch? 0 100) => 'zero-runnable-symbolic)
        (check (.call mmu elevator-should-dispatch? 5 100) => #f)
        (check (.call mmu elevator-should-dispatch? 5 2100) => 'foreground-deadline)
        (check (length (.call mmu elevator-drain!)) => 1)))

    (test-case "7. Runtime.evolution Sealed Local Policy Envelope rejects out-of-bounds & widening"
      (let* ((p0   (make-default-sealed-policy))
             (good (make-sealed-epistemic-policy 4 12 12 1000 #f))
             (wide (make-sealed-epistemic-policy 4 15 12 1000 #f))
             (bigw (make-sealed-epistemic-policy 4 12 64 1000 #f))
             (dist (make-sealed-epistemic-policy 4 12 8 1200 #t))
             (p1   (self-evolution-evolve-epistemic-policy p0 good)))
        (check (sealed-epistemic-policy-trust-radius p1) => 12)
        (check (self-evolution-evolve-epistemic-policy p1 wide) => p1)
        (check (self-evolution-evolve-epistemic-policy p1 bigw) => p1)
        (check (self-evolution-evolve-epistemic-policy p1 dist) => p1)))))
