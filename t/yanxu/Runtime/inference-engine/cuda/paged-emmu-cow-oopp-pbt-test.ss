;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Physical `EMMU-KV` Paged COW Block Table
;;; (`block_size = 16`), Direct `(emmu-kv +dual-view-isolation)` -> `8-Warp
;;; float4 OOPP` Block-Sparse Mask Bridge, & Multi-Session Paged GPU-DSL AST
;;; (`t/yanxu/Runtime/inference-engine/cuda/paged-emmu-cow-oopp-pbt-test.ss`).

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/dual-view-mask
                   emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/paged-emmu-batch-ops
                   pg-ast.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/grouped-moe-ops
                   gm-ast.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/q80-m8-batch-ops
                   m8-ast.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/paged-emmu-kv
                   pg-kv.))

(export paged-emmu-cow-oopp-pbt-test)

(def (%lcg s) (bitwise-and (+ (* s 1103515245) 12345) #x3FFFFFFF))
(def (%str-has? hay ndl)
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def paged-emmu-cow-oopp-pbt-test
  (test-suite "Physical EMMU-KV Paged COW & Block-Sparse 8-Warp OOPP PBT"

    (test-case "GPU-DSL AST renders all 4 Audit0ULP-clean paged multi-session kernels with zero SKU hardcoding"
      (let ((src (pg-ast.render-cuda-paged-emmu-batch-ops-source)))
        (check (string? src) => #t)
        (check (> (string-length src) 4000) => #t)
        (check (%str-has? src "kont_cuda_gdn_conv1d_silu_multisess_f32") => #t)
        (check (%str-has? src "kont_cuda_gdn_state_multisess_f32") => #t)
        (check (%str-has? src "kont_cuda_qkv_prep_paged_multisess_f32") => #t)
        (check (%str-has? src "kont_cuda_oopp_paged_multisess_q8_1_f32") => #t)
        ;; 8-warp cooperative float4 & block-table + bmask skipping present
        (check (%str-has? src "osh[2048]") => #t)
        (check (%str-has? src "BlockTable") => #t)
        (check (%str-has? src "Bmask") => #t)
        ;; Zero forbidden terms / zero SKU hardcoding
        (check (%str-has? src "FlashAttention") => #f)
        (check (%str-has? src "GraphKV") => #f)
        (check (%str-has? src "sm_89") => #f)
        (check (%str-has? src "RTX") => #f))
      (let ((gsrc (gm-ast.render-cuda-grouped-moe-ops-source)))
        (check (string? gsrc) => #t)
        (check (%str-has? gsrc "kont_cuda_moe_group_experts_f32") => #t)
        (check (%str-has? gsrc "kont_cuda_moe_grouped_q4k_swiglu_f32") => #t)
        (check (%str-has? gsrc "kont_cuda_moe_grouped_q5k_down_f32") => #t)
        (check (%str-has? gsrc "kont_cuda_moe_reduce_topk_add_f32") => #t)
        (check (%str-has? gsrc "FlashAttention") => #f))
      (let ((m8src (m8-ast.render-cuda-q80-m8-batch-ops-source)))
        (check (string? m8src) => #t)
        (check (%str-has? m8src "kont_cuda_q8_0_fused4_m8_f32") => #t)
        (check (%str-has? m8src "kont_cuda_dp4a_gemm_q8_0_m8_f32") => #t)
        (check (%str-has? m8src "kont_cuda_router_logits_m8_f32") => #t)
        (check (%str-has? m8src "q8sh[640]") => #t)
        (check (%str-has? m8src "FlashAttention") => #f)))

    (test-case "Aligned shared prefix fork across B=8 sessions copies 0 KV bytes & achieves >= 4.0x compression"
      (let* ((pool (pg-kv.cuda-paged-pool-create! #f total-pages: 256 max-blks: 128 n-attn-layers: 10 kvdim: 512))
             (pfx  (pg-kv.cuda-paged-seq-create! pool seq-id: 0 tenant-id: 0)))
        ;; Populate aligned 512-token shared prefix (32 pages of 16 tokens)
        (let lp ((i 0))
          (when (fx< i 512)
            (pg-kv.cuda-paged-seq-append-token-slot! pfx)
            (lp (fx+ i 1))))
        (check (pg-kv.cuda-paged-seq-n-blks pfx) => 32)
        (check (pg-kv.cuda-paged-pool-live-pages pool) => 32)
        (check (pg-kv.cuda-paged-pool-conserved? pool) => #t)
        ;; Fork B=8 concurrent sessions from shared prefix + append 64 private decode tokens each (4 private pages each)
        (let ((children (let lp ((b 0) (acc '()))
                          (if (fx>= b 8) (reverse acc)
                            (let ((c (pg-kv.cuda-paged-seq-cow-fork! pfx seq-id: (fx+ b 1) tenant-id: b gdn-slot: b)))
                              (check (pg-kv.cuda-paged-seq? c) => #t)
                              (let dlp ((k 0))
                                (when (fx< k 64)
                                  (pg-kv.cuda-paged-seq-append-token-slot! c)
                                  (dlp (fx+ k 1))))
                              (lp (fx+ b 1) (cons c acc)))))))
          ;; 32 shared prefix pages + 8 * 4 private pages = 64 physical pages vs 8 * 36 = 288 flat pages (4.50x!)
          (check (pg-kv.cuda-paged-pool-live-pages pool) => 64)
          (check (pg-kv.cuda-paged-kv-pool-cow-boundary-splits pool) => 0)
          (check (pg-kv.cuda-paged-kv-pool-kv-blit-bytes-copied pool) => 0)
          (check (pg-kv.cuda-paged-kv-pool-zero-copy-prefix-shares pool) => 8)
          (check (> (pg-kv.cuda-paged-kv-pool-kv-blit-bytes-saved pool) 160000000) => #t)
          (check (>= (/ (* 8.0 36.0) (exact->inexact (pg-kv.cuda-paged-pool-live-pages pool))) 4.0) => #t)
          ;; Release all children & parent -> 100% page reclamation (0 leaks!)
          (for-each pg-kv.cuda-paged-seq-release! children)
          (check (pg-kv.cuda-paged-pool-live-pages pool) => 32)
          (pg-kv.cuda-paged-seq-release! pfx)
          (check (pg-kv.cuda-paged-pool-live-pages pool) => 0)
          (check (pg-kv.cuda-paged-pool-free-pages pool) => 256)
          (check (pg-kv.cuda-paged-pool-conserved? pool) => #t))))

    (test-case "Unaligned prefix (520 tokens) triggers true single-page COW boundary split without mutating shared page"
      (let* ((pool (pg-kv.cuda-paged-pool-create! #f total-pages: 128 max-blks: 64))
             (pfx  (pg-kv.cuda-paged-seq-create! pool seq-id: 0)))
        (let lp ((i 0))
          (when (fx< i 520)
            (pg-kv.cuda-paged-seq-append-token-slot! pfx)
            (lp (fx+ i 1))))
        ;; 32 full pages + 1 partial boundary page (lb=32) = 33 pages
        (check (pg-kv.cuda-paged-seq-n-blks pfx) => 33)
        (let* ((orig-b32 (s32vector-ref (pg-kv.cuda-paged-seq-block-table pfx) 32))
               (c1 (pg-kv.cuda-paged-seq-cow-fork! pfx seq-id: 1))
               (c2 (pg-kv.cuda-paged-seq-cow-fork! pfx seq-id: 2)))
          ;; Before write, both share orig-b32 (refcount = 3)
          (check (s32vector-ref (pg-kv.cuda-paged-kv-pool-refcounts pool) orig-b32) => 3)
          ;; Write token 520 on c1 -> splits ONLY lb=32, leaving lb=0..31 shared!
          (pg-kv.cuda-paged-seq-append-token-slot! c1)
          (let ((c1-b32 (s32vector-ref (pg-kv.cuda-paged-seq-block-table c1) 32)))
            (check (not (fx= c1-b32 orig-b32)) => #t)
            (check (s32vector-ref (pg-kv.cuda-paged-seq-block-table c1) 31)
                   => (s32vector-ref (pg-kv.cuda-paged-seq-block-table pfx) 31))
            (check (s32vector-ref (pg-kv.cuda-paged-kv-pool-refcounts pool) orig-b32) => 2)
            (check (s32vector-ref (pg-kv.cuda-paged-kv-pool-refcounts pool) c1-b32) => 1)
            (check (pg-kv.cuda-paged-kv-pool-cow-boundary-splits pool) => 1)
            ;; Subsequent write on c1 token 521 reuses c1-b32 in-place (no second split!)
            (pg-kv.cuda-paged-seq-append-token-slot! c1)
            (check (pg-kv.cuda-paged-kv-pool-cow-boundary-splits pool) => 1))
          (pg-kv.cuda-paged-seq-release! c1)
          (pg-kv.cuda-paged-seq-release! c2)
          (pg-kv.cuda-paged-seq-release! pfx)
          (check (pg-kv.cuda-paged-pool-live-pages pool) => 0)
          (check (pg-kv.cuda-paged-pool-conserved? pool) => #t))))

    (test-case "Randomized 250-op COW fork/write/release stress preserves exact page conservation"
      (let* ((pool (pg-kv.cuda-paged-pool-create! #f total-pages: 256 max-blks: 32))
             (seqs (make-vector 8 #f)))
        (let lp ((step 0) (seed 424242))
          (when (fx< step 250)
            (let* ((s1 (%lcg seed)) (op (modulo s1 4))
                   (s2 (%lcg s1))   (slot (modulo s2 8))
                   (cur (vector-ref seqs slot)))
              (cond
                ((and (fx= op 0) (not cur))
                 (vector-set! seqs slot (pg-kv.cuda-paged-seq-create! pool seq-id: slot)))
                ((and (fx= op 1) cur (fx< (pg-kv.cuda-paged-seq-seq-len cur) 128))
                 (when (fx> (pg-kv.cuda-paged-pool-free-pages pool) 4)
                   (pg-kv.cuda-paged-seq-append-token-slot! cur)))
                ((and (fx= op 2) cur)
                 (let ((dst (modulo (fx+ slot 3) 8)))
                   (when (and (not (vector-ref seqs dst)) (fx> (pg-kv.cuda-paged-pool-free-pages pool) 8))
                     (vector-set! seqs dst (pg-kv.cuda-paged-seq-cow-fork! cur seq-id: dst)))))
                ((and (fx= op 3) cur)
                 (pg-kv.cuda-paged-seq-release! cur)
                 (vector-set! seqs slot #f)))
              (check (pg-kv.cuda-paged-pool-conserved? pool) => #t)
              (lp (fx+ step 1) s2))))
        (let lp ((i 0))
          (when (fx< i 8)
            (when (vector-ref seqs i) (pg-kv.cuda-paged-seq-release! (vector-ref seqs i)))
            (lp (fx+ i 1))))
        (check (pg-kv.cuda-paged-pool-live-pages pool) => 0)
        (check (pg-kv.cuda-paged-pool-free-pages pool) => 256)))

    (test-case "Direct (emmu-kv +dual-view-isolation) retraction -> GPU OOPP Bmask O(1) skip & audit restoration + DRed firewall"
      (let* ((pool (pg-kv.cuda-paged-pool-create! #f total-pages: 64 max-blks: 32))
             (seq  (pg-kv.cuda-paged-seq-create! pool seq-id: 1 tenant-id: 7))
             ;; 32-tok shared prefix (pages 0..1) + four 32-tok fact blocks (pages 2..3, 4..5, 6..7, 8..9) = 160 toks (10 pages)
             (lay  (emuu-kv.create-layout 32 '(32 32 32 32))))
        (let lp ((i 0)) (when (fx< i 160) (pg-kv.cuda-paged-seq-append-token-slot! seq) (lp (fx+ i 1))))
        ;; Initially all 10 pages active
        (let-values (((act skp) (pg-kv.cuda-paged-seq-sync-emmu-layout! seq lay 160)))
          (check act => 10) (check skp => 0))
        ;; Retract fact blocks 1 (toks 64..95 -> pages 4..5) and 2 (toks 96..127 -> pages 6..7)
        (emuu-kv.retract-block! lay 1)
        (emuu-kv.retract-block! lay 2)
        (let-values (((act skp) (pg-kv.cuda-paged-seq-sync-emmu-layout! seq lay 160)))
          (check act => 6) (check skp => 4)
          (check (s32vector-ref (pg-kv.cuda-paged-seq-bmask seq) 0) => 1)
          (check (s32vector-ref (pg-kv.cuda-paged-seq-bmask seq) 4) => 0)
          (check (s32vector-ref (pg-kv.cuda-paged-seq-bmask seq) 5) => 0)
          (check (s32vector-ref (pg-kv.cuda-paged-seq-bmask seq) 6) => 0)
          (check (s32vector-ref (pg-kv.cuda-paged-seq-bmask seq) 7) => 0)
          (check (s32vector-ref (pg-kv.cuda-paged-seq-bmask seq) 8) => 1))
        ;; Toggle audit-view? #t -> instant 0-ULP restoration of all 10 pages!
        (emuu-kv.set-audit-view! lay #t)
        (let-values (((act skp) (pg-kv.cuda-paged-seq-sync-emmu-layout! seq lay 160)))
          (check act => 10) (check skp => 0))
        ;; DRed epoch bump rejects stale prefix forks immediately
        (pg-kv.cuda-paged-pool-invalidate-dred! pool)
        (check (pg-kv.cuda-paged-seq-cow-fork! seq seq-id: 2) => #f)
        (check (pg-kv.cuda-paged-kv-pool-dred-epoch-rejects pool) => 1)
        (pg-kv.cuda-paged-seq-release! seq)
        (check (pg-kv.cuda-paged-pool-conserved? pool) => #t)))))
