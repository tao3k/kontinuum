;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compact Zero-Eviction Host/UMA Engram N-Gram Prior
;;; (`runtime/decode/engram-prior.ss`, ADR-0154, REQ-MPLAT-6).
;;;
;;; Unboxed open-addressed flat fingerprint table (`u64vector` keys +
;;; `u32vector` next-token IDs + `u16vector` calibrated scores in `0..1000`,
;;; 14 bytes/slot). Admitted strictly through `check-platform-memory-budget`:
;;;   - `unified` (Apple Metal UMA / CPU SIMD): counted inside shared `host-ram-mib`,
;;;     strictly rejects `sync-mmap` cold I/O to preserve `ru_majflt == 0`.
;;;   - `discrete` (NVIDIA CUDA / AMD ROCm / Huawei Ascend CANN / Vulkan): lives in
;;;     pinned host RAM with ZERO device HBM consumption (`Lean Thm 29`).
;;;
;;; Query hot path (`engram-query-into!`) performs ZERO heap allocation.

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        "platform-profile.ss")

(export
  +engram-bytes-per-slot+
  +engram-empty-key+
  engram-capacity-footprint-bytes
  engram-capacity-footprint-mb
  engram-hash-context
  (struct-out engram-table)
  make-engram-table-admitted
  engram-insert!
  engram-insert-sequence!
  engram-query-into!
  engram-query-list
  EngramPriorTable.
  make-engram-prior)

(def +engram-bytes-per-slot+ 14) ; 8B key + 4B token-id + 2B survival score
(def +engram-empty-key+      0)
(def +engram-max-probe+      8)
(def +fnv1a-offset-64+       #xcbf29ce484222325)
(def +fnv1a-prime-64+        #x00000100000001b3)
(def +u64-mask+              #xffffffffffffffff)

(def (%next-pow2 (n : :fixnum))
  (let lp ((p 16))
    (if (fx>= p n) p (lp (fxarithmetic-shift p 1)))))

(def (engram-capacity-footprint-bytes (capacity : :fixnum))
  (* (max 1 capacity) +engram-bytes-per-slot+))

(def (engram-capacity-footprint-mb (capacity : :fixnum))
  (let ((bytes (engram-capacity-footprint-bytes capacity)))
    (quotient (+ bytes 1048575) 1048576)))

;; Order-preserving FNV-1a 64-bit hash of `ctx[start .. start+len)` plus `order` tag.
;; Guarantees result != 0 (0 is the empty sentinel).
(def (engram-hash-context (ctx : :s32vector) (start : :fixnum) (len : :fixnum) (slot-rank : :fixnum))
  (let lp ((i 0) (h (bitwise-and (* (bitwise-xor +fnv1a-offset-64+ (+ (* len 31) slot-rank))
                                    +fnv1a-prime-64+)
                                 +u64-mask+)))
    (if (fx>= i len)
      (if (= h +engram-empty-key+) 1 h)
      (let* ((tok (bitwise-and (s32vector-ref ctx (fx+ start i)) #xffffffff))
             (h1  (bitwise-and (* (bitwise-xor h tok) +fnv1a-prime-64+) +u64-mask+)))
        (lp (fx+ i 1) h1)))))

(defstruct engram-table
  (capacity     ; power of two
   mask         ; capacity - 1
   max-order    ; max n-gram context length (e.g. 4)
   max-fanout   ; stored top candidates per context (e.g. 2..4)
   keys         ; u64vector[capacity]
   toks         ; u32vector[capacity]
   scores       ; u16vector[capacity] (0..1000 milli-survival)
   count-box    ; box<fixnum> active entries
   footprint-mb ; integer ceiling MiB
   admission)   ; `memory-admission-report`
  transparent: #t)

;; Fail-closed admitted constructor honoring BOTH `unified` and `discrete` topologies.
;; Returns `(values table-or-#f memory-admission-report)`.
(def (make-engram-table-admitted profile
                                 (requested-slots : :fixnum)
                                 model-mb dev-rt-mb dev-dr-mb host-rt-mb
                                 (max-order 4)
                                 (max-fanout 3)
                                 (io-override #f))
  (let* ((cap (if (fx<= requested-slots 16) 16 (%next-pow2 requested-slots)))
         (mb  (engram-capacity-footprint-mb cap))
         (rep (check-platform-memory-budget
                profile model-mb dev-rt-mb dev-dr-mb host-rt-mb mb io-override)))
    (if (not (memory-admission-report-admitted? rep))
      (values #f rep)
      (values
        (make-engram-table
          cap (fx- cap 1) (max 1 max-order) (max 1 max-fanout)
          (make-u64vector cap 0)
          (make-u32vector cap 0)
          (make-u16vector cap 0)
          (box 0)
          mb
          rep)
        rep))))

;; Insert/update `(ctx[start..start+len), slot-rank) -> (next-tok, score-milli)`.
;; Keeps the higher-score entry on key match or evicts lowest score inside probe window.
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
         (base   (fxand (bitwise-and key #x3fffffff) mask)))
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
            (set-box! (engram-table-count-box tbl)
                      (fx+ (unbox (engram-table-count-box tbl)) 1))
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
          ;; Slightly boost longer-context matches for priority over unigram backoff
          (let* ((sc (min 1000 (+ base-score (* (- ord 1) 45))))
                 (start (fx- pos ord)))
            (let find-rank ((r 0))
              (when (fx< r fan)
                (let* ((key  (engram-hash-context seq start ord r))
                       (mask (engram-table-mask tbl))
                       (keys (engram-table-keys tbl))
                       (toks (engram-table-toks tbl))
                       (base (fxand (bitwise-and key #x3fffffff) mask))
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
                     (base (fxand (bitwise-and key #x3fffffff) mask)))
                (let plp ((p 0))
                  (when (fx< p +engram-max-probe+)
                    (let* ((idx (fxand (fx+ base p) mask))
                           (k   (u64vector-ref keys idx)))
                      (cond
                       ((= k +engram-empty-key+) (void))
                       ((= k key)
                        (let ((tid (u32vector-ref toks idx))
                              (sc  (u16vector-ref scores idx)))
                          ;; Deduplicate against already emitted proposals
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

;; Genuine POO Engram Prior Prototype
(.def (EngramPriorTable. self)
  profile: UnifiedAmxProfile.
  table:   #f
  .admitted?:     (lambda () (not (not (.@ self table))))
  .footprint-mb:  (lambda () (let ((t (.@ self table))) (if t (engram-table-footprint-mb t) 0)))
  .entry-count:   (lambda () (let ((t (.@ self table))) (if t (unbox (engram-table-count-box t)) 0)))
  .seed-sequence!:
  (lambda (seq (base-score 750))
    (engram-insert-sequence! (.@ self table) seq base-score))
  .query-into!:
  (lambda (ctx ctx-len out-toks out-scores max-out)
    (engram-query-into! (.@ self table) ctx ctx-len out-toks out-scores max-out))
  .query:
  (lambda (ctx (max-out 4))
    (engram-query-list (.@ self table) ctx max-out)))

(def (make-engram-prior profile requested-slots model-mb dev-rt-mb dev-dr-mb host-rt-mb
                        (max-order 4) (max-fanout 3) (io-override #f))
  (let-values (((tbl rep)
                (make-engram-table-admitted
                  profile requested-slots model-mb dev-rt-mb dev-dr-mb host-rt-mb
                  max-order max-fanout io-override)))
    (values
      (and tbl (.+ EngramPriorTable. (.o profile: profile table: tbl)))
      rep)))
