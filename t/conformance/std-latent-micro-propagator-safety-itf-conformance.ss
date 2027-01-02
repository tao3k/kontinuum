;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/algorithms/latent-micro-propagator.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator)

(include "conformance-funflow-runner.ss")

(def (%make-sample-h len)
  (let ((v (make-f32vector len 0.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i len) v)
      (f32vector-set! v i (exact->inexact (fx+ 1 (fxmodulo i 7)))))))

(.def (StdLatentMicroPropagatorSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-latent-micro-propagator-safety"
  source-path:          "std/algorithms/latent-micro-propagator.ss"
  boundary-probe-id:    "std-latent-micro-propagator-safety:bounds"
  concurrency-probe-id: "std-latent-micro-propagator-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed state, constants & pure bounds predicates
    (cf-assert-true!  "sealed"    (latent-micro-propagator-sealed?))
    (cf-assert-eq!    "def-dim"   +latent-default-dim+ 64)
    (cf-assert-eq!    "def-cap"   +latent-default-active-cap+ 2048)
    (cf-assert-eq!    "bg-slots"  +latent-bigram-slots+ 4096)
    (cf-assert-true!  "dims-ok"   (latent-propagator-dims-valid? 64 512))
    (cf-assert-false! "dims-lo"   (latent-propagator-dims-valid? 8 512))
    (cf-assert-false! "dims-hi"   (latent-propagator-dims-valid? 256 512))
    (cf-assert-false! "cap-lo"    (latent-propagator-dims-valid? 64 32))
    (cf-assert-true!  "sk-ok"     (latent-sketch-bounds-valid? 256 0 256 64 64))
    (cf-assert-false! "sk-negoff" (latent-sketch-bounds-valid? 256 -1 64 64 64))
    (cf-assert-false! "sk-h0"     (latent-sketch-bounds-valid? 256 0 0 64 64))
    (cf-assert-false! "sk-oob"    (latent-sketch-bounds-valid? 256 200 64 64 64))
    (cf-assert-false! "sk-d0"     (latent-sketch-bounds-valid? 256 0 64 64 0))
    (cf-assert-false! "sk-doob"   (latent-sketch-bounds-valid? 256 0 64 32 64))

    ;; 2. Slice sketch unit-norm + fail-closed OOB guard (both stride32 and non-stride32)
    (let ((h32 (%make-sample-h 512))
          (out64 (make-f64vector 64 0.0))
          (out24 (make-f64vector 24 0.0)))
      (latent-sketch-hidden-into! h32 512 out64 64)
      (let ((norm2 (let lp ((i 0) (s 0.0))
                     (if (fx>= i 64) s
                       (let ((v (f64vector-ref out64 i))) (lp (fx+ i 1) (+ s (* v v))))))))
        (cf-assert-true! "norm64" (and (> norm2 0.99) (< norm2 1.01))))
      (latent-sketch-hidden-slice-into! h32 32 128 out24 24)
      (let ((norm2 (let lp ((i 0) (s 0.0))
                     (if (fx>= i 24) s
                       (let ((v (f64vector-ref out24 i))) (lp (fx+ i 1) (+ s (* v v))))))))
        (cf-assert-true! "norm24" (and (> norm2 0.99) (< norm2 1.01))))
      (cf-assert-true! "oob-off"  (cf-rejects-error? (lambda () (latent-sketch-hidden-slice-into! h32 -1 64 out64 64))))
      (cf-assert-true! "oob-len"  (cf-rejects-error? (lambda () (latent-sketch-hidden-slice-into! h32 480 64 out64 64))))
      (cf-assert-true! "oob-out"  (cf-rejects-error? (lambda () (latent-sketch-hidden-slice-into! h32 0 64 out24 64)))))

    ;; 3. Core lifecycle: reset (ring shift > 16), observe, propose, closed-set rank, prefix spine, overlap actor
    (let* ((st (make-latent-propagator-core 32 128 #f))
           (h  (%make-sample-h 128))
           (out (make-s32vector 8 0))
           (leg (s32vector 10 20 30 40)))
      (cf-assert-true! "mem-pos"  (> (latent-propagator-memory-bytes st) 0))
      (latent-propagator-reset! st '(1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18))
      (cf-assert-eq!   "ring-cap" (latent-propagator-state-ctx-len st) 16)
      (do ((i 0 (fx+ i 1))) ((fx>= i 18))
        (latent-propagator-observe-verified! st (fx+ 10 (fxmodulo i 4)) h 128))
      (let ((n (latent-propagator-propose-into! st 4 out 0.0 7)))
        (cf-assert-true! "prop-ok" (and (fx>= n 0) (fx<= n 4))))
      (cf-assert-eq!   "prop-0"   (latent-propagator-propose-into! st 0 out 0.0 0) 0)
      ;; Closed-set ranker (including NaN temp fail-safe, finite second-best score, empty & singleton)
      (let-values (((bt bs ss) (latent-propagator-rank-closed-set st leg 4 +nan.0 1)))
        (cf-assert-true! "rk-nan-ok" (and (fx>= bt 0) (flfinite? bs) (flfinite? ss))))
      (let-values (((bt0 _s0 _s1) (latent-propagator-rank-closed-set st leg 0 0.0 0)))
        (cf-assert-eq! "rk-empty" bt0 -1))
      (let-values (((bt1 _s0 _s1) (latent-propagator-rank-closed-set st leg 1 0.0 0)))
        (cf-assert-eq! "rk-one" bt1 10))
      ;; Prefix spine (valid + fail-closed invalid W/target-m/buffers)
      (let* ((W 4)
             (hbuf (%make-sample-h (fx* W 32)))
             (toks (s32vector 10 11 12 13))
             (pars (s32vector -1 0 0 1))
             (sp   (latent-propagator-select-prefix-spine st hbuf 32 toks pars W 2 #f)))
        (cf-assert-eq! "sp-len" (u32vector-length sp) 2)
        (cf-assert-eq! "sp-0"   (u32vector-ref sp 0) 0))
      (cf-assert-true! "sp-w0"   (cf-rejects-error? (lambda () (latent-propagator-select-prefix-spine st #f 32 #f #f 0 1 #f))))
      (cf-assert-true! "sp-m0"   (cf-rejects-error? (lambda () (latent-propagator-select-prefix-spine st #f 32 #f #f 4 0 #f))))
      (cf-assert-true! "sp-str0" (cf-rejects-error? (lambda () (latent-propagator-select-prefix-spine st h 0 (s32vector 1 2) (s32vector -1 0) 2 1 #f))))
      ;; Overlap actor launch -> join -> close -> post-close sentinel
      (let* ((hdl (latent-propagator-launch-overlap! st 4 0.0 1))
             (res (latent-propagator-join-overlap! st hdl)))
        (cf-assert-true! "ov-list" (list? res))
        (cf-assert-eq!   "ov-sp1"  (latent-propagator-state-ov-spawns st) 1))
      (latent-propagator-close-overlap! st)
      (let* ((hdl2 (latent-propagator-launch-overlap! st 4 0.0 1))
             (res2 (latent-propagator-join-overlap! st hdl2)))
        (cf-assert-eq! "ov-cl-seq" (latent-overlap-handle-seq hdl2) -1)
        (cf-assert-true! "ov-cl-nil" (null? res2)))
      (reset-latent-micro-propagator-fault-count!)
      (cf-assert-eq! "flt-0" (latent-micro-propagator-fault-count) 0)))

  worker-step!:
  (lambda (_ctx wid iter)
    (let ((h (%make-sample-h 128))
          (out (make-f64vector 32 0.0)))
      (cf-assert-true!  "p8-sealed" (latent-micro-propagator-sealed?))
      (cf-assert-true!  "p8-bounds" (latent-sketch-bounds-valid? 128 0 128 32 32))
      (cf-assert-false! "p8-oob"    (latent-sketch-bounds-valid? 128 96 64 32 32))
      (latent-sketch-hidden-slice-into! h 0 128 out 32)
      (cf-assert-true!  "p8-fin"    (flfinite? (f64vector-ref out (fxmodulo (fx+ wid iter) 32))))))

  check-state!:
  (lambda (st tag)
    (let ((dim   (cf-state-int  st "defaultDim"))
          (bad?  (cf-state-bool st "oobSketchOrBadTreeAdmitted"))
          (seal? (cf-state-bool st "latentPropagatorSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":dim") dim 64)
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (latent-micro-propagator-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdLatentMicroPropagatorSafetySpec. args))
