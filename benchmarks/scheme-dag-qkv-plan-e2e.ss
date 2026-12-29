;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0051 End-to-End Acceptance Verification & M2 Pro Benchmark:
;;;   1. Single-source DAG fusion closedness (`16 -> 11` fused, `16 -> 13` split,
;;;      `0` dangling dependencies).
;;;   2. Flip ONE Scheme declaration (`metal-fused-qkv?: #t` vs `#f`) and verify
;;;      BOTH CPU and Apple Metal actually switch their submitted per-layer op
;;;      schedule (`layer_op_count: 8 -> 10`, `spec_op_dispatches: +2/layer`,
;;;      `topology_digest` changes) with literal `Audit0ULP` bit-exact output!
;;;   3. Measure M2 Pro Metal single-request decode latency (fused vs split QKV).
;;;   4. Verify dual-path speculative Byte-DFA `'mask-failed` fail-closed parity
;;;      between C11 `c-kont-spec-wave-exec-ex-s32` and Scheme `actor-exec-spec-wave-core!`.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging)
(export main)

(def (verify-backend-qkv-plan backend-name)
  (let* ((m   (c-kont-model-create 1 512 8 2 1024 1024 16 42))
         (ar  (emmu-arena-create 64 (c-kont-model-kv-block-bytes m)))
         (eng (c-kont-engine-create backend-name m ar 8 128))
         (bc  (c-kont-batch-ctx-create m 8 128))
         (s1  (emmu-seq-create ar 16))
         (s2  (emmu-seq-create ar 16))
         (dag-fused (compile-scheme-dag backend-name #t 16 1 'mixed 'gqa-dense 1 #f
                                        '((metal-fused-qkv? . #t))))
         (dag-split (compile-scheme-dag backend-name #t 16 2 'mixed 'gqa-dense 1 #f
                                        '((metal-fused-qkv? . #f)))))
    ;; Verify Scheme IR graph closedness & node counts
    (unless (eq? (validate-lowered-dag dag-fused #t) 'ok)
      (error "dag-fused failed validation"))
    (unless (eq? (validate-lowered-dag dag-split #t) 'ok)
      (error "dag-split failed validation"))
    (when (string=? backend-name "metal")
      (unless (and (fx= (lowered-dag-unfused-nodes dag-fused) 16)
                   (fx= (lowered-dag-fused-nodes dag-fused) 11)
                   (fx= (lowered-dag-fused-nodes dag-split) 13))
        (error "unexpected Metal GQA-1L fused/split node counts")))
    ;; Run 1: Scheme fused QKV plan (`layer_op_count == 8`)
    (unless (install-lowered-dag-on-engine! eng dag-fused)
      (error "failed to install dag-fused"))
    (c-kont-batch-reset bc)
    (c-kont-batch-push-unmasked bc s1 0 7)
    (let* ((d0 (c-kont-batch-spec-op-dispatches bc))
           (r1 (c-kont-engine-batch-exec eng bc 1 1))
           (ops-fused (c-kont-engine-active-plan-op-count eng))
           (disp-fused (- (c-kont-batch-spec-op-dispatches bc) d0))
           (topo-fused (c-kont-engine-active-plan-digest eng))
           (tok-fused (c-kont-batch-result-token bc 0))
           (h-fused (c-kont-engine-batch-logits-fnv64 eng 0)))
      ;; Run 2: Flip ONE Scheme override (`metal-fused-qkv?: #f`) -> split Q/K/V (`layer_op_count == 10`)
      (unless (install-lowered-dag-on-engine! eng dag-split)
        (error "failed to install dag-split"))
      (c-kont-batch-reset bc)
      (c-kont-batch-push-unmasked bc s2 0 7)
      (let* ((d1 (c-kont-batch-spec-op-dispatches bc))
             (r2 (c-kont-engine-batch-exec eng bc 1 1))
             (ops-split (c-kont-engine-active-plan-op-count eng))
             (disp-split (- (c-kont-batch-spec-op-dispatches bc) d1))
             (topo-split (c-kont-engine-active-plan-digest eng))
             (tok-split (c-kont-batch-result-token bc 0))
             (h-split (c-kont-engine-batch-logits-fnv64 eng 0))
             (ok? (and (fx= r1 1) (fx= r2 1)
                       (fx= ops-fused 8) (fx= ops-split 10)
                       (= disp-fused 8) (= disp-split 10)
                       (not (= topo-fused topo-split))
                       (fx= tok-fused tok-split)
                       (= h-fused h-split))))
        ;; Single-request latency check (warmup + 40 steps fused vs 40 steps split)
        (let ((bench-plan
               (lambda (dag seq start-pos)
                 (install-lowered-dag-on-engine! eng dag)
                 (let ((ts (real-time)))
                   (let lp ((k 0))
                     (when (fx< k 40)
                       (c-kont-batch-reset bc)
                       (c-kont-batch-push-unmasked bc seq (fx+ start-pos k) (fxmodulo k 64))
                       (c-kont-engine-batch-exec eng bc 1 1)
                       (lp (fx+ k 1))))
                   (* 1000.0 (- (real-time) ts))))))
          ;; Warm caches symmetrically before interleaved measurement
          (bench-plan dag-fused s1 1)
          (bench-plan dag-split s2 1)
          (let* ((ms-split (bench-plan dag-split s2 41))
                 (ms-fused (bench-plan dag-fused s1 41)))
            (displayln "  [" backend-name "] fused_ops=" ops-fused " (disp=" disp-fused
                       ") -> split_ops=" ops-split " (disp=" disp-split
                       ") topo_changed=" (not (= topo-fused topo-split))
                       " audit0ulp_exact=" (= h-fused h-split)
                       " fnv64=" h-fused " tok=" tok-fused
                       " 40step_fused_ms=" ms-fused " 40step_split_ms=" ms-split)))
        (emmu-seq-release-all! s1)
        (emmu-seq-release-all! s2)
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy eng)
        (let ((live (emmu-arena-live-blocks ar)))
          (emmu-arena-destroy! ar)
          (c-kont-model-destroy m)
          (unless (and ok? (fx= live 0))
            (error "backend QKV plan verification failed" backend-name live)))))))

(def (verify-dual-path-mask-failclosed!)
  ;; Confirm BOTH C11 (`c-kont-spec-wave-exec-ex-s32`) AND Scheme fan-out
  ;; (`actor-exec-spec-wave-core!`) fail closed (`-1`, zero slab leaks) when an
  ;; active Byte-DFA has an invalid state `-1` (never falling back to unconstrained!).
  (let* ((m   (c-kont-model-create 1 64 4 2 128 128 16 42))
         (ar  (emmu-arena-create 32 (c-kont-model-kv-block-bytes m)))
         (eng (c-kont-engine-create "cpu" m ar 8 64))
         (bc  (c-kont-batch-ctx-create m 8 64))
         (tok (c-kont-tok-create-synthetic-bpe))
         (dfa (emmu-dfa-create 2 0))
         (s1  (emmu-seq-create ar 16))
         (s2  (emmu-seq-create ar 16))
         (dr  (make-s32vector 4 1))
         (out-t (make-s32vector 16 0))
         (out-c (make-u32vector 2 0))
         (out-w (make-u32vector 2 0))
         (out-h (make-u64vector 2 0))
         (out-lp (make-f64vector 16 0.0))
         (out-tc (make-s32vector 16 0))
         (out-ti (make-s32vector 320 0))
         (out-tl (make-f64vector 320 0.0))
         ;; Corrupt state `-1` with active DFA -> MUST return `-1` in BOTH paths!
         (desc0 (vector s1 0 1 dr 0 2 #f dfa -1 #f #f #f #f #f #f #f))
         (desc1 (vector s2 0 1 dr 0 2 #f dfa -1 #f #f #f #f #f #f #f))
         (rc-fanout (actor-exec-spec-wave-core!
                   eng m bc tok 8 64 #f (vector desc0 desc1) -1 1 #f 8
                   out-t out-c out-w out-h out-lp out-tc out-ti out-tl 4))
         (wave (spec-wave-create 4 4))
         (cfg-s32 (s32vector -1 -1 0 0 0 0 0 0))
         (fp-f64  (f64vector 0.0 1.0 1.0)))
    (spec-wave-push-coexec-s32!
      wave s1 0 1 dr 0 2 #f dfa tok cfg-s32 fp-f64 1 (make-s32vector 0 0))
    (let ((rc-c11 (engine-spec-wave-exec-ex-s32!
                    wave eng bc 1 0 out-t out-c out-w out-h out-lp out-tc out-ti out-tl)))
      (displayln "  [DUAL-PATH MASK-FAILED] c11_rc=" rc-c11 " fanout_rc=" rc-fanout
                 " parity=" (and (fx= rc-c11 -1) (fx= rc-fanout -1)))
      (spec-wave-destroy! wave)
      (emmu-seq-release-all! s1)
      (emmu-seq-release-all! s2)
      (emmu-dfa-destroy! dfa)
      (c-kont-tok-destroy tok)
      (c-kont-batch-ctx-destroy bc)
      (c-kont-engine-destroy eng)
      (let ((live (emmu-arena-live-blocks ar)))
        (emmu-arena-destroy! ar)
        (c-kont-model-destroy m)
        (unless (and (fx= rc-c11 -1) (fx= rc-fanout -1) (fx= live 0))
          (error "dual-path mask-failed fail-closed mismatch" rc-c11 rc-fanout live))))))

(def (main . _args)
  (displayln "ADR-0051 SCHEME-DRIVEN GQA QKV EXECUTION PLAN & DUAL-PATH MASK CONTRACT E2E:")
  (verify-backend-qkv-plan "cpu")
  (when (fx= (c-kont-backend-available "metal") 1)
    (verify-backend-qkv-plan "metal"))
  (verify-dual-path-mask-failclosed!)
  (shutdown-default-actor-pool!)
  (displayln "ADR_0051_E2E_ALL_OK"))
