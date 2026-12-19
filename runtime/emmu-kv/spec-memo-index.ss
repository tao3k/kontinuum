;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0179: Native Scheme Algebraic Speculative Memo-Tree Index (`H19`) &
;;; Neuro-Symbolic Byte-DFA x Graft Cascade Compactor (`H21`).
;;; Replaces `csrc/core/spec_memo_tree.c` (504L), `kont_spec_memo_tree.h` (210L),
;;; Native pure-Scheme Speculative Memo-Tree (H19) & H21 wave compaction index.
;;; (-10 FFI in `csrc/ffi-shm.ss`).
;;; Uses Gambit native `make-hash-table` for O(1) 4-token anchor lookup.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate))

(export (struct-out smt-direct-index)
        smt-direct-index-closed?
        +smt-index-anchor-k+
        +smt-index-max-draft+
        +smt-index-max-batch+
        smt-choose-draft-len
        smt-index-create
        smt-index-destroy!
        smt-index-closed-check?
        smt-index-record!
        smt-index-graft!
        smt-index-graft-batch!
        smt-index-h21-compact-batch!
        smt-index-retract!
        smt-index-stats)

(def +smt-index-anchor-k+   4)
(def +smt-index-max-draft+  63)
(def +smt-index-max-batch+  256)
(def +smt-index-max-traces+ 4096)
(def +smt-index-max-len+    4096)
(def +u64-max+               #xFFFFFFFFFFFFFFFF)

(defstruct smt-trace-slot
  (valid? model-digest quant-mode zone-mask fact-kt seq-gen len toks)
  final: #t)

(defstruct smt-anchor-ref
  (slot-idx offset seq-gen)
  final: #t)

(defstruct smt-direct-index
  (mu
   cap-traces
   max-trace-len
   closed-b
   slots           ; vector of smt-trace-slot or #f
   anchor-ht       ; equal? hash-table: (vector model-digest quant-mode t0 t1 t2 t3) -> latest smt-anchor-ref
   write-cursor
   next-seq
   dirty-mask
   max-valid-kt
   live-traces
   recorded-total
   lookups
   hits
   tokens-grafted
   retracted-traces)
  final: #t)

(defrule (%with-smt-lock idx thunk)
  (with-completion-fifo-gate (smt-direct-index-mu idx) (thunk)))

(def (%smt-u64-exact? x)
  (and (integer? x) (exact? x) (>= x 0) (<= x +u64-max+)))

(def (%trace-valid? tr-model tr-quant tr-zmask tr-kt
                    want-model want-quant dirty-mask max-valid-kt)
  (and (= tr-model want-model)
       (fx= tr-quant want-quant)
       (<= tr-kt max-valid-kt)
       (= (bitwise-and tr-zmask dirty-mask) 0)))

;; Adaptive draft length clamp enforcing `W <= 63` and C1 MoE DRAM envelope.
(def (smt-choose-draft-len (req-w : :fixnum) (avail : :fixnum) (is-moe : :fixnum)
                           b-shared b-expert
                           (uniq-exp : :fixnum) (k-exp : :fixnum) (exp-accept : :fixnum)) => :fixnum
  (if (or (not (and (integer? b-shared) (exact? b-shared) (>= b-shared 0)))
          (not (and (integer? b-expert) (exact? b-expert) (>= b-expert 0)))
          (fx< uniq-exp 0) (fx< k-exp 0) (fx< exp-accept 0))
    0
    (let* ((base0 (fxmin (fxmax 0 req-w) (fxmax 0 avail)))
           (base  (fxmin base0 +smt-index-max-draft+)))
      (if (or (fx= base 0) (fx= is-moe 0))
        base
        (let ((draft-cost  (+ b-shared (* uniq-exp b-expert)))
              (serial-cost (* exp-accept (+ b-shared (* k-exp b-expert)))))
          (if (and (>= draft-cost serial-cost) (fx> base 4))
            4
            base))))))

(def (smt-index-create (cap-traces : :fixnum) (max-trace-len : :fixnum))
  (if (or (fx<= cap-traces 0)
          (fx> cap-traces +smt-index-max-traces+)
          (fx<= max-trace-len +smt-index-anchor-k+)
          (fx> max-trace-len +smt-index-max-len+))
    #f
    (make-smt-direct-index
     (make-completion-fifo-gate 'smt-direct-index)
     cap-traces
     max-trace-len
     (make-atomic-fxbox 0)
     (make-vector cap-traces #f)
     (make-hash-table)
     0
     0
     0
     +u64-max+
     0
     0
     0
     0
     0
     0)))

(def (smt-index-destroy! idx)
  (when (and (smt-direct-index? idx)
             (fx= (atomic-fxbox-swap! (smt-direct-index-closed-b idx) 1 (memory-order acquire-release)) 0))
    (%with-smt-lock idx
      (lambda ()
        (hash-clear! (smt-direct-index-anchor-ht idx))
        (let* ((slots (smt-direct-index-slots idx))
               (n     (vector-length slots)))
          (let lp ((i 0))
            (when (fx< i n)
              (vector-set! slots i #f)
              (lp (fx+ i 1)))))
        (smt-direct-index-live-traces-set! idx 0))))
  (void))

(def (smt-index-closed-check? idx) => :boolean
  (or (not (smt-direct-index? idx))
      (not (fx= (atomic-fxbox-ref (smt-direct-index-closed-b idx) (memory-order acquire)) 0))))

(def (smt-direct-index-closed? idx) => :boolean
  (smt-index-closed-check? idx))

(def (%smt-closed-locked? (idx : smt-direct-index)) => :boolean
  (not (fx= (atomic-fxbox-ref (smt-direct-index-closed-b idx) (memory-order acquire)) 0)))

(def (%insert-anchor! ht key ref)
  ;; Fresher trace sharing the exact 4-token anchor replaces the older anchor immediately (O(1), 0 list alloc).
  (hash-put! ht key ref))

(def (smt-index-record! idx model-digest (quant-mode : :fixnum)
                         zone-mask fact-kt toks-u32 (len : :fixnum))
  (if (or (smt-index-closed-check? idx)
          (not (%smt-u64-exact? model-digest))
          (fx< quant-mode 0)
          (not (%smt-u64-exact? zone-mask))
          (not (%smt-u64-exact? fact-kt))
          (not (u32vector? toks-u32))
          (fx<= len +smt-index-anchor-k+)
          (fx> len (u32vector-length toks-u32)))
    0
    (%with-smt-lock idx
      (lambda ()
        (if (%smt-closed-locked? idx)
          0
          (let ((dm  (smt-direct-index-dirty-mask idx))
                (mkt (smt-direct-index-max-valid-kt idx)))
            (if (not (%trace-valid? model-digest quant-mode zone-mask fact-kt
                                    model-digest quant-mode dm mkt))
              0
              (let* ((copy-len (fxmin len (smt-direct-index-max-trace-len idx)))
                     (slots    (smt-direct-index-slots idx))
                     (sl       (smt-direct-index-write-cursor idx))
                     (cap      (smt-direct-index-cap-traces idx))
                     (prev-tr  (vector-ref slots sl))
                     (was-val? (and prev-tr (smt-trace-slot-valid? prev-tr)))
                     (sg       (+ (smt-direct-index-next-seq idx) 1))
                     (copy-v   (make-u32vector copy-len 0))
                     (ht       (smt-direct-index-anchor-ht idx)))
                (let cp ((i 0))
                  (when (fx< i copy-len)
                    (u32vector-set! copy-v i (u32vector-ref toks-u32 i))
                    (cp (fx+ i 1))))
                (smt-direct-index-write-cursor-set! idx (fxmodulo (fx+ sl 1) cap))
                (smt-direct-index-next-seq-set! idx sg)
                (vector-set! slots sl
                             (make-smt-trace-slot #t model-digest quant-mode
                                                  zone-mask fact-kt sg copy-len copy-v))
                (let idx-loop ((i 0))
                  (when (fx< (fx+ i +smt-index-anchor-k+) copy-len)
                    (let ((key (vector model-digest quant-mode
                                       (u32vector-ref copy-v i)
                                       (u32vector-ref copy-v (fx+ i 1))
                                       (u32vector-ref copy-v (fx+ i 2))
                                       (u32vector-ref copy-v (fx+ i 3)))))
                      (%insert-anchor! ht key
                                       (make-smt-anchor-ref sl (fx+ i +smt-index-anchor-k+) sg)))
                    (idx-loop (fx+ i 1))))
                (unless was-val?
                  (smt-direct-index-live-traces-set! idx (+ (smt-direct-index-live-traces idx) 1)))
                (smt-direct-index-recorded-total-set! idx (+ (smt-direct-index-recorded-total idx) 1))
                1))))))))

(def (%lookup-locked idx model-digest quant-mode t0 t1 t2 t3 cap-w out-toks out-off)
  (let* ((ht    (smt-direct-index-anchor-ht idx))
         (slots (smt-direct-index-slots idx))
         (dm    (smt-direct-index-dirty-mask idx))
         (mkt   (smt-direct-index-max-valid-kt idx))
         (ref   (hash-ref ht (vector model-digest quant-mode t0 t1 t2 t3) #f)))
    (if (not ref)
      0
      (let* ((sl  (smt-anchor-ref-slot-idx ref))
             (off (smt-anchor-ref-offset ref))
             (bsg (smt-anchor-ref-seq-gen ref))
             (tr  (vector-ref slots sl)))
        (if (and tr
                 (smt-trace-slot-valid? tr)
                 (= (smt-trace-slot-seq-gen tr) bsg)
                 (fx< off (smt-trace-slot-len tr))
                 (%trace-valid? (smt-trace-slot-model-digest tr)
                                (smt-trace-slot-quant-mode tr)
                                (smt-trace-slot-zone-mask tr)
                                (smt-trace-slot-fact-kt tr)
                                model-digest quant-mode dm mkt))
          (let* ((avail (fx- (smt-trace-slot-len tr) off))
                 (take  (fxmin avail cap-w))
                 (toks  (smt-trace-slot-toks tr)))
            (when (and (fx> take 0) out-toks)
              (let cp ((k 0))
                (when (fx< k take)
                  (u32vector-set! out-toks (fx+ out-off k)
                                  (u32vector-ref toks (fx+ off k)))
                  (cp (fx+ k 1)))))
            take)
          0)))))

(def (smt-index-graft! idx model-digest (quant-mode : :fixnum)
                        tail4-u32 (max-w : :fixnum) out-toks)
  (if (or (smt-index-closed-check? idx)
          (not (%smt-u64-exact? model-digest))
          (fx< quant-mode 0)
          (not (u32vector? tail4-u32)) (fx< (u32vector-length tail4-u32) 4)
          (not (u32vector? out-toks))
          (fx<= max-w 0))
    0
    (let ((cap-w (fxmin max-w +smt-index-max-draft+)))
      (if (fx< (u32vector-length out-toks) cap-w)
        0
        (%with-smt-lock idx
          (lambda ()
            (if (%smt-closed-locked? idx)
              0
              (let ((got (%lookup-locked idx model-digest quant-mode
                                         (u32vector-ref tail4-u32 0)
                                         (u32vector-ref tail4-u32 1)
                                         (u32vector-ref tail4-u32 2)
                                         (u32vector-ref tail4-u32 3)
                                         cap-w out-toks 0)))
                (smt-direct-index-lookups-set! idx (+ (smt-direct-index-lookups idx) 1))
                (when (fx> got 0)
                  (smt-direct-index-hits-set! idx (+ (smt-direct-index-hits idx) 1))
                  (smt-direct-index-tokens-grafted-set! idx (+ (smt-direct-index-tokens-grafted idx) got)))
                got))))))))

(def (smt-index-graft-batch! idx model-digest (quant-mode : :fixnum)
                              tails-4b (batch-size : :fixnum) (max-w : :fixnum)
                              out-toks out-lens)
  (if (or (smt-index-closed-check? idx)
          (not (%smt-u64-exact? model-digest))
          (fx< quant-mode 0)
          (not (u32vector? tails-4b))
          (not (u32vector? out-toks))
          (not (u32vector? out-lens))
          (fx<= batch-size 0)
          (fx> batch-size +smt-index-max-batch+)
          (fx<= max-w 0))
    0
    (let ((cap-w (fxmin max-w +smt-index-max-draft+)))
      (if (or (fx< (u32vector-length tails-4b) (fx* batch-size 4))
              (fx< (u32vector-length out-toks) (fx* batch-size cap-w))
              (fx< (u32vector-length out-lens) batch-size))
        0
        (%with-smt-lock idx
          (lambda ()
            (if (%smt-closed-locked? idx)
              0
              (let loop ((b 0) (tot-toks 0) (tot-hits 0))
                (if (fx>= b batch-size)
                  (begin
                    (smt-direct-index-lookups-set! idx (+ (smt-direct-index-lookups idx) batch-size))
                    (when (fx> tot-hits 0)
                      (smt-direct-index-hits-set! idx (+ (smt-direct-index-hits idx) tot-hits))
                      (smt-direct-index-tokens-grafted-set! idx (+ (smt-direct-index-tokens-grafted idx) tot-toks)))
                    tot-toks)
                  (let* ((tb  (fx* b 4))
                         (got (%lookup-locked idx model-digest quant-mode
                                              (u32vector-ref tails-4b tb)
                                              (u32vector-ref tails-4b (fx+ tb 1))
                                              (u32vector-ref tails-4b (fx+ tb 2))
                                              (u32vector-ref tails-4b (fx+ tb 3))
                                              cap-w out-toks (fx* b cap-w))))
                    (u32vector-set! out-lens b got)
                    (loop (fx+ b 1)
                          (fx+ tot-toks got)
                          (if (fx> got 0) (fx+ tot-hits 1) tot-hits))))))))))))

;; H21 Neuro-Symbolic Byte-DFA x H19 Graft Cascade Compactor (`W <= 63`).
(def (smt-index-h21-compact-batch! idx model-digest (quant-mode : :fixnum)
                                    tails-4b forced-toks forced-lens (forced-stride : :fixnum)
                                    (batch-size : :fixnum) (max-w : :fixnum)
                                    out-toks out-lens out-masks)
  (if (or (smt-index-closed-check? idx)
          (not (%smt-u64-exact? model-digest))
          (fx< quant-mode 0)
          (not (u32vector? tails-4b))
          (not (u32vector? out-toks))
          (not (u32vector? out-lens))
          (not (u64vector? out-masks))
          (fx<= batch-size 0)
          (fx> batch-size +smt-index-max-batch+)
          (fx<= max-w 0))
    0
    (let ((cap-w (fxmin max-w +smt-index-max-draft+)))
      (if (or (fx< (u32vector-length tails-4b) (fx* batch-size 4))
              (fx< (u32vector-length out-toks) (fx* batch-size cap-w))
              (fx< (u32vector-length out-lens) batch-size)
              (fx< (u64vector-length out-masks) batch-size))
        0
        (%with-smt-lock idx
          (lambda ()
            (if (%smt-closed-locked? idx)
              0
              (let ((tmp-memo (make-u32vector cap-w 0)))
                (let loop ((b 0) (tot-wave 0) (tot-hits 0) (tot-memo 0))
                  (if (fx>= b batch-size)
                    (begin
                      (smt-direct-index-lookups-set! idx (+ (smt-direct-index-lookups idx) batch-size))
                      (when (fx> tot-hits 0)
                        (smt-direct-index-hits-set! idx (+ (smt-direct-index-hits idx) tot-hits))
                        (smt-direct-index-tokens-grafted-set! idx (+ (smt-direct-index-tokens-grafted idx) tot-memo)))
                      tot-wave)
                    (let* ((tb    (fx* b 4))
                           (m-len (%lookup-locked idx model-digest quant-mode
                                                  (u32vector-ref tails-4b tb)
                                                  (u32vector-ref tails-4b (fx+ tb 1))
                                                  (u32vector-ref tails-4b (fx+ tb 2))
                                                  (u32vector-ref tails-4b (fx+ tb 3))
                                                  cap-w tmp-memo 0))
                           (flen0 (if (and (u32vector? forced-lens) (fx< b (u32vector-length forced-lens)))
                                    (u32vector-ref forced-lens b)
                                    0))
                           (flen  (if (fx> flen0 forced-stride) forced-stride flen0))
                           (src-f (if (fx> forced-stride 0) (fx* b forced-stride) 0))
                           (ft-len (if (u32vector? forced-toks) (u32vector-length forced-toks) 0))
                           (ft-avail (if (and (fx> forced-stride 0) (fx< src-f ft-len))
                                       (fx- ft-len src-f)
                                       0))
                           (take-f (if (and (fx> ft-avail 0) (fx> flen 0))
                                     (fxmin (fxmin flen cap-w) ft-avail)
                                     0))
                           (rem    (fx- cap-w take-f))
                           (take-m (if (and (fx> m-len 0) (fx> rem 0)) (fxmin m-len rem) 0))
                           (dst-o  (fx* b cap-w))
                           (w-len  (fx+ take-f take-m)))
                      (let fcp ((i 0) (mask 0))
                        (if (fx>= i take-f)
                          (begin
                            (let mcp ((j 0))
                              (when (fx< j take-m)
                                (u32vector-set! out-toks (fx+ dst-o take-f j)
                                                (u32vector-ref tmp-memo j))
                                (mcp (fx+ j 1))))
                            (u32vector-set! out-lens b w-len)
                            (u64vector-set! out-masks b mask))
                          (begin
                            (u32vector-set! out-toks (fx+ dst-o i)
                                            (u32vector-ref forced-toks (fx+ src-f i)))
                            (fcp (fx+ i 1)
                                 (if (fx< i 63)
                                   (bitwise-ior mask (arithmetic-shift 1 i))
                                   mask)))))
                      (loop (fx+ b 1)
                            (fx+ tot-wave w-len)
                            (if (fx> m-len 0) (fx+ tot-hits 1) tot-hits)
                            (fx+ tot-memo m-len)))))))))))))

(def (smt-index-retract! idx dirty-mask max-valid-kt)
  (if (or (smt-index-closed-check? idx)
          (not (%smt-u64-exact? dirty-mask))
          (not (%smt-u64-exact? max-valid-kt)))
    0
    (%with-smt-lock idx
      (lambda ()
        (if (%smt-closed-locked? idx)
          0
          (let* ((dm    (bitwise-ior (smt-direct-index-dirty-mask idx) dirty-mask))
                 (mkt   (min (smt-direct-index-max-valid-kt idx) max-valid-kt))
                 (slots (smt-direct-index-slots idx))
                 (cap   (smt-direct-index-cap-traces idx)))
            (smt-direct-index-dirty-mask-set! idx dm)
            (smt-direct-index-max-valid-kt-set! idx mkt)
            (let loop ((i 0) (dropped 0))
              (if (fx>= i cap)
                (begin
                  (when (fx> dropped 0)
                    (smt-direct-index-live-traces-set! idx (max 0 (- (smt-direct-index-live-traces idx) dropped)))
                    (smt-direct-index-retracted-traces-set! idx (+ (smt-direct-index-retracted-traces idx) dropped)))
                  dropped)
                (let ((tr (vector-ref slots i)))
                  (if (and tr (smt-trace-slot-valid? tr)
                           (not (%trace-valid? (smt-trace-slot-model-digest tr)
                                               (smt-trace-slot-quant-mode tr)
                                               (smt-trace-slot-zone-mask tr)
                                               (smt-trace-slot-fact-kt tr)
                                               (smt-trace-slot-model-digest tr)
                                               (smt-trace-slot-quant-mode tr)
                                               dm mkt)))
                    (begin
                      (smt-trace-slot-valid?-set! tr #f)
                      (loop (fx+ i 1) (fx+ dropped 1)))
                    (loop (fx+ i 1) dropped)))))))))))

(def (smt-index-stats idx out6)
  (if (or (smt-index-closed-check? idx)
          (not (u64vector? out6))
          (fx< (u64vector-length out6) 6))
    0
    (%with-smt-lock idx
      (lambda ()
        (if (%smt-closed-locked? idx)
          0
          (begin
            (u64vector-set! out6 0 (smt-direct-index-live-traces idx))
            (u64vector-set! out6 1 (smt-direct-index-recorded-total idx))
            (u64vector-set! out6 2 (smt-direct-index-lookups idx))
            (u64vector-set! out6 3 (smt-direct-index-hits idx))
            (u64vector-set! out6 4 (smt-direct-index-tokens-grafted idx))
            (u64vector-set! out6 5 (smt-direct-index-retracted-traces idx))
            1))))))
