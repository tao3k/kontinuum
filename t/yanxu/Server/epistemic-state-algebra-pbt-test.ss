;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based, O(1) Complexity, Benchmark, Actor-Fanout Stress, Cryptographic
;;; Tenant Isolation, and Eleven-Engine Backbone Closure Suite for
;;; Epistemic State Algebra (`std/algorithms/epistemic-state-algebra.ss`).

(import :std/test
        :std/sync/threads
        :std/sync/atomic
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/core
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline)

(export epistemic-state-algebra-spec-test
        epistemic-state-algebra-pbt-test)

(def (%u8-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (and (fx= (u8vector-ref a i) (u8vector-ref b i))
                  (lp (fx+ i 1))))))))

(define-algorithm-spec EpistemicStateAlgebraSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicStateAlgebraEngine.)
  (feature: 'epistemic-state-algebra)

  (properties
    ;; Property 1: Right-affine GDN operator monoid exact algebraic laws + epoch fence
    (property "right-affine-monoid-and-epoch-fence" (spec)
      (trials: 60)
      (seed: 20260701)
      ((seed-s  (gen-fixnum-range -50 50))
       (scale-a (gen-fixnum-range -7 7))
       (shift-a (gen-fixnum-range -30 30))
       (scale-b (gen-fixnum-range -7 7))
       (shift-b (gen-fixnum-range -30 30))
       (scale-c (gen-fixnum-range -5 5))
       (shift-c (gen-fixnum-range -20 20)))
      (let* ((st (esa-store-create 64 16 500 4096)))
        (let-values (((cm-ab cd-ab) (esa-compose-right-affine scale-a shift-a scale-b shift-b))
                     ((cm-bc cd-bc) (esa-compose-right-affine scale-b shift-b scale-c shift-c)))
          (let-values (((lhs-m lhs-d) (esa-compose-right-affine cm-ab cd-ab scale-c shift-c))
                       ((rhs-m rhs-d) (esa-compose-right-affine scale-a shift-a cm-bc cd-bc))
                       ((idl-m idl-d) (esa-compose-right-affine 1 0 scale-a shift-a))
                       ((idr-m idr-d) (esa-compose-right-affine scale-a shift-a 1 0)))
            (let* ((hom-lhs (esa-apply-right-affine
                              (esa-apply-right-affine seed-s scale-a shift-a) scale-b shift-b))
                   (hom-rhs (esa-apply-right-affine seed-s cm-ab cd-ab)))
              (esa-register-affine-op! st 0 scale-a shift-a)
              (esa-register-affine-op! st 1 scale-b shift-b)
              (let-values (((ok1 _v1 rm rd) (esa-compose-affine-slots! st 0 1 2)))
                ;; Trigger automatic demand repair -> advances repairEpoch from 1 to 2
                (esa-step-drift-and-repair! st 320)
                (esa-step-drift-and-repair! st 240)
                ;; Stale slots from epoch 1 MUST now be rejected fail-closed!
                (let-values (((ok-stale ver-stale _sm _sd) (esa-compose-affine-slots! st 0 1 3)))
                  (and (= hom-lhs hom-rhs)
                       (= lhs-m rhs-m)
                       (= lhs-d rhs-d)
                       (= idl-m scale-a) (= idl-d shift-a)
                       (= idr-m scale-a) (= idr-d shift-a)
                       ok1 (= rm cm-ab) (= rd cd-ab)
                       (not ok-stale)
                       (eq? ver-stale 'reject-stale-affine-epoch)
                       (fx= (esa-repair-epoch st) 2)
                       (fx= (esa-drift-acc-bp st) 0)
                       (esa-safe? st)))))))))

    ;; Property 2: Two-bit conditional superposition monotonicity + bounded epsilon-drift repair
    (property "two-bit-superposition-monotonicity-and-drift-bound" (spec)
      (trials: 60)
      (seed: 20260702)
      ((lane   (gen-fixnum-range 0 1023))
       (d1     (gen-fixnum-range 1 400))
       (d2     (gen-fixnum-range 1 400))
       (d3     (gen-fixnum-range 1 400))
       (pflag  (gen-fixnum-range 0 1)))
      (let ((st (esa-store-create 1024 16 500 4096))
            (prove? (fx= pflag 1)))
        (let-values (((ok-c _vc st-c _rc _ec)
                      (esa-superpose-lane! st lane +ESA-STATE-CONDITIONAL+ #t #f d1)))
          (let* ((term-st (if prove? +ESA-STATE-PROVED+ +ESA-STATE-REFUTED+))
                 (opp-st  (if prove? +ESA-STATE-REFUTED+ +ESA-STATE-PROVED+)))
            (let-values (((ok-t _vt st-t _rt _et)
                          (esa-superpose-lane! st lane term-st prove? (not prove?) d2)))
              ;; Contradictory terminal flip MUST fail closed!
              (let-values (((ok-bad ver-bad st-bad _rb _eb)
                            (esa-superpose-lane! st lane opp-st #t #f d3)))
                (let-values (((ok-dr _vdr _rep-dr cur-dr _ep-dr)
                              (esa-step-drift-and-repair! st d3)))
                  ;; Explicit surgical rewind clears lane and enables fresh transition
                  (let-values (((ok-rw ep-rw) (esa-rewind-epoch! st)))
                    (let-values (((ok-fresh _vf st-f _rf _ef)
                                  (esa-superpose-lane! st lane opp-st #t #f 0)))
                      (and ok-c (fx= st-c +ESA-STATE-CONDITIONAL+)
                           ok-t (fx= st-t term-st)
                           (not ok-bad)
                           (eq? ver-bad 'reject-monotonic-violation)
                           (fx= st-bad term-st)
                           ok-dr (fx>= cur-dr 0) (fx<= cur-dr 500)
                           ok-rw (fx>= ep-rw 2)
                           ok-fresh (fx= st-f opp-st)
                           (fx= (esa-lane-state-fast st lane) opp-st)
                           (esa-safe? st)))))))))))

    ;; Property 3: Strict sub-eight-percent AST Def-Use bridge & HMAC-SHA256 tenant isolation
    (property "sub-eight-percent-bridge-and-hmac-domain-isolation" (spec)
      (trials: 60)
      (seed: 20260703)
      ((total-tok  (gen-fixnum-range 200 8000))
       (pct-num    (gen-fixnum-range 0 15))
       (dom-a      (gen-fixnum-range 1 5000))
       (dom-delta  (gen-fixnum-range 1 500)))
      (let* ((st         (esa-store-create 64 16 500 4096))
             (bridge-tok (quotient (* total-tok pct-num) 100))
             (expect-ok? (< (* bridge-tok 100) (* total-tok 8)))
             (dom-b      (fx+ dom-a dom-delta))
             (h-a1       (delc-compute-h-spine-u8 dom-a "node-contract" "payload-exact"))
             (h-a2       (delc-compute-h-spine-u8 dom-a "node-contract" "payload-exact"))
             (h-b        (delc-compute-h-spine-u8 dom-b "node-contract" "payload-exact")))
        (let-values (((ok? ver avoided-t avoided-b)
                      (esa-certify-def-use-bridge! st total-tok bridge-tok)))
          (and (eq? ok? expect-ok?)
               (if expect-ok?
                 (and (eq? ver 'admit-def-use-bridge)
                      (fx= avoided-t (fx- total-tok bridge-tok))
                      (fx> avoided-t 0)
                      (fx= avoided-b (fx* avoided-t 4096)))
                 (and (eq? ver 'reject-bridge-budget-exceeded)
                      (fx= avoided-t 0)
                      (fx= avoided-b 0)))
               (fx= (u8vector-length h-a1) 32)
               (fx= (u8vector-length h-b) 32)
               (%u8-equal? h-a1 h-a2)
               (not (%u8-equal? h-a1 h-b)))))))

  (complexity
    (complexity-law "wait-free-seqlock-superposition-and-affine-read-O1" (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let ((st (esa-store-create (fxmax 32 n) 64 500 4096)))
          (let lp ((i 0))
            (when (fx< i n)
              (esa-superpose-lane! st i +ESA-STATE-CONDITIONAL+ #t #f 0)
              (lp (fx+ i 1))))
          (esa-register-affine-op! st 0 3 7)
          (cons st (fx- n 1))))
      (op: (fx _n)
        (let ((st   (car fx))
              (lane (cdr fx)))
          (let lp ((k 0) (acc 0))
            (if (fx>= k 256)
              acc
              (let ((s (esa-lane-state-fast st (fxand (fx+ lane k) 31))))
                (let-values (((ok? m _d _ep) (esa-read-affine-slot-fast st 0)))
                  (lp (fx+ k 1) (fx+ acc s (if ok? (fxand m 7) 0)))))))))
      (samples: 5)
      (max-slope: 0.40)))

  (benchmarks
    (benchmark "esa-seqlock-and-bridge-hot-path" (spec)
      (iters: 8000)
      (warmup: 400)
      (samples: 5)
      (setup: ()
        (let ((st (esa-store-create 1024 64 500 4096)))
          (esa-superpose-lane! st 17 +ESA-STATE-PROVED+ #t #f 0)
          (esa-register-affine-op! st 0 2 5)
          st))
      (op: (st)
        (let ((ls (esa-lane-state-fast st 17))
              (ok (esa-def-use-bridge-admissible? 4096 200)))
          (if (and (fx= ls +ESA-STATE-PROVED+) ok) 1 0))))))

(define-algorithm-test-suite epistemic-state-algebra-spec-test
  "Std.Algorithms Epistemic State Algebra PBT, O(1) Complexity & Zero-GC Bench"
  EpistemicStateAlgebraSpec.)

(def epistemic-state-algebra-pbt-test
  (test-suite "Epistemic State Algebra, Superposition, HMAC Isolation & Eleven-Engine Backbone"
    (test-case "Sealed Contract, CLOS-MOP Regimes, SRFI-226 Stage & Telemetry Collector"
      (check (element? AlgorithmContract EpistemicStateAlgebraEngine.) => #t)
      (check (element? EpistemicStateAlgebraContract EpistemicStateAlgebraEngine.) => #t)
      (let ((derived (derive-esa-engine (.o implementation-name: 'derived-algebra-engine))))
        (check (element? EpistemicStateAlgebraContract derived) => #t))
      (let* ((st   (esa-store-create 128 16 500 4096))
             (sink (make-still-telemetry-sink 4 '(esa-admit esa-reject)))
             (stg  (make-esa-stage st sink 0 1))
             (col  (make-esa-telemetry-collector st))
             (res  {stage-run stg '((total-tokens . 2000) (bridge-tokens . 100))})
             (sp1  (engine-specialize EpistemicStateAlgebraEngine. ServingRegimeBase.))
             (sp2  (engine-specialize EpistemicStateAlgebraEngine. ColdNoveltyServingRegime.))
             (sp3  (engine-specialize EpistemicStateAlgebraEngine. RecurrentBarrierServingRegime.)))
        (check (cdr (assq 'ok? res)) => #t)
        (check (cdr (assq 'avoided-tokens res)) => 1900)
        (check (pair? (telemetry-collect col)) => #t)
        (check (pair? sp1) => #t)
        (check (pair? sp2) => #t)
        (check (pair? sp3) => #t)
        ;; Non-commutativity witness: (2, 1) |> (3, 5) = (6, 8) != (6, 11) = (3, 5) |> (2, 1)
        (let-values (((m-ab d-ab) (esa-compose-right-affine 2 1 3 5))
                     ((m-ba d-ba) (esa-compose-right-affine 3 5 2 1)))
          (check (and (= m-ab 6) (= d-ab 8) (= m-ba 6) (= d-ba 11) (not (= d-ab d-ba))) => #t))))

    (test-case "Actor-Fanout Concurrent Seqlock Stress & Exact-Once Atomic Shutdown"
      (let* ((st      (esa-store-create 256 32 500 4096))
             (done-b  (make-atomic-fxbox 0))
             (bad-b   (make-atomic-fxbox 0))
             (reads-b (make-atomic-fxbox 0)))
        (esa-register-affine-op! st 0 2 3)
        (esa-register-affine-op! st 1 5 7)
        (let ((w1 (spawn
                    (lambda ()
                      (let lp ((i 0))
                        (when (fx< i 300)
                          (let ((ln (fxand i 63)))
                            (esa-superpose-lane! st ln +ESA-STATE-CONDITIONAL+ #t #f 15)
                            (when (fx= (fxand i 31) 31)
                              (esa-rewind-epoch! st)))
                          (lp (fx+ i 1)))))))
              (w2 (spawn
                    (lambda ()
                      (let lp ((i 0))
                        (when (fx< i 300)
                          (esa-register-affine-op! st 0 2 (fxand i 15))
                          (esa-register-affine-op! st 1 3 (fxand (fx+ i 1) 15))
                          (esa-compose-affine-slots! st 0 1 2)
                          (esa-certify-def-use-bridge! st 2000 100)
                          (lp (fx+ i 1)))))))
              (r1 (spawn
                    (lambda ()
                      (let lp ()
                        (when (fx= (atomic-fxbox-ref done-b (memory-order acquire)) 0)
                          (let ((s  (esa-lane-state-fast st 7))
                                (dr (esa-drift-acc-bp st)))
                            (when (or (fx< s -1) (fx> s 3) (fx< dr 0) (fx> dr 500))
                              (atomic-fxbox-fetch-add! bad-b 1))
                            (atomic-fxbox-fetch-add! reads-b 1))
                          (lp))))))
              (r2 (spawn
                    (lambda ()
                      (let lp ()
                        (when (fx= (atomic-fxbox-ref done-b (memory-order acquire)) 0)
                          (let-values (((ok? _m _d ep) (esa-read-affine-slot-fast st 2)))
                            (when (and ok? (fx< ep 1))
                              (atomic-fxbox-fetch-add! bad-b 1))
                            (atomic-fxbox-fetch-add! reads-b 1))
                          (lp)))))))
          (thread-join! w1)
          (thread-join! w2)
          (atomic-fxbox-set! done-b 1 (memory-order release))
          (thread-join! r1)
          (thread-join! r2)
          (check (atomic-fxbox-ref bad-b) => 0)
          (check (fx> (atomic-fxbox-ref reads-b) 0) => #t)
          (check (esa-close! st) => #t)
          (check (esa-close! st) => #f)
          (check (esa-closed? st) => #t)
          (check (esa-safe? st) => #f)
          (let-values (((ok? ver _at _ab) (esa-certify-def-use-bridge! st 2000 50)))
            (check ok? => #f)
            (check ver => 'reject-closed)))))

    (test-case "Eleven-Engine Epistemic Execution Backbone Live Coupling & Drift-Repair Fence"
      (let* ((rt   (cons 'synthetic-runtime 'eleven-engine))
             (bb   (epistemic-backbone-for-runtime rt))
             (es   (epistemic-execution-backbone-esa bb))
             (th0  (epistemic-backbone-telemetry-hash bb)))
        (check (hash-ref th0 "backed_engines") => 12)
        (check (hash-ref th0 "hmac_domain_isolated") => #t)
        (check (epistemic-backbone-all-engines-safe? bb) => #t)
        ;; Register right-affine operators and compose with sub-8% Def-Use bridge under current epochs
        (esa-register-affine-op! es 0 2 1)
        (esa-register-affine-op! es 1 3 5)
        (let-values (((gep rep ggep dep) (epistemic-backbone-epochs bb)))
          (let ((rep-ep (epistemic-backbone-repair-epoch bb)))
            (let-values (((ok? ver mc dc avoided-t)
                          (epistemic-backbone-compose-affine-and-bridge!
                            bb 0 1 2 4000 200 gep rep ggep dep rep-ep)))
              (check ok? => #t)
              (check ver => 'affine-composed-and-bridge-certified)
              (check mc => 6)
              (check dc => 8)
              (check avoided-t => 3800))))
        ;; Superpose & trigger PosBool JTMS epsilon-drift demand repair -> bumps frontier rewindEpoch!
        (let-values (((_g rep-before _gg _d) (epistemic-backbone-epochs bb)))
          (epistemic-backbone-superpose-and-collapse! bb 5 +ESA-STATE-CONDITIONAL+ #t #f 320)
          (let-values (((ok? ver st-c repaired? new-rep-ep)
                        (epistemic-backbone-superpose-and-collapse! bb 5 +ESA-STATE-PROVED+ #t #f 260)))
            (check ok? => #t)
            (check ver => 'admit-superposition-with-repair)
            (check st-c => +ESA-STATE-PROVED+)
            (check repaired? => #t)
            (check (fx>= new-rep-ep 2) => #t))
          (let-values (((gep rep-after ggep dep) (epistemic-backbone-epochs bb)))
            (check (fx> rep-after rep-before) => #t)
            ;; Old epoch composition MUST fail closed after drift repair!
            (let-values (((ok-stale ver-stale _mc _dc _at)
                          (epistemic-backbone-compose-affine-and-bridge!
                            bb 0 1 3 4000 200 gep rep-before ggep dep 1)))
              (check ok-stale => #f)
              (check ver-stale => 'reject-stale-algebra-epoch))))
        ;; Telemetry confirms live 11-engine closure and positive saved DRAM bytes
        (let ((th1 (epistemic-backbone-telemetry-hash bb)))
          (check (fx> (hash-ref th1 "esa_affine_compositions") 0) => #t)
          (check (fx> (hash-ref th1 "esa_bridge_hits") 0) => #t)
          (check (fx> (hash-ref th1 "esa_avoided_tokens") 0) => #t)
          (check (fx> (hash-ref th1 "esa_repairs_triggered") 0) => #t)
          (check (fx> (hash-ref th1 "dram_bytes_saved") 0) => #t))
        ;; Clean runtime reset closes all eleven engines including esa-store
        (epistemic-backbone-reset! rt)
        (check (epistemic-backbone-closed? bb) => #t)
        (check (esa-closed? es) => #t)
        (check (epistemic-backbone-all-engines-safe? bb) => #f)))))
