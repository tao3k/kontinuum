;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generic Model-Profile-Driven Pure-Scheme Non-Autoregressive Decision Head
;;; Loader, Option-Set-Interactor Evaluator & M13 Certified ASCENT Bridge
;;; (`reasoning/temporal-causality/decision-head.ss`).
;;;
;;; Architectural Guarantees:
;;;   - ZERO model-specific hardcoded dimensions or tensor names: driven 100% by
;;;     `Models.profile` (`DecisionHeadProfile.`) + `<model-dir>/config.json` +
;;;     `safetensors` tensor header shapes (works for ANY hidden_size, set_dim,
;;;     set_layers, set_heads, ffn_dim).
;;;   - Strict Zero-C / Zero-FFI loader: parses `[u64-le hdr_len][JSON][F32 payload]`
;;;     and copies IEEE-754 F32 tensors directly into `:f32vector` via
;;;     `##subu8vector-move!`.
;;;   - Reuses M15 Multi-Slot Metal GDN Pool (`model-session-snapshot-slot!` /
;;;     `gdn-pool-restore-slot!`) to score `K` candidate options over ONE shared
;;;     prefix pass, projecting high-confidence winners into `:gerbil-ascent`
;;;     (`ascent-think-observe-certified-fact!` with `'decision-head-sidecar`).

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/profile/decision-head-profile
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        "think-deduction.ss"
        "think-stream.ss")

(export
  (struct-out decision-head-block)
  (struct-out decision-head)
  decision-head-discover
  decision-head-load
  decision-head-load-dir
  decision-head-info
  decision-head-metal-mounted?
  set-decision-head-metal-eval-fn!
  decision-head-eval-cpu
  decision-head-eval
  decision-head-score-session!
  decision-head-project-to-ascent!)

(declare (block) (standard-bindings) (extended-bindings))

(def %dh-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(defstruct decision-head-block
  (attn-norm-w attn-norm-b
   in-proj-w in-proj-b
   out-proj-w out-proj-b
   ffn-norm-w ffn-norm-b
   ffn0-w ffn0-b
   ffn2-w ffn2-b)
  final: #t)

(defstruct decision-head
  (profile
   head-kind
   path file-bytes
   input-dim set-dim set-layers set-heads head-dim ffn-dim
   ln-eps temperature
   q-proj-w q-proj-b
   o-proj-w o-proj-b
   q-compat-w o-compat-w
   blocks
   metal-eval-fn)
  final: #t)

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def (%strip-trailing-slash p)
  (let ((n (string-length p)))
    (if (and (fx> n 1) (char=? (string-ref p (fx- n 1)) #\/))
      (substring p 0 (fx- n 1))
      p)))

(def (%read-u64-le u8 off)
  (let lp ((i 0) (acc 0))
    (if (fx>= i 8)
      acc
      (lp (fx+ i 1)
          (bitwise-ior acc (arithmetic-shift (u8vector-ref u8 (fx+ off i)) (* i 8)))))))

;; Discover `<model-dir>/<weight-file>` according to `profile` (default `DecisionHeadProfile.`).
;; Returns `#f` cleanly for standard backbone models without a decision head.
(def (decision-head-discover model-dir (profile DecisionHeadProfile.))
  (and (string? model-dir)
       (fx> (string-length model-dir) 0)
       (let ((cand (string-append (%strip-trailing-slash model-dir) "/" (.@ profile weight-file))))
         (and (file-exists? cand) cand))))

;; Infer tensor shape list from safetensors JSON header entry.
(def (%hdr-tensor-shape hdr name)
  (let ((entry (hash-get hdr name)))
    (and (hash-table? entry) (hash-get entry "shape"))))

;; Infer layer count by probing `<block-pfx>0.<attn-norm-w>`, `1.`, ...
(def (%infer-layer-count hdr pfx anw-suffix)
  (let lp ((l 0))
    (let ((k (string-append pfx (number->string l) "." anw-suffix)))
      (if (hash-table? (hash-get hdr k))
        (lp (fx+ l 1))
        l))))

;; Extract one verified F32 tensor directly into an `f32vector` via raw byte move.
(def (%load-f32-tensor hdr payload dbytes name expected-elems)
  (let ((entry (hash-get hdr name)))
    (unless (hash-table? entry)
      (error "decision-head-load: missing tensor in safetensors" name))
    (let* ((dt   (hash-get entry "dtype"))
           (offs (hash-get entry "data_offsets"))
           (s0   (and (pair? offs) (car offs)))
           (s1   (and (pair? offs) (pair? (cdr offs)) (cadr offs)))
           (want (* expected-elems 4)))
      (unless (and (string? dt) (string=? dt "F32"))
        (error "decision-head-load: expected F32 dtype" name dt))
      (unless (and (integer? s0) (integer? s1) (>= s0 0) (<= s1 dbytes) (= (- s1 s0) want))
        (error "decision-head-load: tensor span mismatch" name s0 s1 want dbytes))
      (let ((out (make-f32vector expected-elems 0.0)))
        (##subu8vector-move! payload s0 s1 out 0)
        out))))

;; Load a `decision_head.safetensors` driven by a POO `DecisionHeadProfile`.
;; Any `#f` dimensions on `profile` are automatically inferred from the
;; `safetensors` header tensor shapes — zero hardcoded model constants!
(def (decision-head-load safetensors-path (profile DecisionHeadProfile.) (temp-override #f))
  (unless (file-exists? safetensors-path)
    (error "decision-head-load: file does not exist" safetensors-path))
  (let* ((fbytes (file-info-size (file-info safetensors-path)))
         (_      (when (< fbytes 16)
                   (error "decision-head-load: truncated safetensors file" safetensors-path fbytes)))
         (raw    (make-u8vector fbytes 0)))
    (call-with-input-file (list path: safetensors-path buffering: #f)
      (lambda (p)
        (let ((nread (read-subu8vector raw 0 fbytes p)))
          (unless (= nread fbytes)
            (error "decision-head-load: short read" nread fbytes)))))
    (let* ((hlen (%read-u64-le raw 0))
           (_    (when (or (<= hlen 0) (> (+ 8 hlen) fbytes))
                   (error "decision-head-load: invalid header length" hlen fbytes)))
           (hsub (make-u8vector hlen 0)))
      (subu8vector-move! raw 8 (+ 8 hlen) hsub 0)
      (let* ((hdr    (parameterize ((current-json-read-options %dh-json-opts))
                       (string->json (utf8->string hsub))))
             (base   (+ 8 hlen))
             (dbytes (- fbytes base))
             (pay    (make-u8vector dbytes 0)))
        (subu8vector-move! raw base fbytes pay 0)
        (let* ((bind   (lambda (role) (decision-head-profile-binding profile role)))
               (qpw-nm (bind 'q-proj-w))
               (bpfx   (bind 'block-pfx))
               (anw-nm (bind 'attn-norm-w))
               (ff0-nm (bind 'ffn0-w))
               (qsh    (%hdr-tensor-shape hdr qpw-nm))
               (f0sh   (%hdr-tensor-shape hdr (string-append bpfx "0." ff0-nm)))
               ;; Dynamically resolve all dims: Profile -> config.json -> safetensors shapes!
               (D  (or (.@ profile set-dim)
                       (and (pair? qsh) (car qsh))
                       (error "decision-head-load: cannot resolve set-dim")))
               (H  (or (.@ profile input-dim)
                       (and (pair? qsh) (pair? (cdr qsh)) (cadr qsh))
                       (error "decision-head-load: cannot resolve input-dim")))
               (L  (or (.@ profile set-layers)
                       (%infer-layer-count hdr bpfx anw-nm)))
               (F  (or (.@ profile ffn-dim)
                       (and (pair? f0sh) (car f0sh))
                       (* 4 D)))
               (NH (or (.@ profile set-heads)
                       (max 1 (fxquotient D 64))))
               (HD (fxquotient D NH))
               (_  (unless (and (> L 0) (= (* NH HD) D))
                     (error "decision-head-load: invalid resolved head geometry" H D L NH HD F)))
               (eps  (exact->inexact (.@ profile layer-norm-eps)))
               (temp (exact->inexact (or temp-override (.@ profile temperature))))
               (get  (lambda (nm cnt) (%load-f32-tensor hdr pay dbytes nm cnt)))
               (qpw  (get qpw-nm (* D H)))
               (qpb  (get (bind 'q-proj-b) D))
               (opw  (get (bind 'o-proj-w) (* D H)))
               (opb  (get (bind 'o-proj-b) D))
               (qcw  (get (bind 'q-compat-w) (* D D)))
               (ocw  (get (bind 'o-compat-w) (* D D)))
               (blks (make-vector L #f)))
          (do ((l 0 (fx+ l 1))) ((fx>= l L))
            (let ((pfx (string-append bpfx (number->string l) ".")))
              (vector-set! blks l
                (make-decision-head-block
                  (get (string-append pfx anw-nm) D)
                  (get (string-append pfx (bind 'attn-norm-b)) D)
                  (get (string-append pfx (bind 'in-proj-w)) (* 3 D D))
                  (get (string-append pfx (bind 'in-proj-b)) (* 3 D))
                  (get (string-append pfx (bind 'out-proj-w)) (* D D))
                  (get (string-append pfx (bind 'out-proj-b)) D)
                  (get (string-append pfx (bind 'ffn-norm-w)) D)
                  (get (string-append pfx (bind 'ffn-norm-b)) D)
                  (get (string-append pfx ff0-nm) (* F D))
                  (get (string-append pfx (bind 'ffn0-b)) F)
                  (get (string-append pfx (bind 'ffn2-w)) (* D F))
                  (get (string-append pfx (bind 'ffn2-b)) D)))))
          (make-decision-head
            profile (.@ profile head-kind)
            safetensors-path fbytes
            H D L NH HD F eps temp
            qpw qpb opw opb qcw ocw blks #f))))))

;; Discover + resolve POO `DecisionHeadProfile` from `<model-dir>` (`config.json`
;; + `calibration.json` + `safetensors` header) and load the decision head, or
;; return `#f` cleanly if the model directory has no bundled decision head.
(def (decision-head-load-dir model-dir (base-profile DecisionHeadProfile.))
  (let ((path (decision-head-discover model-dir base-profile)))
    (and path
         (let ((resolved (resolve-decision-head-profile-from-dir model-dir base-profile)))
           (decision-head-load path resolved)))))

(def (decision-head-metal-mounted? head)
  (and (decision-head? head)
       (procedure? (decision-head-metal-eval-fn head))))

(def (set-decision-head-metal-eval-fn! head fn)
  (set! (decision-head-metal-eval-fn head) fn))

(def (decision-head-info head)
  (list (cons 'head-profile-id (.@ (decision-head-profile head) head-profile-id))
        (cons 'head-kind (decision-head-head-kind head))
        (cons 'path (decision-head-path head))
        (cons 'file-bytes (decision-head-file-bytes head))
        (cons 'input-dim (decision-head-input-dim head))
        (cons 'set-dim (decision-head-set-dim head))
        (cons 'set-layers (decision-head-set-layers head))
        (cons 'set-heads (decision-head-set-heads head))
        (cons 'head-dim (decision-head-head-dim head))
        (cons 'ffn-dim (decision-head-ffn-dim head))
        (cons 'layer-norm-eps (decision-head-ln-eps head))
        (cons 'temperature (decision-head-temperature head))
        (cons 'metal-mounted? (decision-head-metal-mounted? head))))

;; ============================================================================
;; Dimension-Agnostic Pure-Scheme Flonum Reference Kernels (ZERO C/FFI)
;; ============================================================================

;; Row-major C[M, N] = A[M, K] * B[N, K]^T + bias[N] (if bias != #f).
(def (%dh-linear! a b-nk bias M N K out)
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

;; Pre-LayerNorm (`eps`) over M rows of dimension D.
(def (%dh-layernorm! x w b M D eps out)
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
               (inv-s (fl/ 1.0 (flsqrt (fl+ var eps)))))
          (let o-lp ((d 0))
            (when (fx< d D)
              (let ((norm (fl* (fl- (f32vector-ref x (fx+ off d)) mean) inv-s)))
                (f32vector-set! out (fx+ off d)
                                (fl+ (fl* norm (f32vector-ref w d)) (f32vector-ref b d))))
              (o-lp (fx+ d 1)))))
        (m-lp (fx+ m 1))))))

;; Exact GELU(x) = 0.5 * x * (1 + erf(x / sqrt(2))) via Abramowitz-Stegun 7.1.26 (< 1.5e-7 error).
(def (%dh-gelu-exact x)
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

;; Generic Option-Set-Interactor + Bilinear Decision Head Forward Pass (CPU Reference).
;; Returns `(values best-idx probs-f64vec logits-f64vec eval-ms)`.
(def (decision-head-eval-cpu head q-hidden opt-hiddens (temp-override #f))
  (let* ((t0   (%now-ms))
         (H    (decision-head-input-dim head))
         (D    (decision-head-set-dim head))
         (L    (decision-head-set-layers head))
         (F    (decision-head-ffn-dim head))
         (NH   (decision-head-set-heads head))
         (HD   (decision-head-head-dim head))
         (eps  (decision-head-ln-eps head))
         (temp (exact->inexact (or temp-override (decision-head-temperature head))))
         (K    (if (list? opt-hiddens)
                 (length opt-hiddens)
                 (fxquotient (f32vector-length opt-hiddens) H)))
         (_    (when (fx< K 2)
                 (error "decision-head-eval-cpu: requires at least 2 options" K)))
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
         (blks     (decision-head-blocks head)))
    ;; 1. Project question [H -> D] & options [K x H -> K x D], then add q_emb residual
    (%dh-linear! q-hidden  (decision-head-q-proj-w head) (decision-head-q-proj-b head) 1 D H q-emb)
    (%dh-linear! oh-packed (decision-head-o-proj-w head) (decision-head-o-proj-b head) K D H opts)
    (do ((k 0 (fx+ k 1))) ((fx>= k K))
      (let ((off (fx* k D)))
        (do ((d 0 (fx+ d 1))) ((fx>= d D))
          (f32vector-set! opts (fx+ off d) (fl+ (f32vector-ref opts (fx+ off d)) (f32vector-ref q-emb d))))))
    ;; 2. L Permutation-Equivariant Bidirectional Option Set Interactor Blocks
    (do ((l 0 (fx+ l 1))) ((fx>= l L))
      (let ((blk (vector-ref blks l)))
        (%dh-layernorm! opts (decision-head-block-attn-norm-w blk) (decision-head-block-attn-norm-b blk) K D eps norm-buf)
        (%dh-linear! norm-buf (decision-head-block-in-proj-w blk) (decision-head-block-in-proj-b blk) K (fx* 3 D) D qkv)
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
        (%dh-linear! attn-out (decision-head-block-out-proj-w blk) (decision-head-block-out-proj-b blk) K D D proj-out)
        (let ((tot (fx* K D)))
          (do ((i 0 (fx+ i 1))) ((fx>= i tot))
            (f32vector-set! opts i (fl+ (f32vector-ref opts i) (f32vector-ref proj-out i)))))
        (%dh-layernorm! opts (decision-head-block-ffn-norm-w blk) (decision-head-block-ffn-norm-b blk) K D eps norm-buf)
        (%dh-linear! norm-buf (decision-head-block-ffn0-w blk) (decision-head-block-ffn0-b blk) K F D ffn-mid)
        (let ((ftot (fx* K F)))
          (do ((i 0 (fx+ i 1))) ((fx>= i ftot))
            (f32vector-set! ffn-mid i (%dh-gelu-exact (f32vector-ref ffn-mid i)))))
        (%dh-linear! ffn-mid (decision-head-block-ffn2-w blk) (decision-head-block-ffn2-b blk) K D F proj-out)
        (let ((tot (fx* K D)))
          (do ((i 0 (fx+ i 1))) ((fx>= i tot))
            (f32vector-set! opts i (fl+ (f32vector-ref opts i) (f32vector-ref proj-out i)))))))
    ;; 3. Exact Bilinear Compatibility Scoring: `<W_qc * q_emb, W_oc * opts[k]> / (sqrt(D) * T)`
    (let ((qc-vec   (make-f32vector D 0.0))
          (oc-mat   (make-f32vector (fx* K D) 0.0))
          (logits   (make-f64vector K 0.0))
          (probs    (make-f64vector K 0.0))
          (scale    (fl/ 1.0 (fl* (flsqrt (exact->inexact D)) temp)))
          (max-l    -1e300)
          (best-idx 0))
      (%dh-linear! q-emb (decision-head-q-compat-w head) #f 1 D D qc-vec)
      (%dh-linear! opts  (decision-head-o-compat-w head) #f K D D oc-mat)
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

;; Unified Decision Head Evaluator: dispatches automatically to the mounted
;; Metal UMA tape accelerator (~1 ms) when installed, with fail-safe fallback
;; to `decision-head-eval-cpu`.
(def (decision-head-eval head q-hidden opt-hiddens (temp-override #f))
  (let ((mfn (decision-head-metal-eval-fn head)))
    (if (procedure? mfn)
      (mfn head q-hidden opt-hiddens temp-override)
      (decision-head-eval-cpu head q-hidden opt-hiddens temp-override))))

;; ============================================================================
;; Live Shared-Prefix Multi-Option Scoring via M15 GDN Pool + ASCENT Bridge
;; ============================================================================

;; Score `K` candidate option branches over ONE shared prefix pass on any live
;; `model-session` matching `(decision-head-input-dim head)`, reusing our M15
;; Multi-Slot Metal GDN Pool so prefix state is NEVER recomputed across options.
(def (decision-head-score-session!
       head sess state-text question-text option-texts)
  (let* ((t0     (%now-ms))
         (tok    (vector-ref sess 3))
         (H      (model-session-hidden-size sess))
         (_      (unless (fx= H (decision-head-input-dim head))
                   (error "decision-head-score-session!: backbone hidden-size != decision-head input-dim"
                          H (decision-head-input-dim head))))
         (out-u8 (make-u8vector 256 0))
         (meta4  (make-u32vector 4 0))
         (q-buf  (make-f32vector H 0.0))
         (prefix-wire
          (string-append
            "\x01;system\x02;You are a probabilistic decision model. Evaluate each candidate option against the state and question."
            "\x01;user\x02;State:\n" state-text "\n\nQuestion:\n" question-text))
         (_pf    (model-session-begin-chat-ex! sess prefix-wire #f))
         (_qstep (model-session-next-piece! sess 0.0 1 out-u8 meta4))
         (_qrd   (model-session-read-hidden-f32! sess q-buf 0))
         (pool   (model-session-gdn-pool sess))
         (slot0  (model-session-snapshot-slot! sess -1 1))
         (opt-hs '()))
    (when (< slot0 0)
      (error "decision-head-score-session!: failed to allocate M15 GDN pool slot"))
    (unwind-protect
      (begin
        (let lp ((opts option-texts) (idx 0))
          (when (pair? opts)
            (let-values (((rc _rpos _rep rtok) (gdn-pool-restore-slot! pool slot0 0)))
              (unless (= rc 0)
                (error "decision-head-score-session!: GDN restore failed" rc idx))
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
                      (decision-head-eval head q-buf (reverse opt-hs))))
          (values best-idx probs logits head-ms (- (%now-ms) t0))))
      (gdn-pool-release-slot! pool slot0))))

;; Certified M13 Bridge into `Reasoning.temporal-causality` (`:gerbil-ascent`).
(def (decision-head-project-to-ascent!
       head sess req-id state-text question-text option-specs
       min-confidence est-remaining inject-cost answer-overhead encode-fn)
  (let ((opt-texts (map car option-specs)))
    (let-values (((best-idx probs _logits head-ms total-ms)
                  (decision-head-score-session!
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
