;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/tier-disk-store`
;;; File: `runtime/emmu-kv/tier-disk-store.ss`
;;;
;;; Feature Scope — Pure-Scheme Tier-3 Content-Addressed Persistent NVMe/Disk
;;; KV Prefix Slab Store (ADR-0017 / ADR-0191 / ADR-0203):
;;;   1. Exact-once acquire-release atomic lifecycle close fence (`closed-b`,
;;;      `0 -> 1`) with locked teardown clearing live index accounting and
;;;      fail-closed guards across all persist, load, prefix, and chain-key APIs.
;;;   2. ADR-0017 2-hex-char sharded on-disk layout
;;;      `<root>/<hex[0..1]>/<hex[0..63]>.kslab` with two-level startup scan,
;;;      strict 64-char lowercase hex filename validation, stale `.tmp.*` sweep,
;;;      and startup LRU trim enforcing `used-bytes <= max-bytes`.
;;;   3. Fail-closed on-disk integrity gate:
;;;      - `lstat` via `(file-info path #f)` rejecting symlinks and non-regular
;;;        files with `-2` and incrementing `corrupt-rejects` without opening;
;;;      - Exact 64-byte `"KONTSLB1"` header validation (`version == 1`,
;;;        `kv-dtype`, `state-kind`, `bytes-per-block`, `tokens-per-block`,
;;;        `reserved == 0`, exact file length `64 + bytes-per-block`, and
;;;        full-payload FIPS 180-4 SHA-256 verification).
;;;   4. Checked HBM slab custody:
;;;      - Validates `emmu-slab-arena-bytes-per-block == store.block-bytes`;
;;;      - Fails closed on `emmu-slab-read-bytes! < 0` (never writes zeroed or
;;;        corrupt payloads to disk);
;;;      - Immediately rolls back `(emmu-slab-release! a bid)` on
;;;        `emmu-slab-write-bytes! < 0` or concurrent store close;
;;;      - `unwind-protect` HBM slab rollback in `emmu-disk-store-load-prefix!`
;;;        before ownership handoff to `emmu-seq-assemble-from-blocks`.
;;;   5. Exact disk byte-budget conservation (`used-bytes == sum(index) <= max-bytes`):
;;;      - Rejects single entries with `total > max-bytes` before eviction;
;;;      - Reconciles stale/missing/corrupt index entries by subtracting their
;;;        previous `file-bytes` before overwrite or eviction;
;;;      - Sentinel-free LRU victim selection (no hardcoded tick ceiling);
;;;      - Atomic `tmp-seq-b` temp filenames and `unwind-protect` temp cleanup
;;;        leaving zero orphan `.tmp.*` files on write/rename/dedup/close abort.
;;;   6. Zero lock nesting (`st.mu` is never held across HBM arena calls,
;;;      SHA-256 hashing, or file reads/staging), zero-closure `unwind-protect`
;;;      locking (`with-disk-store-lock`), Zero-FFI, Zero-`Any`, and tracked
;;;      CLOS-MOP prototype `EmmuKvTierDiskStoreEngine.` inheriting
;;;      `[AlgorithmEngineBase.]`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        (only-in :clan/poo/object .def .o)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode u8-slice=?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-call-with-input-file host-storage-call-with-output-file host-storage-create-directory* host-storage-delete-file host-storage-directory-files host-storage-file-info host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector! host-port-write-subu8vector!))

(export (struct-out emmu-disk-store)
        emmu-disk-store-create
        emmu-disk-store-destroy!
        emmu-disk-store-open?
        emmu-disk-store-put-seq-prefix!
        emmu-disk-store-load-prefix!
        emmu-disk-store-derive-chain-keys!
        emmu-disk-store-put-block-keyed!
        emmu-disk-store-load-block-keyed!
        emmu-disk-store-used-bytes
        emmu-disk-store-index-bytes
        emmu-disk-store-max-bytes
        emmu-disk-store-entry-count
        emmu-disk-store-put-blocks
        emmu-disk-store-hit-blocks
        emmu-disk-store-miss-lookups
        emmu-disk-store-dedup-skips
        emmu-disk-store-evictions
        emmu-disk-store-corrupt-rejects
        EmmuKvTierDiskStoreEngine. tier-disk-store-fault-count reset-tier-disk-store-fault-count!)

(def *tier-disk-store-fault-count* (make-atomic-fxbox 0))
(def (tier-disk-store-fault-count) => :fixnum (atomic-fxbox-ref *tier-disk-store-fault-count* (memory-order acquire)))
(def (reset-tier-disk-store-fault-count!) => :void (atomic-fxbox-set! *tier-disk-store-fault-count* 0 (memory-order release)) (void))
(def (%tier-disk-store-record-fault! _e) (atomic-fxbox-fetch-add! *tier-disk-store-fault-count* 1 (memory-order relaxed)) (void))
(def (%tier-disk-store-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *tier-disk-store-fault-count* 1 (memory-order relaxed)) #f) (def (%tier-disk-store-record-fault-empty-list! _e) => :list (atomic-fxbox-fetch-add! *tier-disk-store-fault-count* 1 (memory-order relaxed)) '())

(def +kslab-magic+       (string->bytes "KONTSLB1"))
(def +kslab-version+     1)
(def +hdr-bytes+         64)
(def +domain-root-tag+   (string->bytes "KONT_KV_DISK_V1"))

(defrules with-disk-store-lock ()
  ((_ mu body ...)
   (with-completion-fifo-gate mu body ...)))

(defstruct disk-entry
  ((key-hex    : :string)
   (file-bytes : :fixnum)
   (lru-tick   : :fixnum))
  final: #t)

(defstruct emmu-disk-store
  ((dir               : :string)
   (max-bytes-f       : :fixnum)
   (block-bytes-f     : :fixnum)
   (kv-dtype-f        : :fixnum)
   (state-kind-f      : :fixnum)
   (tokens-per-block  : :fixnum)
   (flags-f           : :fixnum)
   (mu                : :t)
   (index             : :t)       ;; hash-table: key-hex -> disk-entry
   (used-bytes-f      : :fixnum)
   (lru-clock         : :fixnum)
   (tmp-seq-b         : :t)       ;; atomic-fxbox for collision-free temp names
   (put-blocks-f      : :fixnum)
   (hit-blocks-f      : :fixnum)
   (miss-lookups-f    : :fixnum)
   (dedup-skips-f     : :fixnum)
   (evictions-f       : :fixnum)
   (corrupt-rejects-f : :fixnum)
   (closed-b          : :t))      ;; atomic-fxbox: 0 = open, 1 = closed
  final: #t)

(def (%store-open? (st : :t))
  (and (emmu-disk-store? st)
       (fx= (atomic-fxbox-ref (emmu-disk-store-closed-b st) (memory-order acquire)) 0)))

(def (emmu-disk-store-open? (st : :t))
  (%store-open? st))

(def (%hex-encode (u8 : :u8vector)) (hex-encode u8))
(def (%put-le32! (u8 : :u8vector) (off : :fixnum) (v : :fixnum)) (u8-put-u32-le! u8 off v))
(def (%get-le32  (u8 : :u8vector) (off : :fixnum)) (u8-ref-u32-le u8 off))
(def (%u8-eq? (a : :u8vector) (aoff : :fixnum) (b : :u8vector) (boff : :fixnum) (len : :fixnum))
  (u8-slice=? a aoff b boff len))

(def (%lower-hex-char? (c : :char))
  (or (and (char>=? c #\0) (char<=? c #\9))
      (and (char>=? c #\a) (char<=? c #\f))))

(def (%valid-hex-str? (s : :string) (expected-len : :fixnum))
  (and (fx= (string-length s) expected-len)
       (let lp ((i 0))
         (cond
           ((fx>= i expected-len) #t)
           ((%lower-hex-char? (string-ref s i)) (lp (fx+ i 1)))
           (else #f)))))

(def (%key-slice-valid? (key-u8 : :t) (key-off : :fixnum))
  (and (u8vector? key-u8)
       (fx>= key-off 0)
       (fx<= (fx+ key-off 32) (u8vector-length key-u8))))

(def (%shard-dir (st : emmu-disk-store) (khex : :string))
  (string-append (emmu-disk-store-dir st) "/" (substring khex 0 2)))

(def (%entry-path (st : emmu-disk-store) (khex : :string))
  (string-append (%shard-dir st khex) "/" khex ".kslab"))

;; Non-following lstat probe: never dereferences symbolic links.
(def (%lstat-info (path : :string))
  (with-catch %tier-disk-store-record-fault-false! (lambda () (host-storage-file-info path #f))))

(def (%regular-file-exists? (path : :string))
  (let ((fi (%lstat-info path)))
    (and fi (eq? (host-file-info-type fi) 'regular))))

(def (%regular-file-size (path : :string))
  (let ((fi (%lstat-info path)))
    (if (and fi (eq? (host-file-info-type fi) 'regular))
      (host-file-info-size fi)
      -1)))

(def (%unlink-quiet! (path : :string))
  (with-catch %tier-disk-store-record-fault! (lambda () (host-storage-delete-file path))))

(def (%ensure-dir! (dir : :string))
  (with-catch %tier-disk-store-record-fault! (lambda () (host-storage-create-directory* dir)))
  (let ((fi (%lstat-info dir)))
    (and fi (eq? (host-file-info-type fi) 'directory))))

;; Fail-closed regular-file read without following symlinks.
;; Returns:
;;   - u8vector of exact length `expected-size` on valid regular file read
;;   - 'missing when path does not exist (or disappeared before open)
;;   - 'corrupt when path is a symlink/non-regular file, wrong size, or unreadable
(def (%read-regular-file-nofollow (path : :string) (expected-size : :fixnum))
  (let ((fi (%lstat-info path)))
    (cond
      ((not fi) 'missing)
      ((not (eq? (host-file-info-type fi) 'regular)) 'corrupt)
      ((not (fx= (host-file-info-size fi) expected-size)) 'corrupt)
      (else
       (with-catch
        (lambda (_) (%tier-disk-store-record-fault! #f)
          (if (%lstat-info path) 'corrupt 'missing))
        (lambda ()
          (host-storage-call-with-input-file [path: path]
            (lambda (p)
              (let* ((buf (make-u8vector expected-size 0))
                     (n (host-port-read-subu8vector! buf 0 expected-size p)))
                (if (and (fx= n expected-size)
                         (eof-object? (read-u8 p)))
                  buf
                  'corrupt))))))))))

;; Stage `hdr` + `payload` into a unique temp file inside the entry's shard dir.
;; Cleans up the temp file on any write error so zero orphan `.tmp.*` remain.
;; Returns temp path string on success, or `#f` on error.
(def (%stage-temp-file! (st : emmu-disk-store) (khex : :string)
                        (hdr : :u8vector) (payload : :u8vector))
  (let ((sdir (%shard-dir st khex)))
    (if (not (%ensure-dir! sdir))
      #f
      (let* ((seq (atomic-fxbox-fetch-add! (emmu-disk-store-tmp-seq-b st) 1 (memory-order relaxed)))
             (tmp (string-append sdir "/.tmp."
                                 (number->string (host-process-current-pid)) "."
                                 (number->string seq)))
             (ok? #f))
        (with-catch
         (lambda (_) (%tier-disk-store-record-fault! #f)
           (unless ok? (%unlink-quiet! tmp))
           #f)
         (lambda ()
           (unwind-protect
             (begin
               (host-storage-call-with-output-file [path: tmp create: 'maybe truncate: #t]
                 (lambda (p)
                   (host-port-write-subu8vector! hdr 0 (u8vector-length hdr) p)
                   (host-port-write-subu8vector! payload 0 (u8vector-length payload) p)
                   (force-output p)))
               (set! ok? #t)
               tmp)
             (unless ok?
               (%unlink-quiet! tmp)))))))))

(def (%tok-length toks)
  (cond ((u32vector? toks) (u32vector-length toks))
        ((s32vector? toks) (s32vector-length toks))
        ((vector? toks)    (vector-length toks))
        (else 0)))

(def (%tok-ref toks (i : :fixnum))
  (cond ((u32vector? toks) (u32vector-ref toks i))
        ((s32vector? toks) (s32vector-ref toks i))
        (else (vector-ref toks i))))

(def (%domain-root-u8 (st : emmu-disk-store) model-fp)
  (let* ((fp-u8 (cond ((string? model-fp)   (string->bytes model-fp))
                      ((u8vector? model-fp) model-fp)
                      ((fixnum? model-fp)   (string->bytes (number->string model-fp)))
                      (else                 (string->bytes ""))))
         (tag-len (u8vector-length +domain-root-tag+))
         (fp-len  (u8vector-length fp-u8))
         (buf     (make-u8vector (fx+ tag-len (fx+ 16 fp-len)) 0)))
    (subu8vector-move! +domain-root-tag+ 0 tag-len buf 0)
    (%put-le32! buf tag-len              (emmu-disk-store-kv-dtype-f st))
    (%put-le32! buf (fx+ tag-len 4)      (emmu-disk-store-state-kind-f st))
    (%put-le32! buf (fx+ tag-len 8)      (emmu-disk-store-block-bytes-f st))
    (%put-le32! buf (fx+ tag-len 12)     (emmu-disk-store-tokens-per-block st))
    (subu8vector-move! fp-u8 0 fp-len buf (fx+ tag-len 16))
    (host-crypto-sha256 buf)))

(def (%chain-block-key-u8 (prev-key-32 : :u8vector) toks
                          (start-tok : :fixnum) (n-toks : :fixnum) (blk-idx : :fixnum))
  (let ((buf (make-u8vector (fx+ 36 (fx* n-toks 4)) 0)))
    (subu8vector-move! prev-key-32 0 32 buf 0)
    (%put-le32! buf 32 blk-idx)
    (let lp ((i 0))
      (when (fx< i n-toks)
        (%put-le32! buf (fx+ 36 (fx* i 4)) (%tok-ref toks (fx+ start-tok i)))
        (lp (fx+ i 1))))
    (host-crypto-sha256 buf)))

(def (%remove-index-entry-locked! (st : emmu-disk-store) (khex : :string))
  (let ((e (hash-get (emmu-disk-store-index st) khex)))
    (when (disk-entry? e)
      (hash-remove! (emmu-disk-store-index st) khex)
      (set! (emmu-disk-store-used-bytes-f st)
            (fxmax 0 (fx- (emmu-disk-store-used-bytes-f st) (disk-entry-file-bytes e)))))))

;; Sentinel-free LRU eviction preserving `used-bytes == sum(index) <= max-bytes`.
(def (%evict-for-bytes-locked! (st : emmu-disk-store) (need : :fixnum))
  (let ((limit (emmu-disk-store-max-bytes-f st)))
    (let lp ()
      (when (and (fx> limit 0)
                 (fx> (+ (emmu-disk-store-used-bytes-f st) need) limit)
                 (fx> (hash-length (emmu-disk-store-index st)) 0))
        (let ((oldest-k #f) (oldest-t 0))
          (hash-for-each
           (lambda (k e)
             (let ((tk (disk-entry-lru-tick e)))
               (when (or (not oldest-k) (fx< tk oldest-t))
                 (set! oldest-t tk)
                 (set! oldest-k k))))
           (emmu-disk-store-index st))
          (when oldest-k
            (%remove-index-entry-locked! st oldest-k)
            (set! (emmu-disk-store-evictions-f st) (fx+ (emmu-disk-store-evictions-f st) 1))
            (%unlink-quiet! (%entry-path st oldest-k))
            (lp)))))))

(def (%scan-shard-dir-locked! (st : emmu-disk-store) (shard-name : :string) (shard-path : :string))
  (let ((fns (with-catch %tier-disk-store-record-fault-empty-list! (lambda () (host-storage-directory-files shard-path)))))
    (for-each
     (lambda (fn)
       (let ((full (string-append shard-path "/" fn)))
         (cond
           ((string-prefix? ".tmp." fn)
            (%unlink-quiet! full))
           ((string-suffix? ".kslab" fn)
            (let ((khex (substring fn 0 (fx- (string-length fn) 6))))
              (when (and (%valid-hex-str? khex 64)
                         (fx= (string-length shard-name) 2)
                         (char=? (string-ref khex 0) (string-ref shard-name 0))
                         (char=? (string-ref khex 1) (string-ref shard-name 1)))
                (let ((fi (%lstat-info full)))
                  (when (and fi (eq? (host-file-info-type fi) 'regular))
                    (let ((sz (host-file-info-size fi)))
                      (when (fx= sz (fx+ +hdr-bytes+ (emmu-disk-store-block-bytes-f st)))
                        (let ((tk (fx+ (emmu-disk-store-lru-clock st) 1)))
                          (set! (emmu-disk-store-lru-clock st) tk)
                          (hash-put! (emmu-disk-store-index st) khex
                                     (make-disk-entry khex sz tk))
                          (set! (emmu-disk-store-used-bytes-f st)
                                (+ (emmu-disk-store-used-bytes-f st) sz)))))))))))))
     fns)))

;; Signature preserves exact 7-arg positional compatibility with callers:
;; `(emmu-disk-store-create dir max-bytes [block-bytes] [tokens-per-block] [kv-dtype] [state-kind] [flags])`
(def (emmu-disk-store-create (dir : :string) (max-bytes : :fixnum)
                             (block-bytes : :fixnum := 4096) (tokens-per-block : :fixnum := 16)
                             (kv-dtype : :fixnum := 4) (state-kind : :fixnum := 0)
                             (flags : :fixnum := 0))
  (if (or (fx= (string-length dir) 0)
          (fx<= max-bytes 0)
          (fx<= block-bytes 0)
          (fx<= tokens-per-block 0))
    #f
    (if (not (%ensure-dir! dir))
      #f
      (let ((st (make-emmu-disk-store dir max-bytes block-bytes kv-dtype state-kind
                                      tokens-per-block flags (make-completion-fifo-gate 'emmu-disk-store)
                                      (make-hash-table) 0 0 (make-atomic-fxbox 0)
                                      0 0 0 0 0 0 (make-atomic-fxbox 0))))
        ;; Sweep root `.tmp.*`, scan 2-hex-char shard subdirs, and trim to `max-bytes`.
        (with-disk-store-lock (emmu-disk-store-mu st)
          (let ((fns (with-catch %tier-disk-store-record-fault-empty-list! (lambda () (host-storage-directory-files dir)))))
            (for-each
             (lambda (fn)
               (let ((full (string-append dir "/" fn)))
                 (cond
                   ((string-prefix? ".tmp." fn)
                    (%unlink-quiet! full))
                   ((%valid-hex-str? fn 2)
                    (let ((fi (%lstat-info full)))
                      (when (and fi (eq? (host-file-info-type fi) 'directory))
                        (%scan-shard-dir-locked! st fn full)))))))
             fns))
          (%evict-for-bytes-locked! st 0))
        st))))

;; Exact-once acquire-release close fence + locked teardown.
(def (emmu-disk-store-destroy! (st : :t))
  (when (emmu-disk-store? st)
    (when (fx= (atomic-fxbox-swap! (emmu-disk-store-closed-b st) 1 (memory-order acquire-release)) 0)
      (with-disk-store-lock (emmu-disk-store-mu st)
        (hash-clear! (emmu-disk-store-index st))
        (set! (emmu-disk-store-used-bytes-f st) 0)))))

(def (emmu-disk-store-derive-chain-keys! (st : emmu-disk-store) toks (n-toks : :fixnum)
                                         model-fp (out-keys-u8 : :u8vector)
                                         (max-blocks : :fixnum := 65536))
  (if (or (not (%store-open? st))
          (not (u8vector? out-keys-u8))
          (fx<= n-toks 0)
          (fx<= max-blocks 0))
    0
    (let* ((tpb (emmu-disk-store-tokens-per-block st))
           (eff-toks (fxmin n-toks (%tok-length toks))))
      (if (or (fx<= tpb 0) (fx< eff-toks tpb))
        0
        (let* ((n-blks (fxmin max-blocks
                              (fxmin (fxquotient eff-toks tpb)
                                     (fxquotient (u8vector-length out-keys-u8) 32))))
               (root (%domain-root-u8 st model-fp)))
          (let lp ((b 0) (cur root))
            (if (fx>= b n-blks)
              n-blks
              (let ((k (%chain-block-key-u8 cur toks (fx* b tpb) tpb b)))
                (subu8vector-move! k 0 32 out-keys-u8 (fx* b 32))
                (lp (fx+ b 1) k)))))))))

(def (%build-kslab-header (st : emmu-disk-store) (bpb : :fixnum) (dg : :u8vector))
  (let ((hdr (make-u8vector +hdr-bytes+ 0)))
    (subu8vector-move! +kslab-magic+ 0 8 hdr 0)
    (%put-le32! hdr 8  +kslab-version+)
    (%put-le32! hdr 12 (emmu-disk-store-kv-dtype-f st))
    (%put-le32! hdr 16 (emmu-disk-store-state-kind-f st))
    (%put-le32! hdr 20 bpb)
    (%put-le32! hdr 24 (emmu-disk-store-tokens-per-block st))
    (%put-le32! hdr 28 0) ;; reserved word strictly 0
    (subu8vector-move! dg 0 32 hdr 32)
    hdr))

(def (%header-valid? (st : emmu-disk-store) (raw : :u8vector) (bpb : :fixnum))
  (and (fx= (u8vector-length raw) (fx+ +hdr-bytes+ bpb))
       (%u8-eq? raw 0 +kslab-magic+ 0 8)
       (fx= (%get-le32 raw 8)  +kslab-version+)
       (fx= (%get-le32 raw 12) (emmu-disk-store-kv-dtype-f st))
       (fx= (%get-le32 raw 16) (emmu-disk-store-state-kind-f st))
       (fx= (%get-le32 raw 20) bpb)
       (fx= (%get-le32 raw 24) (emmu-disk-store-tokens-per-block st))
       (fx= (%get-le32 raw 28) 0)))

;; Lock-free on-disk integrity check for dedup direct path: verifies non-following
;; lstat regular file, exact length, header fields/reserved word, and payload SHA-256
;; so in-place corrupted `.kslab` files are overwritten/self-healed rather than skipped.
(def (%valid-kslab-on-disk? (st : emmu-disk-store) (path : :string)
                            (bpb : :fixnum) (total : :fixnum))
  (let ((raw (%read-regular-file-nofollow path total)))
    (and (u8vector? raw)
         (%header-valid? st raw bpb)
         (let* ((payload (subu8vector raw +hdr-bytes+ total))
                (dg      (host-crypto-sha256 payload)))
           (%u8-eq? raw 32 dg 0 32)))))

;; Lock-free HBM read + SHA-256 + temp staging, followed by short locked atomic publish.
;; Returns: 1 (stored new), 0 (dedup hit), -1 (error/closed/oversized/HBM read fault).
(def (%put-slab-keyed! (st : emmu-disk-store) (a : emmu-slab-arena)
                       (bid : :fixnum) (key-u8 : :u8vector) (key-off : :fixnum))
  (if (or (not (%store-open? st))
          (not (emmu-slab-arena? a))
          (fx< bid 0)
          (not (%key-slice-valid? key-u8 key-off)))
    -1
    (let* ((bpb   (emmu-slab-arena-bytes-per-block a))
           (total (fx+ +hdr-bytes+ bpb))
           (limit (emmu-disk-store-max-bytes-f st)))
      (if (or (not (fx= bpb (emmu-disk-store-block-bytes-f st)))
              (fx> total limit))
        -1
        (let* ((k32  (subu8vector key-u8 key-off (fx+ key-off 32)))
               (khex (%hex-encode k32))
               (path (%entry-path st khex))
               ;; direct path dedup candidate check under short lock (never calls arena/IO hash).
               (fast-tick
                (with-disk-store-lock (emmu-disk-store-mu st)
                  (if (not (%store-open? st))
                    'closed
                    (let ((existing (hash-get (emmu-disk-store-index st) khex)))
                      (if (disk-entry? existing)
                        (if (fx= (%regular-file-size path) total)
                          (disk-entry-lru-tick existing)
                          (begin
                            ;; Stale/missing/tampered index entry: reconcile accounting now.
                            (%remove-index-entry-locked! st khex)
                            #f))
                        #f)))))
               (fast-status
                (cond
                  ((eq? fast-tick 'closed) 'closed)
                  ((and (fixnum? fast-tick) (%valid-kslab-on-disk? st path bpb total))
                   (with-disk-store-lock (emmu-disk-store-mu st)
                     (if (not (%store-open? st))
                       'closed
                       (let ((existing (hash-get (emmu-disk-store-index st) khex)))
                         (if (and (disk-entry? existing)
                                  (fx= (%regular-file-size path) total))
                           (begin
                             (let ((tk (fx+ (emmu-disk-store-lru-clock st) 1)))
                               (set! (emmu-disk-store-lru-clock st) tk)
                               (set! (disk-entry-lru-tick existing) tk))
                             (set! (emmu-disk-store-dedup-skips-f st)
                                   (fx+ (emmu-disk-store-dedup-skips-f st) 1))
                             'dedup)
                           'miss)))))
                  (else 'miss))))
          (cond
            ((eq? fast-status 'closed) -1)
            ((eq? fast-status 'dedup)   0)
            (else
             ;; UNLOCKED HBM read (checked!) + SHA-256 + temp-file staging.
             (let* ((payload (make-u8vector bpb 0))
                    (rd-rc   (emmu-slab-read-bytes! a bid payload 0 bpb)))
               (if (fx< rd-rc 0)
                 -1
                 (let* ((dg  (host-crypto-sha256 payload))
                        (hdr (%build-kslab-header st bpb dg))
                        (tmp (%stage-temp-file! st khex hdr payload)))
                   (if (not tmp)
                     -1
                     (let ((published? #f))
                       (unwind-protect
                         (with-disk-store-lock (emmu-disk-store-mu st)
                           (if (not (%store-open? st))
                             -1
                             (let ((existing (hash-get (emmu-disk-store-index st) khex)))
                               (if (and (disk-entry? existing)
                                        (not (and (fixnum? fast-tick)
                                                  (fx= (disk-entry-lru-tick existing) fast-tick)))
                                        (fx= (%regular-file-size path) total))
                                 (begin
                                   (let ((tk (fx+ (emmu-disk-store-lru-clock st) 1)))
                                     (set! (emmu-disk-store-lru-clock st) tk)
                                     (set! (disk-entry-lru-tick existing) tk))
                                   (set! (emmu-disk-store-dedup-skips-f st)
                                         (fx+ (emmu-disk-store-dedup-skips-f st) 1))
                                   0)
                                 (begin
                                   (when (disk-entry? existing)
                                     (%remove-index-entry-locked! st khex))
                                   (%evict-for-bytes-locked! st total)
                                   (if (fx> (+ (emmu-disk-store-used-bytes-f st) total) limit)
                                     -1
                                     (let ((ren-ok?
                                            (with-catch
                                             %tier-disk-store-record-fault-false!
                                             (lambda () (host-storage-rename-file tmp path) #t))))
                                       (if (not ren-ok?)
                                         -1
                                         (begin
                                           (set! published? #t)
                                           (let ((tk (fx+ (emmu-disk-store-lru-clock st) 1)))
                                             (set! (emmu-disk-store-lru-clock st) tk)
                                             (hash-put! (emmu-disk-store-index st) khex
                                                        (make-disk-entry khex total tk))
                                             (set! (emmu-disk-store-used-bytes-f st)
                                                   (+ (emmu-disk-store-used-bytes-f st) total))
                                             (set! (emmu-disk-store-put-blocks-f st)
                                                   (fx+ (emmu-disk-store-put-blocks-f st) 1))
                                             1))))))))))
                         (unless published?
                           (%unlink-quiet! tmp)))))))))))))))

(def (emmu-disk-store-put-block-keyed! (st : emmu-disk-store) (seq : emmu-seq)
                                       (block-idx : :fixnum) (key-u8 : :u8vector)
                                       (key-off : :fixnum := 0))
  (if (or (not (%store-open? st)) (not (emmu-seq? seq)))
    -1
    (let ((bid (emmu-seq-block-at seq block-idx)))
      (if (fx< bid 0) -1 (%put-slab-keyed! st (emmu-seq-arena seq) bid key-u8 key-off)))))

;; Lock-free lstat + regular-file read + header/SHA-256 verification + HBM write.
;; Returns:
;;   >= 0 : allocated & populated HBM slab block ID
;;   -1   : miss, closed store, invalid bounds/geometry, or HBM alloc/write fault
;;   -2   : corrupt file, symlink/non-regular file, header mismatch, nonzero reserved word, or bad SHA-256
(def (emmu-disk-store-load-block-keyed! (st : emmu-disk-store) (a : emmu-slab-arena)
                                        (key-u8 : :u8vector) (key-off : :fixnum := 0))
  (if (or (not (%store-open? st))
          (not (emmu-slab-arena? a))
          (not (%key-slice-valid? key-u8 key-off)))
    -1
    (let* ((bpb   (emmu-slab-arena-bytes-per-block a))
           (total (fx+ +hdr-bytes+ bpb)))
      (if (not (fx= bpb (emmu-disk-store-block-bytes-f st)))
        -1
        (let* ((k32  (subu8vector key-u8 key-off (fx+ key-off 32)))
               (khex (%hex-encode k32))
               (path (%entry-path st khex))
               ;; UNLOCKED lstat + regular-file read (no symlink following!).
               (raw  (%read-regular-file-nofollow path total)))
          (cond
            ((eq? raw 'missing)
             (with-disk-store-lock (emmu-disk-store-mu st)
               (when (%store-open? st)
                 (%remove-index-entry-locked! st khex)
                 (set! (emmu-disk-store-miss-lookups-f st)
                       (fx+ (emmu-disk-store-miss-lookups-f st) 1))))
             -1)
            ((or (eq? raw 'corrupt)
                 (not (u8vector? raw))
                 (not (%header-valid? st raw bpb)))
             (with-disk-store-lock (emmu-disk-store-mu st)
               (when (%store-open? st)
                 (%remove-index-entry-locked! st khex)
                 (set! (emmu-disk-store-corrupt-rejects-f st)
                       (fx+ (emmu-disk-store-corrupt-rejects-f st) 1))))
             -2)
            (else
             ;; UNLOCKED SHA-256 verification before touching HBM arena.
             (let* ((payload (subu8vector raw +hdr-bytes+ total))
                    (dg      (host-crypto-sha256 payload)))
               (if (not (%u8-eq? raw 32 dg 0 32))
                 (begin
                   (with-disk-store-lock (emmu-disk-store-mu st)
                     (when (%store-open? st)
                       (%remove-index-entry-locked! st khex)
                       (set! (emmu-disk-store-corrupt-rejects-f st)
                             (fx+ (emmu-disk-store-corrupt-rejects-f st) 1))))
                   -2)
                 ;; UNLOCKED HBM alloc + checked write (zero st.mu -> arena.mu nesting).
                 (let ((bid (emmu-slab-alloc! a)))
                   (if (fx< bid 0)
                     -1
                     (let ((wr-rc (emmu-slab-write-bytes! a bid payload 0 bpb)))
                       (if (fx< wr-rc 0)
                         (begin
                           (emmu-slab-release! a bid)
                           -1)
                         (let ((open-commit?
                                (with-disk-store-lock (emmu-disk-store-mu st)
                                  (if (not (%store-open? st))
                                    #f
                                    (begin
                                      (let ((e (hash-get (emmu-disk-store-index st) khex)))
                                        (when (disk-entry? e)
                                          (let ((tk (fx+ (emmu-disk-store-lru-clock st) 1)))
                                            (set! (emmu-disk-store-lru-clock st) tk)
                                            (set! (disk-entry-lru-tick e) tk))))
                                      (set! (emmu-disk-store-hit-blocks-f st)
                                            (fx+ (emmu-disk-store-hit-blocks-f st) 1))
                                      #t)))))
                           (if open-commit?
                             bid
                             (begin
                               (emmu-slab-release! a bid)
                               -1))))))))))))))))

(def (emmu-disk-store-put-seq-prefix! (st : emmu-disk-store) (seq : emmu-seq)
                                      toks (n-toks : :fixnum) model-fp)
  (if (or (not (%store-open? st)) (not (emmu-seq? seq)) (fx<= n-toks 0))
    0
    (let* ((tpb      (emmu-disk-store-tokens-per-block st))
           (eff-toks (fxmin n-toks (%tok-length toks)))
           (n-blks   (fxmin (emmu-seq-block-count seq)
                            (fxquotient eff-toks (fxmax 1 tpb)))))
      (if (fx<= n-blks 0)
        0
        (let* ((keys    (make-u8vector (fx* n-blks 32) 0))
               (derived (emmu-disk-store-derive-chain-keys! st toks (fx* n-blks tpb)
                                                            model-fp keys n-blks))
               (a       (emmu-seq-arena seq)))
          (let lp ((b 0) (stored 0))
            (if (fx>= b derived)
              stored
              (let ((bid (emmu-seq-block-at seq b)))
                (if (fx< bid 0)
                  stored
                  (let ((rc (%put-slab-keyed! st a bid keys (fx* b 32))))
                    (lp (fx+ b 1) (if (fx> rc 0) (fx+ stored 1) stored))))))))))))

(def (%set-out-hit! out-hit-u32 (v : :fixnum))
  (when (and (u32vector? out-hit-u32) (fx>= (u32vector-length out-hit-u32) 1))
    (u32vector-set! out-hit-u32 0 v)))

(def (emmu-disk-store-load-prefix! (st : emmu-disk-store) (a : emmu-slab-arena)
                                   (max-blocks : :fixnum) toks (n-toks : :fixnum)
                                   model-fp (out-hit-u32 : :t := #f))
  (if (or (not (%store-open? st))
          (not (emmu-slab-arena? a))
          (not (fx= (emmu-slab-arena-bytes-per-block a) (emmu-disk-store-block-bytes-f st)))
          (fx<= max-blocks 0)
          (fx<= n-toks 0))
    (begin (%set-out-hit! out-hit-u32 0) #f)
    (let* ((tpb      (emmu-disk-store-tokens-per-block st))
           (eff-toks (fxmin n-toks (%tok-length toks)))
           (n-blks   (fxmin max-blocks (fxquotient eff-toks (fxmax 1 tpb)))))
      (if (fx<= n-blks 0)
        (begin (%set-out-hit! out-hit-u32 0) #f)
        (let* ((keys    (make-u8vector (fx* n-blks 32) 0))
               (derived (emmu-disk-store-derive-chain-keys! st toks (fx* n-blks tpb)
                                                            model-fp keys n-blks))
               (bids    (make-s32vector (fxmax 1 derived) -1))
               (loaded  0)
               (handed-off? #f))
          (unwind-protect
            (let lp ((b 0))
              (if (fx>= b derived)
                (if (fx= b 0)
                  (begin (%set-out-hit! out-hit-u32 0) #f)
                  (begin
                    (set! handed-off? #t)
                    (let ((seq (emmu-seq-assemble-from-blocks a max-blocks bids b)))
                      (if seq
                        (begin (%set-out-hit! out-hit-u32 (emmu-seq-block-count seq)) seq)
                        (begin (%set-out-hit! out-hit-u32 0) #f)))))
                (let ((bid (emmu-disk-store-load-block-keyed! st a keys (fx* b 32))))
                  (if (fx>= bid 0)
                    (begin
                      (s32vector-set! bids b bid)
                      (set! loaded (fx+ b 1))
                      (lp (fx+ b 1)))
                    (if (fx= b 0)
                      (begin (%set-out-hit! out-hit-u32 0) #f)
                      (begin
                        (set! handed-off? #t)
                        (let ((seq (emmu-seq-assemble-from-blocks a max-blocks bids b)))
                          (if seq
                            (begin (%set-out-hit! out-hit-u32 (emmu-seq-block-count seq)) seq)
                            (begin (%set-out-hit! out-hit-u32 0) #f)))))))))
            (unless handed-off?
              (let rel ((i 0))
                (when (fx< i loaded)
                  (let ((bid (s32vector-ref bids i)))
                    (when (fx>= bid 0)
                      (emmu-slab-release! a bid)))
                  (rel (fx+ i 1)))))))))))

;; --- Zero-Closure Locked Metrics & Conservation Audit Accessors ---

(def (emmu-disk-store-used-bytes (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (emmu-disk-store-used-bytes-f st)))

(def (emmu-disk-store-index-bytes (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (let ((sum 0))
      (hash-for-each
       (lambda (_k e) (set! sum (+ sum (disk-entry-file-bytes e))))
       (emmu-disk-store-index st))
      sum)))

(def (emmu-disk-store-max-bytes (st : emmu-disk-store))
  (emmu-disk-store-max-bytes-f st))

(def (emmu-disk-store-entry-count (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (hash-length (emmu-disk-store-index st))))

(def (emmu-disk-store-put-blocks (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (emmu-disk-store-put-blocks-f st)))

(def (emmu-disk-store-hit-blocks (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (emmu-disk-store-hit-blocks-f st)))

(def (emmu-disk-store-miss-lookups (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (emmu-disk-store-miss-lookups-f st)))

(def (emmu-disk-store-dedup-skips (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (emmu-disk-store-dedup-skips-f st)))

(def (emmu-disk-store-evictions (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (emmu-disk-store-evictions-f st)))

(def (emmu-disk-store-corrupt-rejects (st : emmu-disk-store))
  (with-disk-store-lock (emmu-disk-store-mu st)
    (emmu-disk-store-corrupt-rejects-f st)))

;; --- Tracked CLOS-MOP Prototype & Regime Specialization ---

(.def (EmmuKvTierDiskStoreEngine. self [AlgorithmEngineBase.])
  feature-name: 'emmu-kv-tier-disk-store
  implementation-name: 'pure-scheme-emmu-kv-tier-disk-store-sharded-sha256
  zero-ffi?: #t
  zero-ulp-exact?: #t
  header-magic: "KONTSLB1"
  header-bytes: 64)

(def (%disk-store-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EmmuKvTierDiskStoreEngine.)) ctx)
  (qualifier contract-and)
  (let ((maxb (%disk-store-ctx-get ctx 'max-bytes 1048576))
        (bpb  (%disk-store-ctx-get ctx 'bytes-per-block 4096))
        (tpb  (%disk-store-ctx-get ctx 'tokens-per-block 16))
        (open? (%disk-store-ctx-get ctx 'store-open? #t))
        (lstat? (%disk-store-ctx-get ctx 'lstat-nofollow? #t)))
    (and (fixnum? maxb) (fx> maxb 0)
         (fixnum? bpb)  (fx> bpb 0)
         (fixnum? tpb)  (fx> tpb 0)
         (fx<= (fx+ +hdr-bytes+ bpb) maxb)
         (boolean? open?) open?
         (boolean? lstat?) lstat?)))

(defmethod/tracked (engine-capabilities (eng (prototype EmmuKvTierDiskStoreEngine.)))
  (qualifier policy-append)
  '(exact-once-atomic-store-close
    sharded-content-addressed-kslab-layout
    lstat-symlink-and-reserved-word-firewall
    checked-hbm-custody-and-prefix-rollback
    exact-disk-byte-budget-conservation
    lock-free-fanout-io-staging-and-atomic-rename))

(defmethod/tracked (engine-specialize (eng (prototype EmmuKvTierDiskStoreEngine.))
                                      (regime (prototype EpistemicServingRegime.)))
  '((strategy . sharded-merkle-disk-kv-warm-boot)
    (parallel-fanout-io? . #t)
    (lstat-nofollow? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EmmuKvTierDiskStoreEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . bounded-lru-disk-kv-cache)
    (parallel-fanout-io? . #t)
    (lstat-nofollow? . #t)))
