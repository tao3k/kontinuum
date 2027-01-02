;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Integration Suite: Declarative Model Profile Weight-Binding
;;; Table FFI Parity, Fail-Closed Rejection & Live Zero-C-Edit Model Onboarding
;;; across BOTH GGUF and HuggingFace Safetensors (`Dense GQA` + `Hybrid DeltaNet SSM`).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/test
        :std/os/pid
        :tao3k/kontinuum/profiles/inference/weight-binding-core
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile)

(export model-profile-binding-loader-test)

;;; Equal-length in-place byte substitution on a binary checkpoint file (GGUF or
;;; Safetensors) so container header lengths, alignments, and tensor offsets stay
;;; bit-for-bit intact while tensor names become completely unknown to default C11.
(def (%read-file-u8 path)
  (call-with-input-file (list path: path)
    (lambda (ip)
      (let* ((info (file-info path))
             (sz   (file-info-size info))
             (buf  (make-u8vector sz 0))
             (n    (read-subu8vector buf 0 sz ip)))
        (unless (= n sz)
          (error "Short read on test checkpoint" path n sz))
        buf))))

(def (%write-file-u8 path buf)
  (call-with-output-file (list path: path create: 'maybe truncate: #t)
    (lambda (op)
      (write-subu8vector buf 0 (u8vector-length buf) op))))

(def (%u8-replace-equal-len! buf old-str new-str)
  (let* ((old-b (string->bytes old-str))
         (new-b (string->bytes new-str))
         (olen  (u8vector-length old-b))
         (nlen  (u8vector-length new-b))
         (blen  (u8vector-length buf)))
    (unless (= olen nlen)
      (error "Replacement must preserve exact byte length" old-str new-str))
    (let lp ((i 0) (hits 0))
      (if (> (+ i olen) blen)
        hits
        (let match? ((j 0))
          (cond
           ((= j olen)
            (let copy! ((k 0))
              (when (< k olen)
                (u8vector-set! buf (+ i k) (u8vector-ref new-b k))
                (copy! (+ k 1))))
            (lp (+ i olen) (+ hits 1)))
           ((= (u8vector-ref buf (+ i j)) (u8vector-ref old-b j))
            (match? (+ j 1)))
           (else
            (lp (+ i 1) hits))))))))

(def (%patch-file-names! path pairs)
  (let ((buf (%read-file-u8 path))
        (total-hits 0))
    (for-each
      (lambda (p)
        (let ((h (%u8-replace-equal-len! buf (car p) (cdr p))))
          (when (= h 0)
            (error "Expected tensor name not found during test patch" path (car p)))
          (set! total-hits (+ total-hits h))))
      pairs)
    (%write-file-u8 path buf)
    total-hits))

(def (%rm-tree-quiet! path)
  (when (file-exists? path)
    (if (eq? (file-info-type (file-info path)) 'directory)
      (begin
        (for-each
          (lambda (name) (%rm-tree-quiet! (string-append path "/" name)))
          (directory-files path))
        (with-catch void (lambda () (delete-directory path))))
      (with-catch void (lambda () (delete-file path))))))

;;; Run `steps` deterministic (0-ULP) autoregressive steps and collect
;;; `(list (cons token logits-fnv64) ...)`.
(def (%run-deterministic-trace model steps)
  (let* ((bpb  (c-kont-model-kv-block-bytes model))
         (a    (emmu-arena-create 32 bpb))
         (_    (when (= (c-kont-model-ssm-decoupled model) 1)
                 (emmu-arena-attach-ssm-pool! a 16 (c-kont-model-ssm-pool-slot-bytes model))))
         (eng  (c-kont-engine-create "cpu" model a 8 32))
         (bctx (c-kont-batch-ctx-create model 8 32))
         (seq  (emmu-seq-create a 8)))
    (dynamic-wind
      void
      (lambda ()
        (let lp ((pos 0) (tok 1) (acc '()))
          (if (>= pos steps)
            (reverse acc)
            (begin
              (c-kont-batch-reset bctx)
              (c-kont-batch-push-unmasked bctx seq pos tok)
              (let ((rc (c-kont-engine-batch-exec eng bctx 1 1)))
                (unless (= rc 1)
                  (error "engine-batch-exec failed in binding loader test" rc pos))
                (let ((next-tok (c-kont-batch-result-token bctx 0))
                      (lhash    (c-kont-engine-batch-logits-fnv64 eng 0)))
                  (lp (+ pos 1) next-tok (cons (cons next-tok lhash) acc))))))))
      (lambda ()
        (emmu-seq-release-all! seq)
        (c-kont-batch-ctx-destroy bctx)
        (c-kont-engine-destroy eng)
        (emmu-arena-destroy! a)))))

(def (%tmp-prefix tag)
  (string-append "/tmp/kont-wbt-p2-" tag "-" (number->string (getpid))))

(def model-profile-binding-loader-test
  (test-suite "Declarative Model Profile Weight-Binding Table & Zero-C-Edit Onboarding"
    (test-case "1. Bit-exact Scheme <-> C11 default FNV-64 digest parity & fail-closed FFI rejections"
      (dynamic-wind
        void
        (lambda ()
          (c-kont-weight-binding-reset)
          (let* ((n-def    (length +universal-default-weight-bindings+))
                 (dig-def  (weight-binding-entries-digest-fnv64 +universal-default-weight-bindings+ 0))
                 (buf-def  (pack-weight-binding-entries-u8 +universal-default-weight-bindings+)))
            ;; Default C11 table MUST match Scheme `+universal-default-weight-bindings+` bit-for-bit!
            (check (c-kont-weight-binding-active-generation) => 0)
            (check (c-kont-weight-binding-active-entry-count) => n-def)
            (check (c-kont-weight-binding-active-meta-flags) => 0)
            (check (c-kont-weight-binding-active-digest) => dig-def)

            ;; Forged digest MUST be rejected fail-closed without mutating active state.
            (check (c-kont-weight-binding-install-u8 buf-def (u8vector-length buf-def) n-def 0 1 (+ dig-def 1)) => 0)
            (check (c-kont-weight-binding-active-generation) => 0)
            (check (c-kont-weight-binding-active-digest) => dig-def)

            ;; Truncated wire buffer MUST be rejected fail-closed.
            (check (c-kont-weight-binding-install-u8 buf-def (- (u8vector-length buf-def) 1) n-def 0 1 dig-def) => 0)

            ;; Unsafe `%s` format-string specifier MUST be rejected fail-closed by C11.
            (let* ((bad-fmt  (list (weight-binding-entry 'attn-q 'gqa-only 'identity +wflag-required+
                                                         "blk.%u.%s.weight" "model.layers.%u.q.weight")))
                   (bad-buf  (pack-weight-binding-entries-u8 bad-fmt))
                   (bad-dig  (weight-binding-entries-digest-fnv64 bad-fmt 0)))
              (check (c-kont-weight-binding-install-u8 bad-buf (u8vector-length bad-buf) 1 0 2 bad-dig) => 0))

            ;; Path traversal `../` MUST be rejected fail-closed by C11.
            (let* ((bad-path (list (weight-binding-entry 'attn-q 'gqa-only 'identity +wflag-required+
                                                         "../blk.%u.attn_q.weight" "")))
                   (bad-buf  (pack-weight-binding-entries-u8 bad-path))
                   (bad-dig  (weight-binding-entries-digest-fnv64 bad-path 0)))
              (check (c-kont-weight-binding-install-u8 bad-buf (u8vector-length bad-buf) 1 0 3 bad-dig) => 0))

            ;; Unknown transform ID poked directly into wire buffer MUST be rejected fail-closed.
            (let* ((one-e   (list (car +universal-default-weight-bindings+)))
                   (one-buf (pack-weight-binding-entries-u8 one-e)))
              (u8vector-set! one-buf 3 99)
              (check (c-kont-weight-binding-install-u8 one-buf (u8vector-length one-buf) 1 0 4 1) => 0))

            ;; Active state remains completely uncorrupted after all 5 rejected attacks!
            (check (c-kont-weight-binding-active-generation) => 0)
            (check (c-kont-weight-binding-active-digest) => dig-def)))
        (lambda ()
          (c-kont-weight-binding-reset))))

    (test-case "2. Zero-C-Edit Onboarding: Alien Dense GQA on BOTH GGUF & Safetensors -> 0-ULP parity"
      (let* ((pfx     (%tmp-prefix "gqa"))
             (gguf-p  (string-append pfx ".gguf"))
             (st-dir  (string-append pfx "-st"))
             (st-bin  (string-append st-dir "/model.safetensors"))
             (f32-dt  (dtype-parse "f32"))
             (m-base  (c-kont-model-create 2 64 4 2 128 64 4 7071)))
        (dynamic-wind
          void
          (lambda ()
            (c-kont-weight-binding-reset)
            (check (not (not m-base)) => #t)
            (check (c-kont-model-save-gguf m-base gguf-p f32-dt) => 1)
            (check (c-kont-model-save-safetensors-dir m-base st-dir f32-dt) => 1)
            (let ((ref-trace (%run-deterministic-trace m-base 6)))
              ;; Mutate saved GGUF & Safetensors tensor names to an unseen "alien" schema.
              (%patch-file-names! gguf-p
                '(("attn_q.weight"   . "x_qprj.weight")
                  ("ffn_gate.weight" . "x_f_gate.weight")))
              (%patch-file-names! st-bin
                '(("self_attn.q_proj.weight" . "alien_att.q_proj.weight")
                  ("mlp.gate_proj.weight"    . "ffn.gate_proj.weight")))

              ;; Default C11 loaders MUST reject BOTH alien checkpoints fail-closed!
              (check (c-kont-model-load gguf-p "gguf" "f32" 4) => #f)
              (check (c-kont-model-load st-dir "safetensors" "f32" 4) => #f)

              ;; Declaratively override ONLY `attn-q` and `ffn-gate` in Scheme -> compile -> install.
              (let* ((e1  (override-weight-binding-entries
                            +universal-default-weight-bindings+ 'attn-q
                            (weight-binding-entry 'attn-q 'gqa-only 'split-q-gate +wflag-required+
                                                  "blk.%u.x_qprj.weight"
                                                  "model.layers.%u.alien_att.q_proj.weight")
                            #f))
                     (e2  (override-weight-binding-entries
                            e1 'ffn-gate
                            (weight-binding-entry 'ffn-gate 'dense-ffn-only 'identity +wflag-required+
                                                  "blk.%u.x_f_gate.weight"
                                                  "model.layers.%u.ffn.gate_proj.weight")
                            #f))
                     (tbl (compile-weight-binding-table 'alien-gqa 'gqa 'dense-swiglu 'kv-paged e2 0 1))
                     (buf (pack-weight-binding-entries-u8 (compiled-weight-binding-table-entries tbl)))
                     (dig (compiled-weight-binding-table-digest-fnv64 tbl))
                     (cnt (length (compiled-weight-binding-table-entries tbl))))
                (check (c-kont-weight-binding-install-u8 buf (u8vector-length buf) cnt 0 1 dig) => 1)
                (check (c-kont-weight-binding-active-generation) => 1)
                (check (c-kont-weight-binding-active-digest) => dig)

                ;; Unmodified C11 loaders NOW load BOTH alien checkpoints with 0-ULP bit-exact trace parity!
                (let ((m-gguf (c-kont-model-load gguf-p "gguf" "f32" 4))
                      (m-st   (c-kont-model-load st-dir "safetensors" "f32" 4)))
                  (dynamic-wind
                    void
                    (lambda ()
                      (check (not (not m-gguf)) => #t)
                      (check (not (not m-st)) => #t)
                      (check (%run-deterministic-trace m-gguf 6) => ref-trace)
                      (check (%run-deterministic-trace m-st 6) => ref-trace))
                    (lambda ()
                      (when m-gguf (c-kont-model-destroy m-gguf))
                      (when m-st   (c-kont-model-destroy m-st))))))))
          (lambda ()
            (c-kont-weight-binding-reset)
            (when m-base (c-kont-model-destroy m-base))
            (%rm-tree-quiet! gguf-p)
            (%rm-tree-quiet! st-dir)))))

    (test-case "3. Zero-C-Edit Onboarding: Alien Hybrid DeltaNet SSM (Qwen 3.5 family) on BOTH GGUF & Safetensors"
      (let* ((pfx     (%tmp-prefix "ssm"))
             (gguf-p  (string-append pfx ".gguf"))
             (st-dir  (string-append pfx "-st"))
             (st-bin  (string-append st-dir "/model.safetensors"))
             (f32-dt  (dtype-parse "f32"))
             (m-base  (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 64 4 9042)))
        (dynamic-wind
          void
          (lambda ()
            (c-kont-weight-binding-reset)
            (check (not (not m-base)) => #t)
            (check (c-kont-model-save-gguf m-base gguf-p f32-dt) => 1)
            (check (c-kont-model-save-hybrid-ssm-safetensors-dir m-base st-dir f32-dt 0 0) => 1)
            (let ((ref-trace (%run-deterministic-trace m-base 6)))
              ;; Mutate Hybrid DeltaNet SSM QKV tensor names across all 3 SSM layers.
              (%patch-file-names! gguf-p
                '(("ssm_qkv.weight" . "xsm_qkv.weight")))
              (%patch-file-names! st-bin
                '(("linear_attn.in_proj_qkv.weight" . "x_linr_attn.in_proj_qkv.weight")))

              ;; Default C11 loaders MUST reject BOTH alien Hybrid SSM checkpoints!
              (check (c-kont-model-load gguf-p "gguf" "f32" 4) => #f)
              (check (c-kont-model-load st-dir "safetensors" "f32" 4) => #f)

              ;; Declaratively override ONLY `ssm-qkv` -> compile -> install.
              (let* ((e1  (override-weight-binding-entries
                            +universal-default-weight-bindings+ 'ssm-qkv
                            (weight-binding-entry 'ssm-qkv 'ssm-only 'gdn-v-grouped-to-tiled +wflag-required+
                                                  "blk.%u.xsm_qkv.weight"
                                                  "model.layers.%u.x_linr_attn.in_proj_qkv.weight")
                            #f))
                     (tbl (compile-weight-binding-table 'alien-qwen35 'hybrid-deltanet 'dense-swiglu 'ssm-snapshot e1 0 2))
                     (buf (pack-weight-binding-entries-u8 (compiled-weight-binding-table-entries tbl)))
                     (dig (compiled-weight-binding-table-digest-fnv64 tbl))
                     (cnt (length (compiled-weight-binding-table-entries tbl))))
                (check (c-kont-weight-binding-install-u8 buf (u8vector-length buf) cnt 0 2 dig) => 1)
                (check (c-kont-weight-binding-active-generation) => 2)
                (check (c-kont-weight-binding-active-digest) => dig)

                ;; Unmodified C11 loaders NOW load BOTH alien Hybrid SSM checkpoints with 0-ULP parity!
                (let ((m-gguf (c-kont-model-load gguf-p "gguf" "f32" 4))
                      (m-st   (c-kont-model-load st-dir "safetensors" "f32" 4)))
                  (dynamic-wind
                    void
                    (lambda ()
                      (check (not (not m-gguf)) => #t)
                      (check (not (not m-st)) => #t)
                      (check (%run-deterministic-trace m-gguf 6) => ref-trace)
                      (check (%run-deterministic-trace m-st 6) => ref-trace))
                    (lambda ()
                      (when m-gguf (c-kont-model-destroy m-gguf))
                      (when m-st   (c-kont-model-destroy m-st))))))))
          (lambda ()
            (c-kont-weight-binding-reset)
            (when m-base (c-kont-model-destroy m-base))
            (%rm-tree-quiet! gguf-p)
            (%rm-tree-quiet! st-dir)))))))
