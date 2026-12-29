;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/cluster-gateway/cegar-microslice-cbf.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cegar-microslice-cbf)

(include "conformance-funflow-runner.ss")

(.def (ServerIdwrCegarMicrosliceCbfSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-idwr-cegar-microslice-cbf-safety"
  source-path:          "server/http-plane/features/cluster-gateway/cegar-microslice-cbf.ss"
  boundary-probe-id:    "server-idwr-cegar-microslice-cbf-safety:bounds"
  concurrency-probe-id: "server-idwr-cegar-microslice-cbf-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed prototype & constants
    (cf-assert-true! "sealed" (cegar-microslice-cbf-sealed?))
    (cf-assert-eq!   "eng-id" (.@ CegarMicrosliceCbf. engine-id) 'cegar-microslice-cbf)

    ;; 2. Geometry validator: valid + every single boundary failure
    (cf-assert-true!  "g-ok"       (cegar-microslice-geometry-valid? 40 24 40 32 1024 2 4 850 4))
    (cf-assert-true!  "g-min-edge" (cegar-microslice-geometry-valid? 1 0 1 1 8 1 1 0 0))
    (cf-assert-true!  "g-max-edge" (cegar-microslice-geometry-valid? 40 0 40 32 64 4 4 1000 4))
    (cf-assert-false! "g-lay-0"    (cegar-microslice-geometry-valid? 0 0 1 32 1024 2 4 850 4))
    (cf-assert-false! "g-st-neg"   (cegar-microslice-geometry-valid? 40 -1 40 32 1024 2 4 850 4))
    (cf-assert-false! "g-st-eq"    (cegar-microslice-geometry-valid? 40 24 24 32 1024 2 4 850 4))
    (cf-assert-false! "g-end-gt"   (cegar-microslice-geometry-valid? 40 24 41 32 1024 2 4 850 4))
    (cf-assert-false! "g-b-0"      (cegar-microslice-geometry-valid? 40 24 40 0 1024 2 4 850 4))
    (cf-assert-false! "g-b-33"     (cegar-microslice-geometry-valid? 40 24 40 33 1056 2 4 850 4))
    (cf-assert-false! "g-flen-0"   (cegar-microslice-geometry-valid? 40 24 40 32 0 2 4 850 4))
    (cf-assert-false! "g-flen-mod" (cegar-microslice-geometry-valid? 40 24 40 32 1025 2 4 850 4))
    (cf-assert-false! "g-kmin-0"   (cegar-microslice-geometry-valid? 40 24 40 32 1024 0 4 850 4))
    (cf-assert-false! "g-k-inv"    (cegar-microslice-geometry-valid? 40 24 40 32 1024 5 4 850 4))
    (cf-assert-false! "g-tau-neg"  (cegar-microslice-geometry-valid? 40 24 40 32 1024 2 4 -1 4))
    (cf-assert-false! "g-tau-gt"   (cegar-microslice-geometry-valid? 40 24 40 32 1024 2 4 1001 4))
    (cf-assert-false! "g-cold-neg" (cegar-microslice-geometry-valid? 40 24 40 32 1024 2 4 850 -1))

    ;; 3. Lyapunov contraction parameter validator
    (cf-assert-true!  "l-ok"      (cegar-lyapunov-params-valid? 2 250 950))
    (cf-assert-true!  "l-edge"    (cegar-lyapunov-params-valid? 1 1000 1000))
    (cf-assert-false! "l-it-0"    (cegar-lyapunov-params-valid? 0 250 950))
    (cf-assert-false! "l-dmp-0"   (cegar-lyapunov-params-valid? 2 0 950))
    (cf-assert-false! "l-dmp-gt"  (cegar-lyapunov-params-valid? 2 1001 950))
    (cf-assert-false! "l-rho-0"   (cegar-lyapunov-params-valid? 2 250 0))
    (cf-assert-false! "l-rho-gt"  (cegar-lyapunov-params-valid? 2 250 1001))

    ;; 4. CBF barrier parameter validator
    (cf-assert-true!  "c-ok"      (cegar-cbf-barrier-params-valid? 128 512 4096))
    (cf-assert-true!  "c-zero"    (cegar-cbf-barrier-params-valid? 0 1 0))
    (cf-assert-false! "c-inc-neg" (cegar-cbf-barrier-params-valid? -1 512 4096))
    (cf-assert-false! "c-inc-nan" (cegar-cbf-barrier-params-valid? +nan.0 512 4096))
    (cf-assert-false! "c-lim-0"   (cegar-cbf-barrier-params-valid? 128 0 4096))
    (cf-assert-false! "c-lim-inf" (cegar-cbf-barrier-params-valid? 128 +inf.0 4096))
    (cf-assert-false! "c-hd-neg"  (cegar-cbf-barrier-params-valid? 128 512 -1))

    ;; 5. Contract admission predicate (admitted + fail-closed rejections)
    (cf-assert-true!  "adm-ok"
      (cegar-cbf-contract-admitted? 0 32 4 0 0 80 1 2 512 400 450 8192 0))
    (cf-assert-false! "adm-anon"
      (cegar-cbf-contract-admitted? 1 32 4 0 0 80 1 2 512 400 450 8192 0))
    (cf-assert-false! "adm-neg-anon"
      (cegar-cbf-contract-admitted? -1 32 4 0 0 80 1 2 512 400 450 8192 0))
    (cf-assert-false! "adm-dirty-0"
      (cegar-cbf-contract-admitted? 0 32 0 0 0 80 1 2 512 400 450 8192 0))
    (cf-assert-false! "adm-dirty-gt"
      (cegar-cbf-contract-admitted? 0 32 33 0 0 80 1 2 512 400 450 8192 0))
    (cf-assert-false! "adm-nan"
      (cegar-cbf-contract-admitted? 0 32 4 0 0 80 1 2 512 400 450 8192 1))
    (cf-assert-false! "adm-mtl-over"
      (cegar-cbf-contract-admitted? 0 32 4 0 0 80 1 2 512 600 450 8192 0))
    (cf-assert-false! "adm-neg-hr"
      (cegar-cbf-contract-admitted? 0 32 4 0 0 80 1 2 512 400 450 -1 0))

    ;; 6. Fail-closed rejections on closed handle and invalid entry parameters
    (let ((closed-sw (.o model-id: 'mock-closed
                         layers: 40
                         wave: 32
                         handle-box: (make-atomic-box #f)))
          (dummy-sw  (.o model-id: 'mock-dummy
                         layers: 40
                         wave: 32
                         handle-box: (make-atomic-box 'dummy-hdl)))
          (frame     (make-f32vector 1024 0.0))
          (eids      (make-u32vector 4096 0))
          (wts       (make-f32vector 4096 0.25)))
      (cf-assert-true! "park-closed"
        (cf-rejects-error? (lambda () (continuation-park! closed-sw 24 0 frame))))
      (cf-assert-true! "res-closed"
        (cf-rejects-error? (lambda () (cegar-microslice-resume! closed-sw frame 15 eids wts))))
      (cf-assert-true! "res-bad-geom"
        (cf-rejects-error? (lambda () (cegar-microslice-resume! dummy-sw frame 15 eids wts
                                        start-layer: 30 end-layer: 24))))
      (cf-assert-true! "res-small-out"
        (cf-rejects-error? (lambda () (cegar-microslice-resume! dummy-sw frame 15 eids wts
                                        out-merged-f32: (make-f32vector 16 0.0)))))
      (cf-assert-true! "res-zero-mask"
        (cf-rejects-error? (lambda () (cegar-microslice-resume! dummy-sw frame 0 eids wts))))
      (cf-assert-true! "lyap-bad-param"
        (cf-rejects-error? (lambda () (lyapunov-loop-probe! dummy-sw frame 15 eids wts
                                        damping-milli: 0))))
      (cf-assert-true! "lyap-zero-mask"
        (cf-rejects-error? (lambda () (lyapunov-loop-probe! dummy-sw frame 0 eids wts))))
      (cf-assert-true! "cbf-neg-inc"
        (cf-rejects-error? (lambda () (cbf-admit-or-breathe! dummy-sw -10 512))))
      (cf-assert-true! "cbf-zero-lim"
        (cf-rejects-error? (lambda () (cbf-admit-or-breathe! dummy-sw 100 0))))
      (cf-assert-true! "cbf-closed"
        (cf-rejects-error? (lambda () (cbf-admit-or-breathe! closed-sw 100 512))))))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((b (fx+ 1 (fxmodulo (fx+ wid iter) 32))))
      (cf-assert-true! "p8-sealed" (cegar-microslice-cbf-sealed?))
      (cf-assert-true! "p8-geom"   (cegar-microslice-geometry-valid? 40 24 40 b (fx* b 16) 2 4 850 4))
      (cf-assert-true! "p8-lyap"   (cegar-lyapunov-params-valid? 2 250 950))
      (cf-assert-true! "p8-cbf"    (cegar-cbf-barrier-params-valid? 64 512 4096))
      (cf-assert-true! "p8-adm"    (cegar-cbf-contract-admitted? 0 32 4 0 0 80 1 2 512 400 450 8192 0))))

  check-state!:
  (lambda (st tag)
    (let ((maxw  (cf-state-int st "maxWaveTokens"))
          (bad?  (cf-state-bool st "badGeomOrNegCbfAdmitted"))
          (seal? (cf-state-bool st "cegarCbfSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":max-wave") maxw 32)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (cegar-microslice-cbf-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerIdwrCegarMicrosliceCbfSafetySpec. args))
