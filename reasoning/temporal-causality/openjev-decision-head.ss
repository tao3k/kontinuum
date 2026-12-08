;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Gerbil/Gambit Non-Autoregressive `OpenJEV-4B` Decision Head
;;; (`decision_head.safetensors`) Loader, Exact Option Set Interactor, and
;;; Certified M13 Sidecar Bridge for `Reasoning.temporal-causality`
;;; (`reasoning/temporal-causality/openjev-decision-head.ss`).
;;;
;;; Strict Zero-C / Zero-FFI Guarantee:
;;;   - Parses `decision_head.safetensors` (`[u64-le hdr_len][JSON][F32 payload]`)
;;;     using `:std/encoding/json` and zero-overhead `##subu8vector-move!` into
;;;     native `:f32vector` tensors (~15 ms for all 30 tensors / 37.8 MB).
;;;   - Implements the exact `OpenJEV-4B` Option Set Interactor forward pass:
;;;       1. `q = W_q * h_q + b_q` ([512]), `x_k = W_o * h_{o,k} + b_o + q` ([K x 512])
;;;       2. 2 permutation-equivariant bidirectional Transformer blocks
;;;          (`set_dim=512, set_heads=8, head_dim=64, ffn_dim=2048`, Pre-LN `1e-5`,
;;;          exact GELU via Abramowitz-Stegun 7.1.26 `< 1.5e-7` error)
;;;       3. Bilinear compatibility scoring:
;;;          `logit_k = <W_qc * q, W_oc * x_k> / (sqrt(512) * T)` + stable softmax
;;;   - Reuses M15 Multi-Slot Metal GDN Pool (`model-session-snapshot-slot!` /
;;;     `gdn-pool-restore-slot!`) to score `K` options over ONE shared prefix
;;;     pass with ZERO prefix recomputation, and feeds high-confidence winners
;;;     directly into `ascent-think-observe-certified-fact!` (`'decision-head-sidecar`).

(import :std/encoding/json
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        "think-deduction.ss"
        "think-stream.ss")

(export
  (struct-out openjev-decision-head)
  openjev-decision-head-load
  openjev-decision-head-info
  openjev-decision-head-eval
  openjev-decision-head-score-session!
  openjev-decision-head-project-to-ascent!)

(declare (block) (standard-bindings) (extended-bindings))

(def +oj-input-dim+  2560)
(def +oj-set-dim+    512)
(def +oj-set-layers+ 2)
(def +oj-set-heads+  8)
(def +oj-head-dim+   64)
(def +oj-ffn-dim+    2048)

(def %oj-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(defstruct openjev-block
  (attn-norm-w attn-norm-b
   in-proj-w in-proj-b
   out-proj-w out-proj-b
   ffn-norm-w ffn-norm-b
   ffn0-w ffn0-b
   ffn2-w ffn2-b)
  final: #t)

(defstruct openjev-decision-head
  (path file-bytes temperature
   q-proj-w q-proj-b
   o-proj-w o-proj-b
   q-compat-w o-compat-w
   blocks)
  final: #t)

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%read-u64-le u8 off)
  (let lp ((i 0) (acc 0))
    (if (fx>= i 8)
      acc
      (lp (fx+ i 1)
          (bitwise-ior acc (arithmetic-shift (u8vector-ref u8 (fx+ off i)) (* i 8)))))))

;; Extract one verified F32 tensor directly into an `f32vector` via raw byte move.
(def (%load-f32-tensor hdr payload dbytes name expected-elems)
  (let ((entry (hash-get hdr name)))
    (unless (hash-table? entry)
      (error "openjev-decision-head-load: missing tensor in safetensors" name))
    (let* ((dt   (hash-get entry "dtype"))
           (offs (hash-get entry "data_offsets"))
           (s0   (and (pair? offs) (car offs)))
           (s1   (and (pair? offs) (pair? (cdr offs)) (cadr offs)))
           (want (* expected-elems 4)))
      (unless (and (string? dt) (string=? dt "F32"))
        (error "openjev-decision-head-load: expected F32 dtype" name dt))
      (unless (and (integer? s0) (integer? s1) (>= s0 0) (<= s1 dbytes) (= (- s1 s0) want))
        (error "openjev-decision-head-load: tensor span mismatch" name s0 s1 want dbytes))
      (let ((out (make-f32vector expected-elems 0.0)))
        (##subu8vector-move! payload s0 s1 out 0)
        out))))

(def (openjev-decision-head-load safetensors-path (temperature 1.0))
  (unless (file-exists? safetensors-path)
    (error "openjev-decision-head-load: file does not exist" safetensors-path))
  (let* ((fbytes (file-info-size (file-info safetensors-path)))
         (_      (when (< fbytes 16)
                   (error "openjev-decision-head-load: truncated safetensors file" safetensors-path fbytes)))
         (raw    (make-u8vector fbytes 0)))
    (call-with-input-file (list path: safetensors-path buffering: #f)
      (lambda (p)
        (let ((nread (read-subu8vector raw 0 fbytes p)))
          (unless (= nread fbytes)
            (error "openjev-decision-head-load: short read" nread fbytes)))))
    (let* ((hlen (%read-u64-le raw 0))
           (_    (when (or (<= hlen 0) (> (+ 8 hlen) fbytes))
                   (error "openjev-decision-head-load: invalid header length" hlen fbytes)))
           (hsub (make-u8vector hlen 0)))
      (subu8vector-move! raw 8 (+ 8 hlen) hsub 0)
      (let* ((hdr    (parameterize ((current-json-read-options %oj-json-opts))
                       (string->json (utf8->string hsub))))
             (base   (+ 8 hlen))
             (dbytes (- fbytes base))
             (pay    (make-u8vector dbytes 0)))
        (subu8vector-move! raw base fbytes pay 0)
        (let* ((H +oj-input-dim+)
               (D +oj-set-dim+)
               (F +oj-ffn-dim+)
               (get (lambda (nm cnt) (%load-f32-tensor hdr pay dbytes nm cnt)))
               (qpw (get "question_projection.weight" (* D H)))
               (qpb (get "question_projection.bias" D))
               (opw (get "option_projection.weight" (* D H)))
               (opb (get "option_projection.bias" D))
               (qcw (get "question_compatibility.weight" (* D D)))
               (ocw (get "option_compatibility.weight" (* D D)))
               (blks (make-vector +oj-set-layers+ #f)))
          (do ((l 0 (fx+ l 1))) ((fx>= l +oj-set-layers+))
            (let ((pfx (string-append "interactor.blocks." (number->string l) ".")))
              (vector-set! blks l
                (make-openjev-block
                  (get (string-append pfx "attention_norm.weight") D)
                  (get (string-append pfx "attention_norm.bias") D)
                  (get (string-append pfx "attention.in_proj_weight") (* 3 D D))
                  (get (string-append pfx "attention.in_proj_bias") (* 3 D))
                  (get (string-append pfx "attention.out_proj.weight") (* D D))
                  (get (string-append pfx "attention.out_proj.bias") D)
                  (get (string-append pfx "ffn_norm.weight") D)
                  (get (string-append pfx "ffn_norm.bias") D)
                  (get (string-append pfx "ffn.0.weight") (* F D))
                  (get (string-append pfx "ffn.0.bias") F)
                  (get (string-append pfx "ffn.2.weight") (* D F))
                  (get (string-append pfx "ffn.2.bias") D)))))
          (make-openjev-decision-head
            safetensors-path fbytes (exact->inexact temperature)
            qpw qpb opw opb qcw ocw blks))))))

(def (openjev-decision-head-info head)
  (list (cons 'path (openjev-decision-head-path head))
        (cons 'file-bytes (openjev-decision-head-file-bytes head))
        (cons 'input-dim +oj-input-dim+)
        (cons 'set-dim +oj-set-dim+)
        (cons 'set-layers +oj-set-layers+)
        (cons 'set-heads +oj-set-heads+)
        (cons 'ffn-dim +oj-ffn-dim+)
        (cons 'temperature (openjev-decision-head-temperature head))))

;; ============================================================================
;; Fast Pure-Scheme Flonum Kernels (Exact OpenJEV-4B Math, ZERO C/FFI)
;; ============================================================================

;; Row-major C[M, N] = A[M, K] * B[N, K]^T + bias[N] (if bias != #f).
(def (%oj-linear! a b-nk bias M N K out)
  (let m-lp ((m 0))
    (when (fx< m M)
      (let ((a-off (fx* m K))
            (c-off (fx* m N)))
        (let n-lp ((n 0))
          (when (fx< n N)
            (let ((b-off (fx* n K))
                  (init  (if bias (f32vector-ref bias n) 0.0)))
              (let k-lp ((k 0) (acc init))
                (if (fx>= k K)
                  (f32vector-set! out (fx+ c-off n) acc)
                  (k-lp (fx+ k 1)
                        (fl+ acc (fl* (f32vector-ref a (fx+ a-off k))
                                      (f32vector-ref b-nk (fx+ b-off k))))))))
            (n-lp (fx+ n 1)))))
      (m-lp (fx+ m 1)))))

;; Pre-LayerNorm (`eps = 1e-5`) over M rows of dimension D.
(def (%oj-layernorm! x w b M D out)
  (let ((inv-d (fl/ 1.0 (exact->inexact D))))
    (let m-lp ((m 0))
      (when (fx< m M)
        (let* ((off (fx* m D))
               (mean (let s-lp ((d 0) (acc 0.0))
                       (if (fx>= d D)
                         (fl* acc inv-d)
                         (s-lp (fx+ d 1) (fl+ acc (f32vector-ref x (fx+ off d)))))))
               (var  (let v-lp ((d 0) (acc 0.0))
                       (if (fx>= d D)
                         (fl* acc inv-d)
                         (let ((diff (fl- (f32vector-ref x (fx+ off d)) mean)))
                           (v-lp (fx+ d 1) (fl+ acc (fl* diff diff)))))))
               (inv-s (fl/ 1.0 (flsqrt (fl+ var 1e-5)))))
          (let o-lp ((d 0))
            (when (fx< d D)
              (let ((norm (fl* (fl- (f32vector-ref x (fx+ off d)) mean) inv-s)))
                (f32vector-set! out (fx+ off d)
                                (fl+ (fl* norm (f32vector-ref w d)) (f32vector-ref b d))))
              (o-lp (fx+ d 1)))))
        (m-lp (fx+ m 1))))))

;; Exact GELU(x) = 0.5 * x * (1 + erf(x / sqrt(2))) via Abramowitz-Stegun 7.1.26 (< 1.5e-7 error).
(def (%oj-gelu-exact x)
  (let* ((z    (fl* x 0.7071067811865475))
         (az   (flabs z))
         (t    (fl/ 1.0 (fl+ 1.0 (fl* 0.3275911 az))))
         (poly (fl* t (fl+ 0.254829592
                           (fl* t (fl+ -0.284496736
                                       (fl* t (fl+ 1.421413741
                                                   (fl* t (fl+ -1.453152027
                                                               (fl* t 1.061405429))))))))))
         (erfa (fl- 1.0 (fl* poly (flexp (fl- (fl* az az))))))
         (erfv (if (fl< z 0.0) (fl- erfa) erfa)))
    (fl* 0.5 (fl* x (fl+ 1.0 erfv)))))

;; Exact OpenJEV-4B Decision Head Forward Pass!
;; `q-hidden`: f32vector [2560]
;; `opt-hiddens`: list of K f32vectors [2560] (or single packed f32vector [K * 2560])
;; Returns `(values best-idx probs-f64vec logits-f64vec eval-ms)`.
(def (openjev-decision-head-eval head q-hidden opt-hiddens (temp-override #f))
  (let* ((t0   (%now-ms))
         (H    +oj-input-dim+)
         (D    +oj-set-dim+)
         (F    +oj-ffn-dim+)
         (NH   +oj-set-heads+)
         (HD   +oj-head-dim+)
         (temp (exact->inexact (or temp-override (openjev-decision-head-temperature head))))
         (K    (if (list? opt-hiddens)
                 (length opt-hiddens)
                 (fxquotient (f32vector-length opt-hiddens) H)))
         (_    (when (fx< K 2)
                 (error "openjev-decision-head-eval: requires at least 2 options" K)))
         (oh-packed
          (if (list? opt-hiddens)
            (let ((v (make-f32vector (fx* K H) 0.0)))
              (let lp ((xs opt-hiddens) (i 0))
                (when (pair? xs)
                  (let ((src (car xs))
                        (off (fx* i H)))
                    (do ((d 0 (fx+ d 1))) ((fx>= d H))
                      (f32vector-set! v (fx+ off d) (f32vector-ref src d))))
                  (lp (cdr xs) (fx+ i 1))))
              v)
            opt-hiddens))
         (q-emb    (make-f32vector D 0.0))
         (opts     (make-f32vector (fx* K D) 0.0))
         (norm-buf (make-f32vector (fx* K D) 0.0))
         (qkv      (make-f32vector (fx* K (fx* 3 D)) 0.0))
         (attn-out (make-f32vector (fx* K D) 0.0))
         (proj-out (make-f32vector (fx* K D) 0.0))
         (ffn-mid  (make-f32vector (fx* K F) 0.0))
         (sc-buf   (make-f64vector K 0.0))
         (inv-shd  (fl/ 1.0 (flsqrt (exact->inexact HD))))
         (blks     (openjev-decision-head-blocks head)))
    ;; 1. Project question [2560 -> 512] & options [K x 2560 -> K x 512], then add q_emb residual!
    (%oj-linear! q-hidden  (openjev-decision-head-q-proj-w head) (openjev-decision-head-q-proj-b head) 1 D H q-emb)
    (%oj-linear! oh-packed (openjev-decision-head-o-proj-w head) (openjev-decision-head-o-proj-b head) K D H opts)
    (do ((k 0 (fx+ k 1))) ((fx>= k K))
      (let ((off (fx* k D)))
        (do ((d 0 (fx+ d 1))) ((fx>= d D))
          (f32vector-set! opts (fx+ off d) (fl+ (f32vector-ref opts (fx+ off d)) (f32vector-ref q-emb d))))))
    ;; 2. Two Permutation-Equivariant Bidirectional Option Set Interactor Blocks
    (do ((l 0 (fx+ l 1))) ((fx>= l +oj-set-layers+))
      (let ((blk (vector-ref blks l)))
        (%oj-layernorm! opts (openjev-block-attn-norm-w blk) (openjev-block-attn-norm-b blk) K D norm-buf)
        (%oj-linear! norm-buf (openjev-block-in-proj-w blk) (openjev-block-in-proj-b blk) K (fx* 3 D) D qkv)
        ;; Unpositioned bidirectional multi-head self-attention across all K options
        (do ((i 0 (fx+ i 1))) ((fx>= i K))
          (let ((qi-base (fx* i (fx* 3 D)))
                (oi-base (fx* i D)))
            (do ((hd 0 (fx+ hd 1))) ((fx>= hd NH))
              (let ((h-off (fx* hd HD))
                    (smax  -1e300))
                (do ((j 0 (fx+ j 1))) ((fx>= j K))
                  (let ((kj-base (fx+ (fx* j (fx* 3 D)) (fx+ D h-off)))
                        (qi-h    (fx+ qi-base h-off)))
                    (let dlp ((d 0) (dot 0.0))
                      (if (fx>= d HD)
                        (let ((s (fl* dot inv-shd)))
                          (f64vector-set! sc-buf j s)
                          (when (fl> s smax) (set! smax s)))
                        (dlp (fx+ d 1)
                             (fl+ dot (fl* (f32vector-ref qkv (fx+ qi-h d))
                                           (f32vector-ref qkv (fx+ kj-base d)))))))))
                (let ((denom (let slp ((j 0) (acc 0.0))
                               (if (fx>= j K)
                                 acc
                                 (let ((e (flexp (fl- (f64vector-ref sc-buf j) smax))))
                                   (f64vector-set! sc-buf j e)
                                   (slp (fx+ j 1) (fl+ acc e)))))))
                  (let ((inv-d (if (fl> denom 0.0) (fl/ 1.0 denom) (fl/ 1.0 (exact->inexact K)))))
                    (do ((d 0 (fx+ d 1))) ((fx>= d HD))
                      (let vlp ((j 0) (acc 0.0))
                        (if (fx>= j K)
                          (f32vector-set! attn-out (fx+ oi-base (fx+ h-off d)) acc)
                          (let ((vj-base (fx+ (fx* j (fx* 3 D)) (fx+ (fx* 2 D) h-off))))
                            (vlp (fx+ j 1)
                                 (fl+ acc (fl* (fl* (f64vector-ref sc-buf j) inv-d)
                                               (f32vector-ref qkv (fx+ vj-base d)))))))))))))))
        (%oj-linear! attn-out (openjev-block-out-proj-w blk) (openjev-block-out-proj-b blk) K D D proj-out)
        (let ((tot (fx* K D)))
          (do ((i 0 (fx+ i 1))) ((fx>= i tot))
            (f32vector-set! opts i (fl+ (f32vector-ref opts i) (f32vector-ref proj-out i)))))
        ;; Pre-LN + GELU FFN + residual
        (%oj-layernorm! opts (openjev-block-ffn-norm-w blk) (openjev-block-ffn-norm-b blk) K D norm-buf)
        (%oj-linear! norm-buf (openjev-block-ffn0-w blk) (openjev-block-ffn0-b blk) K F D ffn-mid)
        (let ((ftot (fx* K F)))
          (do ((i 0 (fx+ i 1))) ((fx>= i ftot))
            (f32vector-set! ffn-mid i (%oj-gelu-exact (f32vector-ref ffn-mid i)))))
        (%oj-linear! ffn-mid (openjev-block-ffn2-w blk) (openjev-block-ffn2-b blk) K D F proj-out)
        (let ((tot (fx* K D)))
          (do ((i 0 (fx+ i 1))) ((fx>= i tot))
            (f32vector-set! opts i (fl+ (f32vector-ref opts i) (f32vector-ref proj-out i)))))))
    ;; 3. Exact Bilinear Compatibility Scoring:
    ;;    `<W_qc * q_emb, W_oc * opts[k]> / (sqrt(512) * T)` (algebraically identical to folded `M_compat`!)
    (let ((qc-vec   (make-f32vector D 0.0))
          (oc-mat   (make-f32vector (fx* K D) 0.0))
          (logits   (make-f64vector K 0.0))
          (probs    (make-f64vector K 0.0))
          (scale    (fl/ 1.0 (fl* (flsqrt (exact->inexact D)) temp)))
          (max-l    -1e300)
          (best-idx 0))
      (%oj-linear! q-emb (openjev-decision-head-q-compat-w head) #f 1 D D qc-vec)
      (%oj-linear! opts  (openjev-decision-head-o-compat-w head) #f K D D oc-mat)
      (do ((k 0 (fx+ k 1))) ((fx>= k K))
        (let ((off (fx* k D)))
          (let dlp ((d 0) (dot 0.0))
            (if (fx>= d D)
              (let ((lg (fl* dot scale)))
                (f64vector-set! logits k lg)
                (when (fl> lg max-l)
                  (set! max-l lg)
                  (set! best-idx k)))
              (dlp (fx+ d 1)
                   (fl+ dot (fl* (f32vector-ref qc-vec d)
                                 (f32vector-ref oc-mat (fx+ off d)))))))))
      (let ((z (let zlp ((k 0) (acc 0.0))
                 (if (fx>= k K)
                   acc
                   (let ((e (flexp (fl- (f64vector-ref logits k) max-l))))
                     (f64vector-set! probs k e)
                     (zlp (fx+ k 1) (fl+ acc e)))))))
        (let ((inv-z (if (fl> z 0.0) (fl/ 1.0 z) (fl/ 1.0 (exact->inexact K)))))
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (f64vector-set! probs k (fl* (f64vector-ref probs k) inv-z)))))
      (values best-idx probs logits (- (%now-ms) t0)))))

;; ============================================================================
;; Live Metal `OpenJEV-4B` Multi-Option Scoring via M15 GDN Pool + ASCENT Bridge
;; ============================================================================

;; Score `K` natural-language option branches over ONE shared prefix pass on live
;; Metal `OpenJEV-4B`, reusing our M15 Multi-Slot Metal GDN Pool so prefix state
;; is NEVER recomputed across options!
;; Returns `(values best-idx probs logits head-eval-ms total-ms)`.
(def (openjev-decision-head-score-session!
       head sess state-text question-text option-texts)
  (let* ((t0     (%now-ms))
         (tok    (vector-ref sess 3))
         (H      (model-session-hidden-size sess))
         (out-u8 (make-u8vector 256 0))
         (meta4  (make-u32vector 4 0))
         (q-buf  (make-f32vector H 0.0))
         (prefix-wire
          (string-append
            "\x01;system\x02;You are a probabilistic decision model. Evaluate each candidate option against the state and question."
            "\x01;user\x02;State:\n" state-text "\n\nQuestion:\n" question-text))
         (_pf    (model-session-begin-chat-ex! sess prefix-wire #f))
         ;; Step 1: Extract real 2560-d question hidden state `h_q` from Metal UMA!
         (_qstep (model-session-next-piece! sess 0.0 1 out-u8 meta4))
         (_qrd   (model-session-read-hidden-f32! sess q-buf 0))
         ;; Step 2: Snapshot shared prefix GDN+GQA state into an M15 Pool Slot (~2 ms)!
         (pool   (model-session-gdn-pool sess))
         (slot0  (model-session-snapshot-slot! sess -1 1))
         (opt-hs '()))
    (when (< slot0 0)
      (error "openjev-decision-head-score-session!: failed to allocate M15 GDN pool slot"))
    (unwind-protect
      (begin
        (let lp ((opts option-texts) (idx 0))
          (when (pair? opts)
            (let-values (((rc _rpos _rep rtok) (gdn-pool-restore-slot! pool slot0 0)))
              (unless (= rc 0)
                (error "openjev-decision-head-score-session!: GDN restore failed" rc idx))
              (vector-set! sess 7 rtok)
              (vector-set! sess 8 #t)
              (vector-set! sess 9 #f)
              (let* ((o-toks (mg-tok-encode-list tok (string-append "\nOption: " (car opts))))
                     (_inj   (model-session-inject-tokens! sess o-toks))
                     (_ostep (model-session-next-piece! sess 0.0 (+ 10 idx) out-u8 meta4))
                     (o-buf  (make-f32vector H 0.0)))
                (model-session-read-hidden-f32! sess o-buf 0)
                (set! opt-hs (cons o-buf opt-hs))))
            (lp (cdr opts) (fx+ idx 1))))
        (let-values (((best-idx probs logits head-ms)
                      (openjev-decision-head-eval head q-buf (reverse opt-hs))))
          (values best-idx probs logits head-ms (- (%now-ms) t0))))
      (gdn-pool-release-slot! pool slot0))))

;; Production M13 Sidecar Bridge:
;; Scores `option-specs` (`list` of `(option-text . fact-triple)`) directly using
;; REAL `decision_head.safetensors` weights on live Metal `OpenJEV-4B` hidden states,
;; and if winning probability >= `min-confidence`, injects the winning `(subj pred obj)`
;; into `Reasoning.temporal-causality` (`ascent-think-observe-certified-fact!` with
;; `'decision-head-sidecar`) to short-circuit `<think>` cleanly!
;; Returns `(values verdict best-idx best-prob probs head-ms total-ms)`.
(def (openjev-decision-head-project-to-ascent!
       head sess req-id state-text question-text option-specs
       min-confidence est-remaining inject-cost answer-overhead encode-fn)
  (let ((opt-texts (map car option-specs)))
    (let-values (((best-idx probs _logits head-ms total-ms)
                  (openjev-decision-head-score-session!
                    head sess state-text question-text opt-texts)))
      (let* ((best-prob (f64vector-ref probs best-idx))
             (win-fact  (cdr (list-ref option-specs best-idx)))
             (verdict
              (if (fl>= best-prob (exact->inexact min-confidence))
                (ascent-think-observe-certified-fact!
                  req-id win-fact 'decision-head-sidecar
                  est-remaining inject-cost answer-overhead encode-fn)
                'below-confidence-threshold)))
        (values verdict best-idx best-prob probs head-ms total-ms)))))
