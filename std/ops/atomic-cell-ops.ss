;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Tier-1 lock-free atomic fixnum counters, 3-state one-shot continuation
;;; cells (`live`, `consumed`, `multishot`), 60-bit inline atomic continuation
;;; header codec, and tri-domain QSBR reclamation gate backed unconditionally
;;; by native Gerbil `:std/sync/atomic`.
;;;
;;; Strictly ZERO Kontinuum upward imports, ZERO C/FFI, ZERO raw mutexes.

(import :std/sync/atomic)

(export make-fx-counter
        fx-counter-ref
        fx-counter-set!
        fx-counter-ref-sc
        fx-counter-set-sc!
        fx-counter-cas!
        fx-counter-add!
        fx-counter-max!
        atomic-box-update!
        atomic-box-update/old!
        atomic-box-update/values!
        atomic-box-take!
        atomic-box-try-set-once!
        atomic-box-try-transition!
        atomic-box-get-or-init!
        atomic-box-replace!
        atomic-box-max!
        atomic-fxbox-update!
        atomic-fxbox-update/old!
        atomic-fxbox-update/values!
        atomic-fxbox-xor!
        atomic-fxbox-max!
        atomic-fxbox-min!
        atomic-fxbox-take-flag!
        atomic-fxbox-try-transition!
        ;; Wait-free atomic fixnum counter vectors (telemetry / stats single authority)
        make-atomic-fx-vector
        atomic-fx-vector-ref
        atomic-fx-vector-set!
        atomic-fx-vector-fetch-add!
        atomic-fx-vector-add!
        atomic-fx-vector-max!
        atomic-fx-vector-min!
        ;; Wait-free copy-on-write immutable hash registry backed by `atomic-box`
        atomic-cow-hash-put!
        atomic-cow-hash-get
        atomic-cow-hash-keys
        make-oneshot-cell
        oneshot-cell-state
        oneshot-cell-claim!
        oneshot-cell-promote!
        ;; Unified 60-bit inline atomic continuation header word
        ;; (`state:2 | mode:1 | dirty:1 | gen:12 | epoch:44`, fits Gambit fixnum < 2^60).
        +CONT-STATE-PENDING+
        +CONT-STATE-RESUMED+
        +CONT-STATE-ABORTED+
        +CONT-STATE-CLONING+
        +CONT-MODE-ONE-SHOT+
        +CONT-MODE-MULTI-SHOT+
        +CONT-GEN-MASK+
        +CONT-EPOCH-MASK+
        cont-word-pack
        cont-word-state
        cont-word-mode
        cont-word-dirty?
        cont-word-gen
        cont-word-epoch
        cont-word-next-gen
        cont-word-with-state
        cont-word-mark-dirty
        cont-word-promote-pending
        ;; Tri-domain QSBR reclamation gate (CPU + GPU + parked continuations)
        qsbr-tri-domain-reclaimable?)

(declare (block) (standard-bindings) (extended-bindings))

(def +CELL-LIVE+      0)
(def +CELL-CONSUMED+  1)
(def +CELL-MULTISHOT+ 2)

(def +CONT-STATE-PENDING+    0)
(def +CONT-STATE-RESUMED+    1)
(def +CONT-STATE-ABORTED+    2)
(def +CONT-STATE-CLONING+    3)
(def +CONT-MODE-ONE-SHOT+    0)
(def +CONT-MODE-MULTI-SHOT+  1)
(def +CONT-GEN-MASK+         #xFFF)
(def +CONT-EPOCH-MASK+       #xFFFFFFFFFFF)

;; Exact 60-bit unboxed header codec.
(def (cont-word-pack (state : :fixnum)
                     (mode : :fixnum)
                     (dirty? : :boolean)
                     (gen : :fixnum)
                     (epoch : :fixnum))
  => :fixnum
  (fxior (fxand state 3)
         (fxarithmetic-shift-left (fxand mode 1) 2)
         (if dirty? 8 0)
         (fxarithmetic-shift-left (fxand gen +CONT-GEN-MASK+) 4)
         (fxarithmetic-shift-left (fxand epoch +CONT-EPOCH-MASK+) 16)))

(def (cont-word-state (w : :fixnum)) => :fixnum
  (fxand w 3))

(def (cont-word-mode (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 2) 1))

(def (cont-word-dirty? (w : :fixnum)) => :boolean
  (not (fx= (fxand w 8) 0)))

(def (cont-word-gen (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 4) +CONT-GEN-MASK+))

(def (cont-word-epoch (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 16) +CONT-EPOCH-MASK+))

(def (cont-word-next-gen (w : :fixnum)) => :fixnum
  (fxand (fx+ (cont-word-gen w) 1) +CONT-GEN-MASK+))

(def (cont-word-with-state (w : :fixnum) (state : :fixnum)) => :fixnum
  (fxior (fxand w (fxnot 3)) (fxand state 3)))

(def (cont-word-mark-dirty (w : :fixnum)) => :fixnum
  (cont-word-pack (cont-word-state w)
                  (cont-word-mode w)
                  #t
                  (cont-word-next-gen w)
                  (cont-word-epoch w)))

(def (cont-word-promote-pending (w : :fixnum) (mode-after : :fixnum)) => :fixnum
  (cont-word-pack +CONT-STATE-PENDING+
                  mode-after
                  (cont-word-dirty? w)
                  (cont-word-next-gen w)
                  (cont-word-epoch w)))

;; Tri-domain QSBR reclamation: strict `>` across CPU safepoint, GPU fence,
;; AND minimum live parked continuation epoch (`min-parked-ep` is `#f` when no
;; continuations are currently parked).
(def (qsbr-tri-domain-reclaimable? (retire-ep : :fixnum)
                                   (cpu-safe-ep : :fixnum)
                                   (gpu-fence-ep : :fixnum)
                                   (min-parked-ep :? :fixnum := #f))
  => :boolean
  (and (fx> cpu-safe-ep retire-ep)
       (fx> gpu-fence-ep retire-ep)
       (or (not min-parked-ep)
           (fx> min-parked-ep retire-ep))))

(def (%code->cell-state (code : :fixnum))
  => :symbol
  (cond
   ((fx= code +CELL-LIVE+) 'live)
   ((fx= code +CELL-CONSUMED+) 'consumed)
   (else 'multishot)))

(def (make-fx-counter (init : :fixnum))
  (make-atomic-fxbox init))

(def (fx-counter-ref b)
  => :fixnum
  (atomic-fxbox-ref b (memory-order acquire)))

(def (fx-counter-set! b (v : :fixnum))
  (atomic-fxbox-set! b v (memory-order release)))

(def (fx-counter-ref-sc b)
  => :fixnum
  (atomic-fxbox-ref b (memory-order sequentially-consistent)))

(def (fx-counter-set-sc! b (v : :fixnum))
  (atomic-fxbox-set! b v (memory-order sequentially-consistent)))

(def (fx-counter-cas! b (exp : :fixnum) (des : :fixnum))
  => :fixnum
  (atomic-fxbox-compare-and-swap! b exp des (memory-order acquire-release)))

(def (fx-counter-add! b (delta : :fixnum))
  => :fixnum
  (atomic-fxbox-fetch-add! b delta (memory-order acquire-release)))

(def (fx-counter-max! b (val : :fixnum))
  (let lp ()
    (let ((cur (atomic-fxbox-ref b (memory-order acquire))))
      (when (fx> val cur)
        (unless (fx= (atomic-fxbox-compare-and-swap! b cur val (memory-order acquire-release)) cur)
          (lp))))))

;; Lock-free CAS-loop read-modify-write for an `atomic-box`.
;; Applies pure transformer `fn` to the current snapshot and commits via
;; `atomic-box-compare-and-swap!` with acquire-release ordering.
;; Short-circuits with zero write traffic when `(eq? nxt cur)` and returns the
;; committed value.
(def (atomic-box-update! cell (fn : :procedure))
  (let lp ()
    (let* ((cur (atomic-box-ref cell (memory-order acquire)))
           (nxt (fn cur)))
      (if (eq? nxt cur)
        cur
        (if (eq? (atomic-box-compare-and-swap! cell cur nxt (memory-order acquire-release)) cur)
          nxt
          (lp))))))

;; Lock-free CAS-loop read-modify-write returning the previous snapshot `cur`
;; observed immediately before the winning CAS (monotonic ID/slot/port
;; allocators and atomic pop/decrement transitions).
(def (atomic-box-update/old! cell (fn : :procedure))
  (let lp ()
    (let* ((cur (atomic-box-ref cell (memory-order acquire)))
           (nxt (fn cur)))
      (if (eq? nxt cur)
        cur
        (if (eq? (atomic-box-compare-and-swap! cell cur nxt (memory-order acquire-release)) cur)
          cur
          (lp))))))

;; Lock-free CAS-loop read-modify-write returning `(values old-val new-val)`
;; from a single winning CAS transition.
(def (atomic-box-update/values! cell (fn : :procedure))
  (let lp ()
    (let* ((cur (atomic-box-ref cell (memory-order acquire)))
           (nxt (fn cur)))
      (if (eq? nxt cur)
        (values cur cur)
        (if (eq? (atomic-box-compare-and-swap! cell cur nxt (memory-order acquire-release)) cur)
          (values cur nxt)
          (lp))))))

;; Lock-free CAS-loop read-modify-write for an `atomic-fxbox`.
;; Short-circuits with zero write traffic when `(fx= nxt cur)` and returns the
;; committed fixnum.
(def (atomic-fxbox-update! cell (fn : :procedure))
  => :fixnum
  (let lp ()
    (let* ((cur (atomic-fxbox-ref cell (memory-order acquire)))
           (nxt (fn cur)))
      (if (fx= nxt cur)
        cur
        (if (fx= (atomic-fxbox-compare-and-swap! cell cur nxt (memory-order acquire-release)) cur)
          nxt
          (lp))))))

;; Lock-free CAS-loop read-modify-write for an `atomic-fxbox` returning the
;; previous fixnum snapshot observed immediately before the winning CAS.
(def (atomic-fxbox-update/old! cell (fn : :procedure))
  => :fixnum
  (let lp ()
    (let* ((cur (atomic-fxbox-ref cell (memory-order acquire)))
           (nxt (fn cur)))
      (if (fx= nxt cur)
        cur
        (if (fx= (atomic-fxbox-compare-and-swap! cell cur nxt (memory-order acquire-release)) cur)
          cur
          (lp))))))

;; Lock-free CAS-loop read-modify-write for an `atomic-fxbox` returning
;; `(values old-val new-val)` from a single winning CAS transition.
(def (atomic-fxbox-update/values! cell (fn : :procedure))
  (let lp ()
    (let* ((cur (atomic-fxbox-ref cell (memory-order acquire)))
           (nxt (fn cur)))
      (if (fx= nxt cur)
        (values cur cur)
        (if (fx= (atomic-fxbox-compare-and-swap! cell cur nxt (memory-order acquire-release)) cur)
          (values cur nxt)
          (lp))))))

;; Lock-free CAS-loop bitwise XOR for an `atomic-fxbox` returning the new
;; fixnum digest. Short-circuits with zero write traffic when `mask` is `0`.
(def (atomic-fxbox-xor! cell (mask : :fixnum))
  => :fixnum
  (if (fx= mask 0)
    (atomic-fxbox-ref cell (memory-order acquire))
    (let lp ()
      (let* ((cur (atomic-fxbox-ref cell (memory-order acquire)))
             (nxt (fxxor cur mask)))
        (if (fx= (atomic-fxbox-compare-and-swap! cell cur nxt (memory-order acquire-release)) cur)
          nxt
          (lp))))))

;; Wait-free atomic ownership-transfer take-once (`cell := #f`, returning old
;; handle) preventing double-free / double-close TOCTOU races on native handles.
(def (atomic-box-take! cell)
  (atomic-box-swap! cell #f (memory-order acquire-release)))

;; Wait-free atomic one-shot latch / publish-once (`#f -> val`).
;; Returns `#t` iff this caller won the transition.
(def (atomic-box-try-set-once! cell val)
  => :boolean
  (eq? (atomic-box-compare-and-swap! cell #f val (memory-order acquire-release)) #f))

;; Wait-free single-step CAS state transition (`expected -> desired`) on an
;; `atomic-box` using pointer/symbol identity (`eq?`). Returns `#t` iff this
;; caller won the transition.
(def (atomic-box-try-transition! cell expected desired)
  => :boolean
  (eq? (atomic-box-compare-and-swap! cell expected desired (memory-order acquire-release))
       expected))

;; Wait-free acquire / single-winner CAS lazy-singleton initializer (`#f -> val`).
;; On a miss, invokes `(thunk)` to build a candidate; if `#f`, returns `#f`
;; without modifying `cell`. Otherwise attempts CAS `#f -> candidate`:
;;   - Winner returns `candidate`.
;;   - Loser invokes `(on-discard candidate)` when `on-discard` is a procedure
;;     (preventing native handle/resource leaks) and returns the winning value.
(def (atomic-box-get-or-init! cell (thunk : :procedure) (on-discard #f))
  (let ((existing (atomic-box-ref cell (memory-order acquire))))
    (if existing
      existing
      (let ((candidate (thunk)))
        (if (not candidate)
          #f
          (let ((prev (atomic-box-compare-and-swap!
                        cell #f candidate (memory-order acquire-release))))
            (if (eq? prev #f)
              candidate
              (begin
                (when (and (procedure? on-discard) (not (eq? prev candidate)))
                  (on-discard candidate))
                prev))))))))

;; Wait-free atomic handle replacement (`cell := new-val`, returning previous).
;; When `on-old` is a procedure and the swapped-out previous value is truthy
;; and distinct from `new-val`, invokes `(on-old old)` exactly once to eliminate
;; read-free-set UAF and double-free races.
(def (atomic-box-replace! cell new-val (on-old #f))
  (let ((old (atomic-box-swap! cell new-val (memory-order acquire-release))))
    (when (and old (not (eq? old new-val)) (procedure? on-old))
      (on-old old))
    old))

;; Lock-free monotonic high-watermark update on an `atomic-box` holding a real
;; number. Wait-free fast path when `(<= val cur)`; returns committed maximum.
(def (atomic-box-max! cell val)
  (let lp ()
    (let ((cur (atomic-box-ref cell (memory-order acquire))))
      (if (<= val cur)
        cur
        (if (eq? (atomic-box-compare-and-swap! cell cur val (memory-order acquire-release)) cur)
          val
          (lp))))))

;; Lock-free monotonic high-watermark update on an `atomic-fxbox`.
;; Wait-free fast path when `(fx<= val cur)`; returns committed maximum.
(def (atomic-fxbox-max! cell (val : :fixnum))
  => :fixnum
  (let lp ()
    (let ((cur (atomic-fxbox-ref cell (memory-order acquire))))
      (if (fx<= val cur)
        cur
        (if (fx= (atomic-fxbox-compare-and-swap! cell cur val (memory-order acquire-release)) cur)
          val
          (lp))))))

;; Lock-free monotonic low-watermark update on an `atomic-fxbox`.
;; Wait-free fast path when `(fx>= val cur)`; returns committed minimum.
(def (atomic-fxbox-min! cell (val : :fixnum))
  => :fixnum
  (let lp ()
    (let ((cur (atomic-fxbox-ref cell (memory-order acquire))))
      (if (fx>= val cur)
        cur
        (if (fx= (atomic-fxbox-compare-and-swap! cell cur val (memory-order acquire-release)) cur)
          val
          (lp))))))

;; Wait-free atomic flag/signal consume (`cell := 0`, returning previous fixnum)
;; eliminating lost-invalidation / lost-wakeup TOCTOU races.
(def (atomic-fxbox-take-flag! cell)
  => :fixnum
  (atomic-fxbox-swap! cell 0 (memory-order acquire-release)))

;; Wait-free single-step CAS state transition (`expected -> desired`) on an
;; `atomic-fxbox`. Returns `#t` iff the transition succeeded.
(def (atomic-fxbox-try-transition! cell (expected : :fixnum) (desired : :fixnum))
  => :boolean
  (fx= (atomic-fxbox-compare-and-swap! cell expected desired (memory-order acquire-release))
       expected))

(def (make-oneshot-cell)
  (make-atomic-fxbox +CELL-LIVE+))

(def (oneshot-cell-state cell)
  => :symbol
  (%code->cell-state (atomic-fxbox-ref cell (memory-order acquire))))

(def (oneshot-cell-claim! cell)
  => :boolean
  (let ((prev (atomic-fxbox-compare-and-swap!
                cell +CELL-LIVE+ +CELL-CONSUMED+ (memory-order acquire-release))))
    (or (fx= prev +CELL-LIVE+) (fx= prev +CELL-MULTISHOT+))))

(def (oneshot-cell-promote! cell)
  => :boolean
  (let ((prev (atomic-fxbox-compare-and-swap!
                cell +CELL-LIVE+ +CELL-MULTISHOT+ (memory-order acquire-release))))
    (or (fx= prev +CELL-LIVE+) (fx= prev +CELL-MULTISHOT+))))

;; Wait-free atomic fixnum counter vector: allocates a fixed-length vector of
;; SRFI-230 `atomic-fxbox` cells initialized from `init-vals`.
(def (make-atomic-fx-vector . init-vals)
  => :vector
  (let* ((n (length init-vals))
         (v (make-vector n #f)))
    (let lp ((i 0) (xs init-vals))
      (when (pair? xs)
        (vector-set! v i (make-atomic-fxbox (car xs)))
        (lp (fx+ i 1) (cdr xs))))
    v))

(def (atomic-fx-vector-ref (v : :vector) (idx : :fixnum))
  => :fixnum
  (atomic-fxbox-ref (vector-ref v idx) (memory-order acquire)))

(def (atomic-fx-vector-set! (v : :vector) (idx : :fixnum) (val : :fixnum))
  => :void
  (atomic-fxbox-set! (vector-ref v idx) val (memory-order release))
  (void))

(def (atomic-fx-vector-fetch-add! (v : :vector) (idx : :fixnum) (delta : :fixnum))
  => :fixnum
  (atomic-fxbox-fetch-add! (vector-ref v idx) delta (memory-order acquire-release)))

(def (atomic-fx-vector-add! (v : :vector) (idx : :fixnum) (delta : :fixnum))
  => :fixnum
  (fx+ (atomic-fxbox-fetch-add! (vector-ref v idx) delta (memory-order acquire-release))
       delta))

(def (atomic-fx-vector-max! (v : :vector) (idx : :fixnum) (val : :fixnum))
  => :fixnum
  (atomic-fxbox-max! (vector-ref v idx) val))

(def (atomic-fx-vector-min! (v : :vector) (idx : :fixnum) (val : :fixnum))
  => :fixnum
  (atomic-fxbox-min! (vector-ref v idx) val))

;; Lock-free copy-on-write immutable hash-table publication backed by `atomic-box`.
;; Writers copy the current table, insert `(key -> val)` into the private copy, and
;; publish atomically with acquire-release CAS; readers perform wait-free acquire loads.
(def (atomic-cow-hash-put! cell key val)
  (atomic-box-update!
    cell
    (lambda (cur)
      (let ((nxt (hash-copy cur)))
        (hash-put! nxt key val)
        nxt)))
  val)

(def (atomic-cow-hash-get cell key (default #f))
  (hash-ref (atomic-box-ref cell (memory-order acquire)) key default))

(def (atomic-cow-hash-keys cell)
  (hash-keys (atomic-box-ref cell (memory-order acquire))))
