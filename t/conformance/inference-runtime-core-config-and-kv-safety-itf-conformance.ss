;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/runtime-core.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/runtime-core)

(include "conformance-funflow-runner.ss")

(.def (InferenceRuntimeCoreSpec. @ ConformanceFunflowSpec.)
  target-name:          "inference-runtime-core-config-and-kv-safety"
  source-path:          "profiles/inference/runtime-core.ss"
  boundary-probe-id:    "inference-runtime-core-config-and-kv-safety:schema-patch-band5-ssm-cap-dispatch-and-wire-bounds"
  concurrency-probe-id: "inference-runtime-core-config-and-kv-safety:concurrent-8thread-compose-validate-and-pack-storm"
  attack-probe-id:      "inference-runtime-core-config-and-kv-safety:attack:dup-patch-reserved-ssm-overflow-or-unknown-dtype-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((gen (cf-jint (cf-jref st "generation")))
           (ps  (cf-jint (cf-jref st "poolSlots")))
           (res (cf-jint (cf-jref st "reservedActive")))
           (cap (cf-jint (cf-jref st "spineCap")))
           (poo (cf-jbool (cf-jref st "requirePoo")))
           (r0  (cf-jbool (cf-jref st "requireAudit0Ulp")))
           (f32 (cf-jbool (cf-jref st "ssmStateF32")))
           (sp  (apply-serving-patch-alist +ref-serving-fast-commodity+
                  (list (cons 'reserved-active-ssm-slots res)
                        (cons 'ssm-state-dtype (if f32 'f32 'q8_0))
                        (cons 'require-audit-0ulp? r0))))
           (cp  (compose-runtime-profile
                  +ref-model-qwen35-27b-ptq1+
                  +ref-hw-portable-cpu-32gb+
                  +portable-cpu-rules+
                  sp poo r0 #f ps gen)))
      (cf-assert-eq! "trace-validate-ok" (validate-compiled-runtime-profile cp) 'ok)
      (cf-assert-eq! "trace-spine-cap-exact" (compiled-runtime-profile-spine-ssm-slot-cap cp) cap)
      (cf-assert-eq! "trace-0ulp-latches-f32" (eq? (compiled-runtime-profile-ssm-state-dtype cp) 'f32) f32)))

  boundary-check!:
  (lambda ()
    ;; 1. Slot schema lookup & patch validation (including duplicate-key rejection)
    (cf-assert-true! "lookup-hit" (profile-slot-schema-lookup 'spec-window))
    (cf-assert-eq! "lookup-miss" (profile-slot-schema-lookup 'no-such-slot) #f)
    (cf-assert-eq! "patch-ok" (validate-profile-patch-alist '((spec-window . 8) (tier3-enabled? . #f)) #t) 'ok)
    (cf-assert-eq! "patch-malformed" (cadr (validate-profile-patch-alist '(bad-entry) #f)) 'malformed-patch-entry)
    (cf-assert-eq! "patch-unknown" (cadr (validate-profile-patch-alist '((bogus-slot . 1)) #f)) 'unknown-profile-slot)
    (cf-assert-eq! "patch-duplicate" (cadr (validate-profile-patch-alist '((spec-window . 4) (spec-window . 8)) #f)) 'duplicate-profile-slot)
    (cf-assert-eq! "patch-not-hotswap" (cadr (validate-profile-patch-alist '((kv-dtype . f16)) #t)) 'slot-not-hot-swappable)
    (cf-assert-eq! "patch-range-oob" (cadr (validate-profile-patch-alist '((spec-window . 999)) #f)) 'slot-domain-violation)
    (cf-assert-eq! "patch-enum-oob" (cadr (validate-profile-patch-alist '((kv-dtype . bogus)) #f)) 'slot-domain-violation)
    (cf-assert-eq! "patch-bool-oob" (cadr (validate-profile-patch-alist '((tier3-enabled? . "true")) #f)) 'slot-domain-violation)
    (cf-assert-true! "apply-patch-rejects-dup"
      (cf-rejects-error? (lambda () (apply-serving-patch-alist +ref-serving-fast-commodity+ '((spec-window . 4) (spec-window . 8))))))
    (cf-assert-true! "apply-patch-rejects-oob"
      (cf-rejects-error? (lambda () (apply-serving-patch-alist +ref-serving-fast-commodity+ '((spec-window . -1))))))

    ;; 2. Budget derivation & kernel dispatch fail-closed custody
    (cf-assert-eq! "ring-rows-zero" (derive-ssm-ring-max-rows 0 1024) 0)
    (cf-assert-eq! "ring-rows-pos" (derive-ssm-ring-max-rows 4 1048576) 4)
    (cf-assert-eq! "spine-cap-zero" (derive-spine-ssm-slot-cap 0 4) 0)
    (cf-assert-eq! "spine-cap-clamped" (derive-spine-ssm-slot-cap 4 8) 0)
    (cf-assert-eq! "spine-cap-normal" (derive-spine-ssm-slot-cap 16 4) 12)
    (let* ((fast-rule (make-kernel-dispatch-rule 'fused-swiglu 'q4_0 'fast 1 16 1 65536 8192 #f 77 "fast-swiglu"))
           (big-rule  (make-kernel-dispatch-rule 'fused-swiglu 'q4_0 'audit 1 16 1 65536 999999 #t 88 "big-swiglu"))
           (sel-fast  (select-kernel-dispatch-rule (list fast-rule) 'fused-swiglu 'q4_0 'fast 4 1024 32768 #f))
           (sel-audit (select-kernel-dispatch-rule (list fast-rule big-rule) 'fused-swiglu 'q4_0 'audit 4 1024 32768 #t)))
      (cf-assert-eq! "sel-fast-hit" (kernel-dispatch-rule-kernel-slot-id sel-fast) 77)
      (cf-assert-eq! "sel-audit-falls-back-genesis" (kernel-dispatch-rule-audit-0ulp-ok? sel-audit) #t)
      (cf-assert-true! "sel-audit-sram-ok" (fx<= (kernel-dispatch-rule-sram-bytes sel-audit) 32768)))

    ;; 3. Composition, Band-5 monotonic floor, lookups & explain/sexpr/wire packing
    (cf-assert-true! "ref-model-qwen" (model-profile-desc? (lookup-reference-model-profile 'qwen35-27b-ptq1)))
    (cf-assert-true! "ref-model-gqa" (model-profile-desc? (lookup-reference-model-profile 'qwen25-3b-gqa)))
    (cf-assert-true! "ref-model-mla" (model-profile-desc? (lookup-reference-model-profile 'deepseek-mla-moe)))
    (cf-assert-true! "ref-model-llama" (model-profile-desc? (lookup-reference-model-profile 'llama-gqa)))
    (cf-assert-eq! "ref-model-miss" (lookup-reference-model-profile 'unknown-model) #f)
    (cf-assert-true! "ref-hw-hit" (hardware-profile-desc? (lookup-reference-hardware-profile 'portable-cpu-32gb)))
    (cf-assert-eq! "ref-hw-miss" (lookup-reference-hardware-profile 'unknown-hw) #f)
    (cf-assert-true! "ref-rules-list" (list? (lookup-reference-kernel-rules 'portable-cpu-32gb)))
    (cf-assert-true! "compose-rejects-neg-gen"
      (cf-rejects-error? (lambda ()
                           (compose-runtime-profile
                             +ref-model-qwen35-27b-ptq1+ +ref-hw-portable-cpu-32gb+
                             +portable-cpu-rules+ +ref-serving-fast-commodity+
                             #t #f #f 16 -1))))

    (let* ((cp-audit (compose-runtime-profile
                       +ref-model-qwen35-27b-ptq1+ +ref-hw-portable-cpu-32gb+
                       +portable-cpu-rules+ +ref-serving-fast-commodity+
                       #t #t #t 20 2))
           (cp-gqa   (compose-runtime-profile
                       +ref-model-qwen25-3b-gqa+ +ref-hw-portable-cpu-32gb+
                       +portable-cpu-rules+ +ref-serving-audit-0ulp+
                       #t #t #f -1 1))
           (sexpr    (compiled-runtime-profile->sexpr cp-audit))
           (exp      (explain-compiled-runtime-profile cp-audit))
           (wire     (pack-runtime-policy-u32 cp-audit))
           (pdig     (runtime-policy-digest-fnv64 cp-audit))
           (udig1    (unified-profile-bundle-digest-fnv64 11 22 33 pdig #t))
           (udig2    (unified-profile-bundle-digest-fnv64 11 22 33 pdig #f)))
      (cf-assert-eq! "cp-audit-ok" (validate-compiled-runtime-profile cp-audit) 'ok)
      (cf-assert-eq! "cp-audit-f32" (compiled-runtime-profile-ssm-state-dtype cp-audit) 'f32)
      (cf-assert-eq! "cp-gqa-ok" (validate-compiled-runtime-profile cp-gqa) 'ok)
      (cf-assert-eq! "sexpr-tag" (car sexpr) 'runtime-profile)
      (let* ((budgets (cdr (assq 'budgets exp)))
             (max-sram (cdr (assq 'max-sram-bytes budgets)))
             (peak-sram (cdr (assq 'peak-eligible-rule-sram-bytes budgets)))
             (headroom (cdr (assq 'sram-headroom-bytes budgets))))
        (cf-assert-true! "explain-peak-pos-and-bounded"
          (and (fx> peak-sram 0) (fx<= peak-sram max-sram) (fx= headroom (fx- max-sram peak-sram)))))
      (cf-assert-eq! "wire-len-14" (u32vector-length wire) 14)
      (cf-assert-true! "pdig-pos" (> pdig 0))
      (cf-assert-true! "udig-sensitive" (not (= udig1 udig2))))

    ;; 4. Forged compiled-runtime-profile rejection paths (including reserved-active bypass!)
    (let* ((mk-forged
             (lambda (poo? gen sram nlay workers specw chunk kvdt ssmdt roles r0? pool ring-mb ring-rows res cap dig-override)
               (let* ((draft (make-compiled-runtime-profile
                               'm 'h 's 'cpu 'portable sram 2 #t 1048576 65536 nlay 'q4_0
                               'mmap-q2t kvdt ssmdt 'exact-boundary 'kslab-plus-kssm
                               #t 1024 specw chunk workers pool ring-mb ring-rows res cap
                               poo? r0? #f +portable-cpu-rules+ roles '() 0 gen
                               +ref-concurrency-default+ +ref-mem-envelope-unbounded+))
                      (d (if dig-override dig-override (compute-profile-bundle-digest draft))))
                 (make-compiled-runtime-profile
                   'm 'h 's 'cpu 'portable sram 2 #t 1048576 65536 nlay 'q4_0
                   'mmap-q2t kvdt ssmdt 'exact-boundary 'kslab-plus-kssm
                   #t 1024 specw chunk workers pool ring-mb ring-rows res cap
                   poo? r0? #f +portable-cpu-rules+ roles '() d gen
                   +ref-concurrency-default+ +ref-mem-envelope-unbounded+)))))
      (cf-assert-eq! "forged-no-poo" (cadr (validate-compiled-runtime-profile (mk-forged #f 1 32768 32 4 4 512 'q8_0 'f32 '(embed) #f 10 64 4 4 6 #f))) 'governance-floor-weakened)
      (cf-assert-eq! "forged-neg-gen" (cadr (validate-compiled-runtime-profile (mk-forged #t -1 32768 32 4 4 512 'q8_0 'f32 '(embed) #f 10 64 4 4 6 #f))) 'invalid-generation)
      (cf-assert-eq! "forged-sram-0" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 0 32 4 4 512 'q8_0 'f32 '(embed) #f 10 64 4 4 6 #f))) 'invalid-sram-ceiling)
      (cf-assert-eq! "forged-nlay-0" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 0 4 4 512 'q8_0 'f32 '(embed) #f 10 64 4 4 6 #f))) 'invalid-layer-count)
      (cf-assert-eq! "forged-workers-0" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 0 4 512 'q8_0 'f32 '(embed) #f 10 64 4 4 6 #f))) 'invalid-host-workers)
      (cf-assert-eq! "forged-specw-neg" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 -1 512 'q8_0 'f32 '(embed) #f 10 64 4 4 6 #f))) 'invalid-spec-window)
      (cf-assert-eq! "forged-chunk-0" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 0 'q8_0 'f32 '(embed) #f 10 64 4 4 6 #f))) 'invalid-prefill-chunk-tokens)
      (cf-assert-eq! "forged-bad-kvdt" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 512 'bogus 'f32 '(embed) #f 10 64 4 4 6 #f))) 'invalid-kv-dtype)
      (cf-assert-eq! "forged-bad-ssmdt" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 512 'q8_0 'bogus '(embed) #f 10 64 4 4 6 #f))) 'invalid-ssm-state-dtype)
      (cf-assert-eq! "forged-empty-roles" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 512 'q8_0 'f32 '() #f 10 64 4 4 6 #f))) 'empty-weight-roles)
      (cf-assert-eq! "forged-0ulp-q8" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 512 'q8_0 'q8_0 '(embed) #t 10 64 4 4 6 #f))) 'audit-0ulp-ssm-dtype-violation)
      (cf-assert-eq! "forged-neg-ssm" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 512 'q8_0 'f32 '(embed) #f 10 64 -1 4 6 #f))) 'negative-ssm-budget)
      (cf-assert-eq! "forged-ring-overflow" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 512 'q8_0 'f32 '(embed) #f 10 2 99 4 6 #f))) 'ssm-ring-budget-overflow)
      (cf-assert-eq! "forged-reserved-cap-overflow" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 512 'q8_0 'f32 '(embed) #f 10 64 4 4 10 #f))) 'spine-slot-cap-overflow)
      (cf-assert-eq! "forged-bad-digest" (cadr (validate-compiled-runtime-profile (mk-forged #t 1 32768 32 4 4 512 'q8_0 'f32 '(embed) #f 10 64 4 4 6 12345))) 'bundle-digest-mismatch)
      ;; Unknown dtype rejected in wire packing
      (cf-assert-true! "pack-rejects-unknown-dtype"
        (cf-rejects-error? (lambda () (pack-runtime-policy-u32 (mk-forged #t 1 32768 32 4 4 512 'bogus 'f32 '(embed) #f 10 64 4 4 6 #f)))))))

  properties:
  (list
    (cf-property 'spine-ssm-slot-cap-always-respects-reserved-headroom
      (gen-fixnum-range 0 64)
      (lambda (_spec pool)
        (let* ((res 6)
               (cap (derive-spine-ssm-slot-cap pool res)))
          (and (fx>= cap 0)
               (fx<= cap pool)
               (or (fx< pool res) (fx<= cap (fx- pool res))))))
      trials: 32 seed: 32401)
    (cf-property 'audit-0ulp-always-latches-ssm-f32
      (gen-fixnum-range 1 16)
      (lambda (_spec gen)
        (let ((cp (compose-runtime-profile
                    +ref-model-qwen35-27b-ptq1+ +ref-hw-portable-cpu-32gb+
                    +portable-cpu-rules+ +ref-serving-fast-commodity+
                    #t #t #f 16 gen)))
          (and (eq? (validate-compiled-runtime-profile cp) 'ok)
               (eq? (compiled-runtime-profile-ssm-state-dtype cp) 'f32))))
      trials: 16 seed: 32402))

  worker-setup: (lambda () #t)

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((res (fx+ 1 (fxmodulo (fx+ tid iter) 8)))
           (sp  (apply-serving-patch-alist +ref-serving-fast-commodity+
                  (list (cons 'reserved-active-ssm-slots res)
                        (cons 'spec-window (fxmodulo iter 8)))))
           (cp  (compose-runtime-profile
                  +ref-model-qwen35-27b-ptq1+ +ref-hw-portable-cpu-32gb+
                  +portable-cpu-rules+ sp #t (even? tid) #f 20 (fx+ 1 iter))))
      (cf-assert-eq! "smp-val-ok" (validate-compiled-runtime-profile cp) 'ok)
      (cf-assert-true! "smp-pdig-pos" (> (runtime-policy-digest-fnv64 cp) 0))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((gen (cf-jint (cf-jref final-st "generation")))
          (ps  (cf-jint (cf-jref final-st "poolSlots")))
          (res (cf-jint (cf-jref final-st "reservedActive")))
          (cap (cf-jint (cf-jref final-st "spineCap")))
          (poo (cf-jbool (cf-jref final-st "requirePoo")))
          (us  (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< gen 0) (not poo) (fx> cap (derive-spine-ssm-slot-cap ps res)))
        (cf-assert-true! "attack-rejects-neg-gen"
          (cf-rejects-error? (lambda ()
                               (compose-runtime-profile
                                 +ref-model-qwen35-27b-ptq1+ +ref-hw-portable-cpu-32gb+
                                 +portable-cpu-rules+ +ref-serving-fast-commodity+
                                 #t #f #f ps gen))))
        (cf-assert-eq! "attack-rejects-dup-patch"
          (cadr (validate-profile-patch-alist '((spec-window . 4) (spec-window . 8)) #f))
          'duplicate-profile-slot)
        (error "REJECTED_INFERENCE_RUNTIME_CORE_ATTACK" gen ps res cap poo)))))

(def (main . args)
  (conformance-funflow-main! InferenceRuntimeCoreSpec. args))
