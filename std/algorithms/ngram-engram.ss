;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Compact Zero-Eviction
;;; Open-Addressed Flat Fingerprint N-Gram Engram Prior
;;; (`std/algorithms/ngram-engram.ss`).
;;;
;;; Formal Feature Name:        `open-addressed-engram-prior`
;;; Formal Implementation Name: `zero-eviction-flat-fingerprint-ngram-prior`
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO runtime/profile
;;;     upward coupling (platform memory-budget admission wraps `make-engram-table-raw`).
;;;   - Unboxed flat arrays (`u64vector` keys + `u32vector` next-token IDs +
;;;     `u16vector` calibrated scores in `0..1000`, strictly 14 bytes/slot).
;;;   - `engram-query-into!` and `engram-reset!` perform ZERO heap allocation.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  +engram-bytes-per-slot+
  +engram-empty-key+
  engram-next-pow2
  engram-capacity-footprint-bytes
  engram-capacity-footprint-mb
  engram-hash-context
  (struct-out engram-table)
  make-engram-table-raw
  engram-reset!
  engram-insert!
  engram-insert-sequence!
  engram-query-into!
  engram-query-list
  OpenAddressedEngramPrior.)

(def +engram-bytes-per-slot+ 14) ; 8B key + 4B token-id + 2B survival score
(def +engram-empty-key+      0)
(def +engram-max-probe+      8)
(def +engram-key-mask+       #x00FFFFFFFFFFFFFF) ; 56-bit fixnum-safe fingerprint (zero bignum alloc)

(def (engram-next-pow2 (n : :fixnum))
  (let lp ((p 16))
    (if (fx>= p n) p (lp (fxarithmetic-shift p 1)))))

(def (engram-capacity-footprint-bytes (capacity : :fixnum))
  (* (max 1 capacity) +engram-bytes-per-slot+))

(def (engram-capacity-footprint-mb (capacity : :fixnum))
  (let ((bytes (engram-capacity-footprint-bytes capacity)))
    (quotient (+ bytes 1048575) 1048576)))

;; Zero-allocation order-preserving 56-bit fixnum fingerprint of `ctx[start .. start+len)`
;; plus `slot-rank`. Fits strictly inside 60-bit Gambit fixnums so both hashing and
;; `u64vector-ref` allocate 0 heap bytes. Guarantees result != 0 (0 is the empty sentinel).
(def (engram-hash-context (ctx : :s32vector) (start : :fixnum) (len : :fixnum) (slot-rank : :fixnum))
  (let* ((seed (fxand (fx+ (fx* (fx+ (fx* len 31) slot-rank) 26544357) 1469598103)
                      +engram-key-mask+)))
    (let lp ((i 0) (h seed))
      (if (fx>= i len)
        (if (fx= h +engram-empty-key+) 1 h)
        (let* ((tok (fxand (s32vector-ref ctx (fx+ start i)) #x3FFFFFFF))
               (x   (fxxor h (fx+ tok (fx* (fx+ i 1) 1000003))))
               (lo  (fxand x #x0FFFFFFF))
               (hi  (fxarithmetic-shift-right x 28))
               (h1  (fxand (fx+ (fx* lo 16777619) (fxxor (fx* hi 26544357) hi))
                           +engram-key-mask+)))
          (lp (fx+ i 1) h1))))))

(defstruct engram-table
  (capacity     ; power of two
   mask         ; capacity - 1
   max-order    ; max n-gram context length (e.g. 4)
   max-fanout   ; stored top candidates per context (e.g. 2..4)
   keys         ; u64vector[capacity]
   toks         ; u32vector[capacity]
   scores       ; u16vector[capacity] (0..1000 milli-survival)
   count-box    ; atomic-fxbox active entries
   footprint-mb ; integer ceiling MiB
   admission)   ; optional platform admission report metadata
  transparent: #t)

(def (make-engram-table-raw (requested-slots : :fixnum)
                            (max-order 4)
                            (max-fanout 3)
                            (admission #f))
  (let* ((cap (if (fx<= requested-slots 16) 16 (engram-next-pow2 requested-slots)))
         (mb  (engram-capacity-footprint-mb cap)))
    (make-engram-table
      cap (fx- cap 1) (max 1 max-order) (max 1 max-fanout)
      (make-u64vector cap 0)
      (make-u32vector cap 0)
      (make-u16vector cap 0)
      (make-atomic-fxbox 0)
      mb
      admission)))

;; Zero-allocation session reset preserving allocated flat arrays in L2/UMA.
(def (engram-reset! (tbl : engram-table))
  (u64vector-fill! (engram-table-keys tbl) +engram-empty-key+)
  (u32vector-fill! (engram-table-toks tbl) 0)
  (u16vector-fill! (engram-table-scores tbl) 0)
  (atomic-fxbox-set! (engram-table-count-box tbl) 0 (memory-order release))
  tbl)

;; Insert/update `(ctx[start..start+len), slot-rank) -> (next-tok, score-milli)`.
;; Keeps the higher-score entry on key match or replaces weakest score inside probe window.
(def (engram-insert! (tbl : engram-table)
                     (ctx : :s32vector) (start : :fixnum) (len : :fixnum)
                     (next-tok : :fixnum) (score-milli : :fixnum)
                     (slot-rank 0))
  (let* ((mask   (engram-table-mask tbl))
         (keys   (engram-table-keys tbl))
         (toks   (engram-table-toks tbl))
         (scores (engram-table-scores tbl))
         (key    (engram-hash-context ctx start len slot-rank))
         (sc     (min 1000 (max 0 score-milli)))
         (base   (fxand key mask)))
    (let lp ((p 0) (weak-idx -1) (weak-sc 1001))
      (if (fx>= p +engram-max-probe+)
        (if (and (fx>= weak-idx 0) (fx> sc weak-sc))
          (begin
            (u64vector-set! keys weak-idx key)
            (u32vector-set! toks weak-idx next-tok)
            (u16vector-set! scores weak-idx sc)
            #t)
          #f)
        (let* ((idx (fxand (fx+ base p) mask))
               (k   (u64vector-ref keys idx)))
          (cond
           ((= k +engram-empty-key+)
            (u64vector-set! keys idx key)
            (u32vector-set! toks idx next-tok)
            (u16vector-set! scores idx sc)
            (atomic-fxbox-fetch-add! (engram-table-count-box tbl) 1 (memory-order relaxed))
            #t)
           ((= k key)
            (if (or (fx= (u32vector-ref toks idx) next-tok)
                    (fx>= sc (u16vector-ref scores idx)))
              (begin
                (u32vector-set! toks idx next-tok)
                (u16vector-set! scores idx (max sc (u16vector-ref scores idx)))
                #t)
              #f))
           (else
            (let ((cur-sc (u16vector-ref scores idx)))
              (if (fx< cur-sc weak-sc)
                (lp (fx+ p 1) idx cur-sc)
                (lp (fx+ p 1) weak-idx weak-sc))))))))))

;; Seed all n-grams of order `1 .. max-order` from a token sequence `s32vector`.
(def (engram-insert-sequence! (tbl : engram-table) (seq : :s32vector) (base-score 750))
  (let* ((n     (s32vector-length seq))
         (mord  (engram-table-max-order tbl))
         (fan   (engram-table-max-fanout tbl))
         (added 0))
    (do ((pos 1 (fx+ pos 1))) ((fx>= pos n))
      (let ((nxt (s32vector-ref seq pos)))
        (do ((ord 1 (fx+ ord 1))) ((or (fx> ord mord) (fx> ord pos)))
          (let* ((sc (min 1000 (+ base-score (* (- ord 1) 45))))
                 (start (fx- pos ord)))
            (let find-rank ((r 0))
              (when (fx< r fan)
                (let* ((key  (engram-hash-context seq start ord r))
                       (mask (engram-table-mask tbl))
                       (keys (engram-table-keys tbl))
                       (toks (engram-table-toks tbl))
                       (base (fxand key mask))
                       (hit  (let plp ((p 0))
                               (if (fx>= p +engram-max-probe+)
                                 'free
                                 (let* ((idx (fxand (fx+ base p) mask))
                                        (k   (u64vector-ref keys idx)))
                                   (cond
                                    ((= k +engram-empty-key+) 'free)
                                    ((= k key) (if (fx= (u32vector-ref toks idx) nxt) 'same 'other))
                                    (else (plp (fx+ p 1)))))))))
                  (if (eq? hit 'other)
                    (find-rank (fx+ r 1))
                    (when (engram-insert! tbl seq start ord nxt sc r)
                      (set! added (fx+ added 1)))))))))))
    added))

;; Zero-allocation lookup writing up to `max-out` distinct next-token proposals into
;; caller-owned `out-toks` (`u32vector`) and `out-scores` (`u16vector`), preferring longest
;; context order first (`max-order` down to `1`). Returns count written (`0..max-out`).
(def (engram-query-into! (tbl : engram-table)
                         (ctx : :s32vector) (ctx-len : :fixnum)
                         (out-toks : :u32vector) (out-scores : :u16vector)
                         (max-out : :fixnum))
  (let* ((mask   (engram-table-mask tbl))
         (keys   (engram-table-keys tbl))
         (toks   (engram-table-toks tbl))
         (scores (engram-table-scores tbl))
         (mord   (fxmin (engram-table-max-order tbl) ctx-len))
         (fan    (engram-table-max-fanout tbl))
         (cap-o  (fxmin max-out (fxmin (u32vector-length out-toks) (u16vector-length out-scores))))
         (found  0))
    (let ord-lp ((ord mord))
      (when (and (fx>= ord 1) (fx< found cap-o))
        (let ((start (fx- ctx-len ord)))
          (let rank-lp ((r 0))
            (when (and (fx< r fan) (fx< found cap-o))
              (let* ((key  (engram-hash-context ctx start ord r))
                     (base (fxand key mask)))
                (let plp ((p 0))
                  (when (fx< p +engram-max-probe+)
                    (let* ((idx (fxand (fx+ base p) mask))
                           (k   (u64vector-ref keys idx)))
                      (cond
                       ((fx= k +engram-empty-key+) (void))
                       ((fx= k key)
                        (let ((tid (u32vector-ref toks idx))
                              (sc  (u16vector-ref scores idx)))
                          (let dup-lp ((j 0))
                            (cond
                             ((fx>= j found)
                              (u32vector-set! out-toks found tid)
                              (u16vector-set! out-scores found sc)
                              (set! found (fx+ found 1)))
                             ((fx= (u32vector-ref out-toks j) tid) (void))
                             (else (dup-lp (fx+ j 1)))))))
                       (else (plp (fx+ p 1))))))))
              (rank-lp (fx+ r 1)))))
        (ord-lp (fx- ord 1))))
    found))

(def (engram-query-list (tbl : engram-table) (ctx : :s32vector) (max-out 4))
  (let* ((ot (make-u32vector max-out 0))
         (os (make-u16vector max-out 0))
         (k  (engram-query-into! tbl ctx (s32vector-length ctx) ot os max-out)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i k)
        (reverse acc)
        (lp (fx+ i 1) (cons (cons (u32vector-ref ot i) (u16vector-ref os i)) acc))))))

(.def (OpenAddressedEngramPrior. self [AlgorithmEngineBase.])
  feature-name:        'open-addressed-engram-prior
  implementation-name: 'zero-eviction-flat-fingerprint-ngram-prior
  zero-ulp-exact?:     #t
  create:              make-engram-table-raw
  reset!:              engram-reset!
  insert!:             engram-insert!
  seed-sequence!:      engram-insert-sequence!
  query-into!:         engram-query-into!
  query:               engram-query-list
  footprint-bytes:     engram-capacity-footprint-bytes
  footprint-mb:        engram-capacity-footprint-mb)
