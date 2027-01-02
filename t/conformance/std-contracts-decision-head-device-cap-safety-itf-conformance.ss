;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/decision-head-device-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/decision-head-device-capability)

(include "conformance-funflow-runner.ss")

(def (%make-mock-gdn-cap)
  (make-decision-head-gdn-pool-capability
    'conformance-mock-gdn-pool
    (lambda (_pool sid) (fx+ sid 1))
    (lambda (_pool sid) (cons 'slot sid))
    (lambda (_pool) 16)
    (lambda (_pool sid floor) (values 0 sid floor 1))
    (lambda (_pool) 'drained)
    (lambda (_pool _pid _tok pos) (fx+ pos 100))))

(def (%make-mock-dev-cap)
  (make-decision-head-device-program-capability
    'conformance-mock-device-prog
    (lambda (x) (eq? x 'mock-prog))
    (lambda (_prog _ksrc kname) (string-length kname))
    (lambda (_prog nbytes sk) (fx+ nbytes sk))
    (lambda (_prog _buf off _v cnt) (fx+ off cnt))
    (lambda (_prog _tape nd fl) (fx+ nd fl))
    (lambda (_prog tk) tk)
    (lambda (_prog _buf off _v cnt) (fx+ off cnt))))

(.def (StdContractsDecisionHeadDeviceCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-contracts-decision-head-device-cap-safety"
  source-path:          "std/contracts/decision-head-device-capability.ss"
  boundary-probe-id:    "std-contracts-decision-head-device-cap-safety:bounds"
  concurrency-probe-id: "std-contracts-decision-head-device-cap-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed prototypes & O(1) op-arity LUTs
    (cf-assert-true!  "caps-sealed" (decision-head-device-capabilities-sealed?))
    (cf-assert-eq!    "slice-gdn"   +dh-gdn-pool-slice+ 'decision-head.gdn-pool)
    (cf-assert-eq!    "slice-dev"   +dh-device-program-slice+ 'decision-head.device-program)

    (cf-assert-true!  "gdn-op1"     (decision-head-gdn-pool-op-known? 'release-slot!))
    (cf-assert-eq!    "gdn-ar1"     (decision-head-gdn-pool-op-arity 'alloc-and-snapshot-async!) 4)
    (cf-assert-eq!    "gdn-ar2"     (decision-head-gdn-pool-op-arity 'soft-slot-limit) 1)
    (cf-assert-false! "gdn-op-unk"  (decision-head-gdn-pool-op-known? 'bogus-op))
    (cf-assert-false! "gdn-ar-unk"  (decision-head-gdn-pool-op-arity 'bogus-op))

    (cf-assert-true!  "dev-op1"     (decision-head-device-program-op-known? 'gpu-program?))
    (cf-assert-eq!    "dev-ar1"     (decision-head-device-program-op-arity 'write-f32!) 5)
    (cf-assert-eq!    "dev-ar2"     (decision-head-device-program-op-arity 'submit-tape!) 4)
    (cf-assert-false! "dev-op-unk"  (decision-head-device-program-op-known? 'bogus-op))
    (cf-assert-false! "dev-ar-unk"  (decision-head-device-program-op-arity 'bogus-op))

    ;; 2. Fail-closed unregistered behavior (portable CPU mount)
    (unregister-decision-head-gdn-pool-capability!)
    (unregister-decision-head-device-program-capability!)
    (cf-assert-false! "unreg-gdn-act" (active-decision-head-gdn-pool-capability))
    (cf-assert-false! "unreg-dev-act" (active-decision-head-device-program-capability))
    (cf-assert-false! "unreg-pred"    (dh-gpu-program? 'mock-prog))
    (cf-assert-true!  "unreg-gdn-err" (cf-rejects-error? (lambda () (dh-gdn-pool-soft-slot-limit 'p))))
    (cf-assert-true!  "unreg-dev-err" (cf-rejects-error? (lambda () (dh-gpu-prog-wait-ticket! 'p 1))))

    ;; 3. Constructor & registration fail-closed guards
    (cf-assert-true! "gdn-empty-id"
      (cf-rejects-error?
        (lambda ()
          (make-decision-head-gdn-pool-capability
            (string->symbol "") void void void void void void))))
    (cf-assert-true! "dev-empty-id"
      (cf-rejects-error?
        (lambda ()
          (make-decision-head-device-program-capability
            (string->symbol "") void void void void void void void))))
    (cf-assert-true! "reg-gdn-bad"
      (cf-rejects-error? (lambda () (register-decision-head-gdn-pool-capability! 'not-a-cap))))
    (cf-assert-true! "reg-dev-bad"
      (cf-rejects-error? (lambda () (register-decision-head-device-program-capability! 'not-a-cap))))

    ;; 4. Scoped docking, positive dispatch, and strict fail-closed arg validation
    (let ((gcap (%make-mock-gdn-cap))
          (dcap (%make-mock-dev-cap)))
      (cf-assert-true!  "gcap-pred" (decision-head-gdn-pool-capability? gcap))
      (cf-assert-true!  "dcap-pred" (decision-head-device-program-capability? dcap))
      (cf-assert-false! "cross-pred1" (decision-head-gdn-pool-capability? dcap))
      (cf-assert-false! "cross-pred2" (decision-head-device-program-capability? gcap))
      (cf-assert-true!  "with-gdn-bad-th"
        (cf-rejects-error? (lambda () (with-decision-head-gdn-pool-capability gcap 'not-proc))))
      (cf-assert-true!  "with-dev-bad-th"
        (cf-rejects-error? (lambda () (with-decision-head-device-program-capability dcap 'not-proc))))

      (with-decision-head-gdn-pool-capability gcap
        (lambda ()
          (cf-assert-eq! "gdn-rel"   (dh-gdn-pool-release-slot! 'p 4) 5)
          (cf-assert-true! "gdn-info" (equal? (dh-gdn-pool-slot-info 'p 4) '(slot . 4)))
          (cf-assert-eq! "gdn-lim"   (dh-gdn-pool-soft-slot-limit 'p) 16)
          (let-values (((rc sid fl tk) (dh-gdn-pool-restore-slot-async! 'p 2 7)))
            (cf-assert-eq! "gdn-rst-rc" rc 0)
            (cf-assert-eq! "gdn-rst-sid" sid 2)
            (cf-assert-eq! "gdn-rst-fl" fl 7)
            (cf-assert-eq! "gdn-rst-tk" tk 1))
          (cf-assert-eq! "gdn-drn"   (dh-gdn-pool-drain-tickets! 'p) 'drained)
          (cf-assert-eq! "gdn-alloc" (dh-gdn-pool-alloc-and-snapshot-async! 'p -1 9 12) 112)
          (cf-assert-true! "gdn-neg-pos"
            (cf-rejects-error? (lambda () (dh-gdn-pool-alloc-and-snapshot-async! 'p -1 9 -1))))))

      (with-decision-head-device-program-capability dcap
        (lambda ()
          (cf-assert-true!  "dev-pred-t" (dh-gpu-program? 'mock-prog))
          (cf-assert-false! "dev-pred-f" (dh-gpu-program? 'other))
          (cf-assert-eq!    "dev-pso"    (dh-gpu-prog-compile-pso! 'mock-prog "" "linear") 6)
          (cf-assert-eq!    "dev-buf"    (dh-gpu-prog-alloc-raw-buf! 'mock-prog 256 0) 256)
          (cf-assert-eq!    "dev-wr"     (dh-gpu-prog-write-f32! 'mock-prog 'b 0 'v 4) 4)
          (cf-assert-eq!    "dev-sub"    (dh-gpu-prog-submit-tape! 'mock-prog 't 2 1) 3)
          (cf-assert-eq!    "dev-wt"     (dh-gpu-prog-wait-ticket! 'mock-prog 99) 99)
          (cf-assert-eq!    "dev-rd"     (dh-gpu-prog-read-f32! 'mock-prog 'b 8 'v 4) 12)
          ;; Fail-closed arg rejections
          (cf-assert-true! "dev-bad-kname"
            (cf-rejects-error? (lambda () (dh-gpu-prog-compile-pso! 'mock-prog "" ""))))
          (cf-assert-true! "dev-zero-buf"
            (cf-rejects-error? (lambda () (dh-gpu-prog-alloc-raw-buf! 'mock-prog 0 0))))
          (cf-assert-true! "dev-neg-off"
            (cf-rejects-error? (lambda () (dh-gpu-prog-write-f32! 'mock-prog 'b -1 'v 4))))
          (cf-assert-true! "dev-zero-cnt"
            (cf-rejects-error? (lambda () (dh-gpu-prog-read-f32! 'mock-prog 'b 0 'v 0))))
          (cf-assert-true! "dev-neg-disp"
            (cf-rejects-error? (lambda () (dh-gpu-prog-submit-tape! 'mock-prog 't -1 0))))))))

  state-check!:
  (lambda (st _idx)
    (let* ((gc  (cf-jint (cf-jref st "gdnOpCount")))
           (dc  (cf-jint (cf-jref st "devOpCount")))
           (ab  (cf-jint (cf-jref st "allocBytes")))
           (dsp (cf-jint (cf-jref st "dispCount")))
           (cs  (cf-jbool (cf-jref st "capsSealed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (dcap (%make-mock-dev-cap)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and cs (decision-head-device-capabilities-sealed?)))
      (cf-assert-eq!    "st-gc"        gc 6)
      (cf-assert-eq!    "st-dc"        dc 7)
      (with-decision-head-device-program-capability dcap
        (lambda ()
          (cf-assert-eq! "st-alloc" (dh-gpu-prog-alloc-raw-buf! 'mock-prog ab 0) ab)
          (cf-assert-eq! "st-disp"  (dh-gpu-prog-submit-tape! 'mock-prog 't dsp 0) dsp)))))

  concurrency-step!:
  (lambda (wid it)
    (let ((gcap (%make-mock-gdn-cap))
          (dcap (%make-mock-dev-cap)))
      (cf-assert-true! "w-sealed" (decision-head-device-capabilities-sealed?))
      (cf-assert-eq!   "w-gdn-ar" (decision-head-gdn-pool-op-arity 'release-slot!) 2)
      (cf-assert-eq!   "w-dev-ar" (decision-head-device-program-op-arity 'compile-pso!) 3)
      (with-decision-head-gdn-pool-capability gcap
        (lambda ()
          (cf-assert-eq! "w-gdn-call" (dh-gdn-pool-alloc-and-snapshot-async! 'p -1 wid it) (fx+ it 100))))
      (with-decision-head-device-program-capability dcap
        (lambda ()
          (cf-assert-true! "w-dev-pred" (dh-gpu-program? 'mock-prog))
          (cf-assert-eq!   "w-dev-buf"  (dh-gpu-prog-alloc-raw-buf! 'mock-prog (fx+ 64 wid) 0) (fx+ 64 wid))))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((ab  (cf-jint (cf-jref final-st "allocBytes")))
          (dsp (cf-jint (cf-jref final-st "dispCount")))
          (dcap (%make-mock-dev-cap)))
      (cf-assert-false! "atk-unreg-pred" (dh-gpu-program? 'mock-prog))
      (with-decision-head-device-program-capability dcap
        (lambda ()
          (cf-assert-true! "atk-alloc-rej"
            (cf-rejects-error? (lambda () (dh-gpu-prog-alloc-raw-buf! 'mock-prog ab 0))))
          (cf-assert-true! "atk-disp-rej"
            (cf-rejects-error? (lambda () (dh-gpu-prog-submit-tape! 'mock-prog 't dsp 0)))))))))

(def (main . args)
  (conformance-funflow-main! StdContractsDecisionHeadDeviceCapSafetySpec. args))
