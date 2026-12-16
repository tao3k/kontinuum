;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-24 (ADR-0214, Ceiling XIII) Actor-Fanout Adversarial Verification Suite:
;;;   - `Std.Testing` Property-Based Testing (`REQ-ESJS-1..4`, Cross-Plane Defect M2)
;;;   - `complexity-law` empirical `O(1)` verification on L1 immortal `still` slab
;;;   - Compositional multi-stage affine fusion, 4-gate lock-free precheck + SRFI-230
;;;     `LDADD` rejection invariance (zero seqlock bump), fused tile execution parity
;;;   - Live bridges to Wave-18 Reversible Epistemic Continuation (#34), Wave-22
;;;     Self-Evolving Verifier (#38), and Wave-23 Semantic Residual Transport (#39)
;;;   - `Std.Codec` staged RFC-8259 JSON round-trip, `Std.Protocols` CLOS-MOP
;;;     fast cache, native `EpistemicStage`, `Std.Telemetry` collector, and
;;;     sealed explicit POO `EsjsEngineContract`
;;;   - 8-worker Actor-Fanout concurrent seqlock + 4-gate adversarial flood stress (`0` torn reads)

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/epistemic-silicon-synthesis
        :tao3k/kontinuum/std/algorithms/reversible-epistemic-continuation
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/semantic-residual-transport)

(export epistemic-silicon-synthesis-spec-test
        std-wave-twentyfour-epistemic-silicon-synthesis-test)

(def (splitmix-step s)
  (let* ((z (fxand (fx+ s #x9E3779B9) #x3FFFFFFF))
         (z (fxand (fx* (fxxor z (fxarithmetic-shift-right z 15)) #x2C1B3C6D) #x3FFFFFFF)))
    (fxxor z (fxarithmetic-shift-right z 12))))

;; ============================================================================
;; 1. `Std.Testing` Declarative PBT + Empirical `O(1)` Complexity Spec
;; ============================================================================

(define-algorithm-spec EsjsStillSlabSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicSiliconSynthesisEngine.)
  (feature: 'epistemic-silicon-synthesis)
  (zero-ulp?: #t)

  (properties
    (property "compositional-fusion-exact-parity-across-stages" (spec)
      (trials: 100)
      (seed: 200214)
      ((seed (gen-fixnum-range 1 100000)))
      (let* ((k      (fx+ 2 (fxmodulo seed 6)))
             (scales (make-s64vector k 1))
             (biases (make-s64vector k 0)))
        (let init ((i 0) (r seed))
          (when (fx< i k)
            (let* ((r1 (splitmix-step r))
                   (r2 (splitmix-step r1)))
              (s64vector-set! scales i (fx- (fxmodulo r1 7) 3))
              (s64vector-set! biases i (fx- (fxmodulo r2 41) 20))
              (init (fx+ i 1) r2))))
        (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases k)))
          (and (esjs-verify-fusion-witness? scales biases k fs fb)
               (let chk ((x -5) (ok #t))
                 (if (or (not ok) (fx> x 5))
                   ok
                   (chk (fx+ x 1)
                        (fx= (esjs-eval-op fs fb x)
                             (esjs-eval-pipeline-slabs scales biases k x)))))))))

    (property "four-gate-lockfree-rejection-preserves-seqlock-and-safety" (spec)
      (trials: 100)
      (seed: 300214)
      ((seed (gen-fixnum-range 1 100000)))
      (let* ((st     (esjs-store-create 16))
             (scales (s64vector 2 3 1 2))
             (biases (s64vector 1 2 4 5)))
        (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases 4)))
          (let* ((v0 (esjs-seqlock-version st))
                 (kind (fxmodulo seed 4)))
            (let-values (((ok? stat slot)
                          (cond
                            ((fx= kind 0) ;; buggy algebraic witness
                             (esjs-admit-kernel! st scales biases 4 fs (fx+ fb 1)
                                                 256 0 32 64 32 900 16 #f #t #f))
                            ((fx= kind 1) ;; overlapping alias
                             (esjs-admit-kernel! st scales biases 4 fs fb
                                                 256 16 48 48 32 900 16 #f #t #f))
                            ((fx= kind 2) ;; VSync overrun
                             (esjs-admit-kernel! st scales biases 4 fs fb
                                                 256 0 32 64 32 1600 16 #f #t #f))
                            (else         ;; Defect M2 mutates-past-fence
                             (esjs-admit-kernel! st scales biases 4 fs fb
                                                 256 0 32 64 32 900 16 #f #t #t)))))
              (and (not ok?) (fx= slot -1)
                   (fx= (esjs-seqlock-version st) v0)
                   (fx= (esjs-admitted-kernels-fast st) 0)
                   (fx= (esjs-rejected-total-fast st) 1)
                   (esjs-safe? st))))))))

  (complexity
    (complexity-law "still-slab-fused-tile-exec-o1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((st     (esjs-store-create 64))
              (scales (s64vector 2 3 1 2))
              (biases (s64vector 1 2 4 5)))
          (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases 4)))
            (esjs-admit-kernel! st scales biases 4 fs fb
                                256 0 32 64 32 900 16 #f #t #f))
          (list st (make-s64vector 256 7))))
      (op: (env n)
        (let ((st  (car env))
              (buf (cadr env)))
          (let lp ((i 0))
            (when (fx< i 64)
              (esjs-execute-tile-into! st 0 buf #f)
              (lp (fx+ i 1))))))))

  (benchmarks))

(define-algorithm-test-suite epistemic-silicon-synthesis-spec-test
  "Std.Algorithms EpistemicSiliconSynthesisEngine Spec (Ceiling XIII, ADR-0214)"
  EsjsStillSlabSpec.)

;; ============================================================================
;; 2. Full Adversarial, Bridge, Codec/MOP/Telemetry & 8-Worker Actor-Fanout Suite
;; ============================================================================

(def std-wave-twentyfour-epistemic-silicon-synthesis-test
  (test-suite "Wave-24 Epistemic-to-Silicon Joint Synthesis Engine (ADR-0214, Ceiling XIII)"
    (test-case "Sealed POO EsjsEngineContract, derive-esjs-engine, and MOP hooks"
      (check (element? AlgorithmContract EpistemicSiliconSynthesisEngine.) => #t)
      (check (element? EsjsEngineContract EpistemicSiliconSynthesisEngine.) => #t)
      (check (.@ EpistemicSiliconSynthesisEngine. feature-name) => 'epistemic-silicon-synthesis)
      (check (.@ EpistemicSiliconSynthesisEngine. vsync-max-us) => 1500)
      (check (.@ EpistemicSiliconSynthesisEngine. slc-max-mib) => 24)
      (let ((custom (derive-esjs-engine (.o implementation-name: 'custom-esjs-slab))))
        (check (element? EsjsEngineContract custom) => #t)
        (check (.@ custom implementation-name) => 'custom-esjs-slab))
      (check-exception (derive-esjs-engine (.o vsync-max-us: "bad")) error?)
      (check (engine-contract-admissible? EpistemicSiliconSynthesisEngine.
               '((exec-us . 900) (slc-mib . 16) (streams-exceed-slc? . #f)
                 (no-alloc-bypass? . #t) (mutates-past-fence? . #f))) => #t)
      (check (engine-contract-admissible? EpistemicSiliconSynthesisEngine.
               '((exec-us . 900) (slc-mib . 16) (mutates-past-fence? . #t))) => #f)
      (check (pair? (engine-capabilities EpistemicSiliconSynthesisEngine.)) => #t)
      (check (assq 'strategy (engine-specialize EpistemicSiliconSynthesisEngine. EpistemicServingRegime.))
             => '(strategy . proof-carrying-fused-slc-resident-synthesis))
      (check (assq 'strategy (engine-specialize EpistemicSiliconSynthesisEngine. ColdNoveltyServingRegime.))
             => '(strategy . cold-novelty-no-allocate-certified-fusion)))

    (test-case "REQ-ESJS-1..4 canonical scenarios, 4-stage DRAM collapse, and tile execution parity"
      (let* ((st     (esjs-store-create 16))
             (scales (s64vector 2 3 1 2))
             (biases (s64vector 1 2 4 5)))
        (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases 4)))
          ;; Gate 1: single-stage & wrong witness rejected lock-free
          (let ((v0 (esjs-seqlock-version st)))
            (let-values (((ok1 s1 slot1) (esjs-admit-kernel! st scales biases 1 2 1 256 0 32 64 32 900 16 #f #t #f))
                         ((ok2 s2 slot2) (esjs-admit-kernel! st scales biases 4 fs (fx+ fb 9) 256 0 32 64 32 900 16 #f #t #f)))
              (check ok1 => #f) (check s1 => 'rejected-algebraic-witness) (check slot1 => -1)
              (check ok2 => #f) (check s2 => 'rejected-algebraic-witness) (check slot2 => -1)
              (check (esjs-seqlock-version st) => v0)
              (check (esjs-rejected-witness-fast st) => 2)))
          ;; Gate 2: OOB & overlapping read/write alias rejected lock-free
          (let ((v0 (esjs-seqlock-version st)))
            (let-values (((ok1 s1 sl1) (esjs-admit-kernel! st scales biases 4 fs fb 256 220 64 0 64 900 16 #f #t #f))
                         ((ok2 s2 sl2) (esjs-admit-kernel! st scales biases 4 fs fb 256 16 48 48 32 900 16 #f #t #f)))
              (check ok1 => #f) (check s1 => 'rejected-bounds-or-alias) (check sl1 => -1)
              (check ok2 => #f) (check s2 => 'rejected-bounds-or-alias) (check sl2 => -1)
              (check (esjs-seqlock-version st) => v0)
              (check (esjs-rejected-bounds-alias-fast st) => 2)))
          ;; Gate 3: VSync > 1500, SLC > 24, missing No-Allocate bypass rejected lock-free
          (let ((v0 (esjs-seqlock-version st)))
            (let-values (((ok1 s1 sl1) (esjs-admit-kernel! st scales biases 4 fs fb 256 0 32 64 32 1600 16 #f #t #f))
                         ((ok2 s2 sl2) (esjs-admit-kernel! st scales biases 4 fs fb 256 0 32 64 32 900 25 #f #t #f))
                         ((ok3 s3 sl3) (esjs-admit-kernel! st scales biases 4 fs fb 256 0 32 64 32 900 16 #t #f #f)))
              (check ok1 => #f) (check s1 => 'rejected-silicon-budget) (check sl1 => -1)
              (check ok2 => #f) (check s2 => 'rejected-silicon-budget) (check sl2 => -1)
              (check ok3 => #f) (check s3 => 'rejected-silicon-budget) (check sl3 => -1)
              (check (esjs-seqlock-version st) => v0)
              (check (esjs-rejected-budget-fast st) => 3)))
          ;; Gate 4 (Defect M2): mutating across reversible fence rejected lock-free
          (let ((ep1 (esjs-open-fence! st))
                (v1  (esjs-seqlock-version st)))
            (check ep1 => 1)
            (check (esjs-fence-active-fast? st) => #t)
            (let-values (((okf sf _) (esjs-admit-kernel! st scales biases 4 fs fb 256 0 32 64 32 900 16 #f #t #t)))
              (check okf => #f) (check sf => 'rejected-defect-m2-fence)
              (check (esjs-seqlock-version st) => v1)
              (check (esjs-rejected-fence-fast st) => 1))
            (let-values (((ep2 leaked) (esjs-rewind-fence! st)))
              (check ep2 => 2) (check leaked => 0)
              (check (esjs-fence-active-fast? st) => #f)))
          ;; Valid 4-stage certified admission (streams-exceed-slc=#t with no-alloc-bypass=#t)
          (let-values (((ok? stat slot)
                        (esjs-admit-kernel! st scales biases 4 fs fb 256 0 32 64 32 900 16 #t #t #f)))
            (check ok? => #t) (check stat => 'admitted) (check slot => 0)
            (check (esjs-admitted-kernels-fast st) => 1)
            (check (esjs-dram-roundtrips-saved-fast st) => 6)
            (check (esjs-launches-saved-fast st) => 3)
            (check (esjs-kernel-admitted-fast? st 0) => #t)
            (check (> (esjs-kernel-digest-fast st 0) 0) => #t)
            (let-values (((ok2 stat2 slot2)
                          (esjs-admit-kernel! st scales biases 4 fs fb 256 0 32 96 32 900 16 #t #t #f)))
              (check ok2 => #t) (check stat2 => 'admitted) (check slot2 => 1)
              (check (not (= (esjs-kernel-digest-fast st 0)
                             (esjs-kernel-digest-fast st 1))) => #t))
            (check (esjs-safe? st) => #t)
            ;; Fused vs unfused 32-element tile parity
            (let ((buf-fused   (make-s64vector 256 0))
                  (buf-unfused (make-s64vector 256 0)))
              (let lp ((i 0))
                (when (fx< i 32)
                  (let ((v (fx- (fx* i 7) 100)))
                    (s64vector-set! buf-fused i v)
                    (s64vector-set! buf-unfused i v))
                  (lp (fx+ i 1))))
              (let-values (((eok n) (esjs-execute-tile-into! st 0 buf-fused #t)))
                (check eok => #t) (check n => 32))
              (esjs-eval-unfused-tile-into! scales biases 4 buf-unfused 0 32 64)
              (let chk ((i 0))
                (when (fx< i 32)
                  (check (s64vector-ref buf-fused (fx+ 64 i))
                         => (s64vector-ref buf-unfused (fx+ 64 i)))
                  (chk (fx+ i 1))))
              (check (esjs-executed-tiles-fast st) => 1))))))

    (test-case "Live Bridges: Wave-18 Reversible (#34), Wave-22 SEV (#38), and Wave-23 SRT (#39)"
      (let* ((st     (esjs-store-create 16))
             (scales (s64vector 2 3 1 2))
             (biases (s64vector 1 2 4 5))
             (sev    (sev-store-create 256 1))
             (rec    (reversible-slab-create 16 64))
             (srt    (srt-store-create 32 16)))
        (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases 4)))
          ;; Bridge 2 (Wave-22 SEV): unverified state rejected; promoted fast-verified state admitted
          (let-values (((ok0 stat0 _)
                        (esjs-verify-and-admit-via-sev!
                          st sev 5 scales biases 4 fs fb 256 0 32 64 32 900 16 #f #t #f)))
            (check ok0 => #f)
            (check stat0 => 'rejected-sev-root-unverified))
          (sev-seed-root-state! sev 5)
          (sev-compose-tactic-state! sev 5 #t 'proposer-a 'endorser-b 40)
          (let-values (((ok1 stat1 slot1)
                        (esjs-verify-and-admit-via-sev!
                          st sev 5 scales biases 4 fs fb 256 0 32 64 32 900 16 #f #t #f)))
            (check ok1 => #t)
            (check stat1 => 'admitted-sev-certified)
            (check slot1 => 0)
            ;; Bridge 1 (Wave-18 Reversible, Defect M2): fenced delta + surgical rewind -> 0 leaks
            (reversible-slab-init-cell! rec 0 100 1)
            (reversible-slab-init-cell! rec 1 500 2)
            (let-values (((rok rstat delta)
                          (esjs-execute-fenced-reversible! st slot1 rec 0 1 10)))
              (check rok => #t)
              (check rstat => 'executed-fenced-reversible)
              (check delta => (esjs-eval-op fs fb 10))
              (check (reversible-slab-read-cell-fast rec 0) => (fx+ 100 delta))
              (check (reversible-slab-read-cell-fast rec 1) => 500))
            (reversible-slab-rewind-cone! rec 1)
            (check (reversible-slab-read-cell-fast rec 0) => 100)
            (check (reversible-slab-read-cell-fast rec 1) => 500)
            ;; Bridge 3 (Wave-23 SRT, Defect M3 -> Ceiling XIII): lossy blocked, bijective fused
            (let ((preds  (make-s64vector 32 0))
                  (raw-in (make-s64vector 32 0))
                  (res-ok (make-s64vector 32 0))
                  (res-bad (make-s64vector 32 0))
                  (tbuf   (make-s64vector 256 0)))
              (let lp ((i 0))
                (when (fx< i 32)
                  (s64vector-set! preds i (fx* i 3))
                  (s64vector-set! raw-in i (fx+ (fx* i 3) (if (fx= (fxmodulo i 4) 0) 2 0)))
                  (s64vector-set! res-ok i (fx- (s64vector-ref raw-in i) (s64vector-ref preds i)))
                  (s64vector-set! res-bad i (fx+ (s64vector-ref res-ok i) 7))
                  (lp (fx+ i 1))))
              (srt-set-sym-preds-from-vec! srt preds)
              (let-values (((bok bstat bn)
                            (esjs-admit-residual-and-fuse-tile! st slot1 srt raw-in res-bad tbuf)))
                (check bok => #f)
                (check bstat => 'rejected-lossy-bijection)
                (check bn => 0))
              (let-values (((fok fstat fn)
                            (esjs-admit-residual-and-fuse-tile! st slot1 srt raw-in res-ok tbuf)))
                (check fok => #t)
                (check fstat => 'admitted-residual-and-fused)
                (check fn => 32)
                (let chk ((i 0))
                  (when (fx< i 32)
                    (check (s64vector-ref tbuf (fx+ 64 i))
                           => (esjs-eval-op fs fb (s64vector-ref raw-in i)))
                    (chk (fx+ i 1))))))))))

    (test-case "Std.Codec RFC-8259 round-trip, CLOS-MOP policy cache, EpistemicStage & Telemetry"
      (let* ((st   (esjs-store-create 16))
             (sink (make-still-telemetry-sink 4 '(admit reject)))
             (stg  (make-esjs-synthesis-stage 'esjs-gate st sink 0 1))
             (res1 (using (es (EpistemicStage stg) :- EpistemicStage)
                     (EpistemicStage-stage-run es
                       '((cand-scale . 6) (cand-bias . 7) (exec-us . 850) (slc-mib . 12)))))
             (res2 (using (es (EpistemicStage stg) :- EpistemicStage)
                     (EpistemicStage-stage-run es
                       '((cand-scale . 6) (cand-bias . 7) (mutates-past-fence? . #t))))))
        (check (cdr (assq 'ok? res1)) => #t)
        (check (cdr (assq 'ok? res2)) => #f)
        (let-values (((c0 s0 mn0 mx0) (telemetry-sink-read-slot sink 0))
                     ((c1 s1 mn1 mx1) (telemetry-sink-read-slot sink 1)))
          (check c0 => 1) (check c1 => 1))
        ;; Std.Telemetry CLOS collector
        (let* ((col     (make-esjs-telemetry-collector st))
               (metrics (telemetry-collect col)))
          (check (fx>= (length metrics) 5) => #t))
        ;; Std.Codec 10-slot RFC-8259 round-trip
        (let* ((hex (esjs-chain-digest-hex st))
               (u8  (encode-esjs-kernel-u8 0 2 6 7 850 12 1 2 1 hex))
               (pkt (decode-esjs-kernel-u8 u8))
               (dst (make-u8vector 512 0))
               (end (encode-esjs-kernel-into! dst 0 0 2 6 7 850 12 1 2 1 hex))
               (pkt2 (decode-esjs-kernel-u8 dst 0 end)))
          (check (element? EsjsKernelPacketContract pkt) => #t)
          (check (.@ pkt slot-id) => 0)
          (check (.@ pkt fused-scale) => 6)
          (check (.@ pkt fused-bias) => 7)
          (check (.@ pkt chain-digest-hex) => hex)
          (check (.@ pkt2 dram-roundtrips-saved) => 2))
        ;; CLOS-MOP fast policy cache parity (`clos-gen-cache-call-fast!`)
        (let ((cache (make-esjs-policy-cache)))
          (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 900 0)
                 => (esjs-dispatch-policy EpistemicServingRegime. 900 0))
          (check (clos-gen-cache-call-fast! cache EpistemicServingRegime. 900 +ESJS-FLAG-STREAMS-EXCEED+)
                 => (esjs-dispatch-policy EpistemicServingRegime. 900 +ESJS-FLAG-STREAMS-EXCEED+))
          (check (clos-gen-cache-call-fast! cache ServingRegimeBase. 900 +ESJS-FLAG-MUTATES-FENCE+)
                 => 'reject-defect-m2-fence)
          (check (clos-gen-cache-call-fast! cache ColdNoveltyServingRegime. 1600 0)
                 => 'reject-cold-unsafe))))

    (test-case "8-Worker Actor-Fanout Seqlock + 4-Gate Adversarial Flood Stress (0 torn reads)"
      (let* ((st      (esjs-store-create 64))
             (scales  (s64vector 2 3 1 2))
             (biases  (s64vector 1 2 4 5))
             (torn    (make-atomic-fxbox 0))
             (iters   1500))
        (let-values (((fs fb) (esjs-fuse-stage-slabs scales biases 4)))
          ;; Seed slot 0 so readers can execute immediately
          (esjs-admit-kernel! st scales biases 4 fs fb 256 0 32 64 32 900 16 #f #t #f)
          (let ((threads
                  (list
                    ;; 2 writers admitting up to 20 certified kernels each
                    (spawn (lambda ()
                             (let lp ((i 0))
                               (when (fx< i 20)
                                 (esjs-admit-kernel! st scales biases 4 fs fb
                                                     256 0 32 64 32 900 16 #f #t #f)
                                 (lp (fx+ i 1))))))
                    (spawn (lambda ()
                             (let lp ((i 0))
                               (when (fx< i 20)
                                 (esjs-admit-kernel! st scales biases 4 fs fb
                                                     256 0 32 64 32 900 16 #f #t #f)
                                 (lp (fx+ i 1))))))
                    ;; 3 wait-free readers checking conservation & tile execution
                    (spawn (lambda ()
                             (let ((buf (make-s64vector 256 5)))
                               (let lp ((i 0))
                                 (when (fx< i iters)
                                   (let-values (((ok? n) (esjs-execute-tile-into! st 0 buf #f)))
                                     (when (or (not ok?) (not (fx= n 32)) (not (esjs-safe? st)))
                                       (atomic-fxbox-fetch-add! torn 1)))
                                   (lp (fx+ i 1)))))))
                    (spawn (lambda ()
                             (let lp ((i 0))
                               (when (fx< i iters)
                                 (let ((adm (esjs-admitted-kernels-fast st))
                                       (dr  (esjs-dram-roundtrips-saved-fast st))
                                       (ln  (esjs-launches-saved-fast st)))
                                   (when (or (fx< adm 1) (fx< dr 6) (fx< ln 3) (not (esjs-safe? st)))
                                     (atomic-fxbox-fetch-add! torn 1)))
                                 (lp (fx+ i 1))))))
                    (spawn (lambda ()
                             (let lp ((i 0))
                               (when (fx< i iters)
                                 (let-values (((s b) (esjs-kernel-fused-op-fast st 0)))
                                   (when (or (not (fx= s fs)) (not (fx= b fb)))
                                     (atomic-fxbox-fetch-add! torn 1)))
                                 (lp (fx+ i 1))))))
                    ;; 3 lock-free adversarial flood workers (Defect M2, OOB, VSync)
                    (spawn (lambda ()
                             (let lp ((i 0))
                               (when (fx< i iters)
                                 (esjs-admit-kernel! st scales biases 4 fs fb
                                                     256 0 32 64 32 900 16 #f #t #t)
                                 (lp (fx+ i 1))))))
                    (spawn (lambda ()
                             (let lp ((i 0))
                               (when (fx< i iters)
                                 (esjs-admit-kernel! st scales biases 4 fs fb
                                                     256 220 64 0 64 900 16 #f #t #f)
                                 (lp (fx+ i 1))))))
                    (spawn (lambda ()
                             (let lp ((i 0))
                               (when (fx< i iters)
                                 (esjs-admit-kernel! st scales biases 4 fs fb
                                                     256 0 32 64 32 1600 16 #f #t #f)
                                 (lp (fx+ i 1)))))))))
            (for-each thread-join! threads)
            (check (atomic-fxbox-ref torn) => 0)
            (check (esjs-admitted-kernels-fast st) => 41)
            (check (esjs-dram-roundtrips-saved-fast st) => 246)
            (check (esjs-launches-saved-fast st) => 123)
            (check (esjs-rejected-fence-fast st) => iters)
            (check (esjs-rejected-bounds-alias-fast st) => iters)
            (check (esjs-rejected-budget-fast st) => iters)
            (check (esjs-safe? st) => #t)
            ;; Deep-hunt boundary check: oversized buffer (> buf-cap) executes; undersized fails
            (let-values (((ok-big n-big) (esjs-execute-tile-into! st 0 (make-s64vector 512 5) #f))
                         ((ok-sml n-sml) (esjs-execute-tile-into! st 0 (make-s64vector 64 5) #f)))
              (check ok-big => #t)
              (check n-big => 32)
              (check ok-sml => #f)
              (check n-sml => 0))))))))
