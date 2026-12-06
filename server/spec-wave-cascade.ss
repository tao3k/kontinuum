;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Host Live Decode Cascade (`REQ-SHDC-1`):
;;; Fuses Byte-DFA Forced Spans + Wait-Free Boehm-Seqlock Algebraic Speculative
;;; Memo-Tree + CopySpec / Lineage Wave Chaining (`server/spec-wave-cascade.ss`).
;;;
;;; Eliminates the wave-length cliff where Byte-DFA Jump-Forward emitted
;;; short `1..4`-token forced spans and discarded the remaining `max-w - L`
;;; slots of the coalesced GPU pass. Chains wait-free seqlock cross-request
;;; memo grafts (and single-pass NEON CopySpec fallback) directly onto the
;;; virtual `(hist ++ forced)` tail via `h21-compact-draft-raw!`, and feeds
;;; committed decode waves back into the lock-free memo-tree index.

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi-model-props
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/server/dfa-tools
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/reasoning/ascent-think/objects)

(export ensure-live-spec-memo-index!
        reset-live-spec-memo-index!
        spec-memo-hits-count
        spec-chained-waves-count
        spec-chained-tokens-count
        spec-cascade-record-committed!
        spec-cascade-propose-drafts!)

(def *live-smt-mu* (make-mutex 'kont-live-smt))
(def *live-smt-idx* #f)
(def *spec-memo-hits* (make-atomic-fxbox 0))
(def *spec-chained-waves* (make-atomic-fxbox 0))
(def *spec-chained-tokens* (make-atomic-fxbox 0))

;; Reusable scheduler-thread scratch buffers (0 heap alloc on hot decode path!).
(def *cascade-tail4* (make-u32vector 4 0))
(def *cascade-memo-u32* (make-u32vector +smt-max-draft+ 0))
(def *cascade-forced-u32* (make-u32vector 64 0))
(def *cascade-out-u32* (make-u32vector 64 0))
(def *cascade-meta4* (make-u64vector 4 0))
(def *cascade-trace-u32* (make-u32vector 24 0))
(def *cascade-vhist-s32* (make-s32vector 512 0))
(def *cascade-ngram-s32* (make-s32vector 64 0))

(def (spec-memo-hits-count) => :fixnum
  (atomic-fxbox-ref *spec-memo-hits* (memory-order acquire)))

(def (spec-chained-waves-count) => :fixnum
  (atomic-fxbox-ref *spec-chained-waves* (memory-order acquire)))

(def (spec-chained-tokens-count) => :fixnum
  (atomic-fxbox-ref *spec-chained-tokens* (memory-order acquire)))

(def (ensure-live-spec-memo-index!) => spec-memo-index
  (let ((cur *live-smt-idx*))
    (if (spec-memo-index? cur)
      (:- cur spec-memo-index)
      (begin
        (mutex-lock! *live-smt-mu*)
        (let ((cur2 *live-smt-idx*))
          (if (spec-memo-index? cur2)
            (begin (mutex-unlock! *live-smt-mu*) (:- cur2 spec-memo-index))
            (let ((ni (open-spec-memo-index! cap-traces: 1024 max-trace-len: 512)))
              (set! *live-smt-idx* ni)
              (mutex-unlock! *live-smt-mu*)
              ni)))))))

(def (reset-live-spec-memo-index!) => :void
  (mutex-lock! *live-smt-mu*)
  (let ((cur *live-smt-idx*))
    (set! *live-smt-idx* #f)
    (mutex-unlock! *live-smt-mu*)
    (when (spec-memo-index? cur)
      (close-spec-memo-index! (:- cur spec-memo-index))))
  (void))

;; Fill `*cascade-tail4*` with the last 4 tokens of `(hist[0..hlen-1] ++ forced[0..flen-1])`.
;; Returns `#t` iff `hlen + flen >= 4` and all 4 tokens are non-negative.
(def (%fill-virtual-tail4! (hist : :s32vector) (hlen : :fixnum)
                           (forced : :s32vector) (flen : :fixnum)) => :boolean
  (let ((tot (fx+ hlen flen)))
    (if (fx< tot 4)
      #f
      (let ((start (fx- tot 4)))
        (let lp ((k 0 :- :fixnum)) => :boolean
          (if (fx>= k 4)
            #t
            (let* ((idx (fx+ start k))
                   (tk (if (fx< idx hlen)
                         (s32vector-ref hist idx)
                         (s32vector-ref forced (fx- idx hlen)))))
              (if (fx< tk 0)
                #f
                (begin
                  (u32vector-set! *cascade-tail4* k tk)
                  (lp (fx+ k 1)))))))))))

;; Record committed suffix of `(hist[0..hlen-1])` into wait-free seqlock memo-tree.
(def (spec-cascade-record-committed! (model-digest : :integer)
                                     (quant-mode : :fixnum)
                                     (hist : :s32vector)
                                     (hlen : :fixnum)) => :boolean
  (if (fx< hlen 5)
    #f
    (let* ((idx (ensure-live-spec-memo-index!))
           (take (fxmin hlen 20))
           (off (fx- hlen take)))
      (let lp ((i 0 :- :fixnum)) => :boolean
        (if (fx>= i take)
          (spec-memo-record! idx model-digest quant-mode 1 1 *cascade-trace-u32* take)
          (let ((tk (s32vector-ref hist (fx+ off i))))
            (if (fx< tk 0)
              #f
              (begin
                (u32vector-set! *cascade-trace-u32* i tk)
                (lp (fx+ i 1))))))))))

;; Chain up to `rem-w` continuation drafts after `forced[0..flen-1]` using
;; wait-free seqlock graft first, then single-pass NEON CopySpec on `(hist_tail ++ forced)`.
(def (%chain-continuation-after-forced! (model-digest : :integer)
                                        (quant-mode : :fixnum)
                                        (hist : :s32vector)
                                        (hlen : :fixnum)
                                        (out-drafts : :s32vector)
                                        (flen : :fixnum)
                                        (max-w : :fixnum)) => :fixnum
  (let ((rem-w (if (fx< flen max-w) (fx- max-w flen) 0)))
    (if (fx<= rem-w 0)
      flen
      (let* ((idx (ensure-live-spec-memo-index!))
             (memo-n
              (if (%fill-virtual-tail4! hist hlen out-drafts flen)
                (let ((gn (spec-memo-graft-into!
                            idx model-digest quant-mode *cascade-tail4*
                            (fxmin rem-w +smt-max-draft+) *cascade-memo-u32*)))
                  (when (fx> gn 0)
                    (atomic-fxbox-fetch-add! *spec-memo-hits* 1 (memory-order relaxed)))
                  gn)
                0))
             (cont-n
              (if (fx> memo-n 0)
                memo-n
                ;; Single-pass NEON CopySpec fallback over trailing virtual window `(hist_tail ++ forced)`.
                (let* ((h-keep (fxmin hlen (fx- 512 flen)))
                       (h-off (fx- hlen h-keep))
                       (vlen (fx+ h-keep flen)))
                  (if (fx< vlen 4)
                    0
                    (begin
                      (let cp1 ((i 0 :- :fixnum))
                        (when (fx< i h-keep)
                          (s32vector-set! *cascade-vhist-s32* i (s32vector-ref hist (fx+ h-off i)))
                          (cp1 (fx+ i 1))))
                      (let cp2 ((i 0 :- :fixnum))
                        (when (fx< i flen)
                          (s32vector-set! *cascade-vhist-s32* (fx+ h-keep i) (s32vector-ref out-drafts i))
                          (cp2 (fx+ i 1))))
                      (let ((nn (c-kont-spec-propose-ngram-s32
                                  *cascade-vhist-s32* vlen (fxmin rem-w +smt-max-draft+)
                                  2 *cascade-ngram-s32*)))
                        (when (fx> nn 0)
                          (let cp3 ((i 0 :- :fixnum))
                            (when (fx< i nn)
                              (u32vector-set! *cascade-memo-u32* i
                                              (fxmax 0 (s32vector-ref *cascade-ngram-s32* i)))
                              (cp3 (fx+ i 1)))))
                        nn)))))))
        (if (fx<= cont-n 0)
          flen
          (begin
            (let cp-f ((i 0 :- :fixnum))
              (when (fx< i flen)
                (u32vector-set! *cascade-forced-u32* i (fxmax 0 (s32vector-ref out-drafts i)))
                (cp-f (fx+ i 1))))
            (h21-compact-draft-raw!
              *cascade-forced-u32* flen *cascade-memo-u32* cont-n
              (fxmin max-w 64) *cascade-out-u32* *cascade-meta4*)
            (let ((wlen (fxmin max-w (:- (u64vector-ref *cascade-meta4* 0) :fixnum))))
              (let cp-o ((i 0 :- :fixnum))
                (when (fx< i wlen)
                  (s32vector-set! out-drafts i (u32vector-ref *cascade-out-u32* i))
                  (cp-o (fx+ i 1))))
              (when (fx> wlen flen)
                (atomic-fxbox-fetch-add! *spec-chained-waves* 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! *spec-chained-tokens* (fx- wlen flen) (memory-order relaxed)))
              wlen)))))))

;; Unified live speculative proposal cascade for `server/spec-batch.ss`:
;;   Plane B (Ascent forced) -> Plane A (DFA forced) + Wave Chain (Seqlock Memo / CopySpec)
;;   -> Plane D (MTPHead) -> Lineage / wait-free seqlock memo / single-pass NEON CopySpec.
(def (spec-cascade-propose-drafts! req-id model tok (V : :fixnum)
                                   dfa (dfa-state : :fixnum)
                                   (last-tok : :fixnum) (eos : :fixnum)
                                   (max-w : :fixnum) (lkey : :integer)
                                   (hist : :s32vector) (hlen : :fixnum)
                                   lineage-pool
                                   (model-digest : :integer) (quant-mode : :fixnum)
                                   (out-drafts : :s32vector)) => :fixnum
  (if (fx<= max-w 0)
    0
    (let ((pb-nw (ascent-think-stage-forced-drafts! req-id max-w out-drafts)))
      (if (fx> pb-nw 0)
        pb-nw
        (let* ((ple-qcap (if (and model (fx= (c-kont-model-state-kind model) 2)) 16 0))
               (dfa-nw (if (and dfa tok (fx> V 0) (fx>= dfa-state 0))
                         (dfa-jump-forward-spec-drafts!
                           dfa tok V dfa-state max-w out-drafts ple-qcap 4)
                         0)))
          (if (fx> dfa-nw 0)
            ;; Chain wait-free memo-tree / single-pass NEON CopySpec after forced span!
            (%chain-continuation-after-forced!
              model-digest quant-mode hist hlen out-drafts dfa-nw max-w)
            (let ((mtp-nw (if (and model (fx= (c-kont-model-has-mtp-head model) 1))
                            (c-kont-model-mtp-propose-s32
                              model #f last-tok (fxmin 8 max-w) eos out-drafts)
                            0)))
              (if (fx> mtp-nw 0)
                mtp-nw
                (let ((lin-nw (if (> lkey 0)
                                (c-kont-lineage-pool-propose-ngram-s32
                                  lineage-pool lkey hist hlen max-w 2 out-drafts)
                                0)))
                  (if (fx> lin-nw 0)
                    lin-nw
                    ;; Cross-request wait-free seqlock memo-tree lookup before CopySpec!
                    (let ((memo-nw
                           (if (%fill-virtual-tail4! hist hlen out-drafts 0)
                             (let ((gn (spec-memo-graft-into!
                                         (ensure-live-spec-memo-index!)
                                         model-digest quant-mode *cascade-tail4*
                                         (fxmin max-w +smt-max-draft+) *cascade-memo-u32*)))
                               (when (fx> gn 0)
                                 (atomic-fxbox-fetch-add! *spec-memo-hits* 1 (memory-order relaxed))
                                 (let cp ((i 0 :- :fixnum))
                                   (when (fx< i gn)
                                     (s32vector-set! out-drafts i (u32vector-ref *cascade-memo-u32* i))
                                     (cp (fx+ i 1)))))
                               gn)
                             0)))
                      (if (fx> memo-nw 0)
                        memo-nw
                        (c-kont-spec-propose-ngram-s32 hist hlen max-w 2 out-drafts)))))))))))))
