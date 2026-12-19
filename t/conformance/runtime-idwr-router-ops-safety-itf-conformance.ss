;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/idwr-router-ops.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/idwr-router-ops)

(include "conformance-funflow-runner.ss")

(.def (RuntimeIdwrRouterOpsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-idwr-router-ops-safety"
  source-path:          "runtime/emmu-kv/idwr-router-ops.ss"
  boundary-probe-id:    "runtime-idwr-router-ops-safety:bounds"
  concurrency-probe-id: "runtime-idwr-router-ops-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed profile/trigger validators & profile admission
    (cf-assert-true!  "ops-sealed"   (idwr-router-ops-sealed?))
    (cf-assert-true!  "prof-1"       (idwr-valid-profile? 1))
    (cf-assert-true!  "prof-2"       (idwr-valid-profile? 2))
    (cf-assert-true!  "prof-3"       (idwr-valid-profile? 3))
    (cf-assert-false! "prof-0"       (idwr-valid-profile? 0))
    (cf-assert-false! "prof-4"       (idwr-valid-profile? 4))
    (cf-assert-false! "prof-sym"     (idwr-valid-profile? 'base))
    (cf-assert-true!  "trig-0"       (idwr-valid-trigger? 0))
    (cf-assert-true!  "trig-1"       (idwr-valid-trigger? 1))
    (cf-assert-true!  "trig-2"       (idwr-valid-trigger? 2))
    (cf-assert-true!  "trig-3"       (idwr-valid-trigger? 3))
    (cf-assert-true!  "trig-5"       (idwr-valid-trigger? 5))
    (cf-assert-false! "trig-4"       (idwr-valid-trigger? 4))
    (cf-assert-false! "trig-neg"     (idwr-valid-trigger? -1))
    (cf-assert-false! "trig-sym"     (idwr-valid-trigger? 'none))
    (cf-assert-eq! "adm-ok"    (idwr-profile-admitted 1 0 10 15) 1)
    (cf-assert-eq! "adm-tok0"  (idwr-profile-admitted 0 0 10 15) 0)
    (cf-assert-eq! "adm-enc1"  (idwr-profile-admitted 1 1 10 15) 0)
    (cf-assert-eq! "adm-gtmax" (idwr-profile-admitted 1 0 10 16) 0)
    (cf-assert-eq! "adm-over"  (idwr-profile-admitted 1 0 15 10) 0)
    (cf-assert-eq! "adm-neg"   (idwr-profile-admitted 1 0 -1 15) 0)

    ;; 2. Witness pack / unpack roundtrip & fail-closed
    (let* ((w    (idwr-witness-pack 4096 2 200 3 9))
           (out5 (make-u32vector 5 0)))
      (cf-assert-eq! "unp-ok"  (idwr-witness-unpack! w out5) 1)
      (cf-assert-eq! "unp-ro"  (u32vector-ref out5 0) 4096)
      (cf-assert-eq! "unp-pr"  (u32vector-ref out5 1) 2)
      (cf-assert-eq! "unp-cf"  (u32vector-ref out5 2) 200)
      (cf-assert-eq! "unp-tr"  (u32vector-ref out5 3) 3)
      (cf-assert-eq! "unp-fl"  (u32vector-ref out5 4) 9)
      (cf-assert-eq! "unp-neg" (idwr-witness-unpack! -1 out5) 0)
      (cf-assert-eq! "unp-sh"  (idwr-witness-unpack! w (make-u32vector 4 0)) 0)
      (cf-assert-eq! "pk-neg"  (idwr-witness-unpack! (idwr-witness-pack -5 1 10 0 1) out5) 1)
      (cf-assert-eq! "pk-zro"  (u32vector-ref out5 0) 0))

    ;; 3. idwr-interact-f32! valid + NaN/bounds rejection
    (let* ((opt-h (f32vector 0.1 0.2  0.9 0.8  -0.3 0.1))
           (wq    (f32vector 1.0 0.0  0.0 1.0))
           (wk    (f32vector 1.0 0.0  0.0 1.0))
           (wv    (f32vector 0.5 0.0  0.0 0.5))
           (hw    (f32vector 1.0 1.0))
           (out-p (make-f32vector 21 0.0))
           (out-m (make-u32vector 3 0)))
      (cf-assert-eq! "int-ok"  (idwr-interact-f32! opt-h wq wk wv hw 0.1 3 2 out-p out-m) 1)
      (cf-assert-eq! "int-k"   (u32vector-ref out-m 1) 3)
      (cf-assert-eq! "int-fl"  (u32vector-ref out-m 2) 1)
      (cf-assert-eq! "int-bst" (u32vector-ref out-m 0) 1)
      (cf-assert-true! "int-cf" (and (>= (f32vector-ref out-p 20) 0.0) (<= (f32vector-ref out-p 20) 1.0)))
      (cf-assert-eq! "int-k1"  (idwr-interact-f32! opt-h wq wk wv hw 0.1 1 2 out-p out-m) 0)
      (cf-assert-eq! "int-nan" (idwr-interact-f32! opt-h wq wk wv hw +nan.0 3 2 out-p out-m) 0))

    ;; 4. idwr-route-wave! opt0-escape, low-conf, shift-up, clause-lock, down, replay & invalid
    (let* ((in-p (make-f32vector 21 0.0))
           (in-m (u32vector 1 3 1))
           (fc   (f32vector 0.0 0.0 0.0))
           (bc   (f32vector 0.0 0.0 0.0))
           (ap   (u8vector 3 2 1))
           (out3 (make-u64vector 3 0)))
      (f32vector-set! in-p 0 0.05) (f32vector-set! in-p 1 0.90) (f32vector-set! in-p 2 0.05)
      (f32vector-set! in-p 20 0.85)
      ;; Shift up: cur=1 -> want=2 (conf 850 >= tau-up 700)
      (cf-assert-eq! "rt-up" (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 400 700 300 0 1 100 1 0 0 out3) 1)
      (cf-assert-eq! "rt-up-a" (u64vector-ref out3 0) 1)
      (cf-assert-eq! "rt-up-p" (u64vector-ref out3 1) 2)
      ;; Hysteresis hold when clause-open=1 and cur=3 -> want=2
      (cf-assert-eq! "rt-cl" (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 400 700 300 1 3 100 1 0 0 out3) 1)
      (cf-assert-eq! "rt-cl-p" (u64vector-ref out3 1) 3)
      ;; Low confidence escape (conf 200 < tau-escape 400)
      (f32vector-set! in-p 20 0.20)
      (cf-assert-eq! "rt-lc" (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 400 700 300 0 1 100 1 0 0 out3) 1)
      (cf-assert-eq! "rt-lc-p" (u64vector-ref out3 1) 3)
      ;; Replay witness override & invalid rec-slot=0 rejection
      (let ((rw (idwr-witness-pack 100 2 50 0 1)))
        (cf-assert-eq! "rt-rp"   (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 400 700 300 0 1 100 1 1 rw out3) 1)
        (cf-assert-eq! "rt-rp-p" (u64vector-ref out3 1) 2))
      (cf-assert-eq! "rt-rp0"  (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 400 700 300 0 1 100 1 1 0 out3) 0)
      ;; Bad thresholds (tau-up <= tau-down) & opt0 escape
      (cf-assert-eq! "rt-badt" (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 400 300 300 0 1 100 1 0 0 out3) 0)
      (f32vector-set! in-p 0 0.92) (f32vector-set! in-p 1 0.04) (f32vector-set! in-p 20 0.90)
      (cf-assert-eq! "rt-o0" (idwr-route-wave! in-p in-m fc bc ap 0.1 0.1 400 700 300 0 1 100 1 0 0 out3) 1)
      (cf-assert-eq! "rt-o0-p" (u64vector-ref out3 1) 3))

    ;; 5. Early exit, prefetch, option-tree, parasitic-halt, Brier, top1-agree, 5-lane governor
    (let* ((in-p (make-f32vector 21 0.0))
           (in-m (u32vector 1 3 1))
           (ee6  (make-u32vector 6 0))
           (pf4  (make-u32vector 4 0))
           (gov5 (make-u32vector 5 0)))
      (f32vector-set! in-p 0 0.05) (f32vector-set! in-p 1 0.90) (f32vector-set! in-p 2 0.05)
      (f32vector-set! in-p 20 0.90)
      ;; Early exit done vs continue vs opt0 escape vs invalid probe layer
      (cf-assert-eq! "ee-ok"   (idwr-eval-early-exit! in-p in-m 8 24 800 500 5 ee6) 1)
      (cf-assert-eq! "ee-done" (u32vector-ref ee6 0) 1)
      (cf-assert-eq! "ee-sav"  (u32vector-ref ee6 4) 16)
      (cf-assert-eq! "ee-cont" (idwr-eval-early-exit! in-p in-m 8 24 950 500 5 ee6) 1)
      (cf-assert-eq! "ee-c2"   (u32vector-ref ee6 0) 2)
      (u32vector-set! in-m 0 0)
      (cf-assert-eq! "ee-esc"  (idwr-eval-early-exit! in-p in-m 8 24 800 500 5 ee6) 1)
      (cf-assert-eq! "ee-e3"   (u32vector-ref ee6 0) 3)
      (cf-assert-eq! "ee-badl" (idwr-eval-early-exit! in-p in-m 24 24 800 500 5 ee6) 0)
      (u32vector-set! in-m 0 1)

      ;; Prefetch admit (reason 1/2/3), clamp > 512, deny, and fail-closed bounds
      (cf-assert-eq! "pf-r1"   (idwr-plan-prefetch! in-p in-m 0 0 700 600 400 3 900 pf4) 1)
      (cf-assert-eq! "pf-adm"  (u32vector-ref pf4 0) 1)
      (cf-assert-eq! "pf-clmp" (u32vector-ref pf4 2) 512)
      (cf-assert-eq! "pf-rsn1" (u32vector-ref pf4 3) 1)
      (cf-assert-eq! "pf-deny" (idwr-plan-prefetch! in-p in-m 1 0 700 600 400 3 64 pf4) 1)
      (cf-assert-eq! "pf-d0"   (u32vector-ref pf4 0) 0)
      ;; Fail-closed prefetch guards
      (cf-assert-eq! "pf-tprof0" (idwr-plan-prefetch! in-p in-m 0 0 700 600 400 0 64 pf4) 0)
      (cf-assert-eq! "pf-tprof4" (idwr-plan-prefetch! in-p in-m 0 0 700 600 400 4 64 pf4) 0)
      (cf-assert-eq! "pf-riskhi" (idwr-plan-prefetch! in-p in-m 0 0 1001 600 400 3 64 pf4) 0)
      (cf-assert-eq! "pf-trneg"  (idwr-plan-prefetch! in-p in-m 0 0 500 -1 400 3 64 pf4) 0)
      (cf-assert-eq! "pf-tehi"   (idwr-plan-prefetch! in-p in-m 0 0 500 600 1001 3 64 pf4) 0)
      (u32vector-set! in-m 0 3)
      (cf-assert-eq! "pf-choob"  (idwr-plan-prefetch! in-p in-m 0 0 500 600 400 3 64 pf4) 0)
      (u32vector-set! in-m 0 1)

      ;; Option tree builder
      (let ((lens (u32vector 2 3 1)) (meta5 (make-u32vector 5 0))
            (terms (make-u32vector 3 0)) (masks (make-u64vector 64 0)))
        (cf-assert-eq! "tr-ok"  (idwr-build-option-tree! lens 3 meta5 terms masks) 1)
        (cf-assert-eq! "tr-tot" (u32vector-ref meta5 1) 6)
        (cf-assert-eq! "tr-md"  (u32vector-ref meta5 2) 2)
        (cf-assert-eq! "tr-t2"  (u32vector-ref terms 2) 5)
        (cf-assert-eq! "tr-z0"  (idwr-build-option-tree! (u32vector 0 2) 2 meta5 terms masks) 0))

      ;; Parasitic halt fire, no-fire, and fail-closed guards
      (let ((h (f32vector 2.0 2.0)) (pw (f32vector 1.0 1.0)) (out2 (make-u32vector 2 0)))
        (cf-assert-eq! "ph-ok"    (idwr-eval-parasitic-halt! h pw 0.0 2 4 16 700 5 out2) 1)
        (cf-assert-eq! "ph-fire"  (u32vector-ref out2 0) 1)
        (cf-assert-eq! "ph-tl0"   (idwr-eval-parasitic-halt! h pw 0.0 2 4 0 700 5 out2) 0)
        (cf-assert-eq! "ph-thneg" (idwr-eval-parasitic-halt! h pw 0.0 2 4 16 -1 5 out2) 0)
        (cf-assert-eq! "ph-thhi"  (idwr-eval-parasitic-halt! h pw 0.0 2 4 16 1001 5 out2) 0))

      ;; Brier delta + OOB label fail-closed & top1 agreement
      (let ((rp (f32vector 0.1 0.9  0.8 0.2))
            (qp (f32vector 0.1 0.9  0.2 0.8))
            (lb-ok  (u32vector 1 0))
            (lb-oob (u32vector 1 2)))
        (cf-assert-eq!   "br-eq"  (idwr-eval-brier-delta rp rp lb-ok 2 2) 0)
        (cf-assert-true! "br-dif" (> (idwr-eval-brier-delta rp qp lb-ok 2 2) 0))
        (cf-assert-eq!   "br-oob" (idwr-eval-brier-delta rp rp lb-oob 2 2) 1000)
        (cf-assert-eq!   "t1-eq"  (idwr-eval-top1-agree rp rp 2 2) 1000)
        (cf-assert-eq!   "t1-50"  (idwr-eval-top1-agree rp qp 2 2) 500)
        (cf-assert-eq!   "t1-k1"  (idwr-eval-top1-agree rp qp 2 1) 0))

      ;; 5-lane governor nominal, fault clamp, critical, and fail-closed negative params
      (cf-assert-eq! "gv-nom"  (idwr-govern-5lane! 0 800 100 32 0 0 256 128 gov5) 1)
      (cf-assert-eq! "gv-nchk" (u32vector-ref gov5 0) 256)
      (cf-assert-eq! "gv-npf"  (u32vector-ref gov5 2) 128)
      (cf-assert-eq! "gv-npr"  (u32vector-ref gov5 4) 3)
      (cf-assert-eq! "gv-flt"  (idwr-govern-5lane! 1 500 600 32 0 0 256 128 gov5) 1)
      (cf-assert-eq! "gv-fchk" (u32vector-ref gov5 0) 64)
      (cf-assert-eq! "gv-fpr"  (u32vector-ref gov5 4) 2)
      (cf-assert-eq! "gv-crt"  (idwr-govern-5lane! 2 900 100 32 0 0 256 128 gov5) 1)
      (cf-assert-eq! "gv-cchk" (u32vector-ref gov5 0) 32)
      (cf-assert-eq! "gv-cst"  (u32vector-ref gov5 1) 16)
      (cf-assert-eq! "gv-cpr"  (u32vector-ref gov5 4) 1)
      (cf-assert-eq! "gv-nhp"  (idwr-govern-5lane! -1 500 100 32 0 0 256 128 gov5) 0)
      (cf-assert-eq! "gv-nrsk" (idwr-govern-5lane! 0 -1 100 32 0 0 256 128 gov5) 0)
      (cf-assert-eq! "gv-hrsk" (idwr-govern-5lane! 0 1001 100 32 0 0 256 128 gov5) 0)
      (cf-assert-eq! "gv-nflt" (idwr-govern-5lane! 0 500 -1 32 0 0 256 128 gov5) 0)
      (cf-assert-eq! "gv-hflt" (idwr-govern-5lane! 0 500 1001 32 0 0 256 128 gov5) 0)
      (cf-assert-eq! "gv-nlka" (idwr-govern-5lane! 0 500 100 32 0 0 256 -1 gov5) 0)
      (cf-assert-eq! "gv-namx" (idwr-govern-5lane! 0 500 100 32 0 0 -1 128 gov5) 0)
      (cf-assert-eq! "gv-ntre" (idwr-govern-5lane! 0 500 100 -1 0 0 256 128 gov5) 0))

    ;; 6. Fold wv-head & fused-gather-decide
    (let* ((wv (f32vector 1.0 0.0 0.0 1.0))
           (hw (f32vector 2.0 3.0))
           (we (make-f32vector 2 0.0))
           (bx (f32vector 0.1 0.2  0.9 0.8  -0.4 0.1))
           (tn (u32vector 0 1 2))
           (wqt (f32vector 1.0 0.0  0.0 1.0))
           (wkt (f32vector 1.0 0.0  0.0 1.0))
           (out-p (make-f32vector 21 0.0))
           (out-m (make-u32vector 3 0)))
      (cf-assert-eq! "fld-ok" (idwr-fold-wv-head! wv hw 2 we) 1)
      (cf-assert-eq! "fld-0"  (inexact->exact (round (f32vector-ref we 0))) 2)
      (cf-assert-eq! "fld-1"  (inexact->exact (round (f32vector-ref we 1))) 3)
      (cf-assert-eq! "fgd-ok" (idwr-fused-gather-decide! bx 3 tn wqt wkt hw we 0.0 3 2 2 out-p out-m) 1)
      (cf-assert-eq! "fgd-b"  (u32vector-ref out-m 0) 1)
      (cf-assert-eq! "fgd-ob" (idwr-fused-gather-decide! bx 3 (u32vector 0 1 3) wqt wkt hw we 0.0 3 2 2 out-p out-m) 0)))

  concurrency-check!:
  (lambda ()
    (let ((ts (let lp ((i 0) (acc '()))
                (if (>= i 8) acc
                    (lp (+ i 1)
                        (cons (spawn
                                (lambda ()
                                  (let ((gov5 (make-u32vector 5 0))
                                        (out5 (make-u32vector 5 0)))
                                    (let run ((j 0))
                                      (when (< j 60)
                                        (unless (idwr-router-ops-sealed?)
                                          (error "concurrency: unsealed"))
                                        (unless (= (idwr-govern-5lane! 0 800 100 32 0 0 256 128 gov5) 1)
                                          (error "concurrency: govern failed"))
                                        (unless (= (idwr-witness-unpack! (idwr-witness-pack j 2 128 3 1) out5) 1)
                                          (error "concurrency: witness failed"))
                                        (run (+ j 1)))))))
                              acc))))))
      (for-each thread-join! ts)))

  check-state!:
  (lambda (st tag)
    (let ((cnt  (cf-state-int  st "profileCount"))
          (bad? (cf-state-bool st "oobLabelOrNegParamAdmitted"))
          (sld? (cf-state-bool st "routerOpsSealed"))
          (uns? (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":cnt")    cnt 3)
      (cf-assert-false! (string-append tag ":bad")    bad?)
      (cf-assert-true!  (string-append tag ":sealed") sld?)
      (cf-assert-false! (string-append tag ":unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeIdwrRouterOpsSafetySpec. args))
