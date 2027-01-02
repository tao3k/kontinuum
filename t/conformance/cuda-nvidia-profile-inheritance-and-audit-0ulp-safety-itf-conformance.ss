;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/platforms/cuda-nvidia.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%sm-code->sym code)
  (case code
    ((89) 'cuda-sm89)
    ((90) 'cuda-sm90)
    (else 'cuda-sm-invalid)))

(.def (CudaNvidiaProfileInheritanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety"
  source-path:          "profiles/platforms/cuda-nvidia.ss"
  boundary-probe-id:    "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety:sm89-sm90-hw-staged-inheritance-lookup-and-0ulp-bounds"
  concurrency-probe-id: "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety:concurrent-8thread-cuda-profile-lookup-and-overlay-storm"
  attack-probe-id:      "cuda-nvidia-profile-inheritance-and-audit-0ulp-safety:attack:unknown-cuda-target-ssm-ring-overflow-or-non-cuda-hw-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((sm   (cf-jint (cf-jref st "smCode")))
           (ram  (cf-jint (cf-jref st "ramMib")))
           (sram (cf-jint (cf-jref st "sramBytes")))
           (ring (cf-jint (cf-jref st "ssmRingMib")))
           (pool (cf-jint (cf-jref st "ssmPoolMib")))
           (ov?  (cf-jbool (cf-jref st "audit0UlpOverlay")))
           (tgt  (%sm-code->sym sm))
           (hw   (cuda-hardware-for-silicon tgt))
           (prof (cuda-profile-for-silicon tgt)))
      (cf-assert-true! "replay-tgt-valid" (cuda-silicon-target? tgt))
      (cf-assert-true! "replay-hw-valid" (cuda-hardware-desc-valid? hw))
      (cf-assert-eq! "replay-ram-eq" (hardware-profile-desc-ram-mib hw) ram)
      (cf-assert-eq! "replay-sram-eq" (hardware-profile-desc-max-sram-bytes hw) sram)
      (cf-assert-eq! "replay-ring-eq" (hardware-profile-desc-ssm-ring-max-mib hw) ring)
      (cf-assert-eq! "replay-pool-eq" (hardware-profile-desc-ssm-pool-mib hw) pool)
      (when ov?
        (let ((ovp (cuda-profile-audit-0ulp-overlay tgt)))
          (cf-assert-true! "replay-ov-0ulp" (kernel-profile-desc-require-audit-0ulp? ovp))
          (cf-assert-true! "replay-ov-valid" (kernel-profile-desc-valid? ovp))
          (cf-assert-false! "replay-ov-digest-diff"
            (eqv? (kernel-profile-digest-fnv64 prof) (kernel-profile-digest-fnv64 ovp)))))))

  boundary-check!:
  (lambda ()
    ;; 1. Built-in SM89/SM90 POO inheritance & load-time invariants
    (assert-cuda-nvidia-profiles-valid!)
    (cf-assert-true! "pair-valid"
      (cuda-profile-pair-valid?
        +ref-hw-cuda-sm89-24gb+ +ref-hw-cuda-sm90-80gb+
        +kernel-profile-cuda-sm89+ +kernel-profile-cuda-sm90+))
    (cf-assert-true! "staged-aligned"
      (cuda-nvidia-staged-specs-aligned? +kernel-profile-cuda-sm89+ +kernel-profile-cuda-sm90+))
    (cf-assert-true! "sm89-hw-ok" (cuda-hardware-desc-valid? +ref-hw-cuda-sm89-24gb+))
    (cf-assert-true! "sm90-hw-ok" (cuda-hardware-desc-valid? +ref-hw-cuda-sm90-80gb+))
    (cf-assert-eq! "sm89-ram" (hardware-profile-desc-ram-mib +ref-hw-cuda-sm89-24gb+) 24576)
    (cf-assert-eq! "sm90-ram" (hardware-profile-desc-ram-mib +ref-hw-cuda-sm90-80gb+) 81920)
    (cf-assert-eq! "sm89-sram" (hardware-profile-desc-max-sram-bytes +ref-hw-cuda-sm89-24gb+) 49152)
    (cf-assert-eq! "sm90-sram" (hardware-profile-desc-max-sram-bytes +ref-hw-cuda-sm90-80gb+) 49152)
    (cf-assert-true! "sm89-rules-nonempty" (pair? (cuda-dispatch-rules-for-silicon 'cuda-sm89)))
    (cf-assert-true! "sm90-rules-nonempty" (pair? (cuda-dispatch-rules-for-silicon 'cuda-sm90)))

    ;; 2. Target predicates & fail-closed lookups
    (cf-assert-true! "tgt-sm89" (cuda-silicon-target? 'cuda-sm89))
    (cf-assert-true! "tgt-sm90" (cuda-silicon-target? 'cuda-sm90))
    (cf-assert-false! "tgt-sm70-rej" (cuda-silicon-target? 'cuda-sm70))
    (cf-assert-false! "tgt-apple-rej" (cuda-silicon-target? 'apple-m4))
    (cf-assert-false! "tgt-str-rej" (cuda-silicon-target? "cuda-sm89"))
    (cf-assert-rejects! "hw-lookup-bad-rej" (lambda () (cuda-hardware-for-silicon 'cuda-sm70)))
    (cf-assert-rejects! "rules-lookup-bad-rej" (lambda () (cuda-dispatch-rules-for-silicon 'cuda-sm70)))
    (cf-assert-rejects! "prof-lookup-bad-rej" (lambda () (cuda-profile-for-silicon 'cuda-sm70)))

    ;; 3. Audit0ULP immutable overlay derivation
    (let ((ov89 (cuda-profile-audit-0ulp-overlay 'cuda-sm89))
          (ov90 (cuda-profile-audit-0ulp-overlay 'cuda-sm90 'custom-sm90-strict)))
      (cf-assert-eq! "ov89-id" (kernel-profile-desc-id ov89) 'cuda-sm89-audit-0ulp)
      (cf-assert-eq! "ov90-id" (kernel-profile-desc-id ov90) 'custom-sm90-strict)
      (cf-assert-true! "ov89-0ulp" (kernel-profile-desc-require-audit-0ulp? ov89))
      (cf-assert-true! "ov90-0ulp" (kernel-profile-desc-require-audit-0ulp? ov90))
      (cf-assert-true! "ov89-valid" (kernel-profile-desc-valid? ov89))
      (cf-assert-true! "ov90-valid" (kernel-profile-desc-valid? ov90)))
    (cf-assert-rejects! "ov-bad-tgt-rej" (lambda () (cuda-profile-audit-0ulp-overlay 'cuda-sm70)))
    (cf-assert-rejects! "ov-bad-id-rej" (lambda () (cuda-profile-audit-0ulp-overlay 'cuda-sm89 "not-sym")))

    ;; 4. Forged hardware & pair invariant rejections
    (let ((hw-wrong-bk  (make-hardware-profile-desc 'bad 'metal 'cuda-sm89 49152 24576 3072 512 16384 8))
          (hw-ring-oob  (make-hardware-profile-desc 'bad 'cuda  'cuda-sm89 49152 24576 512 1024 16384 8))
          (hw-zero-sram (make-hardware-profile-desc 'bad 'cuda  'cuda-sm89 0     24576 3072 512 16384 8))
          (hw-zero-ram  (make-hardware-profile-desc 'bad 'cuda  'cuda-sm89 49152 0     3072 512 16384 8))
          (hw-zero-wrk  (make-hardware-profile-desc 'bad 'cuda  'cuda-sm89 49152 24576 3072 512 16384 0)))
      (cf-assert-false! "hw-non-desc-rej" (cuda-hardware-desc-valid? #f))
      (cf-assert-false! "hw-wrong-bk-rej" (cuda-hardware-desc-valid? hw-wrong-bk))
      (cf-assert-false! "hw-ring-oob-rej" (cuda-hardware-desc-valid? hw-ring-oob))
      (cf-assert-false! "hw-zero-sram-rej" (cuda-hardware-desc-valid? hw-zero-sram))
      (cf-assert-false! "hw-zero-ram-rej" (cuda-hardware-desc-valid? hw-zero-ram))
      (cf-assert-false! "hw-zero-wrk-rej" (cuda-hardware-desc-valid? hw-zero-wrk))
      (cf-assert-false! "pair-swapped-hw-rej"
        (cuda-profile-pair-valid?
          +ref-hw-cuda-sm90-80gb+ +ref-hw-cuda-sm89-24gb+
          +kernel-profile-cuda-sm89+ +kernel-profile-cuda-sm90+))
      (cf-assert-false! "pair-same-prof-rej"
        (cuda-profile-pair-valid?
          +ref-hw-cuda-sm89-24gb+ +ref-hw-cuda-sm90-80gb+
          +kernel-profile-cuda-sm89+ +kernel-profile-cuda-sm89+))))

  worker-setup:
  (lambda () #t)

  worker-step!:
  (lambda (_ctx _w i)
    (let* ((tgt (if (even? i) 'cuda-sm89 'cuda-sm90))
           (hw  (cuda-hardware-for-silicon tgt))
           (ov  (cuda-profile-audit-0ulp-overlay tgt)))
      (assert-cuda-nvidia-profiles-valid!)
      (cf-assert-true! "conc-hw-valid" (cuda-hardware-desc-valid? hw))
      (cf-assert-true! "conc-ov-0ulp" (kernel-profile-desc-require-audit-0ulp? ov))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sm   (cf-jint (cf-jref final-st "smCode")))
          (ram  (cf-jint (cf-jref final-st "ramMib")))
          (sram (cf-jint (cf-jref final-st "sramBytes")))
          (ring (cf-jint (cf-jref final-st "ssmRingMib")))
          (pool (cf-jint (cf-jref final-st "ssmPoolMib")))
          (us   (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (and (not (fx= sm 89)) (not (fx= sm 90))) (fx<= ram 0) (fx<= sram 0) (fx> ring pool))
        (cf-assert-false! "attack-bad-sm" (cuda-silicon-target? (%sm-code->sym sm)))
        (cf-assert-rejects! "attack-lookup-bad-sm" (lambda () (cuda-profile-for-silicon (%sm-code->sym sm))))
        (cf-assert-false! "attack-bad-hw"
          (cuda-hardware-desc-valid?
            (make-hardware-profile-desc 'attack 'cuda 'cuda-sm89 sram ram pool ring 0 8)))))))

(def (main . args)
  (conformance-funflow-main! CudaNvidiaProfileInheritanceSpec. args))
