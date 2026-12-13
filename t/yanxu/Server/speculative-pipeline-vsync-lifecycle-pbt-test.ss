;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Tests.Server.SpeculativePipelineVsyncLifecyclePbt
;;; Feature: speculative-pipeline-vsync-lifecycle-closure
;;;
;;; Declarative `Std.Testing` verification suite (PBT + O(1) complexity +
;;; hot-path benchmark) for the modular Speculative-Plane native
;;; `:std/sync/channel` egress worker, strict-prefix disk admission,
;;; aborted-request dual cleanup, VSync-clamped four-tier decode guards,
;;; and POO / tracked CLOS-MOP / `Std.Pipelines` integration.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline)

(export speculative-pipeline-vsync-lifecycle-spec-test
        speculative-pipeline-vsync-lifecycle-pbt-test)

(def (make-pure-test-server-state)
  (make-server-state
    "pure-spec-test" #f #f (vector) #f #f #f #f (radix-create 'pure-arena 8)
    4 64 8 64 4 32
    (make-hash-table) (make-hash-table)
    (make-live-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'test-q) #f '()
    (make-atomic-fxbox 0) (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    "audit" "pure-scheme" #t 1
    '() '() (make-atomic-fxbox 0) #f -1 #f
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (make-pure-test-req (rid : :string) (max-toks : :fixnum := 16) (stream? : :boolean := #f))
  (make-gen-req
    rid (vector 1 2 3 4) 4 12345 "1:0:1:4"
    max-toks #f '() #f '() #f #f #f 1 0 stream? #f
    (make-atomic-fxbox 0)
    #f #f #f #f #f -1 -1 '() 0 0 4 '() #f 0 #f #f 0.0 0 0 '() #f
    6 4 1500 #f #f
    0 0 0 0 0 2000 0 0 0.0 0 0
    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
    '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
    (make-completion-fifo-gate 'req-ev) #f '() #f
    (default-kv-scope "1:0:1:4") ""
    0 #f #f #f))

(define-algorithm-spec SpeculativePipelineVsyncLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: SpeculativePipelineEngine.)
  (feature: 'speculative-pipeline-vsync-lifecycle)

  (properties
    (property "vsync-tree-clamp-and-break-even-always-hold" (spec)
      (trials: 60)
      (seed: 501)
      ((req-b   (gen-fixnum-range 0 8))
       (req-w   (gen-fixnum-range 0 16))
       (rem-cap (gen-fixnum-range 0 32))
       (tries   (gen-fixnum-range 0 12))
       (hits    (gen-fixnum-range 0 12)))
      (let-values (((eb ew) (spec-vsync-clamped-dimensions req-b req-w rem-cap)))
        (let* ((nodes (fx* eb ew))
               (slice-us (spec-estimate-verify-slice-us nodes))
               (be? (spec-break-even-admissible? hits tries))
               (expected-be? (or (fx< tries 4) (> (* hits 1200) (* tries 300)))))
          (and (fx>= eb 1)
               (fx<= eb 4)
               (fx<= nodes 16)
               (fx<= slice-us 1500)
               (eq? be? expected-be?)))))

    (property "strict-disk-prefix-and-winning-branch-bounds" (spec)
      (trials: 60)
      (seed: 502)
      ((start-pos   (gen-fixnum-range 0 64))
       (cached-toks (gen-fixnum-range 0 96))
       (prompt-len  (gen-fixnum-range 1 96))
       (win-b       (gen-fixnum-range -2 6))
       (num-b       (gen-fixnum-range 0 4)))
      (let ((disk-ok? (spec-disk-prefix-admissible? start-pos cached-toks prompt-len))
            (win-ok?  (spec-valid-winning-branch? win-b num-b)))
        (and (eq? disk-ok? (and (fx> cached-toks start-pos) (fx< cached-toks prompt-len)))
             (eq? win-ok? (and (fx>= win-b 0) (fx< win-b num-b))))))

    (property "aborted-request-dual-reclamation-and-zero-erasure-stratum-extract" (spec)
      (trials: 24)
      (seed: 503)
      ((init-w (gen-fixnum-range 2 8))
       (seq-id (gen-fixnum-range 1 500)))
      (let ((rid (string-append "pbt-abort-" (number->string seq-id))))
        (get-or-init-spec-ctrl! rid init-w)
        (spec-cleanup-aborted-req! rid)
        (and (not (take-spec-ctrl! rid))
             (null? (extract-stratum-prefix-entries #f "hello" #f))
             (null? (extract-stratum-prefix-entries #f "hello" (hash ("stratum_prefixes" '())))))))

    (property "native-channel-egress-restart-stop-drain-and-inline-fallback" (spec)
      (trials: 12)
      (seed: 504)
      ((n-pre (gen-fixnum-range 1 4)))
      (let ((st (make-pure-test-server-state)))
        (start-fanout-post-worker! st)
        (let* ((active0? (fanout-post-worker-active? st))
               (r1 (make-pure-test-req "pbt-egress-one" 8 #t))
               (r2 (make-pure-test-req "pbt-egress-two" 8 #t))
               (r3 (make-pure-test-req "pbt-egress-three" 8 #t)))
          (fanout-post-emit-done! st r1 (list (cons 'n n-pre)))
          ;; Restart drains r1 cleanly via native Channel EOF + Completion before installing fresh worker.
          (start-fanout-post-worker! st)
          (let* ((active1? (fanout-post-worker-active? st))
                 (ev1 (req-pop-event-timeout! r1 2.0)))
            (fanout-post-emit-done! st r2 (list (cons 'n (fx+ n-pre 1))))
            (stop-fanout-post-worker! st)
            (stop-fanout-post-worker! st)
            (let* ((active2? (fanout-post-worker-active? st))
                   (ev2 (req-pop-event-timeout! r2 2.0)))
              ;; Post-stop emit fails closed to immediate inline emit (zero dropped events).
              (fanout-post-emit-done! st r3 '((reason . inline)))
              (let ((ev3 (req-pop-event-timeout! r3 1.0)))
                (and active0?
                     active1?
                     (not active2?)
                     (pair? ev1) (eq? (car ev1) 'done)
                     (pair? ev2) (eq? (car ev2) 'done)
                     (pair? ev3) (eq? (car ev3) 'done))))))))

    (property "forced-span-zero-verify-emission-and-clos-pipeline" (spec)
      (trials: 24)
      (seed: 505)
      ((req-b (gen-fixnum-range 1 6))
       (req-w (gen-fixnum-range 2 10)))
      (let* ((st (make-pure-test-server-state))
             (req (make-pure-test-req "pbt-forced-req" 8 #f))
             (res1 (spec-apply-forced-span-tokens! st req '(10 20 30) 99))
             (res2 (spec-apply-forced-span-tokens! st req '(40 99 50) 99))
             (ok-out (.call SpeculativeAdmissionPipeline. run
                            (list (cons 'hits 3) (cons 'tries 4)
                                  (cons 'branches req-b) (cons 'width req-w)
                                  (cons 'rem-cap 32)
                                  (cons 'disk-prefix '(0 32 64)))))
             (cold-out (.call SpeculativeAdmissionPipeline. run
                              (list (cons 'hits 0) (cons 'tries 4)
                                    (cons 'branches req-b) (cons 'width req-w)
                                    (cons 'rem-cap 32))))
             (val (pipeline-outcome-value ok-out)))
        (and (eq? res1 'continue)
             (eq? res2 'stop)
             (fx= (gen-req-decode-step req) 4)
             (fx= (gen-req-last-tok req) 40)
             (fx= (gen-req-spec-passes req) 0)
             (eq? (pipeline-outcome-status ok-out) 'completed)
             (fx<= (fx* (cdr (assq 'vsync-branches val))
                        (cdr (assq 'vsync-width val)))
                   16)
             (fx<= (cdr (assq 'vsync-slice-us val)) 1500)
             (eq? (pipeline-outcome-status cold-out) 'rejected)))))

  (complexity
    (law "vsync-clamp-and-guards-are-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n) n)
      (op: (n _sz)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 128)
            acc
            (let-values (((eb ew) (spec-vsync-clamped-dimensions 4 6 n)))
              (let ((ok1 (spec-break-even-admissible? 3 4))
                    (ok2 (spec-disk-prefix-admissible? 0 32 64))
                    (ok3 (spec-valid-winning-branch? 1 eb)))
                (lp (fx+ i 1)
                    (fx+ acc eb ew (if (and ok1 ok2 ok3) 1 0))))))))))

  (benchmarks
    (benchmark "speculative-vsync-clamp-and-guards-hot" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 3)
      (setup: () 32)
      (op: (rem-cap)
        (let-values (((eb ew) (spec-vsync-clamped-dimensions 4 6 rem-cap)))
          (fx+ eb ew (if (spec-break-even-admissible? 3 4) 1 0)))))))

(define-algorithm-test-suite speculative-pipeline-vsync-lifecycle-spec-test
  "Server.speculative-plane Native Channel Egress & VSync Lifecycle Spec"
  SpeculativePipelineVsyncLifecycleSpec.)

(def speculative-pipeline-vsync-lifecycle-pbt-test
  (test-suite "Server.speculative-plane Tracked CLOS-MOP & Telemetry Audit"
    (test-case "Tracked CLOS-MOP capabilities, specialization & telemetry snapshot"
      (check (engine-contract-admissible?
               SpeculativePipelineEngine.
               '((branches . 4) (width . 6) (rem-cap . 32) (disk-prefix . (0 32 64))))
             => #t)
      (check (engine-contract-admissible?
               SpeculativePipelineEngine.
               '((branches . 2) (width . 4) (rem-cap . 16) (disk-prefix . (0 64 64))))
             => #f)
      (let ((caps (engine-capabilities SpeculativePipelineEngine.))
            (pb   (engine-specialize SpeculativePipelineEngine. EpistemicServingRegime.))
            (cn   (engine-specialize SpeculativePipelineEngine. ColdNoveltyServingRegime.))
            (snap ((.@ SpeculativePipelineTelemetryCollector. collect))))
        (check (pair? (memq 'drain-safe-post-egress-broker caps)) => #t)
        (check (pair? (memq 'vsync-tree-width-clamp caps)) => #t)
        (check (pair? (memq 'strict-prefix-disk-hydration caps)) => #t)
        (check (cdr (assq 'vsync-max-tree-nodes pb)) => 16)
        (check (cdr (assq 'forced-span-zero-verify? pb)) => #t)
        (check (cdr (assq 'break-even-bypass? cn)) => #t)
        (check (hash-ref snap "vsync_max_tree_nodes" 0) => 16)
        (check (hash-table? (hash-ref snap "egress" #f)) => #t)))))
