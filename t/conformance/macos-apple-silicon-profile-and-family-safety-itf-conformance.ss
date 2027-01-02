;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/platforms/macos-apple-silicon.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ .o .call .ref)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%qos-sym code)
  (case code
    ((1) 'efficiency-background)
    ((2) 'balanced)
    (else 'performance-foreground)))

(.def (MacosAppleSiliconProfileSpec. @ ConformanceFunflowSpec.)
  target-name:          "macos-apple-silicon-profile-and-family-safety"
  source-path:          "profiles/platforms/macos-apple-silicon.ss"
  boundary-probe-id:    "macos-apple-silicon-profile-and-family-safety:pro-max-overlays-and-kernel-family-sram-bounds"
  concurrency-probe-id: "macos-apple-silicon-profile-and-family-safety:concurrent-8thread-profile-and-family-specialize-storm"
  attack-probe-id:      "macos-apple-silicon-profile-and-family-safety:attack:neg-sram-32k-ceiling-breach-or-bad-qos-tier-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((tm (cf-jint (cf-jref st "tileM")))
           (tn (cf-jint (cf-jref st "tileN")))
           (tk (cf-jint (cf-jref st "tileK")))
           (mb (cf-jint (cf-jref st "maxBatch")))
           (sb (cf-jint (cf-jref st "sramBytes")))
           (sc (cf-jint (cf-jref st "sramCapBytes")))
           (qt (%qos-sym (cf-jint (cf-jref st "qosTierCode"))))
           (sp (specialize-kernel-family KernelFamilySpec.
                 family-id: 'replay-family
                 tile-m: tm tile-n: tn tile-k: tk
                 max-batch: mb sram-bytes: sb sram-cap-bytes: sc
                 tdp-qos-tier: qt)))
      (cf-assert-true! "replay-family-valid" (apple-kernel-family-valid? sp))
      (cf-assert-eq! "replay-family-sram" (.@ sp sram-bytes) sb)
      (cf-assert-eq! "replay-family-qos" (.@ sp tdp-qos-tier) qt)))

  boundary-check!:
  (lambda ()
    ;; 1. Verify embedded Apple Silicon Pro / Max profiles, dispatch rules, overlays, and 19 families
    (cf-assert-eq! "pro-profile-id" (.ref AppleSiliconProProfile. 'profile-id) 'apple8-m2pro-ref)
    (cf-assert-eq! "max-inherits-backend" (.ref (.ref AppleSiliconMaxProfile. 'hardware) 'backend) 'apple-metal)
    (cf-assert-true! "rules-nonempty" (pair? +apple8-m2pro-q2t-rules+))
    (cf-assert-true! "families-nonempty" (fx>= (length +apple8-semantic-kernel-families+) 19))
    (cf-assert-eq! "spec-groups-count" (length (apple-spec-group-keys)) 8)
    (for-each (lambda (f)
                (cf-assert-true! "builtin-family-valid" (apple-kernel-family-valid? f)))
              +apple8-semantic-kernel-families+)
    (cf-assert-true! "default-family-valid" (apple-kernel-family-valid? KernelFamilySpec.))
    (cf-assert-true! "overlays-present"
      (and +kernel-profile-apple8-base+ +kernel-profile-apple8-gqa+
           +kernel-profile-apple8-hybrid-ssm+ +kernel-profile-apple8-ptq1-raw+
           +kernel-profile-apple8-q2t+ +kernel-profile-apple8-ssm-gqa+
           +kernel-profile-apple8-ptq1-amx+ +kernel-profile-apple8-ptq1-x3-fast+
           +kernel-profile-apple8-vpt-amx+ #t))

    ;; 2. Positive specializations across all 3 closed QoS tiers
    (for-each
      (lambda (qt)
        (let ((sp (specialize-kernel-family KernelFamilySpec.
                    family-id: 'custom-amx
                    tile-m: 16 tile-n: 32 tile-k: 32
                    max-batch: 128 sram-bytes: 16384 sram-cap-bytes: 32768
                    tdp-qos-tier: qt)))
          (cf-assert-true! "spec-valid" (apple-kernel-family-valid? sp))))
      +apple-tdp-qos-tiers+)

    ;; 3. Hardened fail-closed rejections on KernelFamilySpec. & specialize-kernel-family
    (cf-assert-false! "reject-non-obj" (apple-kernel-family-valid? 42))
    (cf-assert-false! "reject-missing-slots" (apple-kernel-family-valid? (.o family-id: 'partial)))
    (cf-assert-rejects! "reject-non-obj-base"
      (lambda () (specialize-kernel-family 'not-an-object family-id: 'x)))
    (cf-assert-rejects! "reject-empty-family-id"
      (lambda () (specialize-kernel-family KernelFamilySpec. family-id: '||)))
    (cf-assert-rejects! "reject-zero-tile-m"
      (lambda () (specialize-kernel-family KernelFamilySpec. tile-m: 0)))
    (cf-assert-rejects! "reject-neg-tile-n"
      (lambda () (specialize-kernel-family KernelFamilySpec. tile-n: -8)))
    (cf-assert-rejects! "reject-zero-tile-k"
      (lambda () (specialize-kernel-family KernelFamilySpec. tile-k: 0)))
    (cf-assert-rejects! "reject-max-batch-lt-tile-m"
      (lambda () (specialize-kernel-family KernelFamilySpec. tile-m: 64 max-batch: 32)))
    (cf-assert-rejects! "reject-neg-sram"
      (lambda () (specialize-kernel-family KernelFamilySpec. sram-bytes: -1024)))
    (cf-assert-rejects! "reject-zero-sram-cap"
      (lambda () (specialize-kernel-family KernelFamilySpec. sram-bytes: 0 sram-cap-bytes: 0)))
    (cf-assert-rejects! "reject-sram-gt-cap"
      (lambda () (specialize-kernel-family KernelFamilySpec. sram-bytes: 20480 sram-cap-bytes: 16384)))
    (cf-assert-rejects! "reject-sram-cap-gt-32k"
      (lambda () (specialize-kernel-family KernelFamilySpec. sram-bytes: 32768 sram-cap-bytes: 65536)))
    (cf-assert-rejects! "reject-bad-qos-tier"
      (lambda () (specialize-kernel-family KernelFamilySpec. tdp-qos-tier: 'turbo-overclock))))

  worker-setup:
  (lambda () +apple8-semantic-kernel-families+)

  worker-step!:
  (lambda (fams w i)
    (let* ((f  (list-ref fams (fxmodulo (fx+ w i) (length fams))))
           (qt (%qos-sym (fx+ 1 (fxmodulo (fx+ w i) 3))))
           (sp (specialize-kernel-family f sram-bytes: 8192 sram-cap-bytes: 32768 tdp-qos-tier: qt)))
      (cf-assert-true! "conc-fam-valid" (apple-kernel-family-valid? sp))
      (cf-assert-eq! "conc-pro-id" (.ref AppleSiliconProProfile. 'profile-id) 'apple8-m2pro-ref)))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sb (cf-jint (cf-jref final-st "sramBytes")))
          (sc (cf-jint (cf-jref final-st "sramCapBytes")))
          (qt (cf-jint (cf-jref final-st "qosTierCode")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< sb 0) (fx> sc 32768) (fx> qt 3))
        (cf-assert-rejects! "attack-neg-sram"
          (lambda () (specialize-kernel-family KernelFamilySpec. sram-bytes: sb)))
        (cf-assert-rejects! "attack-sram-ceiling-breach"
          (lambda () (specialize-kernel-family KernelFamilySpec. sram-bytes: 16384 sram-cap-bytes: sc)))
        (cf-assert-rejects! "attack-bad-qos"
          (lambda () (specialize-kernel-family KernelFamilySpec. tdp-qos-tier: 'unknown-qos)))))))

(def (main . args)
  (conformance-funflow-main! MacosAppleSiliconProfileSpec. args))
