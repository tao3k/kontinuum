;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Property-Based Test Suite for `Kernel.tile-crucible`:
;;;   - Asymmetric FunFlow Formal Gate with Dual L1 (`Std.Cache`) & L2 Disk CAS
;;;   - Byte-Compatible Receipt Interoperability with `dev/verify-formal-funflow.ss`
;;;   - Declarative `def-tile-crucible` Multi-Axis POO Composition & Inheritance
;;;   - Port-Ledger `#xA5` Canary Guard, 5-Backend Port Bijection & `0-ULP` Oracle
;;;   - Cold-DRAM SLC Rotation, White-Box Roofline Attribution & Inverse Calibration
;;;   - First-Class `Std.Testing` (`VerificationSpecContract`) Integration

(import :std/test
        (only-in :clan/poo/object .def .o .@ .call .cc .get .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/init
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/objects)

(export tile-crucible-test)

(def (%rm-rf-tmp! (p : :string)) => :void
  (when (file-exists? p)
    (if (eq? (file-type p) 'directory)
      (begin
        (for-each (lambda (e) (%rm-rf-tmp! (string-append p "/" e)))
                  (directory-files p))
        (delete-directory p))
      (delete-file p)))
  (void))

(def (%write-text! (path : :string) (txt : :string)) => :void
  (call-with-output-file path
    (lambda (port)
      (display txt port)
      (force-output port)))
  (void))

;; Top-level declarative POO Crucibles exercising `def-tile-crucible` & inheritance!
(def-tile-crucible BaseQ4SwiGluCrucible.
  axes:
    (precision [Fp16HighThroughput. Fp32ZeroUlp.])
    (prologue  [IdentityPrologue. RmsNormQ8Prologue.])
    (quant     [QuantQ4_0.])
    (schedule  [NarrowVerify8Pad4Schedule. NarrowVerify16Pad4Schedule.])
    (epilogue  [SwiGluEpilogue.])
    (skeleton  [TiledMmaSkeleton.])
  workload:
    (shapes       '((4096 . 2048)))
    (batches      '(4 8 16))
    (cache-regime 'cold-dram)
  invariants:
    (dps-canary-guard?       #t)
    (five-backend-bijection? #t)
    (fp64-batch-invariance?  #t)
    (cow-fusion-safe?        #t))

;; Child crucible inherits `BaseQ4SwiGluCrucible.` and refines schedule + adds JSON spec!
(def-tile-crucible ExtendedMultiQuantCrucible. [BaseQ4SwiGluCrucible.]
  json-specs:
    '("{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"prologue\":\"rope-rotate\",\"quant\":\"q8_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-8-pad4\"}")
  workload:
    (shapes       '((8192 . 2048)))
    (batches      '(2 8 16))
    (cache-regime 'cold-dram))

(def tile-crucible-test
  (test-suite "Kernel.tile-crucible"

    (test-case "1. Yuanxu Kernel.tile-crucible publication, EngineProtocolContract & Std.Cache telemetry"
      (let* ((mod (.get Kernel tile-crucible))
             (pts (.@ mod prototypes))
             (eng (.@ pts engine))
             (tel (make-tile-formal-l1-telemetry)))
        (check (element? EngineProtocolContract eng) => #t)
        (check (.@ eng feature-name) => 'poo-tile-crucible-engine)
        (check (.@ eng zero-ulp-exact?) => #t)
        (check (element? FormalProofUnitContract TileGeometryFormalUnit.) => #t)
        (check (element? FormalProofUnitContract FusedBlueprintDpsFormalUnit.) => #t)
        (check (element? FormalProofUnitContract ZeroShiftNarrowMmaFormalUnit.) => #t)
        (check (pair? (telemetry-collect tel)) => #t)))

    (test-case "2. Asymmetric FunFlow DAG: Cold -> L1 Std.Cache Skip -> L2 Disk CAS Skip -> Proof-Mutation Re-run"
      (let* ((tdir   (string-append "/tmp/kont-tile-crucible-cas-"
                                    (number->string (inexact->exact (round (* (##current-time-point) 1000.0))))))
             (cas-d  (string-append tdir "/formal-cas"))
             (lean-f (string-append tdir "/MockTileProof.lean"))
             (l1-st  ((.@ TileFormalL1CacheDomain. make-store) 64 name: 'test-l1-formal))
             (inv-st ((.@ TileInvariantL1CacheDomain. make-store) 64 name: 'test-l1-inv))
             (runs   0))
        (dynamic-wind
          (lambda ()
            (%rm-rf-tmp! tdir)
            (create-directory* tdir)
            (%write-text! lean-f "theorem mock_tile_safe : 1 + 1 = 2 := rfl\n"))
          (lambda ()
            (.def (MockFormalUnit. self [FormalProofUnitBase.])
              unit-id:      'mock-tile-proof
              node-id:      'lean/MockTileProof
              family:       'lean
              role:         'suite
              proof-files:  (list lean-f)
              tool-ver-ovr: "Lean-4.36.0-mock"
              runner-fn:    (lambda (_u) (set! runs (fx+ runs 1)) #t))

            (def-tile-crucible CasLifecycleCrucible.
              formal-funflow:
                (units  [MockFormalUnit.])
                (policy 'cas-skip-unchanged)
                (cas-l1 l1-st)
                (cas-l2 cas-d)
              axes:
                (precision [Fp16HighThroughput.])
                (prologue  [IdentityPrologue. RmsNormQ8Prologue.])
                (quant     [QuantQ4_0.])
                (schedule  [NarrowVerify8Pad4Schedule.])
                (epilogue  [SwiGluEpilogue.])
                (skeleton  [TiledMmaSkeleton.])
              workload:
                (shapes  '((4096 . 2048)))
                (batches '(4 8))
              invariants:
                (cas-l1 inv-st))

            ;; (A) Run 1 — Cold start: runs formal proof ONCE, writes L2 disk receipt & L1 cache
            (let* ((r1 (.call CasLifecycleCrucible. .run!))
                   (fg (.@ r1 formal-gate)))
              (check (.@ r1 admitted?) => #t)
              (check runs => 1)
              (check (.@ fg executed-count) => 1)
              (check (.@ fg skipped-count) => 0)
              (check (.@ fg l1-hits) => 0)
              (check (.@ fg l2-hits) => 0)
              (check (.@ r1 invariant-l1-hits) => 0))

            ;; (B) Run 2 — Test / schedule / batch modified, formal file UNCHANGED:
            ;;     100% L1 `Std.Cache` hit (`0` prover runs, `0` disk reads) + Invariant L1 hits!
            (def-tile-crucible ModifiedWorkloadCrucible. [CasLifecycleCrucible.]
              workload:
                (shapes  '((8192 . 2048)))
                (batches '(2 8)))
            (let* ((r2 (.call ModifiedWorkloadCrucible. .run!))
                   (fg (.@ r2 formal-gate)))
              (check (.@ r2 admitted?) => #t)
              (check runs => 1)
              (check (.@ fg executed-count) => 0)
              (check (.@ fg skipped-count) => 1)
              (check (.@ fg l1-hits) => 1)
              (check (.@ fg l2-hits) => 0)
              (check (.@ r2 invariant-l1-hits) => 2))

            ;; (C) Run 3 — Simulate process restart by clearing L1 `Std.Cache` epoch fence:
            ;;     Hits L2 Disk CAS (`l2-hits = 1`, `0` prover runs) and re-warms L1!
            (reset-tile-formal-l1-cache! l1-st)
            (let* ((r3 (.call ModifiedWorkloadCrucible. .run!))
                   (fg (.@ r3 formal-gate)))
              (check (.@ r3 admitted?) => #t)
              (check runs => 1)
              (check (.@ fg executed-count) => 0)
              (check (.@ fg skipped-count) => 1)
              (check (.@ fg l1-hits) => 0)
              (check (.@ fg l2-hits) => 1))

            ;; (D) Run 4 — Confirm L1 was re-warmed from L2 (`l1-hits = 1`)!
            (let* ((r4 (.call ModifiedWorkloadCrucible. .run!))
                   (fg (.@ r4 formal-gate)))
              (check (.@ fg l1-hits) => 1)
              (check runs => 1))

            ;; (E) Run 5 — Formal `.lean` proof edited FIRST:
            ;;     SHA-256 changes -> misses both L1 & L2 -> re-runs prover (`runs = 2`)!
            (%write-text! lean-f "theorem mock_tile_safe_v2 : 2 + 2 = 4 := rfl\n")
            (let* ((r5 (.call ModifiedWorkloadCrucible. .run!))
                   (fg (.@ r5 formal-gate)))
              (check (.@ r5 admitted?) => #t)
              (check runs => 2)
              (check (.@ fg executed-count) => 1)
              (check (.@ fg skipped-count) => 0)
              (check (.@ fg l1-hits) => 0)
              (check (.@ fg l2-hits) => 0)))
          (lambda ()
            (%rm-rf-tmp! tdir)))))

    (test-case "3. Byte-compatible L2 receipt interoperability with verify-formal-funflow.ss & receipt-only mode"
      (let* ((tdir  (string-append "/tmp/kont-tile-crucible-l2compat-"
                                   (number->string (inexact->exact (round (* (##current-time-point) 1000.0))))))
             (cas-d (string-append tdir "/formal-cas"))
             (l1-st ((.@ TileFormalL1CacheDomain. make-store) 32 name: 'compat-l1))
             (unit  (.cc TileGeometryFormalUnit.
                      tool-exe-ovr: "/usr/local/bin/lean"
                      tool-ver-ovr: "Lean (version 4.36.0)")))
        (dynamic-wind
          (lambda ()
            (%rm-rf-tmp! tdir)
            (create-directory* tdir))
          (lambda ()
            ;; Pre-populate L2 disk CAS with a `verify-formal-funflow.ss`-schema receipt
            ;; for real `dev/proofs/lean/TileGeometryAlgebraSafety.lean`!
            (let* ((fp  (compute-formal-unit-fingerprint unit))
                   (rec `((id . lean/TileGeometryAlgebraSafety)
                          (family . lean)
                          (role . suite)
                          (status . ok)
                          (cas-hit . #f)
                          (rc . 0)
                          (expected-rc . 0)
                          (elapsed-ms . 412)
                          (fingerprint . ,fp))))
              (formal-cas-write-receipt! cas-d fp rec)
              (check (formal-cas-disk-hit? cas-d 'lean/TileGeometryAlgebraSafety fp) => #t)
              ;; Under `receipt-only`, gate succeeds immediately from L2 without invoking `lean`!
              (let ((g-ok (evaluate-formal-funflow-gate!
                            (list unit)
                            policy:   'receipt-only
                            l1-store: l1-st
                            cas-dir:  cas-d)))
                (check (element? FormalGateReceiptContract g-ok) => #t)
                (check (.@ g-ok admitted?) => #t)
                (check (.@ g-ok l2-hits) => 1)
                (check (.@ g-ok skipped-count) => 1)
                (check (.@ g-ok executed-count) => 0))
              ;; Uncached unit under `receipt-only` MUST fail closed (`missing-formal-cas-receipt`)!
              (let* ((u-miss (.cc FusedBlueprintDpsFormalUnit.
                               tool-exe-ovr: "/usr/local/bin/lean"
                               tool-ver-ovr: "Lean (version 4.36.0)"))
                     (g-miss (evaluate-formal-funflow-gate!
                               (list u-miss)
                               policy:   'receipt-only
                               l1-store: l1-st
                               cas-dir:  cas-d)))
                (check (.@ g-miss admitted?) => #f)
                (check (.@ g-miss reason) => 'missing-formal-cas-receipt))))
          (lambda ()
            (%rm-rf-tmp! tdir)))))

    (test-case "4. Fail-closed gates: broken formal proof & violated Stage-B algebraic premise bridge"
      (let* ((tdir   (string-append "/tmp/kont-tile-crucible-neg-"
                                    (number->string (inexact->exact (round (* (##current-time-point) 1000.0))))))
             (lean-f (string-append tdir "/BrokenProof.lean"))
             (l1-st  ((.@ TileFormalL1CacheDomain. make-store) 16 name: 'neg-l1)))
        (dynamic-wind
          (lambda ()
            (%rm-rf-tmp! tdir)
            (create-directory* tdir)
            (%write-text! lean-f "-- broken theorem\n"))
          (lambda ()
            ;; (1) Failing formal proof blocks all downstream crucible trials (`trials-executed = 0`)
            (.def (FailingFormalUnit. self [FormalProofUnitBase.])
              unit-id:      'failing-proof
              node-id:      'lean/BrokenProof
              proof-files:  (list lean-f)
              tool-ver-ovr: "mock-v1"
              runner-fn:    (lambda (_u) #f))
            (def-tile-crucible BlockedByProofCrucible.
              formal-funflow:
                (units  [FailingFormalUnit.])
                (cas-l1 l1-st)
                (cas-l2 (string-append tdir "/cas"))
              workload:
                (shapes  '((2048 . 1024)))
                (batches '(4)))
            (let ((rep (.call BlockedByProofCrucible. .run!)))
              (check (.@ rep admitted?) => #f)
              (check (.@ rep reason) => 'formal-proof-failed)
              (check (.@ rep trials-executed) => 0))

            ;; (2) Even when Stage-A formal proof passes and is CAS-skipped, an operator
            ;;     that violates linear-DPS port disjointness is caught by Stage-B premise bridge!
            (.def (PassingFormalUnit. self [FormalProofUnitBase.])
              unit-id:      'passing-proof
              node-id:      'lean/PassingProof
              proof-files:  (list lean-f)
              tool-ver-ovr: "mock-v1"
              runner-fn:    (lambda (_u) #t))
            (let* ((good-op (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify8Pad4Schedule.
                                  LinearStoreEpilogue. PairedKVerifyMatrixOp.))
                   (bad-slots (map (lambda ((s : tensor-port-slot))
                                     (if (eq? (tensor-port-slot-ownership s) 'dps-out)
                                       (make-tensor-port-slot
                                         'y 'output 'hot-gpu 'fp32 64 0 256 'dps-out #t)
                                       s))
                                   (.@ good-op port-slots)))
                   (bad-op (.cc good-op port-slots: bad-slots)))
              (check (verify-tile-op-invariants bad-op DefaultCrucibleHardwareProfile.) => #f)
              (let ((g-bad (evaluate-formal-funflow-gate!
                             (list PassingFormalUnit.)
                             l1-store: l1-st
                             cas-dir:  (string-append tdir "/cas2")
                             premise-bridge: (lambda ()
                                               (port-slots-aliasing-sound? (.@ bad-op port-slots))))))
                (check (.@ g-bad admitted?) => #f)
                (check (.@ g-bad reason) => 'premise-bridge-violated)
                (check (.@ g-bad premise-bridge-ok?) => #f))))
          (lambda ()
            (%rm-rf-tmp! tdir)))))

    (test-case "5. Declarative def-tile-crucible multi-axis sweep, POO inheritance & JSON spec fusion"
      (let ((rep-base (check-tile-crucible! BaseQ4SwiGluCrucible.))
            (rep-ext  (check-tile-crucible! ExtendedMultiQuantCrucible.)))
        ;; Base: 2 precisions x 2 prologues x 1 quant x 2 schedules x 1 epilogue = 8 candidates
        (check (.@ rep-base candidate-count) => 8)
        (check (length (.@ rep-base pareto-winners)) => 3)
        ;; Extended child inherited Base axes (8 ops) + 1 RopeRotate Q8_0 JSON spec = 9 candidates!
        (check (.@ rep-ext candidate-count) => 9)
        (check (length (.@ rep-ext pareto-winners)) => 3)
        (for-each
          (lambda (tr)
            (check (element? TileCrucibleTrialReceiptContract tr) => #t)
            (check (.@ tr invariants-ok?) => #t)
            (check (> (.@ tr rotation-slots) 1) => #t))
          (.@ rep-ext trial-receipts))))

    (test-case "6. Cold-DRAM rotation sizing, Bank-Conflict bottleneck attribution & Inverse Solver Calibration"
      ;; 1) Cold-DRAM vs Warm-SLC weight buffer rotation count
      (check (compute-cold-dram-rotation-slots 'warm-slc 'q4_0 4096 2048 1 25165824) => 1)
      (check (>= (compute-cold-dram-rotation-slots 'cold-dram 'q4_0 4096 2048 1 25165824) 8) => #t)
      ;; 2) White-box bottleneck attribution catches `bank-pad = 0` (`stride = 64 half = 128 B` conflict!)
      (let* ((op-pad0 (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify16Pad0Schedule.
                            LinearStoreEpilogue. PairedKVerifyMatrixOp.))
             (op-pad4 (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify16Pad4Schedule.
                            LinearStoreEpilogue. PairedKVerifyMatrixOp.))
             (tr-pad0 (evaluate-tile-crucible-trial op-pad0 DefaultCrucibleHardwareProfile. 16 4096 2048))
             (tr-pad4 (evaluate-tile-crucible-trial op-pad4 DefaultCrucibleHardwareProfile. 16 4096 2048)))
        (check (.@ tr-pad0 bank-conflict-free?) => #f)
        (check (.@ tr-pad0 dominant-bottleneck) => 'bank-conflict-layout)
        (check (.@ tr-pad4 bank-conflict-free?) => #t)
        (check (not (eq? (.@ tr-pad4 dominant-bottleneck) 'bank-conflict-layout)) => #t))
      ;; 3) Inverse Roofline calibration fits updated `fp32-epilogue-factor` & `zero-shift-factor`
      (def-tile-crucible CalibrationCrucible.
        axes:
          (precision [Fp32ZeroUlp.])
          (prologue  [IdentityPrologue.])
          (quant     [QuantQ4_0.])
          (schedule  [HoistedGemv2Schedule. NarrowVerify8Pad4Schedule.])
          (epilogue  [LinearStoreEpilogue.])
          (skeleton  [RegisterStreamSkeleton. TiledMmaSkeleton.])
        workload:
          (shapes  '((4096 . 2048)))
          (batches '(2 8))
          ;; Simulated hardware timer: zero-shift runs 10% faster (0.90x), paired-k runs 15% slower (1.15x)
          (measure-us-fn
            (lambda (op desc hw B N K _rot)
              (let ((pred (tile-descriptor-predict-us desc hw B N K +default-tile-solver-calibration+)))
                (if (eq? (.@ op op-family) 'zero-shift-hoisted)
                  (* 0.90 pred)
                  (* 1.15 pred))))))
      (let* ((rep (.call CalibrationCrucible. .run!))
             (cal (calibrate-solver-from-crucible-report rep +default-tile-solver-calibration+))
             (zs0 (tile-solver-calibration-zero-shift-factor +default-tile-solver-calibration+))
             (fp0 (tile-solver-calibration-fp32-epilogue-factor +default-tile-solver-calibration+)))
        (check (.@ rep admitted?) => #t)
        (check (< (abs (- (tile-solver-calibration-zero-shift-factor cal) (* 0.90 zs0))) 1e-6) => #t)
        (check (< (abs (- (tile-solver-calibration-fp32-epilogue-factor cal) (* 1.15 fp0))) 1e-6) => #t)))

    (test-case "7. First-class Std.Testing AlgorithmVerificationSpec projection (PBT + Benchmark)"
      (let* ((vspec (.call BaseQ4SwiGluCrucible. .to-verification-spec))
             (res   (.call vspec run-all!))
             (props (cdr (assq 'properties res)))
             (bench (cdr (assq 'benchmarks res))))
        (check (element? VerificationSpecContract vspec) => #t)
        (check (cdr (assq 'contract-ok? res)) => #t)
        (check (andmap PropertyReport-passed? props) => #t)
        (check (andmap BenchmarkReport-passed? bench) => #t)))))
