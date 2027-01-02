;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Little-Endian Binary Codecs, Atomic File I/O & Crash-Atomic Write-Once
;;; Cartridge Serialization (`std/algorithms/content-packstore-cartridge.ss`).
;;;
;;; Extracted per Vyzo `26.02` modularization rules; keeps all 3 `defstruct`s
;;; (`pack-blob-rec`, `pack-entry-rec`, `content-packstore`) in
;;; `std/algorithms/content-packstore.ss` for `.o1` ABI parity.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-subu8vector crc32c-u8vector)
        "stratified-quant.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-file-info-size host-file-info-type
                 host-storage-call-with-input-file host-storage-call-with-output-file
                 host-storage-delete-file host-storage-file-exists?
                 host-storage-file-info host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  content-packstore-fault-count
  reset-content-packstore-fault-count!
  %content-packstore-record-fault-false!
  %put-u32-le!
  %get-u32-le
  %put-u64-le!
  %get-u64-le
  %copy-f32->u8!
  %copy-u8->f32!
  %u8-eq-slice?
  %lstat-info
  %read-file-u8
  %write-atomic-u8s!
  cartridge-save-atomic!
  cartridge-restore!)

(def *content-packstore-fault-count* (make-atomic-fxbox 0))

(def (content-packstore-fault-count) => :fixnum
  (atomic-fxbox-ref *content-packstore-fault-count* (memory-order acquire)))

(def (reset-content-packstore-fault-count!) => :void
  (atomic-fxbox-set! *content-packstore-fault-count* 0 (memory-order release))
  (void))

(def (%content-packstore-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *content-packstore-fault-count* 1 (memory-order relaxed))
  #f)

(def (%put-u32-le! (buf : :u8vector) (off : :fixnum) v) => :void
  (let ((x v))
    (u8vector-set! buf off        (fxand x #xFF))
    (u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right x 8) #xFF))
    (u8vector-set! buf (fx+ off 2) (fxand (fxarithmetic-shift-right x 16) #xFF))
    (u8vector-set! buf (fx+ off 3) (fxand (fxarithmetic-shift-right x 24) #xFF)))
  (void))

(def (%get-u32-le (buf : :u8vector) (off : :fixnum)) => :fixnum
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
            (with-catch %content-packstore-record-fault-false!
              (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp))))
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
            (%lstat-info path))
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
