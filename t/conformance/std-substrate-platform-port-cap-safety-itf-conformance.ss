;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/substrate-platform-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/substrate-platform-port-capability)

(include "conformance-funflow-runner.ss")

(.def (StdSubstratePlatformPortCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-substrate-platform-port-cap-safety"
  source-path:          "std/contracts/substrate-platform-port-capability.ss"
  boundary-probe-id:    "std-substrate-platform-port-cap-safety:bounds"
  concurrency-probe-id: "std-substrate-platform-port-cap-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed 8-slice registry & O(1) slice lookup
    (cf-assert-true!  "cap-sealed" (substrate-platform-port-capability-sealed?))
    (cf-assert-eq!    "slice-cnt"  (substrate-port-slice-count) 8)
    (for-each (lambda (s) (cf-assert-true! "slice-ok" (substrate-port-slice-known? s)))
              +substrate-port-slice-names+)
    (cf-assert-false! "slice-unk"  (substrate-port-slice-known? 'substrate.unknown))
    (cf-assert-false! "slice-str"  (substrate-port-slice-known? "substrate.profile-bundle-port"))

    ;; 2. Profile bundle port CAS-COW install, fail-closed rejections, rollback & reset
    (let ((pb (make-hermetic-profile-bundle-port 'hermetic-pb-test)))
      (cf-assert-true! "pb-pred" (profile-bundle-port-capability? pb))
      (with-profile-bundle-port-capability pb
        (lambda ()
          (cf-assert-eq! "pb-init-dig" (substrate-profile-bundle-active-digest) 0)
          (cf-assert-eq! "pb-init-pol" (substrate-profile-bundle-active-policy-digest) 0)
          (cf-assert-eq! "pb-init-gen" (substrate-profile-bundle-active-generation) 0)
          (cf-assert-eq! "pb-init-rb"  (substrate-profile-bundle-rollback!) 0)
          ;; Fail-closed parameter rejections
          (cf-assert-eq! "pb-bad-gen0" (substrate-profile-bundle-install-atomic-u32! #f 1 64 #f 1 0 0 1 2 3 44 55) 0)
          (cf-assert-eq! "pb-bad-kr0"  (substrate-profile-bundle-install-atomic-u32! #f 0 64 #f 1 0 1 1 2 3 44 55) 0)
          (cf-assert-eq! "pb-bad-sram" (substrate-profile-bundle-install-atomic-u32! #f 1 -1 #f 1 0 1 1 2 3 44 55) 0)
          (cf-assert-eq! "pb-bad-pw0"  (substrate-profile-bundle-install-atomic-u32! #f 1 64 #f 0 0 1 1 2 3 44 55) 0)
          (cf-assert-eq! "pb-bad-r0"   (substrate-profile-bundle-install-atomic-u32! #f 1 64 #f 1 2 1 1 2 3 44 55) 0)
          (cf-assert-eq! "pb-still-0"  (substrate-profile-bundle-active-generation) 0)
          ;; Valid installs + rollback + reset
          (cf-assert-eq! "pb-ins-1"    (substrate-profile-bundle-install-atomic-u32! #f 1 64 #f 1 0 1 1 2 3 44 55) 1)
          (cf-assert-eq! "pb-ins-2"    (substrate-profile-bundle-install-atomic-u32! #f 2 64 #f 2 1 2 1 2 3 66 77) 1)
          (cf-assert-eq! "pb-act-dig"  (substrate-profile-bundle-active-digest) 77)
          (cf-assert-eq! "pb-act-pol"  (substrate-profile-bundle-active-policy-digest) 66)
          (cf-assert-eq! "pb-act-gen"  (substrate-profile-bundle-active-generation) 2)
          (cf-assert-eq! "pb-rb-1"     (substrate-profile-bundle-rollback!) 1)
          (cf-assert-eq! "pb-rb-dig"   (substrate-profile-bundle-active-digest) 55)
          (cf-assert-eq! "pb-rb-gen"   (substrate-profile-bundle-active-generation) 1)
          (cf-assert-eq! "pb-rb-cnt"   (substrate-profile-bundle-rollback-count) 1)
          (cf-assert-eq! "pb-rb-2"     (substrate-profile-bundle-rollback!) 0)
          (substrate-profile-bundle-reset!)
          (cf-assert-eq! "pb-rst-dig"  (substrate-profile-bundle-active-digest) 0)
          (cf-assert-eq! "pb-rst-cnt"  (substrate-profile-bundle-rollback-count) 0))))

    ;; 3. Fail-closed typed slice override validation on make-hermetic-substrate-ports
    (let ((pb (make-hermetic-profile-bundle-port 'hermetic-wrong-slot))
          (pc (make-hermetic-platform-catalog-port 'hermetic-cat-wrong)))
      (cf-assert-true! "bad-se" (cf-rejects-error? (lambda () (make-hermetic-substrate-ports sparse-expert-cap: pb))))
      (cf-assert-true! "bad-dr" (cf-rejects-error? (lambda () (make-hermetic-substrate-ports dispatch-cap: pb))))
      (cf-assert-true! "bad-sr" (cf-rejects-error? (lambda () (make-hermetic-substrate-ports slice-cap: pb))))
      (cf-assert-true! "bad-mf" (cf-rejects-error? (lambda () (make-hermetic-substrate-ports memory-floor-cap: pb))))
      (cf-assert-true! "bad-ho" (cf-rejects-error? (lambda () (make-hermetic-substrate-ports hybrid-offload-cap: pb))))
      (cf-assert-true! "bad-ep" (cf-rejects-error? (lambda () (make-hermetic-substrate-ports exec-platform-cap: pb))))
      (cf-assert-true! "bad-pc" (cf-rejects-error? (lambda () (make-hermetic-substrate-ports catalog-cap: pb))))
      (cf-assert-true! "bad-pb" (cf-rejects-error? (lambda () (make-hermetic-substrate-ports profile-bundle-cap: pc))))
      (cf-assert-true! "bad-with" (cf-rejects-error? (lambda () (with-hermetic-substrate-ports pb (lambda () #t))))))

    ;; 4. Composite 8-slice hermetic world binding + zero-alloc hermetic audit
    (let* ((w-herm (make-hermetic-substrate-ports id: 'hermetic-world-1))
           (non-h  (make-hermetic-profile-bundle-port 'native-nonhermetic-pb))
           (w-mix  (make-hermetic-substrate-ports id: 'hermetic-world-mix profile-bundle-cap: non-h)))
      (cf-assert-true! "w-pred" (hermetic-substrate-ports? w-herm))
      (with-hermetic-substrate-ports w-herm
        (lambda ()
          (cf-assert-true! "all-herm-t" (substrate-ports-all-hermetic?))
          (let ((aud (substrate-ports-audit-active-slices)))
            (cf-assert-eq! "aud-len" (length aud) 8)
            (for-each (lambda (row) (cf-assert-true! "aud-row" (caddr row))) aud))
          (with-hermetic-substrate-ports w-mix
            (lambda ()
              (cf-assert-false! "all-herm-f" (substrate-ports-all-hermetic?))))
          (cf-assert-true! "all-herm-restored" (substrate-ports-all-hermetic?))))))

  concurrency-check!:
  (lambda ()
    (let ((pb (make-hermetic-profile-bundle-port 'hermetic-pb-conc)))
      (let ((threads
             (let lp ((i 0) (acc '()))
               (if (fx>= i 8)
                 acc
                 (lp (fx+ i 1)
                     (cons (spawn
                             (lambda ()
                               (with-profile-bundle-port-capability pb
                                 (lambda ()
                                   (let k ((j 0))
                                     (when (fx< j 20)
                                       (cf-assert-true! "c-sealed" (substrate-platform-port-capability-sealed?))
                                       (cf-assert-eq! "c-ins"
                                         (substrate-profile-bundle-install-atomic-u32! #f 1 64 #f 1 0 (fx+ j 1) 1 2 3 10 20)
                                         1)
                                       (cf-assert-eq! "c-rej"
                                         (substrate-profile-bundle-install-atomic-u32! #f 1 64 #f 1 0 0 1 2 3 10 20)
                                         0)
                                       (k (fx+ j 1))))))))
                           acc))))))
        (for-each thread-join! threads))))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "sliceCount"))
          (bad? (cf-state-bool st "badGenOrWrongCapAdmitted"))
          (sld? (cf-state-bool st "portCapSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 8)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdSubstratePlatformPortCapSafetySpec. args))
