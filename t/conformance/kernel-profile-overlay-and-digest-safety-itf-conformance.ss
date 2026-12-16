;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/kernel-profile.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/kernel-profile)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%mk-spec bm audit0?)
  (make-staged-kernel-spec 'qwen-gdn-op 'hidden 4 4 bm #t audit0?))

(def (%code->backend c)
  (case c ((1) 'apple-metal) ((2) 'cuda) (else 'portable-cpu)))

(.def (KernelProfileOverlayDigestSpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-profile-overlay-and-digest-safety"
  source-path:          "profiles/inference/kernel-profile.ss"
  boundary-probe-id:    "kernel-profile-overlay-and-digest-safety:staged-spec-backend-state-kind-0ulp-and-digest-bounds"
  concurrency-probe-id: "kernel-profile-overlay-and-digest-safety:concurrent-8thread-kernel-profile-overlay-and-digest-storm"
  attack-probe-id:      "kernel-profile-overlay-and-digest-safety:attack:bad-backend-state-kind-out-of-range-or-0ulp-downgrade-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((bk   (%code->backend (cf-jint (cf-jref st "backendCode"))))
           (sk   (cf-jint (cf-jref st "stateKind")))
           (sr   (cf-jint (cf-jref st "maxSramBytes")))
           (bm   (cf-jint (cf-jref st "bmWidth")))
           (req0 (cf-jbool (cf-jref st "requireAudit0Ulp")))
           (sp0  (cf-jbool (cf-jref st "specAudit0Ulp")))
           (sp   (%mk-spec bm sp0))
           (base (make-kernel-profile-desc 'replay-base 'portable-cpu 'cpu-simd -1 'any '() '() #f 32768))
           (ov   (overlay-kernel-profile base 'replay-ov
                   backend: bk silicon-target: 'apple9-m3m4 state-kind: sk weight-dtype: 'q4_0
                   replace-specs: (list sp) require-audit-0ulp?: req0 max-sram-bytes: sr))
           (dig  (kernel-profile-digest-fnv64 ov)))
      (cf-assert-true! "replay-spec-valid" (staged-kernel-spec-valid? sp))
      (cf-assert-true! "replay-kp-valid" (kernel-profile-desc-valid? ov))
      (cf-assert-true! "replay-0ulp-adm" (kernel-profile-audit-0ulp-admissible? ov))
      (cf-assert-true! "replay-digest-nonzero" (> dig 0))))

  boundary-check!:
  (lambda ()
    ;; 1. Base portable CPU profile & bit-exact non-zero FNV-64 digest
    (cf-assert-true! "cpu-valid" (kernel-profile-desc-valid? +kernel-profile-portable-cpu+))
    (cf-assert-true! "cpu-validate" (validate-kernel-profile! +kernel-profile-portable-cpu+))
    (cf-assert-true! "cpu-0ulp-adm" (kernel-profile-audit-0ulp-admissible? +kernel-profile-portable-cpu+))
    (let ((d0 (kernel-profile-digest-fnv64 +kernel-profile-portable-cpu+)))
      (cf-assert-true! "cpu-digest-pos" (> d0 0))
      (cf-assert-eq! "cpu-digest-det" d0 (kernel-profile-digest-fnv64 +kernel-profile-portable-cpu+)))

    ;; 2. Staged kernel spec bounds
    (cf-assert-true! "spec-ok" (staged-kernel-spec-valid? (%mk-spec 8 #t)))
    (cf-assert-true! "spec-bm1024-ok" (staged-kernel-spec-valid? (%mk-spec 1024 #f)))
    (cf-assert-false! "spec-empty-op" (staged-kernel-spec-valid? (make-staged-kernel-spec '|| 'hidden 4 4 8 #t #t)))
    (cf-assert-false! "spec-bad-role" (staged-kernel-spec-valid? (make-staged-kernel-spec 'op 'bogus-role 4 4 8 #t #t)))
    (cf-assert-false! "spec-align0" (staged-kernel-spec-valid? (make-staged-kernel-spec 'op 'hidden 0 4 8 #t #t)))
    (cf-assert-false! "spec-mindim0" (staged-kernel-spec-valid? (make-staged-kernel-spec 'op 'hidden 4 0 8 #t #t)))
    (cf-assert-false! "spec-bm0" (staged-kernel-spec-valid? (make-staged-kernel-spec 'op 'hidden 4 4 0 #t #t)))
    (cf-assert-false! "spec-bm-oob" (staged-kernel-spec-valid? (make-staged-kernel-spec 'op 'hidden 4 4 2048 #t #t)))

    ;; 3. Monotonic Audit0ULP custody latch (cannot downgrade from #t to #f)
    (let ((ov (overlay-kernel-profile +kernel-profile-portable-cpu+ 'cpu-ov
                backend: 'apple-metal silicon-target: 'apple8-m2pro state-kind: 2
                extra-specs: (list (%mk-spec 8 #t))
                require-audit-0ulp?: #f max-sram-bytes: 32768)))
      (cf-assert-true! "ov-0ulp-latched" (kernel-profile-desc-require-audit-0ulp? ov))
      (cf-assert-true! "ov-0ulp-adm" (kernel-profile-audit-0ulp-admissible? ov))
      (cf-assert-true! "ov-digest-diff"
        (not (= (kernel-profile-digest-fnv64 ov)
                (kernel-profile-digest-fnv64 +kernel-profile-portable-cpu+)))))
    (let ((p-sk0 (overlay-kernel-profile +kernel-profile-portable-cpu+ 'same-sk-id state-kind: 0))
          (p-sk2 (overlay-kernel-profile +kernel-profile-portable-cpu+ 'same-sk-id state-kind: 2)))
      (cf-assert-true! "digest-sensitive-to-state-kind"
        (not (= (kernel-profile-digest-fnv64 p-sk0)
                (kernel-profile-digest-fnv64 p-sk2)))))
    (let ((bad-0ulp (overlay-kernel-profile +kernel-profile-portable-cpu+ 'cpu-non0ulp-spec
                      extra-specs: (list (%mk-spec 8 #f)))))
      (cf-assert-false! "ov-non0ulp-spec-fails-adm" (kernel-profile-audit-0ulp-admissible? bad-0ulp)))

    ;; 4. Fail-closed overlay & digest rejections
    (cf-assert-rejects! "ov-empty-id"
      (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ '||)))
    (cf-assert-rejects! "ov-bad-backend"
      (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'p1 backend: 'vulkan)))
    (cf-assert-rejects! "ov-empty-target"
      (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'p1 silicon-target: '||)))
    (cf-assert-rejects! "ov-sk-oob-hi"
      (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'p1 state-kind: 3)))
    (cf-assert-rejects! "ov-sk-oob-lo"
      (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'p1 state-kind: -3)))
    (cf-assert-rejects! "ov-empty-wdtype"
      (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'p1 weight-dtype: '||)))
    (cf-assert-rejects! "ov-neg-sram"
      (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'p1 max-sram-bytes: -1)))
    (cf-assert-rejects! "ov-bad-spec"
      (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'p1 extra-specs: (list (%mk-spec 0 #t)))))
    (cf-assert-rejects! "digest-invalid-kp"
      (lambda () (kernel-profile-digest-fnv64 (make-kernel-profile-desc 'bad 'vulkan 't -1 'any '() '() #t 32768)))))

  worker-setup:
  (lambda () #t)

  worker-step!:
  (lambda (_ctx _w i)
    (let* ((ov (overlay-kernel-profile +kernel-profile-portable-cpu+
                 (string->symbol (string-append "kp-w-" (number->string i)))
                 backend: 'cuda silicon-target: 'cuda-sm90 state-kind: 1
                 extra-specs: (list (%mk-spec 8 #t)) max-sram-bytes: 49152))
           (d  (kernel-profile-digest-fnv64 ov)))
      (cf-assert-true! "conc-kp-valid" (kernel-profile-desc-valid? ov))
      (cf-assert-true! "conc-0ulp-latched" (kernel-profile-desc-require-audit-0ulp? ov))
      (cf-assert-true! "conc-digest-pos" (> d 0))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sk (cf-jint (cf-jref final-st "stateKind")))
          (sr (cf-jint (cf-jref final-st "maxSramBytes")))
          (bm (cf-jint (cf-jref final-st "bmWidth")))
          (r0 (cf-jbool (cf-jref final-st "requireAudit0Ulp")))
          (s0 (cf-jbool (cf-jref final-st "specAudit0Ulp")))
          (us (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< sk -1) (fx> sk 2) (fx< sr 0) (fx<= bm 0) (and r0 (not s0)))
        (cf-assert-rejects! "attack-sk-oob"
          (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'atk state-kind: sk)))
        (cf-assert-rejects! "attack-neg-sram"
          (lambda () (overlay-kernel-profile +kernel-profile-portable-cpu+ 'atk max-sram-bytes: sr)))
        (cf-assert-false! "attack-bm0"
          (staged-kernel-spec-valid? (%mk-spec bm s0)))
        (cf-assert-false! "attack-0ulp-non0ulp-spec"
          (kernel-profile-audit-0ulp-admissible?
            (overlay-kernel-profile +kernel-profile-portable-cpu+ 'atk extra-specs: (list (%mk-spec 8 #f)))))))))

(def (main . args)
  (conformance-funflow-main! KernelProfileOverlayDigestSpec. args))
