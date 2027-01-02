;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/decision-head/decision-head-core.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/models/profile/decision-head-profile
        :tao3k/kontinuum/reasoning/decision-head/decision-head-core)

(include "conformance-funflow-runner.ss")

(def (%mk-f32 vals)
  (let* ((n (length vals))
         (v (make-f32vector n 0.0)))
    (let lp ((xs vals) (i 0))
      (when (pair? xs)
        (f32vector-set! v i (exact->inexact (car xs)))
        (lp (cdr xs) (fx+ i 1))))
    v))

(def (%mk-linear-head concat-q? h pw pb)
  (make-decision-head
    DecisionHeadProfile. 'linear-probe 'gelu-exact concat-q?
    "in-memory.safetensors" 64
    h 1 0 1 1 0 1e-5 1.0
    #f #f #f #f #f #f #f
    pw pb
    #f #f #f #f
    'portable-cpu #f #f #f #f))

(def (%mk-mlp-head act concat-q? h f w0 b0 w2 b2)
  (make-decision-head
    DecisionHeadProfile. 'mlp-verifier act concat-q?
    "in-memory.safetensors" 128
    h 1 0 1 1 f 1e-5 1.0
    #f #f #f #f #f #f #f
    #f #f
    w0 b0 w2 b2
    'portable-cpu #f #f #f #f))

(def (%mk-bilinear-head h d l nh hd f)
  (let* ((qpw  (make-f32vector (fx* d h) 0.1))
         (qpb  (make-f32vector d 0.05))
         (opw  (make-f32vector (fx* d h) 0.2))
         (opb  (make-f32vector d 0.0))
         (qcw  (make-f32vector (fx* d d) 0.25))
         (ocw  (make-f32vector (fx* d d) 0.25))
         (blks (make-vector l #f)))
    (do ((i 0 (fx+ i 1))) ((fx>= i l))
      (vector-set! blks i
        (make-decision-head-block
          (make-f32vector d 1.0)
          (make-f32vector d 0.0)
          (make-f32vector (fx* 3 (fx* d d)) 0.1)
          (make-f32vector (fx* 3 d) 0.0)
          (make-f32vector (fx* d d) 0.1)
          (make-f32vector d 0.0)
          (make-f32vector d 1.0)
          (make-f32vector d 0.0)
          (make-f32vector (fx* f d) 0.1)
          (make-f32vector f 0.0)
          (make-f32vector (fx* d f) 0.1)
          (make-f32vector d 0.0))))
    (make-decision-head
      DecisionHeadProfile. 'option-set-interactor-bilinear 'gelu-exact #f
      "in-memory.safetensors" 256
      h d l nh hd f 1e-5 1.0
      qpw qpb opw opb qcw ocw blks
      #f #f #f #f #f #f
      'portable-cpu #f #f #f #f)))

(def (%probs-sum-ok? probs)
  (let ((n (f64vector-length probs)))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n)
        (and (finite? acc) (fl< (flabs (fl- acc 1.0)) 1e-5))
        (let ((p (f64vector-ref probs i)))
          (and (finite? p) (fl>= p 0.0) (fl<= p 1.0)
               (lp (fx+ i 1) (fl+ acc p))))))))

(.def (ReasoningDecisionHeadCoreSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-decision-head-core-safety"
  source-path:          "reasoning/decision-head/decision-head-core.ss"
  boundary-probe-id:    "reasoning-decision-head-core-safety:bounds"
  concurrency-probe-id: "reasoning-decision-head-core-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. O(1) kind, activation, temperature & geometry validators
    (cf-assert-true!  "k-bilin"  (decision-head-kind-valid? 'option-set-interactor-bilinear))
    (cf-assert-true!  "k-lin"    (decision-head-kind-valid? 'linear-probe))
    (cf-assert-true!  "k-mlp"    (decision-head-kind-valid? 'mlp-verifier))
    (cf-assert-false! "k-bad"    (decision-head-kind-valid? 'unknown-kind))
    (cf-assert-false! "k-str"    (decision-head-kind-valid? "linear-probe"))

    (cf-assert-true!  "a-gelu"   (decision-head-activation-valid? 'gelu-exact))
    (cf-assert-true!  "a-silu"   (decision-head-activation-valid? 'silu))
    (cf-assert-true!  "a-relu"   (decision-head-activation-valid? 'relu))
    (cf-assert-false! "a-bad"    (decision-head-activation-valid? 'tanh))
    (cf-assert-false! "a-str"    (decision-head-activation-valid? "relu"))

    (cf-assert-true!  "t-1.0"    (decision-head-temperature-valid? 1.0))
    (cf-assert-true!  "t-int1"   (decision-head-temperature-valid? 1))
    (cf-assert-false! "t-0"      (decision-head-temperature-valid? 0.0))
    (cf-assert-false! "t-neg"    (decision-head-temperature-valid? -0.5))
    (cf-assert-false! "t-nan"    (decision-head-temperature-valid? +nan.0))
    (cf-assert-false! "t-inf"    (decision-head-temperature-valid? +inf.0))
    (cf-assert-false! "t-str"    (decision-head-temperature-valid? "1.0"))

    (cf-assert-true!  "g-ok"     (decision-head-geometry-valid? 4 4 1 2 2 8))
    (cf-assert-false! "g-h0"     (decision-head-geometry-valid? 0 4 1 2 2 8))
    (cf-assert-false! "g-d0"     (decision-head-geometry-valid? 4 0 1 2 2 8))
    (cf-assert-false! "g-l0"     (decision-head-geometry-valid? 4 4 0 2 2 8))
    (cf-assert-false! "g-nh0"    (decision-head-geometry-valid? 4 4 1 0 2 8))
    (cf-assert-false! "g-hd0"    (decision-head-geometry-valid? 4 4 1 2 0 8))
    (cf-assert-false! "g-f0"     (decision-head-geometry-valid? 4 4 1 2 2 0))
    (cf-assert-false! "g-mis"    (decision-head-geometry-valid? 4 5 1 2 2 8))
    (cf-assert-false! "g-nonfx"  (decision-head-geometry-valid? 4.0 4 1 2 2 8))

    ;; 2. Discover & load fail-closed guards
    (cf-assert-false! "disc-empty"  (decision-head-discover ""))
    (cf-assert-false! "disc-non"    (decision-head-discover 42))
    (cf-assert-false! "disc-miss"   (decision-head-discover "/nonexistent-dh-dir/"))
    (cf-assert-true!  "load-empty"  (cf-rejects-error? (lambda () (decision-head-load ""))))
    (cf-assert-true!  "load-nonstr" (cf-rejects-error? (lambda () (decision-head-load 123))))
    (cf-assert-true!  "load-miss"   (cf-rejects-error? (lambda () (decision-head-load "/nonexistent-dh-dir/head.safetensors"))))

    ;; 3. Linear-probe (H=5 tests BOTH 4-way unrolled inner dot AND tail loop!)
    (let* ((w5   (%mk-f32 '(1.0 2.0 3.0 4.0 5.0)))
           (b1   (%mk-f32 '(0.5)))
           (lh   (%mk-linear-head #f 5 w5 b1))
           (o0   (%mk-f32 '(1.0 0.0 0.0 0.0 0.0)))
           (o1   (%mk-f32 '(0.0 0.0 0.0 0.0 2.0)))
           (q5   (%mk-f32 '(1.0 1.0 1.0 1.0 1.0))))
      (let-values (((best probs logits ms) (decision-head-eval-cpu lh q5 (list o0 o1))))
        (cf-assert-eq!   "lin-best"   best 1)
        (cf-assert-true! "lin-logit0" (fl< (flabs (fl- (f64vector-ref logits 0) 1.5)) 1e-4))
        (cf-assert-true! "lin-logit1" (fl< (flabs (fl- (f64vector-ref logits 1) 10.5)) 1e-4))
        (cf-assert-true! "lin-simplex" (%probs-sum-ok? probs))
        (cf-assert-true! "lin-ms"     (real? ms)))
      ;; Temperature scaling override (temp = 2.0 halves logits)
      (let-values (((best _probs logits _ms) (decision-head-eval-cpu lh q5 (list o0 o1) 2.0)))
        (cf-assert-eq!   "lin-t2-best" best 1)
        (cf-assert-true! "lin-t2-l1"   (fl< (flabs (fl- (f64vector-ref logits 1) 5.25)) 1e-4)))

      ;; Concat-query linear-probe (`subf32vector-move!` packing)
      (let* ((w10 (%mk-f32 '(0.5 0.5 0.5 0.5 0.5  1.0 2.0 3.0 4.0 5.0)))
             (lhc (%mk-linear-head #t 5 w10 #f)))
        (let-values (((best probs logits _ms) (decision-head-eval-cpu lhc q5 (list o0 o1))))
          (cf-assert-eq!   "linc-best" best 1)
          (cf-assert-true! "linc-l0"   (fl< (flabs (fl- (f64vector-ref logits 0) 3.5)) 1e-4))
          (cf-assert-true! "linc-l1"   (fl< (flabs (fl- (f64vector-ref logits 1) 12.5)) 1e-4))
          (cf-assert-true! "linc-prob" (%probs-sum-ok? probs)))
        (cf-assert-true! "linc-short-q"
                         (cf-rejects-error? (lambda () (decision-head-eval-cpu lhc (%mk-f32 '(1.0)) (list o0 o1))))))

      ;; Backend / mount / info / setters + fail-closed validation
      (cf-assert-eq!    "be-default"  (decision-head-backend-id lh) 'portable-cpu)
      (cf-assert-eq!    "be-nonhead"  (decision-head-backend-id #f) 'portable-cpu)
      (cf-assert-false! "mnt-false"   (decision-head-device-mounted? lh))
      (cf-assert-true!  "info-pair"   (pair? (decision-head-info lh)))
      (set-decision-head-backend-id! lh 'metal)
      (cf-assert-eq!    "be-metal"    (decision-head-backend-id lh) 'metal)
      (set-decision-head-device-eval-fn! lh (lambda (_h _q _o _t) (values 0 (f64vector 1.0 0.0) (f64vector 1.0 0.0) 0.0)))
      (cf-assert-true!  "mnt-true"    (decision-head-device-mounted? lh))
      (let-values (((best _p _l _m) (decision-head-eval lh q5 (list o0 o1))))
        (cf-assert-eq! "eval-mounted" best 0))
      (set-decision-head-device-eval-fn! lh #f)
      (set-decision-head-device-resident-hooks! lh #f #f #f)
      (cf-assert-true! "set-be-err"   (cf-rejects-error? (lambda () (set-decision-head-backend-id! lh "metal"))))
      (cf-assert-true! "set-fn-err"   (cf-rejects-error? (lambda () (set-decision-head-device-eval-fn! lh 42))))
      (cf-assert-true! "set-rh-err"   (cf-rejects-error? (lambda () (set-decision-head-device-resident-hooks! lh 42 #f #f))))
      (cf-assert-true! "info-nonh"    (cf-rejects-error? (lambda () (decision-head-info #f))))
      (cf-assert-true! "eval-nonh"    (cf-rejects-error? (lambda () (decision-head-eval-cpu #f q5 (list o0 o1)))))
      (cf-assert-true! "eval-k1"      (cf-rejects-error? (lambda () (decision-head-eval-cpu lh q5 (list o0)))))
      (cf-assert-true! "eval-t0"      (cf-rejects-error? (lambda () (decision-head-eval-cpu lh q5 (list o0 o1) 0.0))))
      (cf-assert-true! "eval-tnan"    (cf-rejects-error? (lambda () (decision-head-eval-cpu lh q5 (list o0 o1) +nan.0))))
      (cf-assert-true! "eval-bad-opt" (cf-rejects-error? (lambda () (decision-head-eval-cpu lh q5 999))))
      (cf-assert-true! "eval-odd-pk"  (cf-rejects-error? (lambda () (decision-head-eval-cpu lh q5 (make-f32vector 7 0.0)))))
      (cf-assert-true! "eval-short-o" (cf-rejects-error? (lambda () (decision-head-eval-cpu lh q5 (list (%mk-f32 '(1.0)) o1))))))

    ;; 4. MLP verifier across ALL 3 activations (gelu-exact, silu, relu)
    (let* ((w0 (%mk-f32 '(1.0 0.0 0.0 0.0
                          0.0 1.0 0.0 0.0
                          0.0 0.0 1.0 0.0
                          0.0 0.0 0.0 1.0)))
           (w2 (%mk-f32 '(1.0 1.0 1.0 1.0)))
           (q4 (%mk-f32 '(1.0 1.0 1.0 1.0)))
           (o0 (%mk-f32 '(-2.0 -1.0 -0.5 -0.2)))
           (o1 (%mk-f32 '(1.0 2.0 3.0 4.0))))
      (for-each
        (lambda (act)
          (let ((mh (%mk-mlp-head act #f 4 4 w0 #f w2 #f)))
            (let-values (((best probs _logits _ms) (decision-head-eval-cpu mh q4 (list o0 o1))))
              (cf-assert-eq!   "mlp-best" best 1)
              (cf-assert-true! "mlp-prob" (%probs-sum-ok? probs)))))
        '(gelu-exact silu relu)))

    ;; 5. Bilinear option-set interactor (packed f32vector + pre-normalized attention + nonzero logits)
    (let* ((bh (%mk-bilinear-head 4 4 1 2 2 4))
           (q4 (%mk-f32 '(1.0 0.5 0.25 0.1)))
           (pk (%mk-f32 '(0.1 0.2 0.3 0.4
                          0.5 0.1 0.9 0.2
                          2.0 3.0 1.0 4.0))))
      (let-values (((best probs logits _ms) (decision-head-eval-cpu bh q4 pk)))
        (cf-assert-true! "bi-best-range" (and (fx>= best 0) (fx< best 3)))
        (cf-assert-true! "bi-l2-nonzero" (fl> (flabs (f64vector-ref logits 2)) 1e-6))
        (cf-assert-true! "bi-l-distinct" (fl> (flabs (fl- (f64vector-ref logits 2) (f64vector-ref logits 0))) 1e-6))
        (cf-assert-true! "bi-simplex"    (%probs-sum-ok? probs)))
      (cf-assert-true! "bi-short-q"
                       (cf-rejects-error? (lambda () (decision-head-eval-cpu bh (%mk-f32 '(1.0)) pk))))))

  state-check!:
  (lambda (st _idx)
    (let* ((k    (cf-jint  (cf-jref st "numOptions")))
           (d    (cf-jint  (cf-jref st "setDim")))
           (nh   (cf-jint  (cf-jref st "numHeads")))
           (t-ok (cf-jbool (cf-jref st "tempPositive")))
           (g-ok (cf-jbool (cf-jref st "geomValid")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (hd   (fxquotient d nh)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-temp"      (and t-ok (decision-head-temperature-valid? 1.0)))
      (cf-assert-true!  "st-geom"      (and g-ok (decision-head-geometry-valid? d d 1 nh hd d)))
      (let* ((bh (make-f32vector (fx* k d) 0.5))
             (q  (make-f32vector d 0.5))
             (h  (%mk-bilinear-head d d 1 nh hd d)))
        (f32vector-set! bh (fx* (fx- k 1) d) 3.0)
        (let-values (((best probs _l _m) (decision-head-eval-cpu h q bh)))
          (cf-assert-true! "st-best"    (and (fx>= best 0) (fx< best k)))
          (cf-assert-true! "st-simplex" (%probs-sum-ok? probs))))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((bh (%mk-bilinear-head 4 4 1 2 2 4))
           (q4 (%mk-f32 (list 1.0 (exact->inexact (fxmodulo wid 4)) 0.25 0.1)))
           (pk (%mk-f32 (list 0.1 0.2 0.3 0.4
                              (exact->inexact (fx+ 1 (fxmodulo it 5))) 1.0 2.0 3.0))))
      (let-values (((best probs _l _m) (decision-head-eval-cpu bh q4 pk)))
        (cf-assert-true! "w-best"    (or (fx= best 0) (fx= best 1)))
        (cf-assert-true! "w-simplex" (%probs-sum-ok? probs)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((d  (cf-jint (cf-jref final-st "setDim")))
          (nh (cf-jint (cf-jref final-st "numHeads")))
          (lh (%mk-linear-head #f 4 (%mk-f32 '(1.0 1.0 1.0 1.0)) #f))
          (q4 (%mk-f32 '(1.0 1.0 1.0 1.0))))
      (cf-assert-false! "atk-bad-geom"  (decision-head-geometry-valid? 4 d 1 nh (fxquotient d nh) 4))
      (cf-assert-false! "atk-bad-temp"  (decision-head-temperature-valid? +nan.0))
      (cf-assert-true!  "atk-k1-rej"    (cf-rejects-error? (lambda () (decision-head-eval-cpu lh q4 (list q4)))))
      (cf-assert-true!  "atk-nan-t-rej" (cf-rejects-error? (lambda () (decision-head-eval-cpu lh q4 (list q4 q4) +nan.0)))))))

(def (main . args)
  (conformance-funflow-main! ReasoningDecisionHeadCoreSafetySpec. args))
