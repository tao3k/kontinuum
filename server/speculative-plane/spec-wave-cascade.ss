;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Host Live Decode Cascade (`REQ-SHDC-1`, `ADR-0089`):
;;; Fuses Byte-DFA Forced Spans + Wait-Free Boehm-Seqlock Algebraic Speculative
;;; Memo-Tree + CopySpec / Lineage Wave Chaining over the Gerbil-Scheme Dynamic
;;; Concurrency Framework (`runtime/framework/dynamic-pipeline.ss`).
;;;
;;; Uses per-worker zero-allocation `cascade-worker-slab` buffers (eliminating
;;; single-threaded global scratch contention) so both `R=1..3` inline waves and
;;; `R >= 4` Chase-Lev Actor-Fanout concurrent waves run the FULL Plane-B / Plane-A
;;; / Seqlock Memo / NEON CopySpec cascade with `gc = 0` and bit-exact
;;; `1-worker == W-worker` parity.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/profiles/config/epistemic-annihilation
                 epistemic-annihilation-desc?
                 epistemic-annihilation-desc-super32-enabled
                 epistemic-annihilation-desc-super32-base-cutoff-milli
                 epistemic-annihilation-desc-cps-ffn-enabled
                 epistemic-annihilation-desc-cps-sram-budget-bytes
                 epistemic-annihilation-desc-mimo-enabled
                 epistemic-annihilation-desc-mimo-max-coalesced-streams
                 epistemic-annihilation-desc-mimo-freeze-eos-slots
                 epistemic-annihilation-desc-quotient-policy
                 epistemic-annihilation-desc-quotient-kl-limit-milli
                 epistemic-annihilation-desc-trace-jit-enabled
                 epistemic-annihilation-desc-trace-jit-anchor-window
                 epistemic-annihilation-desc-trace-jit-min-distinct-sessions
                 epistemic-annihilation-desc-trace-jit-max-entries
                 epistemic-annihilation-desc-trace-jit-max-candidates)
        (only-in :tao3k/kontinuum/runtime/config/cli-bridge
                 active-serve-epistemic-annihilation-desc)
        :tao3k/kontinuum/runtime/decode/speculative-draft-engine
        :tao3k/kontinuum/runtime/decode/epistemic-trace-jit
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/think-stream
                 ascent-think-stage-forced-drafts!))

(export ensure-live-spec-memo-index!
        reset-live-spec-memo-index!
        ensure-cascade-slab-pool!
        spec-memo-hits-count
        spec-trace-jit-hits-count
        spec-trace-jit-gossip-admitted-count
        spec-chained-waves-count
        spec-chained-tokens-count
        spec-fanout-cascade-waves-count
        spec-cascade-record-committed!
        spec-cascade-admit-trace-gossip!
        spec-cascade-export-trace-gossip
        spec-cascade-export-all-trace-gossip
        spec-cascade-active-epistemic-policy
        spec-cascade-propose-drafts-with-slab!
        spec-cascade-propose-drafts!
        spec-cascade-propose-wave-fanout!)

(def *live-smt-slot*       (create-spec-lease-slot 'kont-live-smt))
(def *live-trace-jit-gate* (make-completion-fifo-gate 'kont-live-trace-jit))
(def *live-trace-jit-table* (make-hash-table))
(def *cascade-slab-pool-box* (make-atomic-box #f))
(def *spec-memo-hits* (make-atomic-fxbox 0))
(def *spec-trace-jit-hits* (make-atomic-fxbox 0))
(def *spec-trace-jit-gossip-admitted* (make-atomic-fxbox 0))
(def *spec-chained-waves* (make-atomic-fxbox 0))
(def *spec-chained-tokens* (make-atomic-fxbox 0))
(def *spec-fanout-cascade-waves* (make-atomic-fxbox 0))

;; Wait-free Trace-JIT policy check derived from `DynamicConfig` (`epistemic-annihilation` domain).
;; When no `DynamicConfig` runtime is mounted (`#f`), standalone callers keep default enabled behavior;
;; when mounted, `trace-jit-enabled = #f` strictly gates recording/proposal/gossip (Lean 4 Theorem 58).
(def (%live-trace-jit-allowed?) => :boolean
  (let ((d (active-serve-epistemic-annihilation-desc)))
    (if (epistemic-annihilation-desc? d)
      (and (epistemic-annihilation-desc-trace-jit-enabled d) #t)
      #t)))

(def (%live-trace-jit-anchor-window) => :fixnum
  (let ((d (active-serve-epistemic-annihilation-desc)))
    (if (epistemic-annihilation-desc? d)
      (let ((w (epistemic-annihilation-desc-trace-jit-anchor-window d)))
        (if (fixnum? w) w 6))
      6)))

(def (spec-cascade-active-epistemic-policy)
  (let ((d (active-serve-epistemic-annihilation-desc)))
    (if (not (epistemic-annihilation-desc? d))
      #f
      (.o (super32-enabled?                 := (epistemic-annihilation-desc-super32-enabled d))
          (super32-base-cutoff-milli        := (epistemic-annihilation-desc-super32-base-cutoff-milli d))
          (cps-ffn-enabled?                 := (epistemic-annihilation-desc-cps-ffn-enabled d))
          (cps-sram-budget-bytes            := (epistemic-annihilation-desc-cps-sram-budget-bytes d))
          (mimo-enabled?                    := (epistemic-annihilation-desc-mimo-enabled d))
          (mimo-max-coalesced-streams       := (epistemic-annihilation-desc-mimo-max-coalesced-streams d))
          (mimo-freeze-eos-slots?           := (epistemic-annihilation-desc-mimo-freeze-eos-slots d))
          (quotient-policy                  := (epistemic-annihilation-desc-quotient-policy d))
          (quotient-kl-limit-milli          := (epistemic-annihilation-desc-quotient-kl-limit-milli d))
          (trace-jit-enabled?               := (epistemic-annihilation-desc-trace-jit-enabled d))
          (trace-jit-anchor-window          := (epistemic-annihilation-desc-trace-jit-anchor-window d))
          (trace-jit-min-distinct-sessions  := (epistemic-annihilation-desc-trace-jit-min-distinct-sessions d))
          (trace-jit-max-entries            := (epistemic-annihilation-desc-trace-jit-max-entries d))
          (trace-jit-max-candidates         := (epistemic-annihilation-desc-trace-jit-max-candidates d))))))

(def (%ensure-live-trace-jit-locked! (model-digest : :integer)) => epistemic-trace-jit
  (let* ((d       (active-serve-epistemic-annihilation-desc))
         (aw      (if (epistemic-annihilation-desc? d)
                    (epistemic-annihilation-desc-trace-jit-anchor-window d)
                    6))
         (phits   (if (epistemic-annihilation-desc? d)
                    (epistemic-annihilation-desc-trace-jit-min-distinct-sessions d)
                    2))
         (max-ent (if (epistemic-annihilation-desc? d)
                    (epistemic-annihilation-desc-trace-jit-max-entries d)
                    512))
         (cur     (hash-get *live-trace-jit-table* model-digest)))
    (if (and (epistemic-trace-jit? cur)
             (fx= (epistemic-trace-jit-anchor-window (:- cur epistemic-trace-jit)) aw)
             (fx= (epistemic-trace-jit-promote-hits (:- cur epistemic-trace-jit)) phits)
             (fx= (epistemic-trace-jit-max-entries (:- cur epistemic-trace-jit)) max-ent))
      (:- cur epistemic-trace-jit)
      (let ((fresh (create-epistemic-trace-jit
                     model-fingerprint: model-digest
                     anchor-window: aw
                     promote-hits: phits
                     max-entries: max-ent)))
        (hash-put! *live-trace-jit-table* model-digest fresh)
        fresh))))

(def (%open-live-smt-index!)
  (open-spec-memo-index! cap-traces: 1024 max-trace-len: 512))

(def (%close-live-smt-index! cur) => :void
  (when (spec-memo-index? cur)
    (close-spec-memo-index! (:- cur spec-memo-index)))
  (void))

(def (spec-memo-hits-count) => :fixnum
  (atomic-fxbox-ref *spec-memo-hits* (memory-order acquire)))

(def (spec-trace-jit-hits-count) => :fixnum
  (atomic-fxbox-ref *spec-trace-jit-hits* (memory-order acquire)))

(def (spec-trace-jit-gossip-admitted-count) => :fixnum
  (atomic-fxbox-ref *spec-trace-jit-gossip-admitted* (memory-order acquire)))

(def (spec-chained-waves-count) => :fixnum
  (atomic-fxbox-ref *spec-chained-waves* (memory-order acquire)))

(def (spec-chained-tokens-count) => :fixnum
  (atomic-fxbox-ref *spec-chained-tokens* (memory-order acquire)))

(def (spec-fanout-cascade-waves-count) => :fixnum
  (atomic-fxbox-ref *spec-fanout-cascade-waves* (memory-order acquire)))

(def (ensure-cascade-slab-pool!) => worker-slab-pool
  (let ((cur (atomic-box-ref *cascade-slab-pool-box* (memory-order acquire))))
    (if (worker-slab-pool? cur)
      (:- cur worker-slab-pool)
      (let* ((np   (create-worker-slab-pool))
             (prev (atomic-box-compare-and-swap! *cascade-slab-pool-box* #f np (memory-order acquire-release))))
        (if (eq? prev #f)
          np
          (:- prev worker-slab-pool))))))

(def (ensure-live-spec-memo-index!) => spec-memo-index
  (:- (spec-lease-slot-ensure-ref! *live-smt-slot* %open-live-smt-index! %close-live-smt-index!)
      spec-memo-index))

(def (reset-live-spec-memo-index!) => :void
  (spec-lease-slot-clear! *live-smt-slot*)
  (with-completion-fifo-gate *live-trace-jit-gate*
    (hash-clear! *live-trace-jit-table*))
  (void))

;; Extract trailing `count` non-negative tokens from `hist[start .. start+count-1]`.
(def (%extract-nonneg-u32-slice (hist : :s32vector) (start : :fixnum) (count : :fixnum))
  (let ((out (make-u32vector count 0)))
    (let lp ((i 0 :- :fixnum))
      (if (fx>= i count)
        out
        (let ((tk (s32vector-ref hist (fx+ start i))))
          (if (fx< tk 0)
            #f
            (begin
              (u32vector-set! out i tk)
              (lp (fx+ i 1)))))))))

(def (%live-trace-jit-record! (model-digest : :integer)
                              (hist : :s32vector)
                              (hlen : :fixnum)
                              (session-id #f)) => :void
  (when (%live-trace-jit-allowed?)
    (let ((aw (%live-trace-jit-anchor-window)))
      (when (fx>= hlen (fx+ aw 4))
        (let* ((span-len (fxmin 48 (fx- hlen aw)))
               (span-off (fx- hlen span-len))
               (anc-off  (fx- span-off aw))
               (anc-u32  (%extract-nonneg-u32-slice hist anc-off aw))
               (span-u32 (and anc-u32 (%extract-nonneg-u32-slice hist span-off span-len))))
          (when (and anc-u32 span-u32)
            (with-completion-fifo-gate *live-trace-jit-gate*
              (let ((jit (%ensure-live-trace-jit-locked! model-digest)))
                (trace-jit-record-verified-span!
                  jit anc-u32 span-u32 session-id: session-id))))))))
  (void))

(def (%live-trace-jit-propose! (model-digest : :integer)
                               (hist : :s32vector)
                               (hlen : :fixnum)
                               (max-w : :fixnum)
                               (out-drafts : :s32vector)) => :fixnum
  (if (not (%live-trace-jit-allowed?))
    0
    (let ((aw (%live-trace-jit-anchor-window)))
      (if (or (fx< hlen aw) (fx<= max-w 0))
        0
        (let ((anc-u32 (%extract-nonneg-u32-slice hist (fx- hlen aw) aw)))
          (if (not anc-u32)
            0
            (let ((draft
                   (with-completion-fifo-gate *live-trace-jit-gate*
                     (let ((jit (hash-get *live-trace-jit-table* model-digest)))
                       (and (epistemic-trace-jit? jit)
                            (trace-jit-propose-macro-draft
                              (:- jit epistemic-trace-jit) anc-u32 max-len: max-w))))))
              (if (not (u32vector? draft))
                0
                (let* ((dv (:- draft :u32vector))
                       (n  (fxmin max-w (u32vector-length dv))))
                  (let cp ((i 0 :- :fixnum))
                    (when (fx< i n)
                      (s32vector-set! out-drafts i (u32vector-ref dv i))
                      (cp (fx+ i 1))))
                  (when (fx> n 0)
                    (atomic-fxbox-fetch-add! *spec-trace-jit-hits* 1 (memory-order relaxed)))
                  n)))))))))

;; Fail-closed Byzantine gossip admission (`<= 256 B`, FNV-63 seal, model-fp isolation, k >= min-k).
(def (spec-cascade-admit-trace-gossip! (model-digest : :integer) (frame-u8 : :u8vector))
  (if (not (%live-trace-jit-allowed?))
    (values #f 'trace-jit-disabled)
    (with-completion-fifo-gate *live-trace-jit-gate*
      (let ((jit (%ensure-live-trace-jit-locked! model-digest)))
        (let-values (((ok? reason) (trace-jit-admit-gossip-frame! jit frame-u8)))
          (when ok?
            (atomic-fxbox-fetch-add! *spec-trace-jit-gossip-admitted* 1 (memory-order relaxed)))
          (values ok? reason))))))

;; Export a promoted local relocatable macro-draft cartridge as a `< 256 B` gossip wire frame.
(def (spec-cascade-export-trace-gossip (model-digest : :integer) (anchor-tokens : :u32vector))
  (with-completion-fifo-gate *live-trace-jit-gate*
    (let ((jit (hash-get *live-trace-jit-table* model-digest)))
      (if (not (epistemic-trace-jit? jit))
        #f
        (let* ((j  (:- jit epistemic-trace-jit))
               (ah (trace-jit-anchor-hash anchor-tokens (epistemic-trace-jit-anchor-window j)))
               (c  (hash-get (epistemic-trace-jit-active j) ah)))
          (and (trace-cartridge? c)
               (trace-jit-encode-gossip-frame
                 model-digest
                 (:- c trace-cartridge)
                 anchor-window: (epistemic-trace-jit-anchor-window j))))))))

;; Export up to `max-frames` promoted local relocatable cartridges for `model-digest`
;; as `< 256 B` gossip wire frames (zero raw prompt text).
(def (spec-cascade-export-all-trace-gossip (model-digest : :integer) (max-frames : :fixnum := 64)) => :list
  (let ((cap (fxmax 1 (fxmin 256 max-frames))))
    (with-completion-fifo-gate *live-trace-jit-gate*
      (let ((jit (hash-get *live-trace-jit-table* model-digest)))
        (if (not (epistemic-trace-jit? jit))
          '()
          (let ((j (:- jit epistemic-trace-jit))
                (acc '())
                (cnt 0))
            (hash-for-each
              (lambda (_ah cart)
                (when (and (fx< cnt cap) (trace-cartridge? cart))
                  (set! acc (cons (trace-jit-encode-gossip-frame
                                    model-digest
                                    (:- cart trace-cartridge)
                                    anchor-window: (epistemic-trace-jit-anchor-window j))
                                  acc))
                  (set! cnt (fx+ cnt 1))))
              (epistemic-trace-jit-active j))
            (reverse acc)))))))

;; Fill `slab.tail4` with the last 4 tokens of `(hist[0..hlen-1] ++ forced[0..flen-1])`.
(def (%fill-virtual-tail4! (tail4 : :u32vector)
                           (hist : :s32vector) (hlen : :fixnum)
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
                  (u32vector-set! tail4 k tk)
                  (lp (fx+ k 1)))))))))))

;; Record committed suffix of `(hist[0..hlen-1])` into borrow-fenced memo-tree
;; using a lock-free per-call commit scratch buffer (zero mutexes, zero contention).
(def (spec-cascade-record-committed! (model-digest : :integer)
                                     (quant-mode : :fixnum)
                                     (hist : :s32vector)
                                     (hlen : :fixnum)
                                     session-id: (session-id #f)) => :boolean
  (if (fx< hlen 5)
    #f
    (let ((smt-ok?
           (:-
             (spec-lease-slot-ensure-borrow!
               *live-smt-slot*
               %open-live-smt-index!
               %close-live-smt-index!
               (lambda (idx)
                 (let* ((take (fxmin hlen 20))
                        (trace-u32 (make-u32vector take 0))
                        (off (fx- hlen take)))
                   (let lp ((i 0 :- :fixnum)) => :boolean
                     (if (fx>= i take)
                       (spec-memo-record! (:- idx spec-memo-index) model-digest quant-mode 1 1 trace-u32 take)
                       (let ((tk (s32vector-ref hist (fx+ off i))))
                         (if (fx< tk 0)
                           #f
                           (begin
                             (u32vector-set! trace-u32 i tk)
                             (lp (fx+ i 1)))))))))
               (lambda () #f))
             :boolean)))
      (%live-trace-jit-record! model-digest hist hlen session-id)
      smt-ok?)))

;; Thread-safe per-worker continuation chainer using disjoint `cascade-worker-slab`.
(def (%chain-continuation-after-forced! (slab : cascade-worker-slab)
                                        (model-digest : :integer)
                                        (quant-mode : :fixnum)
                                        (hist : :s32vector)
                                        (hlen : :fixnum)
                                        (out-drafts : :s32vector)
                                        (flen : :fixnum)
                                        (max-w : :fixnum)) => :fixnum
  (let ((rem-w (if (fx< flen max-w) (fx- max-w flen) 0)))
    (if (fx<= rem-w 0)
      flen
      (using (sb slab :- cascade-worker-slab)
        (let* ((memo-n
                (if (%fill-virtual-tail4! sb.tail4 hist hlen out-drafts flen)
                  (:-
                    (spec-lease-slot-ensure-borrow!
                      *live-smt-slot*
                      %open-live-smt-index!
                      %close-live-smt-index!
                      (lambda (idx)
                        (let ((gn (spec-memo-graft-into!
                                    (:- idx spec-memo-index) model-digest quant-mode sb.tail4
                                    (fxmin rem-w +smt-max-draft+) sb.memo-u32)))
                          (when (fx> gn 0)
                            (atomic-fxbox-fetch-add! *spec-memo-hits* 1 (memory-order relaxed)))
                          gn))
                      (lambda () 0))
                    :fixnum)
                  0))
               (cont-n
                (if (fx> memo-n 0)
                  memo-n
                  (let* ((h-keep (fxmin hlen (fx- +dynamic-slab-vhist-cap+ flen)))
                         (h-off (fx- hlen h-keep))
                         (vlen (fx+ h-keep flen)))
                    (if (fx< vlen 4)
                      0
                      (begin
                        (let cp1 ((i 0 :- :fixnum))
                          (when (fx< i h-keep)
                            (s32vector-set! sb.vhist-s32 i (s32vector-ref hist (fx+ h-off i)))
                            (cp1 (fx+ i 1))))
                        (let cp2 ((i 0 :- :fixnum))
                          (when (fx< i flen)
                            (s32vector-set! sb.vhist-s32 (fx+ h-keep i) (s32vector-ref out-drafts i))
                            (cp2 (fx+ i 1))))
                        (let ((nn (spec-propose-ngram!
                                    sb.vhist-s32 vlen (fxmin rem-w +smt-max-draft+)
                                    2 sb.ngram-s32)))
                          (when (fx> nn 0)
                            (let cp3 ((i 0 :- :fixnum))
                              (when (fx< i nn)
                                (u32vector-set! sb.memo-u32 i
                                                (fxmax 0 (s32vector-ref sb.ngram-s32 i)))
                                (cp3 (fx+ i 1)))))
                          nn)))))))
          (if (fx<= cont-n 0)
            flen
            (begin
              (let cp-f ((i 0 :- :fixnum))
                (when (fx< i flen)
                  (u32vector-set! sb.forced-u32 i (fxmax 0 (s32vector-ref out-drafts i)))
                  (cp-f (fx+ i 1))))
              (h21-compact-draft-raw!
                sb.forced-u32 flen sb.memo-u32 cont-n
                (fxmin max-w +dynamic-slab-draft-cap+) sb.out-u32 sb.meta4)
              (let ((wlen (fxmin max-w (:- (u64vector-ref sb.meta4 0) :fixnum))))
                (let cp-o ((i 0 :- :fixnum))
                  (when (fx< i wlen)
                    (s32vector-set! out-drafts i (u32vector-ref sb.out-u32 i))
                    (cp-o (fx+ i 1))))
                (when (fx> wlen flen)
                  (atomic-fxbox-fetch-add! *spec-chained-waves* 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! *spec-chained-tokens* (fx- wlen flen) (memory-order relaxed)))
                wlen))))))))

;; Fully re-entrant zero-alloc live speculative proposal cascade using explicit `slab`.
(def (spec-cascade-propose-drafts-with-slab! (slab : cascade-worker-slab)
                                             req-id model tok (V : :fixnum)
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
            (%chain-continuation-after-forced!
              slab model-digest quant-mode hist hlen out-drafts dfa-nw max-w)
            (let ((mtp-nw (if (and model (fx= (model-has-mtp-head model) 1))
                            (model-mtp-propose-s32!
                              model #f last-tok (fxmin 8 max-w) eos out-drafts)
                            0)))
              (if (fx> mtp-nw 0)
                mtp-nw
                (let ((lin-nw (if (and lineage-pool (> lkey 0))
                                (lineage-pool-propose-ngram!
                                  lineage-pool lkey hist hlen max-w 2 out-drafts)
                                0)))
                  (if (fx> lin-nw 0)
                    lin-nw
                    (using (sb slab :- cascade-worker-slab)
                      (let ((memo-nw
                             (if (%fill-virtual-tail4! sb.tail4 hist hlen out-drafts 0)
                               (:-
                                 (spec-lease-slot-ensure-borrow!
                                   *live-smt-slot*
                                   %open-live-smt-index!
                                   %close-live-smt-index!
                                   (lambda (idx)
                                     (let ((gn (spec-memo-graft-into!
                                                 (:- idx spec-memo-index)
                                                 model-digest quant-mode sb.tail4
                                                 (fxmin max-w +smt-max-draft+) sb.memo-u32)))
                                       (when (fx> gn 0)
                                         (atomic-fxbox-fetch-add! *spec-memo-hits* 1 (memory-order relaxed))
                                         (let cp ((i 0 :- :fixnum))
                                           (when (fx< i gn)
                                             (s32vector-set! out-drafts i (u32vector-ref sb.memo-u32 i))
                                             (cp (fx+ i 1)))))
                                       gn))
                                   (lambda () 0))
                                 :fixnum)
                               0)))
                        (if (fx> memo-nw 0)
                          memo-nw
                          (let ((jit-nw (%live-trace-jit-propose! model-digest hist hlen max-w out-drafts)))
                            (if (fx> jit-nw 0)
                              jit-nw
                              (spec-propose-ngram! hist hlen max-w 2 out-drafts))))))))))))))))

;; Backward-compatible single-request entry point (uses worker slab 0).
(def (spec-cascade-propose-drafts! req-id model tok (V : :fixnum)
                                   dfa (dfa-state : :fixnum)
                                   (last-tok : :fixnum) (eos : :fixnum)
                                   (max-w : :fixnum) (lkey : :integer)
                                   (hist : :s32vector) (hlen : :fixnum)
                                   lineage-pool
                                   (model-digest : :integer) (quant-mode : :fixnum)
                                   (out-drafts : :s32vector)) => :fixnum
  (let ((slab0 (worker-slab-pool-ref (ensure-cascade-slab-pool!) 0)))
    (spec-cascade-propose-drafts-with-slab!
      slab0 req-id model tok V dfa dfa-state last-tok eos max-w lkey
      hist hlen lineage-pool model-digest quant-mode out-drafts)))

;; Actor-Fanout Chase-Lev work-stealing wave proposal across `R` concurrent requests:
;; `jobs` is vector[R] where each non-#f entry is:
;;   `#(req-id dfa dfa-state last-tok max-w lkey hist hlen)`
;; Writes each request `i` into strictly disjoint slice `[i*out-stride .. i*out-stride + dlen - 1]`
;; of `out-drafts-flat` and records `dlen` in `out-lens[i]`.
(def (spec-cascade-propose-wave-fanout! (jobs : :vector)
                                     model tok (V : :fixnum) (eos : :fixnum)
                                     lineage-pool
                                     (model-digest : :integer) (quant-mode : :fixnum)
                                     (out-drafts-flat : :s32vector)
                                     (out-lens : :s32vector)
                                     (out-stride : :fixnum)
                                     (desired-workers : :fixnum := 0)) => :fixnum
  (let ((n (vector-length jobs))
        (spool (ensure-cascade-slab-pool!)))
    (if (fx<= n 0)
      0
      (begin
        (atomic-fxbox-fetch-add! *spec-fanout-cascade-waves* 1 (memory-order relaxed))
        (dynamic-wave-execute-fanout!
          n spool
          (lambda (_wid slab idx)
            (let ((job (vector-ref jobs idx)))
              (if (not job)
                (s32vector-set! out-lens idx 0)
                (let* ((jv        (:- job :vector))
                       (req-id    (vector-ref jv 0))
                       (dfa       (vector-ref jv 1))
                       (dfa-state (:- (vector-ref jv 2) :fixnum))
                       (last-tok  (:- (vector-ref jv 3) :fixnum))
                       (max-w     (:- (vector-ref jv 4) :fixnum))
                       (lkey      (:- (vector-ref jv 5) :integer))
                       (hist      (:- (vector-ref jv 6) :s32vector))
                       (hlen      (:- (vector-ref jv 7) :fixnum))
                       (work-buf  (cascade-worker-slab-work-s32 slab))
                       (eff-cap   (fxmin max-w (fxmin +dynamic-slab-draft-cap+ out-stride)))
                       (nw        (spec-cascade-propose-drafts-with-slab!
                                    slab req-id model tok V dfa dfa-state last-tok eos
                                    eff-cap lkey hist hlen lineage-pool
                                    model-digest quant-mode work-buf))
                       (base-off  (fx* idx out-stride)))
                  (let cp ((k 0 :- :fixnum))
                    (when (fx< k nw)
                      (s32vector-set! out-drafts-flat (fx+ base-off k)
                                      (s32vector-ref work-buf k))
                      (cp (fx+ k 1))))
                  (s32vector-set! out-lens idx nw)))))
          desired-workers 1)))))
