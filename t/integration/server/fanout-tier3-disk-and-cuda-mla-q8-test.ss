;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: Frontier MXFP4/FP8-2D Loader Security,
;;; Block-Aligned FIPS 180-4 SHA-256 Parity, Persistent-Pool Actor-Fanout Tier-3
;;; Parallel Persist/Hydrate (Zero-Leak Speculative Cutoff + O_NOFOLLOW), and
;;; Scheme Compute DAG Bits 25--26 (CUDA Split-8 Flash-MLA & Q8_0 GDN State).

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/test
        :std/os/pid
        :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
        :tao3k/kontinuum/models/oracles/frontier-tiered-and-cuda-oracles
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store)

(export fanout-tier3-disk-and-cuda-mla-q8-test)

(def (%u8vec=? (a : :u8vector) (b : :u8vector))
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0))
           (cond
             ((fx>= i n) #t)
             ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
             (else #f))))))

(def (%bytes->hex64 (u : :u8vector) (off : :fixnum))
  (let ((hex "0123456789abcdef")
        (out (make-string 64)))
    (let lp ((i 0))
      (when (fx< i 32)
        (let ((v (u8vector-ref u (fx+ off i))))
          (string-set! out (fx* i 2) (string-ref hex (fxarithmetic-shift-right v 4)))
          (string-set! out (fx+ (fx* i 2) 1) (string-ref hex (fxand v 15))))
        (lp (fx+ i 1))))
    out))

(def fanout-tier3-disk-and-cuda-mla-q8-test
  (test-suite "Frontier MXFP4/FP8-2D Safety, Actor-Fanout Tier-3 SHA-256 Disk KV & CUDA DAG Bits 25-26"
    (test-case "Scheme Compute DAG bits 25 (Split-8 Flash-MLA) & 26 (FastCommodity Q8_0 GDN) custody and FNV-64 parity"
      (let* ((d-audit (compile-scheme-dag 'cuda-sm90 #t 16 1 'decode 'mla-moe 4 #f '()))
             (d-pref  (compile-scheme-dag 'cuda-sm90 #t 16 1 'prefill 'mla-moe 4 #f '()))
             (d-fast  (compile-scheme-dag 'cuda-sm90 #f 16 1 'decode 'hybrid-ssm-moe 4 #f
                                          '((cuda-gdn-state-q8? . #t))))
             (f-audit (lowered-dag-flags d-audit))
             (f-pref  (lowered-dag-flags d-pref))
             (f-fast  (lowered-dag-flags d-fast)))
        (check (validate-lowered-dag d-audit #t) => 'ok)
        (check (validate-lowered-dag d-pref  #t) => 'ok)
        (check (validate-lowered-dag d-fast  #f) => 'ok)
        ;; Bit 25 enabled on decode/mixed Audit0ULP, cleared by default on prefill
        (check (not (= (bitwise-and f-audit +dag-cuda-splitk-mla+) 0)) => #t)
        (check (= (bitwise-and f-pref +dag-cuda-splitk-mla+) 0) => #t)
        ;; Bit 26 enabled on FastCommodity when requested, strictly forbidden under Audit0ULP
        (check (= (bitwise-and f-audit +dag-cuda-gdn-state-q8+) 0) => #t)
        (check (not (= (bitwise-and f-fast +dag-cuda-gdn-state-q8+) 0)) => #t)
        (check (oracle-cuda-gdn-q8-allowed? f-fast #f +dag-require-0ulp+ +dag-cuda-gdn-state-q8+) => #t)
        (check (oracle-cuda-gdn-q8-allowed? f-fast #t +dag-require-0ulp+ +dag-cuda-gdn-state-q8+) => #f)
        (let* ((bad-flags (bitwise-ior f-audit +dag-cuda-gdn-state-q8+))
               (bad-dig   (scheme-dag-digest-fnv64
                            bad-flags
                            (lowered-dag-cpu-gqa-min-ops d-audit)
                            (lowered-dag-cpu-mla-min-ops d-audit)
                            (lowered-dag-cpu-ssm-min-ops d-audit)
                            (lowered-dag-metal-moe-4sg-min-batch d-audit)
                            (lowered-dag-metal-moe-4sg-min-dim d-audit)
                            (lowered-dag-metal-moe-rms-min-batch d-audit)
                            (lowered-dag-metal-fused-swiglu-max-b d-audit)
                            (lowered-dag-metal-multi-proj-max-b d-audit)
                            (lowered-dag-cuda-graph-max-batch d-audit)))
               (bad-dag   (make-lowered-dag
                            bad-dig bad-flags
                            (lowered-dag-cpu-gqa-min-ops d-audit)
                            (lowered-dag-cpu-mla-min-ops d-audit)
                            (lowered-dag-cpu-ssm-min-ops d-audit)
                            (lowered-dag-metal-moe-4sg-min-batch d-audit)
                            (lowered-dag-metal-moe-4sg-min-dim d-audit)
                            (lowered-dag-metal-moe-rms-min-batch d-audit)
                            (lowered-dag-metal-fused-swiglu-max-b d-audit)
                            (lowered-dag-metal-multi-proj-max-b d-audit)
                            (lowered-dag-cuda-graph-max-batch d-audit)
                            2 'cuda-sm90 'hybrid-ssm-moe 'decode #t
                            (lowered-dag-unfused-nodes d-audit)
                            (lowered-dag-fused-nodes d-audit)
                            (lowered-dag-saved-dispatches d-audit)
                            (lowered-dag-nodes d-audit))))
          (check (validate-lowered-dag bad-dag #t) => 'audit-forbids-fast-only-flag))
        ;; Scheme == C11 FNV-64 canonical digest parity
        (check (lowered-dag-digest d-fast)
               => (dag-desc-compute-digest-fields
                    f-fast
                    (lowered-dag-cpu-gqa-min-ops d-fast)
                    (lowered-dag-cpu-mla-min-ops d-fast)
                    (lowered-dag-cpu-ssm-min-ops d-fast)
                    (lowered-dag-metal-moe-4sg-min-batch d-fast)
                    (lowered-dag-metal-moe-4sg-min-dim d-fast)
                    (lowered-dag-metal-moe-rms-min-batch d-fast)
                    (lowered-dag-metal-fused-swiglu-max-b d-fast)
                    (lowered-dag-metal-multi-proj-max-b d-fast)
                    (lowered-dag-cuda-graph-max-batch d-fast)))))

    (test-case "Fast C11 block-aligned FIPS 180-4 SHA-256 == pure-Scheme oracle across chunk boundaries"
      (for-each
        (lambda (n)
          (let ((buf (make-u8vector n 0))
                (c-out (make-u8vector 32 0)))
            (let lp ((i 0))
              (when (fx< i n)
                (u8vector-set! buf i (modulo (+ (* i 37) 13) 256))
                (lp (fx+ i 1))))
            (check (sha256-hash-u8! buf n c-out) => 1)
            (check (%u8vec=? c-out (oracle-sha256-u8vector buf n)) => #t)))
        '(0 1 3 55 56 63 64 65 127 128 129 257)))

    (test-case "Frontier MXFP4 paired spans & FP8 2D weight_block_size C11 == Scheme oracle"
      (let ((out (make-u32vector 2 0)))
        (check (container-check-fp8-block-size "{\"weight_block_size\":[128,64]}" out) => 1)
        (check (u32vector-ref out 0) => 128)
        (check (u32vector-ref out 1) => 64)
        (check (oracle-parse-fp8-block-size "{\"weight_block_size\":[128,64]}") => '(128 . 64))
        (check (container-check-fp8-block-size "{\"weight_block_size\":[-1,64]}" out) => 0)
        (check (oracle-parse-fp8-block-size "{\"weight_block_size\":[-1,64]}") => #f)
        (check (container-check-mxfp4-pair 0 128 128 0 8 8 4 64) => 1)
        (check (container-check-mxfp4-pair 128 0 256 0 8 8 4 64) => 0)
        (check (container-check-mxfp4-pair 64 192 128 0 8 8 4 64) => 0)))

    (test-case "Persistent-pool Actor-Fanout Tier-3 persist/hydrate W=1==W=4, corruption zero-leak & symlink O_NOFOLLOW"
      (let* ((pid (getpid))
             (dir (string-append "/tmp/kont-fanout-tier3-unit-" (number->string pid)))
             (bpb 4096)
             (tpb 16)
             (n-blks 16)
             (n-toks (* n-blks tpb))
             (toks (make-u32vector n-toks 0))
             (arena (emmu-arena-create 64 bpb))
             (ds (emmu-disk-store-create dir (* 8 1024 1024) bpb tpb 6 0 0))
             (seq (emmu-seq-create arena 32)))
        (let lp ((i 0))
          (when (fx< i n-toks)
            (u32vector-set! toks i (+ 500 i))
            (lp (fx+ i 1))))
        (let lp ((b 0))
          (when (fx< b n-blks)
            (check (>= (emmu-seq-append-new-block! seq) 0) => #t)
            (lp (fx+ b 1))))
        (let ((pw0 (fanout-disk-persist-waves-count))
              (hw0 (fanout-disk-hydrate-waves-count)))
          ;; Parallel persist (W=4) writes all 16 blocks cleanly
          (check (fanout-disk-persist-prefix! ds seq toks n-toks "unit-audit|v1" 4 4) => n-blks)
          (check (fx> (fanout-disk-persist-waves-count) pw0) => #t)
          ;; Dedup second persist writes 0 new blocks
          (check (fanout-disk-persist-prefix! ds seq toks n-toks "unit-audit|v1" 4 4) => 0)
          ;; Serial W=1 vs Parallel W=4 hydrate parity
          (let-values (((s1 l1) (fanout-disk-hydrate-prefix! ds arena 32 toks n-toks "unit-audit|v1" 4 1))
                       ((s4 l4) (fanout-disk-hydrate-prefix! ds arena 32 toks n-toks "unit-audit|v1" 4 4)))
            (check l1 => n-blks)
            (check l4 => n-blks)
            (check (fx> (fanout-disk-hydrate-waves-count) hw0) => #t)
            (emmu-seq-release-all! s1)
            (emmu-seq-release-all! s4)))

        ;; Corrupt block 5 reserved header byte -> parallel hydrate stops at prefix=5 & releases trailing 6..15 (0 leaks!)
        (let* ((keys (make-u8vector (* n-blks 32) 0))
               (_nk  (emmu-disk-store-derive-chain-keys! ds toks n-toks "unit-audit|v1" keys n-blks))
               (h5   (%bytes->hex64 keys (* 5 32)))
               (p5   (string-append dir "/" (substring h5 0 2) "/" h5 ".kslab"))
               (h7   (%bytes->hex64 keys (* 7 32)))
               (p7   (string-append dir "/" (substring h7 0 2) "/" h7 ".kslab")))
          ;; Rewrite block 5 with corrupted byte 28 (reserved header word = 1)
          (let ((raw (call-with-input-file p5
                       (lambda (ip)
                         (let ((v (make-u8vector (+ 64 bpb) 0)))
                           (read-subu8vector v 0 (+ 64 bpb) ip)
                           v)))))
            (u8vector-set! raw 28 1)
            (call-with-output-file p5
              (lambda (op) (write-subu8vector raw 0 (+ 64 bpb) op))))
          (let-values (((sc lc) (fanout-disk-hydrate-prefix! ds arena 32 toks n-toks "unit-audit|v1" 4 4)))
            (check lc => 5)
            (emmu-seq-release-all! sc))
          ;; Replace block 7 with symlink -> O_NOFOLLOW rejects with -2 & zero slab leak
          (delete-file p7)
          (create-symbolic-link "/etc/hosts" p7)
          (let ((cr0 (emmu-disk-store-corrupt-rejects ds)))
            (check (emmu-disk-store-load-block-keyed! ds arena keys (* 7 32)) => -2)
            (check (> (emmu-disk-store-corrupt-rejects ds) cr0) => #t)))

        (emmu-seq-release-all! seq)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-disk-store-destroy! ds)
        (emmu-arena-destroy! arena)
        (shutdown-default-actor-pool!)
        (shell-command (string-append "rm -rf '" dir "'"))))))
