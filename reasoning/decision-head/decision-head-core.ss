;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generic Model-Profile-Driven Pure-Scheme Non-Autoregressive Decision Head
;;; Core: Safetensors Loader, Structs & Multi-Kind CPU Evaluator
;;; (`reasoning/decision-head/decision-head-core.ss`).
;;; Zero hardcoded dims, zero C/FFI.

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u64-le)
        :tao3k/kontinuum/models/profile/decision-head-profile
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-file-info-size host-storage-call-with-input-file host-storage-file-exists? host-storage-file-info)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector!))

(export
  (struct-out decision-head-block)
  (struct-out decision-head)
  decision-head-kind-valid?
  decision-head-activation-valid?
  decision-head-temperature-valid?
  decision-head-geometry-valid?
  decision-head-discover
  decision-head-load
  decision-head-load-dir
  decision-head-info
  decision-head-backend-id
  set-decision-head-backend-id!
  decision-head-device-mounted?
  set-decision-head-device-eval-fn!
  set-decision-head-device-resident-hooks!
  decision-head-eval-cpu
  decision-head-eval)

(declare (block) (standard-bindings) (extended-bindings))

;; Load-time immutable O(1) `eq?` validation sets for head-kind and activation.
(def +dh-allowed-head-kinds+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'option-set-interactor-bilinear #t)
    (hash-put! ht 'linear-probe #t)
    (hash-put! ht 'mlp-verifier #t)
    ht))

(def +dh-allowed-activations+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'gelu-exact #t)
    (hash-put! ht 'silu #t)
    (hash-put! ht 'relu #t)
    ht))

(def (decision-head-kind-valid? k) => :boolean
  (and (symbol? k) (hash-key? +dh-allowed-head-kinds+ k)))

(def (decision-head-activation-valid? a) => :boolean
  (and (symbol? a) (hash-key? +dh-allowed-activations+ a)))

(def (decision-head-temperature-valid? t) => :boolean
  (and (real? t) (finite? t) (fl> (exact->inexact t) 0.0)))

(def (decision-head-geometry-valid? h d l nh hd f) => :boolean
  (and (fixnum? h) (fixnum? d) (fixnum? l)
       (fixnum? nh) (fixnum? hd) (fixnum? f)
       (fx> h 0) (fx> d 0) (fx> l 0) (fx> nh 0) (fx> hd 0) (fx> f 0)
       (fx= (fx* nh hd) d)))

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
   device-backend-id
   device-eval-fn
   device-resident-eval-fn
   device-act-info-fn
   device-lease-fn)
  final: #t)

(def (%now-ms) (* (host-clock-now-s) 1000.0))

(def (%strip-trailing-slash p)
  (let ((n (string-length p)))
    (if (and (fx> n 1) (char=? (string-ref p (fx- n 1)) #\/))
      (substring p 0 (fx- n 1))
      p)))

(def (%read-u64-le u8 off) (u8-ref-u64-le u8 off))

;; Discover `<model-dir>/<weight-file>` according to `profile` (default `DecisionHeadProfile.`).
;; Returns `#f` cleanly for standard backbone models without a decision head.
(def (decision-head-discover model-dir (profile DecisionHeadProfile.))
  (and (string? model-dir)
       (fx> (string-length model-dir) 0)
       (let ((cand (string-append (%strip-trailing-slash model-dir) "/" (.@ profile weight-file))))
         (and (host-storage-file-exists? cand) cand))))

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
  (unless (and (string? safetensors-path) (fx> (string-length safetensors-path) 0))
    (error "decision-head-load: expected non-empty path string" safetensors-path))
  (unless (host-storage-file-exists? safetensors-path)
    (error "decision-head-load: file does not exist" safetensors-path))
  (let* ((fbytes (host-file-info-size (host-storage-file-info safetensors-path)))
         (_      (when (< fbytes 16)
                   (error "decision-head-load: truncated safetensors file" safetensors-path fbytes)))
         (raw    (make-u8vector fbytes 0)))
    (host-storage-call-with-input-file (list path: safetensors-path buffering: #f)
      (lambda (p)
        (let ((nread (host-port-read-subu8vector! raw 0 fbytes p)))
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
               (_    (unless (decision-head-kind-valid? kind)
                       (error "decision-head-load: unsupported head-kind" kind)))
               (_    (unless (decision-head-activation-valid? act)
                       (error "decision-head-load: unsupported activation" act)))
               (bind (lambda (role) (decision-head-profile-binding profile role)))
               (eps-raw  (.@ profile layer-norm-eps))
               (temp-raw (or temp-override (.@ profile temperature)))
               (_    (unless (decision-head-temperature-valid? eps-raw)
                       (error "decision-head-load: invalid layer-norm-eps" eps-raw)))
               (_    (unless (decision-head-temperature-valid? temp-raw)
                       (error "decision-head-load: invalid temperature" temp-raw)))
               (eps  (exact->inexact eps-raw))
               (temp (exact->inexact temp-raw))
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
                    (HD (if (and (fixnum? NH) (fx> NH 0)) (fxquotient D NH) 0))
                    (_  (unless (decision-head-geometry-valid? H D L NH HD F)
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
                 'portable-cpu #f #f #f #f)))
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
                   'portable-cpu #f #f #f #f))))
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
                   'portable-cpu #f #f #f #f))))
            (else
             (error "decision-head-load: unsupported head-kind" kind))))))))

;; Discover + resolve POO `DecisionHeadProfile` from `<model-dir>` and load it,
;; or return `#f` cleanly if no bundled decision head exists.
(def (decision-head-load-dir model-dir (base-profile DecisionHeadProfile.))
  (let ((path (decision-head-discover model-dir base-profile)))
    (and path
         (let ((resolved (resolve-decision-head-profile-from-dir model-dir base-profile)))
           (decision-head-load path resolved)))))

(def (decision-head-backend-id head)
  (if (decision-head? head)
    (or (decision-head-device-backend-id head) 'portable-cpu)
    'portable-cpu))

(def (set-decision-head-backend-id! head bid)
  (unless (and (decision-head? head) (symbol? bid))
    (error "set-decision-head-backend-id!: expected decision-head and symbol" head bid))
  (set! (decision-head-device-backend-id head) bid))

(def (decision-head-device-mounted? head)
  (and (decision-head? head)
       (procedure? (decision-head-device-eval-fn head))))

(def (set-decision-head-device-eval-fn! head fn)
  (unless (and (decision-head? head) (or (not fn) (procedure? fn)))
    (error "set-decision-head-device-eval-fn!: expected decision-head and procedure or #f" head fn))
  (set! (decision-head-device-eval-fn head) fn))

(def (set-decision-head-device-resident-hooks! head resident-fn act-info-fn (lease-fn #f))
  (unless (and (decision-head? head)
               (or (not resident-fn) (procedure? resident-fn))
               (or (not act-info-fn) (procedure? act-info-fn))
               (or (not lease-fn) (procedure? lease-fn)))
    (error "set-decision-head-device-resident-hooks!: invalid hook arguments" head))
  (set! (decision-head-device-resident-eval-fn head) resident-fn)
  (set! (decision-head-device-act-info-fn head) act-info-fn)
  (set! (decision-head-device-lease-fn head) lease-fn))

(def (decision-head-info head)
  (unless (decision-head? head)
    (error "decision-head-info: expected decision-head" head))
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
        (cons 'backend (decision-head-backend-id head))
        (cons 'device-mounted? (decision-head-device-mounted? head))))

;; ============================================================================
;; Dimension-Agnostic Multi-Kind Pure-Scheme Flonum Reference Kernels (ZERO C/FFI)
;; ============================================================================

;; Row-major C[M, N] = A[M, K] * B[N, K]^T + bias[N] (if bias != #f).
;; 4-way unrolled inner dot preserving exact left-to-right `fl+` order (0-ULP deterministic).
(def (%dh-linear! a b-nk bias M N K out)
  (let ((k-end4 (fx- K 3)))
    (let m-lp ((m 0))
      (when (fx< m M)
        (let ((a-off (fx* m K))
              (c-off (fx* m N)))
          (let n-lp ((n 0))
            (when (fx< n N)
              (let ((b-off (fx* n K))
                    (init  (if bias (f32vector-ref bias n) 0.0)))
                (let k4-lp ((k 0) (acc init))
                  (if (fx< k k-end4)
                    (let* ((ai (fx+ a-off k))
                           (bi (fx+ b-off k))
                           (a0 (fl+ acc (fl* (f32vector-ref a ai) (f32vector-ref b-nk bi))))
                           (a1 (fl+ a0  (fl* (f32vector-ref a (fx+ ai 1)) (f32vector-ref b-nk (fx+ bi 1)))))
                           (a2 (fl+ a1  (fl* (f32vector-ref a (fx+ ai 2)) (f32vector-ref b-nk (fx+ bi 2)))))
                           (a3 (fl+ a2  (fl* (f32vector-ref a (fx+ ai 3)) (f32vector-ref b-nk (fx+ bi 3))))))
                      (k4-lp (fx+ k 4) a3))
                    (let k-lp ((k k) (acc acc))
                      (if (fx>= k K)
                        (f32vector-set! out (fx+ c-off n) acc)
                        (k-lp (fx+ k 1)
                              (fl+ acc (fl* (f32vector-ref a (fx+ a-off k))
                                            (f32vector-ref b-nk (fx+ b-off k))))))))))
              (n-lp (fx+ n 1)))))
        (m-lp (fx+ m 1))))))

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
          (let ((src (car xs)))
            (unless (and (f32vector? src) (fx>= (f32vector-length src) H))
              (error "decision-head-eval-cpu: option hidden vector too short" i H))
            (subf32vector-move! src 0 H v (fx* i H)))
          (lp (cdr xs) (fx+ i 1))))
      v)
    opt-hiddens))

(def (%dh-build-inputs q-hidden oh-packed K H concat-q?)
  (if (not concat-q?)
    oh-packed
    (begin
      (unless (and (f32vector? q-hidden) (fx>= (f32vector-length q-hidden) H))
        (error "decision-head-eval-cpu: query hidden vector too short" H))
      (let* ((d-in (fx* 2 H))
             (out  (make-f32vector (fx* K d-in) 0.0)))
        (do ((k 0 (fx+ k 1))) ((fx>= k K))
          (let ((o-off (fx* k d-in))
                (s-off (fx* k H)))
            (subf32vector-move! q-hidden 0 H out o-off)
            (subf32vector-move! oh-packed s-off (fx+ s-off H) out (fx+ o-off H))))
        out))))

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
  (unless (decision-head? head)
    (error "decision-head-eval-cpu: expected decision-head" head))
  (let* ((t0       (%now-ms))
         (kind     (decision-head-head-kind head))
         (act      (decision-head-activation head))
         (H        (decision-head-input-dim head))
         (temp-raw (or temp-override (decision-head-temperature head)))
         (_        (unless (decision-head-temperature-valid? temp-raw)
                     (error "decision-head-eval-cpu: invalid temperature" temp-raw)))
         (temp     (exact->inexact temp-raw))
         (K        (cond
                     ((list? opt-hiddens) (length opt-hiddens))
                     ((f32vector? opt-hiddens)
                      (let ((len (f32vector-length opt-hiddens)))
                        (unless (fx= (fxmodulo len H) 0)
                          (error "decision-head-eval-cpu: packed opt-hiddens not divisible by input-dim" len H))
                        (fxquotient len H)))
                     (else
                      (error "decision-head-eval-cpu: opt-hiddens must be list or f32vector" opt-hiddens))))
         (_        (when (fx< K 2)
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
       (let* ((_    (unless (and (f32vector? q-hidden) (fx>= (f32vector-length q-hidden) H))
                      (error "decision-head-eval-cpu: query hidden vector too short" H)))
              (D    (decision-head-set-dim head))
              (L    (decision-head-set-layers head))
              (F    (decision-head-ffn-dim head))
              (NH   (decision-head-set-heads head))
              (HD   (decision-head-head-dim head))
              (eps  (decision-head-ln-eps head))
              (stride3  (fx* 3 D))
              (two-d    (fx* 2 D))
              (tot      (fx* K D))
              (kf       (fx* K F))
              (q-emb    (make-f32vector D 0.0))
              (opts     (make-f32vector tot 0.0))
              (norm-buf (make-f32vector tot 0.0))
              (qkv      (make-f32vector (fx* K stride3) 0.0))
              (attn-out (make-f32vector tot 0.0))
              (proj-out (make-f32vector tot 0.0))
              (ffn-mid  (make-f32vector kf 0.0))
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
             (%dh-linear! norm-buf (decision-head-block-in-proj-w blk) (decision-head-block-in-proj-b blk) K stride3 D qkv)
             (do ((i 0 (fx+ i 1))) ((fx>= i K))
               (let ((qi-base (fx* i stride3))
                     (oi-base (fx* i D)))
                 (do ((hd 0 (fx+ hd 1))) ((fx>= hd NH))
                   (let ((h-off (fx* hd HD)) (smax -1e300))
                     (let ((qi-h (fx+ qi-base h-off))
                           (k-h  (fx+ D h-off)))
                       (do ((j 0 (fx+ j 1))) ((fx>= j K))
                         (let ((kj-base (fx+ (fx* j stride3) k-h)))
                           (let dlp ((d 0) (dot 0.0))
                             (if (fx>= d HD)
                               (let ((s (fl* dot inv-shd)))
                                 (f64vector-set! sc-buf j s)
                                 (when (fl> s smax) (set! smax s)))
                               (dlp (fx+ d 1)
                                    (fl+ dot (fl* (f32vector-ref qkv (fx+ qi-h d))
                                                  (f32vector-ref qkv (fx+ kj-base d))))))))))
                     (let ((denom (let slp ((j 0) (acc 0.0))
                                    (if (fx>= j K)
                                      acc
                                      (let ((e (flexp (fl- (f64vector-ref sc-buf j) smax))))
                                        (f64vector-set! sc-buf j e)
                                        (slp (fx+ j 1) (fl+ acc e)))))))
                       (let ((inv-d (if (fl> denom 0.0) (fl/ 1.0 denom) (fl/ 1.0 (exact->inexact K))))
                             (v-h   (fx+ two-d h-off))
                             (o-h   (fx+ oi-base h-off)))
                         ;; Normalize attention weights once per head (eliminates K*HD redundant fl* ops).
                         (do ((j 0 (fx+ j 1))) ((fx>= j K))
                           (f64vector-set! sc-buf j (fl* (f64vector-ref sc-buf j) inv-d)))
                         (do ((d 0 (fx+ d 1))) ((fx>= d HD))
                           (let vlp ((j 0) (acc 0.0) (v-off (fx+ v-h d)))
                             (if (fx>= j K)
                               (f32vector-set! attn-out (fx+ o-h d) acc)
                               (vlp (fx+ j 1)
                                    (fl+ acc (fl* (f64vector-ref sc-buf j)
                                                  (f32vector-ref qkv v-off)))
                                    (fx+ v-off stride3)))))))))))
             (%dh-linear! attn-out (decision-head-block-out-proj-w blk) (decision-head-block-out-proj-b blk) K D D proj-out)
             (do ((i 0 (fx+ i 1))) ((fx>= i tot))
               (f32vector-set! opts i (fl+ (f32vector-ref opts i) (f32vector-ref proj-out i))))
             (%dh-layernorm! opts (decision-head-block-ffn-norm-w blk) (decision-head-block-ffn-norm-b blk) K D eps norm-buf)
             (%dh-linear! norm-buf (decision-head-block-ffn0-w blk) (decision-head-block-ffn0-b blk) K F D ffn-mid)
             (%dh-apply-act! act ffn-mid kf)
             (%dh-linear! ffn-mid (decision-head-block-ffn2-w blk) (decision-head-block-ffn2-b blk) K D F proj-out)
             (do ((i 0 (fx+ i 1))) ((fx>= i tot))
               (f32vector-set! opts i (fl+ (f32vector-ref opts i) (f32vector-ref proj-out i))))))
         (let ((qc-vec (make-f32vector D 0.0))
               (oc-mat (make-f32vector tot 0.0))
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
  (let ((dfn (decision-head-device-eval-fn head)))
    (if (procedure? dfn)
      (dfn head q-hidden opt-hiddens temp-override)
      (decision-head-eval-cpu head q-hidden opt-hiddens temp-override))))

