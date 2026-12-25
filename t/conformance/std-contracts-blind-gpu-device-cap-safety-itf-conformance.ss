;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/blind-gpu-device-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability)

(include "conformance-funflow-runner.ss")

(.def (StdContractsBlindGpuDeviceCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-contracts-blind-gpu-device-cap-safety"
  source-path:          "std/contracts/blind-gpu-device-capability.ss"
  boundary-probe-id:    "std-contracts-blind-gpu-device-cap-safety:bounds"
  concurrency-probe-id: "std-contracts-blind-gpu-device-cap-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed op-set LUT, ceiling constant, and range validator
    (cf-assert-true!  "port-sealed"   (blind-gpu-device-port-sealed?))
    (cf-assert-eq!    "max-buf-bytes" +hermetic-gpu-max-buf-bytes+ 67108864)
    (cf-assert-eq!    "op-count"      (blind-gpu-op-count) 13)
    (for-each
      (lambda (op) (cf-assert-true! "op-known" (blind-gpu-op-known? op)))
      '(dev-create dev-close! alloc-buf! bind-file-range!
        write-buf! read-buf! copy-buf! load-library! resolve-pso!
        submit-tape! poll-ticket wait-ticket! release-tickets!))
    (cf-assert-false! "op-unknown"    (blind-gpu-op-known? 'bogus-op))
    (cf-assert-false! "op-non-sym"    (blind-gpu-op-known? "dev-create"))

    (cf-assert-true!  "rng-zero"      (blind-gpu-range-valid? 0 0 0))
    (cf-assert-true!  "rng-exact"     (blind-gpu-range-valid? 8 8 16))
    (cf-assert-false! "rng-neg-off"   (blind-gpu-range-valid? -1 4 16))
    (cf-assert-false! "rng-neg-len"   (blind-gpu-range-valid? 0 -1 16))
    (cf-assert-false! "rng-neg-blen"  (blind-gpu-range-valid? 0 0 -1))
    (cf-assert-false! "rng-oob"       (blind-gpu-range-valid? 12 8 16))
    (cf-assert-false! "rng-non-fx"    (blind-gpu-range-valid? "0" 4 16))

    ;; 2. Fail-closed constructor & thunk validation
    (let ((noop (lambda args 0)))
      (let ((c (make-blind-gpu-device-capability 'custom-gpu noop noop noop noop noop noop noop noop noop noop noop noop noop)))
        (cf-assert-true! "mk-pred"    (blind-gpu-device-capability? c))
        (cf-assert-eq!   "mk-id"      (blind-gpu-device-capability-id c) 'custom-gpu))
      (cf-assert-true! "mk-rej-id"    (cf-rejects-error? (lambda () (make-blind-gpu-device-capability '|| noop noop noop noop noop noop noop noop noop noop noop noop noop))))
      (cf-assert-true! "mk-rej-op"    (cf-rejects-error? (lambda () (make-blind-gpu-device-capability 'bad-gpu 'not-proc noop noop noop noop noop noop noop noop noop noop noop noop)))))
    (cf-assert-true! "with-rej-thunk" (cf-rejects-error? (lambda () (with-blind-gpu-device-capability (make-hermetic-blind-gpu-device-capability) 'not-thunk))))

    ;; 3. Unregistered fail-closed sentinels & live hermetic virtual GPU lifecycle
    (let ((saved (active-blind-gpu-device-capability)))
      (unwind-protect
        (begin
          (unregister-blind-gpu-device-capability!)
          (cf-assert-false! "unreg-create"  (blind-gpu-dev-create))
          (cf-assert-true!  "unreg-close"   (void? (blind-gpu-dev-close! #f)))
          (cf-assert-eq!    "unreg-alloc"   (blind-gpu-dev-alloc-buf! #f 16 0) -1)
          (cf-assert-eq!    "unreg-bind"    (blind-gpu-dev-bind-file-range! #f "a" 0 16) -1)
          (cf-assert-eq!    "unreg-write"   (blind-gpu-dev-write-buf! #f 1 0 (make-u8vector 4 0) 4) -1)
          (cf-assert-eq!    "unreg-read"    (blind-gpu-dev-read-buf! #f 1 0 (make-u8vector 4 0) 4) -1)
          (cf-assert-eq!    "unreg-copy"    (blind-gpu-dev-copy-buf! #f 1 0 #f 2 0 4) -1)
          (cf-assert-eq!    "unreg-lib"     (blind-gpu-dev-load-library! #f 0 "k" 0) -1)
          (cf-assert-eq!    "unreg-pso"     (blind-gpu-dev-resolve-pso! #f 0 "k" 0 0 0 0) -1)
          (cf-assert-eq!    "unreg-submit"  (blind-gpu-dev-submit-tape! #f (make-u8vector 16 0) 1) -1)
          (cf-assert-eq!    "unreg-poll"    (blind-gpu-dev-poll-ticket #f 1) -1)
          (cf-assert-eq!    "unreg-wait"    (blind-gpu-dev-wait-ticket! #f 1) -1)
          (cf-assert-true!  "unreg-rel"     (void? (blind-gpu-dev-release-tickets! #f)))

          (let ((hcap (make-hermetic-blind-gpu-device-capability 'hermetic-test-gpu)))
            (cf-assert-true! "hcap-pred"    (blind-gpu-device-capability? hcap))
            (cf-assert-eq!   "hcap-id"      (blind-gpu-device-capability-id hcap) 'hermetic-test-gpu)
            (with-blind-gpu-device-capability hcap
              (lambda ()
                (let* ((dev (blind-gpu-dev-create))
                       (b1  (blind-gpu-dev-alloc-buf! dev 32 0))
                       (b2  (blind-gpu-dev-alloc-buf! dev 32 0))
                       (b3  (blind-gpu-dev-bind-file-range! dev "weights.bin" 0 16))
                       (src (u8vector 11 22 33 44 55 66 77 88))
                       (dst (make-u8vector 8 0)))
                  (cf-assert-true! "dev-ok"       (pair? dev))
                  (cf-assert-true! "b1-pos"       (fx> b1 0))
                  (cf-assert-true! "b2-pos"       (fx> b2 b1))
                  (cf-assert-true! "b3-pos"       (fx> b3 b2))
                  (cf-assert-eq!   "wr-ok"        (blind-gpu-dev-write-buf! dev b1 4 src 8) 0)
                  (cf-assert-eq!   "cp-ok"        (blind-gpu-dev-copy-buf! dev b1 4 dev b2 8 8) 0)
                  (cf-assert-eq!   "rd-ok"        (blind-gpu-dev-read-buf! dev b2 8 dst 8) 0)
                  (cf-assert-eq!   "rd-b0"        (u8vector-ref dst 0) 11)
                  (cf-assert-eq!   "rd-b7"        (u8vector-ref dst 7) 88)
                  (cf-assert-eq!   "lib-0"        (blind-gpu-dev-load-library! dev 0 "kernel v1" 1) 0)
                  (cf-assert-eq!   "lib-0-upd"    (blind-gpu-dev-load-library! dev 0 "kernel v2" 1) 0)
                  (cf-assert-eq!   "lib-1"        (blind-gpu-dev-load-library! dev 1 "kernel k2" 0) 0)
                  (cf-assert-true! "pso-pos"      (fx> (blind-gpu-dev-resolve-pso! dev 0 "k" 0 0 0 0) 0))
                  (let ((tkt (blind-gpu-dev-submit-tape! dev (make-u8vector 64 0) 2)))
                    (cf-assert-true! "tkt-pos"    (fx> tkt 0))
                    (cf-assert-eq!   "poll-ok"    (blind-gpu-dev-poll-ticket dev tkt) 1)
                    (cf-assert-eq!   "wait-ok"    (blind-gpu-dev-wait-ticket! dev tkt) 0))
                  (blind-gpu-dev-release-tickets! dev)
                  ;; Fail-closed hermetic rejections
                  (cf-assert-eq!   "alloc-0"      (blind-gpu-dev-alloc-buf! dev 0 0) -1)
                  (cf-assert-eq!   "alloc-over"   (blind-gpu-dev-alloc-buf! dev (fx+ +hermetic-gpu-max-buf-bytes+ 1) 0) -1)
                  (cf-assert-eq!   "bind-empty"   (blind-gpu-dev-bind-file-range! dev "" 0 16) -1)
                  (cf-assert-eq!   "bind-neg-off" (blind-gpu-dev-bind-file-range! dev "w" -1 16) -1)
                  (cf-assert-eq!   "bind-len0"    (blind-gpu-dev-bind-file-range! dev "w" 0 0) -1)
                  (cf-assert-eq!   "wr-oob"       (blind-gpu-dev-write-buf! dev b1 28 src 8) -1)
                  (cf-assert-eq!   "wr-bad-bid"   (blind-gpu-dev-write-buf! dev 999 0 src 4) -1)
                  (cf-assert-eq!   "rd-oob"       (blind-gpu-dev-read-buf! dev b2 28 dst 8) -1)
                  (cf-assert-eq!   "cp-oob"       (blind-gpu-dev-copy-buf! dev b1 28 dev b2 0 8) -1)
                  (cf-assert-eq!   "lib-neg"      (blind-gpu-dev-load-library! dev -1 "k" 0) -1)
                  (cf-assert-eq!   "lib-empty"    (blind-gpu-dev-load-library! dev 0 "" 0) -1)
                  (cf-assert-eq!   "pso-neg"      (blind-gpu-dev-resolve-pso! dev -1 "k" 0 0 0 0) -1)
                  (cf-assert-eq!   "pso-empty"    (blind-gpu-dev-resolve-pso! dev 0 "" 0 0 0 0) -1)
                  (cf-assert-eq!   "sub-0"        (blind-gpu-dev-submit-tape! dev (make-u8vector 16 0) 0) -1)
                  (cf-assert-eq!   "poll-0"       (blind-gpu-dev-poll-ticket dev 0) -1)
                  (cf-assert-eq!   "wait-0"       (blind-gpu-dev-wait-ticket! dev 0) -1)
                  (blind-gpu-dev-close! dev))))
            (let ((st (hermetic-blind-gpu-stats hcap)))
              (cf-assert-eq! "st-bufs" (cdr (assq 'buffers st)) 3)
              (cf-assert-eq! "st-subs" (cdr (assq 'submits st)) 2)
              (cf-assert-eq! "st-cls"  (cdr (assq 'closes st)) 1))))
        (when saved (register-blind-gpu-device-capability! saved)))))

  state-check!:
  (lambda (st _idx)
    (let* ((bb     (cf-jint  (cf-jref st "bufBytes")))
           (off    (cf-jint  (cf-jref st "ioOffset")))
           (len    (cf-jint  (cf-jref st "ioLen")))
           (tkt    (cf-jint  (cf-jref st "ticketId")))
           (ops    (cf-jint  (cf-jref st "opCount")))
           (sealed (cf-jbool (cf-jref st "portSealed")))
           (uo     (cf-jbool (cf-jref st "unsafeObserved")))
           (hcap   (make-hermetic-blind-gpu-device-capability 'state-gpu))
           (dev    ((.@ hcap dev-create)))
           (bid    ((.@ hcap alloc-buf!) dev bb 0))
           (src    (make-u8vector len 42))
           (dst    (make-u8vector len 0)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and sealed (blind-gpu-device-port-sealed?)))
      (cf-assert-eq!    "st-ops"       ops (blind-gpu-op-count))
      (cf-assert-true!  "st-rng-ok"    (blind-gpu-range-valid? off len bb))
      (cf-assert-true!  "st-bid-pos"   (fx> bid 0))
      (cf-assert-eq!    "st-wr"        ((.@ hcap write-buf!) dev bid off src len) 0)
      (cf-assert-eq!    "st-rd"        ((.@ hcap read-buf!) dev bid off dst len) 0)
      (cf-assert-eq!    "st-poll"      ((.@ hcap poll-ticket) dev tkt) 1)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((hcap (make-hermetic-blind-gpu-device-capability 'worker-gpu))
           (dev  ((.@ hcap dev-create)))
           (bid  ((.@ hcap alloc-buf!) dev 32 0))
           (val  (fxmodulo (fx+ (fx* wid 17) it) 251))
           (src  (make-u8vector 8 val))
           (dst  (make-u8vector 8 0)))
      (cf-assert-true! "w-sealed"  (blind-gpu-device-port-sealed?))
      (cf-assert-eq!   "w-wr"      ((.@ hcap write-buf!) dev bid 4 src 8) 0)
      (cf-assert-eq!   "w-rd"      ((.@ hcap read-buf!) dev bid 4 dst 8) 0)
      (cf-assert-eq!   "w-byte"    (u8vector-ref dst 0) val)
      (cf-assert-true! "w-sub"     (fx> ((.@ hcap submit-tape!) dev src 1) 0))
      ((.@ hcap dev-close!) dev)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((bb   (cf-jint (cf-jref final-st "bufBytes")))
           (off  (cf-jint (cf-jref final-st "ioOffset")))
           (len  (cf-jint (cf-jref final-st "ioLen")))
           (tkt  (cf-jint (cf-jref final-st "ticketId")))
           (hcap (make-hermetic-blind-gpu-device-capability 'atk-gpu))
           (dev  ((.@ hcap dev-create))))
      (cf-assert-eq!    "atk-alloc-rej" ((.@ hcap alloc-buf!) dev bb 0) -1)
      (cf-assert-false! "atk-rng-rej"   (blind-gpu-range-valid? off len 64))
      (cf-assert-eq!    "atk-poll-rej"  ((.@ hcap poll-ticket) dev tkt) -1)
      (cf-assert-eq!    "atk-wait-rej"  ((.@ hcap wait-ticket!) dev tkt) -1))))

(def (main . args)
  (conformance-funflow-main! StdContractsBlindGpuDeviceCapSafetySpec. args))
