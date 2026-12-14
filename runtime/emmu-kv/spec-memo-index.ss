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

(export (struct-out smt-native-index)
        smt-native-index-closed?
        +smt-native-anchor-k+
        +smt-native-max-draft+
        +smt-native-max-batch+
        smt-choose-draft-len
        smt-create-native
        smt-destroy-native!
        smt-closed-native?
        smt-record-native!
        smt-graft-native!
        smt-graft-batch-native!
        smt-h21-compact-batch-native!
        smt-retract-native!
        smt-stats-native)

(def +smt-native-anchor-k+   4)
(def +smt-native-max-draft+  63)
(def +smt-native-max-batch+  256)
(def +smt-native-max-traces+ 4096)
(def +smt-native-max-len+    4096)
(def +u64-max+               #xFFFFFFFFFFFFFFFF)

(defstruct smt-trace-slot
  (valid? model-digest quant-mode zone-mask fact-kt seq-gen len toks)
  final: #t)

(defstruct smt-anchor-ref
  (slot-idx offset seq-gen)
  final: #t)

(defstruct smt-native-index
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
  (with-completion-fifo-gate (smt-native-index-mu idx) (thunk)))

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
           (base  (fxmin base0 +smt-native-max-draft+)))
      (if (or (fx= base 0) (fx= is-moe 0))
        base
        (let ((draft-cost  (+ b-shared (* uniq-exp b-expert)))
              (serial-cost (* exp-accept (+ b-shared (* k-exp b-expert)))))
          (if (and (>= draft-cost serial-cost) (fx> base 4))
            4
            base))))))

(def (smt-create-native (cap-traces : :fixnum) (max-trace-len : :fixnum))
  (if (or (fx<= cap-traces 0)
          (fx> cap-traces +smt-native-max-traces+)
          (fx<= max-trace-len +smt-native-anchor-k+)
          (fx> max-trace-len +smt-native-max-len+))
    #f
    (make-smt-native-index
     (make-completion-fifo-gate 'smt-native-index)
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

(def (smt-destroy-native! idx)
  (when (and (smt-native-index? idx)
             (fx= (atomic-fxbox-swap! (smt-native-index-closed-b idx) 1 (memory-order acquire-release)) 0))
    (%with-smt-lock idx
      (lambda ()
        (hash-clear! (smt-native-index-anchor-ht idx))
        (let* ((slots (smt-native-index-slots idx))
               (n     (vector-length slots)))
          (let lp ((i 0))
            (when (fx< i n)
              (vector-set! slots i #f)
              (lp (fx+ i 1)))))
        (smt-native-index-live-traces-set! idx 0))))
  (void))

(def (smt-closed-native? idx) => :boolean
  (or (not (smt-native-index? idx))
      (not (fx= (atomic-fxbox-ref (smt-native-index-closed-b idx) (memory-order acquire)) 0))))

(def (smt-native-index-closed? idx) => :boolean
  (smt-closed-native? idx))

(def (%smt-closed-locked? (idx : smt-native-index)) => :boolean
  (not (fx= (atomic-fxbox-ref (smt-native-index-closed-b idx) (memory-order acquire)) 0)))

(def (%insert-anchor! ht key ref)
  ;; Fresher trace sharing the exact 4-token anchor replaces the older anchor immediately (O(1), 0 list alloc).
  (hash-put! ht key ref))

(def (smt-record-native! idx model-digest (quant-mode : :fixnum)
                         zone-mask fact-kt toks-u32 (len : :fixnum))
  (if (or (smt-closed-native? idx)
          (not (%smt-u64-exact? model-digest))
          (fx< quant-mode 0)
          (not (%smt-u64-exact? zone-mask))
          (not (%smt-u64-exact? fact-kt))
          (not (u32vector? toks-u32))
          (fx<= len +smt-native-anchor-k+)
          (fx> len (u32vector-length toks-u32)))
    0
    (%with-smt-lock idx
      (lambda ()
        (if (%smt-closed-locked? idx)
          0
          (let ((dm  (smt-native-index-dirty-mask idx))
                (mkt (smt-native-index-max-valid-kt idx)))
            (if (not (%trace-valid? model-digest quant-mode zone-mask fact-kt
                                    model-digest quant-mode dm mkt))
              0
              (let* ((copy-len (fxmin len (smt-native-index-max-trace-len idx)))
                     (slots    (smt-native-index-slots idx))
                     (sl       (smt-native-index-write-cursor idx))
                     (cap      (smt-native-index-cap-traces idx))
                     (prev-tr  (vector-ref slots sl))
                     (was-val? (and prev-tr (smt-trace-slot-valid? prev-tr)))
                     (sg       (+ (smt-native-index-next-seq idx) 1))
                     (copy-v   (make-u32vector copy-len 0))
                     (ht       (smt-native-index-anchor-ht idx)))
                (let cp ((i 0))
                  (when (fx< i copy-len)
                    (u32vector-set! copy-v i (u32vector-ref toks-u32 i))
                    (cp (fx+ i 1))))
                (smt-native-index-write-cursor-set! idx (fxmodulo (fx+ sl 1) cap))
                (smt-native-index-next-seq-set! idx sg)
                (vector-set! slots sl
                             (make-smt-trace-slot #t model-digest quant-mode
                                                  zone-mask fact-kt sg copy-len copy-v))
                (let idx-loop ((i 0))
                  (when (fx< (fx+ i +smt-native-anchor-k+) copy-len)
                    (let ((key (vector model-digest quant-mode
                                       (u32vector-ref copy-v i)
                                       (u32vector-ref copy-v (fx+ i 1))
                                       (u32vector-ref copy-v (fx+ i 2))
                                       (u32vector-ref copy-v (fx+ i 3)))))
                      (%insert-anchor! ht key
                                       (make-smt-anchor-ref sl (fx+ i +smt-native-anchor-k+) sg)))
                    (idx-loop (fx+ i 1))))
                (unless was-val?
                  (smt-native-index-live-traces-set! idx (+ (smt-native-index-live-traces idx) 1)))
                (smt-native-index-recorded-total-set! idx (+ (smt-native-index-recorded-total idx) 1))
                1))))))))

(def (%lookup-locked idx model-digest quant-mode t0 t1 t2 t3 cap-w out-toks out-off)
  (let* ((ht    (smt-native-index-anchor-ht idx))
         (slots (smt-native-index-slots idx))
         (dm    (smt-native-index-dirty-mask idx))
         (mkt   (smt-native-index-max-valid-kt idx))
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

(def (smt-graft-native! idx model-digest (quant-mode : :fixnum)
                        tail4-u32 (max-w : :fixnum) out-toks)
  (if (or (smt-closed-native? idx)
          (not (%smt-u64-exact? model-digest))
          (fx< quant-mode 0)
          (not (u32vector? tail4-u32)) (fx< (u32vector-length tail4-u32) 4)
          (not (u32vector? out-toks))
          (fx<= max-w 0))
    0
    (let ((cap-w (fxmin max-w +smt-native-max-draft+)))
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
                (smt-native-index-lookups-set! idx (+ (smt-native-index-lookups idx) 1))
                (when (fx> got 0)
                  (smt-native-index-hits-set! idx (+ (smt-native-index-hits idx) 1))
                  (smt-native-index-tokens-grafted-set! idx (+ (smt-native-index-tokens-grafted idx) got)))
                got))))))))

(def (smt-graft-batch-native! idx model-digest (quant-mode : :fixnum)
                              tails-4b (batch-size : :fixnum) (max-w : :fixnum)
                              out-toks out-lens)
  (if (or (smt-closed-native? idx)
          (not (%smt-u64-exact? model-digest))
          (fx< quant-mode 0)
          (not (u32vector? tails-4b))
          (not (u32vector? out-toks))
          (not (u32vector? out-lens))
          (fx<= batch-size 0)
          (fx> batch-size +smt-native-max-batch+)
          (fx<= max-w 0))
    0
    (let ((cap-w (fxmin max-w +smt-native-max-draft+)))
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
                    (smt-native-index-lookups-set! idx (+ (smt-native-index-lookups idx) batch-size))
                    (when (fx> tot-hits 0)
                      (smt-native-index-hits-set! idx (+ (smt-native-index-hits idx) tot-hits))
                      (smt-native-index-tokens-grafted-set! idx (+ (smt-native-index-tokens-grafted idx) tot-toks)))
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
(def (smt-h21-compact-batch-native! idx model-digest (quant-mode : :fixnum)
                                    tails-4b forced-toks forced-lens (forced-stride : :fixnum)
                                    (batch-size : :fixnum) (max-w : :fixnum)
                                    out-toks out-lens out-masks)
  (if (or (smt-closed-native? idx)
          (not (%smt-u64-exact? model-digest))
          (fx< quant-mode 0)
          (not (u32vector? tails-4b))
          (not (u32vector? out-toks))
          (not (u32vector? out-lens))
          (not (u64vector? out-masks))
          (fx<= batch-size 0)
          (fx> batch-size +smt-native-max-batch+)
          (fx<= max-w 0))
    0
    (let ((cap-w (fxmin max-w +smt-native-max-draft+)))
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
                      (smt-native-index-lookups-set! idx (+ (smt-native-index-lookups idx) batch-size))
                      (when (fx> tot-hits 0)
                        (smt-native-index-hits-set! idx (+ (smt-native-index-hits idx) tot-hits))
                        (smt-native-index-tokens-grafted-set! idx (+ (smt-native-index-tokens-grafted idx) tot-memo)))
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

(def (smt-retract-native! idx dirty-mask max-valid-kt)
  (if (or (smt-closed-native? idx)
          (not (%smt-u64-exact? dirty-mask))
          (not (%smt-u64-exact? max-valid-kt)))
    0
    (%with-smt-lock idx
      (lambda ()
        (if (%smt-closed-locked? idx)
          0
          (let* ((dm    (bitwise-ior (smt-native-index-dirty-mask idx) dirty-mask))
                 (mkt   (min (smt-native-index-max-valid-kt idx) max-valid-kt))
                 (slots (smt-native-index-slots idx))
                 (cap   (smt-native-index-cap-traces idx)))
            (smt-native-index-dirty-mask-set! idx dm)
            (smt-native-index-max-valid-kt-set! idx mkt)
            (let loop ((i 0) (dropped 0))
              (if (fx>= i cap)
                (begin
                  (when (fx> dropped 0)
                    (smt-native-index-live-traces-set! idx (max 0 (- (smt-native-index-live-traces idx) dropped)))
                    (smt-native-index-retracted-traces-set! idx (+ (smt-native-index-retracted-traces idx) dropped)))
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

(def (smt-stats-native idx out6)
  (if (or (smt-closed-native? idx)
          (not (u64vector? out6))
          (fx< (u64vector-length out6) 6))
    0
    (%with-smt-lock idx
      (lambda ()
        (if (%smt-closed-locked? idx)
          0
          (begin
            (u64vector-set! out6 0 (smt-native-index-live-traces idx))
            (u64vector-set! out6 1 (smt-native-index-recorded-total idx))
            (u64vector-set! out6 2 (smt-native-index-lookups idx))
            (u64vector-set! out6 3 (smt-native-index-hits idx))
            (u64vector-set! out6 4 (smt-native-index-tokens-grafted idx))
            (u64vector-set! out6 5 (smt-native-index-retracted-traces idx))
            1))))))
