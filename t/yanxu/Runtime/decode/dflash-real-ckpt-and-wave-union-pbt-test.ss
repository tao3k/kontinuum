;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Portability Suite for Real-Checkpoint `DFlash` (`M`-Tap, Universal
;;; `FR-Spec Q4_0_GPU`, Zero-Barrier Flash-Attention, `softcap` TopK Entropy),
;;; Wave-Union + Free-Ride Coalesced MoE (`B = 2..16`), Shortlist Byte-Cap Fix,
;;; Piecewise-Linear `tau(B)` Governor, and L1 Dynamic Config Validation.

(import :std/test
        (only-in :clan/poo/object .@ .o)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/dflash-block-diffusion-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/dflash-real-ckpt-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
        :tao3k/kontinuum/runtime/emmu-kv/shortlist
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-real-ckpt-loader
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp)

(export dflash-real-ckpt-and-wave-union-pbt-test)

(def +forbidden-vendor-syms+
  '(threadgroup simd_sum simd_shuffle_xor simd_shuffle_down simd_broadcast
    threadgroup_barrier simdgroup_float8x8 simdgroup_half8x8
    __syncthreads __shfl_xor_sync __shared__ __global__))

(def (%sexp-has-any? expr syms)
  (cond ((symbol? expr) (and (memq expr syms) #t))
        ((pair? expr)   (or (%sexp-has-any? (car expr) syms)
                            (%sexp-has-any? (cdr expr) syms)))
        ((vector? expr) (let lp ((i 0))
                          (and (< i (vector-length expr))
                               (or (%sexp-has-any? (vector-ref expr i) syms)
                                   (lp (+ i 1))))))
        (else #f)))

(def (%sexp-has-sym? expr sym)
  (%sexp-has-any? expr (list sym)))

(def dflash-real-ckpt-and-wave-union-pbt-test
  (test-suite "Real-Checkpoint DFlash, Wave-Union Coalescer, Shortlist & L1 Config PBTs"

    (test-case "1. 5-Backend Portability (0 vendor tokens) of 7 Real-Ckpt DFlash Kernels + softcap TopK"
      (for-each
        (lambda (L)
          (check (>= (length (emit-dflash-real-ckpt-tiles-ast L)) 7) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (check (%sexp-has-any? (emit-dflash-real-ckpt-tiles-ast TileLoweringBase.) +forbidden-vendor-syms+) => #f)
      (let* ((ast    (emit-dflash-real-ckpt-tiles-ast MetalTileLowering.))
             (knames (map cadr ast)))
        (for-each
          (lambda (k) (check (and (memq k knames) #t) => #t))
          '(mg_dflash_bf16_to_q4_0
            mg_dflash_f32_to_q4_0
            mg_dflash_tap_scatter_f16_b
            mg_dflash_gather_f16_to_f32_b
            mg_dflash_ctx_kv_write_f16_b
            mg_dflash_bidir_attn_sw_f16_b
            mg_dflash_cbn_reduce_top2_b)))
      (let* ((dast (emit-dflash-block-diffusion-tiles-ast TileLoweringBase.))
             (topk (find (lambda (f) (and (pair? f) (eq? (cadr f) 'mg_dflash_block_topk_entropy_b))) dast)))
        (check (and topk #t) => #t)
        (check (%sexp-has-sym? topk 'softcap) => #t)))

    (test-case "2. 5-Backend Portability (0 vendor tokens) of Wave-Union + Free-Ride Coalesced MoE"
      (for-each
        (lambda (L)
          (check (>= (length (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast L)) 11) => #t))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering.
              AscendTileLowering. VulkanTileLowering.))
      (let ((base-ast (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast TileLoweringBase.)))
        (check (%sexp-has-any? base-ast +forbidden-vendor-syms+) => #f)
        (check (%sexp-has-sym? base-ast 'tg_gain) => #t)
        (check (%sexp-has-sym? base-ast 'tg_keep_k) => #t)
        (check (%sexp-has-sym? base-ast 'u_cap) => #t)
        (check (%sexp-has-sym? base-ast 'exact_row) => #t)
        (check (%sexp-has-sym? base-ast 'mg_q4_k_sb2) => #t)))

    (test-case "3. Shortlist q-byt=640 keeps 1-byte printable ASCII even with 256 byte-fallback tokens"
      (let* ((V 10000)
             (ascii-1b '#("0" "1" "2" "," "." "`" "$" "(" ")" ":"))
             (decode-fn
               (lambda (id buf)
                 (let* ((s (cond ((< id 256) (make-string 1 (integer->char (modulo id 128))))
                                 ((and (>= id 9900) (< id 9910)) (vector-ref ascii-1b (- id 9900)))
                                 (else (string-append "word" (number->string id)))))
                        (b (string->bytes s))
                        (n (min (u8vector-length b) (u8vector-length buf))))
                   (subu8vector-move! b 0 n buf 0)
                   n)))
             (core (emmu-shortlist-build-ranked-core V 8192 decode-fn 0.26 0.68))
             (has? (lambda (id)
                     (let lp ((i 0))
                       (and (< i (u32vector-length core))
                            (or (= (u32vector-ref core i) id) (lp (+ i 1))))))))
        ;; All 10 high-ID 1-byte ASCII punctuation/digits must survive alongside 256 byte-fallback tokens!
        (do ((i 9900 (+ i 1))) ((>= i 9910))
          (check (has? i) => #t))))

    (test-case "4. DFlash Tree Builder fork cap (<= 2, p1 >= 0.15) & Piecewise-Linear tau(B)"
      (let* ((bd 16)
             (htoks (make-u32vector (* bd 2) 0))
             (hmeta (make-f32vector (* bd 4) 0.0))
             (ot (make-s32vector 16 0))
             (op (make-s32vector 16 -1))
             (gov (create-entropy-tree-governor 2030000000.0 #t #f)))
        ;; Populate 15 high-confidence slots with 5 strong forks (p1=0.25) -> must cap at <= 2 forks!
        (f32vector-set! hmeta 0 1.0)
        (do ((r 1 (+ r 1))) ((>= r bd))
          (u32vector-set! htoks (* r 2) (+ 100 r))
          (u32vector-set! htoks (+ (* r 2) 1) (+ 200 r))
          (f32vector-set! hmeta (* r 4) 0.90)
          (f32vector-set! hmeta (+ (* r 4) 1) (if (<= r 5) 0.25 0.05)))
        (let-values (((vn br el)
                      (dflash-build-entropy-tree!
                        42 htoks hmeta bd ot op 12 7.0 22.5
                        (lambda (B) (entropy-governor-tau-for-width gov B))
                        #t #t 0.03 0.60)))
          (check (= vn 12) => #t)
          (check (<= br 2) => #t)
          (check (> el 4.0) => #t))
        ;; Low-prob sibling forks (p1 = 0.10 < 0.15) must never be admitted!
        (do ((r 1 (+ r 1))) ((>= r bd))
          (f32vector-set! hmeta (+ (* r 4) 1) 0.10))
        (let-values (((vn2 br2 _el2)
                      (dflash-build-entropy-tree!
                        42 htoks hmeta bd ot op 12 7.0 22.5
                        (lambda (B) (entropy-governor-tau-for-width gov B))
                        #t #t 0.03 0.60)))
          (check (= vn2 12) => #t)
          (check (= br2 0) => #t))
        ;; Piecewise-linear tau(B) strict monotonicity across B = 1..16 (no cliff at 8->9)
        (let ((prev (entropy-governor-tau-for-width gov 1)))
          (do ((b 2 (+ b 1))) ((> b 16))
            (let ((cur (entropy-governor-tau-for-width gov b)))
              (check (> cur prev) => #t)
              (set! prev cur))))
        ;; Exact midpoint check at B=12 between tau-b8 and tau-b16
        (let ((t8  (entropy-governor-tau-for-width gov 8))
              (t12 (entropy-governor-tau-for-width gov 12))
              (t16 (entropy-governor-tau-for-width gov 16)))
          (check (< (abs (- t12 (* 0.5 (+ t8 t16)))) 1e-6) => #t))))

    (test-case "5. L1 Dynamic Config Validation of DFlash Knobs (valid & fail-closed)"
      (let ((sp (current-epistemic-collapse-think-oopp-spec)))
        (check (boolean? (.@ sp dflash-auto-discover)) => #t)
        (check (<= 64 (.@ sp dflash-max-ram-mib) 2048) => #t)
        (check (and (memv (.@ sp dflash-block-size) '(4 8 16)) #t) => #t)
        (check (<= 2 (.@ sp dflash-verify-cap) 16) => #t)
        (check (<= 1024 (.@ sp dflash-frspec-k) 65536) => #t)
        (check (<= 10 (.@ sp dflash-max-obs-frac-pct) 95) => #t)
        (check (boolean? (.@ sp dflash-use-full-vocab-amx)) => #t)
        (check (<= 2 (.@ sp dflash-suffix-override-min-len) 32) => #t)
        (check (boolean? (.@ sp dflash-allow-moe-branch)) => #t))
      (with-epistemic-collapse-think-oopp-spec
        (.o dflash-block-size: 16 dflash-verify-cap: 12 dflash-frspec-k: 32768 dflash-max-ram-mib: 384)
        (lambda ()
          (let ((sp (current-epistemic-collapse-think-oopp-spec)))
            (check (= (.@ sp dflash-block-size) 16) => #t)
            (check (= (.@ sp dflash-verify-cap) 12) => #t)
            (check (= (.@ sp dflash-frspec-k) 32768) => #t)
            (check (= (.@ sp dflash-max-ram-mib) 384) => #t))))
      ;; Invalid block-size (e.g., 12) must fail closed!
      (check-exception
        (with-epistemic-collapse-think-oopp-spec (.o dflash-block-size: 12) (lambda () #t))
        true))

    (test-case "6. DFlash sibling config.json parser handles real M=6, Ld=5, sliding_window=2048"
      (let* ((tmp-dir "/tmp/kontinuum-dflash-cfg-pbt")
             (cfg-p   (string-append tmp-dir "/config.json"))
             (st-p    (string-append tmp-dir "/model.safetensors")))
        (create-directory* tmp-dir)
        (call-with-output-file cfg-p
          (lambda (p)
            (display "{\"architectures\":[\"DFlashDraftModel\"],\"block_size\":16,\"hidden_size\":2816,\"num_target_layers\":30,\"vocab_size\":262144,\"rms_norm_eps\":1e-6,\"rope_theta\":1000000,\"sliding_window\":2048,\"layer_types\":[\"sliding_attention\",\"sliding_attention\",\"sliding_attention\",\"sliding_attention\",\"full_attention\"],\"dflash_config\":{\"mask_token_id\":4,\"target_layer_ids\":[1,6,11,17,22,27]}}" p)))
        (let ((cfg (dflash-read-sibling-config st-p)))
          (check (dflash-ckpt-config? cfg) => #t)
          (check (dflash-ckpt-config-target-layer-ids cfg) => '(1 6 11 17 22 27))
          (check (dflash-ckpt-config-mask-token-id cfg) => 4)
          (check (dflash-ckpt-config-block-size cfg) => 16)
          (check (dflash-ckpt-config-sliding-window cfg) => 2048)
          (check (dflash-ckpt-config-layer-sliding-v cfg) => '#(#t #t #t #t #f)))))))
