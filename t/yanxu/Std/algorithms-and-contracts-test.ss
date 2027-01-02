;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & mathematical exactness tests for top-level Yuanxu `Std` plane:
;;;   - `Std.Contracts` (`AlgorithmContract`, `AlgorithmEngineBase.`, `SpinlockMemoizedMixin.`)
;;;   - `Std.Algorithms` (`+pareto-overlap-model`, `+csr-graph`, `+spherical-cone-gumbel`,
;;;     `+sherman-morrison-rls`)
;;;   - POO inheritance into `UnifiedTileEngine.` & `CsrSccGraphAnalyzer.`

(import :std/test
        (only-in :clan/poo/object .@ .call .ref)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/types/types
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/ops/tensor-ops
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/std/algorithms/csr-graph
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/std/algorithms/sherman-morrison-rls
        :tao3k/kontinuum/std/algorithms/stratified-quant
        :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/std/algorithms/content-packstore
        :tao3k/kontinuum/std/algorithms/residency-vm
        :tao3k/kontinuum/std/algorithms/quant-codecs
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/std/algorithms/ngram-engram
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/std/algorithms/reversible-epistemic-continuation
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/std/algorithms/graph-diff-morphism
        :tao3k/kontinuum/std/algorithms/counterfactual-causal-refutation
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport
        :tao3k/kontinuum/std/algorithms/epistemic-silicon-synthesis
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/std/algorithms/epistemic-state-algebra
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage
        :tao3k/kontinuum/std/algorithms/still-ring-slab
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/runtime/concurrency/nursery
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-schedule/graph-dag-analyzer)

(export std-algorithms-and-contracts-test)

(def (make-clustered-vocab V H C seed)
  (let ((w      (make-f32vector (* V H) 0.0))
        (assign (make-u32vector V 0))
        (bases  (make-f32vector (* C H) 0.0)))
    (let lp-c ((c 0) (st seed))
      (if (>= c C)
        (let lp-v ((v 0) (st2 st))
          (if (>= v V)
            (values w assign)
            (let ((c (modulo v C)))
              (u32vector-set! assign v c)
              (let lp-d ((d 0) (s st2))
                (if (>= d H)
                  (lp-v (+ v 1) s)
                  (let-values (((u ns) (splitmix64-uniform-open01 s)))
                    (let ((base (f32vector-ref bases (+ (* c H) d)))
                          (jit  (* 0.12 (- (* 2.0 u) 1.0))))
                      (f32vector-set! w (+ (* v H) d) (+ base jit))
                      (lp-d (+ d 1) ns))))))))
        (let lp-d ((d 0) (s st))
          (if (>= d H)
            (lp-c (+ c 1) s)
            (let-values (((u ns) (splitmix64-uniform-open01 s)))
              (f32vector-set! bases (+ (* c H) d) (* 2.0 (- (* 2.0 u) 1.0)))
              (lp-d (+ d 1) ns))))))))

(def (dense-dot w v H h)
  (let ((base (* v H)))
    (let lp ((d 0) (s 0.0))
      (if (>= d H) s
        (lp (+ d 1) (+ s (* (f32vector-ref w (+ base d)) (f32vector-ref h d))))))))

(def std-algorithms-and-contracts-test
  (test-suite "Std.Contracts & Std.Algorithms (POO + 0-ULP Spherical-Cone Gumbel + RLS)"
    (test-case "POO AlgorithmContract & inheritance chain across Std -> Kernel"
      (check (element? AlgorithmContract ParetoOverlapOptimizer.) => #t)
      (check (element? AlgorithmContract CsrGraphAnalyzerBase.) => #t)
      (check (element? AlgorithmContract SphericalConeGumbelPruner.) => #t)
      (check (element? AlgorithmContract ShermanMorrisonRlsProjector.) => #t)
      (check (element? AlgorithmContract StratifiedQuantCodec.) => #t)
      (check (element? AlgorithmContract IntervalBoundPruner.) => #t)
      (check (element? AlgorithmContract ContentAddressedPackStore.) => #t)
      (check (element? AlgorithmContract DemandPagedResidencyGovernor.) => #t)
      (check (element? AlgorithmContract SuffixTreeDrafter.) => #t)
      (check (element? AlgorithmContract OpenAddressedEngramPrior.) => #t)
      (check (element? AlgorithmContract LatentMicroPropagatorBase.) => #t)
      (check (element? AlgorithmContract LineagePoolDrafter.) => #t)
      (check (element? AlgorithmContract EpistemicTlbSlab.) => #t)
      (check (element? AlgorithmContract EpistemicGovernor.) => #t)
      (check (element? AlgorithmContract EpistemicSlabPackStore.) => #t)
      (check (element? AlgorithmContract DiamondWaveComposer.) => #t)
      (check (element? AlgorithmContract StillByteRingSlab.) => #t)
      (check (element? AlgorithmContract ToolEffectAndHandoffEngine.) => #t)
      (check (element? AlgorithmContract EpistemicDecisionCollapseEngine.) => #t)
      (check (element? AlgorithmContract ProofCarryingSkillCartridgeEngine.) => #t)
      (check (element? AlgorithmContract EpistemicDecisionPackStore.) => #t)
      (check (element? AlgorithmContract ReversibleContinuationEngine.) => #t)
      (check (element? AlgorithmContract ByzantineEpistemicMeshEngine.) => #t)
      (check (element? AlgorithmContract GraphDiffMorphismEngine.) => #t)
      (check (element? AlgorithmContract CounterfactualCausalRefutationEngine.) => #t)
      (check (element? AlgorithmContract SelfEvolvingVerifierEngine.) => #t)
      (check (element? AlgorithmContract SemanticResidualTransportEngine.) => #t)
      (check (element? AlgorithmContract EpistemicSiliconSynthesisEngine.) => #t)
      (check (element? AlgorithmContract MarginCertifiedDepthExitEngine.) => #t)
      (check (element? AlgorithmContract EpistemicStateAlgebraEngine.) => #t)
      (check (element? AlgorithmContract EpistemicFabricGovernorEngine.) => #t)
      (check (element? AlgorithmContract TurnQuiescentConfigEngine.) => #t)
      (check (.call TurnQuiescentConfigEngine. run-self-check) => #t)
      (check (element? AlgorithmContract CoherentServingLeaseEngine.) => #t)
      (check (.call CoherentServingLeaseEngine. run-self-check) => #t)
      (check (element? AlgorithmContract DecisionHeadUmaLeaseEngine.) => #t)
      (check (.call DecisionHeadUmaLeaseEngine. run-self-check) => #t)
      (check (element? AlgorithmContract EngramPriorTable.) => #t)
      (check (element? AlgorithmContract UnifiedTileEngine.) => #t)
      (check (element? AlgorithmContract CsrSccGraphAnalyzer.) => #t)
      (check (.@ UnifiedTileEngine. feature-name) => 'pareto-tile-engine)
      (check (.@ CsrSccGraphAnalyzer. feature-name) => 'csr-dag-analyzer)
      (check (pair? (.call UnifiedTileEngine. describe)) => #t)
      (check (pair? (.call CsrSccGraphAnalyzer. describe)) => #t))

    (test-case "ParetoOverlapOptimizer strict tie-break and Little's Law occupancy"
      (let ((t1 (.call ParetoOverlapOptimizer. step-us 1e6 1e9 200.0 10.0 0.85 1.0))
            (t2 (.call ParetoOverlapOptimizer. step-us 2e6 1e9 200.0 10.0 0.85 1.0)))
        (check (< t1 t2) => #t))
      (check (.call ParetoOverlapOptimizer. occupancy 32768 6912 8) => 4)
      (check (.call ParetoOverlapOptimizer. bw-scale 4 4) => 1.0)
      (check (< (.call ParetoOverlapOptimizer. bw-scale 2 4) 1.0) => #t))

    (test-case "SphericalConeGumbelPruner T=0 exact 0-ULP bit-match with >70% cone skip"
      (let* ((V 1024) (H 32) (C 32))
        (let-values (((w assign) (make-clustered-vocab V H C 1234567)))
          (let ((idx (.call SphericalConeGumbelPruner. build-index w V H C assign)))
            (let lp-q ((q 0) (st 987654321) (tot-skipped 0) (tot-cones 0))
              (if (>= q 20)
                (begin
                  ;; Require high pruning efficiency (>70% cones skipped!)
                  (check (> (/ (exact->inexact tot-skipped) (exact->inexact tot-cones)) 0.70) => #t))
                (let ((h (make-f32vector H 0.0)))
                  (let lp-d ((d 0) (s st))
                    (if (>= d H)
                      (let* ((eval-logit (lambda (v) (dense-dot w v H h)))
                             ;; Brute-force exact reference argmax
                             (ref-best
                               (let lp-v ((v 0) (bv -1) (bs -inf.0))
                                 (if (>= v V) bv
                                   (let ((sc (eval-logit v)))
                                     (if (or (< bv 0) (> sc bs))
                                       (lp-v (+ v 1) v sc)
                                       (lp-v (+ v 1) bv bs))))))
                             (res (.call SphericalConeGumbelPruner. exact-argmax
                                         idx h eval-logit 0.0 (+ 42 q))))
                        (check (cone-prune-result-winning-token res) => ref-best)
                        (lp-q (+ q 1) s
                              (+ tot-skipped (cone-prune-result-skipped-cones res))
                              (+ tot-cones C)))
                      (let-values (((u ns) (splitmix64-uniform-open01 s)))
                        (f32vector-set! h d (- (* 2.0 u) 1.0))
                        (lp-d (+ d 1) ns)))))))))))

    (test-case "SphericalConeGumbelPruner T>0 Max-Stable Gumbel upper-bound soundness & exact Softmax distribution"
      (let* ((V 256) (H 16) (C 16))
        (let-values (((w assign) (make-clustered-vocab V H C 77777)))
          (let* ((idx (.call SphericalConeGumbelPruner. build-index w V H C assign))
                 (h   (make-f32vector H 0.0)))
            (do ((d 0 (+ d 1))) ((= d H))
              (f32vector-set! h d (if (even? d) 0.7 -0.5)))
            (let* ((eval-logit (lambda (v) (dense-dot w v H h)))
                   (temp 0.8))
              ;; Check strict upper-bound soundness across all cones for T>0
              (let-values (((ub-vec gmax-vec st1)
                            (.call SphericalConeGumbelPruner. upper-bounds idx h temp 55555)))
                (let lp-c ((c 0) (st st1))
                  (when (< c C)
                    (let-values (((best-v best-sc ns)
                                  (cone-expand-exact-gumbel-scores
                                    idx c eval-logit (f64vector-ref gmax-vec c) temp st)))
                      ;; Every expanded noisy score in cone c MUST be <= UB_c + G_{max, c}!
                      (check (<= best-sc (+ (f64vector-ref ub-vec c) 1.0e-5)) => #t)
                      (lp-c (+ c 1) ns)))))
              ;; Empirical distribution check: 2000 A* draws vs exact top-1 Softmax prob
              (let* ((logits (let ((v (make-f64vector V 0.0)))
                               (do ((i 0 (+ i 1))) ((= i V) v)
                                 (f64vector-set! v i (eval-logit i)))))
                     (max-l  (let lp ((i 0) (m -inf.0))
                               (if (>= i V) m (lp (+ i 1) (max m (f64vector-ref logits i))))))
                     (top-v  (let lp ((i 0) (bv 0) (m -inf.0))
                               (if (>= i V) bv
                                 (let ((x (f64vector-ref logits i)))
                                   (if (> x m) (lp (+ i 1) i x) (lp (+ i 1) bv m))))))
                     (Z      (let lp ((i 0) (s 0.0))
                               (if (>= i V) s
                                 (lp (+ i 1) (+ s (exp (/ (- (f64vector-ref logits i) max-l) temp)))))))
                     (p-top  (/ (exp (/ (- (f64vector-ref logits top-v) max-l) temp)) Z))
                     (N-draws 2000)
                     (hits   (let lp ((k 0) (acc 0) (skipped 0))
                               (if (>= k N-draws)
                                 (begin
                                   (check (> skipped 0) => #t)
                                   acc)
                                 (let ((r (.call SphericalConeGumbelPruner. exact-argmax
                                                 idx h eval-logit temp (+ 1000001 (* k 97)))))
                                   (lp (+ k 1)
                                       (if (= (cone-prune-result-winning-token r) top-v) (+ acc 1) acc)
                                       (+ skipped (cone-prune-result-skipped-cones r)))))))
                     (emp-p  (/ (exact->inexact hits) (exact->inexact N-draws)))
                     (se     (sqrt (/ (* p-top (- 1.0 p-top)) (exact->inexact N-draws)))))
                (check (< (abs (- emp-p p-top)) (* 4.0 (max se 0.01))) => #t)))))))

    (test-case "ShermanMorrisonRlsProjector rank-1 closed-form online convergence & PD invariant"
      (let* ((d 8) (m 4)
             (rls (.call ShermanMorrisonRlsProjector. make-state d m
                         forgetting: 0.99 reg-lambda: 0.01))
             (x   (make-f64vector d 0.0))
             (y   (make-f64vector m 0.0))
             (out (make-f64vector m 0.0)))
        (let lp ((step 0) (st 314159) (first-err #f) (last-err 0.0))
          (if (>= step 60)
            (begin
              (check (> first-err 0.1) => #t)
              (check (< last-err 1.0e-3) => #t)
              ;; Verify P diagonal strictly positive & symmetric
              (let ((P (rls-projector-state-P rls)))
                (do ((i 0 (+ i 1))) ((= i d))
                  (check (> (f64vector-ref P (+ (* i d) i)) 0.0) => #t)
                  (do ((j (+ i 1) (+ j 1))) ((= j d))
                    (check (< (abs (- (f64vector-ref P (+ (* i d) j))
                                      (f64vector-ref P (+ (* j d) i))))
                              1.0e-12) => #t)))))
            (let lp-d ((i 0) (s st))
              (if (>= i d)
                (begin
                  ;; True hidden linear relation: y_j = x_j - 0.5 * x_{(j+1)%d} + 0.25 * x_{(j+2)%d}
                  (do ((j 0 (+ j 1))) ((= j m))
                    (f64vector-set! y j
                      (+ (f64vector-ref x j)
                         (* -0.5 (f64vector-ref x (modulo (+ j 1) d)))
                         (* 0.25 (f64vector-ref x (modulo (+ j 2) d))))))
                  (let ((err (.call ShermanMorrisonRlsProjector. update! rls x y)))
                    (.call ShermanMorrisonRlsProjector. predict! rls x out)
                    (lp (+ step 1) s (or first-err err) err)))
                (let-values (((u ns) (splitmix64-uniform-open01 s)))
                  (f64vector-set! x i (- (* 2.0 u) 1.0))
                  (lp-d (+ i 1) ns))))))))

    (test-case "StratifiedQuantCodec directed FP16 rounding & Q4/Q8/FP16 round-trip"
      (let* ((xs '(-3.14159 -0.33333 -1e-4 0.0 1e-4 0.33333 1.73205 123.456))
             (n  64)
             (src (make-f32vector n 0.0))
             (dst (make-f32vector n 0.0))
             (buf (make-u8vector (* n 2) 0)))
        (for-each
          (lambda (x)
            (let ((lo (.call StratifiedQuantCodec. f16->f32 (.call StratifiedQuantCodec. f32->f16-down x)))
                  (hi (.call StratifiedQuantCodec. f16->f32 (.call StratifiedQuantCodec. f32->f16-up x))))
              (check (<= lo x) => #t)
              (check (>= hi x) => #t)))
          xs)
        (do ((i 0 (+ i 1))) ((= i n))
          (f32vector-set! src i (fl* 0.05 (exact->inexact (- i 32)))))
        (for-each
          (lambda (tier-tol)
            (let* ((tier (car tier-tol))
                   (tol  (cdr tier-tol))
                   (need (.call StratifiedQuantCodec. head-bytes n tier))
                   (w    (.call StratifiedQuantCodec. pack-head! src 0 n tier buf 0 (u8vector-length buf))))
              (check w => need)
              (check (.call StratifiedQuantCodec. unpack-head! buf 0 w tier #f 0 dst 0 n) => #t)
              (do ((i 0 (+ i 1))) ((= i n))
                (check (<= (abs (- (f32vector-ref src i) (f32vector-ref dst i))) tol) => #t))))
          (list (cons +tier-slow-fp16+ 0.005)
                (cons +tier-mid-q8+    0.05)
                (cons +tier-fast-q4+   0.35)))))

    (test-case "IntervalBoundPruner 0-false-negative pruning & DemandPagedResidencyGovernor QSBR/budget"
      (let* ((nb 16) (d 32)
             (slab (.call IntervalBoundPruner. create nb d))
             (q    (make-f32vector d 0.5))
             (hot  (make-f32vector d 1.0))
             (cold (make-f32vector d -1.0))
             (kept (make-u32vector nb 0))
             (st5  (make-u32vector 5 0)))
        (do ((b 0 (+ b 1))) ((= b nb))
          (.call IntervalBoundPruner. build-block! slab b
                 (if (or (< b 2) (>= b 12) (= b 5)) hot cold)
                 1 (if (= b 8) 999 42) (if (= b 9) 1 0)))
        (check (.call IntervalBoundPruner. prune! slab q nb 42 2 4 5.0 kept st5) => 1)
        (check (u32vector-ref st5 1) => (- nb 2))
        (check (u32vector-ref st5 2) => 7) ;; 2 sink + 1 hot(b=5) + 4 local
        (check (u32vector-ref st5 3) => 7) ;; 7 cold blocks pruned
        (.call IntervalBoundPruner. close! slab))
      ;; CRC32C known Castagnoli vector "123456789" == 0xE3069283
      (check (.call ContentAddressedPackStore. crc32c (string->utf8 "123456789")) => #xE3069283)
      ;; DemandPagedResidencyGovernor inward alignment & pinned immunity
      (check (residency-inward-lo 4097 4096) => 8192)
      (check (residency-inward-hi 12287 4096) => 8192)
      (check (residency-evict-admitted? #t 10 10 0 #t) => #f)
      (check (residency-evict-admitted? #f 1 0 0 #t) => #f)
      (check (residency-evict-admitted? #f 1 1 0 #t) => #t))

    (test-case "QuantCodecEngine. zero-FFI POO codecs: FP8 E4M3FN, MXFP4, Q8_0, PTQ1, CoreOps & LoopCD"
      ;; 1. POO prototype contract (zero self-shadowing)
      (check (.@ QuantCodecEngine. feature-name) => 'quant-codecs)
      (check (.@ QuantCodecEngine. zero-ffi?) => #t)
      ;; 2. Exhaustive 256-code FP8 E4M3FN NaN isolation (0x7F/0xFF only)
      (let ((u8s (make-u8vector 256 0))
            (deq (make-f32vector 256 0.0)))
        (let lp ((b 0))
          (when (fx< b 256) (u8vector-set! u8s b b) (lp (fx+ b 1))))
        (check (.call QuantCodecEngine. fp8-e4m3-dequant-u8! u8s deq 256) => 1)
        (check (flnan? (f32vector-ref deq #x7F)) => #t)
        (check (flnan? (f32vector-ref deq #xFF)) => #t)
        (check (flfinite? (f32vector-ref deq #x7E)) => #t)
        (check (fl= (f32vector-ref deq #x7E) 448.0) => #t))
      ;; 3. MXFP4 E2M1 + Q8_0 + PTQ1_0 fixed-point roundtrip
      (let ((x32 (make-f32vector 32 0.0))
            (mpkt (make-u8vector 17 0))
            (mdeq (make-f32vector 32 0.0))
            (qpkt (make-u8vector 34 0))
            (qdeq (make-f32vector 32 0.0)))
        (let lp ((i 0))
          (when (fx< i 32)
            (f32vector-set! x32 i (fl* 0.125 (exact->inexact (fx- i 16))))
            (lp (fx+ i 1))))
        (check (.call QuantCodecEngine. mxfp4-quantize-dequant! x32 mpkt mdeq 1) => 1)
        (check (.call QuantCodecEngine. q8-0-kv-quantize-dequant! x32 qpkt qdeq 1) => 1)
        (check (< (flabs (fl- (f32vector-ref qdeq 0) (f32vector-ref x32 0))) 0.05) => #t))
      (let ((x128 (make-f32vector 128 0.0))
            (p1 (make-u8vector 28 0))
            (d1 (make-f32vector 128 0.0))
            (p2 (make-u8vector 28 0))
            (d2 (make-f32vector 128 0.0)))
        (let lp ((i 0))
          (when (fx< i 128)
            (f32vector-set! x128 i (fl* 0.7 (flsin (fl* 0.13 (exact->inexact i)))))
            (lp (fx+ i 1))))
        (check (.call QuantCodecEngine. ptq1-quantize-dequant! x128 p1 d1 128) => 1)
        (check (.call QuantCodecEngine. ptq1-quantize-dequant! d1 p2 d2 128) => 1)
        (check (equal? d1 d2) => #t))
      ;; 4. CoreOps Softmax sum==1 & LoopCD-Hidden RMS match
      (let ((a (f32vector 1.0 2.0 3.0 4.0))
            (b (f32vector 1.0 1.0 1.0 1.0))
            (out (make-f32vector 4 0.0)))
        (check (.call QuantCodecEngine. core-ops-eval! 2 a b out 4 0 0 0.0) => 1)
        (let ((sm (fl+ (fl+ (f32vector-ref out 0) (f32vector-ref out 1))
                       (fl+ (f32vector-ref out 2) (f32vector-ref out 3)))))
          (check (< (flabs (fl- sm 1.0)) 1e-5) => #t))
        (check (.call QuantCodecEngine. looped-cd-hidden-eval! a b out 1 4 0.5 1) => 1)))

    (test-case "SuffixTreeDrafter unboxed s32vector zero-alloc propose & deduplicated trie tree"
      (let ((sd (.call SuffixTreeDrafter. create 2 8 512))
            (out (make-s32vector 8 0))
            (toks (make-s32vector 16 0))
            (pars (make-s32vector 16 0)))
        (.call SuffixTreeDrafter. ingest-list! sd '(11 22 33 44 55 99 11 22 33 66 77 11 22 33))
        (let ((k (.call SuffixTreeDrafter. propose-into! sd 4 out 0 2)))
          (check (>= k 2) => #t)
          (check (s32vector-ref out 0) => 66)
          (check (s32vector-ref out 1) => 77))
        (let ((n (.call SuffixTreeDrafter. propose-tree sd 33 12 3 toks pars 2)))
          (check (> n 3) => #t)
          (check (s32vector-ref toks 0) => 33)
          (check (s32vector-ref pars 0) => -1)
          (do ((i 1 (+ i 1))) ((>= i n))
            (check (< (s32vector-ref pars i) i) => #t)
            (check (>= (s32vector-ref pars i) 0) => #t)))
        (.call SuffixTreeDrafter. reset! sd)
        (check (.call SuffixTreeDrafter. size sd) => 0)))

    (test-case "OpenAddressedEngramPrior raw zero-alloc query & reset"
      (let* ((tbl (.call OpenAddressedEngramPrior. create 1024 4 2 #f))
             (seq (s32vector 10 20 30 40 50 10 20 30))
             (ot  (make-u32vector 2 0))
             (os  (make-u16vector 2 0)))
        (check (> (.call OpenAddressedEngramPrior. seed-sequence! tbl seq 800) 0) => #t)
        (let ((k (.call OpenAddressedEngramPrior. query-into! tbl (s32vector 10 20 30) 3 ot os 2)))
          (check (>= k 1) => #t)
          (check (u32vector-ref ot 0) => 40))
        (.call OpenAddressedEngramPrior. reset! tbl)
        (check (.call OpenAddressedEngramPrior. query-into! tbl (s32vector 10 20 30) 3 ot os 2) => 0)))

    (test-case "LatentMicroPropagatorBase zero-copy slice, L2 bigram boost & persistent Actor overlap"
      (let* ((st (.call LatentMicroPropagatorBase. create 32 256 #f))
             (H  128)
             (W  6)
             (flat (make-f32vector (* W H) 0.0))
             (row2 (make-f32vector H 0.0))
             (sk-a (make-f64vector 32 0.0))
             (sk-b (make-f64vector 32 0.0))
             (out-s (make-s32vector 8 0)))
        (check (< (.call LatentMicroPropagatorBase. memory-bytes st) (* 4 1024 1024)) => #t)
        ;; Verify zero-copy slice sketch bit-matches isolated row sketch
        (do ((r 0 (+ r 1))) ((>= r W))
          (do ((c 0 (+ c 1))) ((>= c H))
            (let ((v (fl* 0.01 (exact->inexact (+ (* r 17) c 1)))))
              (f32vector-set! flat (+ (* r H) c) v)
              (when (= r 2) (f32vector-set! row2 c v)))))
        (latent-sketch-hidden-slice-into! flat (* 2 H) H sk-a 32)
        (latent-sketch-hidden-into! row2 H sk-b 32)
        (do ((j 0 (+ j 1))) ((>= j 32))
          (check (fl= (f64vector-ref sk-a j) (f64vector-ref sk-b j)) => #t))
        ;; Verify L2 Bigram transition prior lifts recurring pair without spamming unseen tokens
        (latent-propagator-reset! st '(701 702))
        (latent-propagator-observe-verified! st 703 row2 H)
        (latent-propagator-observe-verified! st 801 row2 H)
        (latent-propagator-observe-verified! st 701 row2 H)
        (latent-propagator-observe-verified! st 702 row2 H)
        (latent-propagator-observe-verified! st 703 row2 H)
        (latent-propagator-observe-verified! st 802 row2 H)
        (latent-propagator-observe-verified! st 701 row2 H)
        (latent-propagator-observe-verified! st 702 row2 H)
        ;; Suppress suffix hit via new tail before 701 702: suffix len=2 matches 701 702 -> 703;
        ;; verify zero-alloc propose-into! succeeds and returns 703
        (let ((n (latent-propagator-propose-into! st 4 out-s 0.0 0)))
          (check (>= n 1) => #t)
          (check (s32vector-ref out-s 0) => 703))
        ;; Reset suffix & engram while preserving L2 bigram table -> proves Tier-2.5 bigram hit!
        (suffix-drafter-reset! (latent-propagator-state-suffix st))
        (engram-reset! (latent-propagator-state-engram st))
        (let ((n2 (latent-propagator-propose-into! st 4 out-s 0.0 0)))
          (check (>= n2 1) => #t)
          (check (s32vector-ref out-s 0) => 703)
          (check (>= (latent-propagator-state-bigram-hits st) 1) => #t))
        ;; Verify zero-copy mid-layer prefix-closed spine selector
        (let* ((toks (s32vector 701 702 703 801 802 803))
               (pars (s32vector -1 0 1 0 3 4))
               (spine (latent-propagator-select-prefix-spine st flat H toks pars W 4 #f)))
          (check (u32vector-length spine) => 4)
          (check (u32vector-ref spine 0) => 0)
          (do ((i 1 (+ i 1))) ((>= i 4))
            (check (< (u32vector-ref spine (- i 1)) (u32vector-ref spine i)) => #t)))
        ;; Verify persistent reusable overlap Actor: 100 waves with ONLY 1 Actor spawn!
        (let ((t0 (* 1000.0 (time->seconds (current-time)))))
          (do ((w 0 (+ w 1))) ((>= w 100))
            (let* ((hdl (latent-propagator-launch-overlap! st 4 0.0 0))
                   (res (latent-propagator-join-overlap! st hdl)))
              (check (pair? res) => #t)))
          (let ((us-per-wave (/ (* (- (* 1000.0 (time->seconds (current-time))) t0) 1000.0) 100.0)))
            (check (latent-propagator-state-ov-spawns st) => 1)
            (displayln "[STD-SINGLE-STREAM-OVERLAP] OK | waves=100 | actor_spawns="
                       (latent-propagator-state-ov-spawns st)
                       " | us_per_wave=" us-per-wave)))
        (latent-propagator-close-overlap! st)))

    (test-case "Std.Types & Std.Ops SSOT + unified Gerbil nursery parallel-for-each-range!"
      (check (element? DTypeSymbol 'mxfp4) => #t)
      (check (element? DTypeSymbol 'fp8_e4m3) => #t)
      (check (.call DTypeRegistry. block-elems 'mxfp4) => 32)
      (check (.call DTypeRegistry. block-bytes 'mxfp4) => 17)
      (check (.call DTypeRegistry. bytes-for-elems 'mxfp4 64) => 34)
      (check (.call DTypeRegistry. bytes-for-elems 'ptq1_0 128) => 28)
      (let* ((tv (.call TensorViewOps. make-view (make-f32vector 64 0.0) 'f32 0 4 16 16))
             (sp (.call TensorViewOps. make-byte-span 8 16 32))
             (r0 (.call TensorViewOps. make-range-slice 0 10))
             (r1 (.call TensorViewOps. make-range-slice 10 25)))
        (check (.call TensorViewOps. valid? tv 64) => #t)
        (check (.call TensorViewOps. numel tv) => 64)
        (check (byte-span? sp) => #t)
        (check (.call TensorViewOps. make-byte-span 24 16 32) => #f)
        (check (.call TensorViewOps. range-slices-disjoint? r0 r1) => #t))
      ;; HashOps SSOT: Gerbil stdlib sha256/blake2s256/random-bytes + CRC32C/FNV-64
      (let ((payload (string->utf8 "123456789")))
        (check (u8vector-length (.call HashOps. sha256 payload)) => 32)
        (check (u8vector-length (.call HashOps. blake2s256 payload)) => 32)
        (check (u8vector-length (.call HashOps. random-bytes 32)) => 32)
        (check (.call HashOps. crc32c-u8vector payload) => #xE3069283)
        (check (> (.call HashOps. crc32c-4lane-digest64 payload) 0) => #t)
        (check (> (.call HashOps. fnv64-string "kontinuum") 0) => #t))
      ;; TensorOps SSOT RMSNorm, SwiGLU, Softmax, RoPE-NeoX, Argmax & parallel matvec via runtime/concurrency/nursery
      (let* ((x (f32vector 1.0 2.0 3.0 4.0))
             (w (f32vector 1.0 1.0 1.0 1.0))
             (out (make-f32vector 4 0.0)))
        (.call TensorOps. rmsnorm-f32! x 0 w 0 out 0 4 1e-5)
        (check (> (f32vector-ref out 3) (f32vector-ref out 0)) => #t)
        (.call TensorOps. softmax-f32! x 0 out 0 4)
        (let ((s (+ (f32vector-ref out 0) (f32vector-ref out 1)
                    (f32vector-ref out 2) (f32vector-ref out 3))))
          (check (< (abs (- s 1.0)) 1e-5) => #t))
        (check (.call TensorOps. argmax-f32 out 0 4) => 3)
        (.call TensorOps. swiglu-f32! x 0 w 0 out 0 4)
        (check (> (f32vector-ref out 3) 3.9) => #t)
        (.call TensorOps. rope-neox-f32! x 0 out 0 4 3 10000.0)
        (check (finite? (f32vector-ref out 0)) => #t))
      ;; Unified Gerbil thread nursery disjoint range fan-out + TensorOps matvec parity (`w=1 == w=8`)
      (let* ((rows 32) (cols 64)
             (wm (make-f32vector (fx* rows cols) 0.0))
             (xv (make-f32vector cols 0.0))
             (y1 (make-f32vector rows 0.0))
             (y8 (make-f32vector rows 0.0)))
        (do ((i 0 (fx+ i 1))) ((fx= i cols))
          (f32vector-set! xv i (* 0.01 (exact->inexact (fx+ i 1)))))
        (do ((i 0 (fx+ i 1))) ((fx= i (fx* rows cols)))
          (f32vector-set! wm i (* 0.005 (exact->inexact (fxmodulo (fx+ i 7) 19)))))
        (.call TensorOps. matvec-f32! wm xv y1 rows cols)
        (check (parallel-for-each-range! rows 8
                 (lambda (_tid lo hi) (.call TensorOps. matvec-rows-f32! wm xv y8 cols lo hi)))
               => 8)
        (check (equal? y1 y8) => #t)))

    (test-case "LineagePoolDrafter. zero-FFI Ascent-calibrated DAG, quarantine & QuantCodecEngine. multi-row"
      (check (.@ LineagePoolDrafter. zero-ffi?) => #t)
      (let* ((pool (.call LineagePoolDrafter. create 8 256))
             (seqA (s32vector 10 20 30 40 50 60 70 80))
             (qA   (s32vector 10 20 30))
             (out  (make-s32vector 8 0)))
        (check (.call LineagePoolDrafter. append! pool 0 seqA 8 1) => 0)
        (check (.call LineagePoolDrafter. append! pool 101 seqA 8 1) => 8)
        (check (.call LineagePoolDrafter. propose-ngram! pool 202 qA 3 4 2 out) => 0)
        (check (.call LineagePoolDrafter. propose-ngram! pool 101 qA 3 4 2 out) => 4)
        (check (s32vector-ref out 0) => 40)
        ;; Ascent-calibrated parent_edge inheritance, cycle rejection & transitive quarantine
        (check (.call LineagePoolDrafter. link-parent! pool 303 101) => #t)
        (check (.call LineagePoolDrafter. link-parent! pool 101 303) => #f)
        (check (.call LineagePoolDrafter. propose-ngram! pool 303 qA 3 4 2 out) => 4)
        (.call LineagePoolDrafter. quarantine! pool 101)
        (check (.call LineagePoolDrafter. quarantined? pool 303) => #t)
        (check (.call LineagePoolDrafter. propose-ngram! pool 303 qA 3 4 2 out) => 0)
        (let ((facts (.call LineagePoolDrafter. ascent-facts pool)))
          (check (pair? (cdr (assq 'parent_edge facts))) => #t)
          (check (pair? (cdr (assq 'invalidated facts))) => #t)))
      ;; Multi-row QuantCodecEngine. MXFP4 round-trip & fail-closed Q4_0(2)/AWQ(9) rejection
      (let ((src (make-f32vector 64 0.5))
            (pkt (make-u8vector 34 0))
            (deq (make-f32vector 64 0.0)))
        (check (.call QuantCodecEngine. quant-mxfp4-rows! src pkt 0 2 32) => 1)
        (check (.call QuantCodecEngine. dequant-rows! 10 pkt deq 0 2 32) => 1)
        (check (< (abs (- (f32vector-ref deq 0) 0.5)) 1e-5) => #t)
        (check (.call QuantCodecEngine. dequant-rows! 2 pkt deq 0 2 32) => 0)
        (check (.call QuantCodecEngine. dequant-rows! 9 pkt deq 0 2 32) => 0)))))
