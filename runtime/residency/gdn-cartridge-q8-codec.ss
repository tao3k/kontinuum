;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Row-Symmetric Q8_0 Codec & Shared IEEE-754 FNV-64 Sealing Primitives for
;;; Algebraic GDN State Cartridges (`runtime/residency/gdn-cartridge-q8-codec.ss`,
;;; ADR-0120 / REQ-CART-4).
;;;
;;; Extracted from `runtime/residency/gdn-algebraic-cartridge.ss` to keep every
;;; Plane-2 module concise (`< 600L`) with zero circular dependencies and zero
;;; `server/` imports (`RUNTIME_IMPORTS_SERVER=0`). Re-exported transparently by
;;; `gdn-algebraic-cartridge.ss`.

(import (only-in :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
                 flonum->f32-bits)
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
                 fnv64-string))

(export gdn-hex64
        gdn-fnv64-f32vector
        gdn-fnv64-u8vector
        gdn-join-strings
        gdn-u32-low
        gdn-cartridge-meta-string
        gdn-cartridge-q8-rec
        gdn-cartridge-q8-rec-a-u8
        gdn-cartridge-q8?
        gdn-cartridge-q8-seal
        gdn-cartridge-q8-bytes
        quantize-rows-q8
        dequantize-rows-q8
        compute-gdn-cartridge-q8-seal
        pack-gdn-cartridge-q8
        unpack-gdn-cartridge-q8)

(def +fnv64-prime+ #x100000001B3)
(def +fnv64-mask+  #xFFFFFFFFFFFFFFFF)

(def (gdn-hex64 (v : :integer)) => :string
  (let* ((s (number->string (bitwise-and v +fnv64-mask+) 16))
         (pad (max 0 (- 16 (string-length s)))))
    (string-append (make-string pad #\0) s)))

(def (%fnv64-mix-u32 (h : :integer) (w : :integer)) => :integer
  (let* ((h0 (bitwise-and (* (bitwise-xor h (bitwise-and w #xFF)) +fnv64-prime+) +fnv64-mask+))
         (h1 (bitwise-and (* (bitwise-xor h0 (bitwise-and (arithmetic-shift w -8) #xFF)) +fnv64-prime+) +fnv64-mask+))
         (h2 (bitwise-and (* (bitwise-xor h1 (bitwise-and (arithmetic-shift w -16) #xFF)) +fnv64-prime+) +fnv64-mask+)))
    (bitwise-and (* (bitwise-xor h2 (bitwise-and (arithmetic-shift w -24) #xFF)) +fnv64-prime+) +fnv64-mask+)))

(def (gdn-fnv64-f32vector (h-init : :integer) (v : :f32vector))
  (let ((n (f32vector-length v)))
    (let lp ((i 0) (h h-init))
      (if (fx>= i n)
        h
        (lp (fx+ i 1) (%fnv64-mix-u32 h (flonum->f32-bits (f32vector-ref v i))))))))

(def (gdn-fnv64-u8vector (h-init : :integer) (v : :u8vector))
  (let ((n (u8vector-length v)))
    (let lp ((i 0) (h h-init))
      (if (fx>= i n)
        h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (u8vector-ref v i)) +fnv64-prime+) +fnv64-mask+))))))

(def (gdn-join-strings (xs : :list) (sep : :string))
  (let lp ((rest xs) (first? #t) (acc ""))
    (if (null? rest)
      acc
      (lp (cdr rest) #f (if first? (car rest) (string-append acc sep (car rest)))))))

(def (gdn-u32-low (n : :integer)) => :integer
  (bitwise-and n #xFFFFFFFF))

(def (gdn-cartridge-meta-string cid dtag pseal nh dk dv tcnt reset? lineage) => :string
  (string-append
    "gdn-cart-v1|" cid "|"
    (number->string dtag) "|" pseal "|"
    (number->string nh) "|" (number->string dk) "|" (number->string dv) "|"
    (number->string tcnt) "|" (if reset? "1" "0") "|"
    (gdn-join-strings lineage ",")))

(defstruct gdn-cartridge-q8-rec
  (id domain-tag policy-seal n-heads dk dv token-count has-hard-reset?
   a-u8 a-scales b-u8 b-scales lineage-ids orig-f32-seal q8-seal)
  final: #t)

(def (gdn-cartridge-q8? x) => :boolean
  (gdn-cartridge-q8-rec? x))

(def (gdn-cartridge-q8-seal q) (gdn-cartridge-q8-rec-q8-seal q))

(def (gdn-cartridge-q8-bytes (nh : :fixnum) (dk : :fixnum) (dv : :fixnum)) => :integer
  (+ (* nh (+ (* dk dk) (* dk dv)))
     (* nh (* 2 dk) 4)))

(def (compute-gdn-cartridge-q8-seal cid dtag pseal nh dk dv tcnt reset?
                                    a-u8 a-sc b-u8 b-sc lineage orig-seal) => :string
  (let* ((h0 (fnv64-string
               (string-append "q8|" orig-seal "|"
                              (gdn-cartridge-meta-string cid dtag pseal nh dk dv tcnt reset? lineage))))
         (h1 (gdn-fnv64-u8vector h0 a-u8))
         (h2 (gdn-fnv64-f32vector h1 a-sc))
         (h3 (gdn-fnv64-u8vector h2 b-u8))
         (h4 (gdn-fnv64-f32vector h3 b-sc)))
    (gdn-hex64 h4)))

(def (quantize-rows-q8 (src : :f32vector) (rows : :fixnum) (cols : :fixnum))
  (let ((q (make-u8vector (fx* rows cols) 128))
        (sc (make-f32vector rows 0.0)))
    (let rlp ((r 0))
      (when (fx< r rows)
        (let* ((base (fx* r cols))
               (amax (let mlp ((c 0) (m 0.0))
                       (if (fx>= c cols) m
                         (let ((a (flabs (f32vector-ref src (fx+ base c)))))
                           (mlp (fx+ c 1) (if (fl> a m) a m))))))
               (s    (if (fl> amax 0.0) (fl/ amax 127.0) 0.0))
               (inv  (if (fl> s 0.0) (fl/ 1.0 s) 0.0)))
          (f32vector-set! sc r s)
          (when (fl> s 0.0)
            (let clp ((c 0))
              (when (fx< c cols)
                (let* ((raw (inexact->exact (round (fl* (f32vector-ref src (fx+ base c)) inv))))
                       (clm (fxmax -127 (fxmin 127 raw))))
                  (u8vector-set! q (fx+ base c) (fx+ clm 128)))
                (clp (fx+ c 1))))))
        (rlp (fx+ r 1))))
    (values q sc)))

(def (dequantize-rows-q8 (q : :u8vector) (sc : :f32vector) (rows : :fixnum) (cols : :fixnum))
  (let ((dst (make-f32vector (fx* rows cols) 0.0)))
    (let rlp ((r 0))
      (when (fx< r rows)
        (let ((base (fx* r cols))
              (s    (f32vector-ref sc r)))
          (when (fl> s 0.0)
            (let clp ((c 0))
              (when (fx< c cols)
                (f32vector-set! dst (fx+ base c)
                                (fl* s (exact->inexact (fx- (u8vector-ref q (fx+ base c)) 128))))
                (clp (fx+ c 1))))))
        (rlp (fx+ r 1))))
    dst))

(def (pack-gdn-cartridge-q8 cid d s nh dk dv tcnt rst? a-f32 b-f32 lin orig-seal)
  (let ((rows (fx* nh dk)))
    (let-values (((aq asc) (quantize-rows-q8 a-f32 rows dk))
                 ((bq bsc) (quantize-rows-q8 b-f32 rows dv)))
      (let ((qs (compute-gdn-cartridge-q8-seal cid d s nh dk dv tcnt rst? aq asc bq bsc lin orig-seal)))
        (make-gdn-cartridge-q8-rec
          cid d s nh dk dv tcnt rst? aq asc bq bsc lin orig-seal qs)))))

;; Fail-closed unpack calling `(builder cid d s nh dk dv tcnt rst? af bf lin)` on valid auth+seal.
(def (unpack-gdn-cartridge-q8 q8c expected-domain expected-policy-seal builder)
  (if (not (gdn-cartridge-q8-rec? q8c))
    (values #f 400 (hash ("error" "not-a-q8-cartridge")))
    (let* ((cid  (gdn-cartridge-q8-rec-id q8c))
           (d    (gdn-cartridge-q8-rec-domain-tag q8c))
           (s    (gdn-cartridge-q8-rec-policy-seal q8c))
           (nh   (gdn-cartridge-q8-rec-n-heads q8c))
           (dk   (gdn-cartridge-q8-rec-dk q8c))
           (dv   (gdn-cartridge-q8-rec-dv q8c))
           (tcnt (gdn-cartridge-q8-rec-token-count q8c))
           (rst? (gdn-cartridge-q8-rec-has-hard-reset? q8c))
           (aq   (gdn-cartridge-q8-rec-a-u8 q8c))
           (asc  (gdn-cartridge-q8-rec-a-scales q8c))
           (bq   (gdn-cartridge-q8-rec-b-u8 q8c))
           (bsc  (gdn-cartridge-q8-rec-b-scales q8c))
           (lin  (gdn-cartridge-q8-rec-lineage-ids q8c))
           (os   (gdn-cartridge-q8-rec-orig-f32-seal q8c))
           (qs   (gdn-cartridge-q8-rec-q8-seal q8c)))
      (cond
       ((not (string=? qs (compute-gdn-cartridge-q8-seal
                            cid d s nh dk dv tcnt rst? aq asc bq bsc lin os)))
        (values #f 422 (hash ("error" "q8-cartridge-seal-tampered") ("cartridge_id" cid))))
       ((or (not (= d expected-domain)) (not (string=? s expected-policy-seal)))
        (values #f 403 (hash ("error" "q8-cartridge-policy-or-tenant-mismatch")
                             ("u32_domain_collided"
                              (and (not (= d expected-domain))
                                   (= (gdn-u32-low d) (gdn-u32-low expected-domain)))))))
       (else
        (let* ((rows (fx* nh dk))
               (af (dequantize-rows-q8 aq asc rows dk))
               (bf (dequantize-rows-q8 bq bsc rows dv)))
          (values #t 200 (builder cid d s nh dk dv tcnt rst? af bf lin))))))))
