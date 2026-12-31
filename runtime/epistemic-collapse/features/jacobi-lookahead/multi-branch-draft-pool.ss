;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Branch Trigram + Top-3 Bigram Context Pool
;;; (`runtime/epistemic-collapse/features/jacobi-lookahead/multi-branch-draft-pool.ss`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO `Any`, ZERO raw mutex.

(export
  +mb-pool-max-branches+
  +mb-pool-max-chain+
  +mb-pool-default-cap+
  (struct-out multi-branch-draft-pool)
  create-multi-branch-draft-pool
  mb-pool-reset!
  mb-pool-sync-ring-tail!
  mb-pool-seed-tokens!
  mb-pool-seed-delta-tokens!
  mb-pool-observe-token!
  mb-pool-observe-pair!
  mb-pool-query-trigram
  mb-pool-query-bigram-branches
  mb-pool-peek-chain-readonly
  mb-pool-stats
  any-seq->s32)

(def +mb-pool-max-branches+ 3)
(def +mb-pool-max-chain+    6)
(def +mb-pool-default-cap+  16384)

(def (%trigram-key (p2 : :fixnum) (p1 : :fixnum) (cur : :fixnum)) => :fixnum
  (let* ((a  (fxand p2 #x3FFFF))
         (b  (fxand p1 #x3FFFF))
         (c  (fxand cur #x3FFFF))
         (h1 (fxand (fxxor (fx* a 1000003) (fx* b 9176)) #x3FFFFFFF))
         (h2 (fxxor (fx* h1 1000033) c)))
    (fxand h2 #x3FFFFFFF)))

(def (%bigram-key2 (p1 : :fixnum) (cur : :fixnum)) => :fixnum
  (fxand (fxxor (fx* (fxand p1 #x3FFFF) 1000003) (fxand cur #x3FFFF)) #x3FFFFFFF))

(defstruct multi-branch-draft-pool
  ((trigrams      : :t)
   (bigrams       : :t)
   (max-entries   : :fixnum)
   (ring          : :s32vector)
   (ring-len      : :fixnum)
   (trigram-ins   : :fixnum)
   (bigram-ins    : :fixnum)
   (trigram-hits  : :fixnum)
   (bigram-hits   : :fixnum))
  transparent: #t
  final: #t)

(def (create-multi-branch-draft-pool (max-entries : :fixnum := +mb-pool-default-cap+))
  => multi-branch-draft-pool
  (make-multi-branch-draft-pool
    (make-hash-table-eqv) (make-hash-table-eqv)
    (fxmax 64 max-entries) (make-s32vector 16 -1)
    0 0 0 0 0))

(def (mb-pool-reset! (pool : multi-branch-draft-pool)) => :void
  (using (p pool :- multi-branch-draft-pool)
    (hash-clear! p.trigrams)
    (hash-clear! p.bigrams)
    (do ((i 0 (fx+ i 1))) ((fx>= i 16)) (s32vector-set! p.ring i -1))
    (set! p.ring-len 0) (set! p.trigram-ins 0) (set! p.bigram-ins 0)
    (set! p.trigram-hits 0) (set! p.bigram-hits 0))
  (void))

(def (%copy-s32-slice (src : :s32vector) (off : :fixnum) (len : :fixnum)) => :s32vector
  (let ((out (make-s32vector len 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i len) out)
      (s32vector-set! out i (s32vector-ref src (fx+ off i))))))

(def (%mb-put-trigram! (p : multi-branch-draft-pool)
                       (p2 : :fixnum) (p1 : :fixnum) (cur : :fixnum)
                       (chain : :s32vector)) => :void
  (when (and (fx>= p2 0) (fx>= p1 0) (fx>= cur 0) (fx> (s32vector-length chain) 0))
    (when (fx>= (hash-length p.trigrams) p.max-entries) (hash-clear! p.trigrams))
    (hash-put! p.trigrams (%trigram-key p2 p1 cur) chain)
    (set! p.trigram-ins (fx+ p.trigram-ins 1)))
  (void))

(def (%mb-put-bigram! (p : multi-branch-draft-pool)
                      (p1 : :fixnum) (cur : :fixnum)
                      (chain : :s32vector)) => :void
  (when (and (fx>= p1 0) (fx>= cur 0) (fx> (s32vector-length chain) 0))
    (when (fx>= (hash-length p.bigrams) p.max-entries) (hash-clear! p.bigrams))
    (let* ((k    (%bigram-key2 p1 cur))
           (t0   (s32vector-ref chain 0))
           (prev (hash-get p.bigrams k))
           (kept (if (list? prev)
                   (let lp ((xs prev) (acc '()) (cnt 0))
                     (cond
                       ((or (null? xs) (fx>= cnt (fx- +mb-pool-max-branches+ 1))) (reverse acc))
                       ((and (s32vector? (car xs))
                             (fx> (s32vector-length (car xs)) 0)
                             (not (fx= (s32vector-ref (car xs) 0) t0)))
                        (lp (cdr xs) (cons (car xs) acc) (fx+ cnt 1)))
                       (else (lp (cdr xs) acc cnt))))
                   '())))
      (hash-put! p.bigrams k (cons chain kept))
      (set! p.bigram-ins (fx+ p.bigram-ins 1))))
  (void))

(def (mb-pool-observe-pair! (pool : multi-branch-draft-pool)
                            (p1 : :fixnum) (cur : :fixnum) (nxt : :fixnum)) => :void
  (when (and (fx>= p1 0) (fx>= cur 0) (fx>= nxt 0))
    (%mb-put-bigram! pool p1 cur (s32vector nxt)))
  (void))

(def (mb-pool-observe-token! (pool : multi-branch-draft-pool) (tok : :fixnum)) => :void
  (using (p pool :- multi-branch-draft-pool)
    (when (fx>= tok 0)
      (let ((len p.ring-len) (rg p.ring))
        (if (fx< len 16)
          (begin (s32vector-set! rg len tok) (set! p.ring-len (fx+ len 1)))
          (begin
            (do ((i 0 (fx+ i 1))) ((fx>= i 15))
              (s32vector-set! rg i (s32vector-ref rg (fx+ i 1))))
            (s32vector-set! rg 15 tok)))
        (let ((n p.ring-len))
          (do ((s (fxmax 0 (fx- n (fx+ 2 +mb-pool-max-chain+))) (fx+ s 1)))
              ((fx>= s (fx- n 2)))
            (let* ((rem (fxmin +mb-pool-max-chain+ (fx- n (fx+ s 2))))
                   (ch  (%copy-s32-slice rg (fx+ s 2) rem)))
              (%mb-put-bigram! p (s32vector-ref rg s) (s32vector-ref rg (fx+ s 1)) ch)))
          (do ((s (fxmax 0 (fx- n (fx+ 3 +mb-pool-max-chain+))) (fx+ s 1)))
              ((fx>= s (fx- n 3)))
            (let* ((rem (fxmin +mb-pool-max-chain+ (fx- n (fx+ s 3))))
                   (ch  (%copy-s32-slice rg (fx+ s 3) rem)))
              (%mb-put-trigram! p (s32vector-ref rg s) (s32vector-ref rg (fx+ s 1))
                                (s32vector-ref rg (fx+ s 2)) ch)))))))
  (void))

(def (any-seq->s32 toks) => :s32vector
  (cond
    ((s32vector? toks) (:- toks :s32vector))
    ((vector? toks)
     (let* ((n (vector-length toks)) (sv (make-s32vector n 0)))
       (do ((i 0 (fx+ i 1))) ((fx>= i n))
         (s32vector-set! sv i (:- (vector-ref toks i) :fixnum)))
       sv))
    ((list? toks)
     (let* ((n (length toks)) (sv (make-s32vector n 0)))
       (let lp ((xs toks) (i 0))
         (when (pair? xs)
           (s32vector-set! sv i (:- (car xs) :fixnum))
           (lp (cdr xs) (fx+ i 1))))
       sv))
    (else (make-s32vector 0 0))))

(def (mb-pool-sync-ring-tail! (pool : multi-branch-draft-pool) (vec : :s32vector)) => :void
  (using (p pool :- multi-branch-draft-pool)
    (let* ((n    (s32vector-length vec))
           (keep (fxmin 16 n))
           (off  (fx- n keep)))
      (do ((k 0 (fx+ k 1))) ((fx>= k keep))
        (s32vector-set! p.ring k (s32vector-ref vec (fx+ off k))))
      (set! p.ring-len keep)))
  (void))

(def (mb-pool-seed-delta-tokens! (pool : multi-branch-draft-pool)
                                 (vec : :s32vector)
                                 (start-idx : :fixnum)) => :fixnum
  (using (p pool :- multi-branch-draft-pool)
    (let* ((n   (s32vector-length vec))
           (lo  (fxmax 1 (fx- start-idx 2)))
           (ins 0))
      (do ((i lo (fx+ i 1))) ((fx>= i (fx- n 1)))
        (let* ((rem (fxmin +mb-pool-max-chain+ (fx- (fx- n i) 1)))
               (ch  (%copy-s32-slice vec (fx+ i 1) rem)))
          (%mb-put-bigram! p (s32vector-ref vec (fx- i 1)) (s32vector-ref vec i) ch)
          (set! ins (fx+ ins 1))
          (when (fx>= i 2)
            (%mb-put-trigram! p (s32vector-ref vec (fx- i 2))
                              (s32vector-ref vec (fx- i 1)) (s32vector-ref vec i) ch))))
      (mb-pool-sync-ring-tail! p vec)
      ins)))

(def (mb-pool-seed-tokens! (pool : multi-branch-draft-pool) toks) => :fixnum
  (mb-pool-seed-delta-tokens! pool (any-seq->s32 toks) 1))

(def (mb-pool-query-trigram (pool : multi-branch-draft-pool)
                            (p2 : :fixnum) (p1 : :fixnum) (cur : :fixnum))
  (using (p pool :- multi-branch-draft-pool)
    (if (or (fx< p2 0) (fx< p1 0) (fx< cur 0))
      #f
      (let ((hit (hash-get p.trigrams (%trigram-key p2 p1 cur))))
        (if (and (s32vector? hit) (fx> (s32vector-length hit) 0))
          (begin (set! p.trigram-hits (fx+ p.trigram-hits 1)) hit)
          #f)))))

(def (mb-pool-query-bigram-branches (pool : multi-branch-draft-pool)
                                    (p1 : :fixnum) (cur : :fixnum)) => :list
  (using (p pool :- multi-branch-draft-pool)
    (if (or (fx< p1 0) (fx< cur 0))
      '()
      (let ((hit (hash-get p.bigrams (%bigram-key2 p1 cur))))
        (if (and (list? hit) (pair? hit))
          (begin (set! p.bigram-hits (fx+ p.bigram-hits 1)) hit)
          '())))))

;; Strictly read-only, zero-mutation probe for parallel Chase-Lev `WSDeque` Actors (`CP-2`):
;; returns `#f` or an `s32vector` continuation chain without mutating any pool counters.
(def (mb-pool-peek-chain-readonly (pool : multi-branch-draft-pool)
                                  (p2 : :fixnum) (p1 : :fixnum) (cur : :fixnum))
  (using (p pool :- multi-branch-draft-pool)
    (let ((tg (and (fx>= p2 0) (fx>= p1 0) (fx>= cur 0)
                   (hash-get p.trigrams (%trigram-key p2 p1 cur)))))
      (if (and (s32vector? tg) (fx> (s32vector-length tg) 0))
        tg
        (let ((bg (and (fx>= p1 0) (fx>= cur 0)
                       (hash-get p.bigrams (%bigram-key2 p1 cur)))))
          (and (list? bg) (pair? bg)
               (s32vector? (car bg))
               (fx> (s32vector-length (car bg)) 0)
               (car bg)))))))

(def (mb-pool-stats (pool : multi-branch-draft-pool)) => :list
  (using (p pool :- multi-branch-draft-pool)
    `((trigram-keys . ,(hash-length p.trigrams))
      (bigram-keys  . ,(hash-length p.bigrams))
      (trigram-ins  . ,p.trigram-ins)
      (bigram-ins   . ,p.bigram-ins)
      (trigram-hits . ,p.trigram-hits)
      (bigram-hits  . ,p.bigram-hits))))
