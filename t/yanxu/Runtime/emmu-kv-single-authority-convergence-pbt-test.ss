;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-based, O(1) complexity, micro-benchmark, and Actor-Fanout verification
;;; for Single-Authority EMMU-KV Convergence across `runtime/emmu-kv/` engines
;;; (`emmu-slab-arena`, `tier-dram-bank`, `delc-zero-trust-ensemble`,
;;; `delc-right-affine-algebra`) and thin `runtime/emmu-kv/features/kv-tiering-projection/` adapters.

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-planner/types
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-planner/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-planner/interface
        (except-in :tao3k/kontinuum/runtime/emmu-kv/features/kv-planner/interface Feature)
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session)

(export emmu-kv-convergence-core-spec-test
        emmu-kv-single-authority-convergence-pbt-test)

(define-algorithm-spec EmmuKvConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: EmmuKvTierDramBankEngine.)
  (feature: 'emmu-kv-tier-dram-bank)
  (properties
    (property "sink-tail-exact-conservation-and-ratio-floor"
      (spec)
      (trials: 180)
      (seed: 9601)
      ((tot (gen-fixnum-range 1 512))
       (sk  (gen-fixnum-range 0 8))
       (tl  (gen-fixnum-range 0 32))
       (br  (gen-fixnum-range 0 8)))
      (let* ((plan (delc-plan-sink-tail-paging tot sk tl br 4096))
             (ptot (.@ plan total-pages))
             (ret  (.@ plan retained-pages))
             (eff  (.@ plan effective-transfer-pages))
             (elid (.@ plan effective-elided-pages))
             (met? (.@ plan h20a-target-met?)))
        (and (fx= ptot tot)
             (fx= (fx+ eff elid) ptot)
             (fx>= ret 1)
             (fx<= ret ptot)
             (if met?
               (and (>= (* ptot 100) (* ret 395))
                    (fx= eff ret)
                    (fx< eff ptot))
               (and (fx= eff ptot)
                    (fx= elid 0))))))
    (property "defuse-cone-refresh-exact-eight-percent-ceiling"
      (spec)
      (trials: 180)
      (seed: 9602)
      ((tot (gen-fixnum-range 1 200))
       (raw (gen-fixnum-range 0 200)))
      (let* ((inv (fxmin raw tot))
             (plan (delc-plan-defuse-cone-refresh tot inv)))
        (using (p plan :- delc-defuse-cone-plan)
          (cond
            ((fx= inv 0)
             (and (eq? p.action 'zero-refresh) (fx= p.preserved-nodes tot)))
            ((< (* inv 100) (* tot 8))
             (and (eq? p.action 'selective-refresh)
                  (fx= (fx+ p.preserved-nodes p.invalidated-nodes) tot)))
            (else
             (and (eq? p.action 'full-rebase) (fx= p.preserved-nodes 0)))))))
    (property "dram-slice-exclusion-and-cursor-bounds"
      (spec)
      (trials: 180)
      (seed: 9603)
      ((off-st (gen-fixnum-range 0 4))
       (pf-st  (gen-fixnum-range 0 4))
       (total  (gen-fixnum-range 1 512))
       (raw-c  (gen-fixnum-range 0 512))
       (cnt    (gen-fixnum-range 0 256)))
      (let* ((cur (fxmin raw-c total))
             (nxt (emmu-dram-slice-cursor-advance cur cnt total))
             (can-off? (emmu-dram-slice-can-begin-offload? #f off-st pf-st))
             (can-pf?  (emmu-dram-slice-can-begin-restore? #f off-st pf-st)))
        (and (fx>= nxt cur)
             (fx<= nxt total)
             (or (not can-off?) (emmu-dram-slice-ownership-exclusive? 1 pf-st))
             (or (not can-pf?) (emmu-dram-slice-ownership-exclusive? off-st 1))
             (not (emmu-dram-slice-can-begin-offload? #t off-st pf-st))
             (not (emmu-dram-slice-can-begin-restore? #t off-st pf-st))))))
  (complexity
    (complexity-law "emmu-kv-sink-tail-and-defuse-gates-are-O1"
      (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n) n)
      (op: (st _n)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 160)
            acc
            (let* ((p  (delc-plan-sink-tail-fast (fx+ st i) 4 24 4 4096))
                   (du (delc-plan-defuse-cone-refresh 100 (fxmodulo i 12)))
                   (nx (emmu-dram-slice-cursor-advance (fxmodulo i 32) 16 64)))
              (lp (fx+ i 1)
                  (fx+ acc (fx+ (delc-sink-tail-plan-effective-transfer-pages p)
                                (fx+ (delc-defuse-cone-plan-preserved-nodes du) nx))))))))
      (samples: 5)
      (max-slope: 0.40)))
  (benchmarks
    (benchmark "emmu-kv-single-authority-hot-path"
      (spec)
      (iters: 4000)
      (warmup: 300)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: () 256)
      (op: (tot)
        (let* ((p  (delc-plan-sink-tail-fast tot 4 24 4 4096))
               (du (delc-plan-defuse-cone-refresh 100 5))
               (nx (emmu-dram-slice-cursor-advance 32 64 128)))
          (fx+ (delc-sink-tail-plan-effective-transfer-pages p)
               (fx+ (delc-defuse-cone-plan-preserved-nodes du) nx)))))))

(define-algorithm-test-suite emmu-kv-convergence-core-spec-test
  "EMMU-KV Single-Authority Convergence Core Spec (PBT + O(1) + Bench)"
  EmmuKvConvergenceSpec.)

(def emmu-kv-single-authority-convergence-pbt-test
  (test-suite "Single-Authority EMMU-KV Convergence & Server Adapter Hardening"

    (test-case "Exact integer Sink-Tail ratio boundary and fabric governor forwarding"
      (delc-reset-sink-tail-transfer-stats!)
      (let ((efg (efg-store-create 16)))
        (delc-bind-fabric-governor! efg)
        ;; 32 retained pages: 126 * 100 = 12600 < 32 * 395 = 12640 -> fail closed lossless
        (let ((p-short (delc-record-sink-tail-transfer! 126 4096 4 24 4)))
          (check (delc-sink-tail-plan-target-met? p-short) => #f)
          (check (delc-sink-tail-plan-effective-transfer-pages p-short) => 126)
          (check (delc-sink-tail-plan-effective-elided-pages p-short) => 0)
          (check (delc-sink-tail-plan-avoided-bytes p-short) => 0))
        ;; 127 * 100 = 12700 >= 32 * 395 = 12640 -> certified Sink-Tail elision
        (let ((p-cert (delc-record-sink-tail-transfer! 127 4096 4 24 4)))
          (check (delc-sink-tail-plan-target-met? p-cert) => #t)
          (check (delc-sink-tail-plan-effective-transfer-pages p-cert) => 32)
          (check (delc-sink-tail-plan-effective-elided-pages p-cert) => 95)
          (check (delc-sink-tail-plan-avoided-bytes p-cert) => (* 95 4096)))
        (let ((st (delc-sink-tail-transfer-stats))
              (et (efg-telemetry-hash efg)))
          (check (hash-ref st "plans") => 2)
          (check (hash-ref st "certified") => 1)
          (check (hash-ref st "total_pages") => 253)
          (check (hash-ref st "effective_transfer_pages") => 158)
          (check (hash-ref st "elided_pages") => 95)
          (check (hash-ref st "conserved") => #t)
          (check (hash-ref et "efg_sink_tail_certified") => 1)
          (check (hash-ref et "efg_avoided_wire_bytes") => (* 95 4096)))
        (delc-bind-fabric-governor! #f)
        (efg-close! efg)))

    (test-case "Live tier-dram-bank offload and restore drive single-source Sink-Tail governance"
      (delc-reset-sink-tail-transfer-stats!)
      (let* ((arena (emmu-arena-create 160 64))
             (seq   (emmu-seq-create arena 140)))
        (let lp ((i 0))
          (when (fx< i 130)
            (emmu-seq-append-new-block! seq)
            (lp (fx+ i 1))))
        (let ((off (emmu-seq-offload-to-dram seq)))
          (check (dram-offload-seq? off) => #t)
          (let ((restored (emmu-seq-restore-from-dram arena off 140)))
            (check (emmu-seq? restored) => #t)
            (let ((st (delc-sink-tail-transfer-stats)))
              ;; Both offload-begin and reserve-for-restore invoked delc-record-sink-tail-transfer!
              (check (hash-ref st "plans") => 2)
              (check (hash-ref st "certified") => 2)
              (check (hash-ref st "elided_pages") => (* 2 (- 130 32)))
              (check (hash-ref st "conserved") => #t))
            (emmu-seq-release-all! restored))
          (emmu-offload-seq-destroy! off))
        (emmu-arena-destroy! arena)))

    (test-case "Def-Use cone refresh exact < 8% bound through DelcRightAffineEngine and graph-kv-serve"
      (delc-reset-defuse-cone-refresh-stats!)
      (delc-kv-transfer-reopen!)
      (let ((p0 (plan-defuse-cone-refresh DelcRightAffineEngine. 100 0))
            (p7 (plan-defuse-cone-refresh DelcRightAffineEngine. 100 7))
            (p8 (plan-defuse-cone-refresh DelcRightAffineEngine. 100 8)))
        (check (delc-defuse-cone-plan-action p0) => 'zero-refresh)
        (check (delc-defuse-cone-plan-action p7) => 'selective-refresh)
        (check (delc-defuse-cone-plan-preserved-nodes p7) => 93)
        (check (delc-defuse-cone-plan-action p8) => 'full-rebase)
        (check (delc-defuse-cone-plan-preserved-nodes p8) => 0))
      (let* ((st (create-graph-kv-store))
             (sc (default-kv-scope "1:0:1:16"))
             (req (hash ("session_id" "emmu-converged-s1")
                        ("root_id" "n1")
                        ("nodes"
                         (list (hash ("id" "n0") ("stratum" 0) ("payload" "anchor"))
                               (hash ("id" "n1") ("stratum" 2) ("parents" '("n0")) ("payload" "fact")))))))
        (let-values (((_p r1) (graph-kv-compile-request! st req 1 "1:0:1:16" #t '() sc)))
          (let ((du (hash-ref r1 "emmu_kv_defuse_refresh")))
            (check (hash-ref du "action") => "zero-refresh")
            (check (hash-ref du "total_nodes") => 2)))
        ;; Closing authoritative EMMU-KV transfer plane fails closed on graph-kv-compile-request!
        (check (delc-kv-transfer-close!) => #t)
        (check (with-catch (lambda (_) 'closed-rejected)
                 (lambda () (graph-kv-compile-request! st req 1 "1:0:1:16" #t '() sc) 'unexpected))
               => 'closed-rejected)
        (delc-kv-transfer-reopen!)))

    (test-case "Actor-Fanout 4-thread atomic latency, slice exclusion, and exact-once EMMU-KV close"
      (reset-kv-tiering-stats!)
      (delc-reset-sink-tail-transfer-stats!)
      ;; Slice mutual exclusion blocks overlapping offload/restore inside runtime/emmu-kv
      (check (emmu-dram-slice-can-begin-offload? #f 0 0) => #t)
      (check (emmu-dram-slice-can-begin-offload? #f 0 1) => #f)
      (check (emmu-dram-slice-can-begin-offload? #f 0 4) => #f)
      (check (emmu-dram-slice-can-begin-restore? #f 1 0) => #f)
      (check (emmu-dram-slice-can-begin-restore? #f 4 0) => #f)
      (check (delc-slice-overlap-blocks) => 4)
      ;; 4-thread wait-free latency + Sink-Tail stress inside runtime/emmu-kv
      (let ((ths (map (lambda (_tid)
                        (spawn
                          (lambda ()
                            (let lp ((i 0))
                              (when (fx< i 250)
                                (delc-record-restore-ms! 1.5)
                                (delc-record-offload-ms! 2.0)
                                (delc-record-sink-tail-transfer! 256 4096 4 24 4)
                                (lp (fx+ i 1)))))))
                      '(0 1 2 3))))
        (for-each thread-join! ths)
        (check (delc-restore-ms-total) => 1500.0)
        (check (delc-offload-ms-total) => 2000.0)
        (check (delc-sink-tail-transfer-conserved?) => #t)
        (let ((st (delc-sink-tail-transfer-stats)))
          (check (hash-ref st "plans") => 1000)
          (check (hash-ref st "certified") => 1000)
          (check (hash-ref st "elided_pages") => (* 1000 224))))
      ;; 4-thread exact-once close race on EMMU-KV transfer plane + bound fabric governor
      (let* ((efg  (efg-store-create 16))
             (wins (make-atomic-fxbox 0)))
        (delc-bind-fabric-governor! efg)
        (let ((ths (map (lambda (_)
                          (spawn
                            (lambda ()
                              (when (delc-kv-transfer-close!)
                                (atomic-fxbox-fetch-add! wins 1 (memory-order relaxed))))))
                        '(0 1 2 3))))
          (for-each thread-join! ths)
          (check (atomic-fxbox-ref wins (memory-order acquire)) => 1)
          (check (delc-kv-transfer-closed?) => #t)
          (check (efg-closed? efg) => #t)
          (check (emmu-dram-slice-can-begin-offload? #f 0 0) => #f)
          (check (emmu-dram-slice-can-begin-restore? #f 0 0) => #f))
        (delc-bind-fabric-governor! #f)
        (delc-kv-transfer-reopen!)
        (check (delc-kv-transfer-closed?) => #f)))

    (test-case "Yuanxu Feature (emmu-kv +kv-planner) satisfies FeatureContract and exposes single-authority surface"
      (let* ((refine-fn (.@ Feature refine))
             (contract  (.@ Feature contract))
             (scope     (refine-fn (.o (base-ok := #t))))
             (kp        (.@ scope kv-planner)))
        (check (element? contract scope) => #t)
        (check (element? EmmuKvPlannerFeatureContract scope) => #t)
        (check (.@ kp feature) => 'emmu-kv-single-authority-planner)
        (check (.@ kp dram-bank-engine) => EmmuKvTierDramBankEngine.)
        (check (.@ kp sink-tail-engine) => DelcZeroTrustEnsembleEngine.)
        (check (.@ kp defuse-engine) => DelcRightAffineEngine.)
        (let ((plan ((.@ kp plan-sink-tail-paging) 256 4 24 4 4096))
              (du   ((.@ kp plan-defuse-cone-refresh) 100 5))
              (nxt  ((.@ kp slice-cursor-advance) 32 64 128)))
          (check (.@ plan h20a-target-met?) => #t)
          (check (.@ plan effective-transfer-pages) => 32)
          (check (delc-defuse-cone-plan-action du) => 'selective-refresh)
          (check nxt => 96))))))
