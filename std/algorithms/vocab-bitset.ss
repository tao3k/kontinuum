;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Vocabulary Bitset Masking & Fail-Closed Masked Argmax
;;; (`std/algorithms/vocab-bitset.ss`, ADR-0191).
;;;
;;; Zero FFI imports: backs every vocab bitset with a non-moving Gambit `still`
;;; `u64vector` (`0` GC-scanned pointers) so both pure-Scheme DFA/grammar
;;; masking and C/Metal compute kernels share the exact same 64-bit word array
;;; with zero allocation or copying at the engine boundary.

(export (struct-out vocab-bitset)
        vocab-bitset-create
        vocab-bitset-destroy!
        vocab-bitset-clear-all!
        vocab-bitset-set-all!
        vocab-bitset-allow!
        vocab-bitset-ban!
        vocab-bitset-intersect!
        vocab-bitset-intersect-nonempty!
        vocab-bitset-has-any?
        vocab-bitset-popcount
        vocab-bitset-allows?
        vocab-bitset-apply-and-argmax-f32)

(declare (block) (standard-bindings) (extended-bindings))

(def +all-ones-u64+ #xFFFFFFFFFFFFFFFF)

(defstruct vocab-bitset
  ((vocab-size : :fixnum)
   (n-words    : :fixnum)
   (words      : :u64vector))
  final: #t)

(def (vocab-bitset-create (vocab-size : :fixnum))
  (if (fx<= vocab-size 0)
    #f
    (let* ((nw (fx+ 1 (fxquotient (fx- vocab-size 1) 64)))
           ;; Allocate as Gambit `still` u64vector so C/Metal views have a stable pointer.
           (w  (##still-copy (make-u64vector nw 0))))
      (make-vocab-bitset vocab-size nw w))))

(def (vocab-bitset-destroy! bs)
  (void))

(def (vocab-bitset-clear-all! bs)
  (when (vocab-bitset? bs)
    (let ((w (vocab-bitset-words bs))
          (n (vocab-bitset-n-words bs)))
      (let lp ((i 0))
        (when (fx< i n)
          (u64vector-set! w i 0)
          (lp (fx+ i 1))))))
  (void))

(def (vocab-bitset-set-all! bs)
  (when (vocab-bitset? bs)
    (let* ((w   (vocab-bitset-words bs))
           (n   (vocab-bitset-n-words bs))
           (v   (vocab-bitset-vocab-size bs))
           (rem (fxand v 63)))
      (let lp ((i 0))
        (when (fx< i n)
          (u64vector-set! w i +all-ones-u64+)
          (lp (fx+ i 1))))
      (when (and (fx> n 0) (not (fx= rem 0)))
        (u64vector-set! w (fx- n 1) (- (arithmetic-shift 1 rem) 1)))))
  (void))

(def (vocab-bitset-allow! bs (token-id : :fixnum))
  (when (and (vocab-bitset? bs) (fx>= token-id 0) (fx< token-id (vocab-bitset-vocab-size bs)))
    (let* ((w   (vocab-bitset-words bs))
           (wi  (fxarithmetic-shift-right token-id 6))
           (bit (fxand token-id 63)))
      (u64vector-set! w wi (bitwise-ior (u64vector-ref w wi) (arithmetic-shift 1 bit)))))
  (void))

(def (vocab-bitset-ban! bs (token-id : :fixnum))
  (when (and (vocab-bitset? bs) (fx>= token-id 0) (fx< token-id (vocab-bitset-vocab-size bs)))
    (let* ((w   (vocab-bitset-words bs))
           (wi  (fxarithmetic-shift-right token-id 6))
           (bit (fxand token-id 63)))
      (u64vector-set! w wi (bitwise-and (u64vector-ref w wi)
                                        (bitwise-xor +all-ones-u64+ (arithmetic-shift 1 bit))))))
  (void))

(def (vocab-bitset-intersect! dst a b)
  (when (and (vocab-bitset? dst) (vocab-bitset? a) (vocab-bitset? b))
    (let ((dw (vocab-bitset-words dst))
          (aw (vocab-bitset-words a))
          (bw (vocab-bitset-words b))
          (n  (fxmin (vocab-bitset-n-words dst)
                     (fxmin (vocab-bitset-n-words a) (vocab-bitset-n-words b)))))
      (let lp ((i 0))
        (when (fx< i n)
          (u64vector-set! dw i (bitwise-and (u64vector-ref aw i) (u64vector-ref bw i)))
          (lp (fx+ i 1))))))
  (void))

(def (vocab-bitset-intersect-nonempty! dst a b)
  (if (not (and (vocab-bitset? dst) (vocab-bitset? a) (vocab-bitset? b)))
    0
    (let ((dw (vocab-bitset-words dst))
          (aw (vocab-bitset-words a))
          (bw (vocab-bitset-words b))
          (n  (fxmin (vocab-bitset-n-words dst)
                     (fxmin (vocab-bitset-n-words a) (vocab-bitset-n-words b)))))
      (let lp ((i 0) (any? #f))
        (if (fx>= i n)
          (if any? 1 0)
          (let ((v (bitwise-and (u64vector-ref aw i) (u64vector-ref bw i))))
            (u64vector-set! dw i v)
            (lp (fx+ i 1) (or any? (not (= v 0))))))))))

(def (vocab-bitset-has-any? bs)
  (if (not (vocab-bitset? bs))
    0
    (let ((w (vocab-bitset-words bs))
          (n (vocab-bitset-n-words bs)))
      (let lp ((i 0))
        (cond ((##fx>= i n) 0)
              ((not (= (##u64vector-ref w i) 0)) 1)
              (else (lp (##fx+ i 1))))))))

(def (vocab-bitset-popcount bs)
  (if (not (vocab-bitset? bs))
    0
    (let ((w (vocab-bitset-words bs))
          (n (vocab-bitset-n-words bs)))
      (let lp ((i 0) (acc 0))
        (if (fx>= i n)
          acc
          (lp (fx+ i 1) (fx+ acc (bit-count (u64vector-ref w i)))))))))

(def (vocab-bitset-allows? bs (token-id : :fixnum))
  (if (not bs)
    1
    (if (or (not (vocab-bitset? bs)) (fx< token-id 0) (fx>= token-id (vocab-bitset-vocab-size bs)))
      0
      (let* ((wi  (fxarithmetic-shift-right token-id 6))
             (bit (fxand token-id 63)))
        (if (fx>= wi (vocab-bitset-n-words bs))
          0
          (if (bit-set? bit (u64vector-ref (vocab-bitset-words bs) wi)) 1 0))))))

(def (vocab-bitset-apply-and-argmax-f32 bs (logits : :f32vector) (vocab-size : :fixnum))
  (let ((n (##fxmin vocab-size (##f32vector-length logits))))
    (if (##fx<= n 0)
      -1
      (if (not bs)
        (let lp ((i 0) (best-tok -1) (best-val 0.0))
          (if (##fx>= i n)
            best-tok
            (let ((lv (##f32vector-ref logits i)))
              (if (and (##flfinite? lv) (or (##fx< best-tok 0) (##fl> lv best-val)))
                (lp (##fx+ i 1) i lv)
                (lp (##fx+ i 1) best-tok best-val)))))
        (let ((w  (vocab-bitset-words bs))
              (nw (vocab-bitset-n-words bs)))
          (let wlp ((wi 0) (best-tok -1) (best-val 0.0))
            (if (##fx>= wi nw)
              best-tok
              (let ((mask (##u64vector-ref w wi)))
                (if (= mask 0)
                  (wlp (##fx+ wi 1) best-tok best-val)
                  (let ((base (##fxarithmetic-shift-left wi 6)))
                    (let blp ((m mask) (bt best-tok) (bv best-val))
                      (if (= m 0)
                        (wlp (##fx+ wi 1) bt bv)
                        (let* ((tz  (first-set-bit m))
                               (idx (##fx+ base tz))
                               (m2  (bitwise-and m (- m 1))))
                          (if (##fx< idx n)
                            (let ((lv (##f32vector-ref logits idx)))
                              (if (and (##flfinite? lv) (or (##fx< bt 0) (##fl> lv bv)))
                                (blp m2 idx lv)
                                (blp m2 bt bv)))
                            (blp m2 bt bv)))))))))))))))
