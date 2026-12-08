;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compiled Gerbil Scheme Compute DAG Lowerer & Live Native Engine Hot-Swap
;;; Integration Unit Suite (`t/integration/server/dag-compiler-test.ss`):
;;;   1. Bit-exact FNV-64 digest parity between pure Scheme `scheme-dag-digest-fnv64`
;;;      and C11 `kont_dag_desc_compute_digest_fields`.
;;;   2. Compute DAG construction & fusion savings across all 4 model architectures
;;;      (`gqa-dense`, `gqa-moe`, `mla-moe`, `hybrid-ssm-moe`) + incremental repair
;;;      == cold compilation parity.
;;;   3. Fail-closed custody non-downgrade, unknown-flag, OOB-ceiling, and forged
;;;      digest rejection in BOTH Scheme and C11 engine installation.
;;;   4. Live CPU GQA & Metal MLA+MoE Scheme DAG hot-swap switching (parallel/fusion
;;;      flags toggled strictly via `c-kont-engine-install-scheme-dag`, zero env vars)
;;;      with bit-exact `fnv64` logits parity and zero COW slab leaks.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/platform-catalog
        :std/test
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/server/epistemic-plane/dag-compiler
        :tao3k/kontinuum/server/compute-plane/batch-prep)

(export dag-compiler-test)

(def (run-gqa-batch-fnv64 eng arena bctx B V)
  (let ((seqs (make-vector B #f)))
    (let init ((b 0))
      (when (fx< b B)
        (vector-set! seqs b (emmu-seq-create arena 8))
        (init (fx+ b 1))))
    (let step ((p 0))
      (when (fx< p 6)
        (c-kont-batch-reset bctx)
        (let push ((b 0))
          (when (fx< b B)
            (c-kont-batch-push-unmasked bctx (vector-ref seqs b) p (modulo (+ (* p 11) (* b 7) 3) V))
            (push (fx+ b 1))))
        (let ((ran (c-kont-engine-batch-exec eng bctx 1 (if (fx= p 5) 1 0))))
          (unless (fx= ran B)
            (error "Unexpected batch exec return" ran B)))
        (step (fx+ p 1))))
    (let ((hashes (let collect ((b 0) (acc '()))
                    (if (fx< b B)
                      (collect (fx+ b 1) (cons (c-kont-engine-batch-logits-fnv64 eng b) acc))
                      (reverse acc)))))
      (let rel ((b 0))
        (when (fx< b B)
          (emmu-seq-release-all! (vector-ref seqs b))
          (rel (fx+ b 1))))
      hashes)))

(def dag-compiler-test
  (test-suite "Compiled Scheme Compute DAG Lowerer and Live Engine Hot-Swap"
    (test-case "Scheme FNV-64 DAG digest matches C11 bit-for-bit across configurations"
      (for-each
        (lambda (cfg)
          (let* ((bk      (car cfg))
                 (audit?  (cadr cfg))
                 (ridge   (caddr cfg))
                 (ov      (cadddr cfg))
                 (dag     (compile-scheme-dag bk audit? ridge 1 'mixed 'mla-moe 4 #f ov))
                 (c-dig   (dag-desc-compute-digest-fields
                            (lowered-dag-flags dag)
                            (lowered-dag-cpu-gqa-min-ops dag)
                            (lowered-dag-cpu-mla-min-ops dag)
                            (lowered-dag-cpu-ssm-min-ops dag)
                            (lowered-dag-metal-moe-4sg-min-batch dag)
                            (lowered-dag-metal-moe-4sg-min-dim dag)
                            (lowered-dag-metal-moe-rms-min-batch dag)
                            (lowered-dag-metal-fused-swiglu-max-b dag)
                            (lowered-dag-metal-multi-proj-max-b dag)
                            (lowered-dag-cuda-graph-max-batch dag))))
            (check (validate-lowered-dag dag audit?) => 'ok)
            (check (= (lowered-dag-digest dag) c-dig) => #t)
            (check (> c-dig 0) => #t)))
        (list (list 'apple-metal #t 16 '())
              (list 'apple-metal #f 8  '((metal-moe-4sg? . #f) (metal-mla-amx? . #f)))
              (list 'apple-metal #f 16 '((metal-ptq1-q2t? . #t) (metal-gdn-state-f16? . #t) (metal-ptq1-amx-prefill? . #t)))
              (list 'apple-metal #t 16 '((metal-ptq1-q2t? . #f)))
              (list 'cpu-c11     #t 12 '((cpu-gqa-min-ops . 0) (cpu-mla-min-ops . 0)))
              (list 'cuda-sm90   #t 32 '((cuda-graph-max-batch . 16) (cuda-cross-layer-rms? . #f))))))

    (test-case "DAG construction, fusion dispatch savings, and incremental repair == cold lowering"
      (for-each
        (lambda (arch)
          (let* ((gpu-dag  (compile-scheme-dag 'apple-metal #t 16 1 'mixed arch 4 #f '()))
                 (repaired (repair-scheme-dag gpu-dag 'decode 8 #t 4 #f '()))
                 (cold     (compile-scheme-dag 'apple-metal #t 8 99 'decode arch 4 #f '())))
            (check (> (lowered-dag-unfused-nodes gpu-dag) 0) => #t)
            (check (> (lowered-dag-saved-dispatches gpu-dag) 0) => #t)
            (check (< (lowered-dag-fused-nodes gpu-dag) (lowered-dag-unfused-nodes gpu-dag)) => #t)
            (check (lowered-dag-generation repaired) => 2)
            (check (lowered-dag-equivalent? repaired cold) => #t)))
        '(gqa-dense gqa-moe mla-moe hybrid-ssm-moe looped-qwen35-ptq1)))

    (test-case "Fail-closed custody non-downgrade, bounds, and forged digest rejection on C11 engine"
      (let* ((m     (c-kont-model-create 2 128 4 2 256 64 8 8801))
             (arena (emmu-arena-create 32 (c-kont-model-kv-block-bytes m)))
             (eng   (c-kont-engine-create "cpu" m arena 4 32))
             (good  (compile-scheme-dag 'cpu-c11 #t 16 5 'mixed 'gqa-dense 2 #f '()))
             (fast  (compile-scheme-dag 'cpu-c11 #f 16 6 'mixed 'gqa-dense 2 #f '())))
        (check (install-lowered-dag-on-engine! eng good) => #t)
        (check (= (c-kont-engine-active-dag-digest eng) (lowered-dag-digest good)) => #t)
        (check (c-kont-engine-active-dag-generation eng) => 5)
        ;; Custody downgrade: fast DAG MUST be rejected when require_0ulp=1
        (check (validate-lowered-dag fast #t) => 'audit-custody-downgrade)
        (check (c-kont-engine-install-scheme-dag
                 eng 2 1 (lowered-dag-digest fast) (lowered-dag-flags fast)
                 (lowered-dag-cpu-gqa-min-ops fast) (lowered-dag-cpu-mla-min-ops fast)
                 (lowered-dag-cpu-ssm-min-ops fast) (lowered-dag-metal-moe-4sg-min-batch fast)
                 (lowered-dag-metal-moe-4sg-min-dim fast) (lowered-dag-metal-moe-rms-min-batch fast)
                 (lowered-dag-metal-fused-swiglu-max-b fast) (lowered-dag-metal-multi-proj-max-b fast)
                 (lowered-dag-cuda-graph-max-batch fast) 6)
               => 0)
        ;; Forged digest MUST be rejected fail-closed
        (check (c-kont-engine-install-scheme-dag
                 eng 2 1 0 (lowered-dag-flags good)
                 (lowered-dag-cpu-gqa-min-ops good) (lowered-dag-cpu-mla-min-ops good)
                 (lowered-dag-cpu-ssm-min-ops good) (lowered-dag-metal-moe-4sg-min-batch good)
                 (lowered-dag-metal-moe-4sg-min-dim good) (lowered-dag-metal-moe-rms-min-batch good)
                 (lowered-dag-metal-fused-swiglu-max-b good) (lowered-dag-metal-multi-proj-max-b good)
                 (lowered-dag-cuda-graph-max-batch good) 7)
               => 0)
        ;; Out-of-bounds threshold MUST be rejected fail-closed even with valid digest
        (let ((oob-dig (dag-desc-compute-digest-fields
                         (lowered-dag-flags good) 786432 786432 786432 16 512 8 16 48 99)))
          (check (c-kont-engine-install-scheme-dag
                   eng 2 1 oob-dig (lowered-dag-flags good)
                   786432 786432 786432 16 512 8 16 48 99 8)
                 => 0))
        ;; FastCommodity-only bits (fast-b1-decode, gdn-state-f16, ptq1-amx-prefill)
        ;; combined with Audit0ULP MUST ALL be rejected fail-closed in BOTH Scheme and C11!
        (for-each
          (lambda (fast-bit)
            (let* ((bad-flags (bitwise-ior (lowered-dag-flags good) fast-bit))
                   (bad-dig   (dag-desc-compute-digest-fields
                                bad-flags 786432 786432 786432 16 512 8 16 48 32))
                   (bad-dag   (make-lowered-dag
                                bad-dig bad-flags 786432 786432 786432 16 512 8 16 48 32
                                9 'apple-metal 'looped-qwen35-ptq1 'mixed #t 56 32 24 '())))
              (check (not (eq? (validate-lowered-dag bad-dag #t) 'ok)) => #t)
              (check (c-kont-engine-install-scheme-dag
                       eng 2 1 bad-dig bad-flags
                       786432 786432 786432 16 512 8 16 48 32 9)
                     => 0)))
          (list +dag-metal-fast-b1-decode+
                +dag-metal-gdn-state-f16+
                +dag-metal-ptq1-amx-prefill+
                +dag-metal-gdn-state-q8+))
        ;; Active engine DAG MUST remain unchanged after all rejections
        (check (= (c-kont-engine-active-dag-digest eng) (lowered-dag-digest good)) => #t)
        (check (c-kont-engine-active-dag-generation eng) => 5)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! arena)
        (c-kont-model-destroy m)))

    (test-case "Live CPU GQA Scheme DAG hot-swap (serial vs parallel) achieves bit-exact 0-ULP parity"
      (let* ((B     8)
             (V     64)
             (m     (c-kont-model-create 2 128 4 2 256 V 8 8802))
             (arena (emmu-arena-create 64 (c-kont-model-kv-block-bytes m)))
             (eng   (c-kont-engine-create "cpu" m arena B 32))
             (bctx  (c-kont-batch-ctx-create m B 32))
             (d-ser (compile-scheme-dag 'cpu-c11 #t 16 1 'mixed 'gqa-dense 2 #f
                                        '((cpu-gqa-parallel? . #f))))
             (d-par (compile-scheme-dag 'cpu-c11 #t 16 2 'mixed 'gqa-dense 2 #f
                                        '((cpu-gqa-parallel? . #t) (cpu-gqa-min-ops . 0)))))
        (check (install-lowered-dag-on-engine! eng d-ser) => #t)
        (let ((h-ser (run-gqa-batch-fnv64 eng arena bctx B V)))
          (check (install-lowered-dag-on-engine! eng d-par) => #t)
          (let ((h-par (run-gqa-batch-fnv64 eng arena bctx B V)))
            (check h-ser => h-par)
            (check (c-kont-engine-active-dag-generation eng) => 2)))
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)
        (c-kont-model-destroy m)))

    (test-case "Live Metal MLA+MoE Scheme DAG hot-swap (MoE 4sg/Fused-GU/Fused-RMS & AMX B=1==B=8) achieves 0-ULP parity"
      (when (fx= (c-kont-metal-available) 1)
        (let* ((B     8)
               (V     128)
               (m     (c-kont-model-create-mla-moe 2 128 4 48 32 16 8 2 96 64 V 8 8803))
               (_     (c-kont-model-set-kv-dtype m 6))
               (_     (c-kont-model-set-moe-routing-kind m 1))
               (arena (emmu-arena-create 64 (c-kont-model-kv-block-bytes m)))
               (eng   (c-kont-engine-create "metal" m arena B 32))
               (bctx  (c-kont-batch-ctx-create m B 32))
               ;; MoE fusion/4sg toggle with AMX MLA held fixed -> bit-exact 0-ULP
               (d-off (compile-scheme-dag 'apple-metal #t 16 1 'mixed 'mla-moe 2 #f
                                          '((metal-mla-amx? . #t)
                                            (metal-moe-4sg? . #f)
                                            (metal-moe-fused-gu? . #f)
                                            (metal-moe-fused-rms? . #f))))
               (d-on  (compile-scheme-dag 'apple-metal #t 16 2 'mixed 'mla-moe 2 #f
                                          '((metal-mla-amx? . #t)
                                            (metal-moe-4sg? . #t)
                                            (metal-moe-4sg-min-batch . 1)
                                            (metal-moe-4sg-min-dim . 0)
                                            (metal-moe-fused-gu? . #t)
                                            (metal-moe-fused-rms? . #t)
                                            (metal-moe-rms-min-batch . 1)))))
          (check (model->dag-arch-kind m) => 'mla-moe)
          (check (install-lowered-dag-on-engine! eng d-off) => #t)
          (let ((h-off (run-gqa-batch-fnv64 eng arena bctx B V)))
            (check (install-lowered-dag-on-engine! eng d-on) => #t)
            (let ((h-on (run-gqa-batch-fnv64 eng arena bctx B V))
                  (h-b1 (run-gqa-batch-fnv64 eng arena bctx 1 V)))
              (check h-off => h-on)
              ;; Under active AMX+4sg fused DAG, B=1 row 0 == B=8 row 0 bit-for-bit
              (check (car h-b1) => (car h-on))
              (check (c-kont-engine-active-dag-generation eng) => 2)
              (let ((hp (scheme-dag-health-payload eng)))
                (check (hash-ref hp "scheme_owned") => #t)
                (check (hash-ref hp "hot_loop_env_scans") => 0))))
          (c-kont-batch-ctx-destroy bctx)
          (c-kont-engine-destroy eng)
          (check (emmu-arena-live-blocks arena) => 0)
          (emmu-arena-destroy! arena)
          (c-kont-model-destroy m))))

    (test-case "Closed-loop hysteresis DAG regime controller suppresses single-wave flap and hot-swaps in O(1)"
      (let* ((m     (c-kont-model-create 2 128 4 2 256 64 8 8804))
             (arena (emmu-arena-create 32 (c-kont-model-kv-block-bytes m)))
             (eng   (c-kont-engine-create "cpu" m arena 4 32)))
        (reset-server-dag-controller!)
        ;; Initial install on 'mixed (generates generation 1 -> hotswaps=1)
        (check (sync-engine-dag-regime! eng m #t 'mixed 16 2) => #t)
        (let ((d0 (current-server-lowered-dag)))
          (check (lowered-dag-regime d0) => 'mixed)
          (check (lowered-dag-metal-multi-proj-max-b d0) => 48)
          ;; Steady-state wave: 0 hot-swaps
          (check (sync-engine-dag-regime! eng m #t 'mixed 16 2) => #f)
          ;; Single-wave decode glitch followed by mixed: MUST NOT flap!
          (check (sync-engine-dag-regime! eng m #t 'decode 16 2) => #f)
          (check (sync-engine-dag-regime! eng m #t 'mixed 16 2) => #f)
          (check (lowered-dag-regime (current-server-lowered-dag)) => 'mixed)
          (check (server-dag-hotswap-count) => 1)
          ;; 2 consecutive decode waves -> O(1) topology-reusing atomic hot-swap!
          (check (sync-engine-dag-regime! eng m #t 'decode 16 2) => #f)
          (check (sync-engine-dag-regime! eng m #t 'decode 16 2) => #t)
          (let ((d-dec (current-server-lowered-dag)))
            (check (lowered-dag-regime d-dec) => 'decode)
            (check (lowered-dag-metal-multi-proj-max-b d-dec) => 32)
            (check (eq? (lowered-dag-nodes d0) (lowered-dag-nodes d-dec)) => #t)
            (check (= (bitwise-and (lowered-dag-flags d-dec) +dag-cuda-splitk-gqa+)
                      +dag-cuda-splitk-gqa+) => #t)
            (check (= (bitwise-and (lowered-dag-flags d-dec) +dag-metal-fast-b1-decode+) 0) => #t))
          ;; 2 consecutive prefill waves -> O(1) hot-swap disables Split-8 GQA & widens multi-proj!
          (check (sync-engine-dag-regime! eng m #t 'prefill 16 2) => #f)
          (check (sync-engine-dag-regime! eng m #t 'prefill 16 2) => #t)
          (let* ((d-pre (current-server-lowered-dag))
                 (hp    (scheme-dag-health-payload eng)))
            (check (lowered-dag-regime d-pre) => 'prefill)
            (check (lowered-dag-metal-multi-proj-max-b d-pre) => 64)
            (check (lowered-dag-metal-fused-swiglu-max-b d-pre) => 32)
            (check (= (bitwise-and (lowered-dag-flags d-pre) +dag-cuda-splitk-gqa+) 0) => #t)
            (check (eq? (lowered-dag-nodes d0) (lowered-dag-nodes d-pre)) => #t)
            (check (hash-ref hp "hotswaps") => 3)
            (check (>= (hash-ref hp "o1_repairs") 2) => #t)
            (check (hash-ref hp "cuda_splitk_gqa") => #f)))
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! arena)
        (c-kont-model-destroy m)))

    (test-case "Live Gambit-SMP smp-parallel-stage-step-bitsets! matches serial 100% bit-exact and catches UNSAT"
      (let* ((V 4096)
             (R 8)
             (base-bss (make-vector R #f))
             (step-bss (make-vector R #f))
             (jobs (make-vector R #f))
             (out-bs1 (make-vector R #f))
             (out-pop1 (make-s32vector R -1))
             (out-bs4 (make-vector R #f))
             (out-pop4 (make-s32vector R -1))
             (waves0 (smp-parallel-bitset-waves-count)))
        (let init ((i 0))
          (when (fx< i R)
            (cond
              ((fx= i 0)
               ;; Unconstrained slot
               (vector-set! jobs i #f))
              ((fx= i 7)
               ;; Empty bitset -> fail-closed UNSAT (`popcount == 0`)
               (let ((bs (emmu-bitset-create V)))
                 (emmu-bitset-clear-all! bs)
                 (vector-set! base-bss i bs)
                 (vector-set! jobs i (vector #f -1 bs #f))))
              (else
               (let ((bs (emmu-bitset-create V))
                     (sbs (emmu-bitset-create V)))
                 (emmu-bitset-set-all! bs)
                 (let blp ((k 0))
                   (when (fx< k (fx* (fx+ i 1) 17))
                     (emmu-bitset-ban! bs (fxmodulo (fx* (fx+ i 3) (fx+ k 11)) V))
                     (blp (fx+ k 1))))
                 (vector-set! base-bss i bs)
                 (vector-set! step-bss i sbs)
                 (vector-set! jobs i (vector #f -1 bs sbs)))))
            (init (fx+ i 1))))
        (let ((w1 (smp-parallel-stage-step-bitsets! jobs out-bs1 out-pop1 V #f 4 1))
              (w4 (smp-parallel-stage-step-bitsets! jobs out-bs4 out-pop4 V #f 4 4)))
          (check w1 => 1)
          (check w4 => 4)
          (check (fx> (smp-parallel-bitset-waves-count) waves0) => #t)
          (check (s32vector-ref out-pop1 0) => -1)
          (check (s32vector-ref out-pop4 0) => -1)
          (check (s32vector-ref out-pop1 7) => 0)
          (check (s32vector-ref out-pop4 7) => 0)
          (let cmp ((i 0))
            (when (fx< i R)
              (check (s32vector-ref out-pop1 i) => (s32vector-ref out-pop4 i))
              (cmp (fx+ i 1)))))
        (let cleanup ((i 0))
          (when (fx< i R)
            (when (vector-ref base-bss i) (emmu-bitset-destroy! (vector-ref base-bss i)))
            (when (vector-ref step-bss i) (emmu-bitset-destroy! (vector-ref step-bss i)))
            (cleanup (fx+ i 1))))))))
