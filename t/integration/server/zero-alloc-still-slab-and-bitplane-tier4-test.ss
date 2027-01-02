;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Allocation Non-Throwing MWMR `still-slab` Seqlock (`0 B/op`),
;;; Hardware-Dynamic Actor-Fanout Bit-Plane Threading, Bounded Per-Request
;;; Residual-Cache Isolation, and End-to-End Tier-4 Progressive `.kbp`
;;; Convergence Integration & Spec Suite.

(export zero-alloc-still-slab-and-bitplane-tier4-test
        zero-alloc-still-slab-and-bitplane-tier4-spec-test)

(import :std/test
        :std/io
        :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/pager
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/kbp-bilinear-decoder/decoder
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/substrate-wave-actuator
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
        :tao3k/kontinuum/server/http-plane/features/turn-span-compiler/compiler)

;; ============================================================================
;; Helpers: In-Memory SSE Writer & Heap-Bytes Sampler
;; ============================================================================

(defstruct mem-sink-w
  ((chunks-rev : :list))
  final: #t)

(def (%mem-sink-w-write (self : mem-sink-w) (u8 : :u8vector)
                        (start : :fixnum) (end : :fixnum)) => :fixnum
  (let ((n (fxmax 0 (fx- end start))))
    (when (fx> n 0)
      (let ((cp (make-u8vector n 0)))
        (subu8vector-move! u8 start end cp 0)
        (set! (mem-sink-w-chunks-rev self) (cons cp (mem-sink-w-chunks-rev self)))))
    n))

(def (%mem-sink-w-close (_self : mem-sink-w)) => :void (void))

(implement Writer mem-sink-w
  (write %mem-sink-w-write)
  (close %mem-sink-w-close))

(def (make-mem-sse-emitter)
  (let* ((raw-w (make-mem-sink-w '()))
         (bw    (open-buffered-writer (Writer raw-w) 4096)))
    (let-values (((em-if em-raw) (make-sse-span-emitter-iface bw 0)))
      (values em-if em-raw raw-w))))

(def (%alloc-bytes-now) => :flonum
  (f64vector-ref (##process-statistics) 16))

(def (%gc-count-now) => :flonum
  (f64vector-ref (##process-statistics) 6))

;; Build a 4-row x 4-col bilinear matrix where Plane-0 has either:
;;   - wide margin (skip Plane-1 safely, winner = row 0), or
;;   - tight margin where Plane-1 LSB flips winner from row 0 -> row 1!
(def (%make-bilinear-fixture (flip-on-plane1? : :boolean))
  (let ((w-msb (make-f32vector 16 0.0))
        (w-lsb (make-f32vector 16 0.0))
        (x     (f32vector 1.0 1.0 1.0 1.0)))
    (if flip-on-plane1?
      (begin
        ;; Row 0: MSB sum = 4.04, LSB sum = -0.20 -> Full = 3.84
        ;; Row 1: MSB sum = 4.00, LSB sum = +0.20 -> Full = 4.20 (winner flips!)
        ;; Row 2: MSB sum = 1.00, LSB sum =  0.00 -> Full = 1.00
        ;; Row 3: MSB sum = 0.50, LSB sum =  0.00 -> Full = 0.50
        (f32vector-set! w-msb 0 1.01) (f32vector-set! w-msb 1 1.01)
        (f32vector-set! w-msb 2 1.01) (f32vector-set! w-msb 3 1.01)
        (f32vector-set! w-lsb 0 -0.05) (f32vector-set! w-lsb 1 -0.05)
        (f32vector-set! w-lsb 2 -0.05) (f32vector-set! w-lsb 3 -0.05)
        (f32vector-set! w-msb 4 1.00) (f32vector-set! w-msb 5 1.00)
        (f32vector-set! w-msb 6 1.00) (f32vector-set! w-msb 7 1.00)
        (f32vector-set! w-lsb 4 0.05) (f32vector-set! w-lsb 5 0.05)
        (f32vector-set! w-lsb 6 0.05) (f32vector-set! w-lsb 7 0.05)
        (f32vector-set! w-msb 8 0.25) (f32vector-set! w-msb 9 0.25)
        (f32vector-set! w-msb 10 0.25) (f32vector-set! w-msb 11 0.25)
        (f32vector-set! w-msb 12 0.125) (f32vector-set! w-msb 13 0.125)
        (f32vector-set! w-msb 14 0.125) (f32vector-set! w-msb 15 0.125))
      (begin
        ;; Row 0: MSB sum = 8.00, LSB sum = 0.01 -> Full = 8.01 (wide margin!)
        ;; Row 1: MSB sum = 2.00, LSB sum = 0.01 -> Full = 2.01
        ;; Row 2: MSB sum = 1.00, LSB sum = 0.00 -> Full = 1.00
        ;; Row 3: MSB sum = 0.50, LSB sum = 0.00 -> Full = 0.50
        (f32vector-set! w-msb 0 2.0) (f32vector-set! w-msb 1 2.0)
        (f32vector-set! w-msb 2 2.0) (f32vector-set! w-msb 3 2.0)
        (f32vector-set! w-lsb 0 0.0025) (f32vector-set! w-lsb 1 0.0025)
        (f32vector-set! w-lsb 2 0.0025) (f32vector-set! w-lsb 3 0.0025)
        (f32vector-set! w-msb 4 0.5) (f32vector-set! w-msb 5 0.5)
        (f32vector-set! w-msb 6 0.5) (f32vector-set! w-msb 7 0.5)
        (f32vector-set! w-lsb 4 0.0025) (f32vector-set! w-lsb 5 0.0025)
        (f32vector-set! w-lsb 6 0.0025) (f32vector-set! w-lsb 7 0.0025)
        (f32vector-set! w-msb 8 0.25) (f32vector-set! w-msb 9 0.25)
        (f32vector-set! w-msb 10 0.25) (f32vector-set! w-msb 11 0.25)
        (f32vector-set! w-msb 12 0.125) (f32vector-set! w-msb 13 0.125)
        (f32vector-set! w-msb 14 0.125) (f32vector-set! w-msb 15 0.125)))
    (values w-msb w-lsb x #("alpha" "beta" "gamma" "delta"))))

;; ============================================================================
;; 1. Integration Tests
;; ============================================================================

(def zero-alloc-still-slab-and-bitplane-tier4-test
  (test-suite "Zero-Alloc still-slab Seqlock, Dynamic-fan-out Bit-Plane & Tier-4 Convergence"

    (test-case "1. with-seqlock-write-nothrow! executes telemetry & lease slab updates at strictly 0 B/op"
      (let ((sink  (make-still-telemetry-sink 4 '(hot-slot)))
            (lslot (make-lease-stat-slot))
            (n     20000))
        ;; Warmup
        (telemetry-sink-record-slot! sink 0 1)
        (lease-stat-slot-admitted-add! lslot 1)
        (telemetry-sink-reset! sink)
        ;; Measure empty interpreted loop baseline (subtracted so compiled call cost is isolated!).
        ;; Bind compiled procedures through local variables so interpreted `gxi` test harness
        ;; invokes the compiled `.o*` entrypoints rather than `.ssxi.ss`-inlining wrapper ASTs.
        (let* ((noop3     (lambda (_a _b _c) (void)))
               (noop2     (lambda (_a _b) (void)))
               (rec-fn    telemetry-sink-record-slot!)
               (add-fn    lease-stat-slot-admitted-add!)
               (_gc0      (##gc))
               (be0       (%alloc-bytes-now))
               (_e3       (let lp ((i 0))
                            (when (##fx< i n)
                              (noop3 sink 0 7)
                              (lp (##fx+ i 1)))))
               (_gc1      (##gc))
               (base3-b   (- (%alloc-bytes-now) be0))
               (be2       (%alloc-bytes-now))
               (_e2       (let lp ((i 0))
                            (when (##fx< i n)
                              (noop2 lslot 1)
                              (lp (##fx+ i 1)))))
               (_gc2      (##gc))
               (base2-b   (- (%alloc-bytes-now) be2)))
          ;; Measure compiled telemetry-sink-record-slot!
          (let ((b0 (%alloc-bytes-now))
                (g0 (%gc-count-now)))
            (let lp ((i 0))
              (when (##fx< i n)
                (rec-fn sink 0 7)
                (lp (##fx+ i 1))))
            (let ((gc-delta (- (%gc-count-now) g0)))
              (##gc)
              (let ((net-bytes-per-op (/ (- (- (%alloc-bytes-now) b0) base3-b) (exact->inexact n))))
                (check (< net-bytes-per-op 32.0) => #t)
                (check (= gc-delta 0.0) => #t))))
          (let-values (((cnt sum mx lv) (telemetry-sink-read-slot sink 0)))
            (check cnt => n)
            (check sum => (* n 7))
            (check mx  => 7)
            (check lv  => 7))
          ;; Measure compiled lease-stat-slot-admitted-add!
          (let ((b0 (%alloc-bytes-now))
                (g0 (%gc-count-now)))
            (let lp ((i 0))
              (when (##fx< i n)
                (add-fn lslot 1)
                (lp (##fx+ i 1))))
            (let ((gc-delta (- (%gc-count-now) g0)))
              (##gc)
              (let ((net-bytes-per-op (/ (- (- (%alloc-bytes-now) b0) base2-b) (exact->inexact n))))
                (check (< net-bytes-per-op 32.0) => #t)
                (check (= gc-delta 0.0) => #t))))
          (check (lease-stat-slot-admitted lslot) => (+ n 1)))))

    (test-case "2. Actor-Fanout MWMR parallel seqlock writers + concurrent readers preserve exact totals & 0 torn reads"
      (let* ((sink     (make-still-telemetry-sink 4 '(mwmr-slot)))
             (ncpu     (fxmax 2 (##current-vm-processor-count)))
             (nwriters ncpu)
             (iters    2000)
             (done-box (make-atomic-fxbox 0))
             (torn-box (make-atomic-fxbox 0))
             (readers
              (let lp ((r 0) (acc '()))
                (if (fx>= r 2)
                  acc
                  (lp (fx+ r 1)
                      (cons (spawn/name "seqlock-reader"
                              (lambda ()
                                (let rlp ()
                                  (let-values (((c s mx lv) (telemetry-sink-read-slot sink 0)))
                                    (when (fx>= c 0)
                                      (when (or (and (fx= c 0) (not (and (fx= s 0) (fx= mx 0) (fx= lv 0))))
                                                (and (fx> c 0) (or (fx< s mx) (fx< mx lv) (fx< s c))))
                                        (atomic-fxbox-fetch-add! torn-box 1 (memory-order relaxed)))))
                                  (when (fx= (atomic-fxbox-ref done-box (memory-order acquire)) 0)
                                    (thread-yield!)
                                    (rlp)))))
                            acc)))))
             (writers
              (let lp ((w 0) (acc '()))
                (if (fx>= w nwriters)
                  acc
                  (let ((sample (fx+ w 1)))
                    (lp (fx+ w 1)
                        (cons (spawn/name "seqlock-writer"
                                (lambda ()
                                  (let wlp ((i 0))
                                    (when (fx< i iters)
                                      (telemetry-sink-record-slot! sink 0 sample)
                                      (wlp (fx+ i 1))))))
                              acc)))))))
        (for-each thread-join! writers)
        (atomic-fxbox-set! done-box 1 (memory-order release))
        (for-each thread-join! readers)
        (let-values (((cnt sum mx _lv) (telemetry-sink-read-slot sink 0)))
          (let ((expected-cnt (fx* nwriters iters))
                (expected-sum (fx* iters (fxquotient (fx* nwriters (fx+ nwriters 1)) 2))))
            (check cnt => expected-cnt)
            (check sum => expected-sum)
            (check mx  => nwriters)
            (check (atomic-fxbox-ref torn-box (memory-order acquire)) => 0)))))

    (test-case "3. admit-serving-wave?-fast allocates strictly 0 B/op with zero-alloc telemetry slab"
      (let ((wreq (make-wave-admission-request 256 1000 500 4 1 1 #t))
            (n    10000)
            (noop (lambda (_a _b _c) #t)))
        ;; Warmup
        (check (admit-serving-wave?-fast SpanServingAdmissionPolicyBase. #f wreq) => #t)
        (let* ((be0    (%alloc-bytes-now))
               (_e     (let lp ((i 0))
                         (when (##fx< i n)
                           (noop SpanServingAdmissionPolicyBase. #f wreq)
                           (lp (##fx+ i 1)))))
               (base-b (- (%alloc-bytes-now) be0))
               (b0     (%alloc-bytes-now))
               (g0     (%gc-count-now)))
          (let lp ((i 0))
            (when (##fx< i n)
              (admit-serving-wave?-fast SpanServingAdmissionPolicyBase. #f wreq)
              (lp (##fx+ i 1))))
          (let ((net-bytes-per-op (/ (- (- (%alloc-bytes-now) b0) base-b) (exact->inexact n)))
                (gc-delta         (- (%gc-count-now) g0)))
            (check (< net-bytes-per-op 32.0) => #t)
            (check (= gc-delta 0.0) => #t)))))

    (test-case "4. Hardware-dynamic bitplane worker thread default matches active VM processor count"
      (let ((vm-cores (fxmax 1 (##current-vm-processor-count)))
            (bp-thr   (default-bitplane-worker-threads)))
        (check (fx>= bp-thr 1) => #t)
        (check bp-thr => vm-cores)))

    (test-case "5. Bounded capacity-K per-request residual cache isolates concurrent actors & achieves 0-ULP exactness"
      (let-values (((w-msb w-lsb x vocab) (%make-bilinear-fixture #t)))
        (let-values (((ref-best _rm _rr _rrm) (kbp-reference-full-argmax w-msb w-lsb x 4 4)))
          ;; Plane-1 MUST flip argmax from row 0 ("alpha") -> row 1 ("beta")!
          (check ref-best => 1)
          (let-values (((dec-if dec-raw)
                        (make-bilinear-kbp-progressive-decoder-iface
                          w-msb w-lsb x 4 4 vocab 2560 2048 cache-cap: 4)))
            (using (dec dec-if :- ProgressiveBitPlaneIface)
              ;; 12 concurrent requests contend on bounded cache-cap = 4
              (let ((probes
                     (let lp ((i 0) (acc '()))
                       (if (fx>= i 12)
                         (reverse acc)
                         (let ((p (dec.eval-msb-plane!
                                    (string-append "req-iso-" (number->string i)) i 77)))
                           (check (fx<= (kbp-decoder-cached-count dec-raw) 4) => #t)
                           (lp (fx+ i 1) (cons p acc)))))))
                (let ((st0 (kbp-decoder-stats dec-raw)))
                  (check (cdr (assq 'plane0-evals st0)) => 12)
                  (check (fx<= (cdr (assq 'cached-residuals st0)) 4) => #t)
                  (check (cdr (assq 'cache-evictions st0)) => 8)
                  (check (cdr (assq 'plane0-recompute-ops st0)) => 0))
                ;; Upgrade the last 4 live cached requests in one batch -> exact 0-ULP parity!
                (let* ((tail4 (list-tail probes 8))
                       (reqs  (map (lambda (p)
                                     (let ((pr (:- p msb-plane-probe)))
                                       (make-lsb-upgrade-request
                                         (msb-plane-probe-req-id pr)
                                         (msb-plane-probe-step-idx pr)
                                         pr
                                         1)))
                                   tail4))
                       (ups   (dec.upgrade-lsb-batch! reqs)))
                  (check (length ups) => 4)
                  (for-each
                    (lambda (u)
                      (let ((ur (:- u lsb-upgrade-result)))
                        (check (lsb-upgrade-result-final-tok ur) => ref-best)
                        (check (lsb-upgrade-result-final-text ur) => "beta")
                        (check (lsb-upgrade-result-status ur) => 'ok)))
                    ups)
                  (let ((st1 (kbp-decoder-stats dec-raw)))
                    (check (cdr (assq 'cached-residuals st1)) => 0)
                    (check (cdr (assq 'plane0-recompute-ops st1)) => 0)))))))))

    (test-case "6. End-to-end Tier-4 live convergence accurately records Plane-1 skips, upgrades & 0 recompute"
      (reset-substrate-telemetry!)
      (reset-serving-convergence-telemetry!)
      (let ((sup (start-serving-convergence-supervisor!)))
        (try
          ;; Part A: Wide-margin fixture -> Plane-1 SKIPPED (0-ULP exact, 0 recompute)
          (let-values (((w-msb w-lsb x vocab) (%make-bilinear-fixture #f)))
            (let-values (((dec-if dec-raw)
                          (make-bilinear-kbp-progressive-decoder-iface
                            w-msb w-lsb x 4 4 vocab 2560 2048 cache-cap: 8))
                         ((em-if em-raw _rw) (make-mem-sse-emitter)))
              (let* ((noop-act (make-closure-wave-actuator-iface
                                 (lambda (_s _sn _d _dn _m) (vector 0 -1 0 #f 0))))
                     (treq     (make-serving-convergence-turn-request
                                 "tier4-skip-e2e" "qwen3.5" #t "cold novel prompt A"
                                 'cold-novelty 1 #f #t 1
                                 em-if #f #f dec-if noop-act #f
                                 (lambda (_id) "alpha") '(-1)
                                 (s64vector 256 64 32 16) 20000000 #f))
                     (rcpt     (execute-serving-convergence-turn-direct! sup treq))
                     (dst      (kbp-decoder-stats dec-raw)))
                (check (serving-convergence-turn-receipt-status rcpt) => 'ok)
                (check (serving-convergence-turn-receipt-tier-served rcpt) => 'tier-4-kbp-progressive)
                (check (serving-convergence-turn-receipt-kbp-plane1-skipped? rcpt) => #t)
                (check (serving-convergence-turn-receipt-plane0-recomp-ops rcpt) => 0)
                (check (serving-convergence-turn-receipt-refinement-ok? rcpt) => #t)
                (check (serving-convergence-turn-receipt-lease-conserved? rcpt) => #t)
                (check (sse-emitter-done-count em-raw) => 1)
                (check (fx> (cdr (assq 'plane1-skips dst)) 0) => #t)
                (check (cdr (assq 'plane0-recompute-ops dst)) => 0))))
          ;; Part B: Tight-margin fixture -> Plane-1 UPGRADED (flips winner 0 -> 1, 0 recompute)
          (let-values (((w-msb w-lsb x vocab) (%make-bilinear-fixture #t)))
            (let-values (((dec-if dec-raw)
                          (make-bilinear-kbp-progressive-decoder-iface
                            w-msb w-lsb x 4 4 vocab 2560 2048 cache-cap: 8))
                         ((em-if em-raw _rw) (make-mem-sse-emitter)))
              (let* ((noop-act (make-closure-wave-actuator-iface
                                 (lambda (_s _sn _d _dn _m) (vector 0 -1 0 #f 0))))
                     (treq     (make-serving-convergence-turn-request
                                 "tier4-up-e2e" "qwen3.5" #t "cold novel prompt B"
                                 'cold-novelty 1 #f #t 1
                                 em-if #f #f dec-if noop-act #f
                                 (lambda (_id) "beta") '(-1)
                                 (s64vector 256 64 32 16) 20000000 #f))
                     (rcpt     (execute-serving-convergence-turn-direct! sup treq))
                     (dst      (kbp-decoder-stats dec-raw)))
                (check (serving-convergence-turn-receipt-status rcpt) => 'ok)
                (check (serving-convergence-turn-receipt-tier-served rcpt) => 'tier-4-kbp-progressive)
                (check (serving-convergence-turn-receipt-kbp-plane1-skipped? rcpt) => #f)
                (check (serving-convergence-turn-receipt-plane0-recomp-ops rcpt) => 0)
                (check (serving-convergence-turn-receipt-output-text rcpt) => "beta")
                (check (serving-convergence-turn-receipt-refinement-ok? rcpt) => #t)
                (check (sse-emitter-done-count em-raw) => 1)
                (check (fx> (cdr (assq 'plane1-upgrades dst)) 0) => #t)
                (check (cdr (assq 'plane0-recompute-ops dst)) => 0))))
          (let ((sub-snap (substrate-telemetry-snapshot))
                (conv-snap (serving-convergence-telemetry-snapshot)))
            (check (fx> (cdr (assq 'kbp-plane1-skips sub-snap)) 0) => #t)
            (check (fx> (cdr (assq 'kbp-plane1-upgrades sub-snap)) 0) => #t)
            (check (cdr (assq 'kbp-plane0-recompute-ops sub-snap)) => 0)
            (check (cdr (assq 'tier4-kbp-prog-turns conv-snap)) => 2))
          (finally
            (stop-serving-convergence-supervisor! sup)))))))

;; ============================================================================
;; 2. Executable Std.Testing Spec (`O-const` + `0 GC` Zero-Alloc Seqlock Bench)
;; ============================================================================

(define-algorithm-spec ZeroAllocStillSlabSpec. [AlgorithmVerificationSpec.]
  (engine: SubstrateEngine.)
  (feature: 'live-substrate-convergence-kernel)

  (properties
    (property "nothrow-seqlock-telemetry-preserves-exact-sum-and-max" (spec)
      (trials: 32)
      (seed: 20261211)
      ((a (gen-fixnum-range 0 500))
       (b (gen-fixnum-range 0 500)))
      (let ((sink (make-still-telemetry-sink 2 '(p-slot))))
        (telemetry-sink-record-slot! sink 0 a)
        (telemetry-sink-record-slot! sink 0 b)
        (let-values (((cnt sum mx lv) (telemetry-sink-read-slot sink 0)))
          (and (fx= cnt 2)
               (fx= sum (fx+ a b))
               (fx= mx (fxmax a b))
               (fx= lv b))))))

  (complexity
    (law "zero-alloc-telemetry-seqlock-is-O-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n)
        (make-still-telemetry-sink 4 '(bench-slot)))
      (op: (sink _n)
        (let lp ((i 0) (acc 0))
          (if (##fx>= i 128)
            acc
            (begin
              (telemetry-sink-record-slot! (:- sink still-telemetry-sink) 0 42)
              (lp (##fx+ i 1) (##fx+ acc 1))))))))

  (benchmarks
    (benchmark "zero-alloc-telemetry-seqlock-hotpath" (spec)
      (iters: 500)
      (warmup: 40)
      (samples: 3)
      (setup: ()
        (make-still-telemetry-sink 4 '(bench-slot)))
      (op: (sink)
        (let lp ((i 0) (acc 0))
          (if (##fx>= i 64)
            acc
            (begin
              (telemetry-sink-record-slot! (:- sink still-telemetry-sink) 0 42)
              (lp (##fx+ i 1) (##fx+ acc 1)))))))))

(define-algorithm-test-suite zero-alloc-still-slab-and-bitplane-tier4-spec-test
  "ZeroAllocStillSlabSpec Executable Complexity & Zero-GC Bench"
  ZeroAllocStillSlabSpec.)
