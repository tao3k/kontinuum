;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Verification Suite for Elevated Top-Level `Std` Domains:
;;;   - `Std.Types`     : Open DType POO/CLOS hierarchy, runtime extension,
;;;                       2-arg multi-dispatch, `define-still-slab-schema`,
;;;                       `StillSlabIface`, `:std/iter` `Iterable`, SRFI-230 seqlock
;;;   - `Std.Contracts` : Sealed `Record` + `Function.` scope contracts, `.mix`
;;;                       Record inheritance, CLOS `contract-and` / `policy-append` /
;;;                       `epistemic-lifecycle`, reactive slot-lens causal cone,
;;;                       idempotent `.defmethod-bundle`
;;;   - `Std.Ops`       : Macro-fused unboxed `f32vector` kernels (0-ULP parity),
;;;                       open 2-arg `(tensor-op-apply op dtype args)`, SRFI-226
;;;                       delimited escape & tail-capability control
;;;   - `Std.Telemetry` : 128B cache-line-isolated `still-telemetry-sink`,
;;;                       `TelemetrySinkIface` + `MetricCollectorIface`,
;;;                       `with-telemetry-sink` tail-capability emission,
;;;                       `policy-append` Prometheus aggregation
;;;   - `Std.Pipelines` + Live `server/actor-protocol/features/epistemic-control/epistemic-decode-bridge`
;;;   - Hygienic `Std.Testing` PBT, `O(1)` complexity law & zero-GC micro-bench.

(import :std/test
        :std/interface
        :std/iter
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/type element? validate)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/types/types
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/types/interface
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/interface
        :tao3k/kontinuum/std/ops/types
        :tao3k/kontinuum/std/ops/objects
        :tao3k/kontinuum/std/ops/tensor-ops
        :tao3k/kontinuum/std/ops/interface
        :tao3k/kontinuum/std/telemetry/types
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/telemetry/interface
        :tao3k/kontinuum/std/pipelines/types
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/pipelines/interface
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/coupling)

(export std-domains-mop-record-and-pipelines-test)

;; ============================================================================
;; Compile-Time `define-still-slab-schema` Fixture + Open Domain Extensions
;; ============================================================================

(define-still-slab-schema test-probe
  (feature: 'test-probe-still-slab)
  (implementation: 'compiled-test-probe-slab)
  (cacheline-bytes: 128)
  (fields:
    (key-hash 60)
    (hit-count 24)
    (flags 8)))

;; Downstream extension of `Std.Types` DType hierarchy WITHOUT editing `std/types/`
(.def (NvFp4ExtDType. self [QuantDTypeProto.])
  dtype-name: 'nvfp4_ext
  ggml-wire-id: 91
  block-elems: 16
  block-bytes: 9
  bits-per-weight: 4.5)

;; Downstream extension of `Std.Ops` tensor operator hierarchy WITHOUT editing `std/ops/`
(.def (WeightedDotExtOp. self [TensorOpProto.])
  op-name: 'weighted-dot-ext)

(.defmethod (tensor-op-flops (op (prototype WeightedDotExtOp.)) dim)
  (fx* 3 (fxmax 0 dim)))

(.defmethod (tensor-op-apply (op (prototype WeightedDotExtOp.)) (dt (prototype F32DType.)) args)
  (let ((a (car args)) (b (cadr args)) (scale (caddr args)) (n (cadddr args)))
    (fl* scale (dot-f32 a 0 b 0 n))))

;; Composed multi-mixin engine testing `contract-and` + `epistemic-lifecycle`
(def *lifecycle-trace* '())

(define-poo-engine ComposedGuardA. (AlgorithmEngineBase.)
  (feature: 'composed-guard-a)
  (implementation: 'guard-a-min-headroom)
  (capabilities: '(cap-guard-a))
  (slots:
    min-headroom: 5333))

(.defmethod (engine-contract-admissible? (e (prototype ComposedGuardA.)) ctx)
  (qualifier (contract-and))
  (>= (car ctx) (.@ e min-headroom)))

(.defmethod (engine-execute (e (prototype ComposedGuardA.)) ctx)
  (qualifier (before))
  (set! *lifecycle-trace* (cons 'before-a *lifecycle-trace*)))

(.defmethod (engine-execute (e (prototype ComposedGuardA.)) ctx)
  (qualifier (after))
  (set! *lifecycle-trace* (cons 'after-a *lifecycle-trace*)))

(define-poo-engine ComposedGuardB. (ComposedGuardA.)
  (feature: 'composed-guard-b)
  (implementation: 'guard-b-max-slice)
  (capabilities: '(cap-guard-b))
  (slots:
    max-slice: 1500))

(.defmethod (engine-contract-admissible? (e (prototype ComposedGuardB.)) ctx)
  (qualifier (contract-and))
  (<= (cdr ctx) (.@ e max-slice)))

(.defmethod (engine-execute (e (prototype ComposedGuardB.)) ctx)
  (qualifier (before))
  (set! *lifecycle-trace* (cons 'before-b *lifecycle-trace*)))

(.defmethod (engine-execute (e (prototype ComposedGuardB.)) ctx)
  (set! *lifecycle-trace* (cons 'primary-b *lifecycle-trace*))
  (make-lifecycle-result #t 'executed (+ (car ctx) (cdr ctx)) (engine-diagnostics e ctx)))

(.defmethod (engine-execute (e (prototype ComposedGuardB.)) ctx)
  (qualifier (after))
  (set! *lifecycle-trace* (cons 'after-b *lifecycle-trace*)))

;; Reactive config prototype for MOP slot-read causal-cone lens testing
(.def (SampleServingConfig. self [ReactiveConfigLensMixin.])
  feature-name: 'sample-serving-config
  implementation-name: 'reactive-lens-config-proto
  zero-ulp-exact?: #t
  ui-headroom-us: 6000
  slice-cap-us: 1200
  temperature-milli: 0
  effective-budget-us: (- (.@ self ui-headroom-us) (.@ self slice-cap-us)))

;; ============================================================================
;; Hygienic `Std.Testing` PBT, Asymptotic `O(1)` Complexity & Micro-Bench Spec
;; ============================================================================

(define-algorithm-spec StdDomainsStillSlabSpec. [AlgorithmVerificationSpec.]
  (engine: MetricSlotSchema.)
  (feature: 'still-metric-slot-slab)
  (properties
    (property "still-slab-geometry-and-seqlock-laws" (spec)
      (trials: 48)
      (seed: 202604)
      ((slot-idx (gen-fixnum-range 0 31))
       (val      (gen-fixnum-range 0 100000)))
      (let* ((sink (make-still-telemetry-sink 32))
             (slab (still-telemetry-sink-slab sink))
             (hdr  8)
             (pad  (StillSlabIface-pad-words (cast StillSlabIface slab)))
             (str  (StillSlabIface-stride-words (cast StillSlabIface slab)))
             (addr (slab-cell-aligned-byte-addr hdr pad slot-idx str)))
        (telemetry-sink-record-slot! sink slot-idx val)
        (let-values (((c s mx lv) (telemetry-sink-read-slot sink slot-idx)))
          (and (fx= (fxmodulo addr 128) 0)
               (fx= (fxmodulo (fx* str 8) 128) 0)
               (fx= c 1)
               (fx= s val)
               (fx= mx val)
               (fx= lv val)
               (fx= (fxmodulo (StillSlabIface-seqlock-version (cast StillSlabIface slab)) 2) 0))))))
  (complexity
    (complexity-law "telemetry-slot-record-const-time" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (setup: (n) (make-still-telemetry-sink n))
      (op: (sink n)
        (telemetry-sink-record-slot! sink (fxmodulo 17 n) 1200))))
  (benchmarks
    (benchmark "telemetry-slot-record-and-read-hot" (spec)
      (iters: 2000)
      (warmup: 200)
      (samples: 5)
      (max-us-per-op: 15.0)
      (setup: () (make-still-telemetry-sink 16))
      (op: (sink)
        (telemetry-sink-record-slot! sink 3 950)
        (telemetry-sink-read-slot sink 3)))))

;; ============================================================================
;; Main Integration & Domain Contract Test Suite
;; ============================================================================

(def std-domains-mop-record-and-pipelines-test
  (test-suite "Top-Level Std Domains (Types, Contracts, Ops, Telemetry, Pipelines) + Live Bridge"

    (test-case "All 5 Yuanxu Std domains pass sealed Record + Function. ScopeType validation"
      (for-each
        (lambda (mod)
          (let* ((core (.@ mod core))
                 (sc   (.@ core scope-contract))
                 (exps (.@ core exports)))
            (validate sc exps)
            (check (element? sc exps) => #t)))
        (list Types Contracts Ops Telemetry Pipelines))
      ;; Verify sealed Record rejects rogue extra exports
      (let ((rogue (.o prototypes: (.o) generics: (.o) rogue-slot: 99)))
        (check (element? StdOpsScopeType rogue) => #f))
      ;; Verify Record-based `make-feature-scope-contract`
      (let ((sc (make-feature-scope-contract 'test/feat 'my-feat 'feat-sym 'impl-sym
                                             required-export-slot: 'engine)))
        (check (element? sc (.o my-feat: (.o feature: 'feat-sym implementation: 'impl-sym engine: (.o)))) => #t)
        (check (element? sc (.o my-feat: (.o feature: 'wrong implementation: 'impl-sym engine: (.o)))) => #f)))

    (test-case "Std.Types: Open DTypeProto. CLOS multi-dispatch, runtime extension & compiled still-slab"
      (check (element? DTypeProtoRecord F32DType.) => #t)
      (check (element? DTypeProtoRecord Q4_0DType.) => #t)
      (check (dtype-proto-zero-ulp-compatible? Q4_0DType. F32DType.) => #t)
      (check (dtype-proto-zero-ulp-compatible? F32DType. F16DType.) => #f)
      (check (dtype-proto-zero-ulp-compatible? I32DType. I32DType.) => #t)
      (check (dtype-proto-zero-ulp-compatible? I32DType. U32DType.) => #f)
      ;; Runtime extension without touching `std/types/`
      (register-dtype-proto! NvFp4ExtDType.)
      (check (dtype-known? 'nvfp4_ext) => #t)
      (check (dtype-bytes-for-elems 'nvfp4_ext 32) => 18)
      (check (dtype-proto-zero-ulp-compatible? NvFp4ExtDType. F32DType.) => #t)
      ;; Unified SSOT between `Std.Contracts` `quant-dtype-block-spec` and `Std.Types`
      (check (quant-dtype-block-spec 'nvfp4_ext) => (cons 9 16))
      (check (quant-dtype-block-spec 'q4_0) => (cons 18 32))
      ;; Compile-time `define-still-slab-schema` + `StillSlabIface` + `:std/iter` `Iterable`
      (check (element? StillSlabSchemaContract TestProbeSchema.) => #t)
      (let* ((slab (make-test-probe-slab 4))
             (vec  (test-probe-slab-vec slab))
             (pad  (test-probe-slab-pad slab))
             (b0   (test-probe-slot-base pad 0))
             (b3   (test-probe-slot-base pad 3)))
        (with-seqlock-write! ((test-probe-slab-seqlock slab))
          (test-probe-key-hash-set!  vec b0 123456789)
          (test-probe-hit-count-set! vec b0 77)
          (test-probe-flags-set!     vec b0 #x1FF) ;; masked to 8-bit -> #xFF = 255
          (test-probe-key-hash-set!  vec b3 111))
        (let ((r (with-seqlock-read ((test-probe-slab-seqlock slab) 16 #f)
                   (list (test-probe-key-hash-ref vec b0)
                         (test-probe-hit-count-ref vec b0)
                         (test-probe-flags-ref vec b0)))))
          (check r => '(123456789 77 255)))
        (using (si (cast StillSlabIface slab) : StillSlabIface)
          (check (si.slot-count) => 4)
          (check (si.stride-words) => 16)
          (check (si.pad-words) => 15)
          (check (si.seqlock-version) => 2))
        (check (for/fxsum ((b slab)) (test-probe-key-hash-ref vec b)) => 123456900)))

    (test-case "Std.Contracts: CLOS contract-and, epistemic-lifecycle, reactive slot lenses"
      ;; Guard pass -> full 5-phase lifecycle executes in exact C4 order
      (set! *lifecycle-trace* '())
      (let ((res (engine-execute ComposedGuardB. (cons 6000 1200))))
        (check (lifecycle-result-admitted? res) => #t)
        (check (lifecycle-result-value res) => 7200)
        (check (reverse *lifecycle-trace*) => '(before-a before-b primary-b after-b after-a)))
      ;; Guard reject (headroom < 5333) -> short-circuits BEFORE any before/primary/after!
      (set! *lifecycle-trace* '())
      (let ((res (engine-execute ComposedGuardB. (cons 4000 1200))))
        (check (lifecycle-result-admitted? res) => #f)
        (check (lifecycle-result-reason res) => 'guard-rejected)
        (check *lifecycle-trace* => '()))
      ;; Guard reject (slice > 1500) -> child guard fails closed too!
      (set! *lifecycle-trace* '())
      (let ((res (engine-execute ComposedGuardB. (cons 6000 2000))))
        (check (lifecycle-result-admitted? res) => #f)
        (check *lifecycle-trace* => '()))
      ;; `policy-append` accumulates capabilities base -> leaf
      (let ((caps (engine-capabilities ComposedGuardB.)))
        (check (and (memq 'cap-guard-a caps) (memq 'cap-guard-b caps) #t) => #t))
      ;; Reactive MOP slot-read causal-cone tracing + functional `slot-lens` update
      (let-values (((budget deps)
                    (trace-slot-dependencies (lambda () (.@ SampleServingConfig. effective-budget-us)))))
        (check budget => 4800)
        (check (and (memq 'ui-headroom-us deps) (memq 'slice-cap-us deps) #t) => #t)
        ;; Unrelated slot mutation does NOT intersect causal cone
        (check (causal-cone-affected? deps '(temperature-milli)) => #f)
        ;; Dependent slot mutation DOES intersect causal cone
        (check (causal-cone-affected? deps '(slice-cap-us)) => #t)
        ;; Functional lens derives updated prototype immutably & recomputes derived slot
        (let ((derived (derive-prototype-with-lens SampleServingConfig. 'ui-headroom-us 7500)))
          (check (.@ derived effective-budget-us) => 6300)
          (check (.@ SampleServingConfig. effective-budget-us) => 4800))))

    (test-case "Std.Ops: Macro-fused unboxed f32 kernels, 2-arg CLOS multi-dispatch & SRFI-226"
      (let ((a (f32vector 1.0 2.0 3.0 4.0))
            (b (f32vector 2.0 3.0 4.0 5.0))
            (out (make-f32vector 4 0.0)))
        (check (< (abs (- (dot-f32 a 0 b 0 4) 40.0)) 1e-6) => #t)
        (check (< (abs (- (tensor-op-apply DotOp. F32DType. (list a 0 b 0 4)) 40.0)) 1e-6) => #t)
        (check (< (abs (- (tensor-op-apply WeightedDotExtOp. F32DType. (list a b 0.5 4)) 20.0)) 1e-6) => #t)
        (check (tensor-op-flops WeightedDotExtOp. 128) => 384)
        (scaled-add-f32! a 0 b 0 out 0 4 2.0 3.0)
        (check (< (abs (- (f32vector-ref out 0) 8.0)) 1e-5) => #t)
        (check (< (abs (- (f32vector-ref out 3) 23.0)) 1e-5) => #t))
      ;; SRFI-226 zero-capture delimited escape
      (check (with-epistemic-escape (esc) (+ 10 (esc 'short-hit))) => 'short-hit))

    (test-case "Std.Telemetry & Std.Pipelines + Live EpistemicServingPipeline. bridge"
      (let ((sink (make-still-telemetry-sink 8 '(vsync-pre-wave-admission byte-dfa-forced-short-circuit stratum-margin-exit pipeline-short-circuits))))
        ;; 1. Zero-capture SRFI-226 capability telemetry emission
        (with-telemetry-sink (tcap sink)
          (record-telemetry-metric! tcap 'vsync-pre-wave-admission 1100)
          (record-telemetry-metric! tcap 'vsync-pre-wave-admission 1400))
        (let-values (((c s mx lv) (telemetry-sink-read-slot sink 0)))
          (check (list c s mx lv) => '(2 2500 1400 1400)))
        ;; 2. Live composed serving pipeline — VSync rejection short-circuits BEFORE stages 2 & 3
        (let ((rej (.call EpistemicServingPipeline. run
                          '((ui-headroom-us . 4000) (forced-span . (10 20 30)))
                          telemetry-sink: sink)))
          (check (pipeline-outcome-status rej) => 'rejected)
          (check (pipeline-outcome-terminal-stage rej) => 'vsync-pre-wave-admission)
          (check (pipeline-outcome-visited-stages rej) => '(vsync-pre-wave-admission)))
        ;; 3. Live composed serving pipeline — Forced span SRFI-226 short-circuits with 0 DRAM bytes!
        (let ((sc (.call EpistemicServingPipeline. run
                         '((ui-headroom-us . 6500) (forced-span . (42 43 44)))
                         telemetry-sink: sink)))
          (check (pipeline-outcome-status sc) => 'short-circuited)
          (check (pipeline-outcome-terminal-stage sc) => 'byte-dfa-forced-short-circuit)
          (check (pipeline-outcome-visited-stages sc) => '(vsync-pre-wave-admission byte-dfa-forced-short-circuit))
          (check (cdr (assq 'dram-bytes (pipeline-outcome-value sc))) => 0))
        ;; 4. Full pipeline completion respecting Ceiling IX recurrent sync barrier
        (let ((blocked (.call EpistemicServingPipeline. run
                              '((ui-headroom-us . 6500) (layer . 16) (total-layers . 40)
                                (top1-logit . 15.0) (top2-logit . 1.0) (rem-bound . 1.0)
                                (recurrent? . #t) (recurrent-sync-layer . 24))
                              telemetry-sink: sink))
              (certified (.call EpistemicServingPipeline. run
                                '((ui-headroom-us . 6500) (layer . 28) (total-layers . 40)
                                  (top1-logit . 15.0) (top2-logit . 1.0) (rem-bound . 1.0)
                                  (recurrent? . #t) (recurrent-sync-layer . 24))
                                telemetry-sink: sink)))
          (check (pipeline-outcome-status blocked) => 'completed)
          (check (cdr (assq 'stratum-early-exit? (pipeline-outcome-value blocked))) => #f)
          (check (pipeline-outcome-status certified) => 'completed)
          (check (cdr (assq 'stratum-early-exit? (pipeline-outcome-value certified))) => #t))
        ;; 5. ColdNovelty 2-arg CLOS `stage-dispatch` skips short-circuit probe tax
        (let ((cn (stage-dispatch ByteDfaForcedShortCircuitStage. ColdNoveltyServingRegime. '((x . 1)))))
          (check (lifecycle-result-reason cn) => 'cold-novelty-bypass))
        ;; 6. Protocol-guarded `.defmethod-bundle` idempotent activation & live telemetry collector
        (let ((first-act  (activate-epistemic-decode-bridge-bundle!))
              (second-act (activate-epistemic-decode-bridge-bundle!)))
          (check second-act => #f)
          (check (and (memq 'dfa-forced-first (engine-extension-tags ByteDfaEpistemicHookAdapter.)) #t) => #t)
          (check (and (memq 'vsync-120hz-zero-spin (engine-extension-tags VsyncPreWaveAdmissionGuard.)) #t) => #t)
          (check (pair? (telemetry-prometheus-lines EpistemicServingTelemetryCollector.)) => #t))))

    (verify-spec-in-test-suite! StdDomainsStillSlabSpec.)))
