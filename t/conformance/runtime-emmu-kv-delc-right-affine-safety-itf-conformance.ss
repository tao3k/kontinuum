;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/delc-right-affine-algebra.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra)

(include "conformance-funflow-runner.ss")

(def (%mk-step a b k0 k1 v0 v1)
  (make-delc-gdn-step a b (f64vector k0 k1) (f64vector v0 v1)))

(.def (RuntimeEmmuKvDelcRightAffineSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-kv-delc-right-affine-safety"
  source-path:          "runtime/emmu-kv/delc-right-affine-algebra.ss"
  boundary-probe-id:    "runtime-emmu-kv-delc-right-affine-safety:bounds"
  concurrency-probe-id: "runtime-emmu-kv-delc-right-affine-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed engine prototype & identity / step stability boundaries
    (cf-assert-true!  "engine-sealed" (delc-right-affine-engine-sealed?))
    (cf-assert-false! "id-empty-bid"  (delc-affine-identity "" 2 2))
    (cf-assert-false! "id-zero-dk"    (delc-affine-identity "id" 0 2))
    (cf-assert-false! "id-zero-dv"    (delc-affine-identity "id" 2 0))
    (let ((id2 (delc-affine-identity "id" 2 2)))
      (cf-assert-true! "id-valid" (delc-affine-operator-valid? id2))
      (cf-assert-eq!   "id-tlen"  (delc-affine-operator-token-len id2) 0)
      (cf-assert-true! "id-m00"   (fl= (f64vector-ref (delc-affine-operator-m-f64 id2) 0) 1.0))
      (cf-assert-true! "id-m01"   (fl= (f64vector-ref (delc-affine-operator-m-f64 id2) 1) 0.0))
      (cf-assert-true! "id-m11"   (fl= (f64vector-ref (delc-affine-operator-m-f64 id2) 3) 1.0)))

    ;; 2. Householder contraction stability corners
    (let ((s1 (%mk-step 0.9 0.8 0.6 0.8 1.2 -0.5))
          (s2 (%mk-step 0.85 1.1 -0.5 0.5 0.4 0.9))
          (s3 (%mk-step 0.95 0.5 0.3 -0.4 -0.2 0.7)))
      (cf-assert-true!  "step-ok"      (delc-gdn-step-stable? s1))
      (cf-assert-false! "step-a-zero"  (delc-gdn-step-stable? (%mk-step 0.0 0.5 0.5 0.5 1.0 1.0)))
      (cf-assert-false! "step-a-gt1"   (delc-gdn-step-stable? (%mk-step 1.05 0.5 0.5 0.5 1.0 1.0)))
      (cf-assert-false! "step-b-neg"   (delc-gdn-step-stable? (%mk-step 0.9 -0.1 0.5 0.5 1.0 1.0)))
      (cf-assert-false! "step-bn-gt2"  (delc-gdn-step-stable? (%mk-step 0.9 2.5 1.0 0.0 1.0 1.0)))
      (cf-assert-false! "step-nan"     (delc-gdn-step-stable? (%mk-step +nan.0 0.5 0.5 0.5 1.0 1.0)))
      (cf-assert-false! "op-empty-bid" (delc-gdn-step->operator "" s1))

      ;; 3. Exact semigroup associativity & fold-block == ping-pong direct recurrence
      (let* ((op1   (delc-gdn-step->operator "b1" s1))
             (op2   (delc-gdn-step->operator "b2" s2))
             (op3   (delc-gdn-step->operator "b3" s3))
             (c12   (compose-affine-blocks DelcRightAffineEngine. op1 op2))
             (c12-3 (delc-affine-compose c12 op3))
             (c23   (delc-affine-compose op2 op3))
             (c1-23 (delc-affine-compose op1 c23))
             (fold3 (delc-affine-fold-block "blk" 2 2 (list s1 s2 s3)))
             (s0    (f64vector 0.25 -0.75 1.5 0.5))
             (y-op  (delc-affine-apply s0 fold3))
             (y-dir (delc-gdn-step-apply-direct s0 2 2 (list s1 s2 s3)))
             (y-a1  (delc-affine-apply s0 c12-3))
             (y-a2  (delc-affine-apply s0 c1-23)))
        (cf-assert-true!  "fold-valid"   (delc-affine-operator-valid? fold3))
        (cf-assert-eq!    "fold-tlen"    (delc-affine-operator-token-len fold3) 3)
        (cf-assert-true!  "fold-eq-dir"  (fl< (delc-affine-max-abs-diff y-op y-dir) 1e-11))
        (cf-assert-true!  "assoc-eq"     (fl< (delc-affine-max-abs-diff y-a1 y-a2) 1e-11))
        (cf-assert-true!  "empty-direct" (fl= (delc-affine-max-abs-diff s0 (delc-gdn-step-apply-direct s0 2 2 '())) 0.0))
        ;; Fail-closed dimension / stability / state mismatches
        (cf-assert-false! "compose-dim"  (delc-affine-compose op1 (delc-affine-identity "x" 3 2)))
        (cf-assert-false! "fold-bad-dim" (delc-affine-fold-block "blk" 3 2 (list s1)))
        (cf-assert-false! "fold-bad-st"  (delc-affine-fold-block "blk" 2 2 (list s1 (%mk-step 1.5 1.0 1.0 0.0 1.0 1.0))))
        (cf-assert-false! "apply-bad-s"  (delc-affine-apply (f64vector 1.0 2.0) fold3))
        (cf-assert-false! "apply-nan-s"  (delc-affine-apply (f64vector +nan.0 0.0 0.0 0.0) fold3))
        (cf-assert-false! "direct-bad-s" (delc-gdn-step-apply-direct (f64vector 1.0) 2 2 (list s1)))
        (cf-assert-false! "direct-bad-st" (delc-gdn-step-apply-direct s0 2 2 (list (%mk-step 1.5 1.0 1.0 0.0 1.0 1.0))))))

    ;; 4. AST Def-Use Micro-Bridge planner (< 800 bps) & Cone Refresh
    (let* ((blks  '(("a" . 500) ("b" . 500)))
           (edges '(("a" "b" foo 20) ("a" "b" foo 20) ("a" "a" self 50) ("a" "b" bar 0)))
           (p-ok  (plan-ast-defuse-bridge DelcRightAffineEngine. blks edges))
           (p-hi  (delc-plan-ast-defuse-bridge blks '(("a" "b" big 80))))
           (p-unk (delc-plan-ast-defuse-bridge blks '(("a" "missing" x 5))))
           (p-neg (delc-plan-ast-defuse-bridge '(("a" . -1)) '())))
      (cf-assert-true!  "br-ok-valid"  (delc-bridge-plan-valid? p-ok))
      (cf-assert-true!  "br-ok-admit"  (delc-bridge-plan-admitted? p-ok))
      (cf-assert-eq!    "br-ok-toks"   (delc-bridge-plan-bridge-tokens p-ok) 21)
      (cf-assert-eq!    "br-ok-bps"    (delc-bridge-plan-bridge-bps p-ok) 210)
      (cf-assert-false! "br-hi-admit"  (delc-bridge-plan-admitted? p-hi))
      (cf-assert-eq!    "br-hi-mode"   (delc-bridge-plan-mode p-hi) 'full-recompute-fallback)
      (cf-assert-false! "br-unk-admit" (delc-bridge-plan-admitted? p-unk))
      (cf-assert-false! "br-neg-admit" (delc-bridge-plan-admitted? p-neg)))

    (delc-reset-defuse-cone-refresh-stats!)
    (let ((c-inv (plan-defuse-cone-refresh DelcRightAffineEngine. 0 0))
          (c-zer (delc-record-defuse-cone-refresh! 100 0))
          (c-sel (delc-record-defuse-cone-refresh! 100 7))
          (c-ful (delc-record-defuse-cone-refresh! 100 8))
          (st    (delc-defuse-cone-refresh-stats)))
      (cf-assert-eq! "cone-inv" (delc-defuse-cone-plan-action c-inv) 'invalid-input)
      (cf-assert-eq! "cone-zer" (delc-defuse-cone-plan-action c-zer) 'zero-refresh)
      (cf-assert-eq! "cone-sel" (delc-defuse-cone-plan-action c-sel) 'selective-refresh)
      (cf-assert-eq! "cone-sel-pres" (delc-defuse-cone-plan-preserved-nodes c-sel) 93)
      (cf-assert-eq! "cone-ful" (delc-defuse-cone-plan-action c-ful) 'full-rebase)
      (cf-assert-eq! "stat-z"   (hash-get st "zero_refresh_hits") 1)
      (cf-assert-eq! "stat-s"   (hash-get st "selective_refresh_hits") 1)
      (cf-assert-eq! "stat-f"   (hash-get st "full_rebase_escalations") 1)
      (cf-assert-eq! "stat-p"   (hash-get st "nodes_preserved") 193))

    ;; 5. Segmented Equidistant Virtual RoPE Layout
    (let ((spans (assign-equidistant-rope-layout DelcRightAffineEngine. 10 14 '(("p1" . 8) ("p2" . 16)) 6)))
      (cf-assert-true!  "rope-valid" (delc-rope-layout-valid? spans))
      (cf-assert-eq!    "rope-p1"    (delc-rope-span-virtual-start (list-ref spans 2)) 24)
      (cf-assert-eq!    "rope-p2"    (delc-rope-span-virtual-start (list-ref spans 3)) 24)
      (cf-assert-eq!    "rope-fr"    (delc-rope-span-virtual-start (list-ref spans 4)) 40)
      (cf-assert-false! "rope-bad"   (delc-rope-layout-valid? (list (make-delc-rope-span "s" 'spine 1 10))))))

  state-check!:
  (lambda (st _idx)
    (let* ((am  (fl/ (exact->inexact (cf-jint (cf-jref st "alphaMilli"))) 1000.0))
           (bn  (fl/ (exact->inexact (cf-jint (cf-jref st "betaNormSqMilli"))) 1000.0))
           (bps (cf-jint (cf-jref st "bridgeBps")))
           (ps  (cf-jint (cf-jref st "parStart")))
           (fs  (cf-jint (cf-jref st "frontierStart")))
           (es  (cf-jbool (cf-jref st "engineSealed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (stp (make-delc-gdn-step am bn (f64vector 1.0 0.0) (f64vector 0.5 0.5)))
           (spn (delc-assign-equidistant-rope-layout ps 0 (list (cons "p" (fx- fs ps))) 4)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and es (delc-right-affine-engine-sealed?)))
      (cf-assert-true!  "st-step-ok"   (delc-gdn-step-stable? stp))
      (cf-assert-true!  "st-bps-ok"    (fx< bps +delc-ast-bridge-max-bps+))
      (cf-assert-true!  "st-rope-ok"   (delc-rope-layout-valid? spn))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((a    (fl+ 0.5 (fl* 0.05 (exact->inexact (fxmodulo (fx+ wid it) 9)))))
           (st   (%mk-step a 0.7 0.6 0.8 0.5 -0.25))
           (op   (delc-affine-fold-block "par" 2 2 (list st)))
           (s0   (f64vector 1.0 0.5 -0.5 0.25))
           (y1   (delc-affine-apply s0 op))
           (y2   (delc-gdn-step-apply-direct s0 2 2 (list st)))
           (spn  (delc-assign-equidistant-rope-layout 12 8 '(("a" . 4) ("b" . 6)) 3)))
      (cf-assert-true! "w-sealed" (delc-right-affine-engine-sealed?))
      (cf-assert-true! "w-op-ok"  (delc-affine-operator-valid? op))
      (cf-assert-true! "w-exact"  (fl< (delc-affine-max-abs-diff y1 y2) 1e-11))
      (cf-assert-true! "w-rope"   (delc-rope-layout-valid? spn))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((am  (fl/ (exact->inexact (cf-jint (cf-jref final-st "alphaMilli"))) 1000.0))
           (bn  (fl/ (exact->inexact (cf-jint (cf-jref final-st "betaNormSqMilli"))) 1000.0))
           (bps (cf-jint (cf-jref final-st "bridgeBps")))
           (stp (make-delc-gdn-step am bn (f64vector 1.0 0.0) (f64vector 0.5 0.5)))
           (pln (delc-plan-ast-defuse-bridge '(("a" . 500) ("b" . 500))
                                             (list (list "a" "b" 'x (fxquotient bps 10))))))
      (cf-assert-false! "atk-step-rej"   (delc-gdn-step-stable? stp))
      (cf-assert-false! "atk-op-rej"     (delc-gdn-step->operator "bad" stp))
      (cf-assert-false! "atk-bridge-rej" (delc-bridge-plan-admitted? pln)))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuKvDelcRightAffineSafetySpec. args))
