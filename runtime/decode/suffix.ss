;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Zero-Cost Suffix / N-Gram Prompt + History + Generation Drafter
;;; (`runtime/decode/suffix.ss`).
;;;
;;; Indexes all n-grams (n in [min-n .. max-n], default [2 .. 8]) from:
;;;   - current user prompt & system context
;;;   - multi-turn conversation history
;;;   - already-committed generated tokens
;;; Proposes up to `gamma` exact-continuation draft tokens via longest-match-first
;;; lookup in O(max-n + gamma) time with ZERO GPU overhead.

(export
  make-suffix-drafter
  suffix-drafter?
  suffix-drafter-reset!
  suffix-drafter-ingest!
  suffix-drafter-ingest-list!
  suffix-drafter-propose
  suffix-drafter-size)

(defstruct %suffix-drafter
  ((min-n   : :fixnum)
   (max-n   : :fixnum)
   (cap     : :fixnum)
   (len     : :fixnum)
   (tokens  : :vector)      ; chronological token buffer (int32)
   index)                   ; hash-table: ngram-hash -> most recent end index (0-based)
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

;; Fast FNV-1a-style fixnum rolling hash over `tokens[start .. start+n-1]` tagged with `n`.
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

;; Append one committed token and index all suffixes ending at the new position.
(def (suffix-drafter-ingest! (sd : %suffix-drafter) (tok : :fixnum))
  (let ((len (%suffix-drafter-len sd))
        (cap (%suffix-drafter-cap sd))
        (vec (%suffix-drafter-tokens sd))
        (idx (%suffix-drafter-index sd))
        (mn  (%suffix-drafter-min-n sd))
        (mx  (%suffix-drafter-max-n sd)))
    ;; If full, shift the most recent half to keep memory O(cap) bounded.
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
                (hash-put! idx (%ngram-key vec (- pos n) n) (- pos 1))
                (nl (+ n 1))))
            (re (+ pos 1))))
        (set! len half)))
    (vector-set! vec len tok)
    (let ((new-len (+ len 1)))
      (set! (%suffix-drafter-len sd) new-len)
      ;; Index all n-grams ending at `len` (so continuation starts at `len + 1`)
      ;; Note: we index the n-gram ending at `len - 1` ONLY after `tok` exists at `len`,
      ;; guaranteeing every indexed hit has at least 1 known continuation token!
      (when (> len 0)
        (let nl ((n mn))
          (when (and (<= n mx) (<= n len))
            (hash-put! idx (%ngram-key vec (- len n) n) (- len 1))
            (nl (+ n 1))))))
    sd))

(def (suffix-drafter-ingest-list! (sd : %suffix-drafter) toks)
  (let lp ((xs toks))
    (when (pair? xs)
      (suffix-drafter-ingest! sd (car xs))
      (lp (cdr xs))))
  sd)

;; Propose up to `max-gamma` continuation tokens using longest-match-first suffix lookup.
;; Returns a list of predicted int32 token IDs (possibly empty if no match).
(def (suffix-drafter-propose (sd : %suffix-drafter) (max-gamma : :fixnum))
  (let ((len (%suffix-drafter-len sd))
        (vec (%suffix-drafter-tokens sd))
        (idx (%suffix-drafter-index sd))
        (mn  (%suffix-drafter-min-n sd))
        (mx  (%suffix-drafter-max-n sd)))
    (if (or (<= max-gamma 0) (< len mn))
      '()
      (let find-n ((n (min mx len)))
        (if (< n mn)
          '()
          (let* ((tail-start (- len n))
                 (key (%ngram-key vec tail-start n))
                 (hit-end (hash-get idx key)))
            (if (and hit-end
                     (< (+ hit-end 1) len)
                     (>= hit-end (- n 1))
                     (%ngram-matches? vec (- (+ hit-end 1) n) tail-start n))
              (let ((avail (min max-gamma (- len (+ hit-end 1)))))
                (let collect ((i 0) (acc '()))
                  (if (>= i avail)
                    (reverse acc)
                    (collect (+ i 1) (cons (vector-ref vec (+ hit-end 1 i)) acc)))))
              (find-n (- n 1)))))))))
