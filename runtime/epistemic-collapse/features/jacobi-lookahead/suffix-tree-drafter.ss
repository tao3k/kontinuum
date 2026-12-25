;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
;;; Feature:   Long-Context Inverted Suffix-Window Multi-Branch Tree Drafter,
;;;            Fused Single-Wave `R1`+Tree Staging, & Live Six-Guard `R0` CST Executor
;;;
;;; Exploits the Apple Silicon AMX sweet-spot (`B = 16..32` pure-attention at
;;; `166–215 tok/s`, `B <= 8` Zero-Blit Tree-WY GDN) by:
;;;   1. Maintaining a flat `8192`-token history buffer + O(1) inverted posting
;;;      ring (`16` recent positions per token) for exact longest-suffix matching
;;;      (`L >= 2`, up to `31`-token continuations + top-3 competing sibling forks);
;;;   2. Fusing `R1` hard-certified forced prefixes (`[cur, f_0..f_{k-1}]`) directly
;;;      with speculative suffix-tree branches rooted at `f_{k-1}` into ONE single
;;;      Metal verification wave (`forced-prefix-len = k`);
;;;   3. Executing live `R0` Six-Guard CST reuse receipts (`verify-six-guard-cst-r0-reuse`)
;;;      in ONE coalesced `gpu-prog-sync-forced-span!` AMX wave (`0` DRAM reads per token).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        "../structural-grammar/registry.ss"
        "../structural-grammar/engine.ss")

(export
  ;; 0. Multi-Branch Trigram + Top-3 Bigram Context Pool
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
  any-seq->s32

  ;; 1. Long-Context Inverted Suffix-Window Multi-Branch Tree Drafter
  +suffix-drafter-default-cap+
  +suffix-drafter-postings-per-tok+
  (struct-out suffix-window-drafter)
  create-suffix-window-drafter
  suffix-drafter-reset!
  suffix-drafter-observe-token!
  suffix-drafter-seed-tokens!
  suffix-drafter-propose-from-root!
  mtp-suffix-tip-extend-count
  suffix-drafter-extend-linear-tip!
  suffix-drafter-peek-readonly!
  suffix-drafter-stats
  build-fused-r1-suffix-tree!
  execute-r0-six-guard-cst-span!
  SuffixWindowTreeDrafter.)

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

(def +suffix-drafter-default-cap+      16384)
(def +suffix-drafter-postings-per-tok+ 64)
(def +suffix-drafter-max-match-back+   16)
(def +suffix-drafter-max-candidates+   6)

;; ============================================================================
;; 1. Long-Context Inverted Suffix-Window Multi-Branch Tree Drafter
;; ============================================================================

;; Each entry in `postings` is an `s32vector` of length `17`:
;;   slot `0`       = total write count (`w >= 0`)
;;   slots `1 .. 16` = ring of most recent token indices `pos` in `history`.
(defstruct suffix-window-drafter
  ((history       : :s32vector)
   (len           : :fixnum)
   (cap           : :fixnum)
   (postings      : :t)       ;; fixnum hash-table: tok -> s32vector[17]
   (queries       : :fixnum)
   (spine-hits    : :fixnum)
   (branch-forks  : :fixnum)
   (max-match-len : :fixnum))
  transparent: #t
  final: #t)

(def (create-suffix-window-drafter (cap : :fixnum := +suffix-drafter-default-cap+))
  => suffix-window-drafter
  (let ((c (fxmax 256 cap)))
    (make-suffix-window-drafter
      (make-s32vector c -1)
      0 c (make-hash-table-eqv)
      0 0 0 0)))

(def (suffix-drafter-reset! (drv : suffix-window-drafter)) => :void
  (using (d drv :- suffix-window-drafter)
    (set! d.len 0)
    (hash-clear! d.postings)
    (set! d.queries 0)
    (set! d.spine-hits 0)
    (set! d.branch-forks 0)
    (set! d.max-match-len 0))
  (void))

(def (%record-posting! (postings : :t) (tok : :fixnum) (pos : :fixnum)) => :void
  (let ((ring (hash-get postings tok)))
    (if (s32vector? ring)
      (let* ((rv (:- ring :s32vector))
             (w  (s32vector-ref rv 0))
             (sl (fx+ 1 (fxmodulo w +suffix-drafter-postings-per-tok+))))
        (s32vector-set! rv sl pos)
        (s32vector-set! rv 0 (fx+ w 1)))
      (let ((rv (make-s32vector (fx+ 1 +suffix-drafter-postings-per-tok+) -1)))
        (s32vector-set! rv 0 1)
        (s32vector-set! rv 1 pos)
        (hash-put! postings tok rv))))
  (void))

(def (%compact-history-half! (d : suffix-window-drafter)) => :void
  (let* ((half (fxquotient d.cap 2))
         (keep (fx- d.len half))
         (hist d.history))
    (hash-clear! d.postings)
    (do ((i 0 (fx+ i 1))) ((fx>= i keep))
      (let ((tk (s32vector-ref hist (fx+ half i))))
        (s32vector-set! hist i tk)
        (%record-posting! d.postings tk i)))
    (set! d.len keep))
  (void))

(def (suffix-drafter-observe-token! (drv : suffix-window-drafter) (tok : :fixnum)) => :void
  (using (d drv :- suffix-window-drafter)
    (when (fx>= tok 0)
      (when (fx>= d.len d.cap)
        (%compact-history-half! d))
      (let ((pos d.len))
        (s32vector-set! d.history pos tok)
        (%record-posting! d.postings tok pos)
        (set! d.len (fx+ pos 1)))))
  (void))

(def (suffix-drafter-seed-tokens! (drv : suffix-window-drafter) toks) => :fixnum
  (let ((n (cond
             ((s32vector? toks)
              (let ((m (s32vector-length (:- toks :s32vector))))
                (do ((i 0 (fx+ i 1))) ((fx>= i m) m)
                  (suffix-drafter-observe-token! drv (s32vector-ref (:- toks :s32vector) i)))))
             ((vector? toks)
              (let ((m (vector-length (:- toks :vector))))
                (do ((i 0 (fx+ i 1))) ((fx>= i m) m)
                  (suffix-drafter-observe-token! drv (:- (vector-ref (:- toks :vector) i) :fixnum)))))
             ((list? toks)
              (let lp ((xs toks) (c 0 :- :fixnum)) => :fixnum
                (if (null? xs) c
                  (begin
                    (suffix-drafter-observe-token! drv (:- (car xs) :fixnum))
                    (lp (cdr xs) (fx+ c 1))))))
             (else 0))))
    n))

;; Compute exact backward suffix match length `>= 1` at `history[pos] == cur-tok`
;; comparing `history[pos - 1 - k]` against `tail-vec[tail-len - 1 - k]`.
(def (%match-backward-len (hist : :s32vector) (pos : :fixnum)
                          (tail-vec : :s32vector) (tail-len : :fixnum)
                          (max-back : :fixnum := +suffix-drafter-max-match-back+)) => :fixnum
  (let ((lim (fxmin max-back (fxmin pos tail-len))))
    (let lp ((k 0 :- :fixnum)) => :fixnum
      (if (fx>= k lim)
        (fx+ 1 k)
        (if (fx= (s32vector-ref hist (fx- (fx- pos 1) k))
                 (s32vector-ref tail-vec (fx- (fx- tail-len 1) k)))
          (lp (fx+ k 1))
          (fx+ 1 k))))))

;; Append longest-suffix primary spine + competing prefix-trie multi-branch forks
;; (supporting arbitrary-depth internal bifurcation `d >= 1` via `follow-or-add-node!`
;; and empirical `>= 75%` / `100%` unanimous 2-token consensus promotion) rooted at
;; `root-slot` (where `out-toks[root-slot] == cur-tok`).
;; Returns `(values new-n added-branches best-match-len)`.
(def (suffix-drafter-propose-from-root! (drv : suffix-window-drafter)
                                        (tail-vec : :s32vector)
                                        (tail-len : :fixnum)
                                        (cur-tok : :fixnum)
                                        (root-slot : :fixnum)
                                        (out-toks : :s32vector)
                                        (out-pars : :s32vector)
                                        (cur-n : :fixnum)
                                        (lim : :fixnum)
                                        (min-match-len : :fixnum := 2)
                                        (allow-consensus-1? : :boolean := #f)
                                        (cold-cap : :fixnum := 0)
                                        (hot-streak? : :boolean := #f)
                                        (turn-emitted : :fixnum := 999))
  (using (d drv :- suffix-window-drafter)
    (set! d.queries (fx+ d.queries 1))
    (if (or (fx>= cur-n lim) (fx< cur-tok 0) (fx< root-slot 0) (fx>= root-slot cur-n) (fx<= d.len 1))
      (values cur-n 0 0)
      (let ((ring (hash-get d.postings cur-tok)))
        (if (not (s32vector? ring))
          (values cur-n 0 0)
          (let* ((rv      (:- ring :s32vector))
                 (writes  (s32vector-ref rv 0))
                 (cnt     (fxmin +suffix-drafter-postings-per-tok+ writes))
                 (hist    d.history)
                 (hlen    d.len)
                 (kmax    +suffix-drafter-max-candidates+)
                 ;; Top-6 distinct 3-token-continuation candidates `(t1, t2, t3, pos, mlen)`
                 (c-t1    (make-s32vector kmax -1))
                 (c-t2    (make-s32vector kmax -1))
                 (c-t3    (make-s32vector kmax -1))
                 (c-pos   (make-s32vector kmax -1))
                 (c-mlen  (make-s32vector kmax 0))
                 (c-cnt   0)
                 ;; Boyer-Moore majority candidate on `(hist[pos+1], hist[pos+2])`
                 (tot-occ 0)
                 (maj-t1  -1)
                 (maj-t2  -1)
                 ;; Clamp lookback to in-turn tokens so turn-start words never match
                 ;; boilerplate chat role headers from earlier turns (`turn-emitted <= 2`).
                 (max-back (if (fx<= turn-emitted 2)
                             (fxmax 0 (fx- turn-emitted 1))
                             +suffix-drafter-max-match-back+))
                 (maj-bal 0))
            (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
              (let ((pos (s32vector-ref rv (fx+ 1 i))))
                (when (and (fx>= pos 0) (fx< (fx+ pos 1) hlen))
                  (let* ((t1   (s32vector-ref hist (fx+ pos 1)))
                         (t2   (if (fx< (fx+ pos 2) hlen) (s32vector-ref hist (fx+ pos 2)) -1))
                         (t3   (if (fx< (fx+ pos 3) hlen) (s32vector-ref hist (fx+ pos 3)) -1))
                         (mlen (%match-backward-len hist pos tail-vec tail-len max-back)))
                    (when (fx>= t2 0)
                      (set! tot-occ (fx+ tot-occ 1))
                      (cond
                        ((fx= maj-bal 0) (set! maj-t1 t1) (set! maj-t2 t2) (set! maj-bal 1))
                        ((and (fx= maj-t1 t1) (fx= maj-t2 t2)) (set! maj-bal (fx+ maj-bal 1)))
                        (else (set! maj-bal (fx- maj-bal 1)))))
                    (let find ((j 0))
                      (cond
                        ((fx< j c-cnt)
                         (if (and (fx= (s32vector-ref c-t1 j) t1)
                                  (fx= (s32vector-ref c-t2 j) t2)
                                  (fx= (s32vector-ref c-t3 j) t3))
                           (when (or (fx> mlen (s32vector-ref c-mlen j))
                                     (and (fx= mlen (s32vector-ref c-mlen j))
                                          (fx> pos (s32vector-ref c-pos j))))
                             (s32vector-set! c-mlen j mlen)
                             (s32vector-set! c-pos j pos))
                           (find (fx+ j 1))))
                        ((fx< c-cnt kmax)
                         (s32vector-set! c-t1 c-cnt t1)
                         (s32vector-set! c-t2 c-cnt t2)
                         (s32vector-set! c-t3 c-cnt t3)
                         (s32vector-set! c-pos c-cnt pos)
                         (s32vector-set! c-mlen c-cnt mlen)
                         (set! c-cnt (fx+ c-cnt 1)))
                        (else
                         (let ((w 0))
                           (do ((u 1 (fx+ u 1))) ((fx>= u kmax))
                             (when (or (fx< (s32vector-ref c-mlen u) (s32vector-ref c-mlen w))
                                       (and (fx= (s32vector-ref c-mlen u) (s32vector-ref c-mlen w))
                                            (fx< (s32vector-ref c-pos u) (s32vector-ref c-pos w))))
                               (set! w u)))
                           (when (or (fx> mlen (s32vector-ref c-mlen w))
                                     (and (fx= mlen (s32vector-ref c-mlen w))
                                          (fx> pos (s32vector-ref c-pos w))))
                             (s32vector-set! c-t1 w t1)
                             (s32vector-set! c-t2 w t2)
                             (s32vector-set! c-t3 w t3)
                             (s32vector-set! c-pos w pos)
                             (s32vector-set! c-mlen w mlen))))))))))
            ;; Sort top `c-cnt <= 6` candidates descending by `(mlen, pos)`.
            (do ((a 0 (fx+ a 1))) ((fx>= a (fx- c-cnt 1)))
              (do ((b (fx+ a 1) (fx+ b 1))) ((fx>= b c-cnt))
                (let ((ma (s32vector-ref c-mlen a)) (mb (s32vector-ref c-mlen b)))
                  (when (or (fx> mb ma)
                            (and (fx= mb ma) (fx> (s32vector-ref c-pos b) (s32vector-ref c-pos a))))
                    (let ((p (s32vector-ref c-pos a)) (m ma)
                          (x1 (s32vector-ref c-t1 a)) (x2 (s32vector-ref c-t2 a)) (x3 (s32vector-ref c-t3 a)))
                      (s32vector-set! c-pos a (s32vector-ref c-pos b))
                      (s32vector-set! c-mlen a mb)
                      (s32vector-set! c-t1 a (s32vector-ref c-t1 b))
                      (s32vector-set! c-t2 a (s32vector-ref c-t2 b))
                      (s32vector-set! c-t3 a (s32vector-ref c-t3 b))
                      (s32vector-set! c-pos b p) (s32vector-set! c-mlen b m)
                      (s32vector-set! c-t1 b x1) (s32vector-set! c-t2 b x2) (s32vector-set! c-t3 b x3))))))
            (let* ((best-m (if (fx> c-cnt 0) (s32vector-ref c-mlen 0) 0))
                   (min-m  (fxmax 1 min-match-len))
                   ;; Empirical 2-token consensus promotion (`best-m <= 2`):
                   ;; - `cons-hit?`: `>= 75%` over `>= 2` occs (caps cold probe to B=2)
                   ;; - `strong-cons?`: `>= 85%` over `>= 4` occs (deterministic
                   ;;   subword/code-fence anchor -> safe for full wave width even cold!)
                   (cons-mc-mp
                     (if (and allow-consensus-1? (fx>= best-m 1) (fx<= best-m 2) (fx>= tot-occ 2) (fx>= maj-t1 0))
                       (let ((mc 0) (mp -1))
                         (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
                           (let ((pos (s32vector-ref rv (fx+ 1 i))))
                             (when (and (fx>= pos 0) (fx< (fx+ pos 2) hlen)
                                        (fx= (s32vector-ref hist (fx+ pos 1)) maj-t1)
                                        (fx= (s32vector-ref hist (fx+ pos 2)) maj-t2))
                               (set! mc (fx+ mc 1))
                               (when (fx> pos mp) (set! mp pos)))))
                         (cons mc mp))
                       (cons 0 -1)))
                   (cons-mc (car cons-mc-mp))
                   (cons-pos (if (fx>= (fx* 100 cons-mc) (fx* 75 tot-occ)) (cdr cons-mc-mp) -1))
                   (cons-hit? (and (fx= best-m 1) (fx>= cons-pos 0)))
                   ;; Shannon Rare-Anchor Uniqueness Collapse: a token appearing EXACTLY ONCE
                   ;; (`tot-occ == 1`) in a context of `>= 32` tokens carries maximum self-information
                   ;; (`I(x) = log2(hlen) >= 5..13 bits`, never a stopword), collapsing conditional
                   ;; entropy of its verbatim continuation (still guarded by entropy-governor!).
                   (uniq-hit? (and allow-consensus-1? (fx= best-m 1) (fx= tot-occ 1)
                                   (fx>= hlen 128) (fx> c-cnt 0)))
                   (strong-cons? (and (fx>= cons-pos 0) (fx>= tot-occ 4)
                                      (fx>= (fx* 100 cons-mc) (fx* 85 tot-occ)))))
              (if (or (fx= c-cnt 0) (and (fx< best-m min-m) (not cons-hit?) (not uniq-hit?)))
                (values cur-n 0 0)
                (let* ((eff-lim  (cond
                                   ((or hot-streak? strong-cons? (fx>= best-m 3) (fx<= cold-cap 0))
                                    lim)
                                   (cons-hit?
                                    (fxmin lim (fx+ cur-n 1)))
                                   (else
                                    (fxmin lim (fx+ cur-n (fxmax 1 (fx- cold-cap 1)))))))
                       (n        cur-n)
                       (branches 0)
                       ;; Reserve fork budget ONLY when a competing branch ties at the same
                       ;; maximum suffix depth `best-m` (preserving full B=16 linear spines
                       ;; on unique verbatim code/context matches!).
                       (has-alt? (and (not cons-hit?) (fx>= c-cnt 2)
                                      (fx= (s32vector-ref c-mlen 1) best-m)))
                       (rem-tot  (fx- eff-lim cur-n))
                       (fork-res (cond
                                   ((not has-alt?) 0)
                                   ((fx<= rem-tot 3) 1)
                                   ((fx<= rem-tot 8) 2)
                                   (else 4)))
                       (spine-lim (fxmax (fx+ cur-n 1) (fx- eff-lim fork-res))))
                  (letrec ((find-child
                             (lambda ((par : :fixnum) (tok : :fixnum))
                               (let lp ((k (fx+ par 1)))
                                 (cond
                                   ((fx>= k n) #f)
                                   ((and (fx= (s32vector-ref out-pars k) par)
                                         (fx= (s32vector-ref out-toks k) tok))
                                    k)
                                   (else (lp (fx+ k 1)))))))
                           (child-count
                             (lambda ((par : :fixnum)) => :fixnum
                               (let lp ((k (fx+ par 1)) (c 0 :- :fixnum)) => :fixnum
                                 (if (fx>= k n) c
                                   (lp (fx+ k 1) (if (fx= (s32vector-ref out-pars k) par) (fx+ c 1) c))))))
                           (follow-or-add-node!
                             (lambda ((par : :fixnum) (tok : :fixnum))
                               (if (or (fx< par 0) (fx>= par n) (fx< tok 0))
                                 #f
                                 (let ((ex (find-child par tok)))
                                   (if ex
                                     ex
                                     (if (fx>= n eff-lim)
                                       #f
                                       (let ((idx n) (pc (child-count par)))
                                         (s32vector-set! out-toks idx tok)
                                         (s32vector-set! out-pars idx par)
                                         (set! n (fx+ n 1))
                                         (when (fx> pc 0) (set! branches (fx+ branches 1)))
                                         idx))))))))
                    ;; 1. Copy primary longest-suffix (or certified consensus) spine
                    (let ((p0 (if cons-hit? cons-pos (s32vector-ref c-pos 0))))
                      (let lp ((hi (fx+ p0 1)) (par root-slot))
                        (when (and (fx< hi hlen) (fx< n spine-lim))
                          (let ((idx (follow-or-add-node! par (s32vector-ref hist hi))))
                            (when idx (lp (fx+ hi 1) (:- idx :fixnum)))))))
                    ;; 2. Merge competing prefix-trie forks (at matching depth on deep spines!)
                    (let ((alt-min (if cons-hit? 1 (if (fx>= best-m 4) best-m 2))))
                      (do ((ci 1 (fx+ ci 1))) ((or (fx>= ci c-cnt) (fx>= n eff-lim)))
                        (when (fx>= (s32vector-ref c-mlen ci) alt-min)
                          (let* ((pi     (s32vector-ref c-pos ci))
                                 (rem-c  (fxmax 1 (fx- c-cnt ci)))
                                 (b-lim  (fxmin eff-lim (fx+ n (fxmax 2 (fxquotient (fx- eff-lim n) rem-c))))))
                            (let blp ((hi (fx+ pi 1)) (par root-slot) (steps 0))
                              (when (and (fx< hi hlen) (fx< n b-lim) (fx< steps eff-lim))
                                (let ((idx (follow-or-add-node! par (s32vector-ref hist hi))))
                                  (when idx (blp (fx+ hi 1) (:- idx :fixnum) (fx+ steps 1))))))))))
                    (when (fx> n cur-n) (set! d.spine-hits (fx+ d.spine-hits 1)))
                    (when (fx> branches 0) (set! d.branch-forks (fx+ d.branch-forks branches)))
                    (when (fx> best-m d.max-match-len) (set! d.max-match-len best-m))
                    (values n branches (if (or cons-hit? uniq-hit?) 2 best-m))))))))))))

(def (suffix-drafter-stats (drv : suffix-window-drafter)) => :list
  (using (d drv :- suffix-window-drafter)
    `((history-len   . ,d.len)
      (unique-tokens . ,(hash-length d.postings))
      (queries       . ,d.queries)
      (spine-hits    . ,d.spine-hits)
      (branch-forks  . ,d.branch-forks)
      (max-match-len . ,d.max-match-len))))

;; ============================================================================
;; 2. Fused Single-Wave `R1` Forced-Prefix + Suffix Tree Staging
;; ============================================================================

;; Stage `[cur-tok, f_0, ..., f_{r1-k-1}, spec_tree...]` into `out-toks`/`out-pars`
;; so ONE single GPU wave commits `r1-k` forced tokens + `1` free prediction +
;; all speculatively matched suffix-tree tokens after `f_{r1-k-1}`!
;; Returns `(values total-v-n spec-nodes-added added-branches)`.
(def (build-fused-r1-suffix-tree! (drv : suffix-window-drafter)
                                  (tail-vec : :s32vector)
                                  (tail-len : :fixnum)
                                  (cur-tok : :fixnum)
                                  (r1-buf : :s32vector)
                                  (r1-k : :fixnum)
                                  (out-toks : :s32vector)
                                  (out-pars : :s32vector)
                                  (cap : :fixnum)
                                  (has-rec? : :boolean))
  (let* ((hw-lim  (if has-rec? 8 32))
         (lim     (fxmax 1 (fxmin (fxmin cap hw-lim)
                                  (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
         (base-n  (fx+ 1 r1-k)))
    (if (or (fx<= r1-k 0) (fx>= base-n lim))
      (values 0 0 0)
      (begin
        ;; Stage forced prefix chain `0 -> 1 -> ... -> r1-k`
        (s32vector-set! out-toks 0 cur-tok)
        (s32vector-set! out-pars 0 -1)
        (do ((i 0 (fx+ i 1))) ((fx>= i r1-k))
          (s32vector-set! out-toks (fx+ i 1) (s32vector-ref r1-buf i))
          (s32vector-set! out-pars (fx+ i 1) i))
        ;; Build extended suffix tail `[tail-vec..., cur-tok, f_0..f_{r1-k-2}]`
        ;; immediately preceding `root = f_{r1-k-1}`!
        (let* ((h-take  (fxmin 8 (fxmax 0 tail-len)))
               (h-off   (fxmax 0 (fx- tail-len h-take)))
               (t-len   (fx+ h-take r1-k))
               (tail    (make-s32vector (fxmax 1 t-len) -1)))
          (do ((j 0 (fx+ j 1))) ((fx>= j h-take))
            (s32vector-set! tail j (s32vector-ref tail-vec (fx+ h-off j))))
          (s32vector-set! tail h-take cur-tok)
          (do ((j 0 (fx+ j 1))) ((fx>= j (fx- r1-k 1)))
            (s32vector-set! tail (fx+ h-take (fx+ 1 j)) (s32vector-ref r1-buf j)))
          (let ((root-tok (s32vector-ref r1-buf (fx- r1-k 1))))
            (let-values (((new-n br _ml)
                          (suffix-drafter-propose-from-root!
                            drv tail t-len root-tok r1-k out-toks out-pars base-n lim 2)))
              (values new-n (fx- new-n base-n) br))))))))

;; ============================================================================
;; 3. Live Six-Guard `R0` Incremental CST Reuse Executor
;; ============================================================================

;; Verify all 6 guards (`verify-six-guard-cst-r0-reuse`) and, if admitted,
;; commit the verified cached span in ONE coalesced `gpu-prog-sync-forced-span!`
;; AMX wave (`0` DRAM reads per reused token!).
;; Returns `(values n-emitted nan-inf reason-sym reused-tokens)`.
(def (execute-r0-six-guard-cst-span! prog tenc
                                     (receipt : cst-r0-reuse-receipt)
                                     (pinned-snapshot : grammar-turn-snapshot)
                                     asp-overlay
                                     (cur-tok : :fixnum)
                                     (out-accepted : :s32vector)
                                     (sync-buf : :s32vector)
                                     (room : :fixnum))
  (let ((verdict (verify-six-guard-cst-r0-reuse receipt pinned-snapshot asp-overlay)))
    (if (not (cst-r0-reuse-verdict-admitted? verdict))
      (values 0 0 (cst-r0-reuse-verdict-reason verdict) 0)
      (let* ((ctoks   (cst-r0-reuse-verdict-tokens verdict))
             (max-m   (fxmin (fx- (s32vector-length sync-buf) 1) (fxmax 0 (fx- room 1))))
             (m       (fxmin (s32vector-length ctoks) max-m)))
        (if (fx<= m 0)
          (values 0 0 'guard-empty-room 0)
          (begin
            (s32vector-set! sync-buf 0 cur-tok)
            (do ((i 0 (fx+ i 1))) ((fx>= i m))
              (let ((tk (s32vector-ref ctoks i)))
                (s32vector-set! sync-buf (fx+ i 1) tk)
                (s32vector-set! out-accepted i tk)))
            (let* ((want-lm? (fx< m room))
                   (sync-n   (fx+ m 1))
                   (nt       (gpu-prog-sync-forced-span! prog tenc sync-buf sync-n (if want-lm? 1 0))))
              (if (fx< nt 0)
                (values 0 1 'r0-sync-error 0)
                (let ((n-em (if want-lm? (fx+ m 1) m)))
                  (when want-lm? (s32vector-set! out-accepted m nt))
                  (values n-em 0 'r0-cst-reuse m))))))))))

;; Strictly read-only, zero-mutation suffix continuation peek for parallel
;; Chase-Lev `WSDeque` Actors (`CP-2`): writes ONLY into caller-private `out-toks`/`out-pars`
;; and NEVER mutates any field on `drv`. Returns `(values n-nodes match-len)`.
(def (suffix-drafter-peek-readonly! (drv : suffix-window-drafter)
                                    (p2 : :fixnum) (p1 : :fixnum) (cur-tok : :fixnum)
                                    (out-toks : :s32vector) (out-pars : :s32vector)
                                    (lim : :fixnum))
  (using (d drv :- suffix-window-drafter)
    (let ((cap (fxmin lim (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))))
      (if (or (fx<= cap 1) (fx< cur-tok 0) (fx<= d.len 1))
        (values 1 0)
        (let ((ring (hash-get d.postings cur-tok)))
          (if (not (s32vector? ring))
            (values 1 0)
            (let* ((rv     (:- ring :s32vector))
                   (cnt    (fxmin +suffix-drafter-postings-per-tok+ (s32vector-ref rv 0)))
                   (hist   d.history)
                   (hlen   d.len)
                   (best-p -1)
                   (best-m 0))
              (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
                (let ((pos (s32vector-ref rv (fx+ 1 i))))
                  (when (and (fx>= pos 0) (fx< (fx+ pos 1) hlen))
                    (let* ((m1 (if (and (fx>= p1 0) (fx>= pos 1)
                                        (fx= (s32vector-ref hist (fx- pos 1)) p1))
                                 2 1))
                           (ml (if (and (fx= m1 2) (fx>= p2 0) (fx>= pos 2)
                                        (fx= (s32vector-ref hist (fx- pos 2)) p2))
                                 3 m1)))
                      (when (or (fx> ml best-m)
                                (and (fx= ml best-m) (fx> pos best-p)))
                        (set! best-m ml)
                        (set! best-p pos))))))
              (if (or (fx< best-m 2) (fx< best-p 0))
                (values 1 0)
                (let ((take (fxmin (fx- cap 1) (fx- hlen (fx+ best-p 1)))))
                  (s32vector-set! out-toks 0 cur-tok)
                  (s32vector-set! out-pars 0 -1)
                  (do ((k 0 (fx+ k 1))) ((fx>= k take) (values (fx+ 1 take) best-m))
                    (s32vector-set! out-toks (fx+ 1 k) (s32vector-ref hist (fx+ best-p (fx+ 1 k))))
                    (s32vector-set! out-pars (fx+ 1 k) k)))))))))))

;; Pure Lean-bound linear spine-tip suffix extension count
;; (`HandoffShortlistSpineAndLookaheadLaw.lean`):
;; strictly requires an active linear MTP spine (`cur-n >= 2`), exact backward
;; context match `match-len >= max(3, min-match-len)` covering the live spine tip,
;; and bounds total wave width `<= min(max-cap, verify-cap)` with zero branching.
(def (mtp-suffix-tip-extend-count
       (cur-n : :fixnum) (match-len : :fixnum) (min-match-len : :fixnum)
       (avail-after : :fixnum) (max-cap : :fixnum) (verify-cap : :fixnum)) => :fixnum
  (let ((eff-cap (fxmin max-cap verify-cap)))
    (if (and (fx>= cur-n 2)
             (fx< cur-n eff-cap)
             (fx>= match-len (fxmax 3 min-match-len))
             (fx> avail-after 0))
      (fxmin avail-after (fx- eff-cap cur-n))
      0)))

;; Zero-GPU pure-linear MTP spine-tip extension using the live suffix index
;; (prompt + `<think>` + answer history): matches backwards over the virtual
;; sequence `ring[0..tlen-1] ++ v-toks[0..cur-n-2]` anchored at `v-toks[cur-n-1]`
;; with zero allocations and extends strictly linearly (`v-pars[dst] = dst - 1`).
(def (suffix-drafter-extend-linear-tip!
       (drv : suffix-window-drafter)
       (ring : :s32vector) (tlen : :fixnum)
       (v-toks : :s32vector) (v-pars : :s32vector)
       (cur-n : :fixnum) (max-cap : :fixnum) (verify-cap : :fixnum)
       (min-match-len : :fixnum := 3)) => :fixnum
  (let ((eff-cap (fxmin max-cap verify-cap)))
    (if (or (fx< cur-n 2) (fx>= cur-n eff-cap))
      cur-n
      (using (d drv :- suffix-window-drafter)
        (let* ((tip  (s32vector-ref v-toks (fx- cur-n 1)))
               (post (and (fx>= tip 0) (fx> d.len 1) (hash-get d.postings tip))))
          (if (not (s32vector? post))
            cur-n
            (let* ((rv      (:- post :s32vector))
                   (cnt     (fxmin +suffix-drafter-postings-per-tok+ (s32vector-ref rv 0)))
                   (hist    d.history)
                   (hlen    d.len)
                   (pref-n  (fx- cur-n 1))
                   (best-m  0)
                   (best-p  -1))
              (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
                (let ((pos (s32vector-ref rv (fx+ 1 i))))
                  (when (and (fx>= pos 1) (fx< (fx+ pos 1) hlen))
                    (let ((mlen
                            (let lp ((k 1))
                              (cond
                                ((or (fx> k +suffix-drafter-max-match-back+) (fx< (fx- pos k) 0))
                                 k)
                                ((fx<= k pref-n)
                                 (if (fx= (s32vector-ref hist (fx- pos k))
                                          (s32vector-ref v-toks (fx- pref-n k)))
                                   (lp (fx+ k 1))
                                   k))
                                (else
                                 (let ((ri (fx- tlen (fx- k pref-n))))
                                   (if (and (fx>= ri 0)
                                            (fx= (s32vector-ref hist (fx- pos k))
                                                 (s32vector-ref ring ri)))
                                     (lp (fx+ k 1))
                                     k)))))))
                      (when (or (fx> mlen best-m)
                                (and (fx= mlen best-m) (fx> pos best-p)))
                        (set! best-m mlen)
                        (set! best-p pos))))))
              (if (fx< best-p 0)
                cur-n
                (let ((add (mtp-suffix-tip-extend-count
                             cur-n best-m min-match-len
                             (fx- hlen (fx+ best-p 1))
                             max-cap verify-cap)))
                  (if (fx<= add 0)
                    cur-n
                    (begin
                      (do ((j 0 (fx+ j 1))) ((fx>= j add))
                        (let ((dst (fx+ cur-n j)))
                          (s32vector-set! v-toks dst (s32vector-ref hist (fx+ best-p (fx+ 1 j))))
                          (s32vector-set! v-pars dst (fx- dst 1))))
                      (set! d.spine-hits (fx+ d.spine-hits 1))
                      (when (fx> best-m d.max-match-len) (set! d.max-match-len best-m))
                      (fx+ cur-n add))))))))))))

(.def (SuffixWindowTreeDrafter. self [AlgorithmEngineBase.])
  feature-name:        'decode-suffix-window-multibranch-tree-and-r0-r1-fusion
  implementation-name: 'inverted-8k-suffix-amx-tree-fused-r1-and-six-guard-r0-executor
  zero-ulp-exact?:     #t
  create:              create-suffix-window-drafter
  seed-tokens!:        suffix-drafter-seed-tokens!
  propose-from-root!:  suffix-drafter-propose-from-root!
  mtp-suffix-tip-extend-count
  suffix-drafter-extend-linear-tip!
  build-fused-r1!:     build-fused-r1-suffix-tree!
  exec-r0-cst-span!:   execute-r0-six-guard-cst-span!
  stats:               suffix-drafter-stats)
