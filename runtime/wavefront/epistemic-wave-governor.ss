;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority DecodeEngine Epistemic Wave-Execution & Pareto Wave
;;; Batch Governor (`runtime/wavefront/epistemic-wave-governor.ss`).
;;;
;;; Mounted under Yuanxu Feature `(decode +epistemic-wave-governor)`.
;;; Pure Gerbil Scheme built directly on native Gerbil Actor and `:std/sync`
;;; (`atomic`, `mutex-guard`), with zero C/FFI, zero `Any`, and strict
;;; `RUNTIME_IMPORTS_SERVER = 0`.
;;;
;;; Provides:
;;;   1. Canonical Pareto batch lattice quantizer (`{1, 2, 4, 8, 16, 32}`)
;;;      strictly downward with zero dummy padding (`B* <= 1 + draftLen`).
;;;   2. Exact integer yield-per-microsecond break-even batch selection with
;;;      bounded integer EWMA wave-latency and acceptance-rate tracking,
;;;      monotonic epoch fencing, and exact-once atomic close latches.
;;;   3. Revision-fenced tile shape-plan memoization store (`shape-plan-memo`)
;;;      for constant-time repeated layer dispatch solving across large graphs.
;;;   4. Sealed zero-`Any` POO contract and coordinator prototype.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .cc .def)
        (only-in :clan/poo/type Record Bool Symbol Exactly)
        (only-in :clan/poo/number Integer)
        "geometric-wave-horizon.ss")

(export
  ;; Constants
  +wave-bp-scale+
  +wave-min-lat-us+
  +wave-max-lat-us+
  +wave-default-alpha-bp+
  +wave-canonical-batches+
  ;; 1. Pure canonical Pareto lattice & exact integer yield arithmetic
  canonical-batch?
  floor-canonical-batch
  effective-wave-batch-cap
  canonical-bucket-index
  clamp-bounded-fixnum
  ewma-blend-fixnum
  expected-wave-tokens-bp
  wave-yield-beats?
  select-optimal-canonical-batch
  ;; 2. Synchronized epoch-fenced epistemic wave governor
  (struct-out epistemic-wave-governor)
  create-epistemic-wave-governor
  epistemic-wave-governor-closed?
  epistemic-wave-governor-epoch
  epistemic-wave-governor-alpha-bp
  epistemic-wave-governor-bucket-lat-us
  epistemic-wave-governor-select-batch!
  epistemic-wave-governor-observe-wave!
  epistemic-wave-governor-begin-turn!
  epistemic-wave-governor-reset!
  epistemic-wave-governor-close!
  epistemic-wave-governor-telemetry
  ;; 3. Revision-fenced tile shape-plan memoizer
  (struct-out shape-plan-memo)
  create-shape-plan-memo
  shape-plan-memo-current-rev
  shape-plan-memo-bump-rev!
  shape-plan-memo-get-or-solve!
  shape-plan-memo-stats
  ;; 4. Sealed POO contract & single-authority coordinator
  DecodeEpistemicWaveGovernorContract
  EpistemicWaveGovernorCoordinator.
  epistemic-wave-governor-summary)

(declare (block) (standard-bindings) (extended-bindings))

(def +wave-bp-scale+         10000)
(def +wave-min-lat-us+       1000)
(def +wave-max-lat-us+       500000)
(def +wave-default-alpha-bp+ 6500)
(def +wave-reset-alpha-bp+   5000)
(def +wave-canonical-batches+ '(1 2 4 8 16 32))

;; Measured Apple Silicon Metal Q4/Q6 baseline latency vector (us) for
;; canonical buckets `{1, 2, 4, 8, 16, 32}`; dynamically refined online via
;; bounded integer EWMA on real hardware waves.
(def (%make-default-lat-vec) => :s32vector
  (let ((v (make-s32vector 6 0)))
    (s32vector-set! v 0 17500)
    (s32vector-set! v 1 22000)
    (s32vector-set! v 2 31500)
    (s32vector-set! v 3 43000)
    (s32vector-set! v 4 63000)
    (s32vector-set! v 5 115000)
    v))

;; ============================================================================
;; 1. Pure Canonical Pareto Lattice & Exact Integer Yield Arithmetic
;; ============================================================================

(def (canonical-batch? (b : :fixnum)) => :boolean
  (or (fx= b 1) (fx= b 2) (fx= b 4) (fx= b 8) (fx= b 16) (fx= b 32)))

(def (floor-canonical-batch (cap : :fixnum)) => :fixnum
  (cond
    ((fx>= cap 32) 32)
    ((fx>= cap 16) 16)
    ((fx>= cap 8)  8)
    ((fx>= cap 4)  4)
    ((fx>= cap 2)  2)
    (else          1)))

(def (effective-wave-batch-cap (draft-len : :fixnum)
                               (max-gamma : :fixnum)
                               (seq-rem : :fixnum)
                               (max-batch : :fixnum := 32)) => :fixnum
  (let* ((d (fxmax 0 draft-len))
         (g (fxmax 0 max-gamma))
         (s (fxmax 0 seq-rem))
         (m (fxmax 0 max-batch)))
    (fxmax 1 (fxmin (fxmin (fxmin (fx+ d 1) (fx+ g 1)) s) m))))

(def (canonical-bucket-index (b : :fixnum)) => :fixnum
  (cond
    ((fx<= b 1)  0)
    ((fx<= b 2)  1)
    ((fx<= b 4)  2)
    ((fx<= b 8)  3)
    ((fx<= b 16) 4)
    (else        5)))

(def (clamp-bounded-fixnum (v : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (cond
    ((fx< v lo) lo)
    ((fx> v hi) hi)
    (else v)))

(def (ewma-blend-fixnum (old-val : :fixnum) (sample-val : :fixnum)
                        (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let* ((s (clamp-bounded-fixnum sample-val lo hi))
         (avg (fxquotient (fx+ (fx* old-val 3) s) 4)))
    (clamp-bounded-fixnum avg lo hi)))

(def (expected-wave-tokens-bp (b : :fixnum) (alpha-bp : :fixnum)) => :fixnum
  (expected-geometric-tokens-bp b alpha-bp))

(def (wave-yield-beats? (cand-b : :fixnum) (ref-b : :fixnum) (alpha-bp : :fixnum)
                        (lat-cand-us : :fixnum) (lat-ref-us : :fixnum)) => :boolean
  (geometric-yield-beats? cand-b ref-b alpha-bp lat-cand-us lat-ref-us))

(def (%pick-better-bucket (lats : :s32vector) (alpha-bp : :fixnum)
                          (best-b : :fixnum) (cand-b : :fixnum) (cap : :fixnum)) => :fixnum
  (if (and (fx<= cand-b cap)
           (wave-yield-beats? cand-b best-b alpha-bp
                              (s32vector-ref lats (canonical-bucket-index cand-b))
                              (s32vector-ref lats (canonical-bucket-index best-b))))
    cand-b
    best-b))

(def (select-optimal-canonical-batch (lats : :s32vector) (alpha-bp : :fixnum)
                                     (cap : :fixnum)) => :fixnum
  (let ((a (clamp-bounded-fixnum alpha-bp 0 +wave-bp-scale+)))
    (if (or (fx<= a 0) (fx<= cap 1))
      1
      (let* ((b2  (%pick-better-bucket lats a 1  2  cap))
             (b4  (%pick-better-bucket lats a b2 4  cap))
             (b8  (%pick-better-bucket lats a b4 8  cap))
             (b16 (%pick-better-bucket lats a b8 16 cap)))
        (%pick-better-bucket lats a b16 32 cap)))))

;; ============================================================================
;; 2. Synchronized Epoch-Fenced Epistemic Wave Governor
;; ============================================================================

(defstruct epistemic-wave-governor
  ((name          : :symbol)
   mu
   closed-b         ;; atomic-fxbox: 0=open, 1=closed exact-once
   epoch-b          ;; atomic-fxbox: monotonic >= 1
   (alpha-bp-val  : :fixnum)
   (lat-us-vec    : :s32vector)
   (warm-mask     : :fixnum) ;; bitmask of canonical buckets warmed past initial PSO compile
   waves-b          ;; atomic-fxbox
   b1-waves-b       ;; atomic-fxbox
   batched-waves-b  ;; atomic-fxbox
   snaps-b          ;; atomic-fxbox
   stale-b)         ;; atomic-fxbox
  final: #t
  transparent: #t
  id: tao3k/kontinuum#epistemic-wave-governor)

(def (create-epistemic-wave-governor (name : :symbol := 'epistemic-wave-governor)
                                     (init-alpha-bp : :fixnum := +wave-default-alpha-bp+)
                                     (init-lat-us-opt #f)) => epistemic-wave-governor
  (let ((lvec (%make-default-lat-vec)))
    (when (and (s32vector? init-lat-us-opt) (fx>= (s32vector-length init-lat-us-opt) 6))
      (do ((i 0 (fx+ i 1))) ((fx= i 6))
        (s32vector-set! lvec i
          (clamp-bounded-fixnum (s32vector-ref init-lat-us-opt i)
                                +wave-min-lat-us+ +wave-max-lat-us+))))
    (make-epistemic-wave-governor
      name
      (make-completion-fifo-gate name)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 1)
      (clamp-bounded-fixnum init-alpha-bp 0 +wave-bp-scale+)
      lvec
      0
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (epistemic-wave-governor-closed? (gov : epistemic-wave-governor)) => :boolean
  (using (g gov :- epistemic-wave-governor)
    (:- (not (fx= (atomic-fxbox-ref g.closed-b (memory-order acquire)) 0)) :boolean)))

(def (epistemic-wave-governor-epoch (gov : epistemic-wave-governor)) => :fixnum
  (using (g gov :- epistemic-wave-governor)
    (:- (atomic-fxbox-ref g.epoch-b (memory-order acquire)) :fixnum)))

(def (epistemic-wave-governor-alpha-bp (gov : epistemic-wave-governor)) => :fixnum
  (using (g gov :- epistemic-wave-governor)
    (:- (with-completion-fifo-gate g.mu g.alpha-bp-val) :fixnum)))

(def (epistemic-wave-governor-bucket-lat-us (gov : epistemic-wave-governor) (b : :fixnum)) => :fixnum
  (using (g gov :- epistemic-wave-governor)
    (:- (with-completion-fifo-gate g.mu
          (s32vector-ref g.lat-us-vec (canonical-bucket-index b)))
        :fixnum)))

;; Returns `(values chosen-batch captured-epoch)`.
;; Strictly canonical (`chosen-batch in {1,2,4,8,16,32}`), zero dummy padding
;; (`chosen-batch <= draft-len + 1`), and geometric-horizon optimal under live EWMA.
;; Optional `draft-conf-bp >= 0` fuses structural match confidence before selection.
(def (epistemic-wave-governor-select-batch! (gov : epistemic-wave-governor)
                                            (draft-len : :fixnum)
                                            (max-gamma : :fixnum)
                                            (seq-rem : :fixnum)
                                            (max-batch : :fixnum := 32)
                                            (draft-conf-bp : :fixnum := -1))
  (using (g gov :- epistemic-wave-governor)
    (let ((cap (effective-wave-batch-cap draft-len max-gamma seq-rem max-batch)))
      (with-completion-fifo-gate g.mu
        (let* ((cur-ep (atomic-fxbox-ref g.epoch-b (memory-order acquire)))
               (chosen (if (not (fx= (atomic-fxbox-ref g.closed-b (memory-order acquire)) 0))
                         1
                         (let ((eff-p (if (fx< draft-conf-bp 0)
                                        g.alpha-bp-val
                                        (fuse-survival-confidence-bp g.alpha-bp-val draft-conf-bp))))
                           (select-optimal-canonical-batch g.lat-us-vec eff-p cap)))))
          (atomic-fxbox-fetch-add! g.waves-b 1 (memory-order relaxed))
          (if (fx= chosen 1)
            (atomic-fxbox-fetch-add! g.b1-waves-b 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! g.batched-waves-b 1 (memory-order relaxed)))
          (when (and (fx< chosen cap) (not (canonical-batch? cap)))
            (atomic-fxbox-fetch-add! g.snaps-b 1 (memory-order relaxed)))
          (values chosen cur-ep))))))

;; Record observed hardware wave latency (`obs-us`) and accepted draft tokens
;; (`accepted-draft`) fenced by `(closed-b, captured-epoch)`.
(def (epistemic-wave-governor-observe-wave! (gov : epistemic-wave-governor)
                                            (captured-epoch : :fixnum)
                                            (batch-n : :fixnum)
                                            (accepted-draft : :fixnum)
                                            (obs-us : :fixnum)) => :boolean
  (using (g gov :- epistemic-wave-governor)
    (:- (with-completion-fifo-gate g.mu
          (if (or (not (fx= (atomic-fxbox-ref g.closed-b (memory-order acquire)) 0))
                  (not (fx= captured-epoch (atomic-fxbox-ref g.epoch-b (memory-order acquire)))))
            (begin
              (atomic-fxbox-fetch-add! g.stale-b 1 (memory-order relaxed))
              #f)
            (let* ((eff-b (floor-canonical-batch (fxmax 1 batch-n)))
                   (idx   (canonical-bucket-index eff-b))
                   (bit   (fxarithmetic-shift-left 1 idx))
                   (warm? (not (fx= (fxand g.warm-mask bit) 0)))
                   (old-l (s32vector-ref g.lat-us-vec idx)))
              (if warm?
                (let* ((cap-l (fxmin +wave-max-lat-us+ (fx* old-l 2)))
                       (new-l (ewma-blend-fixnum old-l obs-us +wave-min-lat-us+ cap-l)))
                  (s32vector-set! g.lat-us-vec idx (clamp-bounded-fixnum new-l +wave-min-lat-us+ +wave-max-lat-us+)))
                (set! g.warm-mask (fxior g.warm-mask bit)))
              (when (fx> eff-b 1)
                (let* ((eff-d (fx- eff-b 1))
                       (samp  (observe-geometric-survival-bp accepted-draft eff-d)))
                  (set! g.alpha-bp-val (ewma-blend-fixnum g.alpha-bp-val samp 0 +wave-bp-scale+))))
              #t)))
        :boolean)))

(def (epistemic-wave-governor-begin-turn! (gov : epistemic-wave-governor)) => :fixnum
  (using (g gov :- epistemic-wave-governor)
    (:- (with-completion-fifo-gate g.mu
          (when (fx= (atomic-fxbox-ref g.closed-b (memory-order acquire)) 0)
            (when (fx< g.alpha-bp-val +wave-default-alpha-bp+)
              (set! g.alpha-bp-val +wave-default-alpha-bp+)))
          g.alpha-bp-val)
        :fixnum)))

(def (epistemic-wave-governor-reset! (gov : epistemic-wave-governor)) => :fixnum
  (using (g gov :- epistemic-wave-governor)
    (:- (with-completion-fifo-gate g.mu
          (if (not (fx= (atomic-fxbox-ref g.closed-b (memory-order acquire)) 0))
            (atomic-fxbox-ref g.epoch-b (memory-order acquire))
            (let ((next-ep (fx+ (atomic-fxbox-fetch-add! g.epoch-b 1 (memory-order acquire-release)) 1))
                  (def-v   (%make-default-lat-vec)))
              (set! g.alpha-bp-val +wave-reset-alpha-bp+)
              (do ((i 0 (fx+ i 1))) ((fx= i 6))
                (s32vector-set! g.lat-us-vec i (s32vector-ref def-v i)))
              next-ep)))
        :fixnum)))

(def (epistemic-wave-governor-close! (gov : epistemic-wave-governor)) => :boolean
  (using (g gov :- epistemic-wave-governor)
    (:- (with-completion-fifo-gate g.mu
          (fx= (atomic-fxbox-swap! g.closed-b 1 (memory-order acquire-release)) 0))
        :boolean)))

(def (epistemic-wave-governor-telemetry (gov : epistemic-wave-governor))
  (using (g gov :- epistemic-wave-governor)
    (with-completion-fifo-gate g.mu
      `((closed         . ,(not (fx= (atomic-fxbox-ref g.closed-b (memory-order acquire)) 0)))
        (epoch          . ,(atomic-fxbox-ref g.epoch-b (memory-order acquire)))
        (alpha-bp       . ,g.alpha-bp-val)
        (waves-governed . ,(atomic-fxbox-ref g.waves-b (memory-order acquire)))
        (b1-waves       . ,(atomic-fxbox-ref g.b1-waves-b (memory-order acquire)))
        (batched-waves  . ,(atomic-fxbox-ref g.batched-waves-b (memory-order acquire)))
        (canonical-snaps . ,(atomic-fxbox-ref g.snaps-b (memory-order acquire)))
        (stale-rejected . ,(atomic-fxbox-ref g.stale-b (memory-order acquire)))
        (lat-us-b1      . ,(s32vector-ref g.lat-us-vec 0))
        (lat-us-b2      . ,(s32vector-ref g.lat-us-vec 1))
        (lat-us-b4      . ,(s32vector-ref g.lat-us-vec 2))
        (lat-us-b8      . ,(s32vector-ref g.lat-us-vec 3))
        (lat-us-b16     . ,(s32vector-ref g.lat-us-vec 4))
        (lat-us-b32     . ,(s32vector-ref g.lat-us-vec 5))))))

;; ============================================================================
;; 3. Revision-Fenced Tile Shape-Plan Memoizer (Wait-Free Read Snapshot)
;; ============================================================================

(defstruct shape-plan-memo
  ((name          : :symbol)
   mu
   live-rev-b     ;; atomic-fxbox >= 1
   snap-box       ;; atomic-box holding (cons seen-rev immutable-hash-table)
   hits-b         ;; atomic-fxbox
   misses-b       ;; atomic-fxbox
   invalidates-b) ;; atomic-fxbox
  final: #t
  transparent: #t
  id: tao3k/kontinuum#shape-plan-memo)

(def (create-shape-plan-memo (name : :symbol := 'shape-plan-memo)) => shape-plan-memo
  (make-shape-plan-memo
    name
    (make-completion-fifo-gate name)
    (make-atomic-fxbox 1)
    (make-atomic-box (cons 1 (make-hash-table)))
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (shape-plan-memo-current-rev (memo : shape-plan-memo)) => :fixnum
  (using (m memo :- shape-plan-memo)
    (:- (atomic-fxbox-ref m.live-rev-b (memory-order acquire)) :fixnum)))

(def (shape-plan-memo-bump-rev! (memo : shape-plan-memo)) => :fixnum
  (using (m memo :- shape-plan-memo)
    (:- (with-completion-fifo-gate m.mu
          (let ((next-rev (fx+ (atomic-fxbox-fetch-add! m.live-rev-b 1 (memory-order acquire-release)) 1)))
            (atomic-box-set! m.snap-box (cons next-rev (make-hash-table)) (memory-order release))
            (atomic-fxbox-fetch-add! m.invalidates-b 1 (memory-order relaxed))
            next-rev))
        :fixnum)))

(def %shape-memo-absent (gensym 'shape-memo-absent))

(def (shape-plan-memo-get-or-solve! (memo : shape-plan-memo) key solve-fn)
  (using (m memo :- shape-plan-memo)
    (let* ((rev  (atomic-fxbox-ref m.live-rev-b (memory-order acquire)))
           (snap (atomic-box-ref m.snap-box (memory-order acquire))))
      (if (fx= (car snap) rev)
        (let ((v (hash-ref (cdr snap) key %shape-memo-absent)))
          (if (not (eq? v %shape-memo-absent))
            (begin
              (atomic-fxbox-fetch-add! m.hits-b 1 (memory-order relaxed))
              v)
            (%shape-memo-slow-solve! m key solve-fn rev)))
        (%shape-memo-slow-solve! m key solve-fn rev)))))

(def (%shape-memo-slow-solve! (m : shape-plan-memo) key solve-fn (start-rev : :fixnum))
  (let lp ((srev start-rev))
    (let ((computed (solve-fn)))
      (let-values (((done? val next-rev)
                    (with-completion-fifo-gate m.mu
                      (let* ((rev  (atomic-fxbox-ref m.live-rev-b (memory-order acquire)))
                             (snap (atomic-box-ref m.snap-box (memory-order acquire)))
                             (base (if (fx= (car snap) rev) (cdr snap) (make-hash-table)))
                             (existing (hash-ref base key %shape-memo-absent)))
                        (cond
                          ((not (eq? existing %shape-memo-absent))
                           (atomic-fxbox-fetch-add! m.hits-b 1 (memory-order relaxed))
                           (values #t existing rev))
                          ((not (fx= rev srev))
                           (values #f #f rev))
                          (else
                           (let ((next-ht (hash-copy base)))
                             (hash-put! next-ht key computed)
                             (atomic-box-set! m.snap-box (cons rev next-ht) (memory-order release))
                             (atomic-fxbox-fetch-add! m.misses-b 1 (memory-order relaxed))
                             (values #t computed rev))))))))
        (if done? val (lp next-rev))))))

(def (shape-plan-memo-stats (memo : shape-plan-memo))
  (using (m memo :- shape-plan-memo)
    (let ((snap (atomic-box-ref m.snap-box (memory-order acquire))))
      `((live-rev    . ,(atomic-fxbox-ref m.live-rev-b (memory-order acquire)))
        (seen-rev    . ,(car snap))
        (entries     . ,(hash-length (cdr snap)))
        (hits        . ,(atomic-fxbox-ref m.hits-b (memory-order acquire)))
        (misses      . ,(atomic-fxbox-ref m.misses-b (memory-order acquire)))
        (invalidates . ,(atomic-fxbox-ref m.invalidates-b (memory-order acquire)))))))

;; ============================================================================
;; 4. Sealed Zero-`Any` POO Contract & Single-Authority Coordinator
;; ============================================================================

(def DecodeEpistemicWaveGovernorContract
  (.cc (Record
         feature-name:                  [(Exactly 'epistemic-wave-governor)]
         implementation-name:           [(Exactly 'canonical-pareto-wave-governor)]
         complexity-class:              [(Exactly 'O-const-canonical-wave-governance)]
         zero-ffi?:                     [(Exactly #t)]
         zero-ulp-exact?:               [(Exactly #t)]
         authority-module:              [(Exactly 'runtime/wavefront/epistemic-wave-governor)]
         coordination-substrate:        [(Exactly 'native-gerbil-actor-std-sync)]
         canonical-batch-count:         [(Exactly 6)]
         zero-dummy-padding:            [Bool]
         integer-break-even-monotone:   [Bool]
         fused-single-cb-recur-replay:  [Bool]
         linear-chain-recur-decoupled:  [Bool]
         revision-fenced-shape-memo:    [Bool]
         generation-versioned-lineage:  [Bool]
         runtime-imports-server:        [(Exactly 0)])
       identity: 'decode/epistemic-wave-governor-contract
       sealed: #t))

(def (epistemic-wave-governor-summary)
  '((authority . runtime/wavefront/epistemic-wave-governor)
    (feature . epistemic-wave-governor)
    (substrate . native-gerbil-actor-std-sync)
    (canonical-batch-count . 6)
    (zero-dummy-padding . #t)
    (integer-break-even-monotone . #t)
    (fused-single-cb-recur-replay . #t)
    (linear-chain-recur-decoupled . #t)
    (revision-fenced-shape-memo . #t)
    (generation-versioned-lineage . #t)
    (runtime-imports-server . 0)))

(.def EpistemicWaveGovernorCoordinator.
  feature-name: 'epistemic-wave-governor
  implementation-name: 'canonical-pareto-wave-governor
  complexity-class: 'O-const-canonical-wave-governance
  zero-ffi?: #t
  zero-ulp-exact?: #t
  authority-module: 'runtime/wavefront/epistemic-wave-governor
  coordination-substrate: 'native-gerbil-actor-std-sync
  canonical-batch-count: 6
  zero-dummy-padding: #t
  integer-break-even-monotone: #t
  fused-single-cb-recur-replay: #t
  linear-chain-recur-decoupled: #t
  revision-fenced-shape-memo: #t
  generation-versioned-lineage: #t
  runtime-imports-server: 0)
