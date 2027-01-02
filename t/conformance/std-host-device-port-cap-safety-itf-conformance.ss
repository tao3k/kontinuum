;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/host-device-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/host-device-port-capability)

(include "conformance-funflow-runner.ss")

(.def (StdHostDevicePortCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-host-device-port-cap-safety"
  source-path:          "std/contracts/host-device-port-capability.ss"
  boundary-probe-id:    "std-host-device-port-cap-safety:bounds"
  concurrency-probe-id: "std-host-device-port-cap-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) slice/whence/lock-mode validators and foreign predicate
    (cf-assert-true!  "sealed"     (host-device-port-capability-sealed?))
    (cf-assert-true!  "sl-blk"     (host-device-port-slice-known? 'host.block-device))
    (cf-assert-true!  "sl-wake"    (host-device-port-slice-known? 'host.wake-pipe))
    (cf-assert-false! "sl-bad"     (host-device-port-slice-known? 'host.raw-disk))
    (cf-assert-false! "sl-int"     (host-device-port-slice-known? 1))
    (cf-assert-true!  "wh-set"     (host-device-block-whence-valid? 'set))
    (cf-assert-true!  "wh-end"     (host-device-block-whence-valid? 'end))
    (cf-assert-false! "wh-bad"     (host-device-block-whence-valid? 'cur))
    (cf-assert-true!  "lk-sh"      (host-device-lock-mode-valid? 'shared))
    (cf-assert-true!  "lk-ex"      (host-device-lock-mode-valid? 'exclusive))
    (cf-assert-false! "lk-bad"     (host-device-lock-mode-valid? 'write))
    (cf-assert-false! "foreign-no" (host-device-foreign-handle? 'not-foreign))

    ;; 2. Custom provider constructor rejects non-procedure handlers
    (let ((noop (lambda _ #t)))
      (cf-assert-true! "blk-ctor-ok"
        (host-block-device-capability?
          (make-host-block-device-capability 'custom-blk noop noop noop noop noop noop noop)))
      (cf-assert-true! "blk-ctor-bad"
        (cf-rejects-error?
          (lambda () (make-host-block-device-capability 'bad-blk noop 'not-proc noop noop noop noop noop))))
      (cf-assert-true! "wake-ctor-ok"
        (host-wake-pipe-capability?
          (make-host-wake-pipe-capability 'custom-wake noop noop noop noop noop)))
      (cf-assert-true! "wake-ctor-bad"
        (cf-rejects-error?
          (lambda () (make-host-wake-pipe-capability 'bad-wake noop noop 'not-proc noop noop)))))

    ;; 3. Hermetic block-device: open/seek/rw/lock/unlock/close/delete + fail-closed guards
    (let ((blk (make-hermetic-host-block-device-capability 'cf-blk)))
      (cf-assert-true! "blk-inst" (host-block-device-capability? blk))
      (with-host-block-device-capability blk
        (lambda ()
          (cf-assert-true! "open-empty-rej"
            (cf-rejects-error? (lambda () (host-block-device-open "" #t))))
          (cf-assert-true! "open-missing-rej"
            (cf-rejects-error? (lambda () (host-block-device-open "/missing.bin" #f))))
          (let ((dev  (host-block-device-open "/v/slab.bin" #t))
                (wbuf (u8vector 10 20 30 40 50 60 70 80))
                (rbuf (make-u8vector 8 0)))
            (cf-assert-true! "exists-yes" (hermetic-block-device-exists? blk "/v/slab.bin"))
            (cf-assert-false! "exists-no" (hermetic-block-device-exists? blk "/v/other.bin"))
            ;; Invalid whence and negative seek reject
            (cf-assert-true! "seek-bad-wh"
              (cf-rejects-error? (lambda () (host-block-device-seek dev 0 'cur))))
            (cf-assert-true! "seek-neg"
              (cf-rejects-error? (lambda () (host-block-device-seek dev -1 'set))))
            ;; Invalid lock mode rejects
            (cf-assert-true! "lock-bad-mode"
              (cf-rejects-error? (lambda () (host-block-device-lock! dev 'bogus))))
            ;; Valid lock, seek, write, OOB write slice rejection (cursor preserved!)
            (cf-assert-true! "lock-ex" (host-block-device-lock! dev 'exclusive))
            (cf-assert-eq!   "seek-8"  (host-block-device-seek dev 8 'set) 8)
            (cf-assert-true! "wr-oob-neg"
              (cf-rejects-error? (lambda () (host-block-device-write dev wbuf -1 4))))
            (cf-assert-true! "wr-oob-inv"
              (cf-rejects-error? (lambda () (host-block-device-write dev wbuf 5 3))))
            (cf-assert-true! "wr-oob-end"
              (cf-rejects-error? (lambda () (host-block-device-write dev wbuf 0 9))))
            ;; Cursor still at 8 after rejected OOB writes
            (cf-assert-eq!   "wr-ok"   (host-block-device-write dev wbuf 0 8) 8)
            (cf-assert-eq!   "seek-e"  (host-block-device-seek dev 0 'end) 16)
            (cf-assert-true! "unlock"  (host-block-device-unlock! dev))

            ;; Attach handle reads exact written slice & rejects OOB read
            (let ((dev2 (host-block-device-open "/v/slab.bin" #f)))
              (cf-assert-true! "lock-sh" (host-block-device-lock! dev2 'shared))
              (cf-assert-eq!   "seek2-8" (host-block-device-seek dev2 8 'set) 8)
              (cf-assert-true! "rd-oob"
                (cf-rejects-error? (lambda () (host-block-device-read dev2 rbuf 0 9))))
              (cf-assert-eq!   "rd-ok"   (host-block-device-read dev2 rbuf 0 8) 8)
              (cf-assert-eq!   "rd-b0"   (u8vector-ref rbuf 0) 10)
              (cf-assert-eq!   "rd-b7"   (u8vector-ref rbuf 7) 80)
              (cf-assert-true! "unlk2"   (host-block-device-unlock! dev2))
              ;; Exact-once close & post-close fail-closed
              (cf-assert-true!  "cl2-1"  (host-block-device-close! dev2))
              (cf-assert-false! "cl2-2"  (host-block-device-close! dev2))
              (cf-assert-eq!    "rd-cl"  (host-block-device-read dev2 rbuf 0 4) 0)
              (cf-assert-eq!    "wr-cl"  (host-block-device-write dev2 wbuf 0 4) 0)
              (cf-assert-false! "lk-cl"  (host-block-device-lock! dev2 'shared))
              (cf-assert-true!  "sk-cl"
                (cf-rejects-error? (lambda () (host-block-device-seek dev2 0 'set)))))
            (cf-assert-true! "cl1" (host-block-device-close! dev))
            (cf-assert-true! "del" (hermetic-block-device-delete! blk "/v/slab.bin"))
            (cf-assert-false! "del-gone" (hermetic-block-device-exists? blk "/v/slab.bin"))))))

    ;; 4. Hermetic wake-pipe: open/notify/wait/drain/close + bad timeout rejection
    (let ((wp (make-hermetic-host-wake-pipe-capability 'cf-wake)))
      (cf-assert-true! "wp-inst" (host-wake-pipe-capability? wp))
      (with-host-wake-pipe-capability wp
        (lambda ()
          (let-values (((hdl sfd) (host-wake-pipe-open)))
            (cf-assert-true! "sfd-ge" (fx>= sfd 9000))
            (let ((buf (make-u8vector 16 0)))
              (cf-assert-true! "wait-neg-rej"
                (cf-rejects-error? (lambda () (host-wake-pipe-wait-input! hdl -0.1))))
              (cf-assert-true! "wait-nan-rej"
                (cf-rejects-error? (lambda () (host-wake-pipe-wait-input! hdl +nan.0))))
              (cf-assert-false! "wait-empty" (host-wake-pipe-wait-input! hdl 0.0))
              (cf-assert-true!  "notify-ok"  (host-wake-pipe-notify! hdl))
              (cf-assert-true!  "wait-ready" (host-wake-pipe-wait-input! hdl 0.01))
              (host-wake-pipe-drain! hdl buf)
              (cf-assert-false! "wait-drnd"  (host-wake-pipe-wait-input! hdl 0.0))
              (cf-assert-true!  "wcl-1"      (host-wake-pipe-close! hdl))
              (cf-assert-false! "wcl-2"      (host-wake-pipe-close! hdl))
              (cf-assert-false! "notify-cl"  (host-wake-pipe-notify! hdl))
              (cf-assert-false! "wait-cl"    (host-wake-pipe-wait-input! hdl 0.0))))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((blk (make-hermetic-host-block-device-capability 'p8-blk))
          (wp  (make-hermetic-host-wake-pipe-capability 'p8-wp)))
      (with-host-block-device-capability blk
        (lambda ()
          (let* ((p   (string-append "/w/" (number->string wid) "-" (number->string iter)))
                 (dev (host-block-device-open p #t))
                 (wb  (u8vector (fxand wid 255) (fxand iter 255) 7 9))
                 (rb  (make-u8vector 4 0)))
            (cf-assert-eq! "p8-wr" (host-block-device-write dev wb 0 4) 4)
            (cf-assert-eq! "p8-sk" (host-block-device-seek dev 0 'set) 0)
            (cf-assert-eq! "p8-rd" (host-block-device-read dev rb 0 4) 4)
            (cf-assert-eq! "p8-b0" (u8vector-ref rb 0) (fxand wid 255))
            (cf-assert-true! "p8-cl" (host-block-device-close! dev)))))
      (with-host-wake-pipe-capability wp
        (lambda ()
          (let-values (((hdl _sfd) (host-wake-pipe-open)))
            (cf-assert-true! "p8-wn" (host-wake-pipe-notify! hdl))
            (cf-assert-true! "p8-ww" (host-wake-pipe-wait-input! hdl 0.0))
            (cf-assert-true! "p8-wc" (host-wake-pipe-close! hdl)))))))

  check-state!:
  (lambda (st tag)
    (let ((scnt  (cf-state-int st "deviceSliceCount"))
          (bad?  (cf-state-bool st "oobSliceOrBadModeAdmitted"))
          (seal? (cf-state-bool st "hostDevicePortSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":slices") scnt 2)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (host-device-port-capability-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdHostDevicePortCapSafetySpec. args))
