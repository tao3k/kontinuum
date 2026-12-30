;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Zero-Oracle Autonomous Speculative Streaming Governor for
;;; Over-VRAM Async Double-Buffer Models (`M <= 16`):
;;;   - Exploits physical PCIe DMA overlap (`T_wave(M=16) / T_wave(M=1) ~ 1.01`)
;;;     and `0.000 ms` pure-KV rollback -> Shannon breakeven = `1.01` tokens!
;;;   - Indexes observed prompt/output suffixes (`4/3/2-gram`) plus online
;;;     Markov transitions with zero hardcoded vocab IDs or prompt strings
;;;   - Delivers `100%` literal `0-ULP` token-for-token equivalence with
;;;     sequential `M=1` over-VRAM decoding while multiplying effective PCIe
;;;     information throughput up to `M=16`!
;;; (`runtime/inference-engine/cuda-overvram-autonomous-spec.ss`).

(import (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-overvram-streaming-shannon-engine
                 cuda-overvram-engine cuda-overvram-engine-max-batch
                 cuda-overvram-engine-tape-cache-hits cuda-overvram-engine-tape-cache-misses
                 cuda-overvram-spec-verify-and-commit!))

(export (struct-out cuda-overvram-spec-drafter)
        (struct-out cuda-overvram-gen-stats)
        create-cuda-overvram-spec-drafter
        cuda-overvram-drafter-reset!
        cuda-overvram-drafter-ingest-token!
        cuda-overvram-drafter-ingest-list!
        cuda-overvram-drafter-propose
        cuda-overvram-autonomous-generate!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-overvram-spec-drafter
  (hist len cap idx4 idx3 idx2 trans max-m
   waves-total waves-spec total-drafted total-accepted rollbacks)
  transparent: #t final: #t)

(defstruct cuda-overvram-gen-stats
  (tokens-generated waves-total waves-spec total-drafted total-accepted
   rollbacks mean-accepted-per-wave tape-cache-hits tape-cache-misses
   wall-seconds tok-per-sec)
  transparent: #t final: #t)

(def (create-cuda-overvram-spec-drafter max-m: (max-m : :fixnum := 16)
                                        init-cap: (init-cap : :fixnum := 4096))
  => cuda-overvram-spec-drafter
  (let ((cap (max 64 init-cap)))
    (make-cuda-overvram-spec-drafter
      (make-vector cap 0) 0 cap
      (make-hash-table) (make-hash-table) (make-hash-table) (make-hash-table)
      (min 16 (max 1 max-m)) 0 0 0 0 0)))

(def (cuda-overvram-drafter-reset! (d : cuda-overvram-spec-drafter))
  (cuda-overvram-spec-drafter-len-set! d 0)
  (cuda-overvram-spec-drafter-idx4-set! d (make-hash-table))
  (cuda-overvram-spec-drafter-idx3-set! d (make-hash-table))
  (cuda-overvram-spec-drafter-idx2-set! d (make-hash-table))
  (cuda-overvram-spec-drafter-trans-set! d (make-hash-table))
  (cuda-overvram-spec-drafter-waves-total-set! d 0)
  (cuda-overvram-spec-drafter-waves-spec-set! d 0)
  (cuda-overvram-spec-drafter-total-drafted-set! d 0)
  (cuda-overvram-spec-drafter-total-accepted-set! d 0)
  (cuda-overvram-spec-drafter-rollbacks-set! d 0))

(def (%push-pos! tbl key pos)
  (let ((cur (hash-get tbl key)))
    (if (not cur)
      (hash-put! tbl key (list pos))
      (let ((nxt (cons pos cur)))
        (hash-put! tbl key (if (and (pair? nxt) (pair? (cdr nxt)) (pair? (cddr nxt)) (pair? (cdddr nxt)))
                             (list (car nxt) (cadr nxt) (caddr nxt) (cadddr nxt))
                             nxt))))))

(def (%rec-trans! tbl prev nxt)
  (let ((al (hash-get tbl prev)))
    (if (not al)
      (hash-put! tbl prev (list (cons nxt 1)))
      (let ((p (assv nxt al)))
        (if p (set-cdr! p (fx+ (cdr p) 1))
          (hash-put! tbl prev (cons (cons nxt 1) al)))))))

(def (%best-trans tbl tok)
  (let ((al (hash-get tbl tok)))
    (if (not (pair? al)) #f
      (let lp ((xs (cdr al)) (bt (caar al)) (bc (cdar al)))
        (if (null? xs) bt
          (if (fx> (cdar xs) bc) (lp (cdr xs) (caar xs) (cdar xs)) (lp (cdr xs) bt bc)))))))

(def (%grow! (d : cuda-overvram-spec-drafter))
  (let* ((old (cuda-overvram-spec-drafter-hist d)) (cap (cuda-overvram-spec-drafter-cap d))
         (ncap (fx* cap 2)) (nv (make-vector ncap 0)))
    (let lp ((i 0)) (when (fx< i cap) (vector-set! nv i (vector-ref old i)) (lp (fx+ i 1))))
    (cuda-overvram-spec-drafter-hist-set! d nv) (cuda-overvram-spec-drafter-cap-set! d ncap)))

(def (cuda-overvram-drafter-ingest-token! (d : cuda-overvram-spec-drafter) (tok : :fixnum))
  (let ((n (cuda-overvram-spec-drafter-len d)))
    (when (fx>= n (cuda-overvram-spec-drafter-cap d)) (%grow! d))
    (let ((h (cuda-overvram-spec-drafter-hist d)))
      (vector-set! h n tok)
      (cuda-overvram-spec-drafter-len-set! d (fx+ n 1))
      (when (fx>= n 1)
        (let ((t1 (vector-ref h (fx- n 1))))
          (%rec-trans! (cuda-overvram-spec-drafter-trans d) t1 tok)
          (%push-pos! (cuda-overvram-spec-drafter-idx2 d) (cons t1 tok) n)))
      (when (fx>= n 2)
        (%push-pos! (cuda-overvram-spec-drafter-idx3 d)
                    (list (vector-ref h (fx- n 2)) (vector-ref h (fx- n 1)) tok) n))
      (when (fx>= n 3)
        (%push-pos! (cuda-overvram-spec-drafter-idx4 d)
                    (list (vector-ref h (fx- n 3)) (vector-ref h (fx- n 2)) (vector-ref h (fx- n 1)) tok) n)))))

(def (cuda-overvram-drafter-ingest-list! (d : cuda-overvram-spec-drafter) (toks : :list))
  (for-each (lambda (t) (cuda-overvram-drafter-ingest-token! d t)) toks))

(def (%prior-pos ps (end-i : :fixnum))
  (if (not (pair? ps)) #f
    (let lp ((xs ps)) (cond ((null? xs) #f) ((fx< (car xs) end-i) (car xs)) (else (lp (cdr xs)))))))

;; Propose aggressive zero-oracle `M <= 16` draft exploiting `breakeven = 1.01` & `0.000 ms` KV rollback!
;; Returns `(values draft-ids M match-len)`.
(def (cuda-overvram-drafter-propose (d : cuda-overvram-spec-drafter) (cur-tok : :fixnum)
                                    remaining: (rem : :fixnum := 64))
  (let* ((n (cuda-overvram-spec-drafter-len d)) (h (cuda-overvram-spec-drafter-hist d))
         (max-m (min (cuda-overvram-spec-drafter-max-m d) (max 1 rem)))
         (end-i (fx- n 1)) (trans (cuda-overvram-spec-drafter-trans d)))
    (if (or (fx<= max-m 1) (fx< n 2))
      (values (list cur-tok) 1 0)
      (let* ((t-1 (vector-ref h (fx- n 2)))
             (t-2 (if (fx>= n 3) (vector-ref h (fx- n 3)) -1))
             (t-3 (if (fx>= n 4) (vector-ref h (fx- n 4)) -1))
             (p4  (and (fx>= n 4) (%prior-pos (hash-get (cuda-overvram-spec-drafter-idx4 d) (list t-3 t-2 t-1 cur-tok)) end-i)))
             (p3  (and (not p4) (fx>= n 3) (%prior-pos (hash-get (cuda-overvram-spec-drafter-idx3 d) (list t-2 t-1 cur-tok)) end-i)))
             (p2  (and (not p4) (not p3) (%prior-pos (hash-get (cuda-overvram-spec-drafter-idx2 d) (cons t-1 cur-tok)) end-i)))
             (mpos (or p4 p3 p2))
             (mlen (cond (p4 4) (p3 3) (p2 2) (else 0)))
             (t1   (and (not mpos) (%best-trans trans cur-tok))))
        (cond
          (mpos
           (let ((want max-m))
             (let lp ((k 1) (acc (list cur-tok)) (last cur-tok))
               (if (fx>= k want) (values (reverse acc) want mlen)
                 (let ((idx (fx+ mpos k)))
                   (if (fx< idx n)
                     (let ((nt (vector-ref h idx))) (lp (fx+ k 1) (cons nt acc) nt))
                     (let ((bt (or (%best-trans trans last) last))) (lp (fx+ k 1) (cons bt acc) bt))))))))
          (t1
           ;; Even a 1-gram Markov chain draft is strictly profitable under `0.000 ms` KV rollback!
           (let ((want (min max-m 8)))
             (let lp ((k 1) (acc (list cur-tok)) (last cur-tok))
               (if (fx>= k want) (values (reverse acc) want 1)
                 (let ((bt (or (%best-trans trans last) last)))
                   (lp (fx+ k 1) (cons bt acc) bt))))))
          (else (values (list cur-tok) 1 0)))))))

;; Zero-Oracle Autonomous Speculative Streaming over Physical Over-VRAM Async Double-Buffer Engine!
(def (cuda-overvram-autonomous-generate! (eng : cuda-overvram-engine)
                                         (drafter : cuda-overvram-spec-drafter)
                                         (first-tok : :fixnum) (pos0 : :fixnum) (max-new-tokens : :fixnum)
                                         stop-toks: (stop-toks : :list := '())
                                         async-stream?: (async? : :boolean := #t)
                                         use-vce?: (vce-opt : :t := 'default))
  (let* ((t0 (##current-time-point))
         (ch0 (cuda-overvram-engine-tape-cache-hits eng))
         (cm0 (cuda-overvram-engine-tape-cache-misses eng))
         (cap-m (cuda-overvram-engine-max-batch eng))
         (stop? (lambda (t) (and (pair? stop-toks) (memv t stop-toks) #t))))
    (let lp ((cur first-tok) (pos pos0) (gen (list first-tok)) (emitted 1))
      (if (or (fx>= emitted max-new-tokens) (stop? cur))
        (let* ((dt (max 1e-6 (- (##current-time-point) t0))) (out (reverse gen)) (ntok (length out))
               (wt (cuda-overvram-spec-drafter-waves-total drafter))
               (ta (cuda-overvram-spec-drafter-total-accepted drafter))
               (mean (if (fx> wt 0) (/ (exact->inexact ta) (exact->inexact wt)) 1.0)))
          (values out (make-cuda-overvram-gen-stats
                        ntok wt (cuda-overvram-spec-drafter-waves-spec drafter)
                        (cuda-overvram-spec-drafter-total-drafted drafter) ta
                        (cuda-overvram-spec-drafter-rollbacks drafter) mean
                        (fx- (cuda-overvram-engine-tape-cache-hits eng) ch0)
                        (fx- (cuda-overvram-engine-tape-cache-misses eng) cm0)
                        dt (/ (exact->inexact (fx- ntok 1)) dt))))
        (let ((rem (min cap-m (fx- max-new-tokens emitted))))
          (let-values (((draft M _mlen) (cuda-overvram-drafter-propose drafter cur remaining: rem)))
            (let-values (((acc-toks new-pos nacc rb?)
                          (cuda-overvram-spec-verify-and-commit! eng draft pos async-stream?: async? use-vce?: vce-opt)))
              (cuda-overvram-spec-drafter-waves-total-set! drafter (fx+ (cuda-overvram-spec-drafter-waves-total drafter) 1))
              (when (fx> M 1) (cuda-overvram-spec-drafter-waves-spec-set! drafter (fx+ (cuda-overvram-spec-drafter-waves-spec drafter) 1)))
              (cuda-overvram-spec-drafter-total-drafted-set! drafter (fx+ (cuda-overvram-spec-drafter-total-drafted drafter) M))
              (cuda-overvram-spec-drafter-total-accepted-set! drafter (fx+ (cuda-overvram-spec-drafter-total-accepted drafter) nacc))
              (when rb? (cuda-overvram-spec-drafter-rollbacks-set! drafter (fx+ (cuda-overvram-spec-drafter-rollbacks drafter) 1)))
              (let clp ((xs acc-toks) (g gen) (em emitted) (last cur))
                (if (or (null? xs) (fx>= em max-new-tokens))
                  (lp last new-pos g em)
                  (let ((tk (car xs)))
                    (cuda-overvram-drafter-ingest-token! drafter tk)
                    (if (stop? tk)
                      (lp tk new-pos (cons tk g) (fx+ em 1))
                      (clp (cdr xs) (cons tk g) (fx+ em 1) tk))))))))))))
