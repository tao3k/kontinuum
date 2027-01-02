;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Verification for RFC-5869 HKDF-SHA256
;;; Tenant Key Derivation & 284-Byte Authenticated Graft Capsule Codec
;;; (`std/algorithms/epistemic-fabric-codec.ss`).

(import :std/test
        :std/vector/u8vector
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-hmac-sha256)
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-codec)

(export epistemic-fabric-codec-pure-pbt-test)

(def epistemic-fabric-codec-pure-pbt-test
  (test-suite "EMMU Streaming Fabric HKDF & Authenticated Graft Capsule Codec Pure PBT"
    (test-case "Exact u32/u64 bounds, constant-time 32B equality, and non-zero MAC digest"
      (check (efg-u64-exact? 0) => #t)
      (check (efg-u64-exact? #xFFFFFFFFFFFFFFFF) => #t)
      (check (efg-u64-exact? -1) => #f)
      (check (efg-u64-exact? #x10000000000000000) => #f)
      (check (efg-u64-exact? 1.5) => #f)
      (check (efg-u32-exact? 0) => #t)
      (check (efg-u32-exact? #xFFFFFFFF) => #t)
      (check (efg-u32-exact? -1) => #f)
      (check (efg-u32-exact? #x100000000) => #f)
      ;; Constant-time 32-byte MAC equality
      (let ((a (make-u8vector 40 0))
            (b (make-u8vector 40 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 32))
          (u8vector-set! a (fx+ 4 i) (fx+ i 1))
          (u8vector-set! b (fx+ 8 i) (fx+ i 1)))
        (check (efg-ct-eq32? a 4 b 8) => #t)
        (u8vector-set! b 39 (fxxor (u8vector-ref b 39) 1))
        (check (efg-ct-eq32? a 4 b 8) => #f)
        ;; Out-of-bounds offset fails closed
        (check (efg-ct-eq32? a 10 b 8) => #f)
        (check (efg-ct-eq32? a 4 b 10) => #f))
      ;; Non-zero MAC digest u64 (zero maps to 1)
      (let ((z (make-u8vector 16 0)))
        (check (efg-mac-digest-u64 z 0) => 1)
        (u8vector-u64-set! z 8 #x0102030405060708 big)
        (check (efg-mac-digest-u64 z 8) => #x0102030405060708)))

    (test-case "RFC-5869 HKDF-SHA256 tenant key derivation enforces domain/epoch isolation"
      (let* ((sec (make-u8vector 32 42))
             (k1  (efg-derive-tenant-key sec 1 0 999))
             (k1b (efg-derive-tenant-key sec 1 0 999))
             (k2  (efg-derive-tenant-key sec 2 0 999))
             (k3  (efg-derive-tenant-key sec 1 1 999))
             (k4  (efg-derive-tenant-key sec 1 0 1000)))
        (check (u8vector? k1) => #t)
        (check (u8vector-length k1) => 32)
        (check (efg-ct-eq32? k1 0 k1b 0) => #t)
        (check (efg-ct-eq32? k1 0 k2 0) => #f)
        (check (efg-ct-eq32? k1 0 k3 0) => #f)
        (check (efg-ct-eq32? k1 0 k4 0) => #f)
        ;; Fail-closed validation
        (check (efg-derive-tenant-key (make-u8vector 15 1) 1 0 999) => #f)
        (check (efg-derive-tenant-key "not-u8" 1 0 999) => #f)
        (check (efg-derive-tenant-key sec 0 0 999) => #f)
        (check (efg-derive-tenant-key sec 1 -1 999) => #f)
        (check (efg-derive-tenant-key sec 1 0 -1) => #f)))

    (test-case "284-byte authenticated graft capsule packing, parent DAG verification, and MAC check"
      (let* ((sec    (make-u8vector 32 91))
             (tkey   (efg-derive-tenant-key sec 7 3 777777))
             (spine  (make-u8vector 32 13))
             (dirty  (make-u8vector 32 29))
             (toks   (u32vector 101 202 303 404 505))
             (pars   (u32vector 0 0 1 1 3))
             (cap    (efg-pack-graft-capsule tkey 7 3 500 2 spine 64 toks pars dirty)))
        (check (u8vector? cap) => #t)
        (check (u8vector-length cap) => +efg-compact-graft-bytes+)
        ;; Magic "DLG6" + AEAD flag + big-endian fields
        (check (u8vector-ref cap 0) => 68)
        (check (u8vector-ref cap 3) => 54)
        (check (u8vector-u32-ref cap 4 big) => (fxior 2 +efg-graft-flag-aead+))
        (check (u8vector-u64-ref cap 8 big) => 7)
        (check (u8vector-u64-ref cap 16 big) => 3)
        (check (u8vector-u64-ref cap 24 big) => 500)
        (check (u8vector-u64-ref cap 64 big) => 64)
        (check (u8vector-u32-ref cap 72 big) => 5)
        (check (u8vector-u32-ref cap 76 big) => 101)
        (check (u8vector-u32-ref cap 92 big) => 505)
        ;; Packed nibble parent DAG verification (odd & even indices)
        (check (efg-verify-parents-16b cap 204 5) => #t)
        (check (efg-verify-parents-16b cap 204 0) => #f)
        (check (efg-verify-parents-16b cap 204 33) => #f)
        ;; Recompute HMAC-SHA256 over first 252 bytes and verify constant-time equality
        (let ((mac (host-crypto-hmac-sha256 tkey (subu8vector cap 0 +efg-graft-mac-offset+))))
          (check (efg-ct-eq32? cap +efg-graft-mac-offset+ mac 0) => #t))
        ;; Corrupt packed parent nibble to cyclic/forward edge -> rejected
        (let ((bad-cap (u8vector-copy cap)))
          (u8vector-set! bad-cap 204 #x20) ;; p[0]=0, p[1]=2 >= 1
          (check (efg-verify-parents-16b bad-cap 204 5) => #f)
          (u8vector-set! bad-cap 204 #x01) ;; p[0]=1 != 0
          (check (efg-verify-parents-16b bad-cap 204 5) => #f))
        ;; Fail-closed capsule packing on invalid parents, bounds, and short buffers
        (check (efg-pack-graft-capsule tkey 7 3 500 0 spine 0 toks (u32vector 1 0 1 1 3) dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 0 spine 0 toks (u32vector 0 1 1 1 3) dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 0 spine 0 (make-u32vector 17 1)
                                       (u32vector 0 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 16) dirty) => #f)
        (check (efg-pack-graft-capsule (make-u8vector 16 0) 7 3 500 0 spine 0 toks pars dirty) => #f)
        (check (efg-pack-graft-capsule tkey 0 3 500 0 spine 0 toks pars dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 -1 500 0 spine 0 toks pars dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 -1 0 spine 0 toks pars dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 -1 spine 0 toks pars dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 0 (make-u8vector 8 0) 0 toks pars dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 0 spine -1 toks pars dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 0 spine 0 (make-u32vector 0) pars dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 0 spine 0 (make-u32vector 33 1) (make-u32vector 33 0) dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 0 spine 0 toks (u32vector 0 0) dirty) => #f)
        (check (efg-pack-graft-capsule tkey 7 3 500 0 spine 0 toks pars (make-u8vector 8 0)) => #f)))))
