;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Zero-Oracle Autonomous Speculative Drafter & Shannon-Adaptive
;;; Wave-Width Governor (`M in {1, 4, 8}`) Driving Resident Whole-Model
;;; Weight-Shared `0-ULP` Verification (`cuda-whole-model-spec-prefill-engine.ss`).
;;;
;;; Zero hardcoded vocabulary IDs, zero hardcoded prompt strings, zero oracle
;;; peeking: indexes context suffixes (`4-gram -> 3-gram -> 2-gram -> 1-gram`)
;;; plus online Markov token transitions strictly from observed prompt/output
;;; streams, automatically staying on `M=1 CUgraph` during high-entropy novel
;;; generation and shifting into `M=4 CUgraph` / `M=8` waves when conditional
;;; entropy drops (`H(Y_{t+1..t+M} | C) << M * H_0`), while preserving literal
;;; `0-ULP` token-for-token equivalence with sequential `M=1` decoding.
;;; (`runtime/inference-engine/features/cuda/spec-drafter.ss`).

(import (prefix-in :tao3k/kontinuum/models/mtl-graph/features/mcone/draft mcone.)
        (prefix-in :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit mcde.)
        (only-in "./resident-graph.ss"
                 cuda-whole-model-engine cuda-whole-model-step!)
        (only-in "./spec-prefill.ss"
                 cuda-whole-model-spec-ctx cuda-whole-model-spec-ctx-base
                 cuda-whole-model-spec-ctx-zero-replay-rollbacks
                 cuda-whole-model-spec-ctx-replay-fallbacks
                 cuda-whole-model-spec-verify-and-commit!))

(export (struct-out cuda-autonomous-drafter)
        (struct-out cuda-autonomous-gen-stats)
        create-cuda-autonomous-drafter
        cuda-autonomous-drafter-reset!
        cuda-autonomous-drafter-ingest-token!
        cuda-autonomous-drafter-ingest-list!
        cuda-autonomous-drafter-propose
        cuda-autonomous-drafter-record-outcome!
        cuda-autonomous-mcde-probe-layer
        cuda-autonomous-generate!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-autonomous-drafter
  (hist len cap idx4 idx3 idx2 trans
   ema-acc max-m allow-m8? zero-replay?
   waves-m1 waves-m4 waves-m8
   total-drafted total-accepted rollbacks
   mcone-state mcde-store)
  transparent: #t final: #t)

(defstruct cuda-autonomous-gen-stats
  (tokens-generated waves-m1 waves-m4 waves-m8
   total-drafted total-accepted rollbacks
   mean-accepted-per-spec-wave wall-seconds tok-per-sec
   zero-replay-rollbacks replay-fallbacks)
  transparent: #t final: #t)

(def (create-cuda-autonomous-drafter
       max-m: (max-m : :fixnum := 8)
       init-cap: (init-cap : :fixnum := 4096)
       allow-m8?: (allow-m8? : :boolean := #t)
       zero-replay?: (zr? : :boolean := #t))
  => cuda-autonomous-drafter
  (let ((cap (max 64 init-cap)))
    (make-cuda-autonomous-drafter
      (make-vector cap 0) 0 cap
      (make-hash-table) (make-hash-table) (make-hash-table) (make-hash-table)
      2.0 (min 8 (max 1 max-m)) allow-m8? zr?
      0 0 0 0 0 0
      (mcone.new-mcone-draft-state)
      (mcde.mcde-store-create 40 30))))

(def (cuda-autonomous-drafter-reset! (d : cuda-autonomous-drafter))
  (cuda-autonomous-drafter-len-set! d 0)
  (cuda-autonomous-drafter-idx4-set! d (make-hash-table))
  (cuda-autonomous-drafter-idx3-set! d (make-hash-table))
  (cuda-autonomous-drafter-idx2-set! d (make-hash-table))
  (cuda-autonomous-drafter-trans-set! d (make-hash-table))
  (cuda-autonomous-drafter-ema-acc-set! d 2.0)
  (cuda-autonomous-drafter-waves-m1-set! d 0)
  (cuda-autonomous-drafter-waves-m4-set! d 0)
  (cuda-autonomous-drafter-waves-m8-set! d 0)
  (cuda-autonomous-drafter-total-drafted-set! d 0)
  (cuda-autonomous-drafter-total-accepted-set! d 0)
  (cuda-autonomous-drafter-rollbacks-set! d 0)
  (cuda-autonomous-drafter-mcone-state-set! d (mcone.new-mcone-draft-state)))

(def (%push-pos! tbl key pos)
  (let ((cur (hash-get tbl key)))
    (if (not cur)
      (hash-put! tbl key (list pos))
      ;; Keep at most 8 most recent occurrences per n-gram (`O(1)` lookup, bounded memory!)
      (let ((nxt (cons pos cur)))
        (hash-put! tbl key
                   (if (and (pair? nxt) (pair? (cdr nxt)) (pair? (cddr nxt)) (pair? (cdddr nxt))
                            (pair? (cddddr nxt)) (pair? (cdr (cddddr nxt)))
                            (pair? (cddr (cddddr nxt))) (pair? (cdddr (cddddr nxt))))
                     (list (car nxt) (cadr nxt) (caddr nxt) (cadddr nxt)
                           (car (cddddr nxt)) (cadr (cddddr nxt))
                           (caddr (cddddr nxt)) (cadddr (cddddr nxt)))
                     nxt))))))

(def (%record-trans! tbl prev nxt)
  (let ((al (hash-get tbl prev)))
    (if (not al)
      (hash-put! tbl prev (list (cons nxt 1)))
      (let ((p (assv nxt al)))
        (if p
          (set-cdr! p (fx+ (cdr p) 1))
          (hash-put! tbl prev (cons (cons nxt 1) al)))))))

(def (%best-trans tbl tok)
  (let ((al (hash-get tbl tok)))
    (if (not (pair? al)) #f
      (let lp ((xs (cdr al)) (bt (caar al)) (bc (cdar al)))
        (if (null? xs) bt
          (if (fx> (cdar xs) bc)
            (lp (cdr xs) (caar xs) (cdar xs))
            (lp (cdr xs) bt bc)))))))

(def (%grow-hist! (d : cuda-autonomous-drafter))
  (let* ((old (cuda-autonomous-drafter-hist d))
         (cap (cuda-autonomous-drafter-cap d))
         (ncap (fx* cap 2))
         (nv (make-vector ncap 0)))
    (let lp ((i 0))
      (when (fx< i cap) (vector-set! nv i (vector-ref old i)) (lp (fx+ i 1))))
    (cuda-autonomous-drafter-hist-set! d nv)
    (cuda-autonomous-drafter-cap-set! d ncap)))

(def (cuda-autonomous-drafter-ingest-token! (d : cuda-autonomous-drafter) (tok : :fixnum))
  (let ((n (cuda-autonomous-drafter-len d)))
    (when (fx>= n (cuda-autonomous-drafter-cap d)) (%grow-hist! d))
    (let ((h (cuda-autonomous-drafter-hist d)))
      (vector-set! h n tok)
      (cuda-autonomous-drafter-len-set! d (fx+ n 1))
      (when (fx>= n 1)
        (let ((t1 (vector-ref h (fx- n 1)))
              (t2 (if (fx>= n 2) (vector-ref h (fx- n 2)) -1))
              (t3 (if (fx>= n 3) (vector-ref h (fx- n 3)) -1)))
          (mcone.mcone-draft-learn-transition! (cuda-autonomous-drafter-mcone-state d) t3 t2 t1 tok)
          (%record-trans! (cuda-autonomous-drafter-trans d) t1 tok)
          (%push-pos! (cuda-autonomous-drafter-idx2 d) (cons t1 tok) n)))
      (when (fx>= n 2)
        (%push-pos! (cuda-autonomous-drafter-idx3 d)
                    (list (vector-ref h (fx- n 2)) (vector-ref h (fx- n 1)) tok) n))
      (when (fx>= n 3)
        (%push-pos! (cuda-autonomous-drafter-idx4 d)
                    (list (vector-ref h (fx- n 3)) (vector-ref h (fx- n 2))
                          (vector-ref h (fx- n 1)) tok) n)))))

(def (cuda-autonomous-drafter-ingest-list! (d : cuda-autonomous-drafter) (toks : :list))
  (for-each (lambda (t) (cuda-autonomous-drafter-ingest-token! d t)) toks))

;; Find most recent prior match position `p < cur-end` that yields at least
;; `min-avail` real lookahead tokens (`cur-end - p >= min-avail`), falling back
;; to the most recent `p < cur-end` when only a short local repeat exists.
(def (%find-prior-pos positions (cur-end : :fixnum) (min-avail : :fixnum := 1))
  (if (not (pair? positions)) #f
    (let lp ((ps positions) (fb #f))
      (cond
        ((null? ps) fb)
        ((fx<= (fx+ (car ps) min-avail) cur-end) (car ps))
        ((and (not fb) (fx< (car ps) cur-end)) (lp (cdr ps) (car ps)))
        (else (lp (cdr ps) fb))))))

;; Extract up to `(M - 1)` continuation tokens after matched history index `pos`,
;; padding any remaining tail via online Markov transitions (zero hardcoded vocab!).
(def (%extract-continuation (d : cuda-autonomous-drafter) (cur-tok : :fixnum)
                            (pos : :fixnum) (want-m : :fixnum))
  (let ((h (cuda-autonomous-drafter-hist d))
        (n (cuda-autonomous-drafter-len d))
        (trans (cuda-autonomous-drafter-trans d)))
    (let lp ((k 1) (acc (list cur-tok)) (last cur-tok))
      (if (fx>= k want-m)
        (reverse acc)
        (let ((idx (fx+ pos k)))
          (if (fx< idx n)
            (let ((nt (vector-ref h idx)))
              (lp (fx+ k 1) (cons nt acc) nt))
            (let ((bt (or (%best-trans trans last) last)))
              (lp (fx+ k 1) (cons bt acc) bt))))))))

;; Propose zero-oracle speculative draft `[cur-tok, d1, ..., d_{M-1}]` and adaptive width `M`.
;; Returns `(values draft-ids M match-len)`.
(def (cuda-autonomous-drafter-propose (d : cuda-autonomous-drafter) (cur-tok : :fixnum)
                                      remaining: (rem : :fixnum := 64))
  (let* ((n     (cuda-autonomous-drafter-len d))
         (h     (cuda-autonomous-drafter-hist d))
         (max-m (min (cuda-autonomous-drafter-max-m d) (max 1 rem)))
         (end-i (fx- n 1)))
    (if (or (fx<= max-m 1) (fx< n 2))
      (values (list cur-tok) 1 0)
      (let* ((t-1 (if (fx>= n 2) (vector-ref h (fx- n 2)) -1))
             (t-2 (if (fx>= n 3) (vector-ref h (fx- n 3)) -1))
             (t-3 (if (fx>= n 4) (vector-ref h (fx- n 4)) -1))
             (want-la (if (and (fx>= max-m 8) (cuda-autonomous-drafter-allow-m8? d)) 7 3))
             ;; Longest-suffix match first (`4-gram -> 3-gram -> 2-gram`), preferring matches with >= want-la lookahead
             (p4  (and (fx>= n 4) (%find-prior-pos (hash-get (cuda-autonomous-drafter-idx4 d) (list t-3 t-2 t-1 cur-tok)) end-i want-la)))
             (p3  (and (not p4) (fx>= n 3) (%find-prior-pos (hash-get (cuda-autonomous-drafter-idx3 d) (list t-2 t-1 cur-tok)) end-i want-la)))
             (p2  (and (not p4) (not p3) (fx>= n 2) (%find-prior-pos (hash-get (cuda-autonomous-drafter-idx2 d) (cons t-1 cur-tok)) end-i 3)))
             (mpos (or p4 p3 p2))
             (mlen (cond (p4 4) (p3 3) (p2 2) (else 0)))
             (avail (if mpos (fx- n mpos) 0))
             (ema   (cuda-autonomous-drafter-ema-acc d)))
        (cond
          ;; High-confidence suffix match (`>= 3-gram` with `>= 7` lookahead tokens): shift to `M=8`!
          ((and mpos (fx>= mlen 3) (fx>= avail 7) (fx>= max-m 8) (cuda-autonomous-drafter-allow-m8? d)
                (>= ema 2.0))
           (values (%extract-continuation d cur-tok mpos 8) 8 mlen))
          ;; Strong suffix match (`>= 3-gram` with `>= 3` lookahead tokens): shift to `M=4 CUgraph`!
          ((and mpos (fx>= mlen 3) (fx>= avail 3) (fx>= max-m 4))
           (values (%extract-continuation d cur-tok mpos 4) 4 mlen))
          ;; With zero-replay multi-slot GDN rollback + grouped INT8 TC MoE, M=4 breakeven drops to ~1.35:
          ((and mpos (fx>= mlen 2) (fx>= avail 3) (fx>= max-m 4)
                (>= ema (if (cuda-autonomous-drafter-zero-replay? d) 1.55 3.2)))
           (values (%extract-continuation d cur-tok mpos 4) 4 mlen))
          ;; High-entropy fallback: query existing POO `MtlGraph.Mcone` hierarchical predictor
          ;; (`4-gram -> 3-gram -> bigram chain`) ONLY when EMA clears the exact renewal breakeven!
          (else
           (let* ((mc (cuda-autonomous-drafter-mcone-state d))
                  (th (if (cuda-autonomous-drafter-zero-replay? d) 2.2 3.2))
                  (ch (if (and (fx>= max-m 4) (>= ema th))
                        (mcone.mcone-draft-propose-chain mc t-2 t-1 cur-tok 3)
                        '())))
             (if (fx= (length ch) 3)
               (values (cons cur-tok ch) 4 1)
               (values (list cur-tok) 1 0)))))))))

;; Zero-allocation Margin-Certified Depth Exit (`Std.MCDE`, `prefix-in mcde.`) layer probe.
(def (cuda-autonomous-mcde-probe-layer (d : cuda-autonomous-drafter) (layer : :fixnum)
                                       (top1-q1000 : :fixnum) (top2-q1000 : :fixnum)
                                       (check-us : :fixnum := 10) (slice-us : :fixnum := 100)) => :fixnum
  (mcde.mcde-probe-layer-fast (cuda-autonomous-drafter-mcde-store d) layer top1-q1000 top2-q1000 check-us slice-us))

(def (cuda-autonomous-drafter-record-outcome! (d : cuda-autonomous-drafter)
                                              (M : :fixnum) (nacc : :fixnum) (rollback? : :boolean))
  (cond
    ((fx= M 1) (cuda-autonomous-drafter-waves-m1-set! d (fx+ (cuda-autonomous-drafter-waves-m1 d) 1)))
    ((fx= M 4) (cuda-autonomous-drafter-waves-m4-set! d (fx+ (cuda-autonomous-drafter-waves-m4 d) 1)))
    (else      (cuda-autonomous-drafter-waves-m8-set! d (fx+ (cuda-autonomous-drafter-waves-m8 d) 1))))
  (cuda-autonomous-drafter-total-drafted-set! d (fx+ (cuda-autonomous-drafter-total-drafted d) M))
  (cuda-autonomous-drafter-total-accepted-set! d (fx+ (cuda-autonomous-drafter-total-accepted d) nacc))
  (when rollback?
    (cuda-autonomous-drafter-rollbacks-set! d (fx+ (cuda-autonomous-drafter-rollbacks d) 1)))
  (when (fx> M 1)
    (let ((ema (cuda-autonomous-drafter-ema-acc d)))
      (cuda-autonomous-drafter-ema-acc-set! d (+ (* 0.7 ema) (* 0.3 (exact->inexact nacc)))))))

;; End-to-End Zero-Oracle Autonomous Generation on Resident Whole-Model CUDA Engine.
;; Caller must have already prefilled the prompt up to `pos0`, with `first-tok` ready to decode
;; and `prompt-ids` + `first-tok` ingested into `drafter` (or let this helper ingest `seed-hist`).
;; Guarantees 100% literal `0-ULP` token-for-token equivalence with sequential `M=1` decoding!
(def (cuda-autonomous-generate! (spec-ctx : cuda-whole-model-spec-ctx)
                                (drafter : cuda-autonomous-drafter)
                                (first-tok : :fixnum)
                                (pos0 : :fixnum)
                                (max-new-tokens : :fixnum)
                                stop-toks: (stop-toks : :list := '())
                                use-graph?: (use-graph? : :boolean := #t))
  (let* ((eng (cuda-whole-model-spec-ctx-base spec-ctx))
         (t0  (##current-time-point))
         (zr0 (cuda-whole-model-spec-ctx-zero-replay-rollbacks spec-ctx))
         (rf0 (cuda-whole-model-spec-ctx-replay-fallbacks spec-ctx))
         (stop? (lambda (t) (and (pair? stop-toks) (memv t stop-toks) #t))))
    (let lp ((cur first-tok) (pos pos0) (gen (list first-tok)) (emitted 1))
      (if (or (fx>= emitted max-new-tokens) (stop? cur))
        (let* ((dt   (max 1e-6 (- (##current-time-point) t0)))
               (out  (reverse gen))
               (ntok (length out))
               (sw   (fx+ (cuda-autonomous-drafter-waves-m4 drafter)
                          (cuda-autonomous-drafter-waves-m8 drafter)))
               (sacc (fx- (cuda-autonomous-drafter-total-accepted drafter)
                          (cuda-autonomous-drafter-waves-m1 drafter)))
               (mean (if (fx> sw 0) (/ (exact->inexact sacc) (exact->inexact sw)) 1.0)))
          (values out
                  (make-cuda-autonomous-gen-stats
                    ntok
                    (cuda-autonomous-drafter-waves-m1 drafter)
                    (cuda-autonomous-drafter-waves-m4 drafter)
                    (cuda-autonomous-drafter-waves-m8 drafter)
                    (cuda-autonomous-drafter-total-drafted drafter)
                    (cuda-autonomous-drafter-total-accepted drafter)
                    (cuda-autonomous-drafter-rollbacks drafter)
                    mean dt (/ (exact->inexact (fx- ntok 1)) dt)
                    (fx- (cuda-whole-model-spec-ctx-zero-replay-rollbacks spec-ctx) zr0)
                    (fx- (cuda-whole-model-spec-ctx-replay-fallbacks spec-ctx) rf0))))
        (let ((rem (fx- max-new-tokens emitted)))
          (let-values (((draft M _mlen) (cuda-autonomous-drafter-propose drafter cur remaining: rem)))
            (if (fx= M 1)
              (let-values (((nt _nv) (cuda-whole-model-step! eng cur pos use-graph?: use-graph?)))
                (cuda-autonomous-drafter-record-outcome! drafter 1 1 #f)
                (cuda-autonomous-drafter-ingest-token! drafter nt)
                (lp nt (fx+ pos 1) (cons nt gen) (fx+ emitted 1)))
              (let-values (((acc-toks new-pos nacc rb?)
                            (cuda-whole-model-spec-verify-and-commit!
                              spec-ctx draft pos use-graph?: (and use-graph? (or (fx= M 4) (fx= M 8))))))
                (cuda-autonomous-drafter-record-outcome! drafter M nacc rb?)
                ;; Ingest committed tokens & truncate cleanly if a stop token appeared mid-wave
                (let clp ((xs acc-toks) (g gen) (em emitted) (last cur))
                  (if (or (null? xs) (fx>= em max-new-tokens))
                    (lp last new-pos g em)
                    (let ((tk (car xs)))
                      (cuda-autonomous-drafter-ingest-token! drafter tk)
                      (if (stop? tk)
                        (lp tk new-pos (cons tk g) (fx+ em 1))
                        (clp (cdr xs) (cons tk g) (fx+ em 1) tk)))))))))))))
