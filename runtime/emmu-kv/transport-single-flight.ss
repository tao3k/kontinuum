;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0175: Native Scheme Bi-Temporal Merkle KV Chain, Composite Single-Flight
;;; SHA-256 Key, Pluggable Transport Driver Selection & Platform Name
;;; (`runtime/emmu-kv/transport-single-flight.ss`).
;;;
;;; Replaces 6 C FFI bindings (`c-kont-mkv-compute-chain`, `c-kont-sf-compute-key`,
;;; `c-kont-tp-probe-host-caps`, `c-kont-tp-select-driver`, `c-kont-tp-driver-name`,
;;; `c-kont-platform-name`) and physically deletes `csrc/core/merkle_kv_chain.c`,
;;; `csrc/core/single_flight_and_transport.c`, and `csrc/include/kont_single_flight.h`.
;;; Uses Gerbil Standard Library `:std/crypto/digest`, `:std/crypto/hmac`, and
;;; `:std/vector/u8vector` directly.

(import :std/sync/atomic
        :std/vector/u8vector
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-arch-name
                 host-os-port-system-os-tag)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-hmac-sha256 host-crypto-sha256))

(export
  +tp-reject-no-aead+
  +tp-shm-batch+
  +tp-rdma-tb5+
  +tp-io-uring-ktls+
  +tp-posix-tcp-aead+
  +tp-mtls-bit31+
  mkv-compute-chain!
  sf-compute-key!
  hkdf-sha256-kat-ok?
  tp-probe-host-caps!
  tp-select-driver
  tp-driver-name
  set-host-platform-resolver!
  host-platform-name)

(def +mkv-max-blocks+        4096)
(def +tp-reject-no-aead+     0)
(def +tp-shm-batch+          1)
(def +tp-rdma-tb5+           2)
(def +tp-io-uring-ktls+      3)
(def +tp-posix-tcp-aead+     4)
(def +tp-mtls-bit31+         5)
(def +tp-bypass-min-bytes+   65536)
(def +oh-min-bulk-bytes+     16384)

(def +mkv-dom-bytes+ (string->utf8 "kont-mkv-v1"))
(def +sf-dom-bytes+  (string->utf8 "kont-sf-v1"))

;; RFC 5869 Appendix A.1 HKDF-SHA256 Known-Answer Self-Test (IKM=22x0x0b,
;; salt=0x00..0x0c, info=0xf0..0xf9, L=32 => PRK + OKM[0..31]).
(def +hkdf-a1-ikm+  (make-u8vector 22 #x0b))
(def +hkdf-a1-salt+ (u8vector #x00 #x01 #x02 #x03 #x04 #x05 #x06 #x07 #x08 #x09 #x0a #x0b #x0c))
(def +hkdf-a1-info+ (u8vector #xf0 #xf1 #xf2 #xf3 #xf4 #xf5 #xf6 #xf7 #xf8 #xf9 #x01))
(def +hkdf-a1-okm32+
  (u8vector #x3c #xb2 #x5f #x25 #xfa #xac #xd5 #x7a #x90 #x43 #x4f #x64 #xd0 #x36 #x2f #x2a
            #x2d #x2d #x0a #x90 #xcf #x1a #x5a #x4c #x5d #xb0 #x2d #x56 #xec #xc4 #xc5 #xbf))

(def (hkdf-sha256-kat-ok?) => :boolean
  (let* ((prk (host-crypto-hmac-sha256 +hkdf-a1-salt+ +hkdf-a1-ikm+))
         (okm (host-crypto-hmac-sha256 prk +hkdf-a1-info+)))
    (equal? okm +hkdf-a1-okm32+)))

(def +u64-max+ #xFFFFFFFFFFFFFFFF)
(def +u32-max+ #xFFFFFFFF)

(def (%valid-u64? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +u64-max+)))

(def (%valid-u32? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +u32-max+)))

(def (mkv-compute-chain! model-digest (quant-mode : :fixnum) (count : :fixnum)
                         (zones-u32 : :u32vector) (digs-u64 : :u64vector)
                         (out-u8 : :u8vector))
  (cond
   ((or (not (%valid-u64? model-digest))
        (not (%valid-u32? quant-mode)))
    0)
   ((fx= count 0) 1)
   ((or (fx< count 0)
        (fx> count +mkv-max-blocks+)
        (fx> count (u32vector-length zones-u32))
        (fx> count (u64vector-length digs-u64))
        (fx> (fx* count 32) (u8vector-length out-u8)))
    0)
   (else
    (let ((seed-buf (make-u8vector 23 0))
          (step-buf (make-u8vector 44 0)))
      (subu8vector-move! +mkv-dom-bytes+ 0 11 seed-buf 0)
      (u8vector-u64-set! seed-buf 11 (bitwise-and model-digest #xFFFFFFFFFFFFFFFF) big)
      (u8vector-u32-set! seed-buf 19 (bitwise-and quant-mode #xFFFFFFFF) big)
      (let lp ((i 0) (prev (host-crypto-sha256 seed-buf)))
        (if (fx>= i count)
          1
          (begin
            (subu8vector-move! prev 0 32 step-buf 0)
            (u8vector-u32-set! step-buf 32 (u32vector-ref zones-u32 i) big)
            (u8vector-u64-set! step-buf 36 (u64vector-ref digs-u64 i) big)
            (let ((dst (host-crypto-sha256 step-buf)))
              (subu8vector-move! dst 0 32 out-u8 (fx* i 32))
              (lp (fx+ i 1) dst)))))))))

(def (sf-compute-key! (zone-root32 : :u8vector) edb-digest model-digest
                      (quant-mode : :fixnum) (decode-flags : :fixnum)
                      seed fact-kt (out-key32 : :u8vector))
  (if (or (fx< (u8vector-length zone-root32) 32)
          (fx< (u8vector-length out-key32) 32)
          (not (%valid-u64? edb-digest))
          (not (%valid-u64? model-digest))
          (not (%valid-u32? quant-mode))
          (not (%valid-u32? decode-flags))
          (not (%valid-u64? seed))
          (not (%valid-u64? fact-kt)))
    0
    (let ((buf (make-u8vector 82 0)))
      (subu8vector-move! +sf-dom-bytes+ 0 10 buf 0)
      (subu8vector-move! zone-root32 0 32 buf 10)
      (u8vector-u64-set! buf 42 (bitwise-and edb-digest #xFFFFFFFFFFFFFFFF) big)
      (u8vector-u64-set! buf 50 (bitwise-and model-digest #xFFFFFFFFFFFFFFFF) big)
      (u8vector-u32-set! buf 58 (bitwise-and quant-mode #xFFFFFFFF) big)
      (u8vector-u32-set! buf 62 (bitwise-and decode-flags #xFFFFFFFF) big)
      (u8vector-u64-set! buf 66 (bitwise-and seed #xFFFFFFFFFFFFFFFF) big)
      (u8vector-u64-set! buf 74 (bitwise-and fact-kt #xFFFFFFFFFFFFFFFF) big)
      (let ((d (host-crypto-sha256 buf)))
        (subu8vector-move! d 0 32 out-key32 0)
        1))))

(def (tp-probe-host-caps! (out12 : :s32vector) (aead-ok? : :boolean))
  (if (fx< (s32vector-length out12) 12)
    0
    (let ((aead (if aead-ok? 1 0))
          (hkdf (if (hkdf-sha256-kat-ok?) 1 0)))
      (let clr ((i 0))
        (when (fx< i 12)
          (s32vector-set! out12 i 0)
          (clr (fx+ i 1))))
      (s32vector-set! out12 8  1)
      (s32vector-set! out12 9  aead)
      (s32vector-set! out12 10 (if (and (fx= aead 1) (fx= hkdf 1)) 1 0))
      (s32vector-set! out12 11 aead)
      1)))

(def (%tp-bypass-admissible? (caps12 : :s32vector) (off : :fixnum)
                             (require-aead : :fixnum) payload-bytes)
  (and (not (fx= (s32vector-ref caps12 off) 0))
       (not (fx= (s32vector-ref caps12 (fx+ off 1)) 0))
       (not (fx= (s32vector-ref caps12 (fx+ off 2)) 0))
       (or (fx= require-aead 0) (not (fx= (s32vector-ref caps12 (fx+ off 3)) 0)))
       (>= payload-bytes +tp-bypass-min-bytes+)))

(def (tp-select-driver (shm-eligible : :fixnum) (require-aead : :fixnum)
                       (caps12 : :s32vector) (mtls-eligible : :fixnum)
                       payload-bytes (slab-count : :fixnum))
  (cond
   ((or (fx< (s32vector-length caps12) 12)
        (not (exact-integer? payload-bytes))
        (< payload-bytes 0)
        (fx< slab-count 0))
    +tp-reject-no-aead+)
   ((not (fx= shm-eligible 0))         +tp-shm-batch+)
   ((%tp-bypass-admissible? caps12 0 require-aead payload-bytes) +tp-rdma-tb5+)
   ((%tp-bypass-admissible? caps12 4 require-aead payload-bytes) +tp-io-uring-ktls+)
   ((and (not (fx= (s32vector-ref caps12 8) 0))
         (not (fx= (s32vector-ref caps12 9) 0))
         (not (fx= (s32vector-ref caps12 10) 0))
         (or (fx= require-aead 0) (not (fx= (s32vector-ref caps12 11) 0)))
         (or (>= payload-bytes +oh-min-bulk-bytes+) (fx>= slab-count 2)))
    +tp-posix-tcp-aead+)
   ((and (not (fx= mtls-eligible 0))
         (or (fx= require-aead 0)
             (and (not (fx= (s32vector-ref caps12 10) 0))
                  (not (fx= (s32vector-ref caps12 11) 0)))))
    +tp-mtls-bit31+)
   (else                               +tp-reject-no-aead+)))

(def (tp-driver-name (driver-id : :fixnum)) => :string
  (case driver-id
    ((1) "shm-batch")
    ((2) "rdma-tb5")
    ((3) "io-uring-ktls")
    ((4) "posix-striped-tcp-aes256gcm")
    ((5) "mtls-bit31")
    (else "reject-no-aead")))

;; Pluggable multi-platform host identity resolver (`REQ-DELC-61`):
;; Eliminates hardcoded Darwin/Apple-Silicon compile-time lock-in; runtime
;; platforms (Metal/CUDA/ROCm/Vulkan/Ascend/CPU-SIMD) install their POO resolver
;; via `set-host-platform-resolver!`, falling back to portable `(system-type)`.
(def %host-platform-resolver-b (make-atomic-box #f))

(def (set-host-platform-resolver! fn)
  (atomic-box-set! %host-platform-resolver-b (and (procedure? fn) fn) 'release)
  (void))

(def (host-platform-name) => :string
  (let ((fn (atomic-box-ref %host-platform-resolver-b 'acquire)))
    (if (procedure? fn)
      (let ((res (fn)))
        (if (and (string? res) (fx> (string-length (:- res :string)) 0))
          (:- res :string)
          "posix-generic"))
      (let* ((arch (symbol->string (host-os-port-arch-name)))
             (os   (symbol->string (host-os-port-system-os-tag))))
        (string-append arch "-" os)))))
