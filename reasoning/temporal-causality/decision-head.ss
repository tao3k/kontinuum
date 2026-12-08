;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generic Model-Profile-Driven Pure-Scheme Non-Autoregressive Decision Head
;;; Loader, Multi-Kind Evaluator, Prefix-Anchor Cache & M13 ASCENT Bridge
;;; (`reasoning/temporal-causality/decision-head.ss`, Ceilings XXIX-XXXI).
;;; Zero hardcoded dims, zero C/FFI, LM-head-free zero-copy GPU handoff (M22),
;;; cross-turn M15 prefix-anchor cache (M23), factored `opt-lcp` (M27), and
;;; canonical `'decision-head` projection (M25).

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/profile/decision-head-profile
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/concurrency/atomic
        "think-deduction.ss"
        "think-stream.ss")

(export
  (struct-out decision-head-block)
  (struct-out decision-head)
  (struct-out decision-head-prefix-cache)
  decision-head-discover
  decision-head-load
  decision-head-load-dir
  decision-head-info
  decision-head-metal-mounted?
  set-decision-head-metal-eval-fn!
  set-decision-head-metal-resident-hooks!
  decision-head-eval-cpu
  decision-head-eval
  decision-head-prefix-cache-new
  decision-head-prefix-cache-release!
  decision-head-prefix-cache-stats
  decision-head-handoff-stats
  decision-head-reset-handoff-stats!
  decision-head-score-session!
  decision-head-project-to-ascent!)

(declare (block) (standard-bindings) (extended-bindings))

(def %dh-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def *dh-zero-copy-handoffs*  (make-fx-counter 0))
(def *dh-host-roundtrips*     (make-fx-counter 0))
(def *dh-resident-evals*      (make-fx-counter 0))
(def *dh-lmhead-calls*        (make-fx-counter 0))
(def *dh-opt-lcp-saved*       (make-fx-counter 0))

(def (decision-head-handoff-stats)
  (list (cons 'zero-copy-handoffs  (fx-counter-ref *dh-zero-copy-handoffs*))
        (cons 'host-roundtrips     (fx-counter-ref *dh-host-roundtrips*))
        (cons 'resident-evals      (fx-counter-ref *dh-resident-evals*))
        (cons 'lmhead-vocab-calls  (fx-counter-ref *dh-lmhead-calls*))
        (cons 'opt-lcp-toks-saved  (fx-counter-ref *dh-opt-lcp-saved*))))

(def (decision-head-reset-handoff-stats!)
  (fx-counter-set! *dh-zero-copy-handoffs* 0)
  (fx-counter-set! *dh-host-roundtrips* 0)
  (fx-counter-set! *dh-resident-evals* 0)
  (fx-counter-set! *dh-lmhead-calls* 0)
  (fx-counter-set! *dh-opt-lcp-saved* 0))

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
   activation
   concat-query?
   path file-bytes
   input-dim set-dim set-layers set-heads head-dim ffn-dim
   ln-eps temperature
   q-proj-w q-proj-b
   o-proj-w o-proj-b
   q-compat-w o-compat-w
   blocks
   probe-w probe-b
   mlp0-w mlp0-b mlp2-w mlp2-b
   metal-eval-fn
   metal-resident-eval-fn
   metal-act-info-fn)
  final: #t)

(defstruct decision-head-prefix-cache
  (sess pool slot-id prefix-toks hits misses tokens-saved)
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

(def (%load-f32-tensor-opt hdr payload dbytes name expected-elems)
  (if (hash-table? (hash-get hdr name))
    (%load-f32-tensor hdr payload dbytes name expected-elems)
    #f))

;; Resolve `(values H concat-query?)` from explicit profile `input-dim` and tensor `D_in`.
(def (%resolve-input-and-concat prof-h d-in)
  (cond
    ((and (fixnum? prof-h) (fx> prof-h 0))
     (cond
       ((fx= d-in (fx* 2 prof-h)) (values prof-h #t))
       ((fx= d-in prof-h)         (values prof-h #f))
       (else (error "decision-head-load: tensor input width mismatches profile input-dim"
                    d-in prof-h))))
    (else (values d-in #f))))

;; Load any `decision_head.safetensors` driven by a POO `DecisionHeadProfile`
;; across all three `DecisionHeadKindSymbol` architectures.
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
        (let* ((kind (or (.@ profile head-kind) 'option-set-interactor-bilinear))
               (act  (or (.@ profile activation) 'gelu-exact))
               (bind (lambda (role) (decision-head-profile-binding profile role)))
               (eps  (exact->inexact (.@ profile layer-norm-eps)))
               (temp (exact->inexact (or temp-override (.@ profile temperature))))
               (get  (lambda (nm cnt) (%load-f32-tensor hdr pay dbytes nm cnt)))
               (geto (lambda (nm cnt) (%load-f32-tensor-opt hdr pay dbytes nm cnt))))
          (case kind
            ((option-set-interactor-bilinear)
             (let* ((qpw-nm (bind 'q-proj-w))
                    (bpfx   (bind 'block-pfx))
                    (anw-nm (bind 'attn-norm-w))
                    (ff0-nm (bind 'ffn0-w))
                    (qsh    (%hdr-tensor-shape hdr qpw-nm))
                    (f0sh   (%hdr-tensor-shape hdr (string-append bpfx "0." ff0-nm)))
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
                 profile kind act #f
                 safetensors-path fbytes
                 H D L NH HD F eps temp
                 qpw qpb opw opb qcw ocw blks
                 #f #f #f #f #f #f
                 #f #f #f)))
            ((linear-probe)
             (let* ((pw-nm (bind 'probe-w))
                    (pb-nm (bind 'probe-b))
                    (psh   (%hdr-tensor-shape hdr pw-nm))
                    (d-in  (cond
                             ((and (pair? psh) (pair? (cdr psh))) (cadr psh))
                             ((pair? psh) (car psh))
                             (else (error "decision-head-load: missing probe.weight shape" pw-nm)))))
               (let-values (((H concat-q?) (%resolve-input-and-concat (.@ profile input-dim) d-in)))
                 (make-decision-head
                   profile kind act concat-q?
                   safetensors-path fbytes
                   H 1 0 1 1 0 eps temp
                   #f #f #f #f #f #f #f
                   (get pw-nm d-in)
                   (geto pb-nm 1)
                   #f #f #f #f
                   #f #f #f))))
            ((mlp-verifier)
             (let* ((m0w-nm (bind 'mlp0-w))
                    (m0b-nm (bind 'mlp0-b))
                    (m2w-nm (bind 'mlp2-w))
                    (m2b-nm (bind 'mlp2-b))
                    (sh0    (%hdr-tensor-shape hdr m0w-nm))
                    (F      (or (.@ profile ffn-dim)
                                (and (pair? sh0) (car sh0))
                                (error "decision-head-load: missing mlp0 ffn-dim" m0w-nm)))
                    (d-in   (or (and (pair? sh0) (pair? (cdr sh0)) (cadr sh0))
                                (error "decision-head-load: missing mlp0 input dim" m0w-nm))))
               (let-values (((H concat-q?) (%resolve-input-and-concat (.@ profile input-dim) d-in)))
                 (make-decision-head
                   profile kind act concat-q?
                   safetensors-path fbytes
                   H 1 0 1 1 F eps temp
                   #f #f #f #f #f #f #f
                   #f #f
                   (get m0w-nm (* F d-in))
                   (geto m0b-nm F)
                   (get m2w-nm F)
                   (geto m2b-nm 1)
                   #f #f #f))))
            (else
             (error "decision-head-load: unsupported head-kind" kind))))))))

;; Discover + resolve POO `DecisionHeadProfile` from `<model-dir>` and load it,
;; or return `#f` cleanly if no bundled decision head exists.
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

(def (set-decision-head-metal-resident-hooks! head resident-fn act-info-fn)
  (set! (decision-head-metal-resident-eval-fn head) resident-fn)
  (set! (decision-head-metal-act-info-fn head) act-info-fn))

(def (decision-head-info head)
  (list (cons 'head-profile-id (.@ (decision-head-profile head) head-profile-id))
        (cons 'head-kind (decision-head-head-kind head))
        (cons 'activation (decision-head-activation head))
        (cons 'concat-query? (decision-head-concat-query? head))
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
;; Dimension-Agnostic Multi-Kind Pure-Scheme Flonum Reference Kernels (ZERO C/FFI)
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

(def (%dh-apply-act! act vec n)
  (case act
    ((silu)
     (do ((i 0 (fx+ i 1))) ((fx>= i n))
       (let ((x (f32vector-ref vec i)))
         (f32vector-set! vec i (fl/ x (fl+ 1.0 (flexp (fl- x))))))))
    ((relu)
     (do ((i 0 (fx+ i 1))) ((fx>= i n))
       (let ((x (f32vector-ref vec i)))
         (f32vector-set! vec i (if (fl> x 0.0) x 0.0)))))
    (else
     (do ((i 0 (fx+ i 1))) ((fx>= i n))
       (f32vector-set! vec i (%dh-gelu-exact (f32vector-ref vec i)))))))

(def (%dh-pack-options opt-hiddens K H)
  (if (list? opt-hiddens)
    (let ((v (make-f32vector (fx* K H) 0.0)))
      (let lp ((xs opt-hiddens) (i 0))
        (when (pair? xs)
          (let ((src (car xs)) (off (fx* i H)))
            (do ((d 0 (fx+ d 1))) ((fx>= d H))
              (f32vector-set! v (fx+ off d) (f32vector-ref src d))))
          (lp (cdr xs) (fx+ i 1))))
      v)
    opt-hiddens))

(def (%dh-build-inputs q-hidden oh-packed K H concat-q?)
  (if (not concat-q?)
    oh-packed
    (let* ((d-in (fx* 2 H))
           (out  (make-f32vector (fx* K d-in) 0.0)))
      (do ((k 0 (fx+ k 1))) ((fx>= k K))
        (let ((o-off (fx* k d-in))
              (s-off (fx* k H)))
          (do ((d 0 (fx+ d 1))) ((fx>= d H))
            (f32vector-set! out (fx+ o-off d) (f32vector-ref q-hidden d))
            (f32vector-set! out (fx+ o-off (fx+ H d)) (f32vector-ref oh-packed (fx+ s-off d))))))
      out)))

(def (%dh-finish-logits logits K t0)
  (let ((probs    (make-f64vector K 0.0))
        (max-l    -1e300)
        (best-idx 0))
    (do ((k 0 (fx+ k 1))) ((fx>= k K))
      (let ((lg (f64vector-ref logits k)))
        (when (fl> lg max-l)
          (set! max-l lg)
          (set! best-idx k))))
    (let ((z (let zlp ((k 0) (acc 0.0))
               (if (fx>= k K)
                 acc
                 (let ((e (flexp (fl- (f64vector-ref logits k) max-l))))
                   (f64vector-set! probs k e)
                   (zlp (fx+ k 1) (fl+ acc e)))))))
      (let ((inv-z (if (fl> z 0.0) (fl/ 1.0 z) (fl/ 1.0 (exact->inexact K)))))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (f64vector-set! probs k (fl* (f64vector-ref probs k) inv-z)))))
    (values best-idx probs logits (- (%now-ms) t0))))

;; Universal Multi-Kind CPU Reference Evaluator (supports ALL 3 `DecisionHeadKindSymbol`s).
(def (decision-head-eval-cpu head q-hidden opt-hiddens (temp-override #f))
  (let* ((t0   (%now-ms))
         (kind (decision-head-head-kind head))
         (act  (decision-head-activation head))
         (H    (decision-head-input-dim head))
         (temp (exact->inexact (or temp-override (decision-head-temperature head))))
         (K    (if (list? opt-hiddens)
                 (length opt-hiddens)
                 (fxquotient (f32vector-length opt-hiddens) H)))
         (_    (when (fx< K 2)
                 (error "decision-head-eval-cpu: requires at least 2 options" K)))
         (oh-packed (%dh-pack-options opt-hiddens K H)))
    (case kind
      ((linear-probe)
       (let* ((cq?    (decision-head-concat-query? head))
              (d-in   (if cq? (fx* 2 H) H))
              (xin    (%dh-build-inputs q-hidden oh-packed K H cq?))
              (raw    (make-f32vector K 0.0))
              (logits (make-f64vector K 0.0))
              (inv-t  (fl/ 1.0 temp)))
         (%dh-linear! xin (decision-head-probe-w head) (decision-head-probe-b head) K 1 d-in raw)
         (do ((k 0 (fx+ k 1))) ((fx>= k K))
           (f64vector-set! logits k (fl* (f32vector-ref raw k) inv-t)))
         (%dh-finish-logits logits K t0)))
      ((mlp-verifier)
       (let* ((cq?    (decision-head-concat-query? head))
              (d-in   (if cq? (fx* 2 H) H))
              (F      (decision-head-ffn-dim head))
              (xin    (%dh-build-inputs q-hidden oh-packed K H cq?))
              (mid    (make-f32vector (fx* K F) 0.0))
              (raw    (make-f32vector K 0.0))
              (logits (make-f64vector K 0.0))
              (inv-t  (fl/ 1.0 temp)))
         (%dh-linear! xin (decision-head-mlp0-w head) (decision-head-mlp0-b head) K F d-in mid)
         (%dh-apply-act! act mid (fx* K F))
         (%dh-linear! mid (decision-head-mlp2-w head) (decision-head-mlp2-b head) K 1 F raw)
         (do ((k 0 (fx+ k 1))) ((fx>= k K))
           (f64vector-set! logits k (fl* (f32vector-ref raw k) inv-t)))
         (%dh-finish-logits logits K t0)))
      (else
       (let* ((D    (decision-head-set-dim head))
              (L    (decision-head-set-layers head))
              (F    (decision-head-ffn-dim head))
              (NH   (decision-head-set-heads head))
              (HD   (decision-head-head-dim head))
              (eps  (decision-head-ln-eps head))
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
         (%dh-linear! q-hidden  (decision-head-q-proj-w head) (decision-head-q-proj-b head) 1 D H q-emb)
         (%dh-linear! oh-packed (decision-head-o-proj-w head) (decision-head-o-proj-b head) K D H opts)
         (do ((k 0 (fx+ k 1))) ((fx>= k K))
           (let ((off (fx* k D)))
             (do ((d 0 (fx+ d 1))) ((fx>= d D))
               (f32vector-set! opts (fx+ off d) (fl+ (f32vector-ref opts (fx+ off d)) (f32vector-ref q-emb d))))))
         (do ((l 0 (fx+ l 1))) ((fx>= l L))
           (let ((blk (vector-ref blks l)))
             (%dh-layernorm! opts (decision-head-block-attn-norm-w blk) (decision-head-block-attn-norm-b blk) K D eps norm-buf)
             (%dh-linear! norm-buf (decision-head-block-in-proj-w blk) (decision-head-block-in-proj-b blk) K (fx* 3 D) D qkv)
             (do ((i 0 (fx+ i 1))) ((fx>= i K))
               (let ((qi-base (fx* i (fx* 3 D)))
                     (oi-base (fx* i D)))
                 (do ((hd 0 (fx+ hd 1))) ((fx>= hd NH))
                   (let ((h-off (fx* hd HD)) (smax -1e300))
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
             (%dh-apply-act! act ffn-mid (fx* K F))
             (%dh-linear! ffn-mid (decision-head-block-ffn2-w blk) (decision-head-block-ffn2-b blk) K D F proj-out)
             (let ((tot (fx* K D)))
               (do ((i 0 (fx+ i 1))) ((fx>= i tot))
                 (f32vector-set! opts i (fl+ (f32vector-ref opts i) (f32vector-ref proj-out i)))))))
         (let ((qc-vec (make-f32vector D 0.0))
               (oc-mat (make-f32vector (fx* K D) 0.0))
               (logits (make-f64vector K 0.0))
               (scale  (fl/ 1.0 (fl* (flsqrt (exact->inexact D)) temp))))
           (%dh-linear! q-emb (decision-head-q-compat-w head) #f 1 D D qc-vec)
           (%dh-linear! opts  (decision-head-o-compat-w head) #f K D D oc-mat)
           (do ((k 0 (fx+ k 1))) ((fx>= k K))
             (let ((off (fx* k D)))
               (let dlp ((d 0) (dot 0.0))
                 (if (fx>= d D)
                   (f64vector-set! logits k (fl* dot scale))
                   (dlp (fx+ d 1)
                        (fl+ dot (fl* (f32vector-ref qc-vec d)
                                      (f32vector-ref oc-mat (fx+ off d)))))))))
           (%dh-finish-logits logits K t0)))))))

(def (decision-head-eval head q-hidden opt-hiddens (temp-override #f))
  (let ((mfn (decision-head-metal-eval-fn head)))
    (if (procedure? mfn)
      (mfn head q-hidden opt-hiddens temp-override)
      (decision-head-eval-cpu head q-hidden opt-hiddens temp-override))))

;; ============================================================================
;; M23: Cross-Turn M15 GDN Pool Prefix-Anchor Cache
;; ============================================================================

(def (decision-head-prefix-cache-new sess)
  (let ((pool (model-session-gdn-pool sess)))
    (make-decision-head-prefix-cache sess pool -1 '() 0 0 0)))

(def (decision-head-prefix-cache-release! cache)
  (when (decision-head-prefix-cache? cache)
    (let ((sid (decision-head-prefix-cache-slot-id cache)))
      (when (fx>= sid 0)
        (gdn-pool-release-slot! (decision-head-prefix-cache-pool cache) sid)
        (set! (decision-head-prefix-cache-slot-id cache) -1)
        (set! (decision-head-prefix-cache-prefix-toks cache) '())))))

(def (decision-head-prefix-cache-stats cache)
  (list (cons 'slot-id      (decision-head-prefix-cache-slot-id cache))
        (cons 'prefix-len   (length (decision-head-prefix-cache-prefix-toks cache)))
        (cons 'hits         (decision-head-prefix-cache-hits cache))
        (cons 'misses       (decision-head-prefix-cache-misses cache))
        (cons 'tokens-saved (decision-head-prefix-cache-tokens-saved cache))))

(def (%toks-prefix? pfx full)
  (let lp ((a pfx) (b full))
    (cond
      ((null? a) #t)
      ((null? b) #f)
      ((fx= (car a) (car b)) (lp (cdr a) (cdr b)))
      (else #f))))

(def (%toks-lcp-len a b)
  (let lp ((x a) (y b) (n 0))
    (if (and (pair? x) (pair? y) (fx= (car x) (car y)))
      (lp (cdr x) (cdr y) (fx+ n 1))
      n)))

(def (%toks-take xs n)
  (let lp ((ls xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? ls))
      (reverse acc)
      (lp (cdr ls) (fx- k 1) (cons (car ls) acc)))))

(def (%toks-drop xs n)
  (let lp ((ls xs) (k n))
    (if (or (fx<= k 0) (null? ls))
      ls
      (lp (cdr ls) (fx- k 1)))))

(def (%toks-list-common-prefix-len toks-list)
  (if (or (null? toks-list) (null? (cdr toks-list)))
    0
    (let* ((first (car toks-list))
           (lcp   (let lp ((xs (cdr toks-list)) (best (fx- (length first) 1)))
                    (if (or (null? xs) (fx<= best 0))
                      (fxmax 0 best)
                      (let* ((cur (car xs))
                             (m   (fxmin (fx- (length cur) 1) (%toks-lcp-len first cur))))
                        (lp (cdr xs) (fxmin best m)))))))
      lcp)))

;; ============================================================================
;; M22 + M23 + M27: Zero-Copy Factored-Option Prefix-Cached Scoring
;; ============================================================================

(def +dh-system-prompt+
  "\x01;system\x02;You are a probabilistic decision model. Evaluate each candidate option against the state and question.")

(def (decision-head-score-session!
       head sess state-text question-text option-texts (prefix-cache #f))
  (let* ((t0       (%now-ms))
         (tok      (vector-ref sess 3))
         (H        (model-session-hidden-size sess))
         (_        (unless (fx= H (decision-head-input-dim head))
                     (error "decision-head-score-session!: backbone hidden-size != decision-head input-dim"
                            H (decision-head-input-dim head))))
         (K        (length option-texts))
         (stable-s (if (pair? state-text) (car state-text) ""))
         (full-s   (if (pair? state-text)
                     (string-append (car state-text) (cdr state-text))
                     state-text))
         (prefix-wire
          (string-append
            +dh-system-prompt+
            "\x01;user\x02;State:\n" full-s "\n\nQuestion:\n" question-text))
         (q-toks   (model-session-encode-chat-tokens sess prefix-wire #f))
         (pool     (model-session-gdn-pool sess))
         (q-row    0))
    ;; M23: Cross-turn prefix-anchor lookup or fresh anchor seed (LM-head-free!)
    (if (decision-head-prefix-cache? prefix-cache)
      (let* ((sid   (decision-head-prefix-cache-slot-id prefix-cache))
             (ctoks (decision-head-prefix-cache-prefix-toks prefix-cache))
             (clen  (length ctoks)))
        (if (and (fx>= sid 0) (fx> clen 0) (fx< clen (length q-toks))
                 (%toks-prefix? ctoks q-toks))
          (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot! pool sid 0)))
            (unless (= rc 0)
              (error "decision-head-score-session!: prefix-anchor restore failed" rc sid))
            (set! (decision-head-prefix-cache-hits prefix-cache)
                  (fx+ (decision-head-prefix-cache-hits prefix-cache) 1))
            (set! (decision-head-prefix-cache-tokens-saved prefix-cache)
                  (fx+ (decision-head-prefix-cache-tokens-saved prefix-cache) clen))
            (let-values (((_hb r _hd) (model-session-forward-hidden! sess (%toks-drop q-toks clen))))
              (set! q-row r)))
          (let* ((probe-wire (string-append +dh-system-prompt+
                                            "\x01;user\x02;State:\n" stable-s "\n__ANCHOR_PROBE__"))
                 (probe-toks (model-session-encode-chat-tokens sess probe-wire #f))
                 (alen       (fxmin (fx- (length q-toks) 1) (%toks-lcp-len probe-toks q-toks))))
            (decision-head-prefix-cache-release! prefix-cache)
            (set! (decision-head-prefix-cache-misses prefix-cache)
                  (fx+ (decision-head-prefix-cache-misses prefix-cache) 1))
            (model-session-reset! sess)
            (if (fx> alen 0)
              (let ((atoks (%toks-take q-toks alen))
                    (dtoks (%toks-drop q-toks alen)))
                (model-session-forward-hidden! sess atoks)
                (let ((nsid (model-session-snapshot-slot! sess -1 1)))
                  (when (fx>= nsid 0)
                    (set! (decision-head-prefix-cache-slot-id prefix-cache) nsid)
                    (set! (decision-head-prefix-cache-prefix-toks prefix-cache) atoks)))
                (let-values (((_hb r _hd) (model-session-forward-hidden! sess dtoks)))
                  (set! q-row r)))
              (let-values (((_hb r _hd) (model-session-forward-hidden! sess q-toks)))
                (set! q-row r))))))
      (begin
        (model-session-reset! sess)
        (let-values (((_hb r _hd) (model-session-forward-hidden! sess q-toks)))
          (set! q-row r))))
    ;; M22+M27: Capture `q-hidden` BEFORE forwarding shared `opt-lcp`, then snapshot `opt-fork-slot`!
    (let* ((rfn    (decision-head-metal-resident-eval-fn head))
           (afn    (decision-head-metal-act-info-fn head))
           (m-info (and (procedure? rfn) (procedure? afn) (fx>= K 2)
                        (let-values (((mprog act-buf a-qh a-oh max-k) (afn)))
                          (and (eq? mprog (vector-ref sess 2)) (fx<= K max-k)
                               (vector act-buf a-qh a-oh)))))
           (q-buf  (if m-info #f (make-f32vector H 0.0))))
      (if m-info
        (let ((rc (model-session-copy-hidden-to-buf! sess q-row (vector-ref m-info 0) (vector-ref m-info 1))))
          (unless (= rc 0)
            (error "decision-head-score-session!: zero-copy q handoff failed" rc))
          (fx-counter-add! *dh-zero-copy-handoffs* 1))
        (begin
          (model-session-read-hidden-f32! sess q-buf q-row)
          (fx-counter-add! *dh-host-roundtrips* 1)))
      (let* ((opt-toks-list (map (lambda (ot) (mg-tok-encode-list tok (string-append "\nOption: " ot))) option-texts))
             (opt-lcp-len   (%toks-list-common-prefix-len opt-toks-list)))
        (when (fx> opt-lcp-len 0)
          (model-session-forward-hidden! sess (%toks-take (car opt-toks-list) opt-lcp-len))
          (fx-counter-add! *dh-opt-lcp-saved* (fx* (fx- K 1) opt-lcp-len)))
        (let ((opt-slot (model-session-snapshot-slot! sess -1 1)))
          (when (< opt-slot 0)
            (error "decision-head-score-session!: failed to allocate M15 GDN option-fork slot"))
          (unwind-protect
            (let ((opt-hs '()))
              (let lp ((otoks-xs opt-toks-list) (idx 0))
                (when (pair? otoks-xs)
                  ;; M27: Skip redundant restore on `idx == 0` (live GPU state is already at `opt-slot`!)
                  (when (fx> idx 0)
                    (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot! pool opt-slot 0)))
                      (unless (= rc 0)
                        (error "decision-head-score-session!: GDN restore failed" rc idx))))
                  (let-values (((_hb o-row _hd)
                                (model-session-forward-hidden! sess (%toks-drop (car otoks-xs) opt-lcp-len))))
                    (if m-info
                      (let ((crc (model-session-copy-hidden-to-buf!
                                   sess o-row (vector-ref m-info 0)
                                   (fx+ (vector-ref m-info 2) (fx* idx (fx* H 4))))))
                        (unless (= crc 0)
                          (error "decision-head-score-session!: zero-copy opt handoff failed" crc idx))
                        (fx-counter-add! *dh-zero-copy-handoffs* 1))
                      (let ((o-buf (make-f32vector H 0.0)))
                        (model-session-read-hidden-f32! sess o-buf o-row)
                        (fx-counter-add! *dh-host-roundtrips* 1)
                        (set! opt-hs (cons o-buf opt-hs)))))
                  (lp (cdr otoks-xs) (fx+ idx 1))))
              (if m-info
                (begin
                  (fx-counter-add! *dh-resident-evals* 1)
                  (let-values (((best-idx probs logits head-ms) (rfn head K #f)))
                    (values best-idx probs logits head-ms (- (%now-ms) t0))))
                (let-values (((best-idx probs logits head-ms)
                              (decision-head-eval head q-buf (reverse opt-hs))))
                  (values best-idx probs logits head-ms (- (%now-ms) t0)))))
            (gdn-pool-release-slot! pool opt-slot)))))))

;; Certified M13 + M25 Bridge into `Reasoning.temporal-causality` (`:gerbil-ascent`).
(def (decision-head-project-to-ascent!
       head sess req-id state-text question-text option-specs
       min-confidence est-remaining inject-cost answer-overhead encode-fn
       (prefix-cache #f))
  (let ((opt-texts (map car option-specs)))
    (let-values (((best-idx probs _logits head-ms total-ms)
                  (decision-head-score-session!
                    head sess state-text question-text opt-texts prefix-cache)))
      (let* ((best-prob (f64vector-ref probs best-idx))
             (win-fact  (cdr (list-ref option-specs best-idx)))
             (verdict
              (if (fl>= best-prob (exact->inexact min-confidence))
                (ascent-think-observe-certified-fact!
                  req-id win-fact 'decision-head
                  est-remaining inject-cost answer-overhead encode-fn)
                'below-confidence-threshold)))
        (values verdict best-idx best-prob probs head-ms total-ms)))))
