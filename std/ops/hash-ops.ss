;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; High-Performance Zero-FFI Hash, Checksum & PRNG Primitives
;;; (`std/ops/hash-ops.ss`, ADR-0187 Wave-8).
;;;
;;; Delegates non-cryptographic hashes to `std/ops/noncrypto-hash-ops.ss` while
;;; preserving exact module-level `.o1` ABI bindings, and adds cryptographic
;;; digest/entropy delegates (`sha256`, `blake2s256`, `blake2b512`, `random-bytes`)
;;; plus the `HashOps.` POO prototype.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-crypto-sha256
                 host-crypto-blake2s256
                 host-crypto-blake2b512)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-entropy-bytes)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (prefix-in "noncrypto-hash-ops.ss" nc.))

(export sha256
        blake2s256
        blake2b512
        random-bytes
        +u64-mask+
        +u32-mask+
        +fnv64-offset+
        +fnv64-prime+
        +sm64-gamma+
        splitmix64-mix
        splitmix64-step
        splitmix64-uniform-open01
        fmix64
        fnv64-mix-u8
        fnv64-mix-u32
        fnv64-mix-u64
        fnv64-mix-le-bytes
        fnv64-mix-int-le
        fnv64-u8vector-range-limbs
        fnv64-u8vector-range
        fnv64-u8vector-striped4
        fnv64-u8vector
        fnv64-u32vector
        fnv64-f32vector-seeded
        fnv64-string
        fnv64-mix-string
        fnv64-dual-lane-128
        fnv64-int-vector
        fnv64-int-vector-salted
        fnv64-prefix-blocks-s32!
        +crc32c-table+
        crc32c-step-u8
        crc32c-subu8vector
        crc32c-u8vector
        crc32c-4lane-digest64
        HashOps.)

(def (sha256 data) (host-crypto-sha256 data))
(def (blake2s256 data) (host-crypto-blake2s256 data))
(def (blake2b512 data) (host-crypto-blake2b512 data))
(def (random-bytes (len : :fixnum)) => :u8vector
  (when (fx< len 0) (error "random-bytes: length must be non-negative" len))
  (host-entropy-bytes len))

(def +u64-mask+     nc.+u64-mask+)
(def +u32-mask+     nc.+u32-mask+)
(def +fnv64-offset+ nc.+fnv64-offset+)
(def +fnv64-prime+  nc.+fnv64-prime+)
(def +sm64-gamma+   nc.+sm64-gamma+)
(def +crc32c-table+ nc.+crc32c-table+)

(def (splitmix64-mix x) (nc.splitmix64-mix x))
(def (splitmix64-step state) (nc.splitmix64-step state))
(def (splitmix64-uniform-open01 state) (nc.splitmix64-uniform-open01 state))
(def (fmix64 h) (nc.fmix64 h))
(def (fnv64-mix-u8 h (b : :fixnum)) (nc.fnv64-mix-u8 h b))
(def (fnv64-mix-u32 h v) (nc.fnv64-mix-u32 h v))
(def (fnv64-mix-u64 h v) (nc.fnv64-mix-u64 h v))
(def (fnv64-mix-le-bytes h (v : :integer) (nbytes : :fixnum)) => :integer (nc.fnv64-mix-le-bytes h v nbytes))
(def (fnv64-mix-int-le h (v : :integer)) => :integer (nc.fnv64-mix-int-le h v))
(def (fnv64-int-vector (vec : :vector) (seed +fnv64-offset+) (mask +u64-mask+)) (nc.fnv64-int-vector vec seed mask))
(def (fnv64-int-vector-salted (salt : :string) (vec : :vector) (seed +fnv64-offset+) (mask +u64-mask+))
  (nc.fnv64-int-vector-salted salt vec seed mask))
(def (fnv64-u8vector-range-limbs (bv : :u8vector) (start : :fixnum) (end : :fixnum) (seed +fnv64-offset+))
  (nc.fnv64-u8vector-range-limbs bv start end seed))
(def (fnv64-u8vector-range (bv : :u8vector) (start : :fixnum) (end : :fixnum) (seed +fnv64-offset+))
  (nc.fnv64-u8vector-range bv start end seed))
(def (fnv64-u8vector-striped4 (bv : :u8vector) (start : :fixnum) (end : :fixnum))
  (nc.fnv64-u8vector-striped4 bv start end))
(def (fnv64-u8vector (bv : :u8vector) (seed +fnv64-offset+)) (nc.fnv64-u8vector bv seed))
(def (fnv64-u32vector (v : :u32vector) (seed +fnv64-offset+)) (nc.fnv64-u32vector v seed))
(def (fnv64-f32vector-seeded (v : :f32vector) (seed +fnv64-offset+)) (nc.fnv64-f32vector-seeded v seed))
(def (fnv64-mix-string seed (s : :string)) (nc.fnv64-mix-string seed s))
(def (fnv64-string (s : :string) (seed +fnv64-offset+)) (nc.fnv64-string s seed))
(def (fnv64-dual-lane-128 (text : :string) (off-b : :integer) (idx-bias : :fixnum) (idx-mul : :fixnum))
  (nc.fnv64-dual-lane-128 text off-b idx-bias idx-mul))
(def (fnv64-prefix-blocks-s32! (all-toks-s32 : :s32vector) (tok-off : :fixnum) (tok-len : :fixnum)
                               (tpb : :fixnum) salt (out-hashes : :u64vector)
                               (out-off : :fixnum) (blk-stride : :fixnum)) => :fixnum
  (nc.fnv64-prefix-blocks-s32! all-toks-s32 tok-off tok-len tpb salt out-hashes out-off blk-stride))
(def (crc32c-step-u8 c (b : :fixnum)) (nc.crc32c-step-u8 c b))
(def (crc32c-subu8vector (buf : :u8vector) (start : :fixnum) (end : :fixnum)) => :fixnum
  (nc.crc32c-subu8vector buf start end))
(def (crc32c-u8vector (buf : :u8vector) (len : :fixnum := -1)) => :fixnum (nc.crc32c-u8vector buf len))
(def (crc32c-4lane-digest64 (src : :u8vector) (len : :fixnum := -1)) (nc.crc32c-4lane-digest64 src len))

(def %ho-sha256 sha256)
(def %ho-blake2s256 blake2s256)
(def %ho-blake2b512 blake2b512)
(def %ho-random-bytes random-bytes)
(def %ho-splitmix64-mix splitmix64-mix)
(def %ho-splitmix64-step splitmix64-step)
(def %ho-splitmix64-u01 splitmix64-uniform-open01)
(def %ho-fmix64 fmix64)
(def %ho-fnv64-u8 fnv64-u8vector)
(def %ho-fnv64-f32 fnv64-f32vector-seeded)
(def %ho-fnv64-str fnv64-string)
(def %ho-fnv64-dual128 fnv64-dual-lane-128)
(def %ho-fnv64-prefix! fnv64-prefix-blocks-s32!)
(def %ho-crc32c-sub crc32c-subu8vector)
(def %ho-crc32c crc32c-u8vector)
(def %ho-crc32c-4lane crc32c-4lane-digest64)

(.def (HashOps. self [AlgorithmEngineBase.])
  feature-name: 'hash-ops
  implementation-name: 'zero-ffi-split-limb-hash-checksum-prng-ops
  sha256: %ho-sha256
  blake2s256: %ho-blake2s256
  blake2b512: %ho-blake2b512
  random-bytes: %ho-random-bytes
  splitmix64-mix: %ho-splitmix64-mix
  splitmix64-step: %ho-splitmix64-step
  splitmix64-uniform-open01: %ho-splitmix64-u01
  fmix64: %ho-fmix64
  fnv64-u8vector: %ho-fnv64-u8
  fnv64-f32vector-seeded: %ho-fnv64-f32
  fnv64-string: %ho-fnv64-str
  fnv64-dual-lane-128: %ho-fnv64-dual128
  fnv64-prefix-blocks-s32!: %ho-fnv64-prefix!
  crc32c-subu8vector: %ho-crc32c-sub
  crc32c-u8vector: %ho-crc32c
  crc32c-4lane-digest64: %ho-crc32c-4lane)
