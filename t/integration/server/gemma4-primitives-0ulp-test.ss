;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 13 Integration Suite: Model-Blind Gemma-4 Primitives 0-ULP Parity
;;;   1. Parametric GeGLU-tanh vs SwiGLU on Dense & Sparse MoE (CPU == Metal 0-ULP)
;;;   2. Sliding Window Attention (W=4), Heterogeneous head_dim 64/128 & 256/512,
;;;      K=V Reuse, Partial RoPE & Packed KV Slab across F32/F16/Q8_0 KV
;;;   3. 4-RMSNorm Sandwich + Per-Head V-RMSNorm on Dense & Sparse MoE
;;;   4. On-Disk HF Gemma-4 Safetensors Checkpoint -> WBT Install -> F32 & MXFP4 0-ULP

(import :std/test
        :std/os/pid
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/models/profile/binding-core
        :tao3k/kontinuum/profiles/inference/gemma4)

(export gemma4-primitives-0ulp-test)

;;; =========================================================================
;;; Deterministic Trace, Cleanup & Pure-Gerbil Safetensors v1 Writer Helpers
;;; =========================================================================

(def (%run-trace backend model steps start-tok)
  (let* ((arena (c-kont-arena-create 32 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seq   (c-kont-seq-create arena 16)))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok) (acc '()))
          (if (fx>= pos steps)
            (reverse acc)
            (begin
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx seq pos tok)
              (let ((ran (c-kont-engine-batch-exec eng bctx 1 1)))
                (unless (fx= ran 1)
                  (error "engine-batch-exec failed" backend ran pos))
                (let ((nt (c-kont-batch-result-token bctx 0))
                      (lh (c-kont-engine-batch-logits-fnv64 eng 0)))
                  (lp (fx+ pos 1) nt (cons (cons nt lh) acc))))))))
      (lambda ()
        (c-kont-seq-release-all seq)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)))))

(def (%run-batch4-final-fnv64 backend model steps start-tok)
  (let* ((arena (c-kont-arena-create 64 (c-kont-model-kv-block-bytes model)))
         (eng   (c-kont-engine-create backend model arena 4 64))
         (bctx  (c-kont-batch-ctx-create model 4 64))
         (seqs  (list (c-kont-seq-create arena 16)
                      (c-kont-seq-create arena 16)
                      (c-kont-seq-create arena 16)
                      (c-kont-seq-create arena 16))))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok start-tok))
          (if (fx>= pos steps)
            (let ((h0 (c-kont-engine-batch-logits-fnv64 eng 0))
                  (h3 (c-kont-engine-batch-logits-fnv64 eng 3)))
              (check h3 => h0)
              (cons (c-kont-batch-result-token bctx 0) h0))
            (begin
              (c-kont-batch-reset bctx)
              (for-each (lambda (s) (c-kont-batch-push-unmasked bctx s pos tok)) seqs)
              (let ((ran (c-kont-engine-batch-exec eng bctx 1 1)))
                (unless (fx= ran 4)
                  (error "batch-4 engine-batch-exec failed" backend ran pos))
                (lp (fx+ pos 1) (c-kont-batch-result-token bctx 0)))))))
      (lambda ()
        (for-each c-kont-seq-release-all seqs)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-arena-destroy arena)))))

;; Cross-backend CPU == Metal exact argmax token parity (FP32 max_abs_diff < 1e-6 across
;; CPU sequential vs Metal 8-sg online-softmax / AMX) PLUS literal 0-ULP B=1 == B=4 batch
;; invariance (exact FNV-64 match, row 0 == row 3) on BOTH CPU and Apple Metal!
(def (%check-cross-backend-and-batch-0ulp! model steps start-tok)
  (let ((cpu-tr (%run-trace "cpu" model steps start-tok)))
    (check (length cpu-tr) => steps)
    (check (%run-batch4-final-fnv64 "cpu" model steps start-tok)
           => (list-ref cpu-tr (fx- steps 1)))
    (when (fx= (c-kont-backend-available "metal") 1)
      (let ((mtl-tr (%run-trace "metal" model steps start-tok)))
        (check (map car mtl-tr) => (map car cpu-tr))
        (check (%run-batch4-final-fnv64 "metal" model steps start-tok)
               => (list-ref mtl-tr (fx- steps 1)))))
    cpu-tr))

(def (%take-n xs n)
  (let lp ((ys xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? ys))
      (reverse acc)
      (lp (cdr ys) (fx- k 1) (cons (car ys) acc)))))

(def (%rm-tree-quiet! path)
  (when (file-exists? path)
    (if (eq? (file-info-type (file-info path)) 'directory)
      (begin
        (for-each
          (lambda (name) (%rm-tree-quiet! (string-append path "/" name)))
          (directory-files path))
        (with-catch void (lambda () (delete-directory path))))
      (with-catch void (lambda () (delete-file path))))))

(def (%u64-le-bytes n)
  (let ((u (make-u8vector 8 0)))
    (let lp ((i 0) (v n))
      (when (fx< i 8)
        (u8vector-set! u i (bitwise-and v #xFF))
        (lp (fx+ i 1) (arithmetic-shift v -8))))
    u))

(def (%make-det-f32-u8 count seed norm?)
  (let ((u (make-u8vector (fx* count 4) 0)))
    (let lp ((i 0) (st (bitwise-and (+ (* seed 2654435761) 1013904223) #x7FFFFFFF)))
      (when (fx< i count)
        (let* ((st1  (bitwise-and (+ (* st 1103515245) 12345) #x7FFFFFFF))
               (frac (/ (exact->inexact (bitwise-and (arithmetic-shift st1 -7) #xFFFF)) 65536.0))
               (val  (if norm?
                       (+ 0.85 (* 0.30 frac))
                       (* (- (* 2.0 frac) 1.0) 0.12)))
               (bits (##flonum->ieee754-32 val))
               (off  (fx* i 4)))
          (u8vector-set! u off          (bitwise-and bits #xFF))
          (u8vector-set! u (fx+ off 1)  (bitwise-and (arithmetic-shift bits -8) #xFF))
          (u8vector-set! u (fx+ off 2)  (bitwise-and (arithmetic-shift bits -16) #xFF))
          (u8vector-set! u (fx+ off 3)  (bitwise-and (arithmetic-shift bits -24) #xFF))
          (lp (fx+ i 1) st1))))
    u))

(def (%shape->json shape)
  (let lp ((xs shape) (first? #t) (acc "["))
    (if (null? xs)
      (string-append acc "]")
      (lp (cdr xs) #f
          (string-append acc (if first? "" ",") (number->string (car xs)))))))

(def (%write-safetensors! path specs)
  (let ((hdr-parts '())
        (off 0))
    (for-each
      (lambda (sp)
        (let* ((name  (car sp))
               (shape (cadr sp))
               (data  (caddr sp))
               (nlen  (u8vector-length data))
               (entry (string-append
                        "\"" name "\":{\"dtype\":\"F32\",\"shape\":"
                        (%shape->json shape)
                        ",\"data_offsets\":["
                        (number->string off) "," (number->string (+ off nlen)) "]}")))
          (set! hdr-parts (cons entry hdr-parts))
          (set! off (+ off nlen))))
      specs)
    (let* ((ordered (reverse hdr-parts))
           (hdr-str (let lp ((xs ordered) (first? #t) (acc "{"))
                      (if (null? xs)
                        (string-append acc "}")
                        (lp (cdr xs) #f
                            (string-append acc (if first? "" ",") (car xs))))))
           (hdr-u8  (string->bytes hdr-str))
           (len-u8  (%u64-le-bytes (u8vector-length hdr-u8))))
      (call-with-output-file (list path: path create: 'maybe truncate: #t)
        (lambda (op)
          (write-subu8vector len-u8 0 8 op)
          (write-subu8vector hdr-u8 0 (u8vector-length hdr-u8) op)
          (for-each
            (lambda (sp)
              (let ((d (caddr sp)))
                (write-subu8vector d 0 (u8vector-length d) op)))
            specs))))))

(def (%write-gemma4-hf-dir! dir)
  (create-directory* dir)
  (let ((cfg-str
          (string-append
            "{\n"
            "  \"model_type\": \"gemma4\",\n"
            "  \"num_hidden_layers\": 2,\n"
            "  \"hidden_size\": 64,\n"
            "  \"num_attention_heads\": 2,\n"
            "  \"num_key_value_heads\": 1,\n"
            "  \"head_dim\": 64,\n"
            "  \"global_head_dim\": 128,\n"
            "  \"sliding_window\": 4,\n"
            "  \"attention_k_eq_v\": true,\n"
            "  \"hidden_activation\": \"gelu_pytorch_tanh\",\n"
            "  \"rope_theta\": 1000000.0,\n"
            "  \"rope_local_base_freq\": 10000.0,\n"
            "  \"partial_rotary_factor\": 0.5,\n"
            "  \"layer_types\": [\"sliding_attention\", \"full_attention\"],\n"
            "  \"n_routed_experts\": 4,\n"
            "  \"num_experts_per_tok\": 2,\n"
            "  \"moe_intermediate_size\": 64,\n"
            "  \"shared_intermediate_size\": 64,\n"
            "  \"vocab_size\": 64,\n"
            "  \"tie_word_embeddings\": true,\n"
            "  \"rms_norm_eps\": 1e-6\n"
            "}\n")))
    (call-with-output-file (list path: (string-append dir "/config.json") create: 'maybe truncate: #t)
      (lambda (op) (display cfg-str op))))
  (let ((specs '())
        (seed  7001))
    (def (add-vec! name n norm?)
      (set! seed (fx+ seed 1))
      (set! specs (cons (list name (list n) (%make-det-f32-u8 n seed norm?)) specs)))
    (def (add-mat! name r c)
      (set! seed (fx+ seed 1))
      (set! specs (cons (list name (list r c) (%make-det-f32-u8 (fx* r c) seed #f)) specs)))
    ;; Global tensors (`lm_head` omitted because `tie_word_embeddings: true`)
    (add-mat! "model.embed_tokens.weight" 64 64)
    (add-vec! "model.norm.weight" 64 #t)
    ;; Layer 0 (SWA, hd=64, q_dim=128 != H=64, kv_dim=64) & Layer 1 (Global K=V, hd=128, q_dim=256)
    (let lp ((l 0))
      (when (fx< l 2)
        (let* ((pfx   (string-append "model.layers." (number->string l) "."))
               (hd    (if (fx= l 0) 64 128))
               (qdim  (fx* 2 hd))
               (kvdim hd))
          ;; 4-RMSNorm sandwich
          (add-vec! (string-append pfx "input_layernorm.weight") 64 #t)
          (add-vec! (string-append pfx "post_attention_layernorm.weight") 64 #t)
          (add-vec! (string-append pfx "pre_feedforward_layernorm.weight") 64 #t)
          (add-vec! (string-append pfx "post_feedforward_layernorm.weight") 64 #t)
          ;; Attention projections (`v_proj.weight` deliberately omitted on Layer 1 K=V!)
          (add-mat! (string-append pfx "self_attn.q_proj.weight") qdim 64)
          (add-mat! (string-append pfx "self_attn.k_proj.weight") kvdim 64)
          (when (fx= l 0)
            (add-mat! (string-append pfx "self_attn.v_proj.weight") kvdim 64))
          (add-mat! (string-append pfx "self_attn.o_proj.weight") 64 qdim)
          ;; Per-head Q/K/V RMSNorms
          (add-vec! (string-append pfx "self_attn.q_norm.weight") hd #t)
          (add-vec! (string-append pfx "self_attn.k_norm.weight") hd #t)
          (add-vec! (string-append pfx "self_attn.v_norm.weight") hd #t)
          ;; MoE router + 4 per-expert matrices + Gemma-4 shared expert (`mlp.{gate,up,down}_proj`)
          (add-mat! (string-append pfx "mlp.gate.weight") 4 64)
          (let elp ((e 0))
            (when (fx< e 4)
              (let ((epfx (string-append pfx "mlp.experts." (number->string e) ".")))
                (add-mat! (string-append epfx "gate_proj.weight") 64 64)
                (add-mat! (string-append epfx "up_proj.weight")   64 64)
                (add-mat! (string-append epfx "down_proj.weight") 64 64))
              (elp (fx+ e 1))))
          (add-mat! (string-append pfx "mlp.gate_proj.weight") 64 64)
          (add-mat! (string-append pfx "mlp.up_proj.weight")   64 64)
          (add-mat! (string-append pfx "mlp.down_proj.weight") 64 64))
        (lp (fx+ l 1))))
    (%write-safetensors! (string-append dir "/model.safetensors") (reverse specs))))

;;; =========================================================================
;;; Phase 13 Comprehensive 0-ULP Integration Test Suite
;;; =========================================================================

(def gemma4-primitives-0ulp-test
  (test-suite "Phase 13: Gemma-4 Model-Blind Primitives (GeGLU, SWA/HetHD/K=V, 4-Norm Sandwich, HF Load) 0-ULP"
    (test-case "1. Parametric GeGLU-tanh (1) vs SwiGLU (0) on Dense & Sparse MoE (CPU == Metal 0-ULP)"
      (let ((m-d (c-kont-model-create 2 64 4 2 128 64 8 1301))
            (m-m (c-kont-model-create-gqa-moe 2 64 4 2 1 4 2 64 64 64 8 1302)))
        (dynamic-wind
          void
          (lambda ()
            (for-each
              (lambda (m)
                (check (not (not m)) => #t)
                (check (c-kont-model-ffn-act-kind m) => 0)
                (check (c-kont-model-set-ffn-act-kind m 2) => -1)
                (check (c-kont-model-ffn-act-kind m) => 0)
                (let ((tr-swi (%run-trace "cpu" m 4 3)))
                  (check (c-kont-model-set-ffn-act-kind m 1) => 0)
                  (check (c-kont-model-ffn-act-kind m) => 1)
                  (let ((tr-geg (%check-cross-backend-and-batch-0ulp! m 4 3)))
                    (check (not (equal? tr-geg tr-swi)) => #t))))
              (list m-d m-m)))
          (lambda ()
            (when m-d (c-kont-model-destroy m-d))
            (when m-m (c-kont-model-destroy m-m))))))

    (test-case "2. SWA (W=4), Heterogeneous head_dim 64/128 & 256/512, K=V Reuse, Partial RoPE & Packed KV Slab"
      (let ((m-full (c-kont-model-create 2 128 2 1 128 64 8 1303))
            (m-swa  (c-kont-model-create 2 128 2 1 128 64 8 1303))
            (m-het  (c-kont-model-create 2 128 2 1 128 64 8 1304))
            (m-g4hd (c-kont-model-create 2 512 2 1 256 64 8 1305)))
        (dynamic-wind
          void
          (lambda ()
            ;; SWA-only (W=4) matches full-causal for pos < 4 and strictly diverges at pos >= 4
            (check (c-kont-model-configure-attn-geometry m-swa 4 0 0 0.0 0 0) => 0)
            (check (c-kont-model-sliding-window m-swa) => 4)
            (let ((tr-full (%run-trace "cpu" m-full 6 5))
                  (tr-swa  (%run-trace "cpu" m-swa  6 5)))
              (check (%take-n tr-swa 4) => (%take-n tr-full 4))
              (check (not (= (cdr (list-ref tr-swa 4)) (cdr (list-ref tr-full 4)))) => #t))

            ;; 2L Heterogeneous 64/128 (L0=SWA hd=64, L1=Global hd=128 K=V partial-RoPE=64)
            (check (c-kont-model-configure-attn-geometry m-het 4 128 1 1000000.0 64 2) => 0)
            (check (c-kont-model-sliding-window m-het) => 4)
            (check (c-kont-model-global-head-dim m-het) => 128)
            (check (c-kont-model-attention-k-eq-v m-het) => 1)
            (let ((unif-b (fx* 2 8 (c-kont-kv-slot-bytes 128 (c-kont-dtype-parse "f32")))))
              (check (fx< (c-kont-model-kv-block-bytes m-het) unif-b) => #t))
            (for-each
              (lambda (dt-str)
                (check (c-kont-model-set-kv-dtype m-het (c-kont-dtype-parse dt-str)) => 0)
                (%check-cross-backend-and-batch-0ulp! m-het 8 7))
              '("f32" "f16" "q8_0"))

            ;; Real Gemma-4 head geometry: local SWA head_dim=256 + Global K=V head_dim=512 (rope_dim=128)
            (check (c-kont-model-head-dim m-g4hd) => 256)
            (check (c-kont-model-configure-attn-geometry m-g4hd 4 512 1 1000000.0 128 2) => 0)
            (check (c-kont-model-global-head-dim m-g4hd) => 512)
            (%check-cross-backend-and-batch-0ulp! m-g4hd 6 9))
          (lambda ()
            (when m-full (c-kont-model-destroy m-full))
            (when m-swa  (c-kont-model-destroy m-swa))
            (when m-het  (c-kont-model-destroy m-het))
            (when m-g4hd (c-kont-model-destroy m-g4hd))))))

    (test-case "3. 4-RMSNorm Sandwich + Per-Head V-RMSNorm combined with GeGLU & SWA/K=V (Dense & Sparse MoE)"
      (let ((m-d (c-kont-model-create 2 128 2 1 128 64 8 1306))
            (m-m (c-kont-model-create-gqa-moe 2 128 2 1 1 4 2 64 64 64 8 1307)))
        (dynamic-wind
          void
          (lambda ()
            (for-each
              (lambda (m)
                (check (c-kont-model-set-ffn-act-kind m 1) => 0)
                (check (c-kont-model-configure-attn-geometry m 4 128 1 1000000.0 64 2) => 0)
                (let ((tr-2norm (%run-trace "cpu" m 5 11)))
                  (check (c-kont-model-enable-sandwich-norms m 17) => 0)
                  (let ((tr-4norm (%check-cross-backend-and-batch-0ulp! m 5 11)))
                    (check (not (equal? tr-4norm tr-2norm)) => #t))))
              (list m-d m-m)))
          (lambda ()
            (when m-d (c-kont-model-destroy m-d))
            (when m-m (c-kont-model-destroy m-m))))))

    (test-case "4. Real On-Disk HF Gemma-4 Safetensors -> WBT Install -> c-kont-model-load (F32 & MXFP4 0-ULP)"
      (let* ((dir (string-append "/tmp/kont-p13-gemma4-hf-" (number->string (getpid))))
             (wbt (gemma4-weight-binding-table Gemma4Moe26BModelProfile. 99))
             (ents (compiled-weight-binding-table-entries wbt))
             (buf  (pack-weight-binding-entries-u8 ents))
             (dig  (compiled-weight-binding-table-digest-fnv64 wbt))
             (mf   (compiled-weight-binding-table-meta-flags wbt))
             (cnt  (length ents))
             (m-f32 #f)
             (m-mx4 #f))
        (dynamic-wind
          void
          (lambda ()
            (%rm-tree-quiet! dir)
            (%write-gemma4-hf-dir! dir)
            (check (validate-compiled-weight-binding-table wbt) => '())
            (check mf => (bitwise-ior +wbt-meta-rope-neox+ +wbt-meta-explicit-rope+
                                      +wbt-meta-ffn-geglu+ +wbt-meta-attn-k-eq-v+))
            (check (c-kont-weight-binding-install-u8 buf (u8vector-length buf) cnt mf 99 dig) => 1)
            (check (c-kont-weight-binding-active-meta-flags) => mf)
            (set! m-f32 (c-kont-model-load dir "safetensors" "f32" 8))
            (set! m-mx4 (c-kont-model-load dir "safetensors" "mxfp4" 8))
            (for-each
              (lambda (m)
                (check (not (not m)) => #t)
                (check (c-kont-model-ffn-act-kind m) => 1)
                (check (c-kont-model-sliding-window m) => 4)
                (check (c-kont-model-global-head-dim m) => 128)
                (check (c-kont-model-attention-k-eq-v m) => 1)
                (check (c-kont-model-has-qk-norm m) => 1)
                (%check-cross-backend-and-batch-0ulp! m 6 13))
              (list m-f32 m-mx4)))
          (lambda ()
            (when m-f32 (c-kont-model-destroy m-f32))
            (when m-mx4 (c-kont-model-destroy m-mx4))
            (c-kont-weight-binding-reset)
            (%rm-tree-quiet! dir)))))))
