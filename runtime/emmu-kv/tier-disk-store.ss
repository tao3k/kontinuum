;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Tier-3 Content-Addressed Persistent NVMe/Disk KV Prefix Store
;;; (`runtime/emmu-kv/tier-disk-store.ss`, ADR-0191).
;;;
;;; Zero FFI imports! Replaces `csrc/core/arena_disk.c` & `arena_disk_index.h`:
;;;   - Uses Gerbil stdlib `:std/crypto/digest` (`sha256`) for content keys & integrity.
;;;   - Exact 64B header (`"KSLAB001"` / `"KSSM0001"` + LE32 metadata + 32B SHA-256).
;;;   - Atomic `.tmp.<pid>.<seq>` write + `rename-file` + startup stale `.tmp.*` sweep.
;;;   - Bounded LRU capacity eviction & fail-closed SHA-256 digest verification on load.

(import :std/crypto/digest
        :std/sync/threads
        :tao3k/kontinuum/runtime/emmu-kv/emmu-slab-arena)

(export (struct-out emmu-disk-store)
        emmu-disk-store-create
        emmu-disk-store-destroy!
        emmu-disk-store-put-seq-prefix!
        emmu-disk-store-load-prefix!
        emmu-disk-store-derive-chain-keys!
        emmu-disk-store-put-block-keyed!
        emmu-disk-store-load-block-keyed!
        emmu-disk-store-used-bytes
        emmu-disk-store-max-bytes
        emmu-disk-store-entry-count
        emmu-disk-store-put-blocks
        emmu-disk-store-hit-blocks
        emmu-disk-store-miss-lookups
        emmu-disk-store-dedup-skips
        emmu-disk-store-evictions
        emmu-disk-store-corrupt-rejects)

(def (%hex-encode (u8 : :u8vector))
  (let* ((hex "0123456789abcdef")
         (n (u8vector-length u8))
         (out (make-string (fx* n 2))))
    (let lp ((i 0))
      (if (fx>= i n) out
          (let ((b (u8vector-ref u8 i)))
            (string-set! out (fx* i 2) (string-ref hex (fxarithmetic-shift-right b 4)))
            (string-set! out (fx+ (fx* i 2) 1) (string-ref hex (fxand b 15)))
            (lp (fx+ i 1)))))))

(def +kslab-magic+ (string->bytes "KSLAB001"))
(def +kssm-magic+  (string->bytes "KSSM0001"))
(def +hdr-bytes+   64)

(defstruct disk-entry
  ((key-hex    : :string)
   (file-bytes : :fixnum)
   (lru-tick   : :fixnum))
  final: #t)

(defstruct emmu-disk-store
  ((dir               : :string)
   (max-bytes-f       : :fixnum)
   (n-layers-f        : :fixnum)
   (n-kv-heads-f      : :fixnum)
   (head-dim-f        : :fixnum)
   (tokens-per-block  : :fixnum)
   (dtype-f           : :fixnum)
   (mu                : :t)
   (index             : :t)       ;; hash-table: key-hex -> disk-entry
   (used-bytes-f      : :fixnum)
   (lru-clock         : :fixnum)
   (tmp-seq           : :fixnum)
   (put-blocks-f      : :fixnum)
   (hit-blocks-f      : :fixnum)
   (miss-lookups-f    : :fixnum)
   (dedup-skips-f     : :fixnum)
   (evictions-f       : :fixnum)
   (corrupt-rejects-f : :fixnum)
   (closed?           : :boolean))
  final: #t)

(def (%put-le32! (u8 : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8 off       (fxand v #xFF))
  (u8vector-set! u8 (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u8 (fx+ off 2) (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u8 (fx+ off 3) (fxand (fxarithmetic-shift-right v 24) #xFF)))

(def (%get-le32 (u8 : :u8vector) (off : :fixnum))
  (bitwise-ior
   (u8vector-ref u8 off)
   (arithmetic-shift (u8vector-ref u8 (fx+ off 1)) 8)
   (arithmetic-shift (u8vector-ref u8 (fx+ off 2)) 16)
   (arithmetic-shift (u8vector-ref u8 (fx+ off 3)) 24)))

(def (%u8-eq? (a : :u8vector) (aoff : :fixnum) (b : :u8vector) (boff : :fixnum) (len : :fixnum))
  (let lp ((i 0))
    (cond ((fx>= i len) #t)
          ((fx= (u8vector-ref a (fx+ aoff i)) (u8vector-ref b (fx+ boff i))) (lp (fx+ i 1)))
          (else #f))))

(def (%read-file-u8 (path : :string))
  (with-catch
   (lambda (_) #f)
   (lambda ()
     (call-with-input-file [path: path]
       (lambda (p)
         (let* ((sz (file-info-size (file-info path #t)))
                (buf (make-u8vector sz 0))
                (n (read-subu8vector buf 0 sz p)))
           (if (fx= n sz) buf #f)))))))

(def (%write-atomic-u8! (st : emmu-disk-store) (final-path : :string) (hdr : :u8vector) (payload : :u8vector))
  (with-catch
   (lambda (_) #f)
   (lambda ()
     (let* ((seq (emmu-disk-store-tmp-seq st))
            (_ (set! (emmu-disk-store-tmp-seq st) (fx+ seq 1)))
            (tmp (string-append (emmu-disk-store-dir st) "/.tmp."
                                (number->string (##os-getpid)) "." (number->string seq))))
       (call-with-output-file [path: tmp create: 'maybe truncate: #t]
         (lambda (p)
           (write-subu8vector hdr 0 (u8vector-length hdr) p)
           (write-subu8vector payload 0 (u8vector-length payload) p)
           (force-output p)))
       (rename-file tmp final-path)
       #t))))

(def (%entry-path (st : emmu-disk-store) (khex : :string))
  (string-append (emmu-disk-store-dir st) "/" khex ".kslab"))

(def (%tok-ref toks (i : :fixnum))
  (cond ((u32vector? toks) (u32vector-ref toks i))
        ((s32vector? toks) (s32vector-ref toks i))
        (else (vector-ref toks i))))

(def (%chain-key-u8 (prev-key-32 : :u8vector) model-fp toks
                    (start-tok : :fixnum) (n-toks : :fixnum) (blk-idx : :fixnum)
                    (nl : :fixnum) (nkv : :fixnum) (hd : :fixnum) (dt : :fixnum))
  (let* ((fp-u8 (cond ((string? model-fp) (string->bytes model-fp))
                      ((u8vector? model-fp) model-fp)
                      (else (string->bytes (number->string model-fp)))))
         (fplen (u8vector-length fp-u8))
         (buf (make-u8vector (fx+ 56 (fx+ fplen (fx* n-toks 4))) 0)))
    (subu8vector-move! prev-key-32 0 32 buf 0)
    (%put-le32! buf 32 blk-idx)
    (%put-le32! buf 36 n-toks)
    (%put-le32! buf 40 nl)
    (%put-le32! buf 44 nkv)
    (%put-le32! buf 48 hd)
    (%put-le32! buf 52 (fxior dt (fxarithmetic-shift-left fplen 8)))
    (subu8vector-move! fp-u8 0 fplen buf 56)
    (let ((toff (fx+ 56 fplen)))
      (let lp ((i 0))
        (when (fx< i n-toks)
          (%put-le32! buf (fx+ toff (fx* i 4)) (%tok-ref toks (fx+ start-tok i)))
          (lp (fx+ i 1)))))
    (sha256 buf)))

(def (%evict-for-bytes-locked! (st : emmu-disk-store) (need : :fixnum))
  (let ((limit (emmu-disk-store-max-bytes-f st)))
    (let lp ()
      (when (and (fx> limit 0)
                 (fx> (+ (emmu-disk-store-used-bytes-f st) need) limit)
                 (fx> (hash-length (emmu-disk-store-index st)) 0))
        (let ((oldest-k #f) (oldest-t #x3FFFFFFF))
          (hash-for-each
           (lambda (k e)
             (when (fx< (disk-entry-lru-tick e) oldest-t)
               (set! oldest-t (disk-entry-lru-tick e))
               (set! oldest-k k)))
           (emmu-disk-store-index st))
          (when oldest-k
            (let ((e (hash-get (emmu-disk-store-index st) oldest-k)))
              (hash-remove! (emmu-disk-store-index st) oldest-k)
              (set! (emmu-disk-store-used-bytes-f st)
                    (fxmax 0 (fx- (emmu-disk-store-used-bytes-f st) (disk-entry-file-bytes e))))
              (set! (emmu-disk-store-evictions-f st) (fx+ (emmu-disk-store-evictions-f st) 1))
              (with-catch void (lambda () (delete-file (%entry-path st oldest-k))))
              (lp))))))))

(def (emmu-disk-store-create (dir : :string) (max-bytes : :fixnum)
                             (block-bytes : :fixnum := 4096) (tokens-per-block : :fixnum := 16)
                             (max-shards : :fixnum := 4) (ssm-bytes : :fixnum := 0)
                             (flags : :fixnum := 0))
  (if (or (fx= (string-length dir) 0) (fx<= max-bytes 0) (fx<= tokens-per-block 0))
    #f
    (begin
      (with-catch void (lambda () (create-directory* dir)))
      (let ((st (make-emmu-disk-store dir max-bytes block-bytes max-shards ssm-bytes
                                      tokens-per-block flags (make-mutex 'emmu-disk-store)
                                      (make-hash-table) 0 0 0 0 0 0 0 0 0 #f)))
        ;; Sweep stale .tmp.* and index existing .kslab files
        (with-catch void
          (lambda ()
            (for-each
             (lambda (fn)
               (let ((full (string-append dir "/" fn)))
                 (cond
                  ((string-prefix? ".tmp." fn)
                   (with-catch void (lambda () (delete-file full))))
                  ((string-suffix? ".kslab" fn)
                   (let* ((khex (substring fn 0 (fx- (string-length fn) 6)))
                          (sz (file-info-size (file-info full #t)))
                          (tk (emmu-disk-store-lru-clock st)))
                     (set! (emmu-disk-store-lru-clock st) (fx+ tk 1))
                     (hash-put! (emmu-disk-store-index st) khex (make-disk-entry khex sz tk))
                     (set! (emmu-disk-store-used-bytes-f st) (+ (emmu-disk-store-used-bytes-f st) sz)))))))
             (directory-files dir))))
        st))))

(def (emmu-disk-store-destroy! (st : emmu-disk-store))
  (when (emmu-disk-store? st)
    (set! (emmu-disk-store-closed? st) #t)))

(def (emmu-disk-store-derive-chain-keys! (st : emmu-disk-store) toks (n-toks : :fixnum)
                                         model-fp (out-keys-u8 : :u8vector) (max-blocks : :fixnum := 65536))
  (let ((tpb (emmu-disk-store-tokens-per-block st)))
    (if (or (fx<= tpb 0) (fx<= n-toks 0) (fx<= max-blocks 0))
      0
      (let ((n-blks (fxmin max-blocks (fxmin (fxquotient n-toks tpb)
                                             (fxquotient (u8vector-length out-keys-u8) 32))))
            (prev (make-u8vector 32 0)))
        (let lp ((b 0) (cur prev))
          (if (fx>= b n-blks)
            n-blks
            (let ((k (%chain-key-u8 cur model-fp toks (fx* b tpb) tpb b
                                    (emmu-disk-store-n-layers-f st)
                                    (emmu-disk-store-n-kv-heads-f st)
                                    (emmu-disk-store-head-dim-f st)
                                    (emmu-disk-store-dtype-f st))))
              (subu8vector-move! k 0 32 out-keys-u8 (fx* b 32))
              (lp (fx+ b 1) k))))))))

(def (%put-slab-keyed! (st : emmu-disk-store) (a : emmu-slab-arena)
                       (bid : :fixnum) (key-u8 : :u8vector) (key-off : :fixnum))
  (let* ((k32 (subu8vector key-u8 key-off (fx+ key-off 32)))
         (khex (%hex-encode k32))
         (bpb (emmu-slab-arena-bytes-per-block a))
         (total (fx+ +hdr-bytes+ bpb)))
    (with-lock (emmu-disk-store-mu st)
      (lambda ()
        (let ((existing (hash-get (emmu-disk-store-index st) khex)))
          (if (and (disk-entry? existing) (file-exists? (%entry-path st khex)))
            (begin
              (set! (emmu-disk-store-lru-clock st) (fx+ (emmu-disk-store-lru-clock st) 1))
              (set! (disk-entry-lru-tick existing) (emmu-disk-store-lru-clock st))
              (set! (emmu-disk-store-dedup-skips-f st) (fx+ (emmu-disk-store-dedup-skips-f st) 1))
              0)
            (let ((payload (make-u8vector bpb 0)))
              (emmu-slab-read-bytes! a bid payload 0 bpb)
              (let* ((dg (sha256 payload))
                     (hdr (make-u8vector +hdr-bytes+ 0)))
                (subu8vector-move! +kslab-magic+ 0 8 hdr 0)
                (%put-le32! hdr 8 1)
                (%put-le32! hdr 12 bpb)
                (subu8vector-move! dg 0 32 hdr 32)
                (%evict-for-bytes-locked! st total)
                (if (%write-atomic-u8! st (%entry-path st khex) hdr payload)
                  (begin
                    (set! (emmu-disk-store-lru-clock st) (fx+ (emmu-disk-store-lru-clock st) 1))
                    (hash-put! (emmu-disk-store-index st) khex
                               (make-disk-entry khex total (emmu-disk-store-lru-clock st)))
                    (set! (emmu-disk-store-used-bytes-f st) (+ (emmu-disk-store-used-bytes-f st) total))
                    (set! (emmu-disk-store-put-blocks-f st) (fx+ (emmu-disk-store-put-blocks-f st) 1))
                    1)
                  -1)))))))))

(def (emmu-disk-store-put-block-keyed! (st : emmu-disk-store) (seq : emmu-seq)
                                       (block-idx : :fixnum) (key-u8 : :u8vector) (key-off : :fixnum := 0))
  (let ((bid (emmu-seq-block-at seq block-idx)))
    (if (fx< bid 0) -1 (%put-slab-keyed! st (emmu-seq-arena seq) bid key-u8 key-off))))

(def (emmu-disk-store-load-block-keyed! (st : emmu-disk-store) (a : emmu-slab-arena)
                                        (key-u8 : :u8vector) (key-off : :fixnum := 0))
  (let* ((k32 (subu8vector key-u8 key-off (fx+ key-off 32)))
         (khex (%hex-encode k32))
         (bpb (emmu-slab-arena-bytes-per-block a))
         (path (%entry-path st khex)))
    (with-lock (emmu-disk-store-mu st)
      (lambda ()
        (let ((raw (%read-file-u8 path)))
          (cond
           ((not raw)
            (set! (emmu-disk-store-miss-lookups-f st) (fx+ (emmu-disk-store-miss-lookups-f st) 1))
            -2)
           ((or (fx< (u8vector-length raw) (fx+ +hdr-bytes+ bpb))
                (not (%u8-eq? raw 0 +kslab-magic+ 0 8))
                (not (fx= (%get-le32 raw 12) bpb)))
            (set! (emmu-disk-store-corrupt-rejects-f st) (fx+ (emmu-disk-store-corrupt-rejects-f st) 1))
            -1)
           (else
            (let* ((payload (subu8vector raw +hdr-bytes+ (fx+ +hdr-bytes+ bpb)))
                   (dg (sha256 payload)))
              (if (not (%u8-eq? raw 32 dg 0 32))
                (begin
                  (set! (emmu-disk-store-corrupt-rejects-f st) (fx+ (emmu-disk-store-corrupt-rejects-f st) 1))
                  -1)
                (let ((bid (emmu-slab-alloc! a)))
                  (if (fx< bid 0)
                    -1
                    (begin
                      (emmu-slab-write-bytes! a bid payload 0 bpb)
                      (let ((e (hash-get (emmu-disk-store-index st) khex)))
                        (when (disk-entry? e)
                          (set! (emmu-disk-store-lru-clock st) (fx+ (emmu-disk-store-lru-clock st) 1))
                          (set! (disk-entry-lru-tick e) (emmu-disk-store-lru-clock st))))
                      (set! (emmu-disk-store-hit-blocks-f st) (fx+ (emmu-disk-store-hit-blocks-f st) 1))
                      bid))))))))))))

(def (emmu-disk-store-put-seq-prefix! (st : emmu-disk-store) (seq : emmu-seq)
                                      toks (n-toks : :fixnum) model-fp)
  (let* ((tpb (emmu-disk-store-tokens-per-block st))
         (n-blks (fxmin (emmu-seq-block-count seq) (fxquotient n-toks (fxmax 1 tpb))))
         (keys (make-u8vector (fx* n-blks 32) 0))
         (a (emmu-seq-arena seq)))
    (emmu-disk-store-derive-chain-keys! st toks (fx* n-blks tpb) model-fp keys n-blks)
    (let lp ((b 0) (stored 0))
      (if (fx>= b n-blks)
        stored
        (let ((rc (%put-slab-keyed! st a (emmu-seq-block-at seq b) keys (fx* b 32))))
          (lp (fx+ b 1) (if (fx> rc 0) (fx+ stored 1) stored)))))))

(def (emmu-disk-store-load-prefix! (st : emmu-disk-store) (a : emmu-slab-arena)
                                   (max-blocks : :fixnum) toks (n-toks : :fixnum)
                                   model-fp (out-hit-u32 : :t := #f))
  (let* ((tpb (emmu-disk-store-tokens-per-block st))
         (n-blks (fxmin max-blocks (fxquotient n-toks (fxmax 1 tpb))))
         (keys (make-u8vector (fx* n-blks 32) 0))
         (bids (make-s32vector (fxmax 1 n-blks) -1)))
    (emmu-disk-store-derive-chain-keys! st toks (fx* n-blks tpb) model-fp keys n-blks)
    (let lp ((b 0))
      (if (fx>= b n-blks)
        (begin
          (when (and (u32vector? out-hit-u32) (fx>= (u32vector-length out-hit-u32) 1))
            (u32vector-set! out-hit-u32 0 b))
          (if (fx= b 0) #f (emmu-seq-assemble-from-blocks a max-blocks bids b)))
        (let ((bid (emmu-disk-store-load-block-keyed! st a keys (fx* b 32))))
          (if (fx>= bid 0)
            (begin
              (s32vector-set! bids b bid)
              (lp (fx+ b 1)))
            (begin
              (when (and (u32vector? out-hit-u32) (fx>= (u32vector-length out-hit-u32) 1))
                (u32vector-set! out-hit-u32 0 b))
              (if (fx= b 0) #f (emmu-seq-assemble-from-blocks a max-blocks bids b)))))))))

(def (emmu-disk-store-used-bytes (st : emmu-disk-store))
  (with-lock (emmu-disk-store-mu st) (lambda () (emmu-disk-store-used-bytes-f st))))
(def (emmu-disk-store-max-bytes (st : emmu-disk-store)) (emmu-disk-store-max-bytes-f st))
(def (emmu-disk-store-entry-count (st : emmu-disk-store))
  (with-lock (emmu-disk-store-mu st) (lambda () (hash-length (emmu-disk-store-index st)))))
(def (emmu-disk-store-put-blocks (st : emmu-disk-store))
  (with-lock (emmu-disk-store-mu st) (lambda () (emmu-disk-store-put-blocks-f st))))
(def (emmu-disk-store-hit-blocks (st : emmu-disk-store))
  (with-lock (emmu-disk-store-mu st) (lambda () (emmu-disk-store-hit-blocks-f st))))
(def (emmu-disk-store-miss-lookups (st : emmu-disk-store))
  (with-lock (emmu-disk-store-mu st) (lambda () (emmu-disk-store-miss-lookups-f st))))
(def (emmu-disk-store-dedup-skips (st : emmu-disk-store))
  (with-lock (emmu-disk-store-mu st) (lambda () (emmu-disk-store-dedup-skips-f st))))
(def (emmu-disk-store-evictions (st : emmu-disk-store))
  (with-lock (emmu-disk-store-mu st) (lambda () (emmu-disk-store-evictions-f st))))
(def (emmu-disk-store-corrupt-rejects (st : emmu-disk-store))
  (with-lock (emmu-disk-store-mu st) (lambda () (emmu-disk-store-corrupt-rejects-f st))))
