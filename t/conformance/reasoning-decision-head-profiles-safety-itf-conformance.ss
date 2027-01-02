;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `reasoning/decision-head/decision-head-backend-profiles.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend-profiles)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%str-has-substr? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (and (fx<= nn hn)
         (let lp ((i 0))
           (cond
             ((fx> (fx+ i nn) hn) #f)
             ((let clp ((j 0))
                (cond
                  ((fx>= j nn) #t)
                  ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                   (clp (fx+ j 1)))
                  (else #f)))
              #t)
             (else (lp (fx+ i 1))))))))

(.def (ReasoningDecisionHeadProfilesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "reasoning-decision-head-profiles-safety"
  source-path:          "reasoning/decision-head/decision-head-backend-profiles.ss"
  boundary-probe-id:    "reasoning-decision-head-profiles-safety:bounds"
  concurrency-probe-id: "reasoning-decision-head-profiles-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Builtin O(1) backend LUT membership
    (cf-assert-true!  "be-metal"  (decision-head-builtin-backend? 'apple-metal))
    (cf-assert-true!  "be-cuda"   (decision-head-builtin-backend? 'cuda))
    (cf-assert-true!  "be-cpu"    (decision-head-builtin-backend? 'portable-cpu))
    (cf-assert-false! "be-typo"   (decision-head-builtin-backend? 'metal-typo))
    (cf-assert-false! "be-rocm"   (decision-head-builtin-backend? 'rocm))
    (cf-assert-false! "be-int"    (decision-head-builtin-backend? 42))

    ;; 2. Strict power-of-two alignment bounds
    (cf-assert-true!  "al-16"     (decision-head-align-valid? 16))
    (cf-assert-true!  "al-256"    (decision-head-align-valid? 256))
    (cf-assert-true!  "al-4096"   (decision-head-align-valid? 4096))
    (cf-assert-false! "al-0"      (decision-head-align-valid? 0))
    (cf-assert-false! "al-8"      (decision-head-align-valid? 8))
    (cf-assert-false! "al-13"     (decision-head-align-valid? 13))
    (cf-assert-false! "al-8192"   (decision-head-align-valid? 8192))
    (cf-assert-false! "al-str"    (decision-head-align-valid? "256"))

    ;; 3. Zero-alloc ASCII identifier kernel-name validator
    (cf-assert-true!  "kn-ok"     (decision-head-kernel-name-valid? "dh_linear_f32"))
    (cf-assert-true!  "kn-caps"   (decision-head-kernel-name-valid? "DH_Op_9"))
    (cf-assert-false! "kn-empty"  (decision-head-kernel-name-valid? ""))
    (cf-assert-false! "kn-space"  (decision-head-kernel-name-valid? "dh linear"))
    (cf-assert-false! "kn-semi"   (decision-head-kernel-name-valid? "dh;drop"))
    (cf-assert-false! "kn-over"   (decision-head-kernel-name-valid? (make-string 129 #\a)))
    (cf-assert-false! "kn-non"    (decision-head-kernel-name-valid? 'dh_linear_f32))
    (cf-assert-true!  "kns-def"   (decision-head-kernel-names-coherent? DecisionHeadDefaultKernelNames.))
    (cf-assert-false! "kns-bad"   (decision-head-kernel-names-coherent?
                                    (.o linear: "" add-broadcast: "a" layernorm: "b"
                                        set-attn: "c" bilinear: "d" concat-qo: "e" scale-logits: "f")))

    ;; 4. Builtin & derived profile coherence + fail-closed derivation
    (cf-assert-true! "prof-cpu"   (decision-head-backend-profile-coherent? PortableCpuDecisionHeadBackendProfile.))
    (cf-assert-true! "prof-metal" (decision-head-backend-profile-coherent? AppleMetalDecisionHeadBackendProfile.))
    (cf-assert-true! "prof-cuda"  (decision-head-backend-profile-coherent? CudaDecisionHeadBackendProfile.))
    (cf-assert-false! "prof-non"  (decision-head-backend-profile-coherent? 'not-a-profile))
    (let ((msl (.@ AppleMetalDecisionHeadBackendProfile. kernel-source)))
      (cf-assert-true! "msl-lane0-acc" (%str-has-substr? msl "if (lane == 0u) sm[sg] = acc;"))
      (cf-assert-true! "msl-lane0-s"   (%str-has-substr? msl "if (lane == 0u) sm[sg] = s;"))
      (cf-assert-true! "msl-lane0-v"   (%str-has-substr? msl "if (lane == 0u) sm[sg] = v;")))

    (let ((rocm (derive-decision-head-backend-profile
                  DecisionHeadBackendProfileBase.
                  (.o profile-id: 'decision-head-backend-rocm
                      backend: 'rocm
                      shader-language: 'hip
                      zero-copy-resident?: #t
                      max-options: 64
                      max-head-dim: 512
                      align-bytes: 64))))
      (cf-assert-true! "rocm-coh" (decision-head-backend-profile-coherent? rocm))
      (cf-assert-eq! "rocm-resolve" (.@ (resolve-decision-head-backend-profile rocm) backend) 'rocm))

    (cf-assert-rejects! "bad-align-derive"
      (lambda () (derive-decision-head-backend-profile DecisionHeadBackendProfileBase. (.o align-bytes: 13))))
    (cf-assert-rejects! "bad-maxopt-derive"
      (lambda () (derive-decision-head-backend-profile DecisionHeadBackendProfileBase. (.o max-options: 1))))
    (cf-assert-rejects! "bad-maxhd-derive"
      (lambda () (derive-decision-head-backend-profile DecisionHeadBackendProfileBase. (.o max-head-dim: 0))))
    (cf-assert-rejects! "bad-metal-empty-src"
      (lambda () (derive-decision-head-backend-profile AppleMetalDecisionHeadBackendProfile. (.o kernel-source: ""))))
    (cf-assert-rejects! "bad-metal-lang"
      (lambda () (derive-decision-head-backend-profile AppleMetalDecisionHeadBackendProfile. (.o shader-language: 'cuda-ptx))))
    (cf-assert-rejects! "bad-zero-ffi"
      (lambda () (derive-decision-head-backend-profile DecisionHeadBackendProfileBase. (.o zero-ffi?: #f))))

    ;; 5. Resolution: auto-detect, symbol, flat record, nested hardware record, fail-closed typo
    (cf-assert-true! "res-auto"   (decision-head-backend-profile-coherent? (resolve-decision-head-backend-profile #f)))
    (cf-assert-eq!   "res-metal"  (.@ (resolve-decision-head-backend-profile 'apple-metal) backend) 'apple-metal)
    (cf-assert-eq!   "res-cuda"   (.@ (resolve-decision-head-backend-profile 'cuda) backend) 'cuda)
    (cf-assert-eq!   "res-cpu"    (.@ (resolve-decision-head-backend-profile 'portable-cpu) backend) 'portable-cpu)
    (cf-assert-eq!   "res-rec"    (.@ (resolve-decision-head-backend-profile (.o backend: 'cuda)) backend) 'cuda)
    (cf-assert-eq!   "res-nested" (.@ (resolve-decision-head-backend-profile (.o hardware: (.o backend: 'apple-metal))) backend) 'apple-metal)
    (cf-assert-rejects! "res-typo-fail-closed" (lambda () (resolve-decision-head-backend-profile 'typo-gpu)))
    (cf-assert-rejects! "res-bad-spec"         (lambda () (resolve-decision-head-backend-profile 999))))

  state-check!:
  (lambda (st _idx)
    (let* ((bt  (cf-jint  (cf-jref st "backendTag")))
           (mo  (cf-jint  (cf-jref st "maxOptions")))
           (mhd (cf-jint  (cf-jref st "maxHeadDim")))
           (ab  (cf-jint  (cf-jref st "alignBytes")))
           (nc  (cf-jbool (cf-jref st "namesClean")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (sym (case bt ((1) 'apple-metal) ((2) 'cuda) (else 'portable-cpu)))
           (base (resolve-decision-head-backend-profile sym))
           (der  (derive-decision-head-backend-profile
                   base
                   (.o max-options: mo max-head-dim: mhd align-bytes: ab))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-clean"     nc)
      (cf-assert-true!  "st-al-ok"     (decision-head-align-valid? ab))
      (cf-assert-true!  "st-der-coh"   (decision-head-backend-profile-coherent? der))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((sym (case (fxmodulo (fx+ wid it) 3)
                  ((0) 'apple-metal) ((1) 'cuda) (else 'portable-cpu)))
           (p   (resolve-decision-head-backend-profile sym)))
      (cf-assert-true! "w-coh" (decision-head-backend-profile-coherent? p))
      (cf-assert-eq!   "w-be"  (.@ p backend) sym)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((ab (cf-jint (cf-jref final-st "alignBytes"))))
      (cf-assert-false! "attack-align-rejected" (decision-head-align-valid? ab))
      (cf-assert-rejects! "attack-typo-backend-rejected"
        (lambda () (resolve-decision-head-backend-profile 'typo-backend)))
      (cf-assert-rejects! "attack-bad-derive-rejected"
        (lambda () (derive-decision-head-backend-profile
                     DecisionHeadBackendProfileBase.
                     (.o align-bytes: ab)))))))

(def (main . args)
  (conformance-funflow-main! ReasoningDecisionHeadProfilesSafetySpec. args))
