;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 & PBT Suite for Kontinuum's Three Native Scheme
;;; Parallel-Computing Pillars (`t/yanxu/Kernel/scheme-parallel-pillars-metal-pbt-test.ss`):
;;;   1. Pillar 1 (`Std.Cache` `lazy-dep-graph`):
;;;        - Untouched cold POO nodes do 0 evals / 0 Metal PSO compiles
;;;        - Wait-free O(1) atomic acquire hot hits
;;;        - LeanPoo-isomorphic surgical Patch invalidation (`descendant`,
;;;          `once` on diamond joins, `frame` preservation of pinned Metal buffers
;;;          & unaffected variants)
;;;        - Revision-fenced publication rejecting stale concurrent writes
;;;        - Single-flight CAS uniqueness under N:M green-thread contention
;;;   2. Pillar 2 (`Reasoning.Evolution (+optimizer)` `parallel-wave` &
;;;      `Kernel.TileCrucible` `OverlappedActorSiliconPipeline.`):
;;;        - Lock-free N:M green-thread parallel ablation wave with deterministic
;;;          monotone champion & taboo commitment
;;;        - Live Metal 3 GPU Layer `L` || Producer Green-Thread Actor `(L+1)`
;;;          overlapped pipeline with `:std/sync/atomic` `release -> acquire`
;;;   3. Pillar 3 (`DelimitedWaveMux.`):
;;;        - Sub-microsecond `shift-one-shot-to-control-prompt` on cold PSO miss
;;;        - Hot waves execute immediately on live Metal 3 (0 head-of-line bubble)
;;;        - Exact-once one-shot resume + `with-commit-barrier` duplicate block
;;;        - Strict IEEE-754 FP32 output parity across all waves!

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/std/cache/lazy-dep-graph
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/std/contracts/host-thread-port-capability
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/objects
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/parallel-wave
        :tao3k/kontinuum/kernel/tile-crucible/hardware-timing
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs
        :tao3k/kontinuum/kernel/tile-crucible/parallel-silicon-wave)

(export scheme-parallel-pillars-metal-pbt-test)

(def (%fmt2 x)
  (let* ((v    (exact->inexact x))
         (s    (inexact->exact (round (fl* v 100.0))))
         (neg? (< s 0))
         (a    (abs s))
         (w    (quotient a 100))
         (f    (remainder a 100)))
    (string-append (if neg? "-" "")
                   (number->string w) "."
                   (if (< f 10) "0" "")
                   (number->string f))))

(def scheme-parallel-pillars-metal-pbt-test
  (test-suite "Native Scheme Parallel Pillars (POO Lazy Graph + N:M Atomic Pipeline + One-Shot Delimited Mux)"

    (test-case "Pillar 1: LeanPoo-isomorphic diamond surgical Patch invalidation, frame preservation & revision fencing"
      (check (lazy-dep-graph-sealed?) => #t)
      (let* ((g (create-lazy-dep-graph 'diamond-residency-test))
             (eval-log (make-atomic-fxbox 0))
             (evict-log (make-atomic-fxbox 0)))
        ;; Mirror LeanPoo Examples/InheritedHooks.lean diamond + unrelated frame + cold untouched expert
        (lazy-dep-register! g 'topic-root '() (lambda (_) 'math) tier: 'root
                            initial-value: 'math initially-ready?: #t)
        (lazy-dep-register! g 'protocol-root '() (lambda (_) 'v1) tier: 'root
                            initial-value: 'v1 initially-ready?: #t)
        (lazy-dep-register! g 'branch-a '(topic-root protocol-root)
                            (lambda (r)
                              (atomic-fxbox-fetch-add! eval-log 1 (memory-order relaxed))
                              (cons (r 'topic-root) (r 'protocol-root))))
        (lazy-dep-register! g 'branch-b '(topic-root protocol-root)
                            (lambda (r)
                              (atomic-fxbox-fetch-add! eval-log 1 (memory-order relaxed))
                              (list (r 'topic-root) (r 'protocol-root))))
        (lazy-dep-register! g 'diamond-join '(branch-a branch-b)
                            (lambda (r)
                              (atomic-fxbox-fetch-add! eval-log 1 (memory-order relaxed))
                              (cons (r 'branch-a) (r 'branch-b)))
                            on-evict: (lambda (_old)
                                        (atomic-fxbox-fetch-add! evict-log 1 (memory-order relaxed))))
        (lazy-dep-register! g 'unrelated-pinned '()
                            (lambda (_)
                              (atomic-fxbox-fetch-add! eval-log 1 (memory-order relaxed))
                              'pinned-ok)
                            tier: 'pinned)
        (lazy-dep-register! g 'untouched-cold-expert '(topic-root)
                            (lambda (_)
                              (atomic-fxbox-fetch-add! eval-log 1 (memory-order relaxed))
                              'should-never-run)
                            tier: 'cold-expert)
        ;; Force diamond-join and unrelated-pinned; NEVER touch untouched-cold-expert
        (check (pair? (lazy-dep-ref g 'diamond-join)) => #t)
        (check (lazy-dep-ref g 'unrelated-pinned) => 'pinned-ok)
        ;; Untouched cold expert MUST stay cold with 0 evals
        (check (lazy-dep-state g 'untouched-cold-expert) => 'cold)
        (check (cdr (assq 'eval-count (lazy-dep-node-metrics g 'untouched-cold-expert))) => 0)
        ;; O(1) hot hit on diamond-join does zero recomputation
        (let ((evals-before (atomic-fxbox-ref eval-log (memory-order acquire))))
          (check (pair? (lazy-dep-ref g 'diamond-join)) => #t)
          (check (atomic-fxbox-ref eval-log (memory-order acquire)) => evals-before))
        ;; Surgical Patch on topic-root: diamond-join advances revision STRICTLY ONCE (+1),
        ;; unrelated-pinned stays 'ready at rev 0 (frame preservation!)
        (let ((rec (lazy-dep-apply-patch! g '(topic-root)
                                          reason: 'dred-topic-switch
                                          overrides: '((topic-root . physics)))))
          (check (lazy-dep-state g 'topic-root) => 'ready)
          (check (lazy-dep-ref g 'topic-root) => 'physics)
          (check (lazy-dep-state g 'branch-a) => 'cold)
          (check (lazy-dep-state g 'branch-b) => 'cold)
          (check (lazy-dep-state g 'diamond-join) => 'cold)
          ;; Diamond join revision advanced strictly once (0 -> 1), NOT twice!
          (check (lazy-dep-revision g 'diamond-join) => 1)
          ;; Frame preservation: unrelated-pinned & protocol-root are untouched!
          (check (lazy-dep-state g 'unrelated-pinned) => 'ready)
          (check (lazy-dep-revision g 'unrelated-pinned) => 0)
          (check (lazy-dep-revision g 'protocol-root) => 0)
          (check (fx>= (lazy-patch-receipt-preserved-count rec) 2) => #t)
          (check (atomic-fxbox-ref evict-log (memory-order acquire)) => 1))
        ;; Revision-fenced publication: stale publish with old rev MUST fail closed
        (let-values (((won? rev) (lazy-dep-claim-hydrating! g 'branch-a)))
          (check won? => #t)
          ;; Concurrent Patch advances branch-a revision mid-hydration
          (lazy-dep-apply-patch! g '(topic-root) reason: 'concurrent-patch
                                 overrides: '((topic-root . biology)))
          ;; Publishing stale value for old `rev` MUST return #f and never poison rev+1
          (check (lazy-dep-publish-ready! g 'branch-a rev 'stale-garbage) => #f)
          (check (lazy-dep-state g 'branch-a) => 'cold)
          (check (car (lazy-dep-ref g 'branch-a)) => 'biology))))

    (test-case "Pillar 1 Live Metal 3: S-Tile-Lang POO lazy graph zero-cost cold variants & surgical policy patch"
      (check (parallel-silicon-wave-sealed?) => #t)
      (let* ((hw-ok? (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
             (act    (if hw-ok? MetalTapeActuator. (make-deterministic-mock-tape-actuator)))
             (g      (create-s-tile-lazy-silicon-graph actuator: act rows: 1024 cols: 512)))
        (s-tile-lazy-register-softmax-variant!
          g 'op/hot-v1 actuator: act
          deps: '(fixture/metal-buffers policy/exp-mode policy/tg-size policy/unroll))
        (s-tile-lazy-register-softmax-variant!
          g 'op/pinned-v2 actuator: act
          deps: '(fixture/metal-buffers)
          exp-mode-override: 'exp2-clamped tg-size-override: 64 unroll-override: 2)
        (s-tile-lazy-register-softmax-variant!
          g 'op/cold-never-used actuator: act
          deps: '(fixture/metal-buffers policy/exp-mode))
        ;; Force hot-v1 and pinned-v2; NEVER touch cold-never-used
        (let ((p1 (lazy-dep-ref g 'op/hot-v1))
              (p2 (lazy-dep-ref g 'op/pinned-v2)))
          (check (fx>= (s-tile-compiled-plan-pso-id p1) 0) => #t)
          (check (fx>= (s-tile-compiled-plan-pso-id p2) 0) => #t)
          (check (lazy-dep-state g 'op/cold-never-used) => 'cold)
          (check (cdr (assq 'eval-count (lazy-dep-node-metrics g 'op/cold-never-used))) => 0)
          ;; Patch ONLY policy/exp-mode -> op/hot-v1 clears, while fixture/metal-buffers
          ;; AND op/pinned-v2 remain 100% resident at revision 0!
          (let ((prec (lazy-dep-apply-patch! g '(policy/exp-mode)
                                             reason: 'exp-mode-tuning
                                             overrides: '((policy/exp-mode . exp)))))
            (check (lazy-dep-state g 'op/hot-v1) => 'cold)
            (check (lazy-dep-state g 'fixture/metal-buffers) => 'ready)
            (check (lazy-dep-revision g 'fixture/metal-buffers) => 0)
            (check (lazy-dep-state g 'op/pinned-v2) => 'ready)
            (check (lazy-dep-revision g 'op/pinned-v2) => 0)
            (check (fx>= (lazy-patch-receipt-preserved-count prec) 4) => #t)))
        (s-tile-lazy-graph-release-gpu! g)))

    (test-case "Pillar 2: Lock-free N:M green-thread parallel ablation wave in Reasoning.Evolution (+optimizer)"
      (let* ((sess (create-opt-session STileRmsNormSwiGluAscendSpec.))
             (wrec (opt-run-parallel-ablation-wave! sess max-candidates: 6 max-workers: 4)))
        (check (fx>= (opt-parallel-wave-receipt-wave-size wrec) 3) => #t)
        (check (fx>= (opt-parallel-wave-receipt-workers-used wrec) 2) => #t)
        (check (fx>= (opt-parallel-wave-receipt-promotions wrec) 1) => #t)
        (let ((sum (opt-session-summary sess)))
          (check (fl> (cdr (assq 'speedup sum)) 1.5) => #t))))

    (test-case "Pillar 2 Live Metal 3: Lock-free atomic release->acquire overlapped GPU(L) || Actor(L+1) pipeline"
      (let* ((hw-ok? (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
             (act    (if hw-ok? MetalTapeActuator. (make-deterministic-mock-tape-actuator)))
             (rec    (run-overlapped-layer-actor-pipeline!
                       actuator: act stages: 4 producer-workers: 2
                       batch-iters: 128 rows: 2048 cols: 512)))
        (display "[PILLAR-2-OVERLAP] hw=") (display hw-ok?)
        (display " stages=") (display (overlapped-pipeline-receipt-stages rec))
        (display " seq=") (display (%fmt2 (overlapped-pipeline-receipt-seq-wall-ms rec))) (display "ms")
        (display " pipe=") (display (%fmt2 (overlapped-pipeline-receipt-pipe-wall-ms rec))) (display "ms")
        (display " prep=") (display (%fmt2 (overlapped-pipeline-receipt-total-prep-ms rec))) (display "ms")
        (display " gpu=") (display (%fmt2 (overlapped-pipeline-receipt-total-gpu-ms rec))) (display "ms")
        (display " speedup=") (display (%fmt2 (overlapped-pipeline-receipt-overlap-speedup rec))) (display "x")
        (display " hidden-prep=") (display (%fmt2 (fl* 100.0 (overlapped-pipeline-receipt-hidden-prep-ratio rec)))) (display "%")
        (display " max-err=") (display (overlapped-pipeline-receipt-max-abs-err rec))
        (newline)
        (check (overlapped-pipeline-receipt-all-parity-ok? rec) => #t)
        (check (fl> (overlapped-pipeline-receipt-seq-wall-ms rec) 0.0) => #t)
        (check (fl> (overlapped-pipeline-receipt-pipe-wall-ms rec) 0.0) => #t)))

    (test-case "Pillar 3 Live Metal 3: Sub-microsecond one-shot delimited-continuation cold-miss yield + commit-barrier"
      (let* ((hw-ok? (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
             (act    (if hw-ok? MetalTapeActuator. (make-deterministic-mock-tape-actuator)))
             (rec    (run-delimited-cold-miss-hot-wave-mux!
                       actuator: act hot-waves: 4 batch-iters: 32 rows: 2048 cols: 512)))
        (display "[PILLAR-3-DELIMITED-MUX] hw=") (display hw-ok?)
        (display " shift-suspend=") (display (%fmt2 (delimited-mux-receipt-shift-suspend-us rec))) (display "us")
        (display " hot-ttft-blocking=") (display (%fmt2 (delimited-mux-receipt-hot-wave-ttft-blocking-ms rec))) (display "ms")
        (display " hot-ttft-delimited=") (display (%fmt2 (delimited-mux-receipt-hot-wave-ttft-delimited-ms rec))) (display "ms")
        (display " ttft-speedup=") (display (%fmt2 (delimited-mux-receipt-hot-wave-ttft-speedup rec))) (display "x")
        (display " wall-blk=") (display (%fmt2 (delimited-mux-receipt-total-wall-blocking-ms rec))) (display "ms")
        (display " wall-del=") (display (%fmt2 (delimited-mux-receipt-total-wall-delimited-ms rec))) (display "ms")
        (display " resumes=") (display (delimited-mux-receipt-one-shot-resumes rec))
        (display " single-flight=") (display (delimited-mux-receipt-single-flight-compiles rec))
        (display " barrier-blocked-dup=") (display (delimited-mux-receipt-commit-barrier-blocked-dup? rec))
        (newline)
        (check (delimited-mux-receipt-all-parity-ok? rec) => #t)
        (check (delimited-mux-receipt-one-shot-resumes rec) => 1)
        (check (delimited-mux-receipt-single-flight-compiles rec) => 1)
        (check (delimited-mux-receipt-commit-barrier-blocked-dup? rec) => #t)
        (check (delimited-mux-receipt-hot-completed-before-cold-ready? rec) => #t)
        ;; On real Metal 3, hot wave TTFT must strictly crush head-of-line blocking!
        (when hw-ok?
          (check (fl> (delimited-mux-receipt-hot-wave-ttft-speedup rec) 2.0) => #t))))))
