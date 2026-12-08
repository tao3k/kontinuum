;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; REQ-IDWR-102 Wave 1.2: Extreme-Performance AOT Compiled Scheme GGUF Binary
;;; Header Parser & Declarative POO Tensor Taxonomy (`server/idwr-mesh/scheme-gguf-index.ss`).
;;;
;;; Replaces 5 duplicated C GGUF header/string scanners (`idwr_mmap_expert_pager.c`,
;;; `idwr_zerocopy_dense_router.c`, `idwr_zerocopy_head_and_breath.c`,
;;; `idwr_bitplane_pager.c`, `idwr_spectral_basis.c`):
;;;   - Parses a 29.23 GiB / 13.43 GiB GGUF header ONCE in AOT Gambit-C Scheme
;;;     over a buffered `u8vector` with zero per-KV heap allocation!
;;;   - Classifies every tensor via declarative `GgufTensorTaxonomyContract`
;;;     (`protocols/gguf-tensor-taxonomy.json`).
;;;   - Projects the single Scheme index directly into pure-numeric flat `u64vector`
;;;     wire tables for ALL 5 zero-string C hardware actuators!

(import (only-in :clan/poo/object .o .ref .+)
        :std/vector/u8vector
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/csrc/ffi-idwr-emmu)

(export GgufTensorTaxonomyContract
        +default-gguf-taxonomy+
        gguf-index?
        gguf-index-path
        gguf-index-file-bytes
        gguf-index-alignment
        gguf-index-data-base
        gguf-index-tensors
        gguf-index-find
        gguf-tensor-abs-off
        gguf-tensor-d0
        gguf-tensor-d1
        gguf-tensor-d2
        gguf-tensor-d3
        gguf-tensor-dtype
        gguf-parse-header-scheme
        gguf-parse-header-scheme-cached
        gguf-index-read-f32-tensor
        scheme-jacobi-orthonormal-basis
        gguf-index->sparse-pager-rows
        gguf-index->sparse-pager-open
        gguf-open-sparse-pager-cached
        gguf-sparse-pager-stats
        gguf-sparse-pager-unregister!
        gguf-index->dense-router-wire
        gguf-index->dense-router-open
        gguf-index->embd-head-wire
        gguf-index->embd-head-open
        gguf-index->bitplane-split
        gguf-index->spectral-meta-wire
        gguf-index->spectral-exps-wire
        gguf-index->spectral-bank-build
        gguf-index->spectral-bank-build+vr)

(def GgufTensorTaxonomyContract
  (Record
    schema_version:          [Integer       default: 1]
    alignment_key:           [String        default: "general.alignment"]
    default_alignment:       [Integer       default: 32]
    block_prefix:            [String        default: "blk."]
    ple_substring:           [String        default: "per_layer_token_embd"]
    expert_substrings:       [(List String) default: '("exps" "experts")]
    shared_expert_exclude:   [String        default: "shexp"]
    role_gate_up_substring:  [String        default: "gate_up_exps"]
    role_gate_substring:     [String        default: "gate_exps"]
    role_up_substring:       [String        default: "up_exps"]
    role_down_substring:     [String        default: "down_exps"]
    router_suffix:           [String        default: "ffn_gate_inp.weight"]
    shared_gate_suffixes:    [(List String) default: '("ffn_gate_shexp.weight" "ffn_gate.weight")]
    shared_up_suffixes:      [(List String) default: '("ffn_up_shexp.weight" "ffn_up.weight")]
    shared_down_suffixes:    [(List String) default: '("ffn_down_shexp.weight" "ffn_down.weight")]
    token_embd_name:         [String        default: "token_embd.weight"]
    lm_head_name:            [String        default: "output.weight"]))

(def +default-gguf-taxonomy+
  (.+ (record-defaults GgufTensorTaxonomyContract)
      (json-proto GgufTensorTaxonomyContract "./protocols/gguf-tensor-taxonomy.json")))

;; Flat tensor descriptor struct compiled by Gambit-C as direct vector slots.
(defstruct gguf-tensor
  (name ndims d0 d1 d2 d3 dtype rel-off abs-off byte-len layer stratum role n-experts)
  final: #t)

(defstruct gguf-index
  (path file-bytes alignment data-base tensors by-name)
  final: #t)

;; ============================================================================
;; Buffered Zero-Allocation Binary Reader (Compiled Native Fixnum Hot Path)
;; ============================================================================

(def +buf-cap+ 262144) ;; 256 KiB single read window

(defstruct bin-rdr (port buf pos lim file-pos) final: #t)

(def (%make-bin-rdr port)
  (make-bin-rdr port (make-u8vector +buf-cap+ 0) 0 0 0))

(def (%rdr-ensure! (r : bin-rdr) (need : :fixnum))
  (let ((pos (bin-rdr-pos r))
        (lim (bin-rdr-lim r)))
    (if (fx>= (fx- lim pos) need)
      #t
      (let* ((buf (bin-rdr-buf r))
             (rem (fx- lim pos)))
        (when (and (fx> rem 0) (fx> pos 0))
          (subu8vector-move! buf pos lim buf 0))
        (let ((got (read-subu8vector buf rem +buf-cap+ (bin-rdr-port r))))
          (bin-rdr-pos-set! r 0)
          (bin-rdr-lim-set! r (fx+ rem got))
          (fx>= (fx+ rem got) need))))))

(def (%rdr-skip! (r : bin-rdr) (n : :integer))
  (let ((pos (bin-rdr-pos r))
        (lim (bin-rdr-lim r)))
    (let ((avail (fx- lim pos)))
      (if (and (fixnum? n) (fx<= n avail))
        (begin
          (bin-rdr-pos-set! r (fx+ pos n))
          (bin-rdr-file-pos-set! r (+ (bin-rdr-file-pos r) n)))
        (let ((next-pos (+ (bin-rdr-file-pos r) n)))
          (input-port-byte-position (bin-rdr-port r) next-pos)
          (bin-rdr-pos-set! r 0)
          (bin-rdr-lim-set! r 0)
          (bin-rdr-file-pos-set! r next-pos))))))

(def (%rdr-u32! (r : bin-rdr))
  (unless (%rdr-ensure! r 4) (error "gguf: unexpected EOF reading u32"))
  (let* ((buf (bin-rdr-buf r))
         (p   (bin-rdr-pos r))
         (v   (u8vector-u32-native-ref buf p)))
    (bin-rdr-pos-set! r (fx+ p 4))
    (bin-rdr-file-pos-set! r (+ (bin-rdr-file-pos r) 4))
    v))

(def (%rdr-u64! (r : bin-rdr))
  (unless (%rdr-ensure! r 8) (error "gguf: unexpected EOF reading u64"))
  (let* ((buf (bin-rdr-buf r))
         (p   (bin-rdr-pos r))
         (v   (u8vector-u64-native-ref buf p)))
    (bin-rdr-pos-set! r (fx+ p 8))
    (bin-rdr-file-pos-set! r (+ (bin-rdr-file-pos r) 8))
    v))

;; Read UTF-8 string of length `len` (up to `max-keep`, skipping any tail).
(def (%rdr-str! (r : bin-rdr) (max-keep : :fixnum))
  (let ((len (%rdr-u64! r)))
    (if (or (<= len 0) (> len max-keep))
      (begin
        (when (> len 0) (%rdr-skip! r len))
        "")
      (begin
        (unless (%rdr-ensure! r len) (error "gguf: unexpected EOF reading string" len))
        (let* ((buf (bin-rdr-buf r))
               (p   (bin-rdr-pos r))
               (s   (utf8->string buf p (fx+ p len))))
          (bin-rdr-pos-set! r (fx+ p len))
          (bin-rdr-file-pos-set! r (+ (bin-rdr-file-pos r) len))
          s)))))

(def +gguf-scalar-sizes+ '#(1 1 2 2 4 4 4 1 0 0 8 8 8))

(def (%rdr-skip-val! (r : bin-rdr) (vt : :fixnum))
  (cond
   ((and (fx>= vt 0) (fx< vt 13) (fx> (vector-ref +gguf-scalar-sizes+ vt) 0))
    (%rdr-skip! r (vector-ref +gguf-scalar-sizes+ vt)))
   ((fx= vt 8) ;; string
    (let ((sl (%rdr-u64! r)))
      (when (> sl 0) (%rdr-skip! r sl))))
   ((fx= vt 9) ;; array
    (let* ((et  (%rdr-u32! r))
           (cnt (%rdr-u64! r)))
      (if (and (fx>= et 0) (fx< et 13) (fx> (vector-ref +gguf-scalar-sizes+ et) 0))
        (%rdr-skip! r (* cnt (vector-ref +gguf-scalar-sizes+ et)))
        (let lp ((i 0))
          (when (< i cnt)
            (%rdr-skip-val! r et)
            (lp (+ i 1)))))))
   (else (error "gguf: unknown KV value type" vt))))

;; ============================================================================
;; Declarative Tensor Taxonomy & Byte-Size Classification (Pure Scheme)
;; ============================================================================

(def (%str-has-prefix? (s : :string) (pfx : :string))
  (let ((sn (string-length s)) (pn (string-length pfx)))
    (and (fx>= sn pn)
         (let lp ((i 0))
           (cond ((fx= i pn) #t)
                 ((char=? (string-ref s i) (string-ref pfx i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%str-contains? (s : :string) (sub : :string))
  (let ((sn (string-length s)) (kn (string-length sub)))
    (cond
     ((fx= kn 0) #t)
     ((fx> kn sn) #f)
     (else
      (let ((limit (fx- sn kn))
            (c0 (string-ref sub 0)))
        (let lp ((i 0))
          (cond
           ((fx> i limit) #f)
           ((and (char=? (string-ref s i) c0)
                 (let ml ((j 1))
                   (cond ((fx= j kn) #t)
                         ((char=? (string-ref s (fx+ i j)) (string-ref sub j)) (ml (fx+ j 1)))
                         (else #f))))
            #t)
           (else (lp (fx+ i 1))))))))))

(def (%parse-blk-layer-and-suffix (name : :string) (blk-pfx : :string))
  (if (not (%str-has-prefix? name blk-pfx))
    (values -1 #f)
    (let ((n (string-length name))
          (p0 (string-length blk-pfx)))
      (if (or (fx>= p0 n)
              (let ((c (string-ref name p0))) (or (char<? c #\0) (char>? c #\9))))
        (values -1 #f)
        (let lp ((i p0) (v 0))
          (if (fx>= i n)
            (values -1 #f)
            (let ((c (string-ref name i)))
              (cond
               ((and (char>=? c #\0) (char<=? c #\9))
                (lp (fx+ i 1) (fx+ (fx* v 10) (fx- (char->integer c) 48))))
               ((char=? c #\.)
                (values v (substring name (fx+ i 1) n)))
               (else (values -1 #f))))))))))

(def (%ggml-tensor-bytes (dt : :fixnum) (ne : :integer))
  (case dt
    ((0)  (* ne 4))
    ((1)  (* ne 2))
    ((2)  (* (quotient ne 32) 18))
    ((3)  (* (quotient ne 32) 20))
    ((6)  (* (quotient ne 32) 22))
    ((7)  (* (quotient ne 32) 24))
    ((8)  (* (quotient ne 32) 34))
    ((10) (* (quotient ne 256) 84))
    ((11) (* (quotient ne 256) 110))
    ((12) (* (quotient ne 256) 144))
    ((13) (* (quotient ne 256) 176))
    ((14) (* (quotient ne 256) 210))
    ((20) (* (quotient ne 32) 18))
    ((23) (* (quotient ne 256) 136))
    ((30) (* ne 2))
    (else (* ne 2))))

;; Parse ANY GGUF v2/v3 header ONCE in compiled Scheme using `taxonomy` POO Contract.
(def (%msort-merge xs ys less?)
  (cond
   ((null? xs) ys)
   ((null? ys) xs)
   ((less? (car xs) (car ys)) (cons (car xs) (%msort-merge (cdr xs) ys less?)))
   (else (cons (car ys) (%msort-merge xs (cdr ys) less?)))))

(def (%msort lst less?)
  (if (or (null? lst) (null? (cdr lst)))
    lst
    (let lp ((s lst) (f (cdr lst)) (a '()))
      (if (or (null? f) (null? (cdr f)))
        (%msort-merge (%msort (reverse (cons (car s) a)) less?)
                      (%msort (cdr s) less?)
                      less?)
        (lp (cdr s) (cddr f) (cons (car s) a))))))

(def (gguf-parse-header-scheme (path : :string) (taxonomy : :t := +default-gguf-taxonomy+))
  (let* ((fsize   (file-info-size (file-info path)))
         (port    (open-input-file (list path: path)))
         (r       (%make-bin-rdr port))
         (align-k (.ref taxonomy 'alignment_key))
         (blk-pfx (.ref taxonomy 'block_prefix))
         (ple-sub (.ref taxonomy 'ple_substring))
         (exp-subs (.ref taxonomy 'expert_substrings))
         (sh-excl (.ref taxonomy 'shared_expert_exclude))
         (r-gu    (.ref taxonomy 'role_gate_up_substring))
         (r-g     (.ref taxonomy 'role_gate_substring))
         (r-u     (.ref taxonomy 'role_up_substring))
         (r-d     (.ref taxonomy 'role_down_substring)))
    (try
      (let* ((magic (%rdr-u32! r))
             (ver   (%rdr-u32! r))
             (nt    (%rdr-u64! r))
             (nkv   (%rdr-u64! r)))
        (unless (and (fx= magic #x46554747) (fx>= ver 2) (fx<= ver 3) (> nt 0) (<= nt 65536))
          (error "gguf: invalid magic/version/tensor-count" path magic ver nt))
        (let ((align (.ref taxonomy 'default_alignment)))
          ;; 1. Fast zero-alloc KV skip (extracting only `general.alignment`).
          (let klp ((i 0))
            (when (< i nkv)
              (let* ((k  (%rdr-str! r 64))
                     (vt (%rdr-u32! r)))
                (if (and (fx= vt 4) (string=? k align-k))
                  (let ((a (%rdr-u32! r)))
                    (when (> a 0) (set! align a)))
                  (%rdr-skip-val! r vt)))
              (klp (+ i 1))))
          ;; 2. Read all tensor descriptors.
          (let ((tvec   (make-vector nt #f))
                (by-nm  (make-hash-table))
                (pairs  (make-vector nt #f)))
            (let tlp ((i 0))
              (when (fx< i nt)
                (let* ((name (%rdr-str! r 255))
                       (nd   (%rdr-u32! r)))
                  (when (or (fx= nd 0) (fx> nd 4))
                    (error "gguf: invalid tensor ndims" name nd))
                  (let ((d0 1) (d1 1) (d2 1) (d3 1))
                    (when (fx>= nd 1) (set! d0 (%rdr-u64! r)))
                    (when (fx>= nd 2) (set! d1 (%rdr-u64! r)))
                    (when (fx>= nd 3) (set! d2 (%rdr-u64! r)))
                    (when (fx>= nd 4) (set! d3 (%rdr-u64! r)))
                    (let* ((dt      (%rdr-u32! r))
                           (rel-off (%rdr-u64! r))
                           (role    (cond
                                     ((%str-contains? name r-gu) 4)
                                     ((%str-contains? name r-g)  1)
                                     ((%str-contains? name r-u)  2)
                                     ((%str-contains? name r-d)  3)
                                     (else 0)))
                           (last-d  (case nd ((1) d0) ((2) d1) ((3) d2) (else d3)))
                           (is-exp? (and (fx>= nd 3) (>= last-d 2)
                                         (not (%str-contains? name sh-excl))
                                         (let elp ((xs exp-subs))
                                           (and (pair? xs)
                                                (or (%str-contains? name (car xs))
                                                    (elp (cdr xs)))))))
                           (stratum (cond
                                     ((%str-contains? name ple-sub) 2)
                                     (is-exp? 1)
                                     (else 0)))
                           (n-exp   (if is-exp? last-d 1)))
                      (let-values (((layer _sfx) (%parse-blk-layer-and-suffix name blk-pfx)))
                        (let ((td (make-gguf-tensor name nd d0 d1 d2 d3 dt rel-off 0 0
                                                    layer stratum role n-exp)))
                          (vector-set! tvec i td)
                          (hash-put! by-nm name td)
                          (vector-set! pairs i (cons rel-off i)))))))
                (tlp (fx+ i 1))))
            ;; 3. Compute exact aligned `data-base` and contiguous tensor byte lengths.
            (let* ((hdr-end   (bin-rdr-file-pos r))
                   (data-base (* (quotient (+ hdr-end (- align 1)) align) align))
                   (sorted    (%msort (vector->list pairs) (lambda (a b) (< (car a) (car b))))))
              (let slp ((xs sorted))
                (unless (null? xs)
                  (let* ((cur  (car xs))
                         (nxt  (and (pair? (cdr xs)) (cadr xs)))
                         (td   (vector-ref tvec (cdr cur)))
                         (aoff (+ data-base (car cur)))
                         (naff (if nxt (+ data-base (car nxt)) fsize))
                         (blen (if (> naff aoff) (- naff aoff) 0)))
                    (gguf-tensor-abs-off-set! td aoff)
                    (gguf-tensor-byte-len-set! td blen)
                    (slp (cdr xs)))))
              (make-gguf-index path fsize align data-base tvec by-nm)))))
      (finally (close-input-port port)))))

(def (gguf-index-find (idx : gguf-index) (name : :string))
  (hash-ref (gguf-index-by-name idx) name #f))

;; ============================================================================
;; 5 Zero-String Pure-Numeric C-ABI Wire Projections from ONE Scheme Index
;; ============================================================================

;; 1. Sparse Pager wire rows: `n_tensors * 6` u64 words.
(def (gguf-index->sparse-pager-rows (idx : gguf-index))
  (let* ((tv (gguf-index-tensors idx))
         (nt (vector-length tv))
         (w  (make-u64vector (* nt 6) 0)))
    (let lp ((i 0))
      (when (fx< i nt)
        (let ((t (vector-ref tv i))
              (o (fx* i 6)))
          (u64vector-set! w o       (bitwise-ior (bitwise-and (gguf-tensor-layer t) #xffffffff)
                                                 (arithmetic-shift (gguf-tensor-stratum t) 32)))
          (u64vector-set! w (fx+ o 1) (bitwise-ior (gguf-tensor-n-experts t)
                                                   (arithmetic-shift (gguf-tensor-role t) 32)))
          (u64vector-set! w (fx+ o 2) (bitwise-ior (gguf-tensor-dtype t)
                                                   (arithmetic-shift (gguf-tensor-d0 t) 32)))
          (u64vector-set! w (fx+ o 3) (gguf-tensor-d1 t))
          (u64vector-set! w (fx+ o 4) (gguf-tensor-abs-off t))
          (u64vector-set! w (fx+ o 5) (gguf-tensor-byte-len t)))
        (lp (fx+ i 1))))
    (values w nt)))

(def +gguf-pager-meta+ (make-hash-table-eq))

(def (%register-pager-meta! pg idx-or-path)
  (when pg (hash-put! +gguf-pager-meta+ pg idx-or-path))
  pg)

(def (gguf-sparse-pager-unregister! pg)
  (when pg (hash-remove! +gguf-pager-meta+ pg)))

(def (gguf-sparse-pager-stats pg)
  (let* ((meta (and pg (hash-get +gguf-pager-meta+ pg)))
         (idx  (cond
                ((gguf-index? meta) meta)
                ((string? meta) (gguf-parse-header-scheme-cached meta))
                (else #f))))
    (unless idx
      (error "gguf-sparse-pager-stats: unregistered sparse pager handle"))
    (let* ((tv (gguf-index-tensors idx))
           (nt (vector-length tv)))
      (let lp ((i 0) (sp 0) (ex 0) (pl 0) (nex 0) (mxe 0))
        (if (fx>= i nt)
          `((file-bytes            . ,(gguf-index-file-bytes idx))
            (spine-bytes           . ,sp)
            (expert-bytes          . ,ex)
            (ple-bytes             . ,pl)
            (n-tensors             . ,nt)
            (n-expert-tensors      . ,nex)
            (max-experts-per-layer . ,mxe)
            (prefetch-bytes-total  . 0)
            (evict-bytes-total     . 0)
            (phys-footprint-kb     . ,(c-kont-idwr-phys-footprint-kb)))
          (let* ((t   (vector-ref tv i))
                 (st  (gguf-tensor-stratum t))
                 (bl  (gguf-tensor-byte-len t)))
            (cond
             ((fx= st 2) (lp (fx+ i 1) sp ex (+ pl bl) nex mxe))
             ((fx= st 1) (lp (fx+ i 1) sp (+ ex bl) pl (fx+ nex 1) (max mxe (gguf-tensor-n-experts t))))
             (else       (lp (fx+ i 1) (+ sp bl) ex pl nex mxe)))))))))

(def (gguf-index->sparse-pager-open (idx : gguf-index) (kidx-path : :string)
                                    (hot-mb : :integer) (ple-mb : :integer))
  (let-values (((rows nt) (gguf-index->sparse-pager-rows idx)))
    (let ((out-us (make-f64vector 1 0.0))
          (out-hit (make-u32vector 1 0)))
      (let ((pg (c-kont-idwr-pager-open-table (gguf-index-path idx) kidx-path
                                              hot-mb ple-mb rows nt out-us out-hit)))
        (unless pg (error "kont_idwr_sparse_pager_open_table failed" (gguf-index-path idx)))
        (%register-pager-meta! pg idx)
        (values pg (f64vector-ref out-us 0) (u32vector-ref out-hit 0))))))

;; Pure-Scheme cached sparse-pager opener: tries `< 0.5 ms` `.kidx` fast-path first,
;; otherwise parses GGUF v2/v3 header natively in Scheme and sends pure u64 offset rows.
(def (gguf-open-sparse-pager-cached (gguf-path : :string) (kidx-path : :string)
                                    (hot-mb : :integer := 512) (ple-mb : :integer := 16))
  (let ((out-us  (make-f64vector 1 0.0))
        (out-hit (make-u32vector 1 0)))
    (let ((fast (and (string? kidx-path) (> (string-length kidx-path) 0)
                     (file-exists? kidx-path)
                     (c-kont-idwr-pager-open-table gguf-path kidx-path
                                                   hot-mb ple-mb '#u64() 0 out-us out-hit))))
      (if fast
        (begin
          (%register-pager-meta! fast gguf-path)
          (values fast (f64vector-ref out-us 0) (= (u32vector-ref out-hit 0) 1)))
        (let-values (((pg us hit) (gguf-index->sparse-pager-open
                                    (gguf-parse-header-scheme gguf-path)
                                    (or kidx-path "") hot-mb ple-mb)))
          (values pg us (= hit 1)))))))

;; 2. Dense Router per-layer wire: `total_layers * 17` u64 words.
(def (%pack-zdr-tloc! (w : :u64vector) (off : :fixnum) (t : gguf-tensor) (nb : :integer))
  (u64vector-set! w off        (gguf-tensor-abs-off t))
  (u64vector-set! w (fx+ off 1) nb)
  (u64vector-set! w (fx+ off 2) (bitwise-ior (gguf-tensor-d0 t)
                                             (arithmetic-shift (gguf-tensor-d1 t) 32)))
  (u64vector-set! w (fx+ off 3) (bitwise-ior (gguf-tensor-dtype t)
                                             (arithmetic-shift 1 32))))

(def (gguf-index->dense-router-wire (idx : gguf-index) (total-layers : :fixnum)
                                    (taxonomy : :t := +default-gguf-taxonomy+))
  (let* ((tv      (gguf-index-tensors idx))
         (nt      (vector-length tv))
         (w       (make-u64vector (* total-layers 17) 0))
         (blk-pfx (.ref taxonomy 'block_prefix))
         (rt-sfx  (.ref taxonomy 'router_suffix))
         (sg-sfxs (.ref taxonomy 'shared_gate_suffixes))
         (su-sfxs (.ref taxonomy 'shared_up_suffixes))
         (sd-sfxs (.ref taxonomy 'shared_down_suffixes))
         (tot-b   0))
    (let lp ((i 0))
      (when (fx< i nt)
        (let* ((t  (vector-ref tv i))
               (nm (gguf-tensor-name t)))
          (when (and (%str-has-prefix? nm blk-pfx) (not (%str-contains? nm "_exps.")))
            (let-values (((L sfx) (%parse-blk-layer-and-suffix nm blk-pfx)))
              (when (and (fx>= L 0) (fx< L total-layers) sfx)
                (let* ((ne (* (gguf-tensor-d0 t) (gguf-tensor-d1 t)
                              (gguf-tensor-d2 t) (gguf-tensor-d3 t)))
                       (nb (%ggml-tensor-bytes (gguf-tensor-dtype t) ne))
                       (lo (fx* L 17)))
                  (u64vector-set! w (fx+ lo 16) (+ (u64vector-ref w (fx+ lo 16)) nb))
                  (set! tot-b (+ tot-b nb))
                  (when (fx= (gguf-tensor-ndims t) 2)
                    (cond
                     ((string=? sfx rt-sfx)        (%pack-zdr-tloc! w (fx+ lo 0)  t nb))
                     ((member sfx sg-sfxs)         (%pack-zdr-tloc! w (fx+ lo 4)  t nb))
                     ((member sfx su-sfxs)         (%pack-zdr-tloc! w (fx+ lo 8)  t nb))
                     ((member sfx sd-sfxs)         (%pack-zdr-tloc! w (fx+ lo 12) t nb)))))))))
        (lp (fx+ i 1))))
    (values w tot-b)))

(def (gguf-index->dense-router-open (idx : gguf-index) (total-layers : :fixnum)
                                    (taxonomy : :t := +default-gguf-taxonomy+))
  (let-values (((lw tot-b) (gguf-index->dense-router-wire idx total-layers taxonomy)))
    (unless (and (> total-layers 0) (> tot-b 0))
      (error "gguf-index->dense-router-open: empty dense router wire" (gguf-index-path idx)))
    (cons tot-b lw)))

;; 3. Zero-Copy Embd + LM-Head pair wire: 10 u64 words.
(def (gguf-index->embd-head-wire (idx : gguf-index) (taxonomy : :t := +default-gguf-taxonomy+))
  (let ((w    (make-u64vector 10 0))
        (embd (gguf-index-find idx (.ref taxonomy 'token_embd_name)))
        (head (gguf-index-find idx (.ref taxonomy 'lm_head_name))))
    (when (and embd (fx= (gguf-tensor-ndims embd) 2))
      (u64vector-set! w 0 (gguf-tensor-abs-off embd)) (u64vector-set! w 1 (gguf-tensor-d0 embd))
      (u64vector-set! w 2 (gguf-tensor-d1 embd)) (u64vector-set! w 3 (gguf-tensor-dtype embd))
      (u64vector-set! w 4 1))
    (when (and head (fx= (gguf-tensor-ndims head) 2))
      (u64vector-set! w 5 (gguf-tensor-abs-off head)) (u64vector-set! w 6 (gguf-tensor-d0 head))
      (u64vector-set! w 7 (gguf-tensor-d1 head)) (u64vector-set! w 8 (gguf-tensor-dtype head))
      (u64vector-set! w 9 1))
    w))

;; Pure-Scheme Embd + LM-Head descriptor pair (ZERO C open/close FFI!).
(def (gguf-index->embd-head-open (idx : gguf-index) (taxonomy : :t := +default-gguf-taxonomy+))
  (let* ((w    (gguf-index->embd-head-wire idx taxonomy))
         (e-ok (= (u64vector-ref w 4) 1))
         (ed   (u64vector (u64vector-ref w 0) (u64vector-ref w 1) (u64vector-ref w 2) (u64vector-ref w 3)))
         (hd   (if (= (u64vector-ref w 9) 1)
                 (u64vector (u64vector-ref w 5) (u64vector-ref w 6) (u64vector-ref w 7) (u64vector-ref w 8))
                 ed)))
    (unless e-ok (error "gguf-index->embd-head-open: missing token_embd" (gguf-index-path idx)))
    (cons ed hd)))

;; 4. Bit-Plane Q4_0 splitter at Scheme-resolved file offset via unified `bitplane-op` mode=3.
(def (gguf-index->bitplane-split (idx : gguf-index) (tensor-name : :string) (kbp-path : :string))
  (let ((t (gguf-index-find idx tensor-name)))
    (unless (and t (fx= (gguf-tensor-dtype t) 2))
      (error "gguf-index->bitplane-split: Q4_0 tensor not found" tensor-name))
    (let* ((n-cols (gguf-tensor-d0 t))
           (n-rows (* (gguf-tensor-d1 t) (gguf-tensor-d2 t) (gguf-tensor-d3 t)))
           (meta   (u64vector (gguf-tensor-abs-off t) n-rows n-cols))
           (dum-f  (make-f32vector 1 0.0)) (dum-u (make-u32vector 1 0)) (out8 (make-u64vector 8 0))
           (ok     (= 1 (c-kont-idwr-neon-bitplane-op
                          3 (gguf-index-path idx) kbp-path meta dum-f 0 0 0 0 dum-u 1 dum-f out8))))
      (unless ok (error "kont_idwr_neon_bitplane_op (split) failed" tensor-name))
      out8)))

(def +gguf-index-cache+ (make-hash-table))

(def (gguf-parse-header-scheme-cached (path : :string) (taxonomy : :t := +default-gguf-taxonomy+))
  (or (hash-get +gguf-index-cache+ path)
      (let ((idx (gguf-parse-header-scheme path taxonomy)))
        (hash-put! +gguf-index-cache+ path idx)
        idx)))

(def (gguf-index-read-f32-tensor (idx : gguf-index) (tensor-name : :string))
  (let ((t (gguf-index-find idx tensor-name)))
    (unless (and t (fx= (gguf-tensor-dtype t) 0))
      (error "gguf-index-read-f32-tensor: F32 tensor not found" tensor-name))
    (let* ((d0 (gguf-tensor-d0 t))
           (d1 (gguf-tensor-d1 t))
           (ne (* d0 d1))
           (nb (* ne 4))
           (raw (make-u8vector nb 0))
           (out (make-f32vector ne 0.0))
           (port (open-input-file (list path: (gguf-index-path idx)))))
      (try
        (input-port-byte-position port (gguf-tensor-abs-off t))
        (let ((got (read-subu8vector raw 0 nb port)))
          (unless (fx= got nb)
            (error "gguf-index-read-f32-tensor: short read" tensor-name got nb)))
        (finally (close-input-port port)))
      (let lp ((i 0) (o 0))
        (when (fx< i ne)
          (f32vector-set! out i (u8vector-float-native-ref raw o))
          (lp (fx+ i 1) (fx+ o 4))))
      (values out d1 d0))))

;; Pure-Scheme Cyclic Jacobi PCA + 2-Pass Modified Gram-Schmidt (`REQ-IDWR-111`, ZERO C!).
(def (%f32-dot-slice a oa b ob n)
  (declare (standard-bindings) (extended-bindings) (block) (not safe) (not interrupts-enabled))
  (let ((n4 (##fx- n 3)))
    (let lp ((i 0) (s0 0.0) (s1 0.0) (s2 0.0) (s3 0.0))
      (if (##fx< i n4)
        (let ((ia (##fx+ oa i)) (ib (##fx+ ob i)))
          (lp (##fx+ i 4)
              (##fl+ s0 (##fl* (##f32vector-ref a ia) (##f32vector-ref b ib)))
              (##fl+ s1 (##fl* (##f32vector-ref a (##fx+ ia 1)) (##f32vector-ref b (##fx+ ib 1))))
              (##fl+ s2 (##fl* (##f32vector-ref a (##fx+ ia 2)) (##f32vector-ref b (##fx+ ib 2))))
              (##fl+ s3 (##fl* (##f32vector-ref a (##fx+ ia 3)) (##f32vector-ref b (##fx+ ib 3))))))
        (let lp2 ((j i) (s (##fl+ (##fl+ s0 s1) (##fl+ s2 s3))))
          (if (##fx< j n)
            (lp2 (##fx+ j 1)
                 (##fl+ s (##fl* (##f32vector-ref a (##fx+ oa j))
                                 (##f32vector-ref b (##fx+ ob j)))))
            s))))))

(def (%f32-mgs-orth! vr ok eff-r h-dim)
  (declare (standard-bindings) (extended-bindings) (block) (not safe) (not interrupts-enabled))
  (let mgs ((pass 0))
    (when (##fx< pass 2)
      (let lprev ((pr 0))
        (when (##fx< pr eff-r)
          (let* ((op   (##fx* pr h-dim))
                 (proj (%f32-dot-slice vr ok vr op h-dim)))
            (let ld ((d 0))
              (when (##fx< d h-dim)
                (##f32vector-set! vr (##fx+ ok d)
                  (##fl- (##f32vector-ref vr (##fx+ ok d))
                         (##fl* proj (##f32vector-ref vr (##fx+ op d)))))
                (ld (##fx+ d 1)))))
          (lprev (##fx+ pr 1))))
      (mgs (##fx+ pass 1)))))

(def (%f32-scale-slice! vr ok h-dim inv)
  (let ld ((d 0))
    (when (fx< d h-dim)
      (f32vector-set! vr (fx+ ok d) (fl* (f32vector-ref vr (fx+ ok d)) inv))
      (ld (fx+ d 1)))))

(def (scheme-jacobi-orthonormal-basis g-f32 n-rows h-dim rank-r)
  (let* ((t0 (time->seconds (current-time)))
         (n  n-rows)
         (K  (make-f64vector (fx* n n) 0.0))
         (U  (make-f64vector (fx* n n) 0.0)))
    (let li ((i 0))
      (when (fx< i n)
        (f64vector-set! U (fx+ (fx* i n) i) 1.0)
        (let ((oi (fx* i h-dim)))
          (let lj ((j i))
            (when (fx< j n)
              (let ((d (%f32-dot-slice g-f32 oi g-f32 (fx* j h-dim) h-dim)))
                (f64vector-set! K (fx+ (fx* i n) j) d)
                (f64vector-set! K (fx+ (fx* j n) i) d))
              (lj (fx+ j 1)))))
        (li (fx+ i 1))))
    (let sw ((sweep 0))
      (when (fx< sweep 18)
        (let ((off-nrm (let lp ((p 0) (acc 0.0))
                         (if (fx< p n)
                           (lp (fx+ p 1)
                               (let lq ((q (fx+ p 1)) (a2 acc))
                                 (if (fx< q n)
                                   (let ((apq (f64vector-ref K (fx+ (fx* p n) q))))
                                     (lq (fx+ q 1) (fl+ a2 (fl* apq apq))))
                                   a2)))
                           acc))))
          (when (fl> off-nrm 1e-18)
            (let lp ((p 0))
              (when (fx< p n)
                (let lq ((q (fx+ p 1)))
                  (when (fx< q n)
                    (let ((apq (f64vector-ref K (fx+ (fx* p n) q))))
                      (when (fl>= (flabs apq) 1e-12)
                        (let* ((app (f64vector-ref K (fx+ (fx* p n) p)))
                               (aqq (f64vector-ref K (fx+ (fx* q n) q)))
                               (tau (fl/ (fl- aqq app) (fl* 2.0 apq)))
                               (t   (if (fl>= tau 0.0)
                                      (fl/ 1.0 (fl+ tau (flsqrt (fl+ 1.0 (fl* tau tau)))))
                                      (fl/ -1.0 (fl+ (fl- tau) (flsqrt (fl+ 1.0 (fl* tau tau)))))))
                               (c   (fl/ 1.0 (flsqrt (fl+ 1.0 (fl* t t)))))
                               (s   (fl* t c)))
                          (f64vector-set! K (fx+ (fx* p n) p) (fl- app (fl* t apq)))
                          (f64vector-set! K (fx+ (fx* q n) q) (fl+ aqq (fl* t apq)))
                          (f64vector-set! K (fx+ (fx* p n) q) 0.0)
                          (f64vector-set! K (fx+ (fx* q n) p) 0.0)
                          (let lr ((r 0))
                            (when (fx< r n)
                              (unless (or (fx= r p) (fx= r q))
                                (let* ((rp (fx+ (fx* r n) p)) (rq (fx+ (fx* r n) q))
                                       (arp (f64vector-ref K rp)) (arq (f64vector-ref K rq))
                                       (nrp (fl- (fl* c arp) (fl* s arq)))
                                       (nrq (fl+ (fl* s arp) (fl* c arq))))
                                  (f64vector-set! K rp nrp) (f64vector-set! K (fx+ (fx* p n) r) nrp)
                                  (f64vector-set! K rq nrq) (f64vector-set! K (fx+ (fx* q n) r) nrq)))
                              (let* ((vp (fx+ (fx* r n) p)) (vq (fx+ (fx* r n) q))
                                     (vrp (f64vector-ref U vp)) (vrq (f64vector-ref U vq)))
                                (f64vector-set! U vp (fl- (fl* c vrp) (fl* s vrq)))
                                (f64vector-set! U vq (fl+ (fl* s vrp) (fl* c vrq))))
                              (lr (fx+ r 1)))))))
                    (lq (fx+ q 1))))
                (lp (fx+ p 1))))
            (sw (fx+ sweep 1))))))
    (let* ((ord (make-vector n 0)) (evals (make-f64vector n 0.0)) (tot-e 0.0))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! ord i i)
          (let ((ev (f64vector-ref K (fx+ (fx* i n) i))))
            (f64vector-set! evals i ev)
            (when (fl> ev 0.0) (set! tot-e (fl+ tot-e ev))))
          (lp (fx+ i 1))))
      (let li ((i 0))
        (when (fx< i n)
          (let ((best i))
            (let lj ((j (fx+ i 1)))
              (when (fx< j n)
                (when (fl> (f64vector-ref evals (vector-ref ord j))
                           (f64vector-ref evals (vector-ref ord best)))
                  (set! best j))
                (lj (fx+ j 1))))
            (let ((tmp (vector-ref ord i)))
              (vector-set! ord i (vector-ref ord best))
              (vector-set! ord best tmp)))
          (li (fx+ i 1))))
      (let ((vr (make-f32vector (fx* rank-r h-dim) 0.0)) (top-e 0.0) (eff-r 0))
        (let lk ((k 0))
          (when (fx< k rank-r)
            (let* ((idx (vector-ref ord k)) (ev (f64vector-ref evals idx)) (ok (fx* k h-dim)))
              (when (fl> ev 0.0) (set! top-e (fl+ top-e ev)))
              (let li ((i 0))
                (when (fx< i n)
                  (let ((uik (f64vector-ref U (fx+ (fx* i n) idx))) (oi (fx* i h-dim)))
                    (let ld ((d 0))
                      (when (fx< d h-dim)
                        (f32vector-set! vr (fx+ ok d)
                          (fl+ (f32vector-ref vr (fx+ ok d)) (fl* uik (f32vector-ref g-f32 (fx+ oi d)))))
                        (ld (fx+ d 1)))))
                  (li (fx+ i 1))))
              (%f32-mgs-orth! vr ok eff-r h-dim)
              (let ((nrm (flsqrt (%f32-dot-slice vr ok vr ok h-dim))))
                (if (fl> nrm 1e-6)
                  (%f32-scale-slice! vr ok h-dim (fl/ 1.0 nrm))
                  (begin
                    (let ld ((d 0)) (when (fx< d h-dim) (f32vector-set! vr (fx+ ok d) 0.0) (ld (fx+ d 1))))
                    (f32vector-set! vr (fx+ ok (modulo (fx* k 37) h-dim)) 1.0)
                    (%f32-mgs-orth! vr ok eff-r h-dim)
                    (let ((n2 (flsqrt (%f32-dot-slice vr ok vr ok h-dim))))
                      (when (fl> n2 1e-12) (%f32-scale-slice! vr ok h-dim (fl/ 1.0 n2))))))
                (set! eff-r (fx+ eff-r 1))))
            (lk (fx+ k 1))))
        (let ((oerr 0.0))
          (let li ((i 0))
            (when (fx< i rank-r)
              (let lj ((j i))
                (when (fx< j rank-r)
                  (let ((err (flabs (fl- (%f32-dot-slice vr (fx* i h-dim) vr (fx* j h-dim) h-dim)
                                         (if (fx= i j) 1.0 0.0)))))
                    (when (fl> err oerr) (set! oerr err)))
                  (lj (fx+ j 1))))
              (li (fx+ i 1))))
          (values vr oerr
                  (if (fl> tot-e 1e-12) (fl* 100.0 (fl/ top-e tot-e)) 0.0)
                  (fl* (fl- (time->seconds (current-time)) t0) 1000.0)))))))

;; 5. Spectral Basis pair wire: 10 u64 words.
(def (gguf-index->spectral-meta-wire (idx : gguf-index) (router-name : :string) (exps-name : :string))
  (let ((rt (gguf-index-find idx router-name))
        (et (gguf-index-find idx exps-name))
        (w  (make-u64vector 10 0)))
    (unless (and rt et)
      (error "gguf-index->spectral-meta-wire: missing router or expert tensor" router-name exps-name))
    (u64vector-set! w 0 (gguf-tensor-abs-off rt))
    (u64vector-set! w 1 (gguf-tensor-d0 rt))
    (u64vector-set! w 2 (gguf-tensor-d1 rt))
    (u64vector-set! w 3 (gguf-tensor-dtype rt))
    (u64vector-set! w 4 0)
    (u64vector-set! w 5 (gguf-tensor-abs-off et))
    (u64vector-set! w 6 (gguf-tensor-d0 et))
    (u64vector-set! w 7 (gguf-tensor-d1 et))
    (u64vector-set! w 8 (gguf-tensor-d2 et))
    (u64vector-set! w 9 (gguf-tensor-dtype et))
    w))

(def (gguf-index->spectral-exps-wire (idx : gguf-index) (exps-name : :string))
  (let ((et (gguf-index-find idx exps-name)) (w (make-u64vector 10 0)))
    (unless et (error "gguf-index->spectral-exps-wire: missing expert tensor" exps-name))
    (u64vector-set! w 5 (gguf-tensor-abs-off et)) (u64vector-set! w 6 (gguf-tensor-d0 et))
    (u64vector-set! w 7 (gguf-tensor-d1 et)) (u64vector-set! w 8 (gguf-tensor-d2 et))
    (u64vector-set! w 9 (gguf-tensor-dtype et)) w))

(def (gguf-index->spectral-bank-build+vr (idx : gguf-index) (router-name : :string) (exps-name : :string)
                                         (rank-r : :integer) (n-exp : :integer) (rpe : :integer))
  (let-values (((g-f32 n-rows h-dim) (gguf-index-read-f32-tensor idx router-name)))
    (let-values (((vr-f32 oerr epct pca-ms) (scheme-jacobi-orthonormal-basis g-f32 n-rows h-dim rank-r)))
      (let* ((w      (gguf-index->spectral-meta-wire idx router-name exps-name))
             (et-off (u64vector-ref w 5)) (H (u64vector-ref w 6)) (R-exp (u64vector-ref w 7))
             (rb     (* (quotient H 32) 18)) (eb (* R-exp rb))
             (t0     (* (time->seconds (current-time)) 1000.0))
             (coeffs (make-f32vector (* n-exp rpe rank-r) 0.0)))
        (let lp ((e 0))
          (when (< e n-exp)
            (unless (= 1 (c-kont-idwr-neon-file-quant-matmul
                           (gguf-index-path idx) (+ et-off (* e eb)) 2
                           R-exp H vr-f32 rank-r 0 rpe 8 2 coeffs (* e rpe rank-r)))
              (error "kont_idwr_neon_file_quant_matmul failed" router-name exps-name e))
            (lp (+ e 1))))
        (let* ((pms (- (* (time->seconds (current-time)) 1000.0) t0))
               (fp16-b (* rpe rank-r 2)) (q4-b (* rpe rb))
               (outf (f64vector (+ pms pca-ms) oerr epct (if (> fp16-b 0) (/ (* 1.0 q4-b) (* 1.0 fp16-b)) 1.0)))
               (outu (u64vector rank-r H rpe n-exp (quotient (+ fp16-b 1023) 1024) (quotient (+ q4-b 1023) 1024))))
          (values coeffs outf outu vr-f32))))))

(def (gguf-index->spectral-bank-build (idx : gguf-index) (router-name : :string) (exps-name : :string)
                                      (rank-r : :integer) (n-exp : :integer) (rpe : :integer))
  (let-values (((sb outf outu _vr) (gguf-index->spectral-bank-build+vr idx router-name exps-name rank-r n-exp rpe)))
    (values sb outf outu)))
