;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/substrate-residency-port-capability.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/substrate-residency-port-capability)

(include "conformance-funflow-runner.ss")

(.def (StdSubstrateResidencyPortCapSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-substrate-residency-port-cap-safety"
  source-path:          "std/contracts/substrate-residency-port-capability.ss"
  boundary-probe-id:    "std-substrate-residency-port-cap-safety:bounds"
  concurrency-probe-id: "std-substrate-residency-port-cap-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed O(1) slice registry & count
    (cf-assert-true!  "cap-sealed"  (substrate-residency-port-capability-sealed?))
    (cf-assert-eq!    "slice-cnt"   (substrate-residency-port-slice-count) 5)
    (cf-assert-true!  "sl-se"       (substrate-residency-port-slice-known? 'substrate.sparse-expert-port))
    (cf-assert-true!  "sl-disp"     (substrate-residency-port-slice-known? 'substrate.dispatch-residency-port))
    (cf-assert-true!  "sl-slice"    (substrate-residency-port-slice-known? 'substrate.slice-residency-port))
    (cf-assert-true!  "sl-floor"    (substrate-residency-port-slice-known? 'substrate.memory-floor-port))
    (cf-assert-true!  "sl-hybrid"   (substrate-residency-port-slice-known? 'substrate.hybrid-offload-port))
    (cf-assert-false! "sl-unk"      (substrate-residency-port-slice-known? 'substrate.unknown))
    (cf-assert-false! "sl-str"      (substrate-residency-port-slice-known? "substrate.sparse-expert-port"))

    ;; 2. Slice 1: Sparse Expert Residency Port
    (let ((se (make-hermetic-sparse-expert-residency-port 'test-se)))
      (cf-assert-true! "se-pred" (sparse-expert-residency-port-capability? se))
      (with-sparse-expert-residency-port-capability se
        (lambda ()
          (let ((ctrl (substrate-sparse-expert-create-controller 4096)))
            (cf-assert-eq! "se-bud" (.@ ctrl budget-bytes) 4096)
            (cf-assert-eq! "se-sp"  (car (substrate-sparse-expert-register-spine! ctrl 'spine-a 512)) 'spine-a)
            (cf-assert-eq! "se-ex"  (car (substrate-sparse-expert-register! ctrl 0 3 256)) 0)
            (cf-assert-eq! "se-p0"  (substrate-sparse-expert-partition-micro-waves 1024 '()) '())
            (cf-assert-eq! "se-p1"  (length (substrate-sparse-expert-partition-micro-waves 1024 '(a b))) 1)
            (cf-assert-true! "se-nbud" (cf-rejects-error? (lambda () (substrate-sparse-expert-create-controller -1))))
            (cf-assert-true! "se-nsp"  (cf-rejects-error? (lambda () (substrate-sparse-expert-register-spine! ctrl 's -1))))
            (cf-assert-true! "se-nlay" (cf-rejects-error? (lambda () (substrate-sparse-expert-register! ctrl -1 0 10))))
            (cf-assert-true! "se-nexp" (cf-rejects-error? (lambda () (substrate-sparse-expert-register! ctrl 0 -1 10))))
            (cf-assert-true! "se-nbsz" (cf-rejects-error? (lambda () (substrate-sparse-expert-register! ctrl 0 0 -1))))
            (cf-assert-true! "se-npb"  (cf-rejects-error? (lambda () (substrate-sparse-expert-partition-micro-waves -1 '(a))))))))
      (cf-assert-true! "se-wbad" (cf-rejects-error? (lambda () (with-sparse-expert-residency-port-capability 'bad (lambda () #t))))))

    ;; 3. Slice 2: Dispatch Residency Port
    (let ((dp (make-hermetic-dispatch-residency-port 'test-dp)))
      (cf-assert-true! "dp-pred" (dispatch-residency-port-capability? dp))
      (with-dispatch-residency-port-capability dp
        (lambda ()
          (let ((gov (substrate-dispatch-default-governor)))
            ((.@ gov record-fanout-deny!))
            ((.@ gov record-mode-spec-collapse!))
            ((.@ gov record-shield-pin-demotion!))
            ((.@ gov record-shield-ttl-clamp!))
            (cf-assert-eq! "dp-fd" ((.@ gov fanout-denies-count)) 1)
            (cf-assert-eq! "dp-sc" ((.@ gov spec-collapses-count)) 1))
          (cf-assert-true!  "dp-fan-ok"  (substrate-dispatch-fanout-admissible? #t 0 #t 4))
          (cf-assert-false! "dp-fan-p2"  (substrate-dispatch-fanout-admissible? #t 2 #t 4))
          (cf-assert-false! "dp-fan-neg" (substrate-dispatch-fanout-admissible? #t -1 #t 4))
          (cf-assert-false! "dp-fan-n0"  (substrate-dispatch-fanout-admissible? #t 0 #t 0))
          (cf-assert-eq!    "dp-cap-ok"  (substrate-dispatch-adaptive-spec-cap 8 #t 1) 8)
          (cf-assert-eq!    "dp-cap-neg" (substrate-dispatch-adaptive-spec-cap -3 #t 0) 0)
          (cf-assert-eq!    "dp-cap-pneg" (substrate-dispatch-adaptive-spec-cap 8 #t -1) 0)
          (cf-assert-true!  "dp-pin-0"   (substrate-dispatch-cartridge-pin-admissible? #t 0))
          (cf-assert-false! "dp-pin-1"   (substrate-dispatch-cartridge-pin-admissible? #t 1))
          (cf-assert-eq!    "dp-ttl-req" (substrate-dispatch-shield-ttl-ms 500 200 #f #t 0) 500)
          (cf-assert-eq!    "dp-ttl-crt" (substrate-dispatch-shield-ttl-ms 0 200 #f #t 1) 200)
          (cf-assert-eq!    "dp-ttl-neg" (substrate-dispatch-shield-ttl-ms -1 -5 #f #t 0) 0)
          (cf-assert-eq!    "dp-ttl-pn"  (substrate-dispatch-shield-ttl-ms 500 200 #f #t -1) 0))))

    ;; 4. Slice 3: Slice Residency Port
    (cf-assert-true! "sl-pl-neg" (cf-rejects-error? (lambda () (make-hermetic-slice-residency-port 'bad #t -1 #t))))
    (cf-assert-true! "sl-pl-hi"  (cf-rejects-error? (lambda () (make-hermetic-slice-residency-port 'bad #t 4 #t))))
    (let ((sp (make-hermetic-slice-residency-port 'test-sp #t 1 #t)))
      (cf-assert-true! "sp-pred" (slice-residency-port-capability? sp))
      (with-slice-residency-port-capability sp
        (lambda ()
          (let ((gov (substrate-slice-default-governor)))
            ((.@ gov record-l0-relief-hit!))
            ((.@ gov record-distill-skip!))
            ((.@ gov record-spec-verify-deny!))
            (cf-assert-eq! "sp-l0" ((.@ gov l0-relief-hits-count)) 1))
          (let-values (((ag pl ma) (substrate-slice-residency-state)))
            (cf-assert-true! "sp-ag" ag) (cf-assert-eq! "sp-pl" pl 1) (cf-assert-true! "sp-ma" ma))
          (cf-assert-eq!    "sp-av-ok"  (substrate-slice-avoided-dram-bytes 100 2) 612)
          (cf-assert-eq!    "sp-av-neg" (substrate-slice-avoided-dram-bytes -500 2) 512)
          (cf-assert-true!  "sp-ds-ok"  (substrate-slice-distill-admissible? #t 1 #t))
          (cf-assert-false! "sp-ds-neg" (substrate-slice-distill-admissible? #t -1 #t))
          (cf-assert-eq!    "sp-sv-ok"  (substrate-slice-spec-verify-cap 6 #t 0 #t) 6)
          (cf-assert-eq!    "sp-sv-neg" (substrate-slice-spec-verify-cap -2 #t 0 #t) 0)
          (cf-assert-eq!    "sp-wf-ok"  (substrate-slice-worker-fanout 4 #t 0 #t) 4)
          (cf-assert-eq!    "sp-wf-p2"  (substrate-slice-worker-fanout 4 #t 2 #t) 1))))

    ;; 5. Slice 4: Memory Floor Governor Port
    (cf-assert-true! "mf-mib0" (cf-rejects-error? (lambda () (make-hermetic-memory-floor-governor-port 'bad 0))))
    (let ((mf (make-hermetic-memory-floor-governor-port 'test-mf 4096)))
      (cf-assert-true! "mf-pred" (memory-floor-governor-port-capability? mf))
      (with-memory-floor-governor-port-capability mf
        (lambda ()
          (let* ((fg (cons 'hermetic-floor-gov 'ok))
                 (sp (cons 'hermetic-floor-spec 'model-a))
                 (v  (substrate-floor-admit-model! fg sp)))
            (cf-assert-true! "mf-g"   (substrate-floor-gov? fg))
            (cf-assert-eq!   "mf-mib" (substrate-floor-gov-effective-floor-mib fg) 4096)
            (cf-assert-true! "mf-sp"  (substrate-floor-model-spec? sp))
            (cf-assert-eq!   "mf-sid" (substrate-floor-model-spec-id sp) 'model-a)
            (cf-assert-true! "mf-va"  (substrate-floor-verdict-admitted? v))
            (cf-assert-eq!   "mf-vr"  (substrate-floor-verdict-reason v) 'hermetic-admitted)
            (cf-assert-true! "mf-rel" (substrate-floor-release-model! fg 'model-a))
            (cf-assert-true! "mf-act" (substrate-floor-register-model-actuator! fg 'model-a))
            (cf-assert-true! "mf-def" (substrate-floor-install-process-default! fg))
            (substrate-floor-bind-aux-track! fg 'aux-a)
            (cf-assert-eq!   "mf-aux" (cdr (substrate-floor-aux-track-binding)) 'aux-a)
            (cf-assert-true! "mf-ab"  (substrate-floor-acquire-wave-borrow! fg 'wave 'w1))
            (cf-assert-true! "mf-rb"  (substrate-floor-release-wave-borrow! fg 'wave 'w1))
            (cf-assert-eq!   "mf-cls" (substrate-floor-close! fg) 0)))))

    ;; 6. Slice 5: Hybrid Compute Offload Router Port
    (let ((ho (make-hermetic-hybrid-offload-router-port 'test-ho)))
      (cf-assert-true! "ho-pred" (hybrid-offload-router-port-capability? ho))
      (with-hybrid-offload-router-port-capability ho
        (lambda ()
          (let ((r (substrate-hybrid-make-offload-router 24 8 1024 2048 8192)))
            (cf-assert-eq! "ho-nl" (.@ r n-layers) 24)
            (cf-assert-eq! "ho-ne" (.@ r n-experts) 8))
          (cf-assert-true! "ho-nl0"  (cf-rejects-error? (lambda () (substrate-hybrid-make-offload-router 0 8 1024 2048 8192))))
          (cf-assert-true! "ho-ne0"  (cf-rejects-error? (lambda () (substrate-hybrid-make-offload-router 24 0 1024 2048 8192))))
          (cf-assert-true! "ho-p0n"  (cf-rejects-error? (lambda () (substrate-hybrid-make-offload-router 24 8 -1 2048 8192))))
          (cf-assert-true! "ho-p1n"  (cf-rejects-error? (lambda () (substrate-hybrid-make-offload-router 24 8 1024 -1 8192))))
          (cf-assert-true! "ho-budn" (cf-rejects-error? (lambda () (substrate-hybrid-make-offload-router 24 8 1024 2048 -1))))))))

  concurrency-check!:
  (lambda ()
    (let ((ts (let lp ((i 0) (acc '()))
                (if (>= i 8) acc
                    (lp (+ i 1)
                        (cons (spawn
                                (lambda ()
                                  (let ((se (make-hermetic-sparse-expert-residency-port 'conc-se))
                                        (dp (make-hermetic-dispatch-residency-port 'conc-dp)))
                                    (let run ((j 0))
                                      (when (< j 40)
                                        (unless (substrate-residency-port-capability-sealed?)
                                          (error "concurrency: unsealed"))
                                        (with-sparse-expert-residency-port-capability se
                                          (lambda ()
                                            (let ((c (substrate-sparse-expert-create-controller 1024)))
                                              (substrate-sparse-expert-register-spine! c 'sp 64))))
                                        (with-dispatch-residency-port-capability dp
                                          (lambda ()
                                            (unless (substrate-dispatch-fanout-admissible? #t 0 #t 2)
                                              (error "concurrency: fanout"))))
                                        (run (+ j 1)))))))
                              acc))))))
      (for-each thread-join! ts)))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "residencySliceCount"))
          (bad? (cf-state-bool st "negBudgetOrPlvlAdmitted"))
          (sld? (cf-state-bool st "portCapSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 5)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdSubstrateResidencyPortCapSafetySpec. args))
