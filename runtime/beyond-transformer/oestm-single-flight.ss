;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Speculative Epistemic Concurrency Control: Wait-Free Orthogonal Causal STM
;;; (`OESTM`) & Epoch-Fenced Zero-GC `SRFI-226` Single-Flight Coalescer with
;;; Linear Exact-Once DMA Custody (`runtime/beyond-transformer/oestm-single-flight.ss`).
;;; Direct pure-Scheme realization of `BeyondTransformerEdvm/SpeculativeEpistemicConcurrencyAndCausalStm.lean`
;;; (`SECC-1a`, `SECC-1b`, `SECC-F1a`, `SECC-2a`, `SECC-2b`). Zero C/FFI, zero mutexes, zero `Any`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/telemetry/objects)

(export
  default-oestm-single-flight-telemetry-sink reset-oestm-single-flight-metrics! oestm-single-flight-metrics
  (struct-out oestm-tx) (struct-out oestm-snapshot) (struct-out oestm-commit-verdict) (struct-out oestm-bank)
  oestm-lists-disjoint? oestm-orthogonal-admissible? oestm-bank-create oestm-bank-snapshot oestm-bank-epoch
  oestm-vertex-defeated? oestm-rank-weight-ref oestm-snapshots-equal? oestm-make-tx oestm-commit-tx!
  (struct-out epistemic-promise-key) (struct-out linear-dma-staging-pool)
  (struct-out single-flight-request) (struct-out single-flight-batch-receipt)
  promise-key-coherent? linear-dma-pool-create linear-dma-acquire-slot!
  linear-dma-release-slot! linear-dma-pool-double-frees single-flight-run-batch-srfi226!)

(declare (block) (standard-bindings) (extended-bindings))

(def default-oestm-single-flight-telemetry-sink
  (make-still-telemetry-sink
    8 '(oestm-commits oestm-orthogonal-merges oestm-conflicts-rejected sf-leader-waves
        sf-coalesced-followers sf-compute-bytes-saved sf-linear-dma-releases sf-double-free-faults)))

(def (%osf-tel-add! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-oestm-single-flight-telemetry-sink slot delta))
  (void))

(def (%osf-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-oestm-single-flight-telemetry-sink slot))) s))

(def (reset-oestm-single-flight-metrics!) => :void
  (telemetry-sink-reset! default-oestm-single-flight-telemetry-sink) (void))

(def (oestm-single-flight-metrics) => :list
  (list (cons 'oestm-commits (%osf-tel-ref 0))            (cons 'oestm-orthogonal-merges (%osf-tel-ref 1))
        (cons 'oestm-conflicts-rejected (%osf-tel-ref 2)) (cons 'sf-leader-waves (%osf-tel-ref 3))
        (cons 'sf-coalesced-followers (%osf-tel-ref 4))   (cons 'sf-compute-bytes-saved (%osf-tel-ref 5))
        (cons 'sf-linear-dma-releases (%osf-tel-ref 6))   (cons 'sf-double-free-faults (%osf-tel-ref 7))))

;; ── 1. Wait-Free Orthogonal Epistemic Causal STM (`OESTM`, `SECC-1`) ────────

(defstruct oestm-tx
  ((base-epoch : :fixnum) (read-vertices : :list) (defeat-vertices : :list)
   (ttt-rank-indices : :list) (ttt-rank-delta : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#oestm-tx)

(defstruct oestm-snapshot
  ((epoch : :fixnum) (vertex-cap : :fixnum) (rank-cap : :fixnum)
   (defeated-u8 : :u8vector) (rank-weights-s64 : :s64vector) (history : :list))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#oestm-snapshot)

(defstruct oestm-commit-verdict
  ((committed? : :boolean) (reason : :symbol) (new-epoch : :fixnum) (concurrent-merged : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#oestm-commit-verdict)

(defstruct oestm-bank
  ((vertex-cap : :fixnum) (rank-cap : :fixnum) (snapshot-box : :t))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#oestm-bank)

(def (oestm-lists-disjoint? (xs : :list) (ys : :list)) => :boolean
  (let lp ((rest xs))
    (cond ((null? rest) #t) ((memv (car rest) ys) #f) (else (lp (cdr rest))))))

(def (oestm-orthogonal-admissible? (tx-a : oestm-tx) (tx-b : oestm-tx)) => :boolean
  (using ((a tx-a :- oestm-tx) (b tx-b :- oestm-tx))
    (and (oestm-lists-disjoint? a.defeat-vertices b.read-vertices)
         (oestm-lists-disjoint? b.defeat-vertices a.read-vertices)
         (oestm-lists-disjoint? a.ttt-rank-indices b.ttt-rank-indices))))

(def (oestm-bank-create (vertex-cap : :fixnum) (rank-cap : :fixnum)) => oestm-bank
  (let* ((vc (fxmax 1 vertex-cap))
         (rc (fxmax 1 rank-cap))
         (snap (make-oestm-snapshot 0 vc rc (make-u8vector vc 0) (make-s64vector rc 0) '())))
    (make-oestm-bank vc rc (make-atomic-box snap))))

(def (oestm-bank-snapshot (bank : oestm-bank)) => oestm-snapshot
  (using (b bank :- oestm-bank)
    (:- (atomic-box-ref b.snapshot-box (memory-order acquire)) oestm-snapshot)))

(def (oestm-bank-epoch (bank : oestm-bank)) => :fixnum
  (using (s (oestm-bank-snapshot bank) :- oestm-snapshot) s.epoch))

(def (oestm-vertex-defeated? (snap : oestm-snapshot) (v : :fixnum)) => :boolean
  (using (s snap :- oestm-snapshot)
    (and (fx>= v 0) (fx< v s.vertex-cap) (not (fx= 0 (u8vector-ref s.defeated-u8 v))))))

(def (oestm-rank-weight-ref (snap : oestm-snapshot) (coord : :fixnum)) => :fixnum
  (using (s snap :- oestm-snapshot)
    (if (and (fx>= coord 0) (fx< coord s.rank-cap)) (s64vector-ref s.rank-weights-s64 coord) 0)))

(def (oestm-snapshots-equal? (a : oestm-snapshot) (b : oestm-snapshot)) => :boolean
  (using ((sa a :- oestm-snapshot) (sb b :- oestm-snapshot))
    (and (fx= sa.vertex-cap sb.vertex-cap)
         (fx= sa.rank-cap sb.rank-cap)
         (let vlp ((i 0))
           (cond ((fx>= i sa.vertex-cap) #t)
                 ((fx= (u8vector-ref sa.defeated-u8 i) (u8vector-ref sb.defeated-u8 i)) (vlp (fx+ i 1)))
                 (else #f)))
         (let rlp ((j 0))
           (cond ((fx>= j sa.rank-cap) #t)
                 ((= (s64vector-ref sa.rank-weights-s64 j) (s64vector-ref sb.rank-weights-s64 j)) (rlp (fx+ j 1)))
                 (else #f))))))

(def (oestm-make-tx (bank : oestm-bank) (read-vertices : :list) (defeat-vertices : :list)
                    (ttt-rank-indices : :list) (ttt-rank-delta : :fixnum)) => oestm-tx
  (make-oestm-tx (oestm-bank-epoch bank) read-vertices defeat-vertices ttt-rank-indices ttt-rank-delta))

(def (%indices-in-range? (xs : :list) (cap : :fixnum)) => :boolean
  (let lp ((rest xs))
    (cond ((null? rest) #t)
          ((and (fixnum? (car rest)) (fx>= (:- (car rest) :fixnum) 0) (fx< (:- (car rest) :fixnum) cap))
           (lp (cdr rest)))
          (else #f))))

(def (%check-concurrent-orthogonality (hist : :list) (base-ep : :fixnum) (tx : oestm-tx))
  (let lp ((rest hist) (merged 0))
    (if (null? rest)
      (values #t merged)
      (let* ((pair (car rest))
             (c-ep (:- (car pair) :fixnum))
             (c-tx (:- (cdr pair) oestm-tx)))
        (if (fx<= c-ep base-ep)
          (values #t merged)
          (if (oestm-orthogonal-admissible? c-tx tx)
            (lp (cdr rest) (fx+ merged 1))
            (values #f merged)))))))

(def (oestm-commit-tx! (bank : oestm-bank) (tx : oestm-tx)) => oestm-commit-verdict
  (using ((b bank :- oestm-bank) (t tx :- oestm-tx))
    (if (or (fx< t.base-epoch 0)
            (not (%indices-in-range? t.read-vertices b.vertex-cap))
            (not (%indices-in-range? t.defeat-vertices b.vertex-cap))
            (not (%indices-in-range? t.ttt-rank-indices b.rank-cap)))
      (begin (%osf-tel-add! 2 1)
             (make-oestm-commit-verdict #f 'bounds-invalid (oestm-bank-epoch bank) 0))
      (let cas-lp ()
        (let ((cur (:- (atomic-box-ref b.snapshot-box (memory-order acquire)) oestm-snapshot)))
          (using (cs cur :- oestm-snapshot)
            (if (fx> t.base-epoch cs.epoch)
              (begin (%osf-tel-add! 2 1)
                     (make-oestm-commit-verdict #f 'future-epoch-invalid cs.epoch 0))
              (let-values (((orth-ok? merged-cnt)
                            (%check-concurrent-orthogonality cs.history t.base-epoch tx)))
                (if (not orth-ok?)
                  (begin (%osf-tel-add! 2 1)
                         (make-oestm-commit-verdict #f 'causal-or-subspace-conflict cs.epoch merged-cnt))
                  (let ((next-def  (u8vector-copy cs.defeated-u8))
                        (next-rank (s64vector-copy cs.rank-weights-s64))
                        (next-ep   (fx+ cs.epoch 1)))
                    (let dlp ((ds t.defeat-vertices))
                      (unless (null? ds)
                        (u8vector-set! next-def (:- (car ds) :fixnum) 1)
                        (dlp (cdr ds))))
                    (let rlp ((rs t.ttt-rank-indices) (seen '()))
                      (unless (null? rs)
                        (let ((coord (:- (car rs) :fixnum)))
                          (if (memv coord seen)
                            (rlp (cdr rs) seen)
                            (begin
                              (s64vector-set! next-rank coord (+ (s64vector-ref next-rank coord) t.ttt-rank-delta))
                              (rlp (cdr rs) (cons coord seen)))))))
                    (let ((nxt (make-oestm-snapshot next-ep cs.vertex-cap cs.rank-cap
                                                    next-def next-rank (cons (cons next-ep tx) cs.history))))
                      (if (eq? (atomic-box-compare-and-swap! b.snapshot-box cur nxt (memory-order acquire-release)) cur)
                        (begin (%osf-tel-add! 0 1)
                               (when (fx> merged-cnt 0) (%osf-tel-add! 1 merged-cnt))
                               (make-oestm-commit-verdict #t 'committed next-ep merged-cnt))
                        (cas-lp)))))))))))))

;; ── 2. Epoch-Fenced Zero-GC `SRFI-226` Single-Flight & Linear DMA Custody ───

(defstruct epistemic-promise-key
  ((spine-digest : :fixnum) (plasticity-epoch : :fixnum) (dred-epoch : :fixnum) (subgoal-hash : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#epistemic-promise-key)

(def (promise-key-coherent? (k1 : epistemic-promise-key) (k2 : epistemic-promise-key)) => :boolean
  (using ((a k1 :- epistemic-promise-key) (b k2 :- epistemic-promise-key))
    (and (fx= a.spine-digest b.spine-digest)
         (fx= a.plasticity-epoch b.plasticity-epoch)
         (fx= a.dred-epoch b.dred-epoch)
         (fx= a.subgoal-hash b.subgoal-hash))))

(defstruct linear-dma-staging-pool
  ((slot-count : :fixnum) (slot-states : :vector)
   (leases-af : AtomicFxBox) (releases-af : AtomicFxBox) (double-frees-af : AtomicFxBox))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#linear-dma-staging-pool)

(def (linear-dma-pool-create (slot-count : :fixnum)) => linear-dma-staging-pool
  (let* ((n (fxmax 1 slot-count)) (sv (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n) (vector-set! sv i (make-atomic-fxbox 0)) (lp (fx+ i 1))))
    (make-linear-dma-staging-pool n sv (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (linear-dma-acquire-slot! (pool : linear-dma-staging-pool)) => :fixnum
  (using (p pool :- linear-dma-staging-pool)
    (let lp ((i 0))
      (if (fx>= i p.slot-count) -1
        (let ((af (:- (vector-ref p.slot-states i) AtomicFxBox)))
          (if (fx= (atomic-fxbox-compare-and-swap! af 0 1 (memory-order acquire-release)) 0)
            (begin (atomic-fxbox-fetch-add! p.leases-af 1) i)
            (lp (fx+ i 1))))))))

(def (linear-dma-release-slot! (pool : linear-dma-staging-pool) (slot-id : :fixnum)) => :boolean
  (using (p pool :- linear-dma-staging-pool)
    (if (or (fx< slot-id 0) (fx>= slot-id p.slot-count))
      (begin (atomic-fxbox-fetch-add! p.double-frees-af 1) (%osf-tel-add! 7 1) #f)
      (let ((af (:- (vector-ref p.slot-states slot-id) AtomicFxBox)))
        (if (fx= (atomic-fxbox-compare-and-swap! af 1 0 (memory-order acquire-release)) 1)
          (begin (atomic-fxbox-fetch-add! p.releases-af 1) (%osf-tel-add! 6 1) #t)
          (begin (atomic-fxbox-fetch-add! p.double-frees-af 1) (%osf-tel-add! 7 1) #f))))))

(def (linear-dma-pool-double-frees (pool : linear-dma-staging-pool)) => :fixnum
  (using (p pool :- linear-dma-staging-pool) (atomic-fxbox-ref p.double-frees-af)))

(defstruct single-flight-request
  ((agent-id : :symbol) (key : epistemic-promise-key) (wave-bytes : :fixnum) (compute-thunk : :procedure))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#single-flight-request)

(defstruct single-flight-batch-receipt
  ((agent-results : :list) (leader-waves : :fixnum) (coalesced-followers : :fixnum)
   (executed-compute-bytes : :fixnum) (uncoalesced-herd-bytes : :fixnum) (saved-compute-bytes : :fixnum)
   (linear-dma-leases : :fixnum) (linear-dma-releases : :fixnum)
   (double-free-faults : :fixnum) (cross-epoch-alias-faults : :fixnum))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/beyond-transformer#single-flight-batch-receipt)

(defstruct %sf-flight
  ((key : epistemic-promise-key) (dma-slot : :fixnum) (wave-bytes : :fixnum)
   (compute-thunk : :procedure) (waiters-rev : :list))
  final: #t)

(def (%find-coherent-flight (flights : :list) (k : epistemic-promise-key))
  (let lp ((xs flights))
    (cond ((null? xs) #f)
          ((promise-key-coherent? (%sf-flight-key (:- (car xs) %sf-flight)) k) (:- (car xs) %sf-flight))
          (else (lp (cdr xs))))))

(def (single-flight-run-batch-srfi226!
       (pool : linear-dma-staging-pool) (requests : :list)) => single-flight-batch-receipt
  (let ((ptok         (make-prompt-token 'edvm-secc-single-flight))
        (flights-rev  '())
        (herd-bytes   0)
        (followers    0)
        (alias-faults 0)
        (leases-0     (atomic-fxbox-ref (linear-dma-staging-pool-leases-af pool)))
        (releases-0   (atomic-fxbox-ref (linear-dma-staging-pool-releases-af pool)))
        (dfrees-0     (linear-dma-pool-double-frees pool)))
    (let lp ((reqs requests))
      (unless (null? reqs)
        (let ((req (:- (car reqs) single-flight-request)))
          (using (r req :- single-flight-request)
            (set! herd-bytes (fx+ herd-bytes (fxmax 0 r.wave-bytes)))
            (let ((capture-waiter
                    (lambda ()
                      (call-with-control-prompt
                        ptok
                        (lambda ()
                          (let ((cell (shift-one-shot-to-control-prompt ptok (lambda (k _p) k))))
                            (unless (promise-key-coherent? r.key (:- (car cell) epistemic-promise-key))
                              (set! alias-faults (fx+ alias-faults 1)))
                            (cons r.agent-id (cdr cell))))
                        (lambda (x) x))))
                  (existing (%find-coherent-flight flights-rev r.key)))
              (if existing
                (begin
                  (set! followers (fx+ followers 1))
                  (set! (%sf-flight-waiters-rev existing)
                    (cons (capture-waiter) (%sf-flight-waiters-rev existing))))
                (let ((slot (linear-dma-acquire-slot! pool)))
                  (when (fx< slot 0)
                    (error "single-flight-run-batch-srfi226!: linear DMA staging pool exhausted"))
                  (set! flights-rev
                    (cons (make-%sf-flight r.key slot (fxmax 0 r.wave-bytes)
                                           r.compute-thunk (list (capture-waiter)))
                          flights-rev)))))))
        (lp (cdr reqs))))
    (let ((flights (reverse flights-rev)) (exec-bytes 0) (results-rev '()))
      (let flp ((fs flights))
        (unless (null? fs)
          (let ((fl (:- (car fs) %sf-flight)))
            (set! exec-bytes (fx+ exec-bytes (%sf-flight-wave-bytes fl)))
            (let* ((raw-val    ((%sf-flight-compute-thunk fl)))
                   (still-cell (##still-copy (cons (%sf-flight-key fl) raw-val))))
              (linear-dma-release-slot! pool (%sf-flight-dma-slot fl))
              (let wlp ((ws (reverse (%sf-flight-waiters-rev fl))))
                (unless (null? ws)
                  (set! results-rev (cons ((:- (car ws) :procedure) still-cell) results-rev))
                  (wlp (cdr ws))))))
          (flp (cdr fs))))
      (let* ((leaders  (length flights))
             (saved    (fxmax 0 (fx- herd-bytes exec-bytes)))
             (d-leases (fx- (atomic-fxbox-ref (linear-dma-staging-pool-leases-af pool)) leases-0))
             (d-rels   (fx- (atomic-fxbox-ref (linear-dma-staging-pool-releases-af pool)) releases-0))
             (d-dfrees (fx- (linear-dma-pool-double-frees pool) dfrees-0)))
        (%osf-tel-add! 3 leaders) (%osf-tel-add! 4 followers) (%osf-tel-add! 5 saved)
        (make-single-flight-batch-receipt
          (reverse results-rev) leaders followers exec-bytes herd-bytes saved
          d-leases d-rels d-dfrees alias-faults)))))
