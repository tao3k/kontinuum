;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :tao3k/kontinuum/runtime/emmu-kv/pure-dtype-cluster-sampler
        :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (prefix-in :clan/poo/testing/property/model model.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/init)
(export substrate-test)

;;; Pure reference model for C11 COW Arena sequences (Official :clan/poo/testing/property/model PBT, ADR-0037).
(def (cow-list-set-at xs idx val)
  (let loop ((i 0) (rest xs))
    (if (= i idx) (cons val (cdr rest)) (cons (car rest) (loop (+ i 1) (cdr rest))))))

(def (cow-list-drop-at xs idx)
  (let loop ((i 0) (rest xs))
    (if (= i idx) (cdr rest) (cons (car rest) (loop (+ i 1) (cdr rest))))))

(def (cow-list-take-n xs n)
  (if (or (<= n 0) (null? xs)) '() (cons (car xs) (cow-list-take-n (cdr xs) (- n 1)))))

(def (cow-unique-block-count seq-lists)
  (let ((seen (make-hash-table)))
    (for-each (lambda (bs) (for-each (lambda (b) (hash-put! seen b #t)) bs)) seq-lists)
    (hash-length seen)))

(def (cow-arena-model)
  (model.make-model
    (lambda () (cons 1 (list (list 0))))
    (lambda (st cmd)
      (let* ((seqs (cdr st)) (ns (length seqs))
             (op (car cmd)) (idx (cadr cmd)) (arg (caddr cmd)))
        (and (> ns 0) (>= idx 0) (< idx ns)
             (let ((nb (length (list-ref seqs idx))))
               (case op
                 ((append)   (< nb 10))
                 ((fork)     (< ns 8))
                 ((cow-tail) (> nb 0))
                 ((cow-hist) (> nb 1))
                 ((rewind)   (and (> nb 1) (< ns 8) (>= arg 1) (< arg nb)))
                 ((release)  (> ns 1))
                 (else #f))))))
    (lambda (st cmd)
      (let* ((nid (car st)) (seqs (cdr st))
             (op (car cmd)) (idx (cadr cmd)) (arg (caddr cmd))
             (blks (list-ref seqs idx)) (nb (length blks)))
        (case op
          ((append)
           (values (cons (+ nid 1) (cow-list-set-at seqs idx (append blks (list nid)))) 'ok))
          ((fork)
           (values (cons nid (append seqs (list (append blks '())))) 'ok))
          ((cow-tail)
           (let* ((tid (list-ref blks (- nb 1)))
                  (owners (length (filter (lambda (bs) (member tid bs)) seqs))))
             (if (> owners 1)
               (values (cons (+ nid 1) (cow-list-set-at seqs idx (cow-list-set-at blks (- nb 1) nid))) 'cow-split)
               (values st 'in-place))))
          ((cow-hist)
           (let* ((bi (modulo arg (- nb 1))) (hid (list-ref blks bi))
                  (owners (length (filter (lambda (bs) (member hid bs)) seqs))))
             (if (> owners 1)
               (values (cons (+ nid 1) (cow-list-set-at seqs idx (cow-list-set-at blks bi nid))) 'cow-split)
               (values st 'in-place))))
          ((rewind)
           (values (cons nid (append seqs (list (cow-list-take-n blks arg)))) 'ok))
          ((release)
           (values (cons nid (cow-list-drop-at seqs idx)) 'ok)))))
    (lambda (st) (cons (length (cdr st)) (cow-unique-block-count (cdr st))))
    (lambda (cmd)
      (and (list? cmd) (= (length cmd) 3)
           (pair? (memq (car cmd) '(append fork cow-tail cow-hist rewind release)))
           (exact-integer? (cadr cmd)) (exact-integer? (caddr cmd))))
    identity))

(def (draw-cow-cmd st random _size)
  (let* ((seqs (cdr st)) (ns (length seqs)) (idx (random ns))
         (nb (length (list-ref seqs idx)))
         (cands
          (filter identity
            (list (and (< nb 10)          (list 'append idx 0))
                  (and (< ns 8)           (list 'fork idx 0))
                  (and (> nb 0)           (list 'cow-tail idx 0))
                  (and (> nb 1)           (list 'cow-hist idx (random (- nb 1))))
                  (and (> nb 1) (< ns 8)  (list 'rewind idx (+ 1 (random (- nb 1)))))
                  (and (> ns 1)           (list 'release idx 0))))))
    (if (null? cands) (values #f #f) (values #t (list-ref cands (random (length cands)))))))

(def substrate-test
  (test-suite "Kernel.substrate"
    (test-case "C11 off-heap slab arena, lock-free ring, batch-invariant RMSNorm, and COW Transformer decode"
      (let* ((mod (.get Kernel substrate))
             (backend ((.get mod backend-symbol)))
             (arena ((.get mod arena-create) 64 4096))
             (b0 ((.get mod slab-alloc!) arena))
             (ring ((.get mod ring-create) 64)))
        (check (pair? (memq backend '(cpu metal cuda rocm vulkan ascend))) => #t)
        (check (>= b0 0) => #t)
        (check ((.get mod arena-live-blocks) arena) => 1)
        (check ((.get mod slab-retain!) arena b0) => 2)
        (check ((.get mod slab-set-tier!) arena b0 1) => 1)
        (check ((.get mod slab-get-tier) arena b0) => 1)
        (check ((.get mod slab-set-state-kind!) arena b0 2) => 2)
        (check ((.get mod slab-get-state-kind) arena b0) => 2)
        (check ((.get mod slab-release!) arena b0) => 1)
        (check ((.get mod slab-release!) arena b0) => 0)
        (check ((.get mod arena-live-blocks) arena) => 0)
        (check ((.get mod arena-destroy!) arena) => #t)

        (check ((.get mod ring-current-epoch) ring) => 1)
        (check ((.get mod ring-enqueue!) ring 1 42 7) => #t)
        (check ((.get mod ring-dequeue-checksum!) ring) => 51)
        (check ((.get mod ring-dequeue-checksum!) ring) => -1)
        (check ((.get mod ring-fence-epoch!) ring) => 2)
        (check ((.get mod ring-destroy!) ring) => #t)

        ;; Bit-for-bit identical IEEE-754 FP32 RMSNorm, Fixed-Tile GEMM & Active Backend FP16 0-ULP GEMM
        (check ((.get mod verify-batch-invariance?) 512 64) => #t)
        (check ((.get mod verify-batch-gemm-invariance?) 64 16) => #t)
        (check ((.get mod verify-0ulp-gemm-f16?) 896 64) => #t)
        (check ((.get mod verify-safetensors-roundtrip?) "/tmp/kontinuum-substrate-rt.safetensors") => #t)
        (check (> ((.get mod plas-speedup-x100) 16 24 8) 200) => #t)

        ;; End-to-end COW prefix-shared Transformer decode + mid-block partial-slab COW isolation
        (check ((.get mod verify-cow-tree-decode?) 2 64 64) => #t)
        (check ((.get mod verify-partial-block-cow-isolation?)) => #t)
        (check (> ((.get mod process-rss-kb)) 0) => #t)

        ;; Direct Scheme-driven COW Transformer decode step
        (let* ((model ((.get mod model-create) 2 64 4 2 128 64 4 7))
               (kv-bytes ((.get mod model-kv-block-bytes) model))
               (kv-arena ((.get mod arena-create) 32 kv-bytes))
               (ctx ((.get mod decode-ctx-create) model 32))
               (seq ((.get mod seq-create) kv-arena 16))
               (t0 ((.get mod model-decode-step!) model ctx seq 0 1 0))
               (child ((.get mod seq-fork) seq))
               (t1 ((.get mod model-decode-step!) model ctx child 1 t0 (+ 32 64))))
          (check (and (>= t0 0) (< t0 64)) => #t)
          (check (or (= t1 5) (= t1 6)) => #t)
          (check ((.get mod seq-block-count) child) => 1)
          (check ((.get mod seq-release-all!) child) => 1)
          (check ((.get mod seq-release-all!) seq) => 1)
          (check ((.get mod arena-live-blocks) kv-arena) => 0)
          (check ((.get mod decode-ctx-destroy!) ctx) => #t)
          (check ((.get mod arena-destroy!) kv-arena) => #t)
          (check ((.get mod model-destroy!) model) => #t))

        (let ((rb ((.get mod benchmark-c11-ring) 500000))
              (cb ((.get mod benchmark-c11-cow) 500000))
              (hw ((.get mod hardware-topology))))
          (check (cdr (assq 'checksum-positive? rb)) => #t)
          (check (cdr (assq 'zero-leak-verified? cb)) => #t)
          (check (> (cdr (assq 'p-cores hw)) 0) => #t)
          (check (>= (cdr (assq 'total-cores hw)) (cdr (assq 'p-cores hw))) => #t)
          (check (> (cdr (assq 'ram-mb hw)) 256) => #t)
          (check (>= (cdr (assq 'cacheline-bytes hw)) 32) => #t)
          (check (> (cdr (assq 'l2-cache-kb hw)) 0) => #t))))

    (test-case "ADR-0006 11-dtype traits, 6-tuple 0-ULP kernel registry, plan hot-swap, and backend isolation"
      ;; 11-dtype ABI contract (Day-1 FP8_E4M3 / BF16 / Q4_K_M / MXFP4 declaration)
      (check (dtype-name-pure 0) => "f32")
      (check (dtype-name-pure 1) => "f16")
      (check (dtype-name-pure 2) => "q4_0")
      (check (dtype-name-pure 3) => "bf16")
      (check (dtype-name-pure 4) => "fp8_e4m3")
      (check (dtype-name-pure 7) => "q4_k_m")
      (check (dtype-name-pure 10) => "mxfp4")
      (check (dtype-parse-pure "fp8_e4m3") => 4)
      (check (dtype-parse-pure "q4") => 2)
      (check (dtype-is-quantized-pure 4) => 1)
      (check (dtype-supports-0ulp-pure 4) => 1)

      ;; Lean Theorem 15 & Quint `invNoUnverified0UlpDispatch`:
      ;; Fast non-0ULP kernels are selected ONLY when require_0ulp=0 and strictly rejected under require_0ulp=1.
      (check (> (c-kont-registry-kernel-count 0) 0) => #t)
      (check (c-kont-registry-lookup-name 0 3 0 0 0 0 32) => "cpu_accelerate_sgemm_f32")
      (check (c-kont-registry-lookup-name 0 3 0 0 0 1 32) => "cpu_pairwise_gemm_f32_0ulp")
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-registry-lookup-name 1 3 1 0 1 0 64) => "mps_gemm_f16")
        (check (c-kont-registry-lookup-name 1 3 1 0 1 1 64) => "kont_msl_gemm_f16_0ulp_64x64_dirA")
        ;; Uncertified MXFP4 kernel on Metal is rejected under require_0ulp=1
        (check (c-kont-registry-lookup-name 1 3 10 0 0 1 1) => "")
        ;; Certified ADR-0019 parametric AMX tiled BF16/FP8_E4M3/Q8_0/Q4_K_M/Q6_K 0-ULP Metal kernels (kv_dtype=F16=1)
        (check (c-kont-registry-lookup-name 1 3 3 0 1 1 1) => "kont_msl_gemm_bf16_tiled")
        (check (c-kont-registry-lookup-name 1 3 4 0 1 1 1) => "kont_msl_gemm_fp8_e4m3_tiled")
        (check (c-kont-registry-lookup-name 1 3 6 0 1 1 1) => "kont_msl_gemm_q8_0_tiled")
        (check (c-kont-registry-lookup-name 1 3 7 0 1 1 1) => "kont_msl_gemm_q4_k_tiled")
        (check (c-kont-registry-lookup-name 1 3 8 0 1 1 1) => "kont_msl_gemm_q6_k_tiled")
        ;; ADR-0019 Quint #27 & Lean Thms 90-92: 5 dtypes x 11 batch sizes x aligned/unaligned N + fail-closed K
        (check (c-kont-verify-ext-quant-tiled-0ulp) => 1))

      ;; Lean Theorem 16 & Quint `invNoPlanUseAfterDestroy` + `invBackendIsolation`:
      ;; Hot-swap active plan while ticket is in flight; foreign backend ticket strictly rejected.
      (let* ((m (c-kont-model-create 2 64 4 2 128 64 4 2026))
             (bsz (c-kont-model-kv-block-bytes m))
             (arena (c-kont-arena-create 64 bsz))
             (cpu-eng (c-kont-engine-create "cpu" m arena 8 32))
             (bc (c-kont-batch-ctx-create m 8 32))
             (s0 (c-kont-seq-create arena 8))
             (p0 (c-kont-engine-active-plan-id cpu-eng)))
        (check (c-kont-engine-backend-name cpu-eng) => "cpu")
        (check (c-kont-engine-active-plan-refcount cpu-eng) => 1)
        (c-kont-batch-reset bc)
        (c-kont-batch-push-unmasked bc s0 0 1)
        (let ((t0 (c-kont-engine-batch-submit-async cpu-eng bc 1 1)))
          (check (and t0 (= (c-kont-engine-ticket-plan t0) p0)) => #t)
          (check (c-kont-engine-active-plan-refcount cpu-eng) => 2)
          ;; Hot-swap plan WHILE t0 is still pinned in flight!
          (check (c-kont-engine-hotswap-plan cpu-eng 0 1) => 1)
          (let ((p1 (c-kont-engine-active-plan-id cpu-eng)))
            (check (> p1 p0) => #t)
            (check (c-kont-engine-active-plan-refcount cpu-eng) => 1))
          ;; Cross-backend isolation: Metal engine MUST reject CPU ticket `t0`!
          (when (= (c-kont-backend-available "metal") 1)
            (let ((metal-eng (c-kont-engine-create "metal" m arena 8 32)))
              (check (c-kont-engine-batch-await metal-eng t0 bc) => 0)
              (c-kont-engine-destroy metal-eng)))
          ;; Retiring `t0` on owning CPU engine succeeds and releases old plan + COW pin cleanly.
          (check (c-kont-engine-batch-await cpu-eng t0 bc) => 1)
          (check (c-kont-engine-inflight-slots cpu-eng) => 0))
        (c-kont-seq-release-all s0)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy cpu-eng)
        (c-kont-arena-destroy arena)
        (c-kont-model-destroy m)))

    (test-case "151,936-vocab bitset, Q4_0 0-ULP GPU & lock-free stateless C11 BPE tokenizer parity"
      (when (= (c-kont-backend-available "metal") 1)
        (for-each
          (lambda (b)
            (check (= (c-kont-backend-verify-0ulp "metal" 3 1 896 b) 1) => #t)
            (check (= (c-kont-backend-verify-0ulp "metal" 3 1 1536 b) 1) => #t)
            (check (= (c-kont-backend-verify-0ulp "metal" 3 2 256 b) 1) => #t)
            (check (= (c-kont-backend-verify-0ulp "metal" 3 2 2048 b) 1) => #t)
            (check (= (c-kont-backend-verify-0ulp "metal" 3 2 2560 b) 1) => #t))
          '(8 12 16 24 32 48 64 128)))
      (let ((bs (c-kont-bitset-create 151936)))
        (c-kont-bitset-set-all bs)
        (c-kont-bitset-ban bs 42)
        (c-kont-bitset-ban bs 151645)
        (check (c-kont-bitset-popcount bs) => 151934)
        (c-kont-bitset-destroy bs))
      (let ((tok-path ".cache/models/Qwen2.5-3B-Instruct/tokenizer.json"))
        (when (file-exists? tok-path)
          (let* ((tok (c-kont-tok-load tok-path))
                 (prompt (string-append
                           "<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n"
                           "<|im_start|>user\nWhat is the capital of France? Answer in one short sentence.<|im_end|>\n"
                           "<|im_start|>assistant\n"))
                 (ids (c-kont-tok-encode-vector tok prompt))
                 (bs (c-kont-bitset-create 151936)))
            (check (vector-length ids) => 32)
            (check (vector-ref ids 0) => 151644)
            (check (c-kont-tok-decode-piece tok 785) => "The")
            ;; Multi-thread concurrent lock-free BPE encode verification (zero tok-mutex!)
            (let* ((threads
                    (map (lambda (_)
                           (spawn (lambda ()
                                    (let lp ((i 0))
                                      (if (< i 8)
                                        (and (equal? (c-kont-tok-encode-vector tok prompt) ids)
                                             (lp (+ i 1)))
                                        #t)))))
                         '(1 2 3 4)))
                   (all-ok? (andmap thread-join! threads)))
              (check all-ok? => #t))
            (c-kont-bitset-set-all bs)
            (let ((banned (+ (c-kont-tok-filter-bitset-ban-substr tok bs "price")
                             (c-kont-tok-filter-bitset-ban-substr tok bs "Price")
                             (c-kont-tok-filter-bitset-ban-substr tok bs "PRICE"))))
              (check banned => 26))
            (c-kont-bitset-destroy bs)
            (c-kont-tok-destroy tok)))))

    (test-case "Unified Engine 0-ULP invariance across chunked prefill, mixed-batch reordering, and mid-block COW fork"
      (let* ((m (c-kont-model-create 2 64 4 2 128 64 4 2026))
             (bsz (c-kont-model-kv-block-bytes m))
             (arena (c-kont-arena-create 64 bsz))
             (eng (c-kont-engine-create "auto" m arena 8 32))
             (bc (c-kont-batch-ctx-create m 8 32))
             (s-b1 (c-kont-seq-create arena 8))
             (toks '#(1 5 9 13 17 21))
             (s-chunk (c-kont-seq-create arena 8))
             (s-parent (c-kont-seq-create arena 8))
             (s-other1 (c-kont-seq-create arena 8))
             (s-other2 (c-kont-seq-create arena 8)))
        (let loop ((p 0))
          (when (< p 6)
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked bc s-b1 p (vector-ref toks p))
            (c-kont-engine-batch-exec eng bc 1 (if (= p 5) 1 0))
            (loop (+ p 1))))
        (let ((ref-tok (c-kont-batch-result-token bc 0))
              (ref-hash (c-kont-engine-batch-logits-fnv64 eng 0)))
          (c-kont-batch-reset bc)
          (c-kont-batch-push-unmasked bc s-chunk 0 1)
          (c-kont-batch-push-unmasked bc s-chunk 1 5)
          (c-kont-batch-push-unmasked bc s-chunk 2 9)
          (c-kont-batch-push-unmasked bc s-chunk 3 13)
          (c-kont-engine-batch-exec eng bc 1 0)
          (c-kont-batch-reset bc)
          (c-kont-batch-push-unmasked bc s-chunk 4 17)
          (c-kont-batch-push-unmasked bc s-chunk 5 21)
          (c-kont-engine-batch-exec eng bc 1 1)
          (check (c-kont-batch-result-token bc 1) => ref-tok)
          (check (c-kont-engine-batch-logits-fnv64 eng 1) => ref-hash)

          (c-kont-batch-reset bc)
          (c-kont-batch-push-unmasked bc s-parent 0 1)
          (c-kont-batch-push-unmasked bc s-parent 1 5)
          (c-kont-engine-batch-exec eng bc 1 0)
          (c-kont-batch-reset bc)
          (c-kont-batch-push-unmasked bc s-other1 0 33)
          (c-kont-batch-push-unmasked bc s-other2 0 44)
          (c-kont-engine-batch-exec eng bc 1 0)

          (c-kont-arena-reset-stats arena)
          (let* ((s-bad (c-kont-seq-fork s-parent))
                 (s-good (c-kont-seq-fork s-parent)))
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked bc s-bad 2 40)
            (c-kont-engine-batch-exec eng bc 1 1)
            (check (c-kont-arena-cow-copy-blocks arena) => 1)
            (check (c-kont-arena-cow-copy-bytes arena) => bsz)
            (c-kont-seq-release-all s-bad)

            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked bc s-other1 1 34)
            (c-kont-batch-push-unmasked bc s-good 2 9)
            (c-kont-batch-push-unmasked bc s-other2 1 45)
            (c-kont-engine-batch-exec eng bc 1 0)
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked bc s-other1 2 35)
            (c-kont-batch-push-unmasked bc s-other2 2 46)
            (c-kont-batch-push-unmasked bc s-good 3 13)
            (c-kont-engine-batch-exec eng bc 1 0)
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked bc s-other2 3 47)
            (c-kont-batch-push-unmasked bc s-good 4 17)
            (c-kont-engine-batch-exec eng bc 1 0)
            (c-kont-batch-reset bc)
            (c-kont-batch-push-unmasked bc s-other1 3 36)
            (c-kont-batch-push-unmasked bc s-other2 4 48)
            (c-kont-batch-push-unmasked bc s-good 5 21)
            (c-kont-engine-batch-exec eng bc 1 1)
            (check (c-kont-batch-result-token bc 2) => ref-tok)
            (check (c-kont-engine-batch-logits-fnv64 eng 2) => ref-hash)
            (check (c-kont-arena-cow-copy-blocks arena) => 2)
            (c-kont-seq-release-all s-good)))

        (c-kont-seq-release-all s-b1)
        (c-kont-seq-release-all s-chunk)
        (c-kont-seq-release-all s-parent)
        (c-kont-seq-release-all s-other1)
        (c-kont-seq-release-all s-other2)
        (check (c-kont-arena-live-blocks arena) => 0)
        (c-kont-batch-ctx-destroy bc)
        (c-kont-engine-destroy eng)
        (c-kont-arena-destroy arena)
        (c-kont-model-destroy m)))

    (test-case "ADR-0006 Step B zero-copy GGUF v3 multi-quant roundtrip, 0-ULP CPU/Metal, and Qwen3 QK-RMSNorm parity"
      (check (c-kont-format-parse "gguf") => 2)
      (check (c-kont-format-name 2) => "gguf")
      ;; Extended multi-quant 0-ULP GEMM parity on CPU and Metal
      (for-each
        (lambda (dt)
          (check (c-kont-backend-verify-0ulp "cpu" 3 dt 256 8) => 1)
          (when (= (c-kont-backend-available "metal") 1)
            (check (c-kont-backend-verify-0ulp "metal" 3 dt 256 8) => 1)))
        '(3 4 6 7 8))
      ;; Zero-copy mmap GGUF v3 roundtrip (BF16, FP8_E4M3, Q8_0, Q4_K_M, Q6_K)
      (for-each
        (lambda (dt)
          (check (c-kont-verify-gguf-roundtrip
                   (string-append "/tmp/kont-stepb-rt-" (number->string dt) ".gguf")
                   dt)
                 => 1))
        '(3 4 6 7 8))
      ;; Qwen3 per-head QK-RMSNorm CPU == Metal exact argmax parity via GGUF BF16
      (check (c-kont-verify-qwen3-qk-norm-parity
               (if (= (c-kont-backend-available "metal") 1) "metal" "cpu"))
             => 1))

    (test-case "ADR-0006 Step C & ADR-0008: P3 Fused Gate+Up+SwiGLU 0-ULP equivalence & Speculative COW verify parity"
      ;; Lean Theorem 27: Fused Gate+Up+SwiGLU == Unfused Gate+Up+SwiGLU (`memcmp == 0`)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-registry-lookup-name 1 6 1 0 1 1 1) => "kont_msl_fused_gate_up_swiglu_f16_0ulp")
        (check (c-kont-registry-lookup-name 1 6 2 0 1 1 1) => "kont_msl_fused_gate_up_swiglu_q4_0ulp")
        (for-each
          (lambda (b)
            (check (c-kont-verify-fused-swiglu-0ulp 1 128 256 b) => 1)
            (check (c-kont-verify-fused-swiglu-0ulp 2 128 256 b) => 1))
          '(1 5 8 16 32 48)))
      ;; Lean Theorems 18 & 26 + Quint Spec #7: Speculative COW verify matches serial B=1 bit-for-bit with 0 leaks!
      (check (c-kont-verify-speculative-cow-parity "cpu" 0) => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-speculative-cow-parity "metal" 0) => 1)
        (check (c-kont-verify-speculative-cow-parity "metal" 1) => 1)
        (check (c-kont-verify-speculative-cow-parity "metal" 2) => 1)))

    (test-case "Step D / ADR-0008: P3b Fused QKV & Q4 vec4 LM-Head 0-ULP + Multi-Branch COW Tree & Active Bitset Parity"
      (when (= (c-kont-backend-available "metal") 1)
        ;; Lean Theorem 31: Multi-row Q4_0 vec4 LM-Head bit-exact across B=1..16
        (check (c-kont-registry-lookup-name 1 7 2 0 1 1 1) => "kont_msl_lm_head_q4_vec4_0ulp")
        (check (c-kont-verify-q4-lm-head-vec4-0ulp 2048 128 5) => 1)
        (check (c-kont-verify-q4-lm-head-vec4-0ulp 2048 128 16) => 1)
        ;; Lean Theorems 32 & 42: Single-pass Fused QKV bit-exact with unfused Wq/Wk/Wv up to B=32 (Q4_0)
        (check (c-kont-verify-fused-qkv-0ulp 1 128 64 1) => 1)
        (check (c-kont-verify-fused-qkv-0ulp 1 128 64 5) => 1)
        (check (c-kont-verify-fused-qkv-0ulp 2 128 64 1) => 1)
        (check (c-kont-verify-fused-qkv-0ulp 2 128 64 5) => 1)
        (check (c-kont-verify-fused-qkv-0ulp 2 128 64 8) => 1)
        (check (c-kont-verify-fused-qkv-0ulp 2 128 64 16) => 1)
        (check (c-kont-verify-fused-qkv-0ulp 2 128 64 24) => 1)
        (check (c-kont-verify-fused-qkv-0ulp 2 128 64 32) => 1))
      ;; Quint Spec #8 & Lean Theorems 29-30: Multi-branch M=3 COW Speculative Tree + Active Bitset
      ;; matches serial masked B=1 decoding token-for-token AND raw FP32 logits FNV64 hash-for-hash with 0 leaks!
      (check (c-kont-verify-speculative-tree-cow-parity "cpu" 0) => 1)
      ;; Phase F / Quint Spec #10 & Lean Theorem 37: Coalesced Multi-Request Speculative Batching
      ;; matches independent serial B=1 token-for-token & logits FNV64 across shared repo spines!
      (check (c-kont-verify-coalesced-spec-batch-parity "cpu" 0) => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-speculative-tree-cow-parity "metal" 0) => 1)
        (check (c-kont-verify-speculative-tree-cow-parity "metal" 1) => 1)
        (check (c-kont-verify-speculative-tree-cow-parity "metal" 2) => 1)
        (check (c-kont-verify-speculative-tree-cow-parity "metal" 6) => 1)
        (check (c-kont-verify-coalesced-spec-batch-parity "metal" 0) => 1)
        (check (c-kont-verify-coalesced-spec-batch-parity "metal" 1) => 1)
        (check (c-kont-verify-coalesced-spec-batch-parity "metal" 2) => 1)
        (check (c-kont-verify-coalesced-spec-batch-parity "metal" 6) => 1)
        ;; Phase E1 / Quint Spec #9 & Lean Thms 35-36: Lineage-Shared Two-Phase Split-8 FlashGQA
        ;; matches B=1 1row_s8 bit-for-bit (`memcmp == 0`) across scrambled multi-repo batches!
        (for-each
          (lambda (b)
            (check (c-kont-verify-lineage-gqa-0ulp 64 b 1024 48) => 1)
            (check (c-kont-verify-lineage-gqa-0ulp 128 b 1024 48) => 1))
          '(2 5 10 16 32 48 128))
        ;; Phase L regression (>4K / >256 shared blocks sandwiched private-suffix 0-ULP check!):
        (check (c-kont-verify-lineage-gqa-0ulp 64 8 4224 64) => 1)
        (check (c-kont-verify-lineage-gqa-0ulp 128 8 4224 64) => 1)
        ;; Phase O2 regression (12K / 768 shared blocks long-context Lineage-GQA 0-ULP check!):
        (check (c-kont-verify-lineage-gqa-0ulp 64 8 12288 64) => 1)
        (check (c-kont-verify-lineage-gqa-0ulp 128 8 12288 64) => 1)
        ;; Phase H2 / Quint Spec #12 & Lean Thms 43-44: Lineage Trajectory Pool isolation + poison 0-ULP!
        (check (c-kont-verify-lineage-pool-isolation-and-0ulp "metal") => 1)
        ;; Phase J2 / Quint Spec #14 & Lean Thm 49: Selective Final-Token Logits coalesced prefill 0-ULP!
        (check (c-kont-verify-selective-logits-0ulp "metal") => 1)
        ;; Phase K2 / Quint Spec #15 & Lean Thm 51: Dual-Slot buf_logits[2] overlapped async 0-ULP!
        (check (c-kont-verify-dual-slot-logits-overlap-0ulp "metal") => 1)
        ;; Phase L1+L2 / Quint Spec #16 & Lean Thm 56: Adaptive chunk 0-ULP + zero-byte lazy CPU scratch!
        (check (c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch "metal") => 1)
        ;; Phase M1 / Quint Spec #17 & Lean Thm 57: Two-tier HBM<->DRAM offload/overwrite/restore 0-ULP!
        (check (c-kont-verify-two-tier-offload-0ulp "metal") => 1)
        ;; Phase N2 / Quint Spec #18 & Lean Thms 61-62: Concurrent disjoint-slab async prefetch 0-ULP!
        (check (c-kont-verify-async-prefetch-0ulp "metal") => 1))
      (check (c-kont-verify-lineage-pool-isolation-and-0ulp "cpu") => 1)
      (check (c-kont-verify-selective-logits-0ulp "cpu") => 1)
      (check (c-kont-verify-dual-slot-logits-overlap-0ulp "cpu") => 1)
      (check (c-kont-verify-adaptive-chunk-0ulp-and-lazy-scratch "cpu") => 1)
      (check (c-kont-verify-two-tier-offload-0ulp "cpu") => 1)
      (check (c-kont-verify-async-prefetch-0ulp "cpu") => 1)
      ;; Phase P1 / Quint Spec #20 & Lean Thms 66-67: Zero-Page-Fault Reusable Host-DRAM Slab Pool
      ;; multi-cycle reuse, cross-tenant overwrite, concurrent pthread restore & safe idle trim!
      (check (c-kont-verify-dram-pool-reuse-0ulp 128 16384 6) => 1)
      (check (c-kont-verify-dram-pool-reuse-0ulp 720 4096 4) => 1))

    (test-case "Portable multi-arch CPU SIMD Q4_0 microkernel, pthread row-parallel pool & cross-backend parity"
      (let ((isa (c-kont-cpu-simd-isa-name))
            (threads (c-kont-cpu-pool-thread-count))
            (dev (c-kont-backend-device-name "cpu")))
        (check (pair? (member isa '("arm64-neon" "x86_64-avx2-fma" "c11-scalar"))) => #t)
        (check (>= threads 1) => #t)
        (check dev => (string-append "Portable C11 SMP CPU (" isa ")")))
      ;; 4-way native C11 Q4_0 verifier: SIMD vs scalar ref, 1-row==4-row 0-ULP,
      ;; B=1==B=N 0-ULP, and threads=1==threads=pool 0-ULP (incl. non-mult-of-4 rows).
      (for-each
        (lambda (dim)
          (for-each
            (lambda (b)
              (check (c-kont-verify-cpu-simd-q4-parity dim b) => 1)
              (check (c-kont-backend-verify-0ulp "cpu" 3 2 dim b) => 1))
            '(1 4 8 16)))
        '(64 256 896))
      ;; Full Q4_0 Transformer + Speculative COW + Tree + Coalesced Batch parity on CPU SIMD!
      (check (c-kont-verify-speculative-cow-parity "cpu" 2) => 1)
      (check (c-kont-verify-speculative-tree-cow-parity "cpu" 2) => 1)
      (check (c-kont-verify-coalesced-spec-batch-parity "cpu" 2) => 1)
      ;; Optional live real-weights CPU vs Metal 12-token Q4_0 greedy decode parity
      (let* ((env-dir (getenv "KONTINUUM_PARITY_MODEL_DIR" #f))
             (mdir (if (and env-dir (file-exists? (string-append env-dir "/config.json")))
                     env-dir
                     ".cache/models/Qwen2.5-3B-Instruct")))
        (when (and (= (c-kont-backend-available "metal") 1)
                   (file-exists? (string-append mdir "/config.json"))
                   (file-exists? (string-append mdir "/tokenizer.json")))
          (let* ((m (c-kont-model-load mdir "auto" "q4_0" 16))
                 (tok (c-kont-tok-load (string-append mdir "/tokenizer.json")))
                 (prompt-ids (c-kont-tok-encode-vector tok "The capital of France is"))
                 (plen (vector-length prompt-ids))
                 (run-backend
                   (lambda (bname)
                     (let* ((bsz (c-kont-model-kv-block-bytes m))
                            (arena (c-kont-arena-create 64 bsz))
                            (eng (c-kont-engine-create bname m arena 16 128))
                            (bc (c-kont-batch-ctx-create m 16 128))
                            (seq (c-kont-seq-create arena 16))
                            (out (make-vector 12 0)))
                       (c-kont-batch-reset bc)
                       (let lp ((i 0))
                         (when (< i plen)
                           (c-kont-batch-push-unmasked bc seq i (vector-ref prompt-ids i))
                           (lp (+ i 1))))
                       (c-kont-engine-batch-exec eng bc 1 1)
                       (let ((t0 (c-kont-batch-result-token bc (- plen 1))))
                         (vector-set! out 0 t0)
                         (let dlp ((step 1) (cur t0))
                           (when (< step 12)
                             (c-kont-batch-reset bc)
                             (c-kont-batch-push-unmasked bc seq (+ plen step -1) cur)
                             (c-kont-engine-batch-exec eng bc 1 1)
                             (let ((nxt (c-kont-batch-result-token bc 0)))
                               (vector-set! out step nxt)
                               (dlp (+ step 1) nxt)))))
                       (c-kont-seq-release-all seq)
                       (c-kont-batch-ctx-destroy bc)
                       (c-kont-engine-destroy eng)
                       (c-kont-arena-destroy arena)
                       out))))
            (let ((cpu-toks (run-backend "cpu"))
                  (mtl-toks (run-backend "metal")))
              (check cpu-toks => mtl-toks))
            (c-kont-tok-destroy tok)
            (c-kont-model-destroy m)))))

    (test-case "ADR-0009 OS-neutral 6-backend hardware taxonomy (CPU/CUDA/Ascend/ROCm/Vulkan/Metal) & fail-closed isolation"
      (check (pair? (member (c-kont-host-os-name) '("linux" "darwin"))) => #t)
      (check (pair? (member (c-kont-host-arch-name) '("arm64" "x86_64" "riscv64"))) => #t)
      (check (c-kont-backend-count) => 6)
      ;; Huawei Ascend NPU aliases & metadata
      (check (c-kont-backend-parse "ascend") => 5)
      (check (c-kont-backend-parse "cann") => 5)
      (check (c-kont-backend-parse "npu") => 5)
      (check (c-kont-backend-parse "huawei") => 5)
      (check (c-kont-backend-name-of 5) => "ascend")
      (check (c-kont-backend-vendor "ascend") => "Huawei")
      (check (c-kont-backend-runtime-api "ascend") => "CANN/AscendCL")
      (check (c-kont-backend-device-class "ascend") => 3) ;; NPU
      (check (c-kont-backend-os-mask "ascend") => 1)      ;; Linux only
      ;; NVIDIA CUDA / AMD ROCm / Khronos Vulkan / Apple Metal / Portable CPU metadata
      (check (c-kont-backend-vendor "cuda") => "NVIDIA")
      (check (c-kont-backend-runtime-api "cuda") => "CUDA/cuBLAS/VMM")
      (check (c-kont-backend-device-class "cuda") => 1)   ;; DISCRETE_GPU
      (check (c-kont-backend-os-mask "cuda") => 1)        ;; Linux only
      (check (c-kont-backend-vendor "rocm") => "AMD")
      (check (c-kont-backend-os-mask "rocm") => 1)        ;; Linux only
      (check (c-kont-backend-vendor "vulkan") => "Khronos")
      (check (c-kont-backend-os-mask "vulkan") => 1)      ;; Linux only
      (check (c-kont-backend-vendor "metal") => "Apple")
      (check (c-kont-backend-device-class "metal") => 2)  ;; UNIFIED_GPU
      (check (c-kont-backend-os-mask "metal") => 2)       ;; Darwin only
      (check (c-kont-backend-vendor "cpu") => "Portable")
      (check (c-kont-backend-device-class "cpu") => 0)    ;; CPU
      (check (c-kont-backend-os-mask "cpu") => 3)         ;; Linux | Darwin (POSIX)
      ;; Cross-OS fail-closed check: Linux-only accelerators strictly unavailable on Darwin,
      ;; and Metal strictly unavailable on Linux.
      (when (string=? (c-kont-host-os-name) "darwin")
        (check (c-kont-backend-available "ascend") => 0)
        (check (c-kont-backend-available "cuda") => 0)
        (check (c-kont-backend-available "rocm") => 0))
      (when (string=? (c-kont-host-os-name) "linux")
        (check (c-kont-backend-available "metal") => 0)))

    (test-case "CPU backend real 0-ULP quantized GEMM verification across all 8 dtypes (no stub)"
      ;; KONT_OP_GEMM = 3; implemented dtypes: 0=F32, 1=F16, 2=Q4_0, 3=BF16, 4=FP8_E4M3, 6=Q8_0, 7=Q4_K_M, 8=Q6_K
      ;; Exercises 4-way oracle + 1-row==4-row (N=dim+3) + B=1==B=8 + forced multi-thread invariance.
      (for-each
        (lambda (dt)
          (check (c-kont-backend-verify-0ulp "cpu" 3 dt 256 8) => 1))
        '(0 1 2 3 4 6 7 8))
      ;; Verify non-multiple-of-4/8 SIMD remainder tails (K=19) for elementwise dtypes
      (for-each
        (lambda (dt)
          (check (c-kont-backend-verify-0ulp "cpu" 3 dt 19 4) => 1))
        '(0 1 3 4))
      ;; Unimplemented dtype (5=FP8_E5M2) must fail closed with 0
      (check (c-kont-backend-verify-0ulp "cpu" 3 5 256 4) => 0))

    (test-case "Phase 1 portable C11 deterministic sampler: seed invariance, mask, repetition_penalty, top_k/top_p & calibrated logprobs"
      ;; 1. SplitMix64 uniform reproducibility & range [0, 1)
      (let ((u1 (sampler-uniform-pure 42 0))
            (u2 (sampler-uniform-pure 42 0))
            (u3 (sampler-uniform-pure 42 1)))
        (check (= u1 u2) => #t)
        (check (and (>= u1 0.0) (< u1 1.0)) => #t)
        (check (not (= u1 u3)) => #t))
      ;; 2. Synthetic 4-token logits: [1.0, 3.0, 2.0, 3.0] -> lowest-id tie break picks token 1
      (let ((lg (f32vector 1.0 3.0 2.0 3.0))
            (hist (s32vector 1))
            (meta (make-f64vector 2 0.0))
            (tids (make-s32vector 20 0))
            (tlps (make-f64vector 20 0.0)))
        (let ((tok (c-kont-sample-logits-f32 lg 4 #f hist 0 0.0 1.0 0 1.0 42 0 4 meta tids tlps)))
          (check tok => 1)
          (check (s32vector-ref tids 0) => 1)
          (check (s32vector-ref tids 1) => 3)
          (check (= (inexact->exact (floor (f64vector-ref meta 1))) 4) => #t)
          (let ((psum (+ (exp (f64vector-ref tlps 0)) (exp (f64vector-ref tlps 1))
                         (exp (f64vector-ref tlps 2)) (exp (f64vector-ref tlps 3)))))
            (check (< (abs (- psum 1.0)) 1e-6) => #t)))
        ;; 3. Repetition penalty on token 1 (3.0 / 2.0 = 1.5) -> token 3 wins!
        (let ((tok-rp (c-kont-sample-logits-f32 lg 4 #f hist 1 0.0 1.0 0 2.0 42 0 2 meta tids tlps)))
          (check tok-rp => 3))
        ;; 4. Bitset mask banning tokens 1 and 3 -> token 2 wins and top_logprobs excludes banned!
        (let ((bs (c-kont-bitset-create 4)))
          (c-kont-bitset-clear-all bs)
          (c-kont-bitset-allow bs 0)
          (c-kont-bitset-allow bs 2)
          (let ((tok-m (c-kont-sample-logits-f32 lg 4 bs hist 0 0.0 1.0 0 1.0 42 0 4 meta tids tlps)))
            (check tok-m => 2)
            (check (= (inexact->exact (floor (f64vector-ref meta 1))) 2) => #t)
            (check (s32vector-ref tids 0) => 2)
            (check (s32vector-ref tids 1) => 0))
          (c-kont-bitset-destroy bs))
        ;; 5. Stochastic sampling: same seed gives identical draw; top_k=1 forces greedy; diverse seeds cover both tied peaks
        (let ((s-a (c-kont-sample-logits-f32 lg 4 #f hist 0 1.0 1.0 0 1.0 777 5 0 meta tids tlps))
              (s-b (c-kont-sample-logits-f32 lg 4 #f hist 0 1.0 1.0 0 1.0 777 5 0 meta tids tlps))
              (s-k1 (c-kont-sample-logits-f32 lg 4 #f hist 0 1.5 1.0 1 1.0 777 5 0 meta tids tlps)))
          (check s-a => s-b)
          (check s-k1 => 1))))

    (test-case "Phase Q1 (ADR-0012) COW-deduplicated HBM<->DRAM offload, reconvergent restore & write-split 0-ULP"
      ;; Verify K=2, 4, 8 sibling swarms across multi-cycle sync + concurrent pthread restore,
      ;; write-split isolation, exact refcount conservation, and zero-leak idle OS pool trim.
      (check (c-kont-verify-cow-dram-dedup-0ulp 2 32 4 4096 3) => 1)
      (check (c-kont-verify-cow-dram-dedup-0ulp 4 64 8 4096 3) => 1)
      (check (c-kont-verify-cow-dram-dedup-0ulp 8 24 2 2048 2) => 1)
      ;; Exact checksum parity between flat (dedup=0) and COW-dedup (dedup=1) micro-benchmark.
      (let ((cs-flat (c-kont-bench-cow-dram-dedup 4 32 4 4096 3 0))
            (cs-dedup (c-kont-bench-cow-dram-dedup 4 32 4 4096 3 1)))
        (check (> cs-flat 0) => #t)
        (check cs-dedup => cs-flat)))

    (test-case "ADR-0013 Stage 2 Unified Speculative Co-Execution (Byte-DFA + Seeded Sampling + Calibrated Logprobs + Unsat 0-ULP)"
      (for-each
        (lambda (dt)
          (check (c-kont-verify-spec-coexec-dfa-sampling-0ulp "cpu" dt) => 1)
          (when (= (c-kont-backend-available "metal") 1)
            (check (c-kont-verify-spec-coexec-dfa-sampling-0ulp "metal" dt) => 1)))
        '(0 1 2 6)))

    (test-case "ADR-0013 Stage 3A Sliced Pipelined HBM<->DRAM Offload/Restore, Partial-Abort Conservation & 0-ULP"
      (check (c-kont-verify-sliced-kv-tiering-0ulp 2 17 5 4096 4) => 1)
      (check (c-kont-verify-sliced-kv-tiering-0ulp 4 33 7 4096 8) => 1)
      (check (c-kont-verify-sliced-kv-tiering-0ulp 6 19 3 2048 5) => 1))

    (test-case "ADR-0013 Stage 4A Multi-Architecture (Qwen3 QK-RMSNorm & Llama-3) Safetensors+GGUF 0-ULP Parity"
      (check (c-kont-verify-multiarch-qwen3-llama3-0ulp "cpu") => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-multiarch-qwen3-llama3-0ulp "metal") => 1)))

    (test-case "ADR-0037 Official :clan/poo/testing/property Negative-Control Shrinking & Replay"
      (let* ((gen-n  (gen.generator-integer-range 0 1000))
             (spec-n (pbt.make-specification
                       (lambda (x) (and (exact-integer? x) (>= x 0) (<= x 1000)))
                       (lambda (x) x)))
             (rep    (pbt.check-property gen-n (lambda (x) (< x 17)) spec-n
                                         name: 'neg-control-shrink cases: 200 seed: 42)))
        (check (pbt.report-status rep) => 'failed)
        (check (pbt.report-counterexample rep) => 17)
        (check (pbt.report-minimal? rep) => #t)
        (check (pbt.replay-counterexample rep) => #f)))

    (test-case "ADR-0037 Official :clan/poo/testing/property/model Stateful PBT (80 traces x 20 live C11 COW ops)"
      (let* ((mod (.get Kernel substrate))
             (mdl (cow-arena-model))
             (tgen (model.trace-generator mdl draw-cow-cmd (lambda (_) '()) 20))
             (tspec (pbt.make-specification
                      (lambda (cmds) (model.valid-trace? mdl cmds))
                      (lambda (cmds) (length cmds))))
             (rep
              (pbt.check-property tgen
                (lambda (cmds)
                  (let* ((arena ((.get mod arena-create) 256 64))
                         (root  ((.get mod seq-create) arena 32))
                         (b0    (c-kont-seq-append-new-block root))
                         (live-seqs (box (list root))))
                    (try
                      (let ((tr
                             (model.check-trace mdl cmds
                               (lambda (run)
                                 (run
                                   (model.make-system
                                     (list root)
                                     (lambda (seqs cmd)
                                       (let* ((op  (car cmd)) (idx (cadr cmd)) (arg (caddr cmd))
                                              (seq (list-ref seqs idx))
                                              (nb  (c-kont-seq-block-count seq)))
                                         (case op
                                           ((append)
                                            (let ((bid (c-kont-seq-append-new-block seq)))
                                              (values seqs (if (>= bid 0) 'ok 'err))))
                                           ((fork)
                                            (let* ((ch ((.get mod seq-fork) seq))
                                                   (nxt (append seqs (list ch))))
                                              (set-box! live-seqs nxt)
                                              (values nxt (if ch 'ok 'err))))
                                           ((cow-tail)
                                            (let* ((old-id (c-kont-seq-block-at seq (- nb 1)))
                                                   (new-id (c-kont-seq-ensure-writable-block seq (- nb 1))))
                                              (values seqs (if (< new-id 0) 'err (if (= new-id old-id) 'in-place 'cow-split)))))
                                           ((cow-hist)
                                            (let* ((bi (modulo arg (- nb 1)))
                                                   (old-id (c-kont-seq-block-at seq bi))
                                                   (new-id (c-kont-seq-ensure-writable-block seq bi)))
                                              (values seqs (if (< new-id 0) 'err (if (= new-id old-id) 'in-place 'cow-split)))))
                                           ((rewind)
                                            (let* ((rw (c-kont-seq-fork-prefix seq arg))
                                                   (nxt (append seqs (list rw))))
                                              (set-box! live-seqs nxt)
                                              (values nxt (if rw 'ok 'err))))
                                           ((release)
                                            ((.get mod seq-release-all!) seq)
                                            (let ((nxt (cow-list-drop-at seqs idx)))
                                              (set-box! live-seqs nxt)
                                              (values nxt 'ok))))))
                                     (lambda (seqs)
                                       (cons (length seqs) ((.get mod arena-live-blocks) arena)))))))))
                        (for-each (lambda (s) ((.get mod seq-release-all!) s)) (unbox live-seqs))
                        (set-box! live-seqs '())
                        (let ((end-live ((.get mod arena-live-blocks) arena)))
                          (and (>= b0 0) (model.trace-report-matched? tr) (= end-live 0))))
                      (finally
                        (for-each (lambda (s) ((.get mod seq-release-all!) s)) (unbox live-seqs))
                        ((.get mod arena-destroy!) arena)))))
                tspec
                name: 'c11-cow-arena-stateful-model
                cases: 80 seed: 20260437)))
        (require-passed rep)))))
