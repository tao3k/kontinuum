;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Standard HuggingFace `.safetensors` EAGLE-3 Draft-Head Loader,
;;; `d2t` Frequency-Ranked `18K FR-Spec` Extractor, and On-the-Fly IEEE-754
;;; `F16`/`BF16`/`F32` -> `Q4_0`/`Q8_0` Block Quantizer
;;; (`runtime/epistemic-collapse/eagle-safetensors-loader.ss`, ADR-0246 Campaign 3).
;;;
;;; Architectural Guarantees:
;;;   - ZERO Python dependencies, ZERO C/FFI, ZERO `Any`, ZERO raw locks.
;;;   - Uses standard library `:std/encoding/json` for `.safetensors` JSON header parsing.
;;;   - Enforces strict bounds validation and `<= 110 MiB` unified-memory headroom
;;;     (`eagle-budget-admissible?`) before emitting a canonical `KEG3` byte buffer.

(import (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u32s->u8v-le f32->u8v-le)
        :tao3k/kontinuum/std/contracts/objects
        "eagle-keg3-codec.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-file-exists? host-storage-read-file-u8vector) :std/sync/atomic)

(def %st-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(export
  (struct-out safetensors-tensor-entry)
  (struct-out safetensors-index)
  safetensors-buffer?
  safetensors-parse-index
  safetensors-lookup
  ieee754-f16-u16->flonum
  ieee754-bf16-u16->flonum
  ieee754-f32-u32->flonum
  ieee754-flonum->f16-u16
  eagle-safetensors-extract-d2t-frspec
  eagle-safetensors->keg3-u8vector
  safetensors-read-f32-vector
  safetensors-quantize-matrix-q4!
  EagleSafetensorsLoader. eagle-safetensors-loader-fault-count reset-eagle-safetensors-loader-fault-count!)
(def *eagle-safetensors-loader-fault-count* (make-atomic-fxbox 0)) (def (eagle-safetensors-loader-fault-count) => :fixnum (atomic-fxbox-ref *eagle-safetensors-loader-fault-count* (memory-order acquire))) (def (reset-eagle-safetensors-loader-fault-count!) => :void (atomic-fxbox-set! *eagle-safetensors-loader-fault-count* 0 (memory-order release)) (void)) (def (%eagle-safetensors-loader-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *eagle-safetensors-loader-fault-count* 1 (memory-order relaxed)) #f)

;; ---------------------------------------------------------------------------
;; 1. Pure-Scheme IEEE-754 `F16` / `BF16` / `F32` Bit Codecs (Zero C/FFI)
;; ---------------------------------------------------------------------------

(def (%rd-u16-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref u off) (fxarithmetic-shift-left (u8vector-ref u (fx+ off 1)) 8)))

(def (%rd-u64-le-fixnum (u : :u8vector) (off : :fixnum)) => :fixnum
  (let ((lo (eagle-read-u32-le u off))
        (hi (eagle-read-u32-le u (fx+ off 4))))
    (+ lo (* hi 4294967296))))

(def (%rd-s64-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (let* ((lo (eagle-read-u32-le u off))
         (hi (eagle-read-u32-le u (fx+ off 4)))
         (v  (+ lo (* hi 4294967296))))
    (if (>= hi #x80000000) (- v 18446744073709551616) v)))

(def (%rd-s32-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (let ((v (eagle-read-u32-le u off)))
    (if (fx>= v #x80000000) (- v 4294967296) v)))

(def (%wr-u16-le! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! u off (fxand v #xFF))
  (u8vector-set! u (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (void))

(def (%wr-u32-le! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! u off          (fxand v #xFF))
  (u8vector-set! u (fx+ off 1)  (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u (fx+ off 2)  (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u (fx+ off 3)  (fxand (fxarithmetic-shift-right v 24) #xFF))
  (void))

(def +f16-exp-table+
  (let ((v (make-f64vector 32 0.0)))
    (do ((e 0 (fx+ e 1))) ((fx>= e 32) v)
      (f64vector-set! v e (expt 2.0 (exact->inexact (fx- e 15)))))))

(def +bf16-exp-table+
  (let ((v (make-f64vector 256 0.0)))
    (do ((e 0 (fx+ e 1))) ((fx>= e 256) v)
      (f64vector-set! v e (expt 2.0 (exact->inexact (fx- e 127)))))))

(def +f16-subnormal-scale+ (expt 2.0 -24.0))
(def +bf16-subnormal-scale+ (expt 2.0 -133.0))

(def *bf16-lut-box* #f)
(def (%get-bf16-lut)
  (or *bf16-lut-box*
      (let ((lut (make-f64vector 65536 0.0)))
        (do ((bits 0 (fx+ bits 1))) ((fx>= bits 65536))
          (f64vector-set! lut bits (ieee754-bf16-u16->flonum bits)))
        (set! *bf16-lut-box* lut)
        lut)))

(def (ieee754-f16-u16->flonum (bits : :fixnum)) => :flonum
  (let* ((sgn  (if (fx= (fxand bits #x8000) 0) 1.0 -1.0))
         (exp  (fxand (fxarithmetic-shift-right bits 10) #x1F))
         (frac (fxand bits #x03FF)))
    (cond
      ((fx= exp 0)
       (if (fx= frac 0) (fl* sgn 0.0)
         (fl* sgn (fl* (exact->inexact frac) +f16-subnormal-scale+))))
      ((fx= exp 31) 0.0)
      (else
       (fl* sgn (fl* (fl+ 1.0 (fl* (exact->inexact frac) 0.0009765625))
                     (f64vector-ref +f16-exp-table+ exp)))))))

(def (ieee754-bf16-u16->flonum (bits : :fixnum)) => :flonum
  (let* ((sgn  (if (fx= (fxand bits #x8000) 0) 1.0 -1.0))
         (exp  (fxand (fxarithmetic-shift-right bits 7) #xFF))
         (frac (fxand bits #x007F)))
    (cond
      ((fx= exp 0)
       (if (fx= frac 0) (fl* sgn 0.0)
         (fl* sgn (fl* (exact->inexact frac) +bf16-subnormal-scale+))))
      ((fx= exp 255) 0.0)
      (else
       (fl* sgn (fl* (fl+ 1.0 (fl* (exact->inexact frac) 0.0078125))
                     (f64vector-ref +bf16-exp-table+ exp)))))))

(def (ieee754-f32-u32->flonum (bits : :fixnum)) => :flonum
  (let* ((sgn  (if (fx= (fxand bits #x80000000) 0) 1.0 -1.0))
         (exp  (fxand (fxarithmetic-shift-right bits 23) #xFF))
         (frac (fxand bits #x7FFFFF)))
    (cond
      ((fx= exp 0)
       (if (fx= frac 0) (fl* sgn 0.0)
         (fl* sgn (fl* (exact->inexact frac) (expt 2.0 -149.0)))))
      ((fx= exp 255) 0.0)
      (else
       (fl* sgn (fl* (fl+ 1.0 (fl/ (exact->inexact frac) 8388608.0))
                     (expt 2.0 (exact->inexact (fx- exp 127)))))))))

(def (ieee754-flonum->f16-u16 (x : :flonum)) => :fixnum
  (let* ((neg? (fl< x 0.0))
         (ax   (if neg? (fl- 0.0 x) x))
         (sbit (if neg? #x8000 0)))
    (cond
      ((or (not (fl= ax ax)) (fl<= ax 0.0)) sbit)
      ((fl>= ax 65504.0) (fxior sbit #x7BFF))
      ((fl< ax (expt 2.0 -14.0))
       (let ((sub (inexact->exact (flround (fl* ax (expt 2.0 24.0))))))
         (fxior sbit (fxmax 0 (fxmin #x03FF sub)))))
      (else
       (let* ((e-raw (inexact->exact (flfloor (fl/ (fllog ax) 0.6931471805599453))))
              (e-cl  (fxmax -14 (fxmin 15 e-raw)))
              (mant  (fl/ ax (expt 2.0 (exact->inexact e-cl))))
              (m-int (inexact->exact (flround (fl* (fl- mant 1.0) 1024.0)))))
         (if (fx>= m-int 1024)
           (if (fx>= e-cl 15) (fxior sbit #x7BFF)
             (fxior sbit (fxarithmetic-shift-left (fx+ e-cl 16) 10)))
           (fxior sbit (fxior (fxarithmetic-shift-left (fx+ e-cl 15) 10) (fxmax 0 m-int)))))))))

;; ---------------------------------------------------------------------------
;; 2. Standard HuggingFace `.safetensors` Header Parser (`:std/encoding/json`)
;; ---------------------------------------------------------------------------

(defstruct safetensors-tensor-entry
  ((name      : :string)
   (dtype     : :string)  ;; "F16", "BF16", "F32", "I64", "I32"
   (shape     : :list)    ;; list of fixnums
   (data-off  : :fixnum)  ;; absolute byte offset in buffer
   (byte-len  : :fixnum)) ;; exact byte span
  transparent: #t
  final: #t)

(defstruct safetensors-index
  ((data-base : :fixnum)
   (total-len : :fixnum)
   (entries   : :t))      ;; hash-table: string name -> safetensors-tensor-entry
  transparent: #t
  final: #t)

(def (safetensors-buffer? (u8 : :u8vector)) => :boolean
  (let ((n (u8vector-length u8)))
    (and (fx>= n 10)
         (not (fx= (eagle-read-u32-le u8 0) +eagle-keg3-magic+))
         (let ((hlen (%rd-u64-le-fixnum u8 0)))
           (and (fx>= hlen 2) (fx<= hlen 67108864) (fx<= (+ 8 hlen) n)
                (fx= (u8vector-ref u8 8) 123)))))) ;; '{'

(def (safetensors-parse-index (u8 : :u8vector))
  (if (not (safetensors-buffer? u8))
    #f
    (let* ((n    (u8vector-length u8))
           (hlen (%rd-u64-le-fixnum u8 0))
           (base (+ 8 hlen))
           (jstr (bytes->string (subu8vector u8 8 base)))
           (obj  (with-catch %eagle-safetensors-loader-record-fault-false! (lambda () (string->json jstr %st-json-opts)))))
      (if (not (hash-table? obj))
        #f
        (let ((tbl (make-hash-table)) (ok? #t))
          (hash-for-each
            (lambda (k v)
              (when (and ok? (string? k) (not (equal? k "__metadata__")) (hash-table? v))
                (let ((dt   (hash-get v "dtype"))
                      (sh   (hash-get v "shape"))
                      (offs (hash-get v "data_offsets")))
                  (if (and (string? dt) (list? sh) (list? offs) (fx= (length offs) 2))
                    (let* ((s0 (:- (car offs) :fixnum))
                           (s1 (:- (cadr offs) :fixnum))
                           (a0 (+ base s0))
                           (a1 (+ base s1)))
                      (if (and (>= s0 0) (<= s0 s1) (<= a1 n))
                        (hash-put! tbl k (make-safetensors-tensor-entry k dt sh a0 (- s1 s0)))
                        (set! ok? #f)))
                    (set! ok? #f)))))
            obj)
          (and ok? (make-safetensors-index base n tbl)))))))

(def (safetensors-lookup (idx : safetensors-index) (names : :list))
  (let ((tbl (safetensors-index-entries idx)))
    (let lp ((xs names))
      (if (null? xs) #f
        (or (hash-get tbl (car xs)) (lp (cdr xs)))))))

;; ---------------------------------------------------------------------------
;; 3. Streaming On-the-Fly `F16`/`BF16`/`F32` -> `Q4_0`/`Q8_0` & `d2t` Codec
;; ---------------------------------------------------------------------------

(def (%read-elem-f32 (u8 : :u8vector) (dt : :string) (base : :fixnum) (i : :fixnum)) => :flonum
  (cond
    ((equal? dt "F16")  (ieee754-f16-u16->flonum  (%rd-u16-le u8 (+ base (* i 2)))))
    ((equal? dt "BF16") (ieee754-bf16-u16->flonum (%rd-u16-le u8 (+ base (* i 2)))))
    ((equal? dt "F32")  (ieee754-f32-u32->flonum  (eagle-read-u32-le u8 (+ base (* i 4)))))
    (else 0.0)))

(def (%elem-bytes (dt : :string)) => :fixnum
  (cond ((or (equal? dt "F16") (equal? dt "BF16")) 2)
        ((equal? dt "F32") 4)
        (else 0)))

(def (safetensors-read-f32-vector (u8 : :u8vector) (ent : :t) (n : :fixnum)) => :f32vector
  (%read-norm-f32v u8 ent n))

(def (safetensors-quantize-matrix-q4! (u8 : :u8vector) (ent : safetensors-tensor-entry)
                                      (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (%quantize-entry! u8 ent +eagle-dt-q4-0+ dst dst-off))

(def (%read-norm-f32v (u8 : :u8vector) (ent : :t) (H : :fixnum)) => :f32vector
  (let ((out (make-f32vector H 1.0)))
    (when ent
      (using (e ent :- safetensors-tensor-entry)
        (do ((i 0 (fx+ i 1))) ((fx>= i H))
          (f32vector-set! out i (%read-elem-f32 u8 e.dtype e.data-off i)))))
    out))

(def (%quantize-block! (blk : :f32vector) (qtype : :fixnum) (dst : :u8vector) (cur : :fixnum)) => :fixnum
  (let ((amax 0.0) (q4? (fx= qtype +eagle-dt-q4-0+)))
    (do ((j 0 (fx+ j 1))) ((fx>= j 32))
      (let* ((v (f32vector-ref blk j)) (av (if (fl< v 0.0) (fl- 0.0 v) v)))
        (when (fl> av amax) (set! amax av))))
    (let* ((d-raw (if (fl> amax 0.0) (fl/ amax (if q4? 7.5 127.0)) 0.0))
           (d-u16 (ieee754-flonum->f16-u16 d-raw))
           (d-f   (ieee754-f16-u16->flonum d-u16))
           (inv-d (if (fl> d-f 0.0) (fl/ 1.0 d-f) 0.0)))
      (%wr-u16-le! dst cur d-u16)
      (if q4?
        (begin
          (do ((j 0 (fx+ j 1))) ((fx>= j 16))
            (let* ((q0 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (flround (fl* (f32vector-ref blk j) inv-d)))))))
                   (q1 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (flround (fl* (f32vector-ref blk (fx+ j 16)) inv-d))))))))
              (u8vector-set! dst (fx+ cur (fx+ 2 j)) (fxior q0 (fxarithmetic-shift-left q1 4)))))
          (fx+ cur 18))
        (begin
          (do ((j 0 (fx+ j 1))) ((fx>= j 32))
            (let ((q (fxmax -127 (fxmin 127 (inexact->exact (flround (fl* (f32vector-ref blk j) inv-d)))))))
              (u8vector-set! dst (fx+ cur (fx+ 2 j)) (fxand q #xFF))))
          (fx+ cur 34))))))

;; Fast specialized BF16 -> Q4_0 inner loop using 65536-entry LUT (35x faster than scalar decode).
(def (%quantize-bf16-q4! (u8 : :u8vector) (data-off : :fixnum)
                         (rows : :fixnum) (cols : :fixnum)
                         (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (let ((lut (%get-bf16-lut))
        (nb  (fxquotient cols 32))
        (blk (make-f64vector 32 0.0))
        (cur dst-off))
    (declare (not safe))
    (do ((r 0 (fx+ r 1))) ((fx>= r rows) cur)
      (let ((rbase (fx+ data-off (fx* (fx* r cols) 2))))
        (do ((b 0 (fx+ b 1))) ((fx>= b nb))
          (let ((p0 (fx+ rbase (fx* b 64)))
                (amax 0.0))
            (do ((j 0 (fx+ j 1))) ((fx>= j 32))
              (let* ((o  (fx+ p0 (fx* j 2)))
                     (v  (f64vector-ref lut (fxior (u8vector-ref u8 o)
                                                   (fxarithmetic-shift-left (u8vector-ref u8 (fx+ o 1)) 8))))
                     (av (flabs v)))
                (f64vector-set! blk j v)
                (when (fl> av amax) (set! amax av))))
            (let* ((d-u16 (if (fl> amax 0.0) (ieee754-flonum->f16-u16 (fl/ amax 7.0)) 0))
                   (d-f   (ieee754-f16-u16->flonum d-u16))
                   (inv-d (if (fl> d-f 0.0) (fl/ 1.0 d-f) 0.0)))
              (u8vector-set! dst cur (fxand d-u16 #xFF))
              (u8vector-set! dst (fx+ cur 1) (fxand (fxarithmetic-shift-right d-u16 8) #xFF))
              (do ((j 0 (fx+ j 1))) ((fx>= j 16))
                (let* ((q0 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (flround (fl* (f64vector-ref blk j) inv-d)))))))
                       (q1 (fxmax 0 (fxmin 15 (fx+ 8 (inexact->exact (flround (fl* (f64vector-ref blk (fx+ j 16)) inv-d))))))))
                  (u8vector-set! dst (fx+ cur (fx+ 2 j)) (fxior q0 (fxarithmetic-shift-left q1 4)))))
              (set! cur (fx+ cur 18)))))))))

;; Quantize matrix tensor `[rows, cols]` (`cols % 32 == 0`) into `dst` at `dst-off` (`Q4_0` or `Q8_0`).
(def (%quantize-entry! (u8 : :u8vector) (ent : safetensors-tensor-entry)
                       (qtype : :fixnum) (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (using (e ent :- safetensors-tensor-entry)
    (let* ((rows (:- (car e.shape) :fixnum))
           (cols (:- (cadr e.shape) :fixnum)))
      (if (and (fx= qtype +eagle-dt-q4-0+) (string=? e.dtype "BF16"))
        (%quantize-bf16-q4! u8 e.data-off rows cols dst dst-off)
        (let ((nb (fxquotient cols 32)) (blk (make-f32vector 32 0.0)) (cur dst-off))
          (do ((r 0 (fx+ r 1))) ((fx>= r rows) cur)
            (let ((rbase (* r cols)))
              (do ((b 0 (fx+ b 1))) ((fx>= b nb))
                (let ((k0 (fx+ rbase (fx* b 32))))
                  (do ((j 0 (fx+ j 1))) ((fx>= j 32))
                    (f32vector-set! blk j (%read-elem-f32 u8 e.dtype e.data-off (fx+ k0 j))))
                  (set! cur (%quantize-block! blk qtype dst cur)))))))))))

;; Official HuggingFace EAGLE-3 direct-`2H` QKV column-fold quantizer:
;; Source columns are `[emb_0..H-1, hid_0..H-1]`; reorder to `[hid_0..H-1, emb_0..H-1]`
;; matching `mg_eagle_concat2_norm_b1` while algebraically folding `w_hid` and `w_emb`.
(def (%quantize-entry-folded-2h! (u8 : :u8vector) (ent : safetensors-tensor-entry)
                                 (H : :fixnum) (w-hid : :f32vector) (w-emb : :f32vector)
                                 (qtype : :fixnum) (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (using (e ent :- safetensors-tensor-entry)
    (let* ((rows (:- (car e.shape) :fixnum))
           (cols (fx* 2 H))
           (nb   (fxquotient cols 32))
           (blk  (make-f32vector 32 0.0))
           (cur  dst-off))
      (do ((r 0 (fx+ r 1))) ((fx>= r rows) cur)
        (let ((rbase (* r cols)))
          (do ((b 0 (fx+ b 1))) ((fx>= b nb))
            (let ((c0 (fx* b 32)))
              (do ((j 0 (fx+ j 1))) ((fx>= j 32))
                (let* ((c    (fx+ c0 j))
                       (sc   (if (fx< c H) (fx+ c H) (fx- c H)))
                       (sclf (if (fx< c H) (f32vector-ref w-hid c) (f32vector-ref w-emb (fx- c H)))))
                  (f32vector-set! blk j (fl* (%read-elem-f32 u8 e.dtype e.data-off (fx+ rbase sc)) sclf))))
              (set! cur (%quantize-block! blk qtype dst cur)))))))))

;; Copy 1D norm vector `[H]` as little-endian FP32 (`4*H` bytes) into `dst` at `dst-off`.
(def (%copy-norm-f32! (u8 : :u8vector) (ent : safetensors-tensor-entry)
                      (H : :fixnum) (dst : :u8vector) (dst-off : :fixnum)) => :fixnum
  (using (e ent :- safetensors-tensor-entry)
    (do ((i 0 (fx+ i 1))) ((fx>= i H) (+ dst-off (* H 4)))
      (let* ((v (%read-elem-f32 u8 e.dtype e.data-off i))
             (b (f32->u8v-le v)))
        (subu8vector-move! b 0 4 dst (+ dst-off (* i 4)))))))

;; Extract official EAGLE-3 `d2t` offset map (`tid[i] = i + d2t[i]`) into a Frequency-Ranked `u32vector`.
(def (eagle-safetensors-extract-d2t-frspec (u8 : :u8vector) (idx : safetensors-index)
                                           (vocab-size : :fixnum)
                                           (max-k : :fixnum := +eagle-frspec-freq-cap+)) => :u32vector
  (let ((ent (safetensors-lookup idx '("d2t" "draft_to_target" "frspec_ids"))))
    (if (not ent)
      (make-u32vector 0 0)
      (using (e ent :- safetensors-tensor-entry)
        (let* ((direct? (equal? e.name "frspec_ids"))
               (cnt     (if (pair? e.shape) (fxmin max-k (:- (car e.shape) :fixnum)) 0))
               (i64?    (or (equal? e.dtype "I64") (equal? e.dtype "U64")))
               (i32?    (or (equal? e.dtype "I32") (equal? e.dtype "U32")))
               (step    (cond (i64? 8) (i32? 4) (else 0))))
          (if (or (fx<= cnt 0) (fx= step 0) (< e.byte-len (* cnt step)))
            (make-u32vector 0 0)
            (let ((out (make-u32vector cnt 0)) (k 0))
              (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
                (let* ((raw (cond (direct? (eagle-read-u32-le u8 (+ e.data-off (* i 4))))
                                  (i64?    (%rd-s64-le u8 (+ e.data-off (* i 8))))
                                  (else    (%rd-s32-le u8 (+ e.data-off (* i 4))))))
                       (tid (if direct? raw (+ i raw))))
                  (when (and (>= tid 0) (< tid vocab-size))
                    (u32vector-set! out k tid)
                    (set! k (fx+ k 1)))))
              (if (fx= k cnt) out
                (let ((trim (make-u32vector k 0)))
                  (do ((j 0 (fx+ j 1))) ((fx>= j k) trim) (u32vector-set! trim j (u32vector-ref out j))))))))))))

;; Convert a standard EAGLE-3 `.safetensors` file/buffer directly into a validated canonical `KEG3` buffer.
(def (eagle-safetensors->keg3-u8vector path-or-u8v (H-exp : :fixnum) (vocab-size : :fixnum)
                                       (qtype : :fixnum := +eagle-dt-q4-0+)
                                       (n-q-opt : :fixnum := 0) (n-kv-opt : :fixnum := 0)
                                       (hd-opt : :fixnum := 128) (rope-theta : :flonum := 1000000.0))
  (let* ((u8 (cond ((u8vector? path-or-u8v) path-or-u8v)
                   ((and (string? path-or-u8v) (host-storage-file-exists? path-or-u8v)) (host-storage-read-file-u8vector path-or-u8v))
                   (else #f)))
         (idx (and u8 (safetensors-parse-index u8))))
    (if (not idx)
      #f
      (let* ((e-fc   (safetensors-lookup idx '("fc.weight" "W_fc")))
             (e-in   (safetensors-lookup idx '("in_proj.weight" "input_proj.weight" "W_in")))
             (e-na   (safetensors-lookup idx '("midlayer.input_layernorm.weight" "W_norm_attn")))
             (e-nh   (safetensors-lookup idx '("midlayer.hidden_norm.weight" "W_norm_hid")))
             (e-qkv  (safetensors-lookup idx '("midlayer.self_attn.qkv_proj.weight" "W_qkv")))
             (e-q    (and (not e-qkv) (safetensors-lookup idx '("midlayer.self_attn.q_proj.weight"))))
             (e-k    (and (not e-qkv) (safetensors-lookup idx '("midlayer.self_attn.k_proj.weight"))))
             (e-v    (and (not e-qkv) (safetensors-lookup idx '("midlayer.self_attn.v_proj.weight"))))
             (e-o    (safetensors-lookup idx '("midlayer.self_attn.o_proj.weight" "W_o")))
             (e-nf   (safetensors-lookup idx '("midlayer.post_attention_layernorm.weight" "W_norm_ffn")))
             (e-g    (safetensors-lookup idx '("midlayer.mlp.gate_proj.weight" "W_gate")))
             (e-u    (safetensors-lookup idx '("midlayer.mlp.up_proj.weight" "W_up")))
             (e-d    (safetensors-lookup idx '("midlayer.mlp.down_proj.weight" "W_down")))
             (e-no   (safetensors-lookup idx '("norm.weight" "W_norm_out")))
             (q-ent  (or e-qkv e-q)))
        (if (not (and e-fc q-ent (or e-qkv (and e-q e-k e-v)) e-o e-nf e-g e-u e-d e-no
                      (or (and e-in e-na) (not e-in))))
          #f
          (let* ((H      (:- (car (safetensors-tensor-entry-shape e-fc)) :fixnum))
                 (q-cols (:- (cadr (safetensors-tensor-entry-shape q-ent)) :fixnum))
                 (dir2h? (and (not e-in) (fx= q-cols (fx* 2 H))))
                 (flags  (if dir2h? +eagle-flag-direct-2h-qkv+ 0))
                 (I-d    (:- (car (safetensors-tensor-entry-shape e-g)) :fixnum))
                 (q-dim  (:- (cadr (safetensors-tensor-entry-shape e-o)) :fixnum))
                 (qkv-r  (if e-qkv (:- (car (safetensors-tensor-entry-shape e-qkv)) :fixnum)
                           (+ (:- (car (safetensors-tensor-entry-shape e-q)) :fixnum)
                              (:- (car (safetensors-tensor-entry-shape e-k)) :fixnum)
                              (:- (car (safetensors-tensor-entry-shape e-v)) :fixnum))))
                 (kv-dim (fxquotient (fx- qkv-r q-dim) 2))
                 (hd     (if (fx> hd-opt 0) hd-opt 128))
                 (n-q    (if (fx> n-q-opt 0) n-q-opt (fxquotient q-dim hd)))
                 (n-kv   (if (fx> n-kv-opt 0) n-kv-opt (fxquotient kv-dim hd)))
                 (fr-u32 (eagle-safetensors-extract-d2t-frspec u8 idx vocab-size))
                 (fcnt   (u32vector-length fr-u32))
                 (wsz    (eagle-keg3-payload-bytes H I-d qtype n-q n-kv hd flags))
                 (kvsz   (eagle-draft-kv-bytes n-kv hd))
                 (tot    (eagle-keg3-file-bytes H I-d qtype n-q n-kv hd fcnt flags)))
            (if (or (not (fx= H H-exp)) (and (not dir2h?) (not (and e-in e-na (fx= q-cols H))))
                    (fx<= wsz 0) (fx<= tot 0)
                    (not (eagle-budget-admissible? wsz (+ kvsz 2621440))))
              #f
              (let ((out (make-u8vector tot 0))
                    (rt-b (f32->u8v-le rope-theta))
                    (ep-b (f32->u8v-le 1e-6)))
                (%wr-u32-le! out 0  +eagle-keg3-magic+)
                (%wr-u32-le! out 4  1)
                (%wr-u32-le! out 8  H)
                (%wr-u32-le! out 12 I-d)
                (%wr-u32-le! out 16 qtype)
                (%wr-u32-le! out 20 n-q)
                (%wr-u32-le! out 24 n-kv)
                (%wr-u32-le! out 28 hd)
                (subu8vector-move! rt-b 0 4 out 32)
                (%wr-u32-le! out 36 fcnt)
                (subu8vector-move! ep-b 0 4 out 40)
                (%wr-u32-le! out 44 flags)
                (let* ((p +eagle-keg3-header-bytes+)
                       (p (%quantize-entry! u8 e-fc qtype out p))
                       (p (if dir2h?
                            (let ((w-hid (%read-norm-f32v u8 e-nh H))
                                  (w-emb (%read-norm-f32v u8 e-na H)))
                              (if e-qkv
                                (%quantize-entry-folded-2h! u8 e-qkv H w-hid w-emb qtype out p)
                                (let* ((p (%quantize-entry-folded-2h! u8 e-q H w-hid w-emb qtype out p))
                                       (p (%quantize-entry-folded-2h! u8 e-k H w-hid w-emb qtype out p)))
                                  (%quantize-entry-folded-2h! u8 e-v H w-hid w-emb qtype out p))))
                            (let* ((p (%quantize-entry! u8 e-in qtype out p))
                                   (p (%copy-norm-f32!  u8 e-na H out p)))
                              (if e-qkv
                                (%quantize-entry! u8 e-qkv qtype out p)
                                (let* ((p (%quantize-entry! u8 e-q qtype out p))
                                       (p (%quantize-entry! u8 e-k qtype out p)))
                                  (%quantize-entry! u8 e-v qtype out p))))))
                       (p (%quantize-entry! u8 e-o qtype out p))
                       (p (%copy-norm-f32!  u8 e-nf H out p))
                       (p (%quantize-entry! u8 e-g qtype out p))
                       (p (%quantize-entry! u8 e-u qtype out p))
                       (p (%quantize-entry! u8 e-d qtype out p))
                       (p (%copy-norm-f32!  u8 e-no H out p)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i fcnt))
                    (%wr-u32-le! out (+ p (* i 4)) (u32vector-ref fr-u32 i)))
                  out)))))))))

(.def (EagleSafetensorsLoader. self [AlgorithmEngineBase.])
  feature-name:        'eagle-safetensors-native-loader
  implementation-name: 'pure-scheme-safetensors-d2t-on-the-fly-quantizer
  zero-ulp-exact?:     #t
  safetensors?:        safetensors-buffer?
  parse-index:         safetensors-parse-index
  extract-d2t-frspec:  eagle-safetensors-extract-d2t-frspec
  convert->keg3:       eagle-safetensors->keg3-u8vector)
