;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIV -> XXXV (Wave-17/18): Bi-Temporal Zombie-Free Causal-Epoch
;;; `still` Slab & Lock-Free True-SMP Seqlock 3-Tier Epistemic Decision-Collapse
;;; (`std/algorithms/epistemic-decision-collapse.ss`, ZERO C/FFI, ZERO hot allocs).
;;; Formal anchors: `BiTemporalZombieFreeCollapseAndLockFreeSeqlockSafety.lean`,
;;; `ReversibleContinuationAndZeroAllocCollapseSafety.lean`,
;;; `bitemporal_zombie_free_collapse_seqlock_spec.qnt`, `REQ-BZCS-1..5`, `REQ-RCZC-1..5`.
;;; M34a: 52-word `bit-epochs` tombstoning; M34b: `req-cone-mask` symmetry;
;;; M34c: 128B-aligned `still` `u64vector` slab + per-slot SRFI-230 seqlocks +
;;; `probe-slot-fast!` & `lookup-fast` (`0.00 B/op`, `0 GC`); M34d: CLOS-MOP.

(declare (not safe) (block))

(import :std/sync/atomic
        :std/sync/spinlock
        :std/list/walist
        (only-in :clan/poo/object .cc .def .mix .o)
        (only-in :clan/poo/mop .defmethod)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Or Exactly element?)
        (only-in :clan/poo/number Integer)
        "../types/objects.ss"
        "../contracts/types.ss"
        "../contracts/objects.ss"
        "../protocols/objects.ss")

(export
  +EDC-CONE-BITS+
  +EDC-DEFAULT-CAPACITY+
  +EDC-DEFAULT-SEAL-THRESHOLD+
  +EDC-SLAB-PAD-WORDS+
  +EDC-SLAB-STRIDE-WORDS+
  +EDC-FAST-MISS+
  +EDC-FAST-CONTAMINATED+
  +EDC-FAST-POLICY-STALE+
  +EDC-FAST-CONE-DIRTY+
  +EDC-FAST-BELOW-CONF+
  decision-collapse-fnv-mix-string
  decision-collapse-canonical-key
  decision-collapse-fact-bit
  decision-collapse-fact-labels->cone-mask
  (struct-out epistemic-decision-collapse)
  epistemic-decision-collapse-create
  epistemic-decision-collapse-world-epoch
  epistemic-decision-collapse-policy-epoch
  epistemic-decision-collapse-dirty-mask
  epistemic-decision-collapse-bit-epoch
  epistemic-decision-collapse-probe-slot-fast!
  epistemic-decision-collapse-lookup-fast
  epistemic-decision-collapse-lookup!
  epistemic-decision-collapse-seal!
  epistemic-decision-collapse-retract-facts!
  epistemic-decision-collapse-reverify-facts!
  epistemic-decision-collapse-commit-fact-change!
  epistemic-decision-collapse-bump-policy-epoch!
  epistemic-decision-collapse-record-eval!
  epistemic-decision-collapse-record-escalation!
  epistemic-decision-collapse-reset!
  epistemic-decision-collapse-safe?
  epistemic-decision-collapse-telemetry
  EpistemicDecisionCollapseSlabType
  EpistemicDecisionCollapseEngineContract
  derive-epistemic-decision-collapse-engine
  EpistemicDecisionCollapseEngine.)

(def +EDC-CONE-BITS+ 52)
(def +EDC-DEFAULT-CAPACITY+ 256)
(def +EDC-DEFAULT-SEAL-THRESHOLD+ 0.75)

;; Gambit 8B header + 15 padding u64 words = 128B exact cache-line boundary.
;; Each logical decision slot occupies 16 u64 words = 128B (zero false sharing).
(def +EDC-SLAB-PAD-WORDS+ 15)
(def +EDC-SLAB-STRIDE-WORDS+ 16)
(def +EDC-SLAB-CELL-BYTES+ 128)
(def +EDC-OFF-KEY+ 0)
(def +EDC-OFF-CONE+ 1)
(def +EDC-OFF-WORLD-EPOCH+ 2)
(def +EDC-OFF-POLICY-EPOCH+ 3)
(def +EDC-OFF-WINNER+ 4)
(def +EDC-OFF-PROB-BP+ 5)
(def +EDC-FAST-MISS+ -1)
(def +EDC-FAST-CONTAMINATED+ -2)
(def +EDC-FAST-POLICY-STALE+ -3)
(def +EDC-FAST-CONE-DIRTY+ -4)
(def +EDC-FAST-BELOW-CONF+ -5)

(def +edc-key-mask+ #x00FFFFFFFFFFFFFF) ;; 56-bit unboxed fixnum
(def +edc-cone-mask-all+ #x000FFFFFFFFFFFFF) ;; 52-bit causal cone mask

(def (%next-pow2 (n : :fixnum)) => :fixnum
  (let lp ((p 16 :- :fixnum))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

(def (%prob->bp (p : :flonum)) => :fixnum
  (let ((scaled (##flonum->fixnum (flround (fl* p 10000.0)))))
    (fxmax 0 (fxmin 10000 scaled))))

;; Unboxed 56-bit FNV-1a mix over string bytes (zero allocations).
(def (decision-collapse-fnv-mix-string (seed : :fixnum) (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (h (fxand seed +edc-key-mask+) :- :fixnum)) => :fixnum
      (if (fx>= i n)
        (fxand (fxwrap* (fxxor h #xFF) 16777619) +edc-key-mask+)
        (lp (fx+ i 1)
            (fxand (fxwrap* (fxxor h (char->integer (string-ref s i))) 16777619)
                   +edc-key-mask+))))))

;; Canonical 56-bit unboxed key across anchor, delta, question, options, model-id,
;; head-kind, and serving policy epoch.
(def (decision-collapse-canonical-key (anchor : :string)
                                      (delta : :string)
                                      (question : :string)
                                      (options : :list)
                                      (model-id : :string)
                                      (head-kind : :string)
                                      (policy-epoch : :fixnum)) => :fixnum
  (let* ((h0 2166136261)
         (h1 (decision-collapse-fnv-mix-string h0 model-id))
         (h2 (decision-collapse-fnv-mix-string h1 head-kind))
         (h3 (decision-collapse-fnv-mix-string h2 anchor))
         (h4 (decision-collapse-fnv-mix-string h3 delta))
         (h5 (decision-collapse-fnv-mix-string h4 question))
         (h6 (let lp ((xs options) (acc h5 :- :fixnum)) => :fixnum
               (if (null? xs)
                 acc
                 (lp (cdr xs)
                     (decision-collapse-fnv-mix-string acc (car xs))))))
         (h7 (fxand (fxwrap* (fxxor h6 (fxand policy-epoch #xFFFFFFFF)) 16777619)
                    +edc-key-mask+)))
    (fxmax 1 h7)))

;; Deterministic 1-bit surgical cone mask in [0, 51] from a causal fact label.
(def (decision-collapse-fact-bit (fact-label : :string)) => :fixnum
  (let ((n (string-length fact-label)))
    (let lp ((i 0 :- :fixnum) (h 2166136261 :- :fixnum)) => :fixnum
      (if (fx>= i n)
        (fxarithmetic-shift-left 1 (fxremainder (fxand h #x7FFFFFFF) +EDC-CONE-BITS+))
        (lp (fx+ i 1)
            (fxand (fx* (fxxor h (char->integer (string-ref fact-label i))) 16777619)
                   #x3FFFFFFF))))))

;; Combine a list of causal fact label strings into a 52-bit surgical cone mask.
(def (decision-collapse-fact-labels->cone-mask labels) => :fixnum
  (if (not (list? labels))
    0
    (let lp ((xs labels) (acc 0 :- :fixnum)) => :fixnum
      (if (null? xs)
        acc
        (let ((lbl (car xs)))
          (lp (cdr xs)
              (if (and (string? lbl) (fx> (string-length lbl) 0))
                (fxior acc (decision-collapse-fact-bit lbl))
                acc)))))))

;; Single monolithic Gambit 8B header-padded `still` `u64vector` flat slab
;; (`pad=15, stride=16` words = 128B/slot + trailing 52-word `bit-epochs[0..51]`),
;; paired with per-slot SRFI-230 atomic seqlocks and writer-only `SpinLock`.
;; Readers execute 100% lock-free with `0 B/op` and `0 ns` GC scan on numeric data!
(defstruct epistemic-decision-collapse
  ((cap                      : :fixnum)
   (mask                     : :fixnum)
   (seal-threshold-bp        : :fixnum)
   (bit-epochs-base          : :fixnum)
   (slab-u64                 : :u64vector)  ;; monolithic `##still-copy` 128B-aligned slab
   (slot-probs-f64           : :f64vector)  ;; `##still-copy` f64 probabilities
   (slot-seqs                : :vector)     ;; per-slot SRFI-230 `atomic-fxbox` seqlock
   (slot-logits-vecs         : :vector)
   (slot-winner-texts        : :vector)
   (write-lock               : :t)          ;; writer-only SpinLock (NEVER held by lookup!)
   (world-epoch-box          : :t)
   (policy-epoch-box         : :t)
   (dirty-mask-box           : :t)
   (occupied-count-box       : :t)
   (fast-hits-box            : :t)
   (fast-misses-box          : :t)
   (metal-evals-box          : :t)
   (auto-seals-box           : :t)
   (rejected-seals-box       : :t)
   (escalations-box          : :t)
   (surgical-retracts-box    : :t)
   (fact-mutations-box       : :t)
   (epoch-zombie-blocks-box  : :t)
   (cone-mismatch-blocks-box : :t)
   (seqlock-retries-box      : :t)
   (cone-blocks-box          : :t)
   (policy-blocks-box        : :t)
   (policy-bumps-box         : :t)
   (stale-serves-box         : :t))
  final: #t)

;; Implement `Std.Types` `StillSlabIface` (`:std/interface` + `:std/iter` `in-still-slab-slots`)!
(defmethod {slab-vector epistemic-decision-collapse}
  (lambda (self) (epistemic-decision-collapse-slab-u64 self)))

(defmethod {slot-count epistemic-decision-collapse}
  (lambda (self) (epistemic-decision-collapse-cap self)))

(defmethod {pad-words epistemic-decision-collapse}
  (lambda (_self) +EDC-SLAB-PAD-WORDS+))

(defmethod {stride-words epistemic-decision-collapse}
  (lambda (_self) +EDC-SLAB-STRIDE-WORDS+))

(defmethod {byte-footprint epistemic-decision-collapse}
  (lambda (self) (fx* (u64vector-length (epistemic-decision-collapse-slab-u64 self)) 8)))

(defmethod {seqlock-version epistemic-decision-collapse}
  (lambda (self)
    (atomic-fxbox-ref (epistemic-decision-collapse-world-epoch-box self) (memory-order acquire))))

(def (%slot-word-base (idx : :fixnum)) => :fixnum
  (fx+ +EDC-SLAB-PAD-WORDS+ (fxarithmetic-shift-left idx 4)))

(def (%cone-bits-fresh? (slab : :u64vector)
                        (bit-base : :fixnum)
                        (cone : :fixnum)
                        (slot-wep : :fixnum)) => :boolean
  (let lp ((m (fxand cone +edc-cone-mask-all+) :- :fixnum)) => :boolean
    (if (fx= m 0)
      #t
      (let* ((b   (fxfirst-set-bit m))
             (bep (u64vector-ref slab (fx+ bit-base b))))
        (if (fx< slot-wep bep)
          #f
          (lp (fxand m (fx- m 1))))))))

(def (%stamp-bit-epochs! (slab : :u64vector)
                         (bit-base : :fixnum)
                         (mask : :fixnum)
                         (new-wep : :fixnum))
  (let lp ((m (fxand mask +edc-cone-mask-all+) :- :fixnum))
    (when (not (fx= m 0))
      (let ((b (fxfirst-set-bit m)))
        (u64vector-set! slab (fx+ bit-base b) new-wep)
        (lp (fxand m (fx- m 1)))))))

(def (epistemic-decision-collapse-create
       (capacity : :fixnum := +EDC-DEFAULT-CAPACITY+)
       (seal-threshold : :flonum := +EDC-DEFAULT-SEAL-THRESHOLD+))
  (let* ((cap       (fxmax 16 (%next-pow2 capacity)))
         (msk       (fx- cap 1))
         (thr       (%prob->bp seal-threshold))
         (bit-base  (fx+ +EDC-SLAB-PAD-WORDS+ (fx* cap +EDC-SLAB-STRIDE-WORDS+)))
         (total-w   (fx+ bit-base 64)) ;; 52 bit-epochs + 12 words cache-line tail
         (slab      (##still-copy (make-u64vector total-w 0)))
         (pf64      (##still-copy (make-f64vector cap 0.0)))
         (seqs      (make-vector cap #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i cap)
        (vector-set! seqs i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-epistemic-decision-collapse
      cap msk thr bit-base slab pf64 seqs (make-vector cap #f) (make-vector cap "") (SpinLock)
      (make-atomic-fxbox 1) (make-atomic-fxbox 1) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (epistemic-decision-collapse-world-epoch (dc : epistemic-decision-collapse)) => :fixnum
  (atomic-fxbox-ref (epistemic-decision-collapse-world-epoch-box dc) (memory-order acquire)))

(def (epistemic-decision-collapse-policy-epoch (dc : epistemic-decision-collapse)) => :fixnum
  (atomic-fxbox-ref (epistemic-decision-collapse-policy-epoch-box dc) (memory-order acquire)))

(def (epistemic-decision-collapse-dirty-mask (dc : epistemic-decision-collapse)) => :fixnum
  (atomic-fxbox-ref (epistemic-decision-collapse-dirty-mask-box dc) (memory-order acquire)))

(def (epistemic-decision-collapse-bit-epoch (dc : epistemic-decision-collapse)
                                            (bit-idx : :fixnum)) => :fixnum
  (if (and (fx>= bit-idx 0) (fx< bit-idx +EDC-CONE-BITS+))
    (u64vector-ref (epistemic-decision-collapse-slab-u64 dc)
                   (fx+ (epistemic-decision-collapse-bit-epochs-base dc) bit-idx))
    0))

;; Unified zero-allocation (`0.00 B/op`, `0 GC`) lock-free seqlock fast probe.
;; `winner-mode?=#f` returns slot index `>= 0` or `-1`; `#t` returns winner index
;; `>= 0` or exact negative miss code (`+EDC-FAST-MISS+..-5`).
(def (%probe-fast (dc : epistemic-decision-collapse)
                  (key : :fixnum)
                  (min-bp : :fixnum)
                  (req-cone-mask : :fixnum)
                  (contaminated? : :boolean)
                  (winner-mode? : :boolean)) => :fixnum
  (let* ((wep-box (epistemic-decision-collapse-world-epoch-box dc))
         (pol-box (epistemic-decision-collapse-policy-epoch-box dc))
         (dir-box (epistemic-decision-collapse-dirty-mask-box dc))
         (cur-wep (atomic-fxbox-ref wep-box (memory-order acquire)))
         (cur-pol (atomic-fxbox-ref pol-box (memory-order acquire)))
         (dirty   (atomic-fxbox-ref dir-box (memory-order acquire))))
    (cond
      (contaminated? (if winner-mode? +EDC-FAST-CONTAMINATED+ -1))
      ((fx<= key 0) -1)
      ((and (fx>= req-cone-mask 0) (not (fx= (fxand req-cone-mask dirty) 0)))
       (if winner-mode? +EDC-FAST-CONE-DIRTY+ -1))
      (else
       (let* ((msk      (epistemic-decision-collapse-mask dc))
              (slab     (epistemic-decision-collapse-slab-u64 dc))
              (bit-base (epistemic-decision-collapse-bit-epochs-base dc))
              (seqs     (epistemic-decision-collapse-slot-seqs dc))
              (base     (fxand key msk)))
         (let lp ((probe 0 :- :fixnum)) => :fixnum
           (if (fx>= probe 8)
             -1
             (let* ((idx     (fxand (fx+ base probe) msk))
                    (seq-box (vector-ref seqs idx))
                    (wbase   (%slot-word-base idx))
                    (s1      (atomic-fxbox-ref seq-box (memory-order acquire))))
               (if (fxodd? s1)
                 (lp (fx+ probe 1))
                 (let ((k    (u64vector-ref slab (fx+ wbase +EDC-OFF-KEY+)))
                       (cone (u64vector-ref slab (fx+ wbase +EDC-OFF-CONE+)))
                       (wep  (u64vector-ref slab (fx+ wbase +EDC-OFF-WORLD-EPOCH+)))
                       (pol  (u64vector-ref slab (fx+ wbase +EDC-OFF-POLICY-EPOCH+)))
                       (win  (u64vector-ref slab (fx+ wbase +EDC-OFF-WINNER+)))
                       (pbp  (u64vector-ref slab (fx+ wbase +EDC-OFF-PROB-BP+)))
                       (s2   (atomic-fxbox-ref seq-box (memory-order acquire))))
                   (cond
                     ((not (fx= s1 s2)) (lp (fx+ probe 1)))
                     ((fx= k 0) -1)
                     ((fx= k key)
                      (cond
                        ((or (not (fx= pol cur-pol))
                             (not (fx= pol (atomic-fxbox-ref pol-box (memory-order acquire)))))
                         (if winner-mode? +EDC-FAST-POLICY-STALE+ -1))
                        ((or (and (fx>= req-cone-mask 0) (not (fx= cone req-cone-mask)))
                             (not (fx= (fxand cone dirty) 0))
                             (not (fx= (fxand cone (atomic-fxbox-ref dir-box (memory-order acquire))) 0))
                             (and (not (fx= cone 0)) (not (fx= wep cur-wep))
                                  (not (%cone-bits-fresh? slab bit-base cone wep))))
                         (if winner-mode? +EDC-FAST-CONE-DIRTY+ -1))
                        ((fx< pbp min-bp)
                         (if winner-mode? +EDC-FAST-BELOW-CONF+ -1))
                        (else (if winner-mode? (fxand win #x3FFFFFFF) idx))))
                     (else (lp (fx+ probe 1))))))))))))))

(def (epistemic-decision-collapse-probe-slot-fast! (dc : epistemic-decision-collapse)
                                                   (key : :fixnum)
                                                   (min-bp : :fixnum)
                                                   (req-cone-mask : :fixnum)) => :fixnum
  (%probe-fast dc key min-bp req-cone-mask #f #f))

(def (epistemic-decision-collapse-lookup-fast (dc : epistemic-decision-collapse)
                                              (key : :fixnum)
                                              (min-bp : :fixnum := 0)
                                              (contaminated? : :boolean := #f)
                                              (req-cone-mask : :fixnum := -1)) => :fixnum
  (%probe-fast dc key min-bp req-cone-mask contaminated? #t))

;; 100% Lock-Free True-SMP O(1) bounded linear-probe lookup (probe window <= 8).
;; Enforces:
;;   - `REQ-BZCS-1` (M34a): per-bit causal-epoch freshness (`slot-wep >= bit-epochs[b]`)
;;   - `REQ-BZCS-2` (M34b): clean `req-cone-mask` & exact `slot-cone == req-cone-mask`
;;     (when optional `req-cone-mask >= 0`)
;;   - `REQ-BZCS-3` (M34c): per-slot SRFI-230 atomic seqlock (`s1 == s2` and even)
;;     plus post-snapshot epoch/dirty double-check (`0` torn reads, `0` locks!)
;; Returns `(values hit? status winner prob winner-text logits-vec cone world-epoch policy-epoch)`.
(def (epistemic-decision-collapse-lookup! (dc : epistemic-decision-collapse)
                                          (key : :fixnum)
                                          (min-confidence : :flonum := 0.0)
                                          (contaminated? : :boolean := #f)
                                          (req-cone-mask : :fixnum := -1))
  (let* ((wep-box (epistemic-decision-collapse-world-epoch-box dc))
         (pol-box (epistemic-decision-collapse-policy-epoch-box dc))
         (dir-box (epistemic-decision-collapse-dirty-mask-box dc))
         (cur-wep (atomic-fxbox-ref wep-box (memory-order acquire)))
         (cur-pol (atomic-fxbox-ref pol-box (memory-order acquire)))
         (dirty   (atomic-fxbox-ref dir-box (memory-order acquire))))
    (cond
      ((or contaminated? (fx<= key 0))
       (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
       (values #f 'contaminated-or-invalid -1 0.0 "" #f 0 cur-wep cur-pol))
      ((and (fx>= req-cone-mask 0) (not (fx= (fxand req-cone-mask dirty) 0)))
       (atomic-fxbox-fetch-add! (epistemic-decision-collapse-cone-blocks-box dc) 1 (memory-order relaxed))
       (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
       (values #f 'cone-dirty -1 0.0 "" #f req-cone-mask cur-wep cur-pol))
      (else
       (let* ((msk      (epistemic-decision-collapse-mask dc))
              (slab     (epistemic-decision-collapse-slab-u64 dc))
              (bit-base (epistemic-decision-collapse-bit-epochs-base dc))
              (pf64     (epistemic-decision-collapse-slot-probs-f64 dc))
              (seqs     (epistemic-decision-collapse-slot-seqs dc))
              (lvecs    (epistemic-decision-collapse-slot-logits-vecs dc))
              (wtxts    (epistemic-decision-collapse-slot-winner-texts dc))
              (min-bp   (%prob->bp min-confidence))
              (base     (fxand key msk)))
         (let lp ((probe 0 :- :fixnum))
           (if (fx>= probe 8)
             (begin
               (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
               (values #f 'miss -1 0.0 "" #f 0 cur-wep cur-pol))
             (let* ((idx     (fxand (fx+ base probe) msk))
                    (seq-box (vector-ref seqs idx))
                    (wbase   (%slot-word-base idx)))
               ;; Per-slot lock-free seqlock snapshot (up to 4 retries on concurrent writer)
               (let retry ((tries 0 :- :fixnum))
                 (if (fx>= tries 4)
                   (lp (fx+ probe 1))
                   (let ((s1 (atomic-fxbox-ref seq-box (memory-order acquire))))
                     (if (fxodd? s1)
                       (begin
                         (atomic-fxbox-fetch-add! (epistemic-decision-collapse-seqlock-retries-box dc) 1 (memory-order relaxed))
                         (retry (fx+ tries 1)))
                       (let* ((k    (u64vector-ref slab (fx+ wbase +EDC-OFF-KEY+)))
                              (cone (u64vector-ref slab (fx+ wbase +EDC-OFF-CONE+)))
                              (wep  (u64vector-ref slab (fx+ wbase +EDC-OFF-WORLD-EPOCH+)))
                              (pol  (u64vector-ref slab (fx+ wbase +EDC-OFF-POLICY-EPOCH+)))
                              (win  (u64vector-ref slab (fx+ wbase +EDC-OFF-WINNER+)))
                              (pbp  (u64vector-ref slab (fx+ wbase +EDC-OFF-PROB-BP+)))
                              (pf   (f64vector-ref pf64 idx))
                              (wtxt (vector-ref wtxts idx))
                              (lvec (vector-ref lvecs idx))
                              (s2   (atomic-fxbox-ref seq-box (memory-order acquire))))
                         (if (not (fx= s1 s2))
                           (begin
                             (atomic-fxbox-fetch-add! (epistemic-decision-collapse-seqlock-retries-box dc) 1 (memory-order relaxed))
                             (retry (fx+ tries 1)))
                           (cond
                             ((fx= k 0)
                              (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                              (values #f 'miss -1 0.0 "" #f 0 cur-wep cur-pol))
                             ((fx= k key)
                              (cond
                                ((not (fx= pol cur-pol))
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-policy-blocks-box dc) 1 (memory-order relaxed))
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                                 (values #f 'policy-stale -1 0.0 "" #f cone cur-wep cur-pol))
                                ((and (fx>= req-cone-mask 0) (not (fx= cone req-cone-mask)))
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-cone-mismatch-blocks-box dc) 1 (memory-order relaxed))
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                                 (values #f 'cone-mismatch -1 0.0 "" #f cone cur-wep cur-pol))
                                ((not (fx= (fxand cone dirty) 0))
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-cone-blocks-box dc) 1 (memory-order relaxed))
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                                 (values #f 'cone-dirty -1 0.0 "" #f cone cur-wep cur-pol))
                                ((and (not (fx= cone 0))
                                      (not (fx= wep cur-wep))
                                      (not (%cone-bits-fresh? slab bit-base cone wep)))
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-epoch-zombie-blocks-box dc) 1 (memory-order relaxed))
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                                 (values #f 'cone-epoch-stale -1 0.0 "" #f cone cur-wep cur-pol))
                                ((fx< pbp min-bp)
                                 (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                                 (values #f 'below-confidence -1 0.0 "" #f cone cur-wep cur-pol))
                                (else
                                 ;; Post-read epoch/dirty fence eliminating TOCTOU vs concurrent mutation!
                                 (let ((cur-pol2 (atomic-fxbox-ref pol-box (memory-order acquire)))
                                       (dirty2   (atomic-fxbox-ref dir-box (memory-order acquire)))
                                       (cur-wep2 (atomic-fxbox-ref wep-box (memory-order acquire))))
                                   (cond
                                     ((not (fx= pol cur-pol2))
                                      (atomic-fxbox-fetch-add! (epistemic-decision-collapse-policy-blocks-box dc) 1 (memory-order relaxed))
                                      (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                                      (values #f 'policy-stale -1 0.0 "" #f cone cur-wep2 cur-pol2))
                                     ((not (fx= (fxand cone dirty2) 0))
                                      (atomic-fxbox-fetch-add! (epistemic-decision-collapse-cone-blocks-box dc) 1 (memory-order relaxed))
                                      (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                                      (values #f 'cone-dirty -1 0.0 "" #f cone cur-wep2 cur-pol2))
                                     ((and (not (fx= cur-wep2 cur-wep))
                                           (not (fx= cone 0))
                                           (not (%cone-bits-fresh? slab bit-base cone wep)))
                                      (atomic-fxbox-fetch-add! (epistemic-decision-collapse-epoch-zombie-blocks-box dc) 1 (memory-order relaxed))
                                      (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-misses-box dc) 1 (memory-order relaxed))
                                      (values #f 'cone-epoch-stale -1 0.0 "" #f cone cur-wep2 cur-pol2))
                                     (else
                                      (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fast-hits-box dc) 1 (memory-order relaxed))
                                      (values #t 'fast-hit win pf wtxt lvec cone wep pol)))))))
                             (else
                              (lp (fx+ probe 1))))))))))))))))))

;; Confidence-gated TOCTOU-safe L1 -> L0 auto-seal with writer-only SpinLock &
;; per-slot SRFI-230 atomic seqlock (`odd` while writing, `even` on commit).
(def (epistemic-decision-collapse-seal! (dc : epistemic-decision-collapse)
                                        (key : :fixnum)
                                        (cone-mask : :fixnum)
                                        (eval-world-epoch : :fixnum)
                                        (eval-policy-epoch : :fixnum)
                                        (winner : :fixnum)
                                        (prob : :flonum)
                                        (winner-text : :string)
                                        logits-vec
                                        (contaminated? : :boolean := #f)
                                        (seal-threshold-opt #f)) => :boolean
  (with-spin-lock (epistemic-decision-collapse-write-lock dc)
    (lambda ()
      (let* ((cur-wep (atomic-fxbox-ref (epistemic-decision-collapse-world-epoch-box dc) (memory-order acquire)))
             (cur-pol (atomic-fxbox-ref (epistemic-decision-collapse-policy-epoch-box dc) (memory-order acquire)))
             (dirty   (atomic-fxbox-ref (epistemic-decision-collapse-dirty-mask-box dc) (memory-order acquire)))
             (cone    (fxand cone-mask +edc-cone-mask-all+))
             (pbp     (%prob->bp prob))
             (thr-bp  (if (flonum? seal-threshold-opt)
                        (%prob->bp seal-threshold-opt)
                        (epistemic-decision-collapse-seal-threshold-bp dc))))
        (if (or contaminated?
                (fx<= key 0)
                (not (fx= eval-world-epoch cur-wep))
                (not (fx= eval-policy-epoch cur-pol))
                (not (fx= (fxand cone dirty) 0))
                (fx< pbp thr-bp))
          (begin
            (atomic-fxbox-fetch-add! (epistemic-decision-collapse-rejected-seals-box dc) 1 (memory-order relaxed))
            #f)
          (let* ((msk   (epistemic-decision-collapse-mask dc))
                 (slab  (epistemic-decision-collapse-slab-u64 dc))
                 (seqs  (epistemic-decision-collapse-slot-seqs dc))
                 (base  (fxand key msk))
                 ;; Reuse matching slot, first empty slot, or overwrite base slot on saturation
                 (slot  (let lp ((p 0 :- :fixnum)) => :fixnum
                          (if (fx>= p 8)
                            base
                            (let* ((idx (fxand (fx+ base p) msk))
                                   (k   (u64vector-ref slab (fx+ (%slot-word-base idx) +EDC-OFF-KEY+))))
                              (if (or (fx= k 0) (fx= k key))
                                idx
                                (lp (fx+ p 1)))))))
                 (wbase      (%slot-word-base slot))
                 (was-empty? (fx= (u64vector-ref slab (fx+ wbase +EDC-OFF-KEY+)) 0))
                 (seq-box    (vector-ref seqs slot))
                 (s0         (atomic-fxbox-ref seq-box (memory-order relaxed))))
            ;; Seqlock begin: publish odd sequence number before mutating slot
            (atomic-fxbox-set! seq-box (fx+ s0 1) (memory-order release))
            (u64vector-set! slab (fx+ wbase +EDC-OFF-KEY+) key)
            (u64vector-set! slab (fx+ wbase +EDC-OFF-CONE+) cone)
            (u64vector-set! slab (fx+ wbase +EDC-OFF-WORLD-EPOCH+) eval-world-epoch)
            (u64vector-set! slab (fx+ wbase +EDC-OFF-POLICY-EPOCH+) eval-policy-epoch)
            (u64vector-set! slab (fx+ wbase +EDC-OFF-WINNER+) winner)
            (u64vector-set! slab (fx+ wbase +EDC-OFF-PROB-BP+) pbp)
            (f64vector-set! (epistemic-decision-collapse-slot-probs-f64 dc) slot prob)
            (vector-set! (epistemic-decision-collapse-slot-winner-texts dc) slot winner-text)
            (vector-set! (epistemic-decision-collapse-slot-logits-vecs dc) slot logits-vec)
            ;; Seqlock commit: publish even sequence number after all fields are written
            (atomic-fxbox-set! seq-box (fx+ s0 2) (memory-order release))
            (when was-empty?
              (atomic-fxbox-fetch-add! (epistemic-decision-collapse-occupied-count-box dc) 1 (memory-order relaxed)))
            (atomic-fxbox-fetch-add! (epistemic-decision-collapse-auto-seals-box dc) 1 (memory-order relaxed))
            #t))))))

;; Bi-temporal surgical fact retraction (`REQ-EDCYB-2`):
;; Bumps `cur-world-epoch` and ORs `fact-mask` into `dirty-mask`.
;; Zero unrelated slots are evicted!
(def (epistemic-decision-collapse-retract-facts! (dc : epistemic-decision-collapse)
                                                 (fact-mask : :fixnum)) => :fixnum
  (with-spin-lock (epistemic-decision-collapse-write-lock dc)
    (lambda ()
      (let* ((wep-box (epistemic-decision-collapse-world-epoch-box dc))
             (dir-box (epistemic-decision-collapse-dirty-mask-box dc))
             (new-wep (fx+ (atomic-fxbox-ref wep-box (memory-order acquire)) 1))
             (new-dir (fxior (atomic-fxbox-ref dir-box (memory-order acquire))
                             (fxand fact-mask +edc-cone-mask-all+))))
        (atomic-fxbox-set! dir-box new-dir (memory-order release))
        (atomic-fxbox-set! wep-box new-wep (memory-order release))
        (atomic-fxbox-fetch-add! (epistemic-decision-collapse-surgical-retracts-box dc) 1 (memory-order relaxed))
        new-wep))))

;; Bi-temporal causal fact mutation / repair (`REQ-BZCS-1` / Defect M34a closure):
;; Atomically advances `cur-world-epoch`, stamps `bit-epochs[b] := new-world-epoch`
;; for every set bit `b` in `fact-mask`, and clears `fact-mask` from `dirty-mask`.
;; Permanently tombstones all pre-mutation L0 slots intersecting `fact-mask` (`0`
;; zombie resurrections!) while preserving 100% of disjoint-cone L0 slots!
(def (epistemic-decision-collapse-commit-fact-change! (dc : epistemic-decision-collapse)
                                                      (fact-mask : :fixnum)) => :fixnum
  (with-spin-lock (epistemic-decision-collapse-write-lock dc)
    (lambda ()
      (let* ((wep-box (epistemic-decision-collapse-world-epoch-box dc))
             (dir-box (epistemic-decision-collapse-dirty-mask-box dc))
             (clean-m (fxand fact-mask +edc-cone-mask-all+))
             (new-wep (fx+ (atomic-fxbox-ref wep-box (memory-order acquire)) 1))
             (new-dir (fxand (atomic-fxbox-ref dir-box (memory-order acquire))
                             (fxnot clean-m))))
        ;; Stamp per-bit causal epochs BEFORE clearing dirty bits so lock-free
        ;; readers never see a window where dirty=0 and bit-epoch is still old!
        (%stamp-bit-epochs! (epistemic-decision-collapse-slab-u64 dc)
                            (epistemic-decision-collapse-bit-epochs-base dc)
                            clean-m
                            new-wep)
        (atomic-fxbox-set! wep-box new-wep (memory-order release))
        (atomic-fxbox-set! dir-box new-dir (memory-order release))
        (atomic-fxbox-fetch-add! (epistemic-decision-collapse-fact-mutations-box dc) 1 (memory-order relaxed))
        new-wep))))

;; Clear dirty bits after verification:
;;   - `mutated? = #f` (default): fact confirmed UNCHANGED -> restores pre-retract slots.
;;   - `mutated? = #t`: fact CHANGED/REPAIRED -> delegates to `commit-fact-change!`
;;     (stamping `bit-epochs[b]` so pre-mutation slots never resurrect!).
(def (epistemic-decision-collapse-reverify-facts! (dc : epistemic-decision-collapse)
                                                  (fact-mask : :fixnum)
                                                  (mutated? : :boolean := #f)) => :fixnum
  (if mutated?
    (epistemic-decision-collapse-commit-fact-change! dc fact-mask)
    (with-spin-lock (epistemic-decision-collapse-write-lock dc)
      (lambda ()
        (let* ((wep-box (epistemic-decision-collapse-world-epoch-box dc))
               (dir-box (epistemic-decision-collapse-dirty-mask-box dc))
               (new-wep (fx+ (atomic-fxbox-ref wep-box (memory-order acquire)) 1))
               (new-dir (fxand (atomic-fxbox-ref dir-box (memory-order acquire))
                               (fxnot (fxand fact-mask +edc-cone-mask-all+)))))
          (atomic-fxbox-set! wep-box new-wep (memory-order release))
          (atomic-fxbox-set! dir-box new-dir (memory-order release))
          new-wep)))))

;; Bump semantic serving-policy epoch on `.data/config/interface.ss` hot-reload.
(def (epistemic-decision-collapse-bump-policy-epoch! (dc : epistemic-decision-collapse)) => :fixnum
  (with-spin-lock (epistemic-decision-collapse-write-lock dc)
    (lambda ()
      (let* ((pol-box (epistemic-decision-collapse-policy-epoch-box dc))
             (new-pol (fx+ (atomic-fxbox-ref pol-box (memory-order acquire)) 1)))
        (atomic-fxbox-set! pol-box new-pol (memory-order release))
        (atomic-fxbox-fetch-add! (epistemic-decision-collapse-policy-bumps-box dc) 1 (memory-order relaxed))
        new-pol))))

(def (epistemic-decision-collapse-record-eval! (dc : epistemic-decision-collapse)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (epistemic-decision-collapse-metal-evals-box dc) 1 (memory-order relaxed)) 1))

(def (epistemic-decision-collapse-record-escalation! (dc : epistemic-decision-collapse)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (epistemic-decision-collapse-escalations-box dc) 1 (memory-order relaxed)) 1))

(def (epistemic-decision-collapse-reset! (dc : epistemic-decision-collapse))
  (with-spin-lock (epistemic-decision-collapse-write-lock dc)
    (lambda ()
      (let ((cap      (epistemic-decision-collapse-cap dc))
            (slab     (epistemic-decision-collapse-slab-u64 dc))
            (bit-base (epistemic-decision-collapse-bit-epochs-base dc))
            (seqs     (epistemic-decision-collapse-slot-seqs dc))
            (lvecs    (epistemic-decision-collapse-slot-logits-vecs dc))
            (wtxts    (epistemic-decision-collapse-slot-winner-texts dc)))
        (let lp ((i 0 :- :fixnum))
          (when (fx< i cap)
            (let* ((sb (vector-ref seqs i))
                   (s0 (atomic-fxbox-ref sb (memory-order relaxed)))
                   (wb (%slot-word-base i)))
              (atomic-fxbox-set! sb (fx+ s0 1) (memory-order release))
              (u64vector-set! slab (fx+ wb +EDC-OFF-KEY+) 0)
              (vector-set! lvecs i #f)
              (vector-set! wtxts i "")
              (atomic-fxbox-set! sb (fx+ s0 2) (memory-order release))
              (lp (fx+ i 1)))))
        (let lp-b ((b 0 :- :fixnum))
          (when (fx< b +EDC-CONE-BITS+)
            (u64vector-set! slab (fx+ bit-base b) 0)
            (lp-b (fx+ b 1))))
        (atomic-fxbox-set! (epistemic-decision-collapse-occupied-count-box dc) 0 (memory-order release))
        (atomic-fxbox-set! (epistemic-decision-collapse-dirty-mask-box dc) 0 (memory-order release))
        (let ((wep-box (epistemic-decision-collapse-world-epoch-box dc)))
          (atomic-fxbox-set! wep-box (fx+ (atomic-fxbox-ref wep-box (memory-order acquire)) 1) (memory-order release)))
        #t))))

(def (epistemic-decision-collapse-safe? (dc : epistemic-decision-collapse)) => :boolean
  (and (fx= (atomic-fxbox-ref (epistemic-decision-collapse-stale-serves-box dc) (memory-order acquire)) 0)
       (fx>= (epistemic-decision-collapse-world-epoch dc) 1)
       (fx>= (epistemic-decision-collapse-policy-epoch dc) 1)
       (fx<= (atomic-fxbox-ref (epistemic-decision-collapse-occupied-count-box dc) (memory-order acquire))
             (epistemic-decision-collapse-cap dc))))

(def (epistemic-decision-collapse-telemetry (dc : epistemic-decision-collapse))
  `((capacity             . ,(epistemic-decision-collapse-cap dc))
    (occupied             . ,(atomic-fxbox-ref (epistemic-decision-collapse-occupied-count-box dc) (memory-order acquire)))
    (world-epoch          . ,(epistemic-decision-collapse-world-epoch dc))
    (policy-epoch         . ,(epistemic-decision-collapse-policy-epoch dc))
    (dirty-mask           . ,(epistemic-decision-collapse-dirty-mask dc))
    (fast-hits            . ,(atomic-fxbox-ref (epistemic-decision-collapse-fast-hits-box dc) (memory-order acquire)))
    (fast-misses          . ,(atomic-fxbox-ref (epistemic-decision-collapse-fast-misses-box dc) (memory-order acquire)))
    (metal-evals          . ,(atomic-fxbox-ref (epistemic-decision-collapse-metal-evals-box dc) (memory-order acquire)))
    (auto-seals           . ,(atomic-fxbox-ref (epistemic-decision-collapse-auto-seals-box dc) (memory-order acquire)))
    (rejected-seals       . ,(atomic-fxbox-ref (epistemic-decision-collapse-rejected-seals-box dc) (memory-order acquire)))
    (escalations          . ,(atomic-fxbox-ref (epistemic-decision-collapse-escalations-box dc) (memory-order acquire)))
    (surgical-retracts    . ,(atomic-fxbox-ref (epistemic-decision-collapse-surgical-retracts-box dc) (memory-order acquire)))
    (fact-mutations       . ,(atomic-fxbox-ref (epistemic-decision-collapse-fact-mutations-box dc) (memory-order acquire)))
    (epoch-zombie-blocks  . ,(atomic-fxbox-ref (epistemic-decision-collapse-epoch-zombie-blocks-box dc) (memory-order acquire)))
    (cone-mismatch-blocks . ,(atomic-fxbox-ref (epistemic-decision-collapse-cone-mismatch-blocks-box dc) (memory-order acquire)))
    (seqlock-retries      . ,(atomic-fxbox-ref (epistemic-decision-collapse-seqlock-retries-box dc) (memory-order acquire)))
    (cone-blocks          . ,(atomic-fxbox-ref (epistemic-decision-collapse-cone-blocks-box dc) (memory-order acquire)))
    (policy-blocks        . ,(atomic-fxbox-ref (epistemic-decision-collapse-policy-blocks-box dc) (memory-order acquire)))
    (policy-bumps         . ,(atomic-fxbox-ref (epistemic-decision-collapse-policy-bumps-box dc) (memory-order acquire)))
    (stale-serves         . ,(atomic-fxbox-ref (epistemic-decision-collapse-stale-serves-box dc) (memory-order acquire)))
    (safe?                . ,(epistemic-decision-collapse-safe? dc))))

;; Implement `Std.Protocols` `TelemetryObservable` (`telemetry-walist`)!
(defmethod {telemetry-walist epistemic-decision-collapse}
  (lambda (self)
    (let ((rows (epistemic-decision-collapse-telemetry self)))
      (walist (map (lambda (kv) (cons (symbol->string (car kv)) (cdr kv))) rows)))))

;; Native `:clan/poo/type` sealed `Record` + `Function.` contract for the engine
(define-type (EpistemicDecisionCollapseSlabType @ Type.)
  identity: 'std/epistemic-decision-collapse-slab
  .element?: epistemic-decision-collapse?)

(define-type (CollapseAlistType @ Type.)
  identity: 'std/epistemic-decision-collapse-alist
  .element?: list?)

(define-type EpistemicDecisionCollapseEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'epistemic-decision-collapse)]
                     implementation-name: [Symbol]
                     complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)]
                     zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [CollapseAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [Object] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [Object] outputs: [List])]
                     execute: [(.cc Function. inputs: [Object] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     make-slab: [(.cc Function. inputs: [PositiveInt UnitIntervalReal] outputs: [EpistemicDecisionCollapseSlabType])]
                     canonical-key: [(.cc Function. inputs: [String String String (List String) String String PositiveInt] outputs: [Integer])]
                     fact-mask: [(.cc Function. inputs: [(List String)] outputs: [NonNegativeInt])]
                     lookup!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType Integer UnitIntervalReal Bool] outputs: [Bool])]
                     lookup-fast: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType Integer NonNegativeInt Bool] outputs: [Integer])]
                     seal!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType Integer NonNegativeInt PositiveInt PositiveInt NonNegativeInt UnitIntervalReal String Object Bool Object] outputs: [Bool])]
                     retract-facts!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType NonNegativeInt] outputs: [PositiveInt])]
                     reverify-facts!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType NonNegativeInt] outputs: [PositiveInt])]
                     commit-fact-change!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType NonNegativeInt] outputs: [PositiveInt])]
                     bump-policy-epoch!: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType] outputs: [PositiveInt])]
                     safe?: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType] outputs: [Bool])]
                     telemetry: [(.cc Function. inputs: [EpistemicDecisionCollapseSlabType] outputs: [CollapseAlistType])])
             EngineProtocolContract)
       identity: 'std/epistemic-decision-collapse-engine
       sealed: #t))

;; POO `AlgorithmContract` & sealed `Record`+`Function.` conforming engine prototype
;; composed via native `.mix` over `AlgorithmEngineBase.` (zero ASCII digits in symbols)
(def EpistemicDecisionCollapseEngine.
  (.mix
    (.o feature-name: 'epistemic-decision-collapse
        implementation-name: 'bitemporal-zombie-free-seqlock-still-slab
        complexity-class: 'O-const
        zero-ffi?: #t
        zero-ulp-exact?: #t
        make-slab: epistemic-decision-collapse-create
        canonical-key: decision-collapse-canonical-key
        fact-mask: decision-collapse-fact-labels->cone-mask
        lookup!: epistemic-decision-collapse-lookup!
        lookup-fast: epistemic-decision-collapse-lookup-fast
        seal!: epistemic-decision-collapse-seal!
        retract-facts!: epistemic-decision-collapse-retract-facts!
        reverify-facts!: epistemic-decision-collapse-reverify-facts!
        commit-fact-change!: epistemic-decision-collapse-commit-fact-change!
        bump-policy-epoch!: epistemic-decision-collapse-bump-policy-epoch!
        safe?: epistemic-decision-collapse-safe?
        telemetry: epistemic-decision-collapse-telemetry)
    AlgorithmEngineBase.))

;; Pure `.mix` derivation helper enforcing sealed `EpistemicDecisionCollapseEngineContract`
(def (derive-epistemic-decision-collapse-engine overlay)
  (let ((derived (.mix overlay EpistemicDecisionCollapseEngine.)))
    (unless (element? EpistemicDecisionCollapseEngineContract derived)
      (error "derived collapse engine violates EpistemicDecisionCollapseEngineContract" derived))
    derived))

;; -------------------------------------------------------------------------
;; ADR-0201 / ADR-0203 Tracked CLOS-MOP Specialization (`defmethod/tracked`)
;; -------------------------------------------------------------------------

(def (%ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicDecisionCollapseEngine.)) ctx)
  (qualifier contract-and)
  (let ((rc  (%ctx-get ctx 'req-cone-mask 0))
        (sc  (%ctx-get ctx 'slot-cone-mask 0))
        (dm  (%ctx-get ctx 'dirty-mask 0))
        (spe (%ctx-get ctx 'slot-policy-epoch 1))
        (cpe (%ctx-get ctx 'cur-policy-epoch 1))
        (swe (%ctx-get ctx 'slot-world-epoch 1))
        (mbe (%ctx-get ctx 'max-cone-bit-epoch 0)))
    (and (fx= rc sc)
         (fx= (fxand rc dm) 0)
         (fx= (fxand sc dm) 0)
         (fx= spe cpe)
         (fx>= swe mbe))))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicDecisionCollapseEngine.)))
  (qualifier policy-append)
  '(bitemporal-per-bit-causal-epochs
    srfi-atomic-seqlock-still-slab
    req-cone-symmetry-firewall
    lockfree-tier-zero-lookup))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicDecisionCollapseEngine.))
                                      (regime (prototype PostBandwidthServingRegime.)))
  '((strategy . lockfree-seqlock-l0-before-metal)
    (zero-gpu-l0? . #t)
    (per-bit-zombie-guard? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicDecisionCollapseEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . zero-probe-bypass-to-l1-or-l3)
    (zero-gpu-l0? . #f)
    (per-bit-zombie-guard? . #t)))
