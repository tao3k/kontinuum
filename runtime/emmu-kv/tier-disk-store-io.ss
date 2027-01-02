;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: `:tao3k/kontinuum/runtime/emmu-kv/tier-disk-store-io`
;;; File: `runtime/emmu-kv/tier-disk-store-io.ss`
;;;
;;; Pure-Scheme Tier-3 Disk Store Binary Codec, Fault Accounting,
;;; No-Follow Regular-File I/O, and Chained Block-Key Hashing Helpers
;;; (extracted from `tier-disk-store.ss` per Vyzo 26.02 modularity).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode u8-slice=?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-file-info-size host-file-info-type
                 host-storage-call-with-input-file host-storage-call-with-output-file
                 host-storage-create-directory* host-storage-delete-file
                 host-storage-file-info)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  tier-disk-store-fault-count
  reset-tier-disk-store-fault-count!
  %tier-disk-store-record-fault!
  %tier-disk-store-record-fault-false!
  %tier-disk-store-record-fault-empty-list!
  +kslab-magic+
  +kslab-version+
  +hdr-bytes+
  +domain-root-tag+
  %hex-encode
  %put-le32!
  %get-le32
  %u8-eq?
  %lower-hex-char?
  %valid-hex-str?
  %key-slice-valid?
  %lstat-info
  %regular-file-exists?
  %regular-file-size
  %unlink-quiet!
  %ensure-dir!
  %read-regular-file-nofollow
  %stage-temp-file-raw!
  %tok-length
  %tok-ref
  %domain-root-u8-raw
  %chain-block-key-u8)

(def *tier-disk-store-fault-count* (make-atomic-fxbox 0))

(def (tier-disk-store-fault-count) => :fixnum
  (atomic-fxbox-ref *tier-disk-store-fault-count* (memory-order acquire)))

(def (reset-tier-disk-store-fault-count!) => :void
  (atomic-fxbox-set! *tier-disk-store-fault-count* 0 (memory-order release))
  (void))

(def (%tier-disk-store-record-fault! _e)
  (atomic-fxbox-fetch-add! *tier-disk-store-fault-count* 1 (memory-order relaxed))
  (void))

(def (%tier-disk-store-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *tier-disk-store-fault-count* 1 (memory-order relaxed))
  #f)

(def (%tier-disk-store-record-fault-empty-list! _e) => :list
  (atomic-fxbox-fetch-add! *tier-disk-store-fault-count* 1 (memory-order relaxed))
  '())

(def +kslab-magic+     (string->bytes "KONTSLB1"))
(def +kslab-version+   1)
(def +hdr-bytes+       64)
(def +domain-root-tag+ (string->bytes "KONT_KV_DISK_V1"))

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

;; Stage `hdr` + `payload` into a unique temp file inside `sdir`.
;; Cleans up the temp file on any write error so zero orphan `.tmp.*` remain.
;; Returns temp path string on success, or `#f` on error.
(def (%stage-temp-file-raw! (sdir : :string) tmp-seq-b (hdr : :u8vector) (payload : :u8vector))
  (if (not (%ensure-dir! sdir))
    #f
    (let* ((seq (atomic-fxbox-fetch-add! tmp-seq-b 1 (memory-order relaxed)))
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
             (%unlink-quiet! tmp))))))))

(def (%tok-length toks)
  (cond ((u32vector? toks) (u32vector-length toks))
        ((s32vector? toks) (s32vector-length toks))
        ((vector? toks)    (vector-length toks))
        (else 0)))

(def (%tok-ref toks (i : :fixnum))
  (cond ((u32vector? toks) (u32vector-ref toks i))
        ((s32vector? toks) (s32vector-ref toks i))
        (else (vector-ref toks i))))

(def (%domain-root-u8-raw (kv-dtype : :fixnum) (state-kind : :fixnum)
                          (block-bytes : :fixnum) (tokens-per-block : :fixnum)
                          model-fp)
  (let* ((fp-u8 (cond ((string? model-fp)   (string->bytes model-fp))
                      ((u8vector? model-fp) model-fp)
                      ((fixnum? model-fp)   (string->bytes (number->string model-fp)))
                      (else                 (string->bytes ""))))
         (tag-len (u8vector-length +domain-root-tag+))
         (fp-len  (u8vector-length fp-u8))
         (buf     (make-u8vector (fx+ tag-len (fx+ 16 fp-len)) 0)))
    (subu8vector-move! +domain-root-tag+ 0 tag-len buf 0)
    (%put-le32! buf tag-len          kv-dtype)
    (%put-le32! buf (fx+ tag-len 4)  state-kind)
    (%put-le32! buf (fx+ tag-len 8)  block-bytes)
    (%put-le32! buf (fx+ tag-len 12) tokens-per-block)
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
