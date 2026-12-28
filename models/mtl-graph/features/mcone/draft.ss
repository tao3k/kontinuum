;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/draft
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Zero-GPU, zero-oracle hierarchical context-keyed suffix draft predictor
;;; (4-gram -> trigram -> multi-candidate bigram) with prompt/history suffix
;;; seeding and zero-waste all-node wave transition learning.

(import :std/iter
        (only-in :clan/poo/object .@ object?)
        "../../func.ss"
        "./types.ss")

(export
  (struct-out mcone-draft-state)
  new-mcone-draft-state
  mcone-draft-seed-tokens!
  mcone-draft-learn-transition!
  mcone-draft-learn-secondary!
  mcone-draft-learn-wave!
  mcone-draft-predict-next
  mcone-draft-propose-chain
  mcone-draft-propose-fanout
  mcone-draft-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct mcone-draft-state
  ((quads          : :t)       ;; hash `(p2 p1 tok) -> next`
   (tris           : :t)       ;; hash `(p1 tok) -> next`
   (bis            : :t)       ;; hash `tok -> (primary . secondary)`
   (seed-tokens    : :fixnum)
   (wave-learned   : :fixnum)
   (hits-4gram     : :fixnum)
   (hits-trigram   : :fixnum)
   (hits-bigram    : :fixnum))
  final: #t)

(def (new-mcone-draft-state) => mcone-draft-state
  (make-mcone-draft-state
    (make-hash-table) (make-hash-table) (make-hash-table) 0 0 0 0 0))

;; Record `(p2, p1, tok) -> nxt` across all enabled N-gram levels.
;; Bigram table keeps `(most-recent . distinct-previous)` for fan-out proposals.
(def (mcone-draft-learn-transition!
       (ds : mcone-draft-state) (p2 : :fixnum) (p1 : :fixnum)
       (tok : :fixnum) (nxt : :fixnum)
       policy: (dpol :~ object? := MconeDraftPredictorPolicy.))
  (when (and (fx>= tok 0) (fx>= nxt 0))
    (let ((prev-bi (hash-get (mcone-draft-state-bis ds) tok)))
      (hash-put! (mcone-draft-state-bis ds) tok
                 (cond
                  ((not (pair? prev-bi)) (cons nxt -1))
                  ((fx= (car prev-bi) nxt) prev-bi)
                  (else (cons nxt (car prev-bi))))))
    (when (and (.@ dpol enable-trigram?) (fx>= p1 0))
      (hash-put! (mcone-draft-state-tris ds) (cons p1 tok) nxt))
    (when (and (.@ dpol enable-4gram?) (fx>= p2 0) (fx>= p1 0))
      (hash-put! (mcone-draft-state-quads ds) (list p2 p1 tok) nxt)))
  ds)

;; Record a distinct secondary candidate (`sec-tok != primary`) into the bigram
;; fan-out table without displacing the primary transition.
(def (mcone-draft-learn-secondary!
       (ds : mcone-draft-state) (tok : :fixnum) (sec-tok : :fixnum))
  (when (and (fx>= tok 0) (fx>= sec-tok 0))
    (let ((prev-bi (hash-get (mcone-draft-state-bis ds) tok)))
      (when (and (pair? prev-bi) (fixnum? (car prev-bi)) (not (fx= (car prev-bi) sec-tok)))
        (hash-put! (mcone-draft-state-bis ds) tok (cons (car prev-bi) sec-tok)))))
  ds)

;; Zero-GPU prompt/history suffix seeding (`0` GPU waves, `0` oracle tokens).
(def (mcone-draft-seed-tokens!
       (ds : mcone-draft-state) (toks : :list)
       policy: (dpol :~ object? := MconeDraftPredictorPolicy.))
  (when (and (.@ dpol enable-prompt-seed?) (pair? toks) (pair? (cdr toks)))
    (let* ((v (list->vector toks))
           (n (vector-length v)))
      (for ((i (in-range (fx- n 1))))
        (let ((tok (vector-ref v i))
              (nxt (vector-ref v (fx+ i 1)))
              (p1  (if (fx>= i 1) (vector-ref v (fx- i 1)) -1))
              (p2  (if (fx>= i 2) (vector-ref v (fx- i 2)) -1)))
          (when (and (fixnum? tok) (fixnum? nxt) (fx>= tok 0) (fx>= nxt 0))
            (mcone-draft-learn-transition!
              ds (if (fixnum? p2) p2 -1) (if (fixnum? p1) p1 -1) tok nxt policy: dpol))))
      (set! (mcone-draft-state-seed-tokens ds)
            (fx+ (mcone-draft-state-seed-tokens ds) n))))
  ds)

;; Zero-waste all-node wave transition learning: ingests `(context, node_tok) -> cout[i]`
;; for ALL `tot` GPU-evaluated nodes in the wave (`4x-8x` denser learning at `0` GPU cost).
(def (mcone-draft-learn-wave!
       (ds : mcone-draft-state) (ctx-p2 : :fixnum) (ctx-p1 : :fixnum)
       (node-toks : :s32vector) (node-parents : :s32vector)
       (cout : :s32vector) (tot : :fixnum)
       policy: (dpol :~ object? := MconeDraftPredictorPolicy.))
  (when (and (.@ dpol enable-all-node-learn?) (fx>= tot 1))
    (for ((i (in-range tot)))
      (let* ((tok (s32vector-ref node-toks i))
             (nxt (s32vector-ref cout i))
             (par (s32vector-ref node-parents i))
             (p1  (if (fx>= par 0) (s32vector-ref node-toks par) ctx-p1))
             (p2  (cond
                   ((fx< par 0) ctx-p2)
                   (else
                    (let ((gp (s32vector-ref node-parents par)))
                      (if (fx>= gp 0) (s32vector-ref node-toks gp) ctx-p1))))))
        (when (and (fx>= tok 0) (fx>= nxt 0))
          (mcone-draft-learn-transition! ds p2 p1 tok nxt policy: dpol)
          (set! (mcone-draft-state-wave-learned ds)
                (fx+ (mcone-draft-state-wave-learned ds) 1))))))
  ds)

;; Strict hierarchical lookup: 4-gram -> trigram -> bigram -> `'none`.
;; Returns `(values pred-tok source-tag)`.
(def (mcone-draft-predict-next
       (ds : mcone-draft-state) (p2 : :fixnum) (p1 : :fixnum) (tok : :fixnum)
       policy: (dpol :~ object? := MconeDraftPredictorPolicy.))
  (let* ((q (and (.@ dpol enable-4gram?) (fx>= p2 0) (fx>= p1 0)
                 (hash-get (mcone-draft-state-quads ds) (list p2 p1 tok))))
         (t (and (not q) (.@ dpol enable-trigram?) (fx>= p1 0)
                 (hash-get (mcone-draft-state-tris ds) (cons p1 tok))))
         (b (and (not q) (not t)
                 (hash-get (mcone-draft-state-bis ds) tok))))
    (cond
     ((and (fixnum? q) (fx>= q 0))
      (set! (mcone-draft-state-hits-4gram ds) (fx+ (mcone-draft-state-hits-4gram ds) 1))
      (values q 'quad))
     ((and (fixnum? t) (fx>= t 0))
      (set! (mcone-draft-state-hits-trigram ds) (fx+ (mcone-draft-state-hits-trigram ds) 1))
      (values t 'tri))
     ((and (pair? b) (fixnum? (car b)) (fx>= (car b) 0))
      (set! (mcone-draft-state-hits-bigram ds) (fx+ (mcone-draft-state-hits-bigram ds) 1))
      (values (car b) 'bi))
     (else (values -1 'none)))))

;; Roll out a cycle-free speculative chain of up to `max-children` tokens
;; starting from `(p2, p1, root-tok)`, stopping cleanly on `'none`.
(def (mcone-draft-propose-chain
       (ds : mcone-draft-state) (p2 : :fixnum) (p1 : :fixnum)
       (root-tok : :fixnum) (max-children : :fixnum)
       policy: (dpol :~ object? := MconeDraftPredictorPolicy.)) => :list
  (let ((lim (clamp-fixnum max-children 0 (as-fixnum-or (.@ dpol max-chain-depth) 4))))
    (let lp ((step 0) (c2 p2) (c1 p1) (cur root-tok) (acc '()))
      (if (fx>= step lim)
        (reverse acc)
        (let-values (((nxt src) (mcone-draft-predict-next ds c2 c1 cur policy: dpol)))
          (if (or (eq? src 'none) (fx< nxt 0) (and (fx= nxt cur) (fx= cur c1)))
            (reverse acc)
            (lp (fx+ step 1) c1 cur nxt (cons nxt acc))))))))

;; Propose up to 2 distinct candidate continuations `[c_a, c_b]` for `root-tok`
;; (for medium-entropy fan-out placement under root 0).
(def (mcone-draft-propose-fanout
       (ds : mcone-draft-state) (p2 : :fixnum) (p1 : :fixnum)
       (root-tok : :fixnum) (fallback-tok : :fixnum)
       policy: (dpol :~ object? := MconeDraftPredictorPolicy.)) => :list
  (let-values (((c1 src) (mcone-draft-predict-next ds p2 p1 root-tok policy: dpol)))
    (let* ((bi  (hash-get (mcone-draft-state-bis ds) root-tok))
           (b1  (if (and (pair? bi) (fixnum? (car bi)) (fx>= (car bi) 0)) (car bi) -1))
           (b2  (if (and (pair? bi) (fixnum? (cdr bi)) (fx>= (cdr bi) 0)) (cdr bi) -1))
           (fst (if (and (not (eq? src 'none)) (fx>= c1 0)) c1 fallback-tok))
           (snd (cond
                 ((and (fx>= b1 0) (not (fx= b1 fst))) b1)
                 ((and (fx>= b2 0) (not (fx= b2 fst))) b2)
                 ((and (fx>= fallback-tok 0) (not (fx= fallback-tok fst))) fallback-tok)
                 (else -1))))
      (if (fx>= snd 0) (list fst snd) (list fst)))))

(def (mcone-draft-stats (ds : mcone-draft-state))
  (hash ("seed_tokens" (mcone-draft-state-seed-tokens ds))
        ("wave_transitions_learned" (mcone-draft-state-wave-learned ds))
        ("quad_entries" (hash-length (mcone-draft-state-quads ds)))
        ("tri_entries" (hash-length (mcone-draft-state-tris ds)))
        ("bi_entries" (hash-length (mcone-draft-state-bis ds)))
        ("hits_4gram" (mcone-draft-state-hits-4gram ds))
        ("hits_trigram" (mcone-draft-state-hits-trigram ds))
        ("hits_bigram" (mcone-draft-state-hits-bigram ds))))
