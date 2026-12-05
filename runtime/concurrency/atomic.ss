;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Lock-free atomic fixnum counters and 3-state one-shot continuation cells
;;; (`live`, `consumed`, `multishot`) backed directly by Gerbil `:std/sync/atomic`.

(export make-fx-counter
        fx-counter-ref
        fx-counter-set!
        fx-counter-ref-sc
        fx-counter-set-sc!
        fx-counter-cas!
        fx-counter-add!
        fx-counter-max!
        make-oneshot-cell
        oneshot-cell-state
        oneshot-cell-claim!
        oneshot-cell-promote!
        ;; Unified 60-bit inline atomic continuation header word
        ;; (`state:2 | mode:1 | dirty:1 | gen:12 | epoch:44`, fits Gambit fixnum < 2^60;
        ;; bit-16 epoch offset & 44-bit mask match C6 `moe-strata-cache.ss`!).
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
        ;; Tri-domain QSBR reclamation gate (`C5 x C6`: CPU + GPU + parked continuations)
        qsbr-tri-domain-reclaimable?)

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

;; Exact 60-bit unboxed header codec (verified by `ContinuationEpochHeaderSafety.lean` Thm 1).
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

;; Tri-domain QSBR reclamation (`C5 x C6`, `ContinuationEpochHeaderSafety.lean` Thm 3):
;; strict `>` across CPU safepoint, GPU fence, AND minimum live parked continuation epoch
;; (`min-parked-ep` is `#f` when no continuations are currently parked).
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

(cond-expand
 (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/sync/atomic) #t))
  (import :std/sync/atomic)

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
      (or (fx= prev +CELL-LIVE+) (fx= prev +CELL-MULTISHOT+)))))

 (else
  (defstruct %PortableFxCounter ((val :- :fixnum) (mx :- :mutex)) final: #t)

  (def (make-fx-counter (init : :fixnum))
    (make-%PortableFxCounter init (make-mutex 'fx-counter)))

  (def (fx-counter-ref (b :- %PortableFxCounter))
    => :fixnum
    (mutex-lock! b.mx)
    (let ((v b.val)) (mutex-unlock! b.mx) v))

  (def (fx-counter-set! (b :- %PortableFxCounter) (v : :fixnum))
    (mutex-lock! b.mx) (set! b.val v) (mutex-unlock! b.mx))

  (def (fx-counter-ref-sc (b :- %PortableFxCounter))
    => :fixnum
    (fx-counter-ref b))

  (def (fx-counter-set-sc! (b :- %PortableFxCounter) (v : :fixnum))
    (fx-counter-set! b v))

  (def (fx-counter-cas! (b :- %PortableFxCounter) (exp : :fixnum) (des : :fixnum))
    => :fixnum
    (mutex-lock! b.mx)
    (let ((cur b.val))
      (when (fx= cur exp) (set! b.val des))
      (mutex-unlock! b.mx)
      cur))

  (def (fx-counter-add! (b :- %PortableFxCounter) (delta : :fixnum))
    => :fixnum
    (mutex-lock! b.mx)
    (let ((old b.val))
      (set! b.val (fx+ old delta))
      (mutex-unlock! b.mx)
      old))

  (def (fx-counter-max! (b :- %PortableFxCounter) (val : :fixnum))
    (mutex-lock! b.mx)
    (when (fx> val b.val) (set! b.val val))
    (mutex-unlock! b.mx))

  (def (make-oneshot-cell)
    (make-fx-counter +CELL-LIVE+))

  (def (oneshot-cell-state cell)
    => :symbol
    (%code->cell-state (fx-counter-ref cell)))

  (def (oneshot-cell-claim! cell)
    => :boolean
    (let ((prev (fx-counter-cas! cell +CELL-LIVE+ +CELL-CONSUMED+)))
      (or (fx= prev +CELL-LIVE+) (fx= prev +CELL-MULTISHOT+))))

  (def (oneshot-cell-promote! cell)
    => :boolean
    (let ((prev (fx-counter-cas! cell +CELL-LIVE+ +CELL-MULTISHOT+)))
      (or (fx= prev +CELL-LIVE+) (fx= prev +CELL-MULTISHOT+))))))
