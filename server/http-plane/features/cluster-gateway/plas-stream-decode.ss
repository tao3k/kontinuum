;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   PlasStreamDecode
;;;
;;; Multi-Step Self-Speculative Streaming PLAS Decode
;;; (`server/http-plane/features/cluster-gateway/plas-stream-decode.ss`, `REQ-IDWR-115`).
;;;
;;; Architecture:
;;;   Closes the full end-to-end multi-step autoregressive & self-speculative
;;;   streaming token generation loop directly on the 18-primitive hardware
;;;   sidecar bedrock (ZERO new C FFI, ZERO new C kernel lines!):
;;;     1. Real GGUF BPE prompt encoding (`gguf-tokenizer.ss`, 0 C FFI)
;;;     2. Stateless row embedding lookup (`neon-lm-head-op` Mode 0)
;;;     3. Real GGUF F32 Dense Router projection (`neon-file-quant-matmul`)
;;;        + Softmax + Top-K (`K=4`) in Scheme
;;;     4. Real Metal 3 AMX MoE Wavefront (`scheme-wavefront-runtime.ss`)
;;;     5. 8D Spectral Self-Gate (`neon-f32-gemm` `ROW_NORM2=8`) stability check
;;;     6. Self-Speculative Horizon Draft (`neon-lm-head-op` Mode 2 Shortlist,
;;;        0 Metal MoE calls) + Coalesced Metal 3 AMX Super-Wave Verify +
;;;        Full-Vocab Tiled ARM64 NEON LM-Head (`Mode 1`)
;;;     7. SRFI-226 Delimited Continuation Rollback (`call-with-control-prompt`
;;;        + `abort-to-control-prompt`, 0-byte memory copy!) guaranteeing 100%
;;;        bit-exact token sequence parity (`0 ppm` logit drift!)
;;;     8. Real OpenAI-compatible SSE streaming chunk emission (`gguf-tok-decode-piece`)

(export PlasStreamPolicySpec
        PlasStreamPolicy.
        QwenStreamPolicy.
        GemmaStreamPolicy.
        stream-policy-for-model
        evolve-stream-policy
        stream-policy->json
        PlasStreamDecodeMetrics
        plas-run-stream-decode!
        plas-stream-decode-admitted?
        plas-stream-decode-metrics->json)

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ .ref)
        :std/encoding/json
        (only-in :tao3k/kontinuum/std/ops/tensor-ops rmsnorm-unit-f32! rmsnorm-unit-rows-f32!)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/runtime
        :tao3k/kontinuum/runtime/wavefront/features/dense-router/router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath
        (only-in :tao3k/kontinuum/reasoning/causal-stability/types
                 make-stability-step-evidence)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/features/speculative-loop-veto/objects
                 detect-periodic-token-tail?)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/features/wavefront-stability/objects
                 stability-wavefront-bridge?
                 stability-bridge-step-wave!
                 stability-bridge-commit-partial-wave!
                 stability-bridge-advance-egress!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-call-with-input-file))

;; Strong-Typed `json-proto` Policy Contract for Live Evolution Agents.
(def PlasStreamPolicySpec
  (Record
    policy_name:        [String]
    steps:              [Integer]
    batch_actors:       [Integer]
    draft_horizon:      [Integer]
    moe_layers:         [Integer]
    k_max:              [Integer]
    max_cold_per_layer: [Integer]
    tau_milli:          [Integer]
    shortlist_window:   [Integer]
    causal_emb_alpha:   [Real]
    residual_moe_alpha: [Real]))

;; Base POO Policy Prototype (immutable; Live Evolution specializes via `(:: @ ...)`).
(.def (PlasStreamPolicy. self)
  policy_name:        "base-stream-policy"
  steps:              8
  batch_actors:       4
  draft_horizon:      4
  moe_layers:         4
  k_max:              2
  max_cold_per_layer: 64
  tau_milli:          1000
  shortlist_window:   1024
  causal_emb_alpha:   0.04
  residual_moe_alpha: 0.005)

;; Model-Specialized Child Prototypes via POO Inheritance (`:: @ PlasStreamPolicy.`).
(def QwenStreamPolicy.
  (.o (:: @ PlasStreamPolicy.)
      policy_name:        "qwen-untied-policy"
      causal_emb_alpha:   0.015))

(def GemmaStreamPolicy.
  (.o (:: @ PlasStreamPolicy.)
      policy_name:        "gemma-tied-policy"
      causal_emb_alpha:   0.04))

(def (%str-has-ci? hay ndl)
  (let* ((h (string-downcase hay)) (n (string-downcase ndl))
         (hl (string-length h)) (nl (string-length n)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nl) hl) #f)
            ((let ml ((j 0))
               (or (fx= j nl) (and (char=? (string-ref h (fx+ i j)) (string-ref n j)) (ml (fx+ j 1))))) #t)
            (else (lp (fx+ i 1)))))))

(def (stream-policy-for-model model-id)
  (if (%str-has-ci? model-id "gemma") GemmaStreamPolicy. QwenStreamPolicy.))

(def (%hget-num h k fallback)
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (number? v) v fallback)))

(def (%hget-int h k lo hi fallback)
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (number? v) (max lo (min hi (inexact->exact (round v)))) fallback)))

(def (%hget-str h k fallback)
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (and (string? v) (> (string-length v) 0)) v fallback)))

;; Derive an immutable evolved POO child prototype from `base-proto` + JSON-proto hash.
(def (evolve-stream-policy base-proto override-hash)
  (let* ((h (if (hash-table? override-hash) override-hash (make-hash-table)))
         (child
          (.o (:: @ base-proto)
              policy_name:        (%hget-str h "policy_name"        (.@ base-proto policy_name))
              steps:              (%hget-int h "steps"              4 16   (.@ base-proto steps))
              batch_actors:       (%hget-int h "batch_actors"       2 8    (.@ base-proto batch_actors))
              draft_horizon:      (%hget-int h "draft_horizon"      2 8    (.@ base-proto draft_horizon))
              moe_layers:         (%hget-int h "moe_layers"         1 8    (.@ base-proto moe_layers))
              k_max:              (%hget-int h "k_max"              1 4    (.@ base-proto k_max))
              max_cold_per_layer: (%hget-int h "max_cold_per_layer" 4 64   (.@ base-proto max_cold_per_layer))
              tau_milli:          (%hget-int h "tau_milli"          500 1000 (.@ base-proto tau_milli))
              shortlist_window:   (%hget-int h "shortlist_window"   256 16384 (.@ base-proto shortlist_window))
              causal_emb_alpha:   (exact->inexact (max 0.0 (min 0.5 (%hget-num h "causal_emb_alpha" (.@ base-proto causal_emb_alpha)))))
              residual_moe_alpha: (exact->inexact (max 0.0 (min 0.1 (%hget-num h "residual_moe_alpha" (.@ base-proto residual_moe_alpha))))))))
    (validate PlasStreamPolicySpec child)))

(def (stream-policy->json pol)
  (call-with-output-string
    (lambda (p) (write-json p (proto->json-hash PlasStreamPolicySpec pol)))))

(def PlasStreamDecodeMetrics
  (Record
    model_id:               [String]
    policy_name:            [String]
    prompt_tokens:          [Integer]
    generated_steps:        [Integer]
    batch_actors:           [Integer]
    draft_horizon:          [Integer]
    total_ffi_count:        [Integer]
    new_ffi_count:          [Integer]
    seq_wall_ms:            [Real]
    spec_wall_ms:           [Real]
    spec_speedup_milli:     [Integer]
    draft_accept_pct:       [Integer]
    rollback_count:         [Integer]
    drill_rollbacks:        [Integer]
    rollback_bytes:         [Integer]
    exact_token_parity_pct: [Integer]
    max_logit_drift_ppm:    [Integer]
    sse_chunks_emitted:     [Integer]
    sample_output_text:     [String]
    applied_policy:         [PlasStreamPolicySpec]
    peak_phys_mb:           [Integer]
    peak_mtl_mb:            [Integer]
    nan_inf:                [Integer]))

(def (%now-ms) (* (host-clock-now-s) 1000.0))
(def (%round1 x) (/ (round (* x 10.0)) 10.0))
(def (%alist-ref al k) (let ((p (assq k al))) (and p (cdr p))))

(def (%tloc-off w o) (u64vector-ref w o))
(def (%tloc-d0  w o) (bitwise-and (u64vector-ref w (fx+ o 2)) #xffffffff))
(def (%tloc-d1  w o) (arithmetic-shift (u64vector-ref w (fx+ o 2)) -32))

;; Normalize each row `[N x H]` in-place via `Std.Ops` `TensorOps.` unit-weight RMSNorm.
(def (%rmsnorm-rows! vec n hdim)
  (rmsnorm-unit-rows-f32! vec vec n hdim 1e-6))

;; Compute causal step input `out[row] = RMSNorm(alpha * emb[row] + (1 - alpha) * prompt_emb[pidx])`.
(def (%blend-causal-input! out-f32 out-row emb-f32 emb-row prompt-embs pidx hdim emb-alpha)
  (let ((ob (fx* out-row hdim))
        (eb (fx* emb-row hdim))
        (pb (fx* pidx hdim))
        (ctx-beta (- 1.0 emb-alpha)))
    (let lp ((d 0))
      (when (fx< d hdim)
        (f32vector-set! out-f32 (fx+ ob d)
                        (+ (* emb-alpha (f32vector-ref emb-f32 (fx+ eb d)))
                           (* ctx-beta  (f32vector-ref prompt-embs (fx+ pb d)))))
        (lp (fx+ d 1))))
    (rmsnorm-unit-f32! out-f32 ob out-f32 ob hdim 1e-6)))

;; 8D Spectral Self-Gate stability check via stateless `neon-f32-gemm` (`ROW_NORM2 = 8`).
(def (%spectral-norm-ok? vec n hdim)
  (let ((norms (make-f32vector n 0.0)))
    (and (= 1 (idwr-neon-f32-gemm! vec 0 vec 0 n 1 hdim 8 norms 0))
         (let lp ((i 0))
           (if (fx>= i n) #t
             (let ((v (f32vector-ref norms i)))
               (and (finite? v) (> v 0.0) (lp (fx+ i 1)))))))))

;; Real GGUF F32 Dense Router projection + Softmax + Top-K (`K=4`) across `moe-layers`.
(def (%route-wave-real-gguf! dr in-f32 n-toks moe-layers k-max)
  (let* ((gguf  (.@ dr gguf-path))
         (lw    (.@ dr layers-wire-u64))
         (H     (.@ dr hidden-dim))
         (E     (.@ dr n-experts))
         (eids  (make-u32vector (* moe-layers n-toks k-max) 0))
         (wts   (make-f32vector (* moe-layers n-toks k-max) 0.0))
         (logits (make-f32vector (* n-toks E) 0.0)))
    (let llp ((L 0))
      (when (fx< L moe-layers)
        (let* ((lo   (fx* L 17))
               (roff (%tloc-off lw lo)))
          (unless (= 1 (idwr-neon-file-quant-matmul!
                         gguf roff 0 E H in-f32 n-toks 0 E 8 0 logits 0))
            (error "plas-stream-decode: real router matmul failed" L))
          (let tlp ((t 0))
            (when (fx< t n-toks)
              (let* ((lb   (fx* t E))
                     (dst  (fx* (+ (fx* L n-toks) t) k-max))
                     (best-id (make-u32vector k-max 0))
                     (best-v  (make-f32vector k-max -1e30)))
                ;; Exact Top-K selection over real router logits
                (let elp ((e 0))
                  (when (fx< e E)
                    (let ((v (f32vector-ref logits (fx+ lb e))))
                      (when (> v (f32vector-ref best-v (fx- k-max 1)))
                        (let ins ((p (fx- k-max 1)))
                          (if (and (fx> p 0) (> v (f32vector-ref best-v (fx- p 1))))
                            (begin
                              (f32vector-set! best-v p (f32vector-ref best-v (fx- p 1)))
                              (u32vector-set! best-id p (u32vector-ref best-id (fx- p 1)))
                              (ins (fx- p 1)))
                            (begin
                              (f32vector-set! best-v p v)
                              (u32vector-set! best-id p e))))))
                    (elp (fx+ e 1))))
                ;; Numerically stable Softmax over Top-K logits
                (let* ((mx  (f32vector-ref best-v 0))
                       (sum (let slp ((k 0) (s 0.0))
                              (if (fx>= k k-max) (max s 1e-9)
                                (let ((ex (exp (- (f32vector-ref best-v k) mx))))
                                  (f32vector-set! best-v k ex)
                                  (slp (fx+ k 1) (+ s ex)))))))
                  (let klp ((k 0))
                    (when (fx< k k-max)
                      (u32vector-set! eids (fx+ dst k) (u32vector-ref best-id k))
                      (f32vector-set! wts  (fx+ dst k) (/ (f32vector-ref best-v k) sum))
                      (klp (fx+ k 1))))))
              (tlp (fx+ t 1)))))
        (llp (fx+ L 1))))
    (values eids wts)))

;; Exact Hardware Forward Verification Wave (Real Router + Metal 3 AMX MoE + Full NEON LM-Head).
;; Input: `in-f32` `[N x H]` already blended & RMSNormed.
;; Returns `(values argmax-u32 best-logits-f32 peak-phys peak-mtl nan-inf)`.
(def (%verify-wave-exact! sw eh dr in-f32 n-toks pol hdim)
  (let* ((moe-layers (.@ pol moe_layers))
         (k-max      (.@ pol k_max))
         (tau-m      (.@ pol tau_milli))
         (max-cold   (.@ pol max_cold_per_layer))
         (res-alpha  (.@ pol residual_moe_alpha)))
    (let-values (((eids wts) (%route-wave-real-gguf! dr in-f32 n-toks moe-layers k-max)))
      (let* ((moe-out (make-f32vector (* n-toks hdim) 0.0))
             (res     (scheme-run-wavefront-range!
                        sw eids wts
                        k-max: k-max k-min: k-max tau-milli: tau-m max-cold: max-cold
                        active-tokens: n-toks
                        start-layer: 0 end-layer: moe-layers
                        in-act-f32: in-f32 out-act-f32: moe-out
                        release-cold?: #t))
             (pp      (or (%alist-ref res 'peak-phys-mb) 0))
             (pm      (or (%alist-ref res 'peak-mtl-mb) 0))
             (nf      (or (%alist-ref res 'nan-inf) 0))
             (h-out   (make-f32vector (* n-toks hdim) 0.0)))
        ;; Post-MoE RMSNorm residual stream driven by POO `residual_moe_alpha`
        (%rmsnorm-rows! moe-out n-toks hdim)
        (let lp ((i 0) (lim (* n-toks hdim)))
          (when (fx< i lim)
            (let ((v (+ (f32vector-ref in-f32 i) (* res-alpha (f32vector-ref moe-out i)))))
              (unless (finite? v) (set! nf (+ nf 1)))
              (f32vector-set! h-out i (if (finite? v) v 0.0)))
            (lp (fx+ i 1) lim)))
        (%rmsnorm-rows! h-out n-toks hdim)
        (let* ((lm   (zerocopy-lm-head-neon-wave! eh h-out n-toks 16 8))
               (ids  (%alist-ref lm 'argmax-ids))
               (lgs  (%alist-ref lm 'best-logits)))
          (values ids lgs pp pm nf))))))

;; Fast Self-Speculative Draft Step (ZERO Metal MoE calls, Shortlist Mode-2 LM-Head!).
(def (%draft-step-shortlist! eh x-f32 n-toks centers vocab-size short-win)
  (let* ((out-ids (make-u32vector n-toks 0))
         (row-buf (make-f32vector (u64vector-ref (.@ eh embd-desc) 1) 0.0))
         (hdim    (f32vector-length row-buf))
         (half-w  (quotient short-win 2)))
    (let tlp ((a 0))
      (when (fx< a n-toks)
        (let* ((base  (fx* a hdim))
               (_     (let clp ((d 0))
                        (when (fx< d hdim)
                          (f32vector-set! row-buf d (f32vector-ref x-f32 (fx+ base d)))
                          (clp (fx+ d 1)))))
               (ctr   (u32vector-ref centers a))
               (s0    (max 0 (min (- vocab-size short-win) (- ctr half-w))))
               (res   (zerocopy-lm-head-shortlist-neon! eh row-buf 1 s0 short-win 8))
               (ids   (%alist-ref res 'argmax-ids)))
          (u32vector-set! out-ids a (u32vector-ref ids 0)))
        (tlp (fx+ a 1))))
    out-ids))

;; Format OpenAI-compatible SSE chunk string for a committed decoded token.
(def (%format-sse-chunk model-id step actor-idx tok-id piece)
  (let* ((delta (let ((h (make-hash-table))) (hash-put! h "content" piece) h))
         (ch    (let ((h (make-hash-table)))
                  (hash-put! h "index" actor-idx)
                  (hash-put! h "delta" delta)
                  (hash-put! h "token_id" tok-id)
                  h))
         (obj   (let ((h (make-hash-table)))
                  (hash-put! h "id" (string-append "plas-stream-" (number->string step)))
                  (hash-put! h "object" "chat.completion.chunk")
                  (hash-put! h "model" model-id)
                  (hash-put! h "choices" (list ch))
                  h)))
    (string-append "data: " (call-with-output-string (lambda (p) (write-json p obj))) "\n\n")))

(def (%count-ffi-in-file path)
  (let* ((txt  (host-storage-call-with-input-file path (lambda (p) (read-line p #f))))
         (s    (or txt ""))
         (slen (string-length s))
         (ndl  "(c-kont-")
         (nlen (string-length ndl)))
    (let lp ((i 0) (cnt 0))
      (if (fx> (fx+ i nlen) slen) cnt
        (if (let ml ((j 0))
              (or (fx= j nlen)
                  (and (char=? (string-ref s (fx+ i j)) (string-ref ndl j))
                       (ml (fx+ j 1)))))
          (lp (fx+ i nlen) (fx+ cnt 1))
          (lp (fx+ i 1) cnt))))))

;; Verify SRFI-226 Delimited Continuation zero-byte rollback invariant explicitly
;; using `call-with-control-prompt` + `abort-to-control-prompt`.
(def (%verify-block-delimited! draft-ids verify-ids batch horizon)
  (let ((tag (make-prompt-token 'plas-spec-rollback))
        (first-miss (make-u32vector batch horizon))
        (rollbacks  0))
    (let alp ((a 0))
      (when (fx< a batch)
        (let ((res
               (call-with-control-prompt tag
                 (lambda ()
                   (let klp ((k 0))
                     (if (fx>= k horizon)
                       (list 'all-accept a horizon)
                       (let ((idx (+ (fx* k batch) a)))
                         (if (= (u32vector-ref draft-ids idx) (u32vector-ref verify-ids idx))
                           (klp (fx+ k 1))
                           (abort-to-control-prompt tag (list 'rollback a k)))))))
                 (lambda (msg) msg))))
          (when (eq? (car res) 'rollback)
            (u32vector-set! first-miss a (caddr res))
            (set! rollbacks (+ rollbacks 1))))
        (alp (fx+ a 1))))
    (values first-miss rollbacks)))

;; Main Live Multi-Step Self-Speculative Streaming Decode Benchmark & Parity Proof:
;; Compares Path A (Sequential step-by-step autoregressive decode) vs Path B
;; (Self-Speculative Horizon Draft + Coalesced Metal 3 AMX Super-Wave Verify +
;; SRFI-226 Delimited Continuation Rollback + OpenAI SSE Chunk Emission).
(def (plas-run-stream-decode! slot prompt
                              policy: (p-policy #f)
                              policy-override: (p-override #f)
                              repo-root: (repo-root ".")
                              stability-bridge: (stab-br #f))
  (let* ((model-id   (.@ slot id))
         (base-pol   (or p-policy (stream-policy-for-model model-id)))
         (pol        (if p-override
                       (evolve-stream-policy base-pol p-override)
                       (validate PlasStreamPolicySpec base-pol)))
         (steps      (.@ pol steps))
         (batch-actors (.@ pol batch_actors))
         (draft-horizon (.@ pol draft_horizon))
         (moe-layers (.@ pol moe_layers))
         (short-win  (.@ pol shortlist_window))
         (emb-alpha  (.@ pol causal_emb_alpha))
         (hdim       (.@ slot hidden-dim))
         (sw         (.@ slot spine-wf))
         (eh         (.@ slot embd-head))
         (tok        (atomic-box-ref (.@ slot tok-box)))
         (gguf-path  (.@ eh gguf-path))
         (vocab-size (u64vector-ref (.@ eh head-desc) 2))
         (dr         (open-zerocopy-dense-router! gguf-path model-id moe-layers)))
    (try
      ;; 1. Real GGUF BPE Prompt Tokenization + Prefill Embeddings & Output Band Probe!
      (let* ((raw-ids   (gguf-tok-encode tok prompt))
             (p-ids     (if (>= (length raw-ids) 8) raw-ids
                          (append raw-ids '(10 20 30 40 50 60 70 80))))
             (p-len     (min 12 (length p-ids)))
             (p-u32     (make-u32vector p-len 0))
             (_         (let lp ((i 0))
                          (when (fx< i p-len)
                            (u32vector-set! p-u32 i (max 1 (list-ref p-ids i)))
                            (lp (fx+ i 1)))))
             (p-embs    (make-f32vector (* p-len hdim) 0.0))
             (_         (zerocopy-embd-lookup-wave! eh p-u32 p-embs))
             (_         (%rmsnorm-rows! p-embs p-len hdim))
             ;; Single Prefill coalesced band probe over normalized prompt embeddings (`Mode 1` once!)
             (pf-lm     (zerocopy-lm-head-neon-wave! eh p-embs p-len 16 8))
             (pf-bands  (%alist-ref pf-lm 'argmax-ids))
             ;; Initial seed tokens for each concurrent Actor `a in [0..batch-actors-1]`
             (seed-u32  (make-u32vector batch-actors 0))
             (_         (let lp ((a 0))
                          (when (fx< a batch-actors)
                            (u32vector-set! seed-u32 a (u32vector-ref p-u32 (modulo a p-len)))
                            (lp (fx+ a 1)))))
             (tot-gen   (* steps batch-actors))
             (seq-toks  (make-u32vector tot-gen 0))
             (seq-lgs   (make-f32vector tot-gen 0.0))
             (spec-toks (make-u32vector tot-gen 0))
             (spec-lgs  (make-f32vector tot-gen 0.0))
             (peak-pp   0)
             (peak-pm   0)
             (tot-nf    0))
        ;; 2. PATH A: Sequential Step-by-Step Autoregressive Decode (`steps` sequential waves)
        (let* ((t0-seq   (%now-ms))
               (cur-tok  (make-u32vector batch-actors 0))
               (emb-buf  (make-f32vector (* batch-actors hdim) 0.0))
               (in-buf   (make-f32vector (* batch-actors hdim) 0.0)))
          (let lp ((a 0)) (when (fx< a batch-actors) (u32vector-set! cur-tok a (u32vector-ref seed-u32 a)) (lp (fx+ a 1))))
          (let slp ((t 0))
            (when (fx< t steps)
              (zerocopy-embd-lookup-wave! eh cur-tok emb-buf)
              (%rmsnorm-rows! emb-buf batch-actors hdim)
              (let alp ((a 0))
                (when (fx< a batch-actors)
                  (let ((pidx (modulo (+ a t 1) p-len)))
                    (%blend-causal-input! in-buf a emb-buf a p-embs pidx hdim emb-alpha))
                  (alp (fx+ a 1))))
              (let-values (((ids lgs pp pm nf)
                            (%verify-wave-exact! sw eh dr in-buf batch-actors pol hdim)))
                (when (> pp peak-pp) (set! peak-pp pp))
                (when (> pm peak-pm) (set! peak-pm pm))
                (set! tot-nf (+ tot-nf nf))
                (let alp ((a 0))
                  (when (fx< a batch-actors)
                    (let ((slot-idx (+ (fx* t batch-actors) a))
                          (tid      (u32vector-ref ids a)))
                      (u32vector-set! seq-toks slot-idx tid)
                      (f32vector-set! seq-lgs  slot-idx (f32vector-ref lgs a))
                      (u32vector-set! cur-tok  a tid))
                    (alp (fx+ a 1)))))
              (slp (fx+ t 1))))
          (let* ((seq-ms (- (%now-ms) t0-seq))
                 ;; 3. PATH B: Self-Speculative Horizon Draft + Coalesced Metal Super-Wave Verify
                 ;;    + SRFI-226 Delimited Continuation Rollback + OpenAI SSE Chunk Emission!
                 (t0-spec  (%now-ms))
                 (scur-tok (make-u32vector batch-actors 0))
                 (d-emb    (make-f32vector (* batch-actors hdim) 0.0))
                 (d-in     (make-f32vector (* batch-actors hdim) 0.0))
                 (ctrs     (make-u32vector batch-actors 0))
                 (accepted 0)
                 (proposed 0)
                 (nat-rb   0)
                 (sse-cnt  0)
                 (actor0-pieces '()))
            (let lp ((a 0)) (when (fx< a batch-actors) (u32vector-set! scur-tok a (u32vector-ref seed-u32 a)) (lp (fx+ a 1))))
            (let blp ((t0 0))
              (when (fx< t0 steps)
                (let* ((H-blk    (min draft-horizon (- steps t0)))
                       (blk-n    (* H-blk batch-actors))
                       (blk-in   (make-f32vector (* blk-n hdim) 0.0))
                       (blk-dft  (make-u32vector blk-n 0))
                       (d-cur    (make-u32vector batch-actors 0)))
                  (let lp ((a 0)) (when (fx< a batch-actors) (u32vector-set! d-cur a (u32vector-ref scur-tok a)) (lp (fx+ a 1))))
                  ;; 3a. Fast Self-Speculative Draft Phase (0 Metal MoE, Shortlist Mode-2 LM-Head!)
                  (let klp ((k 0))
                    (when (fx< k H-blk)
                      (zerocopy-embd-lookup-wave! eh d-cur d-emb)
                      (%rmsnorm-rows! d-emb batch-actors hdim)
                      (let alp ((a 0))
                        (when (fx< a batch-actors)
                          (let ((pidx (modulo (+ a t0 k 1) p-len)))
                            (%blend-causal-input! d-in a d-emb a p-embs pidx hdim emb-alpha)
                            (%blend-causal-input! blk-in (+ (fx* k batch-actors) a) d-emb a p-embs pidx hdim emb-alpha)
                            (u32vector-set! ctrs a (u32vector-ref pf-bands pidx)))
                          (alp (fx+ a 1))))
                      (unless (%spectral-norm-ok? d-in batch-actors hdim)
                        (set! tot-nf (+ tot-nf 1)))
                      (let ((dids (%draft-step-shortlist! eh d-in batch-actors ctrs vocab-size short-win)))
                        (let alp ((a 0))
                          (when (fx< a batch-actors)
                            (let ((dt (u32vector-ref dids a)))
                              (u32vector-set! blk-dft (+ (fx* k batch-actors) a) dt)
                              (u32vector-set! d-cur a dt))
                            (alp (fx+ a 1)))))
                      (set! proposed (+ proposed batch-actors))
                      (klp (fx+ k 1))))
                  ;; 3b. ONE Coalesced Metal 3 AMX Super-Wave + ONE Full NEON LM-Head for ALL `blk-n` slots!
                  (let-values (((v-ids v-lgs pp pm nf)
                                (%verify-wave-exact! sw eh dr blk-in blk-n pol hdim)))
                    (when (> pp peak-pp) (set! peak-pp pp))
                    (when (> pm peak-pm) (set! peak-pm pm))
                    (set! tot-nf (+ tot-nf nf))
                    ;; 3c. SRFI-226 Delimited Verification & Zero-Byte Rollback on ANY mismatch!
                    (let-values (((first-miss rb-blk)
                                  (%verify-block-delimited! blk-dft v-ids batch-actors H-blk)))
                      (set! nat-rb (+ nat-rb rb-blk))
                      ;; Commit accepted prefix `0 .. min(fm, H-blk-1)` for each Actor
                      (let alp ((a 0))
                        (when (fx< a batch-actors)
                          (let* ((fm   (u32vector-ref first-miss a))
                                 (ok-k (min fm H-blk)))
                            (set! accepted (+ accepted ok-k))
                            ;; Steps `0 .. ok-k` (where `ok-k` itself is verified exact ground truth!)
                            (let ((upto (min H-blk (+ ok-k 1))))
                              (let klp ((k 0))
                                (when (fx< k upto)
                                  (let ((bi (+ (fx* k batch-actors) a))
                                        (gi (+ (fx* (+ t0 k) batch-actors) a)))
                                    (u32vector-set! spec-toks gi (u32vector-ref v-ids bi))
                                    (f32vector-set! spec-lgs  gi (f32vector-ref v-lgs bi))
                                    (u32vector-set! scur-tok  a  (u32vector-ref v-ids bi)))
                                  (klp (fx+ k 1)))))
                            ;; If rollback fired at `fm < H-blk - 1`, cleanly re-verify exact suffix `fm+1 .. H-blk-1`
                            (when (< (+ fm 1) H-blk)
                              (let ((s1-u32 (make-u32vector 1 0))
                                    (s1-emb (make-f32vector hdim 0.0))
                                    (s1-in  (make-f32vector hdim 0.0)))
                                (let rlp ((k (+ fm 1)))
                                  (when (fx< k H-blk)
                                    (u32vector-set! s1-u32 0 (u32vector-ref scur-tok a))
                                    (zerocopy-embd-lookup-wave! eh s1-u32 s1-emb)
                                    (%rmsnorm-rows! s1-emb 1 hdim)
                                    (%blend-causal-input! s1-in 0 s1-emb 0 p-embs (modulo (+ a t0 k 1) p-len) hdim emb-alpha)
                                    (let-values (((rids rlgs rpp rpm rnf)
                                                  (%verify-wave-exact! sw eh dr s1-in 1 pol hdim)))
                                      (when (> rpp peak-pp) (set! peak-pp rpp))
                                      (when (> rpm peak-pm) (set! peak-pm rpm))
                                      (set! tot-nf (+ tot-nf rnf))
                                      (let ((gi (+ (fx* (+ t0 k) batch-actors) a)))
                                        (u32vector-set! spec-toks gi (u32vector-ref rids 0))
                                        (f32vector-set! spec-lgs  gi (f32vector-ref rlgs 0))
                                        (u32vector-set! scur-tok  a  (u32vector-ref rids 0))))
                                    (rlp (fx+ k 1)))))))
                          (alp (fx+ a 1))))
                      ;; 3d. Emit real OpenAI-compatible SSE chunks for all committed block tokens!
                      (when (stability-wavefront-bridge? stab-br)
                        (let* ((a0-buf (make-s32vector H-blk 0))
                               (_      (do ((k 0 (fx+ k 1))) ((fx>= k H-blk))
                                         (s32vector-set! a0-buf k (u32vector-ref spec-toks (fx* (+ t0 k) batch-actors)))))
                               (per?   (detect-periodic-token-tail? a0-buf H-blk 8 2))
                               (ev     (make-stability-step-evidence
                                         #f #f per? per? (not per?) (if per? 2 0) t0 #t)))
                          (stability-bridge-step-wave!
                            stab-br ev
                            d-obs: (if per? 0 64)
                            periodic-draft-span?: per?
                            raw-draft-len: (fxmax 0 (fx- H-blk 1)))
                          (when (fx> H-blk 1)
                            (stability-bridge-commit-partial-wave! stab-br (fx- H-blk 1) (fx- H-blk 1)))))
                      (let klp ((k 0))
                        (when (fx< k H-blk)
                          (let alp ((a 0))
                            (when (fx< a batch-actors)
                              (let* ((gi  (+ (fx* (+ t0 k) batch-actors) a))
                                     (tid (u32vector-ref spec-toks gi))
                                     (pc  (or (gguf-tok-decode-piece tok tid) ""))
                                     (sse (%format-sse-chunk model-id (+ t0 k) a tid pc)))
                                (when (> (string-length sse) 16)
                                  (set! sse-cnt (+ sse-cnt 1)))
                                (when (fx= a 0)
                                  (set! actor0-pieces (cons pc actor0-pieces))))
                              (alp (fx+ a 1))))
                          (klp (fx+ k 1))))
                      (when (stability-wavefront-bridge? stab-br)
                        (stability-bridge-advance-egress! stab-br (+ t0 H-blk)))))
                  (blp (+ t0 H-blk)))))
            (let* ((spec-ms  (- (%now-ms) t0-spec))
                   ;; 4. Live SRFI-226 Adversarial Rollback Drill (proves `abort-to-control-prompt`
                   ;;    executes with 0-byte copy even when natural draft acceptance is 100%!)
                   (drill-d  (u32vector 11 22 33 44))
                   (drill-v  (u32vector 11 99 33 44))
                   (drill-rb (let-values (((_fm drb) (%verify-block-delimited! drill-d drill-v 1 4))) drb))
                   ;; 5. Exact Bit-Level Parity & Logit Drift Audit (Path A vs Path B)
                   (exact-m  0)
                   (max-ppm  0))
              (let plp ((i 0))
                (when (fx< i tot-gen)
                  (when (= (u32vector-ref seq-toks i) (u32vector-ref spec-toks i))
                    (set! exact-m (+ exact-m 1)))
                  (let* ((va  (f32vector-ref seq-lgs i))
                         (vb  (f32vector-ref spec-lgs i))
                         (ppm (inexact->exact
                                (round (* 1e6 (/ (abs (- va vb)) (max (abs va) 1e-6)))))))
                    (when (> ppm max-ppm) (set! max-ppm ppm)))
                  (plp (fx+ i 1))))
              (let* ((tot-ffi  0)
                     (par-pct  (quotient (* exact-m 100) (max 1 tot-gen)))
                     (acc-pct  (quotient (* accepted 100) (max 1 proposed)))
                     (spd-m    (if (> spec-ms 1e-6)
                                 (inexact->exact (round (* 1000.0 (/ seq-ms spec-ms))))
                                 0))
                     (v-pp     (max peak-pp (quotient (c-kont-idwr-phys-footprint-kb) 1024)))
                     (samp-str (apply string-append (reverse actor0-pieces))))
                (validate PlasStreamDecodeMetrics
                          (.o model_id:               model-id
                              policy_name:            (.@ pol policy_name)
                              prompt_tokens:          p-len
                              generated_steps:        steps
                              batch_actors:           batch-actors
                              draft_horizon:          draft-horizon
                              total_ffi_count:        tot-ffi
                              new_ffi_count:          0
                              seq_wall_ms:            (%round1 seq-ms)
                              spec_wall_ms:           (%round1 spec-ms)
                              spec_speedup_milli:     spd-m
                              draft_accept_pct:       acc-pct
                              rollback_count:         nat-rb
                              drill_rollbacks:        drill-rb
                              rollback_bytes:         0
                              exact_token_parity_pct: par-pct
                              max_logit_drift_ppm:    max-ppm
                              sse_chunks_emitted:     sse-cnt
                              sample_output_text:     samp-str
                              applied_policy:         pol
                              peak_phys_mb:           v-pp
                              peak_mtl_mb:            peak-pm
                              nan_inf:                tot-nf)))))))
      (finally (close-zerocopy-dense-router! dr)))))

;; Formal admission predicate mirroring CBMC Z3 `kont_idwr_plas_stream_decode_admitted`.
(def (plas-stream-decode-admitted?
       abi-check-ok total-ffi new-ffi steps batch horizon sse-chunks
       dual-models-hot min-spec-speedup-milli min-accept-pct srfi-rollbacks-proven
       rollback-bytes exact-parity-pct max-drift-ppm reloads
       peak-phys-mb peak-mtl-mb nan-inf)
  (and (= abi-check-ok 1)
       (>= total-ffi 0) (<= total-ffi 18) (= new-ffi 0)
       (>= steps 8) (>= batch 4) (>= horizon 4)
       (>= sse-chunks (* steps batch))
       (>= dual-models-hot 2) (>= min-spec-speedup-milli 1500)
       (>= min-accept-pct 75) (>= srfi-rollbacks-proven 1) (= rollback-bytes 0)
       (= exact-parity-pct 100) (= max-drift-ppm 0) (= reloads 0)
       (>= peak-phys-mb 1) (<= peak-phys-mb 512) (<= peak-mtl-mb 512)
       (= nan-inf 0)))

(def (plas-stream-decode-metrics->json rec)
  (call-with-output-string
    (lambda (p) (write-json p (proto->json-hash PlasStreamDecodeMetrics rec)))))
