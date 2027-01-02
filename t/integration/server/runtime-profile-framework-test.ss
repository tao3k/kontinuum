;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: POO-lowered AOT Runtime Profile Controller,
;;; Band-5 Monotonic Governance Floor, Live Self-Tuning Hot-Swap &
;;; Fail-Closed Kernel Dispatch Selection (`server/scheduler-plane/features/speculative-cascade/runtime-profile.ss`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/test
        :std/os/pid
        :std/sync/atomic
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile)

(export runtime-profile-framework-test)

(def (%mk-test-env det-flag)
  (let* ((tok-path (string-append "/tmp/kont-rprof-tok-" (number->string (getpid)) "-"
                                  (number->string (inexact->exact (floor (* (now-s) 1000)))) ".json"))
         (_ (call-with-output-file tok-path
              (lambda (op)
                (display
                  (string-append
                    "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
                    "\"model\":{\"type\":\"BPE\",\"vocab\":{"
                    "\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7"
                    "},\"merges\":[]}}")
                  op))))
         (tok (c-kont-tok-load tok-path))
         (_ (when (file-exists? tok-path) (delete-file tok-path)))
         (V (c-kont-tok-vocab-size tok))
         (m (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 V 4 9042))
         (_ (check (c-kont-model-set-ssm-pool-config m 0 1) => 0))
         (bpb (c-kont-model-kv-block-bytes m))
         (ssb (c-kont-model-ssm-pool-slot-bytes m))
         (a (emmu-arena-create 64 bpb))
         (_ (check (emmu-arena-attach-ssm-pool! a 24 ssb) => 0))
         (eng (c-kont-engine-create "cpu" m a 32 64))
         (bctx (c-kont-batch-ctx-create m 32 64))
         (bctx-pf (c-kont-batch-ctx-create m 32 64))
         (radix (radix-create a 128))
         (st (make-server-state
               "synth-profile-hybrid-ssm" m tok (make-vector 10 -1) a eng bctx bctx-pf radix
               16 64 64 bpb 4 32
               (make-hash-table) (make-hash-table)
               (create-fact-store) (create-graph-kv-store) #f
               (make-completion-fifo-gate 'kont-rprof-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (if (= det-flag 1) "audit" "fast") "native_0ulp" (= det-flag 1) det-flag
               '() '() (make-atomic-fxbox 0)
               #f -1 #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st tok m a eng bctx bctx-pf radix)))

(def (%destroy-test-env! tok m a eng bctx bctx-pf radix)
  (reset-server-runtime-profile!)
  (radix-destroy! radix)
  (c-kont-batch-ctx-destroy bctx-pf)
  (c-kont-batch-ctx-destroy bctx)
  (c-kont-engine-destroy eng)
  (emmu-arena-destroy! a)
  (c-kont-model-destroy m)
  (c-kont-tok-destroy tok))

(def runtime-profile-framework-test
  (test-suite "AOT Runtime Profile Controller, Band-5 Floor & Self-Tuning Hot-Swap"
    (test-case "1. Startup install derives structural Hybrid-SSM profile & /health telemetry"
      (reset-server-runtime-profile!)
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-test-env 1)))
        (dynamic-wind
          void
          (lambda ()
            (let* ((cp (install-server-runtime-profile! st))
                   (hp (runtime-profile-health-payload)))
              (check (validate-compiled-runtime-profile cp) => 'ok)
              (check (compiled-runtime-profile-decoupled-ssm? cp) => #t)
              (check (compiled-runtime-profile-require-poo-contract? cp) => #t)
              (check (compiled-runtime-profile-require-audit-0ulp? cp) => #t)
              (check (compiled-runtime-profile-ssm-state-dtype cp) => 'f32)
              (check (compiled-runtime-profile-ssm-pool-slots cp) => 24)
              (check (compiled-runtime-profile-spine-ssm-slot-cap cp) => 20)
              (check (hash-get hp "installed") => #t)
              (check (hash-get hp "generation") => 1)
              (check (hash-get hp "require_audit_0ulp") => #t)
              (check (> (hash-get hp "c11_weight_binding_entries") 0) => #t)
              (check (string? (hash-get hp "c11_weight_binding_digest")) => #t)
              (check (pair? (hash-get hp "hot_swappable_slots")) => #t)
              ;; 27B 42.75 MiB slot (44826624 B) under default 512 MiB ring -> 11 rows!
              (check (active-ssm-ring-max-rows 44826624) => 11)))
          (lambda ()
            (%destroy-test-env! tok m a eng bctx bctx-pf radix)))))

    (test-case "2. Live self-tuning hot-swap obeys Band-5 floor & fails closed on invalid patches"
      (reset-server-runtime-profile!)
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-test-env 1)))
        (dynamic-wind
          void
          (lambda ()
            (let ((cp1 (install-server-runtime-profile! st)))
              ;; Valid hot-swap tuning patch (even attempting require-audit-0ulp?: #f cannot weaken floor!)
              (let-values (((ok? cp2)
                            (hotswap-server-runtime-profile!
                              '((ssm-ring-max-mib . 384)
                                (spec-window . 6)
                                (reserved-active-ssm-slots . 6)
                                (require-audit-0ulp? . #f)))))
                (check ok? => #t)
                (check (compiled-runtime-profile-generation cp2) => 2)
                (check (server-runtime-profile-hotswap-count) => 1)
                (check (active-ssm-ring-max-mb) => 384)
                (check (active-ssm-ring-max-rows 44826624) => 8)
                (check (active-spine-ssm-reserved-slots) => 6)
                (check (compiled-runtime-profile-spine-ssm-slot-cap cp2) => 18)
                ;; Band-5 monotonic floor MUST hold!
                (check (compiled-runtime-profile-require-audit-0ulp? cp2) => #t)
                (check (compiled-runtime-profile-ssm-state-dtype cp2) => 'f32)
                (check (not (= (compiled-runtime-profile-bundle-digest cp1)
                               (compiled-runtime-profile-bundle-digest cp2))) => #t))
              ;; Non-hot-swappable slot (`kv-dtype`) & out-of-domain slot MUST fail closed without mutating live profile!
              (let-values (((ok-bad1 err1) (hotswap-server-runtime-profile! '((kv-dtype . f16)))))
                (check ok-bad1 => #f)
                (check (cadr err1) => 'slot-not-hot-swappable))
              (let-values (((ok-bad2 err2) (hotswap-server-runtime-profile! '((spec-window . 99)))))
                (check ok-bad2 => #f)
                (check (cadr err2) => 'slot-domain-violation))
              (check (server-runtime-profile-hotswap-count) => 1)))
          (lambda ()
            (%destroy-test-env! tok m a eng bctx bctx-pf radix)))))

    (test-case "3. Reference 27B x M2 Pro / RTX 4090 Kernel Dispatch Rule Selection Custody"
      (let* ((k-fast-m2 (select-kernel-dispatch-rule
                          +apple8-m2pro-q2t-rules+ 'fused-swiglu 'q2t 'fast 5 17408 32768 #f))
             (k-aud-m2  (select-kernel-dispatch-rule
                          +apple8-m2pro-q2t-rules+ 'fused-swiglu 'q2t 'audit 5 17408 32768 #t))
             (k-downg   (select-kernel-dispatch-rule
                          +apple8-m2pro-q2t-rules+ 'fused-swiglu 'q2t 'fast 5 17408 32768 #t))
             (k-sram    (select-kernel-dispatch-rule
                          +apple8-m2pro-q2t-rules+ 'linear 'q2t 'fast 16 17408 8192 #f))
             (k-4090    (select-kernel-dispatch-rule
                          +cuda-sm89-q2t-rules+ 'linear 'q2t 'audit 8 17408 49152 #t)))
        (check (kernel-dispatch-rule-kernel-name k-fast-m2) => "q2t_fused_swiglu_bm8_tglut_4sg_nr1")
        (check (kernel-dispatch-rule-kernel-name k-aud-m2) => "q2t_fused_swiglu_0ulp_b8")
        ;; Asking for 'fast under require-0ulp?=#t MUST fail closed to certified genesis!
        (check (kernel-dispatch-rule-audit-0ulp-ok? k-downg) => #t)
        (check (kernel-dispatch-rule-kernel-slot-id k-downg) => 0)
        ;; SRAM ceiling 8192 B MUST reject 16384 B AMX rule and fall back safely!
        (check (<= (kernel-dispatch-rule-sram-bytes k-sram) 8192) => #t)
        ;; RTX 4090 256-reg CUDA profile selects BM=8 0-ULP!
        (check (kernel-dispatch-rule-kernel-name k-4090) => "cuda_q2t_gemm_bm8_0ulp")))

    (test-case "4. Zero-Copy Scheme->C11 Kernel Dispatch Table FFI Round-Trip, Forged Digest Rejection & Live Override"
      (c-kont-kernel-dispatch-reset)
      (let* ((rules +apple8-m2pro-q2t-rules+)
             (words (pack-kernel-dispatch-rules-u32 rules))
             (dig   (kernel-dispatch-table-digest-fnv64 rules 32768 #f))
             (n     (length rules)))
        ;; Forged digest MUST be rejected fail-closed (`rc == 0`)!
        (check (c-kont-kernel-dispatch-install-u32 words n 32768 0 1 (+ dig 1)) => 0)
        (check (c-kont-kernel-dispatch-active-digest) => 0)
        ;; Valid install succeeds and mirrors Scheme selector bit-for-bit!
        (check (c-kont-kernel-dispatch-install-u32 words n 32768 0 1 dig) => 1)
        (check (c-kont-kernel-dispatch-active-digest) => dig)
        (check (c-kont-kernel-dispatch-active-generation) => 1)
        (check (c-kont-kernel-dispatch-active-rule-count) => n)
        ;; FastCommodity B=5 SwiGLU -> slot 101 (BM=8); Audit0ULP B=5 SwiGLU -> slot 104 (BM=8 0-ULP)!
        (check (c-kont-kernel-dispatch-active-select 2 1 1 5 17408 0 0) => 101)
        (check (c-kont-kernel-dispatch-active-select 2 1 2 5 17408 1 0) => 104)
        ;; Stage XV-2 Raw PTQ1_0 Audit0ULP GEMM / SwiGLU / Fused Multi-Proj (B=1, 4, 8) + Q2T AMX tiles:
        (check (c-kont-kernel-dispatch-active-select 1 2 2 1 5120 1 0) => 124)
        (check (c-kont-kernel-dispatch-active-select 1 2 2 4 5120 1 0) => 125)
        (check (c-kont-kernel-dispatch-active-select 1 2 2 8 5120 1 0) => 126)
        (check (c-kont-kernel-dispatch-active-select 2 2 2 1 17408 1 0) => 127)
        (check (c-kont-kernel-dispatch-active-select 2 2 2 4 17408 1 0) => 128)
        (check (c-kont-kernel-dispatch-active-select 2 2 2 8 17408 1 0) => 129)
        (check (c-kont-kernel-dispatch-active-select 8 2 2 1 5120 1 0) => 130)
        (check (c-kont-kernel-dispatch-active-select 8 2 2 4 5120 1 0) => 131)
        (check (c-kont-kernel-dispatch-active-select 8 2 2 8 5120 1 0) => 132)
        (check (c-kont-kernel-dispatch-active-select 1 1 1 16 5120 0 0) => 133)
        (check (c-kont-kernel-dispatch-active-select 1 1 1 32 5120 0 0) => 134)
        ;; Stage XX (ADR-0072) Raw PTQ1_0 Pareto KDT (B=8 -> PT8x64 [147], B=10 -> PT16x64 [148], B=14 -> PT16x64 [148], B=20 -> PT32x64 [149]):
        (check (c-kont-kernel-dispatch-active-select 1 2 1 8  5120  0 0) => 147)
        (check (c-kont-kernel-dispatch-active-select 1 2 1 10 5120  0 0) => 148)
        (check (c-kont-kernel-dispatch-active-select 1 2 1 14 5120  0 0) => 148)
        (check (c-kont-kernel-dispatch-active-select 1 2 1 20 5120  0 0) => 149)
        (check (c-kont-kernel-dispatch-active-select 2 2 1 8  17408 0 0) => 112)
        (check (c-kont-kernel-dispatch-active-select 2 2 1 10 17408 0 0) => 151)
        (check (c-kont-kernel-dispatch-active-select 2 2 1 14 17408 0 0) => 151)
        (check (c-kont-kernel-dispatch-active-select 2 2 1 20 17408 0 0) => 150)
        ;; Fail-closed Audit0ULP custody MUST reject FastCommodity 16x32/24x32 AMX!
        (check (c-kont-kernel-dispatch-active-select 1 2 1 16 5120  1 0) => 0)
        (check (c-kont-kernel-dispatch-active-select 2 2 1 20 17408 1 0) => 0)
        ;; Requesting FastCommodity (regime=1) while enforcing Audit0ULP (req0=1) MUST NOT return 101!
        (check (c-kont-kernel-dispatch-active-select 2 1 1 5 17408 1 0) => 0)
        ;; C11 overflow-free 27B SSM ring budget guard matches Scheme (`512 MiB / 42.75 MiB == 11`)!
        (check (ssm-ring-max-rows-checked 512 44826624) => 11)
        ;; ADR-0073 C1: Hybrid-SSM + 256E MoE geometry auto-derives `spec-hybrid-ssm-moe` (max-w <= 6)!
        (let ((q4-pol (derive-spec-policy-from-geometry #t 11534336 256 0 256)))
          (check (spec-policy-desc-id q4-pol) => 'spec-hybrid-ssm-moe)
          (check (spec-policy-desc-max-w q4-pol) => 6)
          (check (spec-policy-desc-w-candidates q4-pol) => '(2 4 6))
          (check (spec-policy-desc-max-verify-rows q4-pol) => 64))
        (c-kont-kernel-dispatch-reset)))))
