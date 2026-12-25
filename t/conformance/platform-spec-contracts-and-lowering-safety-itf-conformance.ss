;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/platforms/platform-spec-contracts.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o force-object)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/platforms/platform-spec-contracts)

(include "conformance-funflow-runner.ss")

(def (%mk-rule p-op p-dt p-reg p-minb p-maxb p-minn p-maxn p-sram p-aud0 p-slot p-kname)
  (.o op: p-op dtype: p-dt regime: p-reg min-b: p-minb max-b: p-maxb min-n: p-minn max-n: p-maxn
      sram-bytes: p-sram audit-zero-ulp-ok: p-aud0 kernel-slot-id: p-slot kernel-name: p-kname))

(def (%mk-hw p-id p-bk p-sil p-sram p-ram p-pool p-ring p-disk p-workers)
  (.o id: p-id backend: p-bk silicon-target: p-sil max-sram-bytes: p-sram ram-mib: p-ram
      ssm-pool-mib: p-pool ssm-ring-max-mib: p-ring tier-disk-mib: p-disk host-workers: p-workers))

(def (%mk-staged p-opk p-role p-align p-mdim p-bm p-prom p-aud0)
  (.o op-key: p-opk dim-role: p-role dim-align: p-align min-dim: p-mdim bm: p-bm
      promotable: p-prom audit-zero-ulp: p-aud0))

(def (%mk-conc p-id p-w p-sc p-tok p-c4 p-cold p-warm p-samp p-spec p-kv p-io p-q)
  (.o id: p-id pool-workers: p-w pool-scratch-cap: p-sc min-batch-tokenize: p-tok
      min-batch-c4-compile: p-c4 min-batch-cold-dfa: p-cold min-batch-warm-dfa: p-warm
      min-batch-sample: p-samp min-batch-spec-verify: p-spec kv-slice-slabs: p-kv
      io-prefetch-lanes: p-io cont-vm-quanta-per-tick: p-q))

(def (chk-rej! lbl th)
  (cf-assert-true! lbl (cf-rejects-error? th)))

(def %shared-rule (%mk-rule 'linear 'q4_0 'audit 1 64 1 4096 8192 #t 1 "k_lin_audit"))
(def %shared-hw   (%mk-hw 'apple8 'apple-metal 'apple8-m2pro 32768 32768 4096 512 8192 8))
(def %shared-st   (%mk-staged 'rmsnorm-f32 'hidden 4 64 8 #t #t))
(def %shared-cc   (%mk-conc 'fanout-m2 8 128 4 4 4 64 2 2 128 2 2))
(def %shared-prof (.o profile-id: 'apple8-base backend: 'apple-metal silicon-target: 'apple8-m2pro
                      state-kind: -1 weight-dtype: 'any require-audit-zero-ulp: #t
                      max-sram-bytes: 32768 append-genesis-rule: #t
                      dispatch-rules: (list %shared-rule)))

(.def (PlatformSpecContractsLoweringSpec. @ ConformanceFunflowSpec.)
  target-name:          "platform-spec-contracts-and-lowering-safety"
  source-path:          "profiles/platforms/platform-spec-contracts.ss"
  boundary-probe-id:    "platform-spec-contracts-and-lowering-safety:hw-rule-staged-profile-and-concurrency-bounds"
  concurrency-probe-id: "platform-spec-contracts-and-lowering-safety:concurrent-8thread-platform-lowering-storm"
  attack-probe-id:      "platform-spec-contracts-and-lowering-safety:attack:sram-ceiling-ssm-ring-overflow-or-audit-0ulp-false-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((sram-cap (cf-jint (cf-jref st "maxSramBytes")))
           (r-sram   (cf-jint (cf-jref st "ruleSramBytes")))
           (pool     (cf-jint (cf-jref st "ssmPoolMib")))
           (ring     (cf-jint (cf-jref st "ssmRingMib")))
           (cold     (cf-jint (cf-jref st "minBatchColdDfa")))
           (warm     (cf-jint (cf-jref st "minBatchWarmDfa")))
           (hw       (lower-hardware-desc (%mk-hw 'tr 'apple-metal 'apple8-m2pro sram-cap 32768 pool ring 4096 8)))
           (rl       (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'audit 1 64 1 4096 r-sram #t 0 "k_tr")))
           (cc       (lower-concurrency-desc (%mk-conc 'tr 8 128 4 4 cold warm 2 2 128 2 2)))
           (kp       (lower-kernel-profile
                       (.o profile-id: 'tr backend: 'apple-metal silicon-target: 'apple8-m2pro
                           state-kind: -1 weight-dtype: 'any require-audit-zero-ulp: #t max-sram-bytes: sram-cap)
                       (list rl) (list (lower-staged-spec %shared-st)))))
      (cf-assert-eq! "trace-hw-sram" (hardware-profile-desc-max-sram-bytes hw) sram-cap)
      (cf-assert-eq! "trace-rl-sram" (kernel-dispatch-rule-sram-bytes rl) r-sram)
      (cf-assert-eq! "trace-cc-cold" (concurrency-profile-desc-min-batch-cold-dfa cc) cold)
      (cf-assert-eq! "trace-kp-sram" (kernel-profile-desc-max-sram-bytes kp) sram-cap)))

  boundary-check!:
  (lambda ()
    ;; 1. make-platform-hardware-contract positive & hardened rejections
    (let ((c (make-platform-hardware-contract '(apple-metal) 'm2 'apple-metal 'apple8 32768 32768 4096 512 8192 8)))
      (cf-assert-true! "hw-contract-built" (if c #t #f)))
    (cf-assert-true! "reject-empty-backends"
      (cf-rejects-error? (lambda () (make-platform-hardware-contract '() 'm2 'apple-metal 'apple8 32768 32768 4096 512 8192 8))))
    (cf-assert-true! "reject-default-backend-mismatch"
      (cf-rejects-error? (lambda () (make-platform-hardware-contract '(cuda) 'm2 'apple-metal 'apple8 32768 32768 4096 512 8192 8))))
    (cf-assert-true! "reject-default-ring-gt-pool"
      (cf-rejects-error? (lambda () (make-platform-hardware-contract '(cuda) 'm2 'cuda 'sm90 32768 32768 512 4096 8192 8))))
    (cf-assert-true! "reject-default-nonpos-sram"
      (cf-rejects-error? (lambda () (make-platform-hardware-contract '(cuda) 'm2 'cuda 'sm90 0 32768 4096 512 8192 8))))

    ;; 2. lower-dispatch-rule & lower-dispatch-rules
    (let ((rl  (lower-dispatch-rule %shared-rule))
          (rls (lower-dispatch-rules %shared-prof)))
      (cf-assert-eq! "rule-kname" (kernel-dispatch-rule-kernel-name rl) "k_lin_audit")
      (cf-assert-eq! "rules-with-genesis" (length rls) 2))
    (cf-assert-true! "reject-rule-non-obj" (cf-rejects-error? (lambda () (lower-dispatch-rule 42))))
    (cf-assert-true! "reject-rule-bad-op"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'bogus 'q4_0 'fast 1 64 1 4096 0 #f 0 "k")))))
    (cf-assert-true! "reject-rule-bad-dtype"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'bogus 'fast 1 64 1 4096 0 #f 0 "k")))))
    (cf-assert-true! "reject-rule-bad-regime"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'bogus 1 64 1 4096 0 #f 0 "k")))))
    (cf-assert-true! "reject-rule-inv-batch"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'fast 64 1 1 4096 0 #f 0 "k")))))
    (cf-assert-true! "reject-rule-inv-n"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'fast 1 64 4096 1 0 #f 0 "k")))))
    (cf-assert-true! "reject-rule-neg-sram"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'fast 1 64 1 4096 -1 #f 0 "k")))))
    (cf-assert-true! "reject-rule-audit-false-0ulp"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'audit 1 64 1 4096 0 #f 0 "k")))))
    (cf-assert-true! "reject-rule-neg-slot"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'fast 1 64 1 4096 0 #f -1 "k")))))
    (cf-assert-true! "reject-rule-empty-name"
      (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'fast 1 64 1 4096 0 #f 0 "")))))

    ;; 3. lower-hardware-desc
    (let ((hw (lower-hardware-desc %shared-hw)))
      (cf-assert-eq! "hw-ram" (hardware-profile-desc-ram-mib hw) 32768))
    (cf-assert-true! "reject-hw-non-obj" (cf-rejects-error? (lambda () (lower-hardware-desc 1))))
    (cf-assert-true! "reject-hw-zero-sram"
      (cf-rejects-error? (lambda () (lower-hardware-desc (%mk-hw 'a 'apple-metal 's 0 32768 4096 512 0 8)))))
    (cf-assert-true! "reject-hw-ring-gt-pool"
      (cf-rejects-error? (lambda () (lower-hardware-desc (%mk-hw 'a 'apple-metal 's 32768 32768 512 4096 0 8)))))
    (cf-assert-true! "reject-hw-neg-disk"
      (cf-rejects-error? (lambda () (lower-hardware-desc (%mk-hw 'a 'apple-metal 's 32768 32768 4096 512 -1 8)))))
    (cf-assert-true! "reject-hw-zero-workers"
      (cf-rejects-error? (lambda () (lower-hardware-desc (%mk-hw 'a 'apple-metal 's 32768 32768 4096 512 0 0)))))

    ;; 4. lower-staged-spec
    (let ((st (lower-staged-spec %shared-st)))
      (cf-assert-eq! "staged-mdim" (staged-kernel-spec-min-dim st) 64))
    (cf-assert-true! "reject-staged-bad-role"
      (cf-rejects-error? (lambda () (lower-staged-spec (%mk-staged 'rmsnorm 'bad 4 64 8 #t #t)))))
    (cf-assert-true! "reject-staged-unaligned"
      (cf-rejects-error? (lambda () (lower-staged-spec (%mk-staged 'rmsnorm 'hidden 4 63 8 #t #t)))))
    (cf-assert-true! "reject-staged-zero-bm"
      (cf-rejects-error? (lambda () (lower-staged-spec (%mk-staged 'rmsnorm 'hidden 4 64 0 #t #t)))))

    ;; 5. lower-kernel-profile
    (let ((rl (lower-dispatch-rule %shared-rule))
          (st (lower-staged-spec %shared-st)))
      (let ((kp (lower-kernel-profile %shared-prof (list rl) (list st))))
        (cf-assert-eq! "kp-id" (kernel-profile-desc-id kp) 'apple8-base))
      ;; Rule SRAM exceeding profile max-sram-bytes rejected!
      (let ((huge-rl (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'fast 1 64 1 4096 65536 #f 0 "k_huge"))))
        (cf-assert-true! "reject-kp-rule-sram-overflow"
          (cf-rejects-error? (lambda () (lower-kernel-profile %shared-prof (list huge-rl) (list st))))))
      (cf-assert-true! "reject-kp-bad-specs"
        (cf-rejects-error? (lambda () (lower-kernel-profile %shared-prof (list rl) '(not-a-spec))))))

    ;; 6. lower-concurrency-desc
    (let ((cc (lower-concurrency-desc %shared-cc)))
      (cf-assert-eq! "cc-workers" (concurrency-profile-desc-pool-workers cc) 8))
    (cf-assert-true! "reject-cc-cold-gt-warm"
      (cf-rejects-error? (lambda () (lower-concurrency-desc (%mk-conc 'bad 8 128 4 4 128 4 2 2 128 2 2)))))
    (cf-assert-true! "reject-cc-zero-quanta"
      (cf-rejects-error? (lambda () (lower-concurrency-desc (%mk-conc 'bad 8 128 4 4 4 64 2 2 128 2 0))))))

  worker-setup:
  (lambda ()
    (for-each force-object (list %shared-rule %shared-hw %shared-st %shared-cc %shared-prof))
    #t)

  worker-step!:
  (lambda (_ctx _w _i)
    (let ((rl (lower-dispatch-rule %shared-rule))
          (hw (lower-hardware-desc %shared-hw))
          (st (lower-staged-spec %shared-st))
          (cc (lower-concurrency-desc %shared-cc)))
      (cf-assert-eq! "conc-hw-sram" (hardware-profile-desc-max-sram-bytes hw) 32768)
      (cf-assert-eq! "conc-cc-warm" (concurrency-profile-desc-min-batch-warm-dfa cc) 64)
      (let ((kp (lower-kernel-profile %shared-prof (list rl) (list st))))
        (cf-assert-eq! "conc-kp-sram" (kernel-profile-desc-max-sram-bytes kp) 32768))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((sram-cap (cf-jint (cf-jref final-st "maxSramBytes")))
          (r-sram   (cf-jint (cf-jref final-st "ruleSramBytes")))
          (pool     (cf-jint (cf-jref final-st "ssmPoolMib")))
          (ring     (cf-jint (cf-jref final-st "ssmRingMib")))
          (aud-ok   (cf-jbool (cf-jref final-st "auditRuleSafe")))
          (us       (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx> r-sram sram-cap) (fx> ring pool) (not aud-ok))
        (let ((huge-rl (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'fast 1 64 1 4096 r-sram #f 0 "k_huge"))))
          (cf-assert-true! "attack-sram-ceiling-blocked"
            (cf-rejects-error? (lambda () (lower-kernel-profile %shared-prof (list huge-rl) '()))))
          (cf-assert-true! "attack-ssm-ring-overflow-blocked"
            (cf-rejects-error? (lambda () (lower-hardware-desc (%mk-hw 'a 'apple-metal 's sram-cap 32768 pool ring 0 8)))))
          (cf-assert-true! "attack-audit-0ulp-false-blocked"
            (cf-rejects-error? (lambda () (lower-dispatch-rule (%mk-rule 'linear 'q4_0 'audit 1 64 1 4096 0 #f 0 "k_bad")))))
          (cf-assert-true! "attack-dfa-inversion-blocked"
            (cf-rejects-error? (lambda () (lower-concurrency-desc (%mk-conc 'bad 8 128 4 4 128 4 2 2 128 2 2))))))))))

(def (main . args)
  (conformance-funflow-main! PlatformSpecContractsLoweringSpec. args))
