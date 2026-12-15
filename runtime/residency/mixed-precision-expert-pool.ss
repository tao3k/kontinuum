;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Mixed-Precision MoE Expert Residency Pool & Phase-Decoupled
;;; Co-Activation Lookahead Engine (`runtime/residency/mixed-precision-expert-pool.ss`,
;;; `REQ-DELC-32`).
;;;
;;; Synthesizes four frontier low-memory MoE mechanisms natively on `:clan/poo`,
;;; C4 precedence (`expert-mixin.ss`), `Q2_0_EMMU` (`lowbit-emmu-slab-codec.ss`),
;;; and EoRA low-rank residual recovery (`quantized-delta-strata.ss`):
;;;   1. HOBBIT 4-Tier Precision Lattice (`'q4-hot`, `'q2-eora`, `'q2-warm`,
;;;      `'exfold-zero`, `'cold-nvme`): breaks binary full-Q4 vs. cold-NVMe
;;;      residency so warm-tail experts demote in-place (`18 B -> 10 B / 32`,
;;;      1.80x capacity!) with ZERO NVMe stall, while low-importance misses
;;;      load compact `Q2_0_EMMU` directly.
;;;   2. EoRA Low-Rank Residual Admissibility: strictly enforces
;;;      `q2_bytes + eora_bytes < q4_bytes` so compressed+recovered experts
;;;      NEVER cause memory bloat inversion, and NEVER demotes or evicts
;;;      C4-floor (`rank == 0`) or GPU-pinned (`pins > 0`) experts.
;;;   3. DuoServe-MoE / LLM-in-a-Flash Phase Disparity:
;;;      - `'prefill`: coalesces cold expert reads into contiguous
;;;        `(shard-idx, offset)` extent runs and enforces a bounded sliding
;;;        layer window (`<= max-prefill-layers`) with immediate post-layer
;;;        release so dense prefill bursts never breach the 5 GiB floor.
;;;      - `'decode`: online cross-layer co-activation affinity `(L, e) -> (L+1, e')`
;;;        drives budget-capped lookahead prefetch inside remaining free headroom.
;;;   4. Closed-Loop Anti-Thrash Hysteresis: integer-bps EMA of
;;;      speculative prefetch precision dynamically contracts lookahead horizon
;;;      (`delta: 3 -> 2 -> 1 -> 0`) whenever hit precision drops `< 4000 bps`
;;;      or `host-pressure >= 1`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO server imports (`RUNTIME_IMPORTS_SERVER=0`),
;;; ZERO raw unguarded mutexes (`:std/sync/mutex-guard` + SRFI-230 atomic latch).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .o .mix .call)
        :tao3k/kontinuum/runtime/residency/lowbit-emmu-slab-codec
        :tao3k/kontinuum/std/lease/moe-exfold-tripath)

(export +expert-tier-cold+
        +expert-tier-q2-warm+
        +expert-tier-q2-eora+
        +expert-tier-q4-hot+
        expert-tier-bytes
        eora-compressed-admissible?
        coalesce-cold-extent-bundles
        MixedPrecisionExpertPoolProto.
        make-mixed-precision-expert-pool)

(def +expert-tier-cold+    'cold-nvme)
(def +expert-tier-q2-warm+ 'q2-warm)
(def +expert-tier-q2-eora+ 'q2-eora)
(def +expert-tier-q4-hot+  'q4-hot)

;; Exact integer byte footprint of an expert at `tier`, given `(q4-bytes q2-bytes eora-bytes)`.
(def (expert-tier-bytes (tier : :symbol)
                        (q4-bytes : :integer)
                        (q2-bytes : :integer)
                        (eora-bytes : :integer := 0))
  => :integer
  (cond
   ((eq? tier +expert-tier-q4-hot+)  (max 0 q4-bytes))
   ((eq? tier +expert-tier-q2-eora+) (+ (max 0 q2-bytes) (max 0 eora-bytes)))
   ((eq? tier +expert-tier-q2-warm+) (max 0 q2-bytes))
   (else 0)))

;; Strict EoRA low-rank recovery admissibility gate.
;; Guarantees `0 < q2_bytes < q2_bytes + eora_bytes < q4_bytes` (strict memory saving).
(def (eora-compressed-admissible? (q4-bytes : :integer)
                                  (q2-bytes : :integer)
                                  (eora-bytes : :integer))
  => :boolean
  (and (> q4-bytes 0)
       (> q2-bytes 0)
       (> eora-bytes 0)
       (< (+ q2-bytes eora-bytes) q4-bytes)))

;; LLM-in-a-Flash / DuoServe-MoE sequential NVMe extent coalescer:
;; `extents` is a list of `(list layer expert shard-idx offset len)`.
;; Sorts by `(shard-idx, offset)` and merges adjacent/gap-bounded runs within
;; `max-gap-bytes` so cold prefill reads issue sequential contiguous I/O.
(def (%sort-by xs less?)
  (let lp ((rem xs) (acc '()))
    (if (null? rem)
      acc
      (lp (cdr rem)
          (let ins ((x (car rem)) (s acc))
            (if (or (null? s) (less? x (car s)))
              (cons x s)
              (cons (car s) (ins x (cdr s)))))))))

(def (coalesce-cold-extent-bundles (extents : :list)
                                   max-gap-bytes: (max-gap 65536))
  => :list
  (let* ((gap   (max 0 max-gap))
         (valid (filter (lambda (x)
                          (and (list? x) (>= (length x) 5)
                               (integer? (list-ref x 2)) (>= (list-ref x 2) 0)
                               (integer? (list-ref x 3)) (>= (list-ref x 3) 0)
                               (integer? (list-ref x 4)) (> (list-ref x 4) 0)))
                        extents))
         (sorted (%sort-by valid
                           (lambda (a b)
                             (let ((sa (list-ref a 2)) (sb (list-ref b 2)))
                               (if (= sa sb)
                                 (< (list-ref a 3) (list-ref b 3))
                                 (< sa sb)))))))
    (let lp ((xs sorted) (cur-sh -1) (cur-off 0) (cur-end 0) (cur-items '()) (out '()))
      (if (null? xs)
        (reverse (if (null? cur-items)
                   out
                   (cons (hash ("shard_idx" cur-sh)
                               ("start_offset" cur-off)
                               ("span_bytes" (- cur-end cur-off))
                               ("items" (reverse cur-items)))
                         out)))
        (let* ((e   (car xs))
               (sh  (list-ref e 2))
               (off (list-ref e 3))
               (len (list-ref e 4))
               (end (+ off len)))
          (cond
           ((null? cur-items)
            (lp (cdr xs) sh off end (list (list (list-ref e 0) (list-ref e 1) off len)) out))
           ((and (= sh cur-sh) (<= off (+ cur-end gap)))
            (lp (cdr xs) cur-sh cur-off (max cur-end end)
                (cons (list (list-ref e 0) (list-ref e 1) off len) cur-items)
                out))
           (else
            (lp (cdr xs) sh off end
                (list (list (list-ref e 0) (list-ref e 1) off len))
                (cons (hash ("shard_idx" cur-sh)
                            ("start_offset" cur-off)
                            ("span_bytes" (- cur-end cur-off))
                            ("items" (reverse cur-items)))
                      out)))))))))

;; Internal mutable slot record for `(layer . expert)`:
;; `#(layer expert tier c4-rank pins hits last-epoch prefetched?)`
(def (%mk-slot l e tier rank ep pref?)
  (vector l e tier rank 0 0 ep pref?))

(def (%slot-layer s)      (vector-ref s 0))
(def (%slot-expert s)     (vector-ref s 1))
(def (%slot-tier s)       (vector-ref s 2))
(def (%slot-tier-set! s v) (vector-set! s 2 v))
(def (%slot-rank s)       (vector-ref s 3))
(def (%slot-rank-set! s v) (vector-set! s 3 v))
(def (%slot-pins s)       (vector-ref s 4))
(def (%slot-pins-set! s v) (vector-set! s 4 v))
(def (%slot-hits s)       (vector-ref s 5))
(def (%slot-hits-set! s v) (vector-set! s 5 v))
(def (%slot-epoch s)      (vector-ref s 6))
(def (%slot-epoch-set! s v) (vector-set! s 6 v))
(def (%slot-pref? s)      (vector-ref s 7))
(def (%slot-pref-set! s v) (vector-set! s 7 v))

(def MixedPrecisionExpertPoolProto.
  (.o (:: @ [])
      n-layers: 0
      n-experts: 0
      q4-bytes: 0
      q2-bytes: 0
      eora-bytes: 0))

;; Construct a synchronized mixed-precision expert pool governed by exact
;; byte conservation (`used_bytes <= budget_bytes`), C4 precedence demotion-before-eviction,
;; phase-decoupled prefill layer-windowing, and anti-thrash co-activation lookahead.
(def (make-mixed-precision-expert-pool
       (nl : :fixnum)
       (ne : :fixnum)
       (q4b : :integer)
       (budget-bytes : :integer)
       q2-bytes: (q2-in #f)
       eora-bytes: (eora-in #f)
       hi-gate-bps: (hi-gate 4500)
       eora-gate-bps: (eora-gate 2500)
       max-prefill-layers: (max-pf-layers 2)
       max-horizon: (max-h 3)
       anti-thrash-min-bps: (thrash-min 4000))
  (let* ((q2b   (or q2-in (max 1 (quotient (* q4b +emmu-q2-0-block-bytes+) +emmu-q4-0-block-bytes+))))
         (eorab (or eora-in (max 1 (quotient (- q4b q2b) 3)))))
    (unless (and (fx> nl 0) (fx> ne 0) (> q4b 0) (> q2b 0)
                 (< q2b q4b) (>= budget-bytes 0)
                 (eora-compressed-admissible? q4b q2b eorab))
      (error "make-mixed-precision-expert-pool: invalid dimensions or non-shrinking Q2+EoRA bytes"
             nl ne q4b q2b eorab budget-bytes))
    (let ((mu              (make-completion-fifo-gate 'mixed-precision-expert-pool))
          (closed-b        (make-atomic-fxbox 0))
          (budget-b        (make-atomic-box budget-bytes))
          (floor-bytes-b   (make-atomic-box 0))
          (q4-dyn-bytes-b  (make-atomic-box 0))
          (q2-eora-bytes-b (make-atomic-box 0))
          (q2-warm-bytes-b (make-atomic-box 0))
          (prefetch-b      (make-atomic-box 0))
          (epoch-b         (make-atomic-box 1))
          (pressure-b      (make-atomic-box 0))
          (phase-b         (make-atomic-box 'decode))
          ;; Anti-thrash closed-loop state (EMA starts optimistic at 8000 bps).
          (horizon-b       (make-atomic-box (max 0 (min 3 max-h))))
          (hit-ema-b       (make-atomic-box 8000))
          (pref-issued-b   (make-atomic-box 0))
          (pref-hits-b     (make-atomic-box 0))
          (pref-wasted-b   (make-atomic-box 0))
          (demotions-b     (make-atomic-box 0))
          (evictions-b     (make-atomic-box 0))
          (q2-loads-b      (make-atomic-box 0))
          (q2-eora-loads-b (make-atomic-box 0))
          (q4-loads-b      (make-atomic-box 0))
          (exfold-hits-b   (make-atomic-box 0))
          (slots-ht        (make-hash-table))      ;; `(l . e)` -> slot vec
          (prefill-layers  (make-hash-table-eq))   ;; active prefill layers -> #t
          (coact-ht        (make-hash-table))      ;; `(l . src-e)` -> hash(`dst-e` -> count)
          (eff-pf-cap      (max 1 max-pf-layers))
          (eff-hi-gate     (max 0 (min 10000 hi-gate)))
          (eff-eora-gate   (max 0 (min 10000 eora-gate)))
          (eff-thrash-min  (max 0 (min 10000 thrash-min)))
          (eff-max-h       (max 0 (min 3 max-h))))
      (letrec
        ((closed?
           (lambda ()
             (fx= (atomic-fxbox-ref closed-b (memory-order acquire)) 1)))
         (total-used
           (lambda ()
             (+ (atomic-box-ref floor-bytes-b)
                (atomic-box-ref q4-dyn-bytes-b)
                (atomic-box-ref q2-eora-bytes-b)
                (atomic-box-ref q2-warm-bytes-b))))
         (free-bytes
           (lambda ()
             (max 0 (- (atomic-box-ref budget-b) (total-used)))))
         (valid-coord?
           (lambda (l e)
             (and (fixnum? l) (fx>= l 0) (fx< l nl)
                  (fixnum? e) (fx>= e 0) (fx< e ne))))
         (adjust-tier-bytes!
           (lambda (rank old-tier new-tier)
             (let ((ob (expert-tier-bytes old-tier q4b q2b eorab))
                   (nb (expert-tier-bytes new-tier q4b q2b eorab)))
               (when (> ob 0)
                 (cond
                  ((= rank 0) (atomic-box-set! floor-bytes-b (max 0 (- (atomic-box-ref floor-bytes-b) ob))))
                  ((eq? old-tier +expert-tier-q4-hot+)  (atomic-box-set! q4-dyn-bytes-b (max 0 (- (atomic-box-ref q4-dyn-bytes-b) ob))))
                  ((eq? old-tier +expert-tier-q2-eora+) (atomic-box-set! q2-eora-bytes-b (max 0 (- (atomic-box-ref q2-eora-bytes-b) ob))))
                  ((eq? old-tier +expert-tier-q2-warm+) (atomic-box-set! q2-warm-bytes-b (max 0 (- (atomic-box-ref q2-warm-bytes-b) ob))))))
               (when (> nb 0)
                 (cond
                  ((= rank 0) (atomic-box-set! floor-bytes-b (+ (atomic-box-ref floor-bytes-b) nb)))
                  ((eq? new-tier +expert-tier-q4-hot+)  (atomic-box-set! q4-dyn-bytes-b (+ (atomic-box-ref q4-dyn-bytes-b) nb)))
                  ((eq? new-tier +expert-tier-q2-eora+) (atomic-box-set! q2-eora-bytes-b (+ (atomic-box-ref q2-eora-bytes-b) nb)))
                  ((eq? new-tier +expert-tier-q2-warm+) (atomic-box-set! q2-warm-bytes-b (+ (atomic-box-ref q2-warm-bytes-b) nb))))))))
         ;; Pick C4-weakest unpinned dynamic (`rank > 0`, `pins == 0`) slot matching `pred`.
         (pick-weakest-unpinned
           (lambda (pred skip-key)
             (let ((best-k #f) (best-s #f))
               (hash-for-each
                 (lambda (k s)
                   (when (and (not (equal? k skip-key))
                              (> (%slot-rank s) 0)
                              (= (%slot-pins s) 0)
                              (pred s))
                     (when (or (not best-s)
                               (> (%slot-rank s) (%slot-rank best-s))
                               (and (= (%slot-rank s) (%slot-rank best-s))
                                    (< (%slot-hits s) (%slot-hits best-s))))
                       (set! best-k k)
                       (set! best-s s))))
                 slots-ht)
               (values best-k best-s))))
         ;; Reclaim at least `need-bytes` via 2-stage C4 precedence:
         ;;   Stage A: In-place demote unpinned `q4-hot` / `q2-eora` -> `q2-warm`
         ;;            (keeps 100% resident hit coverage while freeing 44.4% bytes!).
         ;;   Stage B: Only if still short, evict unpinned `q2-warm` -> `cold-nvme`.
         ;; Strictly NEVER touches `rank == 0` floor anchors or `pins > 0` slots!
         (reclaim-for-budget!
           (lambda (need-bytes skip-key)
             (let ((freed 0))
               ;; Stage A: In-place demotion to `q2-warm`
               (let lp-a ()
                 (when (< freed need-bytes)
                   (let-values (((vk vs)
                                 (pick-weakest-unpinned
                                   (lambda (s)
                                     (or (eq? (%slot-tier s) +expert-tier-q4-hot+)
                                         (eq? (%slot-tier s) +expert-tier-q2-eora+)))
                                   skip-key)))
                     (when vs
                       (let* ((old-t (%slot-tier vs))
                              (saved (- (expert-tier-bytes old-t q4b q2b eorab) q2b)))
                         (when (> saved 0)
                           (adjust-tier-bytes! (%slot-rank vs) old-t +expert-tier-q2-warm+)
                           (%slot-tier-set! vs +expert-tier-q2-warm+)
                           (atomic-box-set! demotions-b (+ (atomic-box-ref demotions-b) 1))
                           (set! freed (+ freed saved))
                           (lp-a)))))))
               ;; Stage B: Evict C4-weakest unpinned resident leaves to `cold-nvme`
               (let lp-b ()
                 (when (< freed need-bytes)
                   (let-values (((vk vs)
                                 (pick-weakest-unpinned
                                   (lambda (s) (not (eq? (%slot-tier s) +expert-tier-cold+)))
                                   skip-key)))
                     (when vs
                       (let* ((old-t (%slot-tier vs))
                              (saved (expert-tier-bytes old-t q4b q2b eorab)))
                         (adjust-tier-bytes! (%slot-rank vs) old-t +expert-tier-cold+)
                         (when (%slot-pref? vs)
                           (atomic-box-set! prefetch-b (max 0 (- (atomic-box-ref prefetch-b) saved)))
                           (atomic-box-set! pref-wasted-b (+ (atomic-box-ref pref-wasted-b) 1))
                           (update-ema! 0))
                         (hash-remove! slots-ht vk)
                         (atomic-box-set! evictions-b (+ (atomic-box-ref evictions-b) 1))
                         (set! freed (+ freed saved))
                         (lp-b))))))
               freed)))
         ;; Closed-loop anti-thrash EMA update (alpha = 25% = 1/4, pure integer bps).
         (update-ema!
           (lambda (sample-bps)
             (let* ((cur  (atomic-box-ref hit-ema-b))
                    (next (quotient (+ (* cur 3) sample-bps) 4)))
               (atomic-box-set! hit-ema-b next)
               (let ((pr (atomic-box-ref pressure-b)))
                 (cond
                  ((>= pr 1) (atomic-box-set! horizon-b 0))
                  ((< next eff-thrash-min)
                   (atomic-box-set! horizon-b (max 0 (- (atomic-box-ref horizon-b) 1))))
                  ((and (>= next (+ eff-thrash-min 2500)) (< (atomic-box-ref horizon-b) eff-max-h))
                   (atomic-box-set! horizon-b (+ (atomic-box-ref horizon-b) 1))))))))
         ;; Release oldest prefill layer when sliding prefill window exceeds `eff-pf-cap`.
         (enforce-prefill-window!
           (lambda (incoming-layer)
             (hash-put! prefill-layers incoming-layer #t)
             (let lp ()
               (when (> (hash-length prefill-layers) eff-pf-cap)
                 (let ((old-l (let lscan ((ks (hash-keys prefill-layers)) (mn #f))
                                (cond ((null? ks) mn)
                                      ((= (car ks) incoming-layer) (lscan (cdr ks) mn))
                                      ((or (not mn) (< (car ks) mn)) (lscan (cdr ks) (car ks)))
                                      (else (lscan (cdr ks) mn))))))
                   (when old-l
                     (release-layer-locked! old-l)
                     (hash-remove! prefill-layers old-l)
                     (lp)))))))
         (release-layer-locked!
           (lambda (layer)
             (let ((freed 0))
               (for-each
                 (lambda (k)
                   (let ((s (hash-get slots-ht k)))
                     (when (and s (= (%slot-layer s) layer)
                                (> (%slot-rank s) 0) (= (%slot-pins s) 0))
                       (let* ((old-t (%slot-tier s))
                              (saved (expert-tier-bytes old-t q4b q2b eorab)))
                         (adjust-tier-bytes! (%slot-rank s) old-t +expert-tier-cold+)
                         (when (%slot-pref? s)
                           (atomic-box-set! prefetch-b (max 0 (- (atomic-box-ref prefetch-b) saved))))
                         (hash-remove! slots-ht k)
                         (atomic-box-set! evictions-b (+ (atomic-box-ref evictions-b) 1))
                         (set! freed (+ freed saved))))))
                 (hash-keys slots-ht))
               freed))))
        (.mix
          (.o n-layers: nl
              n-experts: ne
              q4-bytes: q4b
              q2-bytes: q2b
              eora-bytes: eorab
              .close!:
                (lambda ()
                  (when (fx= (atomic-fxbox-swap! closed-b 1 (memory-order acquire-release)) 0)
                    (with-completion-fifo-gate mu
                      (for-each (lambda (k) (hash-remove! slots-ht k)) (hash-keys slots-ht))
                      (atomic-box-set! floor-bytes-b 0)
                      (atomic-box-set! q4-dyn-bytes-b 0)
                      (atomic-box-set! q2-eora-bytes-b 0)
                      (atomic-box-set! q2-warm-bytes-b 0)
                      (atomic-box-set! prefetch-b 0)))
                  (void))
              .set-phase!:
                (lambda (phase)
                  (with-completion-fifo-gate mu
                    (when (or (eq? phase 'prefill) (eq? phase 'decode))
                      (atomic-box-set! phase-b phase))
                    (atomic-box-ref phase-b)))
              .set-pressure!:
                (lambda (pr)
                  (with-completion-fifo-gate mu
                    (let ((p (max 0 pr)))
                      (atomic-box-set! pressure-b p)
                      (when (>= p 1) (atomic-box-set! horizon-b 0))
                      p)))
              ;; Register a C4 floor anchor (`rank == 0`, always `'q4-hot`, NEVER demoted/evicted).
              .install-floor-anchor!:
                (lambda (layer expert)
                  (with-completion-fifo-gate mu
                    (cond
                     ((closed?) 'closed)
                     ((not (valid-coord? layer expert)) 'out-of-bounds)
                     (else
                      (let* ((k (cons layer expert))
                             (cur (hash-get slots-ht k)))
                        (cond
                         ((and cur (= (%slot-rank cur) 0)) 'already-floor)
                         (else
                          (let* ((old-b (if cur (expert-tier-bytes (%slot-tier cur) q4b q2b eorab) 0))
                                 (delta (max 0 (- q4b old-b))))
                            (when (> delta (free-bytes))
                              (reclaim-for-budget! (- delta (free-bytes)) k))
                            (if (> delta (free-bytes))
                              'over-budget
                              (begin
                                (when cur
                                  (adjust-tier-bytes! (%slot-rank cur) (%slot-tier cur) +expert-tier-cold+))
                                (adjust-tier-bytes! 0 +expert-tier-cold+ +expert-tier-q4-hot+)
                                (hash-put! slots-ht k (%mk-slot layer expert +expert-tier-q4-hot+ 0 (atomic-box-ref epoch-b) #f))
                                'installed))))))))))
              ;; HOBBIT + EoRA + ExFold token-importance admission:
              ;; Decides target precision from `(protected?, gate-bps, exfold-tbl)` and
              ;; guarantees `used_bytes <= budget_bytes` via C4 demotion-before-eviction!
              .admit-expert!:
                (lambda (layer expert c4-rank gate-bps
                         protected?: (protected? #f)
                         use-eora?: (use-eora? #f)
                         exfold-tbl: (exfold-tbl #f)
                         tau-fold-bps: (tau-bps 0))
                  (with-completion-fifo-gate mu
                    (cond
                     ((closed?) (values 'closed +expert-tier-cold+ 0))
                     ((or (not (valid-coord? layer expert))
                          (not (integer? c4-rank)) (< c4-rank 1) (> c4-rank 255))
                      (values 'bad-args +expert-tier-cold+ 0))
                     (else
                      (atomic-box-set! epoch-b (+ (atomic-box-ref epoch-b) 1))
                      (when (eq? (atomic-box-ref phase-b) 'prefill)
                        (enforce-prefill-window! layer))
                      (let* ((k    (cons layer expert))
                             (cur  (hash-get slots-ht k))
                             (gbps (max 0 (min 10000 gate-bps)))
                             (pr   (atomic-box-ref pressure-b))
                             ;; Determine desired tier under HOBBIT + EoRA policy:
                             (want (cond
                                    ((or protected? (and (= pr 0) (>= gbps eff-hi-gate)))
                                     +expert-tier-q4-hot+)
                                    ((and use-eora? (>= gbps eff-eora-gate) (< pr 2))
                                     +expert-tier-q2-eora+)
                                    (else +expert-tier-q2-warm+))))
                        ;; 1. Already resident? Record hit (and validate prefetch credit!).
                        (if (and cur (not (eq? (%slot-tier cur) +expert-tier-cold+)))
                          (begin
                            (%slot-hits-set! cur (+ (%slot-hits cur) 1))
                            (%slot-epoch-set! cur (atomic-box-ref epoch-b))
                            (when (%slot-pref? cur)
                              (let ((pb (expert-tier-bytes (%slot-tier cur) q4b q2b eorab)))
                                (%slot-pref-set! cur #f)
                                (atomic-box-set! prefetch-b (max 0 (- (atomic-box-ref prefetch-b) pb)))
                                (atomic-box-set! pref-hits-b (+ (atomic-box-ref pref-hits-b) 1))
                                (update-ema! 10000)))
                            (values 'hit (%slot-tier cur) 0))
                          ;; 2. Cold miss: try zero-I/O ExFold if non-protected & table given!
                          (let ((folded?
                                  (and (not protected?) exfold-tbl (> tau-bps 0)
                                       (let lp ((cs (.call exfold-tbl .lookup-candidates layer expert)))
                                         (and (pair? cs)
                                              (let* ((dst (car (car cs)))
                                                     (ls  (caddr (car cs)))
                                                     (ds  (hash-get slots-ht (cons layer dst))))
                                                (if (and ds (>= ls 0) (< ls tau-bps)
                                                         (eq? (%slot-tier ds) +expert-tier-q4-hot+))
                                                  #t
                                                  (lp (cdr cs)))))))))
                            (if folded?
                              (begin
                                (atomic-box-set! exfold-hits-b (+ (atomic-box-ref exfold-hits-b) 1))
                                (values 'exfold-zero 'exfold-zero 0))
                              ;; 3. Load at `want` precision (degrading gracefully to `q2-warm` if tight).
                              (let* ((want-b (expert-tier-bytes want q4b q2b eorab))
                                     (_      (when (> want-b (free-bytes))
                                               (reclaim-for-budget! (- want-b (free-bytes)) k)))
                                     (final-t (cond
                                               ((<= want-b (free-bytes)) want)
                                               ((<= q2b (free-bytes)) +expert-tier-q2-warm+)
                                               (else #f))))
                                (if (not final-t)
                                  (values 'over-budget +expert-tier-cold+ 0)
                                  (let ((io-b (expert-tier-bytes final-t q4b q2b eorab)))
                                    (adjust-tier-bytes! c4-rank +expert-tier-cold+ final-t)
                                    (hash-put! slots-ht k (%mk-slot layer expert final-t c4-rank (atomic-box-ref epoch-b) #f))
                                    (cond
                                     ((eq? final-t +expert-tier-q4-hot+)  (atomic-box-set! q4-loads-b (+ (atomic-box-ref q4-loads-b) 1)))
                                     ((eq? final-t +expert-tier-q2-eora+) (atomic-box-set! q2-eora-loads-b (+ (atomic-box-ref q2-eora-loads-b) 1)))
                                     (else (atomic-box-set! q2-loads-b (+ (atomic-box-ref q2-loads-b) 1))))
                                    (values 'loaded final-t io-b))))))))))))
              ;; Pin/unpin active GPU wave expert (pinned experts are NEVER demoted or evicted!).
              .pin!:
                (lambda (layer expert)
                  (with-completion-fifo-gate mu
                    (let ((s (and (not (closed?)) (hash-get slots-ht (cons layer expert)))))
                      (if (not s)
                        #f
                        (begin (%slot-pins-set! s (+ (%slot-pins s) 1)) #t)))))
              .unpin!:
                (lambda (layer expert)
                  (with-completion-fifo-gate mu
                    (let ((s (and (not (closed?)) (hash-get slots-ht (cons layer expert)))))
                      (if (or (not s) (<= (%slot-pins s) 0))
                        #f
                        (begin (%slot-pins-set! s (- (%slot-pins s) 1)) #t)))))
              ;; Explicit in-place demotion (`q4-hot -> q2-warm` or `q2-eora`), strictly
              ;; rejecting floor (`rank == 0`) or GPU-pinned (`pins > 0`) experts!
              .demote-in-place!:
                (lambda (layer expert target-tier)
                  (with-completion-fifo-gate mu
                    (let ((s (and (not (closed?)) (hash-get slots-ht (cons layer expert)))))
                      (cond
                       ((closed?) (values 'closed 0))
                       ((not s) (values 'not-found 0))
                       ((= (%slot-rank s) 0) (values 'floor-protected 0))
                       ((> (%slot-pins s) 0) (values 'pinned-active 0))
                       ((not (or (eq? target-tier +expert-tier-q2-warm+)
                                 (eq? target-tier +expert-tier-q2-eora+)))
                        (values 'bad-target-tier 0))
                       (else
                        (let* ((old-t (%slot-tier s))
                               (ob    (expert-tier-bytes old-t q4b q2b eorab))
                               (nb    (expert-tier-bytes target-tier q4b q2b eorab)))
                          (if (>= nb ob)
                            (values 'not-a-demotion 0)
                            (begin
                              (adjust-tier-bytes! (%slot-rank s) old-t target-tier)
                              (%slot-tier-set! s target-tier)
                              (atomic-box-set! demotions-b (+ (atomic-box-ref demotions-b) 1))
                              (values 'demoted (- ob nb))))))))))
              ;; Record cross-layer co-activation edge `(L, src-e) -> (L+1, dst-e)`.
              .record-coactivation!:
                (lambda (src-layer src-expert dst-expert)
                  (with-completion-fifo-gate mu
                    (when (and (not (closed?))
                               (valid-coord? src-layer src-expert)
                               (valid-coord? (+ src-layer 1) dst-expert))
                      (let* ((k (cons src-layer src-expert))
                             (m (or (hash-get coact-ht k)
                                    (let ((ht (make-hash-table-eq)))
                                      (hash-put! coact-ht k ht)
                                      ht))))
                        (hash-put! m dst-expert (+ (or (hash-get m dst-expert) 0) 1)))))
                  (void))
              ;; Speculative decode lookahead prefetch:
              ;; Strictly gated by `horizon > 0`, `pressure == 0`, `phase == 'decode`,
              ;; and `free-bytes >= need` (NEVER evicts any resident expert for speculation!).
              .speculative-prefetch!:
                (lambda (src-layer src-expert max-cands: (max-c 2) c4-rank: (rank 200))
                  (with-completion-fifo-gate mu
                    (cond
                     ((or (closed?)
                          (not (eq? (atomic-box-ref phase-b) 'decode))
                          (> (atomic-box-ref pressure-b) 0)
                          (<= (atomic-box-ref horizon-b) 0)
                          (>= (+ src-layer 1) nl))
                      '())
                     (else
                      (let* ((tgt-l (+ src-layer 1))
                             (m     (hash-get coact-ht (cons src-layer src-expert)))
                             (pairs (if m
                                      (%sort-by (hash->list m) (lambda (a b) (> (cdr a) (cdr b))))
                                      '())))
                        (let lp ((xs pairs) (taken 0) (out '()))
                          (if (or (null? xs) (>= taken max-c))
                            (reverse out)
                            (let* ((dst-e (caar xs))
                                   (k     (cons tgt-l dst-e)))
                              (if (hash-key? slots-ht k)
                                (lp (cdr xs) taken out)
                                ;; Speculatively prefetch in compact `q2-warm` ONLY if free headroom covers it!
                                (if (< (free-bytes) q2b)
                                  (reverse out)
                                  (begin
                                    (adjust-tier-bytes! rank +expert-tier-cold+ +expert-tier-q2-warm+)
                                    (hash-put! slots-ht k (%mk-slot tgt-l dst-e +expert-tier-q2-warm+ rank (atomic-box-ref epoch-b) #t))
                                    (atomic-box-set! prefetch-b (+ (atomic-box-ref prefetch-b) q2b))
                                    (atomic-box-set! pref-issued-b (+ (atomic-box-ref pref-issued-b) 1))
                                    (lp (cdr xs) (+ taken 1) (cons (list tgt-l dst-e +expert-tier-q2-warm+) out)))))))))))))
              .record-prefetch-miss!:
                (lambda ()
                  (with-completion-fifo-gate mu
                    (atomic-box-set! pref-wasted-b (+ (atomic-box-ref pref-wasted-b) 1))
                    (update-ema! 0)
                    (atomic-box-ref horizon-b)))
              .release-prefill-layer!:
                (lambda (layer)
                  (with-completion-fifo-gate mu
                    (let ((freed (release-layer-locked! layer)))
                      (hash-remove! prefill-layers layer)
                      freed)))
              ;; Two-phase budget shrink for cross-plane arbitrage:
              ;; FIRST physically demotes/evicts experts to free `shrink-bytes`,
              ;; THEN reduces `budget-b` by exact `actual-freed` and returns `actual-freed`.
              .shrink-budget-for-arbitrage!:
                (lambda (req-bytes)
                  (with-completion-fifo-gate mu
                    (if (or (closed?) (<= req-bytes 0))
                      0
                      (let* ((fb0 (free-bytes))
                             (need (max 0 (- req-bytes fb0)))
                             (_    (when (> need 0) (reclaim-for-budget! need #f)))
                             (fb1  (free-bytes))
                             (give (min req-bytes fb1)))
                        (when (> give 0)
                          (atomic-box-set! budget-b (- (atomic-box-ref budget-b) give)))
                        give))))
              .grow-budget-from-arbitrage!:
                (lambda (grant-bytes)
                  (with-completion-fifo-gate mu
                    (if (or (closed?) (<= grant-bytes 0))
                      (atomic-box-ref budget-b)
                      (begin
                        (atomic-box-set! budget-b (+ (atomic-box-ref budget-b) grant-bytes))
                        (atomic-box-ref budget-b)))))
              .snapshot:
                (lambda ()
                  (with-completion-fifo-gate mu
                    (hash ("closed"            (closed?))
                          ("phase"             (atomic-box-ref phase-b))
                          ("pressure"          (atomic-box-ref pressure-b))
                          ("budget_bytes"      (atomic-box-ref budget-b))
                          ("used_bytes"        (total-used))
                          ("free_bytes"        (free-bytes))
                          ("floor_bytes"       (atomic-box-ref floor-bytes-b))
                          ("q4_dyn_bytes"      (atomic-box-ref q4-dyn-bytes-b))
                          ("q2_eora_bytes"     (atomic-box-ref q2-eora-bytes-b))
                          ("q2_warm_bytes"     (atomic-box-ref q2-warm-bytes-b))
                          ("prefetch_bytes"    (atomic-box-ref prefetch-b))
                          ("resident_slots"    (hash-length slots-ht))
                          ("lookahead_horizon" (atomic-box-ref horizon-b))
                          ("prefetch_ema_bps"  (atomic-box-ref hit-ema-b))
                          ("prefetch_issued"   (atomic-box-ref pref-issued-b))
                          ("prefetch_hits"     (atomic-box-ref pref-hits-b))
                          ("prefetch_wasted"   (atomic-box-ref pref-wasted-b))
                          ("demotions_total"   (atomic-box-ref demotions-b))
                          ("evictions_total"   (atomic-box-ref evictions-b))
                          ("q4_loads"          (atomic-box-ref q4-loads-b))
                          ("q2_eora_loads"     (atomic-box-ref q2-eora-loads-b))
                          ("q2_loads"          (atomic-box-ref q2-loads-b))
                          ("exfold_hits"       (atomic-box-ref exfold-hits-b))
                          ("prefill_active_layers" (hash-length prefill-layers))))))
          MixedPrecisionExpertPoolProto.)))))
