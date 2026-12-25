;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/platforms/tile-prototypes.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .cc .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/platforms/tile-prototypes)

(include "conformance-funflow-runner.ss")

(.def (ProfilesPlatformsTilePrototypesSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-platforms-tile-prototypes-safety"
  source-path:          "profiles/platforms/tile-prototypes.ss"
  boundary-probe-id:    "profiles-platforms-tile-prototypes-safety:bounds"
  concurrency-probe-id: "profiles-platforms-tile-prototypes-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Canonical O(1) eq? fast-path and structural SiliconTargetContract checks
    (for-each (lambda (t)
                (cf-assert-true! "canon-fast-ok" (silicon-target-contract-valid? t))
                (cf-assert-true! "canon-elem-ok" (element? SiliconTargetContract t)))
              (list SiliconTargetProto.
                    AppleM2ProTargetProto.
                    AppleM3M4TargetProto.
                    CudaSm89TargetProto.
                    CudaSm90TargetProto.))

    (let ((custom-ok   (.cc AppleM2ProTargetProto. max-tg-sram-bytes: 32768))
          (bad-sram0   (.cc AppleM2ProTargetProto. max-tg-sram-bytes: 0))
          (bad-sramneg (.cc AppleM2ProTargetProto. max-tg-sram-bytes: -1024))
          (bad-missing (.o axis: 'target target-id: 'apple8-m2pro))
          (bad-rules   (.cc AppleM2ProTargetProto. dispatch-rules: '(not-a-rule)))
          (tiny-sram   (.cc AppleM2ProTargetProto. max-tg-sram-bytes: 16))
          (no-0ulp-deq (.cc Q4_0DequantProto. audit-0ulp?: #f)))
      (cf-assert-true!  "custom-ok"       (silicon-target-contract-valid? custom-ok))
      (cf-assert-false! "non-obj-bad"     (silicon-target-contract-valid? #f))
      (cf-assert-false! "sram0-bad"       (silicon-target-contract-valid? bad-sram0))
      (cf-assert-false! "sramneg-bad"     (silicon-target-contract-valid? bad-sramneg))
      (cf-assert-false! "missing-bad"     (silicon-target-contract-valid? bad-missing))
      (cf-assert-false! "rules-bad"       (silicon-target-contract-valid? bad-rules))

      ;; 2. validate-msl-tile & compose-msl-tile fail-closed checks
      (let ((v-ok   (validate-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                       IdentityEpilogueProto. AppleM2ProTargetProto. dim: 512))
            (v-dim0 (validate-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                       IdentityEpilogueProto. AppleM2ProTargetProto. dim: 0))
            (v-btgt (validate-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                       IdentityEpilogueProto. bad-sram0 dim: 512))
            (v-0ulp (validate-msl-tile no-0ulp-deq Amx8x64AccumProto.
                                       IdentityEpilogueProto. AppleM2ProTargetProto. dim: 512 require-0ulp?: #t)))
        (cf-assert-true!  "val-ok"     (tile-validation-ok? v-ok))
        (cf-assert-false! "val-dim0"   (tile-validation-ok? v-dim0))
        (cf-assert-eq!    "val-dim0-r" (tile-validation-reason v-dim0) 'invalid-tile-dim)
        (cf-assert-false! "val-btgt"   (tile-validation-ok? v-btgt))
        (cf-assert-eq!    "val-btgt-r" (tile-validation-reason v-btgt) 'invalid-silicon-target)
        (cf-assert-false! "val-0ulp"   (tile-validation-ok? v-0ulp))
        (cf-assert-eq!    "val-0ulp-r" (tile-validation-reason v-0ulp) 'audit-0ulp-custody-violation))

      (let ((k-ok (compose-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                    IdentityEpilogueProto. AppleM2ProTargetProto. dim: 512)))
        (cf-assert-true! "compose-ok" (staged-msl-kernel? k-ok)))
      (cf-assert-true! "compose-bad-dim-err"
        (cf-rejects-error?
          (lambda ()
            (compose-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                              IdentityEpilogueProto. AppleM2ProTargetProto. dim: -8))))

      ;; 3. compose-ptq1-amx-tile fail-closed checks
      (cf-assert-true! "ptq1-bad-dim-err"
        (cf-rejects-error?
          (lambda ()
            (compose-ptq1-amx-tile Ptq1DequantProto. Amx8x64AccumProto.
                                   IdentityEpilogueProto. AppleM2ProTargetProto. dim: 0))))
      (cf-assert-true! "ptq1-bad-tgt-err"
        (cf-rejects-error?
          (lambda ()
            (compose-ptq1-amx-tile Ptq1DequantProto. Amx8x64AccumProto.
                                   IdentityEpilogueProto. bad-sram0 dim: 5120))))

      ;; 4. select-target-dispatch-rule fail-closed checks
      (let ((rule (select-target-dispatch-rule AppleM2ProTargetProto. 'qkv 'q2t 'decode-b1 1 5120)))
        (cf-assert-true! "rule-ok" (kernel-dispatch-rule? rule)))
      (cf-assert-true! "rule-bad-b-err"
        (cf-rejects-error?
          (lambda () (select-target-dispatch-rule AppleM2ProTargetProto. 'qkv 'q2t 'decode-b1 0 5120))))
      (cf-assert-true! "rule-bad-n-err"
        (cf-rejects-error?
          (lambda () (select-target-dispatch-rule AppleM2ProTargetProto. 'qkv 'q2t 'decode-b1 1 0))))
      (cf-assert-true! "rule-bad-tgt-err"
        (cf-rejects-error?
          (lambda () (select-target-dispatch-rule bad-sram0 'qkv 'q2t 'decode-b1 1 5120))))

      ;; 5. stage-target-27b-suite valid & SRAM-ceiling / dim rejection
      (let ((msl-ks  (stage-target-27b-suite AppleM2ProTargetProto. hidden-dim: 5120 head-dim: 256 bm: 8))
            (cu90-ks (stage-target-27b-suite CudaSm90TargetProto.   hidden-dim: 5120 head-dim: 256 bm: 8)))
        (cf-assert-true! "stage-msl-nonempty"  (pair? msl-ks))
        (cf-assert-true! "stage-cu90-nonempty" (pair? cu90-ks)))
      (cf-assert-true! "stage-bad-h-err"
        (cf-rejects-error? (lambda () (stage-target-27b-suite AppleM2ProTargetProto. hidden-dim: 0 head-dim: 256 bm: 8))))
      (cf-assert-true! "stage-bad-d-err"
        (cf-rejects-error? (lambda () (stage-target-27b-suite AppleM2ProTargetProto. hidden-dim: 5120 head-dim: 0 bm: 8))))
      (cf-assert-true! "stage-bad-bm-err"
        (cf-rejects-error? (lambda () (stage-target-27b-suite AppleM2ProTargetProto. hidden-dim: 5120 head-dim: 256 bm: 0))))
      (cf-assert-true! "stage-bad-tgt-err"
        (cf-rejects-error? (lambda () (stage-target-27b-suite bad-sram0 hidden-dim: 5120 head-dim: 256 bm: 8))))
      (cf-assert-true! "stage-sram-ceil-err"
        (cf-rejects-error? (lambda () (stage-target-27b-suite tiny-sram hidden-dim: 5120 head-dim: 256 bm: 8))))))

  state-check!:
  (lambda (st _idx)
    (let* ((sram (cf-jint  (cf-jref st "sramBudget")))
           (dim  (cf-jint  (cf-jref st "tileDim")))
           (bm   (cf-jint  (cf-jref st "batchSize")))
           (a0   (cf-jbool (cf-jref st "audit0Ulp")))
           (ok   (cf-jbool (cf-jref st "contractValid")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (tgt  (if (fx> sram 32768) CudaSm90TargetProto. AppleM2ProTargetProto.))
           (v    (validate-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                    IdentityEpilogueProto. tgt dim: dim require-0ulp?: a0)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-ok"        ok)
      (cf-assert-true!  "st-bm-pos"    (fx> bm 0))
      (cf-assert-true!  "st-tgt-ok"    (silicon-target-contract-valid? tgt))
      (cf-assert-true!  "st-val-ok"    (tile-validation-ok? v))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((tgt (if (fx= (fxmodulo (fx+ wid it) 2) 0) AppleM2ProTargetProto. CudaSm90TargetProto.))
           (v   (validate-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                   IdentityEpilogueProto. tgt dim: 512)))
      (cf-assert-true! "w-tgt-ok" (silicon-target-contract-valid? tgt))
      (cf-assert-true! "w-val-ok" (tile-validation-ok? v))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((sram    (cf-jint (cf-jref final-st "sramBudget")))
           (dim     (cf-jint (cf-jref final-st "tileDim")))
           (bad-tgt (.cc AppleM2ProTargetProto. max-tg-sram-bytes: sram))
           (v       (validate-msl-tile Q4_0DequantProto. Amx8x64AccumProto.
                                       IdentityEpilogueProto. bad-tgt dim: dim)))
      (cf-assert-false! "attack-bad-tgt-rejected" (silicon-target-contract-valid? bad-tgt))
      (cf-assert-false! "attack-bad-dim-rejected" (tile-validation-ok? v)))))

(def (main . args)
  (conformance-funflow-main! ProfilesPlatformsTilePrototypesSafetySpec. args))
