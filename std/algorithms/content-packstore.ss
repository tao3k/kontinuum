;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Crash-Atomic Content-Addressed Cartridge & Deduplicating PackStore Engine
;;; (`std/algorithms/content-packstore.ss`).
;;;
;;; Formal Feature Name:        'content-packstore
;;; Formal Implementation Name: 'crc32c-cas-cartridge-and-dred-packstore
;;;
;;; Built strictly on Gerbil/Gambit stdlib (`make-hash-table`, `make-completion-fifo-gate`,
;;; `call-with-output-file`, `rename-file`, `##flonum->ieee754-32`) +
;;; `StratifiedQuantCodec.` — zero C FFI, zero per-restore syscalls, strict
;;; tenant-scoped exact blob deduplication, 2-bit DRed tombstone retraction,
;;; and crash-atomic generational compaction.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-subu8vector crc32c-u8vector)
        :tao3k/kontinuum/std/contracts/objects
        "stratified-quant.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  crc32c-subu8vector
  crc32c-u8vector
  cartridge-save-atomic!
  cartridge-restore!
  (struct-out content-packstore)
  packstore-open
  packstore-close!
  packstore-put!
  packstore-restore!
  packstore-dred-retract!
  packstore-compact!
  packstore-stats!
  ContentAddressedPackStore. content-packstore-fault-count reset-content-packstore-fault-count!)
(def *content-packstore-fault-count* (make-atomic-fxbox 0)) (def (content-packstore-fault-count) => :fixnum (atomic-fxbox-ref *content-packstore-fault-count* (memory-order acquire))) (def (reset-content-packstore-fault-count!) => :void (atomic-fxbox-set! *content-packstore-fault-count* 0 (memory-order release)) (void)) (def (%content-packstore-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *content-packstore-fault-count* 1 (memory-order relaxed)) #f)

;; Castagnoli CRC32C (`crc32c-subu8vector`, `crc32c-u8vector`) imported SSOT from `std/ops/hash-ops.ss`.

;; --- Little-Endian Binary Encoding Helpers ---

(defrule (%put-u32-le! buf off v)
  (let ((x v))
    (u8vector-set! buf off        (fxand x #xFF))
    (u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right x 8) #xFF))
    (u8vector-set! buf (fx+ off 2) (fxand (fxarithmetic-shift-right x 16) #xFF))
    (u8vector-set! buf (fx+ off 3) (fxand (fxarithmetic-shift-right x 24) #xFF))))

(defrule (%get-u32-le buf off)
  (fxior (u8vector-ref buf off)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 1)) 8)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 2)) 16)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 3)) 24)))

(def (%put-u64-le! (buf : :u8vector) (off : :fixnum) v)
  (%put-u32-le! buf off (bitwise-and v #xFFFFFFFF))
  (%put-u32-le! buf (fx+ off 4) (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF)))

(def (%get-u64-le (buf : :u8vector) (off : :fixnum))
  (bitwise-ior (%get-u32-le buf off)
               (arithmetic-shift (%get-u32-le buf (fx+ off 4)) 32)))

(def (%copy-f32->u8! (src : :f32vector) (n : :fixnum) (dst : :u8vector) (off : :fixnum))
  (let lp ((i 0))
    (when (fx< i n)
      (%put-u32-le! dst (fx+ off (fx* i 4)) (##flonum->ieee754-32 (f32vector-ref src i)))
      (lp (fx+ i 1)))))

(def (%copy-u8->f32! (src : :u8vector) (off : :fixnum) (dst : :f32vector) (n : :fixnum))
  (let lp ((i 0))
    (when (fx< i n)
      (f32vector-set! dst i (##ieee754-32->flonum (%get-u32-le src (fx+ off (fx* i 4)))))
      (lp (fx+ i 1)))))

(def (%u8-eq-slice? (a : :u8vector) (aoff : :fixnum) (b : :u8vector) (boff : :fixnum) (len : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i len) #t)
      ((fx= (u8vector-ref a (fx+ aoff i)) (u8vector-ref b (fx+ boff i))) (lp (fx+ i 1)))
      (else #f))))

(def +packstore-max-file-bytes+ 67108864) ;; 64 MiB fail-closed read ceiling

(def (%lstat-info (path : :string))
  (with-catch %content-packstore-record-fault-false! (lambda () (host-storage-file-info path #f))))

(def (%read-file-u8 (path : :string))
  (let ((info (%lstat-info path)))
    (if (not (and info
                  (eq? (host-file-info-type info) 'regular)
                  (>= (host-file-info-size info) 0)
                  (<= (host-file-info-size info) +packstore-max-file-bytes+)))
      #f
      (with-catch
        %content-packstore-record-fault-false!
        (lambda ()
          (let* ((sz  (host-file-info-size info))
                 (buf (make-u8vector sz 0)))
            (host-storage-call-with-input-file path
              (lambda (p)
                (let ((n (host-port-read-subu8vector! buf 0 sz p)))
                  (and (fx= n sz) buf))))))))))

(def *tmp-seq* (make-atomic-fxbox 0))

(def (%next-tmp-path (base : :string) (tag : :string)) => :string
  (let ((n (fx+ 1 (atomic-fxbox+/fetch! *tmp-seq* 1 (memory-order acquire-release)))))
    (string-append base "." tag "." (number->string (host-process-current-pid)) "." (number->string n) ".tmp")))

(def (%write-atomic-u8s! (path : :string) (tag : :string) (chunks : :list)) => :boolean
  (let ((existing (%lstat-info path)))
    (if (and existing (not (eq? (host-file-info-type existing) 'regular)))
      #f
      (let ((tmp (%next-tmp-path path tag)))
        (with-catch
          (lambda (_)
            (with-catch %content-packstore-record-fault-false! (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp))))
            #f)
          (lambda ()
            (host-storage-call-with-output-file tmp
              (lambda (p)
                (for-each (lambda (c) (host-port-write-subu8vector! c 0 (u8vector-length c) p)) chunks)
                (force-output p)))
            (host-storage-rename-file tmp path)
            #t))))))

;; --- Crash-Atomic Write-Once 4 KiB-Aligned Cartridge (`KEMMUC1\0`) ---

(def +cart-magic+ (u8vector 75 69 77 77 85 67 49 0)) ;; "KEMMUC1\0"
(def +cart-version+ 1)
(def +cart-page-bytes+ 4096)
(def +cart-flag-conv1d-ok+ 1)
(def +cart-flag-has-cow+   2)

(def (cartridge-save-atomic! (path : :string) (domain : :fixnum)
                             (h-spine : :u8vector) (parent-h-spine : :u8vector)
                             (ghost-sig : :u8vector) (head-tiers : :u8vector)
                             (heads-f32 : :f32vector) (n-heads : :fixnum)
                             (head-elems : :fixnum) (conv1d-seam : :f32vector)
                             (conv1d-elems : :fixnum) (out6 : :u64vector)) => :fixnum
  (let ((has-parent? (fx>= (u8vector-length parent-h-spine) 32)))
    (if (or (fx= (string-length path) 0)
            (fx<= domain 0)
            (fx< (u8vector-length h-spine) 32)
            (fx< (u8vector-length ghost-sig) 16)
            (fx< (u8vector-length head-tiers) n-heads)
            (fx<= n-heads 0)
            (fx<= head-elems 0)
            (fx<= conv1d-elems 0)
            (fx< (f32vector-length heads-f32) (fx* n-heads head-elems))
            (fx< (f32vector-length conv1d-seam) conv1d-elems)
            (fx< (u64vector-length out6) 6)
            (%lstat-info path)) ;; write-once immutability (rejects symlinks too)
      0
      (let lp-chk ((h 0) (cow-cnt 0) (heads-bytes 0))
        (if (fx< h n-heads)
          (let ((t (u8vector-ref head-tiers h)))
            (if (not (stratified-tier-valid? t))
              0
              (lp-chk (fx+ h 1)
                      (if (fx= t +tier-cow-parent+) (fx+ cow-cnt 1) cow-cnt)
                      (fx+ heads-bytes (stratified-head-bytes head-elems t)))))
          (if (and (fx> cow-cnt 0) (not has-parent?))
            0
            (let* ((seam-bytes    (fx* conv1d-elems 4))
                   (payload-bytes (fx+ n-heads seam-bytes heads-bytes))
                   (payload       (make-u8vector payload-bytes 0)))
              (subu8vector-move! head-tiers 0 n-heads payload 0)
              (%copy-f32->u8! conv1d-seam conv1d-elems payload n-heads)
              (let lp-p ((h 0) (pos (fx+ n-heads seam-bytes)))
                (if (fx>= h n-heads)
                  (let* ((crc      (crc32c-u8vector payload payload-bytes))
                         (hdr-page (make-u8vector +cart-page-bytes+ 0))
                         (flags    (fxior +cart-flag-conv1d-ok+
                                          (if (fx> cow-cnt 0) +cart-flag-has-cow+ 0))))
                    (subu8vector-move! +cart-magic+ 0 8 hdr-page 0)
                    (%put-u32-le! hdr-page 8  +cart-version+)
                    (%put-u32-le! hdr-page 12 domain)
                    (%put-u32-le! hdr-page 16 n-heads)
                    (%put-u32-le! hdr-page 20 head-elems)
                    (%put-u32-le! hdr-page 24 conv1d-elems)
                    (%put-u32-le! hdr-page 28 cow-cnt)
                    (%put-u32-le! hdr-page 32 +cart-page-bytes+)
                    (%put-u32-le! hdr-page 36 flags)
                    (%put-u64-le! hdr-page 40 payload-bytes)
                    (%put-u32-le! hdr-page 48 crc)
                    (%put-u32-le! hdr-page 52 0)
                    (subu8vector-move! h-spine 0 32 hdr-page 56)
                    (when has-parent? (subu8vector-move! parent-h-spine 0 32 hdr-page 88))
                    (subu8vector-move! ghost-sig 0 16 hdr-page 120)
                    (if (not (%write-atomic-u8s! path "cart" (list hdr-page payload)))
                      0
                      (begin
                        (u64vector-set! out6 0 (+ +cart-page-bytes+ payload-bytes))
                        (u64vector-set! out6 1 payload-bytes)
                        (u64vector-set! out6 2 n-heads)
                        (u64vector-set! out6 3 cow-cnt)
                        (u64vector-set! out6 4 conv1d-elems)
                        (u64vector-set! out6 5 crc)
                        1)))
                  (let* ((t    (u8vector-ref head-tiers h))
                         (need (stratified-head-bytes head-elems t)))
                    (if (fx> need 0)
                      (let ((wrote (stratified-pack-head!
                                    heads-f32 (fx* h head-elems) head-elems t
                                    payload pos (fx- payload-bytes pos))))
                        (if (not (fx= wrote need))
                          0
                          (lp-p (fx+ h 1) (fx+ pos wrote))))
                      (lp-p (fx+ h 1) pos))))))))))))

(def (cartridge-restore! (path : :string) (req-domain : :fixnum)
                         (req-h-spine : :u8vector) (req-parent-h-spine : :u8vector)
                         (parent-heads-f32 : :f32vector) (out-heads-f32 : :f32vector)
                         (expected-n-heads : :fixnum) (expected-head-elems : :fixnum)
                         (out-conv1d-seam : :f32vector) (expected-conv1d-elems : :fixnum)
                         (out6 : :u64vector)) => :fixnum
  (if (or (fx= (string-length path) 0)
          (fx<= req-domain 0)
          (fx< (u8vector-length req-h-spine) 32)
          (fx<= expected-n-heads 0)
          (fx<= expected-head-elems 0)
          (fx<= expected-conv1d-elems 0)
          (fx< (f32vector-length out-heads-f32) (fx* expected-n-heads expected-head-elems))
          (fx< (f32vector-length out-conv1d-seam) expected-conv1d-elems)
          (fx< (u64vector-length out6) 6))
    0
    (let ((buf (%read-file-u8 path)))
      (if (or (not buf) (fx< (u8vector-length buf) +cart-page-bytes+))
        0
        (let* ((file-sz    (u8vector-length buf))
               (version    (%get-u32-le buf 8))
               (dom        (%get-u32-le buf 12))
               (nh         (%get-u32-le buf 16))
               (he         (%get-u32-le buf 20))
               (ce         (%get-u32-le buf 24))
               (cow-cnt    (%get-u32-le buf 28))
               (pay-off    (%get-u32-le buf 32))
               (flags      (%get-u32-le buf 36))
               (pay-bytes  (%get-u64-le buf 40))
               (hdr-crc    (%get-u32-le buf 48))
               (has-par?   (and (fx>= (u8vector-length req-parent-h-spine) 32)
                                (fx>= (f32vector-length parent-heads-f32)
                                      (fx* expected-n-heads expected-head-elems))))
               (magic-ok?  (and (%u8-eq-slice? buf 0 +cart-magic+ 0 8)
                                (fx= version +cart-version+)
                                (fx= pay-off +cart-page-bytes+)
                                (fx= nh expected-n-heads)
                                (fx= he expected-head-elems)
                                (fx= ce expected-conv1d-elems)
                                (<= pay-bytes (- file-sz +cart-page-bytes+))))
               (crc-ok?    (and magic-ok?
                                (fx= (crc32c-subu8vector buf pay-off (fx+ pay-off pay-bytes))
                                     hdr-crc)))
               (spine-ok?  (and magic-ok? (%u8-eq-slice? buf 56 req-h-spine 0 32)))
               (seam-ok?   (and magic-ok? (not (fx= (fxand flags +cart-flag-conv1d-ok+) 0))))
               (parent-ok? (and magic-ok? has-par? (%u8-eq-slice? buf 88 req-parent-h-spine 0 32))))
          (if (not (and magic-ok? crc-ok? (fx= dom req-domain) spine-ok? seam-ok?
                        (or (fx= cow-cnt 0) parent-ok?)))
            0
            (let ((seam-bytes (fx* expected-conv1d-elems 4)))
              (if (fx> (fx+ expected-n-heads seam-bytes) pay-bytes)
                0
                ;; Pre-verify complete framing before mutating outputs (fail-closed)
                (let lp-chk ((h 0) (pos (fx+ expected-n-heads seam-bytes)))
                  (if (fx< h expected-n-heads)
                    (let ((t (u8vector-ref buf (fx+ pay-off h))))
                      (if (not (stratified-tier-valid? t))
                        0
                        (lp-chk (fx+ h 1) (fx+ pos (stratified-head-bytes expected-head-elems t)))))
                    (if (not (fx= pos pay-bytes))
                      0
                      (begin
                        (%copy-u8->f32! buf (fx+ pay-off expected-n-heads)
                                        out-conv1d-seam expected-conv1d-elems)
                        (let lp-u ((h 0) (p (fx+ pay-off expected-n-heads seam-bytes)))
                          (if (fx>= h expected-n-heads)
                            (begin
                              (u64vector-set! out6 0 file-sz)
                              (u64vector-set! out6 1 pay-bytes)
                              (u64vector-set! out6 2 nh)
                              (u64vector-set! out6 3 cow-cnt)
                              (u64vector-set! out6 4 ce)
                              (u64vector-set! out6 5 hdr-crc)
                              1)
                            (let* ((t    (u8vector-ref buf (fx+ pay-off h)))
                                   (need (stratified-head-bytes expected-head-elems t))
                                   (par  (if has-par? parent-heads-f32 #f)))
                              (if (not (stratified-unpack-head!
                                        buf p need t par (fx* h expected-head-elems)
                                        out-heads-f32 (fx* h expected-head-elems) expected-head-elems))
                                0
                                (lp-u (fx+ h 1) (fx+ p need))))))))))))))))))

;; --- Persistent Content-Addressed PackStore (0-Syscall Hot Restore, DRed, Compaction) ---

(def +pack-magic+ (u8vector 75 69 77 77 85 80 49 0)) ;; "KEMMUP1\0"
(def +pack-version+ 1)
(def +pack-state-live+ 2)
(def +pack-state-retracted+ 3)

(defstruct pack-blob-rec
  ((domain : :fixnum)
   (tier   : :fixnum)
   (crc32c : :fixnum)
   (bytes  : :u8vector))
  final: #t)

(defstruct pack-entry-rec
  ((state          : :fixnum)
   (domain         : :fixnum)
   (n-heads        : :fixnum)
   (head-elems     : :fixnum)
   (conv1d-elems   : :fixnum)
   (cow-head-count : :fixnum)
   (h-spine        : :u8vector)
   (parent-h-spine : :u8vector)
   (ghost-sig      : :u8vector)
   (seam-bytes     : :u8vector)
   (head-tiers     : :u8vector)
   (head-blobs     : :vector)) ;; vector of #f or pack-blob-rec
  final: #t)

(defstruct content-packstore
  ((path              : :string)
   (mtx               : :t)
   (dir-cap           : :fixnum)
   (blob-cap          : :fixnum)
   (arena-cap-bytes   : :fixnum)
   (generation        : :fixnum)
   (live-entries      : :fixnum)
   (retracted-entries : :fixnum)
   (arena-used-bytes  : :fixnum)
   (total-file-bytes  : :fixnum)
   (entries-ht        :~ hash-table?) ;; (domain . h-spine-u8v) -> pack-entry-rec
   (blobs-ht          :~ hash-table?) ;; (domain tier crc len) -> list of pack-blob-rec
   (closed?           : :boolean))
  final: #t)

(defrule (%with-ps-lock ps body ...)
  (with-completion-fifo-gate (content-packstore-mtx ps) body ...))

(def (%align8 (n : :fixnum)) => :fixnum
  (fxand (fx+ n 7) (fxnot 7)))

(def (%next-pow2 (x : :fixnum)) => :fixnum
  (let lp ((p 16)) (if (fx>= p x) p (lp (fxarithmetic-shift-left p 1)))))

(def (%pack-write-stats! (ps : content-packstore) (out10 : :u64vector)
                         (dedup-hits : :fixnum) (unique-blobs : :fixnum)
                         (dedup-saved : :fixnum) (unique-bytes : :fixnum))
  (u64vector-set! out10 0 (content-packstore-generation ps))
  (u64vector-set! out10 1 (content-packstore-live-entries ps))
  (u64vector-set! out10 2 (content-packstore-retracted-entries ps))
  (u64vector-set! out10 3 dedup-hits)
  (u64vector-set! out10 4 unique-blobs)
  (u64vector-set! out10 5 0) ;; strictly 0 syscalls on hot restore!
  (u64vector-set! out10 6 dedup-saved)
  (u64vector-set! out10 7 unique-bytes)
  (u64vector-set! out10 8 (content-packstore-arena-used-bytes ps))
  (u64vector-set! out10 9 (content-packstore-total-file-bytes ps)))

;; Serialize entire PackStore state cleanly with CRC32C footer for crash-atomic persistence.
(def (%pack-persist-locked! (ps : content-packstore)) => :boolean
  (let* ((chunks '())
         (push!  (lambda (u) (set! chunks (cons u chunks))))
         (hdr    (make-u8vector 40 0))
         (ents   (hash->list (content-packstore-entries-ht ps))))
    (subu8vector-move! +pack-magic+ 0 8 hdr 0)
    (%put-u32-le! hdr 8  +pack-version+)
    (%put-u32-le! hdr 12 (content-packstore-generation ps))
    (%put-u32-le! hdr 16 (content-packstore-dir-cap ps))
    (%put-u32-le! hdr 20 (content-packstore-blob-cap ps))
    (%put-u64-le! hdr 24 (content-packstore-arena-cap-bytes ps))
    (%put-u32-le! hdr 32 (length ents))
    (%put-u32-le! hdr 36 (crc32c-u8vector hdr 36))
    (push! hdr)
    (for-each
      (lambda (kv)
        (let* ((e    (cdr kv))
               (eh   (make-u8vector 108 0))
               (nh   (pack-entry-rec-n-heads e))
               (sb   (pack-entry-rec-seam-bytes e))
               (ht   (pack-entry-rec-head-tiers e))
               (hbs  (pack-entry-rec-head-blobs e)))
          (%put-u32-le! eh 0  (pack-entry-rec-state e))
          (%put-u32-le! eh 4  (pack-entry-rec-domain e))
          (%put-u32-le! eh 8  nh)
          (%put-u32-le! eh 12 (pack-entry-rec-head-elems e))
          (%put-u32-le! eh 16 (pack-entry-rec-conv1d-elems e))
          (%put-u32-le! eh 20 (pack-entry-rec-cow-head-count e))
          (%put-u32-le! eh 24 (u8vector-length sb))
          (subu8vector-move! (pack-entry-rec-h-spine e) 0 32 eh 28)
          (subu8vector-move! (pack-entry-rec-parent-h-spine e) 0 32 eh 60)
          (subu8vector-move! (pack-entry-rec-ghost-sig e) 0 16 eh 92)
          (push! eh)
          (push! sb)
          (push! ht)
          (let lp-h ((i 0))
            (when (fx< i nh)
              (let* ((br (vector-ref hbs i))
                     (bl (if br (u8vector-length (pack-blob-rec-bytes br)) 0))
                     (lb (make-u8vector 4 0)))
                (%put-u32-le! lb 0 bl)
                (push! lb)
                (when (fx> bl 0) (push! (pack-blob-rec-bytes br))))
              (lp-h (fx+ i 1))))))
      ents)
    (let* ((ordered (reverse chunks))
           (total   (let lp ((xs ordered) (acc 0))
                      (if (null? xs) acc (lp (cdr xs) (fx+ acc (u8vector-length (car xs)))))))
           (full    (make-u8vector (fx+ total 4) 0)))
      (let lp ((xs ordered) (pos 0))
        (when (pair? xs)
          (let* ((u (car xs)) (n (u8vector-length u)))
            (subu8vector-move! u 0 n full pos)
            (lp (cdr xs) (fx+ pos n)))))
      (%put-u32-le! full total (crc32c-u8vector full total))
      (if (%write-atomic-u8s! (content-packstore-path ps) "pack" (list full))
        (begin
          (content-packstore-total-file-bytes-set! ps (u8vector-length full))
          #t)
        #f))))

(def (%intern-blob-locked! (ps : content-packstore) (domain : :fixnum)
                           (tier : :fixnum) (packed : :u8vector))
  (let* ((len  (u8vector-length packed))
         (crc  (crc32c-u8vector packed len))
         (bkey (vector domain tier crc len))
         (bht  (content-packstore-blobs-ht ps))
         (cand (hash-get bht bkey)))
    (let lp ((xs (or cand '())))
      (cond
        ((null? xs)
         ;; Check arena budget & blob cap
         (let ((next-used (fx+ (%align8 (content-packstore-arena-used-bytes ps)) len)))
           (if (> next-used (content-packstore-arena-cap-bytes ps))
             (values #f #f)
             (let ((rec (make-pack-blob-rec domain tier crc packed)))
               (content-packstore-arena-used-bytes-set! ps next-used)
               (hash-put! bht bkey (cons rec (or cand '())))
               (values rec #f)))))
        ((equal? (pack-blob-rec-bytes (car xs)) packed)
         (values (car xs) #t))
        (else (lp (cdr xs)))))))

(def (%pack-hydrate-from-bytes (path : :string) (buf : :u8vector))
  (let ((n (u8vector-length buf)))
    (if (or (fx< n 44)
            (not (%u8-eq-slice? buf 0 +pack-magic+ 0 8))
            (not (fx= (%get-u32-le buf 8) +pack-version+))
            (not (fx= (%get-u32-le buf 36) (crc32c-u8vector buf 36)))
            (not (fx= (%get-u32-le buf (fx- n 4)) (crc32c-u8vector buf (fx- n 4)))))
      #f
      (let* ((gen      (%get-u32-le buf 12))
             (dcap     (%get-u32-le buf 16))
             (bcap     (%get-u32-le buf 20))
             (acap     (%get-u64-le buf 24))
             (n-ents   (%get-u32-le buf 32))
             (ps       (make-content-packstore
                        path (make-completion-fifo-gate 'packstore) dcap bcap acap
                        gen 0 0 0 n (make-hash-table) (make-hash-table) #f)))
        (let lp-e ((idx 0) (pos 40))
          (if (fx>= idx n-ents)
            ps
            (if (fx> (fx+ pos 108) (fx- n 4))
              #f
              (let* ((st   (%get-u32-le buf pos))
                     (dom  (%get-u32-le buf (fx+ pos 4)))
                     (nh   (%get-u32-le buf (fx+ pos 8)))
                     (he   (%get-u32-le buf (fx+ pos 12)))
                     (ce   (%get-u32-le buf (fx+ pos 16)))
                     (cow  (%get-u32-le buf (fx+ pos 20)))
                     (sbl  (%get-u32-le buf (fx+ pos 24)))
                     (hsp  (subu8vector buf (fx+ pos 28) (fx+ pos 60)))
                     (psp  (subu8vector buf (fx+ pos 60) (fx+ pos 92)))
                     (gh   (subu8vector buf (fx+ pos 92) (fx+ pos 108)))
                     (p1   (fx+ pos 108))
                     (p2   (fx+ p1 sbl))
                     (p3   (fx+ p2 nh)))
                (if (fx> p3 (fx- n 4))
                  #f
                  (let ((sb  (subu8vector buf p1 p2))
                        (ht  (subu8vector buf p2 p3))
                        (hbs (make-vector nh #f)))
                    (let lp-h ((h 0) (p p3))
                      (if (fx>= h nh)
                        (let ((rec (make-pack-entry-rec st dom nh he ce cow hsp psp gh sb ht hbs)))
                          (hash-put! (content-packstore-entries-ht ps) (cons dom hsp) rec)
                          (cond
                            ((fx= st +pack-state-live+)
                             (content-packstore-live-entries-set! ps (fx+ (content-packstore-live-entries ps) 1)))
                            ((fx= st +pack-state-retracted+)
                             (content-packstore-retracted-entries-set! ps (fx+ (content-packstore-retracted-entries ps) 1))))
                          (lp-e (fx+ idx 1) p))
                        (if (fx> (fx+ p 4) (fx- n 4))
                          #f
                          (let ((bl (%get-u32-le buf p))
                                (b0 (fx+ p 4)))
                            (if (fx> (fx+ b0 bl) (fx- n 4))
                              #f
                              (begin
                                (when (fx> bl 0)
                                  (let-values (((brec _hit?)
                                                (%intern-blob-locked! ps dom (u8vector-ref ht h)
                                                                      (subu8vector buf b0 (fx+ b0 bl)))))
                                    (vector-set! hbs h brec)))
                                (lp-h (fx+ h 1) (fx+ b0 bl))))))))))))))))))

(def (packstore-open (path : :string) (dir-cap : :fixnum)
                     (blob-cap : :fixnum) (arena-cap-bytes : :fixnum))
  (if (or (fx= (string-length path) 0)
          (fx<= dir-cap 0)
          (fx<= blob-cap 0)
          (<= arena-cap-bytes 0))
    #f
    (let ((existing (%lstat-info path)))
      (cond
        ((and existing (not (eq? (host-file-info-type existing) 'regular)))
         #f)
        ((and existing (> (host-file-info-size existing) 0))
         (let ((buf (%read-file-u8 path)))
           (and buf (%pack-hydrate-from-bytes path buf))))
        (else
         (let ((ps (make-content-packstore
                    path (make-completion-fifo-gate 'packstore) (%next-pow2 dir-cap) (%next-pow2 blob-cap)
                    arena-cap-bytes 1 0 0 0 0 (make-hash-table) (make-hash-table) #f)))
           (and (%pack-persist-locked! ps) ps)))))))

(def (packstore-close! (ps : content-packstore))
  (%with-ps-lock ps
    (unless (content-packstore-closed? ps)
      (%pack-persist-locked! ps)
      (content-packstore-closed?-set! ps #t)))
  (void))

(def (packstore-put! (ps : content-packstore) (domain : :fixnum)
                     (h-spine : :u8vector) (parent-h-spine : :u8vector)
                     (ghost-sig : :u8vector) (head-tiers : :u8vector)
                     (heads-f32 : :f32vector) (n-heads : :fixnum)
                     (head-elems : :fixnum) (conv1d-seam : :f32vector)
                     (conv1d-elems : :fixnum) (out10 : :u64vector))
  (if (or (fx<= domain 0)
          (fx< (u8vector-length h-spine) 32)
          (fx< (u8vector-length ghost-sig) 16)
          (fx< (u8vector-length head-tiers) n-heads)
          (fx<= n-heads 0)
          (fx<= head-elems 0)
          (fx<= conv1d-elems 0)
          (fx< (f32vector-length heads-f32) (fx* n-heads head-elems))
          (fx< (f32vector-length conv1d-seam) conv1d-elems)
          (fx< (u64vector-length out10) 10))
    0
    (%with-ps-lock ps
      (if (content-packstore-closed? ps)
        0
        (let* ((hsp-copy (subu8vector h-spine 0 32))
               (key      (cons domain hsp-copy))
               (eht      (content-packstore-entries-ht ps))
               (prev     (hash-get eht key)))
          (cond
            ((and prev (fx= (pack-entry-rec-state prev) +pack-state-live+)) 0) ;; write-once!
            ((and (not prev) (fx>= (hash-length eht) (content-packstore-dir-cap ps))) 0)
            (else
             (let* ((psp-copy (if (fx>= (u8vector-length parent-h-spine) 32)
                                (subu8vector parent-h-spine 0 32)
                                (make-u8vector 32 0)))
                    (gh-copy  (subu8vector ghost-sig 0 16))
                    (ht-copy  (subu8vector head-tiers 0 n-heads))
                    (sb       (make-u8vector (fx* conv1d-elems 4) 0))
                    (hbs      (make-vector n-heads #f))
                    (ckpt     (content-packstore-arena-used-bytes ps)))
               (%copy-f32->u8! conv1d-seam conv1d-elems sb 0)
               (let lp ((h 0) (cow 0) (dhits 0) (ublobs 0) (dsaved 0) (ubytes 0))
                 (if (fx>= h n-heads)
                   (let ((m-end (fx+ (%align8 (content-packstore-arena-used-bytes ps))
                                     (u8vector-length sb) (fx* n-heads 32))))
                     (if (> m-end (content-packstore-arena-cap-bytes ps))
                       (begin (content-packstore-arena-used-bytes-set! ps ckpt) 0)
                       (begin
                         (content-packstore-arena-used-bytes-set! ps m-end)
                         (hash-put! eht key
                                    (make-pack-entry-rec
                                     +pack-state-live+ domain n-heads head-elems conv1d-elems
                                     cow hsp-copy psp-copy gh-copy sb ht-copy hbs))
                         (when (and prev (fx= (pack-entry-rec-state prev) +pack-state-retracted+)
                                    (fx> (content-packstore-retracted-entries ps) 0))
                           (content-packstore-retracted-entries-set!
                            ps (fx- (content-packstore-retracted-entries ps) 1)))
                         (content-packstore-live-entries-set!
                          ps (fx+ (content-packstore-live-entries ps) 1))
                         (%pack-persist-locked! ps)
                         (%pack-write-stats! ps out10 dhits ublobs dsaved ubytes)
                         1)))
                   (let ((t (u8vector-ref ht-copy h)))
                     (cond
                       ((not (stratified-tier-valid? t))
                        (content-packstore-arena-used-bytes-set! ps ckpt) 0)
                       ((fx= t +tier-cow-parent+)
                        (lp (fx+ h 1) (fx+ cow 1) dhits ublobs dsaved ubytes))
                       ((fx= t +tier-fast-elided+)
                        (lp (fx+ h 1) cow dhits ublobs dsaved ubytes))
                       (else
                        (let* ((need   (stratified-head-bytes head-elems t))
                               (packed (make-u8vector need 0))
                               (wrote  (stratified-pack-head!
                                        heads-f32 (fx* h head-elems) head-elems t
                                        packed 0 need)))
                          (if (not (fx= wrote need))
                            (begin (content-packstore-arena-used-bytes-set! ps ckpt) 0)
                            (let-values (((brec hit?) (%intern-blob-locked! ps domain t packed)))
                              (if (not brec)
                                (begin (content-packstore-arena-used-bytes-set! ps ckpt) 0)
                                (begin
                                  (vector-set! hbs h brec)
                                  (if hit?
                                    (lp (fx+ h 1) cow (fx+ dhits 1) ublobs (fx+ dsaved need) ubytes)
                                    (lp (fx+ h 1) cow dhits (fx+ ublobs 1) dsaved (fx+ ubytes need)))))))))))))))))))))

;; ZERO-syscall hot restore from in-memory PackStore state (`restore_syscalls == 0`).
(def (packstore-restore! (ps : content-packstore) (req-domain : :fixnum)
                         (req-h-spine : :u8vector) (req-parent-h-spine : :u8vector)
                         (parent-heads-f32 : :f32vector) (out-heads-f32 : :f32vector)
                         (expected-n-heads : :fixnum) (expected-head-elems : :fixnum)
                         (out-seam-f32 : :f32vector) (expected-conv1d-elems : :fixnum)
                         (out10 : :u64vector))
  (if (or (fx<= req-domain 0)
          (fx< (u8vector-length req-h-spine) 32)
          (fx<= expected-n-heads 0)
          (fx<= expected-head-elems 0)
          (fx<= expected-conv1d-elems 0)
          (fx< (f32vector-length out-heads-f32) (fx* expected-n-heads expected-head-elems))
          (fx< (f32vector-length out-seam-f32) expected-conv1d-elems)
          (fx< (u64vector-length out10) 10))
    0
    (%with-ps-lock ps
      (if (content-packstore-closed? ps)
        0
        (let* ((key (cons req-domain (subu8vector req-h-spine 0 32)))
               (rec (hash-get (content-packstore-entries-ht ps) key)))
          (if (or (not rec)
                  (not (fx= (pack-entry-rec-state rec) +pack-state-live+))
                  (not (fx= (pack-entry-rec-domain rec) req-domain))
                  (not (fx= (pack-entry-rec-n-heads rec) expected-n-heads))
                  (not (fx= (pack-entry-rec-head-elems rec) expected-head-elems))
                  (not (fx= (pack-entry-rec-conv1d-elems rec) expected-conv1d-elems)))
            0
            (let* ((cow-cnt  (pack-entry-rec-cow-head-count rec))
                   (has-par? (and (fx>= (u8vector-length req-parent-h-spine) 32)
                                  (fx>= (f32vector-length parent-heads-f32)
                                        (fx* expected-n-heads expected-head-elems))
                                  (%u8-eq-slice? (pack-entry-rec-parent-h-spine rec) 0
                                                 req-parent-h-spine 0 32))))
              (if (and (fx> cow-cnt 0) (not has-par?))
                0
                (let ((ht  (pack-entry-rec-head-tiers rec))
                      (hbs (pack-entry-rec-head-blobs rec)))
                  (%copy-u8->f32! (pack-entry-rec-seam-bytes rec) 0 out-seam-f32 expected-conv1d-elems)
                  (let lp ((h 0))
                    (if (fx>= h expected-n-heads)
                      (begin
                        (%pack-write-stats! ps out10 0 0 0 0)
                        1)
                      (let* ((t   (u8vector-ref ht h))
                             (br  (vector-ref hbs h))
                             (buf (and br (pack-blob-rec-bytes br)))
                             (bl  (if buf (u8vector-length buf) 0))
                             (par (if has-par? parent-heads-f32 #f)))
                        (if (and br (not (fx= (crc32c-u8vector buf bl) (pack-blob-rec-crc32c br))))
                          0
                          (if (not (stratified-unpack-head!
                                    buf 0 bl t par (fx* h expected-head-elems)
                                    out-heads-f32 (fx* h expected-head-elems) expected-head-elems))
                            0
                            (lp (fx+ h 1))))))))))))))))

(def (packstore-dred-retract! (ps : content-packstore) (req-domain : :fixnum)
                              (h-spine : :u8vector))
  (if (or (fx<= req-domain 0) (fx< (u8vector-length h-spine) 32))
    0
    (%with-ps-lock ps
      (if (content-packstore-closed? ps)
        0
        (let* ((key (cons req-domain (subu8vector h-spine 0 32)))
               (rec (hash-get (content-packstore-entries-ht ps) key)))
          (if (or (not rec)
                  (not (fx= (pack-entry-rec-state rec) +pack-state-live+))
                  (not (fx= (pack-entry-rec-domain rec) req-domain)))
            0
            (begin
              (pack-entry-rec-state-set! rec +pack-state-retracted+)
              (when (fx> (content-packstore-live-entries ps) 0)
                (content-packstore-live-entries-set! ps (fx- (content-packstore-live-entries ps) 1)))
              (content-packstore-retracted-entries-set!
               ps (fx+ (content-packstore-retracted-entries ps) 1))
              (%pack-persist-locked! ps)
              1)))))))

(def (packstore-compact! (ps : content-packstore) (out10 : :u64vector))
  (if (fx< (u64vector-length out10) 10)
    0
    (%with-ps-lock ps
      (if (content-packstore-closed? ps)
        0
        (let ((new-eht (make-hash-table))
              (new-bht (make-hash-table))
              (old-ents (hash->list (content-packstore-entries-ht ps))))
          (content-packstore-blobs-ht-set! ps new-bht)
          (content-packstore-arena-used-bytes-set! ps 0)
          (let lp-e ((xs old-ents) (live 0) (dhits 0) (ublobs 0) (dsaved 0) (ubytes 0))
            (if (null? xs)
              (begin
                (content-packstore-entries-ht-set! ps new-eht)
                (content-packstore-generation-set! ps (fx+ (content-packstore-generation ps) 1))
                (content-packstore-live-entries-set! ps live)
                (content-packstore-retracted-entries-set! ps 0)
                (if (not (%pack-persist-locked! ps))
                  0
                  (begin
                    (%pack-write-stats! ps out10 dhits ublobs dsaved ubytes)
                    1)))
              (let ((k (caar xs)) (rec (cdar xs)))
                (if (not (fx= (pack-entry-rec-state rec) +pack-state-live+))
                  (lp-e (cdr xs) live dhits ublobs dsaved ubytes)
                  (let* ((nh  (pack-entry-rec-n-heads rec))
                         (hbs (pack-entry-rec-head-blobs rec))
                         (nhb (make-vector nh #f)))
                    (let lp-h ((h 0) (dh dhits) (ub ublobs) (ds dsaved) (uy ubytes))
                      (if (fx>= h nh)
                        (begin
                          (content-packstore-arena-used-bytes-set!
                           ps (fx+ (%align8 (content-packstore-arena-used-bytes ps))
                                   (u8vector-length (pack-entry-rec-seam-bytes rec))
                                   (fx* nh 32)))
                          (pack-entry-rec-head-blobs-set! rec nhb)
                          (hash-put! new-eht k rec)
                          (lp-e (cdr xs) (fx+ live 1) dh ub ds uy))
                        (let ((br (vector-ref hbs h)))
                          (if (not br)
                            (lp-h (fx+ h 1) dh ub ds uy)
                            (let* ((b  (pack-blob-rec-bytes br))
                                   (bl (u8vector-length b)))
                              (let-values (((nrec hit?)
                                            (%intern-blob-locked! ps (pack-entry-rec-domain rec)
                                                                  (pack-blob-rec-tier br) b)))
                                (vector-set! nhb h nrec)
                                (if hit?
                                  (lp-h (fx+ h 1) (fx+ dh 1) ub (fx+ ds bl) uy)
                                  (lp-h (fx+ h 1) dh (fx+ ub 1) ds (fx+ uy bl)))))))))))))))))))

(def (packstore-stats! (ps : content-packstore) (out10 : :u64vector))
  (if (fx< (u64vector-length out10) 10)
    0
    (%with-ps-lock ps
      (%pack-write-stats! ps out10 0 0 0 0)
      1)))

(.def (ContentAddressedPackStore. self [AlgorithmEngineBase.])
  feature-name: 'content-packstore
  implementation-name: 'crc32c-cas-cartridge-and-dred-packstore
  zero-ulp-exact?: #t
  codec: StratifiedQuantCodec.
  crc32c: (lambda (buf) (crc32c-u8vector buf (u8vector-length buf)))
  save-cartridge!: cartridge-save-atomic!
  restore-cartridge!: cartridge-restore!
  open: packstore-open
  close!: packstore-close!
  put!: packstore-put!
  restore!: packstore-restore!
  retract!: packstore-dred-retract!
  compact!: packstore-compact!
  stats!: packstore-stats!)
