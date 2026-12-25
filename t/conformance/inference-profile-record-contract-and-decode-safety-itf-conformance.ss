;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/inference/profile-records.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/profile-records)

(include "conformance-funflow-runner.ss")

(.def (ProfileRecordsConformanceSpec. @ ConformanceFunflowSpec.)
  target-name:          "inference-profile-record-contract-and-decode-safety"
  source-path:          "profiles/inference/profile-records.ss"
  boundary-probe-id:    "inference-profile-record-contract-and-decode-safety:kdt-rule-validity-pack-u32-codes-and-fnv64-bounds"
  concurrency-probe-id: "inference-profile-record-contract-and-decode-safety:concurrent-8thread-kdt-pack-and-digest-storm"
  attack-probe-id:      "inference-profile-record-contract-and-decode-safety:attack:inverted-kdt-bounds-negative-slot-or-empty-name-bypass"
  worker-threads:       8
  worker-iters:         15

  replay-state!:
  (lambda (st)
    (let* ((rc (cf-jint (cf-jref st "ruleCount")))
           (pw (cf-jint (cf-jref st "packedWords")))
           (lo (cf-jint (cf-jref st "minB")))
           (hi (cf-jint (cf-jref st "maxB")))
           (sr (cf-jint (cf-jref st "maxSramBytes")))
           (rules (let lp ((i 0) (acc '()))
                    (if (fx>= i rc) (reverse acc)
                      (lp (fx+ i 1)
                          (cons (make-kernel-dispatch-rule 'linear 'q4_0 'audit lo hi 1 4096 sr #t i "k_trace") acc)))))
           (vec (pack-kernel-dispatch-rules-u32 rules))
           (dig (kernel-dispatch-table-digest-fnv64 rules sr #t)))
      (cf-assert-eq! "trace-packed-words" (u32vector-length vec) pw)
      (cf-assert-true! "trace-digest-pos" (> dig 0))))

  boundary-check!:
  (lambda ()
    ;; 1. Exact closed-enum codes
    (cf-assert-eq! "op-linear" (kernel-op->code 'linear) 1)
    (cf-assert-eq! "op-swiglu" (kernel-op->code 'fused-swiglu) 2)
    (cf-assert-eq! "op-deltanet" (kernel-op->code 'deltanet-ssm) 3)
    (cf-assert-eq! "op-conv1d" (kernel-op->code 'conv1d-ssm) 4)
    (cf-assert-eq! "op-ab" (kernel-op->code 'ssm-ab-proj) 5)
    (cf-assert-eq! "op-flash" (kernel-op->code 'flash-gqa) 6)
    (cf-assert-eq! "op-lineage" (kernel-op->code 'lineage-gqa) 7)
    (cf-assert-eq! "op-multi" (kernel-op->code 'fused-multi) 8)
    (cf-assert-eq! "op-any" (kernel-op->code 'any) 0)
    (cf-assert-eq! "dt-q2t" (kernel-dtype->code 'q2t) 1)
    (cf-assert-eq! "dt-ptq1" (kernel-dtype->code 'ptq1_0) 2)
    (cf-assert-eq! "dt-q4" (kernel-dtype->code 'q4_0) 3)
    (cf-assert-eq! "dt-fp8" (kernel-dtype->code 'fp8_e4m3) 4)
    (cf-assert-eq! "dt-mxfp4" (kernel-dtype->code 'mxfp4) 5)
    (cf-assert-eq! "dt-any" (kernel-dtype->code 'any) 0)
    (cf-assert-eq! "reg-fast" (kernel-regime->code 'fast) 1)
    (cf-assert-eq! "reg-audit" (kernel-regime->code 'audit) 2)
    (cf-assert-eq! "reg-any" (kernel-regime->code 'any) 0)
    ;; 2. FNV-64 mixers & Genesis / Portable rules
    (let* ((h1 (prof-fnv64-mix-u32 +prof-fnv64-offset+ +kdt-magic+))
           (h2 (prof-fnv64-mix-sym h1 'portable-cpu-32gb))
           (h3 (prof-fnv64-mix-u64 h2 #x123456789ABCDEF0)))
      (cf-assert-true! "fnv-u64-range" (and (>= h3 0) (<= h3 +prof-u64-mask+)))
      (cf-assert-true! "fnv-diff-sym" (not (= (prof-fnv64-mix-sym h1 'a) (prof-fnv64-mix-sym h1 'b)))))
    (cf-assert-true! "genesis-valid" (kernel-dispatch-rule-valid? +genesis-0ulp-kernel-rule+))
    (cf-assert-true! "hw-portable" (hardware-profile-desc? +ref-hw-portable-cpu-32gb+))
    (let* ((vec (pack-kernel-dispatch-rules-u32 +portable-cpu-rules+))
           (d1  (kernel-dispatch-table-digest-fnv64 +portable-cpu-rules+ 32768 #t))
           (d2  (kernel-dispatch-table-digest-fnv64 +portable-cpu-rules+ 32768 #f)))
      (cf-assert-eq! "pack-len-16" (u32vector-length vec) 16)
      (cf-assert-eq! "pack-w0" (u32vector-ref vec 0) 1)
      (cf-assert-eq! "pack-w1" (u32vector-ref vec 1) 256)
      (cf-assert-eq! "pack-slot" (u32vector-ref vec 7) 301)
      (cf-assert-true! "digest-pos" (> d1 0))
      (cf-assert-true! "digest-0ulp" (not (= d1 d2))))
    ;; 3. Fail-closed invalid rule rejections
    (let ((bad-inv-b  (make-kernel-dispatch-rule 'linear 'q4_0 'fast 64 8 1 1024 1024 #t 1 "k"))
          (bad-inv-n  (make-kernel-dispatch-rule 'linear 'q4_0 'fast 1 64 2048 1024 1024 #t 1 "k"))
          (bad-zero-b (make-kernel-dispatch-rule 'linear 'q4_0 'fast 0 64 1 1024 1024 #t 1 "k"))
          (bad-neg-sr (make-kernel-dispatch-rule 'linear 'q4_0 'fast 1 64 1 1024 -1 #t 1 "k"))
          (bad-neg-sl (make-kernel-dispatch-rule 'linear 'q4_0 'fast 1 64 1 1024 1024 #t -5 "k"))
          (bad-name   (make-kernel-dispatch-rule 'linear 'q4_0 'fast 1 64 1 1024 1024 #t 1 "")))
      (cf-assert-false! "valid-non-rule" (kernel-dispatch-rule-valid? 'not-a-rule))
      (cf-assert-false! "valid-inv-b" (kernel-dispatch-rule-valid? bad-inv-b))
      (cf-assert-false! "valid-inv-n" (kernel-dispatch-rule-valid? bad-inv-n))
      (cf-assert-false! "valid-zero-b" (kernel-dispatch-rule-valid? bad-zero-b))
      (cf-assert-false! "valid-neg-sr" (kernel-dispatch-rule-valid? bad-neg-sr))
      (cf-assert-false! "valid-neg-sl" (kernel-dispatch-rule-valid? bad-neg-sl))
      (cf-assert-false! "valid-empty-name" (kernel-dispatch-rule-valid? bad-name))
      (cf-assert-true! "pack-rej-inv-b" (cf-rejects-error? (lambda () (pack-kernel-dispatch-rules-u32 (list bad-inv-b)))))
      (cf-assert-true! "pack-rej-neg-slot" (cf-rejects-error? (lambda () (pack-kernel-dispatch-rules-u32 (list bad-neg-sl)))))
      (cf-assert-true! "pack-rej-empty-name" (cf-rejects-error? (lambda () (pack-kernel-dispatch-rules-u32 (list bad-name)))))
      (cf-assert-true! "dig-rej-inv-b" (cf-rejects-error? (lambda () (kernel-dispatch-table-digest-fnv64 (list bad-inv-b) 32768 #t))))
      (cf-assert-true! "dig-rej-neg-sram" (cf-rejects-error? (lambda () (kernel-dispatch-table-digest-fnv64 +portable-cpu-rules+ -1 #t))))))

  properties:
  (list
    (cf-property 'kdt-pbt-valid-rules-pack-8-words-and-nonzero-digest
      (gen-fixnum-range 1 32)
      (lambda (_spec lo)
        (let* ((hi (fx+ lo 64))
               (r  (make-kernel-dispatch-rule 'flash-gqa 'fp8_e4m3 'audit lo hi 1 4096 16384 #t lo "k_pbt"))
               (v  (pack-kernel-dispatch-rules-u32 (list r +genesis-0ulp-kernel-rule+)))
               (d  (kernel-dispatch-table-digest-fnv64 (list r +genesis-0ulp-kernel-rule+) 32768 #t)))
          (and (kernel-dispatch-rule-valid? r)
               (fx= (u32vector-length v) 16)
               (fx= (u32vector-ref v 2) lo)
               (fx= (u32vector-ref v 3) hi)
               (> d 0))))
      trials: 30 seed: 29021)
    (cf-property 'kdt-pbt-inverted-bounds-always-rejected
      (gen-fixnum-range 2 128)
      (lambda (_spec lo)
        (let ((bad (make-kernel-dispatch-rule 'linear 'q4_0 'fast lo (fx- lo 1) 1 1024 1024 #t 1 "k_bad")))
          (and (not (kernel-dispatch-rule-valid? bad))
               (cf-rejects-error? (lambda () (pack-kernel-dispatch-rules-u32 (list bad)))))))
      trials: 25 seed: 29022))

  worker-setup: (lambda () (kernel-dispatch-table-digest-fnv64 +portable-cpu-rules+ 32768 #t))
  worker-step!:
  (lambda (ref-d tid k)
    (let* ((r (make-kernel-dispatch-rule 'flash-gqa 'fp8_e4m3 'audit 1 (fx+ 16 k) 1 4096 16384 #t (fx+ 400 tid) "flash_gqa_0ulp"))
           (rs (list r +genesis-0ulp-kernel-rule+))
           (v (pack-kernel-dispatch-rules-u32 rs))
           (d (kernel-dispatch-table-digest-fnv64 rs 32768 #t))
           (dr (kernel-dispatch-table-digest-fnv64 +portable-cpu-rules+ 32768 #t)))
      (unless (and (fx= (u32vector-length v) 16) (> d 0) (= dr ref-d))
        (error "concurrent profile-records invariant failed" tid k))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((bad-r (make-kernel-dispatch-rule 'linear 'q4_0 'fast
                                            (cf-jint (cf-jref final-st "minB"))
                                            (cf-jint (cf-jref final-st "maxB"))
                                            1 1024 1024 #t 1 "bad_inv")))
      (cf-assert-false! "attack-inv-rule-invalid" (kernel-dispatch-rule-valid? bad-r))
      (cf-assert-true! "attack-pack-blocked" (cf-rejects-error? (lambda () (pack-kernel-dispatch-rules-u32 (list bad-r)))))
      (cf-assert-true! "attack-neg-sram-blocked"
        (cf-rejects-error? (lambda () (kernel-dispatch-table-digest-fnv64 +portable-cpu-rules+ (cf-jint (cf-jref final-st "maxSramBytes")) #t)))))))

(def (main . args)
  (conformance-funflow-main! ProfileRecordsConformanceSpec. args))
