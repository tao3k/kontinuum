;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase F & ADR-0013 Stage 2 Coalesced Multi-Request 0-ULP Speculative
;;; Co-Execution Wave (Quint Spec #10 `concurrent_spec_batch.qnt`, Quint Spec #22
;;; `speculative_coexec_dfa_sampling.qnt`, Lean 4 Theorems 37, 72, 73, and 74).
;;;
;;; Combines R >= 1 concurrent speculative decode requests into ONE GPU/CPU
;;; forward batch (`kont_spec_wave_exec_ex`), uniformly supporting:
;;;   - Plain greedy & Lineage-Shared n-gram speculation
;;;   - OpenAI `stop` sequences with exact sequential early truncation & zero SSE leak
;;;   - Byte-DFA (`response_format` / `tools`) draft pruning & per-row 152k masks
;;;   - SplitMix64 seeded deterministic sampling & calibrated `logprobs` (`w=W == w=0`)
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/wire/http-json
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects gen-ids-hit-stop-tail?)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-coalesced
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade
        (only-in :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
                 create-cascade-worker-slab)
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/wave-compiler/mixed-quant-layer-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/runtime/emmu-kv/pipeline-compiler
        :tao3k/kontinuum/runtime/emmu-kv/half-precision-kv-executor
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector)

(export dispatch-decode-wave!
        spec-batch-compile-wave-dispatch-plan
        spec-batch-compile-heterogeneous-split-plan
        spec-batch-compile-mixed-quant-ffn-block-plan
        spec-batch-compile-vocab-wave-plan
        spec-batch-compile-gdn-chunk-wave-plan
        spec-batch-compile-emmu-super32-attn-plan
        spec-batch-compile-emmu-strat-gdn-plan
        spec-batch-compile-emmu-batched-super32-plan
        spec-batch-compile-emmu-fused-pipeline-plan
        spec-batch-compile-emmu-dual-engine-overlap-plan
        spec-batch-compile-emmu-fp16-kv-2d-plan
        coalesced-spec-waves-count
        coalesced-spec-reqs-count
        fanout-spec-verify-waves-count
        spec-batch-pressure-collapses-count)

(def (spec-batch-compile-wave-dispatch-plan (dtype : :symbol) (batch-tokens : :fixnum) (rows : :fixnum) (cols : :fixnum) (require-f32-0ulp? : :boolean := #f)) => gemm-dispatch-plan
  (compile-gemm-dispatch-plan dtype batch-tokens rows cols require-f32-0ulp?))

(def (spec-batch-compile-heterogeneous-split-plan (total-rows : :fixnum) (gpu-gops : :flonum) (cpu-gops : :flonum) (align : :fixnum := 8)) => heterogeneous-split-plan
  (compile-heterogeneous-split-plan/runtime total-rows gpu-gops cpu-gops align))

(def (spec-batch-compile-mixed-quant-ffn-block-plan (act-sym : :symbol) (batch-tokens : :fixnum) (hidden-dim : :fixnum) (ffn-dim : :fixnum)) => mixed-quant-ffn-block-plan
  (compile-mixed-quant-ffn-block-plan act-sym batch-tokens hidden-dim ffn-dim))

(def (spec-batch-compile-vocab-wave-plan (batch-tokens : :fixnum) (vocab-size : :fixnum) (hidden-dim : :fixnum) (k-top : :fixnum := 16) (cand-count : :fixnum := 0) (softcap : :flonum := 0.0)) => vocab-wave-plan
  (compile-vocab-wave-plan batch-tokens vocab-size hidden-dim k-top cand-count softcap))

(def (spec-batch-compile-gdn-chunk-wave-plan (n-heads : :fixnum) (chunk-len : :fixnum) (dk : :fixnum := 128) (dv : :fixnum := 128) (speculative-verify? : :boolean := #f)) => gdn-chunk-wave-plan
  (compile-gdn-chunk-wave-plan n-heads chunk-len dk dv speculative-verify?))

(def (spec-batch-compile-emmu-super32-attn-plan (n-q-heads : :fixnum) (n-kv-heads : :fixnum) (n-blocks : :fixnum) (n-kept : :fixnum) (blk-tokens : :fixnum) (head-dim : :fixnum) (weaver-domain : :fixnum)) => emmu-super32-attn-plan
  (compile-emmu-super32-attn-plan n-q-heads n-kv-heads n-blocks n-kept blk-tokens head-dim weaver-domain))

(def (spec-batch-compile-emmu-strat-gdn-plan (tiers-u8 : :u8vector) (n-heads : :fixnum) (chunk-len : :fixnum) (dk : :fixnum := 128) (dv : :fixnum := 128)) => emmu-strat-gdn-plan
  (compile-emmu-strat-gdn-plan tiers-u8 n-heads chunk-len dk dv))

(def (spec-batch-compile-emmu-batched-super32-plan (batch-size : :fixnum) (n-q-heads : :fixnum) (n-kv-heads : :fixnum) (n-blocks : :fixnum) (n-kept : :fixnum) (blk-tokens : :fixnum) (head-dim : :fixnum) (wave-domain : :fixnum) (req-domains : :u32vector)) => emmu-batched-super32-plan
  (compile-emmu-batched-super32-plan batch-size n-q-heads n-kv-heads n-blocks n-kept blk-tokens head-dim wave-domain req-domains))

(def (spec-batch-compile-emmu-fused-pipeline-plan (B : :fixnum) (nq : :fixnum) (nkv : :fixnum) (nb : :fixnum) (bt : :fixnum) (hd : :fixnum) (wdom : :fixnum) (rdoms : :u32vector) (nsink : :fixnum) (nloc : :fixnum) (thresh : :flonum)) => emmu-fused-pipeline-plan
  (compile-emmu-fused-pipeline-plan B nq nkv nb bt hd wdom rdoms nsink nloc thresh))

(def (spec-batch-compile-emmu-dual-engine-overlap-plan (wdom : :fixnum) (cdom : :fixnum) (gdom : :fixnum) (wep : :fixnum) (fep : :fixnum) (creg : :fixnum) (greg : :fixnum) (cus : :fixnum) (gus : :fixnum)) => emmu-dual-engine-overlap-plan
  (compile-emmu-dual-engine-overlap-plan wdom cdom gdom wep fep creg greg cus gus))

(def (spec-batch-compile-emmu-fp16-kv-2d-plan (B : :fixnum) (nq : :fixnum) (nkv : :fixnum) (nb : :fixnum) (bt : :fixnum) (hd : :fixnum) (wdom : :fixnum) (rdoms : :u32vector) (nsink : :fixnum) (nloc : :fixnum) (thresh : :flonum)) => emmu-fp16-kv-2d-plan
  (compile-emmu-fp16-kv-2d-plan B nq nkv nb bt hd wdom rdoms nsink nloc thresh))

(def *coalesced-spec-waves* (make-atomic-fxbox 0))
(def *coalesced-spec-reqs* (make-atomic-fxbox 0))
(def *spec-batch-pressure-collapses* (make-atomic-fxbox 0))
(def (spec-batch-pressure-collapses-count) => :fixnum
  (atomic-fxbox-ref *spec-batch-pressure-collapses* (memory-order acquire)))
(def *wave-max-reqs* +spec-alloc-max-reqs+)
(def *wave-max-w* +spec-alloc-max-w+)
(def *wave-max-stride* +spec-alloc-stride+)
(def *shared-spec-wave-gate* (make-completion-fifo-gate 'shared-spec-wave))
(def *shared-spec-wave-box*  (make-atomic-box #f))
(def *shared-draft-buf* (make-s32vector *wave-max-stride* 0))
(def *fanout-wave-drafts* (make-s32vector (* *wave-max-reqs* *wave-max-stride*) 0))
(def *fanout-wave-draft-lens* (make-s32vector *wave-max-reqs* 0))
(def *shared-out-toks* (make-s32vector (* *wave-max-reqs* *wave-max-stride*) 0))
(def *shared-out-cnts* (make-u32vector *wave-max-reqs* 0))
(def *shared-out-eff-w* (make-u32vector *wave-max-reqs* 0))
(def *shared-out-hashes* (make-u64vector (* *wave-max-reqs* *wave-max-stride*) 0))
(def *shared-out-chosen-lps* (make-f64vector (* *wave-max-reqs* *wave-max-stride*) 0.0))
(def *shared-out-top-cnts* (make-s32vector (* *wave-max-reqs* *wave-max-stride*) 0))
(def *shared-out-top-ids* (make-s32vector (* *wave-max-reqs* *wave-max-stride* 20) 0))
(def *shared-out-top-lps* (make-f64vector (* *wave-max-reqs* *wave-max-stride* 20) 0.0))
(def *spec-coexec-cfg* (make-s32vector 9 0))
(def *spec-coexec-f64* (make-f64vector 6 0.0))
(def *spec-coexec-hist* (make-s32vector +spec-alloc-hist-cap+ 0))
(def *spec-empty-bias-ids*  (make-s32vector 0 0))
(def *spec-empty-bias-vals* (make-f64vector 0 0.0))

(def (coalesced-spec-waves-count)
  => :fixnum
  (atomic-fxbox-ref *coalesced-spec-waves* (memory-order acquire)))

(def (coalesced-spec-reqs-count)
  => :fixnum
  (atomic-fxbox-ref *coalesced-spec-reqs* (memory-order acquire)))

(def (ensure-spec-wave!)
  (or (atomic-box-ref *shared-spec-wave-box* (memory-order acquire))
      (with-completion-fifo-gate *shared-spec-wave-gate*
        (or (atomic-box-ref *shared-spec-wave-box* (memory-order acquire))
            (let ((w (spec-wave-create *wave-max-reqs* *wave-max-w*)))
              (atomic-box-set! *shared-spec-wave-box* w (memory-order release))
              w)))))

;; Per-request staged metadata for one coalesced speculative wave.
(defstruct wave-entry
  ((req          :- gen-req)
   (ctrl         :? spec-phase-ctrl)
   (struct-trig? :- :boolean)
   (assigned-w   :- :fixnum)
   (draft-len    :- :fixnum)
   (v-share-ms   :- :flonum))
  final: #t)

(def (push-coexec-wave-entry! wave (st : server-state) (req : gen-req)
                              (cur-pos : :fixnum) (drafts : :s32vector)
                              (draft-off : :fixnum) (dlen : :fixnum) (eos : :fixnum))
  => :fixnum
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((host-samp? (req-needs-host-sampler? r))
           (sp r.sampling)
           (use-hist? (and host-samp? (sampling-params-needs-history? sp)))
           (hlen
            (if use-hist?
              (let lp ((xs r.gen-ids :- :list) (i 0 :- :fixnum))
                => :fixnum
                (if (or (null? xs) (fx>= i 512))
                  i
                  (begin
                    (s32vector-set! *spec-coexec-hist* i (:- (car xs) :fixnum))
                    (lp (cdr xs) (fx+ i 1)))))
              0))
           (want-lp? (and host-samp? sp (sampling-params-logprobs? sp)))
           (top-n (if want-lp? (sampling-params-top-logprobs sp) 0))
           (temp (if (and host-samp? sp) (sampling-params-temperature sp) 0.0))
           (top-p (if (and host-samp? sp) (sampling-params-top-p sp) 1.0))
           (min-p (if (and host-samp? sp) (sampling-params-min-p sp) 0.0))
           (top-k (if (and host-samp? sp) (sampling-params-top-k sp) 0))
           (rep-p (if (and host-samp? sp) (sampling-params-repetition-penalty sp) 1.0))
           (pres-p (if (and host-samp? sp) (sampling-params-presence-penalty sp) 0.0))
           (freq-p (if (and host-samp? sp) (sampling-params-frequency-penalty sp) 0.0))
           (seed (if (and host-samp? sp) (sampling-params-seed sp) 0))
           (blen (if (and host-samp? sp) (sampling-params-bias-len sp) 0))
           (bids (if (and host-samp? sp (fx> blen 0)) (sampling-params-bias-ids sp) *spec-empty-bias-ids*))
           (bvals (if (and host-samp? sp (fx> blen 0)) (sampling-params-bias-vals sp) *spec-empty-bias-vals*)))
      (s32vector-set! *spec-coexec-cfg* 0 (if r.dfa r.dfa-state -1))
      (s32vector-set! *spec-coexec-cfg* 1 eos)
      (s32vector-set! *spec-coexec-cfg* 2 (if host-samp? 1 0))
      (s32vector-set! *spec-coexec-cfg* 3 top-k)
      (s32vector-set! *spec-coexec-cfg* 4 r.decode-step)
      (s32vector-set! *spec-coexec-cfg* 5 (if want-lp? 1 0))
      (s32vector-set! *spec-coexec-cfg* 6 top-n)
      (s32vector-set! *spec-coexec-cfg* 7 hlen)
      (s32vector-set! *spec-coexec-cfg* 8 blen)
      (f64vector-set! *spec-coexec-f64* 0 temp)
      (f64vector-set! *spec-coexec-f64* 1 top-p)
      (f64vector-set! *spec-coexec-f64* 2 min-p)
      (f64vector-set! *spec-coexec-f64* 3 rep-p)
      (f64vector-set! *spec-coexec-f64* 4 pres-p)
      (f64vector-set! *spec-coexec-f64* 5 freq-p)
      (spec-wave-push-coexec-ex-s32!
        wave r.seq cur-pos r.last-tok drafts draft-off dlen
        r.bitset r.dfa s.tok *spec-coexec-cfg* *spec-coexec-f64* seed *spec-coexec-hist*
        bids bvals))))

(def (update-adaptive-ctrl! (r : gen-req) (ctrl :? spec-phase-ctrl)
                            (struct-trig? : :boolean) (dlen : :fixnum)
                            (acc : :fixnum) (draft-hits : :fixnum) (v-ms : :flonum))
  => :void
  (when ctrl
    (using ((req r :- gen-req)
            (c ctrl :- spec-phase-ctrl))
      (if (fx= dlen 0)
        (set! c.t1-ewma-ms (if (<= c.t1-ewma-ms 0.0) v-ms (+ (* 0.75 c.t1-ewma-ms) (* 0.25 v-ms))))
        (begin
          (set! c.tw-ewma-ms (if (<= c.tw-ewma-ms 0.0) v-ms (+ (* 0.75 c.tw-ewma-ms) (* 0.25 v-ms))))
          (let ((next-ewma (fxquotient (fx+ (fx* req.spec-ewma-milli 3) (fx* acc 1000)) 4)))
            (set! req.spec-ewma-milli next-ewma)
            (if (fx> draft-hits 0)
              (begin
                (set! req.spec-miss-streak 0)
                (set! c.hit-streak (fx+ c.hit-streak 1))
                (when c.had-throttle?
                  (set! c.reentry-accepts (fx+ c.reentry-accepts 1)))
                (let ((new-w (cond
                              ((or (fx>= draft-hits 3)
                                   (and (fx>= c.hit-streak 2) struct-trig?))
                               6)
                              ((fx< c.eff-w 4) 4)
                              (else c.eff-w))))
                  (when (not (fx= new-w c.eff-w))
                    (set! c.eff-w new-w)
                    (set! c.phase-switches (fx+ c.phase-switches 1)))))
              (begin
                (set! c.hit-streak 0)
                (set! req.spec-miss-streak (fx+ req.spec-miss-streak 1))
                (let ((cost-heavy? (and (> c.t1-ewma-ms 0.0)
                                        (> c.tw-ewma-ms (* 1.15 c.t1-ewma-ms)))))
                  (cond
                   ((fx= req.spec-miss-streak 1)
                    (let ((drop-w (if (fx>= next-ewma 2000) 4 2)))
                      (when (fx> c.eff-w drop-w)
                        (set! c.eff-w drop-w)
                        (set! c.phase-switches (fx+ c.phase-switches 1)))))
                   ((fx= req.spec-miss-streak 2)
                    (set! c.eff-w 2)
                    (when (or cost-heavy? (fx< next-ewma req.adaptive-cutoff) (fx< next-ewma 2200))
                      (set! req.spec-cooldown 2)
                      (set! c.phase-switches (fx+ c.phase-switches 1))))
                   (else
                    (set! req.spec-miss-streak 3)
                    (set! req.spec-cooldown 3)
                    (set! c.phase-switches (fx+ c.phase-switches 1)))))))))))))

;; Executes one sub-wave of `req-w-triples` (`#(req assigned-w staged-idx)`) in ONE GPU/CPU batch.
;; Supports heterogeneous mixes of plain greedy, `stop`, Byte-DFA, `logprobs`, and seeded stochastic
;; requests inside a single coalesced wave (`kont_spec_wave_exec_ex`).
(def (exec-coalesced-subwave! (st : server-state) (req-w-items : :list)
                              (active : :list) (eos : :fixnum)
                              (finish-fn : :procedure)
                              (staged-drafts :? :s32vector))
  => :list
  (using (s st :- server-state)
    (let* ((wave (ensure-spec-wave!))
           (t-cpu0 (now-s))
           (out-stride (fx+ *wave-max-w* 1))
           (n-items (length req-w-items))
           ;; ADR-0041: For R >= 4 live requests without external staged drafts,
           ;; pre-stage all N-gram / lineage-pool speculative proposals concurrently
           ;; across Gambit-Multicore OS threads (`server/compute-plane/batch-prep.ss`) into disjoint slices
           ;; of `*fanout-wave-drafts*` (100% bit-exact parity with serial staging).
           (fanout-pre?
            (and (not staged-drafts)
                 (fx>= n-items 4)
                 (fx<= n-items *wave-max-reqs*)))
           (serial-slab
            (if (or fanout-pre? staged-drafts)
              #f
              (create-cascade-worker-slab -1))))
      (when fanout-pre?
        (let ((jobs (make-vector n-items #f))
              (lpool (ensure-lineage-pool!))
              (V (if s.model (c-kont-model-vocab-size s.model) 0))
              (mdig (if s.model (fx+ (fx* (c-kont-model-vocab-size s.model) 31)
                                     (c-kont-model-state-kind s.model)) 1))
              (qmode (if s.deterministic-gemm 1 0))
              (total-hist-toks 0)
              (any-dfa? #f))
          (let build-lp ((xs req-w-items :- :list) (i 0 :- :fixnum))
            (when (pair? xs)
              (let* ((item (car xs))
                     (req-obj (:- (vector-ref item 0) gen-req))
                     (assigned-w (:- (vector-ref item 1) :fixnum))
                     (staged-idx (:- (vector-ref item 2) :fixnum)))
                (using (r req-obj :- gen-req)
                  (let ((cur-pos (fx+ r.plen r.decode-step -1)))
                    (when (and (fx< staged-idx 0)
                               (not (req-cancelled-now? r))
                               (not (and r.deadline-ms (>= (now-ms) r.deadline-ms)))
                               (fx< cur-pos s.max-seq-len)
                               r.seq)
                      (let* ((rem-room (fx- s.max-seq-len cur-pos 1))
                             (rem-gen (fx- r.max-tokens r.decode-step 1))
                             (rem-cap (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen)))
                             (adaptive-on? (and (fx> r.adaptive-cutoff 0) (fx>= r.speculative-w 0)))
                             (ctrl (and adaptive-on? (get-or-init-spec-ctrl! r.id assigned-w)))
                             (throttled? (and adaptive-on? (fx> r.spec-cooldown 0)))
                             (target-w (if ctrl
                                         (using (c ctrl :- spec-phase-ctrl) c.eff-w)
                                         assigned-w))
                             (max-w (fxmin (fxmin (fxmax 0 target-w) *wave-max-w*) rem-cap)))
                        (when (and (fx> max-w 0) (not throttled?))
                          (when r.dfa (set! any-dfa? #t))
                          (let-values (((hist hlen) (get-req-history-s32! r)))
                            (set! total-hist-toks (fx+ total-hist-toks hlen))
                            (vector-set! jobs i
                                         (vector r.id r.dfa r.dfa-state r.last-tok
                                                 max-w (req-lineage-key r) hist hlen)))))))))
              (build-lp (cdr xs) (fx+ i 1))))
          ;; ADR-0089: Full Plane-B / Plane-A Byte-DFA + Seqlock Memo + NEON CopySpec
          ;; cascade executes via `runtime/framework/dynamic-pipeline.ss` with per-worker
          ;; zero-alloc slabs, fanning out across Gambit-Multicore Chase-Lev workers whenever
          ;; wave work exceeds the ~60 us thread-wakeup break-even (DFA or large waves).
          (let ((desired-w (if (or any-dfa? (fx>= n-items 48) (fx>= total-hist-toks 262144)) 0 1)))
            (spec-cascade-propose-wave-fanout!
              jobs s.model s.tok V eos lpool mdig qmode
              *fanout-wave-drafts* *fanout-wave-draft-lens* *wave-max-stride* desired-w))))
      (spec-wave-reset! wave)
      ;; Stage proposals and push each live request into `wave` with its assigned `w_r`,
      ;; while also recording disjoint per-request descriptors for Scheme Actor-Fanout
      ;; cooperative speculative verification (`server/scheduler-plane/features/speculative-cascade/spec-verify.ss`).
      (let stage-lp ((xs req-w-items :- :list) (item-idx 0 :- :fixnum)
                     (entries-rev '() :- :list) (fanout-items-rev '() :- :list)
                     (cur-active active :- :list)
                     (need-hash? #f :- :boolean) (n-coexec 0 :- :fixnum)
                     (wave-rows 0 :- :fixnum))
        => :list
        (if (pair? xs)
          (let* ((item (car xs))
                 (req-obj (:- (vector-ref item 0) gen-req))
                 (assigned-w (:- (vector-ref item 1) :fixnum))
                 (staged-idx (:- (vector-ref item 2) :fixnum)))
            (using (r req-obj :- gen-req)
              (let ((cur-pos (fx+ r.plen r.decode-step -1)))
                (cond
                 ((req-cancelled-now? r)
                  (finish-fn s r 'cancelled)
                  (stage-lp (cdr xs) (fx+ item-idx 1) entries-rev fanout-items-rev (remove-req-eq r cur-active) need-hash? n-coexec wave-rows))
                 ((and r.deadline-ms (>= (now-ms) r.deadline-ms))
                  (finish-fn s r 'timeout)
                  (stage-lp (cdr xs) (fx+ item-idx 1) entries-rev fanout-items-rev (remove-req-eq r cur-active) need-hash? n-coexec wave-rows))
                 ((or (fx>= cur-pos s.max-seq-len) (not r.seq))
                  (finish-fn s r 'length)
                  (stage-lp (cdr xs) (fx+ item-idx 1) entries-rev fanout-items-rev (remove-req-eq r cur-active) need-hash? n-coexec wave-rows))
                 (else
                  (let* ((rem-room (fx- s.max-seq-len cur-pos 1))
                         (rem-gen (fx- r.max-tokens r.decode-step 1))
                         (rem-cap (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen)))
                         (use-pre? (and staged-drafts (fx>= staged-idx 0)))
                         (use-fanout? (and fanout-pre? (not use-pre?)))
                         (adaptive-on? (and (not use-pre?) (fx> r.adaptive-cutoff 0) (fx>= r.speculative-w 0)))
                         (ctrl (and adaptive-on? (get-or-init-spec-ctrl! r.id assigned-w)))
                         (last-piece (if adaptive-on? (c-kont-tok-decode-piece s.tok r.last-tok) ""))
                         (struct-trig? (and adaptive-on? (structural-trigger-piece? last-piece)))
                         (json-anchor? (and adaptive-on? (hard-json-anchor-piece? last-piece))))
                    (when (and ctrl (fx> r.spec-cooldown 0) json-anchor?)
                      (using (c ctrl :- spec-phase-ctrl)
                        (when c.had-throttle?
                          (set! r.spec-cooldown 0)
                          (set! c.eff-w 4)
                          (set! c.phase-switches (fx+ c.phase-switches 1)))))
                    (let* ((throttled? (and adaptive-on? (fx> r.spec-cooldown 0)))
                           (target-w (if ctrl
                                       (using (c ctrl :- spec-phase-ctrl) c.eff-w)
                                       assigned-w))
                           (max-w (fxmin (fxmin (fxmax 0 target-w) *wave-max-w*) rem-cap))
                           (dlen
                            (cond
                             (use-pre? max-w)
                             ((or (fx<= max-w 0) throttled?)
                              (when throttled?
                                (set! r.spec-cooldown (fx- r.spec-cooldown 1))
                                (set! r.spec-throttled (fx+ r.spec-throttled 1))
                                (atomic-fxbox-fetch-add! s.spec-throttled-t 1 (memory-order relaxed))
                                (when ctrl
                                  (using (c ctrl :- spec-phase-ctrl)
                                    (set! c.had-throttle? #t))))
                              0)
                             (use-fanout?
                              (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                              (s32vector-ref *fanout-wave-draft-lens* item-idx))
                             (else
                              (let ((t-p0 (now-s))
                                    (lkey (req-lineage-key r)))
                                (let-values (((hist hlen) (get-req-history-s32! r)))
                                  (let* ((V (if s.model (c-kont-model-vocab-size s.model) 0))
                                         (mdig (if s.model (fx+ (fx* V 31) (c-kont-model-state-kind s.model)) 1))
                                         (qmode (if s.deterministic-gemm 1 0))
                                         (nw (spec-cascade-propose-drafts-with-slab!
                                               (or serial-slab (create-cascade-worker-slab -1))
                                               r.id s.model s.tok V r.dfa r.dfa-state
                                               r.last-tok eos max-w lkey hist hlen
                                               (ensure-lineage-pool!) mdig qmode
                                               *shared-draft-buf*))
                                         (prop-us (* (- (now-s) t-p0) 1000000.0)))
                                    (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                                    (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                                    nw))))))
                           (drafts-buf (cond (use-pre? staged-drafts)
                                             (use-fanout? *fanout-wave-drafts*)
                                             (else *shared-draft-buf*)))
                           (drafts-off (cond (use-pre? (fx* staged-idx *wave-max-stride*))
                                             (use-fanout? (fx* item-idx *wave-max-stride*))
                                             (else 0)))
                           ;; Copy non-pre-staged drafts into disjoint per-item slot in `*fanout-wave-drafts*`
                           ;; so Scheme-owned Pass 1..3 verification reads strictly disjoint slices.
                           (fanout-dbuf (if use-pre? staged-drafts *fanout-wave-drafts*))
                           (fanout-doff (if use-pre? (fx* staged-idx *wave-max-stride*) (fx* item-idx *wave-max-stride*)))
                           (_ (when (and (not use-pre?) (not use-fanout?) (fx> dlen 0))
                                (let cp ((k 0))
                                  (when (fx< k dlen)
                                    (s32vector-set! *fanout-wave-drafts* (fx+ fanout-doff k)
                                                    (s32vector-ref *shared-draft-buf* k))
                                    (cp (fx+ k 1))))))
                           (has-off? (or use-pre? use-fanout?))
                           (need-coexec? (or r.dfa (req-needs-host-sampler? r)))
                           (rc (cond
                                (need-coexec?
                                 (push-coexec-wave-entry!
                                   wave s r cur-pos drafts-buf drafts-off dlen eos))
                                ((and has-off? r.bitset)
                                 (spec-wave-push-off-masked-s32!
                                   wave r.seq cur-pos r.last-tok drafts-buf drafts-off dlen r.bitset))
                                (has-off?
                                 (spec-wave-push-off-s32!
                                   wave r.seq cur-pos r.last-tok drafts-buf drafts-off dlen))
                                (r.bitset
                                 (spec-wave-push-masked-s32!
                                   wave r.seq cur-pos r.last-tok *shared-draft-buf* dlen r.bitset))
                                (else
                                 (spec-wave-push-s32!
                                   wave r.seq cur-pos r.last-tok *shared-draft-buf* dlen)))))
                      (if (fx< rc 0)
                        (begin
                          (finish-fn s r 'oom)
                          (stage-lp (cdr xs) (fx+ item-idx 1) entries-rev fanout-items-rev (remove-req-eq r cur-active) need-hash? n-coexec wave-rows))
                        (stage-lp (cdr xs) (fx+ item-idx 1)
                                  (cons (make-wave-entry r ctrl struct-trig? assigned-w dlen 0.0) entries-rev)
                                  (cons (vector r cur-pos dlen fanout-dbuf fanout-doff) fanout-items-rev)
                                  cur-active
                                  (or need-hash? r.verify-logits?)
                                  (if need-coexec? (fx+ n-coexec 1) n-coexec)
                                  (fx+ wave-rows (fx+ 1 dlen)))))))))))
          ;; Execute ONE coalesced GPU/CPU batch for all staged entries!
          ;; Route multi-request co-execution waves (`n-staged >= 2` with DFA or host
          ;; sampling) through Scheme-owned persistent-pool Actor-Fanout verification
          ;; (`actor-exec-coalesced-spec-wave!`) with cooperative async GPU wait.
          (let* ((entries (reverse entries-rev))
                 (fanout-items (list->vector (reverse fanout-items-rev)))
                 (n-staged (length entries)))
            (if (fx= n-staged 0)
              cur-active
              (let* ((t-gpu0 (now-s))
                     (cpu-pre-ms (* (- t-gpu0 t-cpu0) 1000.0))
                     (mode (%select-spec-subwave-mode s n-staged n-coexec))
                     (exec-fn (hash-get %spec-subwave-exec-table mode))
                     (ran (:- (exec-fn s wave fanout-items eos need-hash? out-stride) :fixnum))
                     (t-gpu1 (now-s))
                     (v-ms (* (- t-gpu1 t-gpu0) 1000.0)))
                (when (fx>= n-staged 2)
                  (atomic-fxbox-fetch-add! *coalesced-spec-waves* 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! *coalesced-spec-reqs* n-staged (memory-order relaxed)))
                (if (not (fx= ran n-staged))
                  (let oom-lp ((es entries :- :list) (act cur-active :- :list))
                    => :list
                    (if (null? es) act
                      (let ((r (wave-entry-req (car es))))
                        (finish-fn s r 'oom)
                        (oom-lp (cdr es) (remove-req-eq r act)))))
                  (let commit-outer ((idx 0 :- :fixnum) (es entries :- :list) (act cur-active :- :list))
                    => :list
                    (if (null? es)
                      act
                      (using ((e (car es) :- wave-entry)
                              (r e.req :- gen-req))
                        (let* ((t-post0 (now-s))
                               (acc (u32vector-ref *shared-out-cnts* idx))
                               (eff-dlen (u32vector-ref *shared-out-eff-w* idx))
                               (base (fx* idx out-stride))
                               (first-tok (if (fx> acc 0) (s32vector-ref *shared-out-toks* base) -1))
                               (unsat0? (and (fx= acc 1) (fx< first-tok 0)))
                               (draft-hits (if unsat0? 0 (fxmax 0 (fx- acc 1))))
                               (want-lp? (let ((sp r.sampling)) (and sp (sampling-params-logprobs? sp))))
                               (stochastic? (let ((sp r.sampling)) (and sp (fl> (sampling-params-temperature sp) 0.0)))))
                          (set! r.cpu-sched-ms (+ r.cpu-sched-ms (/ cpu-pre-ms (exact->inexact n-staged))))
                          (set! r.spec-verify-ms (+ r.spec-verify-ms v-ms))
                          (set! r.decode-ms (+ r.decode-ms v-ms))
                          (cond
                           ((fx<= acc 0)
                            (finish-fn s r 'oom)
                            (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act)))
                           ((req-cancelled-now? r)
                            (finish-fn s r 'cancelled)
                            (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act)))
                           ((and r.deadline-ms (>= (now-ms) r.deadline-ms))
                            (finish-fn s r 'timeout)
                            (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act)))
                           (unsat0?
                            (when r.dfa (record-dfa-empty-intersection!))
                            (finish-fn s r 'constraint_unsat)
                            (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act)))
                           (else
                            (when (and (fx> eff-dlen 0) (fx< draft-hits eff-dlen))
                              (set! r.spec-rejects (fx+ r.spec-rejects 1)))
                            (set! r.spec-passes (fx+ r.spec-passes 1))
                            (set! r.spec-drafted (fx+ r.spec-drafted eff-dlen))
                            (set! r.spec-accepted (fx+ r.spec-accepted draft-hits))
                            (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
                            (atomic-fxbox-fetch-add! s.spec-drafted-t eff-dlen (memory-order relaxed))
                            (atomic-fxbox-fetch-add! s.spec-accepted-t draft-hits (memory-order relaxed))
                            (update-adaptive-ctrl! r e.ctrl e.struct-trig? eff-dlen acc draft-hits v-ms)
                            (record-wave-feedback! r e.assigned-w eff-dlen acc wave-rows v-ms)
                            (let* ((dec-fn (and s.tok (lambda (tid) (c-kont-tok-decode-piece s.tok tid))))
                                   (enc-fn (and s.tok (lambda (txt) (c-kont-tok-encode-vector s.tok txt))))
                                   (st-sym
                                    (let tok-lp ((i 0 :- :fixnum))
                                      => :symbol
                                      (if (fx>= i acc)
                                        'continue
                                        (let* ((slot (fx+ base i))
                                               (nt (s32vector-ref *shared-out-toks* slot)))
                                          (cond
                                           ((fx< nt 0)
                                            (when r.dfa (record-dfa-empty-intersection!))
                                            'constraint_unsat)
                                           ((fx= nt eos)
                                            'stop)
                                           (else
                                            (when r.verify-logits?
                                              (set! r.logits-chain
                                                    (fnv64-chain r.logits-chain
                                                                 (u64vector-ref *shared-out-hashes* slot))))
                                            (set! r.gen-ids (cons nt r.gen-ids))
                                            (when want-lp?
                                              (let ((clp (f64vector-ref *shared-out-chosen-lps* slot))
                                                    (tcnt (s32vector-ref *shared-out-top-cnts* slot)))
                                                (set! r.logprob-entries
                                                      (cons (build-logprob-entry-from-arrays
                                                              s.tok nt clp tcnt
                                                              *shared-out-top-ids* *shared-out-top-lps*
                                                              (fx* slot 20))
                                                            r.logprob-entries))))
                                            (set! r.last-tok nt)
                                            (set! r.decode-step (fx+ r.decode-step 1))
                                            (advance-req-dfa! s r nt)
                                            ;; Plane B (ADR-0073): O(1) `<think>` observation
                                            ;; + bounded-step (`<= 1`) rewind signal consumption (0 dropped signals).
                                            (let ((rewind-hit?
                                                   (if s.tok
                                                     (begin
                                                       (ascent-think-observe-token! r.id nt dec-fn enc-fn)
                                                       (ascent-think-consume-pending-rewind! r.id))
                                                     #f)))
                                              (let ((hit-len? (fx>= r.decode-step r.max-tokens))
                                                    (hit-stop? (and (pair? r.stop-seqs)
                                                                    (gen-ids-hit-stop-tail?
                                                                      s.tok r.gen-ids r.stop-seqs))))
                                                (when (and r.stream? (not rewind-hit?))
                                                  (fanout-post-emit-token! s r nt))
                                                (cond
                                                 (rewind-hit? 'ascent_rewind)
                                                 (hit-stop? 'stop)
                                                 (hit-len? 'length)
                                                 (else (tok-lp (fx+ i 1)))))))))))))
                              ;; Feed committed deterministic suffix into wait-free seqlock memo-tree.
                              (when (and (not stochastic?) (fx>= acc 1))
                                (let-values (((chist chlen) (get-req-history-s32! r)))
                                  (let* ((V (if s.model (c-kont-model-vocab-size s.model) 0))
                                         (mdig (if s.model (fx+ (fx* V 31) (c-kont-model-state-kind s.model)) 1))
                                         (qmode (if s.deterministic-gemm 1 0)))
                                    (spec-cascade-record-committed! mdig qmode chist chlen))))
                              ;; Phase K1: cursor-tracked verified-only streaming publish across deterministic waves.
                              (when (and (eq? st-sym 'continue) (not stochastic?))
                                (maybe-publish-stream-chunk! r))
                              (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- (now-s) t-post0) 1000.0)))
                                (if (eq? st-sym 'continue)
                                  (commit-outer (fx+ idx 1) (cdr es) act)
                                  (begin
                                    (detach-req-ascent-think-stream! r.id)
                                    (finish-fn s r st-sym)
                                    (commit-outer (fx+ idx 1) (cdr es) (remove-req-eq r act))))))))))))))))))))

;; Declarative O(1) speculative subwave executor table (ADR-0066):
;; decouples strategy selection from execution (`'scheme-effect` vs `'c11-fast`).
(def %spec-subwave-exec-table
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'scheme-effect
      (lambda (s wave fanout-items eos need-hash? out-stride)
        (using (st s :- server-state)
          (actor-exec-coalesced-spec-wave!
            s fanout-items eos st.deterministic-gemm need-hash? out-stride
            *shared-out-toks* *shared-out-cnts* *shared-out-eff-w*
            *shared-out-hashes* *shared-out-chosen-lps*
            *shared-out-top-cnts* *shared-out-top-ids* *shared-out-top-lps* 4))))
    (hash-put! ht 'c11-fast
      (lambda (s wave fanout-items eos need-hash? out-stride)
        (using (st s :- server-state)
          (engine-spec-wave-exec-ex-s32!
            wave st.engine st.bctx st.deterministic-gemm (if need-hash? 1 0)
            *shared-out-toks* *shared-out-cnts* *shared-out-eff-w*
            *shared-out-hashes* *shared-out-chosen-lps*
            *shared-out-top-cnts* *shared-out-top-ids* *shared-out-top-lps*))))
    ht))

(def (%select-spec-subwave-mode (st : server-state) (n-staged : :fixnum) (n-coexec : :fixnum))
  => :symbol
  (using (s st :- server-state)
    (if (or (pair? (active-layer-slice-cuts s.model s.engine))
            (and (fx>= n-staged 2) (fx> n-coexec 0)))
      'scheme-effect
      'c11-fast)))

(def (%allow-c11-solo-spec-fast? (st : server-state) (r : gen-req)) => :boolean
  (using ((s st :- server-state)
          (rq r :- gen-req))
    (and (null? (active-layer-slice-cuts s.model s.engine))
         (not rq.dfa)
         (not (req-needs-host-sampler? rq))
         (null? rq.stop-seqs))))

;; Partition `#(req assigned-w staged-idx)` items into minimal GPU waves fitting `gpu-batch`.
(def (exec-packed-wave-pairs! (st : server-state) (items : :list)
                              (active : :list) (eos : :fixnum)
                              (finish-fn : :procedure)
                              (staged-drafts :? :s32vector))
  => :list
  (using (s st :- server-state)
    (let ((gpu-batch (fxmax (fxmax s.max-batch s.prefill-chunk)
                            (fxmin (server-gpu-batch-cap)
                                   (spec-policy-desc-max-verify-rows (active-spec-policy))))))
      (let wave-lp ((rem items :- :list) (act active :- :list))
        => :list
        (if (null? rem)
          act
          (let pack-lp ((xs rem :- :list) (grp-rev '() :- :list) (rows 0 :- :fixnum) (cnt 0 :- :fixnum))
            => :list
            (if (null? xs)
              (exec-coalesced-subwave! s (reverse grp-rev) act eos finish-fn staged-drafts)
              (let* ((item (car xs))
                     (wi (:- (vector-ref item 1) :fixnum))
                     (need (fx+ 1 (fxmin *wave-max-w* (fxmax 0 wi)))))
                (if (and (fx> cnt 0)
                         (or (fx> (fx+ rows need) gpu-batch)
                             (fx>= cnt *wave-max-reqs*)))
                  (let ((act-next (exec-coalesced-subwave! s (reverse grp-rev) act eos finish-fn staged-drafts)))
                    (wave-lp xs act-next))
                  (pack-lp (cdr xs) (cons item grp-rev) (fx+ rows need) (fx+ cnt 1)))))))))))

;; Phase G & ADR-0013 Stage 2 Unified Cost-Driven Wave Dispatcher (`M0..M3`):
;; Evaluates ALL post-prefill non-contract ready requests jointly via `select-wave-plan!`
;; — including `stop` sequences, Byte-DFA structured outputs, calibrated `logprobs`,
;; and SplitMix64 seeded stochastic sampling:
;;   - Pure `M0/M1` (all `w_r == 0`) routes directly to zero-overhead `stage-decode-fn`.
;;   - `M2/M3` (including heterogeneous mixes of `w_r > 0` and `w_r = 0`) executes in ONE
;;     coalesced GPU/CPU wave via `exec-packed-wave-pairs!`, avoiding double weight reads.
(def (dispatch-decode-wave! (st : server-state) (ready : :list) (pf-active? : :boolean)
                            (active : :list) (eos : :fixnum)
                            (finish-fn : :procedure) (stage-decode-fn : :procedure))
  => :list
  (cond
   ((null? ready) active)
   (pf-active?
    (stage-decode-fn ready)
    active)
   ;; Under breaker OPEN / critical memory pressure, collapse all speculative
   ;; batch amplification (multi-branch, self-spec, M2/M3) directly to minimal w_r = 0!
   ((let-values (((rwg-admit? rwg-lvl _vcap) (residency-wave-guard-horizon-state)))
      (not (wave-horizon-spec-admissible? rwg-admit? rwg-lvl)))
    (atomic-fxbox-fetch-add! *spec-batch-pressure-collapses* 1 (memory-order relaxed))
    (.call (default-wave-horizon-governor) record-pressure-collapse!)
    (stage-decode-fn ready)
    active)
   (else
    (let ((direct-rev '())
          (multi-rev '())
          (elig-rev '()))
      (for-each
        (lambda ((r :- gen-req))
          (cond
           ((or (fx< r.prefill-pos r.plen) r.contract)
            (set! direct-rev (cons r direct-rev)))
           ((and (fx> r.spec-branches 1) (fx> r.speculative-w 0)
                 (not r.dfa) (not (req-needs-host-sampler? r)) (null? r.stop-seqs))
            (set! multi-rev (cons r multi-rev)))
           (else
            (set! elig-rev (cons r elig-rev)))))
        ready)
      (let* ((direct-norm (reverse direct-rev))
             (multis (reverse multi-rev))
             (elig (reverse elig-rev))
             ;; 1. Run unconstrained multi-branch tree candidates via tree verifier.
             (act1
              (let lp ((xs multis :- :list) (act active :- :list))
                => :list
                (if (null? xs)
                  act
                  (let* ((r (car xs))
                         (st-sym (run-speculative-decode-step! st r eos)))
                    (if (eq? st-sym 'continue)
                      (lp (cdr xs) act)
                      (begin
                        (finish-fn st r st-sym)
                        (lp (cdr xs) (remove-req-eq r act)))))))))
        ;; 2. Jointly select wave execution mode & per-request `w_r` over `elig`.
        (if (null? elig)
          (begin
            (when (pair? direct-norm) (stage-decode-fn direct-norm))
            act1)
          (let ((all-self-spec?
                 (let chk ((xs elig :- :list))
                   => :boolean
                   (cond
                    ((null? xs) #t)
                    ((self-spec-active-for-req? st (car xs)) (chk (cdr xs)))
                    (else #f)))))
            (if all-self-spec?
              ;; Stage XVI-3 / XVII-1: Solo OR Coalesced Multi-Actor `Looped T=3` Self-Spec /
              ;; Dynamic Depth (parallel actor Lineage fan-out + coalesced `B=sum(1+w)` verify).
              (let ((act2
                     (if (fx= (length elig) 1)
                       (let* ((first-r (car elig))
                              (st-sym (run-self-spec-step! st first-r eos)))
                         (if (eq? st-sym 'continue)
                           act1
                           (begin
                             (finish-fn st first-r st-sym)
                             (remove-req-eq first-r act1))))
                       (run-coalesced-multi-actor-spec-batch! st elig act1 eos finish-fn))))
                (when (pair? direct-norm)
                  (stage-decode-fn direct-norm))
                act2)
              (let ((plan (select-wave-plan! st elig)))
            (using (p plan :- wave-plan)
              (if (not p.use-spec?)
                ;; M0/M1: Zero scratch-fork overhead via async `stage-decode-fn`.
                (begin
                  (stage-decode-fn (append direct-norm elig))
                  act1)
                ;; M2/M3: Heterogeneous coalesced speculative wave (`sum(1+w_r)`).
                (let* ((n (length elig))
                       (first-r (car elig))
                       (use-single-fast?
                        (and (fx= n 1)
                             (using (fr first-r :- gen-req) (fx> fr.speculative-w 0))
                             (%allow-c11-solo-spec-fast? st first-r)))
                       (act2
                        (if use-single-fast?
                          (let ((st-sym (run-speculative-decode-step! st first-r eos)))
                            (if (eq? st-sym 'continue)
                              act1
                              (begin
                                (finish-fn st first-r st-sym)
                                (remove-req-eq first-r act1))))
                          (let ((items
                                 (let mk ((xs elig :- :list) (i 0 :- :fixnum) (acc '() :- :list))
                                   => :list
                                   (if (null? xs)
                                     (reverse acc)
                                     (let ((rq (car xs)))
                                       (mk (cdr xs) (fx+ i 1)
                                           (cons (vector rq (vector-ref p.w-vec i)
                                                         (if (and p.pre-staged?
                                                                  (using (rr rq :- gen-req) (fx= rr.speculative-w +mode-auto+)))
                                                           i -1))
                                                 acc)))))))
                            (exec-packed-wave-pairs! st items act1 eos finish-fn p.staged-drafts)))))
                  (when (pair? direct-norm)
                    (stage-decode-fn direct-norm))
                  act2))))))))))))
