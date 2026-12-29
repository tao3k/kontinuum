;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-FFI Binary Cursor, Little-Endian Packing, GGUF Metadata Scanner &
;;; IEEE-754 Parity Primitives (`std/ops/binary-cursor-ops.ss`, ADR-0204).
;;;
;;; Composes Gerbil stdlib (`:std/vector/u8vector`, `:std/io`, `:std/encoding/utf8`)
;;; with `:clan/poo/object` + `:clan/poo/mop` receiver generics so every GGUF/
;;; Safetensors loader, WBT wire decoder, and Metal 256B dispatch-tape packer
;;; inherits one zero-duplication, bounds-checked implementation from `Std.Ops`.

(import (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defgeneric)
        :std/vector/u8vector
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/ops/noncrypto-hash-ops +fnv64-offset+ fnv64-mix-u8)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-slice)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-file-info-size
                 host-storage-file-info
                 host-storage-call-with-input-file)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector!))

(export
  ;; MOP receiver generics
  cursor-read-u16 cursor-read-u32 cursor-read-u64 cursor-read-f32
  cursor-skip parity-equal? tape-pack-dispatch!
  ;; POO prototype hierarchy (admitted into `Std.Ops`)
  BinaryCursorOps. BigEndianCursorOps. GgufCursorOps. FloatParityOps. GpuTapeOps.
  ;; Unified 256B blind GPU dispatch-tape encoder (`kont_gpu_dispatch.h`)
  +gpu-dispatch-record-bytes+
  +gpu-disp-barrier+
  +gpu-flag-concurrent+
  pack-gpu-dispatch-256b!
  pack-gpu-blit-copy-256b!
  pack-gpu-blit-zero-256b!
  pack-gpu-barrier-256b!
  tape-record-set-concurrent!
  +gpu-flag-graph-capture+ +gpu-flag-graph-replay+ +gpu-flag-graph-destroy+
  tape-record-set-dynamic-smem!
  tape-record-set-graph-mode!
  ;; Little-Endian & Big-Endian u8vector readers/writers (`:std/vector/u8vector`)
  host-little-endian?
  f32vector-blit-to-u8-le! u8-le-blit-to-f32vector!
  u8-ref-u16-le u8-ref-u32-le u8-ref-u64-le u8-ref-s32-le u8-ref-f32-le u8-ref-f64-le
  u8-put-u16-le! u8-put-u32-le! u8-put-u64-le! u8-put-s32-le! u8-put-f32-le! u8-put-f64-le!
  u8-ref-u16-be u8-ref-u32-be u8-ref-u64-be
  u8-put-u16-be! u8-put-u32-be! u8-put-u64-be!
  u32->u8v-le u64->u8v-le f32->u8v-le u32s->u8v-le
  u8-read-cstr ascii-string->u8 u8-put-ascii!
  ;; Byte-level LE FNV-1a 64-bit combinators
  fnv64-mix-u16-le fnv64-mix-u32-le fnv64-mix-cstr-bounded fnv64-f32vector
  ;; Buffered file binary readers (`:std/io`)
  read-file-u8-prefix read-file-u8-all
  ;; Single-source GGUF v2/v3 header & KV metadata cursor
  +gguf-magic+ +gguf-max-array-depth+
  gguf-header-valid? gguf-read-header
  gguf-scalar-bytes gguf-skip-value gguf-read-string gguf-scan-kv!
  gguf-control-token-bytes?
  ;; IEEE-754 float parity, string & homogeneous-vector utilities
  f32->u32-bits f32-bit-equal? f32-within-tol?
  str-trim str-strip-cr str-find-sub str-prefix? str-suffix?
  f32vector-copy u8vector-copy)

(def +gguf-magic+                #x46554747)
(def +gguf-max-array-depth+      8)
(def +gpu-dispatch-record-bytes+ 256)
(def +gpu-disp-barrier+          6)
(def +gpu-flag-concurrent+       1)
(def +gpu-flag-graph-capture+    2)
(def +gpu-flag-graph-replay+     4)
(def +gpu-flag-graph-destroy+    8)

;;; ============================================================================
;;; 1. MOP Receiver Generics & Syntax Helpers
;;; ============================================================================

(.defgeneric (cursor-read-u16 self buf off) slot: .read-u16)
(.defgeneric (cursor-read-u32 self buf off) slot: .read-u32)
(.defgeneric (cursor-read-u64 self buf off) slot: .read-u64)
(.defgeneric (cursor-read-f32 self buf off) slot: .read-f32)
(.defgeneric (cursor-skip self buf end pos vtype) slot: .skip)
(.defgeneric (parity-equal? self a b n) slot: .equal?)
(.defgeneric (tape-pack-dispatch! self tape rec-idx kind pso-id gx gy gz bx by bz bufs imms)
  slot: .pack-dispatch!)

(defrules %pack-scalar-u8v ()
  ((_ nbytes setter val)
   (let ((u (make-u8vector nbytes 0)))
     (setter u 0 val)
     u)))

;;; ============================================================================
;;; 2. Little-Endian Binary Packing & C-String Extraction (`:std/vector/u8vector`)
;;; ============================================================================

(def (u8-ref-u16-le (buf : :u8vector) (off : :fixnum))
  (u8vector-u16-ref buf off little))

(def (u8-ref-u32-le (buf : :u8vector) (off : :fixnum))
  (u8vector-u32-ref buf off little))

(def (u8-ref-u64-le (buf : :u8vector) (off : :fixnum))
  (u8vector-u64-ref buf off little))

(def (u8-ref-s32-le (buf : :u8vector) (off : :fixnum))
  (u8vector-s32-ref buf off little))

(def (u8-ref-f32-le (buf : :u8vector) (off : :fixnum))
  (u8vector-float-ref buf off little))

(def (u8-ref-f64-le (buf : :u8vector) (off : :fixnum))
  (u8vector-double-ref buf off little))

(def (u8-put-u16-le! (buf : :u8vector) (off : :fixnum) v)
  (u8vector-u16-set! buf off (bitwise-and v #xFFFF) little))

(def (u8-put-u32-le! (buf : :u8vector) (off : :fixnum) v)
  (u8vector-u32-set! buf off (bitwise-and v #xFFFFFFFF) little))

(def (u8-put-u64-le! (buf : :u8vector) (off : :fixnum) v)
  (u8vector-u64-set! buf off (bitwise-and v #xFFFFFFFFFFFFFFFF) little))

(def (u8-put-s32-le! (buf : :u8vector) (off : :fixnum) v)
  (u8vector-s32-set! buf off v little))

(def (u8-put-f32-le! (buf : :u8vector) (off : :fixnum) x)
  (u8vector-float-set! buf off (exact->inexact x) little))

(def (u8-put-f64-le! (buf : :u8vector) (off : :fixnum) x)
  (u8vector-double-set! buf off (exact->inexact x) little))

;; Runtime-verified native little-endian IEEE-754 f32vector layout probe.
(def host-little-endian?
  (let ((f (make-f32vector 1 1.0))
        (u (make-u8vector 4 0)))
    (##subu8vector-move! f 0 4 u 0)
    (and (fx= (##u8vector-ref u 0) 0)
         (fx= (##u8vector-ref u 1) 0)
         (fx= (##u8vector-ref u 2) 128)
         (fx= (##u8vector-ref u 3) 63))))

;; Bounds-checked, endian-safe bulk IEEE-754 FP32 <-> little-endian u8vector transfer.
;; Uses native byte-move on little-endian hosts and falls back to scalar LE codec on big-endian.
(def (f32vector-blit-to-u8-le! (src : :f32vector) (src-f32-off : :fixnum)
                               (dst : :u8vector) (dst-byte-off : :fixnum)
                               (count : :fixnum)) => :void
  (when (fx> count 0)
    (let ((slen (f32vector-length src))
          (dlen (##u8vector-length dst))
          (nbytes (fx* count 4)))
      (when (or (fx< src-f32-off 0) (fx< dst-byte-off 0)
                (fx> (fx+ src-f32-off count) slen)
                (fx> (fx+ dst-byte-off nbytes) dlen))
        (error "binary-cursor: f32vector-blit-to-u8-le! out of bounds"
               src-f32-off dst-byte-off count slen dlen))
      (if host-little-endian?
        (##subu8vector-move! src
                             (##fxarithmetic-shift-left src-f32-off 2)
                             (##fxarithmetic-shift-left (##fx+ src-f32-off count) 2)
                             dst dst-byte-off)
        (let lp ((k 0))
          (when (##fx< k count)
            (u8-put-f32-le! dst (##fx+ dst-byte-off (##fxarithmetic-shift-left k 2))
                            (##f32vector-ref src (##fx+ src-f32-off k)))
            (lp (##fx+ k 1)))))))
  (void))

(def (u8-le-blit-to-f32vector! (src : :u8vector) (src-byte-off : :fixnum)
                               (dst : :f32vector) (dst-f32-off : :fixnum)
                               (count : :fixnum)) => :void
  (when (fx> count 0)
    (let ((slen (##u8vector-length src))
          (dlen (f32vector-length dst))
          (nbytes (fx* count 4)))
      (when (or (fx< src-byte-off 0) (fx< dst-f32-off 0)
                (fx> (fx+ src-byte-off nbytes) slen)
                (fx> (fx+ dst-f32-off count) dlen))
        (error "binary-cursor: u8-le-blit-to-f32vector! out of bounds"
               src-byte-off dst-f32-off count slen dlen))
      (if host-little-endian?
        (##subu8vector-move! src src-byte-off (##fx+ src-byte-off nbytes)
                             dst (##fxarithmetic-shift-left dst-f32-off 2))
        (let lp ((k 0))
          (when (##fx< k count)
            (##f32vector-set! dst (##fx+ dst-f32-off k)
                              (u8-ref-f32-le src (##fx+ src-byte-off (##fxarithmetic-shift-left k 2))))
            (lp (##fx+ k 1)))))))
  (void))

(def (u8-ref-u16-be (buf : :u8vector) (off : :fixnum))
  (u8vector-u16-ref buf off big))

(def (u8-ref-u32-be (buf : :u8vector) (off : :fixnum))
  (u8vector-u32-ref buf off big))

(def (u8-ref-u64-be (buf : :u8vector) (off : :fixnum))
  (u8vector-u64-ref buf off big))

(def (u8-put-u16-be! (buf : :u8vector) (off : :fixnum) v)
  (u8vector-u16-set! buf off (bitwise-and v #xFFFF) big))

(def (u8-put-u32-be! (buf : :u8vector) (off : :fixnum) v)
  (u8vector-u32-set! buf off (bitwise-and v #xFFFFFFFF) big))

(def (u8-put-u64-be! (buf : :u8vector) (off : :fixnum) v)
  (u8vector-u64-set! buf off (bitwise-and v #xFFFFFFFFFFFFFFFF) big))

;; Low-byte ASCII packing (`char->integer & 0xFF`) for binary wire protocols.
(def (u8-put-ascii! (buf : :u8vector) (off : :fixnum) (s : :string)) => :fixnum
  (let ((n (string-length s))
        (blen (##u8vector-length buf)))
    (when (or (fx< off 0) (fx> (fx+ off n) blen))
      (error "binary-cursor: u8-put-ascii! out of bounds" off n blen))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) (fx+ off n))
      (##u8vector-set! buf (fx+ off i) (fxand (char->integer (string-ref s i)) #xFF)))))

(def (ascii-string->u8 (s : :string)) => :u8vector
  (let* ((n (string-length s))
         (v (make-u8vector n 0)))
    (u8-put-ascii! v 0 s)
    v))

(def (u32->u8v-le v) (%pack-scalar-u8v 4 u8-put-u32-le! v))
(def (u64->u8v-le v) (%pack-scalar-u8v 8 u8-put-u64-le! v))
(def (f32->u8v-le x) (%pack-scalar-u8v 4 u8-put-f32-le! x))

(def (u32s->u8v-le vals)
  (let ((u (make-u8vector (fx* (length vals) 4) 0)))
    (let lp ((xs vals) (i 0))
      (when (pair? xs)
        (u8-put-u32-le! u (fx* i 4) (car xs))
        (lp (cdr xs) (fx+ i 1))))
    u))

(def (u8-read-cstr (buf : :u8vector) (off : :fixnum) (max-len : :fixnum)) => :string
  (let ((blen (##u8vector-length buf)))
    (if (or (fx< off 0) (fx<= max-len 0) (fx>= off blen))
      ""
      (let* ((lim (min blen (fx+ off max-len)))
             (end (let lp ((i off))
                    (if (or (fx>= i lim) (fx= (##u8vector-ref buf i) 0)) i (lp (fx+ i 1))))))
        (utf8-decode-slice buf off end)))))

;;; ============================================================================
;;; 3. Byte-Level LE FNV-1a 64-bit Combinators (Single Source)
;;; ============================================================================

(def (fnv64-mix-u16-le h v)
  (fnv64-mix-u8 (fnv64-mix-u8 h (bitwise-and v #xFF))
                (bitwise-and (arithmetic-shift v -8) #xFF)))

(def (fnv64-mix-u32-le h v)
  (let* ((h1 (fnv64-mix-u8 h  (bitwise-and v #xFF)))
         (h2 (fnv64-mix-u8 h1 (bitwise-and (arithmetic-shift v -8) #xFF)))
         (h3 (fnv64-mix-u8 h2 (bitwise-and (arithmetic-shift v -16) #xFF))))
    (fnv64-mix-u8 h3 (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (fnv64-mix-cstr-bounded h (s : :string) (max-len : :fixnum))
  (let ((n (min max-len (string-length s))))
    (let lp ((i 0) (acc h))
      (if (fx>= i n)
        (fnv64-mix-u8 acc 0)
        (let ((ch (char->integer (string-ref s i))))
          (if (fx= ch 0)
            (fnv64-mix-u8 acc 0)
            (lp (fx+ i 1) (fnv64-mix-u8 acc ch))))))))

(def (f32->u32-bits x)
  (##flonum->ieee754-32 (exact->inexact x)))

(defrules %bco-fnv64-limb ()
  ((_ hi lo byte (nh nl) body ...)
   (let* ((lx (##fxxor lo byte))
          (tl (##fx* 435 lx))
          (nl (##fxand tl #xFFFFFFFF))
          (nh (##fxand (##fx+ (##fx* 435 hi)
                              (##fx+ (##fxarithmetic-shift-left (##fxand lx #xFFFFFF) 8)
                                     (##fxarithmetic-shift-right tl 32)))
                       #xFFFFFFFF)))
     body ...)))

;; Zero-bignum 2x32-bit split-limb IEEE-754 FNV-1a 64-bit over `fv[0..lim)`
;; (bit-exact mod 2^64 with `fnv64-mix-u32-le`, zero inner-loop bignum allocs).
(def (fnv64-f32vector (fv : :f32vector) (n #f))
  (let ((lim (if n (fxmin (:- n :fixnum) (f32vector-length fv)) (f32vector-length fv))))
    (if (fx<= lim 0)
      +fnv64-offset+
      (let lp ((i 0) (hi #xCBF29CE4) (lo #x84222325))
        (if (##fx>= i lim)
          (bitwise-ior (arithmetic-shift hi 32) lo)
          (let ((w (##flonum->ieee754-32 (##f32vector-ref fv i))))
            (%bco-fnv64-limb hi lo (##fxand w #xFF) (nh0 nl0)
              (%bco-fnv64-limb nh0 nl0 (##fxand (##fxarithmetic-shift-right w 8) #xFF) (nh1 nl1)
                (%bco-fnv64-limb nh1 nl1 (##fxand (##fxarithmetic-shift-right w 16) #xFF) (nh2 nl2)
                  (%bco-fnv64-limb nh2 nl2 (##fxand (##fxarithmetic-shift-right w 24) #xFF) (nh3 nl3)
                    (lp (##fx+ i 1) nh3 nl3)))))))))))

;;; ============================================================================
;;; 4. Buffered Binary File Readers (via Tier-1 `HostStorageCap.`)
;;; ============================================================================

(def (read-file-u8-prefix (path : :string) (cap-bytes : :integer)) => :u8vector
  (let* ((fsz (host-file-info-size (host-storage-file-info path)))
         (n   (min fsz cap-bytes))
         (buf (make-u8vector (max 0 n) 0)))
    (when (> n 0)
      (host-storage-call-with-input-file [path: path char-encoding: 'ISO-8859-1]
        (lambda (port)
          (let lp ((off 0))
            (when (< off n)
              (let ((got (host-port-read-subu8vector! buf off n port)))
                (when (<= got 0) (error "binary-cursor: short file read" path off n))
                (lp (+ off got))))))))
    buf))

(def (read-file-u8-all (path : :string)) => :u8vector
  (read-file-u8-prefix path (host-file-info-size (host-storage-file-info path))))

;;; ============================================================================
;;; 5. Single-Source GGUF v2/v3 Binary Header & KV Scanner
;;; ============================================================================

(def (gguf-header-valid? (buf : :u8vector)) => :boolean
  (and (>= (##u8vector-length buf) 24)
       (= (u8-ref-u32-le buf 0) +gguf-magic+)
       (let ((ver (u8-ref-u32-le buf 4)))
         (or (= ver 2) (= ver 3)))))

(def (gguf-read-header (buf : :u8vector))
  (values (u8-ref-u32-le buf 4)
          (u8-ref-u64-le buf 8)
          (u8-ref-u64-le buf 16)))

(def (gguf-scalar-bytes (vtype : :fixnum)) => :fixnum
  (match vtype
    ((or 0 1 7) 1)
    ((or 2 3)   2)
    ((or 4 5 6) 4)
    ((or 10 11 12) 8)
    (_ 0)))

(def (gguf-skip-value (buf : :u8vector) (end : :fixnum) (pos : :fixnum)
                      (vtype : :fixnum) (depth : :fixnum := 0))
  (let ((blen (##u8vector-length buf)))
    (cond
      ((or (fx< pos 0) (fx< end 0) (fx> end blen) (fx> pos end)) #f)
      ((fx> depth +gguf-max-array-depth+) #f)
      ((fx= vtype 8)
       (and (<= (+ pos 8) end)
            (let ((np (+ pos 8 (u8-ref-u64-le buf pos))))
              (and (<= np end) np))))
      ((fx= vtype 9)
       (and (<= (+ pos 12) end)
            (let* ((et  (u8-ref-u32-le buf pos))
                   (cnt (u8-ref-u64-le buf (+ pos 4)))
                   (p0  (+ pos 12))
                   (ssz (gguf-scalar-bytes et)))
              (cond
                ((fx> ssz 0)
                 (let ((np (+ p0 (* cnt ssz))))
                   (and (<= np end) np)))
                ((or (fx= et 8) (fx= et 9))
                 (let lp ((i 0) (p p0))
                   (if (>= i cnt) p
                     (let ((np (gguf-skip-value buf end p et (fx+ depth 1))))
                       (and np (lp (+ i 1) np))))))
                (else #f)))))
      (else
       (let ((ssz (gguf-scalar-bytes vtype)))
         (and (fx> ssz 0) (<= (+ pos ssz) end) (+ pos ssz)))))))

(def (gguf-read-string (buf : :u8vector) (end : :fixnum) (pos : :fixnum))
  (let ((blen (##u8vector-length buf)))
    (if (or (fx< pos 0) (fx< end 0) (fx> end blen) (> (+ pos 8) end))
      (values #f #f)
      (let* ((sl (u8-ref-u64-le buf pos))
             (s0 (+ pos 8))
             (s1 (+ s0 sl)))
        (if (> s1 end)
          (values #f #f)
          (values (utf8-decode-slice buf s0 s1) s1))))))

;; Walk up to `kv-count` GGUF metadata entries starting at byte 24, invoking
;; `(on-kv key vtype val-pos end)` on each entry. Returns `(values complete? final-pos)`.
(def (gguf-scan-kv! (buf : :u8vector) (end : :fixnum) (kv-count : :integer) on-kv)
  (let ((blen (##u8vector-length buf)))
    (if (or (fx< end 24) (fx> end blen) (< kv-count 0))
      (values #f 24)
      (let lp ((i 0) (pos 24))
        (cond
          ((>= i kv-count) (values #t pos))
          ((> (+ pos 8) end) (values #f pos))
          (else
           (let-values (((key p1) (gguf-read-string buf end pos)))
             (if (or (not key) (> (+ p1 4) end))
               (values #f pos)
               (let* ((vtype (u8-ref-u32-le buf p1))
                      (vpos  (+ p1 4))
                      (np    (gguf-skip-value buf end vpos vtype 0)))
                 (if (not np)
                   (values #f pos)
                   (if (eq? (on-kv key vtype vpos end) #f)
                     (values #f np)
                     (lp (+ i 1) np))))))))))))

(def (gguf-control-token-bytes? (buf : :u8vector) (src : :fixnum) (len : :fixnum)) => :boolean
  (and (fx>= src 0)
       (fx>= len 3)
       (fx<= (fx+ src len) (##u8vector-length buf))
       (or (and (fx>= len 4)
                (fx= (##u8vector-ref buf src) 60)
                (fx= (##u8vector-ref buf (fx+ src 1)) 124)
                (fx= (##u8vector-ref buf (fx+ src (fx- len 2))) 124)
                (fx= (##u8vector-ref buf (fx+ src (fx- len 1))) 62))
           (and (fx<= len 7)
                (or (fx= (##u8vector-ref buf src) 60) (fx= (##u8vector-ref buf src) 91))
                (and (member (utf8-decode-slice buf src (fx+ src len))
                             '("<s>" "</s>" "[INST]" "[/INST]" "[BOS]" "[EOS]"))
                     #t)))))

;;; ============================================================================
;;; 6. IEEE-754 Float Parity & String Helpers
;;; ============================================================================

(def (f32-bit-equal? (a : :f32vector) (b : :f32vector) (n #f)) => :boolean
  (let ((la (f32vector-length a))
        (lb (f32vector-length b)))
    (if (and n (or (not (fixnum? n)) (fx< n 0) (fx> n la) (fx> n lb)))
      #f
      (let ((lim (or n (min la lb))))
        (let lp ((i 0))
          (cond
            ((fx>= i lim) #t)
            ((= (##flonum->ieee754-32 (f32vector-ref a i))
                (##flonum->ieee754-32 (f32vector-ref b i)))
             (lp (fx+ i 1)))
            (else #f)))))))

(def (f32-within-tol? (a : :f32vector) (b : :f32vector) tol (n #f)) => :boolean
  (let ((la (f32vector-length a))
        (lb (f32vector-length b))
        (t  (exact->inexact tol)))
    (if (or (not (finite? t)) (fl< t 0.0)
            (and n (or (not (fixnum? n)) (fx< n 0) (fx> n la) (fx> n lb))))
      #f
      (let ((lim (or n (min la lb))))
        (let lp ((i 0))
          (cond
            ((fx>= i lim) #t)
            ((let ((va (f32vector-ref a i)) (vb (f32vector-ref b i)))
               (and (finite? va) (finite? vb) (fl<= (flabs (fl- va vb)) t)))
             (lp (fx+ i 1)))
            (else #f)))))))

(def (str-trim (s : :string)) => :string
  (let* ((n (string-length s))
         (a (let lp ((i 0)) (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (b (let lp ((i n)) (if (and (fx> i a) (char-whitespace? (string-ref s (fx- i 1)))) (lp (fx- i 1)) i))))
    (substring s a b)))

(def (str-strip-cr (s : :string)) => :string
  (let ((n (string-length s)))
    (if (and (fx> n 0) (char=? (string-ref s (fx- n 1)) #\return))
      (substring s 0 (fx- n 1))
      s)))

;; Gerbil 0.19 optimizer annotates `string-contains` as `=> :boolean` even though
;; it returns a fixnum match index or `#f`; indirecting through a `:t` binding
;; preserves native speed while allowing index arithmetic and `substring` calls.
(def %string-contains-exact string-contains)

(def (str-find-sub (hay : :string) (needle : :string) (start : :fixnum := 0))
  (%string-contains-exact hay needle start))

(def (str-prefix? (pfx : :string) (s : :string)) => :boolean
  (if (and (fx<= (string-length pfx) (string-length s)) (string-prefix? pfx s)) #t #f))

(def (str-suffix? (sfx : :string) (s : :string)) => :boolean
  (if (and (fx<= (string-length sfx) (string-length s)) (string-suffix? sfx s)) #t #f))

(def (f32vector-copy (src : :f32vector)) => :f32vector
  (subf32vector src 0 (f32vector-length src)))

(def (u8vector-copy (src : :u8vector)) => :u8vector
  (subu8vector src 0 (u8vector-length src)))

;;; ============================================================================
;;; 7. Admitted POO Prototype Hierarchy (`Std.Ops`)
;;; ============================================================================

(.def (BinaryCursorOps. @ AlgorithmEngineBase.)
  feature-name:        'binary-cursor-ops
  implementation-name: 'stdlib-le-binary-cursor-ops
  engine-id:           'binary-cursor-ops
  role:                'std-ops-binary-cursor
  .read-u16:           u8-ref-u16-le
  .read-u32:           u8-ref-u32-le
  .read-u64:           u8-ref-u64-le
  .read-f32:           u8-ref-f32-le
  .skip:               (lambda (_buf _end pos n) (+ pos n))
  put-u16!:            u8-put-u16-le!
  put-u32!:            u8-put-u32-le!
  put-u64!:            u8-put-u64-le!
  put-f32!:            u8-put-f32-le!
  blit-f32-to-u8!:     f32vector-blit-to-u8-le!
  blit-u8-to-f32!:     u8-le-blit-to-f32vector!
  read-cstr:           u8-read-cstr
  read-file:           read-file-u8-all
  read-head:           read-file-u8-prefix)

(.def (BigEndianCursorOps. @ BinaryCursorOps.)
  implementation-name: 'stdlib-be-binary-cursor-ops
  engine-id:           'big-endian-cursor-ops
  .read-u16:           u8-ref-u16-be
  .read-u32:           u8-ref-u32-be
  .read-u64:           u8-ref-u64-be
  put-u16!:            u8-put-u16-be!
  put-u32!:            u8-put-u32-be!
  put-u64!:            u8-put-u64-be!)

(.def (GgufCursorOps. @ BinaryCursorOps.)
  implementation-name: 'gguf-kv-binary-cursor-ops
  engine-id:           'gguf-cursor-ops
  magic:               +gguf-magic+
  .skip:               gguf-skip-value
  header-valid?:       gguf-header-valid?
  read-header:         gguf-read-header
  scalar-bytes:        gguf-scalar-bytes
  read-string:         gguf-read-string
  scan-kv!:            gguf-scan-kv!
  control-bytes?:      gguf-control-token-bytes?)

;; Unified 256-byte blind GPU dispatch-tape record encoders matching
;; `csrc/include/kont_gpu_dispatch.h` (`sizeof(kont_gpu_dispatch_t) == 256`)
;; for all 5 GPU actuator slots (`metal`, `cuda`, `ascend`, `rocm`, `vulkan`).
;; `bufs`: list of `(slot buf-id [byte-off])`;
;; `imms`: list of `(slot u8vector-or-u32-int)`.
(def (%ensure-tape-record-bounds! (tape : :u8vector) (rec-idx : :fixnum)) => :fixnum
  (let ((blen (##u8vector-length tape)))
    (when (or (fx< rec-idx 0)
              (fx> (fx* (fx+ rec-idx 1) +gpu-dispatch-record-bytes+) blen))
      (error "binary-cursor: GPU dispatch tape record out of bounds" rec-idx blen))
    (fx* rec-idx +gpu-dispatch-record-bytes+)))

(def (pack-gpu-dispatch-256b! (tape : :u8vector) (rec-idx : :fixnum)
                              (kind : :fixnum) (pso-id : :fixnum)
                              (gx : :fixnum) (gy : :fixnum) (gz : :fixnum)
                              (bx : :fixnum) (by : :fixnum) (bz : :fixnum)
                              (bufs : :list) (imms : :list)
                              (indir-buf : :fixnum := 0) (indir-off : :fixnum := 0))
  (let ((base (%ensure-tape-record-bounds! tape rec-idx)))
    (when (or (fx< kind 0) (fx< gx 0) (fx< gy 0) (fx< gz 0)
              (fx< bx 0) (fx< by 0) (fx< bz 0))
      (error "binary-cursor: negative GPU dispatch grid/block/kind" kind gx gy gz bx by bz))
    (let clr ((i 0))
      (when (fx< i +gpu-dispatch-record-bytes+)
        (##u8vector-set! tape (fx+ base i) 0)
        (clr (fx+ i 1))))
    (u8-put-u32-le! tape (fx+ base 0)  kind)
    (u8-put-u32-le! tape (fx+ base 4)  pso-id)
    (u8-put-u32-le! tape (fx+ base 8)  gx)
    (u8-put-u32-le! tape (fx+ base 12) gy)
    (u8-put-u32-le! tape (fx+ base 16) gz)
    (u8-put-u32-le! tape (fx+ base 20) bx)
    (u8-put-u32-le! tape (fx+ base 24) by)
    (u8-put-u32-le! tape (fx+ base 28) bz)
    (when (not (fx= indir-buf 0))
      (u8-put-u32-le! tape (fx+ base 32) indir-buf)
      (u8-put-u32-le! tape (fx+ base 36) indir-off))
    (let blp ((bs bufs) (i 0))
      (cond
        ((null? bs)
         (##u8vector-set! tape (fx+ base 40) i))
        ((fx>= i 12)
         (error "binary-cursor: GPU dispatch exceeds 12 buffer bindings" (length bufs)))
        (else
         (let* ((b (car bs))
                (bo (if (pair? (cddr b)) (caddr b) 0)))
           (u8-put-u32-le! tape (fx+ base 44 (fx* i 4)) (cadr b))
           (u8-put-u32-le! tape (fx+ base 92 (fx* i 4)) bo)
           (##u8vector-set! tape (fx+ base 140 i) (car b))
           (blp (cdr bs) (fx+ i 1))))))
    (let ilp ((is imms) (i 0) (ioff 0))
      (cond
        ((null? is)
         (##u8vector-set! tape (fx+ base 41) i))
        ((fx>= i 8)
         (error "binary-cursor: GPU dispatch exceeds 8 immediate bindings" (length imms)))
        (else
         (let* ((im   (car is))
                (slot (car im))
                (val  (cadr im)))
           (cond
             ((u8vector? val)
              (let ((blen (##u8vector-length val)))
                (when (fx> (fx+ ioff blen) 64)
                  (error "binary-cursor: GPU dispatch immediate payload exceeds 64 bytes" ioff blen))
                (##u8vector-set! tape (fx+ base 152 i) slot)
                (##u8vector-set! tape (fx+ base 160 i) ioff)
                (##u8vector-set! tape (fx+ base 168 i) blen)
                (subu8vector-move! val 0 blen tape (fx+ base 176 ioff))
                (ilp (cdr is) (fx+ i 1) (fx+ ioff blen))))
             (else
              (when (fx> (fx+ ioff 4) 64)
                (error "binary-cursor: GPU dispatch immediate payload exceeds 64 bytes" ioff 4))
              (##u8vector-set! tape (fx+ base 152 i) slot)
              (##u8vector-set! tape (fx+ base 160 i) ioff)
              (##u8vector-set! tape (fx+ base 168 i) 4)
              (u8-put-u32-le! tape (fx+ base 176 ioff) val)
              (ilp (cdr is) (fx+ i 1) (fx+ ioff 4)))))))))
  (void))

(def (pack-gpu-blit-copy-256b! (tape : :u8vector) (rec-idx : :fixnum)
                               src-h dst-h (sz 0) (src-off 0) (dst-off 0))
  (let ((base (%ensure-tape-record-bounds! tape rec-idx)))
    (when (or (< sz 0) (< src-off 0) (< dst-off 0))
      (error "binary-cursor: negative GPU blit-copy size or offset" sz src-off dst-off))
    (let clr ((i 0))
      (when (fx< i +gpu-dispatch-record-bytes+)
        (##u8vector-set! tape (fx+ base i) 0)
        (clr (fx+ i 1))))
    (u8-put-u32-le! tape base 3)
    (u8-put-u32-le! tape (fx+ base 8) sz)
    (##u8vector-set! tape (fx+ base 40) 2)
    (u8-put-u32-le! tape (fx+ base 44) src-h)
    (u8-put-u32-le! tape (fx+ base 48) dst-h)
    (u8-put-u32-le! tape (fx+ base 92) src-off)
    (u8-put-u32-le! tape (fx+ base 96) dst-off))
  (void))

(def (pack-gpu-blit-zero-256b! (tape : :u8vector) (rec-idx : :fixnum)
                               dst-h (sz 0) (dst-off 0))
  (let ((base (%ensure-tape-record-bounds! tape rec-idx)))
    (when (or (< sz 0) (< dst-off 0))
      (error "binary-cursor: negative GPU blit-zero size or offset" sz dst-off))
    (let clr ((i 0))
      (when (fx< i +gpu-dispatch-record-bytes+)
        (##u8vector-set! tape (fx+ base i) 0)
        (clr (fx+ i 1))))
    (u8-put-u32-le! tape base 4)
    (u8-put-u32-le! tape (fx+ base 8) sz)
    (##u8vector-set! tape (fx+ base 40) 1)
    (u8-put-u32-le! tape (fx+ base 44) dst-h)
    (u8-put-u32-le! tape (fx+ base 92) dst-off))
  (void))

(def (pack-gpu-barrier-256b! (tape : :u8vector) (rec-idx : :fixnum))
  (let ((base (%ensure-tape-record-bounds! tape rec-idx)))
    (let clr ((i 0))
      (when (fx< i +gpu-dispatch-record-bytes+)
        (##u8vector-set! tape (fx+ base i) 0)
        (clr (fx+ i 1))))
    (u8-put-u32-le! tape base +gpu-disp-barrier+)
    (##u8vector-set! tape (fx+ base 42) +gpu-flag-concurrent+))
  (void))

(def (tape-record-set-concurrent! (tape : :u8vector) (rec-idx : :fixnum) (on? : :boolean := #t))
  (let* ((base (%ensure-tape-record-bounds! tape rec-idx))
         (cur  (##u8vector-ref tape (fx+ base 42))))
    (##u8vector-set! tape (fx+ base 42)
      (if on?
        (fxior cur +gpu-flag-concurrent+)
        (fxand cur (fxnot +gpu-flag-concurrent+)))))
  (void))

(def (tape-record-set-dynamic-smem! (tape : :u8vector) (rec-idx : :fixnum) (smem-bytes : :fixnum))
  (when (fx< smem-bytes 0)
    (error "binary-cursor: negative dynamic shared-memory size" smem-bytes))
  (let ((base (%ensure-tape-record-bounds! tape rec-idx)))
    (u8-put-u32-le! tape (fx+ base 240) smem-bytes))
  (void))

(def (tape-record-set-graph-mode! (tape : :u8vector) (rec-idx : :fixnum)
                                  (graph-flags : :fixnum) (graph-slot : :fixnum))
  (when (or (fx< graph-slot 0) (fx>= graph-slot 16))
    (error "binary-cursor: graph slot out of range [0..15]" graph-slot))
  (let* ((base (%ensure-tape-record-bounds! tape rec-idx))
         (cur  (##u8vector-ref tape (fx+ base 42)))
         (mask (fxior +gpu-flag-graph-capture+
                      (fxior +gpu-flag-graph-replay+ +gpu-flag-graph-destroy+))))
    (##u8vector-set! tape (fx+ base 42)
      (fxior (fxand cur (fxnot mask)) (fxand graph-flags mask)))
    (u8-put-u32-le! tape (fx+ base 244) graph-slot))
  (void))

(.def (FloatParityOps. @ BinaryCursorOps.)
  implementation-name: 'ieee754-float-parity-ops
  engine-id:           'float-parity-ops
  .equal?:             f32-bit-equal?
  within-tol?:         f32-within-tol?
  hash-f32:            fnv64-f32vector)

(.def (GpuTapeOps. @ BinaryCursorOps.)
  implementation-name: 'blind-gpu-dispatch-tape-ops
  engine-id:           'gpu-tape-ops
  record-bytes:        +gpu-dispatch-record-bytes+
  .pack-dispatch!:     pack-gpu-dispatch-256b!
  pack-blit-copy!:     pack-gpu-blit-copy-256b!
  pack-blit-zero!:     pack-gpu-blit-zero-256b!)
