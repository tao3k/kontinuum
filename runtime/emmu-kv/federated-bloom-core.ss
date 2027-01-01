;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure AOT-Compiled Fixnum 256-bit Merkle Prefix Bloom Core & Domain-Separated
;;; FIPS 180-4 SHA-256 Gossip Seal (`runtime/emmu-kv/federated-bloom-core.ss`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/std/ops/byte-codec-ops hex-encode hex-decode-fixed)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-ref-u32-be u8-put-u32-be! u8-put-u64-be! u8-put-ascii!)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export
  +fbi-caps-all+
  +fbi-bloom-words+
  +fbi-bloom-bits+
  +fbi-bloom-probes+
  +fbi-max-prefix-count+
  +fbi-max-ttl-ms+
  +fbi-max-prewarm-blocks+
  +fbi-empty-bloom-hex+
  substrate-federated-bloom-capabilities
  substrate-has-federated-bloom-inventory?
  %clamp-u32
  %clamp-u64
  emmu-bloom-make-empty
  emmu-bloom-empty-hex
  emmu-bloom-probe-bit
  emmu-bloom-insert-u32v!
  emmu-bloom-contains-u32v?
  emmu-bloom-merge-or-u32v!
  emmu-bloom-popcount-u32v
  emmu-bloom-overlap-u32v
  emmu-bloom-hex->u32v
  emmu-bloom-u32v->hex
  emmu-bloom-insert-prefix
  emmu-bloom-contains-prefix?
  emmu-bloom-merge-or
  emmu-bloom-overlap-bits
  emmu-bloom-popcount-bits
  %compute-emmu-gossip-seal-u32v
  compute-emmu-gossip-seal
  verify-emmu-gossip-seal?)

(def +fbi-caps-all+ 31)
(def +fbi-bloom-words+ 8)
(def +fbi-bloom-bits+ 256)
(def +fbi-bloom-probes+ 4)
(def +fbi-max-prefix-count+ 65536)
(def +fbi-max-ttl-ms+ 3600000)
(def +fbi-max-prewarm-blocks+ 64)
(def +fbi-empty-bloom-hex+
  "0000000000000000000000000000000000000000000000000000000000000000")

(def (substrate-federated-bloom-capabilities) +fbi-caps-all+)

(def (substrate-has-federated-bloom-inventory?)
  (= (substrate-federated-bloom-capabilities) +fbi-caps-all+))

(def (%clamp-u32 v)
  (cond
   ((not (integer? v)) 0)
   ((< v 0) 0)
   ((> v 4294967295) 4294967295)
   (else v)))

(def (%clamp-u64 v)
  (cond
   ((not (integer? v)) 0)
   ((< v 0) 0)
   (else v)))

(def (emmu-bloom-make-empty) (make-u32vector 8 0))
(def (emmu-bloom-empty-hex) +fbi-empty-bloom-hex+)

(def (emmu-bloom-probe-bit hash-hi hash-lo probe-idx)
  (let* ((hi (%clamp-u32 hash-hi))
         (lo (%clamp-u32 hash-lo))
         (pi (fxand (%clamp-u32 probe-idx) 3))
         (shift (fx* pi 8))
         (mixed (fx+ (fxxor lo (fxarithmetic-shift-right hi shift))
                     (fx* pi 37))))
    (fxand mixed 255)))

(def (emmu-bloom-insert-u32v! vec hash-hi hash-lo)
  (let ((hi (%clamp-u32 hash-hi))
        (lo (%clamp-u32 hash-lo)))
    (let lp ((i 0))
      (when (fx< i 4)
        (let* ((bit (emmu-bloom-probe-bit hi lo i))
               (widx (fxarithmetic-shift-right bit 5))
               (boff (fxand bit 31))
               (mask (fxarithmetic-shift-left 1 boff))
               (cur (u32vector-ref vec widx)))
          (u32vector-set! vec widx (fxior cur mask)))
        (lp (fx+ i 1))))
    vec))

(def (emmu-bloom-contains-u32v? vec hash-hi hash-lo)
  (let ((hi (%clamp-u32 hash-hi))
        (lo (%clamp-u32 hash-lo)))
    (let lp ((i 0))
      (cond
       ((fx>= i 4) #t)
       (else
        (let* ((bit (emmu-bloom-probe-bit hi lo i))
               (widx (fxarithmetic-shift-right bit 5))
               (boff (fxand bit 31))
               (cur (u32vector-ref vec widx)))
          (if (fx= (fxand (fxarithmetic-shift-right cur boff) 1) 0)
            #f
            (lp (fx+ i 1)))))))))

(def (emmu-bloom-merge-or-u32v! dst a b)
  (let lp ((i 0))
    (when (fx< i 8)
      (u32vector-set! dst i (fxior (u32vector-ref a i) (u32vector-ref b i)))
      (lp (fx+ i 1))))
  dst)

(def (emmu-bloom-popcount-u32v vec)
  (let lp ((i 0) (acc 0))
    (if (fx>= i 8)
      acc
      (lp (fx+ i 1) (fx+ acc (fxbit-count (u32vector-ref vec i)))))))

(def (emmu-bloom-overlap-u32v a b)
  (let lp ((i 0) (acc 0))
    (if (fx>= i 8)
      acc
      (lp (fx+ i 1)
          (fx+ acc (fxbit-count (fxand (u32vector-ref a i) (u32vector-ref b i))))))))

(def (emmu-bloom-hex->u32v hex-str)
  (let ((bv (hex-decode-fixed hex-str 32)))
    (and bv
         (let ((vec (make-u32vector 8 0)))
           (do ((wi 0 (fx+ wi 1))) ((fx>= wi 8) vec)
             (u32vector-set! vec wi (u8-ref-u32-be bv (fx* wi 4))))))))

(def (emmu-bloom-u32v->hex vec)
  (let ((bv (make-u8vector 32 0)))
    (do ((wi 0 (fx+ wi 1))) ((fx>= wi 8) (hex-encode bv))
      (u8-put-u32-be! bv (fx* wi 4) (u32vector-ref vec wi)))))

(def (emmu-bloom-insert-prefix bloom-hex hash-hi hash-lo)
  (let ((v (emmu-bloom-hex->u32v (if (string? bloom-hex) bloom-hex +fbi-empty-bloom-hex+))))
    (if (not v)
      (error "emmu-bloom-insert-prefix: invalid bloom hex" bloom-hex)
      (begin
        (emmu-bloom-insert-u32v! v hash-hi hash-lo)
        (emmu-bloom-u32v->hex v)))))

(def (emmu-bloom-contains-prefix? bloom-hex hash-hi hash-lo)
  (let ((v (emmu-bloom-hex->u32v (if (string? bloom-hex) bloom-hex +fbi-empty-bloom-hex+))))
    (and v (emmu-bloom-contains-u32v? v hash-hi hash-lo))))

(def (emmu-bloom-merge-or a-hex b-hex)
  (let ((va (emmu-bloom-hex->u32v (if (string? a-hex) a-hex +fbi-empty-bloom-hex+)))
        (vb (emmu-bloom-hex->u32v (if (string? b-hex) b-hex +fbi-empty-bloom-hex+))))
    (if (or (not va) (not vb))
      (error "emmu-bloom-merge-or: invalid bloom hex")
      (let ((dst (make-u32vector 8 0)))
        (emmu-bloom-merge-or-u32v! dst va vb)
        (emmu-bloom-u32v->hex dst)))))

(def (emmu-bloom-overlap-bits a-hex b-hex)
  (let ((va (emmu-bloom-hex->u32v (if (string? a-hex) a-hex +fbi-empty-bloom-hex+)))
        (vb (emmu-bloom-hex->u32v (if (string? b-hex) b-hex +fbi-empty-bloom-hex+))))
    (if (and va vb) (emmu-bloom-overlap-u32v va vb) 0)))

(def (emmu-bloom-popcount-bits bloom-hex)
  (let ((v (emmu-bloom-hex->u32v (if (string? bloom-hex) bloom-hex +fbi-empty-bloom-hex+))))
    (if v (emmu-bloom-popcount-u32v v) 0)))

;; Domain-Separated Pure Gerbil-Scheme FIPS 180-4 SHA-256 Gossip Seal.
(def (%compute-emmu-gossip-seal-u32v
       cluster-id node-id tenant-domain inventory-epoch
       prefix-count ttl-ms sent-ms bvec)
  (let* ((cid (if (string? cluster-id) cluster-id ""))
         (nid (if (string? node-id) node-id ""))
         (dom "KONT-FBI-GOSSIP-SEAL-V1")
         (dlen (string-length dom))
         (clen (string-length cid))
         (nlen (string-length nid))
         (total (fx+ dlen 4 clen 4 nlen 16 8 32))
         (in (make-u8vector total 0))
         (pos (u8-put-ascii! in 0 dom)))
    (u8-put-u32-be! in pos clen)
    (set! pos (u8-put-ascii! in (fx+ pos 4) cid))
    (u8-put-u32-be! in pos nlen)
    (set! pos (u8-put-ascii! in (fx+ pos 4) nid))
    (u8-put-u32-be! in pos (%clamp-u32 tenant-domain))
    (u8-put-u32-be! in (fx+ pos 4) (%clamp-u32 inventory-epoch))
    (u8-put-u32-be! in (fx+ pos 8) (%clamp-u32 prefix-count))
    (u8-put-u32-be! in (fx+ pos 12) (%clamp-u32 ttl-ms))
    (u8-put-u64-be! in (fx+ pos 16) (%clamp-u64 sent-ms))
    (set! pos (fx+ pos 24))
    (let lp ((wi 0))
      (when (fx< wi 8)
        (u8-put-u32-be! in (fx+ pos (fx* wi 4)) (u32vector-ref bvec wi))
        (lp (fx+ wi 1))))
    (hex-encode (host-crypto-sha256 in))))

(def (compute-emmu-gossip-seal
       cluster-id node-id tenant-domain inventory-epoch
       prefix-count ttl-ms sent-ms bloom-hex)
  (let* ((bhex (if (string? bloom-hex) bloom-hex +fbi-empty-bloom-hex+))
         (bvec (emmu-bloom-hex->u32v bhex)))
    (if (not bvec)
      (error "compute-emmu-gossip-seal: invalid bloom hex" bhex)
      (%compute-emmu-gossip-seal-u32v
        cluster-id node-id tenant-domain inventory-epoch
        prefix-count ttl-ms sent-ms bvec))))

(def (verify-emmu-gossip-seal?
       cluster-id node-id tenant-domain inventory-epoch
       prefix-count ttl-ms sent-ms bloom-hex claimed-hex)
  (let ((bvec (and (string? claimed-hex)
                   (fx= (string-length claimed-hex) 64)
                   (string? bloom-hex)
                   (emmu-bloom-hex->u32v bloom-hex))))
    (if (not bvec)
      #f
      (let ((expected (%compute-emmu-gossip-seal-u32v
                        cluster-id node-id tenant-domain inventory-epoch
                        prefix-count ttl-ms sent-ms bvec)))
        (let lp ((i 0) (diff 0))
          (if (fx>= i 64)
            (fx= diff 0)
            (lp (fx+ i 1)
                (fxior diff
                       (fxxor (char->integer (string-ref expected i))
                              (char->integer (string-ref claimed-hex i)))))))))))
