;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Zero-Cost Suffix / N-Gram Prompt + History + Generation Drafter
;;; (`runtime/decode/suffix.ss`).
;;;
;;; Indexes up to 4 recent occurrence positions per n-gram (n in [min-n..max-n])
;;; from current prompt, multi-turn conversation history, and committed tokens:
;;;   - `suffix-drafter-propose`: linear chain longest-match-first in O(max-n + gamma)
;;;   - `suffix-drafter-propose-tree`: multi-branch causal speculative tree
;;;     `(tokens-s32, parents-s32, n-nodes)` up to `W <= 64` nodes for EMMU-KV
;;;     + `:gerbil-ascent` tree verification in ONE Metal command buffer!

(export
  make-suffix-drafter
  suffix-drafter?
  suffix-drafter-reset!
  suffix-drafter-ingest!
  suffix-drafter-ingest-list!
  suffix-drafter-propose
  suffix-drafter-propose-tree
  suffix-drafter-size)

(defstruct %suffix-drafter
  ((min-n   : :fixnum)
   (max-n   : :fixnum)
   (cap     : :fixnum)
   (len     : :fixnum)
   (tokens  : :vector)      ; chronological token buffer (int32)
   index)                   ; hash-table: ngram-hash -> list of up to 4 most recent end indices
  transparent: #t
  id: tao3k/kontinuum#suffix-drafter)

(def suffix-drafter? %suffix-drafter?)

(def (make-suffix-drafter (min-n 2) (max-n 8) (cap 8192))
  (let ((mn (max 1 min-n))
        (mx (max min-n (min 16 max-n)))
        (c  (max 256 cap)))
    (make-%suffix-drafter mn mx c 0 (make-vector c 0) (make-hash-table))))

(def (suffix-drafter-reset! (sd : %suffix-drafter))
  (set! (%suffix-drafter-len sd) 0)
  (hash-clear! (%suffix-drafter-index sd))
  sd)

(def (suffix-drafter-size (sd : %suffix-drafter))
  (%suffix-drafter-len sd))

(def (%ngram-key (vec : :vector) (start : :fixnum) (n : :fixnum))
  (let lp ((i 0) (h (+ (* n 2654435761) 1469598103)))
    (if (>= i n)
      (bitwise-and h #x3FFFFFFFFFFFFFFF)
      (let* ((tok (vector-ref vec (+ start i)))
             (h2  (bitwise-xor h (+ tok (* (+ i 1) 1000003)))))
        (lp (+ i 1) (bitwise-and (* h2 16777619) #x3FFFFFFFFFFFFFFF))))))

(def (%ngram-matches? (vec : :vector) (a : :fixnum) (b : :fixnum) (n : :fixnum))
  (let lp ((i 0))
    (cond
     ((>= i n) #t)
     ((= (vector-ref vec (+ a i)) (vector-ref vec (+ b i))) (lp (+ i 1)))
     (else #f))))

(def (%push-hit! idx key pos)
  (let ((prev (hash-get idx key)))
    (cond
     ((not prev) (hash-put! idx key (list pos)))
     ((= (car prev) pos) (void))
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
    (when (>= len cap)
      (let ((half (quotient cap 2)))
        (let cp ((i 0))
          (when (< i half)
            (vector-set! vec i (vector-ref vec (+ i half)))
            (cp (+ i 1))))
        (hash-clear! idx)
        (set! (%suffix-drafter-len sd) half)
        (let re ((pos mn))
          (when (<= pos half)
            (let nl ((n mn))
              (when (and (<= n mx) (<= n pos))
                (%push-hit! idx (%ngram-key vec (- pos n) n) (- pos 1))
                (nl (+ n 1))))
            (re (+ pos 1))))
        (set! len half)))
    (vector-set! vec len tok)
    (let ((new-len (+ len 1)))
      (set! (%suffix-drafter-len sd) new-len)
      (when (> len 0)
        (let nl ((n mn))
          (when (and (<= n mx) (<= n len))
            (%push-hit! idx (%ngram-key vec (- len n) n) (- len 1))
            (nl (+ n 1))))))
    sd))

(def (suffix-drafter-ingest-list! (sd : %suffix-drafter) toks)
  (let lp ((xs toks))
    (when (pair? xs)
      (suffix-drafter-ingest! sd (car xs))
      (lp (cdr xs))))
  sd)

(def (%collect-matching-hits sd (max-hits : :fixnum) (min-n-floor : :fixnum := 0))
  (let ((len (%suffix-drafter-len sd))
        (vec (%suffix-drafter-tokens sd))
        (idx (%suffix-drafter-index sd))
        (mn  (max (%suffix-drafter-min-n sd) min-n-floor))
        (mx  (%suffix-drafter-max-n sd)))
    (if (< len mn)
      '()
      (let find-n ((n (min mx len)) (out '()))
        (if (or (< n mn) (>= (length out) max-hits))
          (reverse out)
          (let* ((tail-start (- len n))
                 (key (%ngram-key vec tail-start n))
                 (hits (or (hash-get idx key) '())))
            (let lp ((hs hits) (acc out))
              (if (or (null? hs) (>= (length acc) max-hits))
                (if (pair? acc)
                  (reverse acc)
                  (find-n (- n 1) acc))
                (let ((h (car hs)))
                  (if (and (< (+ h 1) len)
                           (>= h (- n 1))
                           (%ngram-matches? vec (- (+ h 1) n) tail-start n))
                    (lp (cdr hs) (cons h acc))
                    (lp (cdr hs) acc)))))))))))

;; Linear longest-match-first draft proposal (backwards-compatible).
(def (suffix-drafter-propose (sd : %suffix-drafter) (max-gamma : :fixnum) (min-n-floor : :fixnum := 0))
  (if (<= max-gamma 0)
    '()
    (let ((hits (%collect-matching-hits sd 1 min-n-floor)))
      (if (null? hits)
        '()
        (let* ((len (%suffix-drafter-len sd))
               (vec (%suffix-drafter-tokens sd))
               (hit-end (car hits))
               (avail (min max-gamma (- len (+ hit-end 1)))))
          (let collect ((i 0) (acc '()))
            (if (>= i avail)
              (reverse acc)
              (collect (+ i 1) (cons (vector-ref vec (+ hit-end 1 i)) acc)))))))))

;; Multi-branch trie-merged speculative tree proposal for EMMU-KV + ASCENT verify!
;; Writes root `cur-tok` at index 0 (`parent = -1`) and merges up to `max-branches`
;; distinct historical continuations into a topological tree of `<= max-nodes` (`<= 64`).
;; Returns `n-nodes` (`1 <= n-nodes <= max-nodes`).
(def (suffix-drafter-propose-tree (sd : %suffix-drafter)
                                  (cur-tok : :fixnum)
                                  (max-nodes : :fixnum)
                                  (max-branches : :fixnum)
                                  toks-out
                                  pars-out
                                  (min-n-floor : :fixnum := 0))
  (let ((cap (min 64 (max 1 max-nodes))))
    (s32vector-set! toks-out 0 cur-tok)
    (s32vector-set! pars-out 0 -1)
    (if (<= cap 1)
      1
      (let* ((len  (%suffix-drafter-len sd))
             (vec  (%suffix-drafter-tokens sd))
             (hits (%collect-matching-hits sd (max 1 (min 4 max-branches)) min-n-floor))
             (n    1)
             (nh   (max 1 (length hits)))
             (alt-depth (if (> nh 1) (max 1 (min 6 (quotient (- cap 1) (* 2 nh)))) 0))
             (pri-depth (max 1 (- cap 1 (* alt-depth (- nh 1))))))
        (let loop-hits ((hs hits) (hidx 0))
          (when (pair? hs)
            (let* ((hit-end (car hs))
                   (bdepth  (if (= hidx 0) pri-depth alt-depth))
                   (avail   (min bdepth (- len (+ hit-end 1)))))
              (let step ((i 0) (par 0))
                (when (and (< i avail) (< n cap))
                  (let* ((tk (vector-ref vec (+ hit-end 1 i)))
                         ;; Deduplicate shared prefix nodes inside the speculative trie!
                         (existing
                           (let scan ((j (+ par 1)))
                             (cond
                              ((>= j n) #f)
                              ((and (= (s32vector-ref pars-out j) par)
                                    (= (s32vector-ref toks-out j) tk))
                               j)
                              (else (scan (+ j 1)))))))
                    (if existing
                      (step (+ i 1) existing)
                      (let ((idx n))
                        (s32vector-set! toks-out idx tk)
                        (s32vector-set! pars-out idx par)
                        (set! n (+ n 1))
                        (step (+ i 1) idx)))))))
            (loop-hits (cdr hs) (+ hidx 1))))
        n))))
