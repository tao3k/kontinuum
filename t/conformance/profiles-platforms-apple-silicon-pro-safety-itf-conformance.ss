;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/platforms/apple-silicon-pro.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/platforms/apple-silicon-pro)

(include "conformance-funflow-runner.ss")

(def (%tier-sym code)
  (case code
    ((1) 'profile-verified)
    ((2) 'dynamic-ai-adapted)
    ((3) 'universal-fallback)
    (else 'invalid-tier)))

(.def (ProfilesPlatformsAppleSiliconProSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-platforms-apple-silicon-pro-safety"
  source-path:          "profiles/platforms/apple-silicon-pro.ss"
  boundary-probe-id:    "profiles-platforms-apple-silicon-pro-safety:bounds"
  concurrency-probe-id: "profiles-platforms-apple-silicon-pro-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed machine, JSON spec, C3-MRO slices, and pre-computed op count
    (cf-assert-true!  "machine-sealed"  (apple-silicon-pro-machine-sealed?))
    (cf-assert-true!  "spec-valid"      (apple-silicon-pro-spec-valid? AppleSiliconProMachineSpec))
    (cf-assert-eq!    "platform-id"     (.@ AppleSiliconProMachine. platform-id) 'macos-apple-pro)
    (cf-assert-eq!    "tier"            (.@ AppleSiliconProMachine. adaptation-tier) 'profile-verified)
    (cf-assert-eq!    "models-ext-id"   (.@ (.@ AppleSiliconProMachine. models) extension-id) 'macos-apple-pro-models)
    (cf-assert-eq!    "ops-ext-id"      (.@ (.@ AppleSiliconProMachine. ops) extension-id) 'macos-apple-pro-ops)
    (cf-assert-true!  "gemma-softcap"   (fl= (exact->inexact (.@ (.@ (.@ AppleSiliconProMachine. models) gemma4) default-softcap)) 0.0))
    (cf-assert-true!  "op-count-pos"    (fx> (apple-silicon-pro-op-count) 0))
    (cf-assert-eq!    "op-count-exact"  (apple-silicon-pro-op-count) (length (.@ (.@ AppleSiliconProMachine. ops) ops)))

    ;; 2. O(1) calibration factor LUT & fail-closed rejection
    (for-each
      (lambda (kv)
        (cf-assert-true! "factor-known" (apple-silicon-pro-factor-known? (car kv)))
        (cf-assert-true! "factor-val"   (fl< (flabs (fl- (apple-silicon-pro-factor-ref (car kv)) (cdr kv))) 1e-6)))
      '((gemma-default-softcap   . 0.0)
        (coalesced-narrow-factor . 0.88)
        (zero-shift-factor       . 0.78)
        (fp32-epilogue-factor    . 1.03)))
    (cf-assert-false! "factor-unk"      (apple-silicon-pro-factor-known? 'nonexistent-factor))
    (cf-assert-false! "factor-str"      (apple-silicon-pro-factor-known? "zero-shift-factor"))
    (cf-assert-true!  "factor-rej-unk"  (cf-rejects-error? (lambda () (apple-silicon-pro-factor-ref 'nonexistent-factor))))
    (cf-assert-true!  "factor-rej-str"  (cf-rejects-error? (lambda () (apple-silicon-pro-factor-ref "zero-shift-factor"))))

    ;; 3. Spec validation fail-closed corners
    (cf-assert-false! "spec-non-obj"    (apple-silicon-pro-spec-valid? 'bad))
    (cf-assert-false! "spec-bad-tier"   (apple-silicon-pro-spec-valid? (.mix (.o adaptation-tier: 'bogus) AppleSiliconProMachineSpec)))
    (cf-assert-false! "spec-neg-sc"     (apple-silicon-pro-spec-valid? (.mix (.o gemma-default-softcap: -0.1) AppleSiliconProMachineSpec)))
    (cf-assert-false! "spec-zero-nf"    (apple-silicon-pro-spec-valid? (.mix (.o coalesced-narrow-factor: 0.0) AppleSiliconProMachineSpec)))
    (cf-assert-false! "spec-zero-zf"    (apple-silicon-pro-spec-valid? (.mix (.o zero-shift-factor: 0.0) AppleSiliconProMachineSpec)))
    (cf-assert-false! "spec-zero-ef"    (apple-silicon-pro-spec-valid? (.mix (.o fp32-epilogue-factor: 0.0) AppleSiliconProMachineSpec)))
    (cf-assert-false! "spec-nan-nf"     (apple-silicon-pro-spec-valid? (.mix (.o coalesced-narrow-factor: +nan.0) AppleSiliconProMachineSpec))))

  state-check!:
  (lambda (st _idx)
    (let* ((tc     (cf-jint  (cf-jref st "tierCode")))
           (sc     (fl/ (exact->inexact (cf-jint (cf-jref st "softcapMilli"))) 1000.0))
           (nm     (fl/ (exact->inexact (cf-jint (cf-jref st "narrowMilli"))) 1000.0))
           (zm     (fl/ (exact->inexact (cf-jint (cf-jref st "zeroShiftMilli"))) 1000.0))
           (em     (fl/ (exact->inexact (cf-jint (cf-jref st "epilogueMilli"))) 1000.0))
           (sealed (cf-jbool (cf-jref st "machineSealed")))
           (uo     (cf-jbool (cf-jref st "unsafeObserved")))
           (spec   (.mix (.o adaptation-tier:         (%tier-sym tc)
                             gemma-default-softcap:   sc
                             coalesced-narrow-factor: nm
                             zero-shift-factor:       zm
                             fp32-epilogue-factor:    em)
                         AppleSiliconProMachineSpec)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and sealed (apple-silicon-pro-machine-sealed?)))
      (cf-assert-true!  "st-spec-ok"   (apple-silicon-pro-spec-valid? spec))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((keys #(gemma-default-softcap coalesced-narrow-factor zero-shift-factor fp32-epilogue-factor))
           (k    (vector-ref keys (fxmodulo (fx+ wid it) 4)))
           (v    (apple-silicon-pro-factor-ref k)))
      (cf-assert-true! "w-sealed"    (apple-silicon-pro-machine-sealed?))
      (cf-assert-true! "w-val-fin"   (and (flonum? v) (flfinite? v) (fl>= v 0.0)))
      (cf-assert-true! "w-ops-pos"   (fx> (apple-silicon-pro-op-count) 0))
      (cf-assert-eq!   "w-pid"       (.@ AppleSiliconProMachine. platform-id) 'macos-apple-pro)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((tc   (cf-jint (cf-jref final-st "tierCode")))
           (sc   (fl/ (exact->inexact (cf-jint (cf-jref final-st "softcapMilli"))) 1000.0))
           (nm   (fl/ (exact->inexact (cf-jint (cf-jref final-st "narrowMilli"))) 1000.0))
           (zm   (fl/ (exact->inexact (cf-jint (cf-jref final-st "zeroShiftMilli"))) 1000.0))
           (em   (fl/ (exact->inexact (cf-jint (cf-jref final-st "epilogueMilli"))) 1000.0))
           (spec (.mix (.o adaptation-tier:         (%tier-sym tc)
                           gemma-default-softcap:   sc
                           coalesced-narrow-factor: nm
                           zero-shift-factor:       zm
                           fp32-epilogue-factor:    em)
                       AppleSiliconProMachineSpec)))
      (cf-assert-false! "atk-spec-rej" (apple-silicon-pro-spec-valid? spec))
      (cf-assert-true!  "atk-lut-rej"  (cf-rejects-error? (lambda () (apple-silicon-pro-factor-ref 'bad-factor)))))))

(def (main . args)
  (conformance-funflow-main! ProfilesPlatformsAppleSiliconProSafetySpec. args))
