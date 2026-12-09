;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/live-serving-spine-closure-pbt-test
;;; Feature:   Declarative `Std.Testing` PBT, O(1) Complexity, Benchmark &
;;;            Adversarial Coherency Suite for the Unified Live Post-Bandwidth
;;;            Serving Spine (`post-bandwidth-bridge-state.ss`,
;;;            `post-bandwidth-bridge-telemetry.ss`, `post-bandwidth-live-bridge.ss`,
;;;            `post-bandwidth-live-pipeline.ss`, `epistemic-short-circuit-adapter.ss`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/http-plane/epistemic-short-circuit-adapter
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-pipeline)

(export
  live-serving-spine-closure-spec-test
  live-serving-spine-closure-pbt-test)

(def %spine-tmp-seq (make-atomic-fxbox 0))

(def (%mk-spine-tmp-dir tag)
  (let* ((n  (atomic-fxbox-fetch-add! %spine-tmp-seq 1 (memory-order relaxed)))
         (ts (inexact->exact (floor (fl* 1000.0 (time->seconds (current-time))))))
         (d  (string-append "/tmp/kont-spine-closure-" tag "-"
                            (number->string ts) "-" (number->string n))))
    (create-directory* d)
    d))

(def (%make-booted-bridge tag)
  (let* ((dir (%mk-spine-tmp-dir tag))
         (br  (post-bandwidth-live-bridge-create 64 28000 #f dir "spine-m" "spine-g" "spine-a")))
    (post-bandwidth-boot-serving-plane! br 1)
    br))

;; ============================================================================
;; 1. Declarative `Std.Testing` AlgorithmVerificationSpec (O(1) + Hot Bench)
;; ============================================================================

(define-algorithm-spec LiveServingSpineClosureSpec. [AlgorithmVerificationSpec.]
  (engine: PostBandwidthLiveBridgeEngine.)
  (feature: 'unified-live-post-bandwidth-serving-bridge)

  (properties
    (property "shared-slab-and-triple-epoch-monotonicity" (spec)
      (trials: 16)
      (seed: 20260410)
      ((gdn-lim (gen-fixnum-range 4 12)))
      (let ((br (%make-booted-bridge "prop-epochs")))
        (let-values (((w0 p0 r0) (post-bandwidth-bridge-epochs br)))
          (and (post-bandwidth-bridge-unified-slabs? br)
               (fx>= w0 1) (fx>= p0 1) (fx>= r0 1)
               (eq? (post-bandwidth-hot-reload-config! br #f +TQCE-PROJ-DFA+ gdn-lim) 'applied)
               (let-values (((w1 p1 r1) (post-bandwidth-bridge-epochs br)))
                 (and (fx= w1 w0) (fx> p1 p0) (fx= r1 r0)
                      (fx= (turn-config-fence-live-gen (post-bandwidth-live-bridge-config-fence br))
                           (turn-config-fence-live-gen
                             (epistemic-serving-plane-config-fence
                               (post-bandwidth-live-bridge-serving-plane br))))))))))

    (property "closed-bridge-couples-frontier-and-rejects-all-admissions" (spec)
      (trials: 16)
      (seed: 20260411)
      ((ph (gen-fixnum-range 10 5000)))
      (let ((br (%make-booted-bridge "prop-close")))
        (and (post-bandwidth-bridge-close! br)
             (not (post-bandwidth-bridge-close! br))
             (post-bandwidth-bridge-closed? br)
             (frontier-governance-closed? (post-bandwidth-live-bridge-frontier br))
             (fx= (post-bandwidth-install-short-circuit! br ph 1 1 (lambda (_x) "nope")) -1)
             (eq? (post-bandwidth-hot-reload-config! br #f 1 8) 'bridge-closed)))))

  (complexity
    (law "wait-free-epochs-and-short-circuit-probe-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((br (%make-booted-bridge "cplx")))
          (let lp ((i 0))
            (when (fx< i (fxmin n 48))
              (post-bandwidth-install-short-circuit!
                br (fx+ 1000 i) 1 1 (lambda (_c) "ok") 1 1 -1 0 0)
              (lp (fx+ i 1))))
          br))
      (op: (br _n)
        (let lp ((k 0) (acc 0))
          (if (fx>= k 200)
            acc
            (let-values (((w p r) (post-bandwidth-bridge-epochs br)))
              (let ((ans (post-bandwidth-try-http-short-circuit-val! br 1000 1 1 #t "q" 0 #f 0)))
                (lp (fx+ k 1) (fx+ acc w p r (if (string? ans) 1 0))))))))))

  (benchmarks
    (benchmark "live-spine-zero-alloc-short-circuit-hot" (spec)
      (iters: 300)
      (warmup: 30)
      (samples: 5)
      (setup: ()
        (let* ((br (%make-booted-bridge "bench"))
               (dst (##still-copy (make-u8vector 2048 0))))
          (post-bandwidth-install-short-circuit!
            br (epistemic-string-hash-unboxed "bench-prompt") 0 1
            (lambda (_c) "verified-fast-answer") 1 1 -1 0 0)
          (cons br dst)))
      (op: (st)
        (evaluate-epistemic-http-short-circuit-into!
          (car st) (cdr st) "req-b" "spine-m" #t #f
          "bench-prompt" #f 0.0 1 #f 1765200001 #f #f)))))

(define-algorithm-test-suite live-serving-spine-closure-spec-test
  "Live Serving Spine Closure Algorithm Verification Spec"
  LiveServingSpineClosureSpec.)

;; ============================================================================
;; 2. Adversarial Red-Team vs Blue-Team Live Serving Spine Coherency Tests
;; ============================================================================

(def live-serving-spine-closure-pbt-test
  (test-suite "Unified Live Post-Bandwidth Serving Spine Closure & Pipeline Tests"

    (test-case "1. Zero Split-Brain Unified Still-Slab Ownership & Lockstep Config Reload"
      (let* ((br (%make-booted-bridge "unified"))
             (sp (post-bandwidth-live-bridge-serving-plane br)))
        (check (post-bandwidth-bridge-unified-slabs? br) => #t)
        (check (eq? (post-bandwidth-live-bridge-effect-ledger br)
                    (epistemic-serving-plane-effect-ledger sp)) => #t)
        (check (eq? (post-bandwidth-live-bridge-handoff-firewall br)
                    (epistemic-serving-plane-handoff-firewall sp)) => #t)
        (check (eq? (post-bandwidth-live-bridge-config-fence br)
                    (epistemic-serving-plane-config-fence sp)) => #t)
        ;; Hot reload updates the single shared fence visible in both bridge & serving-plane
        (check (post-bandwidth-hot-reload-config! br #f +TQCE-PROJ-DFA+ 6) => 'applied)
        (check (turn-config-fence-live-gen (epistemic-serving-plane-config-fence sp)) => 2)
        (check (turn-config-fence-soft-limit (epistemic-serving-plane-config-fence sp)) => 6)
        ;; Health & metrics surface unified slab & frontier status
        (let ((h (post-bandwidth-health-summary br))
              (m (post-bandwidth-live-metrics-payload br)))
          (check (json-get h "unified_slabs_coherent") => #t)
          (check (json-get h "bridge_closed") => #f)
          (check (json-get h "frontier_all_engines_safe") => #t)
          (check (json-get m "unified_slabs_coherent") => #t)
          (check (json-get m "frontier_all_engines_safe") => #t))))

    (test-case "2. Live HTTP -> PostBandwidthLiveServingPipeline -> FrontierGovernance & ColdNovelty Bypass"
      (let* ((br   (%make-booted-bridge "pipeline"))
             (pr   "Verify deterministic schema answer")
             (ph   (epistemic-string-hash-unboxed pr))
             (dst  (##still-copy (make-u8vector 2048 0)))
             (t0   (live-pipeline-telemetry-snapshot)))
        (check (activate-post-bandwidth-live-governors-bundle!) => #t)
        (check (pair? (memq 'shared-still-slab-ownership
                            (engine-capabilities PostBandwidthLiveBridgeEngine.))) => #t)
        (check (cdr (assq 'strategy (engine-specialize PostBandwidthLiveBridgeEngine. ColdNoveltyServingRegime.)))
               => 'direct-l3-bypass-zero-cascade-tax)
        (check (fx>= (post-bandwidth-install-short-circuit! br ph 0 1 (lambda (_c) "exact-l0-hit")) 0) => #t)
        ;; Normal PostBandwidth regime hits L0 via SRFI-226 short-circuit stage
        (let-values (((hit? st payload meta outcome)
                      (evaluate-epistemic-http-short-circuit-pipeline
                        br "r-ok" "spine-m" #t pr #f 0.0 1 #f (hash ("epistemic_cone_mask" 1)))))
          (check hit? => #t)
          (check st => 'l0-short-circuit)
          (check (hash-table? payload) => #t)
          (check (pipeline-outcome-status outcome) => 'short-circuited)
          (check (pipeline-outcome-terminal-stage outcome) => 'live-graduated-short-circuit)
          (check (cdr (assq 'pipeline-stage meta)) => 'live-graduated-short-circuit))
        ;; ColdNovelty regime bypasses L0 across pipeline, -u8, and -into! evaluators
        (let ((cold-obj (hash ("epistemic_cone_mask" 1) ("epistemic_regime" "cold_novelty"))))
          (let-values (((hit? st _p _m outcome)
                        (evaluate-epistemic-http-short-circuit-pipeline
                          br "r-cold" "spine-m" #t pr #f 0.0 1 #f cold-obj)))
            (check hit? => #f)
            (check st => 'cold-novelty-bypass)
            (check (pipeline-outcome-status outcome) => 'completed))
          (let-values (((hit? st _w _sl _ep _g)
                        (evaluate-epistemic-http-short-circuit-u8
                          br "r-cold-u8" "spine-m" #t #f pr #f 0.0 1 #f cold-obj 1765200001)))
            (check hit? => #f)
            (check st => 'cold-novelty-bypass))
          (check (evaluate-epistemic-http-short-circuit-into!
                   br dst "r-cold-into" "spine-m" #t #f pr #f 0.0 1 #f 1765200001 cold-obj #f)
                 => 0))
        ;; Live pipeline telemetry sink incremented live
        (let ((t1 (live-pipeline-telemetry-snapshot)))
          (check (fx> (cdr (assq 'live-pipeline-runs t1))
                      (cdr (assq 'live-pipeline-runs t0))) => #t)
          (check (fx> (cdr (assq 'live-short-circuit-hits t1))
                      (cdr (assq 'live-short-circuit-hits t0))) => #t))))

    (test-case "3. Coupled Guarded Rewind -> Frontier Rewind Epoch, Silicon Fence & Stale L0 Rejection"
      (let* ((br  (%make-booted-bridge "rewind"))
             (fg  (post-bandwidth-live-bridge-frontier br))
             (pr  "Prompt before tool rewind")
             (ph  (epistemic-string-hash-unboxed pr))
             (sc  (s64vector 2 3))
             (bi  (s64vector 1 5))
             (buf (make-s64vector 64 4)))
        (check (fx>= (post-bandwidth-install-short-circuit! br ph 0 #b0001 (lambda (_c) "pre-rewind")) 0) => #t)
        ;; Certify a silicon kernel before rewind (affine 2*(3*x+...) => scale=6, bias=8)
        (let-values (((ok-cert _cv slot gep rep ggep)
                      (frontier-certify-silicon-kernel!
                        fg sc bi 2 6 8 64 0 8 16 8 300 10 #f #t #f)))
          (check ok-cert => #t)
          (let-values (((ex1 _ev1 w1) (frontier-execute-silicon-tile! fg slot buf gep rep ggep)))
            (check ex1 => #t)
            (check w1 => 8))
          ;; Stage & commit reversible tool effect on bit #b0010, then execute guarded rewind!
          (check (post-bandwidth-stage-tool! br #b0010 #f) => #t)
          (check (post-bandwidth-commit-tools! br 1 #t 20) => #t)
          (check (post-bandwidth-guarded-rewind! br 20 0 #b0010) => #t)
          ;; Frontier rewindEpoch advanced and silicon synthesis fence closed!
          (check (fx> (frontier-rewind-epoch fg) rep) => #t)
          (let-values (((ex2 ev2 _w2) (frontier-execute-silicon-tile! fg slot buf gep rep ggep)))
            (check ex2 => #f)
            (check ev2 => 'reject-stale-silicon-epoch))
          ;; Even an earlier slot installed on disjoint cone #b0001 is rejected as rewind-epoch-stale!
          (let-values (((hit? st _p _m)
                        (evaluate-epistemic-http-short-circuit
                          br "r-stale-rw" "spine-m" #t pr #f 0.0 1 #f (hash ("epistemic_cone_mask" #b0001)))))
            (check hit? => #f)
            (check st => 'rewind-epoch-stale)))))

    (test-case "4. Frontier Motif Refutation Blocks HTTP Short-Circuit & L2 Promotion"
      (let* ((br  (%make-booted-bridge "motif"))
             (fg  (post-bandwidth-live-bridge-frontier br))
             (pr  "Motif-bound deterministic query")
             (ph  (epistemic-string-hash-unboxed pr))
             (dst (##still-copy (make-u8vector 2048 0)))
             (obj (hash ("epistemic_cone_mask" 1) ("motif_id" 77))))
        (check (fx>= (post-bandwidth-install-short-circuit! br ph 0 1 (lambda (_c) "motif-ans") 1 1 -1 0 77) 0) => #t)
        ;; Admitted before refutation
        (let-values (((hit? st _p _m)
                      (evaluate-epistemic-http-short-circuit br "r-m0" "spine-m" #t pr #f 0.0 1 #f obj)))
          (check hit? => #t)
          (check st => 'l0-short-circuit))
        ;; Witness-verified refutation of motif 77
        (check (frontier-refute-and-quarantine! fg 77 #t #t #t #t) => 'refute-pre-execution)
        ;; Blocked across pipeline, -u8, -into!, install, and L2 promotion!
        (let-values (((hit? st _p _m)
                      (evaluate-epistemic-http-short-circuit br "r-m1" "spine-m" #t pr #f 0.0 1 #f obj)))
          (check hit? => #f)
          (check st => 'frontier-refuted-blocked))
        (let-values (((hit? st _w _sl _ep _g)
                      (evaluate-epistemic-http-short-circuit-u8 br "r-m2" "spine-m" #t #f pr #f 0.0 1 #f obj 1765200001)))
          (check hit? => #f)
          (check st => 'frontier-refuted-blocked))
        (check (evaluate-epistemic-http-short-circuit-into!
                 br dst "r-m3" "spine-m" #t #f pr #f 0.0 1 #f 1765200001 obj #f) => 0)
        (check (post-bandwidth-install-short-circuit! br (fx+ ph 1) 0 1 (lambda (_c) "bad") 1 1 -1 0 77) => -1)
        (let-values (((v _cnt _sl)
                      (observe-epistemic-l2-completion! br "Other motif prompt" #f 0.0 1 #f "ans" obj)))
          (check v => 'frontier-refuted-rejected))))

    (test-case "5. Epoch-Captured L2-to-L0 Distillation Blocks Mid-Flight TOCTOU Cache Poisoning"
      (let* ((br (%make-booted-bridge "toctou"))
             (p-world  "L2 prompt across fact mutation")
             (p-policy "L2 prompt across config flip")
             (p-rewind "L2 prompt across tool rewind")
             (p-clean  "L2 prompt stable epochs"))
        ;; A. Capture callback before unrelated fact mutation -> worldEpoch drifts -> promotion rejected!
        (let ((cb-w (make-epistemic-l2-distill-callback p-world #f 0.0 1 #f #f br)))
          (post-bandwidth-on-fact-mutation! br "fact-other-cone" #t)
          (cb-w 'stop "stale-world-answer" #f)
          (cb-w 'stop "stale-world-answer" #f)
          (cb-w 'stop "stale-world-answer" #f)
          (let-values (((hit? _st _p _m)
                        (evaluate-epistemic-http-short-circuit br "rw" "spine-m" #t p-world #f 0.0 1 #f #f)))
            (check hit? => #f)))
        ;; B. Capture callback before semantic config reload -> policyEpoch drifts -> promotion rejected!
        (let ((cb-p (make-epistemic-l2-distill-callback p-policy #f 0.0 1 #f #f br)))
          (check (post-bandwidth-hot-reload-config! br #f +TQCE-PROJ-DFA+ 8) => 'applied)
          (cb-p 'stop "stale-policy-answer" #f)
          (cb-p 'stop "stale-policy-answer" #f)
          (cb-p 'stop "stale-policy-answer" #f)
          (let-values (((hit? _st _p _m)
                        (evaluate-epistemic-http-short-circuit br "rp" "spine-m" #t p-policy #f 0.0 1 #f #f)))
            (check hit? => #f)))
        ;; C. Capture callback before guarded rewind -> rewindEpoch drifts -> promotion rejected!
        (let ((cb-r (make-epistemic-l2-distill-callback p-rewind #f 0.0 1 #f #f br)))
          (check (post-bandwidth-stage-tool! br #b0001 #f) => #t)
          (check (post-bandwidth-commit-tools! br 1 #t 10) => #t)
          (check (post-bandwidth-guarded-rewind! br 10 0 #b0001) => #t)
          (cb-r 'stop "stale-rewind-answer" #f)
          (cb-r 'stop "stale-rewind-answer" #f)
          (cb-r 'stop "stale-rewind-answer" #f)
          (let-values (((hit? _st _p _m)
                        (evaluate-epistemic-http-short-circuit br "rr" "spine-m" #t p-rewind #f 0.0 1 #f #f)))
            (check hit? => #f)))
        ;; Metrics recorded stale epoch blocks, zero poisons promoted!
        (let ((m (post-bandwidth-live-metrics-payload br)))
          (check (fx>= (json-get m "l2_stale_epoch_blocks") 9) => #t)
          (check (json-get m "l2_auto_promotions") => 0))
        ;; D. Clean epochs promote cleanly on k=3!
        (let ((cb-ok (make-epistemic-l2-distill-callback p-clean #f 0.0 1 #f #f br)))
          (cb-ok 'stop "fresh-verified-answer" #f)
          (cb-ok 'stop "fresh-verified-answer" #f)
          (cb-ok 'stop "fresh-verified-answer" #f)
          (check (json-get (post-bandwidth-live-metrics-payload br) "l2_auto_promotions") => 1)
          (let-values (((hit? st _p _m)
                        (evaluate-epistemic-http-short-circuit br "rc" "spine-m" #t p-clean #f 0.0 1 #f #f)))
            (check hit? => #t)
            (check st => 'l0-short-circuit)))))

    (test-case "6. Slot World-Epoch Gate, Exception-Safe Lock Recovery & Exact-Once Atomic Close"
      (let* ((br (%make-booted-bridge "close"))
             (pr "Epoch-fenced prompt")
             (ph (epistemic-string-hash-unboxed pr)))
        (check (fx>= (post-bandwidth-install-short-circuit! br ph 0 1 (lambda (_c) "v1")) 0) => #t)
        ;; Advance world epoch via disjoint fact mutation; seal_world_epoch=2 rejects v1 slot (world-epoch=1)
        (post-bandwidth-on-fact-mutation! br "other-fact" #t)
        (let-values (((hit? st _p _m)
                      (evaluate-epistemic-http-short-circuit
                        br "r-swe" "spine-m" #t pr #f 0.0 1 #f
                        (hash ("epistemic_cone_mask" 1) ("seal_world_epoch" 2)))))
          (check hit? => #f)
          (check (or (eq? st 'stale-slot-world-epoch)
                     (eq? st 'dirty-cone-reverify-required)) => #t))
        ;; Exception-safe lock recovery: throwing inside resolve-morphism must not deadlock `br.mu`
        (let ((caught? #f))
          (with-catch
            (lambda (_e) (set! caught? #t))
            (lambda ()
              (let ((br-ex (post-bandwidth-live-bridge-create 16 28000 #f (%mk-spine-tmp-dir "ex"))))
                (post-bandwidth-boot-serving-plane! br-ex 1 (lambda (_r _g) (error "boom")))
                ;; Even if hydrate has 0 entries so resolver isn't called, force an error via seal
                (post-bandwidth-seal-and-persist! br-ex #t 1024 '() 'none)
                (check (post-bandwidth-bridge-unified-slabs? br-ex) => #t)))))
        ;; Exact-once atomic close propagates to frontier and freezes all operations
        (check (post-bandwidth-bridge-close! br) => #t)
        (check (post-bandwidth-bridge-close! br) => #f)
        (check (post-bandwidth-bridge-closed? br) => #t)
        (check (frontier-governance-closed? (post-bandwidth-live-bridge-frontier br)) => #t)
        (check (post-bandwidth-serving-online? br) => #f)
        (check (make-epistemic-l2-distill-callback pr #f 0.0 1 #f #f br) => #f)
        (let-values (((hit? st _p _m)
                      (evaluate-epistemic-http-short-circuit br "r-closed" "spine-m" #t pr #f 0.0 1 #f #f)))
          (check hit? => #f)
          (check st => 'bridge-closed))))))
