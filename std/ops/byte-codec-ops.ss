;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Zero-FFI Byte, UTF-8, Hex, GPT-2 Byte-Level, Still-Object Index &
;;; O(N log N) Min-Heap BPE Merge Primitives (`std/ops/byte-codec-ops.ss`, ADR-0204).
;;;
;;; Built strictly over Gerbil stdlib (`:std/encoding/utf8`, `:std/encoding/hex`)
;;; and POO + MOP prototype/generic derivation (`:clan/poo/object`, `:clan/poo/mop`)
;;; so optimizations landed in `Std.Ops` automatically benefit `std/algorithms/`,
;;; `runtime/inference-engine/`, and `server/idwr-mesh/` with zero code duplication.

(import (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defgeneric)
        (only-in :std/encoding/utf8
                 utf8-encode utf8-decode utf8-decoded-length
                 utf8-error? UTF8Error-offset)
        (only-in :std/encoding/hex
                 hex-encode hex-decode hex-decode-byte hex-decode-nibble)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.))

(export
  ;; Re-exported Gerbil stdlib Hex & UTF-8 codecs
  hex-encode hex-decode hex-decode-byte hex-decode-nibble
  utf8-encode utf8-decode utf8-decoded-length utf8-error? UTF8Error-offset
  ;; MOP receiver generics
  codec-encode codec-decode codec-hash
  ;; POO prototype hierarchy (admitted into `Std.Ops`)
  ByteCodecOps. Utf8CodecOps. HexCodecOps. ByteLevelCodecOps. StillIndexOps. BinaryMinHeapOps.
  ;; UTF-8 & Hex helpers (delegated to `:std/encoding/{utf8,hex}`)
  utf8-complete-prefix-len
  utf8-decode-slice
  utf8-step-codepoint
  byte->spm-hex-u8
  ;; Single-source GPT-2 Byte-Level codec tables
  *gpt2-byte->utf8*
  *gpt2-cp->byte*
  decode-byte-level-into!
  decode-byte-level-string
  ;; Still-object byte-slice search, FNV-32 & open-addressed hash tables
  +still-hash-empty+
  next-pow2
  u8-slice=?
  u8-find-sub
  u8-find-byte
  fnv32-u8-slice
  fnv32-u8-pair
  hash-u32-pair
  still-vocab-put!
  still-vocab-get
  still-vocab-get-pair
  still-merge-put!
  still-merge-get
  ;; Reusable O(N log N) lazy-versioned binary min-heap & small-chunk BPE merger
  bpe-merge-small!
  bpe-merge-nodes-heap!)

(def +still-hash-empty+ #xffffffff)

;;; ============================================================================
;;; 1. MOP Receiver Generics & Concise Syntax Helpers
;;; ============================================================================

(.defgeneric (codec-encode self input) slot: .encode)
(.defgeneric (codec-decode self input) slot: .decode)
(.defgeneric (codec-hash self bv off len) slot: .hash)

(defrules %fnv32-step ()
  ((_ h byte) (fxand (fx* (fxxor h byte) 16777619) #xffffffff)))

(defrules %utf8-catch-offset ()
  ((_ thunk)
   (with-catch (lambda (e) (if (utf8-error? e) (UTF8Error-offset e) (raise e)))
               (lambda () thunk #f))))

(def (next-pow2 (n : :fixnum) (cap : :fixnum))
  (let lp ((p 1024))
    (if (or (fx>= p n) (fx>= p cap)) (min p cap) (lp (fxarithmetic-shift-left p 1)))))

;;; ============================================================================
;;; 2. UTF-8 & Hex Codecs (Delegated Directly to `:std/encoding/{utf8,hex}`)
;;; ============================================================================

;; Check whether `u8[off..len)` (1..3 bytes) is a valid truncated UTF-8 scalar prefix
;; by padding 1..3 continuation bytes and delegating RFC 3629 checks to `:std/encoding/utf8`.
(def (%utf8-truncated-tail? (u8 : :u8vector) (off : :fixnum) (len : :fixnum)) => :boolean
  (let ((rem (fx- len off)))
    (and (fx> rem 0) (fx< rem 4)
         (let* ((b0 (##u8vector-ref u8 off))
                (pad1 (cond ((fx= b0 #xE0) #xA0) ((fx= b0 #xF0) #x90) ((fx= b0 #xF4) #x80) (else #x9F)))
                (buf (make-u8vector 4 #x80)))
           (subu8vector-move! u8 off len buf 0)
           (when (fx= rem 1) (##u8vector-set! buf 1 pad1))
           (let try ((d 1))
             (and (fx<= (fx+ rem d) 4)
                  (or (not (%utf8-catch-offset (utf8-decoded-length buf 0 (fx+ rem d))))
                      (try (fx+ d 1)))))))))

(def (utf8-complete-prefix-len (u8 : :u8vector) (len : :fixnum))
  (let lp ((pos 0))
    (if (fx>= pos len) len
      (let ((bad (%utf8-catch-offset (utf8-decoded-length u8 pos len))))
        (cond
          ((not bad) len)
          ((%utf8-truncated-tail? u8 bad len) bad)
          (else (lp (fx+ bad 1))))))))

(def (utf8-decode-slice (u8 : :u8vector) (start : :fixnum) (end : :fixnum)) => :string
  (if (fx>= start end) ""
    (with-catch
      (lambda (e)
        (if (not (utf8-error? e)) (raise e)
          (let ((out (open-output-string)))
            (let lp ((p start))
              (when (fx< p end)
                (let ((bad (%utf8-catch-offset (display (utf8-decode u8 p end) out))))
                  (when bad
                    (when (fx> bad p) (display (utf8-decode u8 p bad) out))
                    (write-char #\xFFFD out)
                    (lp (fx+ bad 1))))))
            (get-output-string out))))
      (lambda () (utf8-decode u8 start end)))))

;; Decode one UTF-8 scalar from `u8[pos..end)`; returns `(values cp consumed)`.
(def (utf8-step-codepoint (u8 : :u8vector) (pos : :fixnum) (end : :fixnum))
  (if (fx>= pos end) (values 0 0)
    (let ((b0 (##u8vector-ref u8 pos)))
      (if (fx< b0 #x80)
        (values b0 1)
        (let ((w (cond ((fx< b0 #xC2) 1) ((fx< b0 #xE0) 2) ((fx< b0 #xF0) 3) ((fx<= b0 #xF4) 4) (else 1))))
          (if (and (fx> w 1) (fx<= (fx+ pos w) end)
                   (not (%utf8-catch-offset (utf8-decoded-length u8 pos (fx+ pos w)))))
            (values (char->integer (string-ref (utf8-decode u8 pos (fx+ pos w)) 0)) w)
            (values b0 1)))))))

;; 256-entry precomputed `<0xNN>` SentencePiece fallback tags via `:std/encoding/hex`.
(def *spm-hex-tags*
  (let ((v (make-vector 256 #f)))
    (do ((b 0 (fx+ b 1))) ((fx= b 256) v)
      (vector-set! v b (utf8-encode (string-append "<0x" (string-upcase (hex-encode (u8vector b))) ">"))))))

(def (byte->spm-hex-u8 (b : :fixnum)) => :u8vector
  (##vector-ref *spm-hex-tags* (fxand b #xFF)))

;;; ============================================================================
;;; 3. Single-Source GPT-2 Byte-Level Codec Tables
;;; ============================================================================

(def *gpt2-byte->utf8* (make-vector 256 #f))
(def *gpt2-cp->byte*   (make-s16vector 512 -1))

(let ((extra 256))
  (do ((b 0 (fx+ b 1))) ((fx= b 256))
    (let* ((direct? (or (and (fx>= b 33) (fx<= b 126))
                        (and (fx>= b 161) (fx<= b 172))
                        (and (fx>= b 174) (fx<= b 255))))
           (cp (if direct? b (let ((e extra)) (set! extra (fx+ extra 1)) e))))
      (s16vector-set! *gpt2-cp->byte* cp b)
      (vector-set! *gpt2-byte->utf8* b (utf8-encode (string (integer->char cp)))))))

(def (decode-byte-level-into! (src : :u8vector) (off : :fixnum) (len : :fixnum)
                              (dst : :u8vector) (doff : :fixnum))
  (let ((end (fx+ off len)))
    (let lp ((p off) (w doff))
      (if (fx>= p end) (fx- w doff)
        (let-values (((cp adv) (utf8-step-codepoint src p end)))
          (let ((mb (and (fx< cp 512) (##s16vector-ref *gpt2-cp->byte* cp))))
            (if (and mb (fx>= mb 0))
              (begin (##u8vector-set! dst w mb) (lp (fx+ p adv) (fx+ w 1)))
              (begin (subu8vector-move! src p (fx+ p adv) dst w)
                     (lp (fx+ p adv) (fx+ w adv))))))))))

(def (decode-byte-level-string (s : :string)) => :string
  (let* ((src (utf8-encode s))
         (n   (##u8vector-length src))
         (dst (make-u8vector n 0))
         (dn  (decode-byte-level-into! src 0 n dst 0)))
    (utf8-decode-slice dst 0 dn)))

;;; ============================================================================
;;; 4. Still-Object Byte-Slice Search, FNV-32 & Open-Addressed Hash Tables
;;; ============================================================================

(def (u8-slice=? (a : :u8vector) (ao : :fixnum) (b : :u8vector) (bo : :fixnum) (len : :fixnum)) => :boolean
  (let lp ((k 0))
    (cond ((fx>= k len) #t)
          ((fx= (##u8vector-ref a (fx+ ao k)) (##u8vector-ref b (fx+ bo k))) (lp (fx+ k 1)))
          (else #f))))

(def (u8-find-byte (buf : :u8vector) (start : :fixnum) (end : :fixnum) (b : :fixnum))
  (let lp ((i start))
    (cond ((fx>= i end) #f)
          ((fx= (##u8vector-ref buf i) b) i)
          (else (lp (fx+ i 1))))))

(def (u8-find-sub (buf : :u8vector) (start : :fixnum) (end : :fixnum) (pat : :u8vector))
  (let ((plen (##u8vector-length pat)))
    (if (or (fx= plen 0) (fx> (fx+ start plen) end)) #f
      (let ((lim (fx- end plen)) (p0 (##u8vector-ref pat 0)))
        (let lp ((i start))
          (cond ((fx> i lim) #f)
                ((and (fx= (##u8vector-ref buf i) p0) (u8-slice=? buf i pat 0 plen)) i)
                (else (lp (fx+ i 1)))))))))

(def (fnv32-u8-slice (u8 : :u8vector) (off : :fixnum) (len : :fixnum)) => :fixnum
  (let ((end (fx+ off len)))
    (let lp ((i off) (h #x811c9dc5))
      (if (fx>= i end) (if (fx= h 0) 1 h)
        (lp (fx+ i 1) (%fnv32-step h (##u8vector-ref u8 i)))))))

(def (fnv32-u8-pair (u8 : :u8vector) (ao : :fixnum) (al : :fixnum) (bo : :fixnum) (bl : :fixnum)) => :fixnum
  (let ((ae (fx+ ao al)) (be (fx+ bo bl)))
    (let lp1 ((i ao) (h #x811c9dc5))
      (if (fx< i ae)
        (lp1 (fx+ i 1) (%fnv32-step h (##u8vector-ref u8 i)))
        (let lp2 ((j bo) (h2 h))
          (if (fx< j be)
            (lp2 (fx+ j 1) (%fnv32-step h2 (##u8vector-ref u8 j)))
            (if (fx= h2 0) 1 h2)))))))

(def (hash-u32-pair (a : :fixnum) (b : :fixnum)) => :fixnum
  (let* ((h1 (%fnv32-step (%fnv32-step #x811c9dc5 a) b))
         (h2 (fxxor h1 (fxarithmetic-shift-right h1 16))))
    (fxand (fx* h2 #x45d9f3b) #xffffffff)))

(def (still-vocab-put! ht mask raw offs lens id off len (overwrite? #t))
  (let lp ((idx (fxand (fnv32-u8-slice raw off len) mask)) (p 0))
    (when (fx<= p mask)
      (let ((cur (##u32vector-ref ht idx)))
        (cond
          ((fx= cur +still-hash-empty+) (##u32vector-set! ht idx id))
          ((and (fx= (##u16vector-ref lens cur) len)
                (u8-slice=? raw (##u32vector-ref offs cur) raw off len))
           (when overwrite? (##u32vector-set! ht idx id)))
          (else (lp (fxand (fx+ idx 1) mask) (fx+ p 1))))))))

(def (still-vocab-get ht mask raw offs lens buf off len)
  (let lp ((idx (fxand (fnv32-u8-slice buf off len) mask)) (p 0))
    (if (fx> p mask) -1
      (let ((cur (##u32vector-ref ht idx)))
        (cond
          ((fx= cur +still-hash-empty+) -1)
          ((and (fx= (##u16vector-ref lens cur) len)
                (u8-slice=? raw (##u32vector-ref offs cur) buf off len)) cur)
          (else (lp (fxand (fx+ idx 1) mask) (fx+ p 1))))))))

(def (still-vocab-get-pair ht mask raw offs lens buf ao al bo bl)
  (let ((tot (fx+ al bl)))
    (let lp ((idx (fxand (fnv32-u8-pair buf ao al bo bl) mask)) (p 0))
      (if (fx> p mask) -1
        (let ((cur (##u32vector-ref ht idx)))
          (cond
            ((fx= cur +still-hash-empty+) -1)
            ((and (fx= (##u16vector-ref lens cur) tot)
                  (let ((ro (##u32vector-ref offs cur)))
                    (and (u8-slice=? raw ro buf ao al)
                         (u8-slice=? raw (fx+ ro al) buf bo bl)))) cur)
            (else (lp (fxand (fx+ idx 1) mask) (fx+ p 1)))))))))

(def (still-merge-put! ma mb mr mo mask a b r m)
  (let lp ((idx (fxand (hash-u32-pair a b) mask)) (p 0))
    (when (fx<= p mask)
      (let ((cr (##u32vector-ref mr idx)))
        (cond
          ((fx= cr +still-hash-empty+)
           (##u32vector-set! ma idx a) (##u32vector-set! mb idx b)
           (##u32vector-set! mr idx r) (##u32vector-set! mo idx m))
          ((and (fx= (##u32vector-ref ma idx) a) (fx= (##u32vector-ref mb idx) b)) #f)
          (else (lp (fxand (fx+ idx 1) mask) (fx+ p 1))))))))

(def (still-merge-get ma mb mr mo mask a b)
  (let lp ((idx (fxand (hash-u32-pair a b) mask)) (p 0))
    (if (fx> p mask) (values +still-hash-empty+ 0)
      (let ((cr (##u32vector-ref mr idx)))
        (cond
          ((fx= cr +still-hash-empty+) (values +still-hash-empty+ 0))
          ((and (fx= (##u32vector-ref ma idx) a) (fx= (##u32vector-ref mb idx) b))
           (values cr (##u32vector-ref mo idx)))
          (else (lp (fxand (fx+ idx 1) mask) (fx+ p 1))))))))

;;; ============================================================================
;;; 5. Reusable O(N log N) Lazy-Versioned Min-Heap & Small-Chunk BPE Merger
;;; ============================================================================

(def (bpe-merge-small! ma mb mr mo mmask ids n out-s32 out-pos cap)
  (let ((pr (make-u32vector n +still-hash-empty+)) (pm (make-u32vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= (fx+ i 1) n))
      (let-values (((r m) (still-merge-get ma mb mr mo mmask (##s32vector-ref ids i) (##s32vector-ref ids (fx+ i 1)))))
        (##u32vector-set! pr i r) (##u32vector-set! pm i m)))
    (let lp ((cur-n n))
      (let ((np (fx- cur-n 1)))
        (let scan ((i 0) (br +still-hash-empty+) (bp -1))
          (if (fx>= i np)
            (if (or (fx< cur-n 2) (fx< bp 0))
              (let ((em (min cur-n (fx- cap out-pos))))
                (do ((k 0 (fx+ k 1))) ((fx>= k em) em)
                  (##s32vector-set! out-s32 (fx+ out-pos k) (##s32vector-ref ids k))))
              (begin
                (##s32vector-set! ids bp (##u32vector-ref pm bp))
                (do ((j (fx+ bp 1) (fx+ j 1))) ((fx>= (fx+ j 1) cur-n))
                  (##s32vector-set! ids j (##s32vector-ref ids (fx+ j 1))))
                (do ((j (fx+ bp 1) (fx+ j 1))) ((fx>= (fx+ j 1) np))
                  (##u32vector-set! pr j (##u32vector-ref pr (fx+ j 1)))
                  (##u32vector-set! pm j (##u32vector-ref pm (fx+ j 1))))
                (let ((nn (fx- cur-n 1)))
                  (when (fx> bp 0)
                    (let-values (((r m) (still-merge-get ma mb mr mo mmask (##s32vector-ref ids (fx- bp 1)) (##s32vector-ref ids bp))))
                      (##u32vector-set! pr (fx- bp 1) r) (##u32vector-set! pm (fx- bp 1) m)))
                  (when (fx< (fx+ bp 1) nn)
                    (let-values (((r m) (still-merge-get ma mb mr mo mmask (##s32vector-ref ids bp) (##s32vector-ref ids (fx+ bp 1)))))
                      (##u32vector-set! pr bp r) (##u32vector-set! pm bp m)))
                  (lp nn))))
            (let ((r (##u32vector-ref pr i)))
              (if (fx< r br) (scan (fx+ i 1) r i) (scan (fx+ i 1) br bp)))))))))

(def (bpe-merge-nodes-heap! ma mb mr mo mmask ntok nprev nnext nver n out-s32 out-pos cap)
  (cond
    ((or (fx<= n 0) (fx>= out-pos cap)) 0)
    ((fx= n 1) (##s32vector-set! out-s32 out-pos (##s32vector-ref ntok 0)) 1)
    (else
     (##s32vector-set! nnext (fx- n 1) -1)
     (let* ((hcap (fx* 3 (fx- n 1)))
            (hr (make-u32vector hcap 0)) (hp (make-u32vector hcap 0))
            (hrt (make-s32vector hcap 0)) (hvl (make-u32vector hcap 0))
            (hvr (make-u32vector hcap 0)) (hm (make-u32vector hcap 0))
            (hsz 0))
       (defrules set-slot! ()
         ((_ k r p rt vl vr m)
          (begin (##u32vector-set! hr k r) (##u32vector-set! hp k p) (##s32vector-set! hrt k rt)
                 (##u32vector-set! hvl k vl) (##u32vector-set! hvr k vr) (##u32vector-set! hm k m))))
       (defrules copy-slot! ()
         ((_ dst src)
          (set-slot! dst (##u32vector-ref hr src) (##u32vector-ref hp src) (##s32vector-ref hrt src)
                     (##u32vector-ref hvl src) (##u32vector-ref hvr src) (##u32vector-ref hm src))))
       (def (better? r1 p1 r2 p2) (or (fx< r1 r2) (and (fx= r1 r2) (fx< p1 p2))))
       (def (hpush! r pos right vl vr mid)
         (when (fx< hsz hcap)
           (let ((idx hsz))
             (set! hsz (fx+ hsz 1))
             (let up ((k idx))
               (if (fx<= k 0)
                 (set-slot! 0 r pos right vl vr mid)
                 (let ((par (fxarithmetic-shift-right (fx- k 1) 1)))
                   (if (not (better? r pos (##u32vector-ref hr par) (##u32vector-ref hp par)))
                     (set-slot! k r pos right vl vr mid)
                     (begin (copy-slot! k par) (up par)))))))))
       (def (hpop!)
         (let ((pos (##u32vector-ref hp 0)) (right (##s32vector-ref hrt 0))
               (vl (##u32vector-ref hvl 0)) (vr (##u32vector-ref hvr 0)) (mid (##u32vector-ref hm 0))
               (sz (fx- hsz 1)))
           (set! hsz sz)
           (when (fx> sz 0)
             (let ((lr (##u32vector-ref hr sz)) (lp (##u32vector-ref hp sz)) (lrt (##s32vector-ref hrt sz))
                   (lvl (##u32vector-ref hvl sz)) (lvr (##u32vector-ref hvr sz)) (lm (##u32vector-ref hm sz)))
               (let dn ((k 0))
                 (let ((lc (fx+ (fxarithmetic-shift-left k 1) 1)))
                   (if (fx>= lc sz)
                     (set-slot! k lr lp lrt lvl lvr lm)
                     (let* ((rc (fx+ lc 1))
                            (best (if (and (fx< rc sz)
                                           (better? (##u32vector-ref hr rc) (##u32vector-ref hp rc)
                                                    (##u32vector-ref hr lc) (##u32vector-ref hp lc)))
                                    rc lc)))
                       (if (not (better? (##u32vector-ref hr best) (##u32vector-ref hp best) lr lp))
                         (set-slot! k lr lp lrt lvl lvr lm)
                         (begin (copy-slot! k best) (dn best)))))))))
           (values pos right vl vr mid)))
       (do ((i 0 (fx+ i 1))) ((fx>= (fx+ i 1) n))
         (let-values (((r m) (still-merge-get ma mb mr mo mmask (##s32vector-ref ntok i) (##s32vector-ref ntok (fx+ i 1)))))
           (when (not (fx= r +still-hash-empty+)) (hpush! r i (fx+ i 1) 0 0 m))))
       (let loop ()
         (when (fx> hsz 0)
           (let-values (((pos right vl vr mid) (hpop!)))
             (when (and (fx>= right 0) (fx< right n)
                        (fx= (##u32vector-ref nver pos) vl) (fx= (##s32vector-ref nnext pos) right)
                        (fx= (##u32vector-ref nver right) vr))
               (let ((lnb (##s32vector-ref nprev pos)) (rnb (##s32vector-ref nnext right)))
                 (##s32vector-set! ntok pos mid) (##u32vector-set! nver pos (fx+ vl 1))
                 (##s32vector-set! nnext pos rnb) (##u32vector-set! nver right (fx+ vr 1))
                 (##s32vector-set! nprev right -1) (##s32vector-set! nnext right -1)
                 (when (fx>= rnb 0) (##s32vector-set! nprev rnb pos))
                 (when (fx>= lnb 0)
                   (let-values (((r m) (still-merge-get ma mb mr mo mmask (##s32vector-ref ntok lnb) mid)))
                     (when (not (fx= r +still-hash-empty+))
                       (hpush! r lnb pos (##u32vector-ref nver lnb) (##u32vector-ref nver pos) m))))
                 (when (fx>= rnb 0)
                   (let-values (((r m) (still-merge-get ma mb mr mo mmask mid (##s32vector-ref ntok rnb))))
                     (when (not (fx= r +still-hash-empty+))
                       (hpush! r pos rnb (##u32vector-ref nver pos) (##u32vector-ref nver rnb) m)))))))
           (loop)))
       (let emit ((cur 0) (em 0))
         (if (or (fx< cur 0) (fx>= (fx+ out-pos em) cap)) em
           (begin (##s32vector-set! out-s32 (fx+ out-pos em) (##s32vector-ref ntok cur))
                  (emit (##s32vector-ref nnext cur) (fx+ em 1)))))))))

;;; ============================================================================
;;; 6. Admitted POO Prototype Hierarchy (`Std.Ops`)
;;; ============================================================================

(.def (ByteCodecOps. @ AlgorithmEngineBase.)
  feature-name:        'byte-codec-ops
  implementation-name: 'poo-mop-byte-codec-ops
  engine-id:           'byte-codec-ops
  role:                'std-ops-byte-codec
  .encode:             (lambda (x) x)
  .decode:             (lambda (x) x)
  .hash:               fnv32-u8-slice)

(.def (Utf8CodecOps. @ ByteCodecOps.)
  implementation-name: 'stdlib-utf8-codec-ops
  engine-id:           'utf8-codec-ops
  .encode:             utf8-encode
  .decode:             (lambda (bv) (utf8-decode-slice bv 0 (##u8vector-length bv)))
  complete-prefix-len: utf8-complete-prefix-len
  decode-slice:        utf8-decode-slice
  step-codepoint:      utf8-step-codepoint)

(.def (HexCodecOps. @ ByteCodecOps.)
  implementation-name: 'stdlib-hex-codec-ops
  engine-id:           'hex-codec-ops
  .encode:             hex-encode
  .decode:             hex-decode
  spm-hex-tag:         byte->spm-hex-u8)

(.def (ByteLevelCodecOps. @ ByteCodecOps.)
  implementation-name: 'gpt2-byte-level-codec-ops
  engine-id:           'byte-level-codec-ops
  .decode:             decode-byte-level-string
  decode-into!:        decode-byte-level-into!)

(.def (StillIndexOps. @ ByteCodecOps.)
  implementation-name: 'still-u32-open-hash-index-ops
  engine-id:           'still-index-ops
  slice=?:             u8-slice=?
  find-sub:            u8-find-sub
  find-byte:           u8-find-byte
  vocab-put!:          still-vocab-put!
  vocab-get:           still-vocab-get
  vocab-pair:          still-vocab-get-pair
  merge-put!:          still-merge-put!
  merge-get:           still-merge-get)

(.def (BinaryMinHeapOps. @ ByteCodecOps.)
  implementation-name: 'lazy-versioned-binary-min-heap-bpe-ops
  engine-id:           'binary-min-heap-ops
  merge-small!:        bpe-merge-small!
  merge-heap!:         bpe-merge-nodes-heap!)
