;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/interface.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/types
        :tao3k/kontinuum/profiles/inference/interface)

(include "conformance-funflow-runner.ss")

(.def (ProfilesInferenceInterfaceSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-inference-interface-safety"
  source-path:          "profiles/inference/interface.ss"
  boundary-probe-id:    "profiles-inference-interface-safety:bounds"
  concurrency-probe-id: "profiles-inference-interface-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Interface seal, identity, scope-contract & exact 73-slot LUT count
    (cf-assert-true!  "iface-sealed"  (inference-profiles-interface-sealed?))
    (cf-assert-eq!    "export-count"  (inference-profile-export-count) 73)
    (cf-assert-eq!    "identity-sym"  (.@ InferenceProfiles identity) 'inference)
    (cf-assert-true!  "scope-el-ok"   (element? InferenceProfilesScopeType
                                                (.@ (.@ InferenceProfiles core) exports)))

    ;; 2. O(1) export-slot lookup & fail-closed rejection on unknown/non-symbol
    (cf-assert-true!  "known-reg"     (inference-profile-export-known? 'registry))
    (cf-assert-true!  "known-bundle"  (inference-profile-export-known? 'ProfileBundle.))
    (cf-assert-true!  "known-lower"   (inference-profile-export-known? 'lower-bundle))
    (cf-assert-true!  "known-model"   (inference-profile-export-known? 'ModelProfile.))
    (cf-assert-false! "unknown-slot"  (inference-profile-export-known? 'nonexistent-profile-slot))
    (cf-assert-false! "non-sym-known" (inference-profile-export-known? "registry"))
    (cf-assert-true!  "ref-reg-eq"    (eq? (inference-profile-export-ref 'registry)
                                           (.@ InferenceProfiles profile-catalog)))
    (cf-assert-true!  "ref-lower-fn"  (procedure? (inference-profile-export-ref 'lower-bundle)))
    (cf-assert-true!  "ref-obj-ok"    (object? (inference-profile-export-ref 'ProfileBundle.)))
    (cf-assert-true!  "ref-rej-unk"   (cf-rejects-error? (lambda () (inference-profile-export-ref 'nonexistent-profile-slot))))
    (cf-assert-true!  "ref-rej-str"   (cf-rejects-error? (lambda () (inference-profile-export-ref "registry"))))

    ;; 3. O(1) canonical tag whitelist
    (cf-assert-true!  "tag-k"         (inference-profile-tag-known? 'kontinuum))
    (cf-assert-true!  "tag-layer"     (inference-profile-tag-known? 'kontinuum.layer.profile))
    (cf-assert-true!  "tag-reg"       (inference-profile-tag-known? 'kontinuum.profile.registry))
    (cf-assert-true!  "tag-tune"      (inference-profile-tag-known? 'kontinuum.profile.self-tuning))
    (cf-assert-false! "tag-unk"       (inference-profile-tag-known? 'kontinuum.unknown))
    (cf-assert-false! "tag-non-sym"   (inference-profile-tag-known? "kontinuum")))

  state-check!:
  (lambda (st _idx)
    (let ((ec     (cf-jint  (cf-jref st "exportCount")))
          (tc     (cf-jint  (cf-jref st "tagCount")))
          (known  (cf-jbool (cf-jref st "slotKnown")))
          (sealed (cf-jbool (cf-jref st "interfaceSealed")))
          (uo     (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-eq!    "st-ec-73"     (inference-profile-export-count) ec)
      (cf-assert-eq!    "st-tc-4"      (length (.@ InferenceProfiles tags)) tc)
      (cf-assert-true!  "st-known"     (and known (inference-profile-export-known? 'registry)))
      (cf-assert-true!  "st-sealed"    (and sealed (inference-profiles-interface-sealed?)))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((slots '#(registry ProfileBundle. lower-bundle validate-bundle ModelProfile. HardwareProfile.))
           (tags  '#(kontinuum kontinuum.layer.profile kontinuum.profile.registry kontinuum.profile.self-tuning))
           (s     (vector-ref slots (fxmodulo (fx+ wid it) 6)))
           (tag   (vector-ref tags  (fxmodulo (fx+ wid it) 4))))
      (cf-assert-true! "w-sealed" (inference-profiles-interface-sealed?))
      (cf-assert-true! "w-known"  (inference-profile-export-known? s))
      (cf-assert-true! "w-ref"    (if (inference-profile-export-ref s) #t #f))
      (cf-assert-true! "w-tag"    (inference-profile-tag-known? tag))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((ec (cf-jint (cf-jref final-st "exportCount"))))
      (cf-assert-true!  "atk-count-mismatch" (not (fx= (inference-profile-export-count) ec)))
      (cf-assert-false! "atk-unknown-slot"   (inference-profile-export-known? 'forged-slot))
      (cf-assert-false! "atk-unknown-tag"    (inference-profile-tag-known? 'forged.tag))
      (cf-assert-true!  "atk-ref-err"        (cf-rejects-error? (lambda () (inference-profile-export-ref 'forged-slot)))))))

(def (main . args)
  (conformance-funflow-main! ProfilesInferenceInterfaceSafetySpec. args))
