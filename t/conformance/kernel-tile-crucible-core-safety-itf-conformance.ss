;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/crucible.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix .call)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/crucible)

(include "conformance-funflow-runner.ss")

(.def (KernelTileCrucibleCoreSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-crucible-core-safety"
  source-path:          "kernel/tile-crucible/crucible.ss"
  boundary-probe-id:    "kernel-tile-crucible-core-safety:bounds"
  concurrency-probe-id: "kernel-tile-crucible-core-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed LUTs & regime/bottleneck validators
    (cf-assert-true!  "sealed"    (tile-crucible-core-sealed?))
    (cf-assert-true!  "reg-cold"  (tile-crucible-cache-regime-valid? 'cold-dram))
    (cf-assert-true!  "reg-warm"  (tile-crucible-cache-regime-valid? 'warm-slc))
    (cf-assert-false! "reg-bad"   (tile-crucible-cache-regime-valid? 'l9-cache))
    (cf-assert-true!  "bn-mem"    (tile-crucible-bottleneck-valid? 'memory-transfer-bound))
    (cf-assert-true!  "bn-comp"   (tile-crucible-bottleneck-valid? 'compute-mma-bound))
    (cf-assert-false! "bn-bad"    (tile-crucible-bottleneck-valid? 'unknown-bn))

    ;; 2. Cold-DRAM rotation slots: valid + boundary rejections
    (cf-assert-eq!   "rot-warm"  (compute-cold-dram-rotation-slots 'warm-slc 'q4_0 4096 2048) 1)
    (let ((r-sm (compute-cold-dram-rotation-slots 'cold-dram 'q4_0 128 128 1 25165824))
          (r-lg (compute-cold-dram-rotation-slots 'cold-dram 'q4_0 8192 8192 1 25165824)))
      (cf-assert-true! "rot-sm-gt2" (fx> r-sm 2))
      (cf-assert-eq!   "rot-lg-2"   r-lg 2))
    (cf-assert-true! "rot-bad-reg"
      (cf-rejects-error? (lambda () (compute-cold-dram-rotation-slots 'bad 'q4_0 128 128))))
    (cf-assert-true! "rot-n0"
      (cf-rejects-error? (lambda () (compute-cold-dram-rotation-slots 'cold-dram 'q4_0 0 128))))
    (cf-assert-true! "rot-k0"
      (cf-rejects-error? (lambda () (compute-cold-dram-rotation-slots 'cold-dram 'q4_0 128 0))))
    (cf-assert-true! "rot-st0"
      (cf-rejects-error? (lambda () (compute-cold-dram-rotation-slots 'cold-dram 'q4_0 128 128 0))))
    (cf-assert-true! "rot-slc0"
      (cf-rejects-error? (lambda () (compute-cold-dram-rotation-slots 'cold-dram 'q4_0 128 128 1 0))))

    ;; 3. Candidate expansion, multi-tier edges, CoW GDN invariants & full op verification
    (let* ((hw    DefaultCrucibleHardwareProfile.)
           (cands (expand-tile-crucible-candidates hw))
           (op    (car cands))
           (gdn   (.mix Fp32ZeroUlp. QuantQ8_0. HoistedGemv1Schedule.
                        LinearStoreEpilogue. RecurrentGdnTileOp.)))
      (cf-assert-true! "cands-pair" (pair? cands))
      (cf-assert-true! "res-edges"  (verify-multi-tier-residency-edges? op))
      (cf-assert-true! "cow-none"   (verify-cow-state-evolution-invariants? op hw))
      (cf-assert-true! "cow-gdn"    (verify-cow-state-evolution-invariants? gdn hw))
      (cf-assert-true! "inv-op"     (verify-tile-op-invariants op hw))

      ;; 4. Trial evaluation, bottleneck attribution & fail-closed rejections
      (let* ((desc (let ((d (.call op .to-descriptor))) d))
             (tr1  (evaluate-tile-crucible-trial op hw 8 4096 2048 cache-regime: 'cold-dram))
             (tr2  (evaluate-tile-crucible-trial op hw 8 4096 2048
                     cache-regime: 'warm-slc
                     measure-us-fn: (lambda (_o _d _h _b _n _k _r) 12.5))))
        (cf-assert-true! "tr1-bn"  (tile-crucible-bottleneck-valid? (.@ tr1 dominant-bottleneck)))
        (cf-assert-eq!   "tr2-rot" (.@ tr2 rotation-slots) 1)
        (cf-assert-true! "tr2-res" (> (.@ tr2 residual-ratio) 0.0))
        (cf-assert-eq!   "bn-comp-hi"
          (attribute-tile-bottleneck op desc hw 8 4096 2048 10.0 90.0) 'compute-mma-bound)
        (cf-assert-eq!   "bn-mem-hi"
          (attribute-tile-bottleneck op desc hw 8 4096 2048 90.0 10.0) 'memory-transfer-bound)
        (cf-assert-eq!   "bn-cu-starve"
          (attribute-tile-bottleneck op desc hw 1 8 64 50.0 10.0) 'grid-cu-starvation)
        ;; Fail-closed trial rejections
        (cf-assert-true! "tr-b0"
          (cf-rejects-error? (lambda () (evaluate-tile-crucible-trial op hw 0 4096 2048))))
        (cf-assert-true! "tr-bad-reg"
          (cf-rejects-error? (lambda () (evaluate-tile-crucible-trial op hw 8 4096 2048 cache-regime: 'bad))))
        (cf-assert-true! "tr-nan"
          (cf-rejects-error? (lambda () (evaluate-tile-crucible-trial op hw 8 4096 2048
                                          measure-us-fn: (lambda (_o _d _h _b _n _k _r) +nan.0)))))
        (cf-assert-true! "tr-zero"
          (cf-rejects-error? (lambda () (evaluate-tile-crucible-trial op hw 8 4096 2048
                                          measure-us-fn: (lambda (_o _d _h _b _n _k _r) 0.0)))))

        ;; 5. Solver calibration (all 3 buckets + clamping + NaN rejection)
        (let* ((rep-cal (.o trial-receipts:
                            (list (.o op-family: 'coalesced-narrow residual-ratio: 10.0)
                                  (.o op-family: 'recurrent-gdn    residual-ratio: 0.1)
                                  (.o op-family: 'paired-k-verify  residual-ratio: 1.25))))
               (cal     (calibrate-solver-from-crucible-report rep-cal)))
          (cf-assert-true! "cal-cn-clamp" (= (tile-solver-calibration-coalesced-narrow-factor cal) 2.5))
          (cf-assert-true! "cal-zs-clamp" (= (tile-solver-calibration-zero-shift-factor cal) 0.4))
          (cf-assert-true! "cal-fp-ok"    (> (tile-solver-calibration-fp32-epilogue-factor cal) 1.0)))
        (cf-assert-true! "cal-nan"
          (cf-rejects-error?
            (lambda ()
              (calibrate-solver-from-crucible-report
                (.o trial-receipts: (list (.o op-family: 'paired-k-verify residual-ratio: +nan.0))))))))

      ;; 6. Full sweep + L1 invariant cache hit on 2nd run + reset
      (reset-tile-invariant-l1-cache!)
      (let* ((spec (.o (:: @ TileCrucibleSpecBase.)
                       crucible-id: 'w61-crucible-smoke
                       shapes: '((4096 . 2048))
                       batches: '(8)))
             (r1   (run-tile-crucible-sweep! spec))
             (r2   (run-tile-crucible-sweep! spec)))
        (cf-assert-true! "r1-adm"  (.@ r1 admitted?))
        (cf-assert-eq!   "r1-hits" (.@ r1 invariant-l1-hits) 0)
        (cf-assert-true! "r2-adm"  (.@ r2 admitted?))
        (cf-assert-true! "r2-hits" (fx> (.@ r2 invariant-l1-hits) 0))
        (cf-assert-true! "l1-stat" (pair? (tile-invariant-l1-stats)))
        (reset-tile-invariant-l1-cache!))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((n (fx* 256 (fx+ 1 (fxmodulo (fx+ wid iter) 8)))))
      (cf-assert-true! "p8-sealed" (tile-crucible-core-sealed?))
      (cf-assert-eq!   "p8-warm"   (compute-cold-dram-rotation-slots 'warm-slc 'q4_0 n 2048) 1)
      (cf-assert-true! "p8-cold"   (fx>= (compute-cold-dram-rotation-slots 'cold-dram 'q4_0 n 2048) 2))))

  check-state!:
  (lambda (st tag)
    (let ((cnt   (cf-state-int  st "cacheRegimeCount"))
          (bad?  (cf-state-bool st "badRegimeOrNanMeasAdmitted"))
          (seal? (cf-state-bool st "tileCrucibleSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":regimes") cnt 2)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (tile-crucible-core-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! KernelTileCrucibleCoreSafetySpec. args))
