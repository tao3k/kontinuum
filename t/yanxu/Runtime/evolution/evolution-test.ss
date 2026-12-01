;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu qualification test for `Runtime.evolution`.
(import :std/test
        :tao3k/kontinuum/csrc/ffi
        "../../../../runtime/evolution/engine.ss")
(export evolution-test)

(def +valid-rmsnorm-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct RmsParams { uint B; uint H; float eps; };\n"
    "kernel void kont_evo_rmsnorm_ok("
    "device const float* X [[buffer(0)]], "
    "device const float* weight [[buffer(1)]], "
    "device float* Y [[buffer(2)]], "
    "constant RmsParams& p [[buffer(3)]], "
    "uint b [[threadgroup_position_in_grid]], "
    "uint tid [[thread_index_in_threadgroup]]) {\n"
    "  if (b >= p.B) return;\n"
    "  threadgroup float sdata[256];\n"
    "  uint base = b * p.H;\n"
    "  float partial = 0.0f;\n"
    "  for (uint i = tid; i < p.H; i += 256u) { float v = X[base + i]; partial = partial + (v * v); }\n"
    "  sdata[tid] = partial;\n"
    "  threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    "  for (uint s = 128u; s > 0u; s >>= 1u) { if (tid < s) sdata[tid] = sdata[tid] + sdata[tid + s]; threadgroup_barrier(mem_flags::mem_threadgroup); }\n"
    "  float inv = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);\n"
    "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * inv * weight[i];\n"
    "}\n"))

;; Batch-variant adversarial mutant: matches baseline at B=8, diverges at B=1!
(def +batch-variant-rmsnorm-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct RmsParams { uint B; uint H; float eps; };\n"
    "kernel void kont_evo_rmsnorm_bvar("
    "device const float* X [[buffer(0)]], "
    "device const float* weight [[buffer(1)]], "
    "device float* Y [[buffer(2)]], "
    "constant RmsParams& p [[buffer(3)]], "
    "uint b [[threadgroup_position_in_grid]], "
    "uint tid [[thread_index_in_threadgroup]]) {\n"
    "  if (b >= p.B) return;\n"
    "  threadgroup float sdata[256];\n"
    "  uint base = b * p.H;\n"
    "  float partial = 0.0f;\n"
    "  for (uint i = tid; i < p.H; i += 256u) { float v = X[base + i]; partial = partial + (v * v); }\n"
    "  sdata[tid] = partial;\n"
    "  threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    "  for (uint s = 128u; s > 0u; s >>= 1u) { if (tid < s) sdata[tid] = sdata[tid] + sdata[tid + s]; threadgroup_barrier(mem_flags::mem_threadgroup); }\n"
    "  float inv = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);\n"
    "  float bias = (p.B == 1u) ? 0.002f : 0.0f;\n"
    "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * inv * weight[i] + bias;\n"
    "}\n"))

;; Input-activation-mutating adversarial mutant: mutates X[0] in-place while leaving weight intact!
(def +mutates-input-rmsnorm-msl+
  (string-append
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct RmsParams { uint B; uint H; float eps; };\n"
    "kernel void kont_evo_rmsnorm_mut_x("
    "device float* X [[buffer(0)]], "
    "device const float* weight [[buffer(1)]], "
    "device float* Y [[buffer(2)]], "
    "constant RmsParams& p [[buffer(3)]], "
    "uint b [[threadgroup_position_in_grid]], "
    "uint tid [[thread_index_in_threadgroup]]) {\n"
    "  if (b == 0u && tid == 0u) X[0] = -7.0f;\n"
    "  if (b >= p.B) return;\n"
    "  uint base = b * p.H;\n"
    "  for (uint i = tid; i < p.H; i += 256u) Y[base + i] = X[base + i] * weight[i];\n"
    "}\n"))

(def evolution-test
  (test-suite "Runtime.evolution four-plane engine admission"
    (test-case "admits certified managed-logic, blocks unverified native-prod, isolates native-eval"
      (let* ((eng (make-live-evolution-engine 16 4))
             (p1 (hash ("weights_id" 1) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 16)))
             (r-ok (evolution-engine-admit!
                     eng
                     (hash ("artifact_sha256" "sha-policy-1")
                           ("trust_domain" "managed-logic")
                           ("certified" #t)
                           ("producer_digest" p1)
                           ("kv_root" (hash ("producer_digest" p1) ("token_count" 2048) ("readable" #t))))))
             (r-bad (evolution-engine-admit!
                      eng
                      (hash ("artifact_sha256" "sha-unverified-gpu")
                            ("trust_domain" "native-prod")
                            ("certified" #f)
                            ("producer_digest" p1))))
             (r-eval (evolution-engine-admit!
                       eng
                       (hash ("artifact_sha256" "sha-sandbox-gpu")
                             ("trust_domain" "native-eval")
                             ("certified" #f)
                             ("producer_digest" p1)))))
        (check (hash-get r-ok "status") => "published")
        (check (hash-get r-ok "selected_route") => "live-reuse-kv")
        (check (hash-get r-ok "published_epoch") => 2)
        (check (hash-get r-bad "status") => "declined")
        (check (hash-get r-bad "selected_route") => "decline")
        (check (hash-get r-eval "status") => "sandboxed")
        (check (hash-get r-eval "selected_route") => "isolated-eval")
        ;; Verify ASCENT Dusa calibration receipt attached to evolution admission
        (let ((cal-ok (hash-get r-ok "evidence_calibration")))
          (check (hash-table? cal-ok) => #t)
          (check (hash-get cal-ok "verdict") => "promote")
          (check (hash-get cal-ok "hallucination_caught") => #f)
          (check (> (hash-get cal-ok "dusa_provenance_steps") 0) => #t))
        ;; Anti-hallucination calibration: llm_claimed_pass=true with broken SHA/spec rejected
        (let* ((r-hal (evolution-engine-admit!
                        eng
                        (hash ("artifact_sha256" "sha-expected")
                              ("trust_domain" "managed-logic")
                              ("certified" #t)
                              ("producer_digest" p1)
                              ("llm_claimed_pass" #t)
                              ("calibration" (hash ("receipt_artifact_sha256" "sha-tampered")
                                                   ("specification_verified" #f))))))
               (cal-h (hash-get r-hal "evidence_calibration")))
          (check (hash-get r-hal "status") => "calibrated-rejected")
          (check (hash-get r-hal "selected_route") => "decline")
          (check (hash-get r-hal "published_epoch") => 2)
          (check (hash-get cal-h "verdict") => "calibrated-reject")
          (check (hash-get cal-h "hallucination_caught") => #t)
          (check (if (member "sha-mismatch" (hash-get cal-h "broken_edges")) #t #f) => #t)
          (check (if (member "spec-violated" (hash-get cal-h "broken_edges")) #t #f) => #t))))

    (test-case "Live Metal PSO hot-swap, B=1==B=N invariance, input-buffer guard, and genesis rollback"
      (when (fx= (c-kont-metal-available) 1)
        (let* ((eng (make-live-evolution-engine 16 4))
               (p1 (hash ("weights_id" 1) ("prefix_layer" 0) ("numeric_mode" 1) ("kv_layout" 16))))
          (evolution-engine-reset-worker! eng)
          (check (hash-get (evolution-engine-epoch-snapshot eng) "metal_pso_generation") => 0)
          ;; 1. Certified 0-ULP native-prod candidate promotes live Metal PSO atomically (gen 0 -> 1)
          (let ((r-prom (evolution-engine-admit!
                          eng
                          (hash ("artifact_sha256" "sha-metal-rms-v1")
                                ("trust_domain" "native-prod")
                                ("certified" #t)
                                ("producer_digest" p1)
                                ("kv_root" (hash ("producer_digest" p1) ("token_count" 4096) ("readable" #t)))
                                ("eval_op" "rmsnorm_f32")
                                ("eval_dim" 512)
                                ("eval_batch" 8)
                                ("msl_source" +valid-rmsnorm-msl+)
                                ("msl_fn_name" "kont_evo_rmsnorm_ok")))))
            (check (hash-get r-prom "status") => "published")
            (check (hash-get r-prom "metal_pso_promoted") => #t)
            (check (hash-get r-prom "metal_pso_generation") => 1)
            (check (hash-get r-prom "published_epoch") => 2)
            ;; Live backend 0-ULP check (`KONT_OP_RMSNORM = 1`) executes against the newly promoted GPU PSO!
            (check (c-kont-backend-verify-0ulp "metal" 1 0 512 8) => 1))
          ;; 2. Batch-variant mutant (passes B=8, diverges at B=1) is REJECTED fail-closed!
          (let ((r-bvar (evolution-engine-admit!
                          eng
                          (hash ("artifact_sha256" "sha-metal-rms-bvar")
                                ("trust_domain" "native-prod")
                                ("certified" #t)
                                ("producer_digest" p1)
                                ("kv_root" (hash ("producer_digest" p1) ("token_count" 4096) ("readable" #t)))
                                ("eval_op" "rmsnorm_f32")
                                ("eval_dim" 512)
                                ("eval_batch" 8)
                                ("msl_source" +batch-variant-rmsnorm-msl+)
                                ("msl_fn_name" "kont_evo_rmsnorm_bvar")))))
            (check (hash-get r-bvar "status") => "declined")
            (check (hash-get r-bvar "metal_pso_promoted") => #f)
            (check (hash-get r-bvar "metal_pso_generation") => 1)
            (check (hash-get r-bvar "published_epoch") => 2)
            (check (hash-get (hash-get r-bvar "metal_qualification") "status") => "diff-mismatch"))
          ;; 3. Input-activation-mutating mutant (`X[0] = -7.0f`) caught -> trips health latch!
          (let ((r-mutx (evolution-engine-admit!
                          eng
                          (hash ("artifact_sha256" "sha-metal-rms-mutx")
                                ("trust_domain" "native-prod")
                                ("certified" #t)
                                ("producer_digest" p1)
                                ("kv_root" (hash ("producer_digest" p1) ("token_count" 4096) ("readable" #t)))
                                ("eval_op" "rmsnorm_f32")
                                ("eval_dim" 512)
                                ("eval_batch" 8)
                                ("msl_source" +mutates-input-rmsnorm-msl+)
                                ("msl_fn_name" "kont_evo_rmsnorm_mut_x")))))
            (check (hash-get r-mutx "status") => "declined")
            (check (hash-get r-mutx "metal_pso_promoted") => #f)
            (check (hash-get r-mutx "worker_healthy") => #f)
            (check (hash-get (hash-get r-mutx "metal_qualification") "status") => "weight-mutated-fault"))
          ;; 4. Reset rolls PSOs back to immutable genesis baseline (gen 0) and restores health
          (let ((r-rst (evolution-engine-reset-worker! eng)))
            (check (hash-get r-rst "worker_healthy") => #t)
            (check (hash-get r-rst "metal_pso_generation") => 0)))))))
