;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/suffix-tree-drafter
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
        "../../device-program.ss"
        "../../device-wave-actuator.ss"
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
  mb-pool-seed-tokens!
  mb-pool-observe-token!
  mb-pool-observe-pair!
  mb-pool-query-trigram
  mb-pool-query-bigram-branches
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
  suffix-drafter-stats
  build-fused-r1-suffix-tree!
  execute-r0-six-guard-cst-span!
  SuffixWindowTreeDrafter.)

(def +mb-pool-max-branches+ 3)
(def +mb-pool-max-chain+    6)
(def +mb-pool-default-cap+  1024)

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

(def (mb-pool-seed-tokens! (pool : multi-branch-draft-pool) toks) => :fixnum
  (using (p pool :- multi-branch-draft-pool)
    (let* ((vec (any-seq->s32 toks)) (n (s32vector-length vec)) (ins 0))
      (do ((i 1 (fx+ i 1))) ((fx>= i (fx- n 1)))
        (let* ((rem (fxmin +mb-pool-max-chain+ (fx- (fx- n i) 1)))
               (ch  (%copy-s32-slice vec (fx+ i 1) rem)))
          (%mb-put-bigram! p (s32vector-ref vec (fx- i 1)) (s32vector-ref vec i) ch)
          (set! ins (fx+ ins 1))
          (when (fx>= i 2)
            (%mb-put-trigram! p (s32vector-ref vec (fx- i 2))
                              (s32vector-ref vec (fx- i 1)) (s32vector-ref vec i) ch))))
      (let* ((keep (fxmin 16 n)) (off (fx- n keep)))
        (do ((k 0 (fx+ k 1))) ((fx>= k keep))
          (s32vector-set! p.ring k (s32vector-ref vec (fx+ off k))))
        (set! p.ring-len keep))
      ins)))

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

(def (mb-pool-stats (pool : multi-branch-draft-pool)) => :list
  (using (p pool :- multi-branch-draft-pool)
    `((trigram-keys . ,(hash-length p.trigrams))
      (bigram-keys  . ,(hash-length p.bigrams))
      (trigram-ins  . ,p.trigram-ins)
      (bigram-ins   . ,p.bigram-ins)
      (trigram-hits . ,p.trigram-hits)
      (bigram-hits  . ,p.bigram-hits))))

(def +suffix-drafter-default-cap+      8192)
(def +suffix-drafter-postings-per-tok+ 16)
(def +suffix-drafter-max-match-back+   16)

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
                          (tail-vec : :s32vector) (tail-len : :fixnum)) => :fixnum
  (let ((lim (fxmin +suffix-drafter-max-match-back+ (fxmin pos tail-len))))
    (let lp ((k 0 :- :fixnum)) => :fixnum
      (if (fx>= k lim)
        (fx+ 1 k)
        (if (fx= (s32vector-ref hist (fx- (fx- pos 1) k))
                 (s32vector-ref tail-vec (fx- (fx- tail-len 1) k)))
          (lp (fx+ k 1))
          (fx+ 1 k))))))

;; Append longest-suffix primary spine + up to 2 competing multi-branch sibling
;; forks rooted at `root-slot` (where `out-toks[root-slot] == cur-tok`) into
;; `out-toks[cur-n .. lim-1]` / `out-pars[cur-n .. lim-1]`.
;; `tail-vec[0 .. tail-len-1]` holds the tokens immediately PRECEDING `cur-tok`.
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
                                        (min-match-len : :fixnum := 2))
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
                 ;; Top-3 distinct next-token candidates: `(tok, pos, match-len)`
                 (c-tok   (make-s32vector 3 -1))
                 (c-pos   (make-s32vector 3 -1))
                 (c-mlen  (make-s32vector 3 0))
                 (c-cnt   0))
            (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
              (let ((pos (s32vector-ref rv (fx+ 1 i))))
                ;; Require `pos + 1 < hlen` so continuation token exists!
                (when (and (fx>= pos 0) (fx< (fx+ pos 1) hlen))
                  (let* ((nxt  (s32vector-ref hist (fx+ pos 1)))
                         (mlen (%match-backward-len hist pos tail-vec tail-len)))
                    ;; Update existing entry for `nxt`, or insert/replace weakest of 3.
                    (let find ((j 0))
                      (cond
                        ((fx< j c-cnt)
                         (if (fx= (s32vector-ref c-tok j) nxt)
                           (when (or (fx> mlen (s32vector-ref c-mlen j))
                                     (and (fx= mlen (s32vector-ref c-mlen j))
                                          (fx> pos (s32vector-ref c-pos j))))
                             (s32vector-set! c-mlen j mlen)
                             (s32vector-set! c-pos j pos))
                           (find (fx+ j 1))))
                        ((fx< c-cnt 3)
                         (s32vector-set! c-tok c-cnt nxt)
                         (s32vector-set! c-pos c-cnt pos)
                         (s32vector-set! c-mlen c-cnt mlen)
                         (set! c-cnt (fx+ c-cnt 1)))
                        (else
                         ;; Find weakest slot among 0..2
                         (let* ((w0 (if (or (fx< (s32vector-ref c-mlen 1) (s32vector-ref c-mlen 0))
                                            (and (fx= (s32vector-ref c-mlen 1) (s32vector-ref c-mlen 0))
                                                 (fx< (s32vector-ref c-pos 1) (s32vector-ref c-pos 0))))
                                      1 0))
                                (w  (if (or (fx< (s32vector-ref c-mlen 2) (s32vector-ref c-mlen w0))
                                            (and (fx= (s32vector-ref c-mlen 2) (s32vector-ref c-mlen w0))
                                                 (fx< (s32vector-ref c-pos 2) (s32vector-ref c-pos w0))))
                                      2 w0)))
                           (when (or (fx> mlen (s32vector-ref c-mlen w))
                                     (and (fx= mlen (s32vector-ref c-mlen w))
                                          (fx> pos (s32vector-ref c-pos w))))
                             (s32vector-set! c-tok w nxt)
                             (s32vector-set! c-pos w pos)
                             (s32vector-set! c-mlen w mlen))))))))))
            ;; Sort top `c-cnt <= 3` candidates descending by `(mlen, pos)`.
            (let ((swap! (lambda ((a : :fixnum) (b : :fixnum))
                           (let ((tt (s32vector-ref c-tok a))
                                 (tp (s32vector-ref c-pos a))
                                 (tm (s32vector-ref c-mlen a)))
                             (s32vector-set! c-tok a (s32vector-ref c-tok b))
                             (s32vector-set! c-pos a (s32vector-ref c-pos b))
                             (s32vector-set! c-mlen a (s32vector-ref c-mlen b))
                             (s32vector-set! c-tok b tt)
                             (s32vector-set! c-pos b tp)
                             (s32vector-set! c-mlen b tm))))
                  (better? (lambda ((a : :fixnum) (b : :fixnum)) => :boolean
                             (let ((ma (s32vector-ref c-mlen a))
                                   (mb (s32vector-ref c-mlen b)))
                               (or (fx> ma mb)
                                   (and (fx= ma mb)
                                        (fx> (s32vector-ref c-pos a) (s32vector-ref c-pos b))))))))
              (when (and (fx>= c-cnt 2) (better? 1 0)) (swap! 0 1))
              (when (and (fx>= c-cnt 3) (better? 2 1)) (swap! 1 2))
              (when (and (fx>= c-cnt 2) (better? 1 0)) (swap! 0 1)))
            (let ((best-m (if (fx> c-cnt 0) (s32vector-ref c-mlen 0) 0))
                  (min-m  (fxmax 1 min-match-len)))
              (if (or (fx= c-cnt 0) (fx< best-m min-m))
                (values cur-n 0 0)
                (let* ((n        cur-n)
                       (branches 0)
                       (has-alt? (and (fx>= c-cnt 2) (fx>= (s32vector-ref c-mlen 1) 2)))
                       (rem-tot  (fx- lim cur-n))
                       (fork-res (cond
                                   ((not has-alt?) 0)
                                   ((fx<= rem-tot 3) 1)
                                   ((fx<= rem-tot 8) 2)
                                   (else 4)))
                       (spine-lim (fxmax (fx+ cur-n 1) (fx- lim fork-res))))
                  (letrec ((has-child?
                             (lambda ((par : :fixnum) (tok : :fixnum)) => :boolean
                               (let lp ((k (fx+ par 1))) => :boolean
                                 (cond
                                   ((fx>= k n) #f)
                                   ((and (fx= (s32vector-ref out-pars k) par)
                                         (fx= (s32vector-ref out-toks k) tok))
                                    #t)
                                   (else (lp (fx+ k 1)))))))
                           (child-count
                             (lambda ((par : :fixnum)) => :fixnum
                               (let lp ((k (fx+ par 1)) (c 0 :- :fixnum)) => :fixnum
                                 (if (fx>= k n) c
                                   (lp (fx+ k 1) (if (fx= (s32vector-ref out-pars k) par) (fx+ c 1) c))))))
                           (add-node!
                             (lambda ((par : :fixnum) (tok : :fixnum))
                               (if (or (fx>= n lim) (fx< par 0) (fx>= par n) (fx< tok 0) (has-child? par tok))
                                 #f
                                 (let ((idx n) (pc (child-count par)))
                                   (s32vector-set! out-toks idx tok)
                                   (s32vector-set! out-pars idx par)
                                   (set! n (fx+ n 1))
                                   (when (fx> pc 0) (set! branches (fx+ branches 1)))
                                   idx)))))
                    ;; 1. Copy primary longest-suffix spine directly from `history[pos0 + 1 ..]`!
                    (let ((p0 (s32vector-ref c-pos 0)))
                      (let lp ((hi (fx+ p0 1)) (par root-slot))
                        (when (and (fx< hi hlen) (fx< n spine-lim))
                          (let ((idx (add-node! par (s32vector-ref hist hi))))
                            (when idx (lp (fx+ hi 1) (:- idx :fixnum)))))))
                    ;; 2. Attach competing sibling forks (`#2`, `#3` with `mlen >= 2`),
                    ;;    sharing ALL remaining slot budget instead of truncating at depth 2!
                    (do ((ci 1 (fx+ ci 1))) ((or (fx>= ci c-cnt) (fx>= n lim)))
                      (when (fx>= (s32vector-ref c-mlen ci) 2)
                        (let* ((pi     (s32vector-ref c-pos ci))
                               (rem-c  (fxmax 1 (fx- c-cnt ci)))
                               (b-lim  (fxmin lim (fx+ n (fxmax 2 (fxquotient (fx- lim n) rem-c))))))
                          (let blp ((hi (fx+ pi 1)) (par root-slot))
                            (when (and (fx< hi hlen) (fx< n b-lim))
                              (let ((idx (add-node! par (s32vector-ref hist hi))))
                                (when idx (blp (fx+ hi 1) (:- idx :fixnum)))))))))
                    (when (fx> n cur-n)
                      (set! d.spine-hits (fx+ d.spine-hits 1)))
                    (when (fx> branches 0)
                      (set! d.branch-forks (fx+ d.branch-forks branches)))
                    (when (fx> best-m d.max-match-len)
                      (set! d.max-match-len best-m))
                    (values n branches best-m)))))))))))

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

(.def (SuffixWindowTreeDrafter. self [AlgorithmEngineBase.])
  feature-name:        'decode-suffix-window-multibranch-tree-and-r0-r1-fusion
  implementation-name: 'inverted-8k-suffix-amx-tree-fused-r1-and-six-guard-r0-executor
  zero-ulp-exact?:     #t
  create:              create-suffix-window-drafter
  seed-tokens!:        suffix-drafter-seed-tokens!
  propose-from-root!:  suffix-drafter-propose-from-root!
  build-fused-r1!:     build-fused-r1-suffix-tree!
  exec-r0-cst-span!:   execute-r0-six-guard-cst-span!
  stats:               suffix-drafter-stats)
