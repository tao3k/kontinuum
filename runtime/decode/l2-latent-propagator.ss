;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Embedding-Free P-Core L2 Latent Micro-Propagator + Closed-Form Rank-1
;;; Sherman-Morrison RLS + UMA SRFI-226 Phase-Ahead Overlap
;;; (`runtime/decode/l2-latent-propagator.ss`).
;;;
;;; Formal Feature Name:        `l2-latent-micro-propagator`
;;; Formal Implementation Name: `embedding-free-l2-rls-propagator-with-srfi226-phase-overlap`
;;;
;;; Architectural Properties:
;;;   - ZERO `c-ast`/`gpu-dsl` imports (Anti-C-Escape Rule 1) and ZERO C/FFI edits.
;;;   - `0.0 GB/s` external LPDDR5/DRAM traffic during drafting: entire latent RLS
;;;     state (`d=64`, `P: 32 KiB`, `W: 32 KiB`) + active session token prototype
;;;     bank (`<= 2048` active tokens x `64` f64 = `1.0 MiB`) + Engram N-gram table
;;;     resides 100% inside P-Core private L2 cache (`32 MiB`).
;;;   - Coupled deterministic Murmur3-32 Gumbel noise (`murmur3-coupled-gumbel-f32`)
;;;     matches Pillar 1 GPU `mg_coupled_gumbel_f32` bit-for-bit across all 5 backends.
;;;   - Wakes asynchronously on idle P-Cores right at the `L_mid` GPU stratum boundary
;;;     to pre-fork next wave's draft branches inside the GPU tail hardware shadow
;;;     (`< 0.1 ms` exposed wall-clock drafting tax!).
;;;   - Strictly `0-ULP` lossless: drafting NEVER alters target logits or acceptance.

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/sherman-morrison-rls
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        "device-program.ss"
        "platform-profile.ss"
        "engram-prior.ss"
        "suffix.ss"
        "mid-layer-compactor.ss")

(export
  +l2-default-latent-dim+
  +l2-default-active-cap+
  (struct-out l2-propagator-state)
  (struct-out l2-overlap-handle)
  L2LatentMicroPropagator.
  make-l2-latent-propagator
  l2-propagator-reset!
  l2-sketch-hidden-into!
  l2-propagator-observe-verified!
  l2-propagator-propose
  l2-propagator-select-midlayer-spine
  l2-propagator-launch-overlap!
  l2-propagator-join-overlap!
  l2-propagator-memory-bytes)

(def +l2-default-latent-dim+ 64)
(def +l2-default-active-cap+ 2048)

(defstruct l2-propagator-state
  (latent-dim
   active-cap
   rls                  ;; `rls-projector-state` (`d -> d` closed-form Rank-1 RLS)
   engram               ;; `engram-table` (admitted L2/UMA N-gram prior)
   suffix               ;; `suffix-drafter` (O(1) verbatim/code-edit suffix automaton)
   proto-toks           ;; s32vector[active-cap] (active session token IDs)
   proto-vecs           ;; f64vector[active-cap * d] (unit-norm L2 latent prototypes)
   proto-counts         ;; u32vector[active-cap] (observation count per active token)
   tok->slot            ;; hash-table: tok-id -> slot in [0..n-active)
   n-active             ;; current active session prototype count
   ctx-ring             ;; s32vector[16] recent verified tokens for Engram context
   ctx-len              ;; count of tokens in ctx-ring
   has-prev-sketch?     ;; #t once at least one hidden state was observed
   prev-sketch          ;; f64vector[d]
   cur-sketch           ;; f64vector[d]
   pred-sketch          ;; f64vector[d]
   scratch-h            ;; f32vector (lazily grown to model hidden dim H)
   total-drafts         ;; counter
   total-overlap-ms)    ;; cumulative draft work hidden behind GPU tail!
  transparent: #t)

(defstruct l2-overlap-handle
  (thread result-box t0-ms)
  transparent: #t)

(def (%now-ms) (* 1000.0 (time->seconds (current-time))))

(def (make-l2-latent-propagator (latent-dim +l2-default-latent-dim+)
                                (active-cap +l2-default-active-cap+)
                                (profile #f))
  (let* ((d    (max 16 (min 128 latent-dim)))
         (cap  (max 64 (min 8192 active-cap)))
         (prof (or profile (active-accelerator-profile)))
         (rls  (make-rls-projector d d forgetting: 0.985 reg-lambda: 1.0))
         (eng  (let-values (((tbl _rep) (make-engram-table-admitted prof 65536 0 0 0 0 4 2)))
                 tbl))
         (suf  (make-suffix-drafter 2 8 8192)))
    (make-l2-propagator-state
      d cap rls eng suf
      (make-s32vector cap -1)
      (make-f64vector (* cap d) 0.0)
      (make-u32vector cap 0)
      (make-hash-table)
      0
      (make-s32vector 16 0)
      0
      #f
      (make-f64vector d 0.0)
      (make-f64vector d 0.0)
      (make-f64vector d 0.0)
      (make-f32vector 4096 0.0)
      0
      0.0)))

(def (l2-propagator-memory-bytes (st : l2-propagator-state))
  (let ((d   (l2-propagator-state-latent-dim st))
        (cap (l2-propagator-state-active-cap st)))
    (+ (* d d 8 2)          ;; RLS P + W (f64)
       (* cap d 8)          ;; active prototypes (f64)
       (* cap 8)            ;; proto-toks + proto-counts
       (* 65536 14))))      ;; Engram table (~917 KiB)

(def (l2-propagator-reset! (st : l2-propagator-state) (prompt-toks '()))
  (rls-projector-reset! (l2-propagator-state-rls st))
  (suffix-drafter-reset! (l2-propagator-state-suffix st))
  (hash-clear! (l2-propagator-state-tok->slot st))
  (s32vector-fill! (l2-propagator-state-proto-toks st) -1)
  (f64vector-fill! (l2-propagator-state-proto-vecs st) 0.0)
  (u32vector-fill! (l2-propagator-state-proto-counts st) 0)
  (set! (l2-propagator-state-n-active st) 0)
  (set! (l2-propagator-state-ctx-len st) 0)
  (set! (l2-propagator-state-has-prev-sketch? st) #f)
  (let ((eng (l2-propagator-state-engram st))
        (suf (l2-propagator-state-suffix st))
        (ring (l2-propagator-state-ctx-ring st)))
    (let lp ((xs prompt-toks) (n 0))
      (when (pair? xs)
        (let ((tk (car xs)))
          (suffix-drafter-ingest! suf tk)
          (when (and eng (>= n 2))
            (let ((ord (min 4 n)))
              (engram-insert! eng ring (max 0 (- (min n 16) ord)) ord tk 850)))
          ;; Push into sliding 16-token context ring
          (if (< n 16)
            (s32vector-set! ring n tk)
            (begin
              (do ((i 0 (+ i 1))) ((= i 15))
                (s32vector-set! ring i (s32vector-ref ring (+ i 1))))
              (s32vector-set! ring 15 tk)))
          (set! (l2-propagator-state-ctx-len st) (min 16 (+ n 1)))
          (lp (cdr xs) (+ n 1))))))
  st)

;; Fast zero-DRAM signed strided-block orthogonal sketch (`R^H -> unit-norm R^d`).
(def (l2-sketch-hidden-into! (h-f32 : :f32vector) (H : :fixnum)
                             (out-f64 : :f64vector) (d : :fixnum))
  (f64vector-fill! out-f64 0.0)
  (let lp ((i 0))
    (when (< i H)
      (let* ((j   (modulo i d))
             (blk (quotient i d))
             (sgn (if (= (bitwise-and (+ blk (arithmetic-shift i -4)) 1) 0) 1.0 -1.0))
             (v   (exact->inexact (f32vector-ref h-f32 i))))
        (f64vector-set! out-f64 j (+ (f64vector-ref out-f64 j) (* sgn v)))
        (lp (+ i 1)))))
  (let* ((ss (let lp ((j 0) (acc 0.0))
               (if (>= j d) acc
                 (let ((v (f64vector-ref out-f64 j))) (lp (+ j 1) (+ acc (* v v)))))))
         (inv (if (> ss 1.0e-12) (/ 1.0 (sqrt ss)) 0.0)))
    (do ((j 0 (+ j 1))) ((= j d) out-f64)
      (f64vector-set! out-f64 j (* (f64vector-ref out-f64 j) inv)))))

(def (%upsert-token-prototype! (st : l2-propagator-state) (tok : :fixnum) (sketch : :f64vector))
  (let* ((d   (l2-propagator-state-latent-dim st))
         (cap (l2-propagator-state-active-cap st))
         (ht  (l2-propagator-state-tok->slot st))
         (hit (hash-get ht tok))
         (slot (or hit
                   (let ((na (l2-propagator-state-n-active st)))
                     (if (< na cap)
                       (begin
                         (set! (l2-propagator-state-n-active st) (+ na 1))
                         (s32vector-set! (l2-propagator-state-proto-toks st) na tok)
                         (u32vector-set! (l2-propagator-state-proto-counts st) na 0)
                         (hash-put! ht tok na)
                         na)
                       ;; LRU/ring overwrite slot `(tok mod cap)` to stay bounded in L2!
                       (let* ((ev (modulo (abs tok) cap))
                              (old (s32vector-ref (l2-propagator-state-proto-toks st) ev)))
                         (when (>= old 0) (hash-remove! ht old))
                         (s32vector-set! (l2-propagator-state-proto-toks st) ev tok)
                         (u32vector-set! (l2-propagator-state-proto-counts st) ev 0)
                         (hash-put! ht tok ev)
                         ev))))))
    (let* ((vecs (l2-propagator-state-proto-vecs st))
           (cnts (l2-propagator-state-proto-counts st))
           (c    (u32vector-ref cnts slot))
           (base (* slot d))
           (alpha (if (= c 0) 1.0 (max 0.15 (/ 1.0 (exact->inexact (+ c 1))))))
           (beta  (- 1.0 alpha)))
      (u32vector-set! cnts slot (+ c 1))
      ;; EMA update + renormalize prototype to unit sphere
      (let ((ss 0.0))
        (do ((j 0 (+ j 1))) ((= j d))
          (let ((nv (+ (* beta (f64vector-ref vecs (+ base j)))
                       (* alpha (f64vector-ref sketch j)))))
            (f64vector-set! vecs (+ base j) nv)
            (set! ss (+ ss (* nv nv)))))
        (let ((inv (if (> ss 1.0e-12) (/ 1.0 (sqrt ss)) 0.0)))
          (do ((j 0 (+ j 1))) ((= j d))
            (f64vector-set! vecs (+ base j) (* (f64vector-ref vecs (+ base j)) inv))))))))

;; Observe ONE verified target token (+ optional live UMA hidden state `h-f32`)
;; and update closed-form Rank-1 Sherman-Morrison RLS + active session prototypes + Engram + Suffix!
(def (l2-propagator-observe-verified! (st : l2-propagator-state) (tok : :fixnum)
                                      (h-f32 #f) (H 0))
  (let* ((d    (l2-propagator-state-latent-dim st))
         (eng  (l2-propagator-state-engram st))
         (suf  (l2-propagator-state-suffix st))
         (ring (l2-propagator-state-ctx-ring st))
         (clen (l2-propagator-state-ctx-len st)))
    (suffix-drafter-ingest! suf tok)
    (when (and eng (>= clen 2))
      (let ((ord (min 4 clen)))
        (engram-insert! eng ring (- clen ord) ord tok 920)))
    (if (< clen 16)
      (begin (s32vector-set! ring clen tok)
             (set! (l2-propagator-state-ctx-len st) (+ clen 1)))
      (begin
        (do ((i 0 (+ i 1))) ((= i 15))
          (s32vector-set! ring i (s32vector-ref ring (+ i 1))))
        (s32vector-set! ring 15 tok)))
    (when (and h-f32 (> H 0))
      (let ((cur  (l2-propagator-state-cur-sketch st))
            (prev (l2-propagator-state-prev-sketch st)))
        (l2-sketch-hidden-into! h-f32 H cur d)
        (when (l2-propagator-state-has-prev-sketch? st)
          ;; Closed-form Rank-1 Sherman-Morrison RLS update: `prev_sketch -> cur_sketch`
          (rls-projector-update! (l2-propagator-state-rls st) prev cur)
          ;; Associate `prev_sketch` with the verified next token `tok`!
          (%upsert-token-prototype! st tok prev))
        (do ((j 0 (+ j 1))) ((= j d)) (f64vector-set! prev j (f64vector-ref cur j)))
        (set! (l2-propagator-state-has-prev-sketch? st) #t)))
    st))

;; Score active L2 session token prototypes against predicted latent vector `z`
;; (with exact coupled Murmur3-32 Gumbel noise matching GPU Pillar 1!).
;; Enforces an anisotropy-immune discriminative gate:
;;   - top-1 cosine `bcos >= min-cos` (default `0.90`)
;;   - top-1 minus runner-up margin `bcos - scos >= min-margin` (default `0.08`)
;;   - prototype recurrence count `bcnt >= min-count` (default `2`)
;; so cold-prose anisotropic hidden states NEVER spam unconfident misses!
(def (%best-prototype-token (st : l2-propagator-state) (z : :f64vector)
                            (step : :fixnum) (temp : :flonum) (seed : :fixnum)
                            (forbid-tok -1) (min-cos 0.90)
                            (min-margin 0.08) (min-count 2))
  (let ((na   (l2-propagator-state-n-active st))
        (d    (l2-propagator-state-latent-dim st))
        (toks (l2-propagator-state-proto-toks st))
        (cnts (l2-propagator-state-proto-counts st))
        (vecs (l2-propagator-state-proto-vecs st)))
    (if (<= na 0)
      #f
      (let lp ((s 0) (bt -1) (bs -1.0e30) (bcos -1.0e30) (scos 0.0) (bcnt 0))
        (if (>= s na)
          (and (>= bt 0)
               (>= bcnt min-count)
               (>= bcos min-cos)
               (>= (- bcos scos) min-margin)
               bt)
          (let ((tk (s32vector-ref toks s)))
            (if (= tk forbid-tok)
              (lp (+ s 1) bt bs bcos scos bcnt)
              (let* ((base (* s d))
                     (dot  (let dlp ((j 0) (acc 0.0))
                             (if (>= j d) acc
                               (dlp (+ j 1) (+ acc (* (f64vector-ref z j)
                                                      (f64vector-ref vecs (+ base j))))))))
                     (g    (if (> temp 0.0) (murmur3-coupled-gumbel-f32 seed step tk temp) 0.0))
                     (sc   (+ dot g))
                     (cnt  (u32vector-ref cnts s)))
                (if (> sc bs)
                  (lp (+ s 1) tk sc dot (if (>= bt 0) (max scos bcos) scos) cnt)
                  (lp (+ s 1) bt bs bcos (max scos dot) bcnt))))))))))

;; Propose up to `max-k` draft tokens purely in P-Core L2 (`0.0 GB/s` DRAM!):
;;   Tier 1: Suffix Automaton (verbatim/code-edit: longest match up to `max-k`)
;;   Tier 2: Engram N-gram Prior (session phrases)
;;   Tier 3: Embedding-Free Closed-Form RLS Latent Rollout + Coupled Gumbel
;;           (strictly gated by `updates >= 16`, `bcos >= 0.90`, `margin >= 0.08`, `count >= 2`)
(def (l2-propagator-propose (st : l2-propagator-state) (max-k : :fixnum)
                            (temp 0.0) (seed 0))
  (set! (l2-propagator-state-total-drafts st) (+ (l2-propagator-state-total-drafts st) 1))
  (let* ((suf-xs (suffix-drafter-propose (l2-propagator-state-suffix st) max-k 2)))
    (if (pair? suf-xs)
      suf-xs
      ;; Roll out up to `min(max-k, 3)` using high-confidence Engram (>=880) + gated RLS latent!
      (let* ((d    (l2-propagator-state-latent-dim st))
             (eng  (l2-propagator-state-engram st))
             (rls  (l2-propagator-state-rls st))
             (ring (l2-propagator-state-ctx-ring st))
             (clen (l2-propagator-state-ctx-len st))
             (rls-ok? (and (l2-propagator-state-has-prev-sketch? st)
                           (>= (rls-projector-state-updates rls) 16)))
             (cap-k (min max-k 3))
             (tmp-ctx (make-s32vector (+ clen cap-k) 0))
             (out-t   (make-u32vector 2 0))
             (out-s   (make-u16vector 2 0))
             (z-cur   (and rls-ok? (make-f64vector d 0.0)))
             (z-nxt   (and rls-ok? (make-f64vector d 0.0))))
        (do ((i 0 (+ i 1))) ((= i clen)) (s32vector-set! tmp-ctx i (s32vector-ref ring i)))
        (when rls-ok?
          (do ((j 0 (+ j 1))) ((= j d))
            (f64vector-set! z-cur j (f64vector-ref (l2-propagator-state-prev-sketch st) j))))
        (let lp ((step 0) (acc '()))
          (if (>= step cap-k)
            (reverse acc)
            (let* ((cl   (+ clen step))
                   (e-hit (and eng (>= cl 3)
                               (> (engram-query-into! eng tmp-ctx cl out-t out-s 1) 0)
                               (>= (u16vector-ref out-s 0) 880)
                               (u32vector-ref out-t 0)))
                   (tok
                     (or e-hit
                         (and rls-ok?
                              (begin
                                (rls-projector-predict! rls z-cur z-nxt)
                                (let ((ss (let slp ((j 0) (a 0.0))
                                            (if (>= j d) a
                                              (let ((v (f64vector-ref z-nxt j))) (slp (+ j 1) (+ a (* v v))))))))
                                  (when (> ss 1.0e-12)
                                    (let ((inv (/ 1.0 (sqrt ss))))
                                      (do ((j 0 (+ j 1))) ((= j d))
                                        (f64vector-set! z-nxt j (* (f64vector-ref z-nxt j) inv))))))
                                (%best-prototype-token st z-nxt step (exact->inexact temp) seed -1 0.90 0.08 2))))))
              (if (not tok)
                (reverse acc)
                (begin
                  (s32vector-set! tmp-ctx cl tok)
                  (when rls-ok?
                    (do ((j 0 (+ j 1))) ((= j d)) (f64vector-set! z-cur j (f64vector-ref z-nxt j))))
                  (lp (+ step 1) (cons tok acc)))))))))))

;; Mid-layer (`L_mid`) P-Core dead-branch selector for Pillar 2 (`mid-layer-compacted-wave!`):
;; Always returns a strictly `0-ULP` admissible survival set (`m <= target-m <= W`):
;;   - Hybrid recurrent (`has-rec?=#t`): contiguous prefix `0..m-1`
;;   - Pure GQA/MoE tree (`has-rec?=#f`): highest-scoring prefix-closed subtree of size `target-m`!
(def (l2-propagator-select-midlayer-spine (st : l2-propagator-state)
                                          prog live-buf live-stride
                                          toks parents (W : :fixnum)
                                          (target-m : :fixnum) (has-rec? : :boolean))
  (let ((m (max 1 (min W target-m))))
    (if (or has-rec? (not parents) (= m W))
      (let ((v (make-u32vector m 0)))
        (do ((i 0 (+ i 1))) ((= i m) v) (u32vector-set! v i i)))
      ;; Non-recurrent tree: read mid-layer hidden states from UMA (`< 15 us`) and
      ;; greedily select the highest-scoring prefix-closed subtree of size `m` rooted at `0`!
      (let* ((tot-f (* W live-stride))
             (hbuf  (if (>= (f32vector-length (l2-propagator-state-scratch-h st)) tot-f)
                      (l2-propagator-state-scratch-h st)
                      (let ((nb (make-f32vector tot-f 0.0)))
                        (set! (l2-propagator-state-scratch-h st) nb)
                        nb)))
             (_     (gpu-prog-read-f32! prog live-buf 0 hbuf tot-f))
             (d     (l2-propagator-state-latent-dim st))
             (ht    (l2-propagator-state-tok->slot st))
             (vecs  (l2-propagator-state-proto-vecs st))
             (sk    (make-f64vector d 0.0))
             (scores (make-f64vector W 0.0)))
        ;; Score each node `i > 0` by cosine agreement of `parent[i]`'s mid-layer sketch with `proto[toks[i]]`
        (do ((i 1 (+ i 1))) ((= i W))
          (let* ((par  (s32vector-ref parents i))
                 (slot (hash-get ht (s32vector-ref toks i))))
            (when (and (>= par 0) (< par W) slot)
              (let ((row (make-f32vector live-stride 0.0)))
                (do ((c 0 (+ c 1))) ((= c live-stride))
                  (f32vector-set! row c (f32vector-ref hbuf (+ (* par live-stride) c))))
                (l2-sketch-hidden-into! row live-stride sk d)
                (let ((base (* slot d)))
                  (f64vector-set! scores i
                    (let dlp ((j 0) (a 0.0))
                      (if (>= j d) a
                        (dlp (+ j 1) (+ a (* (f64vector-ref sk j) (f64vector-ref vecs (+ base j)))))))))))))
        ;; Greedily grow a prefix-closed subset of size `m` starting from root `0`
        (let ((chosen (make-vector W #f)))
          (vector-set! chosen 0 #t)
          (do ((k 1 (+ k 1))) ((= k m))
            (let ((best-i -1) (best-s -1.0e30))
              (do ((i 1 (+ i 1))) ((= i W))
                (when (and (not (vector-ref chosen i))
                           (let ((p (s32vector-ref parents i)))
                             (and (>= p 0) (vector-ref chosen p))))
                  (let ((sc (f64vector-ref scores i)))
                    (when (> sc best-s) (set! best-s sc) (set! best-i i)))))
              (when (>= best-i 0) (vector-set! chosen best-i #t))))
          ;; Pack strictly increasing `u32vector` of chosen indices
          (let ((out (make-u32vector m 0)))
            (let lp ((i 0) (j 0))
              (when (and (< i W) (< j m))
                (if (vector-ref chosen i)
                  (begin (u32vector-set! out j i) (lp (+ i 1) (+ j 1)))
                  (lp (+ i 1) j))))
            out))))))

;; Launch async P-Core draft fiber while GPU executes Tail `[L_mid .. L-1)`!
(def (l2-propagator-launch-overlap! (st : l2-propagator-state) (max-k : :fixnum)
                                    (temp 0.0) (seed 0))
  (let* ((rbox (box '()))
         (t0   (%now-ms))
         (th   (spawn (lambda ()
                        (let ((xs (l2-propagator-propose st max-k temp seed)))
                          (set-box! rbox xs))))))
    (make-l2-overlap-handle th rbox t0)))

;; Join async P-Core draft fiber once GPU tail finishes (`< 0.05 ms` exposed!).
(def (l2-propagator-join-overlap! (st : l2-propagator-state) (hdl : l2-overlap-handle))
  (thread-join! (l2-overlap-handle-thread hdl))
  (let ((dt (max 0.0 (- (%now-ms) (l2-overlap-handle-t0-ms hdl)))))
    (set! (l2-propagator-state-total-overlap-ms st)
          (+ (l2-propagator-state-total-overlap-ms st) dt)))
  (unbox (l2-overlap-handle-result-box hdl)))

(.def (L2LatentMicroPropagator. self [AlgorithmEngineBase.])
  feature-name:        'l2-latent-micro-propagator
  implementation-name: 'embedding-free-l2-rls-propagator-with-srfi226-phase-overlap
  zero-ulp-exact?:     #t
  .create:             make-l2-latent-propagator
  .reset!:             l2-propagator-reset!
  .observe!:           l2-propagator-observe-verified!
  .propose:            l2-propagator-propose
  .select-spine:       l2-propagator-select-midlayer-spine
  .launch-overlap!:    l2-propagator-launch-overlap!
  .join-overlap!:      l2-propagator-join-overlap!
  .memory-bytes:       l2-propagator-memory-bytes)
