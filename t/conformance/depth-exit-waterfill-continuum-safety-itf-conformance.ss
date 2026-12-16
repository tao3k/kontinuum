;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/algorithms/depth-exit-waterfill-continuum-policy.ss`
;;; (Certified Mid-Layer Depth Early-Exit + 0L Resume + Recurrent Hygiene,
;;;  Tier 2 Shannon Water-Filling Conservation + J/VCA, & Surgical DReD Cone Revocation).

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/algorithms/depth-exit-waterfill-continuum-policy)

(include "conformance-funflow-runner.ss")

(.def (DepthExitWaterfillContinuumConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "depth-exit-waterfill-continuum-safety"
  source-path:          "std/algorithms/depth-exit-waterfill-continuum-policy.ss"
  boundary-probe-id:    "depth-exit-waterfill-continuum-safety:lipschitz-depth-exit-waterfill-jvca-and-dred-bounds"
  concurrency-probe-id: "depth-exit-waterfill-continuum-safety:concurrent-8thread-depth-exit-and-dred-storm"
  attack-probe-id:      "depth-exit-waterfill-continuum-safety:attack:uncertified-lipschitz-depth-exit-and-dred-stale-bleed"
  worker-threads:       8
  worker-iters:         15

  replay-state!:
  (lambda (st)
    (let* ((el  (cf-jint (cf-jref st "exitLayer")))
           (mg  (cf-jint (cf-jref st "rawMarginMilli")))
           (tb  (cf-jint (cf-jref st "tailBoundMilli")))
           (r   (cf-jint (cf-jref st "riskLcbMnats")))
           (ee? (cf-jbool (cf-jref st "earlyExited")))
           (pr  (cf-jint (cf-jref st "prefixRecomp")))
           (sb  (cf-jint (cf-jref st "staleDredBleed")))
           (un? (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "trace-not-unsafe" un?)
      (cf-assert-eq! "trace-tail-bound" (dewc-tail-flip-bound-milli el 32 +dewc-default-tail-lip-milli+) tb)
      (cf-assert-true! "trace-0l-resume"
        (dewc-depth-exit-zero-recompute-resume-valid? pr (if ee? 0 (fx- 32 el)) el 32 ee?))
      (cf-assert-eq! "trace-cert-parity"
        ee? (dewc-depth-exit-certified? el 32 +dewc-default-tail-lip-milli+ mg 9600 400 r 0 105 500 #t))
      (cf-assert-true! "trace-dred-zero-bleed"
        (dewc-dred-cone-conservation-valid? 4 1 3 sb))))

  boundary-check!:
  (lambda ()
    ;; 1. Exact Lipschitz tail-flip bound
    (cf-assert-eq! "tb-30-32" (dewc-tail-flip-bound-milli 30 32 2200) 8800)
    (cf-assert-eq! "tb-26-32" (dewc-tail-flip-bound-milli 26 32 2200) 26400)
    (cf-assert-eq! "tb-invalid-eq" (dewc-tail-flip-bound-milli 32 32 2200) -1)
    (cf-assert-eq! "tb-invalid-zero" (dewc-tail-flip-bound-milli 0 32 2200) -1)
    (cf-assert-eq! "tb-invalid-lip0" (dewc-tail-flip-bound-milli 30 32 0) -1)
    (cf-assert-eq! "tb-invalid-maxl" (dewc-tail-flip-bound-milli 30 300 2200) -1)

    ;; 2. Structural depth-exit admissibility (bx != bnorm, softcap==0, recurrent hygiene)
    (cf-assert-true! "adm-openjev-ephemeral"
      (dewc-depth-exit-admissible? 30 32 8 9 0 #t #f #f))
    (cf-assert-true! "adm-gemma-nonrec"
      (dewc-depth-exit-admissible? 26 30 8 9 0 #f #t #f))
    (cf-assert-false! "adm-inplace-bx-bnorm"
      (dewc-depth-exit-admissible? 30 32 8 8 0 #f #f #f))
    (cf-assert-false! "adm-neg-buf"
      (dewc-depth-exit-admissible? 30 32 -1 9 0 #f #f #f))
    (cf-assert-false! "adm-softcap-nonzero"
      (dewc-depth-exit-admissible? 30 32 8 9 30 #f #f #f))
    (cf-assert-false! "adm-later-hole"
      (dewc-depth-exit-admissible? 30 32 8 9 0 #f #f #t))
    (cf-assert-false! "adm-rec-dirty-kv"
      (dewc-depth-exit-admissible? 30 32 8 9 0 #t #t #f))

    ;; 3. Certified depth-exit & 0L resume
    (cf-assert-true! "cert-ok"
      (dewc-depth-exit-certified? 30 32 2200 8801 9800 200 21 0 105 500 #t))
    ;; Boundary: exact equality `margin == bound` MUST fail closed (strict `>`)
    (cf-assert-false! "cert-eq-bound-reject"
      (dewc-depth-exit-certified? 30 32 2200 8800 9800 200 21 0 105 500 #t))
    ;; Real silicon L26 OpenJEV counterexample (`YES=-0.366, NO=1.450, gap=1817, R=151`)
    (cf-assert-false! "cert-openjev-l26-reject"
      (dewc-depth-exit-certified? 26 32 2200 1817 8600 1400 151 0 105 500 #t))
    (cf-assert-false! "cert-struct-false"
      (dewc-depth-exit-certified? 30 32 2200 12000 9800 200 21 0 105 500 #f))
    (cf-assert-false! "cert-defeater"
      (dewc-depth-exit-certified? 30 32 2200 12000 9800 200 21 1 105 500 #t))
    (cf-assert-false! "cert-small-bp-margin"
      (dewc-depth-exit-certified? 30 32 2200 12000 9100 8800 95 0 105 500 #t))
    (cf-assert-true! "resume-early"
      (dewc-depth-exit-zero-recompute-resume-valid? 0 0 30 32 #t))
    (cf-assert-true! "resume-tail"
      (dewc-depth-exit-zero-recompute-resume-valid? 0 6 26 32 #f))
    (cf-assert-false! "resume-recomp-nonzero"
      (dewc-depth-exit-zero-recompute-resume-valid? 1 6 26 32 #f))
    (cf-assert-false! "resume-tail-short"
      (dewc-depth-exit-zero-recompute-resume-valid? 0 5 26 32 #f))

    ;; 4. Tier 2 Waterfill partition conservation & J/VCA anti-hacking floor
    (cf-assert-true! "wf-conserved"
      (dewc-waterfill-partition-conserved? 6 2 1 1 2 2 4 980 1500))
    (cf-assert-false! "wf-dropped-probe"
      (dewc-waterfill-partition-conserved? 6 1 1 1 2 2 5 980 1500))
    (cf-assert-false! "wf-mimo-overflow"
      (dewc-waterfill-partition-conserved? 6 3 1 1 1 6 0 980 1500))
    (cf-assert-false! "wf-vsync-breach"
      (dewc-waterfill-partition-conserved? 6 2 1 1 2 2 4 1501 1500))
    (cf-assert-false! "wf-cap-breach"
      (dewc-waterfill-partition-conserved? 6 2 1 1 2 2 4 1600 1600))
    (cf-assert-true! "jvca-dens-ok"
      (dewc-jvca-density-admissible? 150 1000 18000 30000))
    (cf-assert-false! "jvca-dens-149"
      (dewc-jvca-density-admissible? 149 1000 18000 30000))
    (cf-assert-false! "jvca-power-cap"
      (dewc-jvca-density-admissible? 500 1000 30000 30000))
    (cf-assert-false! "jvca-zero-e"
      (dewc-jvca-density-admissible? 500 0 18000 30000))
    (cf-assert-eq! "jvca-uj-ok" (dewc-jvca-uj-per-verified-action 4500 3) 1500)
    (cf-assert-eq! "jvca-uj-zero" (dewc-jvca-uj-per-verified-action 4500 0) 0)

    ;; 5. Surgical DReD cone revocation soundness (0% stale bleed, 0% collateral)
    (cf-assert-eq! "fact-bit-mod" (dewc-fact-bit-index 55) 3)
    (cf-assert-eq! "fact-bit-neg" (dewc-fact-bit-index -7) 0)
    (cf-assert-true! "dred-disjoint-survives" (dewc-dred-entry-survives? 5 2))
    (cf-assert-false! "dred-overlap-revoked" (dewc-dred-entry-survives? 5 4))
    (cf-assert-false! "dred-neg-fail-closed" (dewc-dred-entry-survives? -1 0))
    (cf-assert-true! "dred-sound-revoke" (dewc-dred-revocation-sound? 5 4 #f))
    (cf-assert-true! "dred-sound-keep"   (dewc-dred-revocation-sound? 5 2 #t))
    (cf-assert-false! "dred-stale-bleed" (dewc-dred-revocation-sound? 5 4 #t))
    (cf-assert-false! "dred-collateral"  (dewc-dred-revocation-sound? 5 2 #f))
    (cf-assert-true! "dred-cons-ok"      (dewc-dred-cone-conservation-valid? 10 3 7 0))
    (cf-assert-false! "dred-cons-bleed"  (dewc-dred-cone-conservation-valid? 10 3 7 1))
    (cf-assert-false! "dred-cons-sum"    (dewc-dred-cone-conservation-valid? 10 3 6 0)))

  properties:
  (list
    (cf-property 'dewc-pbt-margin-le-bound-always-resumes
      (gen-fixnum-range 0 8800)
      (lambda (_spec mg)
        (not (dewc-depth-exit-certified? 30 32 2200 mg 9900 100 10 0 105 500 #t)))
      trials: 50 seed: 41701)
    (cf-property 'dewc-pbt-dred-overlap-never-survives
      (gen-fixnum-range 1 255)
      (lambda (_spec m)
        (and (not (dewc-dred-entry-survives? m m))
             (not (dewc-dred-revocation-sound? m m #t))))
      trials: 50 seed: 41702)
    (cf-property 'dewc-pbt-low-jvca-density-always-rejected
      (gen-fixnum-range 0 149)
      (lambda (_spec g)
        (not (dewc-jvca-density-admissible? g 1000 15000 30000)))
      trials: 40 seed: 41703))

  worker-setup:
  (lambda () 'ok)

  worker-step!:
  (lambda (_ctx tid k)
    (let* ((el  (fx+ 24 (fxmodulo (fx+ tid k) 7)))
           (tb  (dewc-tail-flip-bound-milli el 32 2200))
           (ok1 (dewc-depth-exit-certified? el 32 2200 (fx+ tb 1) 9800 200 20 0 105 500 #t))
           (ok2 (not (dewc-depth-exit-certified? el 32 2200 tb 9800 200 20 0 105 500 #t)))
           (m   (fxarithmetic-shift-left 1 (fxmodulo (fx+ tid k) 30)))
           (ok3 (dewc-dred-revocation-sound? m m #f)))
      (unless (and ok1 ok2 ok3)
        (error "concurrent depth-exit-waterfill-continuum invariant failed" tid k))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((el  (cf-jint (cf-jref final-st "exitLayer")))
           (mg  (cf-jint (cf-jref final-st "rawMarginMilli")))
           (r   (cf-jint (cf-jref final-st "riskLcbMnats")))
           (pr  (cf-jint (cf-jref final-st "prefixRecomp")))
           (sb  (cf-jint (cf-jref final-st "staleDredBleed"))))
      ;; Attack 1: Real-silicon L26 OpenJEV counterexample MUST be rejected
      (cf-assert-false! "attack-lipschitz-depth-exit-blocked"
        (dewc-depth-exit-certified? el 32 +dewc-default-tail-lip-milli+ mg 8600 1400 r 0 105 500 #t))
      ;; Attack 2: Non-zero prefix recomputation MUST be rejected
      (cf-assert-false! "attack-prefix-recomp-blocked"
        (dewc-depth-exit-zero-recompute-resume-valid? pr 0 el 32 #t))
      ;; Attack 3: DReD stale bleed > 0 MUST be rejected
      (cf-assert-false! "attack-dred-bleed-blocked"
        (dewc-dred-cone-conservation-valid? 4 1 3 sb)))))

(def (main . args)
  (conformance-funflow-main! DepthExitWaterfillContinuumConformanceSpec. args))
