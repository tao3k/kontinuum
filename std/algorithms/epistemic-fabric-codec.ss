;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/epistemic-fabric-codec
;;; Pure-Scheme RFC-5869 HKDF-SHA256 tenant key derivation and wire-exact
;;; 284-byte authenticated speculative tree graft capsule codec.
;;; Strictly ZERO C/FFI imports, ZERO `Any`.

(import :std/vector/u8vector
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-hmac-sha256))

(export
  +efg-compact-graft-bytes+
  +efg-graft-mac-offset+
  +efg-graft-max-tree-len+
  +efg-graft-flag-aead+
  efg-u64-exact?
  efg-u32-exact?
  efg-ct-eq32?
  efg-mac-digest-u64
  efg-verify-parents-16b
  efg-derive-tenant-key
  efg-pack-graft-capsule)

(declare (block) (standard-bindings) (extended-bindings))

(def +efg-compact-graft-bytes+ 284)
(def +efg-graft-mac-offset+    252)
(def +efg-graft-max-tree-len+  32)
(def +efg-graft-flag-aead+     1)
(def +efg-max-u64+             #xFFFFFFFFFFFFFFFF)
(def +efg-max-u32+             #xFFFFFFFF)

(def +efg-graft-magic+ (u8vector 68 76 71 54)) ;; "DLG6"
(def +efg-kdf-info+    (string->utf8 "delc-weaver-p6-v1"))

(def (efg-u64-exact? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +efg-max-u64+)))

(def (efg-u32-exact? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +efg-max-u32+)))

;; Constant-time 32-byte MAC equality (zero early-exit timing oracle).
(def (efg-ct-eq32? (a : :u8vector) (a-off : :fixnum)
                   (b : :u8vector) (b-off : :fixnum)) => :boolean
  (if (or (fx< (u8vector-length a) (fx+ a-off 32))
          (fx< (u8vector-length b) (fx+ b-off 32)))
    #f
    (let lp ((i 0) (diff 0))
      (if (fx>= i 32)
        (fx= diff 0)
        (lp (fx+ i 1)
            (fxior diff
                   (fxxor (u8vector-ref a (fx+ a-off i))
                          (u8vector-ref b (fx+ b-off i)))))))))

(def (efg-mac-digest-u64 (frame : :u8vector) (off : :fixnum)) => :integer
  (let ((v (u8vector-u64-ref frame off big)))
    (if (= v 0) 1 v)))

;; RFC-5869 HKDF-SHA256 tenant capability key aligned with zero-trust ensemble.
(def (efg-derive-tenant-key master-secret (domain-tag : :fixnum)
                            (lease-epoch : :fixnum) model-digest)
  (if (or (not (u8vector? master-secret))
          (fx< (u8vector-length master-secret) 16)
          (fx<= domain-tag 0)
          (fx< lease-epoch 0)
          (not (efg-u64-exact? model-digest)))
    #f
    (let ((salt (make-u8vector 16 0))
          (info (make-u8vector 26 0)))
      (u8vector-u64-set! salt 0 domain-tag big)
      (u8vector-u64-set! salt 8 lease-epoch big)
      (subu8vector-move! +efg-kdf-info+ 0 17 info 0)
      (u8vector-u64-set! info 17 model-digest big)
      (u8vector-set! info 25 1)
      (host-crypto-hmac-sha256 (host-crypto-hmac-sha256 salt master-secret) info))))

(def (%efg-pack-parents-16b (parents : :u32vector) (tlen : :fixnum)
                            (dst : :u8vector) (off : :fixnum)) => :boolean
  (if (or (fx< tlen 1) (fx> tlen +efg-graft-max-tree-len+)
          (fx< (u32vector-length parents) tlen))
    #f
    (let lp ((i 0))
      (if (fx>= i tlen)
        #t
        (let ((p (u32vector-ref parents i)))
          (if (or (and (fx= i 0) (not (fx= p 0)))
                  (and (fx> i 0) (or (fx< p 0) (fx>= p i) (fx> p 15))))
            #f
            (let* ((bi  (fx+ off (fxarithmetic-shift-right i 1)))
                   (cur (u8vector-ref dst bi)))
              (u8vector-set! dst bi
                (if (fx= (fxand i 1) 0)
                  (fxior (fxand cur #xF0) (fxand p #x0F))
                  (fxior (fxand cur #x0F) (fxarithmetic-shift-left (fxand p #x0F) 4))))
              (lp (fx+ i 1)))))))))

(def (efg-verify-parents-16b (src : :u8vector) (off : :fixnum) (tlen : :fixnum)) => :boolean
  (if (or (fx< tlen 1) (fx> tlen +efg-graft-max-tree-len+))
    #f
    (let lp ((i 0))
      (if (fx>= i tlen)
        #t
        (let* ((b (u8vector-ref src (fx+ off (fxarithmetic-shift-right i 1))))
               (p (if (fx= (fxand i 1) 0)
                    (fxand b #x0F)
                    (fxand (fxarithmetic-shift-right b 4) #x0F))))
          (if (or (and (fx= i 0) (not (fx= p 0)))
                  (and (fx> i 0) (fx>= p i)))
            #f
            (lp (fx+ i 1))))))))

(def (efg-pack-graft-capsule tenant-key (domain-tag : :fixnum) (lease-epoch : :fixnum)
                             (burn-rem : :fixnum) (flags : :fixnum)
                             h-spine32 (draft-root-pos : :fixnum)
                             tok-ids-u32 parents-u32 h-dirty32)
  (if (or (not (u8vector? tenant-key)) (fx< (u8vector-length tenant-key) 32)
          (fx<= domain-tag 0) (fx< lease-epoch 0) (fx< burn-rem 0)
          (not (efg-u32-exact? flags))
          (not (u8vector? h-spine32)) (fx< (u8vector-length h-spine32) 32)
          (not (efg-u64-exact? draft-root-pos))
          (not (u32vector? tok-ids-u32)) (not (u32vector? parents-u32))
          (not (u8vector? h-dirty32)) (fx< (u8vector-length h-dirty32) 32))
    #f
    (let ((tlen (u32vector-length tok-ids-u32)))
      (if (or (fx< tlen 1) (fx> tlen +efg-graft-max-tree-len+)
              (fx< (u32vector-length parents-u32) tlen))
        #f
        (let ((buf (make-u8vector +efg-compact-graft-bytes+ 0)))
          (subu8vector-move! +efg-graft-magic+ 0 4 buf 0)
          (u8vector-u32-set! buf 4 (fxior flags +efg-graft-flag-aead+) big)
          (u8vector-u64-set! buf 8  domain-tag big)
          (u8vector-u64-set! buf 16 lease-epoch big)
          (u8vector-u64-set! buf 24 burn-rem big)
          (subu8vector-move! h-spine32 0 32 buf 32)
          (u8vector-u64-set! buf 64 draft-root-pos big)
          (u8vector-u32-set! buf 72 tlen big)
          (let lp ((i 0))
            (when (fx< i tlen)
              (u8vector-u32-set! buf (fx+ 76 (fx* i 4)) (u32vector-ref tok-ids-u32 i) big)
              (lp (fx+ i 1))))
          (if (not (%efg-pack-parents-16b parents-u32 tlen buf 204))
            #f
            (begin
              (subu8vector-move! h-dirty32 0 32 buf 220)
              (let ((mac (host-crypto-hmac-sha256 tenant-key (subu8vector buf 0 +efg-graft-mac-offset+))))
                (subu8vector-move! mac 0 32 buf +efg-graft-mac-offset+)
                buf))))))))
