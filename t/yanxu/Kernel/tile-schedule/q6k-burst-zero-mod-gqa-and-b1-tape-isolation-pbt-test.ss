;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for:
;;;   1. Contiguous 16B Quarter-Superblock Q6_K BK=128 & Vectorized BK=64 Dequant
;;;      across all 5 backend lowerings (Metal, CUDA, ROCm, Ascend, Vulkan).
;;;   2. Zero-Modulo Incremental Ring-Buffer Step & Sub-64-Reg GQA Attention ASTs.
;;;   3. Selective B=1 Tape Cache Isolation (`graph-tape-invalidate-b1-tapes!`).

(import :std/test
        (only-in :clan/poo/object .call .@)
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/batch-embed-attn
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/wavefront/graph-tape-core
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder)

(export q6k-burst-zero-mod-gqa-and-b1-tape-isolation-pbt-test)

(def (str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (fx= nlen 0) #t
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nlen) hlen) #f)
          ((string=? (substring hay i (fx+ i nlen)) needle) #t)
          (else (lp (fx+ i 1))))))))

(def q6k-burst-zero-mod-gqa-and-b1-tape-isolation-pbt-test
  (test-suite "Q6_K Contiguous Burst, Zero-Modulo GQA, and Selective B=1 Tape Isolation PBT"

    (test-case "1. Q6_K BK=128 contiguous 16B quarter-superblock bijection & scale/qh equivalence"
      (let ((seen (make-vector 128 #f)))
        (do ((wq 0 (fx+ wq 1))) ((fx>= wq 4))
          (do ((j 0 (fx+ j 1))) ((fx>= j 16))
            (do ((nib 0 (fx+ nib 1))) ((fx>= nib 2))
              (let ((e (fx+ (fx* nib 64) (fx+ (fx* wq 16) j))))
                (check (and (fx>= e 0) (fx< e 128)) => #t)
                (check (vector-ref seen e) => #f)
                (vector-set! seen e #t)
                ;; Exact subblock scale index = wq + 4*nib
                (check (fxquotient e 16) => (fx+ wq (fx* nib 4)))
                ;; Exact qh byte offset and 2-bit shift
                (check (fxmodulo e 32) => (fx+ (fx* (fxand wq 1) 16) j))
                (check (fx* (fxquotient e 32) 2) => (fx+ (fx* (fxquotient wq 2) 2) (fx* nib 4)))))))
        (do ((e 0 (fx+ e 1))) ((fx>= e 128))
          (check (vector-ref seen e) => #t))))

    (test-case "2. 5-backend Q6_K BK=128 lowering emits 2 scales + packed_ushort4 on Metal and stays portable"
      (let* ((op (let lp ((xs +paired-k-verify-op-catalog+))
                   (cond
                     ((null? xs) (error "missing bk128 q6_k op"))
                     ((string=? (.@ (car xs) pso-name) "mg_lmhead_pk_v8_f16_q6_k_bk128") (car xs))
                     (else (lp (cdr xs)))))))
        ;; Metal uses native packed_ushort4 + only 2 scales (hsc_lo / hsc_hi, ZERO hsc2..hsc7)
        (let* ((msl-ast (.call op .emit-ast MetalTileLowering.))
               (msl-src (c-tree->string (tile-kernel-ast->c-tree "metal" msl-ast))))
          (check (str-contains? msl-src "packed_ushort4") => #t)
          (check (str-contains? msl-src "hsc_lo") => #t)
          (check (str-contains? msl-src "hsc_hi") => #t)
          (check (str-contains? msl-src "hsc2") => #f)
          (check (str-contains? msl-src "hsc7") => #f))
        ;; Non-Metal backends lower cleanly without raw Metal packed_ushort4 token
        (for-each
          (lambda (pr)
            (let* ((L   (car pr))
                   (bid (cdr pr))
                   (ast (.call op .emit-ast L))
                   (src (c-tree->string (tile-kernel-ast->c-tree bid ast))))
              (check (str-contains? src "hsc_lo") => #t)
              (check (str-contains? src "packed_ushort4") => #f)))
          (list (cons CudaTileLowering. "cuda")
                (cons RocmTileLowering. "rocm")
                (cons AscendTileLowering. "ascend")
                (cons VulkanTileLowering. "vulkan")))))

    (test-case "3. Zero-modulo GQA ring-step equivalence & sub-64-reg D=128/256/512 MSL verification"
      (for-each
        (lambda (cap)
          (do ((t0 0 (fx+ t0 73))) ((fx>= t0 2800))
            (do ((sg 0 (fx+ sg 1))) ((fx>= sg 8))
              (let ((slot (fxmodulo (fx+ t0 sg) cap)))
                (do ((step 0 (fx+ step 1))) ((fx>= step 64))
                  (check slot => (fxmodulo (fx+ t0 (fx+ sg (fx* step 8))) cap))
                  (set! slot (fx+ slot 8))
                  (when (fx>= slot cap) (set! slot (fx- slot cap))))))))
        '(8 16 128 1024 2048))
      (let* ((ast (emit-batch-embed-attn-ast))
             (gqa-src
               (let lp ((xs ast) (acc ""))
                 (if (null? xs) acc
                   (let ((f (car xs)))
                     (if (and (pair? f) (eq? (car f) 'kernel)
                              (memq (cadr f) '(mg_gqa_attn_d128_b mg_gqa_attn_d256_b mg_gqa_attn_d512_b)))
                       (lp (cdr xs) (string-append acc (c-tree->string (tile-kernel-ast->c-tree "metal" f))))
                       (lp (cdr xs) acc)))))))
        (check (str-contains? gqa-src "float4 q0") => #t)
        (check (str-contains? gqa-src "pref_end") => #t)
        (check (str-contains? gqa-src "slot -= kv_cap") => #t)
        (check (str-contains? gqa-src "float4 v0") => #t)))

    (test-case "4. Selective B=1 tape invalidation preserves 100% of B>=2 entries and evicts all B=1"
      (let* ((enc (new-graph-tape-encoder
                    4
                    (lambda (_i _mv) (void))
                    (lambda (_lib _nm _sk _ht _tt _hb _b64) 0)
                    (lambda (_u8 _nd _sr) 0)
                    (lambda () (values #f #f))))
             (ht  (graph-tape-encoder-tape-cache enc))
             (mk-tpl (lambda (b)
                       (let ((u (make-u8vector 256 0)))
                         (graph-tape-dag-freeze! enc u 1 (lambda (_t _k) #f))
                         (make-compiled-tape-template u 1 (u32vector) (u32vector) (u32vector) b 0 0 -1 0 0))))
             (k-b1-dy (list 'dyadic 0 4 1 #t 0 -1 0 0 0 0 0 0 -1 #f #f #f #f 0))
             (k-b1-ex (list 'exact  0 4 1 #t 0 -1 0 0 0 0 0 0 -1 #f #f #f #f 0))
             (k-b4-dy (list 'dyadic 0 4 4 #t 0 -1 0 0 0 0 0 0 -1 #f #f #f #f 0))
             (k-b8-dy (list 'dyadic 0 4 8 #t 0 -1 0 0 0 0 0 0 -1 #f #f #f #f 0))
             (t1d (mk-tpl 1))
             (t1e (mk-tpl 1))
             (t4d (mk-tpl 4))
             (t8d (mk-tpl 8)))
        (hash-put! ht k-b1-dy t1d)
        (hash-put! ht k-b1-ex t1e)
        (hash-put! ht k-b4-dy t4d)
        (hash-put! ht k-b8-dy t8d)
        (check (hash-length ht) => 4)
        (graph-tape-invalidate-b1-tapes! enc)
        (check (hash-length ht) => 2)
        (check (hash-key? ht k-b1-dy) => #f)
        (check (hash-key? ht k-b1-ex) => #f)
        (check (hash-key? ht k-b4-dy) => #t)
        (check (hash-key? ht k-b8-dy) => #t)
        (check (not (graph-tape-dag-lookup (compiled-tape-template-tape-u8 t1d))) => #t)
        (check (not (graph-tape-dag-lookup (compiled-tape-template-tape-u8 t1e))) => #t)
        (check (not (not (graph-tape-dag-lookup (compiled-tape-template-tape-u8 t4d)))) => #t)
        (check (not (not (graph-tape-dag-lookup (compiled-tape-template-tape-u8 t8d)))) => #t)))))
