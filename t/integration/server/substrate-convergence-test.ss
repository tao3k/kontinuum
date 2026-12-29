;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Substrate Actuator Convergence, Byte-DFA Auto-Spec
;;; Un-Throttling, Bilinear KBP Plane-0/Plane-1 Zero-ULP Parity,
;;; Non-Blocking Async HTTP Lane-B Distillation, and 5-Tier Serving
;;; Integration & Declarative `Std.Testing` Specification Suite.

(export live-substrate-convergence-test
        live-substrate-convergence-spec-test)

(import :std/test
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/substrate-wave-actuator
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
        :tao3k/kontinuum/server/http-plane/features/short-circuit/handler
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler
        :tao3k/kontinuum/server/http-plane/metrics-routes)

;; ============================================================================
;; Helpers: Deterministic Bilinear Q4_0 KBP Matrices & DFA Forced-Span Tables
;; ============================================================================

(def (%make-separated-kbp-decoder)
  ;; Row 2 dominates strongly on Plane-0 MSB (`margin > 2 * err`): 0 Plane-1 bytes!
  (let ((w-msb (f32vector
                 0.5 0.5 0.0 0.0   ;; row 0 -> 1.0
                 1.0 0.5 0.0 0.0   ;; row 1 -> 1.5
                 5.0 2.0 1.0 0.0   ;; row 2 -> 8.0 (clear winner!)
                 0.2 0.2 0.0 0.0)) ;; row 3 -> 0.4
        (w-lsb (f32vector
                 0.05 0.05 0.0 0.0
                 0.05 0.05 0.0 0.0
                 -0.05 0.0 0.0 0.0
                 0.05 0.05 0.0 0.0))
        (x     (f32vector 1.0 1.0 1.0 1.0))
        (vocab '#("alpha" "beta" "gamma" "delta")))
    (make-bilinear-kbp-progressive-decoder-iface w-msb w-lsb x 4 4 vocab 2560 2048)))

(def (%make-ambiguous-flip-kbp-decoder)
  ;; Plane-0 has row 0 slightly ahead (2.0 vs 1.9), but Plane-1 LSB flips to row 1 (2.0-0.2=1.8 vs 1.9+0.3=2.2)!
  (let ((w-msb (f32vector
                 2.0 0.0 0.0 0.0   ;; row 0 -> 2.00
                 1.9 0.0 0.0 0.0   ;; row 1 -> 1.90
                 0.5 0.0 0.0 0.0   ;; row 2 -> 0.50
                 0.1 0.0 0.0 0.0)) ;; row 3 -> 0.10
        (w-lsb (f32vector
                 -0.2 0.0 0.0 0.0  ;; row 0 full -> 1.80
                 0.3  0.0 0.0 0.0  ;; row 1 full -> 2.20 (TRUE 0-ULP WINNER!)
                 0.0  0.0 0.0 0.0
                 0.0  0.0 0.0 0.0))
        (x     (f32vector 1.0 1.0 1.0 1.0))
        (vocab '#("wrong_msb" "exact_lsb_winner" "other" "low")))
    (values (make-bilinear-kbp-progressive-decoder-iface w-msb w-lsb x 4 4 vocab 2560 2048)
            w-msb w-lsb x)))

(def (%make-json-tool-dfa-oracle (prefetch-q-cap : :fixnum := 16) (cold-per-tok : :fixnum := 4))
  (let ((ft (make-hash-table))
        (ct (make-hash-table)))
    ;; 8-token forced prefix: state 0 -> 1 -> ... -> 8 (stops at branching state 8)
    (hash-put! ft 0 (cons 10 1))
    (hash-put! ft 1 (cons 11 2))
    (hash-put! ft 2 (cons 12 3))
    (hash-put! ft 3 (cons 13 4))
    (hash-put! ft 4 (cons 14 5))
    (hash-put! ft 5 (cons 15 6))
    (hash-put! ft 6 (cons 16 7))
    (hash-put! ft 7 (cons 17 8))
    ;; Branching state 8 has closed-set of 3 legal tokens
    (hash-put! ct 8 '(20 21 22))
    (make-table-dfa-substrate-oracle-iface ft ct 0 999 prefetch-q-cap cold-per-tok)))

(def (%decode-test-tok (tid : :fixnum)) => :string
  (case tid
    ((10) "{\"tool\":\"")
    ((11) "edit")
    ((12) "\",\"ok\":")
    ((13) "true")
    ((14) ",\"v\":")
    ((15) "1")
    ((16) "}")
    ((17) "\n")
    ((0)  "alpha")
    ((1)  "beta")
    ((2)  "gamma")
    ((3)  "delta")
    (else (string-append "t" (number->string tid)))))

;; ============================================================================
;; Declarative `Std.Testing` POO Specification (`SubstrateEngine.`)
;; ============================================================================

(define-algorithm-spec SubstrateConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: SubstrateEngine.)
  (feature: 'live-substrate-convergence-kernel)

  (properties
    (property "bilinear-kbp-zero-ulp-parity-and-ple-cap-and-quint-refinement" (spec)
      (trials: 48)
      (seed: 20261209)
      ((s1 (gen-fixnum-range 1 7))
       (s2 (gen-fixnum-range 1 9))
       (s3 (gen-fixnum-range 1 8))
       (raw-f (gen-fixnum-range 1 16)))
      (let* ((w-msb (f32vector
                      (fl* 0.5 (fixnum->flonum s1)) 1.0 0.2 0.1
                      (fl* 0.4 (fixnum->flonum s2)) 0.8 0.3 0.2
                      (fl* 0.6 (fixnum->flonum s3)) 0.9 0.1 0.3
                      0.2 0.3 0.4 0.5))
             (w-lsb (f32vector
                      0.08 -0.04 0.02 0.01
                      -0.06 0.09 0.01 -0.02
                      0.05 0.03 -0.04 0.02
                      -0.02 0.02 0.01 0.01))
             (x     (f32vector 1.0 0.75 0.5 0.25))
             (vocab '#("r0" "r1" "r2" "r3")))
        (let-values (((ref-idx _ref-m _rr _rm)
                      (kbp-reference-full-argmax w-msb w-lsb x 4 4))
                     ((dec-if _dec-raw)
                      (make-bilinear-kbp-progressive-decoder-iface
                        w-msb w-lsb x 4 4 vocab 2560 2048)))
          (let* ((probe (using (d dec-if :- ProgressiveBitPlaneIface)
                          (d.eval-msb-plane! "pbt" 0 s1)))
                 (skip? (certify-msb-zero-ulp-skip?
                          (msb-plane-probe-top-logit probe)
                          (msb-plane-probe-runner-logit probe)
                          (msb-plane-probe-msb-err-bound probe)))
                 (got-idx
                  (if skip?
                    (msb-plane-probe-top-tok probe)
                    (let ((res (car (using (d dec-if :- ProgressiveBitPlaneIface)
                                      (d.upgrade-lsb-batch!
                                        (list (make-lsb-upgrade-request "pbt" 0 probe 1)))))))
                      (lsb-upgrade-result-final-tok (:- res lsb-upgrade-result)))))
                 (eff-f (compute-dfa-auto-spec-cap raw-f 16 16 4))
                 (trace (make-serving-convergence-trace-recorder-empty)))
            (record-serving-convergence-trace-event!
              trace (make-serving-convergence-trace-event 'admit-turn 'tier-idle 0 16 4 0 0 0 0 0 0 #t 0 1 #t))
            (record-serving-convergence-trace-event!
              trace (make-serving-convergence-trace-event
                      'serve-tier 'tier-4-kbp-progressive eff-f 16 4 0
                      (fx- (msb-plane-probe-top-logit probe) (msb-plane-probe-runner-logit probe))
                      (msb-plane-probe-msb-err-bound probe)
                      0 (if skip? 0 2048) 0 #t 1 0 #t))
            (let-values (((ref-ok? _rsn)
                          (verify-serving-convergence-refinement-trace (serving-convergence-trace-recorder-events trace))))
              (and (fx= got-idx ref-idx)
                   (fx<= (fx* eff-f 4) 16)
                   ref-ok?)))))))

  (complexity
    (law "live-substrate-tier-and-dfa-cap-is-O-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (cons (make-tier-selection-ctx #f #f #f (fxmodulo n 8) #t #f)
              (make-dfa-auto-spec-req #t 6 12 16 4)))
      (op: (pair _n)
        (let ((ctx (:- (car pair) tier-selection-ctx))
              (req (:- (cdr pair) dfa-auto-spec-req)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i 128)
              acc
              (begin
                (select-serving-tier-fast SubstrateEngine. KbpBitPlaneRegime. ctx)
                (admit-dfa-auto-spec-span?-fast SubstrateEngine. DfaForcedSpanRegime. req)
                (lp (fx+ i 1) (fx+ acc (compute-dfa-auto-spec-cap 10 12 16 4))))))))))

  (benchmarks
    (benchmark "live-substrate-tier-and-dfa-hotpath" (spec)
      (iters: 300)
      (warmup: 30)
      (samples: 3)
      (setup: ()
        (make-tier-selection-ctx #f #t #f 0 #f #f))
      (op: (ctx)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 32)
            acc
            (begin
              (select-serving-tier-fast
                SubstrateEngine. KbpBitPlaneRegime. (:- ctx tier-selection-ctx))
              (lp (fx+ i 1) (fx+ acc 1)))))))))

(define-algorithm-test-suite live-substrate-convergence-spec-test
  "Live Substrate Actuator, DFA Auto-Spec & 5-Tier Convergence `Std.Testing` Spec"
  SubstrateConvergenceSpec.)

;; ============================================================================
;; Main Integration & Adversarial Test Suite
;; ============================================================================

(def live-substrate-convergence-test
  (test-suite "Live Substrate Actuator, DFA Auto-Spec & 5-Tier Convergence"

    (test-case "1. Bilinear KBP Plane-0 / Lazy Plane-1 exact 0-ULP parity (skip & flip recovery)"
      (reset-substrate-telemetry!)
      ;; 1a. Separated matrix skips Plane-1 with 0 bytes read
      (let-values (((dec-if dec-raw) (%make-separated-kbp-decoder)))
        (let ((pr (using (d dec-if :- ProgressiveBitPlaneIface)
                    (d.eval-msb-plane! "sep-1" 0 1))))
          (check (msb-plane-probe-top-tok pr) => 2)
          (check (certify-msb-zero-ulp-skip?
                   (msb-plane-probe-top-logit pr)
                   (msb-plane-probe-runner-logit pr)
                   (msb-plane-probe-msb-err-bound pr))
                 => #t)
          (check (atomic-fxbox-ref (kbp-progressive-bitplane-decoder-plane1-upgrades-b dec-raw)
                                   (memory-order acquire))
                 => 0)
          (check (atomic-fxbox-ref (kbp-progressive-bitplane-decoder-plane0-recomp-b dec-raw)
                                   (memory-order acquire))
                 => 0)))
      ;; 1b. Ambiguous matrix triggers additive Plane-1 upgrade (0 Plane-0 recompute) & recovers flip!
      (let-values (((dec-if dec-raw)
                    (let-values (((w-msb w-lsb x)
                                  (values (f32vector 2.0 0.0 0.0 0.0 1.9 0.0 0.0 0.0 0.5 0.0 0.0 0.0 0.1 0.0 0.0 0.0)
                                          (f32vector -0.2 0.0 0.0 0.0 0.3 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0)
                                          (f32vector 1.0 1.0 1.0 1.0))))
                      (make-bilinear-kbp-progressive-decoder-iface
                        w-msb w-lsb x 4 4 '#("wrong_msb" "exact_lsb_winner" "other" "low") 2560 2048))))
        (let* ((pr (using (d dec-if :- ProgressiveBitPlaneIface)
                     (d.eval-msb-plane! "amb-1" 0 2)))
               (skip? (certify-msb-zero-ulp-skip?
                        (msb-plane-probe-top-logit pr)
                        (msb-plane-probe-runner-logit pr)
                        (msb-plane-probe-msb-err-bound pr))))
          (check (msb-plane-probe-top-tok pr) => 0)
          (check skip? => #f)
          (let* ((lres (car (using (d dec-if :- ProgressiveBitPlaneIface)
                              (d.upgrade-lsb-batch!
                                (list (make-lsb-upgrade-request "amb-1" 0 pr 1))))))
                 (lr (:- lres lsb-upgrade-result)))
            (check (lsb-upgrade-result-status lr) => 'ok)
            (check (lsb-upgrade-result-final-tok lr) => 1)
            (check (lsb-upgrade-result-final-text lr) => "exact_lsb_winner")
            (check (atomic-fxbox-ref (kbp-progressive-bitplane-decoder-plane0-recomp-b dec-raw)
                                     (memory-order acquire))
                   => 0)))))

    (test-case "2. Live Byte-DFA forced-span oracle, PLE chunk cap & Plane-2 CLOS-MOP fast path"
      (let-values (((ora-if _ora-raw) (%make-json-tool-dfa-oracle 16 4)))
        (let ((out (make-s32vector 16 0)))
          ;; First chunk capped at floor(16/4) = 4 tokens
          (let ((k1 (using (o ora-if :- SpanOracleIface)
                      (o.probe-forced-span! 0 out 12))))
            (check k1 => 4)
            (check (s32vector-ref out 0) => 10)
            (check (s32vector-ref out 3) => 13))
          ;; Second chunk drains remaining 4 forced tokens (14..17) up to branching state 8
          (let ((k2 (using (o ora-if :- SpanOracleIface)
                      (o.probe-forced-span! 13 out 12))))
            (check k2 => 4)
            (check (s32vector-ref out 0) => 14)
            (check (s32vector-ref out 3) => 17))
          ;; State 8 is a 3-way closed set
          (let ((deg (using (o ora-if :- SpanOracleIface)
                       (o.probe-closed-set! 17 out 12))))
            (check deg => 3)
            (check (s32vector-ref out 0) => 20))
          ;; Plane-2 lock-free CLOS-MOP fast path checks
          (check (admit-dfa-auto-spec-span?-fast
                   SubstrateEngine. DfaForcedSpanRegime.
                   (make-dfa-auto-spec-req #t 8 12 16 4))
                 => #t)
          (check (admit-dfa-auto-spec-span?-fast
                   SubstrateEngine. DfaForcedSpanRegime.
                   (make-dfa-auto-spec-req #f 8 12 16 4))
                 => #f))))

    (test-case "3. Unified substrate-wave-actuator implements WaveActuatorIface + BatchedWaveActuatorIface"
      (let-values (((dec-if dec-raw) (%make-separated-kbp-decoder)))
        (let-values (((w-if b-if _act-raw)
                      (make-substrate-wave-actuator-ifaces
                        dec-if dec-raw #f (mcde-store-create 32 16 50 45 65536) #f #f 999 4)))
          (let ((r1 (using (w w-if :- WaveActuatorIface)
                      (w.exec-coalesced-wave! (make-s32vector 1 0) 0 (make-s32vector 2 10) 2 #t))))
            (check (vector-ref r1 0) => 2)
            (check (vector-ref r1 1) => 2)
            (check (vector-ref r1 4) => 2560))
          (let ((rb (using (b b-if :- BatchedWaveActuatorIface)
                      (b.exec-batched-mcone-wave!
                        (s32vector 0 1 2)
                        (vector (make-s32vector 1 0) (make-s32vector 1 0) (make-s32vector 1 0))
                        (s32vector 0 0 0)
                        (vector (make-s32vector 1 0) (make-s32vector 1 0) (make-s32vector 1 0))
                        (s32vector 0 0 0)
                        (s64vector 1 2 4)
                        3
                        (vector #t #t #t)))))
            (check (vector-length (:- (vector-ref rb 0) :vector)) => 3)
            (check (vector-ref rb 1) => 2560)
            (check (vector-ref rb 2) => 3)
            (check (vector-ref rb 3) => 3)))))

    (test-case "4. Supervised 5-Tier serving-convergence-supervisor (Tier 4 -> Tier 3 -> Tier 1 -> Tier 0)"
      (reset-serving-convergence-telemetry!)
      (let ((sup (start-serving-convergence-supervisor!)))
        (unwind-protect
          (let-values (((dec-if dec-raw) (%make-separated-kbp-decoder)))
            (let-values (((w-if b-if _act-raw)
                          (make-substrate-wave-actuator-ifaces
                            dec-if dec-raw #f #f #f #f 999 1)))
              ;; 4a. Tier 4: Cold novelty -> KBP progressive Plane-0 skip
              (let-values (((em4 raw4) (make-sync-buffer-span-emitter-iface)))
                (let ((rc4 (serve-serving-convergence-turn!
                             sup
                             (make-serving-convergence-turn-request
                               "t4-1" "qwen-test" #t "Explain quantum topology"
                               'cold-novelty 1 #t #t 2 em4 #f #f dec-if w-if b-if
                               %decode-test-tok '(999) (s64vector 64 100 100 1) 20000000 #f))))
                  (check (serving-convergence-turn-receipt-tier-served rc4) => 'tier-4-kbp-progressive)
                  (check (serving-convergence-turn-receipt-kbp-plane1-skipped? rc4) => #t)
                  (check (serving-convergence-turn-receipt-plane0-recomp-ops rc4) => 0)
                  (check (serving-convergence-turn-receipt-done-emitted-count rc4) => 1)
                  (check (serving-convergence-turn-receipt-refinement-ok? rc4) => #t)
                  (check (sync-buffer-emitter-done-count raw4) => 1)))
              ;; 4b. Tier 3: DFA forced-span -> jumps deterministic JSON tool-call prefix
              (let-values (((ora-if _ora-raw) (%make-json-tool-dfa-oracle 16 4))
                           ((em3 raw3) (make-sync-buffer-span-emitter-iface)))
                (let ((rc3 (serve-serving-convergence-turn!
                             sup
                             (make-serving-convergence-turn-request
                               "t3-1" "qwen-test" #t "Call edit tool now"
                               'tool-call 2 #t #f 6 em3 ora-if #f dec-if w-if b-if
                               %decode-test-tok '(999) (s64vector 64 100 100 1) 20000000 #f))))
                  (check (serving-convergence-turn-receipt-tier-served rc3) => 'tier-3-dfa-span-first)
                  (check (fx>= (serving-convergence-turn-receipt-dfa-forced-tokens rc3) 4) => #t)
                  (check (serving-convergence-turn-receipt-done-emitted-count rc3) => 1)
                  (check (serving-convergence-turn-receipt-refinement-ok? rc3) => #t)
                  (check (sync-buffer-emitter-done-count raw3) => 1)))
              ;; 4b2. Tier 2: Partial symbolic fast-weight -> Wave E Space-Like M-Cone Batched Hole-Fill!
              (let-values (((lits2 slots2) (compile-fastweight-pattern "patch {{VAR:fn:ident}} body")))
                (bitplane-fw-supervisor-distill-rule!
                  (serving-convergence-supervisor-bitplane-fw-sup sup)
                  (make-symbolic-fast-weight-rule
                    "partial-mcone-1" 'coding-edit lits2 slots2
                    "(def ({{BIND:fn}}) {{HOLE:body:identifier}})"
                    -1 10 20 1 2 1 (make-atomic-fxbox 0))
                  10 20 #t))
              (let-values (((em2 raw2) (make-sync-buffer-span-emitter-iface)))
                (let ((rc2 (serve-serving-convergence-turn!
                             sup
                             (make-serving-convergence-turn-request
                               "t2-1" "qwen-test" #t "patch foo_handler body"
                               'coding-edit 2 #t #f 8 em2 #f #f dec-if w-if b-if
                               %decode-test-tok '(999) (s64vector 64 100 100 1) 20000000 #f))))
                  (check (serving-convergence-turn-receipt-tier-served rc2) => 'tier-2-fastweight-mcone)
                  (check (serving-convergence-turn-receipt-output-text rc2) => "(def (foo_handler) gamma)")
                  (check (serving-convergence-turn-receipt-done-emitted-count rc2) => 1)
                  (check (serving-convergence-turn-receipt-refinement-ok? rc2) => #t)
                  (check (sync-buffer-emitter-done-count raw2) => 1)))
              ;; 4c. Tier 1: Promote complete symbolic fast-weight via async Lane-B, then hit brand-new prompt with 0 GPU waves!
              (let ((br (serving-convergence-supervisor-bridge sup)))
                (let-values (((wep pep rep) (epistemic-bridge-epochs br)))
                  (check (serving-convergence-observe-completion-async!
                           sup 'coding-edit
                           "Rename handler alpha_fn in src/alpha.ss"
                           "(define (alpha_fn) \"src/alpha.ss\")"
                           4 wep pep rep)
                         => #t)
                  (check (serving-convergence-observe-completion-async!
                           sup 'coding-edit
                           "Rename handler beta_fn in src/beta.ss"
                           "(define (beta_fn) \"src/beta.ss\")"
                           4 wep pep rep)
                         => #t)
                  (let ((fl (serving-convergence-flush-lane-b! sup)))
                    (check (cdr (assq 'admitted fl)) => 1)
                    (check (cdr (assq 'stale-rejected fl)) => 0))))
              (let-values (((em1 raw1) (make-sync-buffer-span-emitter-iface)))
                (let ((rc1 (serve-serving-convergence-turn!
                             sup
                             (make-serving-convergence-turn-request
                               "t1-1" "qwen-test" #t
                               "Rename handler gamma_fn in src/gamma.ss"
                               'coding-edit 4 #t #f 16 em1 #f #f dec-if w-if b-if
                               %decode-test-tok '(999) (s64vector 64 100 100 1) 20000000 #f))))
                  (check (serving-convergence-turn-receipt-tier-served rc1) => 'tier-1-fastweight-full)
                  (check (serving-convergence-turn-receipt-output-text rc1) => "(define (gamma_fn) \"src/gamma.ss\")")
                  (check (serving-convergence-turn-receipt-gpu-waves rc1) => 0)
                  (check (serving-convergence-turn-receipt-dram-bytes-read rc1) => 0)
                  (check (serving-convergence-turn-receipt-done-emitted-count rc1) => 1)
                  (check (sync-buffer-emitter-done-count raw1) => 1)))
              ;; 4d. Tier 0: Exact L0 short-circuit via bridge
              (let* ((br (serving-convergence-supervisor-bridge sup))
                     (p0 "Exact cached health query")
                     (h0 (epistemic-string-hash-unboxed p0)))
                (epistemic-install-short-circuit!
                  br h0 0 8 (lambda (_c) "EXACT_L0_ANSWER") 777 777)
                (let-values (((em0 raw0) (make-sync-buffer-span-emitter-iface)))
                  (let ((rc0 (serve-serving-convergence-turn!
                               sup
                               (make-serving-convergence-turn-request
                                 "t0-1" "qwen-test" #t p0 'coding-edit 8 #t #f 16
                                 em0 #f #f dec-if w-if b-if %decode-test-tok '(999)
                                 (s64vector 64 100 100 1) 20000000 #f))))
                    (check (serving-convergence-turn-receipt-tier-served rc0) => 'tier-0-l0-exact)
                    (check (serving-convergence-turn-receipt-output-text rc0) => "EXACT_L0_ANSWER")
                    (check (serving-convergence-turn-receipt-gpu-waves rc0) => 0)
                    (check (serving-convergence-turn-receipt-dram-bytes-read rc0) => 0)
                    (check (sync-buffer-emitter-done-count raw0) => 1))))))
          (stop-serving-convergence-supervisor! sup))))

    (test-case "5. End-to-end HTTP `make-epistemic-l2-distill-callback` -> Lane-B auto-distills unseen prompt!"
      (reset-default-http-serving-convergence-supervisor!)
      (reset-default-http-bitplane-fw-supervisor!)
      (reset-default-epistemic-bridge!)
      (unwind-protect
        (let* ((sup (default-http-serving-convergence-supervisor))
               (br  (serving-convergence-supervisor-bridge sup))
               (obj1 (hash ("fact_ids" '("fact/service-refactor"))
                           ("messages" (list (hash ("role" "user") ("content" "```scheme\n(def a 1)\n```"))))))
               (cb1 (make-epistemic-l2-distill-callback
                      "Refactor module alpha_mod in lib/alpha.ss" "" 0.0 1 #f obj1 br))
               (cb2 (make-epistemic-l2-distill-callback
                      "Refactor module beta_mod in lib/beta.ss" "" 0.0 1 #f obj1 br)))
          (check (procedure? cb1) => #t)
          (check (procedure? cb2) => #t)
          ;; Fire real HTTP completion callbacks
          (cb1 'stop "(export alpha_mod) ;; lib/alpha.ss")
          (cb2 'stop "(export beta_mod) ;; lib/beta.ss")
          (let ((fl (serving-convergence-flush-lane-b! sup)))
            (check (fx>= (cdr (assq 'admitted fl)) 1) => #t))
          ;; Brand-new unseen prompt matches immediately with 0 GPU waves!
          (let ((hit (try-match-openai-symbolic-fastweight
                       "Refactor module omega_mod in lib/omega.ss")))
            (check (fastweight-match-result? hit) => #t)
            (check (fastweight-match-result-instantiated-text (:- hit fastweight-match-result))
                   => "(export omega_mod) ;; lib/omega.ss"))
          ;; Case 7 inline: Direct `epistemic-on-fact-mutation!` synchronously evicts fast-weight!
          (epistemic-on-fact-mutation! br "fact/service-refactor" #f)
          (check (try-match-openai-symbolic-fastweight
                   "Refactor module omega_mod in lib/omega.ss")
                 => #f))
        (begin
          (reset-default-http-serving-convergence-supervisor!)
          (reset-default-http-bitplane-fw-supervisor!)
          (reset-default-epistemic-bridge!))))

    (test-case "6. Adversarial mid-flight fact mutation rejects stale HTTP Lane-B observation (zero poisoning)"
      (reset-default-http-serving-convergence-supervisor!)
      (reset-default-http-bitplane-fw-supervisor!)
      (reset-default-epistemic-bridge!)
      (unwind-protect
        (let* ((sup (default-http-serving-convergence-supervisor))
               (br  (serving-convergence-supervisor-bridge sup))
               (obj (hash ("fact_ids" '("fact/stale-guard"))))
               ;; Dispatch callbacks at epoch E
               (cb1 (make-epistemic-l2-distill-callback
                      "Patch widget foo_w in ui/foo.ss" "" 0.0 1 #f obj br))
               (cb2 (make-epistemic-l2-distill-callback
                      "Patch widget bar_w in ui/bar.ss" "" 0.0 1 #f obj br)))
          ;; Mid-flight fact mutation advances worldEpoch E -> E+1 BEFORE completions arrive!
          (epistemic-on-fact-mutation! br "fact/stale-guard" #f)
          (cb1 'stop "(patch foo_w \"ui/foo.ss\")")
          (cb2 'stop "(patch bar_w \"ui/bar.ss\")")
          (let ((fl (serving-convergence-flush-lane-b! sup)))
            (check (cdr (assq 'admitted fl)) => 0)
            (check (cdr (assq 'stale-rejected fl)) => 2))
          (check (try-match-openai-symbolic-fastweight "Patch widget baz_w in ui/baz.ss") => #f))
        (begin
          (reset-default-http-serving-convergence-supervisor!)
          (reset-default-http-bitplane-fw-supervisor!)
          (reset-default-epistemic-bridge!))))

    (test-case "7. Unified 19-collector Prometheus telemetry & Quint refinement mutant rejection"
      (let ((lines (build-std-telemetry-prometheus-metrics)))
        (check (fx> (length lines) 490) => #t)
        (check (pair? (filter (lambda (ln) (string-contains ln "live_substrate_")) lines)) => #t)
        (check (pair? (filter (lambda (ln) (string-contains ln "serving_conv_")) lines)) => #t))
      ;; Adversarial refinement mutant rejections
      (let-values (((ok1 r1)
                    (verify-serving-convergence-refinement-trace
                      (list (make-serving-convergence-trace-event 'admit-turn 'tier-idle 0 16 4 0 0 0 0 0 0 #t 0 1 #t)
                            (make-serving-convergence-trace-event 'serve-tier 'tier-4-kbp-progressive 0 16 4 0 30 10 1 0 0 #t 1 0 #t)))))
        (check ok1 => #f)
        (check r1 => 'inv-kbp-zero-plane0-recompute-violated))
      (let-values (((ok2 r2)
                    (verify-serving-convergence-refinement-trace
                      (list (make-serving-convergence-trace-event 'admit-turn 'tier-idle 0 16 4 0 0 0 0 0 0 #t 0 1 #t)
                            (make-serving-convergence-trace-event 'serve-tier 'tier-4-kbp-progressive 0 16 4 0 30 10 0 4096 0 #t 1 0 #t)))))
        (check ok2 => #f)
        (check r2 => 'inv-kbp-zero-plane1-when-separated-violated))
      (let-values (((ok3 r3)
                    (verify-serving-convergence-refinement-trace
                      (list (make-serving-convergence-trace-event 'admit-turn 'tier-idle 0 16 4 0 0 0 0 0 0 #t 0 1 #t)
                            (make-serving-convergence-trace-event 'serve-tier 'tier-3-dfa-span-first 8 16 4 0 0 0 0 0 0 #t 1 0 #t)))))
        (check ok3 => #f)
        (check r3 => 'inv-dfa-ple-queue-safe-violated))
      (let-values (((ok4 r4)
                    (verify-serving-convergence-refinement-trace
                      (list (make-serving-convergence-trace-event 'admit-turn 'tier-idle 0 16 4 0 0 0 0 0 0 #t 0 1 #t)
                            (make-serving-convergence-trace-event 'serve-tier 'tier-1-fastweight-full 0 16 4 0 0 0 0 0 5 #t 1 0 #t)))))
        (check ok4 => #f)
        (check r4 => 'inv-lane-b-zero-stall-violated)))

    (test-case "8. Zero-GC 4000-op Plane-2 lock-free hot path verification"
      (let ((ctx (make-tier-selection-ctx #f #t #f 4 #t #f))
            (req (make-dfa-auto-spec-req #t 8 12 16 4)))
        (##gc)
        (let ((gc0 (f64vector-ref (##process-statistics) 6)))
          (let lp ((i 0) (hits 0))
            (if (fx>= i 4000)
              (let ((gc1 (f64vector-ref (##process-statistics) 6)))
                (check hits => 4000)
                (check (fl= gc1 gc0) => #t))
              (begin
                (admit-dfa-auto-spec-span?-fast SubstrateEngine. DfaForcedSpanRegime. req)
                (compute-dfa-auto-spec-cap 10 12 16 4)
                (lp (fx+ i 1)
                    (if (eq? (select-serving-tier-fast
                               SubstrateEngine. KbpBitPlaneRegime. ctx)
                             'tier-1-fastweight-full)
                      (fx+ hits 1) hits))))))))

    (test-case "9. Zero-GC linear-park-effect-handler, clean aborted-dred refinement & NCPU sharding"
      ;; 9a. `linear-park-effect-handler` executes 2000 parked continuations with 0 STW GC,
      ;;     fail-closed uncloneability, and zero-TOCTOU dirty rejection!
      (let* ((creg (make-parked-continuation-registry))
             (tbl  (make-effect-handler-table
                     (cons 'park-op
                           (make-linear-park-effect-handler
                             (lambda (v ek)
                               (if (eq? v 'test-clone)
                                 (let ((c (try-clone-effect-k! ek)))
                                   (abort-effect-k! ek)
                                   c)
                                 (if (eq? v 'test-dirty)
                                   (begin
                                     (invalidate-effect-k! ek)
                                     (let ((r (resume-effect-k! ek 'never)))
                                       (abort-effect-k! ek)
                                       r))
                                   (resume-effect-k! ek (fx+ (:- v :fixnum) 1))))))))))
        (with-continuation-registry creg
          (lambda ()
            (with-effect-handlers tbl
              (lambda ()
                (check (perform! 'park-op 'test-clone) => 'uncloneable-resource)
                (check (perform! 'park-op 'test-dirty) => 'invalidated)
                (##gc)
                (let ((gc0 (f64vector-ref (##process-statistics) 6)))
                  (let lp ((i 0) (acc 0))
                    (if (fx>= i 2000)
                      (let ((gc1 (f64vector-ref (##process-statistics) 6)))
                        (check acc => 2000)
                        (check (fl= gc1 gc0) => #t))
                      (lp (fx+ i 1) (fx+ acc (fx- (:- (perform! 'park-op i) :fixnum) i))))))))))
        (check (registry-live-count creg) => 0))
      ;; 9b. First-class `'abort-dred` refinement accept & mutant rejection
      (let-values (((ok-ab r-ab)
                    (verify-serving-convergence-refinement-trace
                      (list (make-serving-convergence-trace-event 'admit-turn 'tier-idle 0 16 4 0 0 0 0 0 0 #t 0 1 #t)
                            (make-serving-convergence-trace-event 'abort-dred 'tier-4-kbp-progressive 0 16 4 0 5 10 0 0 0 #t 0 0 #t)))))
        (check ok-ab => #t)
        (check r-ab => 'refinement-ok))
      (let-values (((ok-mut r-mut)
                    (verify-serving-convergence-refinement-trace
                      (list (make-serving-convergence-trace-event 'admit-turn 'tier-idle 0 16 4 0 0 0 0 0 0 #t 0 1 #t)
                            (make-serving-convergence-trace-event 'abort-dred 'tier-4-kbp-progressive 0 16 4 0 5 10 0 0 0 #t 1 0 #t)))))
        (check ok-mut => #f)
        (check r-mut => 'inv-aborted-dred-done-nonzero-violated))
      ;; 9c. Dynamic hardware-core coordinator sharding (`nshards == adaptive serving mesh shards`)
      (let-values (((exp-shards _nlb _hw) (resolve-adaptive-serving-mesh-shards)))
        (let ((sup (start-serving-convergence-supervisor!)))
          (unwind-protect
            (check (serving-convergence-supervisor-shard-count sup)
                   => exp-shards)
            (stop-serving-convergence-supervisor! sup)))))))
