;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/wave-compiler/dynamic-pipeline.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(.def (RuntimeWaveCompilerDynamicPipelineSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-wave-compiler-dynamic-pipeline-safety"
  source-path:          "runtime/wave-compiler/dynamic-pipeline.ss"
  boundary-probe-id:    "runtime-wave-compiler-dynamic-pipeline-safety:bounds"
  concurrency-probe-id: "runtime-wave-compiler-dynamic-pipeline-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing
    (cf-assert-true! "sealed"      (dynamic-pipeline-sealed?))
    (cf-assert-true! "contract"    (object? DynamicPipelineContract.))
    (cf-assert-eq!   "vhist-cap"   (.@ DynamicPipelineContract. slab-vhist-cap) 512)
    (cf-assert-eq!   "draft-cap"   (.@ DynamicPipelineContract. slab-draft-cap) 64)
    (cf-assert-true! "inplace"     (.@ DynamicPipelineContract. in-place-stage-sort?))
    (cf-assert-true! "hoisted-qos" (.@ DynamicPipelineContract. range-hoisted-tdp-qos?))

    ;; 2. Worker slab pool creation & bounds checks
    (let* ((pool (create-worker-slab-pool 4))
           (cap  (worker-slab-pool-capacity pool))
           (s0   (worker-slab-pool-ref pool 0))
           (s4   (worker-slab-pool-ref pool 4))
           (sdef (create-cascade-worker-slab)))
      (cf-assert-eq!   "pool-cap" cap 5)
      (cf-assert-true! "slab0"    (cascade-worker-slab? s0))
      (cf-assert-eq!   "slab0-id" (cascade-worker-slab-worker-id s0) 0)
      (cf-assert-eq!   "slab4-id" (cascade-worker-slab-worker-id s4) 4)
      (cf-assert-eq!   "sdef-id"  (cascade-worker-slab-worker-id sdef) -1)
      (cf-assert-eq!   "vhist-l"  (s32vector-length (cascade-worker-slab-vhist-s32 s0)) 512)
      (cf-assert-eq!   "draft-l"  (u32vector-length (cascade-worker-slab-out-u32 s0)) 64)
      (%assert-throws! "ref-neg"  (lambda () (worker-slab-pool-ref pool -1)))
      (%assert-throws! "ref-oob"  (lambda () (worker-slab-pool-ref pool cap)))

      ;; 3. In-place stable stage sorting & chain execution
      (let* ((st-hi  (make-dynamic-pipeline-stage 'hi  30 (lambda (_s _c) 30)))
             (st-lo1 (make-dynamic-pipeline-stage 'lo1 10 (lambda (_s _c) 0)))
             (st-mid (make-dynamic-pipeline-stage 'mid 20 (lambda (_s _c) 7)))
             (st-off (make-dynamic-pipeline-stage 'off  5 (lambda (_s _c) 99) #f))
             (st-lo2 (make-dynamic-pipeline-stage 'lo2 10 (lambda (_s _c) 0)))
             (vec    (compose-dynamic-stages (list st-hi st-lo1 st-mid st-off st-lo2)))
             (zero-v (compose-dynamic-stages (list st-lo1 st-lo2)))
             (ctx    (make-vector 2 0)))
        (cf-assert-eq! "comp-len" (vector-length vec) 4)
        (cf-assert-eq! "ord-0"    (dynamic-stage-name (vector-ref vec 0)) 'lo1)
        (cf-assert-eq! "ord-1"    (dynamic-stage-name (vector-ref vec 1)) 'lo2)
        (cf-assert-eq! "ord-2"    (dynamic-stage-name (vector-ref vec 2)) 'mid)
        (cf-assert-eq! "ord-3"    (dynamic-stage-name (vector-ref vec 3)) 'hi)
        (cf-assert-eq! "chain-7"  (run-dynamic-stage-chain vec s0 ctx) 7)
        (cf-assert-eq! "chain-0"  (run-dynamic-stage-chain zero-v s0 ctx) 0))

      ;; 4. Worker selection & pure admissibility boundaries
      (let ((hw-cap (fxmax 1 (substrate-caps-pool-threads (active-substrate-caps)))))
        (cf-assert-eq! "sel-0"   (dynamic-select-host-workers 0 4 4) 0)
        (cf-assert-eq! "sel-1"   (dynamic-select-host-workers 1 4 4) 1)
        (cf-assert-eq! "sel-w1"  (dynamic-select-host-workers 8 1 4) 1)
        (cf-assert-eq! "sel-2"   (dynamic-select-host-workers 8 2 4) (fxmin 2 hw-cap))
        (cf-assert-eq! "sel-min" (dynamic-select-host-workers 2 4 4) (fxmin 2 hw-cap)))
      (cf-assert-true!  "adm-ok"  (dynamic-pipeline-plan-admissible? 8 5 2 1 'efficiency-background))
      (cf-assert-true!  "adm-0"   (dynamic-pipeline-plan-admissible? 0 5 0 1 'utility-paced))
      (cf-assert-true!  "adm-ip"  (dynamic-pipeline-plan-admissible? 4 5 4 2 'interactive-performance))
      (cf-assert-false! "adm-neg" (dynamic-pipeline-plan-admissible? -1 5 0 1 'utility-paced))
      (cf-assert-false! "adm-c1"  (dynamic-pipeline-plan-admissible? 4 1 1 1 'utility-paced))
      (cf-assert-false! "adm-w0"  (dynamic-pipeline-plan-admissible? 4 5 0 1 'utility-paced))
      (cf-assert-false! "adm-w5"  (dynamic-pipeline-plan-admissible? 8 5 5 1 'utility-paced))
      (cf-assert-false! "adm-wn"  (dynamic-pipeline-plan-admissible? 2 5 3 1 'utility-paced))
      (cf-assert-false! "adm-cs0" (dynamic-pipeline-plan-admissible? 4 5 2 0 'utility-paced))
      (cf-assert-false! "adm-qos" (dynamic-pipeline-plan-admissible? 4 5 2 1 'bogus-qos))

      ;; 5. Fanout, range-hoisted TDP QoS fanout, and async wave execution
      (dynamic-framework-reset-metrics!)
      (cf-assert-eq! "m-w0" (dynamic-framework-waves-executed) 0)
      (cf-assert-eq! "m-i0" (dynamic-framework-items-processed) 0)
      (cf-assert-eq! "fan-0" (dynamic-wave-execute-fanout! 0 pool (lambda (_w _s _i) (void))) 0)
      (let ((out1 (make-vector 12 -1))
            (out2 (make-vector 12 -1))
            (out3 (make-vector 8 -1)))
        (cf-assert-eq! "fan-1w"
          (dynamic-wave-execute-fanout! 12 pool
            (lambda (_w _s i) (vector-set! out1 i (fx+ i 10))) 1 2)
          12)
        (cf-assert-eq! "fan-2w"
          (dynamic-wave-execute-fanout! 12 pool
            (lambda (_w _s i) (vector-set! out2 i (fx+ i 10))) 2 2)
          12)
        (let lp ((i 0))
          (when (fx< i 12)
            (cf-assert-eq! "parity-1" (vector-ref out1 i) (fx+ i 10))
            (cf-assert-eq! "parity-2" (vector-ref out2 i) (fx+ i 10))
            (lp (fx+ i 1))))
        ;; TDP-paced fanout across tiers + invalid tier throw
        (cf-assert-eq! "tdp-0"
          (dynamic-wave-execute-tdp-paced-fanout! 0 pool (lambda (_w _s _i) (void)) 'efficiency-background 2 1)
          0)
        (cf-assert-eq! "tdp-eff"
          (dynamic-wave-execute-tdp-paced-fanout! 6 pool
            (lambda (_w _s i) (vector-set! out1 i (fx+ i 20))) 'efficiency-background 1 1)
          6)
        (cf-assert-eq! "tdp-util"
          (dynamic-wave-execute-tdp-paced-fanout! 6 pool
            (lambda (_w _s i) (vector-set! out2 i (fx+ i 30))) 'utility-paced 2 2)
          6)
        (cf-assert-eq! "tdp-perf"
          (dynamic-wave-execute-tdp-paced-fanout! 4 pool
            (lambda (_w _s i) (vector-set! out2 i (fx+ i 40))) 'interactive-performance 2 1)
          4)
        (%assert-throws! "tdp-bad"
          (lambda () (dynamic-wave-execute-tdp-paced-fanout! 4 pool (lambda (_w _s _i) (void)) 'invalid-tier)))
        ;; Async fanout + await + 0-item + negative fail-closed
        (%assert-throws! "async-neg"
          (lambda () (dynamic-wave-execute-async! -1 pool (lambda (_w _s _i) (void)))))
        (let ((h0 (dynamic-wave-execute-async! 0 pool (lambda (_w _s _i) (void)) 1 1)))
          (cf-assert-eq! "async-0" (dynamic-wave-await! h0) 0))
        (let* ((h (dynamic-wave-execute-async! 8 pool
                    (lambda (_w _s i) (vector-set! out3 i (fx+ i 100))) 2 2))
               (done (dynamic-wave-await! h)))
          (cf-assert-true! "async-done" (fx>= done 0))
          (let lp ((i 0))
            (when (fx< i 8)
              (cf-assert-eq! "async-v" (vector-ref out3 i) (fx+ i 100))
              (lp (fx+ i 1)))))
        (cf-assert-eq! "m-w" (dynamic-framework-waves-executed) 7)
        (cf-assert-eq! "m-i" (dynamic-framework-items-processed) 48))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (dynamic-pipeline-sealed?))
    (let* ((s1 (make-dynamic-pipeline-stage 'a (fx+ 20 wid) (lambda (_s _c) 0)))
           (s2 (make-dynamic-pipeline-stage 'b 5 (lambda (_s _c) (fx+ wid 1))))
           (sv (compose-dynamic-stages (list s1 s2)))
           (sl (create-cascade-worker-slab wid)))
      (cf-assert-eq! "p8-run" (run-dynamic-stage-chain sv sl (make-vector 1 0)) (fx+ wid 1))
      (cf-assert-true! "p8-adm" (dynamic-pipeline-plan-admissible? 8 5 2 1 'utility-paced))))

  check-state!:
  (lambda (st tag)
    (let ((waves  (cf-st-get st "wavesExecuted" -1))
          (cap    (cf-st-get st "poolCap" 0))
          (w      (cf-st-get st "workers" 0))
          (cs     (cf-st-get st "chunkSize" 0))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true! (string-append tag ":waves")  (and (fx>= waves 0) (fx<= waves 5)))
      (cf-assert-true! (string-append tag ":sealed") (and sealed (dynamic-pipeline-sealed?)))
      (cf-assert-true! (string-append tag ":adm")
        (dynamic-pipeline-plan-admissible? (fxmax 1 (fx+ waves w)) cap w cs 'utility-paced))
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! RuntimeWaveCompilerDynamicPipelineSafetySpec. args))
