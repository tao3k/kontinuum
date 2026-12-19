;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 100% Pure-Scheme Zero-FFI Multi-Shard GGUF Store (`runtime/wavefront/gguf-mmap-store.ss`, ADR-0207).
;;;
;;; Uses ONLY standard Scheme file I/O and `Std.Ops` (`binary-cursor-ops`,
;;; `byte-codec-ops`) — ZERO `csrc/ffi*` imports! Zero-copy GPU weight mapping
;;; is handled lazily on demand inside the GPU hardware actuator via
;;; `c-kont-gpu-dev-bind-file-range`.

(import :std/sync/atomic (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 +gguf-magic+ gguf-scalar-bytes
                 u8-ref-u32-le u8-ref-u64-le u8-ref-f32-le
                 str-prefix? str-find-sub)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-storage-file-info host-storage-open-input-file)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close-input! host-port-read-subu8vector!))

(export
  (struct-out gguf-mmap-store)
  gguf-mmap-store-open
  gguf-mmap-store-close!
  gguf-mmap-store-meta-str
  gguf-mmap-store-meta-u32
  gguf-mmap-store-meta-f32
  gguf-mmap-store-meta-u64-vec
  gguf-mmap-store-has-tensor?
  gguf-mmap-store-tensor-info
  gguf-mmap-store-tensor-span
  gguf-mmap-store-total-bytes
  gguf-mmap-store-cold-lookup-bytes
  gguf-mmap-store-overlay-bytes
  gguf-mmap-store-compute-bytes
  gguf-mmap-store-read-bytes! gguf-mmap-store-fault-count reset-gguf-mmap-store-fault-count!)

(def *gguf-mmap-store-fault-count* (make-atomic-fxbox 0))
(def (gguf-mmap-store-fault-count) => :fixnum (atomic-fxbox-ref *gguf-mmap-store-fault-count* (memory-order acquire)))
(def (reset-gguf-mmap-store-fault-count!) => :void (atomic-fxbox-set! *gguf-mmap-store-fault-count* 0 (memory-order release)) (void))
(def (%gguf-mmap-store-record-fault! _e) (atomic-fxbox-fetch-add! *gguf-mmap-store-fault-count* 1 (memory-order relaxed)) (void))
(def (%gguf-mmap-store-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *gguf-mmap-store-fault-count* 1 (memory-order relaxed)) #f)

(def +max-shards+ 8)
(def +slab-bytes+ (* 1024 1024))

(defstruct gguf-file-shard (path fsize port mu) transparent: #t)
(defstruct gguf-tensor-rec (shard abs-off ggml-type d0 d1 d2 n-elems n-bytes) transparent: #t)
(defstruct gguf-mmap-store (shards metas tensors) transparent: #t)

(def (%ggml-tensor-bytes tt ne)
  (case tt
    ((0)   (* ne 4))
    ((1)   (* ne 2))
    ((2)   (* (quotient ne 32) 18))
    ((3)   (* (quotient ne 32) 20))
    ((6)   (* (quotient ne 32) 22))
    ((7)   (* (quotient ne 32) 24))
    ((8)   (* (quotient ne 32) 34))
    ((10)  (* (quotient ne 256) 84))
    ((11)  (* (quotient ne 256) 110))
    ((12)  (* (quotient ne 256) 144))
    ((13)  (* (quotient ne 256) 176))
    ((14)  (* (quotient ne 256) 210))
    ((20)  (* (quotient ne 32) 18))
    ((23)  (* (quotient ne 256) 136))
    ((28)  (* ne 8))
    ((30)  (* ne 2))
    ((143) (* (quotient ne 128) 28))
    (else  (* ne 2))))

;; Buffered read-only Scheme port header cursor `#(port fsize pos win-start win-len buf err?)`.
(def (%fcur-make port fsize)
  (vector port fsize 0 0 0 (make-u8vector (min fsize +slab-bytes+) 0) #f))

(def (%read-exact! port off buf len)
  (input-port-byte-position port off)
  (let lp ((got 0))
    (if (fx>= got len)
      #t
      (let ((n (host-port-read-subu8vector! buf got len port)))
        (if (or (not (fixnum? n)) (fx<= n 0))
          #f
          (lp (fx+ got n)))))))

(def (%fcur-ensure! c need)
  (let ((pos (vector-ref c 2)) (fsize (vector-ref c 1)))
    (cond
      ((vector-ref c 6) #f)
      ((> (+ pos need) fsize) (vector-set! c 6 #t) #f)
      (else
       (let ((ws (vector-ref c 3)) (wl (vector-ref c 4)))
         (if (and (>= pos ws) (<= (+ pos need) (+ ws wl)))
           #t
           (let* ((buf (vector-ref c 5))
                  (cap (u8vector-length buf))
                  (buf (if (< cap need)
                         (let ((nb (make-u8vector (max need +slab-bytes+) 0)))
                           (vector-set! c 5 nb)
                           nb)
                         buf))
                  (want (min (- fsize pos) (u8vector-length buf))))
             (if (%read-exact! (vector-ref c 0) pos buf want)
               (begin (vector-set! c 3 pos) (vector-set! c 4 want) #t)
               (begin (vector-set! c 6 #t) #f)))))))))

(def (%fcur-u8 c)
  (if (%fcur-ensure! c 1)
    (let* ((pos (vector-ref c 2))
           (v   (u8vector-ref (vector-ref c 5) (- pos (vector-ref c 3)))))
      (vector-set! c 2 (+ pos 1)) v)
    0))

(def (%fcur-u32 c)
  (if (%fcur-ensure! c 4)
    (let* ((pos (vector-ref c 2))
           (v   (u8-ref-u32-le (vector-ref c 5) (- pos (vector-ref c 3)))))
      (vector-set! c 2 (+ pos 4)) v)
    0))

(def (%fcur-u64 c)
  (if (%fcur-ensure! c 8)
    (let* ((pos (vector-ref c 2))
           (v   (u8-ref-u64-le (vector-ref c 5) (- pos (vector-ref c 3)))))
      (vector-set! c 2 (+ pos 8)) v)
    0))

(def (%fcur-f32 c)
  (if (%fcur-ensure! c 4)
    (let* ((pos (vector-ref c 2))
           (v   (u8-ref-f32-le (vector-ref c 5) (- pos (vector-ref c 3)))))
      (vector-set! c 2 (+ pos 4)) v)
    0.0))

(def (%fcur-skip-bytes! c n)
  (let ((next (+ (vector-ref c 2) n)))
    (if (> next (vector-ref c 1))
      (vector-set! c 6 #t)
      (vector-set! c 2 next))))

(def (%fcur-str c (keep? #t))
  (let ((n (%fcur-u64 c)))
    (cond
      ((vector-ref c 6) "")
      ((= n 0) "")
      ((not keep?) (%fcur-skip-bytes! c n) "")
      ((> n 65536) (%fcur-skip-bytes! c n) "")
      ((%fcur-ensure! c n)
       (let* ((pos (vector-ref c 2))
              (off (- pos (vector-ref c 3)))
              (s   (utf8-decode-slice (vector-ref c 5) off (+ off n))))
         (vector-set! c 2 (+ pos n))
         s))
      (else ""))))

(def (%fcur-skip-val! c vt)
  (cond
    ((fx= vt 8) (%fcur-str c #f))
    ((fx= vt 9)
     (let* ((et (%fcur-u32 c)) (cnt (%fcur-u64 c)))
       (if (fx= et 8)
         (let lp ((j 0)) (when (and (< j cnt) (not (vector-ref c 6))) (%fcur-str c #f) (lp (+ j 1))))
         (let ((sz (gguf-scalar-bytes et)))
           (if (fx<= sz 0) (vector-set! c 6 #t) (%fcur-skip-bytes! c (* cnt sz)))))))
    (else
     (let ((sz (gguf-scalar-bytes vt)))
       (if (fx<= sz 0) (vector-set! c 6 #t) (%fcur-skip-bytes! c sz))))))

(def (%skip-big-tok-key? k)
  (or (str-prefix? "tokenizer.ggml.tokens" k)
      (str-prefix? "tokenizer.ggml.merges" k)
      (str-prefix? "tokenizer.ggml.scores" k)
      (str-prefix? "tokenizer.ggml.token_type" k)))

(def (%parse-shard! port fsize si parse-meta? metas tensors (no-clobber? #f))
  (let* ((c     (%fcur-make port fsize))
         (magic (%fcur-u32 c))
         (ver   (%fcur-u32 c))
         (nt    (%fcur-u64 c))
         (nkv   (%fcur-u64 c)))
    (if (or (vector-ref c 6) (not (= magic +gguf-magic+)) (< ver 2) (= nt 0))
      #f
      (let ((alignment 32))
        (let klp ((i 0))
          (when (and (< i nkv) (not (vector-ref c 6)))
            (let* ((k  (%fcur-str c #t))
                   (vt (%fcur-u32 c)))
              (cond
                ((and (string=? k "general.alignment") (or (fx= vt 4) (fx= vt 5)))
                 (set! alignment (%fcur-u32 c))
                 (when parse-meta? (hash-put! metas k (cons 'u32 alignment))))
                ((or (not parse-meta?) (%skip-big-tok-key? k))
                 (%fcur-skip-val! c vt))
                ((or (fx= vt 4) (fx= vt 5))
                 (hash-put! metas k (cons 'u32 (%fcur-u32 c))))
                ((fx= vt 7)
                 (hash-put! metas k (cons 'u32 (%fcur-u8 c))))
                ((fx= vt 6)
                 (hash-put! metas k (cons 'f32 (%fcur-f32 c))))
                ((fx= vt 8)
                 (hash-put! metas k (cons 'str (%fcur-str c #t))))
                ((fx= vt 9)
                 (let* ((et (%fcur-u32 c)) (cnt (%fcur-u64 c)))
                   (cond
                     ((and (memq et '(4 5 7 10 11)) (> cnt 0) (<= cnt 64))
                      (let ((v (make-u64vector cnt 0)))
                        (let jlp ((j 0))
                          (when (and (< j cnt) (not (vector-ref c 6)))
                            (u64vector-set! v j
                              (cond ((or (fx= et 10) (fx= et 11)) (%fcur-u64 c))
                                    ((fx= et 7) (%fcur-u8 c))
                                    (else (%fcur-u32 c))))
                            (jlp (+ j 1))))
                        (hash-put! metas k (cons 'u64-arr v))))
                     ((fx= et 8)
                      (let jlp ((j 0))
                        (when (and (< j cnt) (not (vector-ref c 6))) (%fcur-str c #f) (jlp (+ j 1)))))
                     (else
                      (let ((sz (gguf-scalar-bytes et)))
                        (if (fx<= sz 0) (vector-set! c 6 #t) (%fcur-skip-bytes! c (* cnt sz))))))))
                (else (%fcur-skip-val! c vt))))
            (klp (+ i 1))))
        (let ((added '()))
          (let tlp ((i 0))
            (when (and (< i nt) (not (vector-ref c 6)))
              (let* ((name (%fcur-str c #t))
                     (nd   (%fcur-u32 c))
                     (d0 1) (d1 1) (d2 1) (ne 1))
                (let dlp ((d 0))
                  (when (and (< d nd) (not (vector-ref c 6)))
                    (let ((dv (%fcur-u64 c)))
                      (cond ((fx= d 0) (set! d0 dv))
                            ((fx= d 1) (set! d1 dv))
                            ((fx= d 2) (set! d2 dv)))
                      (set! ne (* ne dv)))
                    (dlp (+ d 1))))
                (let* ((tt  (%fcur-u32 c))
                       (off (%fcur-u64 c))
                       (rec (make-gguf-tensor-rec si off tt d0 d1 d2 ne (%ggml-tensor-bytes tt ne))))
                  (set! added (cons (cons name rec) added))))
              (tlp (+ i 1))))
          (if (vector-ref c 6)
            #f
            (let* ((al       (if (> alignment 0) alignment 32))
                   (mask     (- al 1))
                   (data-off (bitwise-and (+ (vector-ref c 2) mask) (bitwise-not mask))))
              (for-each
                (lambda (p)
                  (let ((r (cdr p)))
                    (set! (gguf-tensor-rec-abs-off r) (+ (gguf-tensor-rec-abs-off r) data-off))
                    (unless (and no-clobber? (hash-key? tensors (car p)))
                      (hash-put! tensors (car p) r))))
                added)
              #t)))))))

(def (%pad5 (n : :fixnum))
  (let* ((s (number->string n))
         (p (fxmax 0 (fx- 5 (string-length s)))))
    (string-append (make-string p #\0) s)))

(def (%open-one-shard path si parse-meta? metas tensors (no-clobber? #f))
  (with-catch
    %gguf-mmap-store-record-fault-false!
    (lambda ()
      (let* ((fsize (host-file-info-size (host-storage-file-info path #t)))
             (port  (and (>= fsize 128) (host-storage-open-input-file path))))
        (if (not port)
          #f
          (if (not (%parse-shard! port fsize si parse-meta? metas tensors no-clobber?))
            (begin (host-port-close-input! port) #f)
            (make-gguf-file-shard path fsize port (make-completion-fifo-gate 'gguf-shard))))))))

;; Derive sibling companion MTP overlay path (`<dir>/mtp-<basename>`), returning `#f` if absent.
(def (%companion-mtp-overlay-path (primary-path : :string))
  (let* ((n (string-length primary-path))
         (slash (let lp ((i (fx- n 1)))
                  (cond ((fx< i 0) -1)
                        ((char=? (string-ref primary-path i) #\/) i)
                        (else (lp (fx- i 1))))))
         (dir  (if (fx>= slash 0) (substring primary-path 0 (fx+ slash 1)) ""))
         (base (if (fx>= slash 0) (substring primary-path (fx+ slash 1) n) primary-path)))
    (and (fx> (string-length base) 5)
         (not (str-prefix? "mtp-" base))
         (let ((cand (string-append dir "mtp-" base)))
           (and (with-catch (lambda (_) #f)
                  (lambda () (>= (host-file-info-size (host-storage-file-info cand #t)) 128)))
                cand)))))

(def (%path-is-mtp-overlay? (path : :string)) => :boolean
  (let* ((n (string-length path))
         (slash (let lp ((i (fx- n 1)))
                  (cond ((fx< i 0) -1)
                        ((char=? (string-ref path i) #\/) i)
                        (else (lp (fx- i 1))))))
         (base (if (fx>= slash 0) (substring path (fx+ slash 1) n) path)))
    (str-prefix? "mtp-" base)))

(def (gguf-mmap-store-open (primary-path : :string))
  (let* ((metas   (make-hash-table))
         (tensors (make-hash-table))
         (sh0     (%open-one-shard primary-path 0 #t metas tensors #f)))
    (if (not sh0)
      #f
      (let ((shards (list sh0))
            (tagpos (str-find-sub primary-path "-00001-of-" 0)))
        (when (and tagpos (>= (string-length primary-path) (+ tagpos 20)))
          (let* ((nstr  (substring primary-path (+ tagpos 10) (+ tagpos 15)))
                 (tail  (substring primary-path (+ tagpos 15) (string-length primary-path)))
                 (total (and (string=? tail ".gguf") (string->number nstr))))
            (when (and (fixnum? total) (fx>= total 2) (fx<= total +max-shards+))
              (let ((pre (substring primary-path 0 tagpos)))
                (let slp ((k 2))
                  (when (fx<= k total)
                    (let* ((sp (string-append pre "-" (%pad5 k) "-of-" (%pad5 total) ".gguf"))
                           (sh (%open-one-shard sp (length shards) #f metas tensors #f)))
                      (when sh (set! shards (append shards (list sh)))))
                    (slp (fx+ k 1))))))))
        ;; `SB-48`: Auto-mount sibling companion MTP overlay (`mtp-<basename>.gguf`) strictly
        ;; non-clobbering (`no-clobber? = #t`), adding only missing `blk.L.nextn.*` tensors.
        (let ((mtp-ov (%companion-mtp-overlay-path primary-path)))
          (when (and mtp-ov (fx< (length shards) +max-shards+))
            (let ((sh (%open-one-shard mtp-ov (length shards) #f metas tensors #t)))
              (when sh (set! shards (append shards (list sh)))))))
        (make-gguf-mmap-store (list->vector shards) metas tensors)))))

(def (gguf-mmap-store-total-bytes store)
  (if (not (gguf-mmap-store? store))
    0
    (let* ((shs (gguf-mmap-store-shards store))
           (n   (vector-length shs)))
      (let lp ((i 0) (acc 0))
        (if (fx>= i n)
          acc
          (let ((sh (vector-ref shs i)))
            (lp (fx+ i 1)
                (if (gguf-file-shard? sh)
                  (+ acc (gguf-file-shard-fsize sh))
                  acc))))))))

;; Cold `O(1)` per-token lookup tables (e.g. `per_layer_token_embd.weight`, reading
;; ~10 KB/token instead of sweeping the GPU working set; `SB-4`).
(def (gguf-mmap-store-cold-lookup-bytes store)
  (if (not (gguf-mmap-store? store))
    0
    (let ((te (hash-get (gguf-mmap-store-tensors store) "per_layer_token_embd.weight")))
      (if (gguf-tensor-rec? te)
        (gguf-tensor-rec-n-bytes te)
        0))))

;; Companion overlay shard bytes (`mtp-*.gguf`), excluded from primary `compute-bytes` (`SB-48`).
(def (gguf-mmap-store-overlay-bytes store)
  (if (not (gguf-mmap-store? store))
    0
    (let* ((shs (gguf-mmap-store-shards store))
           (n   (vector-length shs)))
      (let lp ((i 1) (acc 0))
        (if (fx>= i n)
          acc
          (let ((sh (vector-ref shs i)))
            (lp (fx+ i 1)
                (if (and (gguf-file-shard? sh) (%path-is-mtp-overlay? (gguf-file-shard-path sh)))
                  (+ acc (gguf-file-shard-fsize sh))
                  acc))))))))

;; GPU-swept compute weight bytes (`total - cold-lookup - overlay`; `SB-4` / `SB-48`).
(def (gguf-mmap-store-compute-bytes store)
  (max 0 (- (gguf-mmap-store-total-bytes store)
            (gguf-mmap-store-cold-lookup-bytes store)
            (gguf-mmap-store-overlay-bytes store))))

(def (gguf-mmap-store-close! store)
  (when (gguf-mmap-store? store)
    (let ((shs (gguf-mmap-store-shards store)))
      (do ((i 0 (fx+ i 1))) ((fx>= i (vector-length shs)))
        (let ((sh (vector-ref shs i)))
          (when (and sh (gguf-file-shard-port sh))
            (with-catch %gguf-mmap-store-record-fault!
                        (lambda () (host-port-close-input! (gguf-file-shard-port sh))))
            (set! (gguf-file-shard-port sh) #f)))))))

(def (gguf-mmap-store-meta-str store (key : :string) (default-val : :string := ""))
  (let ((kv (and (gguf-mmap-store? store) (hash-get (gguf-mmap-store-metas store) key))))
    (if (and kv (eq? (car kv) 'str)) (cdr kv) default-val)))

(def (gguf-mmap-store-meta-u32 store (key : :string) (default-val : :integer := 0))
  (let ((kv (and (gguf-mmap-store? store) (hash-get (gguf-mmap-store-metas store) key))))
    (if (and kv (eq? (car kv) 'u32)) (cdr kv) default-val)))

(def (gguf-mmap-store-meta-f32 store (key : :string) (default-val 0.0))
  (let ((kv (and (gguf-mmap-store? store) (hash-get (gguf-mmap-store-metas store) key))))
    (cond
      ((and kv (eq? (car kv) 'f32)) (cdr kv))
      ((and kv (eq? (car kv) 'u32)) (exact->inexact (cdr kv)))
      (else (exact->inexact default-val)))))

(def (gguf-mmap-store-meta-u64-vec store (key : :string) (max-n : :fixnum := 64))
  (let ((kv (and (gguf-mmap-store? store) (hash-get (gguf-mmap-store-metas store) key))))
    (if (and kv (eq? (car kv) 'u64-arr))
      (let* ((v (cdr kv)) (n (fxmin max-n (u64vector-length v))))
        (if (fx= n (u64vector-length v)) v (subu64vector v 0 n)))
      (make-u64vector 0))))

(def (gguf-mmap-store-has-tensor? store (name : :string)) => :boolean
  (if (and (gguf-mmap-store? store) (hash-key? (gguf-mmap-store-tensors store) name)) #t #f))

(def (gguf-mmap-store-tensor-info store (name : :string))
  (let ((te (and (gguf-mmap-store? store) (hash-get (gguf-mmap-store-tensors store) name))))
    (and te (u64vector (gguf-tensor-rec-ggml-type te)
                       (gguf-tensor-rec-d0 te)
                       (gguf-tensor-rec-d1 te)
                       (gguf-tensor-rec-d2 te)
                       (gguf-tensor-rec-n-elems te)))))

(def (gguf-mmap-store-tensor-span store (name : :string))
  (let ((te (and (gguf-mmap-store? store) (hash-get (gguf-mmap-store-tensors store) name))))
    (if (not te)
      (values #f 0 0 0)
      (let ((sh (vector-ref (gguf-mmap-store-shards store) (gguf-tensor-rec-shard te))))
        (values (gguf-file-shard-path sh)
                (gguf-tensor-rec-abs-off te)
                (gguf-tensor-rec-ggml-type te)
                (gguf-tensor-rec-n-bytes te))))))

(def (gguf-mmap-store-read-bytes! store (name : :string) (byte-off : :integer)
                                  (dst-u8 : :u8vector) (n-bytes : :integer))
  (let ((te (and (gguf-mmap-store? store) (hash-get (gguf-mmap-store-tensors store) name))))
    (cond
      ((or (not te) (<= n-bytes 0)) -1)
      ((or (< byte-off 0) (> byte-off (gguf-tensor-rec-n-bytes te))
           (> n-bytes (- (gguf-tensor-rec-n-bytes te) byte-off))) -2)
      ((> n-bytes (u8vector-length dst-u8)) -2)
      (else
       (let* ((sh   (vector-ref (gguf-mmap-store-shards store) (gguf-tensor-rec-shard te)))
              (port (gguf-file-shard-port sh))
              (off  (+ (gguf-tensor-rec-abs-off te) byte-off)))
         (if (or (not port) (> (+ off n-bytes) (gguf-file-shard-fsize sh)))
           -4
           (let ((mu (gguf-file-shard-mu sh)))
             (let ((ok (with-completion-fifo-gate mu
                         (with-catch
                           (lambda (e)
                             (display "[gguf-mmap-store] shard read failed: " (host-console-error-port))
                             (display-exception e (host-console-error-port))
                             #f)
                           (lambda () (%read-exact! port off dst-u8 n-bytes))))))
               (if ok 0 -5)))))))))
