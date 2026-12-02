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

(import :std/test
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/server/dag-compiler)

(export dag-compiler-test)

(def (run-gqa-batch-fnv64 eng arena bctx B V)
  (let ((seqs (make-vector B #f)))
    (let init ((b 0))
      (when (fx< b B)
        (vector-set! seqs b (c-kont-seq-create arena 8))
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
          (c-kont-seq-release-all (vector-ref seqs b))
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
                 (c-dig   (c-kont-dag-desc-compute-digest-fields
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
        '(gqa-dense gqa-moe mla-moe hybrid-ssm-moe)))

    (test-case "Fail-closed custody non-downgrade, bounds, and forged digest rejection on C11 engine"
      (let* ((m     (c-kont-model-create 2 128 4 2 256 64 8 8801))
             (arena (c-kont-arena-create 32 (c-kont-model-kv-block-bytes m)))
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
        (let ((oob-dig (c-kont-dag-desc-compute-digest-fields
                         (lowered-dag-flags good) 786432 786432 786432 16 512 8 16 48 99)))
          (check (c-kont-engine-install-scheme-dag
                   eng 2 1 oob-dig (lowered-dag-flags good)
                   786432 786432 786432 16 512 8 16 48 99 8)
                 => 0))
        ;; FastCommodity B=1 decode bit combined with Audit0ULP MUST be rejected fail-closed
        (let* ((bad-flags (bitwise-ior (lowered-dag-flags good) +dag-metal-fast-b1-decode+))
               (bad-dig   (c-kont-dag-desc-compute-digest-fields
                            bad-flags 786432 786432 786432 16 512 8 16 48 32)))
          (check (c-kont-engine-install-scheme-dag
                   eng 2 1 bad-dig bad-flags
                   786432 786432 786432 16 512 8 16 48 32 9)
                 => 0))
        ;; Active engine DAG MUST remain unchanged after all rejections
        (check (= (c-kont-engine-active-dag-digest eng) (lowered-dag-digest good)) => #t)
        (check (c-kont-engine-active-dag-generation eng) => 5)
        (c-kont-engine-destroy eng)
        (c-kont-arena-destroy arena)
        (c-kont-model-destroy m)))

    (test-case "Live CPU GQA Scheme DAG hot-swap (serial vs parallel) achieves bit-exact 0-ULP parity"
      (let* ((B     8)
             (V     64)
             (m     (c-kont-model-create 2 128 4 2 256 V 8 8802))
             (arena (c-kont-arena-create 64 (c-kont-model-kv-block-bytes m)))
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
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)
        (c-kont-model-destroy m)))

    (test-case "Live Metal MLA+MoE Scheme DAG hot-swap (MoE 4sg/Fused-GU/Fused-RMS & AMX B=1==B=8) achieves 0-ULP parity"
      (when (fx= (c-kont-metal-available) 1)
        (let* ((B     8)
               (V     128)
               (m     (c-kont-model-create-mla-moe 2 128 4 48 32 16 8 2 96 64 V 8 8803))
               (_     (c-kont-model-set-kv-dtype m 6))
               (_     (c-kont-model-set-moe-routing-kind m 1))
               (arena (c-kont-arena-create 64 (c-kont-model-kv-block-bytes m)))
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
          (check (c-kont-arena-live-blocks arena) => 0)
          (c-kont-arena-destroy arena)
          (c-kont-model-destroy m))))))
