;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/laws-and-pool
;;;
;;; Pure Mathematical Laws, Zero-Contamination Guarded Commit Projection,
;;; Zero-Extra-Expert-DRAM MoE Confinement, Telemetry Sink, & Bounded Jacobi
;;; Fixed-Point N-Gram Pool (extracted from `engine.ss` per Vyzo `26.02`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO serving imports, ZERO raw mutexes, ZERO `Any`.

(import :tao3k/kontinuum/std/telemetry/objects
        "types.ss")

(export
  +jacobi-gdn-zero-blit-cap+
  +jacobi-pure-attn-tree-cap+
  +jacobi-default-max-lookahead-slots+
  +jacobi-default-max-neg-roi-streak+
  +jacobi-default-canary-interval+
  +jacobi-default-pool-capacity+
  +jacobi-telemetry-slot-planned-waves+
  +jacobi-telemetry-slot-active-j-slots+
  +jacobi-telemetry-slot-roi-shrinks+
  +jacobi-telemetry-slot-roi-canaries+
  +jacobi-telemetry-slot-moe-drops+
  +jacobi-telemetry-slot-contamination-blocks+
  +jacobi-telemetry-slot-pool-hits+
  +jacobi-telemetry-slot-pool-inserts+
  %telemetry-inc!
  %telemetry-set!
  %telemetry-sum
  %telemetry-last
  jacobi-planner-telemetry-snapshot
  ;; Exact formal mathematical laws
  serial-self-draft-dominated?
  zero-extra-pass-tree-beats-baseline?
  jacobi-hardware-zero-blit-cap
  ;; Zero-contamination guarded commit projection
  jacobi-slot-committable?
  apply-disjoint-wave-commit!
  verify-disjoint-plan-invariants
  ;; Zero-extra-expert-DRAM MoE confinement
  dedup-expert-ids
  confine-lookahead-experts-to-verification-union
  jacobi-moe-wave-beats-baseline?
  ;; Bounded Jacobi N-Gram Lookahead Pool
  (struct-out jacobi-ngram-pool)
  make-jacobi-ngram-pool-empty
  jacobi-ngram-pool-insert!
  jacobi-ngram-pool-probe!
  jacobi-ngram-pool-reset!)

(def +jacobi-gdn-zero-blit-cap+           8)
(def +jacobi-pure-attn-tree-cap+          16)
(def +jacobi-default-max-lookahead-slots+ 4)
(def +jacobi-default-max-neg-roi-streak+  3)
(def +jacobi-default-canary-interval+     8)
(def +jacobi-default-pool-capacity+       256)

;; 128B cache-line-aligned `still` telemetry sink layout (16 x int64).
(def +jacobi-telemetry-slot-planned-waves+        0)
(def +jacobi-telemetry-slot-active-j-slots+       1)
(def +jacobi-telemetry-slot-roi-shrinks+          2)
(def +jacobi-telemetry-slot-roi-canaries+         3)
(def +jacobi-telemetry-slot-moe-drops+            4)
(def +jacobi-telemetry-slot-contamination-blocks+ 5)
(def +jacobi-telemetry-slot-pool-hits+            6)
(def +jacobi-telemetry-slot-pool-inserts+         7)

(def +jacobi-telemetry-sink+
  (make-still-telemetry-sink
    8
    '(jacobi-planned-waves
      jacobi-active-j-slots
      jacobi-roi-shrinks
      jacobi-roi-canaries
      jacobi-confined-moe-drops
      jacobi-contamination-blocks
      jacobi-pool-hits
      jacobi-pool-inserts)))

(def (%telemetry-inc! (slot : :fixnum) (delta : :fixnum)) => :void
  (telemetry-sink-record-slot! +jacobi-telemetry-sink+ slot delta)
  (void))

(def (%telemetry-set! (slot : :fixnum) (val : :fixnum)) => :void
  (telemetry-sink-record-slot! +jacobi-telemetry-sink+ slot val)
  (void))

(def (%telemetry-sum (slot : :fixnum)) => :fixnum
  (let-values (((_c sum _m _l) (telemetry-sink-read-slot +jacobi-telemetry-sink+ slot)))
    (:- sum :fixnum)))

(def (%telemetry-last (slot : :fixnum)) => :fixnum
  (let-values (((_c _s _m last) (telemetry-sink-read-slot +jacobi-telemetry-sink+ slot)))
    (:- last :fixnum)))

(def (jacobi-planner-telemetry-snapshot) => :list
  `((planned-waves        . ,(%telemetry-sum +jacobi-telemetry-slot-planned-waves+))
    (active-j-slots       . ,(%telemetry-last +jacobi-telemetry-slot-active-j-slots+))
    (roi-shrinks          . ,(%telemetry-sum +jacobi-telemetry-slot-roi-shrinks+))
    (roi-canaries         . ,(%telemetry-sum +jacobi-telemetry-slot-roi-canaries+))
    (confined-moe-drops   . ,(%telemetry-sum +jacobi-telemetry-slot-moe-drops+))
    (contamination-blocks . ,(%telemetry-sum +jacobi-telemetry-slot-contamination-blocks+))
    (pool-hits            . ,(%telemetry-sum +jacobi-telemetry-slot-pool-hits+))
    (pool-inserts         . ,(%telemetry-sum +jacobi-telemetry-slot-pool-inserts+))))

;; ============================================================================
;; 1. Exact Break-Even & Serial Self-Draft Impossibility Laws
;; ============================================================================

(def (serial-self-draft-dominated? (k-depth : :fixnum)
                                   (t-draft : :fixnum)
                                   (t-verify : :fixnum)
                                   (t-b1 : :fixnum))
  => :boolean
  (and (fx>= k-depth 1)
       (fx> t-b1 0)
       (fx>= t-draft 0)
       (fx>= t-verify 0)
       (>= (+ (* k-depth t-draft) t-verify)
           (* (+ k-depth 1) t-b1))))

(def (zero-extra-pass-tree-beats-baseline? (k-num : :fixnum)
                                           (k-den : :fixnum)
                                           (t-b1 : :fixnum)
                                           (t-extra : :fixnum))
  => :boolean
  (and (fx> k-den 0)
       (fx> t-b1 0)
       (fx>= t-extra 0)
       (fx>= k-num 0)
       (< (* k-den (+ t-b1 t-extra))
          (* k-num t-b1))))

(def (jacobi-hardware-zero-blit-cap (recurrent-gdn? : :boolean)
                                    (requested-cap : :fixnum := 16))
  => :fixnum
  (let ((hw-cap (if recurrent-gdn? +jacobi-gdn-zero-blit-cap+ +jacobi-pure-attn-tree-cap+)))
    (fxmax 1 (fxmin hw-cap (fxmax 1 requested-cap)))))

;; ============================================================================
;; 2. Guarded Commit Projection & Disjoint Partition Verification
;; ============================================================================

(def (jacobi-slot-committable? (plan : jacobi-wave-plan) (idx : :fixnum))
  => :boolean
  (using (p plan :- jacobi-wave-plan)
    (and (fx>= idx 0)
         (fx< idx p.verify-count)
         (fx< idx (u8vector-length p.committable-mask))
         (fx= (u8vector-ref p.committable-mask idx) 1))))

(def (apply-disjoint-wave-commit! (plan : jacobi-wave-plan)
                                  (wave-values : :s32vector)
                                  (committed-state : :s32vector)
                                  (requested-accept-k : :fixnum))
  => :fixnum
  (using (p plan :- jacobi-wave-plan)
    (let* ((max-len  (fxmin (s32vector-length wave-values)
                            (s32vector-length committed-state)))
           (raw-k    (fxmax 0 requested-accept-k))
           (safe-v   (fxmin p.verify-count max-len))
           (safe-k   (fxmin raw-k safe-v)))
      (when (fx> raw-k p.verify-count)
        (%telemetry-inc! +jacobi-telemetry-slot-contamination-blocks+
                         (fx- raw-k p.verify-count)))
      (do ((i 0 (fx+ i 1))) ((fx>= i safe-k))
        (when (jacobi-slot-committable? p i)
          (s32vector-set! committed-state i (s32vector-ref wave-values i))))
      safe-k)))

(def (verify-disjoint-plan-invariants (plan : jacobi-wave-plan))
  => :boolean
  (using (p plan :- jacobi-wave-plan)
    (and (fx>= p.verify-count 1)
         (fx>= p.lookahead-count 0)
         (fx= p.total-slots (fx+ p.verify-count p.lookahead-count))
         (fx<= p.total-slots p.capacity-cap)
         (fx>= (u8vector-length p.committable-mask) p.total-slots)
         (fx>= (s32vector-length p.slot-tokens) p.total-slots)
         (fx>= (s32vector-length p.slot-parents) p.total-slots)
         (fx= (s32vector-ref p.slot-parents 0) -1)
         (let lp ((i 0 :- :fixnum)) => :boolean
           (if (fx>= i p.total-slots)
             #t
             (let ((m   (u8vector-ref p.committable-mask i))
                   (par (s32vector-ref p.slot-parents i)))
               (cond
                 ((fx< i p.verify-count)
                  (and (fx= m 1)
                       (or (fx= i 0) (and (fx>= par 0) (fx< par i) (fx< par p.verify-count)))
                       (lp (fx+ i 1))))
                 (else
                  (and (fx= m 0)
                       (fx>= par 0)
                       (fx< par i)
                       (lp (fx+ i 1)))))))))))

;; ============================================================================
;; 3. Zero-Extra-Expert-DRAM MoE Reuse Confinement
;; ============================================================================

(def (dedup-expert-ids (ids : :list)) => :list
  (let ((seen (make-hash-table-eq)))
    (let lp ((xs ids) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((e (:- (car xs) :fixnum)))
          (if (hash-get seen e)
            (lp (cdr xs) acc)
            (begin
              (hash-put! seen e #t)
              (lp (cdr xs) (cons e acc)))))))))

(def (confine-lookahead-experts-to-verification-union (v-experts : :list)
                                                      (j-experts-raw : :list)
                                                      (j-weights-raw : :list := '()))
  => jacobi-moe-confinement
  (let* ((v-dedup (dedup-expert-ids v-experts))
         (v-set   (make-hash-table-eq))
         (j-seen  (make-hash-table-eq))
         (has-w?  (and (pair? j-weights-raw)
                       (fx= (length j-weights-raw) (length j-experts-raw)))))
    (for-each (lambda (e) (hash-put! v-set (:- e :fixnum) #t)) v-dedup)
    (let lp ((es j-experts-raw)
             (ws (if has-w? j-weights-raw '()))
             (kept-e '())
             (kept-w '())
             (dropped 0))
      (if (null? es)
        (let* ((final-e (reverse kept-e))
               (raw-w   (reverse kept-w)))
          (when (fx> dropped 0)
            (%telemetry-inc! +jacobi-telemetry-slot-moe-drops+ dropped))
          (cond
            ((null? v-dedup)
             (make-jacobi-moe-confinement '() j-experts-raw '() '() dropped 0))
            ((null? final-e)
             (make-jacobi-moe-confinement
               v-dedup j-experts-raw (list (car v-dedup)) '(1.0) dropped 0))
            (else
             (let* ((w-sum (let sum-lp ((xs raw-w) (s 0.0))
                             (if (null? xs) s
                               (sum-lp (cdr xs) (fl+ s (flmax 0.0 (:- (car xs) :flonum)))))))
                    (n-k   (length final-e))
                    (norm-w (if (fl> w-sum 0.0)
                              (map (lambda (w) (fl/ (flmax 0.0 (:- w :flonum)) w-sum)) raw-w)
                              (let ((u (fl/ 1.0 (exact->inexact n-k))))
                                (map (lambda (_) u) final-e)))))
               (make-jacobi-moe-confinement
                 v-dedup j-experts-raw final-e norm-w dropped 0)))))
        (let* ((e (:- (car es) :fixnum))
               (w (if has-w? (:- (car ws) :flonum) 1.0))
               (ws-next (if has-w? (cdr ws) '())))
          (if (and (hash-get v-set e) (not (hash-get j-seen e)))
            (begin
              (hash-put! j-seen e #t)
              (lp (cdr es) ws-next (cons e kept-e) (cons w kept-w) dropped))
            (lp (cdr es) ws-next kept-e kept-w
                (if (hash-get v-set e) dropped (fx+ dropped 1)))))))))

(def (jacobi-moe-wave-beats-baseline? (t-dense : :flonum)
                                      (c-exp : :flonum)
                                      (full-k : :fixnum)
                                      (v-experts : :list)
                                      (expected-accept-k : :flonum))
  => :boolean
  (let ((u-v (length (dedup-expert-ids v-experts))))
    (and (fl> c-exp 0.0)
         (fl>= expected-accept-k 1.0)
         (fl< (fl+ t-dense (fl* c-exp (exact->inexact u-v)))
              (fl* expected-accept-k (fl+ t-dense (fl* c-exp (exact->inexact full-k))))))))

;; ============================================================================
;; 4. Bounded Jacobi Fixed-Point N-Gram Pool (Zero Heap Blowup)
;; ============================================================================

(defstruct jacobi-ngram-pool
  ((capacity  : :fixnum)
   (ring-keys : :s32vector)
   (ring-pos  : :fixnum)
   (ring-len  : :fixnum)
   (entries   : :t)
   (hits      : :fixnum)
   (inserts   : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#jacobi-ngram-pool)

(def (make-jacobi-ngram-pool-empty (capacity : :fixnum := +jacobi-default-pool-capacity+))
  => jacobi-ngram-pool
  (let ((cap (fxmax 16 (fxmin 4096 capacity))))
    (make-jacobi-ngram-pool cap (make-s32vector cap -1) 0 0 (make-hash-table-eq) 0 0)))

(def (jacobi-ngram-pool-reset! (pool : jacobi-ngram-pool)) => :void
  (using (p pool :- jacobi-ngram-pool)
    (do ((i 0 (fx+ i 1))) ((fx>= i p.capacity))
      (s32vector-set! p.ring-keys i -1))
    (set! p.ring-pos 0)
    (set! p.ring-len 0)
    (hash-clear! p.entries)
    (set! p.hits 0)
    (set! p.inserts 0))
  (void))

(def (jacobi-ngram-pool-insert! (pool : jacobi-ngram-pool)
                                (anchor-tok : :fixnum)
                                (seq : :s32vector)
                                (seq-len : :fixnum))
  => :fixnum
  (using (p pool :- jacobi-ngram-pool)
    (let ((n (fxmin (fxmin 4 (s32vector-length seq)) seq-len)))
      (if (or (fx< anchor-tok 0) (fx<= n 0))
        0
        (let ((copy (make-s32vector n 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (s32vector-set! copy i (s32vector-ref seq i)))
          (when (not (hash-get p.entries anchor-tok))
            (let ((evict-k (s32vector-ref p.ring-keys p.ring-pos)))
              (when (fx>= evict-k 0)
                (hash-remove! p.entries evict-k))
              (s32vector-set! p.ring-keys p.ring-pos anchor-tok)
              (set! p.ring-pos (fxmodulo (fx+ p.ring-pos 1) p.capacity))
              (when (fx< p.ring-len p.capacity)
                (set! p.ring-len (fx+ p.ring-len 1)))))
          (hash-put! p.entries anchor-tok copy)
          (set! p.inserts (fx+ p.inserts 1))
          (%telemetry-inc! +jacobi-telemetry-slot-pool-inserts+ 1)
          n)))))

(def (jacobi-ngram-pool-probe! (pool : jacobi-ngram-pool)
                               (anchor-tok : :fixnum)
                               (out-toks : :s32vector)
                               (max-j : :fixnum))
  => :fixnum
  (using (p pool :- jacobi-ngram-pool)
    (let ((entry (and (fx>= anchor-tok 0) (fx> max-j 0) (hash-get p.entries anchor-tok))))
      (if (not (s32vector? entry))
        0
        (let* ((ev (:- entry :s32vector))
               (n  (fxmin max-j (fxmin (s32vector-length ev) (s32vector-length out-toks)))))
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (s32vector-set! out-toks i (s32vector-ref ev i)))
          (when (fx> n 0)
            (set! p.hits (fx+ p.hits 1))
            (%telemetry-inc! +jacobi-telemetry-slot-pool-hits+ 1))
          n)))))
