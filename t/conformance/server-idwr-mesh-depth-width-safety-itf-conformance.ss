;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/cluster-gateway/depth-width-wavefront.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/depth-width-wavefront)

(include "conformance-funflow-runner.ss")

(.def (ServerIdwrMeshDepthWidthSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-idwr-mesh-depth-width-safety"
  source-path:          "server/http-plane/features/cluster-gateway/depth-width-wavefront.ss"
  boundary-probe-id:    "server-idwr-mesh-depth-width-safety:bounds"
  concurrency-probe-id: "server-idwr-mesh-depth-width-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Controller parameter validation & constructor fail-closed bounds
    (cf-assert-true!  "ctrl-ok-40"    (depth-width-controller-params-valid? 40 24 850))
    (cf-assert-true!  "ctrl-ok-edge"  (depth-width-controller-params-valid? 1 0 0))
    (cf-assert-true!  "ctrl-ok-top"   (depth-width-controller-params-valid? 30 30 1000))
    (cf-assert-false! "ctrl-bad-lay0" (depth-width-controller-params-valid? 0 0 850))
    (cf-assert-false! "ctrl-bad-minn" (depth-width-controller-params-valid? 40 -1 850))
    (cf-assert-false! "ctrl-bad-ming" (depth-width-controller-params-valid? 40 41 850))
    (cf-assert-false! "ctrl-bad-thn"  (depth-width-controller-params-valid? 40 24 -1))
    (cf-assert-false! "ctrl-bad-thg"  (depth-width-controller-params-valid? 40 24 1001))
    (cf-assert-false! "ctrl-bad-type" (depth-width-controller-params-valid? "40" 24 850))

    (let ((ctrl (make-depth-width-controller #f 40 24 850)))
      (cf-assert-eq!   "ctrl-tot"    (.@ ctrl total-layers) 40)
      (cf-assert-eq!   "ctrl-min"    (.@ ctrl min-exit-layer) 24)
      (cf-assert-eq!   "ctrl-thresh" (.@ ctrl exit-conf-threshold) 850)
      (cf-assert-true! "ctrl-err-0"  (cf-rejects-error? (lambda () (make-depth-width-controller #f 0 0 850))))
      (cf-assert-true! "ctrl-err-th" (cf-rejects-error? (lambda () (make-depth-width-controller #f 40 24 1200))))

      ;; 2. Fail-closed early-exit confidence gate
      (cf-assert-true!  "ee-allow-eq"   (depth-width-early-exit-allowed? 850 850))
      (cf-assert-true!  "ee-allow-hi"   (depth-width-early-exit-allowed? 920 850))
      (cf-assert-false! "ee-deny-lo"    (depth-width-early-exit-allowed? 849 850))
      (cf-assert-false! "ee-deny-neg"   (depth-width-early-exit-allowed? -1 0))
      (cf-assert-false! "ee-deny-gt1k"  (depth-width-early-exit-allowed? 1001 850))
      (cf-assert-false! "ee-deny-bth"   (depth-width-early-exit-allowed? 900 1001))
      (cf-assert-false! "ee-deny-type"  (depth-width-early-exit-allowed? #f 850))

      ;; 3. Fail-closed continuation tail-resume validator & escalation guard
      (cf-assert-true!  "res-ok-p0"     (depth-width-tail-resume-valid? 24 40 0))
      (cf-assert-true!  "res-ok-p1"     (depth-width-tail-resume-valid? 0 40 1))
      (cf-assert-true!  "res-ok-end"    (depth-width-tail-resume-valid? 40 40 0))
      (cf-assert-false! "res-bad-tot0"  (depth-width-tail-resume-valid? 0 0 0))
      (cf-assert-false! "res-bad-neg"   (depth-width-tail-resume-valid? -1 40 0))
      (cf-assert-false! "res-bad-oob"   (depth-width-tail-resume-valid? 41 40 0))
      (cf-assert-false! "res-bad-par2"  (depth-width-tail-resume-valid? 24 40 2))
      (cf-assert-false! "res-bad-parn"  (depth-width-tail-resume-valid? 24 40 -1))
      (cf-assert-false! "res-bad-type"  (depth-width-tail-resume-valid? #f 40 0))

      (let ((eids (make-u32vector 1 0))
            (wts  (make-f32vector 1 1.0)))
        (cf-assert-true! "esc-err-nonlist"
          (cf-rejects-error? (lambda () (escalate-zero-recompute-tail! ctrl #f eids wts 1 1 750 0 0))))
        (cf-assert-true! "esc-err-missing"
          (cf-rejects-error? (lambda () (escalate-zero-recompute-tail! ctrl '() eids wts 1 1 750 0 0))))
        (cf-assert-true! "esc-err-oob"
          (cf-rejects-error?
            (lambda ()
              (escalate-zero-recompute-tail!
                ctrl '((final-layer-idx . 99) (final-parity . 0)) eids wts 1 1 750 0 0))))
        (cf-assert-true! "esc-err-badpar"
          (cf-rejects-error?
            (lambda ()
              (escalate-zero-recompute-tail!
                ctrl '((final-layer-idx . 24) (final-parity . 3)) eids wts 1 1 750 0 0))))))

    ;; 4. IO status predicate & C admission gate
    (cf-assert-true!  "io-ok-1"   (depth-width-io-status-ok? 1))
    (cf-assert-false! "io-bad-0"  (depth-width-io-status-ok? 0))
    (cf-assert-false! "io-bad-n1" (depth-width-io-status-ok? -1))
    (cf-assert-false! "io-bad-f"  (depth-width-io-status-ok? #f))
    (cf-assert-true!  "adm-ok"    (idwr-depth-width-admitted? 0 0 128 8 1 0 0 1 1 0))
    (cf-assert-false! "adm-nan"   (idwr-depth-width-admitted? 0 0 128 8 1 0 0 1 1 1))
    (cf-assert-false! "adm-anon"  (idwr-depth-width-admitted? 4096 0 128 8 1 0 0 1 1 0))

    ;; 5. Unboxed flonum relative-PPM parity with fail-closed length & NaN/Inf guards
    (let ((v0   (f32vector))
          (vz   (f32vector 0.0 0.0 0.0))
          (va   (f32vector 1.0 0.0))
          (vb   (f32vector 1.01 0.0))
          (vsh  (f32vector 1.0))
          (vnan (f32vector +nan.0 0.0))
          (vinf (f32vector 1.0 +inf.0)))
      (cf-assert-eq!   "ppm-empty"   (f32vector-rel-ppm v0 v0) 0)
      (cf-assert-eq!   "ppm-zero"    (f32vector-rel-ppm vz vz) 0)
      (cf-assert-eq!   "ppm-exact"   (f32vector-rel-ppm va va) 0)
      (cf-assert-true! "ppm-1pct-lo" (fx>= (f32vector-rel-ppm va vb) 9900))
      (cf-assert-true! "ppm-1pct-hi" (fx<= (f32vector-rel-ppm va vb) 10100))
      (cf-assert-true! "ppm-len-err" (cf-rejects-error? (lambda () (f32vector-rel-ppm va vsh))))
      (cf-assert-true! "ppm-nan-err" (cf-rejects-error? (lambda () (f32vector-rel-ppm vnan va))))
      (cf-assert-true! "ppm-inf-err" (cf-rejects-error? (lambda () (f32vector-rel-ppm va vinf))))))

  state-check!:
  (lambda (st _idx)
    (let* ((tot    (cf-jint  (cf-jref st "totalLayers")))
           (min-e  (cf-jint  (cf-jref st "minExitLayer")))
           (thresh (cf-jint  (cf-jref st "confThreshold")))
           (res-l  (cf-jint  (cf-jref st "resumeLayer")))
           (par    (cf-jint  (cf-jref st "parity")))
           (fin    (cf-jbool (cf-jref st "finiteOk")))
           (uo     (cf-jbool (cf-jref st "unsafeObserved")))
           (ctrl   (make-depth-width-controller #f tot min-e thresh)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-fin"       fin)
      (cf-assert-true!  "st-ctrl-ok"   (depth-width-controller-params-valid? tot min-e thresh))
      (cf-assert-true!  "st-res-ok"    (depth-width-tail-resume-valid? res-l tot par))
      (cf-assert-eq!    "st-tot"       (.@ ctrl total-layers) tot)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((tot   (fx+ 16 (fxmodulo (fx+ wid it) 25)))
           (min-e (fxquotient tot 2))
           (ctrl  (make-depth-width-controller #f tot min-e 850))
           (va    (f32vector 2.0 4.0))
           (vb    (f32vector 2.0 4.0)))
      (cf-assert-eq!   "w-tot"  (.@ ctrl total-layers) tot)
      (cf-assert-eq!   "w-ppm"  (f32vector-rel-ppm va vb) 0)
      (cf-assert-true! "w-exit" (depth-width-early-exit-allowed? 900 850))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((tot   (cf-jint (cf-jref final-st "totalLayers")))
           (res-l (cf-jint (cf-jref final-st "resumeLayer")))
           (par   (cf-jint (cf-jref final-st "parity"))))
      (cf-assert-false! "attack-bad-resume-rejected"
        (depth-width-tail-resume-valid? res-l tot par))
      (cf-assert-true! "attack-nan-ppm-rejected"
        (cf-rejects-error? (lambda () (f32vector-rel-ppm (f32vector +nan.0 1.0) (f32vector 1.0 1.0))))))))

(def (main . args)
  (conformance-funflow-main! ServerIdwrMeshDepthWidthSafetySpec. args))
