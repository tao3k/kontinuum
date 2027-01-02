;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/execution-platform-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/execution-platform-port-capability)

(include "conformance-funflow-runner.ss")

(.def (StdContractsExecPlatformPortSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-contracts-exec-platform-port-safety"
  source-path:          "std/contracts/execution-platform-port-capability.ss"
  boundary-probe-id:    "std-contracts-exec-platform-port-safety:bounds"
  concurrency-probe-id: "std-contracts-exec-platform-port-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. O(1) built-in LUT resolution BEFORE any custom registration
    (for-each
      (lambda (sym)
        (cf-assert-true! "builtin-known" (execution-platform-known? sym))
        (cf-assert-true! "builtin-valid" (execution-platform-valid? (resolve-execution-platform sym))))
      '(generic metal cuda rocm vulkan ascend cpu))
    (cf-assert-false! "unk-not-known"  (execution-platform-known? 'nonexistent-xpu))
    (cf-assert-false! "str-not-known"  (execution-platform-known? "metal"))
    (cf-assert-true!  "unk-fallback"   (eq? (resolve-execution-platform 'nonexistent-xpu)
                                            ExecutionPlatformBase.))

    ;; 2. Dynamic capability readers on built-in prototypes
    (cf-assert-eq! "metal-mb"  (platform-max-batch-cap MetalAppleSiliconPlatform.) 128)
    (cf-assert-eq! "metal-mg"  (platform-max-gamma-cap MetalAppleSiliconPlatform.) 31)
    (cf-assert-eq! "cuda-mdb"  (platform-max-device-bufs CudaHopperBlackwellPlatform.) 8192)
    (cf-assert-eq! "cuda-mwb"  (platform-max-weight-bindings CudaHopperBlackwellPlatform.) 16384)
    (cf-assert-eq! "cuda-mdp"  (platform-max-dyn-psos CudaHopperBlackwellPlatform.) 2048)
    (cf-assert-eq! "cpu-hr"    (platform-max-parallel-holes #t CpuSimdPlatform.) 4)
    (cf-assert-eq! "cpu-ha"    (platform-max-parallel-holes #f CpuSimdPlatform.) 8)
    (cf-assert-eq! "cpu-rw"    (platform-reclaim-waterline-pct CpuSimdPlatform.) 80)

    ;; 3. Fail-closed prototype validator across every single bound
    (cf-assert-false! "val-non-obj"   (execution-platform-valid? 42))
    (cf-assert-false! "val-empty-obj" (execution-platform-valid? (.o)))
    (cf-assert-false! "val-mb0"       (execution-platform-valid? (.mix (.o max-batch: 0) ExecutionPlatformBase.)))
    (cf-assert-false! "val-mg-neg"    (execution-platform-valid? (.mix (.o max-gamma: -1) ExecutionPlatformBase.)))
    (cf-assert-false! "val-mg-eq-mb"  (execution-platform-valid? (.mix (.o max-batch: 8 max-gamma: 8) ExecutionPlatformBase.)))
    (cf-assert-false! "val-mdb0"      (execution-platform-valid? (.mix (.o max-device-bufs: 0) ExecutionPlatformBase.)))
    (cf-assert-false! "val-mwb0"      (execution-platform-valid? (.mix (.o max-weight-bindings: 0) ExecutionPlatformBase.)))
    (cf-assert-false! "val-mdp0"      (execution-platform-valid? (.mix (.o max-dyn-psos: 0) ExecutionPlatformBase.)))
    (cf-assert-false! "val-mhr0"      (execution-platform-valid? (.mix (.o max-parallel-holes-recurrent: 0) ExecutionPlatformBase.)))
    (cf-assert-false! "val-mha0"      (execution-platform-valid? (.mix (.o max-parallel-holes-attn: 0) ExecutionPlatformBase.)))
    (cf-assert-false! "val-rw49"      (execution-platform-valid? (.mix (.o reclaim-waterline-pct: 49) ExecutionPlatformBase.)))
    (cf-assert-false! "val-rw100"     (execution-platform-valid? (.mix (.o reclaim-waterline-pct: 100) ExecutionPlatformBase.)))
    (cf-assert-true!  "val-rw50"      (execution-platform-valid? (.mix (.o reclaim-waterline-pct: 50) ExecutionPlatformBase.)))
    (cf-assert-true!  "val-rw99"      (execution-platform-valid? (.mix (.o reclaim-waterline-pct: 99) ExecutionPlatformBase.)))

    ;; 4. Generic lock-free COW registry (symbol fast path + string equal? path + fail-closed)
    (let ((reg (make-cow-registry (list (cons 'a 1) (cons "k" 2)))))
      (cf-assert-true!  "reg-pred"    (cow-registry? reg))
      (cf-assert-false! "reg-non"     (cow-registry? 'not-a-reg))
      (cf-assert-eq!    "reg-get-sym" (cow-registry-get reg 'a #f) 1)
      (cf-assert-eq!    "reg-get-str" (cow-registry-get reg "k" #f) 2)
      (cf-assert-eq!    "reg-get-def" (cow-registry-get reg 'miss 'dflt) 'dflt)
      (cf-assert-eq!    "reg-get-s2"  (cow-registry-get reg "miss" 'dflt) 'dflt)
      (cow-registry-put! reg 'a 10)
      (cow-registry-put! reg 'b 20)
      (cow-registry-put! reg "k" 30)
      (cow-registry-put! reg "m" 40)
      (cf-assert-eq!    "reg-upd-sym" (cow-registry-get reg 'a #f) 10)
      (cf-assert-eq!    "reg-ins-sym" (cow-registry-get reg 'b #f) 20)
      (cf-assert-eq!    "reg-upd-str" (cow-registry-get reg "k" #f) 30)
      (cf-assert-eq!    "reg-ins-str" (cow-registry-get reg "m" #f) 40)
      (cf-assert-eq!    "reg-keys-4"  (length (cow-registry-keys reg)) 4))
    (cf-assert-true! "reg-bad-init" (cf-rejects-error? (lambda () (make-cow-registry '(not-a-pair)))))
    (cf-assert-true! "reg-bad-get"  (cf-rejects-error? (lambda () (cow-registry-get 'bad 'a))))
    (cf-assert-true! "reg-bad-put"  (cf-rejects-error? (lambda () (cow-registry-put! 'bad 'a 1))))
    (cf-assert-true! "reg-bad-keys" (cf-rejects-error? (lambda () (cow-registry-keys 'bad))))

    ;; 5. Hermetic port interception & fail-closed guards
    (let ((hport (make-hermetic-execution-platform-port 'test-hermetic CpuSimdPlatform.)))
      (cf-assert-true! "cap-pred" (execution-platform-port-capability? hport))
      (cf-assert-eq!   "with-cap"
                       (with-execution-platform-port-capability hport
                         (lambda () (platform-max-batch-cap)))
                       64))
    (cf-assert-true! "with-bad-cap"  (cf-rejects-error? (lambda () (with-execution-platform-port-capability 'bad (lambda () 1)))))
    (cf-assert-true! "with-bad-thk"  (cf-rejects-error? (lambda () (with-execution-platform-port-capability (active-execution-platform-port-capability) 42))))
    (cf-assert-true! "reg-cap-bad"   (cf-rejects-error? (lambda () (register-execution-platform-port-capability! 'bad))))

    ;; 6. Set active / register custom platform + fail-closed invalid registration
    (let ((bad-proto (.mix (.o reclaim-waterline-pct: 10) ExecutionPlatformBase.))
          (ok-proto  (.mix (.o platform-id: 'wave51-xpu max-batch: 512 max-gamma: 63 reclaim-waterline-pct: 90)
                           ExecutionPlatformBase.)))
      (cf-assert-true! "reg-bad-proto" (cf-rejects-error? (lambda () (register-execution-platform! 'bad-xpu bad-proto))))
      (cf-assert-true! "set-bad-proto" (cf-rejects-error? (lambda () (set-active-execution-platform! bad-proto))))
      (cf-assert-true! "set-bad-type"  (cf-rejects-error? (lambda () (set-active-execution-platform! 99))))
      (register-execution-platform! 'wave51-xpu ok-proto)
      (cf-assert-true! "custom-known"  (execution-platform-known? 'wave51-xpu))
      (cf-assert-false! "custom-miss"  (execution-platform-known? 'still-missing))
      (cf-assert-eq!   "custom-mb"     (platform-max-batch-cap (resolve-execution-platform 'wave51-xpu)) 512)
      (set-active-execution-platform! ok-proto)
      (cf-assert-eq!   "active-mb"     (platform-max-batch-cap) 512)
      (set-active-execution-platform! 'cuda)
      (cf-assert-eq!   "active-cuda"   (platform-max-batch-cap) 256)
      (reset-active-execution-platform!)
      (cf-assert-eq!   "active-reset"  (platform-max-batch-cap) 128)
      (cf-assert-true! "reg-keys-pos"  (fx>= (length (registered-execution-platforms)) 8))))

  state-check!:
  (lambda (st _idx)
    (let* ((mb   (cf-jint  (cf-jref st "maxBatch")))
           (mg   (cf-jint  (cf-jref st "maxGamma")))
           (rw   (cf-jint  (cf-jref st "waterlinePct")))
           (ok?  (cf-jbool (cf-jref st "protoValid")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (p    (.mix (.o max-batch: mb max-gamma: mg reclaim-waterline-pct: rw)
                       ExecutionPlatformBase.)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-valid"     (and ok? (execution-platform-valid? p)))
      (cf-assert-eq!    "st-mb"        (platform-max-batch-cap p) mb)
      (cf-assert-eq!    "st-mg"        (platform-max-gamma-cap p) mg)
      (cf-assert-eq!    "st-rw"        (platform-reclaim-waterline-pct p) rw)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((syms '#(generic metal cuda rocm vulkan ascend cpu))
           (sym  (vector-ref syms (fxmodulo (fx+ wid it) 7)))
           (p    (resolve-execution-platform sym)))
      (cf-assert-true! "w-known" (execution-platform-known? sym))
      (cf-assert-true! "w-valid" (execution-platform-valid? p))
      (cf-assert-true! "w-mb"    (fx>= (platform-max-batch-cap p) 1))
      (cf-assert-true! "w-rw"    (let ((rw (platform-reclaim-waterline-pct p)))
                                   (and (fx>= rw 50) (fx<= rw 99))))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((mb  (cf-jint (cf-jref final-st "maxBatch")))
           (mg  (cf-jint (cf-jref final-st "maxGamma")))
           (rw  (cf-jint (cf-jref final-st "waterlinePct")))
           (bad (.mix (.o max-batch: mb max-gamma: mg reclaim-waterline-pct: rw)
                      ExecutionPlatformBase.)))
      (cf-assert-false! "atk-invalid"  (execution-platform-valid? bad))
      (cf-assert-true!  "atk-reg-err"  (cf-rejects-error? (lambda () (register-execution-platform! 'atk-bad bad))))
      (cf-assert-true!  "atk-set-err"  (cf-rejects-error? (lambda () (set-active-execution-platform! bad)))))))

(def (main . args)
  (conformance-funflow-main! StdContractsExecPlatformPortSafetySpec. args))
