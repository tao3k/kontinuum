;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Unboxed Suffix Automaton &
;;; Multi-Branch Causal Speculative Tree Drafter
;;; (`std/algorithms/suffix-automaton.ss`).
;;;
;;; Formal Feature Name:        `suffix-tree-drafter`
;;; Formal Implementation Name: `unboxed-ngram-suffix-automaton-and-trie-tree-drafter`
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, 100% hardware-agnostic.
;;;   - Unboxed `s32vector` chronological token ring + reusable `s32vector[4]`
;;;     hit scratch eliminates boxed vector GC pressure on single-stream decode.
;;;   - `suffix-drafter-propose-into!` writes longest-match-first linear drafts
;;;     directly into caller-owned `s32vector` with zero heap allocation.
;;;   - `suffix-drafter-propose-tree` emits a prefix-closed deduplicated causal
;;;     speculative tree `(tokens-s32, parents-s32, n-nodes)` (`1 <= n <= 64`).

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects)

(export
  make-suffix-drafter
  suffix-drafter?
  suffix-drafter-reset!
  suffix-drafter-ingest!
  suffix-drafter-ingest-list!
  suffix-drafter-propose-into!
  suffix-drafter-propose-tree
  suffix-drafter-last-match-len
  suffix-drafter-size
  SuffixTreeDrafter.)

(defstruct %suffix-drafter
  ((min-n   : :fixnum)
   (max-n   : :fixnum)
   (cap     : :fixnum)
   (len     : :fixnum)
   (tokens  : :s32vector)   ; unboxed chronological token buffer (int32)
   index                    ; hash-table: ngram-hash -> list of up to 4 recent end indices
   (hit-buf : :s32vector)   ; preallocated scratch [4] for zero-alloc hit collection
   (last-match-n : :fixnum)) ; exact matched context depth from latest proposal
  transparent: #t
  id: tao3k/kontinuum#suffix-drafter)

(def suffix-drafter? %suffix-drafter?)

(def (make-suffix-drafter (min-n 2) (max-n 8) (cap 8192))
  (let ((mn (fxmax 1 min-n))
        (mx (fxmax min-n (fxmin 16 max-n)))
        (c  (fxmax 256 cap)))
    (make-%suffix-drafter mn mx c 0 (make-s32vector c 0) (make-hash-table) (make-s32vector 4 -1) 0)))

(def (suffix-drafter-reset! (sd : %suffix-drafter))
  (set! (%suffix-drafter-len sd) 0)
  (set! (%suffix-drafter-last-match-n sd) 0)
  (hash-clear! (%suffix-drafter-index sd))
  sd)

(def (suffix-drafter-last-match-len (sd : %suffix-drafter)) => :fixnum
  (%suffix-drafter-last-match-n sd))

(def (suffix-drafter-size (sd : %suffix-drafter))
  (%suffix-drafter-len sd))

;; Zero-allocation 56-bit fixnum polynomial/xor mix (never overflows 60-bit fixnum).
(def (%ngram-key (vec : :s32vector) (start : :fixnum) (n : :fixnum))
  (let lp ((i 0) (h (fxand (fx+ (fx* n 26544357) 1469598103) #x00FFFFFFFFFFFFFF)))
    (if (fx>= i n)
      h
      (let* ((tok (fxand (s32vector-ref vec (fx+ start i)) #x3FFFFFFF))
             (x   (fxxor h (fx+ tok (fx* (fx+ i 1) 1000003))))
             (lo  (fxand x #x0FFFFFFF))
             (hi  (fxarithmetic-shift-right x 28))
             (h2  (fxand (fx+ (fx* lo 16777619) (fxxor (fx* hi 26544357) hi))
                         #x00FFFFFFFFFFFFFF)))
        (lp (fx+ i 1) h2)))))

(def (%ngram-matches? (vec : :s32vector) (a : :fixnum) (b : :fixnum) (n : :fixnum))
  (let lp ((i 0))
    (cond
     ((fx>= i n) #t)
     ((fx= (s32vector-ref vec (fx+ a i)) (s32vector-ref vec (fx+ b i))) (lp (fx+ i 1)))
     (else #f))))

(def (%push-hit! idx key pos)
  (let ((prev (hash-get idx key)))
    (cond
     ((not prev) (hash-put! idx key (list pos)))
     ((fx= (car prev) pos) (void))
     (else
      ;; Keep at most 4 most recent positions (O(1) bounded memory)
      (let ((xs (cons pos prev)))
        (hash-put! idx key
          (if (and (pair? (cdr xs)) (pair? (cddr xs)) (pair? (cdddr xs)))
            (list (car xs) (cadr xs) (caddr xs) (cadddr xs))
            xs)))))))

(def (suffix-drafter-ingest! (sd : %suffix-drafter) (tok : :fixnum))
  (let ((len (%suffix-drafter-len sd))
        (cap (%suffix-drafter-cap sd))
        (vec (%suffix-drafter-tokens sd))
        (idx (%suffix-drafter-index sd))
        (mn  (%suffix-drafter-min-n sd))
        (mx  (%suffix-drafter-max-n sd)))
    (when (fx>= len cap)
      (let ((half (fxquotient cap 2)))
        (let cp ((i 0))
          (when (fx< i half)
            (s32vector-set! vec i (s32vector-ref vec (fx+ i half)))
            (cp (fx+ i 1))))
        (hash-clear! idx)
        (set! (%suffix-drafter-len sd) half)
        (let re ((pos mn))
          (when (fx<= pos half)
            (let nl ((n mn))
              (when (and (fx<= n mx) (fx<= n pos))
                (%push-hit! idx (%ngram-key vec (fx- pos n) n) (fx- pos 1))
                (nl (fx+ n 1))))
            (re (fx+ pos 1))))
        (set! len half)))
    (s32vector-set! vec len tok)
    (let ((new-len (fx+ len 1)))
      (set! (%suffix-drafter-len sd) new-len)
      (when (fx> len 0)
        (let nl ((n mn))
          (when (and (fx<= n mx) (fx<= n len))
            (%push-hit! idx (%ngram-key vec (fx- len n) n) (fx- len 1))
            (nl (fx+ n 1))))))
    sd))

(def (suffix-drafter-ingest-list! (sd : %suffix-drafter) toks)
  (let lp ((xs toks))
    (when (pair? xs)
      (suffix-drafter-ingest! sd (car xs))
      (lp (cdr xs))))
  sd)

;; Zero-allocation hit collection into `(%suffix-drafter-hit-buf sd)`.
;; Returns count of matching end indices written (`0 <= cnt <= min(4, max-hits)`).
(def (%collect-matching-hits-into! (sd : %suffix-drafter) (max-hits : :fixnum)
                                   (min-n-floor : :fixnum := 0))
  (let ((len  (%suffix-drafter-len sd))
        (vec  (%suffix-drafter-tokens sd))
        (idx  (%suffix-drafter-index sd))
        (hbuf (%suffix-drafter-hit-buf sd))
        (mn   (fxmax (%suffix-drafter-min-n sd) min-n-floor))
        (mx   (%suffix-drafter-max-n sd))
        (lim  (fxmin 4 (fxmax 0 max-hits))))
    (if (or (fx< len mn) (fx<= lim 0))
      (begin
        (set! (%suffix-drafter-last-match-n sd) 0)
        0)
      (let find-n ((n (fxmin mx len)))
        (if (fx< n mn)
          (begin
            (set! (%suffix-drafter-last-match-n sd) 0)
            0)
          (let* ((tail-start (fx- len n))
                 (key (%ngram-key vec tail-start n))
                 (hits (hash-get idx key)))
            (if (not hits)
              (find-n (fx- n 1))
              (let lp ((hs hits) (cnt 0))
                (if (or (null? hs) (fx>= cnt lim))
                  (if (fx> cnt 0)
                    (begin
                      (set! (%suffix-drafter-last-match-n sd) n)
                      cnt)
                    (find-n (fx- n 1)))
                  (let ((h (car hs)))
                    (if (and (fx< (fx+ h 1) len)
                             (fx>= h (fx- n 1))
                             (%ngram-matches? vec (fx- (fx+ h 1) n) tail-start n))
                      (begin
                        (s32vector-set! hbuf cnt h)
                        (lp (cdr hs) (fx+ cnt 1)))
                      (lp (cdr hs) cnt))))))))))))

;; Shannon Zero-Entropy Unique-Anchor short match (`n = 3, 2`):
;; Admits a short anchor ONLY when 1..2 occurrences exist in the prompt/history
;; AND every occurrence shares the exact same next token (`H(next | anchor) == 0 bits`).
(def (%collect-unique-short-hit-into! (sd : %suffix-drafter) (mn-hi : :fixnum))
  (let ((len  (%suffix-drafter-len sd))
        (vec  (%suffix-drafter-tokens sd))
        (idx  (%suffix-drafter-index sd))
        (hbuf (%suffix-drafter-hit-buf sd))
        (lo   (fxmax 2 (%suffix-drafter-min-n sd))))
    (let find-n ((n (fxmin 3 (fx- mn-hi 1))))
      (if (or (fx< n lo) (fx< len n))
        0
        (let* ((tail-start (fx- len n))
               (key        (%ngram-key vec tail-start n))
               (hits       (hash-get idx key)))
          (if (not hits)
            (find-n (fx- n 1))
            (let lp ((hs hits) (cnt 0) (first-h -1) (nxt-tok -1) (ok? #t))
              (cond
                ((or (not ok?) (fx> cnt 2))
                 (find-n (fx- n 1)))
                ((null? hs)
                 (if (and (fx>= cnt 1) (fx<= cnt 2) (fx>= first-h 0))
                   (begin
                     (s32vector-set! hbuf 0 first-h)
                     (set! (%suffix-drafter-last-match-n sd) n)
                     1)
                   (find-n (fx- n 1))))
                (else
                 (let ((h (car hs)))
                   (if (and (fx< (fx+ h 1) len)
                            (fx>= h (fx- n 1))
                            (%ngram-matches? vec (fx- (fx+ h 1) n) tail-start n))
                     (let ((nt (s32vector-ref vec (fx+ h 1))))
                       (if (fx= cnt 0)
                         (lp (cdr hs) 1 h nt #t)
                         (lp (cdr hs) (fx+ cnt 1) first-h nxt-tok (fx= nt nxt-tok))))
                     (lp (cdr hs) cnt first-h nxt-tok ok?))))))))))))

;; Zero-allocation linear longest-match-first proposal directly into `out-s32[out-off..]`.
;; Returns number of draft tokens written (`0 .. max-gamma`).
(def (suffix-drafter-propose-into! (sd : %suffix-drafter) (max-gamma : :fixnum)
                                   (out-s32 : :s32vector) (out-off : :fixnum := 0)
                                   (min-n-floor : :fixnum := 0)
                                   (unique-short? : :boolean := #f))
  (let ((cap (fxmin max-gamma (fx- (s32vector-length out-s32) out-off))))
    (if (fx<= cap 0)
      0
      (let* ((nh0 (%collect-matching-hits-into! sd 1 min-n-floor))
             (nh  (if (and (fx<= nh0 0) unique-short?)
                    (%collect-unique-short-hit-into! sd (fxmax (%suffix-drafter-min-n sd) min-n-floor))
                    nh0)))
        (if (fx<= nh 0)
          0
          (let* ((len (%suffix-drafter-len sd))
                 (vec (%suffix-drafter-tokens sd))
                 (hit-end (s32vector-ref (%suffix-drafter-hit-buf sd) 0))
                 (avail (fxmin cap (fx- len (fx+ hit-end 1)))))
            (do ((i 0 (fx+ i 1))) ((fx>= i avail) avail)
              (s32vector-set! out-s32 (fx+ out-off i) (s32vector-ref vec (fx+ hit-end 1 i))))))))))

;; Multi-branch trie-merged speculative tree proposal (zero heap allocation).
;; Writes root `cur-tok` at index 0 (`parent = -1`) and merges up to `max-branches`
;; distinct historical continuations into a prefix-closed tree of `<= max-nodes` (`<= 64`).
;; Returns `n-nodes` (`1 <= n-nodes <= max-nodes`).
(def (suffix-drafter-propose-tree (sd : %suffix-drafter)
                                  (cur-tok : :fixnum)
                                  (max-nodes : :fixnum)
                                  (max-branches : :fixnum)
                                  toks-out
                                  pars-out
                                  (min-n-floor : :fixnum := 0)
                                  (unique-short? : :boolean := #f))
  (let ((cap (fxmin 64 (fxmax 1 max-nodes))))
    (s32vector-set! toks-out 0 cur-tok)
    (s32vector-set! pars-out 0 -1)
    (if (fx<= cap 1)
      1
      (let* ((len  (%suffix-drafter-len sd))
             (vec  (%suffix-drafter-tokens sd))
             (hbuf (%suffix-drafter-hit-buf sd))
             (cnt0 (%collect-matching-hits-into! sd (fxmax 1 (fxmin 4 max-branches)) min-n-floor))
             (cnt  (if (and (fx<= cnt0 0) unique-short?)
                     (%collect-unique-short-hit-into! sd (fxmax (%suffix-drafter-min-n sd) min-n-floor))
                     cnt0))
             (n    1)
             (nh   (fxmax 1 cnt))
             (alt-depth (if (fx> nh 1) (fxmax 1 (fxmin 6 (fxquotient (fx- cap 1) (fx* 2 nh)))) 0))
             (pri-depth (fxmax 1 (fx- (fx- cap 1) (fx* alt-depth (fx- nh 1))))))
        (let loop-hits ((hidx 0))
          (when (fx< hidx cnt)
            (let* ((hit-end (s32vector-ref hbuf hidx))
                   (bdepth  (if (fx= hidx 0) pri-depth alt-depth))
                   (avail   (fxmin bdepth (fx- len (fx+ hit-end 1)))))
              (let step ((i 0) (par 0))
                (when (and (fx< i avail) (fx< n cap))
                  (let* ((tk (s32vector-ref vec (fx+ hit-end 1 i)))
                         ;; Deduplicate shared prefix nodes inside the speculative trie
                         (existing
                           (let scan ((j (fx+ par 1)))
                             (cond
                              ((fx>= j n) #f)
                              ((and (fx= (s32vector-ref pars-out j) par)
                                    (fx= (s32vector-ref toks-out j) tk))
                               j)
                              (else (scan (fx+ j 1)))))))
                    (if existing
                      (step (fx+ i 1) existing)
                      (let ((idx n))
                        (s32vector-set! toks-out idx tk)
                        (s32vector-set! pars-out idx par)
                        (set! n (fx+ n 1))
                        (step (fx+ i 1) idx)))))))
            (loop-hits (fx+ hidx 1))))
        n))))

(.def (SuffixTreeDrafter. self [AlgorithmEngineBase.])
  feature-name:        'suffix-tree-drafter
  implementation-name: 'unboxed-ngram-suffix-automaton-and-trie-tree-drafter
  zero-ulp-exact?:     #t
  create:              make-suffix-drafter
  reset!:              suffix-drafter-reset!
  ingest!:             suffix-drafter-ingest!
  ingest-list!:        suffix-drafter-ingest-list!
  propose-into!:       suffix-drafter-propose-into!
  propose-tree:        suffix-drafter-propose-tree
  size:                suffix-drafter-size)
