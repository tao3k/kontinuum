;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; AOT Compiled Pure-Scheme GGUF Binary Header Parser & Tensor Lookup
;;; (`runtime/emmu-kv/features/gguf-tensor-index/parser.ss`).
;;;
;;; Parses GGUF binary headers once in compiled Scheme over a 256 KiB buffered
;;; `u8vector`, classifies tensors via `GgufTensorTaxonomyContract`, and caches
;;; immutable parsed indices behind an owned mutex.

(import (only-in :clan/poo/object .ref)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/vector/u8vector
        "types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-storage-file-info host-storage-open-input-file)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close-input! host-port-read-subu8vector!))

(export
  %str-has-prefix?
  %str-contains?
  %parse-blk-layer-and-suffix
  %ggml-tensor-bytes
  gguf-index-find
  gguf-parse-header-scheme
  gguf-parse-header-scheme-cached
  gguf-index-read-f32-tensor)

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
        (let ((got (host-port-read-subu8vector! buf rem +buf-cap+ (bin-rdr-port r))))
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
  (let* ((fsize   (host-file-info-size (host-storage-file-info path)))
         (port    (host-storage-open-input-file (list path: path)))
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
          ;; Fast zero-alloc KV skip (extracting only alignment key).
          (let klp ((i 0))
            (when (< i nkv)
              (let* ((k  (%rdr-str! r 64))
                     (vt (%rdr-u32! r)))
                (if (and (fx= vt 4) (string=? k align-k))
                  (let ((a (%rdr-u32! r)))
                    (when (> a 0) (set! align a)))
                  (%rdr-skip-val! r vt)))
              (klp (+ i 1))))
          ;; Read all tensor descriptors.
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
            ;; Compute exact aligned data-base and contiguous tensor byte lengths.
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
      (finally (host-port-close-input! port)))))

(def (gguf-index-find (idx : gguf-index) (name : :string))
  (hash-ref (gguf-index-by-name idx) name #f))

(def +gguf-index-cache-mu+ (make-completion-fifo-gate 'gguf-index-cache))
(def +gguf-index-cache+ (make-hash-table))

(def (gguf-parse-header-scheme-cached (path : :string) (taxonomy : :t := +default-gguf-taxonomy+))
  (let ((hit (with-completion-fifo-gate +gguf-index-cache-mu+
               (hash-get +gguf-index-cache+ path))))
    (or hit
        (let ((idx (gguf-parse-header-scheme path taxonomy)))
          (with-completion-fifo-gate +gguf-index-cache-mu+
            (hash-put! +gguf-index-cache+ path idx))
          idx))))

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
           (port (host-storage-open-input-file (list path: (gguf-index-path idx)))))
      (try
        (input-port-byte-position port (gguf-tensor-abs-off t))
        (let ((got (host-port-read-subu8vector! raw 0 nb port)))
          (unless (fx= got nb)
            (error "gguf-index-read-f32-tensor: short read" tensor-name got nb)))
        (finally (host-port-close-input! port)))
      (let lp ((i 0) (o 0))
        (when (fx< i ne)
          (f32vector-set! out i (u8vector-float-native-ref raw o))
          (lp (fx+ i 1) (fx+ o 4))))
      (values out d1 d0))))
